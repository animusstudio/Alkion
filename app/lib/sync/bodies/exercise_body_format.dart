// Pure Dart: no Flutter import (sync engine plan E1).

import '../../data/catalog_execution_repository.dart' show catalogRevisionLabel;
import '../../data/exercise_repository.dart' show projectionFields;
import '../../domain/catalog_execution.dart';
import '../../domain/evidence.dart' show localBytes;
import '../../domain/local_action.dart';
import '../../store/local_store.dart';
import '../engine/body_format.dart';
import '../engine/sync_api.dart' show SyncRecordRef;
import '../engine/sync_storage.dart';
import 'record_body_support.dart';

/// The columns of an exercise an older source recorded, which no screen
/// edits: carried in `legacy` when they hold anything but the value a body
/// without them stands for. `is_template` is 1 only on built-in template
/// rows, which never travel; a user's row holds 0 (or, from an older build,
/// NULL, which then travels).
const _exerciseLegacy = {
  'muscle_group': LegacyColumn.text(),
  'base_weight_kg': LegacyColumn.text(),
  'plate_step_kg': LegacyColumn.text(),
  'created_by': LegacyColumn.text(),
  'is_template': LegacyColumn.unsetFlag(),
};

const _defaults = {
  'rep_low': 'default_rep_low',
  'rep_high': 'default_rep_high',
  'warmup_sets': 'default_warmup_sets',
  'working_sets': 'default_working_sets',
  'rir_low': 'default_rir_low',
  'rir_high': 'default_rir_high',
  'rest_seconds': 'default_rest_seconds',
};

const _members = {
  'format',
  'version',
  'name',
  'slug',
  'equipment',
  'compound',
  'defaults',
  'created_at',
  'definition',
  'binding',
  'contexts',
  'legacy',
};

const _required = {
  'format',
  'version',
  'name',
  'definition',
  'binding',
  'contexts',
};

const _bindingMembers = {
  'id',
  'revision',
  'catalog_namespace',
  'family_id',
  'variant_id',
  'variant_revision',
  'bundle_digest',
  'label_policy',
  'stable_label',
  'measurement_profile',
};

const _contextMembers = {
  'id',
  'revision',
  'binding_id',
  'binding_revision',
  'label',
  'resistance_source',
  'load_convention',
  'selection',
};

/// The `exercises` collection, `alkion-exercise` version 1 (protocol 7.1):
/// one exercise with its catalog binding and its tracking contexts.
///
/// A catalog-bound exercise travels under the ID derived from its binding's
/// namespace and variant (protocol 6.7). The store keeps one binding per
/// namespace and variant (`UNIQUE(profile_id,catalog_namespace,variant_id)`)
/// and one per exercise (`UNIQUE(profile_id,exercise_id)`), so exactly one
/// local exercise speaks for a derived ID: the one whose binding names it,
/// live or deleted. A custom exercise travels under its local ID, which the
/// app made.
///
/// A downloaded record takes the local IDs the catalog repository gives the
/// same catalog records ([CatalogLocalIds]), so the picker finds it as the
/// profile's own. A context's revision label is the one its selection
/// quotes, kept as sent; a binding's label is its local revision.
final class ExerciseBodyFormat
    implements SyncBodyFormat<LocalTransaction>, SyncBodyComparison {
  ExerciseBodyFormat(this.store, {this.catalog});
  final LocalDatabase store;

  /// The bundled catalog, for the muscle pins a downloaded selection needs.
  final SyncCatalog? catalog;

  static const format = 'alkion-exercise';

  @override
  SyncCollection get collection => SyncCollection.exercises;

  @override
  SyncLocalKind get localKind => SyncLocalKind.exercise;

  Future<Map<String, dynamic>?> _row(LocalRead tx, String id) => tx.getOptional(
    'SELECT * FROM exercises WHERE profile_id=? AND id=?',
    [tx.profileId, id],
  );

  Future<Map<String, dynamic>?> _binding(
    LocalRead tx,
    String exercise,
  ) => tx.getOptional(
    'SELECT * FROM exercise_catalog_bindings WHERE profile_id=? AND exercise_id=?',
    [tx.profileId, exercise],
  );

  @override
  Future<String?> wireIdOf(LocalTransaction tx, String localId) async {
    final row = await _row(tx, localId);
    if (row == null || row['is_template'] == 1) return null;
    final binding = await _binding(tx, localId);
    if (binding == null) return isSyncWireId(localId) ? localId : null;
    return catalogExerciseWireId(
      binding['catalog_namespace'] as String,
      binding['variant_id'] as String,
    );
  }

  @override
  Future<String?> localIdFor(LocalTransaction tx, String wireId) async {
    for (final row in await tx.getAll(
      'SELECT b.exercise_id,b.catalog_namespace,b.variant_id FROM exercise_catalog_bindings b '
      'JOIN exercises e ON e.profile_id=b.profile_id AND e.id=b.exercise_id '
      'WHERE b.profile_id=? AND e.is_template IS NOT 1',
      [tx.profileId],
    )) {
      if (catalogExerciseWireId(
            row['catalog_namespace'] as String,
            row['variant_id'] as String,
          ) ==
          wireId) {
        return row['exercise_id'] as String;
      }
    }
    final row = await tx.getOptional(
      'SELECT e.id FROM exercises e WHERE e.profile_id=? AND e.id=? AND e.is_template IS NOT 1 '
      'AND NOT EXISTS (SELECT 1 FROM exercise_catalog_bindings b WHERE b.profile_id=e.profile_id AND b.exercise_id=e.id)',
      [tx.profileId, wireId],
    );
    return row?['id'] as String?;
  }

  /// `contexts` has no `order` part (protocol 6.2): compared by ID.
  @override
  Map<String, Object?> comparable(Map<String, Object?> body) {
    final contexts = entriesById(body['contexts']);
    return contexts == null ? body : {...body, 'contexts': contexts};
  }

  @override
  List<SyncRecordRef> referencesOf(Map<String, Object?> body) => const [];

  @override
  Future<SyncLocalBody?> read(
    LocalTransaction tx,
    SyncStorageReader sync,
    SyncIds<LocalTransaction> ids,
    String localId,
  ) async {
    final row = await _row(tx, localId);
    if (row == null || row['is_template'] == 1) return null;
    final binding = await _binding(tx, localId);
    final contexts = await tx.getAll(
      'SELECT * FROM exercise_tracking_contexts WHERE profile_id=? AND exercise_id=? ORDER BY id',
      [tx.profileId, localId],
    );
    final names = CatalogLocalIds(tx.profileId);
    final wireId = binding == null
        ? sendableWireId(localId, 'the exercise ID')
        : catalogExerciseWireId(
            binding['catalog_namespace'] as String,
            binding['variant_id'] as String,
          );
    Map<String, Object?>? bindingBody;
    if (binding != null) {
      if (binding['deleted'] == 1) {
        throw const UnsendableRecord('the binding is deleted');
      }
      bindingBody = {
        'id': 'binding',
        // The label selections use for it: its number on the phone that
        // wrote it, kept as sent on a phone that downloaded it.
        'revision': await catalogRevisionLabel(
          tx,
          RecordKind.catalogBinding,
          binding['id'] as String,
          binding['revision'] as int,
        ),
        'catalog_namespace': binding['catalog_namespace'],
        'family_id': binding['family_id'],
        'variant_id': binding['variant_id'],
        'variant_revision': binding['variant_revision'],
        'bundle_digest': binding['bundle_digest'],
        'label_policy': binding['label_policy'],
        'stable_label': binding['stable_label'],
        'measurement_profile': storedOpaque(
          binding['measurement_profile_bytes'],
          'the binding profile',
        ),
      };
    }
    final contextBodies = <Map<String, Object?>>[];
    for (final context in contexts) {
      if (context['deleted'] == 1) continue;
      final CatalogSelectionEvidence selection;
      try {
        selection = CatalogSelectionEvidence.fromJson(
          decodeCatalogBytes(context['execution_bytes'] as Object),
        );
      } on Object {
        throw const UnsendableRecord('a context selection is unreadable');
      }
      final bindingId = context['binding_id'] as String?;
      // The context's own selection names it, its exercise and its binding;
      // one that names others could not be rebuilt elsewhere.
      if (selection.exerciseId != localId ||
          selection.contextId != context['id'] ||
          selection.bindingId != bindingId ||
          (bindingId != null && bindingId != binding?['id'])) {
        throw const UnsendableRecord('a context selection names another');
      }
      contextBodies.add({
        'id': sendableWireId(
          names.contextToWire(localId, context['id'] as String),
          'a context ID',
        ),
        // The label its own selection quotes: the revision the context had
        // when its selection was written, kept as sent on a download.
        'revision': selection.contextRevision,
        'binding_id': bindingId == null ? null : 'binding',
        'binding_revision': context['binding_revision'],
        'label': sendableText(context['label'], 'a context label', max: 1024),
        'resistance_source': context['resistance_source'],
        'load_convention': context['load_convention'],
        'selection': names.selectionToWire(selection),
      });
    }
    // Contexts have no order of their own: they travel in ID order.
    contextBodies.sort(
      (a, b) => (a['id']! as String).compareTo(b['id']! as String),
    );
    final legacy = legacyOf(row, _exerciseLegacy, 'the exercise');
    final body = <String, Object?>{
      'format': format,
      'version': 1,
      'name':
          sendableText(row['name'], 'the name', min: 1, max: 1024) ??
          (throw const UnsendableRecord('the exercise has no name')),
      'slug': sendableText(row['slug'], 'the slug', max: 1200),
      'equipment': sendableText(row['equip'], 'the equipment', max: 4096),
      'compound': row['compound'] == null
          ? null
          : sendableBool(row['compound'], 'compound'),
      'defaults': {
        for (final MapEntry(key: member, value: column) in _defaults.entries)
          member: sendableInt(row[column], column),
      },
      'created_at': sendableText(row['created_at'], 'created_at', max: 64),
      'definition': storedOpaque(
        row['execution_definition_bytes'],
        'the definition',
      ),
      'binding': bindingBody,
      'contexts': contextBodies,
      if (legacy.isNotEmpty) 'legacy': legacy,
    };
    return SyncLocalBody(
      wireId: wireId,
      body: body,
      deleted: row['deleted'] == 1,
      editedAt: await latestEdit(tx, [
        ('exercise', localId, row['revision'] as int),
        if (binding != null)
          (
            'catalogBinding',
            binding['id'] as String,
            binding['revision'] as int,
          ),
        for (final context in contexts)
          (
            'trackingContext',
            context['id'] as String,
            context['revision'] as int,
          ),
      ]),
    );
  }

  @override
  SyncApplyRefused? check(Map<String, Object?> body) =>
      refusalOf(() => _parse(body));

  _ExerciseBody _parse(Map<String, Object?> body) {
    final object = bodyObject(body, _members, required: _required);
    bodyEnvelope(object, format, const {1});
    final defaults = object['defaults'] == null
        ? const <String, Object?>{}
        : bodyObject(object['defaults'], _defaults.keys.toSet());
    _BindingBody? binding;
    if (object['binding'] != null) {
      final b = bodyObject(
        object['binding'],
        _bindingMembers,
        required: _bindingMembers,
      );
      if (b['id'] != 'binding') malformedBody();
      binding = _BindingBody(
        // The revision label selections use for it; the receiving store
        // numbers its own revisions and records the label with the one it
        // writes.
        revision: bodyInt(b['revision'], nullable: false, min: 1)!,
        namespace: bodyText(b['catalog_namespace'], nullable: false, min: 1)!,
        family: bodyText(b['family_id'], nullable: false, min: 1)!,
        variant: bodyText(b['variant_id'], nullable: false, min: 1)!,
        variantRevision: bodyInt(
          b['variant_revision'],
          nullable: false,
          min: 1,
        )!,
        bundleDigest: bodyText(b['bundle_digest'], nullable: false, min: 1)!,
        labelPolicy: bodyText(b['label_policy'], nullable: false, min: 1)!,
        stableLabel: bodyText(b['stable_label'], nullable: false, min: 1)!,
        profile: bodyMeasurementProfile(b['measurement_profile']),
      );
    }
    final contexts = <_ContextBody>[];
    final seen = <String>{};
    for (final item in bodyList(object['contexts'])) {
      final c = bodyObject(item, _contextMembers, required: _contextMembers);
      final id = bodyWireId(c['id']);
      if (!seen.add(id)) malformedBody();
      final bindingId = c['binding_id'];
      if (bindingId != null && (bindingId != 'binding' || binding == null)) {
        malformedBody();
      }
      final bindingRevision = bodyInt(c['binding_revision'], min: 1);
      if ((bindingId == null) != (bindingRevision == null)) malformedBody();
      final selection = bodyWireSelection(c['selection']);
      final revision = bodyInt(c['revision'], nullable: false, min: 1)!;
      // A context's revision and binding are its selection's: the store
      // keeps them once, so a body where they differ could not come back.
      if (selection.contextId != id ||
          selection.contextRevision != revision ||
          selection.bindingId != bindingId) {
        malformedBody();
      }
      contexts.add(
        _ContextBody(
          id: id,
          revision: revision,
          bindingRevision: bindingRevision,
          label: bodyText(c['label'], nullable: false, max: 1024)!,
          resistanceSource: bodyText(
            c['resistance_source'],
            nullable: false,
            min: 1,
          )!,
          loadConvention: bodyText(
            c['load_convention'],
            nullable: false,
            min: 1,
          )!,
          selection: selection,
        ),
      );
    }
    return _ExerciseBody(
      name: bodyText(object['name'], nullable: false, min: 1, max: 1024)!,
      slug: bodyText(object['slug'], max: 1200),
      equipment: bodyText(object['equipment'], max: 4096),
      compound: bodyBool(object['compound'], nullable: true),
      defaults: {
        for (final MapEntry(key: member, value: column) in _defaults.entries)
          column: bodyInt(defaults[member]),
      },
      createdAt: bodyRecordedTime(object['created_at']),
      definition: bodyDefinition(object['definition']),
      binding: binding,
      contexts: contexts,
      legacy: legacyColumns(object['legacy'], _exerciseLegacy),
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
    final _ExerciseBody body;
    try {
      body = _parse(record.body);
    } on BodyRefusal catch (refusal) {
      return refusal.refusal;
    } on Object {
      return const SyncApplyRefused.malformed();
    }
    final names = CatalogLocalIds(tx.profileId);
    final binding = body.binding;
    // The record ID must be the one the body's identity gives, and every
    // context's selection must name it.
    if (binding != null &&
        catalogExerciseWireId(binding.namespace, binding.variant) !=
            record.wireId) {
      return const SyncApplyRefused.malformed();
    }
    if (!isSyncWireId(record.wireId) ||
        body.contexts.any((c) => c.selection.exerciseId != record.wireId)) {
      return const SyncApplyRefused.malformed();
    }
    final exercise =
        localId ??
        (binding == null
            ? record.wireId
            : names.exercise(binding.namespace, binding.variant));
    final existing = await _row(tx, exercise);
    if (existing != null && existing['is_template'] == 1) {
      return const SyncApplyRefused.malformed();
    }
    final existingBinding = await _binding(tx, exercise);
    if (existing != null && (existingBinding == null) != (binding == null)) {
      return const SyncApplyRefused.malformed();
    }
    if (existingBinding != null &&
        (existingBinding['catalog_namespace'] != binding!.namespace ||
            existingBinding['variant_id'] != binding.variant)) {
      return const SyncApplyRefused.malformed();
    }
    // A workout in progress that uses the exercise is never changed under
    // it: the record waits until the workout ends (plan E8).
    if (existing != null &&
        !record.rehearsal &&
        await activeDraftNames(tx, exercise)) {
      return const SyncApplyRefused.localWork();
    }
    final bindingId = binding == null
        ? null
        : existingBinding?['id'] as String? ??
              names.binding(binding.namespace, binding.variant);
    if (binding != null && existingBinding == null) {
      // The binding's ID or its namespace and variant held by another
      // exercise would break a unique key.
      final taken = await tx.getOptional(
        'SELECT 1 FROM exercise_catalog_bindings WHERE profile_id=? AND (id=? OR (catalog_namespace=? AND variant_id=?))',
        [tx.profileId, bindingId, binding.namespace, binding.variant],
      );
      if (taken != null) return const SyncApplyRefused.malformed();
    }

    // Everything is built and checked before the first write.
    final rows = <_Row>[
      (
        ref: LocalRef(tx.profileId, RecordKind.exercise, exercise),
        stored: existing,
        fields: {
          if (existing != null) ...projectionFields(existing),
          'name': body.name,
          'slug': body.slug,
          'equip': body.equipment,
          'compound': body.compound == null ? null : (body.compound! ? 1 : 0),
          ...body.defaults,
          'created_at': body.createdAt,
          'execution_definition_bytes': localBytes(body.definition),
          ...body.legacy,
        },
        deleted: record.deleted,
        label: null,
        force: false,
      ),
    ];
    if (binding != null) {
      rows.add((
        ref: LocalRef(tx.profileId, RecordKind.catalogBinding, bindingId!),
        stored: existingBinding,
        fields: {
          if (existingBinding != null) ...projectionFields(existingBinding),
          'exercise_id': exercise,
          'catalog_namespace': binding.namespace,
          'family_id': binding.family,
          'variant_id': binding.variant,
          'variant_revision': binding.variantRevision,
          'bundle_digest': binding.bundleDigest,
          'label_policy': binding.labelPolicy,
          'stable_label': binding.stableLabel,
          'measurement_profile_bytes': localBytes(binding.profile.toJson()),
        },
        deleted: false,
        label: binding.revision,
        // A new label for the same fields is still the server's revision.
        force:
            existingBinding != null &&
            await catalogRevisionLabel(
                  tx,
                  RecordKind.catalogBinding,
                  bindingId,
                  existingBinding['revision'] as int,
                ) !=
                binding.revision,
      ));
    }
    final kept = <String>{};
    final selections = <CatalogSelectionEvidence>[];
    for (final context in body.contexts) {
      final id = names.contextToLocal(exercise, context.id)!;
      kept.add(id);
      final ref = LocalRef(tx.profileId, RecordKind.trackingContext, id);
      final stored = await tx.record(ref);
      if (stored != null && stored['exercise_id'] != exercise) {
        return const SyncApplyRefused.malformed();
      }
      final CatalogSelectionEvidence selection;
      try {
        selection = names.selectionToLocal(context.selection);
      } on BodyRefusal catch (refusal) {
        return refusal.refusal;
      }
      // A context's selection names this exercise, as the split and workout
      // formats require of theirs.
      if (selection.exerciseId != exercise) {
        return const SyncApplyRefused.malformed();
      }
      rows.add((
        ref: ref,
        stored: stored,
        fields: {
          if (stored != null) ...projectionFields(stored),
          'exercise_id': exercise,
          'binding_id': context.bindingRevision == null ? null : bindingId,
          'binding_revision': context.bindingRevision,
          'label': context.label,
          'resistance_source': context.resistanceSource,
          'load_convention': context.loadConvention,
          'execution_bytes': localBytes(selection.toJson()),
        },
        deleted: false,
        label: context.revision,
        force: false,
      ));
      selections.add(selection);
    }
    // A live context the body does not hold is no longer live.
    for (final stored in await tx.getAll(
      'SELECT * FROM exercise_tracking_contexts WHERE profile_id=? AND exercise_id=? AND deleted=0',
      [tx.profileId, exercise],
    )) {
      if (kept.contains(stored['id'])) continue;
      rows.add((
        ref: LocalRef(
          tx.profileId,
          RecordKind.trackingContext,
          stored['id'] as String,
        ),
        stored: stored,
        fields: projectionFields(stored),
        deleted: true,
        label: null,
        force: false,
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
        force: row.force,
        label: row.label,
      );
    }
    await writePinRows(tx, pins);
    return SyncApplied(exercise);
  }

  @override
  Future<void> hide(LocalTransaction tx, String localId) async {
    final row = await _row(tx, localId);
    if (row != null) await tombstone(tx, RecordKind.exercise, row);
  }

  @override
  Future<SyncReturnOutcome> returnRows(
    String localId,
    List<SyncRowReturn> rows,
  ) => returnRecordRows(
    store,
    LocalRef(store.profileId, RecordKind.exercise, localId),
    (
      edit: LocalActionKind.definitionEdit,
      restore: LocalActionKind.definitionRestore,
    ),
    rows,
  );
}

typedef _Row = ({
  LocalRef ref,
  Map<String, dynamic>? stored,
  Map<String, Object?> fields,
  bool deleted,
  int? label,
  bool force,
});

final class _BindingBody {
  const _BindingBody({
    required this.revision,
    required this.namespace,
    required this.family,
    required this.variant,
    required this.variantRevision,
    required this.bundleDigest,
    required this.labelPolicy,
    required this.stableLabel,
    required this.profile,
  });
  final int revision, variantRevision;
  final String namespace, family, variant, bundleDigest;
  final String labelPolicy, stableLabel;
  final CatalogMeasurementProfileEvidence profile;
}

final class _ContextBody {
  const _ContextBody({
    required this.id,
    required this.revision,
    required this.bindingRevision,
    required this.label,
    required this.resistanceSource,
    required this.loadConvention,
    required this.selection,
  });
  final String id, label, resistanceSource, loadConvention;
  final int revision;
  final int? bindingRevision;
  final CatalogSelectionEvidence selection;
}

final class _ExerciseBody {
  const _ExerciseBody({
    required this.name,
    required this.slug,
    required this.equipment,
    required this.compound,
    required this.defaults,
    required this.createdAt,
    required this.definition,
    required this.binding,
    required this.contexts,
    required this.legacy,
  });
  final String name;
  final String? slug, equipment, createdAt;
  final bool? compound;
  final Map<String, Object?> defaults, definition, legacy;
  final _BindingBody? binding;
  final List<_ContextBody> contexts;
}
