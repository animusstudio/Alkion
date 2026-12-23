import 'package:alkion/data/muscle_target_repository.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/settings/bodyweight_goal.dart';
import 'package:alkion/settings/settings_service.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/units/unit_service.dart';

import 'legacy_store_fixtures.dart';

// Synthetic profiles for the sync engine's storage (plan C1): the clean
// catalog profile with a goal, saved settings and finishes that carry
// finish-time evidence, written through the production repositories.

/// The finish-time evidence the live workout stores for a fresh finish.
Map<String, Object?> finishTimeEvidence(String finishedAt, int offset) => {
  'format': 'alkion-native-finish-time/1',
  'finished_at': finishedAt,
  'offset_minutes': offset,
  'timezone': offset == 0 ? 'UTC' : 'CET',
  'elapsed_seconds': 1800,
};

/// Finishes the catalog workout [id] on [date] with one working set of
/// [selection], or one per entry of [loads] (set IDs [setIds] when given),
/// storing [evidence] with the finish when given.
Future<void> finishWorkout(
  LocalStore store,
  String id,
  String date,
  CatalogSelectionEvidence selection, {
  Map<String, Object?>? evidence,
  String load = '60',
  List<String>? loads,
  List<String>? setIds,
}) async {
  final draft = await store.getOptional(
    "SELECT revision FROM local_state WHERE state_kind='draft' AND state_key='active'",
  );
  final draftJson = {
    'draftId': id,
    'blocks': [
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
          for (final (i, load) in (loads ?? [load]).indexed)
            SetWrite(
              id: setIds?[i] ?? '$id-set-$i',
              exerciseId: selection.exerciseId,
              setNumber: i + 1,
              weightKg: null,
              reps: 0,
              rir: 2,
              isWarmup: false,
              catalog: CatalogSetEvidence(
                selection: selection,
                metrics: {
                  'reported_load': CatalogMetricEvidence.fromInput(
                    load,
                    metric: 'reported_load',
                    unit: 'kg',
                  ),
                  'repetitions': CatalogMetricEvidence.fromInput(
                    '8',
                    metric: 'repetitions',
                    unit: 'count',
                  ),
                },
              ),
              blockId: '$id-block',
            ),
        ],
      ),
      baseRevision: 0,
      setBases: {},
      recovery: {'sessionId': id, 'sessionDate': date, 'draft': draftJson},
      draftRevision: revision,
      draftId: id,
      finishTimeEvidence: evidence,
    ),
  );
}

/// What [seedSyncProfile] wrote.
typedef SyncProfile = ({CleanCatalogProfile clean, List<String> timed});

/// The clean catalog profile plus a goal, every synced setting and a
/// device-only one saved, and two finishes with finish-time evidence.
Future<SyncProfile> seedSyncProfile(LocalStore store) async {
  final clean = await seedCleanCatalogProfile(store);
  await MuscleTargetRepository.local(store).setTarget(
    muscle: 'synthetic-muscle',
    sets: 12,
    userId: 'local',
    existing: null,
  );
  final settings = SettingsService.local(store);
  await settings.load();
  await settings.setProfileName('Sÿnthetic "athlete"');
  await settings.setAccent(accents[1]);
  await settings.setBodyweightGoal(BodyweightGoal.cut);
  await settings.setNotificationsExplained();
  await settings.flushPersistence();
  final units = UnitService.local(store);
  await units.load();
  await units.setUnit(Unit.lb);
  await units.flushPersistence();
  await finishWorkout(
    store,
    'timed-w1',
    '2026-11-27',
    clean.catalog.selection,
    evidence: finishTimeEvidence('2026-11-27T18:30:00.000+01:00', 60),
  );
  await finishWorkout(
    store,
    'timed-w2',
    '2026-11-28',
    clean.custom.selection,
    evidence: finishTimeEvidence('2026-11-28T07:05:00.000Z', 0),
  );
  return (clean: clean, timed: const ['timed-w1', 'timed-w2']);
}
