import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../data/body_workload.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import '../theme/typography.dart';
import '../widgets/dot_chart.dart';
import '../widgets/fit_label.dart';
import '../widgets/glyph_loading.dart';
import 'body_figure.dart';

typedef TopWorkloadMuscle = ({WorkloadMuscle muscle, int count});

/// The [limit] regions with the most working sets, in the view the body
/// figure shows ([workloadDisplayCounts]). Highest first; ties keep the
/// regions' fixed order. Regions with no sets are left out. Empty unless the
/// workload is ready. One set can count for several regions, so the counts are
/// never summed.
List<TopWorkloadMuscle> topWorkloadMuscles(
  WorkoutWorkload workload,
  int limit,
) {
  if (workload.availability != WorkloadAvailability.ready || limit < 1) {
    return const [];
  }
  final counts = workloadDisplayCounts(workload);
  final rows = <TopWorkloadMuscle>[
    for (final muscle in WorkloadMuscle.values)
      if ((counts[muscle]?.count ?? 0) > 0)
        (muscle: muscle, count: counts[muscle]!.count),
  ];
  rows.sort((a, b) {
    final byCount = b.count.compareTo(a.count);
    return byCount != 0 ? byCount : a.muscle.index.compareTo(b.muscle.index);
  });
  return rows.take(limit).toList(growable: false);
}

/// The top regions as a short list, one "Chest 9" row each. Loading shows a
/// static skeleton and a failed read shows the unavailable line, never zeros.
class WorkloadTopMuscles extends StatelessWidget {
  const WorkloadTopMuscles({
    super.key,
    required this.workload,
    this.limit = 3,
    this.bars = false,
    this.accent = false,
  });

  final WorkoutWorkload workload;
  final int limit;

  /// Adds a [DotBar] under each row, scaled to the first (largest) count, as
  /// Progress draws its region bars. Plan's volume block uses it.
  final bool bars;

  /// Draws the [bars] in the accent, as the figure beside them colours the
  /// same muscles, and keeps every name on one line, so [accentBarsHeight]
  /// holds for any muscle. Today's hero uses it.
  final bool accent;

  static const _rowInset = 4.0, _barGap = 6.0, _barFoot = 4.0;
  static TextStyle _name(Color? color) =>
      WorkoutType.body(size: 14, color: color);
  static TextStyle _count(Color? color) =>
      WorkoutType.mono(size: 14, color: color);

  /// The height of [rows] rows with [accent] bars.
  static double accentBarsHeight(BuildContext context, int rows) {
    double line(TextStyle style) =>
        labelHeight(context, '0', style, space: double.infinity);
    return rows *
        (math.max(line(_name(null)), line(_count(null))) +
            2 * _rowInset +
            _barGap +
            DotBar.height +
            _barFoot);
  }

  /// What a screen reader hears for the top [limit] muscles: "Chest 9, Quads
  /// 6", or the loading, unavailable or empty state.
  static String spoken(
    BuildContext context,
    WorkoutWorkload workload,
    int limit,
  ) {
    final l = AppLocalizations.of(context);
    return switch (workload.availability) {
      WorkloadAvailability.loading => l.bodyLoading,
      WorkloadAvailability.unavailable => l.bodyReadUnavailable,
      WorkloadAvailability.ready => switch (topWorkloadMuscles(
        workload,
        limit,
      )) {
        final rows when rows.isEmpty => l.bodyEmpty,
        final rows =>
          rows
              .map(
                (r) => '${workloadRegionLabel(context, r.muscle)} ${r.count}',
              )
              .join(', '),
      },
    };
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context), t = context.tokens;
    switch (workload.availability) {
      case WorkloadAvailability.loading:
        return GlyphSkeleton.lines(
          key: const Key('workload-top-muscles-state'),
          widths: [for (var i = 0; i < limit; i++) .8 - i * .1],
          lineHeight: 14,
          gap: 12,
          active: false,
          semanticLabel: l.bodyLoading,
        );
      case WorkloadAvailability.unavailable:
        return Text(
          l.bodyReadUnavailable,
          key: const Key('workload-top-muscles-state'),
          style: WorkoutType.body(size: 14, color: t.dim),
        );
      case WorkloadAvailability.ready:
        break;
    }
    final rows = topWorkloadMuscles(workload, limit);
    if (rows.isEmpty) {
      return Text(
        l.bodyEmpty,
        key: const Key('workload-top-muscles-state'),
        style: WorkoutType.body(size: 14, color: t.dim),
      );
    }
    return Column(
      key: const Key('workload-top-muscles'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final row in rows)
          Padding(
            key: ValueKey('workload-top-${row.muscle.name}'),
            padding: const EdgeInsets.symmetric(vertical: _rowInset),
            child: _row(context, row, largest: rows.first.count),
          ),
      ],
    );
  }

  Widget _row(
    BuildContext context,
    TopWorkloadMuscle row, {
    required int largest,
  }) {
    final t = context.tokens;
    final line = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: FitLabel(
            workloadRegionLabel(context, row.muscle),
            maxLines: accent ? 1 : 2,
            style: _name(t.text),
          ),
        ),
        const SizedBox(width: 8),
        Text('${row.count}', style: _count(t.text)),
      ],
    );
    if (!bars) return line;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        line,
        const SizedBox(height: _barGap),
        DotBar(value: row.count, max: largest, emphasis: accent),
        const SizedBox(height: _barFoot),
      ],
    );
  }
}
