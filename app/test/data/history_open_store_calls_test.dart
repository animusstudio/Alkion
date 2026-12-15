import 'dart:convert';
import 'dart:io';

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/store/local_store.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/finished_catalog_workout.dart';
import '../support/screen_harness.dart';
import '../support/store_call_counter.dart';

// Opening a History workout reads its sets, the catalog selections they
// name and the dependencies of each distinct selection in at most three
// store calls, and shows the same sets as one call per set did.
// Synthetic catalog, fixed dates and a disposable store only.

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
  await finishCatalogWorkout(d, 'earlier', DateTime(2026, 12, 1), [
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
  await finishCatalogWorkout(d, 'opened', DateTime(2026, 12, 8), sets);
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

/// How long a read may take before the test fails instead of hanging.
const _patience = Duration(seconds: 10);

/// The dependencies a History edit of each set carried when every set row
/// loaded its own: per compatibility key, those of the key's last row.
Future<Map<String, Set<String>>> referenceEditDependencies(
  LocalDatabase db,
  List<LoggedSet> sets,
) async {
  final last = <String, CatalogSelectionEvidence>{};
  for (final set in sets) {
    if (set.catalog case final evidence?) {
      last[evidence.selection.compatibilityKey] = evidence.selection;
    }
  }
  final executions = CatalogExecutionRepository.local(db);
  final byKey = {
    for (final MapEntry(:key, value: selection) in last.entries)
      key: {
        for (final d in await executions.dependenciesForSelection(selection))
          d.operationId,
      },
  };
  return {
    for (final set in sets)
      if (set.catalog case final evidence?)
        set.id: byKey[evidence.selection.compatibilityKey]!,
  };
}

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
    // A read queued from inside a transaction would wait on the serial
    // queue for ever: the close gives up rather than hang the suite.
    await store.close().timeout(_patience, onTimeout: () {});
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

  test('sets sharing a key across a renamed setup depend as when every row '
      'loaded its own', () async {
    final curl = owned[1];
    final executions = CatalogExecutionRepository.local(store);
    await executions.commitContextPrepared(
      executions.prepareRenameContext(curl.selection, 'Renamed synthetic'),
    );
    final renamed = CatalogOwnedSelection(
      exercise: curl.exercise,
      selection: curl.selection.withContextLabel(
        'Renamed synthetic',
        curl.selection.contextRevision + 1,
      ),
    );
    expect(renamed.selection.compatibilityKey, curl.selection.compatibilityKey);
    await finishCatalogWorkout(store, 'renamed', DateTime(2026, 12, 9), [
      (curl, '10', '10', false),
      (curl, '11', '10', false),
      (renamed, '12', '8', false),
    ]);
    final expectedSets = await referenceSets(store, 'renamed');
    final expected = await referenceEditDependencies(store, expectedSets);
    final first = {
      for (final d in await executions.dependenciesForSelection(curl.selection))
        d.operationId,
    };
    expect(expected.values.toSet(), hasLength(1));
    expect(
      expected.values.first,
      isNot(first),
      reason: 'the renamed revision depends on its rename',
    );

    final sessions = SessionRepository.local(counter);
    counter.reset();
    final sets = await sessions.setsForSession('renamed').timeout(_patience);
    expect(counter.total, 1, reason: counter.summary());
    expect(sets.map(describe).toList(), expectedSets.map(describe).toList());
    for (final set in sets) {
      final edit = sessions.prepareHistoryEdit('renamed', 1, {
        'mode': 'edit',
        'set': {'id': set.id, 'base': set.localRevision},
      });
      expect(
        edit.action.dependencies.map((d) => d.operationId).toSet(),
        expected[set.id],
        reason: set.id,
      );
    }
  });
}
