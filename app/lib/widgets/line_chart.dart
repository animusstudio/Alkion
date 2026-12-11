import '../util/dates.dart' show qualifiedCalendarDate;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show DateFormat;

import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/typography.dart';

/// Each ISO date's position in [0, 1] between the first and last date, so a
/// chart's x spacing reflects time rather than entry order. Equal dates share
/// an x. When every date is the same (or there is one point) the points are
/// spaced evenly by index instead; an unparseable date also falls back to its
/// index fraction. Tolerates unsorted input (extremes are found, not assumed).
List<double> dateFractions(List<String> isoDates) {
  final n = isoDates.length;
  if (n == 1) return const [0];
  double byIndex(int i) => i / (n - 1);
  // Calendar days in UTC, so a daylight-saving change can't make a day 23 or
  // 25 hours long.
  final days = isoDates.map((d) {
    final p = qualifiedCalendarDate(d);
    return p == null ? null : DateTime.utc(p.year, p.month, p.day);
  }).toList();
  final valid = days.whereType<DateTime>().toList();
  if (valid.length < 2) return [for (var i = 0; i < n; i++) byIndex(i)];
  final first = valid.reduce((a, b) => a.isBefore(b) ? a : b);
  final last = valid.reduce((a, b) => a.isAfter(b) ? a : b);
  final span = last.difference(first).inHours;
  if (span == 0) return [for (var i = 0; i < n; i++) byIndex(i)];
  return [
    for (var i = 0; i < n; i++)
      days[i] == null ? byIndex(i) : days[i]!.difference(first).inHours / span,
  ];
}

/// Where the chart's month labels go, as fractions of the x axis: the first
/// month at the first point, each later month at its 1st day on the date
/// scale (see [dateFractions]). A label closer than [minGap] (a fraction of
/// the width) to the previous one is dropped. Falls back to the first point
/// of each month when the dates can't be placed on a time scale.
List<({int month, double fraction})> monthLabelPositions(
  List<String> isoDates, {
  double minGap = 0.12,
}) {
  final fractions = dateFractions(isoDates);
  final days = [
    for (final d in isoDates)
      if (qualifiedCalendarDate(d) case final p?)
        DateTime.utc(p.year, p.month, p.day),
  ];
  final out = <({int month, double fraction})>[];
  void add(int month, double f) {
    if (out.isNotEmpty && f - out.last.fraction < minGap) return;
    out.add((month: month, fraction: f));
  }

  if (days.length != isoDates.length || days.length < 2) {
    var last = -1;
    for (var i = 0; i < isoDates.length; i++) {
      final m = qualifiedCalendarDate(isoDates[i])?.month;
      if (m != null && m != last) {
        last = m;
        add(m, fractions[i]);
      }
    }
    return out;
  }
  final first = days.reduce((a, b) => a.isBefore(b) ? a : b);
  final lastDay = days.reduce((a, b) => a.isAfter(b) ? a : b);
  final span = lastDay.difference(first).inHours;
  add(first.month, 0);
  if (span == 0) return out;
  var m = DateTime.utc(first.year, first.month + 1);
  while (!m.isAfter(lastDay)) {
    add(m.month, m.difference(first).inHours / span);
    m = DateTime.utc(m.year, m.month + 1);
  }
  return out;
}

/// The chart's y domain before snapping to gridlines: the data's range plus
/// headroom. Data that never goes negative is never padded below zero, so no
/// negative gridline appears under it.
({double lo, double hi}) paddedYRange(List<double> values) {
  final min = values.reduce(math.min);
  final max = values.reduce(math.max);
  final span = math.max(max - min, 4.0);
  var lo = min - span * 0.18;
  if (min >= 0) lo = math.max(lo, 0);
  return (lo: lo, hi: max + span * 0.22);
}

/// The y axis's gridline values: round steps (1, 2, 2.5 or 5 × 10ⁿ) about
/// [target] of them apart, covering [lo]..[hi]. [label] shows only as many
/// decimals as the step needs, so neighbouring labels never read the same.
({List<double> values, String Function(double) label}) yAxisTicks(
  double lo,
  double hi, {
  int target = 4,
}) {
  if (!(hi > lo)) {
    lo -= 0.5;
    hi += 0.5;
  }
  final raw = (hi - lo) / target;
  final mag = math.pow(10, (math.log(raw) / math.ln10).floor()).toDouble();
  final nice = [
    1.0,
    2.0,
    2.5,
    5.0,
    10.0,
  ].firstWhere((m) => m * mag >= raw - 1e-12);
  final step = nice * mag;
  final start = (lo / step + 1e-9).floor();
  final end = (hi / step - 1e-9).ceil();
  // A 2.5 step needs one digit more than its magnitude (77.5, 0.25); the
  // label trims the ones it doesn't use (250.0 reads 250).
  final decimals =
      math.max(0, -(math.log(step) / math.ln10).floor()) +
      (nice == 2.5 ? 1 : 0);
  double snap(int k) => double.parse((k * step).toStringAsFixed(decimals + 2));
  return (
    values: [for (var k = start; k <= end; k++) snap(k)],
    label: (v) {
      final t = v.toStringAsFixed(decimals);
      return t.contains('.') ? t.replaceAll(RegExp(r'\.?0+$'), '') : t;
    },
  );
}

/// Where to put the chart's last-point value label so it never covers the
/// line: right of [point] if it fits, else left. When [previous] is given,
/// place the chip on the vertical side opposite the incoming segment direction
/// — below the point if the segment comes from above, above if from below —
/// flipping to the other side if that overflows the canvas. Always clamped
/// inside [canvas].
Offset valueLabelOrigin({
  required Offset point,
  required Size label,
  required Size canvas,
  double gap = 8,
  Offset? previous,
}) {
  // Horizontal: right if it fits, else left.
  var x = point.dx + gap;
  if (x + label.width > canvas.width) x = point.dx - gap - label.width;

  // Vertical: when previous is given, place on the side opposite the incoming
  // segment. If the previous point is above (dy < point.dy), place below;
  // otherwise above. If that overflows, use the other side.
  var y = point.dy - gap - label.height; // Default: above
  if (previous != null) {
    if (previous.dy < point.dy) {
      // Segment comes from above; prefer below.
      y = point.dy + gap;
      if (y + label.height > canvas.height) {
        // Overflow; try above instead.
        y = point.dy - gap - label.height;
      }
    } else {
      // Segment comes from below; prefer above.
      y = point.dy - gap - label.height;
      if (y < 0) {
        // Overflow; try below instead.
        y = point.dy + gap;
      }
    }
  } else {
    // No previous: use the original logic (above, drop to below if overflow).
    if (y < 0) y = point.dy + gap;
  }

  return Offset(
    x.clamp(0.0, math.max(0.0, canvas.width - label.width)),
    y.clamp(0.0, math.max(0.0, canvas.height - label.height)),
  );
}

/// The chart's axis labels: the y gridline values and the month names.
TextStyle chartLabelStyle(Color color) =>
    WorkoutType.mono(size: 12, color: color);

/// The value chip beside the chart's last point.
TextStyle chartChipStyle(Color color) =>
    WorkoutType.mono(size: 12, color: color);

/// One point of a [LineChart]: an ISO date, its value in display units and
/// the reps the value chip may show.
typedef LineChartPoint = ({String date, double value, int reps});

/// Pitch of the dithered fill's grid (dp), fixed whatever the chart's size.
const double lineChartFillPitch = 6;

/// Side of one fill dot (dp).
const double lineChartFillDot = 2.5;

/// Clear space kept between the line and the nearest fill dot (dp).
const double lineChartFillClearance = 4;

/// Densest share of fill cells, just under the line.
const double lineChartFillDensity = .7;

/// Alpha of the fill dots over the accent.
const double lineChartFillAlpha = .42;

/// Side of a point marker (dp), and of the newest point's marker.
const double lineChartMarker = 4;
const double lineChartLastMarker = 7;

// Ordered (Bayer) 4 × 4 dither thresholds, 0..15.
const _bayer = [
  [0, 8, 2, 10],
  [12, 4, 14, 6],
  [3, 11, 1, 9],
  [15, 7, 13, 5],
];

/// The centres of the dithered fill's dots under [line] (points in canvas
/// coordinates, left to right) inside [plot].
///
/// The dots sit on a fixed [lineChartFillPitch] grid anchored at the plot's
/// top-left. A cell is filled only when its whole dot lies below the line by
/// at least [lineChartFillClearance] everywhere across the dot's width (so
/// none touches a steep segment), within the line's x extent and above the
/// plot's bottom. Below that, an ordered 4 × 4 threshold keeps a share of
/// cells that is [lineChartFillDensity] just under the line and thins to
/// none at [fade] below it. Cells right of [revealX] are left out (the
/// mount draw-in).
@visibleForTesting
List<Offset> lineChartFillCells(
  List<Offset> line,
  Rect plot, {
  required double fade,
  double revealX = double.infinity,
}) {
  if (line.length < 2 || fade <= 0) return const [];
  const half = lineChartFillDot / 2;
  const reach = half + lineChartFillClearance;
  final first = line.first.dx, last = line.last.dx;

  // The lowest (largest y) the line reaches at [x]: where two points share
  // an x the line is vertical there and its lower end counts.
  double? lineYAt(double x) {
    double? y;
    for (var i = 0; i < line.length - 1; i++) {
      final a = line[i], b = line[i + 1];
      final lo = math.min(a.dx, b.dx), hi = math.max(a.dx, b.dx);
      if (x < lo || x > hi) continue;
      final double at;
      if (hi - lo < 1e-9) {
        at = math.max(a.dy, b.dy);
      } else {
        at = a.dy + (b.dy - a.dy) * (x - a.dx) / (b.dx - a.dx);
      }
      y = y == null ? at : math.max(y, at);
    }
    return y;
  }

  // The lowest the line reaches across [from, to]: a polyline's extremes on
  // an interval are at its ends or at a vertex inside it.
  double lowestOver(double from, double to) {
    var y = double.negativeInfinity;
    for (final x in [from.clamp(first, last), to.clamp(first, last)]) {
      final at = lineYAt(x);
      if (at != null) y = math.max(y, at);
    }
    for (final p in line) {
      if (p.dx >= from && p.dx <= to) y = math.max(y, p.dy);
    }
    return y;
  }

  final cells = <Offset>[];
  for (var col = 0; ; col++) {
    final x = plot.left + lineChartFillPitch * col + lineChartFillPitch / 2;
    if (x + half > plot.right) break;
    if (x - half < first || x + half > last || x > revealX) continue;
    final top = lowestOver(x - reach, x + reach) + lineChartFillClearance;
    for (var row = 0; ; row++) {
      final y = plot.top + lineChartFillPitch * row + lineChartFillPitch / 2;
      if (y + half > plot.bottom) break;
      if (y - half < top) continue;
      final depth = y - half - top;
      final density = lineChartFillDensity * (1 - depth / fade);
      if (density <= 0) break;
      if ((_bayer[row % 4][col % 4] + .5) / 16 < density) {
        cells.add(Offset(x, y));
      }
    }
  }
  return cells;
}

/// A progression line chart.
///
/// Renders a [CustomPaint] with gridlines and their values, the data line, a
/// dithered fill under it (see [lineChartFillCells]), small square point
/// markers, month x-labels, and a value label on a chip beside the newest
/// point. The chart carries no PR marks. Falls back to an empty [SizedBox]
/// when `series.length < 2`.
///
/// Series values are already in display units — callers convert — and the
/// last point's value chip reads through [formatValue], the formatter the
/// caller's figures use. Each point's [LineChartPoint.date] (ISO-8601, e.g.
/// '2024-03-15') spaces the x-axis by calendar time (not entry index) and
/// places the month labels. The chart sits on the page: the chip and the
/// newest marker's outline use the page background.
class LineChart extends StatelessWidget {
  const LineChart({
    super.key,
    required this.series,
    this.height = 210,
    required this.unit,
    this.showReps = true,
    required this.formatValue,
  });

  final List<LineChartPoint> series;
  final double height;
  final String unit;
  final bool showReps;

  /// Formats the last point's value for its chip, so the chip reads exactly
  /// like the screen's figures (Progress's `_fmtVal`, `fmtBodyweight`).
  final String Function(double) formatValue;

  @override
  Widget build(BuildContext context) {
    if (series.length < 2) return SizedBox(height: height);

    final tokens = context.tokens;
    final localeName = Localizations.localeOf(context).toLanguageTag();
    return LayoutBuilder(
      builder: (context, constraints) {
        return MountProgress(
          duration: Motion.slow,
          builder: (_, t) => CustomPaint(
            size: Size(constraints.maxWidth, height),
            painter: _LineChartPainter(
              series: series,
              unit: unit,
              showReps: showReps,
              formatValue: formatValue,
              accent: tokens.accentText,
              bg: tokens.bg,
              grid: tokens.grid,
              textScaler: MediaQuery.textScalerOf(context),
              faint: tokens.faint,
              text: tokens.text,
              localeName: localeName,
              progress: t,
            ),
          ),
        );
      },
    );
  }
}

class _LineChartPainter extends CustomPainter {
  // Repaints when a font finishes loading, so labels first drawn in a
  // fallback face are redrawn in JetBrains Mono. Under reduced motion the
  // chart paints once and nothing else would repaint it.
  _LineChartPainter({
    required this.series,
    required this.unit,
    required this.showReps,
    required this.formatValue,
    required this.accent,
    required this.bg,
    required this.grid,
    required this.textScaler,
    required this.faint,
    required this.text,
    required this.localeName,
    this.progress = 1.0,
  }) : super(repaint: PaintingBinding.instance.systemFonts);

  final List<LineChartPoint> series;
  final String unit;
  final bool showReps;
  final String Function(double) formatValue;
  final Color accent;
  final Color bg;
  final Color grid;
  final TextScaler textScaler;
  final Color faint;
  final Color text;

  /// BCP-47 locale tag used to format month abbreviations on the x-axis.
  final String localeName;

  /// One-shot mount progress 0→1. Axes/grid/labels render fully from t=0;
  /// only the data line, its fill and the point markers draw in. At 1.0 the
  /// render is identical to a static chart.
  final double progress;

  // Padding constants (ported from ui.jsx pad object)
  static const double _padT = 18;
  static const double _padR = 16;
  static const double _padB = 26;
  static const double _padL = 34;

  @override
  void paint(Canvas canvas, Size size) {
    final W = size.width;
    final H = size.height;
    final n = series.length;

    // ── y-domain ──────────────────────────────────────────────────────────────
    final padded = paddedYRange(series.map((s) => s.value).toList());
    // Snap the padded domain out to round gridlines.
    final axis = yAxisTicks(padded.lo, padded.hi);
    final lo = axis.values.first;
    final hi = axis.values.last;

    final labelStyle = chartLabelStyle(faint);
    var labelWidth = 0.0;
    var labelHeight = 0.0;
    for (final value in axis.values) {
      final painter = _paragraph(axis.label(value), labelStyle);
      labelWidth = math.max(labelWidth, painter.width);
      labelHeight = math.max(labelHeight, painter.height);
      painter.dispose();
    }
    final padL = math.max(_padL, math.min(labelWidth + 8, W * .45));
    final padT = math.max(_padT, labelHeight / 2 + 4);
    final padB = math.max(_padB, labelHeight + 8);
    final iw = math.max(1.0, W - padL - _padR);
    final ih = math.max(1.0, H - padT - padB);

    final fractions = dateFractions([for (final s in series) s.date]);
    double xAt(int i) => padL + fractions[i] * iw;
    double yAt(double v) => padT + ih - ((v - lo) / (hi - lo)) * ih;

    // ── gridlines + left y labels, on round values ───────────────────────────
    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 1;

    for (final gv in axis.values) {
      final gy = yAt(gv);

      canvas.drawLine(Offset(padL, gy), Offset(W - _padR, gy), gridPaint);

      _paintText(
        canvas,
        text: axis.label(gv),
        x: padL - 8,
        y: gy,
        rightAlign: true,
        style: labelStyle,
        canvasWidth: W,
      );
    }

    final points = [
      for (var i = 0; i < n; i++) Offset(xAt(i), yAt(series[i].value)),
    ];

    // ── dithered fill under the line: one path, one draw ──────────────────
    final fill = Path();
    for (final c in lineChartFillCells(
      points,
      Rect.fromLTWH(padL, padT, iw, ih),
      fade: math.max(36.0, ih * .6),
      revealX: progress >= 1 ? double.infinity : padL + iw * progress,
    )) {
      fill.addRect(
        Rect.fromCenter(
          center: c,
          width: lineChartFillDot,
          height: lineChartFillDot,
        ),
      );
    }
    canvas.drawPath(
      fill,
      Paint()..color = accent.withValues(alpha: accent.a * lineChartFillAlpha),
    );

    // ── polyline — accent stroke w2.4 round ───────────────────────────────────
    final linePath = Path()..moveTo(points[0].dx, points[0].dy);
    for (var i = 1; i < n; i++) {
      linePath.lineTo(points[i].dx, points[i].dy);
    }
    final linePaint = Paint()
      ..color = accent
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    // Stroke the line on by progress fraction of its arc length. At t=1 the
    // extracted path equals the full path, so the render is unchanged.
    for (final m in linePath.computeMetrics()) {
      canvas.drawPath(m.extractPath(0, m.length * progress), linePaint);
    }

    // ── point markers: small accent squares (the newest is drawn last) ──────
    final markerPaint = Paint()..color = accent;
    for (var i = 0; i < n - 1; i++) {
      // Reveal each marker once the stroke has reached its x-fraction.
      if (fractions[i] > progress) continue;
      canvas.drawRect(
        Rect.fromCenter(
          center: points[i],
          width: lineChartMarker,
          height: lineChartMarker,
        ),
        markerPaint,
      );
    }

    // ── month x-labels ────────────────────────────────────────────────────────
    // The first month is labelled at the first point; later months at their
    // 1st on the time axis (so a late-August and an early-September point
    // don't stack their labels), skipping any that would crowd a neighbour.
    Rect? previousMonthBounds;
    for (final m in monthLabelPositions([for (final s in series) s.date])) {
      final x = padL + m.fraction * iw;
      final label = DateFormat.MMM(localeName).format(DateTime(2024, m.month));
      final paragraph = _paragraph(label, labelStyle, maxWidth: W);
      final origin = Offset(
        (x - paragraph.width / 2).clamp(
          0.0,
          math.max(0.0, W - paragraph.width),
        ),
        H - labelHeight / 2 - 4 - paragraph.height / 2,
      );
      final bounds = origin & paragraph.size;
      // Fractional spacing alone cannot account for scaled or localized text.
      // Compare the final painted bounds, including the edge clamp.
      if (previousMonthBounds != null &&
          bounds.left < previousMonthBounds.right + 8) {
        paragraph.dispose();
        continue;
      }
      paragraph.paint(canvas, origin);
      previousMonthBounds = bounds;
    }

    // ── newest point: a larger square with a background outline ──────────
    // The endpoint sits at x-fraction 1.0, so only reveal it once the stroke
    // has fully arrived (avoids the marker + label floating ahead of the line).
    if (progress < 1.0) return;

    final last = series[n - 1];
    final lastX = points[n - 1].dx;
    final lastY = points[n - 1].dy;
    final lastRect = Rect.fromCenter(
      center: points[n - 1],
      width: lineChartLastMarker,
      height: lineChartLastMarker,
    );
    canvas.drawRect(lastRect, markerPaint);
    canvas.drawRect(
      lastRect,
      Paint()
        ..color = bg
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke,
    );

    // Value label on a small chip beside the last point — placed so it never
    // covers the line's final segment.
    final label =
        '${formatValue(last.value)}$unit${showReps ? ' ×${last.reps}' : ''}';
    final tp = _paragraph(label, chartChipStyle(text), maxWidth: W - 16);
    const chipPad = EdgeInsets.symmetric(horizontal: 6, vertical: 3);
    final chipSize = Size(
      tp.width + chipPad.horizontal,
      tp.height + chipPad.vertical,
    );
    final prevX = points[n - 2].dx;
    final prevY = points[n - 2].dy;
    final origin = valueLabelOrigin(
      point: Offset(lastX, lastY),
      label: chipSize,
      canvas: size,
      gap: 10,
      previous: Offset(prevX, prevY),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(origin & chipSize, const Radius.circular(6)),
      Paint()..color = bg,
    );
    tp.paint(canvas, origin + Offset(chipPad.left, chipPad.top));
  }

  TextPainter _paragraph(String text, TextStyle style, {double? maxWidth}) {
    TextPainter build(TextScaler scaler) => TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      maxLines: 1,
    )..layout();
    var painter = build(textScaler);
    if (maxWidth != null && painter.width > maxWidth) {
      // Fit the complete numeric string rather than truncating exact values.
      final size = style.fontSize!;
      final factor = textScaler.scale(size) / size * maxWidth / painter.width;
      painter.dispose();
      painter = build(TextScaler.linear(factor));
    }
    return painter;
  }

  /// Paints [text] at logical position ([x], [y]).
  ///
  /// Alignment options (only one should be true at a time):
  /// - [rightAlign]: right edge of the text box at [x] (SVG `textAnchor="end"`)
  /// - [centreAlign]: horizontal centre of the text box at [x]
  ///   (SVG `textAnchor="middle"`)
  /// - neither: left edge at [x].
  ///
  /// The vertical centre of the text box is always placed at [y].
  void _paintText(
    Canvas canvas, {
    required String text,
    required double x,
    required double y,
    required bool rightAlign,
    bool centreAlign = false,
    required TextStyle style,
    required double canvasWidth,
  }) {
    final tp = _paragraph(text, style, maxWidth: rightAlign ? x : canvasWidth);

    final double dx;
    if (rightAlign) {
      dx = x - tp.width;
    } else if (centreAlign) {
      dx = x - tp.width / 2;
    } else {
      dx = x;
    }
    tp.paint(
      canvas,
      Offset(
        dx.clamp(0.0, math.max(0.0, canvasWidth - tp.width)),
        y - tp.height / 2,
      ),
    );
  }

  @override
  bool shouldRepaint(_LineChartPainter old) {
    return old.progress != progress ||
        old.series != series ||
        old.unit != unit ||
        old.showReps != showReps ||
        old.formatValue != formatValue ||
        old.accent != accent ||
        old.bg != bg ||
        old.grid != grid ||
        old.textScaler != textScaler ||
        old.faint != faint ||
        old.text != text ||
        old.localeName != localeName;
  }
}
