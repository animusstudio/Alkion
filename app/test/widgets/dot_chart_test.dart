import 'dart:ui' show PointMode;

import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/motion.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/widgets/dot_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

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
      padding: const EdgeInsets.all(16),
      child: Column(children: [child]),
    ),
  ),
);

/// A stateful host, as a screen holds the selection.
class _Host extends StatefulWidget {
  const _Host({super.key, required this.values, this.initial, this.log});
  final List<num?> values;
  final int? initial;
  final List<int>? log;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  late int? selected = widget.initial;

  @override
  Widget build(BuildContext context) => DotColumns(
    values: widget.values,
    selected: selected,
    semanticsLabel: 'Working sets per week',
    semanticsValue: (i) => 'Week ${i + 1}: ${widget.values[i] ?? 'none'}',
    onSelected: (i) {
      widget.log?.add(i);
      setState(() => selected = i);
    },
  );
}

DotColumnsPainter _painter(WidgetTester tester) =>
    tester
            .widget<CustomPaint>(
              find.descendant(
                of: find.byType(DotColumns),
                matching: find.byType(CustomPaint),
              ),
            )
            .painter!
        as DotColumnsPainter;

RenderObject _paintBox<T>(WidgetTester tester) => tester.renderObject(
  find.descendant(of: find.byType(T), matching: find.byType(CustomPaint)),
);

/// The colour (as ARGB; paint stores float32 channels) of every dot [box]
/// paints, in order: a rectangle is one dot, a batch of square-capped
/// points one dot per point.
List<int> _rectColors(RenderObject box) {
  final colors = <int>[];
  expect(
    box,
    paints..everything((method, arguments) {
      if (method == #drawRect) {
        colors.add((arguments[1] as Paint).color.toARGB32());
      }
      if (method == #drawRawPoints) {
        final paint = arguments[2] as Paint;
        expect(arguments[0], PointMode.points);
        expect(paint.strokeWidth, dotSize);
        expect(paint.strokeCap, StrokeCap.square);
        final points = (arguments[1] as List<double>).length ~/ 2;
        colors.addAll(List.filled(points, paint.color.toARGB32()));
      }
      return true;
    }),
  );
  return colors;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('lit rows', () {
    test('null, zero and negative light nothing', () {
      expect(dotLitRows(null, 10, 18), (full: 0, half: false));
      expect(dotLitRows(0, 10, 18), (full: 0, half: false));
      expect(dotLitRows(-3, 10, 18), (full: 0, half: false));
      expect(dotLitRows(5, 0, 18), (full: 0, half: false));
    });

    test('any value above zero lights at least one row', () {
      expect(dotLitRows(1, 1000, 18), (full: 1, half: false));
      // 0.9 of a row: the minimum row stands in for the half step.
      expect(dotLitRows(5, 100, 18), (full: 1, half: false));
    });

    test('a remainder of half a row or more lights a half step', () {
      // 18 rows, max 36: each row is 2.
      expect(dotLitRows(18, 36, 18), (full: 9, half: false));
      expect(dotLitRows(19, 36, 18), (full: 9, half: true));
      expect(dotLitRows(18.9, 36, 18), (full: 9, half: false));
      expect(dotLitRows(36, 36, 18), (full: 18, half: false));
    });

    test('an explicit max scales the column and caps it', () {
      expect(dotLitRows(50, 100, 18), (full: 9, half: false));
      expect(dotLitRows(50, 200, 18), (full: 4, half: true));
      expect(dotLitRows(300, 200, 18), (full: 18, half: false));
    });

    test('rows and dots per column follow the grid', () {
      expect(DotColumns.rowsFor(108), 18);
      expect(DotColumns.rowsFor(110), 18);
      expect(DotColumns.dotsPerColumn(380, 12), 4);
      expect(DotColumns.dotsPerColumn(288, 12), 3);
      expect(DotColumns.dotsPerColumn(380, 52), 1);
      expect(DotColumns.dotsPerColumn(380, 4), 8);
      expect(DotColumns.columnAt(-5, 380, 12), 0);
      expect(DotColumns.columnAt(379, 380, 12), 11);
      expect(DotColumns.columnAt(40, 380, 12), 1);
    });

    test('dot bar lights in proportion with a minimum of one column', () {
      expect(DotBar.columnsFor(204), 34);
      expect(DotBar.litColumns(142, 142, 34), 34);
      expect(DotBar.litColumns(71, 142, 34), 17);
      expect(DotBar.litColumns(1, 142, 34), 1);
      expect(DotBar.litColumns(0, 142, 34), 0);
      expect(DotBar.litColumns(null, 142, 34), 0);
      expect(DotBar.litColumns(500, 142, 34), 34);
    });
  });

  for (final width in [320.0, 412.0]) {
    for (final scale in [1.0, 2.0]) {
      for (final count in [4, 12, 52]) {
        testWidgets('$count columns at ${width}dp ${scale}x fit whole rows', (
          tester,
        ) async {
          _phone(tester, width, scale);
          await tester.pumpWidget(
            _app(
              _Host(
                values: [for (var i = 0; i < count; i++) i.isEven ? i : null],
                initial: count - 1,
              ),
            ),
          );
          expect(tester.takeException(), isNull);
          final size = tester.getSize(find.byType(DotColumns));
          expect(size.height, 108);
          expect(size.width, width - 32);
          // Every column's hit slot spans the full height.
          for (final i in [0, count - 1]) {
            final slot = tester.getRect(find.byKey(ValueKey('dot-column-$i')));
            expect(slot.height, 108);
            expect(slot.width, closeTo((width - 32) / count, .01));
          }
          await tester.pumpWidget(_app(const DotBar(value: 3, max: 9)));
          expect(tester.takeException(), isNull);
          expect(tester.getSize(find.byType(DotBar)).height, DotBar.height);
        });
      }
    }
  }

  testWidgets('a tap selects the nearest column', (tester) async {
    _phone(tester, 412, 1);
    final log = <int>[];
    await tester.pumpWidget(
      _app(_Host(values: const [3, 5, null, 0, 8, 2], initial: 5, log: log)),
    );
    await tester.tap(find.byKey(const ValueKey('dot-column-2')));
    await tester.pump();
    expect(log, [2]);
    expect(_painter(tester).selected, 2);
    // Near the top edge of a slot still selects it: the full height is live.
    final slot = tester.getRect(find.byKey(const ValueKey('dot-column-4')));
    await tester.tapAt(slot.topCenter + const Offset(0, 1));
    await tester.pump();
    expect(log, [2, 4]);
    // Tapping the selected column again changes nothing.
    await tester.tap(find.byKey(const ValueKey('dot-column-4')));
    await tester.pump();
    expect(log, [2, 4]);
  });

  testWidgets('a caller key names each column hit slot', (tester) async {
    _phone(tester, 412, 1);
    int? picked;
    await tester.pumpWidget(
      _app(
        DotColumns(
          values: const [1, 2, 3, 4],
          semanticsLabel: 'Trend',
          columnKey: (i) => ValueKey('region-week-$i'),
          onSelected: (i) => picked = i,
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('region-week-1')));
    expect(picked, 1);
    final chart = tester.getRect(find.byType(DotColumns));
    expect(
      tester.getCenter(find.byKey(const ValueKey('region-week-3'))),
      chart.topLeft + DotColumns.columnCenter(chart.size, 4, 3),
    );
  });

  testWidgets('a horizontal drag scrubs across columns', (tester) async {
    _phone(tester, 412, 1);
    final log = <int>[];
    await tester.pumpWidget(
      _app(_Host(values: List<num?>.filled(12, 4), initial: 0, log: log)),
    );
    final from = tester.getCenter(find.byKey(const ValueKey('dot-column-1')));
    final to = tester.getCenter(find.byKey(const ValueKey('dot-column-6')));
    final gesture = await tester.startGesture(from);
    for (var step = 1; step <= 10; step++) {
      await gesture.moveTo(Offset.lerp(from, to, step / 10)!);
      await tester.pump();
    }
    await gesture.up();
    await tester.pump();
    expect(log.last, 6);
    expect(log, containsAllInOrder([1, 3, 6]));
    // Only changes are reported.
    for (var i = 1; i < log.length; i++) {
      expect(log[i], isNot(log[i - 1]));
    }
    expect(_painter(tester).selected, 6);
  });

  testWidgets('a scrub past either edge clamps to the end columns', (
    tester,
  ) async {
    _phone(tester, 412, 1);
    final log = <int>[];
    await tester.pumpWidget(
      _app(_Host(values: List<num?>.filled(12, 4), initial: 5, log: log)),
    );
    final chart = tester.getRect(find.byType(DotColumns));
    final start = tester.getCenter(find.byKey(const ValueKey('dot-column-6')));
    final gesture = await tester.startGesture(start);
    for (final x in [start.dx - 60, chart.left + 2, chart.left - 40, 0.0]) {
      await gesture.moveTo(Offset(x, start.dy));
      await tester.pump();
    }
    expect(log.last, 0);
    for (final x in [chart.center.dx, chart.right - 2, chart.right + 40]) {
      await gesture.moveTo(Offset(x, start.dy));
      await tester.pump();
    }
    await gesture.up();
    await tester.pump();
    expect(log.last, 11);
    expect(log.where((i) => i < 0 || i > 11), isEmpty);
    expect(_painter(tester).selected, 11);
  });

  testWidgets('a vertical drag on the chart scrolls the page, not the chart', (
    tester,
  ) async {
    _phone(tester, 412, 1);
    final log = <int>[];
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: _theme,
        home: Scaffold(
          body: ListView(
            controller: controller,
            padding: const EdgeInsets.all(16),
            children: [
              const SizedBox(height: 300),
              _Host(values: List<num?>.filled(12, 4), initial: 0, log: log),
              const SizedBox(height: 1500),
            ],
          ),
        ),
      ),
    );
    final from = tester.getCenter(find.byKey(const ValueKey('dot-column-4')));
    await tester.dragFrom(from, const Offset(0, -200));
    await tester.pumpAndSettle();
    expect(controller.offset, greaterThan(100));
    expect(log, isEmpty);
    expect(_painter(tester).selected, 0);
  });

  testWidgets('columns run left to right under a right-to-left language', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    _phone(tester, 412, 1);
    final log = <int>[];
    await tester.pumpWidget(
      _app(
        Directionality(
          textDirection: TextDirection.rtl,
          child: _Host(values: const [1, 2, 3, 4], initial: 3, log: log),
        ),
      ),
    );
    final chart = tester.getRect(find.byType(DotColumns));
    final first = tester.getRect(find.byKey(const ValueKey('dot-column-0')));
    final last = tester.getRect(find.byKey(const ValueKey('dot-column-3')));
    expect(first.left, chart.left, reason: 'oldest column on the left');
    expect(last.right, chart.right);
    expect(
      first.center,
      chart.topLeft + DotColumns.columnCenter(chart.size, 4, 0),
    );
    // A tap on the left selects the first (oldest) column, as painted.
    await tester.tapAt(Offset(chart.left + 4, chart.center.dy));
    await tester.pump();
    expect(log, [0]);
    // A rightward scrub moves to later columns.
    final gesture = await tester.startGesture(first.center);
    await gesture.moveTo(Offset(first.center.dx + 40, first.center.dy));
    await tester.pump();
    await gesture.moveTo(last.center);
    await tester.pump();
    await gesture.up();
    expect(log.last, 3);
    // Increase still moves to the next (later) column.
    final node = tester.getSemantics(find.byType(DotColumns));
    expect(node.value, 'Week 4: 4');
    node.owner!.performAction(node.id, SemanticsAction.decrease);
    await tester.pump();
    expect(_painter(tester).selected, 2);
    semantics.dispose();
  });

  testWidgets('assistive technology gets one adjustable control', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    _phone(tester, 412, 1);
    await tester.pumpWidget(
      _app(_Host(values: const [3, 5, null, 8], initial: 1)),
    );
    final node = tester.getSemantics(find.byType(DotColumns));
    expect(node.label, 'Working sets per week');
    expect(node.value, 'Week 2: 5');
    expect(node.increasedValue, 'Week 3: none');
    expect(node.decreasedValue, 'Week 1: 3');
    expect(node.childrenCount, 0, reason: 'no node per column');
    expect(node, isSemantics(hasIncreaseAction: true, hasDecreaseAction: true));
    final owner = node.owner!;
    owner.performAction(node.id, SemanticsAction.increase);
    await tester.pump();
    expect(_painter(tester).selected, 2);
    expect(tester.getSemantics(find.byType(DotColumns)).value, 'Week 3: none');
    owner.performAction(node.id, SemanticsAction.increase);
    await tester.pump();
    final last = tester.getSemantics(find.byType(DotColumns));
    expect(last.value, 'Week 4: 8');
    // Clamped: no increase past the last column.
    expect(
      last,
      isSemantics(hasIncreaseAction: false, hasDecreaseAction: true),
    );
    owner.performAction(last.id, SemanticsAction.decrease);
    await tester.pump();
    expect(_painter(tester).selected, 2);
    semantics.dispose();
  });

  testWidgets('without a callback the chart is one labelled node', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    _phone(tester, 412, 1);
    await tester.pumpWidget(
      _app(const DotColumns(values: [1, 2, 3], semanticsLabel: 'Trend')),
    );
    final node = tester.getSemantics(find.byType(DotColumns));
    expect(node.label, 'Trend');
    expect(node.childrenCount, 0);
    expect(
      node,
      isSemantics(
        hasIncreaseAction: false,
        hasDecreaseAction: false,
        hasTapAction: false,
      ),
    );
    expect(
      find.descendant(
        of: find.byType(DotColumns),
        matching: find.byType(GestureDetector),
      ),
      findsNothing,
    );
    semantics.dispose();
  });

  testWidgets('dots use the tokens; the selected column is the accent', (
    tester,
  ) async {
    _phone(tester, 412, 1);
    await tester.pumpWidget(_app(const _Host(values: [4, 8, 2])));
    // Past the sweep in: the chart at rest.
    await tester.pump(Motion.slow);
    final painter = _painter(tester);
    expect(painter.empty, _tokens.surface3);
    expect(painter.lit, _tokens.dim);
    expect(painter.accent, _tokens.accent);
    final colors = _rectColors(_paintBox<DotColumns>(tester));
    expect(colors.toSet(), {
      _tokens.surface3.toARGB32(),
      _tokens.dim.toARGB32(),
    });
    // 4, 8 and 2 of 8: 9, 18 and 4.5 rows of 18. Three columns at 380 dp
    // are eight dots wide; the half row lights every other dot.
    expect(DotColumns.dotsPerColumn(380, 3), 8);
    expect(colors.where((c) => c == _tokens.dim.toARGB32()).length, 31 * 8 + 4);

    await tester.pumpWidget(
      _app(
        const _Host(key: ValueKey('selected'), values: [4, 8, 2], initial: 1),
      ),
    );
    await tester.pump(Motion.slow);
    final selected = _rectColors(_paintBox<DotColumns>(tester));
    expect(
      selected.where((c) => c == _tokens.accent.toARGB32()).length,
      18 * 8,
    );
    expect(
      selected.where((c) => c == _tokens.dim.toARGB32()).length,
      13 * 8 + 4,
    );
  });

  testWidgets('null and zero columns draw only the faint grid', (tester) async {
    _phone(tester, 412, 1);
    await tester.pumpWidget(_app(const _Host(values: [null, 0], initial: 0)));
    final colors = _rectColors(_paintBox<DotColumns>(tester));
    expect(colors, isNotEmpty);
    expect(colors.toSet(), {_tokens.surface3.toARGB32()});
  });

  testWidgets('a one-dot column draws its half step as one dimmer dot', (
    tester,
  ) async {
    _phone(tester, 412, 1);
    await tester.pumpWidget(
      _app(
        DotColumns(
          // 52 columns are one dot wide; 19 of 36 is 9.5 rows.
          values: [19, for (var i = 0; i < 51; i++) null],
          max: 36,
          semanticsLabel: 'Trend',
        ),
      ),
    );
    await tester.pump(Motion.slow);
    final colors = _rectColors(_paintBox<DotColumns>(tester));
    expect(colors.where((c) => c == _tokens.dim.toARGB32()).length, 9);
    final half = _tokens.dim.withValues(
      alpha: _tokens.dim.a * DotColumnsPainter.halfAlpha,
    );
    expect(colors.where((c) => c == half.toARGB32()).length, 1);
  });

  testWidgets('an explicit max reaches the painter', (tester) async {
    _phone(tester, 412, 1);
    await tester.pumpWidget(
      _app(const DotColumns(values: [1, 2], max: 10, semanticsLabel: 'Trend')),
    );
    expect(_painter(tester).max, 10);
    await tester.pumpWidget(
      _app(const DotColumns(values: [1, null, 7], semanticsLabel: 'Trend')),
    );
    expect(_painter(tester).max, 7);
  });

  test('repaint is exact', () {
    DotColumnsPainter p({List<num?> values = const [1, 2], int? selected}) =>
        DotColumnsPainter(
          values: values,
          max: 2,
          rows: 18,
          selected: selected,
          empty: _tokens.surface3,
          lit: _tokens.dim,
          accent: _tokens.accent,
        );
    expect(p().shouldRepaint(p(values: [1, 2])), isFalse);
    expect(p().shouldRepaint(p(values: [1, 3])), isTrue);
    expect(p().shouldRepaint(p(values: [1, null])), isTrue);
    expect(p().shouldRepaint(p(selected: 0)), isTrue);
    DotBarPainter bar(num? v, Color lit) =>
        DotBarPainter(value: v, max: 4, empty: _tokens.surface3, lit: lit);
    expect(bar(1, _tokens.dim).shouldRepaint(bar(1, _tokens.dim)), isFalse);
    expect(bar(1, _tokens.dim).shouldRepaint(bar(2, _tokens.dim)), isTrue);
    expect(bar(1, _tokens.dim).shouldRepaint(bar(1, _tokens.accent)), isTrue);
    DotBarPainter segments({num live = 0, num planned = 0}) => DotBarPainter(
      value: 1,
      max: 4,
      live: live,
      planned: planned,
      empty: _tokens.surface3,
      lit: _tokens.dim,
    );
    expect(segments(live: 1).shouldRepaint(segments(live: 1)), isFalse);
    expect(segments().shouldRepaint(segments(live: 1)), isTrue);
    expect(segments().shouldRepaint(segments(planned: 1)), isTrue);
  });

  testWidgets('a dot bar is decorative and lights its share', (tester) async {
    final semantics = tester.ensureSemantics();
    _phone(tester, 412, 1);
    await tester.pumpWidget(
      _app(const SizedBox(width: 204, child: DotBar(value: 71, max: 142))),
    );
    await tester.pump(Motion.slow);
    expect(
      find.descendant(
        of: find.byType(DotBar),
        matching: find.byType(ExcludeSemantics),
      ),
      findsOneWidget,
    );
    // 17 of 34 columns lit, two rows each.
    final colors = _rectColors(_paintBox<DotBar>(tester));
    expect(colors.length, 68);
    expect(colors.where((c) => c == _tokens.dim.toARGB32()).length, 34);
    expect(colors.take(34).toSet(), {_tokens.dim.toARGB32()});
    expect(colors.skip(34).toSet(), {_tokens.surface3.toARGB32()});

    await tester.pumpWidget(
      _app(
        const SizedBox(
          width: 204,
          child: DotBar(value: 1, max: 142, emphasis: true),
        ),
      ),
    );
    await tester.pump(Motion.slow);
    final emphasis = _rectColors(_paintBox<DotBar>(tester));
    expect(emphasis.take(2).toSet(), {_tokens.accent.toARGB32()});
    expect(emphasis.skip(2).toSet(), {_tokens.surface3.toARGB32()});
    semantics.dispose();
  });
}
