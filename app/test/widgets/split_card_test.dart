import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:alkion/data/body_workload.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/ui/body_figure.dart';
import 'package:alkion/ui/character_body.dart';
import 'package:alkion/ui/workload_top_muscles.dart';
import 'package:alkion/widgets/dot_chart.dart';
import 'package:alkion/widgets/fit_label.dart';
import 'package:alkion/widgets/split_card.dart';
import 'package:alkion/theme/alkion_icon.dart';

import '../support/l10n_harness.dart';
import '../support/icon_finders.dart';
import '../ui/body_region_workload.dart';

// ── helpers ───────────────────────────────────────────────────────────────────

/// A minimal [DayTemplate] for use in tests.
DayTemplate _makeDay({
  required String id,
  required String name,
  String? focus,
  int? scheduledWeekday,
  int position = 0,
}) {
  return DayTemplate(
    id: id,
    name: name,
    focus: focus,
    scheduledWeekday: scheduledWeekday,
    position: position,
    slots: const [],
  );
}

/// Pumps [widget] inside the localized workout-theme harness.
Future<void> pumpWithTheme(WidgetTester tester, Widget widget) async {
  await tester.pumpWidget(wrapL10n(SingleChildScrollView(child: widget)));
}

// ── fixtures ──────────────────────────────────────────────────────────────────

final _dayA = _makeDay(
  id: 'day-a',
  name: 'Upper A',
  focus: 'Push',
  scheduledWeekday: 0,
  position: 0,
);

final _dayB = _makeDay(
  id: 'day-b',
  name: 'Lower A',
  focus: 'Quad + Calf',
  scheduledWeekday: 1,
  position: 1,
);

final _workload = regionWorkload({'chest': 6, 'quads': 4});

final _twodays = [
  (day: _dayA, exerciseCount: 5, workload: _workload),
  (day: _dayB, exerciseCount: 4, workload: _workload),
];

// ── tests ─────────────────────────────────────────────────────────────────────

void main() {
  group('SplitCard', () {
    testWidgets('only selected visible page owns artwork', (tester) async {
      Widget card(bool visible) => SplitCard(
        days: _twodays,
        nextIndex: 0,
        visible: visible,
        onStart: (_) {},
      );
      await pumpWithTheme(tester, card(true));
      await tester.pumpAndSettle();
      expect(find.byType(CharacterBody, skipOffstage: false), findsOneWidget);
      await tester.drag(find.byType(PageView), const Offset(-500, 0));
      await tester.pumpAndSettle();
      expect(find.byType(CharacterBody, skipOffstage: false), findsOneWidget);
      await pumpWithTheme(tester, card(false));
      await tester.pumpAndSettle();
      expect(find.byType(CharacterBody, skipOffstage: false), findsNothing);
    });
    testWidgets(
      'Start on the initial day slide (nextIndex=0) calls onStart with that day',
      (tester) async {
        DayTemplate? received;
        bool called = false;

        await pumpWithTheme(
          tester,
          SplitCard(
            days: _twodays,
            nextIndex: 0,
            onStart: (d) {
              called = true;
              received = d;
            },
          ),
        );
        await tester.pumpAndSettle();

        // Tap the Start button — it is rendered as an InkWell child inside the
        // animated card; find by text label.
        await tester.tap(find.text('Start workout'));
        await tester.pumpAndSettle();

        expect(called, isTrue, reason: 'onStart should have been called');
        expect(
          received,
          equals(_dayA),
          reason: 'onStart should receive the day on the active slide',
        );
      },
    );

    testWidgets('Swiping to the Custom slide makes Start call onStart(null)', (
      tester,
    ) async {
      DayTemplate? received;
      bool called = false;

      await pumpWithTheme(
        tester,
        SplitCard(
          days: _twodays,
          nextIndex: 0,
          onStart: (d) {
            called = true;
            received = d;
          },
        ),
      );
      await tester.pumpAndSettle();

      // Drag through all day slides until the Custom slide is visible.
      // There are 2 day slides + 1 Custom slide = 3 slides total.
      // Starting at index 0, we drag left twice to reach the Custom slide.
      final pageView = find.byType(PageView);

      await tester.drag(pageView, const Offset(-500, 0));
      await tester.pumpAndSettle();

      await tester.drag(pageView, const Offset(-500, 0));
      await tester.pumpAndSettle();

      // Now on the Custom slide — button label should be 'Start empty'.
      expect(
        find.text('Start empty'),
        findsOneWidget,
        reason: 'Custom slide should show "Start empty" button',
      );

      await tester.tap(find.text('Start empty'));
      await tester.pumpAndSettle();

      expect(called, isTrue, reason: 'onStart should have been called');
      expect(
        received,
        isNull,
        reason: 'onStart should receive null for the Custom slide',
      );
    });

    testWidgets(
      'Eyebrow shows Up next for nextIndex slide, not always index 0',
      (tester) async {
        // nextIndex=1 → slide at index 1 should show 'Up next',
        // slide at index 0 should show 'Switch to ·'.
        await pumpWithTheme(
          tester,
          SplitCard(days: _twodays, nextIndex: 1, onStart: (_) {}),
        );
        await tester.pumpAndSettle();

        // Page starts at nextIndex=1, so 'Up next' should be visible.
        expect(find.text('Up next'), findsOneWidget);
      },
    );

    testWidgets('Navigating to Custom slide shows CustomSlide content', (
      tester,
    ) async {
      await pumpWithTheme(
        tester,
        SplitCard(days: _twodays, nextIndex: 0, onStart: (_) {}),
      );
      await tester.pumpAndSettle();

      final pageView = find.byType(PageView);

      // Drag past both day slides.
      await tester.drag(pageView, const Offset(-500, 0));
      await tester.pumpAndSettle();
      await tester.drag(pageView, const Offset(-500, 0));
      await tester.pumpAndSettle();

      expect(find.text('Custom'), findsOneWidget);
      expect(
        find.text(
          lookupAppLocalizations(const Locale('en')).plainTodayEmptyWorkout,
        ),
        findsOneWidget,
      );
    });

    testWidgets('Initial slide shows Up next when nextIndex=0', (tester) async {
      await pumpWithTheme(
        tester,
        SplitCard(days: _twodays, nextIndex: 0, onStart: (_) {}),
      );
      await tester.pumpAndSettle();

      expect(find.text('Up next'), findsOneWidget);
    });

    testWidgets('an outside selection moves the pager', (tester) async {
      Widget card(int? sel) => wrapL10n(
        SingleChildScrollView(
          child: SplitCard(
            days: _twodays,
            nextIndex: 0,
            selectedIndex: sel,
            onStart: (_) {},
          ),
        ),
      );
      await tester.pumpWidget(card(0));
      await tester.pumpAndSettle();
      await tester.pumpWidget(card(2)); // Custom
      await tester.pumpAndSettle();
      expect(find.text('Start empty'), findsOneWidget);
    });

    testWidgets('a swipe reports the new page', (tester) async {
      final pages = <int>[];
      await pumpWithTheme(
        tester,
        SplitCard(
          days: _twodays,
          nextIndex: 0,
          selectedIndex: 0,
          onSelectedChanged: pages.add,
          onStart: (_) {},
        ),
      );
      await tester.pumpAndSettle();
      await tester.drag(find.byType(PageView), const Offset(-500, 0));
      await tester.pumpAndSettle();
      expect(pages, [1]);
    });

    testWidgets('no pager dots or arrows remain', (tester) async {
      await pumpWithTheme(
        tester,
        SplitCard(days: _twodays, nextIndex: 0, onStart: (_) {}),
      );
      await tester.pumpAndSettle();
      // The only chevron is the workload entry's own.
      expect(
        findGlyph(AlkionGlyph.chevronRight).evaluate().length,
        find
            .descendant(
              of: find.byKey(const Key('body-workload-entry')),
              matching: findGlyph(AlkionGlyph.chevronRight),
            )
            .evaluate()
            .length,
      );
    });

    testWidgets(
      'reduced motion: an outside selection jumps the pager without tripping the animateToPage assert',
      (tester) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            FakeAccessibilityFeatures.allOn;
        addTearDown(() {
          tester.platformDispatcher.accessibilityFeaturesTestValue =
              const FakeAccessibilityFeatures();
        });

        Widget card(int? sel) => wrapL10n(
          SingleChildScrollView(
            child: SplitCard(
              days: _twodays,
              nextIndex: 0,
              selectedIndex: sel,
              onStart: (_) {},
            ),
          ),
        );
        await tester.pumpWidget(card(0));
        await tester.pump();
        await tester.pumpWidget(card(2)); // Custom, via didUpdateWidget
        await tester.pump();
        await tester.pump();

        expect(tester.takeException(), isNull);
        expect(find.text('Start empty'), findsOneWidget);
      },
    );

    testWidgets(
      'a driven jump across multiple pages reports no intermediate page',
      (tester) async {
        final threeDays = [
          ..._twodays,
          (
            day: _makeDay(
              id: 'day-c',
              name: 'Push B',
              scheduledWeekday: 2,
              position: 2,
            ),
            exerciseCount: 3,
            workload: _workload,
          ),
        ];
        final reported = <int>[];

        Widget card(int? sel) => wrapL10n(
          SingleChildScrollView(
            child: SplitCard(
              days: threeDays,
              nextIndex: 0,
              selectedIndex: sel,
              onSelectedChanged: reported.add,
              onStart: (_) {},
            ),
          ),
        );
        await tester.pumpWidget(card(0));
        await tester.pumpAndSettle();
        await tester.pumpWidget(card(3)); // jump straight to Custom (index 3)
        await tester.pumpAndSettle();

        // Only the final target (3) may be reported — never the pages the
        // animation crossed on the way there (1, 2).
        expect(reported, [3]);
      },
    );

    testWidgets(
      'tapping Start mid-drive launches the target day, not the intermediate page',
      (tester) async {
        final threeDays = [
          ..._twodays,
          (
            day: _makeDay(
              id: 'day-c',
              name: 'Push B',
              scheduledWeekday: 2,
              position: 2,
            ),
            exerciseCount: 3,
            workload: _workload,
          ),
        ];
        DayTemplate? received;
        var called = false;

        Widget card(int? sel) => wrapL10n(
          SingleChildScrollView(
            child: SplitCard(
              days: threeDays,
              nextIndex: 0,
              selectedIndex: sel,
              onStart: (d) {
                called = true;
                received = d;
              },
            ),
          ),
        );
        await tester.pumpWidget(card(0));
        await tester.pumpAndSettle();
        await tester.pumpWidget(card(3)); // drive toward Custom (index 3)
        await tester.pump(const Duration(milliseconds: 60));

        // Still mid-animation — but Start must target the destination (Custom).
        await tester.tap(find.textContaining('Start'), warnIfMissed: false);
        await tester.pumpAndSettle();

        expect(called, isTrue);
        expect(
          received,
          isNull,
          reason:
              'Start mid-drive should launch Custom, not the intermediate day',
        );
      },
    );
  });

  group('hero content', () {
    final l = lookupAppLocalizations(const Locale('en'));
    Finder row(String muscle) => find.byKey(ValueKey('workload-top-$muscle'));

    Future<void> pumpDay(WidgetTester tester, WorkoutWorkload workload) =>
        pumpWithTheme(
          tester,
          SplitCard(
            days: [(day: _dayA, exerciseCount: 5, workload: workload)],
            nextIndex: 0,
            onStart: (_) {},
          ),
        );

    testWidgets('name, state, count and the top four muscles with accent bars; '
        'no focus, estimate or last date', (tester) async {
      final semantics = tester.ensureSemantics();
      final workload = regionWorkload({
        'biceps': 2,
        'chest': 6,
        'calves': 1,
        'quads': 5,
        'shoulders': 4,
      });
      await pumpDay(tester, workload);
      await tester.pumpAndSettle();
      expect(find.text('Upper A'), findsOneWidget);
      expect(find.text(l.splitNextInRotation), findsOneWidget);
      expect(find.text(l.todayExerciseCount(5)), findsOneWidget);
      expect(find.text('Push'), findsNothing);
      for (final muscle in ['chest', 'quads', 'shoulders', 'biceps']) {
        expect(row(muscle), findsOneWidget, reason: muscle);
      }
      expect(row('calves'), findsNothing);
      final bars = tester.widgetList<DotBar>(find.byType(DotBar));
      expect(bars.map((b) => (b.value, b.max)), [
        (6, 6),
        (5, 6),
        (4, 6),
        (2, 6),
      ]);
      expect(bars.every((b) => b.emphasis), isTrue);
      expect(
        find.bySemanticsLabel('Chest 6, Quads 5, Shoulders 4, Biceps 2'),
        findsOneWidget,
      );
      semantics.dispose();
    });

    testWidgets('the bars match the sheet the entry opens, and the figure '
        'gives way to the one in the sheet', (tester) async {
      await pumpDay(tester, regionWorkload({'chest': 6, 'quads': 4}));
      await tester.pumpAndSettle();
      final entry = find.byKey(const Key('body-workload-entry'));
      final size = tester.getSize(entry);
      expect(size.height, greaterThanOrEqualTo(48));
      expect(size.width, greaterThanOrEqualTo(48));
      await tester.tap(entry);
      await tester.pumpAndSettle();
      for (final (muscle, count) in [('chest', '6'), ('quads', '4')]) {
        expect(
          tester.widget<Text>(find.byKey(ValueKey('body-count-$muscle'))).data,
          count,
        );
      }
      expect(find.byType(CharacterBody, skipOffstage: false), findsOneWidget);
      Navigator.of(tester.element(find.byType(BottomSheet))).pop();
      await tester.pumpAndSettle();
      expect(find.byType(CharacterBody, skipOffstage: false), findsOneWidget);
    });

    testWidgets('each page lists its own day while a swipe shows two', (
      tester,
    ) async {
      await pumpWithTheme(
        tester,
        SplitCard(
          days: [
            (
              day: _dayA,
              exerciseCount: 5,
              workload: regionWorkload({'chest': 6}),
            ),
            (
              day: _dayB,
              exerciseCount: 4,
              workload: regionWorkload({'quads': 4}),
            ),
          ],
          nextIndex: 0,
          onStart: (_) {},
        ),
      );
      await tester.pumpAndSettle();
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('Upper A')),
      );
      await gesture.moveBy(const Offset(-40, 0));
      await gesture.moveBy(const Offset(-260, 0));
      await tester.pump();
      Finder within(String name, String muscle) => find.descendant(
        of: find.ancestor(of: find.text(name), matching: find.byType(DaySlide)),
        matching: row(muscle),
      );
      expect(within('Upper A', 'chest'), findsOneWidget);
      expect(within('Lower A', 'quads'), findsOneWidget);
      expect(within('Lower A', 'chest'), findsNothing);
      await gesture.up();
      await tester.pumpAndSettle();
    });

    testWidgets('no mapped sets, loading and a failed read say so, and none '
        'moves Start', (tester) async {
      const mode = WorkoutWorkloadMode.planned;
      double startTop() =>
          tester.getTopLeft(find.byKey(const Key('today-start'))).dy;
      await pumpDay(tester, WorkoutWorkload.loading(mode));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('workload-top-muscles-state')),
        findsOneWidget,
      );
      expect(find.byType(DotBar), findsNothing);
      final top = startTop();
      for (final (workload, message, bars) in [
        (WorkoutWorkload.unavailable(mode), l.plainTodayCouldntLoad, 0),
        (regionWorkload(const {}), l.bodyEmpty, 0),
        (regionWorkload({'chest': 3}), null, 1),
        (regionWorkload({'chest': 3, 'back': 2, 'quads': 1}), null, 3),
      ]) {
        await pumpDay(tester, workload);
        await tester.pumpAndSettle();
        final state = find.byKey(const Key('hero-muscles-state'));
        if (message == null) {
          expect(state, findsNothing);
        } else {
          expect(tester.widget<FitLabel>(state).text, message);
        }
        expect(find.byType(DotBar), findsNWidgets(bars));
        expect(startTop(), top);
      }
    });
  });

  group('empty workout', () {
    for (final locale in const [Locale('en'), Locale('it')]) {
      testWidgets('is one page with one line (${locale.languageCode})', (
        tester,
      ) async {
        final l = lookupAppLocalizations(locale);
        await tester.pumpWidget(
          wrapL10n(
            SingleChildScrollView(
              child: SplitCard(days: const [], nextIndex: 0, onStart: (_) {}),
            ),
            locale: locale,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(SplitCard), findsOneWidget);
        expect(find.byType(CustomSlide), findsOneWidget);
        expect(find.byType(DaySlide), findsNothing);
        expect(find.text(l.todayCustomSession), findsOneWidget);
        expect(find.text(l.plainTodayEmptyWorkout), findsOneWidget);
        // Beside the body figure, just the title, the one line and the
        // workload entry: no state and no muscles it does not plan.
        Set<String?> texts(Finder of) => tester
            .widgetList<Text>(
              find.descendant(of: of, matching: find.byType(Text)),
            )
            .map((t) => t.data)
            .toSet();
        expect(
          texts(
            find.byType(CustomSlide),
          ).difference(texts(find.byType(BodyFigure))),
          {l.todayCustomSession, l.plainTodayEmptyWorkout, l.bodyWorkloadEntry},
        );
        expect(find.byType(WorkloadTopMuscles), findsNothing);
        expect(find.byKey(const Key('hero-muscles-state')), findsNothing);
        expect(find.byKey(const Key('body-workload-entry')), findsOneWidget);
        expect(find.text(l.splitStartEmpty), findsOneWidget);
      });
    }
  });
}
