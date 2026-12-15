import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/domain/local_action.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/util/dates.dart';

/// One finished catalog workout through the production finish: [sets] are
/// (exercise, load, reps, warm-up).
Future<void> finishCatalogWorkout(
  LocalDatabase d,
  String id,
  DateTime day,
  List<(CatalogOwnedSelection, String, String, bool)> sets,
) async {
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
        catalog: CatalogSetEvidence(
          selection: owned.selection,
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
