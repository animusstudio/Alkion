import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../theme/app_theme.dart';
import '../theme/typography.dart';

/// The width of a log's date column: the widest of [dates] in [logDateStyle]
/// at the ambient text size, so every row's value starts at the same place.
double logDateColumnWidth(BuildContext context, Iterable<String> dates) {
  final scaler = MediaQuery.textScalerOf(context);
  // As the row's [Text] resolves it: over the ambient default style, bold
  // when the platform asks for bold text.
  var style = DefaultTextStyle.of(context).style.merge(logDateStyle(context));
  if (MediaQuery.boldTextOf(context)) {
    style = style.merge(const TextStyle(fontWeight: FontWeight.bold));
  }
  var widest = 0.0;
  for (final date in dates) {
    final painter = TextPainter(
      text: TextSpan(text: date, style: style),
      textDirection: Directionality.of(context),
      textScaler: scaler,
      locale: Localizations.maybeLocaleOf(context),
      maxLines: 1,
    )..layout();
    widest = math.max(widest, painter.width);
    painter.dispose();
  }
  return widest.ceilToDouble();
}

/// Measures a log's date column once and keeps the width while what it
/// depends on is unchanged: the dates, the text scale, the bold-text setting
/// and the locale. Owned by the [State] of the widget that draws the log, so
/// a rebuild (a stream emit, a tab switch) does not lay out every date again.
final class LogDateColumn {
  List<String>? _dates;
  TextScaler? _scaler;
  bool? _bold;
  Locale? _locale;
  double _width = 0;

  /// How many times the dates were measured (tests read it).
  int measurements = 0;

  /// [logDateColumnWidth] for [dates], measured again only when they, the
  /// ambient text scale, the bold-text setting or the locale changed.
  double width(BuildContext context, List<String> dates) {
    final scaler = MediaQuery.textScalerOf(context);
    final bold = MediaQuery.boldTextOf(context);
    final locale = Localizations.maybeLocaleOf(context);
    if (_dates == null ||
        _scaler != scaler ||
        _bold != bold ||
        _locale != locale ||
        !listEquals(_dates, dates)) {
      _width = logDateColumnWidth(context, dates);
      _dates = List.of(dates);
      _scaler = scaler;
      _bold = bold;
      _locale = locale;
      measurements++;
    }
    return _width;
  }
}

/// The date's style in a [LogRow].
TextStyle logDateStyle(BuildContext context) =>
    WorkoutType.mono(size: 12, color: context.tokens.dim);

/// One row of a log (the Exercise log, the Bodyweight entries): the date on
/// the left, the value after it and the change at the end, on one line when
/// they fit; when they do not, the value and the change move under the date.
///
/// The row reaches the screen edges, so a press highlight does; its content
/// and the hairline under it are inset 16 dp. It is at least 48 dp tall and
/// is read as one node: date, value, change. With [onTap] it is one button,
/// [onTapHint] naming what a tap does.
class LogRow extends StatelessWidget {
  const LogRow({
    super.key,
    required this.date,
    required this.value,
    this.change,
    this.dateWidth = 0,
    this.onTap,
    this.onTapHint,
  });

  final String date;

  /// The value, laid out at its natural width (a scale-down box is fine).
  final Widget value;

  /// The change or mark at the end of the row.
  final Widget? change;

  /// The date column's least width (see [logDateColumnWidth] and
  /// [LogDateColumn]).
  final double dateWidth;

  final VoidCallback? onTap;
  final String? onTapHint;

  @override
  Widget build(BuildContext context) {
    final content = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
        child: _LogRowLayout(
          dateWidth: dateWidth,
          children: [
            Text(
              date,
              style: logDateStyle(context),
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
            ),
            value,
            change ?? const SizedBox.shrink(),
          ],
        ),
      ),
    );
    final row = onTap == null
        ? content
        : Semantics(
            button: true,
            onTapHint: onTapHint,
            child: InkWell(onTap: onTap, child: content),
          );
    // The press highlight reaches the edges; the hairline stays inset.
    return MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          row,
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: SizedBox(
              height: 1,
              child: ColoredBox(color: context.tokens.line),
            ),
          ),
        ],
      ),
    );
  }
}

/// Lays out date, value and change: one line when their natural widths fit,
/// else the date alone and the value and change under it.
class _LogRowLayout extends MultiChildRenderObjectWidget {
  const _LogRowLayout({required this.dateWidth, required super.children});

  final double dateWidth;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderLogRow(dateWidth: dateWidth);

  @override
  void updateRenderObject(BuildContext context, _RenderLogRow renderObject) {
    renderObject.dateWidth = dateWidth;
  }
}

class _LogRowParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderLogRow extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _LogRowParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _LogRowParentData> {
  _RenderLogRow({required double dateWidth}) : _dateWidth = dateWidth;

  /// After the date column, and between the value and the change.
  static const _gap = 12.0;

  /// Between the date line and the value line when they wrap.
  static const _runGap = 4.0;

  double _dateWidth;
  set dateWidth(double value) {
    if (value == _dateWidth) return;
    _dateWidth = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _LogRowParentData) {
      child.parentData = _LogRowParentData();
    }
  }

  List<RenderBox> get _children {
    final children = <RenderBox>[];
    var child = firstChild;
    while (child != null) {
      children.add(child);
      child = childAfter(child);
    }
    return children;
  }

  /// What a change of [width] takes after the value: its width and the gap
  /// before it, nothing when the row has no change.
  static double _changeSpan(double width) => width > 0 ? _gap + width : 0;

  /// The column widths and whether everything fits on one line.
  ({bool oneLine, double date, double change}) _plan(double maxWidth) {
    final [date, value, change] = _children;
    final dateWidth = math.max(
      _dateWidth,
      date.getMaxIntrinsicWidth(double.infinity),
    );
    final valueWidth = value.getMaxIntrinsicWidth(double.infinity);
    final changeWidth = change.getMaxIntrinsicWidth(double.infinity);
    final oneLine =
        dateWidth + _gap + valueWidth + _changeSpan(changeWidth) <= maxWidth;
    return (oneLine: oneLine, date: dateWidth, change: changeWidth);
  }

  Size _layout(
    BoxConstraints constraints,
    Size Function(RenderBox child, BoxConstraints constraints) lay, {
    void Function(RenderBox child, Offset offset)? place,
  }) {
    final maxWidth = constraints.maxWidth;
    final [date, value, change] = _children;
    final plan = _plan(maxWidth);
    if (plan.oneLine) {
      final dateSize = lay(date, BoxConstraints.tightFor(width: plan.date));
      final changeSize = lay(change, BoxConstraints(maxWidth: plan.change));
      final valueSize = lay(
        value,
        BoxConstraints(
          maxWidth: math.max(
            0,
            maxWidth - plan.date - _gap - _changeSpan(changeSize.width),
          ),
        ),
      );
      final height = [
        dateSize.height,
        valueSize.height,
        changeSize.height,
      ].reduce(math.max);
      place?.call(date, Offset(0, (height - dateSize.height) / 2));
      place?.call(
        value,
        Offset(plan.date + _gap, (height - valueSize.height) / 2),
      );
      place?.call(
        change,
        Offset(maxWidth - changeSize.width, (height - changeSize.height) / 2),
      );
      return constraints.constrain(Size(maxWidth, height));
    }
    final dateSize = lay(date, BoxConstraints(maxWidth: maxWidth));
    // The change keeps its natural width, so it is never cut; the value
    // takes what is left of the line (it shrinks to fit). Only a change that
    // would leave the value under a third of the line is narrowed, and a
    // wrapping one then wraps; a one-line one sits in a scale-down box.
    final valueNatural = value.getMaxIntrinsicWidth(double.infinity);
    final changeMax = math.max(
      0.0,
      maxWidth - _gap - math.min(valueNatural, maxWidth / 3),
    );
    final changeSize = lay(
      change,
      BoxConstraints(maxWidth: math.min(plan.change, changeMax)),
    );
    final valueSize = lay(
      value,
      BoxConstraints(
        maxWidth: math.max(0, maxWidth - _changeSpan(changeSize.width)),
      ),
    );
    final line = math.max(valueSize.height, changeSize.height);
    final top = dateSize.height + _runGap;
    place?.call(date, Offset.zero);
    place?.call(value, Offset(0, top + (line - valueSize.height) / 2));
    place?.call(
      change,
      Offset(maxWidth - changeSize.width, top + (line - changeSize.height) / 2),
    );
    return constraints.constrain(Size(maxWidth, top + line));
  }

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) =>
      _layout(constraints, (child, c) => child.getDryLayout(c));

  @override
  void performLayout() {
    size = _layout(
      constraints,
      (child, c) {
        child.layout(c, parentUsesSize: true);
        return child.size;
      },
      place: (child, offset) =>
          (child.parentData! as _LogRowParentData).offset = offset,
    );
  }

  @override
  double computeMinIntrinsicWidth(double height) =>
      _children.fold(0, (w, c) => math.max(w, c.getMinIntrinsicWidth(height)));

  @override
  double computeMaxIntrinsicWidth(double height) {
    final [date, value, change] = _children;
    return math.max(_dateWidth, date.getMaxIntrinsicWidth(height)) +
        _gap +
        value.getMaxIntrinsicWidth(height) +
        _changeSpan(change.getMaxIntrinsicWidth(height));
  }

  @override
  double computeMinIntrinsicHeight(double width) => _layout(
    BoxConstraints(maxWidth: width),
    (child, c) => child.getDryLayout(c),
  ).height;

  @override
  double computeMaxIntrinsicHeight(double width) =>
      computeMinIntrinsicHeight(width);

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}
