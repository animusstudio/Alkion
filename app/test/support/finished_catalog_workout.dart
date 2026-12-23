import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/domain/local_action.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/util/dates.dart';

/// The values of one set or drop, exactly as typed.
Map<String, CatalogMetricEvidence> loadAndReps(
  String load,
  String reps, {
  String unit = 'kg',
}) => {
  'reported_load': CatalogMetricEvidence.fromInput(
    load,
    metric: 'reported_load',
    unit: unit,
  ),
  'repetitions': CatalogMetricEvidence.fromInput(
    reps,
    metric: 'repetitions',
    unit: 'count',
  ),
};

/// One finished catalog workout through the production finish: [sets] are
/// (exercise, load, reps, warm-up). [drops] gives the drops of a set by its
/// index, [supersets] the superset ID of an exercise by its ID.
Future<void> finishCatalogWorkout(
  LocalDatabase d,
  String id,
  DateTime day,
  List<(CatalogOwnedSelection, String, String, bool)> sets, {
  Map<int, List<(String, String)>> drops = const {},
  Map<String, String> supersets = const {},
}) async {
  final executions = CatalogExecutionRepository.local(d);
  final dependencies = <String, OperationDependency>{};
  final writes = <SetWrite>[];
  for (final (owned, load, reps, warmup) in sets) {
    for (final dependency in await executions.dependenciesForSelection(
      owned.selection,
    )) {
      dependencies[dependency.operationId] = dependency;
    }
    writes.add(
      SetWrite(
        id: '$id-${writes.length}',
        exerciseId: owned.selection.exerciseId,
        setNumber: writes.length + 1,
        weightKg: null,
        reps: 0,
        rir: warmup ? null : 2,
        isWarmup: warmup,
        blockId: '$id-${owned.selection.exerciseId}',
        supersetId: supersets[owned.selection.exerciseId],
        catalog: CatalogSetEvidence(
          selection: owned.selection,
          metrics: loadAndReps(load, reps),
          drops: [
            for (final (load, reps)
                in drops[writes.length] ?? const <(String, String)>[])
              loadAndReps(load, reps),
          ],
        ),
      ),
    );
  }
  final writer = WorkoutRepository.local(d);
  final draft = await d.readTransaction(
    (tx) => tx.localState(LocalStateKind.draft, WorkoutRepository.activeKey),
  );
  final draftRevision = await commitWorkflowState(
    d,
    PreparedWorkflowState(
      d,
      {'draftId': id},
      {'draftId': id, 'restStart': null, 'restTotal': 0},
      draft?['revision'] as int? ?? 0,
    ),
  );
  await writer.commitPrepared(
    writer.prepareFinish(
      write: SessionWrite(
        id: id,
        dateIso: isoDate(day),
        splitLabel: 'Synthetic',
        durationMin: 50,
        sets: writes,
      ),
      baseRevision: 0,
      setBases: const {},
      recovery: const {'synthetic_fixture': 'history-open-store-calls'},
      draftRevision: draftRevision,
      draftId: id,
      dependencies: dependencies.values.toList(),
    ),
  );
}
