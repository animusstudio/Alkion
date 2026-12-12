import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/widgets/line_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_fonts.dart';

/// The lowest (largest y) [line] reaches at [x], or null outside it.
double? _lineY(List<Offset> line, double x) {
  double? y;
  for (var i = 0; i < line.length - 1; i++) {
    final a = line[i], b = line[i + 1];
    if (x < a.dx || x > b.dx) continue;
    final at = b.dx == a.dx
        ? (a.dy > b.dy ? a.dy : b.dy)
        : a.dy + (b.dy - a.dy) * (x - a.dx) / (b.dx - a.dx);
    y = y == null || at > y ? at : y;
  }
  return y;
}

/// Every call the chart's painter makes, with its arguments.
typedef _Call = ({Symbol method, List<dynamic> args});

Future<List<_Call>> _paintCalls(
  WidgetTester tester,
  List<LineChartPoint> series,
) async {
  // Under reduced motion the chart paints once, at full progress.
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      FakeAccessibilityFeatures.allOn;
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildTheme(Brightness.dark, accents[0]),
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 380,
            child: LineChart(
              series: series,
              unit: 'kg',
              formatValue: (v) => v.toStringAsFixed(1),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  final calls = <_Call>[];
  expect(
    find.descendant(
      of: find.byType(LineChart),
      matching: find.byType(CustomPaint),
    ),
    paints..everything((method, args) {
      calls.add((method: method, args: args));
      return true;
    }),
  );
  return calls;
}

const _series = <LineChartPoint>[
  (date: '2026-07-01', value: 72.5, reps: 5),
  (date: '2026-08-01', value: 80, reps: 5),
  (date: '2026-09-01', value: 85, reps: 5),
  (date: '2026-09-20', value: 80, reps: 5),
  (date: '2026-12-09', value: 90, reps: 5),
];

void main() {
  setUpAll(preloadAppFonts);

  group('lineChartFillCells', () {
    const plot = Rect.fromLTWH(30, 10, 300, 160);
    const line = [
      Offset(40, 150),
      Offset(120, 60),
      Offset(200, 90),
      Offset(200, 120), // Two points on one x: the line is vertical here.
      Offset(320, 30),
    ];
    final cells = lineChartFillCells(line, plot, fade: 96);

    test('every dot lies below the line, clear of it across its width', () {
      expect(cells, isNotEmpty);
      const half = lineChartFillDot / 2;
      for (final c in cells) {
        for (final x in [c.dx - half, c.dx, c.dx + half]) {
          final y = _lineY(line, x)!;
          expect(
            c.dy - half,
            greaterThanOrEqualTo(y + lineChartFillClearance - 1e-9),
            reason: '$c sits within the clearance of the line',
          );
        }
      }
    });

    test('dots stay inside the plot and the line\'s x extent, on the grid', () {
      const half = lineChartFillDot / 2;
      for (final c in cells) {
        expect(c.dx - half, greaterThanOrEqualTo(line.first.dx));
        expect(c.dx + half, lessThanOrEqualTo(line.last.dx));
        expect(c.dy + half, lessThanOrEqualTo(plot.bottom));
        final col =
            (c.dx - plot.left - lineChartFillPitch / 2) / lineChartFillPitch;
        final row =
            (c.dy - plot.top - lineChartFillPitch / 2) / lineChartFillPitch;
        expect(col, closeTo(col.roundToDouble(), 1e-9));
        expect(row, closeTo(row.roundToDouble(), 1e-9));
      }
    });

    test('densest just under the line, thinning with depth', () {
      // Share of filled cells by depth band under the line.
      final bands = List.filled(4, 0);
      final slots = List.filled(4, 0);
      for (
        var x = plot.left + lineChartFillPitch / 2;
        x < plot.right;
        x += lineChartFillPitch
      ) {
        if (x - 2 < line.first.dx || x + 2 > line.last.dx) continue;
        final top = _lineY(line, x)! + lineChartFillClearance + 6;
        for (
          var y = plot.top + lineChartFillPitch / 2;
          y < plot.bottom;
          y += lineChartFillPitch
        ) {
          if (y < top) continue;
          final band = ((y - top) / 24).floor();
          if (band > 3) continue;
          slots[band]++;
          if (cells.contains(Offset(x, y))) bands[band]++;
        }
      }
      final shares = [for (var i = 0; i < 4; i++) bands[i] / slots[i]];
      for (var i = 1; i < 4; i++) {
        expect(shares[i], lessThan(shares[i - 1]), reason: '$shares');
      }
      expect(shares.first, lessThanOrEqualTo(lineChartFillDensity));
      // Nothing at the fade depth or below.
      for (final c in cells) {
        expect(c.dy - _lineY(line, c.dx)!, lessThan(96 + 12));
      }
    });

    test('the draw-in leaves out dots right of the reveal edge', () {
      final partial = lineChartFillCells(line, plot, fade: 96, revealX: 150);
      expect(partial, isNotEmpty);
      expect(partial.every((c) => c.dx <= 150), isTrue);
      expect(partial.length, lessThan(cells.length));
    });

    for (final (name, points) in const [
      ('a flat line', [Offset(40, 90), Offset(180, 90), Offset(320, 90)]),
      ('a two-point line', [Offset(40, 140), Offset(320, 40)]),
    ]) {
      test('$name: every dot under it, clear of it, inside the plot', () {
        final flat = lineChartFillCells(points, plot, fade: 96);
        expect(flat, isNotEmpty);
        const half = lineChartFillDot / 2;
        for (final c in flat) {
          for (final x in [c.dx - half, c.dx, c.dx + half]) {
            expect(
              c.dy - half,
              greaterThanOrEqualTo(
                _lineY(points, x)! + lineChartFillClearance - 1e-9,
              ),
            );
          }
          expect(c.dx - half, greaterThanOrEqualTo(points.first.dx));
          expect(c.dx + half, lessThanOrEqualTo(points.last.dx));
          expect(c.dy + half, lessThanOrEqualTo(plot.bottom));
          expect(plot.contains(c), isTrue);
        }
      });
    }

    test('a line of fewer than two points has no fill', () {
      expect(lineChartFillCells(const [Offset(40, 40)], plot, fade: 96), []);
    });
  });

  testWidgets('the chart paints the fill in one path under the line, square '
      'markers and no circles', (tester) async {
    final calls = await _paintCalls(tester, _series);
    final theme = buildTheme(Brightness.dark, accents[0]);
    final tokens = theme.extension<WorkoutTokens>()!;

    // No circle anywhere: markers are squares and no PR mark is drawn.
    expect(calls.where((c) => c.method == #drawCircle), isEmpty);
    expect(calls.where((c) => c.method == #drawPoints), isEmpty);
    expect(calls.where((c) => c.method == #drawRawPoints), isEmpty);

    // Markers: one 4 dp square per older point, the newest 7 dp, filled in
    // the accent and outlined in the page background.
    final rects = [
      for (final c in calls)
        if (c.method == #drawRect)
          (rect: c.args[0] as Rect, paint: c.args[1] as Paint),
    ];
    final small = [
      for (final r in rects)
        if (r.rect.width == lineChartMarker) r,
    ];
    expect(small, hasLength(_series.length - 1));
    for (final r in small) {
      expect(r.rect.height, lineChartMarker);
      expect(r.paint.color.toARGB32(), tokens.accentText.toARGB32());
    }
    final newest = [
      for (final r in rects)
        if (r.rect.width == lineChartLastMarker) r,
    ];
    expect(newest, hasLength(2));
    expect(newest.first.paint.style, PaintingStyle.fill);
    expect(newest.first.paint.color.toARGB32(), tokens.accentText.toARGB32());
    expect(newest.last.paint.style, PaintingStyle.stroke);
    expect(newest.last.paint.color.toARGB32(), tokens.bg.toARGB32());

    // The line runs through the marker centres, left to right.
    final line = [
      for (final r in [...small, newest.first]) r.rect.center,
    ];

    // The first path drawn is the fill: the accent at low alpha, in one
    // draw, before the line.
    final paths = [
      for (final c in calls)
        if (c.method == #drawPath)
          (path: c.args[0] as Path, paint: c.args[1] as Paint),
    ];
    expect(paths.length, greaterThanOrEqualTo(2));
    final fill = paths.first;
    expect(fill.paint.style, PaintingStyle.fill);
    expect(
      fill.paint.color.toARGB32(),
      tokens.accentText
          .withValues(alpha: tokens.accentText.a * lineChartFillAlpha)
          .toARGB32(),
    );
    expect(paths[1].paint.style, PaintingStyle.stroke);

    // Probe the fill on a fine grid: something is filled just under the
    // line, and nothing above it or within the clearance.
    var under = 0;
    for (var x = line.first.dx; x <= line.last.dx; x += 1) {
      final y = _lineY(line, x)!;
      for (var dy = -60.0; dy < lineChartFillClearance; dy += 1) {
        expect(
          fill.path.contains(Offset(x, y + dy)),
          isFalse,
          reason: 'filled at ${Offset(x, y + dy)}, above or on the line',
        );
      }
      for (var dy = lineChartFillClearance + 2; dy < 30; dy += 1) {
        if (fill.path.contains(Offset(x, y + dy))) under++;
      }
    }
    expect(under, greaterThan(0));
    // Nothing left of the first point or right of the newest.
    final bounds = fill.path.getBounds();
    expect(bounds.left, greaterThanOrEqualTo(line.first.dx - 1e-6));
    expect(bounds.right, lessThanOrEqualTo(line.last.dx + 1e-6));
  });

  for (final (name, series) in const <(String, List<LineChartPoint>)>[
    (
      'a flat series',
      [
        (date: '2026-07-01', value: 80, reps: 5),
        (date: '2026-08-01', value: 80, reps: 5),
        (date: '2026-09-01', value: 80, reps: 5),
      ],
    ),
    (
      'a two-point series',
      [
        (date: '2026-07-01', value: 72.5, reps: 5),
        (date: '2026-09-01', value: 80, reps: 5),
      ],
    ),
  ]) {
    testWidgets('$name: the fill stays under the line and inside the chart', (
      tester,
    ) async {
      final calls = await _paintCalls(tester, series);
      final rects = [
        for (final c in calls)
          if (c.method == #drawRect &&
              c.args[0] is Rect &&
              ((c.args[0] as Rect).width == lineChartMarker ||
                  ((c.args[0] as Rect).width == lineChartLastMarker &&
                      (c.args[1] as Paint).style == PaintingStyle.fill)))
            (c.args[0] as Rect).center,
      ];
      expect(rects, hasLength(series.length));
      final line = rects;
      final fill = [
        for (final c in calls)
          if (c.method == #drawPath) c.args[0] as Path,
      ].first;
      final bounds = fill.getBounds();
      expect(bounds.isEmpty, isFalse);
      final size = tester.getSize(find.byType(LineChart));
      expect(bounds.left, greaterThanOrEqualTo(line.first.dx - 1e-6));
      expect(bounds.right, lessThanOrEqualTo(line.last.dx + 1e-6));
      expect(bounds.bottom, lessThanOrEqualTo(size.height));
      for (var x = line.first.dx; x <= line.last.dx; x += 1) {
        final y = _lineY(line, x)!;
        for (var dy = -60.0; dy < lineChartFillClearance; dy += 1) {
          expect(
            fill.contains(Offset(x, y + dy)),
            isFalse,
            reason: 'filled at ${Offset(x, y + dy)}, above or on the line',
          );
        }
      }
    });
  }
}
