import 'dart:convert';
import 'dart:io';

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/domain/local_action.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/util/dates.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/screen_harness.dart';
import '../support/store_call_counter.dart';

// Opening a History workout reads its sets, the catalog selections they
// name and the dependencies of each distinct selection in at most three
// store calls, and shows the same sets as one call per set did.
// Synthetic catalog, fixed dates and a disposable store only.

/// One finished catalog workout through the production finish: [sets] are
/// (exercise, load, reps, warm-up).
Future<void> finishWorkout(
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

/// Four exercises, two of them on a second setup of the same variant, and
/// 25 sets in the opened workout, after an earlier one.
Future<List<CatalogOwnedSelection>> seedWorkouts(
  LocalDatabase d,
  CatalogBundle bundle,
) async {
  final press = await seedCatalogExercise(
    d,
    bundle,
    SyntheticVariant.standingPress,
  );
  final curl = await seedCatalogExercise(d, bundle, SyntheticVariant.curl);
  final row = await seedCustomExercise(d, bundle, 'Synthetic band row');
  final repo = CatalogExecutionRepository.local(d);
  final second = await repo.commitPrepared(
    repo.prepareNewContext(curl.selection, nickname: 'Cable stack'),
  );
  await finishWorkout(d, 'earlier', DateTime(2026, 12, 1), [
    (press, '40', '8', false),
    (curl, '12', '10', false),
  ]);
  final sets = <(CatalogOwnedSelection, String, String, bool)>[
    (press, '20', '10', true),
    for (var i = 0; i < 6; i++) (press, '${42 + i}', '8', false),
    (curl, '8', '12', true),
    for (var i = 0; i < 5; i++) (curl, '${12 + i}', '10', false),
    for (var i = 0; i < 6; i++) (second, '${20 + i}', '12', false),
    for (var i = 0; i < 6; i++) (row, '${30 + i}', '10', false),
  ];
  expect(sets, hasLength(25));
  await finishWorkout(d, 'opened', DateTime(2026, 12, 8), sets);
  return [press, curl, row, second];
}

/// The sets as one store call per set read them: the rows in workout order,
/// their evidence resolved over the store.
Future<List<LoggedSet>> referenceSets(LocalDatabase db, String id) async {
  final rows = await db.getAll(
    '$workoutOrderSelect WHERE s.deleted=0 AND s.session_id = ? '
    'ORDER BY first_set, s.exercise_id, s.set_number',
    [id],
  );
  if (rows.any(
    (row) => row['catalog_set_bytes'] != null || row['block_id'] != null,
  )) {
    rows.sort((a, b) {
      final order = (a['set_number'] as int).compareTo(b['set_number'] as int);
      return order != 0
          ? order
          : (a['id'] as String).compareTo(b['id'] as String);
    });
  }
  final catalog = catalogSetResolverFor(db);
  await catalog.resolve(rows.map((row) => row['catalog_set_bytes']));
  return [for (final row in rows) LoggedSet.fromRow(row, catalog: catalog)];
}

/// Every field of [set] History reads, comparable with `equals`.
Map<String, Object?> describe(LoggedSet set) => {
  'id': set.id,
  'exerciseId': set.exerciseId,
  'setNumber': set.setNumber,
  'weightKg': set.weightKg,
  'reps': set.reps,
  'rir': set.rir,
  'isWarmup': set.isWarmup,
  'isTopSet': set.isTopSet,
  'isPr': set.isPr,
  'blockId': set.blockId,
  'originSlotId': set.originSlotId,
  'originSlotRevision': set.originSlotRevision,
  'localRevision': set.localRevision,
  'workoutRevision': set.workoutRevision,
  'rawFields': set.rawFields,
  'catalog': set.catalog == null
      ? null
      : jsonEncode(set.catalog!.toStoredJson()),
  'selection': set.catalog == null
      ? null
      : jsonEncode(set.catalog!.selection.toJson()),
  'history': set.historyLoadKg?.toString(),
};

void main() {
  late Directory root;
  late FixtureDatabase store;
  late StoreCallCounter counter;
  late List<CatalogOwnedSelection> owned;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('alkion-history-open');
    store = await FixtureDatabase.open(root, catalog: true);
    owned = await seedWorkouts(store, syntheticCatalogBundle());
    counter = StoreCallCounter(store);
  });
  tearDown(() async {
    await store.close();
    await root.delete(recursive: true);
  });

  test('opening a 25-set workout makes at most 3 store calls and reads the '
      'same sets', () async {
    final expected = await referenceSets(store, 'opened');
    expect(expected, hasLength(25));
    counter.reset();
    final sets = await SessionRepository.local(
      counter,
    ).setsForSession('opened');
    expect(counter.total, lessThanOrEqualTo(3), reason: counter.summary());
    expect(counter.writeTransactions, 0);
    expect(sets.map(describe).toList(), expected.map(describe).toList());
    expect(
      groupSetsIntoBlocks(sets).map((b) => b.sets.map((s) => s.id).toList()),
      groupSetsIntoBlocks(expected).map((b) => b.sets.map((s) => s.id)),
    );
  });

  test('an edit of an opened set depends on its selection as before', () async {
    final sessions = SessionRepository.local(counter);
    final sets = await sessions.setsForSession('opened');
    final executions = CatalogExecutionRepository.local(store);
    for (final owner in owned) {
      final set = sets.firstWhere(
        (s) =>
            s.catalog!.selection.compatibilityKey ==
            owner.selection.compatibilityKey,
      );
      final edit = sessions.prepareHistoryEdit('opened', 1, {
        'mode': 'edit',
        'set': {'id': set.id, 'base': set.localRevision},
      });
      final expected = await executions.dependenciesForSelection(
        owner.selection,
      );
      expect(expected, isNotEmpty);
      expect(
        edit.action.dependencies.map((d) => d.operationId).toSet(),
        expected.map((d) => d.operationId).toSet(),
      );
    }
  });

  test('a workout deleted since its row was read fails as before', () async {
    await expectLater(
      SessionRepository.local(counter).setsForSession('missing'),
      throwsA(
        isA<StoreException>().having(
          (e) => e.category,
          'category',
          'deleted_target',
        ),
      ),
    );
    expect(counter.total, lessThanOrEqualTo(3), reason: counter.summary());
  });
}
