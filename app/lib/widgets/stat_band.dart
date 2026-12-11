import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/tokens.dart';
import '../theme/typography.dart';
import 'fit_label.dart';

/// One figure of a [StatBand].
class StatCell {
  const StatCell({
    required this.label,
    required this.value,
    this.key,
    this.unit,
    this.detail,
    this.semanticsLabel,
    this.countTo,
    this.accent = false,
    this.onTap,
  });

  /// Shown uppercase above the value.
  final String label;

  /// The exact text to show. The band never invents a value: a caller with
  /// an unknown figure passes its own placeholder.
  final String value;

  /// Set after the value, smaller and dimmer (`kg`, `/ 12`, `sets`).
  final String? unit;

  /// A line under the value (up to two lines).
  final String? detail;

  /// Spoken instead of the value and unit (an unavailable figure's `—`).
  final String? semanticsLabel;

  /// When set, the value counts up to this integer, drawn as `'$n'`; [value]
  /// should be the same number's text.
  final int? countTo;

  /// Draws the value in the accent.
  final bool accent;

  /// Makes the cell a button with a 48 dp target and the theme press state.
  final VoidCallback? onTap;

  /// The cell's key, kept stable across rebuilds.
  final Key? key;
}

/// The one stat band: label on top, value below, optional unit and detail,
/// hairline rules above, below and between cells. No fill, radius or card.
///
/// By default the cells sit in one row of equal widths. With [columns] (2 for
/// the Overview tiles) they sit in rows of that many, with a hairline between
/// rows. When the cells cannot sit side by side legibly (a narrow screen,
/// large text, long labels) they stack, one per line, with hairlines between.
///
/// Side by side needs, in every cell: each label word whole on a line at full
/// size, the label in at most [maxLabelLines] lines, the detail in at most two,
/// and the value (with its unit) shrunk no further than [minValueSp]. Cells
/// of one row reserve the same label lines, so their values line up. A value
/// never wraps or ellipsizes: it scales down as a whole.
class StatBand extends StatelessWidget {
  const StatBand({super.key, required this.cells, this.columns})
    : assert(columns == null || columns > 0);

  final List<StatCell> cells;

  /// Cells per row; null puts every cell in one row.
  final int? columns;

  /// Smallest effective value size (sp) side by side may shrink a value to.
  static const double minValueSp = 18;

  /// Most lines a label may wrap into side by side.
  static const int maxLabelLines = 3;

  /// Space between a rule and the text beside it.
  static const double gutter = 12;

  /// The second column's leading space in grid mode.
  static const double gridGutter = 16;

  static const double unitGap = 3;

  static TextStyle labelStyle(WorkoutTokens t) => WorkoutType.body(
    size: 12,
    weight: FontWeight.w500,
    color: t.dim,
    letterSpacing: .72,
  );

  static TextStyle valueStyle(WorkoutTokens t, {bool accent = false}) =>
      WorkoutType.mono(size: 22, color: accent ? t.accentText : t.text);

  static TextStyle unitStyle(WorkoutTokens t) =>
      WorkoutType.mono(size: 12, color: t.dim);

  static TextStyle detailStyle(WorkoutTokens t) =>
      WorkoutType.body(size: 12, color: t.dim);

  bool get _grid => columns != null && columns! < cells.length;

  int get _perRow => math.min(columns ?? cells.length, cells.length);

  EdgeInsets _padding(int column, {required bool stacked}) {
    if (stacked) {
      return const EdgeInsets.fromLTRB(0, 10, gutter, 12);
    }
    final left = column == 0 ? 0.0 : (_grid ? gridGutter : gutter);
    return _grid
        ? EdgeInsets.fromLTRB(left, 14, gutter, 16)
        : EdgeInsets.fromLTRB(left, 12, gutter, 14);
  }

  @override
  Widget build(BuildContext context) {
    assert(cells.isNotEmpty);
    final t = context.tokens;
    return LayoutBuilder(
      builder: (context, box) {
        final perRow = _perRow;
        final labelLines = _rowLabelLines(context, box.maxWidth, perRow);
        final stacked = labelLines == null;
        Widget cell(int i, {int lines = 1}) => _StatCellView(
          key: cells[i].key,
          cell: cells[i],
          padding: _padding(i % perRow, stacked: stacked),
          labelLines: stacked ? null : lines,
        );
        Widget rule({required bool vertical}) => SizedBox(
          width: vertical ? 1 : null,
          height: vertical ? null : 1,
          child: ColoredBox(color: t.line),
        );
        final Widget body;
        if (stacked) {
          body = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < cells.length; i++) ...[
                if (i > 0) rule(vertical: false),
                cell(i),
              ],
            ],
          );
        } else {
          final rows = <Widget>[];
          for (var from = 0; from < cells.length; from += perRow) {
            final lines = labelLines[from ~/ perRow];
            if (rows.isNotEmpty) rows.add(rule(vertical: false));
            rows.add(
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = from; i < from + perRow; i++) ...[
                      if (i > from) rule(vertical: true),
                      Expanded(
                        child: i < cells.length
                            ? cell(i, lines: lines)
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ],
                ),
              ),
            );
          }
          body = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: rows,
          );
        }
        return DecoratedBox(
          decoration: BoxDecoration(
            border: Border.symmetric(horizontal: BorderSide(color: t.line)),
          ),
          child: body,
        );
      },
    );
  }

  /// The label lines each row reserves when [perRow] equal cells share
  /// [maxWidth], or null when they do not hold the cells legibly.
  List<int>? _rowLabelLines(BuildContext context, double maxWidth, int perRow) {
    final t = context.tokens;
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    TextPainter painter(String text, TextStyle style, {int? maxLines}) =>
        TextPainter(
          text: TextSpan(text: text, style: style),
          textDirection: direction,
          textScaler: scaler,
          maxLines: maxLines,
        );
    bool wordsFit(String text, TextStyle style, double inner) {
      for (final word in text.split(RegExp(r'\s+'))) {
        if (word.isEmpty) continue;
        final p = painter(word, style)..layout();
        final width = p.width;
        p.dispose();
        if (width > inner + .01) return false;
      }
      return true;
    }

    final columnWidth = (maxWidth - (perRow - 1)) / perRow;
    final neededFit = math.min(1.0, minValueSp / scaler.scale(22));
    final lines = <int>[];
    for (var from = 0; from < cells.length; from += perRow) {
      var rowLines = 1;
      for (var i = from; i < math.min(from + perRow, cells.length); i++) {
        final cell = cells[i];
        final pad = _padding(i - from, stacked: false);
        final inner = columnWidth - pad.horizontal;
        if (inner <= 0) return null;
        final label = cell.label.toUpperCase();
        if (!wordsFit(label, labelStyle(t), inner)) return null;
        final wrapped = painter(label, labelStyle(t), maxLines: maxLabelLines)
          ..layout(maxWidth: inner);
        final exceeded = wrapped.didExceedMaxLines;
        rowLines = math.max(rowLines, wrapped.computeLineMetrics().length);
        wrapped.dispose();
        if (exceeded) return null;
        final value = painter(cell.value, valueStyle(t), maxLines: 1)..layout();
        var valueWidth = value.width;
        value.dispose();
        final unit = cell.unit;
        if (unit != null) {
          final u = painter(unit, unitStyle(t), maxLines: 1)..layout();
          valueWidth += StatBand.unitGap + u.width;
          u.dispose();
        }
        if (inner < valueWidth * neededFit - .01) return null;
        final detail = cell.detail;
        if (detail != null) {
          if (!wordsFit(detail, detailStyle(t), inner)) return null;
          final d = painter(detail, detailStyle(t), maxLines: 2)
            ..layout(maxWidth: inner);
          final over = d.didExceedMaxLines;
          d.dispose();
          if (over) return null;
        }
      }
      lines.add(rowLines);
    }
    return lines;
  }
}

class _StatCellView extends StatelessWidget {
  const _StatCellView({
    super.key,
    required this.cell,
    required this.padding,
    required this.labelLines,
  });

  final StatCell cell;
  final EdgeInsets padding;

  /// Label lines reserved side by side; null when stacked.
  final int? labelLines;

  static double _lineHeight(BuildContext context, TextStyle style) {
    final painter = TextPainter(
      text: TextSpan(text: 'Ag', style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final height = painter.height;
    painter.dispose();
    return height;
  }

  @override
  Widget build(BuildContext context) {
    final countTo = cell.countTo;
    if (countTo != null) {
      return CountUp(value: countTo, builder: (v) => _build(context, '$v'));
    }
    return _build(context, cell.value);
  }

  Widget _build(BuildContext context, String value) {
    final t = context.tokens;
    final labelStyle = StatBand.labelStyle(t);
    final valueStyle = StatBand.valueStyle(t, accent: cell.accent);
    final unit = cell.unit;
    final detail = cell.detail;
    final lines = labelLines;
    final label = FitLabel(
      cell.label.toUpperCase(),
      maxLines: lines ?? 2,
      style: labelStyle,
    );
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (lines == null)
          label
        else
          SizedBox(
            height: _lineHeight(context, labelStyle) * lines,
            width: double.infinity,
            child: Align(alignment: Alignment.topLeft, child: label),
          ),
        const SizedBox(height: 6),
        SizedBox(
          height: _lineHeight(context, valueStyle),
          width: double.infinity,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  value,
                  semanticsLabel: cell.semanticsLabel,
                  maxLines: 1,
                  softWrap: false,
                  style: valueStyle,
                ),
                if (unit != null) ...[
                  const SizedBox(width: StatBand.unitGap),
                  ExcludeSemantics(
                    excluding: cell.semanticsLabel != null,
                    child: Text(
                      unit,
                      maxLines: 1,
                      softWrap: false,
                      style: StatBand.unitStyle(t),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        if (detail != null) ...[
          const SizedBox(height: 2),
          FitLabel(detail, maxLines: 2, style: StatBand.detailStyle(t)),
        ],
      ],
    );
    final padded = Padding(padding: padding, child: content);
    final onTap = cell.onTap;
    if (onTap == null) return MergeSemantics(child: padded);
    return MergeSemantics(
      child: Semantics(
        button: true,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
            child: padded,
          ),
        ),
      ),
    );
  }
}
