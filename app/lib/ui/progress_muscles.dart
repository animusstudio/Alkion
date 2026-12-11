import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/body_workload.dart';
import '../data/progress_period_bins.dart';
import '../data/progress_sets.dart';
import '../data/progress_weeks.dart';
import '../l10n/app_localizations.dart';
import '../store/local_store.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import '../theme/motion.dart';
import '../theme/typography.dart';
import '../util/dates.dart';
import '../widgets/fit_label.dart';
import '../widgets/section_label.dart';
import '../widgets/text_motion.dart';
import 'body_figure.dart' show workloadRegionLabel;
import 'progress_heatmap.dart';
import 'progress_segments.dart';

/// Progress's Muscles section (A3, A4, A5, A9): weekly working sets for a
/// chosen body region over 4, 12 or 26 weeks, and a body heatmap of the same
/// period's counts.
///
/// Counts come from the muscle profile recorded with each set (D1), primary
/// role by default with an "all roles" toggle (D2). A region count is the
/// number of distinct sets touching it; counts overlap across regions and
/// no total across regions is shown.
///
/// Not scrollable itself: mount it inside the Progress scroll view. With no
/// [snapshots] it reads the [LocalDatabase] from the context once, at mount,
/// with one mount-time `DateTime.now()` for the window. A shared stream
/// (e.g. the Overview's) is passed with its [window]; it must be
/// re-listenable, as [ProgressSetsRepository.watch] is.
///
/// The period is the Progress screen's, shared with the Overview: [weeks] is
/// the chosen one (the period control shows it), [shownWeeks] the one the
/// content shows (it lags [weeks] only while a wider read loads), and
/// [onWeeksChanged] reports a new choice. Without [onWeeksChanged] the
/// section keeps its own period. Content never shows more weeks than the
/// snapshot it draws holds.
///
/// [visible] must be true only while this section is on screen: the Progress
/// tab is the shell's current tab AND Muscles is the selected section. While
/// false the native body is unmounted (see [ProgressHeatmap]).
class ProgressMusclesSection extends StatefulWidget {
  const ProgressMusclesSection({
    super.key,
    this.window,
    this.snapshots,
    this.weeks = progressDefaultWeeks,
    this.shownWeeks,
    this.onWeeksChanged,
    required this.visible,
    this.bodySurface,
  }) : assert(
         (window == null) == (snapshots == null),
         'Pass window and snapshots together',
       );

  final ProgressWindow? window;
  final Stream<ProgressSetsSnapshot>? snapshots;
  final int weeks;
  final int? shownWeeks;
  final ValueChanged<int>? onWeeksChanged;
  final bool visible;

  /// Replaces the native body (tests).
  final ProgressBodySurfaceBuilder? bodySurface;

  @override
  State<ProgressMusclesSection> createState() => _ProgressMusclesSectionState();
}

class _ProgressMusclesSectionState extends State<ProgressMusclesSection> {
  late final ProgressWindow _window;
  late final Stream<ProgressSetsSnapshot> _snapshots;
  late int _weeks = widget.weeks;
  ProgressRoleFilter _role = ProgressRoleFilter.primary;

  /// The region the user chose; null follows the busiest region.
  WorkloadMuscle? _region;

  /// The week whose exact count is shown under the chart; null is the newest.
  String? _week;

  ProgressSetsSnapshot? _summarized;
  int? _summarizedWeeks;
  ProgressMuscleSummary? _summary;

  @override
  void initState() {
    super.initState();
    if (widget.snapshots != null) {
      _window = widget.window!;
      _snapshots = widget.snapshots!;
    } else {
      _window = ProgressWindow.ending(DateTime.now());
      _snapshots = ProgressSetsRepository.local(
        context.read<LocalDatabase>(),
      ).watch(_window);
    }
  }

  @override
  void didUpdateWidget(ProgressMusclesSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.weeks != oldWidget.weeks) _weeks = widget.weeks;
  }

  void _choose(int weeks) {
    setState(() {
      _weeks = weeks;
      _week = null;
    });
    widget.onWeeksChanged?.call(weeks);
  }

  /// The weeks the content shows for [snapshot].
  int _shown(ProgressSetsSnapshot snapshot) => math.min(
    widget.onWeeksChanged == null ? _weeks : widget.shownWeeks ?? widget.weeks,
    snapshot.window.weekCount,
  );

  /// The summary does not depend on the role, so a role switch reuses it.
  ProgressMuscleSummary _summaryFor(ProgressSetsSnapshot snapshot, int weeks) {
    if (!identical(snapshot, _summarized) || _summarizedWeeks != weeks) {
      _summarized = snapshot;
      _summarizedWeeks = weeks;
      _summary = progressMuscleSummary(snapshot, weeks: weeks);
    }
    return _summary!;
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<ProgressSetsSnapshot>(
      stream: _snapshots,
      initialData: ProgressSetsSnapshot.loading(_window),
      builder: (context, snap) {
        final snapshot = snap.hasError
            ? ProgressSetsSnapshot.unavailable(snap.data?.window ?? _window)
            : snap.requireData;
        final weeks = _shown(snapshot);
        final view = progressMusclesView(
          snapshot,
          weeks: weeks,
          role: _role,
          summary: _summaryFor(snapshot, weeks),
        );
        return _content(context, view, snapshot.window, weeks);
      },
    );
  }

  Widget _content(
    BuildContext context,
    ProgressMusclesView view,
    ProgressWindow window,
    int weeks,
  ) {
    final l = AppLocalizations.of(context), t = context.tokens;
    final dim = WorkoutType.body(size: 12, color: t.dim);
    final children = <Widget>[
      SectionLabel(label: l.progressMusclesTitle),
      const SizedBox(height: 8),
      FitLabel(
        l.progressMusclesSource,
        key: const Key('progress-muscles-source'),
        maxLines: 6,
        style: dim,
      ),
      const SizedBox(height: 16),
      ProgressSegments(
        key: const Key('progress-muscles-periods'),
        label: l.progressMusclesPeriodLabel,
        options: [
          for (final weeks in progressPeriods)
            (
              key: ValueKey('progress-muscles-period-$weeks'),
              label: l.progressMusclesPeriod(weeks),
              selected: weeks == _weeks,
              onTap: () => _choose(weeks),
            ),
        ],
      ),
      const SizedBox(height: 8),
      ProgressSegments(
        key: const Key('progress-muscles-roles'),
        label: l.progressMusclesRoleLabel,
        options: [
          for (final role in ProgressRoleFilter.values)
            (
              key: ValueKey('progress-muscles-role-${role.name}'),
              label: role == ProgressRoleFilter.primary
                  ? l.progressMusclesRolePrimary
                  : l.progressMusclesRoleAny,
              selected: role == _role,
              onTap: () => setState(() => _role = role),
            ),
        ],
      ),
      const SizedBox(height: 8),
      FitLabel(l.progressMusclesRoleHint, maxLines: 4, style: dim),
      const SizedBox(height: 16),
    ];
    Widget state(String key, String text, {String? semantics}) => Semantics(
      label: semantics,
      excludeSemantics: semantics != null,
      child: FitLabel(
        text,
        key: Key(key),
        maxLines: 4,
        style: WorkoutType.body(size: 14, color: t.dim),
      ),
    );
    if (!view.isReady) {
      children.add(
        view.availability == WorkloadAvailability.loading
            ? state(
                'progress-muscles-loading',
                '—',
                semantics: l.progressMusclesLoading,
              )
            : state(
                'progress-muscles-unavailable',
                l.progressMusclesUnavailable,
              ),
      );
    } else if (!view.hasAnyRows) {
      children.add(state('progress-muscles-empty', l.progressMusclesEmpty));
    } else if (view.eligibleSets == 0) {
      children.add(
        state(
          'progress-muscles-period-empty',
          l.progressMusclesPeriodEmpty(weeks),
        ),
      );
    } else {
      children.addAll([
        FitLabel(
          l.progressMusclesCoverage(view.unattributedSets),
          key: const Key('progress-muscles-coverage'),
          maxLines: 6,
          style: WorkoutType.body(size: 14, color: t.text),
        ),
        const SizedBox(height: 16),
        if (!view.hasAttributedSets)
          state('progress-muscles-no-attributed', l.progressMusclesNoAttributed)
        else
          ..._attributed(context, view, window, weeks),
      ]);
    }
    return Column(
      key: const Key('progress-muscles'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: children,
    );
  }

  List<Widget> _attributed(
    BuildContext context,
    ProgressMusclesView view,
    ProgressWindow window,
    int weeks,
  ) {
    final l = AppLocalizations.of(context), t = context.tokens;
    final counts = view.periodCounts;
    var busiest = WorkloadMuscle.values.first;
    for (final region in WorkloadMuscle.values) {
      if (counts[region]! > counts[busiest]!) busiest = region;
    }
    final region = _region ?? busiest;
    final weekly = view.weeklyCounts(region);
    final starts = window.lastWeeks(weeks);
    var selected = starts.length - 1;
    if (_week != null) {
      final i = starts.indexOf(_week!);
      if (i >= 0) selected = i;
    }
    final locale = l.localeName;
    String bar(int i) =>
        l.progressMusclesWeekBar(weekly[i], fmtDate(starts[i], locale));
    final name = workloadRegionLabel(context, region);
    return [
      SectionLabel(label: l.progressHeatmapTitle),
      const SizedBox(height: 12),
      ProgressHeatmap(
        counts: counts,
        weeks: weeks,
        visible: widget.visible,
        surface: widget.bodySurface,
      ),
      const SizedBox(height: 24),
      SectionLabel(label: l.progressMusclesRegionLabel),
      const SizedBox(height: 12),
      _RegionChooser(
        counts: counts,
        selected: region,
        onSelected: (r) => setState(() {
          _region = r;
          _week = null;
        }),
      ),
      const SizedBox(height: 8),
      FitLabel(
        l.progressMusclesSharedNote,
        key: const Key('progress-muscles-shared-note'),
        maxLines: 4,
        style: WorkoutType.body(size: 12, color: t.dim),
      ),
      const SizedBox(height: 24),
      FitLabel(
        l.progressMusclesRegionPeriod(counts[region]!, name, weeks),
        key: const Key('progress-muscles-region-period'),
        maxLines: 3,
        style: WorkoutType.body(
          size: 16,
          weight: FontWeight.w500,
          color: t.text,
        ),
      ),
      const SizedBox(height: 4),
      FitLabel(
        l.progressMusclesChartCaption,
        maxLines: 2,
        style: WorkoutType.body(size: 12, color: t.dim),
      ),
      const SizedBox(height: 8),
      _WeekBars(
        key: const Key('progress-muscles-chart'),
        counts: weekly,
        labels: [for (var i = 0; i < weekly.length; i++) bar(i)],
        firstLabel: fmtDate(starts.first, locale),
        lastLabel: fmtDate(starts.last, locale),
        selected: selected,
        onSelected: (i) => setState(() => _week = starts[i]),
      ),
      const SizedBox(height: 8),
      Semantics(
        container: true,
        liveRegion: true,
        child: FitLabel(
          bar(selected),
          key: const Key('progress-muscles-selected-week'),
          maxLines: 2,
          style: WorkoutType.mono(size: 14, color: t.text),
        ),
      ),
    ];
  }
}

/// The 13 regions, each with its own period count (A5: shared sets count in
/// every region they touch; no total is offered).
class _RegionChooser extends StatelessWidget {
  const _RegionChooser({
    required this.counts,
    required this.selected,
    required this.onSelected,
  });
  final Map<WorkloadMuscle, int> counts;
  final WorkloadMuscle selected;
  final ValueChanged<WorkloadMuscle> onSelected;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context), t = context.tokens;
    return LayoutBuilder(
      builder: (context, box) => Wrap(
        key: const Key('progress-muscles-regions'),
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final region in WorkloadMuscle.values)
            _regionChip(context, l, t, region, box.maxWidth),
        ],
      ),
    );
  }

  Widget _regionChip(
    BuildContext context,
    AppLocalizations l,
    WorkoutTokens t,
    WorkloadMuscle region,
    double maxWidth,
  ) {
    final isSelected = region == selected;
    final name = workloadRegionLabel(context, region);
    final count = counts[region] ?? 0;
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: GlitchTap(
        enabled: !isSelected,
        child: Semantics(
          button: true,
          selected: isSelected,
          label: l.progressMusclesRegionChip(count, name),
          excludeSemantics: true,
          child: Material(
            key: ValueKey('progress-muscles-region-${region.name}'),
            color: isSelected ? t.surface2 : t.sunken,
            shape: StadiumBorder(
              side: BorderSide(color: isSelected ? t.accentText : t.line),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => onSelected(region),
              focusColor: t.focus.withValues(alpha: .16),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: GlitchLabel(
                          name,
                          fit: true,
                          maxLines: 2,
                          style: WorkoutType.body(
                            size: 14,
                            weight: FontWeight.w500,
                            color: isSelected ? t.text : t.dim,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '$count',
                        key: ValueKey('progress-muscles-count-${region.name}'),
                        style: WorkoutType.mono(
                          size: 14,
                          color: isSelected ? t.accentText : t.text,
                        ),
                      ),
                    ],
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

/// Weekly set counts of one region as bars, oldest first, scaled to the
/// period's busiest week. A tap selects a week for its exact count.
class _WeekBars extends StatelessWidget {
  const _WeekBars({
    super.key,
    required this.counts,
    required this.labels,
    required this.firstLabel,
    required this.lastLabel,
    required this.selected,
    required this.onSelected,
  });
  final List<int> counts;
  final List<String> labels;
  final String firstLabel, lastLabel;
  final int selected;
  final ValueChanged<int> onSelected;

  static const double _height = 88;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final duration = Motion.of(context, Motion.base);
    final max = counts.fold<int>(0, (m, c) => c > m ? c : m);
    final gap = counts.length > 12 ? 1.0 : 2.0;
    Widget column(int i) {
      final isSelected = i == selected;
      final value = counts[i];
      final height = max == 0 || value == 0
          ? 0.0
          : (2 + (_height - 2) * value / max).clamp(2.0, _height);
      return Expanded(
        child: Semantics(
          button: true,
          selected: isSelected,
          label: labels[i],
          excludeSemantics: true,
          child: GestureDetector(
            key: ValueKey('progress-muscles-bar-$i'),
            behavior: HitTestBehavior.opaque,
            onTap: () => onSelected(i),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: gap),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.end,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AnimatedContainer(
                    duration: duration,
                    curve: Motion.curve,
                    height: height,
                    decoration: BoxDecoration(
                      color: isSelected ? t.accent : t.lineStrong,
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Container(height: 2, color: isSelected ? t.accent : t.line),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final axis = WorkoutType.mono(size: 11, color: t.dim);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: _height + 6,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [for (var i = 0; i < counts.length; i++) column(i)],
          ),
        ),
        const SizedBox(height: 6),
        ExcludeSemantics(
          child: Row(
            children: [
              Expanded(child: FitLabel(firstLabel, style: axis)),
              const SizedBox(width: 8),
              Expanded(
                child: FitLabel(
                  lastLabel,
                  textAlign: TextAlign.end,
                  style: axis,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
