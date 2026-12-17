import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/ui/bodyweight_view.dart';
import 'package:alkion/ui/progress_exercise.dart';
import 'package:alkion/ui/progress_exercise_picker.dart';
import 'package:alkion/ui/progress_screen.dart';
import 'package:alkion/util/dates.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/screen_harness.dart';
import 'progress_exercise_fixture.dart';

final _l = lookupAppLocalizations(const Locale('en'));

void main() {
  group('over a store without catalog evidence', () {
    final harness = ScreenHarness();
    tearDown(harness.close);

    testWidgets(
      'an unknown initialTarget does not crash and shows the plain empty state',
      (tester) async {
        await harness.open(tester, seed: (_) async {});
        await tester.pumpWidget(
          harness.wrap(
            const Scaffold(body: ProgressScreen(initialTarget: 'some-id')),
          ),
        );
        expect(tester.takeException(), isNull);
        await settleUntilFound(
          tester,
          find.text(_l.progressExerciseEmpty),
          where: 'empty Progress',
        );
        expect(tester.takeException(), isNull);
        expect(find.text(_l.progressChooseExercise), findsNothing);
        await harness.unmount(tester);
      },
    );

    testWidgets('legacy rows without catalog evidence never appear', (
      tester,
    ) async {
      // Stored legacy rows, planted with raw SQL: exercises and sets without
      // catalog bytes, which no write admits from schema 5.
      await harness.open(
        tester,
        seed: (d) async {
          for (final (id, name) in [
            ('ex1', longExercise),
            ('ex3', 'Bench Press'),
          ]) {
            await d.plantWithoutCatalogBytes(
              'Progress never lists an exercise without catalog bytes',
              'INSERT INTO exercises (id, slug, name, is_template) '
                  'VALUES (?, ?, ?, 0)',
              [id, '$id-slug', name],
            );
          }
          final day = DateTime.now().subtract(const Duration(days: 2));
          await d.execute(
            'INSERT INTO sessions (id, date, split_label, duration_min) '
            'VALUES (?, ?, ?, ?)',
            ['s0', isoDate(day), 'Legacy', 40],
          );
          for (final (i, id) in ['ex1', 'ex3'].indexed) {
            await d.plantWithoutCatalogBytes(
              'Progress never shows a set without catalog bytes',
              'INSERT INTO sets (id, session_id, exercise_id, set_number, '
                  'weight_kg, reps, rir, is_warmup, is_top_set, is_pr) '
                  "VALUES (?, 's0', ?, ?, '40.00', 8, 1, 0, 1, 0)",
              ['s0-$i', id, i + 1],
            );
          }
        },
      );
      await tester.pumpWidget(
        harness.wrap(const Scaffold(body: ProgressScreen())),
      );
      await settleReal(tester, ticks: 5);
      await tester.tap(find.byKey(const ValueKey('progress-section-exercise')));
      await settleUntilFound(
        tester,
        find.text(_l.progressExerciseEmpty),
        where: 'legacy-only Progress',
      );
      expect(find.text(longExercise), findsNothing);
      expect(find.text('Bench Press'), findsNothing);
      expect(find.byKey(const Key('progress-exercise-header')), findsNothing);
      await harness.unmount(tester);
    });
  });

  testWidgets(
    'the bodyweight target is its own section and no exercise picker lists it',
    (tester) async {
      final f = ProgressCatalogFixture();
      await f.open(tester);
      final curl = await f.setup(tester, key: 'neutral_curl');
      await f.log(tester, '2026-01-01', [fixtureSet(curl, '40')]);
      setPhone(tester, width: 412, height: 1600);
      await tester.pumpWidget(
        f.wrap(const ProgressScreen(initialTarget: bwId)),
      );
      await settleReal(tester, ticks: 20);
      expect(find.byType(BodyweightView), findsOneWidget);
      expect(find.byType(ProgressExerciseSection), findsNothing);
      // A static header, not one that opens an exercise picker.
      expect(find.byKey(const Key('progress-exercise-header')), findsNothing);
      await tester.tap(find.byKey(const Key('bodyweight-summary')));
      await settleReal(tester, ticks: 5);
      expect(find.byType(ProgressExercisePicker), findsNothing);

      await tester.tap(find.byKey(const ValueKey('progress-section-exercise')));
      await settleReal(tester, ticks: 20);
      await tester.tap(find.byKey(const Key('progress-exercise-header')));
      await settleReal(tester, ticks: 10);
      final picker = find.byType(ProgressExercisePicker);
      expect(picker, findsOneWidget);
      expect(
        find.descendant(of: picker, matching: find.text(_l.bodyweightTitle)),
        findsNothing,
      );
      await tester.enterText(
        find.byKey(const Key('progress-picker-search')),
        'weight',
      );
      await settleReal(tester, ticks: 5);
      expect(
        find.descendant(
          of: picker,
          matching: find.byKey(const Key('progress-picker-no-match')),
        ),
        findsOneWidget,
      );
      await f.close(tester);
    },
  );
}
