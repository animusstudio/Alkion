// Pure Dart: no Flutter import (sync engine plan E1).

import '../../data/exercise_repository.dart' show projectionFields;
import '../../domain/catalog_execution.dart';
import '../../domain/evidence.dart' show localBytes;
import '../../domain/local_action.dart';
import '../../store/local_store.dart';
import '../engine/body_format.dart';
import '../engine/sync_api.dart' show SyncRecordRef;
import '../engine/sync_storage.dart';
import 'record_body_support.dart';

/// Columns of a day or an item an older source recorded: carried in
/// `legacy` when they hold anything but the value a body without them
/// stands for (`is_template` is 0 on every user's row).
const _legacy = {
  'created_by': LegacyColumn.text(),
  'is_template': LegacyColumn.unsetFlag(),
};

const _targets = {
  'warmup_sets': 'target_warmup_sets',
  'working_sets': 'target_working_sets',
  'rep_low': 'target_rep_low',
  'rep_high': 'target_rep_high',
  'rir_low': 'target_rir_low',
  'rir_high': 'target_rir_high',
};

const _members = {
  'format',
  'version',
  'name',
  'slug',
  'notes',
  'focus',
  'weekday',
  'position',
  'active',
  'created_at',
  'cloned_from',
  'items',
  'legacy',
};

const _itemMembers = {
  'id',
  'exercise_id',
  'tracking_context_id',
  'position',
  'targets',
  'superset_id',
  'rir_policy',
  'selection',
  'metric_targets',
  'created_at',
  'cloned_from',
  'legacy',
};

/// The `splits` collection, `alkion-split` version 1 (protocol 7.2): one
/// training day with its items (plan slots). A day travels under its local
/// ID, which the app made; so do its items.
///
/// A day the user copied keeps where it came from: the store's
/// `ancestry_bytes` (`{kind: trainingDay, id, revision}` on a day,
/// `{id, revision}` on an item) is the body's `cloned_from`.
///
/// An item's `superset_id` and `targets.drops` are in the body only when they
/// hold something, as stored: also an ID that forms no superset here and a
/// number of drops the app reads as none.
final class SplitBodyFormat
    implements SyncBodyFormat<LocalTransaction>, SyncBodyComparison {
  SplitBodyFormat(this.store, {this.catalog});
  final LocalDatabase store;

  /// The bundled catalog, for the muscle pins a downloaded selection needs.
  final SyncCatalog? catalog;

  static const format = 'alkion-split';

  @override
  SyncCollection get collection => SyncCollection.splits;

  @override
  SyncLocalKind get localKind => SyncLocalKind.trainingDay;

  Future<Map<String, dynamic>?> _row(LocalRead tx, String id) => tx.getOptional(
    'SELECT * FROM day_templates WHERE profile_id=? AND id=?',
    [tx.profileId, id],
  );

  @override
  Future<String?> wireIdOf(LocalTransaction tx, String localId) async {
    final row = await _row(tx, localId);
    if (row == null || row['is_template'] == 1) return null;
    return isSyncWireId(localId) ? localId : null;
  }

  @override
  Future<String?> localIdFor(LocalTransaction tx, String wireId) async {
    final row = await _row(tx, wireId);
    return row == null || row['is_template'] == 1 ? null : wireId;
  }

  /// An item's `superset_id` and `targets.drops` that hold nothing mean the
  /// same as none.
  @override
  Map<String, Object?> comparable(Map<String, Object?> body) {
    final items = body['items'];
    if (items is! List) return body;
    try {
      final entries = <Object?>[];
      for (final item in items) {
        if (item is! Map) return body;
        final entry = comparableEntry(item);
        final targets = entry['targets'];
        if (targets is Map &&
            targets.containsKey('drops') &&
            targets['drops'] == null) {
          entry['targets'] = {...targets}..remove('drops');
        }
        entries.add(entry);
      }
      return {...body, 'items': entries};
    } on Object {
      // A member name that is not text: left as given.
      return body;
    }
  }

  @override
  List<SyncRecordRef> referencesOf(Map<String, Object?> body) {
    final items = body['items'];
    if (items is! List) return const [];
    return {
      for (final item in items)
        if (item is Map &&
            item['exercise_id'] is String &&
            isSyncWireId(item['exercise_id'] as String))
          SyncRecordRef(
            SyncCollection.exercises,
            item['exercise_id'] as String,
          ),
    }.toList();
  }

  @override
  Future<SyncLocalBody?> read(
    LocalTransaction tx,
    SyncStorageReader sync,
    SyncIds<LocalTransaction> ids,
    String localId,
  ) async {
    final day = await _row(tx, localId);
    if (day == null || day['is_template'] == 1) return null;
    sendableWireId(localId, 'the day ID');
    final slots = await tx.getAll(
      'SELECT * FROM day_template_items WHERE profile_id=? AND day_template_id=? ORDER BY position,id',
      [tx.profileId, localId],
    );
    final names = CatalogLocalIds(tx.profileId);
    final items = <Map<String, Object?>>[];
    for (final slot in slots) {
      if (slot['deleted'] == 1) continue;
      final exercise = slot['exercise_id'] as String?;
      final exerciseWire = exercise == null
          ? null
          : await ids.wireId(
              tx,
              SyncLocalRecord(SyncLocalKind.exercise, exercise),
            );
      if (exerciseWire == null) {
        throw const UnsendableRecord('an item names no exercise that travels');
      }
      final CatalogSelectionEvidence selection;
      try {
        selection = CatalogSelectionEvidence.fromJson(
          decodeCatalogBytes(slot['catalog_selection_bytes'] as Object),
        );
      } on Object {
        throw const UnsendableRecord('an item selection is unreadable');
      }
      final context = slot['tracking_context_id'] as String?;
      if (context == null ||
          selection.exerciseId != exercise ||
          selection.contextId != context) {
        throw const UnsendableRecord('an item selection names another');
      }
      final wireSelection = names.selectionToWire(selection);
      if (wireSelection['exerciseId'] != exerciseWire) {
        throw const UnsendableRecord('an item selection names another');
      }
      final position = slot['position'];
      if (position is! int) throw const UnsendableRecord('an item position');
      final ancestry = _ancestry(slot['ancestry_bytes'], day: false);
      final drops = sendableInt(slot['target_drops'], 'target_drops');
      final superset = sendableSupersetId(slot['superset_id']);
      final legacy = legacyOf(slot, _legacy, 'an item');
      items.add({
        'id': sendableWireId(slot['id'], 'an item ID'),
        'exercise_id': exerciseWire,
        'tracking_context_id': sendableWireId(
          names.contextToWire(exercise!, context),
          'an item context',
        ),
        'position': position,
        'targets': {
          for (final MapEntry(key: member, value: column) in _targets.entries)
            member: sendableInt(slot[column], column),
          'drops': ?drops,
        },
        'superset_id': ?superset,
        'rir_policy': sendableText(slot['rir_policy'], 'rir_policy', max: 64),
        'selection': wireSelection,
        'metric_targets': slot['catalog_targets_bytes'] == null
            ? null
            : storedOpaque(slot['catalog_targets_bytes'], 'item targets'),
        'created_at': sendableText(slot['created_at'], 'created_at', max: 64),
        if (ancestry != null) 'cloned_from': ancestry,
        if (legacy.isNotEmpty) 'legacy': legacy,
      });
    }
    final weekday = day['scheduled_weekday'];
    final legacy = legacyOf(day, _legacy, 'the day');
    final body = <String, Object?>{
      'format': format,
      'version': 1,
      'name': sendableText(day['name'], 'the name', max: 1024),
      'slug': sendableText(day['slug'], 'the slug', max: 1200),
      'notes': sendableText(day['notes'], 'the notes', max: 4096),
      'focus': sendableText(day['focus'], 'the focus', max: 4096),
      // Stored 0 = Monday … 6 = Sunday; the body's weekday is ISO, 1 = Monday
      // … 7 = Sunday (protocol 7.2). A stored value outside 0..6 is unsendable.
      'weekday': switch (sendableInt(weekday, 'the weekday', min: 0, max: 6)) {
        final int day => day + 1,
        null => null,
      },
      'position': sendableInt(day['position'], 'the position'),
      'active': sendableBool(day['is_active'], 'is_active'),
      'created_at': sendableText(day['created_at'], 'created_at', max: 64),
      'cloned_from': _ancestry(day['ancestry_bytes'], day: true),
      'items': items,
      if (legacy.isNotEmpty) 'legacy': legacy,
    };
    return SyncLocalBody(
      wireId: localId,
      body: body,
      deleted: day['deleted'] == 1,
      editedAt: await latestEdit(tx, [
        ('trainingDay', localId, day['revision'] as int),
        for (final slot in slots)
          ('trainingSlot', slot['id'] as String, slot['revision'] as int),
      ]),
    );
  }

  /// The `cloned_from` of stored ancestry bytes: `{id, revision}`, or null
  /// when there is none or the bytes are not a copy's ancestry. A day's
  /// ancestry names its kind, which the body leaves out.
  ///
  /// Other ancestry is local provenance, like the source revision and the
  /// evidence columns: the record travels without it and keeps it here.
  static Map<String, Object?>? _ancestry(Object? bytes, {required bool day}) {
    if (bytes == null) return null;
    final Object? value;
    try {
      value = decodeStoredJson(bytes);
    } on Object {
      return null;
    }
    if (value is! Map<String, Object?> ||
        !value.keys.every({'kind', 'id', 'revision'}.contains) ||
        (day ? value['kind'] != 'trainingDay' : value.containsKey('kind')) ||
        value['id'] is! String ||
        !isSyncWireId(value['id']! as String) ||
        (value.containsKey('revision') &&
            (value['revision'] is! int || (value['revision']! as int) < 1))) {
      return null;
    }
    return {
      'id': value['id'],
      if (value.containsKey('revision')) 'revision': value['revision'],
    };
  }

  /// The ancestry a row keeps when a body with [clone] applies over
  /// [stored]: the copy's ancestry the body names, else the row's own local
  /// provenance, which no body carries.
  static Object? _keptAncestry(
    Map<String, dynamic>? stored,
    Map<String, Object?>? clone, {
    required bool day,
  }) {
    if (clone != null) return _ancestryBytes(clone, day: day);
    final own = stored?['ancestry_bytes'];
    return own != null && _ancestry(own, day: day) == null ? own : null;
  }

  /// The stored ancestry of a body's `cloned_from`.
  static Object? _ancestryBytes(
    Map<String, Object?>? clone, {
    required bool day,
  }) => clone == null
      ? null
      : localBytes({
          if (day) 'kind': 'trainingDay',
          'id': clone['id'],
          if (clone.containsKey('revision')) 'revision': clone['revision'],
        });

  static Map<String, Object?>? _clonedFrom(Object? value) {
    if (value == null) return null;
    final object = bodyObject(
      value,
      const {'id', 'revision'},
      required: const {'id'},
    );
    bodyWireId(object['id']);
    if (object.containsKey('revision')) {
      bodyInt(object['revision'], nullable: false, min: 1);
    }
    return object;
  }

  @override
  SyncApplyRefused? check(Map<String, Object?> body) =>
      refusalOf(() => _parse(body));

  _SplitBody _parse(Map<String, Object?> body) {
    final object = bodyObject(
      body,
      _members,
      required: const {'format', 'version', 'name', 'active', 'items'},
    );
    bodyEnvelope(object, format, const {1});
    final items = <_ItemBody>[];
    final seen = <String>{};
    for (final value in bodyList(object['items'])) {
      final item = bodyObject(
        value,
        _itemMembers,
        required: const {
          'id',
          'exercise_id',
          'tracking_context_id',
          'position',
          'selection',
        },
      );
      final id = bodyWireId(item['id']);
      if (!seen.add(id)) malformedBody();
      final exercise = bodyWireId(item['exercise_id']);
      final context = bodyWireId(item['tracking_context_id']);
      final selection = bodyWireSelection(item['selection']);
      if (selection.exerciseId != exercise || selection.contextId != context) {
        malformedBody();
      }
      final targets = item['targets'] == null
          ? const <String, Object?>{}
          : bodyObject(item['targets'], {..._targets.keys, 'drops'});
      items.add(
        _ItemBody(
          id: id,
          exercise: exercise,
          context: context,
          position: bodyInt(item['position'], nullable: false)!,
          targets: {
            for (final MapEntry(key: member, value: column) in _targets.entries)
              column: bodyInt(targets[member]),
          },
          supersets: {
            'superset_id': bodySupersetId(item['superset_id']),
            'target_drops': bodyInt(targets['drops']),
          },
          rirPolicy: bodyText(item['rir_policy'], max: 64),
          selection: selection,
          metricTargets: item['metric_targets'] == null
              ? null
              : bodyCatalogTargets(item['metric_targets'], selection),
          createdAt: bodyRecordedTime(item['created_at']),
          clonedFrom: _clonedFrom(item['cloned_from']),
          legacy: legacyColumns(item['legacy'], _legacy),
        ),
      );
    }
    final name = bodyText(object['name'], max: 1024);
    return _SplitBody(
      fields: {
        'name': name,
        'slug': bodyText(object['slug'], max: 1200),
        'notes': bodyText(object['notes'], max: 4096),
        'focus': bodyText(object['focus'], max: 4096),
        'scheduled_weekday': switch (bodyInt(
          object['weekday'],
          min: 1,
          max: 7,
        )) {
          final int day => day - 1,
          null => null,
        },
        'position': bodyInt(object['position']),
        'is_active': bodyBool(object['active'])! ? 1 : 0,
        'created_at': bodyRecordedTime(object['created_at']),
        ...legacyColumns(object['legacy'], _legacy),
      },
      clonedFrom: _clonedFrom(object['cloned_from']),
      items: items,
    );
  }

  @override
  Future<SyncApplyResult> apply(
    LocalTransaction tx,
    SyncStorageWriter sync,
    SyncIds<LocalTransaction> ids,
    SyncIncomingRecord record, {
    String? localId,
  }) async {
    final _SplitBody body;
    try {
      body = _parse(record.body);
    } on BodyRefusal catch (refusal) {
      return refusal.refusal;
    } on Object {
      return const SyncApplyRefused.malformed();
    }
    if (!isSyncWireId(record.wireId)) {
      return const SyncApplyRefused.malformed();
    }
    final dayId = localId ?? record.wireId;
    final existing = await _row(tx, dayId);
    if (existing != null && existing['is_template'] == 1) {
      return const SyncApplyRefused.malformed();
    }
    // A workout in progress started from the day keeps it as it was.
    if (existing != null &&
        !record.rehearsal &&
        await activeDraftNames(tx, dayId)) {
      return const SyncApplyRefused.localWork();
    }
    final names = CatalogLocalIds(tx.profileId);
    // Every exercise an item names must be here first (E-A14).
    final exercises = <String, String>{};
    final missing = <SyncRecordRef>{};
    for (final item in body.items) {
      if (exercises.containsKey(item.exercise)) continue;
      final local = await ids.local(
        tx,
        SyncCollection.exercises,
        item.exercise,
      );
      if (local == null) {
        missing.add(SyncRecordRef(SyncCollection.exercises, item.exercise));
      } else {
        exercises[item.exercise] = local.id;
      }
    }
    if (missing.isNotEmpty) {
      return SyncApplyRefused.missingDependency(missing.toList());
    }

    // Everything is built and checked before the first write.
    final rows = <_Row>[
      (
        ref: LocalRef(tx.profileId, RecordKind.trainingDay, dayId),
        stored: existing,
        fields: {
          if (existing != null) ...projectionFields(existing),
          ...body.fields,
          'ancestry_bytes': _keptAncestry(existing, body.clonedFrom, day: true),
        },
        deleted: record.deleted,
      ),
    ];
    final kept = <String>{};
    final selections = <CatalogSelectionEvidence>[];
    for (final item in body.items) {
      final exercise = exercises[item.exercise]!;
      final CatalogSelectionEvidence selection;
      try {
        selection = names.selectionToLocal(item.selection);
      } on BodyRefusal catch (refusal) {
        return refusal.refusal;
      }
      if (selection.exerciseId != exercise) {
        return const SyncApplyRefused.malformed();
      }
      final ref = LocalRef(tx.profileId, RecordKind.trainingSlot, item.id);
      final stored = await tx.record(ref);
      if (stored != null && stored['day_template_id'] != dayId) {
        return const SyncApplyRefused.malformed();
      }
      kept.add(item.id);
      selections.add(selection);
      rows.add((
        ref: ref,
        stored: stored,
        fields: {
          if (stored != null) ...projectionFields(stored),
          'day_template_id': dayId,
          'exercise_id': exercise,
          'tracking_context_id': selection.contextId,
          'position': item.position,
          ...item.targets,
          ...supersetsFields(stored, item.supersets),
          'rir_policy': item.rirPolicy,
          'catalog_selection_bytes': localBytes(selection.toJson()),
          'catalog_targets_bytes': item.metricTargets == null
              ? null
              : localBytes(item.metricTargets),
          'created_at': item.createdAt,
          'ancestry_bytes': _keptAncestry(stored, item.clonedFrom, day: false),
          ...item.legacy,
        },
        deleted: false,
      ));
    }
    // A live item the body does not hold is no longer live.
    for (final stored in await tx.getAll(
      'SELECT * FROM day_template_items WHERE profile_id=? AND day_template_id=? AND deleted=0',
      [tx.profileId, dayId],
    )) {
      if (kept.contains(stored['id'])) continue;
      rows.add((
        ref: LocalRef(
          tx.profileId,
          RecordKind.trainingSlot,
          stored['id'] as String,
        ),
        stored: stored,
        fields: projectionFields(stored),
        deleted: true,
      ));
    }
    final pins = await rebuiltPins(tx, selections, catalog);
    for (final row in rows) {
      await writeRowIfChanged(
        tx,
        row.ref,
        row.stored,
        row.fields,
        deleted: row.deleted,
      );
    }
    await writePinRows(tx, pins);
    return SyncApplied(dayId);
  }

  @override
  Future<void> hide(LocalTransaction tx, String localId) async {
    final row = await _row(tx, localId);
    if (row != null) await tombstone(tx, RecordKind.trainingDay, row);
  }

  @override
  Future<SyncReturnOutcome> returnRows(
    String localId,
    List<SyncRowReturn> rows,
  ) => returnRecordRows(
    store,
    LocalRef(store.profileId, RecordKind.trainingDay, localId),
    (edit: LocalActionKind.planEdit, restore: LocalActionKind.planRestore),
    rows,
  );
}

typedef _Row = ({
  LocalRef ref,
  Map<String, dynamic>? stored,
  Map<String, Object?> fields,
  bool deleted,
});

final class _ItemBody {
  const _ItemBody({
    required this.id,
    required this.exercise,
    required this.context,
    required this.position,
    required this.targets,
    required this.supersets,
    required this.rirPolicy,
    required this.selection,
    required this.metricTargets,
    required this.createdAt,
    required this.clonedFrom,
    required this.legacy,
  });
  final String id, exercise, context;
  final int position;
  final Map<String, Object?> targets, supersets, legacy;
  final String? rirPolicy, createdAt;
  final CatalogSelectionEvidence selection;
  final Map<String, Object?>? metricTargets, clonedFrom;
}

final class _SplitBody {
  const _SplitBody({
    required this.fields,
    required this.clonedFrom,
    required this.items,
  });
  final Map<String, Object?> fields;
  final Map<String, Object?>? clonedFrom;
  final List<_ItemBody> items;
}
