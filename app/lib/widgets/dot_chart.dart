import 'dart:math' as math;
import 'dart:ui' show PointMode;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../theme/motion.dart';
import 'state_motion.dart';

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
/// Each data set (the [values] and [max]) sweeps in once, columns lighting
/// left to right on the [Motion.tick], in at most [sweepTicks] ticks whatever
/// the column count. A rebuild with equal data, or a new selection, does not
/// replay it. Reduced motion, a muted [TickerMode] (a hidden tab), a hidden
/// route, a chart out of view and an [EntranceCover] show it whole.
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

  /// The longest sweep, in [Motion.tick]s.
  static final sweepTicks = Motion.ticksIn(Motion.slow);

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

        final slots = SizedBox(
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
        );
        Widget child = DotSweep(
          data: (values, top),
          count: count,
          ticks: sweepTicks,
          builder: (visible) => CustomPaint(
            painter: DotColumnsPainter(
              values: values,
              max: top,
              rows: rows,
              selected: current,
              empty: t.surface3,
              lit: t.dim,
              accent: t.accent,
              visible: visible,
            ),
            child: slots,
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

/// Lights [count] dots, columns or rows of a dot chart left to right, once
/// per data set: [builder] gets how many are lit, one more share per
/// [Motion.tick], all of them after at most [ticks] ticks. A new [data]
/// (compared with `==`, lists by their elements) sweeps again; equal data
/// never replays. It shows everything at once under reduced motion, a muted
/// [TickerMode], a hidden route, out of view, or when it mounts under an
/// [EntranceCover].
class DotSweep extends StatelessWidget {
  const DotSweep({
    super.key,
    required this.data,
    required this.count,
    required this.ticks,
    required this.builder,
  });

  /// The data set; a record of its values, compared element by element.
  final (List<num?>, num) data;
  final int count;
  final int ticks;
  final Widget Function(int visible) builder;

  @override
  Widget build(BuildContext context) {
    final steps = math.max(1, math.min(count, ticks));
    final duration = Motion.ticks(steps - 1);
    return EventProgress(
      event: _DataSet(data.$1, data.$2),
      onMount: !EntranceCover.of(context),
      duration: duration,
      curve: Motion.stepCurve,
      builder: (context, t) {
        if (t >= 1) return builder(count);
        final step = math.min(Motion.tickAt(duration * t) + 1, steps);
        return builder(math.min(count, (step * count / steps).ceil()));
      },
    );
  }
}

/// A data set compared by its elements.
@immutable
class _DataSet {
  const _DataSet(this.values, this.max);
  final List<num?> values;
  final num max;

  @override
  bool operator ==(Object other) =>
      other is _DataSet && other.max == max && listEquals(other.values, values);

  @override
  int get hashCode => Object.hash(max, Object.hashAll(values));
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
    int? visible,
  }) : visible = visible ?? values.length;

  final List<num?> values;
  final num max;
  final int rows;
  final int? selected;
  final Color empty;
  final Color lit;
  final Color accent;

  /// Columns lit so far by the sweep; the rest show only the empty grid.
  final int visible;

  /// A one-dot column's half step: the lit colour at half strength.
  static const double halfAlpha = .5;

  @override
  void paint(Canvas canvas, Size size) {
    final count = values.length;
    if (count == 0) return;
    final slot = size.width / count;
    final per = DotColumns.dotsPerColumn(size.width, count);
    final columnWidth = per * dotPitch - (dotPitch - dotSize);
    final lefts = [
      for (var i = 0; i < count; i++)
        (i * slot + (slot - columnWidth) / 2).roundToDouble(),
    ];
    // One draw call per colour needs dots that share no device pixel, so
    // their order cannot show. Within a column they are 2 dp apart; columns
    // narrower than their dots plus 1 dp (a chart far narrower than a
    // phone) are drawn one dot at a time in the original order instead.
    // (1 dp is at least one device pixel at every phone density.)
    var apart = true;
    for (var i = 1; i < count && apart; i++) {
      apart = lefts[i] - lefts[i - 1] >= columnWidth + 1;
    }
    final dots = rows * per;
    final emptyDots = _DotBatch(apart ? count * dots : 0);
    final litDots = _DotBatch(apart ? count * dots : 0);
    final accentDots = _DotBatch(apart ? dots : 0);
    final halfDots = _DotBatch(apart && per == 1 ? count : 0);
    final accentHalf = _DotBatch(apart && per == 1 ? 1 : 0);
    final emptyPaint = Paint()..color = empty;
    for (var i = 0; i < count; i++) {
      final on = i == selected;
      final color = on ? accent : lit;
      final litPaint = Paint()..color = color;
      final halfPaint = per == 1
          ? (Paint()..color = color.withValues(alpha: color.a * halfAlpha))
          : litPaint;
      final x0 = lefts[i];
      final (:full, :half) = i < visible
          ? dotLitRows(values[i], max, rows)
          : (full: 0, half: false);
      for (var r = 0; r < rows; r++) {
        final y = (rows - 1 - r) * dotPitch + (dotPitch - dotSize) / 2;
        for (var c = 0; c < per; c++) {
          final x = x0 + c * dotPitch;
          final _DotBatch batch;
          final Paint paint;
          if (r < full) {
            batch = on ? accentDots : litDots;
            paint = litPaint;
          } else if (half && r == full && (per == 1 || (c + r).isEven)) {
            batch = per == 1
                ? (on ? accentHalf : halfDots)
                : (on ? accentDots : litDots);
            paint = halfPaint;
          } else {
            batch = emptyDots;
            paint = emptyPaint;
          }
          if (apart) {
            batch.add(x, y);
          } else {
            canvas.drawRect(Rect.fromLTWH(x, y, dotSize, dotSize), paint);
          }
        }
      }
    }
    if (!apart) return;
    emptyDots.draw(canvas, empty);
    litDots.draw(canvas, lit);
    accentDots.draw(canvas, accent);
    halfDots.draw(canvas, lit.withValues(alpha: lit.a * halfAlpha));
    accentHalf.draw(canvas, accent.withValues(alpha: accent.a * halfAlpha));
  }

  @override
  bool shouldRepaint(DotColumnsPainter old) =>
      !listEquals(old.values, values) ||
      old.max != max ||
      old.rows != rows ||
      old.selected != selected ||
      old.empty != empty ||
      old.lit != lit ||
      old.accent != accent ||
      old.visible != visible;
}

/// A horizontal dot bar for ranked lists: two rows of dots across the width,
/// lit in proportion to [value] / [max], at least one column for a value above
/// zero. [emphasis] lights it in the accent. Decorative: the row's text
/// carries the number. It fills from the left whatever the text direction,
/// like [DotColumns]. Each value sweeps in once, its lit columns appearing
/// left to right in at most [sweepTicks] [Motion.tick]s (see [DotSweep]);
/// an emphasis change snaps.
///
/// A running workout adds two segments after the [value]: [live] (sets done
/// in the workout) in the lit colour at [DotBarPainter.fadedAlpha], then
/// [planned] (its sets not done yet) as a checker of the same faded dots.
/// Each segment that is above zero takes at least one column while columns
/// remain; together they stop at the bar's end.
class DotBar extends StatelessWidget {
  const DotBar({
    super.key,
    required this.value,
    required this.max,
    this.emphasis = false,
    this.live = 0,
    this.planned = 0,
  });

  final num? value;
  final num max;
  final bool emphasis;

  /// The workout's done part, after [value]; zero outside a workout.
  final num live;

  /// The workout's planned part, after [live]; zero outside a workout.
  final num planned;

  /// Height of the two rows.
  static const double height = dotPitch + dotSize;

  /// The longest sweep, in [Motion.tick]s.
  static const sweepTicks = 4;

  /// Columns that fit [width].
  static int columnsFor(double width) => (width / dotPitch + 1e-9).floor();

  /// Lit columns out of [columns] for [value] / [max].
  static int litColumns(num? value, num max, int columns) {
    if (value == null || value <= 0 || max <= 0 || columns <= 0) return 0;
    return math.max(1, (value / max * columns).round()).clamp(1, columns);
  }

  /// The end column of each segment out of [columns]: the value's lit
  /// columns, then where the live part and the planned part end.
  static ({int done, int live, int planned}) segmentColumns(
    num? value,
    num max,
    int columns, {
    num live = 0,
    num planned = 0,
  }) {
    final done = litColumns(value, max, columns);
    int after(int from, num total, num part) {
      if (part <= 0 || max <= 0 || from >= columns) return from;
      final end = (total / max * columns).round().clamp(0, columns);
      return math.max(from + 1, end).clamp(0, columns);
    }

    final base = value ?? 0;
    final liveEnd = after(done, base + live, live);
    final plannedEnd = after(liveEnd, base + live + planned, planned);
    return (done: done, live: liveEnd, planned: plannedEnd);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return ExcludeSemantics(
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: LayoutBuilder(
          builder: (context, box) {
            final on = segmentColumns(
              value,
              max,
              columnsFor(box.maxWidth),
              live: live,
              planned: planned,
            ).planned;
            return DotSweep(
              data: ([value, live, planned], max),
              count: on,
              ticks: sweepTicks,
              builder: (visible) => CustomPaint(
                size: Size.infinite,
                painter: DotBarPainter(
                  value: value,
                  max: max,
                  live: live,
                  planned: planned,
                  empty: t.surface3,
                  lit: emphasis ? t.accent : t.dim,
                  visible: visible,
                ),
              ),
            );
          },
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
    this.live = 0,
    this.planned = 0,
    this.visible,
  });

  final num? value;
  final num max;
  final num live;
  final num planned;
  final Color empty;
  final Color lit;

  /// Lit columns shown so far by the sweep, counting the live and planned
  /// ones; null shows them all.
  final int? visible;

  /// The live and planned dots: the lit colour at this strength.
  static const double fadedAlpha = .5;

  @override
  void paint(Canvas canvas, Size size) {
    final columns = DotBar.columnsFor(size.width);
    final ends = DotBar.segmentColumns(
      value,
      max,
      columns,
      live: live,
      planned: planned,
    );
    final shown = visible ?? ends.planned;
    // Two rows of [columns] dots 2 dp apart: lit, faded and empty dots, one
    // draw call each (a bar outside a workout has no faded dots).
    final litDots = _DotBatch(columns * 2);
    final fadedDots = _DotBatch(columns * 2);
    final emptyDots = _DotBatch(columns * 2);
    for (var c = 0; c < columns; c++) {
      for (var r = 0; r < 2; r++) {
        final _DotBatch batch;
        if (c >= shown) {
          batch = emptyDots;
        } else if (c < ends.done) {
          batch = litDots;
        } else if (c < ends.live) {
          batch = fadedDots;
        } else if (c < ends.planned) {
          // The planned part is a checker: one dot a column, alternating.
          batch = (c + r).isEven ? fadedDots : emptyDots;
        } else {
          batch = emptyDots;
        }
        batch.add(c * dotPitch, r * dotPitch);
      }
    }
    litDots.draw(canvas, lit);
    fadedDots.draw(canvas, lit.withValues(alpha: lit.a * fadedAlpha));
    emptyDots.draw(canvas, empty);
  }

  @override
  bool shouldRepaint(DotBarPainter old) =>
      old.value != value ||
      old.max != max ||
      old.live != live ||
      old.planned != planned ||
      old.empty != empty ||
      old.lit != lit ||
      old.visible != visible;
}

/// The [dotSize] squares of one colour, drawn in one call: a square-capped
/// point [dotSize] wide centred on each square covers exactly the pixels
/// a filled [dotSize] rectangle there does, anti-aliased edges included
/// (`test/widgets/dot_chart_pixels_test.dart`).
class _DotBatch {
  _DotBatch(int capacity) : _points = Float32List(capacity * 2);

  final Float32List _points;
  int _length = 0;

  /// Adds the square whose top left corner is at ([left], [top]).
  void add(double left, double top) {
    _points[_length++] = left + dotSize / 2;
    _points[_length++] = top + dotSize / 2;
  }

  void draw(Canvas canvas, Color color) {
    if (_length == 0) return;
    canvas.drawRawPoints(
      PointMode.points,
      _length == _points.length
          ? _points
          : Float32List.sublistView(_points, 0, _length),
      Paint()
        ..color = color
        ..strokeWidth = dotSize
        ..strokeCap = StrokeCap.square,
    );
  }
}
