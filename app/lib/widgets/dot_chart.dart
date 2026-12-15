import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Size of one square dot, in logical pixels.
const double dotSize = 4;

/// Distance from one dot to the next, across and down.
const double dotPitch = 6;

/// How many rows a column lights for one value: [full] whole rows, and
/// [half] when the next row is lit in the checker pattern.
typedef DotLit = ({int full, bool half});

/// The rows a value lights in a column of [rows] rows, scaled to [max].
///
/// Null, zero, negative or a non-positive [max] light nothing. Any value above
/// zero lights at least one row. A remainder of half a row or more lights the
/// next row as a half step, except when the minimum row already stands in for
/// it or the column is full. A value above [max] fills the column.
DotLit dotLitRows(num? value, num max, int rows) {
  if (value == null || value <= 0 || max <= 0 || rows <= 0) {
    return (full: 0, half: false);
  }
  final f = value / max * rows;
  if (f >= rows) return (full: rows, half: false);
  final full = (f + 1e-9).floor();
  if (full == 0) return (full: 1, half: false);
  return (full: full, half: f - full >= .5 && full < rows);
}

/// Dot-matrix columns: one column per value on a fixed square grid.
///
/// Dots are [dotSize] squares at a [dotPitch] pitch. The chart is [height]
/// rounded down to whole rows (108 dp gives 18). Each column is as many dots
/// wide as fit its equal slot of the width (1 to 8) and sits centred in it.
/// Empty cells are drawn faintly (`surface3`) so the grid reads; lit cells are
/// `dim`, the [selected] column's lit cells the accent. A partial step of half
/// a row or more lights the next row in a checker pattern, or one dimmer dot
/// in a one-dot column. The chart draws no numbers: the caller owns the text
/// readout.
///
/// With [onSelected], a tap selects the nearest column and a horizontal drag
/// scrubs across columns; the whole height is the hit area. Assistive
/// technology gets one adjustable control named [semanticsLabel], whose value
/// is [semanticsValue] of the selected column and whose increase and decrease
/// move the selection by one column, clamped. Without [onSelected] it is one
/// labelled node.
///
/// Widget tests tap column `i` through its hit slot, keyed by [columnKey]
/// (default `ValueKey('dot-column-$i')`): `tester.tap(find.byKey(key))` lands
/// in the middle of the slot. [columnCenter] gives the same point from the
/// chart's size. Columns run left to right whatever the text direction.
class DotColumns extends StatelessWidget {
  const DotColumns({
    super.key,
    required this.values,
    required this.semanticsLabel,
    this.semanticsValue,
    this.max,
    this.selected,
    this.onSelected,
    this.height = defaultHeight,
    this.columnKey,
  }) : assert(height >= dotPitch);

  /// One value per column, oldest first. Null is none and lights nothing.
  final List<num?> values;

  /// The value of a full column. Defaults to the largest value.
  final num? max;

  /// The selected column, drawn in the accent.
  final int? selected;
  final ValueChanged<int>? onSelected;

  /// The chart's spoken name.
  final String semanticsLabel;

  /// The spoken value of the column at an index (the selected one, and the
  /// ones increase and decrease would move to).
  final String Function(int index)? semanticsValue;

  /// Requested height; the chart uses whole rows of it.
  final double height;

  /// The key of each column's hit slot, for tests.
  final Key Function(int index)? columnKey;

  static const double defaultHeight = 108;
  static const int maxColumns = 52;

  /// Rows that fit [height].
  static int rowsFor(double height) => (height / dotPitch + 1e-9).floor();

  /// Dots across one column when [count] columns share [width].
  static int dotsPerColumn(double width, int count) {
    final slot = width / count;
    final gutter = count > 30 ? 2.5 : 5;
    return ((slot - gutter) / dotPitch).floor().clamp(1, 8);
  }

  /// The middle of column [index]'s slot in a chart of [size].
  static Offset columnCenter(Size size, int count, int index) =>
      Offset((index + .5) * size.width / count, size.height / 2);

  /// The column nearest to [dx] in a chart [width] wide.
  static int columnAt(double dx, double width, int count) =>
      (dx / (width / count)).floor().clamp(0, count - 1);

  @override
  Widget build(BuildContext context) {
    assert(values.isNotEmpty && values.length <= maxColumns);
    final t = context.tokens;
    final rows = rowsFor(height);
    final chartHeight = rows * dotPitch;
    final count = values.length;
    final top =
        max ?? values.fold<num>(0, (a, v) => v != null && v > a ? v : a);
    final onSelected = this.onSelected;
    final selected = this.selected;
    final current = selected != null && selected >= 0 && selected < count
        ? selected
        : null;

    Widget chart = LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth;
        void pick(double dx) {
          final i = columnAt(dx, width, count);
          if (i != current) onSelected!(i);
        }

        Widget child = CustomPaint(
          painter: DotColumnsPainter(
            values: values,
            max: top,
            rows: rows,
            selected: current,
            empty: t.surface3,
            lit: t.dim,
            accent: t.accent,
          ),
          child: SizedBox(
            width: width,
            height: chartHeight,
            child: Row(
              children: [
                for (var i = 0; i < count; i++)
                  SizedBox(
                    key: columnKey?.call(i) ?? ValueKey('dot-column-$i'),
                    width: width / count,
                    height: chartHeight,
                  ),
              ],
            ),
          ),
        );
        if (onSelected != null) {
          child = GestureDetector(
            behavior: HitTestBehavior.opaque,
            // A scrub starts where the finger lands, not after the slop.
            dragStartBehavior: DragStartBehavior.down,
            onTapUp: (d) => pick(d.localPosition.dx),
            onHorizontalDragStart: (d) => pick(d.localPosition.dx),
            onHorizontalDragUpdate: (d) => pick(d.localPosition.dx),
            child: child,
          );
        }
        return child;
      },
    );

    // Increased and decreased values are spoken only beside a current value
    // (the framework requires both or neither).
    final value = current == null ? null : semanticsValue?.call(current);
    String? valueAt(int i) => value == null ? null : semanticsValue!(i);
    final canMove = onSelected != null;
    final next = current == null ? 0 : current + 1;
    final previous = current == null ? count - 1 : current - 1;
    return Semantics(
      container: true,
      label: semanticsLabel,
      value: value,
      increasedValue: canMove && next < count ? valueAt(next) : null,
      decreasedValue: canMove && previous >= 0 ? valueAt(previous) : null,
      onIncrease: canMove && next < count ? () => onSelected(next) : null,
      onDecrease: canMove && previous >= 0 ? () => onSelected(previous) : null,
      child: ExcludeSemantics(
        // Time runs oldest to newest left to right in every locale: the hit
        // slots stay in the painter's order under a right-to-left language.
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: SizedBox(height: chartHeight, child: chart),
        ),
      ),
    );
  }
}

/// Paints [DotColumns]. Public for tests of its exact repaint rule.
class DotColumnsPainter extends CustomPainter {
  DotColumnsPainter({
    required this.values,
    required this.max,
    required this.rows,
    required this.selected,
    required this.empty,
    required this.lit,
    required this.accent,
  });

  final List<num?> values;
  final num max;
  final int rows;
  final int? selected;
  final Color empty;
  final Color lit;
  final Color accent;

  /// A one-dot column's half step: the lit colour at half strength.
  static const double halfAlpha = .5;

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
          ? (Paint()..color = color.withValues(alpha: color.a * halfAlpha))
          : litPaint;
      final x0 = (i * slot + (slot - columnWidth) / 2).roundToDouble();
      final (:full, :half) = dotLitRows(values[i], max, rows);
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
  bool shouldRepaint(DotColumnsPainter old) =>
      !listEquals(old.values, values) ||
      old.max != max ||
      old.rows != rows ||
      old.selected != selected ||
      old.empty != empty ||
      old.lit != lit ||
      old.accent != accent;
}

/// A horizontal dot bar for ranked lists: two rows of dots across the width,
/// lit in proportion to [value] / [max], at least one column for a value above
/// zero. [emphasis] lights it in the accent. Decorative: the row's text
/// carries the number. It fills from the left whatever the text direction,
/// like [DotColumns].
class DotBar extends StatelessWidget {
  const DotBar({
    super.key,
    required this.value,
    required this.max,
    this.emphasis = false,
  });

  final num? value;
  final num max;
  final bool emphasis;

  /// Height of the two rows.
  static const double height = dotPitch + dotSize;

  /// Columns that fit [width].
  static int columnsFor(double width) => (width / dotPitch + 1e-9).floor();

  /// Lit columns out of [columns] for [value] / [max].
  static int litColumns(num? value, num max, int columns) {
    if (value == null || value <= 0 || max <= 0 || columns <= 0) return 0;
    return math.max(1, (value / max * columns).round()).clamp(1, columns);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return ExcludeSemantics(
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: CustomPaint(
          painter: DotBarPainter(
            value: value,
            max: max,
            empty: t.surface3,
            lit: emphasis ? t.accent : t.dim,
          ),
        ),
      ),
    );
  }
}

/// Paints [DotBar]. Public for tests of its exact repaint rule.
class DotBarPainter extends CustomPainter {
  DotBarPainter({
    required this.value,
    required this.max,
    required this.empty,
    required this.lit,
  });

  final num? value;
  final num max;
  final Color empty;
  final Color lit;

  @override
  void paint(Canvas canvas, Size size) {
    final columns = DotBar.columnsFor(size.width);
    final on = DotBar.litColumns(value, max, columns);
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
  bool shouldRepaint(DotBarPainter old) =>
      old.value != value ||
      old.max != max ||
      old.empty != empty ||
      old.lit != lit;
}
