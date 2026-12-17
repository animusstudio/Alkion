import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../theme/typography.dart';
import '../widgets/fit_label.dart';

/// The caption above a live ruler: the field name in small dim uppercase on
/// the left and its [unit] in the accent on the right edge of the same row.
///
/// Callers inset it by the card's 16 dp, so the unit lines up with the card's
/// text edge. An optional [hint] follows the name, or stacks under the row
/// when the three no longer fit on one line.
class SetFieldGuide extends StatelessWidget {
  const SetFieldGuide({super.key, required this.label, this.unit, this.hint});

  /// The localized field name, shown uppercase.
  final String label;

  /// The value's unit (`kg`, `lb`, `reps`, `s`, `m`), drawn in `accentText`.
  final String? unit;
  final String? hint;

  /// Tracking matches the `Tag` and eyebrow labels: 0.06 em.
  static TextStyle captionStyle(BuildContext context) => WorkoutType.body(
    size: 12,
    weight: FontWeight.w500,
    color: context.tokens.dim,
    letterSpacing: 0.06 * 12,
  );

  static TextStyle unitStyle(BuildContext context) =>
      WorkoutType.mono(size: 12, color: context.tokens.accentText);

  static const double _gap = 12;

  @override
  Widget build(BuildContext context) {
    final caption = captionStyle(context);
    final hintStyle = WorkoutType.body(size: 12, color: context.tokens.dim);
    final name = label.toUpperCase();

    Widget row({required bool inlineHint}) => Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Expanded(
          child: inlineHint
              ? FitLabel.rich(
                  TextSpan(
                    text: name,
                    children: [TextSpan(text: '  $hint', style: hintStyle)],
                  ),
                  maxLines: 2,
                  style: caption,
                )
              : FitLabel(name, maxLines: 2, style: caption),
        ),
        if (unit != null) ...[
          const SizedBox(width: _gap),
          Text(
            unit!,
            key: const Key('set-field-unit'),
            maxLines: 1,
            softWrap: false,
            style: unitStyle(context),
          ),
        ],
      ],
    );

    // The adjustable ruler below owns the field name and value. Repeating
    // the visual caption adds a duplicate screen-reader stop with no action.
    if (hint == null) return ExcludeSemantics(child: row(inlineHint: false));
    return ExcludeSemantics(
      child: LayoutBuilder(
        builder: (context, constraints) {
          double widthOf(String value, TextStyle style) {
            final painter = TextPainter(
              text: TextSpan(text: value, style: style),
              textDirection: Directionality.of(context),
              textScaler: MediaQuery.textScalerOf(context),
            )..layout();
            final width = painter.width;
            painter.dispose();
            return width;
          }

          final stacked =
              widthOf(name, caption) +
                  widthOf('  $hint', hintStyle) +
                  (unit == null
                      ? 0
                      : _gap + widthOf(unit!, unitStyle(context))) >
              constraints.maxWidth;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              row(inlineHint: !stacked),
              if (stacked) ...[
                const SizedBox(height: 4),
                FitLabel(hint!, maxLines: 2, style: hintStyle),
              ],
            ],
          );
        },
      ),
    );
  }
}
