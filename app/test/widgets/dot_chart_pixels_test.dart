import 'dart:math' as math;

import 'package:alkion/data/progress_weeks.dart';
import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/motion.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/widgets/dot_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/pixel_capture.dart';

// The dot charts draw one call per colour and the same pixels as with one
// rectangle per dot (the painters as they were at 75e47f41, copied below):
// every chart in use (Overview's weeks at 108 dp, the Muscles trend at
// 54 dp, the Muscles region bars, plain and emphasised) over every period,
// at rest and in each step of the sweep, selected or not, at two pixel
// ratios with whole and fractional offsets, in both themes.

WorkoutTokens _tokens(Brightness brightness) =>
    buildTheme(brightness, accents[0]).extension<WorkoutTokens>()!;

const _ratios = [1.0, 2.625];
const _offsets = [Offset.zero, Offset(.3, .7)];

/// Training-like weekly values with empty weeks, half steps and a peak.
List<num?> _weeks(int count) => [
  for (var i = 0; i < count; i++)
    i % 7 == 3 ? null : (i * 37 % 23) + (i.isEven ? .5 : 0) + 1,
];

Future<void> _expectPainterEqual(
  CustomPainter subject,
  CustomPainter reference,
  Size size,
  Color background,
  String reason,
) async {
  for (final ratio in _ratios) {
    for (final offset in _offsets) {
      final actual = await paintedBytes(
        subject.paint,
        size: size,
        pixelRatio: ratio,
        offset: offset,
        background: background,
      );
      final expected = await paintedBytes(
        reference.paint,
        size: size,
        pixelRatio: ratio,
        offset: offset,
        background: background,
      );
      expectSameBytes(actual, expected, reason: '$reason @$ratio $offset');
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final brightness in Brightness.values) {
    final t = _tokens(brightness);
    for (final (chart, height) in [('overview', 108.0), ('trend', 54.0)]) {
      for (final width in [288.0, 380.0]) {
        test('$chart columns ${width.round()} dp ${brightness.name}: every '
            'period, sweep step and selection is pixel-equal', () async {
          final rows = DotColumns.rowsFor(height);
          final size = Size(width, rows * dotPitch);
          for (final count in progressPeriods) {
            final values = _weeks(count);
            final max = values.fold<num>(0, (a, v) => math.max(a, v ?? 0));
            final steps = math.min(count, DotColumns.sweepTicks);
            final sweep = {
              for (var s = 0; s <= steps; s++) (s * count / steps).ceil(),
            };
            for (final selected in [null, count - 1, count ~/ 2]) {
              for (final visible in sweep) {
                await _expectPainterEqual(
                  DotColumnsPainter(
                    values: values,
                    max: max,
                    rows: rows,
                    selected: selected,
                    empty: t.surface3,
                    lit: t.dim,
                    accent: t.accent,
                    visible: visible,
                  ),
                  _ReferenceColumns(
                    values: values,
                    max: max,
                    rows: rows,
                    selected: selected,
                    empty: t.surface3,
                    lit: t.dim,
                    accent: t.accent,
                    visible: visible,
                  ),
                  size,
                  t.bg,
                  '$count weeks selected $selected visible $visible',
                );
              }
            }
          }
        });
      }
    }

    test('one-dot half steps and a chart too narrow to batch '
        '${brightness.name}', () async {
      // 52 one-dot columns with a half step in every lit column, the
      // selected one included.
      final halves = [for (var i = 0; i < 52; i++) i % 3 == 0 ? null : 19 + i];
      for (final (width, reason) in [
        (380.0, 'half steps'),
        // Slots under 5 dp: columns may touch, drawn one dot at a time.
        (200.0, 'narrow'),
        (60.0, 'overlapping'),
      ]) {
        for (final selected in [null, 4]) {
          await _expectPainterEqual(
            DotColumnsPainter(
              values: halves,
              max: 80,
              rows: 18,
              selected: selected,
              empty: t.surface3,
              lit: t.dim,
              accent: t.accent,
            ),
            _ReferenceColumns(
              values: halves,
              max: 80,
              rows: 18,
              selected: selected,
              empty: t.surface3,
              lit: t.dim,
              accent: t.accent,
            ),
            Size(width, 108),
            t.bg,
            '$reason selected $selected',
          );
        }
      }
    });

    test('region bars ${brightness.name}: every value, emphasis and sweep '
        'step is pixel-equal', () async {
      for (final width in [120.0, 204.0, 301.0]) {
        final size = Size(width, DotBar.height);
        final columns = DotBar.columnsFor(width);
        for (final value in [null, 0, 1, 37, 71, 142, 500]) {
          final all = DotBar.litColumns(value, 142, columns);
          final steps = math.min(all, DotBar.sweepTicks);
          for (final lit in [t.dim, t.accent]) {
            for (final visible in <int?>{
              null,
              for (var s = 0; s <= steps; s++)
                steps == 0 ? 0 : (s * all / steps).ceil(),
            }) {
              await _expectPainterEqual(
                DotBarPainter(
                  value: value,
                  max: 142,
                  empty: t.surface3,
                  lit: lit,
                  visible: visible,
                ),
                _ReferenceBar(
                  value: value,
                  max: 142,
                  empty: t.surface3,
                  lit: lit,
                  visible: visible,
                ),
                size,
                t.bg,
                'bar $width value $value visible $visible',
              );
            }
          }
        }
      }
    });
  }

  testWidgets('a sweeping chart on screen matches the reference in every '
      'frame', (tester) async {
    for (final brightness in Brightness.values) {
      final theme = buildTheme(brightness, accents[0]);
      tester.view.devicePixelRatio = 2.625;
      tester.view.physicalSize = const Size(412, 915) * 2.625;
      addTearDown(tester.view.reset);
      const chart = Key('chart');
      const reference = Key('reference');
      final values = _weeks(12);
      Widget app(Widget child, CustomPainter? old) => MaterialApp(
        theme: theme,
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16.3, 16, 0),
            child: Column(
              children: [
                RepaintBoundary(key: chart, child: child),
                RepaintBoundary(
                  key: reference,
                  child: old == null
                      ? const SizedBox()
                      : CustomPaint(
                          size: Size.copy(tester.getSize(find.byKey(chart))),
                          painter: old,
                        ),
                ),
              ],
            ),
          ),
        ),
      );
      final widgets = [
        DotColumns(
          key: ValueKey('columns-$brightness'),
          values: values,
          selected: 11,
          semanticsLabel: 'Weeks',
        ),
        SizedBox(
          key: ValueKey('bar-$brightness'),
          width: 204,
          child: const DotBar(value: 71, max: 142, emphasis: true),
        ),
      ];
      for (final widget in widgets) {
        await tester.pumpWidget(app(widget, null));
        final seen = <int?>{};
        // Each tick of the sweep, and one at rest.
        for (var tick = 0; tick <= DotColumns.sweepTicks; tick++) {
          final live = tester
              .widget<CustomPaint>(
                find.descendant(
                  of: find.byKey(chart),
                  matching: find.byType(CustomPaint),
                ),
              )
              .painter!;
          seen.add(switch (live) {
            DotColumnsPainter p => p.visible,
            DotBarPainter p => p.visible,
            _ => null,
          });
          await tester.pumpWidget(app(widget, _referenceOf(live)));
          final ratio = tester.view.devicePixelRatio;
          final actual = await boundaryBytes(tester, find.byKey(chart), ratio);
          final expected = await boundaryBytes(
            tester,
            find.byKey(reference),
            ratio,
          );
          expectSameBytes(actual, expected, reason: '${widget.key} tick $tick');
          await tester.pump(Motion.tick);
        }
        expect(seen.length, greaterThan(2), reason: 'mid-sweep states: $seen');
      }
    }
    await tester.pumpWidget(const SizedBox());
  });
}

/// The reference painter for what [live] paints.
CustomPainter _referenceOf(CustomPainter live) => switch (live) {
  DotColumnsPainter p => _ReferenceColumns(
    values: p.values,
    max: p.max,
    rows: p.rows,
    selected: p.selected,
    empty: p.empty,
    lit: p.lit,
    accent: p.accent,
    visible: p.visible,
  ),
  DotBarPainter p => _ReferenceBar(
    value: p.value,
    max: p.max,
    empty: p.empty,
    lit: p.lit,
    visible: p.visible,
  ),
  _ => throw ArgumentError.value(live),
};

// ── The painters as they were at 75e47f41 ───────────────────────────────────

class _ReferenceColumns extends CustomPainter {
  _ReferenceColumns({
    required this.values,
    required this.max,
    required this.rows,
    required this.selected,
    required this.empty,
    required this.lit,
    required this.accent,
    int? visible,
  }) : visible = visible ?? values.length;

  final List<num?> values;
  final num max;
  final int rows;
  final int? selected;
  final Color empty;
  final Color lit;
  final Color accent;
  final int visible;

  @override
  void paint(Canvas canvas, Size size) {
    final count = values.length;
    if (count == 0) return;
    final slot = size.width / count;
    final per = DotColumns.dotsPerColumn(size.width, count);
    final columnWidth = per * dotPitch - (dotPitch - dotSize);
    final emptyPaint = Paint()..color = empty;
    for (var i = 0; i < count; i++) {
      final on = i == selected;
      final color = on ? accent : lit;
      final litPaint = Paint()..color = color;
      final halfPaint = per == 1
          ? (Paint()
              ..color = color.withValues(
                alpha: color.a * DotColumnsPainter.halfAlpha,
              ))
          : litPaint;
      final x0 = (i * slot + (slot - columnWidth) / 2).roundToDouble();
      final (:full, :half) = i < visible
          ? dotLitRows(values[i], max, rows)
          : (full: 0, half: false);
      for (var r = 0; r < rows; r++) {
        final y = (rows - 1 - r) * dotPitch + (dotPitch - dotSize) / 2;
        for (var c = 0; c < per; c++) {
          final Paint paint;
          if (r < full) {
            paint = litPaint;
          } else if (half && r == full && (per == 1 || (c + r).isEven)) {
            paint = halfPaint;
          } else {
            paint = emptyPaint;
          }
          canvas.drawRect(
            Rect.fromLTWH(x0 + c * dotPitch, y, dotSize, dotSize),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(_ReferenceColumns old) => true;
}

class _ReferenceBar extends CustomPainter {
  _ReferenceBar({
    required this.value,
    required this.max,
    required this.empty,
    required this.lit,
    this.visible,
  });

  final num? value;
  final num max;
  final Color empty;
  final Color lit;
  final int? visible;

  @override
  void paint(Canvas canvas, Size size) {
    final columns = DotBar.columnsFor(size.width);
    final all = DotBar.litColumns(value, max, columns);
    final on = math.min(all, visible ?? all);
    final emptyPaint = Paint()..color = empty;
    final litPaint = Paint()..color = lit;
    for (var c = 0; c < columns; c++) {
      for (var r = 0; r < 2; r++) {
        canvas.drawRect(
          Rect.fromLTWH(c * dotPitch, r * dotPitch, dotSize, dotSize),
          c < on ? litPaint : emptyPaint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_ReferenceBar old) => true;
}
