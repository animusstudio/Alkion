import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:alkion/theme/typography.dart';
import 'package:alkion/widgets/progress_widgets.dart';
import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/ui/progress_exercise_picker.dart';
import 'package:alkion/ui/progress_screen.dart';
import 'package:alkion/widgets/section_label.dart';
import 'package:alkion/theme/alkion_icon.dart';

import '../support/app_fonts.dart';
import '../support/l10n_harness.dart';
import '../support/layout_expect.dart';
import '../support/screen_harness.dart';
import '../support/icon_finders.dart';
import 'progress_exercise_fixture.dart';

void main() {
  setUpAll(preloadAppFonts);

  group('Progress over catalog evidence', () {
    // The stat labels ("BESTWERT", "MIGLIORE"), the trend title ("Andamento
    // Serie migliore"), the session-log dates ("27 Sept.") and the
    // by-session header all met a third of a narrow phone at large text; the
    // picker adds long family, variant and setup names.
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
          await scrollIntoView(
            tester,
            find.byType(ProgressScreen),
            find.byType(MetricTabs),
          );
          final tabs = tester.widget<MetricTabs>(find.byType(MetricTabs));
          tabs.onSelect(metric);
          await settleReal(tester, ticks: 5);
          await expectLayoutHoldsWhileScrolling(
            tester,
            find.byType(ProgressScreen),
            'Progress ${width.round()}dp $code $metric',
          );
        }

        // The picker at each level: families, variants, setups.
        await scrollIntoView(
          tester,
          find.byType(ProgressScreen),
          find.byKey(const Key('progress-exercise-selector')),
        );
        await tester.tap(find.byKey(const Key('progress-exercise-selector')));
        await settleReal(tester, ticks: 10);
        final picker = find.byType(ProgressExercisePicker);
        Future<void> holds(String level) async {
          expect(tester.takeException(), isNull);
          expectNoSplitWords(tester, within: picker);
          await expectLayoutHoldsWhileScrolling(
            tester,
            picker,
            'Progress picker $level ${width.round()}dp $code',
          );
        }

        await holds('families');
        await tester.enterText(
          find.byKey(const Key('progress-picker-search')),
          'preacher',
        );
        await settleReal(tester, ticks: 5);
        await holds('search');
        await tester.enterText(
          find.byKey(const Key('progress-picker-search')),
          '',
        );
        await settleReal(tester, ticks: 5);
        await tester.tap(
          find.byKey(
            const Key(
              'progress-picker-family:family:'
              '10000000-0000-4000-8000-000000000001',
            ),
          ),
        );
        await settleReal(tester, ticks: 10);
        await tester.tap(
          find.byKey(
            const Key(
              'progress-picker-variant:variant:'
              '10000000-0000-4000-8000-000000000011',
            ),
          ),
        );
        await settleReal(tester, ticks: 10);
        await holds('setups');
        await tester.tap(find.byKey(const Key('progress-picker-back')));
        await settleReal(tester, ticks: 10);
        await holds('variants');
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
              label: 'Serie migliore per sessione',
              action: Text('12 sessioni', style: WorkoutType.mono(size: 11)),
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expectNoSplitWords(tester);
    expectOneLine(tester, find.text('12 sessioni'));
    expect(
      tester.getRect(find.text('12 sessioni')).right,
      lessThanOrEqualTo(304.01),
    );
  });
  for (final code in ['en', 'de', 'es', 'it']) {
    testWidgets(
      'large-text metric controls keep labels and 48dp targets in $code',
      (tester) async {
        tester.view.physicalSize = const Size(320, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        String? picked;
        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2)),
            child: wrapL10n(
              Padding(
                padding: const EdgeInsets.all(16),
                child: MetricTabs(
                  selected: 'top',
                  onSelect: (id) => picked = id,
                ),
              ),
              locale: Locale(code),
            ),
          ),
        );
        final controls = find.descendant(
          of: find.byType(MetricTabs),
          matching: find.byType(InkWell),
        );
        expect(controls, findsNWidgets(4));
        for (final element in controls.evaluate()) {
          final rect = tester.getRect(find.byWidget(element.widget));
          expect(rect.width, greaterThanOrEqualTo(48));
          expect(rect.height, greaterThanOrEqualTo(48));
          expect(rect.right, lessThanOrEqualTo(304.1));
        }
        expectNoSplitWords(tester, within: find.byType(MetricTabs));
        await tester.tap(controls.last);
        expect(picked, 'reps');
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'progress selection uses neutral control colors and an accent focus state',
    (tester) async {
      final theme = buildTheme(Brightness.light, defaultWorkoutAccent);
      final tokens = theme.extension<WorkoutTokens>()!;
      await tester.pumpWidget(
        wrapL10n(
          Theme(
            data: theme,
            child: ProgressSelectorRow(
              icon: AlkionGlyph.workout,
              title: 'Bench press',
              subtitle: 'Chest',
              onTap: () {},
            ),
          ),
        ),
      );
      final icon = tester.widget<AlkionIcon>(findGlyph(AlkionGlyph.workout));
      expect(icon.color, tokens.text);
      final ink = tester.widget<InkWell>(find.byType(InkWell));
      expect(ink.focusColor, tokens.focus.withValues(alpha: .16));
      expect(
        tester.getSize(find.byType(ProgressSelectorRow)).height,
        greaterThanOrEqualTo(48),
      );
    },
  );
}
