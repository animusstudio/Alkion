import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/typography.dart';
import '../util/dates.dart';
import 'fit_label.dart';

/// One week of a [WeekColumns] chart.
@immutable
final class WeekColumn {
  const WeekColumn({
    required this.weekStart,
    required this.value,
    required this.semanticsLabel,
  }) : assert(value == null || value >= 0);

  /// Monday of the week, `yyyy-MM-dd`.
  final String weekStart;

  /// The week's count. Null means the week has nothing to count (no
  /// sessions): it draws a hollow marker, never a zero bar. Zero is a known
  /// zero and draws only the baseline.
  final int? value;

  /// What a screen reader says for this column (the week and its numbers).
  final String semanticsLabel;
}

/// A compact chart of one count per week, oldest week on the left.
///
/// Each column is a bar scaled to the largest value. A week without data
/// (`value == null`) shows a small hollow marker so it reads as "nothing",
/// not as a missing bar. The first and last weeks are labelled under the
/// chart with the locale's short date. Tapping a column selects it.
class WeekColumns extends StatelessWidget {
  const WeekColumns({
    super.key,
    required this.weeks,
    this.selected,
    this.onSelected,
    this.height = 88,
  });

  final List<WeekColumn> weeks;

  /// Index into [weeks] of the highlighted column, or null for none.
  final int? selected;
  final ValueChanged<int>? onSelected;

  /// Height of the bar area (labels excluded).
  final double height;

  @override
  Widget build(BuildContext context) {
    if (weeks.isEmpty) return const SizedBox.shrink();
    final tokens = context.tokens;
    final locale = Localizations.localeOf(context).toLanguageTag();
    final max = weeks.fold<int>(0, (m, w) => (w.value ?? 0) > m ? w.value! : m);
    final duration = Motion.of(context, Motion.base);
    final labelStyle = WorkoutType.mono(size: 11, color: tokens.dim);

    Widget column(int i) {
      final week = weeks[i];
      final isSelected = i == selected;
      final value = week.value;
      final fill = isSelected ? tokens.accent : tokens.lineStrong;
      final Widget mark;
      if (value == null) {
        mark = Container(
          key: ValueKey('week-column-none-$i'),
          width: 6,
          height: 6,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: isSelected ? tokens.accent : tokens.line,
              width: 1.5,
            ),
          ),
        );
      } else {
        final barHeight = max == 0 || value == 0
            ? 0.0
            : (2 + (height - 2) * value / max).clamp(2.0, height);
        mark = AnimatedContainer(
          key: ValueKey('week-column-bar-$i'),
          duration: duration,
          curve: Motion.curve,
          height: barHeight,
          decoration: BoxDecoration(
            color: fill,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(2)),
          ),
        );
      }
      return Expanded(
        child: Semantics(
          button: onSelected != null,
          selected: isSelected,
          label: week.semanticsLabel,
          onTap: onSelected == null ? null : () => onSelected!(i),
          excludeSemantics: true,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onSelected == null ? null : () => onSelected!(i),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.end,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (value == null) Center(child: mark) else mark,
                  const SizedBox(height: 4),
                  AnimatedContainer(
                    duration: duration,
                    curve: Motion.curve,
                    height: 2,
                    color: isSelected ? tokens.accent : tokens.line,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: height + 6,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [for (var i = 0; i < weeks.length; i++) column(i)],
          ),
        ),
        const SizedBox(height: 6),
        ExcludeSemantics(
          child: Row(
            children: [
              Expanded(
                child: FitLabel(
                  fmtDate(weeks.first.weekStart, locale),
                  key: const Key('week-columns-first-label'),
                  style: labelStyle,
                ),
              ),
              if (weeks.length > 1) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: FitLabel(
                    fmtDate(weeks.last.weekStart, locale),
                    key: const Key('week-columns-last-label'),
                    style: labelStyle,
                    textAlign: TextAlign.end,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
