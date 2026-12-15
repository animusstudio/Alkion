import 'dart:convert';
import 'dart:io';

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/catalog_ui/catalog_runtime_state.dart';
import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/catalog_personal_state.dart';
import 'package:alkion/data/exercise_repository.dart';
import 'package:alkion/domain/evidence.dart';
import 'package:alkion/store/local_store.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/screen_harness.dart';
import '../support/store_call_counter.dart';

// Launch reads the catalog runtime state (the personal recents and
// favorites, every owned exercise, its selections and their dependencies) in
// one read transaction, and fills the same caches as one call per exercise
// and selection did. Synthetic catalog and a disposable store only.

/// The public caches of [state], comparable with `equals`.
Map<String, Object?> describe(CatalogRuntimeState state) => {
  'choices': state.choices.keys.toList(),
  'exercises': {
    for (final MapEntry(:key, :value) in state.exercises.entries)
      key: value.key,
  },
  'setups': {
    for (final MapEntry(:key, :value) in state.setups.entries)
      key: [for (final c in value) c.key],
  },
  'recents': [for (final c in state.recents) c.key],
  'favorites': state.favorites.toList()..sort(),
  'selections': {
    for (final MapEntry(:key, value: choice) in state.choices.entries)
      key: jsonEncode(state.selectionFor(choice)?.toJson()),
  },
  'dependencies': {
    for (final MapEntry(:key, value: choice) in state.choices.entries)
      key: [for (final d in state.dependenciesFor(choice)) d.operationId],
  },
};

/// What one call per exercise and per selection filled: the same loop over
/// the store's exercises, their selections and dependencies, read one call
/// at a time, after the personal state's [recent] and [favorites] keys.
/// [labels] supplies only the pure choice of each selection.
Future<Map<String, Object?>> reference(
  LocalDatabase db,
  CatalogRuntimeState labels, {
  required String recent,
  required Set<String> favorites,
}) async {
  final repository = CatalogExecutionRepository.local(db);
  final choices = <String>[recent];
  final exercises = <String, String>{};
  final setups = <String, List<String>>{};
  final selections = <String, String>{recent: jsonEncode(null)};
  final dependencies = <String, List<String>>{recent: []};
  for (final exercise in await ExerciseRepository.local(db).all()) {
    for (final selection in await db.readTransaction(
      (tx) => repository.selectionsForExerciseIn(tx, exercise.id),
    )) {
      final deps = await repository.dependenciesForSelection(selection);
      final choice = labels.choiceForSelection(selection, exercise: exercise);
      selections[choice.key] = jsonEncode(selection.toJson());
      dependencies[choice.key] = [for (final d in deps) d.operationId];
      if (repository.isDefaultContext(selection)) {
        exercises[exercise.id] = choice.key;
      } else {
        exercises.putIfAbsent(exercise.id, () => choice.key);
      }
      if (!choices.contains(choice.key)) choices.add(choice.key);
      if (selection.variantId case final variant?) {
        if (!repository.isDefaultContext(selection) &&
            !(setups[variant] ?? []).contains(choice.key)) {
          (setups[variant] ??= []).add(choice.key);
        }
      }
    }
  }
  return {
    'choices': choices,
    'exercises': exercises,
    'setups': setups,
    'recents': [recent],
    'favorites': favorites.toList()..sort(),
    'selections': {for (final key in choices) key: selections[key]},
    'dependencies': {for (final key in choices) key: dependencies[key]},
  };
}

/// How long a read may take before the test fails instead of hanging.
const _patience = Duration(seconds: 10);

void main() {
  late Directory root;
  late FixtureDatabase store;
  late CatalogBundle bundle;
  final states = <CatalogRuntimeState>[];
  setUp(() async {
    root = await Directory.systemTemp.createTemp('alkion-catalog-state');
    store = await FixtureDatabase.open(root, catalog: true);
    bundle = syntheticCatalogBundle();
  });
  tearDown(() async {
    for (final state in states) {
      state.dispose();
    }
    states.clear();
    // A read queued from inside a transaction would wait on the serial
    // queue for ever: the close gives up rather than hang the suite.
    await store.close().timeout(_patience, onTimeout: () {});
    await root.delete(recursive: true);
  });

  CatalogRuntimeState runtime(LocalDatabase db) {
    final state = CatalogRuntimeState(bundle, db);
    states.add(state);
    return state;
  }

  Future<void> seed() async {
    final press = await seedCatalogExercise(
      store,
      bundle,
      SyntheticVariant.standingPress,
    );
    final curl = await seedCatalogExercise(
      store,
      bundle,
      SyntheticVariant.curl,
    );
    await seedCatalogExercise(store, bundle, SyntheticVariant.seatedPress);
    await seedCustomExercise(store, bundle, 'Synthetic band row');
    final repo = CatalogExecutionRepository.local(store);
    await repo.commitPrepared(
      repo.prepareNewContext(curl.selection, nickname: 'Cable stack'),
    );
    await repo.commitPrepared(
      repo.prepareNewContext(press.selection, nickname: 'Rack'),
    );
    final personal = CatalogPersonalStateStore.local(store);
    final variant = bundle.variantByKey(SyntheticVariant.cableCurl).id;
    await personal.commitPrepared(
      personal.prepare(
        bundleDigest: bundle.digest,
        expectedRevision: 0,
        favorites: {'variant:$variant@default'},
        recents: [
          {
            'version': 1,
            'recent': true,
            'variantId': variant,
            'customId': null,
            'customName': null,
            'customProfile': null,
            'setupId': 'default',
            'nickname': null,
            'personalGroups': <String>[],
          },
        ],
      ),
    );
  }

  test('launch reads the catalog state in one read transaction and fills '
      'the same caches', () async {
    await seed();
    final counter = StoreCallCounter(store);
    final state = runtime(counter);
    await state.initialize().timeout(_patience);
    expect(counter.readTransactions, 1, reason: counter.summary());
    expect(counter.total, 1, reason: counter.summary());
    expect(counter.watches, 0, reason: counter.summary());

    final recent =
        'variant:${bundle.variantByKey(SyntheticVariant.cableCurl).id}@default';
    final expected = await reference(
      store,
      runtime(store),
      recent: recent,
      favorites: {recent},
    );
    expect(describe(state), expected);
    expect(state.exercises, hasLength(4));
    expect(state.setups.values.expand((s) => s), hasLength(2));
  });

  test('an unreadable personal state fails the read as before, filling '
      'nothing', () async {
    await seed();
    await store.writeTransaction(
      (tx) => tx.putLocalState(
        LocalStateKind.catalogSelection,
        'exercise-discovery:${bundle.digest}:shared',
        localBytes({
          'format': 'alkion-personal-catalog',
          'version': 1,
          'bundleDigest': bundle.digest,
          'scope': 'synthetic-other',
          'favorites': <String>[],
          'recents': <Object>[],
          'labels': <String, String>{},
        }),
        expectedRevision: 1,
      ),
    );
    final counter = StoreCallCounter(store);
    final state = runtime(counter);
    await expectLater(
      state.initialize().timeout(_patience),
      throwsA(
        isA<StoreException>().having(
          (e) => e.category,
          'category',
          'catalog_personal_state_preserved',
        ),
      ),
    );
    expect(counter.total, 1);
    expect(state.choices, isEmpty);
    expect(state.exercises, isEmpty);
  });
}
