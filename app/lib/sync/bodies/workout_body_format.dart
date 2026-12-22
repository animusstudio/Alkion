// Pure Dart: no Flutter import (sync engine plan E1).

import '../../data/catalog_execution_repository.dart'
    show
        catalogSelectionPinNamespace,
        catalogSetResolver,
        loadCatalogSelectionPins,
        writeCatalogSelectionPins;
import '../../data/catalog_load_history.dart' show writeCatalogDerivations;
import '../../data/exercise_repository.dart' show projectionFields;
import '../../domain/catalog_execution.dart';
import '../../domain/evidence.dart' show OperationInstant, localBytes;
import '../../domain/local_action.dart';
import '../../store/local_store.dart';
import '../engine/body_format.dart';
import '../engine/canonical_json.dart';
import '../engine/sync_api.dart' show SyncRecordRef;
import '../engine/sync_storage.dart';
import 'record_body_support.dart';

const _sessionLegacy = {'user_id': LegacyColumn.text()};

/// Columns of a set an older build recorded; a catalog set holds none of
/// them but `is_top_set` and `is_pr` at 0 (its top and PR are derived).
const _setLegacy = {
  'user_id': LegacyColumn.text(),
  'weight_kg': LegacyColumn.text(),
  'reps': LegacyColumn.integer(),
  'is_top_set': LegacyColumn.integer(absent: 0),
  'is_pr': LegacyColumn.integer(absent: 0),
};

const _members = {
  'format',
  'version',
  'date',
  'finish_time',
  'finished_at',
  'created_at',
  'duration_minutes',
  'split_label',
  'notes',
  'split_id',
  'original_split_id',
  'selections',
  'sets',
  'legacy',
};

const _setMembers = {
  'id',
  'exercise_id',
  'tracking_context_id',
  'block_id',
  'set_number',
  'is_warmup',
  'rir',
  'selection_id',
  'measurements',
  'drops',
  'superset_id',
  'origin_split_item_id',
  'origin_split_item_revision',
  'created_at',
  'updated_at',
  'legacy',
  'stored_evidence',
};

const _setRequired = {
  'id',
  'exercise_id',
  'tracking_context_id',
  'block_id',
  'set_number',
  'is_warmup',
  'rir',
  'selection_id',
};

const _finishFormat = 'alkion-native-finish-time/1';
final _selectionId = RegExp(r'^[A-Za-z0-9_-]{1,128}$');

/// The `workouts` collection, `alkion-workout` version 1 (protocol 7.3):
/// one finished workout with its live sets. A workout in progress lives in
/// the draft (`local_state`), never in `sessions`, so it never travels;
/// a workout travels under its local ID, which the app made.
///
/// A set whose catalog evidence this store resolves travels with its
/// selection (protocol 7.7: wire IDs, labels as stored), its measurements
/// and its drops; any other set travels with its stored evidence, unchanged,
/// and is stored the same way where it arrives (E-A30).
///
/// `finish_time` is the evidence the workout's first finish on this phone
/// recorded (`sync_finish_times`), or null when there is none: a workout
/// finished by an older build, resumed or edited later keeps what its
/// first finish recorded, and nothing is made up from the other times.
final class WorkoutBodyFormat
    implements SyncBodyFormat<LocalTransaction>, SyncBodyComparison {
  WorkoutBodyFormat(this.store, {this.catalog});
  final LocalDatabase store;

  /// The bundled catalog, for the muscle pins a downloaded selection needs.
  final SyncCatalog? catalog;

  static const format = 'alkion-workout';

  @override
  SyncCollection get collection => SyncCollection.workouts;

  @override
  SyncLocalKind get localKind => SyncLocalKind.workout;

  Future<Map<String, dynamic>?> _row(LocalRead tx, String id) => tx.getOptional(
    'SELECT * FROM sessions WHERE profile_id=? AND id=?',
    [tx.profileId, id],
  );

  @override
  Future<String?> wireIdOf(LocalTransaction tx, String localId) async =>
      isSyncWireId(localId) && await _row(tx, localId) != null ? localId : null;

  @override
  Future<String?> localIdFor(LocalTransaction tx, String wireId) async =>
      await _row(tx, wireId) == null ? null : wireId;

  /// `selections` has no `order` part (protocol 6.2), and its IDs only
  /// name the entries for the sets of this body: another client may use any
  /// IDs, and this app writes its own digest when it sends the record
  /// (protocol 7.3). Each selection is named here by the digest of its own
  /// content, the sets follow, and the list is put in the order of those
  /// names, so the same selections under other IDs or in another sequence
  /// compare equal. `sets` has an `order` part and keeps its sequence. A
  /// set's `superset_id` and `drops` that hold nothing mean the same as none.
  @override
  Map<String, Object?> comparable(Map<String, Object?> body) {
    final selections = body['selections'];
    final sets = body['sets'];
    if (selections is! List || sets is! List) return body;
    try {
      final named = <String, String>{};
      final byContent = <String, Object?>{};
      for (final entry in selections) {
        if (entry is! Map || entry.length != 2) return body;
        final id = entry['id'];
        final selection = entry['selection'];
        if (id is! String ||
            selection is! Map<String, Object?> ||
            named.containsKey(id)) {
          return body;
        }
        final content = wireSelectionId(selection);
        named[id] = content;
        byContent[content] = selection;
      }
      final renamed = <Object?>[];
      for (final set in sets) {
        if (set is! Map) return body;
        final entry = comparableEntry(set);
        final drops = entry['drops'];
        if (drops == null || (drops is List && drops.isEmpty)) {
          entry.remove('drops');
        }
        renamed.add(entry);
        final id = entry['selection_id'];
        if (id == null) continue;
        final content = named[id];
        if (content == null) return body;
        entry['selection_id'] = content;
      }
      return {
        ...body,
        'selections': [
          for (final content in byContent.keys.toList()..sort())
            {'id': content, 'selection': byContent[content]},
        ],
        'sets': renamed,
      };
    } on Object {
      // A selection that is not canonical JSON: left as given.
      return body;
    }
  }

  @override
  List<SyncRecordRef> referencesOf(Map<String, Object?> body) {
    final refs = <SyncRecordRef>{};
    final split = body['split_id'];
    if (split is String && isSyncWireId(split)) {
      refs.add(SyncRecordRef(SyncCollection.splits, split));
    }
    final sets = body['sets'];
    if (sets is List) {
      for (final set in sets) {
        final exercise = set is Map ? set['exercise_id'] : null;
        if (exercise is String && isSyncWireId(exercise)) {
          refs.add(SyncRecordRef(SyncCollection.exercises, exercise));
        }
      }
    }
    return refs.toList();
  }

  @override
  Future<SyncLocalBody?> read(
    LocalTransaction tx,
    SyncStorageReader sync,
    SyncIds<LocalTransaction> ids,
    String localId,
  ) async {
    final session = await _row(tx, localId);
    if (session == null) return null;
    sendableWireId(localId, 'the workout ID');
    final all = await tx.getAll(
      'SELECT * FROM sets WHERE profile_id=? AND session_id=? ORDER BY set_number,id',
      [tx.profileId, localId],
    );
    final live = [
      for (final row in all)
        if (row['deleted'] == 0) row,
    ];
    final catalog = catalogSetResolver(tx);
    await catalog.resolve(live.map((row) => row['catalog_set_bytes']));
    final names = CatalogLocalIds(tx.profileId);
    final exerciseWire = <String, String>{};
    final selections = <String, Map<String, Object?>>{};
    final sets = <Map<String, Object?>>[];
    for (final row in live) {
      final exercise = row['exercise_id'] as String?;
      if (exercise == null) throw const UnsendableRecord('a set exercise');
      final wire = exerciseWire[exercise] ??=
          await ids.wireId(
            tx,
            SyncLocalRecord(SyncLocalKind.exercise, exercise),
          ) ??
          (throw const UnsendableRecord('a set names no exercise'));
      final context = row['tracking_context_id'] as String?;
      final stored = row['catalog_set_bytes'];
      if (stored == null) {
        throw const UnsendableRecord('a set holds no evidence');
      }
      CatalogSetEvidence? evidence;
      try {
        evidence = catalog.decode(stored as Object);
      } on Object {
        evidence = null;
      }
      Map<String, Object?>? wireSelection;
      if (evidence != null &&
          context != null &&
          evidence.selection.exerciseId == exercise &&
          evidence.selection.contextId == context &&
          setExpressible(evidence)) {
        wireSelection = names.selectionToWire(evidence.selection);
        if (wireSelection['exerciseId'] != wire) wireSelection = null;
      }
      final String? selectionId;
      if (wireSelection != null) {
        selectionId = wireSelectionId(wireSelection);
        selections.putIfAbsent(selectionId, () => wireSelection!);
      } else {
        selectionId = null;
      }
      final superset = sendableSupersetId(row['superset_id']);
      final legacy = legacyOf(row, _setLegacy, 'a set');
      sets.add({
        'id': sendableWireId(row['id'], 'a set ID'),
        'exercise_id': wire,
        'tracking_context_id': context == null
            ? null
            : sendableWireId(
                names.contextToWire(exercise, context),
                'a set context',
              ),
        'block_id': sendableWireId(row['block_id'], 'a set block'),
        'set_number':
            sendableInt(row['set_number'], 'a set number', min: 1) ??
            (throw const UnsendableRecord('a set has no number')),
        'is_warmup': sendableBool(row['is_warmup'], 'is_warmup'),
        'rir': sendableInt(row['rir'], 'rir'),
        'selection_id': selectionId,
        if (selectionId != null)
          'measurements': {
            for (final MapEntry(:key, :value) in evidence!.metrics.entries)
              key: value.toJson(),
          },
        if (selectionId != null && evidence!.drops.isNotEmpty)
          'drops': [
            for (final drop in evidence.drops)
              {
                'measurements': {
                  for (final MapEntry(:key, :value) in drop.entries)
                    key: value.toJson(),
                },
              },
          ],
        'superset_id': ?superset,
        'origin_split_item_id': row['origin_slot_id'] == null
            ? null
            : sendableWireId(row['origin_slot_id'], 'a set origin'),
        'origin_split_item_revision': sendableInt(
          row['origin_slot_revision'],
          'a set origin revision',
          min: 1,
        ),
        'created_at': sendableText(row['created_at'], 'created_at', max: 64),
        'updated_at': sendableText(row['updated_at'], 'updated_at', max: 64),
        if (legacy.isNotEmpty) 'legacy': legacy,
        if (selectionId == null)
          'stored_evidence': storedOpaque(stored, 'a set evidence'),
      });
    }
    final split = session['day_template_id'];
    final original = session['original_day_id'];
    final finishedAt = session['finished_at'];
    if (finishedAt != null &&
        (finishedAt is! String || !offsetInstantPattern.hasMatch(finishedAt))) {
      throw const UnsendableRecord('finished_at');
    }
    final date = session['date'];
    if (date is! String ||
        !RegExp(r'^[0-9]{4}-[0-9]{2}-[0-9]{2}$').hasMatch(date)) {
      throw const UnsendableRecord('the date');
    }
    final legacy = legacyOf(session, _sessionLegacy, 'the workout');
    final body = <String, Object?>{
      'format': format,
      'version': 1,
      'date': date,
      'finish_time': _finishTime(
        (await sync.finishTimes([localId]))[localId]?.evidence,
      ),
      'finished_at': finishedAt,
      'created_at': sendableText(session['created_at'], 'created_at', max: 64),
      'duration_minutes': sendableInt(
        session['duration_min'],
        'duration',
        min: 0,
      ),
      'split_label': sendableText(session['split_label'], 'split', max: 4096),
      'notes': sendableText(session['notes'], 'notes', max: 4096),
      'split_id': split == null ? null : sendableWireId(split, 'the split'),
      'original_split_id': original == null
          ? null
          : sendableWireId(original, 'the original split'),
      'selections': [
        for (final MapEntry(:key, :value) in selections.entries)
          {'id': key, 'selection': value},
      ],
      'sets': sets,
      if (legacy.isNotEmpty) 'legacy': legacy,
    };
    return SyncLocalBody(
      wireId: localId,
      body: body,
      deleted: session['deleted'] == 1,
      editedAt: await latestEdit(tx, [
        ('workout', localId, session['revision'] as int),
        for (final row in all)
          ('workoutSet', row['id'] as String, row['revision'] as int),
      ]),
    );
  }

  /// The body's `finish_time` of stored finish evidence, exactly.
  static Map<String, Object?>? _finishTime(Map<String, Object?>? evidence) {
    if (evidence == null) return null;
    const keys = {
      'format',
      'finished_at',
      'offset_minutes',
      'timezone',
      'elapsed_seconds',
    };
    final finished = evidence['finished_at'];
    final offset = evidence['offset_minutes'];
    final label = evidence['timezone'];
    final elapsed = evidence['elapsed_seconds'];
    if (!evidence.keys.every(keys.contains) ||
        evidence['format'] != _finishFormat ||
        finished is! String ||
        !offsetInstantPattern.hasMatch(finished) ||
        offset is! int ||
        offset < -1440 ||
        offset > 1440 ||
        (label != null && (label is! String || label.length > 64)) ||
        elapsed is! int ||
        elapsed < 0) {
      throw const UnsendableRecord('finish time evidence');
    }
    return {
      'finished_at': finished,
      'offset_minutes': offset,
      if (evidence.containsKey('timezone')) 'time_zone_label': label,
      'elapsed_seconds': elapsed,
    };
  }

  /// The stored evidence of a body's `finish_time`.
  static Map<String, Object?> _finishEvidence(Map<String, Object?> time) => {
    'format': _finishFormat,
    'finished_at': time['finished_at'],
    'offset_minutes': time['offset_minutes'],
    if (time.containsKey('time_zone_label'))
      'timezone': time['time_zone_label'],
    'elapsed_seconds': time['elapsed_seconds'],
  };

  @override
  SyncApplyRefused? check(Map<String, Object?> body) =>
      refusalOf(() => _parse(body));

  _WorkoutBody _parse(Map<String, Object?> body) {
    final object = bodyObject(
      body,
      _members,
      required: const {'format', 'version', 'date', 'selections', 'sets'},
    );
    bodyEnvelope(object, format, const {1});
    Map<String, Object?>? finishTime;
    if (object['finish_time'] != null) {
      finishTime = bodyObject(
        object['finish_time'],
        const {
          'finished_at',
          'offset_minutes',
          'time_zone_label',
          'elapsed_seconds',
        },
        required: const {'finished_at', 'offset_minutes', 'elapsed_seconds'},
      );
      bodyInstantOrNull(finishTime['finished_at']) ?? malformedBody();
      bodyInt(
        finishTime['offset_minutes'],
        nullable: false,
        min: -1440,
        max: 1440,
      );
      bodyText(finishTime['time_zone_label'], max: 64);
      bodyInt(finishTime['elapsed_seconds'], nullable: false, min: 0);
    }
    final selections = <String, CatalogSelectionEvidence>{};
    for (final value in bodyList(object['selections'])) {
      final entry = bodyObject(
        value,
        const {'id', 'selection'},
        required: const {'id', 'selection'},
      );
      final id = entry['id'];
      if (id is! String || !_selectionId.hasMatch(id)) malformedBody();
      if (selections.containsKey(id)) malformedBody();
      selections[id] = bodyWireSelection(entry['selection']);
    }
    final used = <String>{};
    final sets = <_SetBody>[];
    final seen = <String>{};
    for (final value in bodyList(object['sets'])) {
      final set = bodyObject(value, _setMembers, required: _setRequired);
      final id = bodyWireId(set['id']);
      if (!seen.add(id)) malformedBody();
      final exercise = bodyWireId(set['exercise_id']);
      final context = bodyWireIdOrNull(set['tracking_context_id']);
      final selectionId = set['selection_id'];
      CatalogSelectionEvidence? selection;
      Map<String, CatalogMetricEvidence>? metrics;
      final drops = bodyDrops(set['drops']);
      Map<String, Object?>? stored;
      if (selectionId != null) {
        if (selectionId is! String) malformedBody();
        selection = selections[selectionId] ?? malformedBody();
        used.add(selectionId);
        if (!set.containsKey('measurements') ||
            set.containsKey('stored_evidence') ||
            context == null ||
            selection.exerciseId != exercise ||
            selection.contextId != context) {
          malformedBody();
        }
        metrics = bodyMetrics(set['measurements']);
        try {
          CatalogSetEvidence(
            selection: selection,
            metrics: metrics,
            drops: drops,
          );
        } on Object {
          malformedBody();
        }
      } else {
        // Stored evidence holds its own drops.
        if (set.containsKey('measurements') ||
            drops.isNotEmpty ||
            !set.containsKey('stored_evidence')) {
          malformedBody();
        }
        stored = bodyOpaque(set['stored_evidence']);
      }
      sets.add(
        _SetBody(
          id: id,
          exercise: exercise,
          context: context,
          selection: selection,
          metrics: metrics,
          drops: drops,
          supersetId: bodySupersetId(set['superset_id']),
          stored: stored,
          fields: {
            'block_id': bodyWireId(set['block_id']),
            'set_number': bodyInt(set['set_number'], nullable: false, min: 1),
            'is_warmup': bodyBool(set['is_warmup'])! ? 1 : 0,
            'rir': bodyInt(set['rir']),
            'origin_slot_id': bodyWireIdOrNull(set['origin_split_item_id']),
            'origin_slot_revision': bodyInt(
              set['origin_split_item_revision'],
              min: 1,
            ),
            'created_at': bodyRecordedTime(set['created_at']),
            'updated_at': bodyRecordedTime(set['updated_at']),
            ...legacyColumns(set['legacy'], _setLegacy),
          },
        ),
      );
    }
    // A selection no set uses has no place in the store.
    if (used.length != selections.length) unknownBodyMembers();
    final duration = bodyInt(object['duration_minutes'], min: 0);
    return _WorkoutBody(
      finishTime: finishTime,
      fields: {
        'date': bodyCalendarDay(object['date']),
        'finished_at': bodyInstantOrNull(object['finished_at']),
        'created_at': bodyRecordedTime(object['created_at']),
        'duration_min': duration,
        'split_label': bodyText(object['split_label'], max: 4096),
        'notes': bodyText(object['notes'], max: 4096),
        'day_template_id': bodyWireIdOrNull(object['split_id']),
        'original_day_id': bodyWireIdOrNull(object['original_split_id']),
        ...legacyColumns(object['legacy'], _sessionLegacy),
      },
      sets: sets,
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
    final _WorkoutBody body;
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
    final sessionId = localId ?? record.wireId;
    final existing = await _row(tx, sessionId);
    // A finished workout the user resumed is not changed under the live
    // workout: the record waits until it is finished again (plan E8).
    if (existing != null && await activeDraftNames(tx, sessionId)) {
      return const SyncApplyRefused.localWork();
    }
    // Finish evidence is written once and never replaced: a different one
    // could not be kept.
    final finishTime = body.finishTime;
    final evidence = finishTime == null ? null : _finishEvidence(finishTime);
    final known = (await sync.finishTimes([sessionId]))[sessionId]?.evidence;
    if (evidence != null &&
        known != null &&
        canonicalJson(known, strict: false) !=
            canonicalJson(evidence, strict: false)) {
      return const SyncApplyRefused.unknownMembers();
    }

    // Every exercise and the split it names must be here first (E-A14).
    final names = CatalogLocalIds(tx.profileId);
    final exercises = <String, String>{};
    final missing = <SyncRecordRef>{};
    final split = body.fields['day_template_id'] as String?;
    if (split != null &&
        await tx.getOptional(
              'SELECT 1 FROM day_templates WHERE profile_id=? AND id=?',
              [tx.profileId, split],
            ) ==
            null) {
      missing.add(SyncRecordRef(SyncCollection.splits, split));
    }
    for (final set in body.sets) {
      if (exercises.containsKey(set.exercise)) continue;
      final local = await ids.local(tx, SyncCollection.exercises, set.exercise);
      if (local == null) {
        missing.add(SyncRecordRef(SyncCollection.exercises, set.exercise));
      } else {
        exercises[set.exercise] = local.id;
      }
    }
    if (missing.isNotEmpty) {
      return SyncApplyRefused.missingDependency(missing.toList());
    }

    // Everything is built and checked before the first write.
    final pins = <String, Object?>{};
    final selections = <CatalogSelectionEvidence>[];
    final rows = <_Row>[];
    final kept = <String>{};
    for (final set in body.sets) {
      final exercise = exercises[set.exercise]!;
      final ref = LocalRef(tx.profileId, RecordKind.workoutSet, set.id);
      final stored = await tx.record(ref);
      if (stored != null && stored['session_id'] != sessionId) {
        return const SyncApplyRefused.malformed();
      }
      final Object bytes;
      if (set.selection != null) {
        final CatalogSelectionEvidence selection;
        try {
          selection = names.selectionToLocal(set.selection!);
        } on BodyRefusal catch (refusal) {
          return refusal.refusal;
        }
        if (selection.exerciseId != exercise) {
          return const SyncApplyRefused.malformed();
        }
        final evidence = CatalogSetEvidence(
          selection: selection,
          metrics: set.metrics!,
          drops: set.drops,
        );
        pins[selection.digest] = selection.toJson();
        selections.add(selection);
        bytes = evidence.storedBytes;
      } else {
        bytes = localBytes(set.stored);
      }
      kept.add(set.id);
      rows.add((
        ref: ref,
        stored: stored,
        fields: {
          if (stored != null) ...projectionFields(stored),
          'session_id': sessionId,
          'exercise_id': exercise,
          'tracking_context_id': names.contextToLocal(exercise, set.context),
          'catalog_set_bytes': bytes,
          ...supersetsFields(stored, {'superset_id': set.supersetId}),
          ...set.fields,
        },
        deleted: false,
      ));
    }
    // A pin this store already holds under a digest must be intact, or the
    // pin write would refuse the whole transaction.
    if (pins.isNotEmpty) {
      final held = await tx.getAll(
        'SELECT pin_id FROM catalog_pins WHERE profile_id=? AND namespace=? AND pin_id IN (${List.filled(pins.length, '?').join(',')})',
        [tx.profileId, catalogSelectionPinNamespace, ...pins.keys],
      );
      final intact = await loadCatalogSelectionPins(tx, {
        for (final row in held) row['pin_id'] as String,
      });
      if (intact.length != held.length) {
        return const SyncApplyRefused.malformed();
      }
    }
    // A live set the body does not hold is no longer live.
    for (final stored in await tx.getAll(
      'SELECT * FROM sets WHERE profile_id=? AND session_id=? AND deleted=0',
      [tx.profileId, sessionId],
    )) {
      if (kept.contains(stored['id'])) continue;
      rows.add((
        ref: LocalRef(
          tx.profileId,
          RecordKind.workoutSet,
          stored['id'] as String,
        ),
        stored: stored,
        fields: projectionFields(stored),
        deleted: true,
      ));
    }
    final sessionFields = <String, Object?>{
      if (existing != null) ...projectionFields(existing),
      ...body.fields,
    };
    final changed =
        rowChanges(existing, sessionFields, record.deleted) ||
        rows.any((row) => rowChanges(row.stored, row.fields, row.deleted));
    final musclePins = await rebuiltPins(tx, selections, catalog);

    if (changed) {
      await writeCatalogSelectionPins(
        tx,
        pins.isEmpty ? null : pins,
        pins.keys.toSet(),
        createdAt: OperationInstant.now().text,
      );
      for (final row in rows) {
        await writeRowIfChanged(
          tx,
          row.ref,
          row.stored,
          row.fields,
          deleted: row.deleted,
        );
      }
      // The workout takes a new revision with every change of its sets, as
      // a local edit does; derived results are keyed by it.
      final revision = (await writeRowIfChanged(
        tx,
        LocalRef(tx.profileId, RecordKind.workout, sessionId),
        existing,
        sessionFields,
        deleted: record.deleted,
        force: true,
      ))!;
      if (!record.deleted && await _derivable(tx, sessionId)) {
        await writeCatalogDerivations(tx, sessionId, revision);
      }
    }
    await writePinRows(tx, musclePins);
    if (evidence != null && known == null) {
      await sync.recordFinishTime(FinishTimeEvidence(sessionId, evidence));
    }
    return SyncApplied(sessionId);
  }

  @override
  Future<void> hide(LocalTransaction tx, String localId) async {
    final row = await _row(tx, localId);
    if (row != null) await tombstone(tx, RecordKind.workout, row);
  }

  @override
  Future<bool> restoreOwn(String localId, List<SyncOwnRevision> rows) =>
      restoreOwnRows(
        store,
        LocalRef(store.profileId, RecordKind.workout, localId),
        (
          edit: LocalActionKind.workoutEdit,
          restore: LocalActionKind.workoutRestore,
        ),
        rows,
        bumpOwner: true,
        after: (tx, revision) async {
          final session = await tx.record(
            LocalRef(tx.profileId, RecordKind.workout, localId),
          );
          if (session == null || session['deleted'] == 1) return;
          if (await _derivable(tx, localId)) {
            await writeCatalogDerivations(tx, localId, revision);
          }
        },
      );

  /// Whether [writeCatalogDerivations] can run for [sessionId] without
  /// throwing: every live set it reads, those of the workout and those of
  /// other live workouts in the same tracking contexts (the load reference),
  /// holds evidence this store resolves. A downloaded set whose selection
  /// cannot be resolved (E-A30) makes that context's derivations unreadable
  /// here, as it does on the phone it came from; the workout is then kept
  /// without derived top and PR marks.
  static Future<bool> _derivable(LocalTransaction tx, String sessionId) async {
    final rows = await tx.getAll(
      'SELECT s.catalog_set_bytes FROM sets s JOIN sessions se ON se.profile_id=s.profile_id AND se.id=s.session_id '
      'WHERE s.profile_id=? AND s.deleted=0 AND (s.session_id=? OR (se.deleted=0 AND s.tracking_context_id IN '
      '(SELECT tracking_context_id FROM sets WHERE profile_id=? AND session_id=? AND deleted=0)))',
      [tx.profileId, sessionId, tx.profileId, sessionId],
    );
    final catalog = catalogSetResolver(tx);
    await catalog.resolve(rows.map((row) => row['catalog_set_bytes']));
    try {
      for (final row in rows) {
        final bytes = row['catalog_set_bytes'];
        if (bytes != null) catalog.decode(bytes as Object);
      }
      return true;
    } on Object {
      return false;
    }
  }
}

typedef _Row = ({
  LocalRef ref,
  Map<String, dynamic>? stored,
  Map<String, Object?> fields,
  bool deleted,
});

final class _SetBody {
  const _SetBody({
    required this.id,
    required this.exercise,
    required this.context,
    required this.selection,
    required this.metrics,
    required this.drops,
    required this.supersetId,
    required this.stored,
    required this.fields,
  });
  final String id, exercise;
  final String? context;
  final CatalogSelectionEvidence? selection;
  final Map<String, CatalogMetricEvidence>? metrics;
  final List<Map<String, CatalogMetricEvidence>> drops;
  final String? supersetId;
  final Map<String, Object?>? stored;
  final Map<String, Object?> fields;
}

final class _WorkoutBody {
  const _WorkoutBody({
    required this.finishTime,
    required this.fields,
    required this.sets,
  });
  final Map<String, Object?>? finishTime;
  final Map<String, Object?> fields;
  final List<_SetBody> sets;
}
