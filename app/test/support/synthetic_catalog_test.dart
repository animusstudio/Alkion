import 'dart:io';

import 'package:alkion/catalog_ui/catalog_runtime_state.dart';
import 'package:alkion/catalog_ui/catalog_scope.dart';
import 'package:alkion/data/day_template_repository.dart';
import 'package:alkion/data/exercise_repository.dart';
import 'package:alkion/data/volume_attribution.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'memory_catalog_state.dart';
import 'screen_harness.dart';

void main() {
  group('syntheticCatalogBundle', () {
    test('has no browse classification unless target groups are given', () {
      final plain = syntheticCatalogBundle();
      expect(plain.browse, isNull);
      expect(
        plain.variantByKey(SyntheticVariant.curl).measurementProfileKey,
        'load_reps',
      );
      expect(
        plain
            .variantByKey(SyntheticVariant.forProfile('duration_reps_optional'))
            .measurementProfileKey,
        'duration_reps_optional',
      );
      expect(
        () => plain.variantByKey(SyntheticVariant.artworkBench),
        throwsStateError,
      );
      expect(
        syntheticCatalogBundle(
          artwork: true,
        ).variantByKey(SyntheticVariant.artworkBench).id,
        syntheticArtworkVariantId,
      );
      // Same source, same bytes: one digest across instances.
      expect(syntheticCatalogBundle().digest, plain.digest);
    });

    test('the default classification gives reviewed target groups', () {
      final bundle = syntheticCatalogBundle(
        targetGroups: syntheticTargetGroups,
        secondaryGroups: syntheticSecondaryGroups,
        activityGroups: {
          SyntheticVariant.forProfile('distance_duration'): {'conditioning'},
        },
      );
      String id(String key) => bundle.variantByKey(key).id;
      final browse = bundle.browse;
      expect(reviewedTargetGroups(browse, id(SyntheticVariant.curl)), {
        'biceps',
      });
      expect(browse!.variants[id(SyntheticVariant.curl)]!.secondaryGroups, {
        'forearms',
      });
      expect(reviewedTargetGroups(browse, id(SyntheticVariant.standingPress)), {
        'shoulders',
        'triceps',
      });
      expect(
        reviewedTargetGroups(browse, id(SyntheticVariant.machineCurl)),
        isEmpty,
      );
      expect(
        browse.variants[id(SyntheticVariant.machineCurl)]!.status,
        'unresolved',
      );
      final activity = browse
          .variants[id(SyntheticVariant.forProfile('distance_duration'))]!;
      expect(activity.status, 'reviewed');
      expect(activity.activityGroups, {'conditioning'});
      expect(browse.groups['glutes']!.names['it'], 'Glutes (it)');
      expect(
        () => syntheticCatalogBundle(
          targetGroups: {
            'no_such_key': {'chest'},
          },
        ),
        throwsArgumentError,
      );
    });

    test('the memory state uses the same bundle', () {
      final state = MemoryCatalogState.synthetic(artwork: true);
      addTearDown(state.dispose);
      expect(state.bundle.digest, syntheticCatalogBundle(artwork: true).digest);
    });
  });

  group('seeds through the catalog repository', () {
    late Directory dir;
    late FixtureDatabase db;
    final bundle = syntheticCatalogBundle(targetGroups: syntheticTargetGroups);
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('alkion-synthetic-catalog-');
      db = await FixtureDatabase.open(dir, catalog: true);
    });
    tearDown(() async {
      await db.close();
      await dir.delete(recursive: true);
    });

    test(
      'catalog-bound and custom exercises reload as catalog choices',
      () async {
        final curl = await seedCatalogExercise(
          db,
          bundle,
          SyntheticVariant.curl,
        );
        final custom = await seedCustomExercise(
          db,
          bundle,
          'Synthetic custom hold',
          profile: 'duration_reps_optional',
          customId: 'custom-hold',
        );
        final legacy = await seedExercise(db, 'plain', 'Plain row');
        expect(curl.exercise.name, 'Neutral dumbbell curl');
        expect(curl.exercise.executionDefinition, isNotNull);
        expect(
          curl.selection.variantId,
          bundle.variantByKey('neutral_curl').id,
        );
        expect(custom.exercise.name, 'Synthetic custom hold');
        expect(custom.selection.variantId, isNull);
        expect(custom.selection.profile.key, 'duration_reps_optional');
        // Seeding again resolves the same stored definition.
        expect(
          (await seedCatalogExercise(
            db,
            bundle,
            SyntheticVariant.curl,
          )).exercise.id,
          curl.exercise.id,
        );
        expect(
          await seedExercise(
            db,
            'custom-hold',
            'Synthetic custom hold',
            catalog: bundle,
            profile: 'duration_reps_optional',
          ),
          custom.exercise.id,
        );

        final state = CatalogRuntimeState(bundle, db);
        addTearDown(state.dispose);
        await state.initialize();
        expect(state.ownedExercises.map((e) => e.id).toSet(), {
          curl.exercise.id,
          custom.exercise.id,
          legacy,
        });
        final curlChoice = state.choiceForOwned(curl.exercise);
        expect(curlChoice.variantId, curl.selection.variantId);
        final customChoice = state.choiceForOwned(custom.exercise);
        expect(customChoice.variantId, isNull);
        expect(customChoice.customProfile, 'duration_reps_optional');
        expect(state.measurement(customChoice).key, 'duration_reps_optional');
        // Target groups come from the catalog link, never `muscle_group`.
        final targets = catalogVolumeTargets(
          bundle.browse,
          variantOf: (id) => state.exercises[id]?.variantId,
        );
        expect(curl.exercise.rawFields['muscle_group'], '');
        expect(targets(curl.exercise.id, null), {'biceps'});
        expect(targets(custom.exercise.id, null), isEmpty);
      },
    );

    test('a variant seed without a catalog is refused', () async {
      expect(
        () => seedExercise(db, 'x', 'X', variant: SyntheticVariant.curl),
        throwsArgumentError,
      );
    });
  });

  group('ScreenHarness with a catalog', () {
    final harness = ScreenHarness();
    tearDown(harness.close);

    testWidgets('provides the seeded runtime to the app and pushed routes', (
      tester,
    ) async {
      final bundle = syntheticCatalogBundle();
      late String press, custom;
      await harness.open(
        tester,
        catalog: bundle,
        seed: (d) async {
          press = await seedExercise(
            d,
            'press',
            'unused',
            catalog: bundle,
            variant: SyntheticVariant.standingPress,
          );
          custom = await seedExercise(
            d,
            'custom',
            'Synthetic custom press',
            catalog: bundle,
          );
          await seedDay(
            d,
            'day',
            'Synthetic day',
            position: 0,
            exerciseIds: [press, custom],
          );
        },
      );
      expect(
        harness.catalog.exercises[press]?.variantId,
        bundle.variantByKey(SyntheticVariant.standingPress).id,
      );
      expect(
        harness.catalog.exercises[custom]?.customName,
        'Synthetic custom press',
      );
      final names = await tester.runAsync(
        () async => [
          for (final e in await ExerciseRepository.local(
            harness.database,
          ).all())
            e.name,
        ],
      );
      expect(
        names,
        containsAll([
          'Standing barbell shoulder press',
          'Synthetic custom press',
        ]),
      );
      final day = await tester.runAsync(
        () => DayTemplateRepository.local(harness.database).byId('day'),
      );
      expect(day!.slots.map((s) => s.exerciseId), [press, custom]);

      final seen = <CatalogRuntimeState?>[];
      await tester.pumpWidget(
        harness.wrap(
          Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (context) {
                    seen.add(CatalogScope.maybeOf(context));
                    return const SizedBox();
                  },
                ),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await settleReal(tester, ticks: 5);
      expect(seen.last, same(harness.catalog));
      await harness.unmount(tester);
    });
  });
}
