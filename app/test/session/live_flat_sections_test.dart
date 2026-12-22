import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/session/active_session_screen.dart';
import 'package:alkion/session/catalog_set_values_editor.dart';
import 'package:alkion/session/live_set_card.dart';
import 'package:alkion/session/log_set_bar.dart';
import 'package:alkion/session/session_header.dart';
import 'package:alkion/widgets/rir_picker.dart';
import 'package:alkion/session/set_line.dart';
import 'package:alkion/theme/alkion_icon.dart';
import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/widgets/card.dart';
import 'package:alkion/widgets/tag.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../support/screen_harness.dart';

// The live workout follows the shared look (Today shared look plan, D10):
// an exercise is a section on the page, a header row, its sets and a
// hairline, never a card. The open set is flat like them (live workout
// usability plan, D10): a thin accent rail marks it, not a box.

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

/// The colours painted behind [target] by the header or the list alone, the
/// page's own colour included: none where the background shows through. What
/// holds both of them is the page itself.
List<Color> _fillsBehind(Finder target) {
  Set<Element> around(Finder of) => find
      .ancestor(
        of: of,
        matching: find.byWidgetPredicate(
          (w) => w is ColoredBox || w is DecoratedBox || w is Material,
          skipOffstage: false,
        ),
      )
      .evaluate()
      .toSet();
  final page = around(
    find.byType(SessionHeader),
  ).intersection(around(find.byType(ListView).first));
  return [
    for (final element in around(target).difference(page))
      switch (element.widget) {
        ColoredBox(:final color) => color,
        DecoratedBox(decoration: BoxDecoration(:final color?)) => color,
        Material(:final color?) => color,
        _ => const Color(0x00000000),
      },
  ].where((color) => color.a > 0).toList();
}

void main() {
  final harness = ScreenHarness();
  tearDown(harness.close);

  testWidgets('exercises are flat sections and the open set is flat too, '
      'marked only by its rail', (tester) async {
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
      expect(
        _fillsBehind(title),
        isEmpty,
        reason: 'exercise $id covers the background',
      );
      // Each section closes on its hairline, the one that can be seen.
      final rule = find.byKey(ValueKey('block-rule-$id'), skipOffstage: false);
      expect(rule, findsOneWidget);
      expect(
        tester
            .widget<ColoredBox>(
              find.descendant(
                of: rule,
                matching: find.byType(ColoredBox, skipOffstage: false),
                skipOffstage: false,
              ),
            )
            .color,
        tokens.lineSection,
      );
    }
    // The hairline closes the open exercise, not its last set.
    final open = controller.draft.blocks.first;
    expect(open.expanded, isTrue);
    expect(
      tester
              .getRect(
                find.byKey(
                  ValueKey('block-rule-${open.exercise.id}'),
                  skipOffstage: false,
                ),
              )
              .top -
          tester
              .getRect(
                find.byKey(ValueKey(open.allSets.last.id), skipOffstage: false),
              )
              .bottom,
      18,
    );
    final lines = find.byType(SetLine, skipOffstage: false);
    expect(lines, findsWidgets);
    for (var i = 0; i < lines.evaluate().length; i++) {
      expect(
        _boxesAround(lines.at(i), tokens),
        isEmpty,
        reason: 'set line $i sits in a filled or bordered box',
      );
    }
    // The open set is flat too (plan 2026-12-18 D10): nothing around it is
    // a box, and of its own parts only its inputs (the rulers, the RIR
    // chips), the rep-range tag and the rail draw anything.
    final live = find.byType(LiveSetCard);
    final title = find.byType(LiveSetTitle);
    expect(live, findsOneWidget);
    expect(title, findsOneWidget);
    expect(_boxesAround(live, tokens), isEmpty);
    expect(_boxesAround(title, tokens), isEmpty);
    for (final part in [live, title]) {
      expect(
        [
          for (final element
              in find
                  .descendant(
                    of: part,
                    matching: find.byWidgetPredicate(
                      (w) => w is DecoratedBox || w is ColoredBox,
                    ),
                  )
                  .evaluate())
            if (_draws(element, tokens) &&
                element.findAncestorWidgetOfExactType<RirPicker>() == null &&
                element
                        .findAncestorWidgetOfExactType<
                          CatalogSetValuesEditor
                        >() ==
                    null &&
                element.findAncestorWidgetOfExactType<Tag>() == null)
              element.widget,
        ],
        isEmpty,
        reason: 'the open set draws a fill or an outline of its own',
      );
    }
    // Its one mark is the rail: a 2dp accent line down its leading edge,
    // from the title row to the foot, and the only one on the screen.
    final rail = find.byKey(const Key('live-set-rail'), skipOffstage: false);
    expect(rail, findsOneWidget);
    expect(tester.widget<ColoredBox>(rail).color, tokens.accentText);
    final mark = tester.getRect(rail);
    expect(mark.width, 2);
    expect(mark.left, 16);
    expect(mark.top, tester.getRect(title).top);
    expect(mark.bottom, tester.getRect(live).bottom);
    // Closed, the set is a row like the others, still marked by the rail.
    await tester.tap(find.byKey(const Key('live-set-title')));
    await settleReal(tester, ticks: 12);
    expect(find.byType(LiveSetCard, skipOffstage: false), findsNothing);
    final closed = find.byWidgetPredicate((w) => w is SetLine && w.next);
    expect(closed, findsOneWidget);
    expect(_boxesAround(closed, tokens), isEmpty);
    expect(rail, findsOneWidget);
    expect(tester.getRect(rail).height, tester.getRect(closed).height);
    controller.focusSet(controller.liveSet!.set);
    await settleReal(tester, ticks: 12);
    expect(live, findsOneWidget);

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

  testWidgets('the header shows the background and no exercise scrolls '
      'behind it', (tester) async {
    await harness.open(tester);
    setPhone(tester, width: 412);
    final controller = ActiveSessionController()..seedForTest(longDraft());
    controller.startRest(90);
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
    await settleReal(tester, ticks: 12);
    for (final part in [
      find.byKey(const Key('session-title')),
      find.byKey(const Key('rest-clock')),
      find.descendant(
        of: find.byKey(const Key('session-minimize')),
        matching: find.byType(AlkionIcon),
      ),
      find.descendant(
        of: find.byKey(const Key('session-menu')),
        matching: find.byType(AlkionIcon),
      ),
      find.text('+30s', findRichText: true),
      find.text('Skip', findRichText: true),
    ]) {
      expect(part, findsOneWidget);
      expect(_fillsBehind(part), isEmpty, reason: '$part has a fill');
    }
    // The log bar stays opaque.
    final tokens = tester.element(find.byType(ActiveSessionScreen)).tokens;
    expect(
      find.descendant(
        of: find.byType(LogSetBar),
        matching: find.byWidgetPredicate(
          (w) =>
              w is DecoratedBox &&
              w.decoration is BoxDecoration &&
              (w.decoration as BoxDecoration).color == tokens.bg,
        ),
      ),
      findsWidgets,
    );
    // The list starts under the header's hairline and clips there, also
    // once it has scrolled.
    final list = find.byType(ListView).first;
    await tester.drag(list, const Offset(0, -240));
    await settleReal(tester, ticks: 4);
    expect(
      tester.getRect(list).top,
      tester.getRect(find.byType(SessionHeader)).bottom,
    );
    expect(tester.widget<ListView>(list).clipBehavior, Clip.hardEdge);
    await harness.unmount(tester);
  });

  testWidgets('a short, narrow phone with large text keeps room for the list '
      'under the header', (tester) async {
    await harness.open(tester);
    setPhone(tester, width: 320, height: 568, textScale: 2);
    final controller = ActiveSessionController()..seedForTest(longDraft());
    controller.startRest(90);
    await tester.pumpWidget(
      harness.wrap(
        const ActiveSessionScreen(),
        locale: const Locale('de'),
        extra: [
          ChangeNotifierProvider<ActiveSessionController>.value(
            value: controller,
          ),
        ],
      ),
    );
    await settleReal(tester, ticks: 12);
    expect(tester.takeException(), isNull);
    final list = tester.getRect(find.byType(ListView).first);
    expect(list.height, greaterThanOrEqualTo(568 / 5));
    expect(list.top, tester.getRect(find.byType(SessionHeader)).bottom);
    await harness.unmount(tester);
  });
}
