import 'dart:io';

import 'package:alkion/store/local_store.dart';
import 'package:alkion/sync/bodies/exercise_body_format.dart';
import 'package:alkion/sync/bodies/record_body_support.dart';
import 'package:alkion/sync/bodies/split_body_format.dart';
import 'package:alkion/sync/bodies/workout_body_format.dart';
import 'package:alkion/sync/engine/body_format.dart';
import 'package:alkion/sync/engine/sync_api.dart';
import 'package:alkion/sync/engine/sync_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../tool/sync_reference/reference_server.dart';
import '../../support/sync_engine_fixtures.dart';
import '../../support/synthetic_catalog.dart';
import '../engine/engine_support.dart';
import 'record_support.dart';

// Sync engine plan C4: the exercise, split and workout formats against the
// protocol (schemas, examples, derived IDs) over real stores in temporary
// directories. Synthetic data only.

void main() {
  final phones = <Phone>[];
  final servers = <ReferenceServer>[];

  Future<Phone> phone() async {
    final server = await ReferenceServer.start();
    servers.add(server);
    final phone = await Phone.open(server, formats: records);
    phones.add(phone);
    return phone;
  }

  tearDown(() async {
    for (final phone in phones) {
      await phone.close();
    }
    for (final server in servers) {
      await server.close();
    }
    phones.clear();
    servers.clear();
  });

  const collections = ['exercises', 'splits', 'workouts'];
  final examples = Directory(
    Directory('../docs/alkion/sync-protocol/examples').existsSync()
        ? '../docs/alkion/sync-protocol/examples'
        : 'docs/alkion/sync-protocol/examples',
  );
  List<String> named(String collection, String kind) => [
    for (final file in examples.listSync().whereType<File>())
      if (file.uri.pathSegments.last.startsWith('body-$collection.$kind'))
        file.uri.pathSegments.last.replaceAll('.json', ''),
  ]..sort();

  SyncBodyFormat<Object?> formatOf(String collection) =>
      switch (collection) {
            'exercises' => ExerciseBodyFormat(_NoStore()),
            'splits' => SplitBodyFormat(_NoStore()),
            _ => WorkoutBodyFormat(_NoStore()),
          }
          as SyncBodyFormat<Object?>;

  group('the protocol', () {
    for (final collection in collections) {
      test('$collection: the schema check and the format accept every valid '
          'example and refuse every invalid one', () {
        final valid = named(collection, 'valid');
        final invalid = named(collection, 'invalid');
        expect(valid, isNotEmpty);
        expect(invalid, isNotEmpty);
        for (final name in valid) {
          expect(
            schemaProblems(collection, example(name)),
            isEmpty,
            reason: name,
          );
          expect(
            formatOf(collection).check(example(name)),
            isNull,
            reason: name,
          );
        }
        for (final name in invalid) {
          expect(
            schemaProblems(collection, example(name)),
            isNotEmpty,
            reason: name,
          );
          expect(
            formatOf(collection).check(example(name)),
            isNotNull,
            reason: name,
          );
        }
      });
    }

    test('6.7 the derived exercise ID equals the protocol vector', () {
      expect(
        catalogExerciseWireId(
          'alkion-exercises',
          'example-variant-press-barbell',
        ),
        '46f25335-af1a-5d47-abdb-f65fc4c4e821',
      );
      final body = example('body-exercises.valid');
      final binding = body['binding']! as Map<String, Object?>;
      final context = (body['contexts']! as List).single as Map;
      expect(
        catalogExerciseWireId(
          binding['catalog_namespace']! as String,
          binding['variant_id']! as String,
        ),
        (context['selection'] as Map)['exerciseId'],
      );
    });

    test(
      'odd input never throws: check refuses, referencesOf names nothing',
      () {
        for (final collection in collections) {
          final format = formatOf(collection);
          expect(format.check({})!.reason, KeptAsideReason.malformedBody);
          expect(format.check({'sets': 5, 'items': 'x'}), isNotNull);
          expect(format.referencesOf({'sets': 5, 'items': 'x'}), isEmpty);
          expect(format.referencesOf({}), isEmpty);
          expect(
            format.check({
              ...example('body-$collection.valid'),
              'version': 2,
            })!.reason,
            KeptAsideReason.unknownBody,
          );
          expect(
            format.check({
              ...example('body-$collection.valid'),
              'tempo': '3-1-1',
            })!.reason,
            KeptAsideReason.unknownBody,
          );
        }
        // A legacy member the store has no column for cannot be kept.
        expect(
          formatOf('exercises').check({
            ...example('body-exercises.valid'),
            'legacy': {'mood': 'good'},
          })!.reason,
          KeptAsideReason.unknownBody,
        );
        expect(
          formatOf('workouts').check({
            ...example('body-workouts.valid'),
            'legacy': {'weight_kg': '60'},
          })!.reason,
          KeptAsideReason.unknownBody,
        );
      },
    );

    test(
      'E-A14 referencesOf names the exercises and the split a body uses',
      () {
        expect(
          formatOf('workouts').referencesOf(example('body-workouts.valid')),
          unorderedEquals([
            const SyncRecordRef(
              SyncCollection.splits,
              '00000000-0000-4000-8000-0000000000d1',
            ),
            const SyncRecordRef(
              SyncCollection.exercises,
              '46f25335-af1a-5d47-abdb-f65fc4c4e821',
            ),
          ]),
        );
        expect(formatOf('splits').referencesOf(example('body-splits.valid')), [
          const SyncRecordRef(
            SyncCollection.exercises,
            '46f25335-af1a-5d47-abdb-f65fc4c4e821',
          ),
        ]);
        expect(
          formatOf('exercises').referencesOf(example('body-exercises.valid')),
          isEmpty,
        );
      },
    );
  });

  test('E1 the record formats and everything they import are Flutter-free '
      'and do not use the Animus connection', () {
    final imports = RegExp(
      r'''^(?:import|export|part)\s+'([^']+)'(?:\s|;)''',
      multiLine: true,
    );
    final seen = <String>{};
    final queue = [File('lib/sync/bodies/record_formats.dart').absolute.path];
    while (queue.isNotEmpty) {
      final path = queue.removeLast();
      if (!seen.add(path)) continue;
      for (final match in imports.allMatches(File(path).readAsStringSync())) {
        final target = match.group(1)!;
        expect(
          target.startsWith('package:flutter') || target == 'dart:ui',
          isFalse,
          reason: '$path: $target',
        );
        final String? next = target.startsWith('package:alkion/')
            ? File(
                'lib/${target.substring('package:alkion/'.length)}',
              ).absolute.path
            : target.contains(':')
            ? null
            : File.fromUri(File(path).uri.resolve(target)).absolute.path;
        if (next == null) continue;
        expect(
          next.contains('/lib/animus/'),
          isFalse,
          reason: '$path: $target',
        );
        queue.add(next);
      }
    }
    expect(seen.length, greaterThan(5));
  });

  group('local ids', () {
    test('a downloaded catalog record takes the ids the catalog repository '
        'gives it', () async {
      final a = await phone();
      final chosen = await seedCatalogExercise(
        a.store,
        syntheticCatalogBundle(),
        SyntheticVariant.curl,
      );
      final names = CatalogLocalIds(a.store.profileId);
      final selection = chosen.selection;
      expect(
        names.exercise(selection.catalogNamespace, selection.variantId!),
        chosen.exercise.id,
      );
      expect(
        names.binding(selection.catalogNamespace, selection.variantId!),
        selection.bindingId,
      );
      expect(names.defaultContext(chosen.exercise.id), selection.contextId);
    });

    test('the exercise that speaks for a derived ID is the one whose binding '
        'names it; a custom one speaks for its own ID', () async {
      final a = await phone();
      final bundle = syntheticCatalogBundle();
      final curl = await seedCatalogExercise(
        a.store,
        bundle,
        SyntheticVariant.curl,
      );
      final custom = await seedCustomExercise(a.store, bundle, 'Synthetic row');
      final wire = catalogExerciseWireId(
        curl.selection.catalogNamespace,
        curl.selection.variantId!,
      );
      final format = a.format<ExerciseBodyFormat>();
      await a.store.writeTransaction((tx) async {
        expect(await format.wireIdOf(tx, curl.exercise.id), wire);
        expect(await format.localIdFor(tx, wire), curl.exercise.id);
        expect(
          await format.wireIdOf(tx, custom.exercise.id),
          custom.exercise.id,
        );
        expect(
          await format.localIdFor(tx, custom.exercise.id),
          custom.exercise.id,
        );
        // The catalog exercise's local ID is not a wire ID it answers to.
        expect(await format.localIdFor(tx, curl.exercise.id), isNull);
        expect(await format.localIdFor(tx, 'not a wire id!'), isNull);
        expect(await format.localIdFor(tx, newId()), isNull);
        expect(await format.wireIdOf(tx, newId()), isNull);
      });
    });
  });

  group('reads', () {
    test('a catalog and a custom exercise, a day and finished workouts read '
        'as protocol bodies', () async {
      final a = await phone();
      final bundle = syntheticCatalogBundle();
      final curl = await seedCatalogExercise(
        a.store,
        bundle,
        SyntheticVariant.curl,
      );
      final custom = await seedCustomExercise(a.store, bundle, 'Synthetic row');
      final day = await catalogDay(a.store, 'Synthetic pull day', curl);
      final timed = newId();
      await finishWorkout(
        a.store,
        timed,
        '2026-03-14',
        curl.selection,
        evidence: finishTimeEvidence('2026-03-14T19:42:10.120+01:00', 60),
        load: '62.5',
      );
      final untimed = newId();
      await finishWorkout(a.store, untimed, '2026-03-15', custom.selection);

      final wire = catalogExerciseWireId(
        curl.selection.catalogNamespace,
        curl.selection.variantId!,
      );
      final exercise = await readBody(
        a,
        SyncLocalKind.exercise,
        curl.exercise.id,
      );
      expect(
        (await a.built(SyncLocalKind.exercise, curl.exercise.id))!.wireId,
        wire,
      );
      final context = (exercise['contexts']! as List).single as Map;
      expect(context['id'], 'default');
      expect((context['selection'] as Map)['exerciseId'], wire);
      expect((context['selection'] as Map)['contextId'], 'default');
      expect((context['selection'] as Map)['bindingId'], 'binding');

      final own = await readBody(a, SyncLocalKind.exercise, custom.exercise.id);
      expect(own['binding'], isNull);
      final ownContext = (own['contexts']! as List).single as Map;
      expect(
        (ownContext['selection'] as Map)['exerciseId'],
        custom.exercise.id,
      );
      expect((ownContext['selection'] as Map)['bindingId'], isNull);

      final split = await readBody(a, SyncLocalKind.trainingDay, day);
      final item = (split['items']! as List).single as Map;
      expect(item['exercise_id'], wire);
      expect(item['tracking_context_id'], 'default');
      expect(split['cloned_from'], isNull);
      expect(item.containsKey('cloned_from'), isFalse);

      final first = await readBody(a, SyncLocalKind.workout, timed);
      expect(first['finish_time'], {
        'finished_at': '2026-03-14T19:42:10.120+01:00',
        'offset_minutes': 60,
        'time_zone_label': 'CET',
        'elapsed_seconds': 1800,
      });
      final set = (first['sets']! as List).single as Map;
      expect(set['exercise_id'], wire);
      expect(set['tracking_context_id'], 'default');
      expect((set['measurements'] as Map)['reported_load'], {
        'state': 'valid',
        'raw': '62.5',
        'unit': 'kg',
      });
      final selections = first['selections']! as List;
      expect(selections, hasLength(1));
      expect(
        (selections.single as Map)['id'],
        wireSelectionId(
          (selections.single as Map)['selection'] as Map<String, Object?>,
        ),
      );
      expect(set['selection_id'], (selections.single as Map)['id']);

      // No finish evidence: null, never made up from the other times.
      final second = await readBody(a, SyncLocalKind.workout, untimed);
      expect(second['finish_time'], isNull);
      expect(second['finished_at'], isNotNull);
    });

    test('a copied day carries where it came from', () async {
      final a = await phone();
      final curl = await seedCatalogExercise(
        a.store,
        syntheticCatalogBundle(),
        SyntheticVariant.curl,
      );
      final day = await catalogDay(a.store, 'Synthetic day', curl);
      final item = (await a.store.getAll(
        'SELECT id,revision FROM day_template_items WHERE day_template_id=?',
        [day],
      )).single;
      final copy = await catalogDay(
        a.store,
        'Synthetic copy',
        curl,
        cloneId: day,
        cloneRevision: 1,
        itemId: item['id'] as String,
      );
      final body = await readBody(a, SyncLocalKind.trainingDay, copy);
      expect(body['cloned_from'], {'id': day, 'revision': 1});
      expect(((body['items']! as List).single as Map)['cloned_from'], {
        'id': item['id'],
        'revision': item['revision'],
      });
    });

    test('E-A30 a set whose selection cannot be resolved reads with its '
        'stored evidence and no measurements', () async {
      final a = await phone();
      final curl = await seedCatalogExercise(
        a.store,
        syntheticCatalogBundle(),
        SyntheticVariant.curl,
      );
      final id = newId();
      await finishWorkout(a.store, id, '2026-03-14', curl.selection);
      final evidence = await unresolveSet(a.store, id);
      final body = await readBody(a, SyncLocalKind.workout, id);
      expect(body['selections'], isEmpty);
      final set = (body['sets']! as List).single as Map;
      expect(set['selection_id'], isNull);
      expect(set.containsKey('measurements'), isFalse);
      expect(set['stored_evidence'], evidence);
    });
  });
}

/// A format's store is only needed by `restoreOwn`.
final class _NoStore implements LocalDatabase {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('no store');
}
