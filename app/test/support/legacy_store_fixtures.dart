import 'dart:convert';
import 'dart:io';

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/data/bodyweight_repository.dart';
import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/day_template_repository.dart';
import 'package:alkion/data/exercise_repository.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/data/progress_repository.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/data/stats_repository.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/recovery/backup.dart' show readCoveredState;
import 'package:alkion/store/local_store.dart';
import 'package:alkion/store/schema.dart';
import 'package:crypto/crypto.dart';

import '../catalog/catalog_fixture.dart';

/// The production migration chain cut at [version] (1–8).
SchemaRegistry schemaRegistryAt(int version) => SchemaRegistry(
  forward: remoteRecoverySchemaRegistry().migrations.sublist(1, version),
);

/// SHA-256 of a store's main file and each present sidecar.
Map<String, String> storeArtifacts(String path) => {
  for (final suffix in ['', '-wal', '-shm', '-journal'])
    if (File('$path$suffix').existsSync())
      suffix: sha256.convert(File('$path$suffix').readAsBytesSync()).toString(),
};

/// Every covered table's canonical digest, read by the backup's covered-state
/// reader (independent of the store's own migration check).
Future<Map<String, String>> coveredTableDigests(LocalStore store) async {
  final state = await readCoveredState(store.getAll);
  return {
    for (final table in state.tables.keys) table: state.tableDigest(table),
  };
}

/// The recorded migration history, without its apply times.
Future<List<(int, String)>> migrationHistory(LocalStore store) async => [
  for (final row in await store.getAll(
    'SELECT version,digest FROM schema_migrations ORDER BY version',
  ))
    (row['version'] as int, row['digest'] as String),
];

Future<List<String>> compatViews(LocalStore store) async => [
  for (final row in await store.getAll(
    "SELECT name FROM sqlite_master WHERE type='view' ORDER BY name",
  ))
    row['name'] as String,
];

/// What [seedCleanCatalogProfile] wrote.
typedef CleanCatalogProfile = ({
  CatalogOwnedSelection catalog,
  CatalogOwnedSelection custom,
  List<String> workouts,
});

CatalogSetEvidence _set(
  CatalogSelectionEvidence selection,
  String load,
  String reps,
) => CatalogSetEvidence(
  selection: selection,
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

/// A clean catalog-only profile written through the production repositories:
/// a catalog and a custom definition, a catalog day, catalog workouts with
/// their catalog-load derived results and finished-recovery snapshots, a
/// bodyweight log, and tombstones (a deleted custom definition and a deleted
/// workout). Nothing here is a spec D1 marker.
Future<CleanCatalogProfile> seedCleanCatalogProfile(LocalStore store) async {
  final bundle = CatalogBundle.fromJsonString(jsonEncode(syntheticCatalog()));
  final repo = CatalogExecutionRepository.local(store);
  final variant = bundle.variants.values.firstWhere(
    (v) => v.measurementProfileKey == 'load_reps',
  );
  final catalog = await repo.commitPrepared(
    await repo.prepareSelection(
      bundle: bundle,
      variantId: variant.id,
      displayLabel: 'Synthetic catalog press',
      resistanceSource: 'external',
      loadConvention: 'reported_mass',
    ),
  );
  Future<CatalogOwnedSelection> custom(String name) async =>
      repo.commitPrepared(
        await repo.prepareSelection(
          displayLabel: name,
          customId: 'custom-$name',
          profile: CatalogMeasurementProfileEvidence.forKey('load_reps'),
        ),
      );
  final kept = await custom('Synthetic custom row');
  final retired = await custom('Synthetic retired row');
  await ExerciseRepository.local(store).deleteExercise(
    retired.exercise.id,
    removeFromDays: false,
    observedRevision: retired.exercise.localRevision,
  );
  await DayTemplateRepository.local(store).saveDay(
    draft: DayDraft(
      name: 'Synthetic catalog day',
      slots: [
        SlotDraft(
          exerciseId: catalog.exercise.id,
          workSets: 2,
          warmupSets: 1,
          catalog: catalog.selection,
          catalogTargets: {
            'repetitions': CatalogMetricEvidence.fromInput(
              '8',
              metric: 'repetitions',
              unit: 'count',
            ),
          },
        ),
      ],
    ),
  );
  await BodyweightRepository.local(
    store,
  ).logBodyweight(dateIso: '2026-11-24', kg: 81.25);

  Future<void> finish(
    String id,
    String date,
    List<(CatalogSelectionEvidence, bool, String, String)> sets,
  ) async {
    final draft = await store.getOptional(
      "SELECT revision FROM local_state WHERE state_kind='draft' AND state_key='active'",
    );
    final draftJson = {
      'draftId': id,
      'blocks': [
        for (final selection in {for (final s in sets) s.$1})
          {
            'exerciseId': selection.exerciseId,
            'catalogSelection': selection.toJson(),
          },
      ],
    };
    final revision = await commitWorkflowState(
      store,
      PreparedWorkflowState(store, draftJson, {
        'draftId': id,
        'restStart': null,
        'restTotal': 0,
      }, draft?['revision'] as int? ?? 0),
    );
    final workouts = WorkoutRepository.local(store);
    await workouts.commitPrepared(
      workouts.prepareFinish(
        write: SessionWrite(
          id: id,
          dateIso: date,
          splitLabel: 'Synthetic catalog day',
          durationMin: 30,
          sets: [
            for (var i = 0; i < sets.length; i++)
              SetWrite(
                id: '$id-set-$i',
                exerciseId: sets[i].$1.exerciseId,
                setNumber: i + 1,
                weightKg: null,
                reps: 0,
                rir: sets[i].$2 ? null : 2,
                isWarmup: sets[i].$2,
                catalog: _set(sets[i].$1, sets[i].$3, sets[i].$4),
                blockId: '$id-block-${sets[i].$1.exerciseId}',
              ),
          ],
        ),
        baseRevision: 0,
        setBases: {},
        recovery: {'sessionId': id, 'sessionDate': date, 'draft': draftJson},
        draftRevision: revision,
        draftId: id,
      ),
    );
  }

  final c = catalog.selection, k = kept.selection;
  await finish('catalog-w1', '2026-11-24', [
    (c, true, '40', '8'),
    (c, false, '60', '8'),
    (c, false, '62.5', '6'),
    (k, false, '20', '12'),
  ]);
  await finish('catalog-w2', '2026-11-25', [
    (c, false, '65', '5'),
    (k, false, '22.5', '10'),
  ]);
  await finish('catalog-w3', '2026-11-26', [(c, false, '50', '10')]);
  await SessionRepository.local(
    store,
  ).deleteSession('catalog-w3', observedRevision: 1);
  return (
    catalog: catalog,
    custom: kept,
    // catalog-w3 is the deleted workout; History reads only live ones.
    workouts: const ['catalog-w1', 'catalog-w2'],
  );
}

Map<String, Object?> _evidence(Map<String, CatalogMetricEvidence>? metrics) => {
  for (final e in (metrics ?? const {}).entries) e.key: e.value.toJson(),
};

/// Sessions, stats, progress and catalog top/PR as the screens read them,
/// through the repositories, in a comparable form.
Future<Map<String, Object?>> catalogReadBack(
  LocalStore store,
  CleanCatalogProfile seeded,
) async {
  final sessions = SessionRepository.local(store);
  final stats = StatsRepository.local(store);
  final progress = ProgressRepository.local(store);
  final week = DateTime(2026, 11, 23);
  return {
    'history': [
      for (final row in await sessions.watchSessionStats().first)
        [
          row.id,
          row.date,
          row.localRevision,
          row.splitLabel,
          row.durationMin,
          row.exerciseCount,
          row.prCount,
          row.tonnageKg,
          row.orderUncertain,
        ],
    ],
    'recent': [
      for (final row in await sessions.watchRecentSessions().first)
        [row.id, row.date, row.localRevision, row.dayTemplateId],
    ],
    'sets': {
      for (final id in seeded.workouts)
        id: [
          for (final set in await sessions.setsForSession(id))
            [
              set.id,
              set.exerciseId,
              set.setNumber,
              set.rir,
              set.isWarmup,
              set.isTopSet,
              set.isPr,
              set.catalog?.toJson(),
            ],
        ],
    },
    'stats': [
      await stats.watchSetsThisWeek(weekStart: week).first,
      await stats.watchSetsLastWeek(weekStart: week).first,
      await stats.watchPrsThisWeek(weekStart: week).first,
      await stats.watchTrainingSummary().first,
      await stats.watchDateCoverage().first,
      await stats.watchLatestPrDate().first,
      await stats.lastTrainedExerciseId(),
    ].map((value) => '$value').toList(),
    'progress': {
      for (final owned in [seeded.catalog, seeded.custom])
        owned.exercise.id: [
          for (final point
              in await progress.watchCatalogSeriesFor(owned.selection).first)
            [
              point.date,
              point.topWeightKg,
              point.topReps,
              point.isPr,
              point.volumeKg,
              point.topAvailable,
            ],
        ],
    },
    'top': {
      for (final owned in [seeded.catalog, seeded.custom])
        owned.exercise.id: await sessions
            .catalogLoadReference(owned.selection)
            .then(
              (r) => [
                '${r.last}',
                r.bestKg,
                _evidence(r.lastMetrics),
                _evidence(r.bestMetrics),
              ],
            ),
    },
  };
}
