import 'dart:io';

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/catalog_ui/catalog_scope.dart';
import 'package:alkion/data/exercise_repository.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/data/stats_repository.dart';
import 'package:alkion/data/volume_attribution.dart';
import 'package:alkion/main.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/session/live_weekly_volume.dart';
import 'package:alkion/shell/session_launcher.dart';
import 'package:alkion/util/calendar_keys.dart';
import 'package:alkion/ui/today_labels.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/l10n_harness.dart';
import '../support/screen_harness.dart';

/// The synthetic catalog's reviewed classification ([syntheticTargetGroups]):
/// the neutral curl targets biceps (forearms only secondary), the standing
/// press targets shoulders and triceps, the unknown machine curl is
/// unresolved, and one activity-only variant (mobility) has no target group.
final _activityOnly = SyntheticVariant.forProfile('duration_reps_optional');

CatalogBundle _browseBundle() => syntheticCatalogBundle(
  targetGroups: syntheticTargetGroups,
  secondaryGroups: syntheticSecondaryGroups,
  activityGroups: {
    _activityOnly: {'mobility'},
  },
);

String _metricValue(String metric) => switch (metric) {
  'reported_load' => '40',
  'repetitions' => '8',
  'duration' => '60',
  'distance' => '100',
  _ => throw StateError(metric),
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late CatalogBundle bundle;
  // One target, two targets, unresolved, activity only.
  late List<CatalogVariant> variants;
  setUpAll(() {
    bundle = _browseBundle();
    variants = [
      for (final key in [
        SyntheticVariant.curl,
        SyntheticVariant.standingPress,
        SyntheticVariant.machineCurl,
        _activityOnly,
      ])
        bundle.variantByKey(key),
    ];
  });

  group('reviewedTargetGroups', () {
    test('one target; secondary groups never count', () {
      expect(reviewedTargetGroups(bundle.browse, variants[0].id), {'biceps'});
    });
    test('two targets', () {
      expect(reviewedTargetGroups(bundle.browse, variants[1].id), {
        'shoulders',
        'triceps',
      });
    });
    test('unreviewed, activity-only, unknown or missing give none', () {
      expect(reviewedTargetGroups(bundle.browse, variants[2].id), isEmpty);
      expect(reviewedTargetGroups(bundle.browse, variants[3].id), isEmpty);
      expect(reviewedTargetGroups(bundle.browse, 'not-a-variant'), isEmpty);
      expect(reviewedTargetGroups(bundle.browse, null), isEmpty);
      expect(reviewedTargetGroups(null, variants[0].id), isEmpty);
    });
    test('a passed variant wins over the exercise link', () {
      final targets = catalogVolumeTargets(
        bundle.browse,
        variantOf: (id) => id == 'linked' ? variants[1].id : null,
      );
      expect(targets('linked', null), {'shoulders', 'triceps'});
      expect(targets('linked', variants[0].id), {'biceps'});
      expect(targets('unlinked', null), isEmpty);
    });
  });

  testWidgets('labels: catalog names, app names without a catalog', (
    tester,
  ) async {
    late BuildContext context;
    await tester.pumpWidget(
      wrapL10n(
        Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
        locale: const Locale('it'),
      ),
    );
    // Every catalog group, the eight original keys included, reads the
    // catalog's name in the UI language.
    expect(volumeGroupLabel(context, 'biceps', bundle.browse), 'Biceps (it)');
    expect(volumeGroupLabel(context, 'glutes', bundle.browse), 'Glutes (it)');
    // Without a catalog, a catalog group still reads in the UI language.
    expect(volumeGroupLabel(context, 'biceps', null), 'Bicipiti');
    expect(volumeGroupLabel(context, 'glutes', null), 'Glutei');
    // A key the catalog does not name falls back to the app's label.
    expect(volumeGroupLabel(context, 'custom', bundle.browse), 'Custom');
  });

  group('WeeklyMuscleVolume.attribute', () {
    test(
      'catalog targets merge with counted groups; the rest stay unknown',
      () {
        final volume = WeeklyMuscleVolume(
          groups: [(muscle: 'biceps', sets: 3), (muscle: 'chest', sets: 2)],
          unknownSets: 9,
          unlabeled: [
            (exerciseId: 'curl', variantId: variants[0].id, sets: 2),
            (exerciseId: 'press', variantId: variants[1].id, sets: 4),
            (exerciseId: 'open', variantId: variants[2].id, sets: 1),
            (exerciseId: 'plain', variantId: null, sets: 2),
          ],
        );
        final attributed = volume.attribute(
          catalogVolumeTargets(bundle.browse),
        );
        expect(attributed.groups.toSet(), {
          (muscle: 'biceps', sets: 5),
          (muscle: 'chest', sets: 2),
          (muscle: 'shoulders', sets: 4),
          (muscle: 'triceps', sets: 4),
        });
        // Unreviewed and unlinked sets: the unknown note, never a blank row.
        expect(attributed.unknownSets, 3);
        expect(attributed.groups.map((g) => g.muscle), isNot(contains('')));
        expect(attributed.unlabeled.map((r) => r.exerciseId), [
          'open',
          'plain',
        ]);
      },
    );
  });

  group('real store', () {
    late Directory dir;
    late FixtureDatabase db;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('alkion-volume-attr-');
      db = await FixtureDatabase.open(dir);
    });
    tearDown(() async {
      await db.close();
      await dir.delete(recursive: true);
    });

    test('a stored muscle group is never attribution; no blank row', () async {
      // This fixture schema predates catalog execution: there is no binding
      // table, and the stat falls back to no variant instead of failing.
      expect(
        await db.getOptional(
          "SELECT 1 FROM sqlite_master WHERE type='table' "
          "AND name='exercise_catalog_bindings'",
        ),
        isNull,
      );
      await seedExercise(db, 'tab', 'Tab label', muscle: '\t');
      await seedExercise(db, 'labeled', 'Labeled press', muscle: 'chest');
      await seedExercise(db, 'blank', 'Blank label', muscle: '');
      await seedExercise(db, 'spaces', 'Spaces label', muscle: '  ');
      await seedSession(
        db,
        'week',
        date: DateTime.now(),
        label: 'Synthetic',
        sets: [
          ('labeled', 20, 8, 1, false),
          ('labeled', 20, 8, null, true),
          ('blank', 20, 8, 1, false),
          ('blank', 20, 8, 1, false),
          ('spaces', 20, 8, 1, false),
          ('tab', 20, 8, 1, false),
        ],
      );
      final raw = await StatsRepository.local(
        db,
      ).watchWeeklyVolumeByMuscle(weekStart: weekStart(DateTime.now())).first;
      // Every exercise waits for its catalog target groups: the stored
      // `chest` label counts for nothing, as blank ones do.
      expect(raw.groups, isEmpty);
      expect(raw.unknownSets, 5);
      expect(raw.unlabeled.toSet(), {
        (exerciseId: 'labeled', variantId: null, sets: 1),
        (exerciseId: 'blank', variantId: null, sets: 2),
        (exerciseId: 'spaces', variantId: null, sets: 1),
        (exerciseId: 'tab', variantId: null, sets: 1),
      });
      // The exercise's catalog link (here from the catalog state's map).
      final linked = raw.attribute(
        catalogVolumeTargets(
          bundle.browse,
          variantOf: (id) => id == 'blank' ? variants[1].id : null,
        ),
      );
      expect(linked.groups.toSet(), {
        (muscle: 'shoulders', sets: 2),
        (muscle: 'triceps', sets: 2),
      });
      expect(linked.unknownSets, 3);
    });
  });

  group('durable catalog workout', () {
    late Directory temporary;
    AlkionRuntime? runtime;
    setUp(() async {
      temporary = await Directory.systemTemp.createTemp('alkion-volume-rt-');
    });
    tearDown(() async {
      await runtime?.close();
      runtime = null;
      await temporary.delete(recursive: true);
    });

    test('sets show under the same groups before and after finish', () async {
      runtime = await AlkionRuntime.open(
        Directory('${temporary.path}/dev.animusstudio.alkion.dev'),
        catalogBundle: bundle,
      );
      final state = runtime!.catalog!, store = runtime!.store;
      final controller = ActiveSessionController(
        draftStore: runtime!.sessions.draftStore,
      )..seedEmpty(name: 'Catalog volume', focus: '');
      runtime!.sessions.register(controller);
      for (final index in [0, 1, 2]) {
        final choice = CatalogChoice.variant(variants[index].id);
        final exercise = await state.materialize(
          choice,
          ExerciseRepository.local(store),
          locale: 'en',
        );
        // Catalog definitions store no exercise-level muscle group.
        expect(exercise.rawFields['muscle_group'], '');
        await controller.addCatalogBlock(
          exercise,
          state.selectionFor(choice)!,
          sessionRepo: SessionRepository.local(store),
          allowRepeat: true,
        );
        final set = controller.draft.blocks.last.workingSets.single;
        for (final metric in set.catalog!.selection.profile.requiredMetrics) {
          controller.updateCatalogMetric(set, metric, _metricValue(metric));
        }
        controller.focusSet(set);
        controller.logLiveSet();
      }
      final week = weekStart(DateTime.now());
      final targets = catalogVolumeTargets(
        state.bundle.browse,
        variantOf: (id) => state.exercises[id]?.variantId,
      );
      final live = DraftVolume.of(
        controller.draft,
        weekStart: week,
        now: DateTime.now(),
        targets: targets,
      );
      const expected = {'biceps': 1, 'shoulders': 1, 'triceps': 1};
      expect(live.live, expected);
      expect(live.pending, isEmpty);
      expect(live.unknownLive, 1); // the unresolved choice

      await finishWorkout(
        controller,
        runtime!.sessions,
        repository: WorkoutRepository.local(store),
      );
      final stats = StatsRepository.local(store);
      final raw = await stats.watchWeeklyVolumeByMuscle(weekStart: week).first;
      // The catalog bindings carry each exercise's variant, so the
      // finished stat needs no in-memory link.
      for (final source in [
        targets,
        catalogVolumeTargets(state.bundle.browse),
      ]) {
        final finished = raw.attribute(source);
        expect({for (final g in finished.groups) g.muscle: g.sets}, expected);
        expect(finished.unknownSets, 1);
      }

      // A binding-only change re-fires the stream; a deleted binding no
      // longer attributes (nothing else changes).
      final twoTargets =
          (await store.get(
                'SELECT exercise_id FROM exercise_catalog_bindings '
                'WHERE profile_id=? AND variant_id=?',
                [store.profileId, variants[1].id],
              ))['exercise_id']
              as String;
      final emissions = <WeeklyMuscleVolume>[];
      final subscription = stats
          .watchWeeklyVolumeByMuscle(weekStart: week)
          .listen(emissions.add);
      addTearDown(subscription.cancel);
      Future<void> until(bool Function() done) async {
        for (var i = 0; i < 200 && !done(); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(done(), isTrue);
      }

      await until(() => emissions.isNotEmpty);
      await store.writeTransaction(
        (tx) => tx.execute(
          'UPDATE exercise_catalog_bindings SET deleted=1 '
          'WHERE profile_id=? AND exercise_id=?',
          [store.profileId, twoTargets],
        ),
      );
      await until(() => emissions.length >= 2);
      final unbound = emissions.last;
      expect(unbound.unlabeled.singleWhere((r) => r.exerciseId == twoTargets), (
        exerciseId: twoTargets,
        variantId: null,
        sets: 1,
      ));
      final after = unbound.attribute(
        catalogVolumeTargets(state.bundle.browse),
      );
      expect({for (final g in after.groups) g.muscle: g.sets}, {'biceps': 1});
      expect(after.unknownSets, 2);
      await subscription.cancel();
    });
  });
}
