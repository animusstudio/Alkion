import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/ui/body_figure.dart';
import 'package:alkion/ui/character_body.dart';
import 'package:alkion/widgets/split_card.dart';
import 'package:alkion/theme/alkion_icon.dart';

import '../support/l10n_harness.dart';
import '../support/icon_finders.dart';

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

final _twodays = [
  (day: _dayA, exerciseCount: 5, lastAgo: '3d ago'),
  (day: _dayB, exerciseCount: 4, lastAgo: '1w ago'),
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
      'Eyebrow shows UP NEXT for nextIndex slide, not always index 0',
      (tester) async {
        // nextIndex=1 → slide at index 1 should show 'UP NEXT',
        // slide at index 0 should show 'SWITCH TO ·'.
        await pumpWithTheme(
          tester,
          SplitCard(days: _twodays, nextIndex: 1, onStart: (_) {}),
        );
        await tester.pumpAndSettle();

        // Page starts at nextIndex=1, so 'UP NEXT' should be visible.
        expect(find.text('UP NEXT'), findsOneWidget);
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

    testWidgets('Initial slide shows UP NEXT when nextIndex=0', (tester) async {
      await pumpWithTheme(
        tester,
        SplitCard(days: _twodays, nextIndex: 0, onStart: (_) {}),
      );
      await tester.pumpAndSettle();

      expect(find.text('UP NEXT'), findsOneWidget);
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
            lastAgo: '2d ago',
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
            lastAgo: '2d ago',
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

  group('empty workout', () {
    for (final locale in const [Locale('en'), Locale('it')]) {
      testWidgets('is one card with one line (${locale.languageCode})', (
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
        // Beside the body figure, just the title and the one line: no
        // eyebrow, focus and hint.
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
          {l.todayCustomSession, l.plainTodayEmptyWorkout},
        );
        expect(find.text(l.splitStartEmpty), findsOneWidget);
      });
    }
  });
}
