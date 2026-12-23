import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/ui/body_figure.dart';
import 'package:alkion/ui/plan_screen.dart';
import 'package:alkion/ui/split_tab.dart';
import 'package:alkion/ui/split_volume_card.dart';
import 'package:alkion/ui/targets_tab.dart';
import 'package:alkion/widgets/stepper.dart';
import 'package:alkion/widgets/plan_form.dart';
import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/ui/day_editor.dart';
import 'package:alkion/ui/day_view.dart';
import 'package:alkion/ui/exercise_editor.dart';
import 'package:alkion/ui/exercise_library_tab.dart';

import '../support/app_fonts.dart';
import '../support/l10n_harness.dart';
import '../support/layout_expect.dart';
import '../alkion/domains/local_screen_harness.dart';

void main() {
  setUpAll(preloadAppFonts);

  group('Plan over a real database', () {
    final harness = ScreenHarness();
    tearDown(harness.close);

    // The day cards' exercise count, the "new training day" button and the
    // targets rows' muscle names all ran out of room at 320dp and 2.0x.
    for (final code in ['en', 'de', 'es', 'it']) {
      testWidgets('the split and targets hold at 320dp 2.0x $code', (
        tester,
      ) async {
        await harness.open(tester);
        await tester.runAsync(
          () => harness.settings.setMuscleTargetsEnabled(true),
        );
        setPhone(tester, width: 320, textScale: 2.0);
        final locale = Locale(code);
        await tester.pumpWidget(
          harness.wrap(const Scaffold(body: PlanScreen()), locale: locale),
        );
        // The overview above the day cards, with its counts read. The seeded
        // exercises are not catalog-backed, so it maps no region.
        await settleUntilFound(
          tester,
          find.text(lookupAppLocalizations(locale).bodyEmpty),
          where: 'Plan split overview $code',
        );
        expect(find.byType(SplitVolumeCard), findsOneWidget);
        expect(find.byType(BodyFigure), findsOneWidget);
        await expectLayoutHoldsWhileScrolling(
          tester,
          find.byType(PlanScreen),
          'Plan split $code',
        );
        await tester.tap(
          find
              .descendant(
                of: find.byType(PlanScreen),
                matching: find.text(
                  lookupAppLocalizations(locale).planTabTargets,
                ),
              )
              .first,
        );
        await settleReal(tester, ticks: 15);
        expect(find.byType(BodyFigure), findsNothing);
        await expectLayoutHoldsWhileScrolling(
          tester,
          find.byType(PlanScreen),
          'Plan targets $code',
        );
        await harness.unmount(tester);
      });
    }

    // A day card opens the view; its Edit swaps in the editor, whose header
    // reads "Edit training day" beside Back.
    for (final code in ['en', 'de', 'es', 'it']) {
      testWidgets('a day view and its editor hold at 320dp 2.0x $code', (
        tester,
      ) async {
        await harness.open(tester);
        setPhone(tester, width: 320, textScale: 2.0);
        final locale = Locale(code);
        final l = lookupAppLocalizations(locale);
        await tester.pumpWidget(
          harness.wrap(const Scaffold(body: PlanScreen()), locale: locale),
        );
        final card = find.byWidgetPredicate(
          (w) => w is SplitDayCard && w.name == longDay,
        );
        await settleUntilFound(
          tester,
          find.byType(SplitVolumeCard),
          where: 'Plan split $code',
        );
        // At 2x the overview pushes the day cards below the first screen.
        await scrollIntoView(tester, find.byType(SplitTab), card);
        await tester.tap(card);
        await settleUntilFound(
          tester,
          find.byType(DayView),
          where: 'day view $code',
        );
        await settleReal(tester, ticks: 6);
        expect(find.byType(DayEditor), findsNothing);
        // The view's own figure; the list and its overview are gone.
        expect(find.byType(SplitVolumeCard), findsNothing);
        expect(find.byType(BodyFigure), findsOneWidget);
        expect(find.text(l.planTabSplit), findsOneWidget);
        final back = find.byKey(const Key('plan-editor-back'));
        expect(tester.getSize(back).width, greaterThanOrEqualTo(48));
        // The view's own body is swept by its own tests.
        expectLayoutHolds(tester, 'Plan day view $code');

        tester.widget<DayView>(find.byType(DayView)).onEdit();
        await settleUntilFound(
          tester,
          find.byType(TextInput),
          where: 'day editor $code',
        );
        await settleReal(tester, ticks: 6);
        expect(find.byType(DayView), findsNothing);
        expect(find.byType(BodyFigure), findsNothing);
        expect(find.text(l.planEditDay), findsOneWidget);
        await expectLayoutHoldsWhileScrolling(
          tester,
          find.byType(PlanScreen),
          'Plan day editor $code',
        );
        // An open exercise with its More row open: sets, reps, warm-ups and
        // RIR.
        final toggle = find
            .byWidgetPredicate(
              (w) =>
                  w.key is ValueKey<String> &&
                  (w.key! as ValueKey<String>).value.startsWith(
                    'day-slot-expand-',
                  ),
            )
            .first;
        await scrollIntoView(tester, find.byType(DayEditor), toggle);
        await tester.tap(toggle);
        await settleReal(tester, ticks: 6);
        await tester.pump(const Duration(seconds: 1));
        final more = find.byWidgetPredicate(
          (w) =>
              w.key is ValueKey<String> &&
              (w.key! as ValueKey<String>).value.startsWith('day-slot-more-'),
        );
        await scrollIntoView(tester, find.byType(DayEditor), more);
        await tester.tap(more);
        await settleReal(tester, ticks: 6);
        await tester.pump(const Duration(seconds: 1));
        expect(find.byKey(const Key('day-slot-warmups')), findsOneWidget);
        await expectLayoutHoldsWhileScrolling(
          tester,
          find.byType(PlanScreen),
          'Plan day editor open exercise $code',
        );
        await harness.unmount(tester);
      });
    }
  });

  Future<void> pumpTargets(WidgetTester tester, double scale) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(
          size: const Size(320, 900),
          textScaler: TextScaler.linear(scale),
        ),
        child: wrapL10n(TargetsList(targets: const {}, onChanged: (_, __) {})),
      ),
    );
  }

  testWidgets('a target row keeps its stepper beside the name at 1.0x', (
    tester,
  ) async {
    await pumpTargets(tester, 1.0);
    final name = tester.getRect(find.text('Hamstrings'));
    final stepper = tester.getRect(find.byType(WStepper).at(4));
    expect(stepper.left, greaterThan(name.right));
    expect(stepper.top, lessThan(name.bottom));
  });

  testWidgets('a target row puts its stepper under the name at 2.0x on 320dp', (
    tester,
  ) async {
    await pumpTargets(tester, 2.0);
    final label = find.text('Chest');
    final name = tester.getRect(label);
    final stepper = tester.getRect(find.byType(WStepper).first);
    expect(stepper.top, greaterThanOrEqualTo(name.bottom));
    expectOneLine(tester, label);
    expectNoSplitWords(tester);
    expect(tester.takeException(), isNull);
  });
  for (final brightness in Brightness.values) {
    testWidgets(
      'shared plan controls scale and retain focus/contrast in ${brightness.name}',
      (tester) async {
        tester.view.physicalSize = const Size(320, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final controller = TextEditingController(text: 'Bench press');
        addTearDown(controller.dispose);
        final theme = buildTheme(brightness, defaultWorkoutAccent);
        final tokens = theme.extension<WorkoutTokens>()!;
        var saved = false;
        await tester.pumpWidget(
          wrapL10n(
            Theme(
              data: theme,
              child: MediaQuery(
                data: const MediaQueryData(textScaler: TextScaler.linear(2)),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      Field(
                        label: 'Exercise name',
                        child: TextInput(controller: controller),
                      ),
                      PrimaryBtn(
                        'Save exercise',
                        enabled: true,
                        onTap: () => saved = true,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        final input = find.byType(TextField);
        expect(tester.getSize(input).height, greaterThanOrEqualTo(48));
        await tester.tap(input);
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<EditableText>(find.byType(EditableText))
              .focusNode
              .hasFocus,
          isTrue,
        );
        final border = tester
            .widget<TextField>(input)
            .decoration!
            .focusedBorder!;
        expect(border.borderSide.color, tokens.focus);
        expect(border.borderSide.width, 2);
        final button = tester.widget<FilledButton>(find.byType(FilledButton));
        final background = button.style!.backgroundColor!.resolve({});
        final foreground = button.style!.foregroundColor!.resolve({});
        expect(background, tokens.action);
        expect(
          contrastRatio(background!, foreground!),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          tester.getSize(find.byType(FilledButton)).height,
          greaterThanOrEqualTo(48),
        );
        expectNoSplitWords(tester);
        await tester.tap(find.byType(FilledButton));
        expect(saved, isTrue);
        expect(controller.text, 'Bench press');
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final code in ['de', 'it']) {
    for (final day in [true, false]) {
      testWidgets(
        '${day ? 'day' : 'exercise'} editor holds at 320dp 2x $code',
        (tester) async {
          final harness = ScreenHarness();
          addTearDown(harness.close);
          addTearDown(() => harness.unmount(tester));
          await harness.open(tester, withWorkoutHistory: true);
          setPhone(tester, width: 320, textScale: 2);
          final editor = day
              ? DayEditor(id: 'd1', onBack: () {})
              : ExerciseEditor(id: 'ex1', onBack: () {});
          await tester.pumpWidget(
            harness.wrap(Scaffold(body: editor), locale: Locale(code)),
          );
          await settleUntilFound(
            tester,
            find.byType(TextInput),
            where: 'loaded editor',
          );
          await expectLayoutHoldsWhileScrolling(
            tester,
            find.byType(day ? DayEditor : ExerciseEditor),
            'T5 editor $code',
          );
        },
      );
    }
  }

  for (final code in ['en', 'de', 'es', 'it']) {
    for (final width in [320.0, 412.0]) {
      for (final textScale in [1.0, 2.0]) {
        final where = '${width.round()}dp ${textScale}x $code';
        testWidgets('the day editor closed holds at $where', (tester) async {
          final harness = ScreenHarness();
          addTearDown(harness.close);
          addTearDown(() => harness.unmount(tester));
          await harness.open(tester);
          setPhone(tester, width: width, textScale: textScale);
          await tester.pumpWidget(
            harness.wrap(
              Scaffold(
                body: DayEditor(id: 'd1', onBack: () {}),
              ),
              locale: Locale(code),
            ),
          );
          await settleUntilFound(
            tester,
            find.byType(TextInput),
            where: 'loaded editor',
          );
          await settleReal(tester, ticks: 6);
          await expectLayoutHoldsWhileScrolling(
            tester,
            find.byType(DayEditor),
            where,
          );
          final add = find.widgetWithText(
            TextButton,
            lookupAppLocalizations(Locale(code)).dayEditorAddExercise,
          );
          await scrollIntoView(tester, find.byType(DayEditor), add);
          expect(tester.getSize(add).width, width, reason: where);
          expect(tester.getSize(add).height, greaterThanOrEqualTo(48));
          expectOneLine(
            tester,
            find.descendant(of: add, matching: find.byType(Text)),
          );
        });
      }
    }
  }

  for (final code in ['en', 'de', 'it']) {
    testWidgets('without the exercise catalog the Exercises tab shows only the '
        'not-included state in $code at 320dp 2x', (tester) async {
      final harness = ScreenHarness();
      addTearDown(harness.close);
      addTearDown(() => harness.unmount(tester));
      await harness.open(tester, withWorkoutHistory: true);
      setPhone(tester, width: 320, textScale: 2);
      final opened = <String>[];
      await tester.pumpWidget(
        harness.wrap(
          Scaffold(body: LibraryTab(onOpenEditor: opened.add)),
          locale: Locale(code),
        ),
      );
      final l = lookupAppLocalizations(Locale(code));
      await settleUntilFound(
        tester,
        find.text(l.catalogNotIncluded),
        where: 'not-included state',
      );
      expect(find.text(l.catalogNotIncludedTitle), findsOneWidget);
      // Stored exercises are not listed, and nothing creates one.
      expect(find.text('Bench Press'), findsNothing);
      expect(find.byType(PrimaryBtn), findsNothing);
      expect(find.byType(TextField), findsNothing);
      expectLayoutHolds(tester, 'Exercises not included $code');
      expect(opened, isEmpty);
      expect(tester.takeException(), isNull);
    });
  }
}
