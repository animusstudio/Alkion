import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import '../theme/typography.dart';
import 'dot_chart.dart';
import 'fit_label.dart';

/// Per-muscle weekly volume on the page: one row per group, flat, with no
/// card, fill or track.
///
/// Each row shows:
///   • A muscle label, 74 dp at 1.0× and scaled with the text size
///   • A [DotBar] whose full width is this muscle's own `target`: `dim` dots
///     while `sets < target`, the accent at or over it (clamped full)
///   • A right-aligned `'{sets}/{target}'` value, measured to fit (dim when
///     under target)
///
/// `target` is always a non-null int; goalless muscles are coalesced to
/// `target = sets` so nothing ever divides by zero or compares against null.
///
/// **Live mode** ([live] non-null, while a workout is in progress) adds the
/// bar's two workout segments after the done-this-week dots: sets marked done
/// in the workout (faded dots) and its sets not done yet (a faded checker).
/// They stop at the bar's end; the over-target colour follows done + live.
/// A text legend names the three above the rows. The count reads
/// `done+live/target → planned` (see [countParts]). Each row is one
/// semantics node: group, value and target, plus the workout's counts in
/// live mode.
class VolumeBars extends StatelessWidget {
  const VolumeBars({super.key, required this.rows, this.live});

  /// Each entry describes one muscle row.
  ///
  /// - [muscle] — display name (e.g. 'quads')
  /// - [sets]   — actual working sets this week (finished sessions)
  /// - [target] — target sets for the week (non-null)
  final List<({String muscle, int sets, int target})> rows;

  /// The workout in progress, one entry per row in [rows] order: `live` sets
  /// marked done, `pending` sets not done yet. Null outside a workout.
  final List<({int live, int pending})>? live;

  static TextStyle _countStyle(Color color) =>
      WorkoutType.mono(size: 12, color: color);

  /// The count text: `sets/target` with no live part, `sets+live/target`
  /// with sets done in the workout, and a separate planned total
  /// (`sets + live + pending`) while sets remain, shown as `→ planned`.
  static ({String count, String? planned}) countParts(
    int sets,
    int target, {
    int live = 0,
    int pending = 0,
  }) => (
    count: live > 0 ? '$sets+$live/$target' : '$sets/$target',
    planned: pending > 0 ? '${sets + live + pending}' : null,
  );

  static String _countText(({String count, String? planned}) parts) =>
      parts.planned == null
      ? parts.count
      : '${parts.count} \u2192 ${parts.planned}';

  @override
  Widget build(BuildContext context) {
    assert(live == null || live!.length == rows.length);
    final tokens = context.tokens;
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    // Measure with the inherited style the rendered Text merges in (its
    // letter spacing), or the widest count is clipped by a few pixels.
    // The system bold-text setting is mirrored as well:
    // Text applies it after its own style, so it goes last here too.
    final inherited = DefaultTextStyle.of(context).style;
    final bold = MediaQuery.boldTextOf(context);
    TextStyle measured(TextStyle style) {
      final merged = inherited.merge(style);
      return bold
          ? merged.merge(const TextStyle(fontWeight: FontWeight.bold))
          : merged;
    }

    // The count column fits the widest '{sets}/{target}' at the current text
    // size (38 dp at 1.0×), so a count never wraps digit by digit.
    var countWidth = 38.0;
    var labelWidth = 74.0;
    for (final (index, row) in rows.indexed) {
      final extra = live?[index];
      final painter = TextPainter(
        text: TextSpan(
          text: _countText(
            countParts(
              row.sets,
              row.target,
              live: extra?.live ?? 0,
              pending: extra?.pending ?? 0,
            ),
          ),
          style: measured(_countStyle(tokens.text)),
        ),
        textDirection: direction,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      countWidth = math.max(countWidth, painter.width.ceilToDouble());
      painter.dispose();
      final namePainter = TextPainter(
        text: TextSpan(
          text: row.muscle,
          style: measured(WorkoutType.body(size: 14, color: tokens.dim)),
        ),
        textDirection: direction,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      labelWidth = math.max(labelWidth, namePainter.width.ceilToDouble());
      namePainter.dispose();
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        // Preserve names using the real bundled font metrics. When names,
        // exact counts and a useful 48dp track no longer fit together, the
        // label gets its own line instead of being squeezed into a fraction.
        final stacked =
            constraints.hasBoundedWidth &&
            labelWidth + countWidth + 24 + 48 > constraints.maxWidth;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (live != null) ...[
              _LiveLegend(tokens: tokens),
              const SizedBox(height: 12),
            ],
            for (final (index, row) in rows.indexed)
              Padding(
                // Keyed by position so the legend appearing above doesn't
                // remount the rows.
                key: ValueKey(index),
                padding: const EdgeInsets.only(bottom: 12),
                child: _VolumeRow(
                  row: row,
                  live: live?[index],
                  tokens: tokens,
                  labelWidth: labelWidth,
                  countWidth: countWidth,
                  stacked: stacked,
                ),
              ),
          ],
        );
      },
    );
  }
}

class _VolumeRow extends StatelessWidget {
  const _VolumeRow({
    required this.row,
    required this.live,
    required this.tokens,
    required this.labelWidth,
    required this.countWidth,
    required this.stacked,
  });

  final ({String muscle, int sets, int target}) row;

  /// Null outside live mode.
  final ({int live, int pending})? live;
  final WorkoutTokens tokens;

  final double labelWidth;
  final double countWidth;
  final bool stacked;

  @override
  Widget build(BuildContext context) {
    final liveSets = live?.live ?? 0, pendingSets = live?.pending ?? 0;
    // Over target follows done + live; planned sets don't count yet.
    final underTarget = row.sets + liveSets < row.target;
    final valueColor = underTarget ? tokens.dim : tokens.text;
    final parts = VolumeBars.countParts(
      row.sets,
      row.target,
      live: liveSets,
      pending: pendingSets,
    );

    final label = FitLabel(
      row.muscle,
      maxLines: stacked ? 2 : 1,
      style: WorkoutType.body(size: 14, color: tokens.dim),
    );
    final valueRow = Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (!stacked) ...[
          SizedBox(width: labelWidth, child: label),
          const SizedBox(width: 12),
        ],
        // The bar's full width is this muscle's own target.
        Expanded(
          child: DotBar(
            key: live == null ? null : const Key('volume-live-segments'),
            value: row.sets,
            max: row.target,
            live: liveSets,
            planned: pendingSets,
            emphasis: !underTarget,
          ),
        ),
        const SizedBox(width: 12),
        // '{sets}/{target}' value — as wide as the widest count, one line.
        SizedBox(
          width: countWidth,
          child: Text.rich(
            TextSpan(
              text: parts.count,
              children: [
                if (parts.planned != null)
                  TextSpan(
                    text: ' \u2192 ${parts.planned}',
                    style: VolumeBars._countStyle(tokens.faint),
                  ),
              ],
            ),
            key: const Key('volume-count'),
            textAlign: TextAlign.right,
            maxLines: 1,
            softWrap: false,
            style: VolumeBars._countStyle(valueColor),
          ),
        ),
      ],
    );
    final content = stacked
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [label, const SizedBox(height: 8), valueRow],
          )
        : valueRow;
    // The count is symbols; speak the row as words instead: group, value
    // and target, and the workout's counts while one runs.
    final l = AppLocalizations.of(context);
    return Semantics(
      container: true,
      excludeSemantics: true,
      label: live == null
          ? l.volumeRowSemantics(row.muscle, row.sets, row.target)
          : l.volumeLiveSemantics(
              row.muscle,
              row.sets,
              liveSets,
              row.sets + liveSets + pendingSets,
              row.target,
            ),
      child: content,
    );
  }
}

/// Names the three segments once, above the rows, as text on the page with
/// a swatch of each segment's dots.
///
/// Rows colour their dots by target (`dim` under it, the accent at or over
/// it), so the legend shows the pattern only: full, faded and checkered dots
/// in the neutral text colour, which no bar uses, rather than one row's
/// colour.
class _LiveLegend extends StatelessWidget {
  const _LiveLegend({required this.tokens});
  final WorkoutTokens tokens;

  /// Three columns of dots.
  static const double swatchWidth = 3 * dotPitch;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final style = WorkoutType.body(size: 12, color: tokens.dim);
    final swatch = legendColor(tokens);
    Widget item(String text, {num value = 0, num live = 0, num planned = 0}) =>
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              key: const Key('volume-legend-swatch'),
              width: swatchWidth,
              height: DotBar.height,
              child: CustomPaint(
                painter: DotBarPainter(
                  value: value,
                  max: 1,
                  live: live,
                  planned: planned,
                  empty: tokens.surface3,
                  lit: swatch,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Flexible(child: FitLabel(text, maxLines: 2, style: style)),
          ],
        );
    return Wrap(
      key: const Key('volume-live-legend'),
      spacing: 16,
      runSpacing: 6,
      children: [
        item(l.volumeLegendDone, value: 1),
        item(l.volumeLegendLive, live: 1),
        item(l.volumeLegendPlanned, planned: 1),
      ],
    );
  }
}

/// The legend's neutral swatch colour (see [_LiveLegend]).
@visibleForTesting
Color legendColor(WorkoutTokens tokens) => tokens.text;
