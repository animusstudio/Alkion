import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import '../theme/typography.dart';
import '../widgets/fit_label.dart';

/// A set value against the one of the last time: the signed [amount] in the
/// displayed unit (`+2.5`, `−5`), empty when both read the same, and whether
/// the value is [higher].
typedef SetValueChange = ({String amount, bool higher});

/// The caption above a live ruler: the field name in small dim uppercase on
/// the left and, on the right edge of the same row, the [change] since the
/// last time, in the accent when the value went up. The unit is the ruler's
/// to show.
///
/// Callers inset it by the card's 16 dp, so the change lines up with the
/// card's text edge. It moves under the name when the two do not fit on one
/// line. That is decided for the widest usual change, not the current one, so
/// the ruler below never moves while the finger is on it.
class SetFieldGuide extends StatelessWidget {
  const SetFieldGuide({
    super.key,
    required this.label,
    this.change,
    this.keepRoom = false,
  });

  /// The localized field name, shown uppercase.
  final String label;

  /// Null when there is nothing to compare: no last time, or no value yet.
  final SetValueChange? change;

  /// Keeps the room of a [change] that is not there yet, unseen and silent:
  /// there is a last time, so the first value brings one, and the ruler must
  /// not move under the finger that sets it.
  final bool keepRoom;

  /// Tracking matches the `Tag` and eyebrow labels: 0.06 em.
  static TextStyle captionStyle(BuildContext context) => WorkoutType.body(
    size: 12,
    weight: FontWeight.w500,
    color: context.tokens.dim,
    letterSpacing: 0.06 * 12,
  );

  static const double _gap = 12;

  /// The widest change room is kept for.
  static const String _widestAmount = '−188.75';

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final caption = captionStyle(context);
    final name = label.toUpperCase();
    // The adjustable ruler below owns the field name and value. Repeating
    // the visual caption adds a duplicate screen-reader stop with no action.
    final title = ExcludeSemantics(
      child: FitLabel(name, maxLines: 2, style: caption),
    );
    final change = this.change;
    if (change == null && !keepRoom) return title;

    final l = AppLocalizations.of(context);
    final style = WorkoutType.mono(
      size: 12,
      color: change != null && change.higher ? tokens.accentText : tokens.dim,
    );
    final text = change == null || change.amount.isEmpty
        ? l.sessionSameAsLastTime
        : l.sessionChangeSinceLastTime(change.amount);
    final line = Text(
      text,
      key: change == null ? null : const Key('set-field-change'),
      maxLines: 1,
      softWrap: false,
      style: style,
    );
    final shown = change == null
        ? Visibility(
            visible: false,
            maintainSize: true,
            maintainAnimation: true,
            maintainState: true,
            child: line,
          )
        : Semantics(
            container: true,
            label: '$label, $text',
            excludeSemantics: true,
            child: line,
          );
    return LayoutBuilder(
      builder: (context, constraints) {
        Size sizeOf(String value, TextStyle style) {
          final painter = TextPainter(
            text: TextSpan(text: value, style: style),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
          )..layout();
          final size = painter.size;
          painter.dispose();
          return size;
        }

        final widest = [
          text,
          l.sessionSameAsLastTime,
          l.sessionChangeSinceLastTime(_widestAmount),
        ].map((value) => sizeOf(value, style)).toList();
        final width = widest.map((size) => size.width).reduce(math.max);
        if (sizeOf(name, caption).width + _gap + width > constraints.maxWidth) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              title,
              const SizedBox(height: 4),
              // One line of one height whatever the change, for the same
              // reason.
              SizedBox(
                height: widest.first.height,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerStart,
                  child: shown,
                ),
              ),
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Expanded(child: title),
            const SizedBox(width: _gap),
            shown,
          ],
        );
      },
    );
  }
}
