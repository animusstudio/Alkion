import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/body_workload.dart' show WorkloadAvailability;
import '../data/progress_sets.dart';
import '../data/progress_weeks.dart';
import '../data/stats_repository.dart';
import '../l10n/app_localizations.dart';
import '../store/local_store.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/typography.dart';
import '../units/unit_format.dart';
import '../util/dates.dart';
import '../widgets/dot_chart.dart';
import '../widgets/fit_label.dart';
import '../widgets/stat_band.dart';
import 'progress_period.dart';
import 'progress_year.dart';

/// Where the Overview's data comes from. Create it once (it holds the
/// streams) and keep it for the section's lifetime; the Progress screen
/// passes a new source over the same streams when its read widens.
final class ProgressOverviewSource {
  /// Explicit streams, e.g. streams shared with another Progress section, or
  /// synthetic streams in tests. Both must be re-listenable (as
  /// [ProgressSetsRepository.watch] and [StatsRepository.watchPrWeeks] are).
  ProgressOverviewSource({
    required this.window,
    required this.snapshots,
    required this.prWeeks,
    this.year,
  });

  /// The local store's streams over [window] (default: the
  /// [progressReadWeeks] weeks ending in [now]'s week): one
  /// [ProgressSetsRepository.watch] unless [snapshots] is given, and one
  /// [StatsRepository.watchPrWeeks] unless [prWeeks] is given, and the year
  /// of training ending in [now]'s week.
  factory ProgressOverviewSource.local(
    LocalDatabase db, {
    required DateTime now,
    ProgressWindow? window,
    Stream<ProgressSetsSnapshot>? snapshots,
    Stream<ProgressPrWeeks>? prWeeks,
  }) {
    final w = window ?? ProgressWindow.ending(now);
    return ProgressOverviewSource(
      window: w,
      snapshots: snapshots ?? ProgressSetsRepository.local(db).watch(w),
      prWeeks: prWeeks ?? StatsRepository.local(db).watchPrWeeks(w),
      year: ProgressYearSource.local(db, now: now),
    );
  }

  /// The window read; the snapshots report their own.
  final ProgressWindow window;
  final Stream<ProgressSetsSnapshot> snapshots;
  final Stream<ProgressPrWeeks> prWeeks;

  /// The year of training at the section's end; null leaves it out.
  final ProgressYearSource? year;
}

/// Progress's Overview: the period row, working sets per week as dot
/// columns with a readout of the chosen week, and six figures for the period
/// (D7, D8, A5 to A7). The last year of training ends it whatever the period
/// shows ([ProgressYearSection]).
///
/// The period is the Progress screen's: [weeks] is the chosen one, which the
/// period row shows, and [shownWeeks] the one the content shows. They differ
/// only while a wider read loads, so what is on screen stays there.
/// [onWeeksChanged] reports a new choice; without it the section keeps its
/// own period (standalone use). Content never shows more weeks than the
/// snapshot it draws holds. [today] is the year's last day, in local time;
/// without it the clock is read at each build.
///
/// Not scrollable itself: mount it inside the Progress scroll view. With no
/// [source] it reads the [LocalDatabase] from the context once, at mount,
/// with one mount-time `DateTime.now()` for the window.
class ProgressOverviewSection extends StatefulWidget {
  const ProgressOverviewSection({
    super.key,
    this.source,
    this.weeks = progressDefaultWeeks,
    this.shownWeeks,
    this.onWeeksChanged,
    this.today,
  });

  final ProgressOverviewSource? source;
  final int weeks;
  final int? shownWeeks;
  final ValueChanged<int>? onWeeksChanged;
  final DateTime? today;

  @override
  State<ProgressOverviewSection> createState() =>
      _ProgressOverviewSectionState();
}

class _ProgressOverviewSectionState extends State<ProgressOverviewSection> {
  ProgressOverviewSource? _own;
  late int _weeks = widget.weeks;

  /// The selected week's start, or null for the newest week. Cleared when
  /// the shown period changes, whichever section chose it.
  String? _selectedWeek;
  int? _selectedIn;

  // The last summary and figures, kept while their inputs are the same
  // objects, so a rebuild (each drag tick on the chart) does not count again.
  ProgressSetsSnapshot? _summaryOf;
  int? _summaryWeeks;
  ProgressWeeklySummary? _summary;
  ProgressPrWeeks? _figuresPrs;
  ProgressOverviewFigures? _figures;

  ProgressWeeklySummary _summaryFor(ProgressSetsSnapshot snapshot, int weeks) {
    if (!identical(snapshot, _summaryOf) || weeks != _summaryWeeks) {
      _summaryOf = snapshot;
      _summaryWeeks = weeks;
      _summary = progressWeeklySummary(snapshot, weeks: weeks);
      _figures = null;
    }
    return _summary!;
  }

  ProgressOverviewFigures _figuresFor(
    ProgressWeeklySummary summary,
    ProgressPrWeeks? prs,
  ) {
    final figures = _figures;
    if (figures != null && identical(prs, _figuresPrs)) return figures;
    _figuresPrs = prs;
    return _figures = progressOverviewFigures(summary, prs: prs);
  }

  ProgressOverviewSource get _source =>
      widget.source ??
      (_own ??= ProgressOverviewSource.local(
        context.read<LocalDatabase>(),
        now: DateTime.now(),
      ));

  @override
  void didUpdateWidget(ProgressOverviewSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.weeks != oldWidget.weeks) _weeks = widget.weeks;
  }

  /// A period tap. The selected period tapped again changes nothing here;
  /// the screen may take it as a retry of a failed read.
  void _choose(int weeks) {
    if (weeks != _weeks) {
      setState(() {
        _weeks = weeks;
        _selectedWeek = null;
      });
    }
    widget.onWeeksChanged?.call(weeks);
  }

  int _shown(ProgressSetsSnapshot snapshot) {
    final wanted = widget.onWeeksChanged == null
        ? _weeks
        : widget.shownWeeks ?? widget.weeks;
    return math.min(wanted, snapshot.window.weekCount);
  }

  @override
  Widget build(BuildContext context) {
    final source = _source;
    return StreamBuilder<ProgressSetsSnapshot>(
      stream: source.snapshots,
      initialData: ProgressSetsSnapshot.loading(source.window),
      builder: (context, snap) {
        final snapshot = snap.hasError
            ? ProgressSetsSnapshot.unavailable(
                snap.data?.window ?? source.window,
              )
            : snap.requireData;
        final shown = _shown(snapshot);
        if (shown != _selectedIn) {
          _selectedIn = shown;
          _selectedWeek = null;
        }
        final summary = _summaryFor(snapshot, shown);
        return StreamBuilder<ProgressPrWeeks>(
          stream: source.prWeeks,
          builder: (context, prs) => _content(context, summary, prs),
        );
      },
    );
  }

  Widget _content(
    BuildContext context,
    ProgressWeeklySummary summary,
    AsyncSnapshot<ProgressPrWeeks> prs,
  ) {
    final l = AppLocalizations.of(context);
    final tokens = context.tokens;
    final children = <Widget>[
      ProgressPeriodTabs(weeks: _weeks, onChanged: _choose),
    ];
    if (!summary.isReady) {
      final loading = summary.availability == WorkloadAvailability.loading;
      children.add(
        loading
            ? _StateLine(
                key: const Key('progress-overview-loading'),
                text: '—',
                semanticsLabel: l.progressOverviewLoading,
              )
            : _StateLine(
                key: const Key('progress-overview-unavailable'),
                text: l.progressOverviewUnavailable,
              ),
      );
    } else if (!summary.hasSessions) {
      children.addAll([
        _EmptyOverview(
          key: const Key('progress-overview-empty'),
          weeks: summary.weeks.length,
        ),
        if (summary.unqualifiedSessions > 0) ...[
          const SizedBox(height: 4),
          _UnqualifiedLine(count: summary.unqualifiedSessions),
        ],
      ]);
    } else {
      final prWeeks = prs.hasError ? null : prs.data;
      final figures = _figuresFor(summary, prWeeks);
      children.addAll([
        ..._chart(context, summary, prWeeks, prsFailed: prs.hasError),
        const SizedBox(height: 14),
        _tiles(
          context,
          figures,
          prsState: prs.hasError
              ? _PrsState.unavailable
              : figures.prs == null
              ? _PrsState.loading
              : _PrsState.ready,
        ),
        if (summary.unqualifiedSessions > 0) ...[
          const SizedBox(height: 12),
          _UnqualifiedLine(count: summary.unqualifiedSessions),
        ],
      ]);
    }
    final year = _source.year;
    if (year != null) {
      children.add(
        ProgressYearSection(
          key: const ValueKey('progress-overview-year'),
          source: year,
          today: widget.today,
          // The stat band ends on a rule of its own.
          rule: children.last is! StatBand,
        ),
      );
    }
    // Always open: the section's height follows its content (a read that
    // lands, a period with more rows) on the fold's motion, and settles at
    // once under reduced motion.
    return Fold(
      open: true,
      child: DefaultTextStyle.merge(
        style: WorkoutType.body(size: 14, color: tokens.text),
        child: Column(
          key: const Key('progress-overview'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: children,
        ),
      ),
    );
  }

  List<Widget> _chart(
    BuildContext context,
    ProgressWeeklySummary summary,
    ProgressPrWeeks? prs, {
    required bool prsFailed,
  }) {
    final l = AppLocalizations.of(context);
    final tokens = context.tokens;
    final locale = l.localeName;
    final weeks = summary.weeks;
    final starts = [for (final w in weeks) w.weekStart];
    final prsKnown = prs != null && prs.covers(starts);
    var selected = weeks.length - 1;
    if (_selectedWeek != null) {
      final i = starts.indexOf(_selectedWeek!);
      if (i >= 0) selected = i;
    }
    String detail(ProgressWeek week) {
      if (!week.hasSessions) return l.progressOverviewNoWorkouts;
      final prCount = prsKnown ? prs.of(week.weekStart) : 0;
      // A count never breaks from its noun, and the unavailable wording is
      // one phrase. PRs are left out at zero and while they load; a failed PR
      // read says so rather than look like none.
      return [
            l.progressWorkoutsCount(week.sessions),
            l.progressOverviewWorkingSets(week.workingSets),
            if (prCount > 0) l.progressOverviewPrs(prCount),
          ]
          .map((part) => part.replaceFirst(' ', '\u00A0'))
          .followedBy([
            if (prsFailed)
              l.progressOverviewPrsUnavailable.replaceAll(' ', '\u00A0'),
          ])
          .join(' · ');
    }

    String weekOf(ProgressWeek week) =>
        l.progressOverviewWeekOf(fmtDate(week.weekStart, locale));
    final largest = weeks.fold<int>(0, (m, w) => math.max(m, w.workingSets));
    final week = weeks[selected];
    final axis = WorkoutType.mono(size: 12, color: tokens.dim);
    return [
      const SizedBox(height: 18),
      ExcludeSemantics(
        child: Row(
          key: const Key('progress-overview-chart-head'),
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: FitLabel(
                l.progressOverviewChartCaption.toUpperCase(),
                maxLines: 2,
                style: StatBand.labelStyle(tokens),
              ),
            ),
            const SizedBox(width: 12),
            Text(
              l.progressOverviewChartMax(fmtCount(largest.toDouble())),
              key: const Key('progress-overview-chart-max'),
              style: axis,
            ),
          ],
        ),
      ),
      const SizedBox(height: 10),
      DotColumns(
        key: const Key('progress-overview-weeks'),
        values: [for (final w in weeks) w.hasSessions ? w.workingSets : null],
        semanticsLabel: l.progressOverviewChartCaption,
        semanticsValue: (i) => '${weekOf(weeks[i])}: ${detail(weeks[i])}',
        selected: selected,
        onSelected: (i) => setState(() => _selectedWeek = starts[i]),
        columnKey: (i) => ValueKey('progress-overview-week-$i'),
      ),
      const SizedBox(height: 8),
      ExcludeSemantics(
        child: Row(
          children: [
            Expanded(
              child: FitLabel(fmtDate(starts.first, locale), style: axis),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FitLabel(
                fmtDate(starts.last, locale),
                textAlign: TextAlign.end,
                style: axis,
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 16),
      Semantics(
        container: true,
        liveRegion: true,
        child: Column(
          key: const Key('progress-overview-selected-week'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FitLabel(
              weekOf(week),
              maxLines: 2,
              style: WorkoutType.body(
                size: 15,
                weight: FontWeight.w500,
                color: tokens.text,
              ),
            ),
            const SizedBox(height: 2),
            FitLabel(
              detail(week),
              maxLines: 3,
              style: WorkoutType.mono(size: 12.5, color: tokens.dim),
            ),
          ],
        ),
      ),
    ];
  }

  Widget _tiles(
    BuildContext context,
    ProgressOverviewFigures figures, {
    required _PrsState prsState,
  }) {
    final l = AppLocalizations.of(context);
    final locale = l.localeName;
    String count(int n) => fmtCount(n.toDouble());
    final perWorkout = figures.setsPerWorkout;
    final perWeek = figures.workoutsPerWeek;
    final busiest = figures.busiest;
    final prs = figures.prs;
    return StatBand(
      key: const Key('progress-overview-tiles'),
      columns: 2,
      cells: [
        StatCell(
          key: const ValueKey('progress-overview-tile-workouts'),
          label: l.progressOverviewTileWorkouts,
          value: count(figures.workouts),
          detail: l.progressOverviewPerWeek(perWeek ?? '—'),
        ),
        StatCell(
          key: const ValueKey('progress-overview-tile-sets'),
          label: l.progressOverviewTileWorkingSets,
          value: count(figures.workingSets),
          detail: l.progressOverviewPerWorkout(
            perWorkout == null ? '—' : count(perWorkout),
          ),
        ),
        StatCell(
          key: const ValueKey('progress-overview-tile-active'),
          label: l.progressOverviewTileActiveWeeks,
          value: count(figures.activeWeeks),
          unit: '/ ${figures.weeks}',
        ),
        StatCell(
          key: const ValueKey('progress-overview-tile-prs'),
          label: l.progressOverviewTilePrs,
          value: prs == null ? '—' : count(prs),
          semanticsLabel: switch (prsState) {
            _PrsState.ready => null,
            _PrsState.loading => l.todayStatLoading,
            _PrsState.unavailable => l.progressOverviewPrsUnavailable,
          },
        ),
        StatCell(
          key: const ValueKey('progress-overview-tile-exercises'),
          label: l.progressOverviewTileExercises,
          value: count(figures.exercises),
        ),
        StatCell(
          key: const ValueKey('progress-overview-tile-busiest'),
          label: l.progressOverviewTileBusiestWeek,
          value: busiest == null ? '—' : count(busiest.workingSets),
          unit: busiest == null
              ? null
              : l.progressOverviewSetsUnit(busiest.workingSets),
          detail: busiest == null ? null : fmtDate(busiest.weekStart, locale),
          semanticsLabel: busiest == null
              ? l.progressOverviewWorkingSets(0)
              : null,
        ),
      ],
    );
  }
}

enum _PrsState { loading, ready, unavailable }

class _StateLine extends StatelessWidget {
  const _StateLine({super.key, required this.text, this.semanticsLabel});
  final String text;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: semanticsLabel == null
          ? FitLabel(
              text,
              maxLines: 6,
              textAlign: TextAlign.center,
              style: WorkoutType.body(size: 13, color: tokens.dim),
            )
          : Text(
              text,
              semanticsLabel: semanticsLabel,
              textAlign: TextAlign.center,
              style: WorkoutType.body(size: 13, color: tokens.dim),
            ),
    );
  }
}

class _UnqualifiedLine extends StatelessWidget {
  const _UnqualifiedLine({required this.count});
  final int count;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return FitLabel(
      AppLocalizations.of(context).progressOverviewUnqualified(count),
      key: const Key('progress-overview-unqualified'),
      maxLines: 6,
      style: WorkoutType.body(size: 12, color: tokens.dim),
    );
  }
}

class _EmptyOverview extends StatelessWidget {
  const _EmptyOverview({super.key, required this.weeks});
  final int weeks;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final tokens = context.tokens;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FitLabel(
            l.progressOverviewEmptyTitle(weeks),
            maxLines: 4,
            style: WorkoutType.body(
              size: 16,
              weight: FontWeight.w500,
              color: tokens.text,
            ),
          ),
          const SizedBox(height: 6),
          FitLabel(
            l.progressOverviewEmptyBody,
            maxLines: 6,
            style: WorkoutType.body(size: 13, color: tokens.dim),
          ),
        ],
      ),
    );
  }
}
