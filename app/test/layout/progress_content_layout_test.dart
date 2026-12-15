import 'package:alkion/data/bodyweight_repository.dart';
import 'package:alkion/ui/progress_exercise_picker.dart';
import 'package:alkion/ui/progress_screen.dart';
import 'package:alkion/util/dates.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_fonts.dart';
import '../support/layout_expect.dart';
import '../support/screen_harness.dart';
import '../ui/progress_exercise_fixture.dart';

/// The shell sweep reaches Progress through a store without the catalog
/// schema, so it only sees the unavailable state. This sweep opens the
/// content that changed, over catalog evidence: the Exercise header, its
/// variation selector, metric tabs and log, both pickers, and Bodyweight with
/// a full series. Overview and Muscles have their own full-grid sweeps beside
/// their widget tests, and every section with the switcher and header is swept
/// in `test/ui/progress_screen_test.dart` (A10 layout).
void main() {
  setUpAll(preloadAppFonts);

  for (final c in layoutConditions) {
    final name = describeCondition(c);

    testWidgets('Exercise header, selector, tabs, log and pickers hold at '
        '$name', (tester) async {
      final f = ProgressCatalogFixture();
      await f.open(tester);
      final neutral = await f.setup(tester, key: 'neutral_curl');
      final preacher = await f.setup(tester, key: 'preacher_neutral_curl');
      final long = await f.setup(
        tester,
        key: 'preacher_neutral_curl',
        setupId: 'long-setup',
        nickname: longExercise2,
      );
      final custom = await f.setup(tester, customName: longExercise);
      for (final (i, date) in const [
        '2026-08-03',
        '2026-08-17',
        '2026-09-27',
        '2026-10-12',
      ].indexed) {
        await f.log(tester, date, [
          fixtureSet(neutral, '${40 + i * 2.5}', reps: '${8 + i}'),
          fixtureSet(preacher, '${1000 + i * 10.25}', reps: '12'),
          fixtureSet(long, '22.75'),
          fixtureSet(custom, '${140 + i}'),
        ]);
      }
      setPhone(tester, width: c.width, textScale: c.textScale);
      await tester.pumpWidget(
        f.wrap(
          ProgressScreen(initialTarget: preacher.exerciseId),
          locale: c.locale,
        ),
      );
      await settleReal(tester, ticks: 20);
      for (final key in const [
        'progress-exercise-header',
        'progress-exercise-selector',
        'progress-exercise-metrics',
        'progress-exercise-stats',
        'progress-exercise-log-label',
      ]) {
        await scrollIntoView(
          tester,
          find.byType(ProgressScreen),
          find.byKey(Key(key)),
        );
        expect(find.byKey(Key(key)), findsOneWidget, reason: '$key $name');
      }
      await expectLayoutHoldsWhileScrolling(
        tester,
        find.byType(ProgressScreen),
        'Exercise $name',
      );

      Future<void> holds(Finder sheet, String what) async {
        expect(tester.takeException(), isNull);
        expectNoSplitWords(tester, within: sheet, where: '$what $name');
        await expectLayoutHoldsWhileScrolling(tester, sheet, '$what $name');
      }

      final header = find.byKey(const Key('progress-exercise-header'));
      await scrollIntoView(tester, find.byType(ProgressScreen), header);
      await tester.tap(header);
      await settleReal(tester, ticks: 10);
      final picker = find.byType(ProgressExercisePicker);
      await holds(picker, 'exercise picker');
      Navigator.of(tester.element(picker)).pop();
      await settleReal(tester, ticks: 10);

      final selector = find.byKey(const Key('progress-exercise-selector'));
      await scrollIntoView(tester, find.byType(ProgressScreen), selector);
      await tester.tap(selector);
      await settleReal(tester, ticks: 10);
      await holds(find.byType(ProgressVariationPicker), 'variation picker');
      await f.close(tester);
    });

    testWidgets('Bodyweight holds with a full series at $name', (tester) async {
      final f = ProgressCatalogFixture();
      await f.open(tester);
      await tester.runAsync(() async {
        final bw = BodyweightRepository.local(f.database);
        final today = DateTime.now();
        for (var i = 0; i < 30; i++) {
          await bw.logBodyweight(
            dateIso: isoDate(today.subtract(Duration(days: i * 3))),
            kg: 82.4 + i * 0.35,
          );
        }
      });
      setPhone(tester, width: c.width, textScale: c.textScale);
      await tester.pumpWidget(
        f.wrap(ProgressScreen(initialTarget: bwId), locale: c.locale),
      );
      await settleReal(tester, ticks: 20);
      for (final key in const ['bodyweight-stats', 'bodyweight-show-all']) {
        await scrollIntoView(
          tester,
          find.byType(ProgressScreen),
          find.byKey(Key(key)),
        );
        expect(find.byKey(Key(key)), findsOneWidget, reason: '$key $name');
      }
      await expectLayoutHoldsWhileScrolling(
        tester,
        find.byType(ProgressScreen),
        'Bodyweight $name',
      );
      await f.close(tester);
    });
  }
}
