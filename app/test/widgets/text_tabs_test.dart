import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/widgets/text_tabs.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_fonts.dart';
import '../support/layout_expect.dart';

void _phone(WidgetTester tester, double width, double textScale) {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = Size(width * 2, 915 * 2);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

final _theme = buildTheme(Brightness.dark, accents[0]);
final _tokens = _theme.extension<WorkoutTokens>()!;

Widget _app(Widget child) => MaterialApp(
  theme: _theme,
  home: Scaffold(
    body: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 40),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [child],
      ),
    ),
  ),
);

Key _option(String id) => ValueKey('tab-$id');

class _Weeks extends StatefulWidget {
  const _Weeks({this.log, this.reselected});
  final List<int>? log;
  final List<int>? reselected;

  @override
  State<_Weeks> createState() => _WeeksState();
}

class _WeeksState extends State<_Weeks> {
  int weeks = 12;

  @override
  Widget build(BuildContext context) => TextTabs<int>(
    caption: 'Weeks',
    trailing: '21 Sep – 13 Dec',
    options: [
      for (final w in const [4, 12, 26, 52])
        TextTab(
          value: w,
          label: '$w',
          key: _option('$w'),
          semanticsLabel: '$w weeks',
        ),
    ],
    selected: weeks,
    onSelected: (w) {
      widget.log?.add(w);
      setState(() => weeks = w);
    },
    onReselected: widget.reselected?.add,
  );
}

List<TextTab<String>> _metrics({bool long = false}) => [
  for (final (id, label) in [
    ('top', long ? 'Bester Satz' : 'Top set'),
    ('e1rm', long ? 'Geschätztes 1RM' : 'Est. 1RM'),
    ('volume', long ? 'Trainingsvolumen' : 'Volume'),
    ('reps', long ? 'Wiederholungen' : 'Reps'),
  ])
    TextTab(value: id, label: label, key: _option(id)),
];

Widget _metricTabs({bool long = false, String selected = 'top'}) =>
    TextTabs<String>(
      style: TextTabStyle.word,
      semanticsLabel: 'Metric',
      trailing: long ? '23 Trainingseinheiten' : '23 workouts',
      options: _metrics(long: long),
      selected: selected,
      onSelected: (_) {},
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(preloadAppFonts);

  for (final width in [320.0, 412.0]) {
    for (final scale in [1.0, 2.0]) {
      for (final long in [false, true]) {
        testWidgets('tabs at ${width}dp ${scale}x '
            '${long ? 'long' : 'short'} labels: no overflow, whole words, '
            '48 dp targets', (tester) async {
          _phone(tester, width, scale);
          for (final tabs in [const _Weeks(), _metricTabs(long: long)]) {
            await tester.pumpWidget(_app(tabs));
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            expectNoSplitWords(tester, within: find.byType(Scaffold));
            final page = tester.getRect(find.byType(Scaffold));
            for (final id in const [
              '4',
              '12',
              '26',
              '52',
              'top',
              'e1rm',
              'volume',
              'reps',
            ]) {
              final option = find.byKey(_option(id));
              if (option.evaluate().isEmpty) continue;
              final rect = tester.getRect(option);
              expect(rect.width, greaterThanOrEqualTo(48), reason: id);
              expect(rect.height, greaterThanOrEqualTo(48), reason: id);
              expect(rect.left, greaterThanOrEqualTo(page.left), reason: id);
              expect(rect.right, lessThanOrEqualTo(page.right), reason: id);
            }
          }
          await tester.pumpWidget(const SizedBox());
        });
      }
    }
  }

  testWidgets('labels line up with the page edges; targets stay inside', (
    tester,
  ) async {
    _phone(tester, 412, 1);
    await tester.pumpWidget(_app(_metricTabs()));
    await tester.pumpAndSettle();
    final page = tester.getRect(find.byType(TextTabs<String>));
    expect(page.left, 16);
    expect(page.right, 412 - 16);
    // The first label sits on the leading edge, its target inside the bounds.
    expect(tester.getTopLeft(find.text('TOP SET')).dx, page.left);
    final first = tester.getRect(find.byKey(_option('top')));
    expect(first.left, page.left);
    expect(first.width, greaterThanOrEqualTo(48));
    for (final id in const ['e1rm', 'volume', 'reps']) {
      final rect = tester.getRect(find.byKey(_option(id)));
      expect(rect.left, greaterThanOrEqualTo(page.left), reason: id);
      expect(rect.right, lessThanOrEqualTo(page.right), reason: id);
    }
    // The trailing text ends on the trailing edge, on the options' line.
    final trailing = tester.getRect(find.text('23 workouts'));
    expect(trailing.right, closeTo(page.right, .5));
    expect(
      trailing.center.dy,
      closeTo(tester.getCenter(find.text('TOP SET')).dy, 1),
    );

    // A caption sits flush with the leading edge; options follow it.
    await tester.pumpWidget(_app(const _Weeks()));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('WEEKS')).dx, page.left);
    expect(
      tester.getTopLeft(find.byKey(_option('4'))).dx,
      greaterThan(tester.getTopRight(find.text('WEEKS')).dx),
    );
  });

  testWidgets('a tap just inside either edge of the end options selects them', (
    tester,
  ) async {
    _phone(tester, 412, 1);
    for (final withCaption in [false, true]) {
      final log = <int>[];
      var selected = 26;
      await tester.pumpWidget(
        _app(
          StatefulBuilder(
            builder: (context, setState) => TextTabs<int>(
              caption: withCaption ? 'Weeks' : null,
              options: [
                for (final w in const [4, 12, 26, 52])
                  TextTab(value: w, label: '$w', key: _option('$w')),
              ],
              selected: selected,
              onSelected: (w) {
                log.add(w);
                setState(() => selected = w);
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      // Each end option, at each of its edges; alternating so every tap is a
      // change.
      for (final (id, leftEdge) in const [
        (4, true),
        (52, false),
        (4, false),
        (52, true),
      ]) {
        final rect = tester.getRect(find.byKey(_option('$id')));
        await tester.tapAt(
          leftEdge
              ? rect.centerLeft + const Offset(1, 0)
              : rect.centerRight - const Offset(1, 0),
        );
        await tester.pumpAndSettle();
        expect(log.last, id, reason: 'caption $withCaption, option $id');
      }
      expect(log, [4, 52, 4, 52]);
      // The first option's leading edge is the widget's own leading edge.
      if (!withCaption) {
        expect(
          tester.getRect(find.byKey(_option('4'))).left,
          tester.getRect(find.byType(TextTabs<int>)).left,
        );
      }
    }
  });

  testWidgets('tabs lay out under unbounded width', (tester) async {
    _phone(tester, 412, 1);
    await tester.pumpWidget(
      _app(
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: _metricTabs(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('23 workouts'), findsOneWidget);
  });

  testWidgets('the selected option is text with the only underline', (
    tester,
  ) async {
    _phone(tester, 412, 1);
    await tester.pumpWidget(_app(const _Weeks()));
    await tester.pumpAndSettle();
    final underline = find.byKey(const Key('text-tabs-underline'));
    expect(underline, findsOneWidget);
    expect(
      find.descendant(of: find.byKey(_option('12')), matching: underline),
      findsOneWidget,
    );
    final decoration =
        tester.widget<DecoratedBox>(underline).decoration as BoxDecoration;
    expect(decoration.border!.bottom.width, 1);
    expect(decoration.border!.bottom.color, _tokens.text);
    expect(decoration.color, isNull);
    // The underline spans the label, not the target.
    expect(
      tester.getSize(underline).width,
      tester.getSize(find.text('12')).width,
    );
    expect(tester.widget<Text>(find.text('12')).style!.color, _tokens.text);
    expect(tester.widget<Text>(find.text('4')).style!.color, _tokens.dim);
    // Same height selected or not.
    expect(
      tester.getSize(find.byKey(_option('12'))).height,
      tester.getSize(find.byKey(_option('4'))).height,
    );

    await tester.tap(find.byKey(_option('52')));
    await tester.pumpAndSettle();
    expect(underline, findsOneWidget);
    expect(
      find.descendant(of: find.byKey(_option('52')), matching: underline),
      findsOneWidget,
    );
    expect(tester.widget<Text>(find.text('12')).style!.color, _tokens.dim);
  });

  testWidgets('the chosen option tapped again reports itself only to '
      'onReselected', (tester) async {
    _phone(tester, 412, 1);
    final log = <int>[], reselected = <int>[];
    await tester.pumpWidget(_app(_Weeks(log: log, reselected: reselected)));
    await tester.tap(find.byKey(_option('12')));
    await tester.pumpAndSettle();
    expect(log, isEmpty);
    expect(reselected, [12]);
    await tester.tap(find.byKey(_option('26')));
    await tester.pumpAndSettle();
    expect(log, [26]);
    expect(reselected, [12]);
  });

  testWidgets('a tap chooses another option; the chosen one stays quiet', (
    tester,
  ) async {
    _phone(tester, 412, 1);
    final log = <int>[];
    await tester.pumpWidget(_app(_Weeks(log: log)));
    await tester.tap(find.byKey(_option('26')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(_option('26')));
    await tester.pumpAndSettle();
    expect(log, [26]);
    final ink = tester.widget<InkWell>(
      find.descendant(
        of: find.byKey(_option('4')),
        matching: find.byType(InkWell),
      ),
    );
    expect(ink.overlayColor, isNull);
    expect(ink.highlightColor, isNull);
    expect(ink.splashColor, isNull);
  });

  testWidgets(
    'semantics: buttons in one exclusive group, the chosen selected',
    (tester) async {
      final semantics = tester.ensureSemantics();
      _phone(tester, 412, 1);
      await tester.pumpWidget(_app(const _Weeks()));
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(find.byKey(_option('12'))),
        isSemantics(
          label: '12 weeks',
          isButton: true,
          isSelected: true,
          isInMutuallyExclusiveGroup: true,
          hasTapAction: true,
        ),
      );
      expect(
        tester.getSemantics(find.byKey(_option('4'))),
        isSemantics(
          label: '4 weeks',
          isButton: true,
          isSelected: false,
          isInMutuallyExclusiveGroup: true,
          hasTapAction: true,
        ),
      );
      // A spoken label keeps the option focusable for keyboard and switch use.
      for (final id in const ['4', '12']) {
        expect(
          tester.getSemantics(find.byKey(_option(id))),
          isSemantics(isFocusable: true),
          reason: id,
        );
      }
      // The caption names the group instead of being read on its own.
      expect(find.bySemanticsLabel('Weeks'), findsOneWidget);
      expect(find.bySemanticsLabel('WEEKS'), findsNothing);
      final four = tester.getSemantics(find.byKey(_option('4')));
      four.owner!.performAction(four.id, SemanticsAction.tap);
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(find.byKey(_option('4'))),
        isSemantics(isSelected: true),
      );

      // Without an override the visible label is spoken.
      await tester.pumpWidget(_app(_metricTabs()));
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(find.byKey(_option('volume'))),
        isSemantics(
          label: 'VOLUME',
          isButton: true,
          isSelected: false,
          isFocusable: true,
          hasTapAction: true,
        ),
      );
      expect(find.bySemanticsLabel('Metric'), findsOneWidget);
      semantics.dispose();
    },
  );

  testWidgets('long labels wrap onto another line when narrow', (tester) async {
    _phone(tester, 320, 2);
    await tester.pumpWidget(_app(_metricTabs(long: true)));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final tops = {
      for (final id in const ['top', 'e1rm', 'volume', 'reps'])
        tester.getTopLeft(find.byKey(_option(id))).dy,
    };
    expect(tops.length, greaterThan(1), reason: 'options wrap, not squeeze');
    // The trailing text moves under the options.
    expect(
      tester.getTopLeft(find.text('23 Trainingseinheiten')).dy,
      greaterThanOrEqualTo(
        tester.getBottomLeft(find.byKey(_option('reps'))).dy,
      ),
    );
  });

  testWidgets('number and word styles use mono 13 and uppercase 12', (
    tester,
  ) async {
    _phone(tester, 412, 1);
    await tester.pumpWidget(_app(const _Weeks()));
    final number = tester.widget<Text>(find.text('26')).style!;
    expect(number.fontSize, 13);
    expect(number.fontFamily, contains('SpaceMono'));
    await tester.pumpWidget(_app(_metricTabs()));
    final word = tester.widget<Text>(find.text('EST. 1RM')).style!;
    expect(word.fontSize, 12);
    expect(word.fontWeight, FontWeight.w500);
    expect(word.letterSpacing, .72);
    expect(word.fontFamily, contains('SpaceGrotesk'));
  });
}
