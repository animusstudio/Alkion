import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../catalog/catalog.dart';
import '../catalog_ui/catalog_scope.dart';
import '../data/catalog_execution_repository.dart';
import '../data/models.dart';
import '../data/progress_exercise_history.dart';
import '../data/progress_repository.dart';
import '../l10n/app_localizations.dart';
import '../store/local_store.dart';
import '../theme/alkion_icon.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/tokens.dart';
import '../theme/typography.dart';
import '../units/unit_format.dart';
import '../units/unit_service.dart';
import '../util/dates.dart';
import '../util/error_message.dart';
import '../widgets/card.dart';
import '../widgets/fit_label.dart';
import '../widgets/glyph_loading.dart';
import '../widgets/line_chart.dart';
import '../widgets/pr_badge.dart';
import '../widgets/progress_widgets.dart';
import '../widgets/section_label.dart';
import '../widgets/text_motion.dart';
import 'progress_change.dart';
import 'progress_exercise_picker.dart';

// ── e1RM formatting ──────────────────────────────────────────────────────────

/// An estimated 1RM already in display units, as Progress shows it: kg with
/// one decimal and ".0" trimmed ("100.3", "100"), so a sub-kilogram gain
/// shows; lb whole, as every lb weight reads.
///
/// Local to Progress: e1RM is an estimate, never an edit seed, so the frozen
/// set-weight formatter is not touched.
String fmtProgressE1rm(double display, Unit unit) {
  if (unit == Unit.lb) return fmtLoad(display, unit);
  final s = display.toStringAsFixed(1);
  return s.endsWith('.0') ? s.substring(0, s.length - 2) : s;
}

/// [display] rounded the way [fmtProgressE1rm] shows it, so a change is the
/// difference of two values on screen. Parses the formatter's own string to
/// stay in step at binary half-cases.
double roundProgressE1rm(double display, Unit unit) =>
    double.parse(fmtProgressE1rm(display, unit));

/// Epley's estimate in kg, unrounded: the view rounds it once, for display.
double progressE1rmKg(double weightKg, int reps) => weightKg * (1 + reps / 30);

// ── Section ──────────────────────────────────────────────────────────────────

/// Progress's Exercise section: one catalog setup's trend at a time.
///
/// Opens on [initialExerciseId]'s most recently trained setup when given (a
/// PR row on Today), otherwise on the last trained setup, or a plain empty
/// state when nothing is logged. The picker chooses family, then variant,
/// then setup. Every value is read from catalog evidence only, through
/// [ProgressRepository.watchCatalogSeriesFor] for the chosen exact setup, so
/// two variants (or two setups) never share a line or a best.
///
/// Needs a [LocalDatabase] and a [UnitService] from the tree; reads the
/// optional [CatalogScope] for localized family/variant names and regions.
class ProgressExerciseSection extends StatefulWidget {
  const ProgressExerciseSection({super.key, this.initialExerciseId});

  /// An exercise to open on instead of the last trained setup. Ignored when
  /// it has no catalog setup.
  final String? initialExerciseId;

  @override
  State<ProgressExerciseSection> createState() =>
      _ProgressExerciseSectionState();
}

class _ProgressExerciseSectionState extends State<ProgressExerciseSection> {
  late final ProgressExerciseHistory _history;
  late final ProgressRepository _progress;
  late final CatalogExecutionRepository _execution;

  /// Created once; replaced only by Retry after an error.
  late Stream<List<ProgressSetupHistory>> _setups;

  /// The setup the user chose; null follows the default.
  String? _picked;
  String _metric = 'top';

  String? _seriesKey;
  Stream<List<ProgressPoint>>? _series;

  @override
  void initState() {
    super.initState();
    final db = context.read<LocalDatabase>();
    _history = ProgressExerciseHistory.local(db);
    _progress = ProgressRepository.local(db);
    _execution = CatalogExecutionRepository.local(db);
    _setups = _history.watchSetups();
  }

  /// One-entry memo: a new series stream only when the shown setup changes.
  Stream<List<ProgressPoint>> _seriesFor(ProgressSetupHistory setup) {
    final key = setup.selection.compatibilityKey;
    if (_seriesKey != key || _series == null) {
      _seriesKey = key;
      _series = _progress.watchCatalogSeriesFor(setup.selection);
    }
    return _series!;
  }

  ProgressSetupHistory? _shown(List<ProgressSetupHistory> setups) {
    for (final s in setups) {
      if (s.contextId == _picked) return s;
    }
    if (widget.initialExerciseId case final id?) {
      final own = [
        for (final s in setups)
          if (s.selection.exerciseId == id) s,
      ];
      if (own.isNotEmpty) return lastTrainedSetup(own) ?? own.first;
    }
    return lastTrainedSetup(setups);
  }

  List<ProgressPickerEntry> _entries(List<ProgressSetupHistory> setups) {
    final locale = Localizations.localeOf(context).languageCode;
    final scope = CatalogScope.maybeOf(context);
    CatalogIndex? index;
    try {
      index = scope != null && scope.active ? scope.index(locale) : null;
    } on Object {
      index = null;
    }
    return progressPickerEntries(
      setups,
      l: AppLocalizations.of(context),
      locale: locale,
      isDefaultContext: _execution.isDefaultContext,
      bundle: scope?.bundle,
      index: index,
    );
  }

  Future<void> _openPicker(
    List<ProgressPickerEntry> entries,
    String? current,
  ) async {
    final chosen = await showProgressExercisePicker(
      context,
      entries: entries,
      currentContextId: current,
    );
    if (chosen != null && mounted) {
      setState(() => _picked = chosen.contextId);
    }
  }

  @override
  Widget build(BuildContext context) {
    final units = context.watch<UnitService>();
    return StreamBuilder<List<ProgressSetupHistory>>(
      stream: _setups,
      builder: (context, snap) {
        if (snap.hasError) {
          return _ProgressExerciseError(
            error: snap.error!,
            onRetry: () => setState(() => _setups = _history.watchSetups()),
          );
        }
        final setups = snap.data;
        if (setups == null) return const _ProgressExerciseSkeleton();
        final entries = _entries(setups);
        final shown = _shown(setups);
        if (shown == null) {
          return _ProgressExerciseEmpty(
            onOpenPicker: entries.isEmpty
                ? null
                : () => _openPicker(entries, null),
          );
        }
        final entry = entries.firstWhere((e) => e.contextId == shown.contextId);
        final selector = ProgressSelectorRow(
          key: const Key('progress-exercise-selector'),
          icon: AlkionGlyph.workout,
          title: entry.variantLabel,
          subtitle: entry.subtitle,
          onTap: () => _openPicker(entries, shown.contextId),
        );
        final l = AppLocalizations.of(context);
        if (!shown.selection.supportsLoadProgression) {
          return _ProgressExerciseFrame(
            children: [
              selector,
              _ProgressMessage(l.catalogProgressUnsupported),
            ],
          );
        }
        return StreamBuilder<List<ProgressPoint>>(
          stream: _seriesFor(shown),
          builder: (context, series) {
            if (series.hasError) {
              return _ProgressExerciseFrame(
                children: [
                  selector,
                  _ProgressExerciseError(
                    error: series.error!,
                    onRetry: () => setState(() => _series = null),
                  ),
                ],
              );
            }
            final points = series.data;
            if (points == null) {
              return _ProgressExerciseFrame(
                children: [selector, const _ProgressExerciseSkeleton()],
              );
            }
            if (points.isEmpty) {
              return _ProgressExerciseFrame(
                children: [
                  selector,
                  _ProgressMessage(l.catalogProgressNeverLogged),
                ],
              );
            }
            return _LiftView(
              key: ValueKey('progress-lift:${shown.contextId}'),
              selector: selector,
              metricId: _metric,
              metric: kMetrics.firstWhere((m) => m.id == _metric),
              rawSeries: points,
              unitService: units,
              onMetricChanged: (id) => setState(() => _metric = id),
            );
          },
        );
      },
    );
  }
}

/// The section's scrolling frame: status-bar inset on top, the tab bar's
/// inset at the bottom, 16 dp sides.
class _ProgressExerciseFrame extends StatelessWidget {
  const _ProgressExerciseFrame({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => ListView(
    padding: EdgeInsets.fromLTRB(
      16,
      8 + MediaQuery.paddingOf(context).top,
      16,
      bottomNavInset(context),
    ),
    children: children,
  );
}

class _ProgressExerciseSkeleton extends StatelessWidget {
  const _ProgressExerciseSkeleton();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(0, 12, 0, 0),
    child: GlyphSkeleton.blocks(const [
      GlyphBlock(36, widthFactor: .8),
      GlyphBlock(14, widthFactor: .3, gap: 24),
      GlyphBlock(32, widthFactor: .5, gap: 8),
      GlyphBlock(220, gap: 24),
    ]),
  );
}

/// Why a setup has no chart: never logged, or not tracked here yet.
class _ProgressMessage extends StatelessWidget {
  const _ProgressMessage(this.message);

  final String message;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 32),
    child: Text(
      message,
      key: const Key('catalog-progress-message'),
      textAlign: TextAlign.center,
      style: WorkoutType.body(size: 16, color: context.tokens.dim),
    ),
  );
}

/// Progress could not be read: the error in the user's words, and a Retry
/// that reads it again.
class _ProgressExerciseError extends StatelessWidget {
  const _ProgressExerciseError({required this.error, required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final tokens = context.tokens;
    return Center(
      key: const Key('catalog-progress-error'),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            FitLabel(
              l.catalogProgressLoadFailed,
              maxLines: 3,
              textAlign: TextAlign.center,
              style: WorkoutType.body(size: 16, color: tokens.text),
            ),
            const SizedBox(height: 8),
            FitLabel(
              userMessage(l, error).message,
              maxLines: 6,
              textAlign: TextAlign.center,
              style: WorkoutType.body(size: 14, color: tokens.dim),
            ),
            const SizedBox(height: 16),
            GlitchTap(
              child: FilledButton(
                onPressed: onRetry,
                child: GlitchLabel(l.trainingRetry),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Nothing logged with a catalog exercise yet (A6, A9). The picker stays
/// reachable when setups exist without logged sets.
class _ProgressExerciseEmpty extends StatelessWidget {
  const _ProgressExerciseEmpty({required this.onOpenPicker});

  final VoidCallback? onOpenPicker;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final l = AppLocalizations.of(context);
    return Center(
      key: const Key('progress-exercise-empty'),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            FitLabel(
              l.progressExerciseEmpty,
              maxLines: 3,
              textAlign: TextAlign.center,
              style: WorkoutType.body(size: 16, color: tokens.text),
            ),
            const SizedBox(height: 8),
            FitLabel(
              l.progressExerciseEmptyHint,
              maxLines: 5,
              textAlign: TextAlign.center,
              style: WorkoutType.body(size: 14, color: tokens.dim),
            ),
            if (onOpenPicker case final open?) ...[
              const SizedBox(height: 16),
              GlitchTap(
                child: FilledButton(
                  onPressed: open,
                  child: GlitchLabel(l.progressChooseExercise),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// ── LiftView ─────────────────────────────────────────────────────────────────

class _LiftView extends StatelessWidget {
  const _LiftView({
    super.key,
    required this.selector,
    required this.metricId,
    required this.metric,
    required this.rawSeries,
    required this.unitService,
    required this.onMetricChanged,
  });

  final Widget selector;
  final String metricId;
  final Metric metric;
  final List<ProgressPoint> rawSeries;
  final UnitService unitService;
  final ValueChanged<String> onMetricChanged;

  // Build display-unit value for a point under the active metric.
  double _displayValue(ProgressPoint p) => switch (metricId) {
    'top' => UnitService.fromKg(p.topWeightKg, unitService.unit),
    'e1rm' => UnitService.fromKg(
      progressE1rmKg(p.topWeightKg, p.topReps),
      unitService.unit,
    ),
    'volume' => UnitService.fromKg(p.volumeKg, unitService.unit),
    _ => p.topReps.toDouble(),
  };

  /// Whether [p] has a value under the active metric. Top, e1RM and reps
  /// read the top set, so a point whose top set is unavailable has none: it
  /// is left out of the chart, Current, Best and the 12wk change, and the
  /// session log shows it as "—". Volume sums the known sets and keeps it.
  bool _hasValue(ProgressPoint p) => metricId == 'volume' || p.topAvailable;

  // A top set reads as a set weight does on every other screen (whole lb,
  // kg up to two decimals); e1RM keeps one kg decimal; volume and reps read
  // as whole counts.
  String _fmtVal(double v) => switch (metricId) {
    'top' => fmtLoad(v, unitService.unit),
    'e1rm' => fmtProgressE1rm(v, unitService.unit),
    _ => fmtCount(v),
  };

  // [v] rounded to exactly what [_fmtVal] shows, so a change is computed
  // between two values on screen.
  double _roundVal(double v) => switch (metricId) {
    'top' => roundLoad(v, unitService.unit),
    'e1rm' => roundProgressE1rm(v, unitService.unit),
    _ => roundCount(v),
  };

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final l = AppLocalizations.of(context);
    final metricName = metricLabel(l, metricId);
    final unit = metric.wt ? unitService.uLabel : '';
    // Null where the point has no value under this metric (see [_hasValue]).
    final seriesValues = [
      for (final p in rawSeries) _hasValue(p) ? _displayValue(p) : null,
    ];
    // What the cards and the session log show and subtract. The chart keeps
    // the raw values, so its y-domain and ticks don't move.
    final shownValues = [
      for (final v in seriesValues) v == null ? null : _roundVal(v),
    ];
    // The points with a value, oldest first, for the cards.
    final statPoints = <ProgressDeltaPoint>[
      for (var i = 0; i < rawSeries.length; i++)
        if (shownValues[i] case final v?)
          (date: rawSeries[i].date, value: v, reps: rawSeries[i].topReps),
    ];

    // Chart series — values already in display units.
    final chartSeries = [
      for (var i = 0; i < rawSeries.length; i++)
        if (seriesValues[i] case final v?)
          (
            date: rawSeries[i].date,
            value: v,
            reps: rawSeries[i].topReps,
            isPr: metric.pr && rawSeries[i].isPr,
          ),
    ];

    return _ProgressExerciseFrame(
      children: [
        // (1) Title block
        Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: FitLabel(
            l.progressTrend(metricName),
            maxLines: 2,
            style: WorkoutType.display(size: 28, weight: FontWeight.w500),
          ),
        ),

        // (2) Exercise selector
        selector,
        const SizedBox(height: 16),

        // (3) Metric tabs
        MetricTabs(selected: metricId, onSelect: onMetricChanged),
        const SizedBox(height: 16),

        // (4) Chart. Fewer than 2 points can't draw a trend, so they get an
        // explanatory message instead.
        WCard(
          padding: const EdgeInsets.fromLTRB(8, 16, 8, 10),
          child: chartSeries.length < 2
              ? SizedBox(
                  height: 210,
                  child: Center(
                    child: Text(
                      rawSeries.isEmpty
                          ? l.progressNoSessions
                          : l.progressTrendNeedsMore,
                      textAlign: TextAlign.center,
                      style: WorkoutType.body(size: 12, color: tokens.faint),
                    ),
                  ),
                )
              : LineChart(
                  key: ValueKey('$metricId-$unit'),
                  series: chartSeries,
                  height: 210,
                  unit: unit,
                  showReps: metric.reps,
                  formatValue: _fmtVal,
                ),
        ),
        const SizedBox(height: 16),
        if (rawSeries.any((p) => p.coverage?.complete == false)) ...[
          Text(
            l.alkionKnownSubtotal(
              rawSeries.fold<int>(0, (n, p) => n + (p.coverage?.known ?? 0)),
              rawSeries.fold<int>(0, (n, p) => n + (p.coverage?.total ?? 0)),
            ),
            style: WorkoutType.body(size: 12, color: tokens.faint),
          ),
          const SizedBox(height: 8),
        ],
        // (5) BigStat cards
        _BigStatRow(
          points: statPoints,
          metric: metric,
          unit: unit,
          fmtVal: _fmtVal,
        ),
        const SizedBox(height: 24),

        // (6) Session log
        SectionLabel(
          label: l.progressBySession(metricName),
          action: Text(
            l.progressSessionsCount(rawSeries.length),
            style: WorkoutType.mono(size: 12, color: tokens.dim),
          ),
        ),
        const SizedBox(height: 8),
        _SessionLogCard(
          rawSeries: rawSeries,
          seriesValues: shownValues,
          metric: metric,
          unit: unit,
          tokens: tokens,
          fmtVal: _fmtVal,
        ),
      ],
    );
  }
}

// ── BigStatRow ────────────────────────────────────────────────────────────────

class _BigStatRow extends StatelessWidget {
  const _BigStatRow({
    required this.points,
    required this.metric,
    required this.unit,
    required this.fmtVal,
  });

  /// The points with a value under [metric], oldest first, with their
  /// displayed (rounded) values.
  final List<ProgressDeltaPoint> points;
  final Metric metric;
  final String unit;
  final String Function(double) fmtVal;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    Widget tile(
      String label,
      String value,
      String? shownUnit, {
      bool accent = false,
    }) => WCard(
      padding: const EdgeInsets.all(16),
      child: UnitSwap(
        unitKey: shownUnit ?? '',
        child: BigStat(
          label: label,
          value: value,
          unit: shownUnit,
          accent: accent,
        ),
      ),
    );
    if (points.isEmpty) {
      return ProgressStatRow(
        children: [
          tile(l.progressStatCurrent, '—', unit),
          tile(l.progressStatBest, '—', unit),
          tile(l.progressStat12wkDelta, '—', unit),
        ],
      );
    }

    final last = points.last.value;
    final best = points.map((p) => p.value).reduce((a, b) => a > b ? a : b);

    // Current card unit: for the `top` metric, append ' ×{topReps}'
    final currentUnit = metric.reps ? '$unit ×${points.last.reps}' : unit;

    // 12wk delta: for Top set, fall back to the rep change when the weight
    // itself didn't move. A weight change keeps the unit in the tile's own
    // slot, styled the same as Current/Best; a rep change or "same" has no
    // weight unit to show there.
    final delta12wk = progressDeltaStat(
      l,
      points: points,
      reps: metric.reps,
      unit: unit,
      fmtVal: fmtVal,
    );

    return ProgressStatRow(
      children: [
        tile(
          l.progressStatCurrent,
          fmtVal(last),
          currentUnit.isNotEmpty ? currentUnit : null,
        ),
        tile(
          l.progressStatBest,
          fmtVal(best),
          unit.isNotEmpty ? unit : null,
          accent: true,
        ),
        tile(l.progressStat12wkDelta, delta12wk.value, delta12wk.unit),
      ],
    );
  }
}

// ── SessionLogCard ────────────────────────────────────────────────────────────

class _SessionLogCard extends StatelessWidget {
  const _SessionLogCard({
    required this.rawSeries,
    required this.seriesValues,
    required this.metric,
    required this.unit,
    required this.tokens,
    required this.fmtVal,
  });

  final List<ProgressPoint> rawSeries;

  /// Each point's displayed (rounded) value, parallel to [rawSeries]; null
  /// where the point has no value under [metric].
  final List<double?> seriesValues;
  final Metric metric;
  final String unit;
  final WorkoutTokens tokens;
  final String Function(double) fmtVal;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final localeName = Localizations.localeOf(context).toLanguageTag();
    // Newest first.
    final reversed = List.generate(rawSeries.length, (i) {
      final origIdx = rawSeries.length - 1 - i;
      return (point: rawSeries[origIdx], value: seriesValues[origIdx]);
    });

    return WCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: List.generate(reversed.length, (i) {
          final entry = reversed[i];
          final p = entry.point;
          final v = entry.value;
          // The nearest older session with a value: a change is never
          // measured from a missing one.
          ({ProgressPoint point, double value})? prevEntry;
          for (final older in reversed.skip(i + 1)) {
            if (older.value case final value?) {
              prevEntry = (point: older.point, value: value);
              break;
            }
          }
          final isLast = i == reversed.length - 1;

          // Delta label: for Top set, fall back to the rep change when the
          // weight equals the previous session's; otherwise a plain signed
          // value. The oldest session has nothing to compare against, so its
          // change slot stays empty.
          final String deltaLabel;
          final Color deltaColor;
          if (prevEntry == null || v == null) {
            deltaLabel = '';
            deltaColor = tokens.faint;
          } else if (metric.reps) {
            final c = topSetChange(
              prevWeight: prevEntry.value,
              prevReps: prevEntry.point.topReps,
              curWeight: v,
              curReps: p.topReps,
            );
            deltaLabel = changeLabel(l, c, fmtVal: fmtVal);
            final up =
                (c is WeightChange && c.delta > 0) ||
                (c is RepChange && c.delta > 0);
            deltaColor = up && deltaLabel != l.progressSame
                ? tokens.accentText
                : tokens.faint;
          } else {
            final diff = v - prevEntry.value;
            deltaLabel = signedChange(diff, fmtVal, l);
            deltaColor = diff > 0 && deltaLabel != l.progressSame
                ? tokens.accentText
                : tokens.faint;
          }

          return Container(
            decoration: BoxDecoration(
              border: isLast
                  ? null
                  : Border(bottom: BorderSide(color: tokens.line, width: 1)),
            ),
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                // Date
                SizedBox(
                  width: 58,
                  child: FitLabel(
                    fmtDate(p.date, localeName),
                    maxLines: 2,
                    style: WorkoutType.mono(size: 12, color: tokens.dim),
                  ),
                ),
                const SizedBox(width: 12),
                // Value + reps for top metric
                Expanded(
                  child: v == null
                      ? Text(
                          '—',
                          semanticsLabel: l.alkionValuesUnavailable,
                          style: WorkoutType.mono(
                            size: 14,
                            weight: FontWeight.w400,
                            color: tokens.text,
                          ),
                        )
                      : _ValueLabel(
                          value: fmtVal(v),
                          unit: unit,
                          reps: metric.reps ? p.topReps : null,
                          tokens: tokens,
                        ),
                ),
                const SizedBox(width: 8),
                // PR badge or delta, fixed width so it doesn't move the
                // column when switching metric.
                SizedBox(
                  width: 64,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: metric.pr && p.isPr
                        ? const PRBadge(small: true)
                        : FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              deltaLabel,
                              textAlign: TextAlign.right,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: WorkoutType.mono(
                                size: 12,
                                weight: FontWeight.w400,
                                color: deltaColor,
                              ),
                            ),
                          ),
                  ),
                ),
              ],
            ),
          );
        }),
      ),
    );
  }
}

class _ValueLabel extends StatelessWidget {
  const _ValueLabel({
    required this.value,
    required this.unit,
    required this.reps,
    required this.tokens,
  });

  final String value;
  final String unit;
  final int? reps;
  final WorkoutTokens tokens;

  @override
  Widget build(BuildContext context) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: value,
              style: WorkoutType.mono(
                size: 14,
                weight: FontWeight.w400,
                color: tokens.text,
              ),
            ),
            if (unit.isNotEmpty)
              TextSpan(
                text: unit,
                style: WorkoutType.mono(size: 12, color: tokens.faint),
              ),
            if (reps != null)
              TextSpan(
                text: ' × ${reps!}',
                style: WorkoutType.mono(size: 12, color: tokens.faint),
              ),
          ],
        ),
        maxLines: 1,
        softWrap: false,
      ),
    );
  }
}
