import 'dart:typed_data';

import 'package:alkion/data/catalog_execution_repository.dart'
    show catalogSetResolverFor;
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/domain/evidence.dart';
import 'package:alkion/domain/local_action.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/store/local_store.dart';

// Synthetic catalog data under caller-chosen ids, for fixtures that must stay
// catalog-only (spec D1) to reopen: a custom execution definition on the
// definition row, the tracking context its selection pins, and catalog set
// evidence. Needs a catalog-execution schema (version 5 or later).

/// The custom selection pinned for [exerciseId]'s synthetic context. Its
/// [label] is the name the app shows for it (`Synthetic <id>` by default).
/// With [externalLoad] its load is an external reported mass (a barbell's),
/// so its sets count toward volume and load progression; by default the
/// resistance is unknown, as for a custom exercise.
CatalogSelectionEvidence syntheticSelection(
  String exerciseId, {
  String profile = 'load_reps',
  String? label,
  bool externalLoad = false,
}) => CatalogSelectionEvidence(
  exerciseId: exerciseId,
  contextId: '$exerciseId-context',
  contextRevision: 1,
  profile: CatalogMeasurementProfileEvidence.forKey(profile),
  displayLabel: label ?? 'Synthetic $exerciseId',
  resistanceSource: externalLoad ? 'external' : 'unknown',
  loadConvention: externalLoad ? 'reported_mass' : 'unknown',
);

/// Execution definition bytes for a definition row's
/// `execution_definition_bytes`.
Uint8List syntheticDefinitionBytes(
  String exerciseId, {
  String profile = 'load_reps',
  String? label,
}) => localBytes(
  CatalogExecutionDefinition(
    profile: CatalogMeasurementProfileEvidence.forKey(profile),
    displayLabel: label ?? 'Synthetic $exerciseId',
  ).toJson(),
);

/// Writes the tracking context [syntheticSelection] pins, as a stored row
/// (revision 1, no domain action), so the selection validates.
Future<void> seedSyntheticContext(
  LocalDatabase db,
  String exerciseId, {
  String profile = 'load_reps',
  String? label,
  bool externalLoad = false,
}) => db.writeTransaction(
  (tx) => putSyntheticContext(
    tx,
    exerciseId,
    profile: profile,
    label: label,
    externalLoad: externalLoad,
  ),
);

/// [seedSyntheticContext] inside the caller's transaction [tx].
Future<void> putSyntheticContext(
  LocalTransaction tx,
  String exerciseId, {
  String profile = 'load_reps',
  String? label,
  bool externalLoad = false,
}) async {
  final selection = syntheticSelection(
    exerciseId,
    profile: profile,
    label: label,
    externalLoad: externalLoad,
  );
  final ref = LocalRef(
    tx.profileId,
    RecordKind.trackingContext,
    selection.contextId,
  );
  final fields = <String, Object?>{
    'exercise_id': exerciseId,
    'label': selection.displayLabel,
    'resistance_source': selection.resistanceSource,
    'load_convention': selection.loadConvention,
    'execution_bytes': localBytes(selection.toJson()),
  };
  final revision = await tx.writeRevision(
    ref,
    localBytes(fields),
    layer: 'sourceSelection',
  );
  await tx.putRecord(ref, revision, fields);
}

/// The label of [exerciseId]'s stored synthetic context, or null when none
/// is stored: pass it to [syntheticSlotFields] so a slot pins the selection
/// its context holds.
Future<String?> syntheticContextLabel(
  LocalDatabase db,
  String exerciseId,
) async {
  final row = await db.getOptional(
    'SELECT execution_bytes FROM exercise_tracking_contexts WHERE id = ?',
    [syntheticSelection(exerciseId).contextId],
  );
  return row == null
      ? null
      : CatalogSelectionEvidence.fromJson(
          decodeCatalogBytes(row['execution_bytes'] as Object),
        ).displayLabel;
}

/// Catalog slot fields pinning [exerciseId]'s synthetic selection, with
/// optional [targets] (metric → exact text).
Map<String, Object?> syntheticSlotFields(
  String exerciseId, {
  Map<String, String> targets = const {},
  String? label,
}) {
  final selection = syntheticSelection(exerciseId, label: label);
  return {
    'tracking_context_id': selection.contextId,
    'catalog_selection_bytes': localBytes(selection.toJson()),
    if (targets.isNotEmpty)
      'catalog_targets_bytes': localBytes(
        catalogTargetsJson({
          for (final MapEntry(key: metric, value: text) in targets.entries)
            metric: CatalogMetricEvidence.fromInput(
              text,
              metric: metric,
              unit: CatalogMetricEvidence.defaultUnit(metric),
            ),
        }),
      ),
  };
}

/// Catalog set evidence of load and repetitions, exactly as typed, under
/// [selection] ([exerciseId]'s [syntheticSelection] by default).
CatalogSetEvidence syntheticSetEvidence(
  String exerciseId,
  String load,
  String reps, {
  CatalogSelectionEvidence? selection,
}) => CatalogSetEvidence(
  selection: selection ?? syntheticSelection(exerciseId),
  metrics: {
    'reported_load': CatalogMetricEvidence.fromInput(
      load,
      metric: 'reported_load',
      unit: 'kg',
    ),
    'repetitions': CatalogMetricEvidence.fromInput(
      reps,
      metric: 'repetitions',
      unit: 'count',
    ),
  },
);

/// A live-workout set of [load] kg × [reps] in [selection]'s context, held
/// as the live workout holds a catalog set: no weight of its own, only the
/// typed evidence ([syntheticSetEvidence]).
SetState syntheticLiveSet(
  String id,
  CatalogSelectionEvidence selection, {
  String load = '20',
  String reps = '5',
  int? rir,
  bool warmup = false,
  bool done = false,
}) => SetState(
  id: id,
  weightKg: 0,
  reps: 0,
  rir: rir,
  isWarmup: warmup,
  done: done,
  catalog: syntheticSetEvidence(
    selection.exerciseId,
    load,
    reps,
    selection: selection,
  ),
)..weightUnavailable = true;

/// The load of [set]'s catalog evidence, exactly as typed.
Object? syntheticLoadOf(SetState set) =>
    set.catalog?.metrics['reported_load']?.raw;

/// Catalog set columns for a stored set row of [exerciseId].
Map<String, Object?> syntheticSetFields(
  String exerciseId,
  String load,
  String reps, {
  String blockId = 'synthetic-block',
}) => {
  'tracking_context_id': syntheticSelection(exerciseId).contextId,
  'block_id': blockId,
  'catalog_set_bytes': localBytes(
    syntheticSetEvidence(exerciseId, load, reps).toJson(),
  ),
};

/// [data] (table → rows, as `seedStoredRows` takes) with every definition,
/// slot and set as synthetic catalog rows, keeping each stored field: a
/// definition carries an execution definition, a slot its definition's
/// selection, a set its catalog evidence of the stored `weight_kg`/`reps`
/// text. Seed the pinned contexts with [seedSyntheticContexts].
Map<String, Object?> catalogStoredRows(Map<String, Object?> data) => {
  for (final MapEntry(:key, :value) in data.entries)
    key: switch (key) {
      'exercises' => [
        for (final row in (value as List).cast<Map>())
          {
            ...row,
            'execution_definition_bytes': syntheticDefinitionBytes(
              row['id'] as String,
            ),
          },
      ],
      'day_template_items' => [
        for (final row in (value as List).cast<Map>())
          {...row, ...syntheticSlotFields(row['exercise_id'] as String)},
      ],
      'sets' => [
        for (final row in (value as List).cast<Map>())
          {
            ...row,
            ...syntheticSetFields(
              row['exercise_id'] as String,
              '${row['weight_kg'] ?? ''}',
              '${row['reps'] ?? ''}',
            ),
          },
      ],
      _ => value,
    },
};

/// The tracking contexts [catalogStoredRows] definitions pin.
Future<void> seedSyntheticContexts(
  LocalDatabase db,
  Map<String, Object?> data,
) async {
  for (final row in (data['exercises'] as List? ?? const []).cast<Map>()) {
    await seedSyntheticContext(db, row['id'] as String);
  }
}

/// The stored set evidence [stored] (a `catalog_set_bytes` value) read from
/// [db] as the app reads it: through a resolver, so a version 2 row resolves
/// its selection from [db]'s selection pins.
Future<CatalogSetEvidence> storedCatalogSet(
  LocalDatabase db,
  Object stored,
) async {
  final catalog = catalogSetResolverFor(db);
  await catalog.resolve([stored]);
  return catalog.decode(stored);
}
