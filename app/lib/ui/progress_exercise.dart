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
import '../theme/tokens.dart';
import '../theme/typography.dart';
import '../units/unit_format.dart';
import '../units/unit_service.dart';
import '../util/dates.dart';
import '../util/error_message.dart';
import '../widgets/fit_label.dart';
import '../widgets/glyph_loading.dart';
import '../widgets/line_chart.dart';
import '../widgets/log_row.dart';
import '../widgets/stat_band.dart';
import '../widgets/text_motion.dart';
import '../widgets/text_tabs.dart';
import 'progress_change.dart';
import 'progress_exercise_picker.dart';
import 'slot_summary.dart' show SlotThumbnail;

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

// ── Metrics ──────────────────────────────────────────────────────────────────

/// One of the Exercise section's metrics.
///
/// [id] is used for selection state. [wt]: values are weights (converted
/// through [UnitService]). [reps]: values carry a rep count (the top set
/// reads "×8"). [pr]: the log marks a PR workout instead of its change.
class Metric {
  final String id;
  final bool wt;
  final bool reps;
  final bool pr;

  const Metric(this.id, {this.wt = false, this.reps = false, this.pr = false});
}

/// The four metrics in display order. Display names are localized through
/// [metricLabel] (the log's title) and [metricShort] (the tabs), keyed by
/// [Metric.id].
const kMetrics = [
  Metric('top', wt: true, reps: true, pr: true),
  Metric('e1rm', wt: true),
  Metric('volume', wt: true),
  Metric('reps'),
];

/// Localized full label for a metric (the log's title).
String metricLabel(AppLocalizations l, String id) => switch (id) {
  'e1rm' => l.progressMetricEst1rm,
  'volume' => l.progressMetricVolume,
  'reps' => l.progressMetricTopReps,
  _ => l.progressMetricTopSet,
};

/// Localized short label for a metric (the tabs).
String metricShort(AppLocalizations l, String id) => switch (id) {
  'e1rm' => l.progressMetricEst1rm,
  'volume' => l.progressMetricVolume,
  'reps' => l.progressMetricReps,
  _ => l.progressMetricTopSet,
};

// ── Section ──────────────────────────────────────────────────────────────────

/// Progress's Exercise section: one exercise, and one of its variations on
/// one machine at a time.
///
/// The exercise header (artwork, name, primary muscles and the workouts
/// counted across all its variations and machines) opens the exercise
/// picker. With more than one logged variation or machine a selector names
/// the shown one and opens the variation picker. Metric tabs, the chart, the
/// three figures and the log below belong to the shown variation and machine
/// only, read through [ProgressRepository.watchCatalogSeriesFor] for that
/// exact setup, so two variations (or two machines) never share a line, a
/// best or a count.
///
/// Opens on [initialExerciseId]'s most recently trained setup when given (a
/// PR row on Today), otherwise on the last trained setup, or a plain empty
/// state when nothing is logged.
///
/// Needs a [LocalDatabase] and a [UnitService] from the tree; reads the
/// optional [CatalogScope] for localized names, regions and artwork. Pads its
/// own content, so its rows' press highlight reaches the screen edges.
class ProgressExerciseSection extends StatefulWidget {
  const ProgressExerciseSection({super.key, this.initialExerciseId, this.now});

  /// An exercise to open on instead of the last trained setup. Ignored when
  /// it has no catalog setup.
  final String? initialExerciseId;

  /// Today, for dates: one from an earlier year carries its year. Defaults
  /// to [DateTime.now] (tests fix it).
  final DateTime? now;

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

  /// The log's date column, measured again only when its dates change.
  final _dateColumn = LogDateColumn();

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

  ProgressPickerEntry? _shown(List<ProgressPickerEntry> entries) {
    ProgressPickerEntry? entryOf(ProgressSetupHistory? setup) => setup == null
        ? null
        : entries.firstWhere((e) => e.contextId == setup.contextId);
    for (final e in entries) {
      if (e.contextId == _picked) return e;
    }
    if (widget.initialExerciseId case final id?) {
      final own = [
        for (final e in entries)
          if (e.selection.exerciseId == id) e.setup,
      ];
      if (own.isNotEmpty) return entryOf(lastTrainedSetup(own) ?? own.first);
    }
    return entryOf(lastTrainedSetup([for (final e in entries) e.setup]));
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

  void _show(ProgressPickerEntry? chosen) {
    if (chosen != null && mounted) {
      setState(() => _picked = chosen.contextId);
    }
  }

  DateTime get _today => widget.now ?? DateTime.now();

  Future<void> _openExercisePicker(
    List<ProgressPickerEntry> entries,
    ProgressPickerEntry? current,
  ) async => _show(
    await showProgressExercisePicker(
      context,
      entries: entries,
      today: _today,
      current: current,
    ),
  );

  Future<void> _openVariationPicker(
    ProgressExerciseGroup group,
    List<ProgressPickerEntry> options,
    String current,
  ) async => _show(
    await showProgressVariationPicker(
      context,
      group: group,
      options: options,
      today: _today,
      currentContextId: current,
    ),
  );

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
        final shown = _shown(entries);
        if (shown == null) {
          return _ProgressExerciseEmpty(
            onOpenPicker: entries.isEmpty
                ? null
                : () => _openExercisePicker(entries, null),
          );
        }
        final group = ProgressExerciseGroup.from(
          entries,
        ).firstWhere((g) => g.key == shown.exerciseKey);
        final options = group.optionsWith(shown);
        final top = <Widget>[
          _ExerciseHeader(
            group: group,
            shown: shown,
            today: _today,
            onTap: () => _openExercisePicker(entries, shown),
          ),
          const ProgressHairline(),
          if (options.length > 1) ...[
            _VariationSelector(
              key: const Key('progress-exercise-selector'),
              shown: shown,
              today: _today,
              onTap: () =>
                  _openVariationPicker(group, options, shown.contextId),
            ),
            const ProgressHairline(),
          ] else if (shown.variationLabel != group.label ||
              !shown.plainMachine) ...[
            _VariationLine(shown: shown),
            const ProgressHairline(),
          ],
        ];
        final l = AppLocalizations.of(context);
        if (!shown.selection.supportsLoadProgression) {
          return _ProgressExerciseFrame(
            children: [...top, _ProgressMessage(l.catalogProgressUnsupported)],
          );
        }
        return StreamBuilder<List<ProgressPoint>>(
          stream: _seriesFor(shown.setup),
          builder: (context, series) {
            if (series.hasError) {
              return _ProgressExerciseFrame(
                children: [
                  ...top,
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
                children: [...top, const _ProgressExerciseSkeleton()],
              );
            }
            if (points.isEmpty) {
              // Logged workouts whose working sets carry no readable load or
              // reps are counted above but have no point: say so, rather
              // than asking for a first log.
              return _ProgressExerciseFrame(
                children: [
                  ...top,
                  _ProgressMessage(
                    shown.setup.hasData
                        ? l.alkionValuesUnavailable
                        : l.catalogProgressNeverLogged,
                    key: shown.setup.hasData
                        ? const Key('progress-exercise-unreadable')
                        : null,
                  ),
                ],
              );
            }
            return _LiftView(
              key: ValueKey('progress-lift:${shown.contextId}'),
              top: top,
              today: _today,
              dateColumn: _dateColumn,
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

Widget _inset(Widget child) =>
    Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: child);

/// The section's scrolling frame: status-bar inset on top, the tab bar's
/// inset at the bottom. Rows reach the screen edges; the rest is inset.
class _ProgressExerciseFrame extends StatelessWidget {
  const _ProgressExerciseFrame({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Material(
    type: MaterialType.transparency,
    child: ListView(
      padding: EdgeInsets.fromLTRB(
        0,
        4 + MediaQuery.paddingOf(context).top,
        0,
        bottomNavInset(context),
      ),
      children: children,
    ),
  );
}

/// Secondary lines of the header and the selector.
TextStyle _lineStyle(WorkoutTokens t) =>
    WorkoutType.body(size: 13, color: t.dim);

/// The exercise: its artwork (the neutral tile when there is none), its
/// name, its primary muscles and the workouts logged across all its
/// variations and machines. One button that opens the exercise picker.
class _ExerciseHeader extends StatelessWidget {
  const _ExerciseHeader({
    required this.group,
    required this.shown,
    required this.today,
    required this.onTap,
  });

  final ProgressExerciseGroup group;
  final ProgressPickerEntry shown;
  final DateTime today;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.tokens;
    final last = group.lastDate;
    // At large text the artwork steps down to the picker's size, so the
    // name and its lines keep room for whole words on a narrow phone.
    // Measured at the lines' own size: a nonlinear scaler grows small text
    // more than large text.
    final compact = MediaQuery.textScalerOf(context).scale(13) >= 13 * 1.5;
    return MergeSemantics(
      child: Semantics(
        button: true,
        onTapHint: l.progressChooseExercise,
        child: InkWell(
          key: const Key('progress-exercise-header'),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
              child: Row(
                children: [
                  SlotThumbnail(
                    exerciseId: shown.selection.exerciseId,
                    selection: shown.selection,
                    width: compact ? 52 : 76,
                    height: compact ? 56 : 82,
                  ),
                  SizedBox(width: compact ? 12 : 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Resolves when the exercise changes, not on first
                        // show.
                        RevealText(
                          group.label,
                          key: const Key('progress-exercise-name'),
                          fit: true,
                          maxLines: 3,
                          onMount: false,
                          style: WorkoutType.display(size: 22, color: t.text),
                        ),
                        const SizedBox(height: 4),
                        FitLabel(
                          shown.muscles,
                          key: const Key('progress-exercise-muscles'),
                          maxLines: 3,
                          style: _lineStyle(t),
                        ),
                        if (group.workouts > 0 && last != null) ...[
                          const SizedBox(height: 2),
                          FitLabel(
                            l.progressExerciseWorkoutsLast(
                              group.workouts,
                              progressPickerDate(l, last, today: today),
                            ),
                            key: const Key('progress-exercise-workouts'),
                            maxLines: 3,
                            style: _lineStyle(t),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  AlkionIcon(AlkionGlyph.chevronDown, size: 20, color: t.dim),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The shown variation and machine, when the exercise has more than one
/// logged: a caption, the variation's name and its machine's line, with a
/// swap glyph. One button that opens the variation picker.
class _VariationSelector extends StatelessWidget {
  const _VariationSelector({
    super.key,
    required this.shown,
    required this.today,
    required this.onTap,
  });

  final ProgressPickerEntry shown;
  final DateTime today;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.tokens;
    return MergeSemantics(
      child: Semantics(
        button: true,
        onTapHint: l.progressChooseVariation,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        FitLabel(
                          l.progressExerciseVariationMachine.toUpperCase(),
                          maxLines: 2,
                          style: TextTabs.captionStyle(t.dim),
                        ),
                        const SizedBox(height: 4),
                        RevealText(
                          shown.variationLabel,
                          key: const Key('progress-exercise-variation-name'),
                          fit: true,
                          maxLines: 3,
                          onMount: false,
                          style: WorkoutType.body(size: 16, color: t.text),
                        ),
                        const SizedBox(height: 2),
                        FitLabel(
                          progressMachineLine(l, shown, today: today),
                          key: const Key('progress-exercise-machine'),
                          maxLines: 3,
                          style: _lineStyle(t),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  _SwapGlyph(color: t.dim),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Up and down chevrons stacked: "choose another of these".
class _SwapGlyph extends StatelessWidget {
  const _SwapGlyph({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 20,
    height: 26,
    child: Stack(
      alignment: Alignment.center,
      children: [
        Positioned(
          top: 0,
          child: AlkionIcon(AlkionGlyph.chevronUp, size: 18, color: color),
        ),
        Positioned(
          bottom: 0,
          child: AlkionIcon(AlkionGlyph.chevronDown, size: 18, color: color),
        ),
      ],
    ),
  );
}

/// The only logged variation and machine, named when that adds to the
/// header: the variation's name differs from the exercise's, or the machine
/// is not the plain default one. Not pressable.
class _VariationLine extends StatelessWidget {
  const _VariationLine({required this.shown});

  final ProgressPickerEntry shown;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Padding(
      key: const Key('progress-exercise-variation'),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: FitLabel.rich(
        TextSpan(
          children: [
            TextSpan(
              text: shown.variationLabel,
              style: WorkoutType.body(size: 15, color: t.text),
            ),
            if (!shown.plainMachine)
              TextSpan(
                text: ' · ${shown.machineLabel}',
                style: WorkoutType.body(size: 15, color: t.dim),
              ),
          ],
        ),
        maxLines: 3,
      ),
    );
  }
}

class _ProgressExerciseSkeleton extends StatelessWidget {
  const _ProgressExerciseSkeleton();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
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
  const _ProgressMessage(this.message, {super.key});

  final String message;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
    child: FitLabel(
      message,
      key: const Key('catalog-progress-message'),
      maxLines: 4,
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
    required this.top,
    required this.today,
    required this.dateColumn,
    required this.metricId,
    required this.metric,
    required this.rawSeries,
    required this.unitService,
    required this.onMetricChanged,
  });

  /// The header, and the selector or variation line, above the metric tabs.
  final List<Widget> top;

  /// Today, for the log's dates.
  final DateTime today;

  /// Measures the log's date column (owned by the section's state).
  final LogDateColumn dateColumn;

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
  /// log shows it as "—". Volume sums the known sets and keeps it.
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
    // What the figures and the log show and subtract. The chart keeps the
    // raw values, so its y-domain and ticks don't move.
    final shownValues = [
      for (final v in seriesValues) v == null ? null : _roundVal(v),
    ];
    // The points with a value, oldest first, for the figures.
    final statPoints = <ProgressDeltaPoint>[
      for (var i = 0; i < rawSeries.length; i++)
        if (shownValues[i] case final v?)
          (date: rawSeries[i].date, value: v, reps: rawSeries[i].topReps),
    ];

    // Chart series — values already in display units.
    final chartSeries = <LineChartPoint>[
      for (var i = 0; i < rawSeries.length; i++)
        if (seriesValues[i] case final v?)
          (date: rawSeries[i].date, value: v, reps: rawSeries[i].topReps),
    ];

    return _ProgressExerciseFrame(
      children: [
        ...top,
        const SizedBox(height: 8),

        // Metric tabs
        _inset(
          TextTabs<String>(
            key: const Key('progress-exercise-metrics'),
            style: TextTabStyle.word,
            semanticsLabel: l.progressMetricChoice,
            options: [
              for (final m in kMetrics)
                TextTab(
                  value: m.id,
                  label: metricShort(l, m.id),
                  key: ValueKey('progress-metric-${m.id}'),
                ),
            ],
            selected: metricId,
            onSelected: onMetricChanged,
          ),
        ),
        const SizedBox(height: 16),

        // Chart, on the page. Fewer than 2 points can't draw a trend, so
        // they get an explanatory message instead.
        _inset(
          chartSeries.length < 2
              ? SizedBox(
                  height: 210,
                  child: Center(
                    child: FitLabel(
                      l.progressTrendNeedsMore,
                      maxLines: 4,
                      textAlign: TextAlign.center,
                      style: WorkoutType.body(size: 13, color: tokens.dim),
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
          _inset(
            FitLabel(
              l.alkionKnownSubtotal(
                rawSeries.fold<int>(0, (n, p) => n + (p.coverage?.known ?? 0)),
                rawSeries.fold<int>(0, (n, p) => n + (p.coverage?.total ?? 0)),
              ),
              maxLines: 4,
              style: WorkoutType.body(size: 12, color: tokens.faint),
            ),
          ),
          const SizedBox(height: 8),
        ],

        // Figures
        _inset(
          _LiftStats(
            points: statPoints,
            metric: metric,
            unit: unit,
            fmtVal: _fmtVal,
          ),
        ),
        const SizedBox(height: 24),

        // Log
        _inset(
          _LogLabel(
            key: const Key('progress-exercise-log-label'),
            label: l.progressByWorkout(metricName),
            // The rows listed below: one per workout with a readable point.
            count: l.progressWorkoutsCount(rawSeries.length),
          ),
        ),
        const SizedBox(height: 4),
        ..._logRows(context, shownValues, unit),
      ],
    );
  }

  /// The log, newest first: date, value, and the change from the nearest
  /// older workout with a value (or the PR mark), as [LogRow]s.
  List<Widget> _logRows(
    BuildContext context,
    List<double?> seriesValues,
    String unit,
  ) {
    final tokens = context.tokens;
    final l = AppLocalizations.of(context);
    final localeName = Localizations.localeOf(context).toLanguageTag();
    // Newest first.
    final reversed = List.generate(rawSeries.length, (i) {
      final origIdx = rawSeries.length - 1 - i;
      return (point: rawSeries[origIdx], value: seriesValues[origIdx]);
    });
    final dates = [
      for (final entry in reversed)
        fmtDateInYear(entry.point.date, localeName, today: today),
    ];
    final dateWidth = dateColumn.width(context, dates);

    return List.generate(reversed.length, (i) {
      final entry = reversed[i];
      final p = entry.point;
      final v = entry.value;
      // The nearest older workout with a value: a change is never measured
      // from a missing one.
      ({ProgressPoint point, double value})? prevEntry;
      for (final older in reversed.skip(i + 1)) {
        if (older.value case final value?) {
          prevEntry = (point: older.point, value: value);
          break;
        }
      }

      // Delta label: for Top set, fall back to the rep change when the
      // weight equals the previous workout's; otherwise a plain signed
      // value. The oldest workout has nothing to compare against, so its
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
        deltaLabel = changeLabel(l, c, fmtVal: _fmtVal);
        final up =
            (c is WeightChange && c.delta > 0) ||
            (c is RepChange && c.delta > 0);
        deltaColor = up && deltaLabel != l.progressSame
            ? tokens.accentText
            : tokens.faint;
      } else {
        final diff = v - prevEntry.value;
        deltaLabel = signedChange(diff, _fmtVal, l);
        deltaColor = diff > 0 && deltaLabel != l.progressSame
            ? tokens.accentText
            : tokens.faint;
      }

      final change = metric.pr && p.isPr
          ? const _PrMark()
          : deltaLabel.isEmpty
          ? null
          : FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Text(
                deltaLabel,
                maxLines: 1,
                softWrap: false,
                style: WorkoutType.mono(
                  size: 12,
                  weight: FontWeight.w400,
                  color: deltaColor,
                ),
              ),
            );
      return LogRow(
        key: ValueKey('progress-exercise-log-$i'),
        date: dates[i],
        dateWidth: dateWidth,
        value: v == null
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
                value: _fmtVal(v),
                unit: unit,
                reps: metric.reps ? p.topReps : null,
                tokens: tokens,
              ),
        change: change,
      );
    });
  }
}

// ── Figures ──────────────────────────────────────────────────────────────────

/// Current, Best and the 12-week change of the shown metric, in the shared
/// stat band.
class _LiftStats extends StatelessWidget {
  const _LiftStats({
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
    String? unitOrNull(String u) => u.isEmpty ? null : u;
    const key = Key('progress-exercise-stats');
    if (points.isEmpty) {
      return StatBand(
        key: key,
        cells: [
          for (final label in [
            l.progressStatCurrent,
            l.progressStatBest,
            l.progressStat12wkDelta,
          ])
            StatCell(label: label, value: '—', unit: unitOrNull(unit)),
        ],
      );
    }

    final last = points.last.value;
    final best = points.map((p) => p.value).reduce((a, b) => a > b ? a : b);

    // Current's unit: for the `top` metric, append ' ×{topReps}'.
    final currentUnit = metric.reps ? '$unit ×${points.last.reps}' : unit;

    // 12wk delta: for Top set, fall back to the rep change when the weight
    // itself didn't move. A weight change keeps the unit in its own slot,
    // styled the same as Current/Best; a rep change or "same" has no weight
    // unit to show there.
    final delta12wk = progressDeltaStat(
      l,
      points: points,
      reps: metric.reps,
      unit: unit,
      fmtVal: fmtVal,
    );

    return StatBand(
      key: key,
      cells: [
        StatCell(
          label: l.progressStatCurrent,
          value: fmtVal(last),
          unit: unitOrNull(currentUnit),
        ),
        StatCell(
          label: l.progressStatBest,
          value: fmtVal(best),
          unit: unitOrNull(unit),
        ),
        StatCell(
          label: l.progressStat12wkDelta,
          value: delta12wk.value,
          unit: delta12wk.unit,
        ),
      ],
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

/// A log row's record mark, as History's rows draw it: the accent glyph and
/// "PR", no border and no fill.
class _PrMark extends StatelessWidget {
  const _PrMark();

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Row(
      key: const Key('progress-exercise-pr'),
      mainAxisSize: MainAxisSize.min,
      children: [
        AlkionIcon(AlkionGlyph.energy, size: 14, color: tokens.accentText),
        const SizedBox(width: 3),
        Text(
          'PR',
          style: WorkoutType.body(
            size: 12,
            weight: FontWeight.w500,
            color: tokens.accentText,
          ),
        ),
      ],
    );
  }
}

/// The log's label and its count: on one line when both fit; otherwise the
/// count moves under the label. The label wraps at spaces and is never cut.
class _LogLabel extends StatelessWidget {
  const _LogLabel({super.key, required this.label, required this.count});

  final String label;
  final String count;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return SizedBox(
      width: double.infinity,
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.end,
        spacing: 8,
        runSpacing: 4,
        children: [
          Text(
            label.toUpperCase(),
            key: const Key('progress-exercise-log-title'),
            style: WorkoutType.body(
              size: 12,
              weight: FontWeight.w500,
              color: tokens.faint,
              letterSpacing: 0.06 * 12,
            ),
          ),
          Text(
            count,
            key: const Key('progress-exercise-log-count'),
            maxLines: 1,
            softWrap: false,
            style: WorkoutType.mono(size: 12, color: tokens.dim),
          ),
        ],
      ),
    );
  }
}
