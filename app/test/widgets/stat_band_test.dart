import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/widgets/stat_band.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_fonts.dart';
import '../support/layout_expect.dart';

void _phone(WidgetTester tester, double width, double textScale) {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = Size(width * 2, 1600 * 2);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

Widget _app(Widget child) => MaterialApp(
  theme: buildTheme(Brightness.dark, accents[0]),
  home: Scaffold(
    body: SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: child,
      ),
    ),
  ),
);

Key _cell(int i) => ValueKey('band-cell-$i');

List<StatCell> _three({bool long = false}) => [
  StatCell(
    key: _cell(0),
    label: long ? 'Trainingseinheiten' : 'Workouts',
    value: '14',
  ),
  StatCell(key: _cell(1), label: long ? 'Bestleistungen' : 'PRs', value: '6'),
  StatCell(
    key: _cell(2),
    label: long ? 'Trainingsvolumen' : 'Volume',
    value: '90.4',
    unit: 't',
    detail: long ? '172 von 192 Arbeitssätzen' : '172 of 192 sets',
  ),
];

List<StatCell> _six({bool long = false}) => [
  StatCell(
    key: _cell(0),
    label: long ? 'Allenamenti' : 'Workouts',
    value: '36',
    detail: long ? '3,0 a settimana' : '3.0 per week',
  ),
  StatCell(
    key: _cell(1),
    label: long ? 'Serie allenanti' : 'Working sets',
    value: '2,508',
    detail: long ? '17 per allenamento' : '17 per workout',
  ),
  StatCell(
    key: _cell(2),
    label: long ? 'Settimane attive' : 'Active weeks',
    value: '49',
    unit: '/ 52',
  ),
  StatCell(key: _cell(3), label: 'PRs', value: '30'),
  StatCell(key: _cell(4), label: long ? 'Esercizi' : 'Exercises', value: '30'),
  StatCell(
    key: _cell(5),
    label: long ? 'Settimana più intensa' : 'Busiest week',
    value: '76',
    unit: long ? 'serie' : 'sets',
    detail: '14 Sep',
  ),
];

void _expectRow(WidgetTester tester, List<int> cells) {
  final first = tester.getRect(find.byKey(_cell(cells.first)));
  for (final i in cells.skip(1)) {
    final rect = tester.getRect(find.byKey(_cell(i)));
    expect(rect.top, first.top, reason: 'cell $i shares the row');
    expect(rect.width, closeTo(first.width, .01), reason: 'equal widths');
    expect(rect.height, closeTo(first.height, .01), reason: 'equal heights');
  }
}

void _expectStacked(WidgetTester tester, int count) {
  for (var i = 1; i < count; i++) {
    final above = tester.getRect(find.byKey(_cell(i - 1)));
    final rect = tester.getRect(find.byKey(_cell(i)));
    expect(rect.left, above.left, reason: 'cell $i stacks');
    expect(rect.top, greaterThan(above.bottom), reason: 'a hairline between');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(preloadAppFonts);

  for (final width in [320.0, 412.0]) {
    for (final scale in [1.0, 2.0]) {
      for (final long in [false, true]) {
        testWidgets('band and grid at ${width}dp ${scale}x '
            '${long ? 'long' : 'short'} labels: no overflow or split word', (
          tester,
        ) async {
          _phone(tester, width, scale);
          for (final (cells, columns) in [
            (_three(long: long), null),
            (_six(long: long), 2),
          ]) {
            await tester.pumpWidget(
              _app(StatBand(cells: cells, columns: columns)),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            expectNoSplitWords(tester, within: find.byType(StatBand));
            final band = tester.getRect(find.byType(StatBand));
            for (var i = 0; i < cells.length; i++) {
              final rect = tester.getRect(find.byKey(_cell(i)));
              expect(rect.left, greaterThanOrEqualTo(band.left));
              expect(rect.right, lessThanOrEqualTo(band.right + .01));
            }
          }
          await tester.pumpWidget(const SizedBox());
        });
      }
    }
  }

  testWidgets('three short cells share one row at 412dp in equal widths', (
    tester,
  ) async {
    _phone(tester, 412, 1);
    await tester.pumpWidget(_app(StatBand(cells: _three())));
    await tester.pumpAndSettle();
    _expectRow(tester, [0, 1, 2]);
    // The first cell's text sits on the band's leading edge.
    expect(
      tester.getTopLeft(find.text('WORKOUTS')).dx,
      tester.getTopLeft(find.byType(StatBand)).dx,
    );
    expect(find.text('t'), findsOneWidget);
    expect(find.text('172 of 192 sets'), findsOneWidget);
  });

  testWidgets('three short cells still share a row at 320dp', (tester) async {
    _phone(tester, 320, 1);
    await tester.pumpWidget(_app(StatBand(cells: _three())));
    await tester.pumpAndSettle();
    _expectRow(tester, [0, 1, 2]);
  });

  testWidgets('long labels at 320dp and 2.0x stack with hairlines between', (
    tester,
  ) async {
    _phone(tester, 320, 2);
    await tester.pumpWidget(_app(StatBand(cells: _three(long: true))));
    await tester.pumpAndSettle();
    _expectStacked(tester, 3);
    await tester.pumpWidget(
      _app(StatBand(cells: _six(long: true), columns: 2)),
    );
    await tester.pumpAndSettle();
    _expectStacked(tester, 6);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('grid mode lays six cells out in rows of two', (tester) async {
    _phone(tester, 412, 1);
    await tester.pumpWidget(_app(StatBand(cells: _six(), columns: 2)));
    await tester.pumpAndSettle();
    for (final row in [
      [0, 1],
      [2, 3],
      [4, 5],
    ]) {
      _expectRow(tester, row);
    }
    final first = tester.getRect(find.byKey(_cell(0)));
    final second = tester.getRect(find.byKey(_cell(2)));
    final third = tester.getRect(find.byKey(_cell(4)));
    expect(second.top, greaterThan(first.bottom));
    expect(third.top, greaterThan(second.bottom));
    expect(second.left, first.left);
    // Second column text starts after the rule and its wider gutter.
    expect(
      tester.getTopLeft(find.text('WORKING SETS')).dx -
          tester.getTopLeft(find.byKey(_cell(1))).dx,
      StatBand.gridGutter,
    );
  });

  testWidgets('the band draws only hairlines: no card, fill or radius', (
    tester,
  ) async {
    _phone(tester, 412, 1);
    for (final columns in [null, 2]) {
      await tester.pumpWidget(
        _app(
          StatBand(
            columns: columns,
            cells: [
              for (final c in _six())
                StatCell(
                  key: c.key,
                  label: c.label,
                  value: c.value,
                  unit: c.unit,
                  detail: c.detail,
                  onTap: () {},
                ),
            ].take(columns == null ? 3 : 6).toList(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Finder inBand(Type type) => find.descendant(
        of: find.byType(StatBand),
        matching: find.byType(type),
      );
      expect(inBand(Card), findsNothing);
      expect(inBand(Material), findsNothing);
      expect(inBand(ClipRRect), findsNothing);
      expect(inBand(Container), findsNothing);
      final t = tester.element(find.byType(StatBand)).tokens;
      for (final box in tester.widgetList<DecoratedBox>(inBand(DecoratedBox))) {
        final d = box.decoration as BoxDecoration;
        expect(d.color, isNull);
        expect(d.borderRadius, isNull);
        expect(d.border!.top.color, t.line);
      }
      final rules = inBand(ColoredBox);
      expect(rules, findsWidgets);
      for (final element in rules.evaluate()) {
        final size = (element.renderObject! as RenderBox).size;
        expect(
          size.width == 1 || size.height == 1,
          isTrue,
          reason: 'a fill other than a 1 dp rule: $size',
        );
        expect((element.widget as ColoredBox).color, t.line);
      }
    }
  });

  testWidgets('a semantics label is spoken instead of the shown value', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    _phone(tester, 412, 1);
    await tester.pumpWidget(
      _app(
        StatBand(
          cells: [
            StatCell(key: _cell(0), label: 'Workouts', value: '14'),
            StatCell(
              key: _cell(1),
              label: 'Volume',
              value: '—',
              unit: 't',
              semanticsLabel: 'Volume unavailable',
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('—'), findsOneWidget);
    final node = tester.getSemantics(find.byKey(_cell(1)));
    expect(node.label, contains('Volume unavailable'));
    expect(node.label, isNot(contains('—')));
    expect(node.label, isNot(contains('t\n')));
    expect(tester.getSemantics(find.byKey(_cell(0))).label, contains('14'));
    semantics.dispose();
  });

  testWidgets('an integer value counts up to the exact text', (tester) async {
    _phone(tester, 412, 1);
    await tester.pumpWidget(
      _app(
        StatBand(
          cells: [
            StatCell(
              key: _cell(0),
              label: 'Workouts',
              value: '14',
              countTo: 14,
            ),
            StatCell(key: _cell(1), label: 'PRs', value: '6', countTo: 6),
          ],
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 16));
    expect(find.text('14'), findsNothing);
    await tester.pumpAndSettle();
    expect(find.text('14'), findsOneWidget);
    expect(find.text('6'), findsOneWidget);
  });

  testWidgets('a tappable cell is a 48 dp button using the theme press', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    _phone(tester, 412, 1);
    var taps = 0;
    await tester.pumpWidget(
      _app(
        StatBand(
          cells: [
            StatCell(key: _cell(0), label: 'Workouts', value: '14'),
            StatCell(
              key: _cell(1),
              label: 'PRs',
              value: '6',
              onTap: () => taps++,
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(_cell(1)));
    await tester.pumpAndSettle();
    expect(taps, 1);
    final size = tester.getSize(find.byKey(_cell(1)));
    expect(size.height, greaterThanOrEqualTo(48));
    expect(size.width, greaterThanOrEqualTo(48));
    final ink = tester.widget<InkWell>(
      find.descendant(of: find.byKey(_cell(1)), matching: find.byType(InkWell)),
    );
    expect(ink.overlayColor, isNull);
    expect(ink.highlightColor, isNull);
    expect(ink.splashColor, isNull);
    expect(
      tester.getSemantics(find.byKey(_cell(1))),
      isSemantics(isButton: true, hasTapAction: true),
    );
    expect(
      find.descendant(of: find.byKey(_cell(0)), matching: find.byType(InkWell)),
      findsNothing,
    );
    semantics.dispose();
  });
}
