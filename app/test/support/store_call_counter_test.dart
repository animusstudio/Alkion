import 'dart:io';

import 'package:alkion/data/exercise_repository.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:flutter_test/flutter_test.dart';

import 'screen_harness.dart';
import 'store_call_counter.dart';

void main() {
  late Directory root;
  late FixtureDatabase store;
  late StoreCallCounter counter;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('alkion-store-counter');
    store = await FixtureDatabase.open(root, catalog: true);
    counter = StoreCallCounter(store);
  });
  tearDown(() async {
    await store.close();
    await root.delete(recursive: true);
  });

  test('counts top-level reads, transactions and watches and forwards '
      'results', () async {
    expect(await counter.getAll('SELECT 1 AS one'), [
      {'one': 1},
    ]);
    expect(await counter.get('SELECT 2 AS two'), {'two': 2});
    expect(await counter.getOptional('SELECT 3 AS three WHERE 0'), isNull);
    final inside = await counter.readTransaction((tx) async {
      await tx.getAll('SELECT 1');
      return (await tx.get('SELECT 4 AS four'))['four'];
    });
    expect(inside, 4);
    await counter.writeTransaction((tx) => tx.getAll('SELECT 1'));
    final first = await counter.watch('SELECT 5 AS five').first;
    expect(first, [
      {'five': 5},
    ]);

    expect(counter.oneShotReads, 3);
    expect(counter.readTransactions, 1);
    expect(counter.writeTransactions, 1);
    expect(counter.watches, 1);
    expect(counter.total, 5);
    expect(counter.calls, {
      'SELECT 1 AS one': 1,
      'SELECT 2 AS two': 1,
      'SELECT 3 AS three WHERE 0': 1,
      'read transaction': 1,
      'write transaction': 1,
      'watch SELECT 5 AS five': 1,
    });

    counter.reset();
    expect(counter.total, 0);
    expect(counter.watches, 0);
    expect(counter.calls, isEmpty);
  });

  test('an apply counts as a write transaction', () async {
    // A custom exercise: its execution definition is its catalog bytes.
    await ExerciseRepository.local(counter).createExercise(
      ExerciseDraft(
        name: 'New',
        compound: false,
        executionDefinition: CatalogExecutionDefinition(
          profile: CatalogMeasurementProfileEvidence.forKey('load_reps'),
          displayLabel: 'New',
        ),
      ),
    );
    expect(
      counter.calls.keys.where((k) => k.startsWith('apply ')),
      hasLength(1),
    );
    expect(counter.writeTransactions, 1);
    expect(counter.summary(), contains('write transactions 1'));
  });
}
