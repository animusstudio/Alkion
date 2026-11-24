import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import '../theme/typography.dart';
import '../widgets/text_motion.dart';

/// One choice of [ProgressSegments].
typedef ProgressSegmentOption = ({
  Key key,
  String label,
  bool selected,
  VoidCallback onTap,
});

/// Equal-width single-choice segments, styled as Progress's metric tabs:
/// neutral colours, the selected one raised, 48 dp targets.
///
/// All options sit on one row while the longest word of every label fits a
/// cell at the label's smallest fit size; otherwise they wrap into two rows
/// of equal cells (and one column when even half a row is too narrow), so a
/// label is never cut mid-word at large text.
class ProgressSegments extends StatelessWidget {
  const ProgressSegments({
    super.key,
    required this.label,
    required this.options,
  });

  /// The group's spoken name.
  final String label;
  final List<ProgressSegmentOption> options;

  static const double _gap = 8;
  static const double _padding = 8;
  static const double _minScale = .8;

  static TextStyle _style(Color color) =>
      WorkoutType.body(size: 14, weight: FontWeight.w500, color: color);

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final scaler = MediaQuery.textScalerOf(context);
    final base = DefaultTextStyle.of(context).style.merge(_style(t.text));
    var widest = 0.0;
    for (final option in options) {
      for (final word in option.label.split(RegExp(r'\s+'))) {
        if (word.isEmpty) continue;
        final painter = TextPainter(
          text: TextSpan(text: word, style: base),
          textDirection: Directionality.of(context),
          textScaler: scaler,
          maxLines: 1,
        )..layout();
        widest = math.max(widest, painter.width * _minScale);
        painter.dispose();
      }
    }
    return Semantics(
      container: true,
      label: label,
      child: LayoutBuilder(
        builder: (context, box) {
          bool fits(int perRow) {
            final cell = (box.maxWidth - _gap * (perRow - 1)) / perRow;
            return widest <= cell - 2 * _padding;
          }

          var perRow = options.length;
          if (!fits(perRow)) {
            perRow = fits((options.length / 2).ceil())
                ? (options.length / 2).ceil()
                : 1;
          }
          final rows = <Widget>[];
          for (var from = 0; from < options.length; from += perRow) {
            final to = math.min(from + perRow, options.length);
            if (rows.isNotEmpty) rows.add(const SizedBox(height: _gap));
            rows.add(
              // Equal heights when one label wraps to two lines.
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = from; i < from + perRow; i++) ...[
                      if (i > from) const SizedBox(width: _gap),
                      Expanded(
                        child: i < to
                            ? _Segment(option: options[i])
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ],
                ),
              ),
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: rows,
          );
        },
      ),
    );
  }
}

class _Segment extends StatelessWidget {
  const _Segment({required this.option});
  final ProgressSegmentOption option;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return GlitchTap(
      enabled: !option.selected,
      child: Semantics(
        selected: option.selected,
        button: true,
        child: Material(
          key: option.key,
          color: option.selected ? t.surface2 : t.sunken,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.control),
            side: BorderSide(color: option.selected ? t.lineStrong : t.line),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: option.onTap,
            focusColor: t.focus.withValues(alpha: .16),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.all(ProgressSegments._padding),
                child: Center(
                  child: GlitchLabel(
                    option.label,
                    fit: true,
                    maxLines: 2,
                    minScale: ProgressSegments._minScale,
                    textAlign: TextAlign.center,
                    style: ProgressSegments._style(
                      option.selected ? t.text : t.dim,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
