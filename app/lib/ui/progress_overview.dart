import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/body_workload.dart' show WorkloadAvailability;
import '../data/catalog_execution_repository.dart';
import '../data/progress_exercise_history.dart';
import '../data/progress_sets.dart';
import '../data/progress_weeks.dart';
import '../data/stats_repository.dart';
import '../domain/catalog_execution.dart';
import '../l10n/app_localizations.dart';
import '../store/local_store.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/typography.dart';
import '../units/unit_service.dart';
import '../util/dates.dart';
import '../widgets/fit_label.dart';
import '../widgets/section_label.dart';
import '../widgets/week_columns.dart';
import 'progress_exercise_picker.dart' show progressSetupLabel;
import 'today_stat_tiles.dart' show TodayRecentPr;

/// How many recent PRs the Overview reads before keeping the catalog-backed
/// ones inside its weeks.
const _prReadLimit = 20;

/// How many PR rows the Overview lists.
const _prShowLimit = 5;

/// Where the Overview's data comes from. Create it once (it holds the
/// streams) and keep it for the section's lifetime.
final class ProgressOverviewSource {
  /// Explicit streams, e.g. a snapshot stream shared with another Progress
  /// section over the same [window], or synthetic streams in tests.
  /// [snapshots] must be re-listenable (as [ProgressSetsRepository.watch] and
  /// [StatsRepository.watchRecentPrs] are). [setups] numbers added setups
  /// for the PR rows; without it they read "Added setup".
  ProgressOverviewSource({
    required this.window,
    required this.snapshots,
    required this.recentPrs,
    required this.isDefaultSetup,
    this.setups = const Stream.empty(),
  });

  /// The local store's streams: one [ProgressSetsRepository.watch] over
  /// [window] (default: the 26 weeks ending in [now]'s week) unless
  /// [snapshots] is given, the existing recent-PR stream and the catalog
  /// setups ([ProgressExerciseHistory.watchSetups]).
  factory ProgressOverviewSource.local(
    LocalDatabase db, {
    required DateTime now,
    ProgressWindow? window,
    Stream<ProgressSetsSnapshot>? snapshots,
  }) {
    final w = window ?? ProgressWindow.ending(now);
    final catalog = CatalogExecutionRepository.local(db);
    return ProgressOverviewSource(
      window: w,
      snapshots: snapshots ?? ProgressSetsRepository.local(db).watch(w),
      recentPrs: StatsRepository.local(db).watchRecentPrs(limit: _prReadLimit),
      isDefaultSetup: catalog.isDefaultContext,
      setups: ProgressExerciseHistory.local(db).watchSetups(),
    );
  }

  /// At least [progressDefaultWeeks] weeks, ending with the current week.
  final ProgressWindow window;
  final Stream<ProgressSetsSnapshot> snapshots;
  final Stream<List<TodayRecentPr>> recentPrs;

  /// Whether a selection is its exercise's standard (default) setup.
  final bool Function(CatalogSelectionEvidence selection) isDefaultSetup;

  /// Every live catalog setup, for [progressSetupNumbers]. Re-listenable.
  final Stream<List<ProgressSetupHistory>> setups;
}

/// One recent PR the Overview can name: the set's own catalog selection.
@visibleForTesting
typedef ProgressOverviewPr = ({
  TodayRecentPr pr,

  /// The recorded selection, or null when the PR's exercise had several
  /// setups that day and the PR cannot be tied to one.
  CatalogSelectionEvidence? selection,

  /// The exercise name recorded in the set evidence.
  String name,
});

/// The recent PRs that are inside [weekStarts] and backed by catalog set
/// evidence in [snapshot], newest first, at most [limit].
///
/// The PR stream reports exercise and day only, so a PR is matched to the
/// snapshot's progress rows of that exercise on that day. A PR with no such
/// row has no catalog evidence and is left out (A9). When those rows carry
/// one setup, the PR names it; several setups leave the setup unidentified.
@visibleForTesting
List<ProgressOverviewPr> progressOverviewPrs(
  ProgressSetsSnapshot snapshot,
  List<TodayRecentPr> prs, {
  required List<String> weekStarts,
  int limit = _prShowLimit,
}) {
  if (!snapshot.isReady || weekStarts.isEmpty) return const [];
  final first = weekStarts.first;
  final end = progressAddWeeks(weekStarts.last, 1);
  final byDay = <String, Map<String, CatalogSelectionEvidence>>{};
  for (final row in snapshot.rows) {
    if (row.day.compareTo(first) < 0) continue;
    (byDay['${row.exerciseId}\u0000${row.day}'] ??= {})[row.contextId] ??=
        row.selection;
  }
  final out = <ProgressOverviewPr>[];
  for (final pr in prs) {
    if (out.length >= limit) break;
    if (pr.date.compareTo(first) < 0 || pr.date.compareTo(end) >= 0) continue;
    final setups = byDay['${pr.exerciseId}\u0000${pr.date}'];
    if (setups == null || setups.isEmpty) continue;
    out.add((
      pr: pr,
      selection: setups.length == 1 ? setups.values.single : null,
      name: setups.values.first.displayLabel,
    ));
  }
  return out;
}

/// Progress's Overview: sessions and working sets per week for the last
/// [progressDefaultWeeks] weeks, and the recent PRs in those weeks with the
/// setup each belongs to (A2, A9).
///
/// Not scrollable itself: mount it inside the Progress scroll view. With no
/// [source] it reads the [LocalDatabase] from the context once, at mount,
/// with one mount-time `DateTime.now()` for the window.
class ProgressOverviewSection extends StatefulWidget {
  const ProgressOverviewSection({super.key, this.source});

  final ProgressOverviewSource? source;

  @override
  State<ProgressOverviewSection> createState() =>
      _ProgressOverviewSectionState();
}

class _ProgressOverviewSectionState extends State<ProgressOverviewSection> {
  late final ProgressOverviewSource _source;

  /// The selected week's start, or null for the newest week.
  String? _selectedWeek;

  @override
  void initState() {
    super.initState();
    _source =
        widget.source ??
        ProgressOverviewSource.local(
          context.read<LocalDatabase>(),
          now: DateTime.now(),
        );
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<ProgressSetsSnapshot>(
      stream: _source.snapshots,
      initialData: ProgressSetsSnapshot.loading(_source.window),
      builder: (context, snap) {
        final snapshot = snap.hasError
            ? ProgressSetsSnapshot.unavailable(_source.window)
            : snap.requireData;
        final summary = progressWeeklySummary(
          snapshot,
          weeks: progressDefaultWeeks,
        );
        return _content(context, snapshot, summary);
      },
    );
  }

  Widget _content(
    BuildContext context,
    ProgressSetsSnapshot snapshot,
    ProgressWeeklySummary summary,
  ) {
    final l = AppLocalizations.of(context);
    final tokens = context.tokens;
    final children = <Widget>[
      SectionLabel(label: l.progressOverviewWeeksTitle(progressDefaultWeeks)),
      const SizedBox(height: 12),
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
        _EmptyOverview(key: const Key('progress-overview-empty')),
        if (summary.unqualifiedSessions > 0) ...[
          const SizedBox(height: 12),
          _UnqualifiedLine(count: summary.unqualifiedSessions),
        ],
      ]);
    } else {
      children.addAll(_weeks(context, summary));
      children.addAll([
        const SizedBox(height: 28),
        SectionLabel(label: l.progressOverviewRecentPrs),
        const SizedBox(height: 4),
        StreamBuilder<List<TodayRecentPr>>(
          stream: _source.recentPrs,
          builder: (context, prSnap) =>
              StreamBuilder<List<ProgressSetupHistory>>(
                stream: _source.setups,
                builder: (context, setups) => _prs(
                  context,
                  snapshot,
                  summary,
                  prSnap,
                  progressSetupNumbers(
                    setups.data ?? const [],
                    isDefaultContext: _source.isDefaultSetup,
                  ),
                ),
              ),
        ),
      ]);
    }
    return AnimatedSize(
      duration: Motion.of(context, Motion.base),
      curve: Motion.curve,
      alignment: Alignment.topCenter,
      child: DefaultTextStyle.merge(
        style: WorkoutType.body(size: 14, color: tokens.text),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: children,
        ),
      ),
    );
  }

  List<Widget> _weeks(BuildContext context, ProgressWeeklySummary summary) {
    final l = AppLocalizations.of(context);
    final tokens = context.tokens;
    final locale = Localizations.localeOf(context).toLanguageTag();
    final weeks = summary.weeks;
    var selected = weeks.length - 1;
    if (_selectedWeek != null) {
      final i = weeks.indexWhere((w) => w.weekStart == _selectedWeek);
      if (i >= 0) selected = i;
    }
    String detail(ProgressWeek week) => week.hasSessions
        ? '${l.progressOverviewSessions(week.sessions)} · '
              '${l.progressOverviewWorkingSets(week.workingSets)}'
        : l.progressOverviewNoSessions;
    String weekOf(ProgressWeek week) =>
        l.progressOverviewWeekOf(fmtDate(week.weekStart, locale));
    final totalSessions = weeks.fold<int>(0, (n, w) => n + w.sessions);
    final totalSets = weeks.fold<int>(0, (n, w) => n + w.workingSets);
    final week = weeks[selected];
    return [
      FitLabel(
        '${l.progressOverviewSessions(totalSessions)} · '
        '${l.progressOverviewWorkingSets(totalSets)}',
        key: const Key('progress-overview-totals'),
        maxLines: 2,
        style: WorkoutType.mono(size: 14, color: tokens.text),
      ),
      const SizedBox(height: 16),
      FitLabel(
        l.progressOverviewChartCaption,
        maxLines: 2,
        style: WorkoutType.body(size: 12, color: tokens.dim),
      ),
      const SizedBox(height: 8),
      WeekColumns(
        key: const Key('progress-overview-weeks'),
        weeks: [
          for (final w in weeks)
            WeekColumn(
              weekStart: w.weekStart,
              value: w.hasSessions ? w.workingSets : null,
              semanticsLabel: '${weekOf(w)}: ${detail(w)}',
            ),
        ],
        selected: selected,
        onSelected: (i) => setState(() => _selectedWeek = weeks[i].weekStart),
      ),
      const SizedBox(height: 12),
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
                size: 14,
                weight: FontWeight.w500,
                color: tokens.text,
              ),
            ),
            const SizedBox(height: 2),
            FitLabel(
              detail(week),
              maxLines: 2,
              style: WorkoutType.mono(
                size: 13,
                color: week.hasSessions ? tokens.text : tokens.dim,
              ),
            ),
          ],
        ),
      ),
      if (summary.unqualifiedSessions > 0) ...[
        const SizedBox(height: 12),
        _UnqualifiedLine(count: summary.unqualifiedSessions),
      ],
    ];
  }

  Widget _prs(
    BuildContext context,
    ProgressSetsSnapshot snapshot,
    ProgressWeeklySummary summary,
    AsyncSnapshot<List<TodayRecentPr>> prSnap,
    Map<String, int> setupNumbers,
  ) {
    final l = AppLocalizations.of(context);
    if (prSnap.hasError) {
      return _StateLine(
        key: const Key('progress-overview-prs-unavailable'),
        text: l.progressOverviewPrsUnavailable,
      );
    }
    if (!prSnap.hasData) {
      return _StateLine(
        key: const Key('progress-overview-prs-loading'),
        text: '—',
        semanticsLabel: l.progressOverviewPrsLoading,
      );
    }
    final prs = progressOverviewPrs(
      snapshot,
      prSnap.requireData,
      weekStarts: [for (final w in summary.weeks) w.weekStart],
    );
    if (prs.isEmpty) {
      return _StateLine(
        key: const Key('progress-overview-no-prs'),
        text: l.progressOverviewNoPrs(progressDefaultWeeks),
      );
    }
    return Column(
      key: const Key('progress-overview-prs'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, pr) in prs.indexed)
          _PrRow(
            key: ValueKey('progress-overview-pr-$i'),
            pr: pr,
            setup: _setupLabel(l, pr.selection, setupNumbers),
          ),
      ],
    );
  }

  String _setupLabel(
    AppLocalizations l,
    CatalogSelectionEvidence? selection,
    Map<String, int> numbers,
  ) => selection == null
      ? l.progressOverviewSetupUnidentified
      : progressSetupLabel(
          l,
          selection,
          isDefault: _source.isDefaultSetup(selection),
          number: numbers[selection.contextId],
        );
}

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
  const _EmptyOverview({super.key});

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
            l.progressOverviewEmptyTitle(progressDefaultWeeks),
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

class _PrRow extends StatelessWidget {
  const _PrRow({super.key, required this.pr, required this.setup});

  final ProgressOverviewPr pr;
  final String setup;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final units = context.watch<UnitService>();
    final locale = Localizations.localeOf(context).toLanguageTag();
    final record = pr.pr;
    return Container(
      constraints: const BoxConstraints(minHeight: 48),
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: tokens.line)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FitLabel(
                  pr.name,
                  maxLines: 2,
                  style: WorkoutType.body(
                    size: 16,
                    weight: FontWeight.w500,
                    color: tokens.text,
                  ),
                ),
                const SizedBox(height: 4),
                FitLabel(
                  '$setup · ${fmtDate(record.date, locale, weekday: true)}',
                  maxLines: 2,
                  style: WorkoutType.body(size: 12, color: tokens.dim),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: record.weight == null
                          ? '—'
                          : units.fmtWt(record.weight!),
                      style: WorkoutType.mono(size: 16, color: tokens.text),
                    ),
                    if (record.weight != null)
                      TextSpan(
                        text: units.uLabel,
                        style: WorkoutType.mono(size: 12, color: tokens.dim),
                      ),
                    TextSpan(
                      text: record.reps == null ? ' ×—' : ' ×${record.reps}',
                      style: WorkoutType.mono(size: 14, color: tokens.dim),
                    ),
                  ],
                ),
                maxLines: 1,
                softWrap: false,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
