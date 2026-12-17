import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/session/active_session_screen.dart';
import 'package:alkion/session/live_set_card.dart';
import 'package:alkion/session/set_line.dart';
import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/widgets/card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../support/screen_harness.dart';

// The live workout follows the shared look (Today shared look plan, D10):
// an exercise is a section on the page, a header row, its sets and a
// hairline, never a card. The live set is the one box among them.

/// Whether [element] draws a fill or a border of its own: a decorated box
/// with a colour, a border or a shape, or a coloured box other than the page.
bool _draws(Element element, WorkoutTokens tokens) => switch (element.widget) {
  DecoratedBox(decoration: BoxDecoration(:final color, :final border)) =>
    color != null || border != null,
  DecoratedBox() => true,
  ColoredBox(:final color) => color != tokens.bg && color.a > 0,
  _ => false,
};

/// The boxes under the live screen that hold [target]: none for a flat row.
List<Widget> _boxesAround(Finder target, WorkoutTokens tokens) => [
  for (final element
      in find
          .ancestor(
            of: target,
            matching: find.byWidgetPredicate(
              (w) => w is DecoratedBox || w is ColoredBox,
              skipOffstage: false,
            ),
          )
          .evaluate())
    if (element.findAncestorWidgetOfExactType<ActiveSessionScreen>() != null &&
        _draws(element, tokens))
      element.widget,
];

void main() {
  final harness = ScreenHarness();
  tearDown(harness.close);

  testWidgets('exercises are flat sections and the live set is the one box', (
    tester,
  ) async {
    await harness.open(tester);
    setPhone(tester, width: 412);
    final controller = ActiveSessionController()..seedForTest(longDraft());
    await tester.pumpWidget(
      harness.wrap(
        const ActiveSessionScreen(),
        extra: [
          ChangeNotifierProvider<ActiveSessionController>.value(
            value: controller,
          ),
        ],
      ),
    );
    await settleReal(tester, ticks: 10);
    final tokens = tester.element(find.byType(ActiveSessionScreen)).tokens;

    expect(find.byType(WCard, skipOffstage: false), findsNothing);
    final ids = [for (final b in controller.draft.blocks) b.exercise.id];
    expect(ids, hasLength(3));
    for (final id in ids) {
      final title = find.byKey(
        ValueKey('block-title-$id'),
        skipOffstage: false,
      );
      expect(title, findsOneWidget);
      expect(
        _boxesAround(title, tokens),
        isEmpty,
        reason: 'exercise $id sits in a filled or bordered box',
      );
      // Each section closes on its hairline.
      expect(
        find.byKey(ValueKey('block-rule-$id'), skipOffstage: false),
        findsOneWidget,
      );
    }
    final lines = find.byType(SetLine, skipOffstage: false);
    expect(lines, findsWidgets);
    for (var i = 0; i < lines.evaluate().length; i++) {
      expect(
        _boxesAround(lines.at(i), tokens),
        isEmpty,
        reason: 'set line $i sits in a filled or bordered box',
      );
    }
    // The live set keeps its box, and nothing around it adds another.
    final live = find.byType(LiveSetCard);
    expect(live, findsOneWidget);
    expect(_boxesAround(live, tokens), isEmpty);
    expect(
      find.descendant(
        of: live,
        matching: find.byWidgetPredicate(
          (w) =>
              w is DecoratedBox &&
              w.decoration is BoxDecoration &&
              (w.decoration as BoxDecoration).border != null,
        ),
      ),
      findsWidgets,
    );

    // Every control of a section keeps its 48dp target.
    for (final id in ids) {
      final menu = find.byKey(ValueKey('block-menu-$id'), skipOffstage: false);
      expect(menu, findsOneWidget);
      final size = tester.getSize(menu);
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
    }
    // Add exercise is a flat row at least 48dp tall.
    final l = AppLocalizations.of(
      tester.element(find.byType(ActiveSessionScreen)),
    );
    await tester.dragUntilVisible(
      find.text(l.sessionAddExercise),
      find.byType(ListView).first,
      const Offset(0, -300),
    );
    await settleReal(tester, ticks: 4);
    final add = find.widgetWithText(TextButton, l.sessionAddExercise);
    expect(add, findsOneWidget);
    // The pressable row itself, not the theme's padded tap area, which
    // stays 48dp around a shorter button.
    expect(
      tester
          .getSize(find.descendant(of: add, matching: find.byType(InkWell)))
          .height,
      greaterThanOrEqualTo(48),
    );
    await harness.unmount(tester);
  });
}
