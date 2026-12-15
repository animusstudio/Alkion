import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/theme/typography.dart';
import 'package:alkion/ui/progress_exercise.dart';
import 'package:alkion/ui/progress_exercise_picker.dart';
import 'package:alkion/ui/progress_screen.dart';
import 'package:alkion/widgets/section_label.dart';
import 'package:alkion/widgets/stat_band.dart';
import 'package:alkion/widgets/text_tabs.dart';

import '../support/app_fonts.dart';
import '../support/l10n_harness.dart';
import '../support/layout_expect.dart';
import '../support/screen_harness.dart';
import 'progress_exercise_fixture.dart';

void main() {
  setUpAll(preloadAppFonts);

  group('Progress over catalog evidence', () {
    // The stat labels ("BESTWERT", "MIGLIORE"), the log dates ("27 Sept.")
    // and the by-workout header all met a third of a narrow phone at large
    // text; the header, selector and pickers add long exercise, variation and
    // machine names.
    for (final (width, code) in [
      (320.0, 'de'),
      (320.0, 'it'),
      (320.0, 'es'),
      (412.0, 'en'),
    ]) {
      testWidgets('holds at ${width.round()}dp 2.0x $code', (tester) async {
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
        setPhone(tester, width: width, textScale: 2.0);
        await tester.pumpWidget(
          f.wrap(
            ProgressScreen(initialTarget: preacher.exerciseId),
            locale: Locale(code),
          ),
        );
        await settleReal(tester, ticks: 20);
        expect(
          find.byKey(const Key('progress-exercise-selector')),
          findsOneWidget,
        );
        await expectLayoutHoldsWhileScrolling(
          tester,
          find.byType(ProgressScreen),
          'Progress ${width.round()}dp $code',
        );
        for (final metric in const ['e1rm', 'volume', 'reps']) {
          final tab = find.byKey(Key('progress-metric-$metric'));
          await scrollIntoView(tester, find.byType(ProgressScreen), tab);
          await tester.tap(tab);
          await settleReal(tester, ticks: 5);
          await expectLayoutHoldsWhileScrolling(
            tester,
            find.byType(ProgressScreen),
            'Progress ${width.round()}dp $code $metric',
          );
        }

        Future<void> holds(Finder sheet, String name) async {
          expect(tester.takeException(), isNull);
          expectNoSplitWords(tester, within: sheet);
          await expectLayoutHoldsWhileScrolling(
            tester,
            sheet,
            'Progress picker $name ${width.round()}dp $code',
          );
        }

        // The exercise picker, plain and searched.
        final header = find.byKey(const Key('progress-exercise-header'));
        await scrollIntoView(tester, find.byType(ProgressScreen), header);
        await tester.tap(header);
        await settleReal(tester, ticks: 10);
        final picker = find.byType(ProgressExercisePicker);
        await holds(picker, 'exercises');
        await tester.enterText(
          find.byKey(const Key('progress-picker-search')),
          'preacher',
        );
        await settleReal(tester, ticks: 5);
        await holds(picker, 'search');
        Navigator.of(tester.element(picker)).pop();
        await settleReal(tester, ticks: 10);

        // The variation picker, with the long machine nickname.
        final selector = find.byKey(const Key('progress-exercise-selector'));
        await scrollIntoView(tester, find.byType(ProgressScreen), selector);
        await tester.tap(selector);
        await settleReal(tester, ticks: 10);
        final variations = find.byType(ProgressVariationPicker);
        expect(
          find.descendant(
            of: variations,
            matching: find.byType(ProgressPickerRow),
          ),
          findsNWidgets(3),
        );
        await holds(variations, 'variations');
        await f.close(tester);
      });
    }

    testWidgets('the empty state holds at 320dp 2.0x de', (tester) async {
      final f = ProgressCatalogFixture();
      await f.open(tester);
      await f.setup(tester, key: 'neutral_curl');
      setPhone(tester, width: 320, textScale: 2.0);
      await tester.pumpWidget(
        f.wrap(const ProgressScreen(), locale: const Locale('de')),
      );
      await settleReal(tester, ticks: 5);
      await tester.tap(find.byKey(const ValueKey('progress-section-exercise')));
      await settleReal(tester, ticks: 20);
      expect(find.byKey(const Key('progress-exercise-empty')), findsOneWidget);
      expectLayoutHolds(tester, 'Progress empty 320dp de');
      await f.close(tester);
    });
  });

  testWidgets('a long section label leaves its action whole on the row', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(
          size: Size(320, 800),
          textScaler: TextScaler.linear(2.0),
        ),
        child: wrapL10n(
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: SectionLabel(
              label: 'Serie migliore per allenamento',
              action: Text('12 allenamenti', style: WorkoutType.mono(size: 11)),
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expectNoSplitWords(tester);
    expectOneLine(tester, find.text('12 allenamenti'));
    expect(
      tester.getRect(find.text('12 allenamenti')).right,
      lessThanOrEqualTo(304.01),
    );
  });
  for (final code in ['en', 'de', 'es', 'it']) {
    testWidgets(
      'large-text metric tabs keep labels and 48dp targets in $code',
      (tester) async {
        final f = ProgressCatalogFixture();
        await f.open(tester);
        final curl = await f.setup(tester, key: 'neutral_curl');
        await f.log(tester, '2026-01-01', [fixtureSet(curl, '40')]);
        await f.log(tester, '2026-01-08', [fixtureSet(curl, '42.5')]);
        setPhone(tester, width: 320, height: 2400, textScale: 2.0);
        await tester.pumpWidget(
          f.wrap(const ProgressExerciseSection(), locale: Locale(code)),
        );
        await settleReal(tester, ticks: 20);
        final tabs = find.byKey(const Key('progress-exercise-metrics'));
        expect(tabs, findsOneWidget);
        for (final metric in kMetrics) {
          final rect = tester.getRect(
            find.byKey(Key('progress-metric-${metric.id}')),
          );
          expect(rect.width, greaterThanOrEqualTo(48));
          expect(rect.height, greaterThanOrEqualTo(48));
          expect(rect.right, lessThanOrEqualTo(320.1));
        }
        expectNoSplitWords(tester, within: tabs);
        await tester.tap(find.byKey(const Key('progress-metric-reps')));
        await settleReal(tester, ticks: 5);
        expect(
          tester
              .widget<TextTabs<String>>(
                find.byKey(const Key('progress-exercise-metrics')),
              )
              .selected,
          'reps',
        );
        expect(tester.takeException(), isNull);
        await f.close(tester);
      },
    );
  }

  testWidgets('the exercise header and selector use the theme press state, no '
      'accent ripple, and are at least 48 dp', (tester) async {
    final f = ProgressCatalogFixture();
    await f.open(tester);
    final neutral = await f.setup(tester, key: 'neutral_curl');
    final preacher = await f.setup(tester, key: 'preacher_neutral_curl');
    await f.log(tester, '2026-01-01', [
      fixtureSet(neutral, '40'),
      fixtureSet(preacher, '30'),
    ]);
    setPhone(tester, width: 412, height: 2400);
    await tester.pumpWidget(f.wrap(const ProgressExerciseSection()));
    await settleReal(tester, ticks: 20);
    for (final key in const [
      'progress-exercise-header',
      'progress-exercise-selector',
    ]) {
      final ink = find
          .descendant(
            of: find.byKey(Key(key)),
            matching: find.byType(InkWell),
            matchRoot: true,
          )
          .first;
      final widget = tester.widget<InkWell>(ink);
      expect(widget.splashColor, isNull, reason: key);
      expect(widget.highlightColor, isNull, reason: key);
      expect(widget.focusColor, isNull, reason: key);
      expect(widget.overlayColor, isNull, reason: key);
      expect(tester.getSize(ink).height, greaterThanOrEqualTo(48));
      // The press reaches the screen's edges.
      expect(tester.getSize(ink).width, 412);
    }
    await f.close(tester);
  });

  for (final (width, scale, code, wraps) in const [
    (412.0, 1.0, 'en', false),
    (320.0, 2.0, 'de', true),
  ]) {
    testWidgets(
      'the log label keeps its words; its count sits beside it when both '
      'fit, else under it (${width.round()}dp ${scale}x $code)',
      (tester) async {
        final f = ProgressCatalogFixture();
        await f.open(tester);
        final curl = await f.setup(tester, key: 'neutral_curl');
        await f.log(tester, '2026-01-01', [fixtureSet(curl, '40')]);
        await f.log(tester, '2026-01-08', [fixtureSet(curl, '42.5')]);
        setPhone(tester, width: width, height: 3000, textScale: scale);
        await tester.pumpWidget(
          f.wrap(
            ProgressExerciseSection(now: DateTime(2026, 12, 10)),
            locale: Locale(code),
          ),
        );
        await settleReal(tester, ticks: 20);
        final l = lookupAppLocalizations(Locale(code));
        final title = find.byKey(const Key('progress-exercise-log-title'));
        final count = find.byKey(const Key('progress-exercise-log-count'));
        final text = tester.widget<Text>(title);
        expect(
          text.data,
          l.progressByWorkout(l.progressMetricTopSet).toUpperCase(),
        );
        expect(text.maxLines, isNull);
        expect(text.overflow, isNot(TextOverflow.ellipsis));
        final titleRect = tester.getRect(title);
        final countRect = tester.getRect(count);
        if (wraps) {
          expect(countRect.top, greaterThanOrEqualTo(titleRect.bottom));
          expect(countRect.left, closeTo(16, .5));
        } else {
          expect(countRect.bottom, closeTo(titleRect.bottom, 1));
          expect(countRect.right, closeTo(width - 16, .5));
        }
        expectNoSplitWords(
          tester,
          within: find.byKey(const Key('progress-exercise-log-label')),
        );
        expect(tester.takeException(), isNull);
        await f.close(tester);
      },
    );
  }

  // A big number never overflows its cell at large text: three long German
  // figures share a 320dp row at 1.3x.
  testWidgets('three long stats fit a 320dp band at 1.3x in German', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(
          size: Size(320, 800),
          textScaler: TextScaler.linear(1.3),
        ),
        child: wrapL10n(
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: StatBand(
              cells: [
                StatCell(label: 'Aktuell', value: '+1 rep'),
                StatCell(label: 'Bestwert', value: '−2 reps'),
                StatCell(label: '12-Wochen-Δ', value: '102.5', unit: 'kg'),
              ],
            ),
          ),
          locale: const Locale('de'),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('−2 reps'), findsOneWidget);
    expectNoSplitWords(tester);
  });
}
