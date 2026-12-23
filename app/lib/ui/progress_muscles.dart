import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:provider/provider.dart';

import '../data/body_workload.dart';
import '../data/progress_period_bins.dart';
import '../data/progress_sets.dart';
import '../data/progress_weeks.dart';
import '../l10n/app_localizations.dart';
import '../store/local_store.dart';
import '../theme/alkion_icon.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/typography.dart';
import '../util/dates.dart';
import '../widgets/dot_chart.dart';
import '../widgets/fit_label.dart';
import '../widgets/section_label.dart';
import 'body_figure.dart' show workloadRegionLabel;
import 'progress_heatmap.dart';
import 'progress_period.dart';
import '../widgets/w_sheet.dart';

/// Progress's Muscles section (A8, A9): data first. The period row, a header
/// with an info button, the body coloured by the period's set counts with a
/// Primary/All toggle on the figure, the legend, the count of sets not
/// attributed (when any), and all 13 regions ranked by their set count, each
/// with how long ago it was last trained and opening its weekly trend in
/// place.
///
/// Each trend is a [Fold] under its row: on a region change the open trend
/// folds while the new one unfolds, on one clock, and the scroll offset
/// follows them frame by frame so the tapped row stays where it is on screen
/// (see [_ProgressMusclesSectionState._toggle]).
///
/// Counts come from the muscle profile recorded with each set, primary role
/// by default with an "all roles" choice. A region count is the number of
/// distinct sets touching it; counts overlap across regions and no total
/// across regions is shown. How sets are counted is in a sheet
/// ([showProgressMusclesInfo]), not on the page.
///
/// Not scrollable itself: mount it inside the Progress scroll view, with no
/// horizontal padding: the region rows reach the screen edges for their
/// press highlight, and the section insets everything else by 16 dp. With no
/// [snapshots] it reads the [LocalDatabase] from the context once, at mount,
/// with one mount-time `DateTime.now()` for the window. A shared stream
/// (e.g. the Overview's) is passed with its [window]; it must be
/// re-listenable, as [ProgressSetsRepository.watch] is.
///
/// The period is the Progress screen's, shared with the Overview: [weeks] is
/// the chosen one (the period row shows it), [shownWeeks] the one the
/// content shows (it lags [weeks] only while a wider read loads), and
/// [onWeeksChanged] reports a new choice. Without [onWeeksChanged] the
/// section keeps its own period. Content never shows more weeks than the
/// snapshot it draws holds.
///
/// [today] is the day the "days ago" are counted to, in local time; the
/// screen passes its own and rebuilds the section when the day changes.
/// Without it the clock is read at each build.
///
/// [visible] must be true only while this section is on screen: the Progress
/// tab is the shell's current tab AND Muscles is the selected section. While
/// false the native body is unmounted (see [ProgressHeatmap]) and the region
/// list runs no motion. A [visibility] listenable, when given, must also be
/// true; only the body and the region list's ticker mode follow its changes,
/// the rest of the section is not rebuilt.
class ProgressMusclesSection extends StatefulWidget {
  const ProgressMusclesSection({
    super.key,
    this.window,
    this.snapshots,
    this.weeks = progressDefaultWeeks,
    this.shownWeeks,
    this.onWeeksChanged,
    this.today,
    required this.visible,
    this.visibility,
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
  final DateTime? today;
  final bool visible;
  final ValueListenable<bool>? visibility;

  /// Replaces the native body (tests).
  final ProgressBodySurfaceBuilder? bodySurface;

  /// The key of [region]'s row, for tests.
  static Key regionKey(WorkloadMuscle region) =>
      ValueKey('progress-muscles-region-${region.name}');

  /// The key of the line under [region]'s name, for tests.
  static Key lastTrainedKey(WorkloadMuscle region) =>
      ValueKey('progress-muscles-last-${region.name}');

  @override
  State<ProgressMusclesSection> createState() => _ProgressMusclesSectionState();
}

class _ProgressMusclesSectionState extends State<ProgressMusclesSection>
    with SingleTickerProviderStateMixin {
  late final ProgressWindow _window;
  late final Stream<ProgressSetsSnapshot> _snapshots;
  late int _weeks = widget.weeks;
  ProgressRoleFilter _role = ProgressRoleFilter.primary;

  /// Whether the user chose which region is open; until then the busiest
  /// region of the view is.
  bool _regionChosen = false;

  /// The region the user opened; null with [_regionChosen] is none open.
  WorkloadMuscle? _region;

  /// The week whose exact count is shown under the trend; null is the
  /// newest. Cleared when the region or the shown period changes.
  String? _week;
  int? _weekIn;

  /// Each region row's place, to keep the tapped row still on screen while
  /// another row opens or closes above it.
  final _rowKeys = {
    for (final region in WorkloadMuscle.values) region: GlobalKey(),
  };

  /// Each region's trend fold, read for how far it moves in a frame.
  final _foldKeys = {
    for (final region in WorkloadMuscle.values) region: GlobalKey(),
  };

  /// The tapped row the scroll offset keeps still while the folds move;
  /// null when nothing is followed.
  WorkloadMuscle? _anchor;

  /// Runs [_follow] once a frame while [_anchor] is set.
  Ticker? _follower;

  // The summary costs most; it depends on the snapshot and the period only,
  // so a role change or a week pick reuses it. The view adds the role.
  ProgressSetsSnapshot? _summarized;
  int? _summarizedWeeks;
  ProgressMuscleSummary? _summary;
  ProgressMusclesView? _view;
  ProgressRoleFilter? _viewRole;

  // The newest day per region looks at the whole snapshot: once per snapshot
  // and role, whatever the period.
  ProgressSetsSnapshot? _lastTrainedOf;
  final _lastTrained = <ProgressRoleFilter, Map<WorkloadMuscle, String>>{};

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
    widget.visibility?.addListener(_visibilityChanged);
  }

  @override
  void didUpdateWidget(ProgressMusclesSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.weeks != oldWidget.weeks) _weeks = widget.weeks;
    if (!identical(widget.visibility, oldWidget.visibility)) {
      oldWidget.visibility?.removeListener(_visibilityChanged);
      widget.visibility?.addListener(_visibilityChanged);
    }
    _visibilityChanged();
  }

  @override
  void dispose() {
    widget.visibility?.removeListener(_visibilityChanged);
    _stopFollowing();
    _follower?.dispose();
    super.dispose();
  }

  bool get _onScreen => widget.visible && (widget.visibility?.value ?? true);

  /// A hidden section follows nothing; its folds settle on their own.
  void _visibilityChanged() {
    if (!_onScreen) _stopFollowing();
  }

  /// A period tap. Only another period changes what is shown; a tap on the
  /// chosen one still reaches the screen, which retries a failed read.
  void _choose(int weeks) {
    if (weeks != _weeks) setState(() => _weeks = weeks);
    widget.onWeeksChanged?.call(weeks);
  }

  /// The weeks the content shows for [snapshot].
  int _shown(ProgressSetsSnapshot snapshot) => math.min(
    widget.onWeeksChanged == null ? _weeks : widget.shownWeeks ?? widget.weeks,
    snapshot.window.weekCount,
  );

  ProgressMusclesView _viewFor(ProgressSetsSnapshot snapshot, int weeks) {
    if (!identical(snapshot, _summarized) || _summarizedWeeks != weeks) {
      _summarized = snapshot;
      _summarizedWeeks = weeks;
      _summary = progressMuscleSummary(snapshot, weeks: weeks);
      _view = null;
    }
    if (_view == null || _viewRole != _role) {
      _viewRole = _role;
      _view = progressMusclesView(
        snapshot,
        weeks: weeks,
        role: _role,
        summary: _summary,
      );
    }
    return _view!;
  }

  Map<WorkloadMuscle, String> _lastTrainedFor(ProgressSetsSnapshot snapshot) {
    if (!identical(snapshot, _lastTrainedOf)) {
      _lastTrainedOf = snapshot;
      _lastTrained.clear();
    }
    return _lastTrained[_role] ??= progressLastTrained(snapshot, role: _role);
  }

  /// How long ago each region was last trained, as its row says it.
  Map<WorkloadMuscle, String> _agoFor(
    AppLocalizations l,
    ProgressSetsSnapshot snapshot,
  ) {
    final days = _lastTrainedFor(snapshot);
    final today = isoDate(widget.today ?? DateTime.now());
    return {
      for (final region in WorkloadMuscle.values)
        // A count stays with its noun where the line wraps.
        region: switch (days[region]) {
          null => l.progressMusclesNotTrained(snapshot.window.weekCount),
          // A workout dated after today counts as today.
          final day => l.progressMusclesLastTrained(
            math.max(0, progressDaysBetween(day, today)),
          ),
        }.replaceAllMapped(_countSpace, (m) => '${m[1]}\u00A0'),
    };
  }

  static final _countSpace = RegExp(r'(\d) ');

  /// Opens [region], or closes it when it is the open one, keeping its row
  /// where it is on screen.
  ///
  /// Only folds above the tapped row move it (its own trend opens below it),
  /// so from the tap on, [_follow] moves the scroll offset by what those
  /// folds are about to move in each frame, before that frame lays out: the
  /// row stays still, clamped to the scroll range, so at the top or the end
  /// of the list the rows move by the folds' own steps instead. A press on
  /// another row keeps that row still instead ([_pointer]); a drag, fling,
  /// wheel or trackpad scroll ends the following at once.
  ///
  /// Under reduced motion the folds reach their heights in the next frame,
  /// so the offset moves by the closing height above together with the
  /// state change.
  void _toggle(WorkloadMuscle region, WorkloadMuscle? open) {
    final position = Scrollable.maybeOf(context)?.position;
    final settles = MediaQuery.disableAnimationsOf(context) || !_onScreen;
    var closing = 0.0;
    if (settles && open != null && open != region) {
      final openTop = _top(_rowKeys[open]!),
          tappedTop = _top(_rowKeys[region]!);
      if (openTop != null && tappedTop != null && openTop < tappedTop) {
        closing = _fold(open)?.size.height ?? 0;
      }
    }
    setState(() {
      _regionChosen = true;
      _region = region == open ? null : region;
      _week = null;
    });
    if (position == null || !position.hasPixels) return;
    if (!settles) {
      _startFollowing(region, position);
    } else if (closing > 0) {
      position.jumpTo(
        (position.pixels - closing).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        ),
      );
    }
  }

  static double? _top(GlobalKey key) {
    final box = key.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize || !box.attached) return null;
    return box.localToGlobal(Offset.zero).dy;
  }

  RenderFold? _fold(WorkloadMuscle region) {
    final box = _foldKeys[region]!.currentContext?.findRenderObject();
    return box is RenderFold && box.attached && box.hasSize ? box : null;
  }

  /// The scroll position [_scrolling] listens to while following.
  ScrollPosition? _followed;

  /// Follows from [region]'s row. Always takes effect: a follower still
  /// winding down from the last change starts over, so its first frame,
  /// before the new folds move, cannot end it.
  void _startFollowing(WorkloadMuscle region, ScrollPosition position) {
    // A list already scrolling (an animation, a fling) is not the user's
    // to take: it is left alone, as a drag would leave it.
    if (position.isScrollingNotifier.value) {
      _stopFollowing();
      return;
    }
    if (_anchor == null) {
      GestureBinding.instance.pointerRouter.addGlobalRoute(_pointer);
    }
    if (!identical(position, _followed)) {
      _followed?.isScrollingNotifier.removeListener(_scrolling);
      _followed = position..isScrollingNotifier.addListener(_scrolling);
    }
    _anchor = region;
    final follower = _follower ??= createTicker(_follow);
    if (follower.isActive) follower.stop();
    follower.start();
  }

  void _stopFollowing() {
    if (_anchor == null) return;
    _anchor = null;
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_pointer);
    _followed?.isScrollingNotifier.removeListener(_scrolling);
    _followed = null;
    _follower?.stop();
  }

  /// A drag or a fling took the list: it is the user's from now on.
  void _scrolling() {
    if (_followed?.isScrollingNotifier.value ?? false) _stopFollowing();
  }

  /// A press on a region row (or its trend) keeps that row under the finger
  /// until the press lands or becomes a drag; a press anywhere else leaves
  /// the following as it is. A wheel or a trackpad scroll ends it.
  void _pointer(PointerEvent event) {
    if (event is PointerSignalEvent || event is PointerPanZoomStartEvent) {
      _stopFollowing();
    } else if (event is PointerDownEvent) {
      final pressed = _regionAt(event.position);
      if (pressed != null) _anchor = pressed;
    }
  }

  /// The region whose row or trend fold is under [point], a global position.
  WorkloadMuscle? _regionAt(Offset point) {
    bool under(RenderBox? box) {
      if (box == null || !box.attached || !box.hasSize) return false;
      return (box.localToGlobal(Offset.zero) & box.size).contains(point);
    }

    for (final region in WorkloadMuscle.values) {
      final row = _rowKeys[region]!.currentContext?.findRenderObject();
      if (under(row is RenderBox ? row : null) || under(_fold(region))) {
        return region;
      }
    }
    return null;
  }

  /// One frame of following, before the frame lays out: the folds above the
  /// tapped row move by their next height less their current one, and the
  /// offset moves with them. Stops once no fold moves.
  void _follow(Duration elapsed) {
    final anchor = _anchor;
    final position = _followed;
    final anchorTop = anchor == null ? null : _top(_rowKeys[anchor]!);
    if (position == null || !position.hasPixels || anchorTop == null) {
      _stopFollowing();
      return;
    }
    final now = SchedulerBinding.instance.currentFrameTimeStamp;
    var shift = 0.0;
    var moving = false;
    for (final region in WorkloadMuscle.values) {
      final fold = _fold(region);
      final next = fold?.heightAt(now);
      if (fold == null || next == null) continue;
      moving = true;
      if (fold.localToGlobal(Offset.zero).dy < anchorTop) {
        shift += next - fold.size.height;
      }
    }
    if (shift != 0) {
      final to = (position.pixels + shift).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );
      if (to != position.pixels) position.jumpTo(to);
    }
    // The tap's own frame starts the folds: they move from the next one.
    if (!moving && elapsed > Duration.zero) _stopFollowing();
  }

  void _openInfo(int weeks, int? unattributed) => showProgressMusclesInfo(
    context,
    weeks: weeks,
    unattributedSets: unattributed,
  );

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
        if (weeks != _weekIn) {
          _weekIn = weeks;
          _week = null;
        }
        final view = _viewFor(snapshot, weeks);
        return _content(context, view, snapshot, weeks);
      },
    );
  }

  Widget _content(
    BuildContext context,
    ProgressMusclesView view,
    ProgressSetsSnapshot snapshot,
    int weeks,
  ) {
    final l = AppLocalizations.of(context), t = context.tokens;
    final ready = view.isReady && view.hasAnyRows && view.eligibleSets > 0;
    final unattributed = ready ? view.unattributedSets : null;
    final children = <Widget>[
      _inset(ProgressPeriodTabs(weeks: _weeks, onChanged: _choose)),
      const SizedBox(height: 8),
      // The info button's icon ends on the content edge.
      Padding(
        padding: const EdgeInsetsDirectional.only(start: 16, end: 2),
        child: SectionLabel(
          label: l.progressMusclesTitle,
          action: IconButton(
            key: const Key('progress-muscles-info'),
            tooltip: l.progressMusclesInfo,
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: () => _openInfo(weeks, unattributed),
            icon: AlkionIcon(AlkionGlyph.info, size: 20, color: t.dim),
          ),
        ),
      ),
    ];
    Widget state(String key, String text, {String? semantics}) => _inset(
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Semantics(
          label: semantics,
          excludeSemantics: semantics != null,
          child: FitLabel(
            text,
            key: Key(key),
            maxLines: 4,
            style: WorkoutType.body(size: 14, color: t.dim),
          ),
        ),
      ),
    );
    final role = _RoleToggle(
      role: _role,
      onChanged: (role) => setState(() => _role = role),
    );
    final unattributedLine = unattributed != null && unattributed > 0
        ? _UnattributedLine(
            count: unattributed,
            onTap: () => _openInfo(weeks, unattributed),
          )
        : null;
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
    } else if (!view.hasAttributedSets) {
      // The role can still change what is shown: its toggle stays.
      children.addAll([
        _inset(ProgressFigureControls(trailing: role)),
        state('progress-muscles-no-attributed', l.progressMusclesNoAttributed),
        ?unattributedLine,
      ]);
    } else {
      children.addAll([
        const SizedBox(height: 4),
        _inset(switch (widget.visibility) {
          null => ProgressHeatmap(
            counts: view.periodCounts,
            weeks: weeks,
            visible: widget.visible,
            surface: widget.bodySurface,
            trailing: role,
          ),
          final visibility => ValueListenableBuilder<bool>(
            valueListenable: visibility,
            builder: (context, shown, _) => ProgressHeatmap(
              counts: view.periodCounts,
              weeks: weeks,
              visible: widget.visible && shown,
              surface: widget.bodySurface,
              trailing: role,
            ),
          ),
        }),
        const SizedBox(height: 4),
        // The line keeps its slot when it is not shown, so a role or period
        // change that adds or removes it remounts nothing below it.
        unattributedLine ?? const SizedBox.shrink(),
        const SizedBox(height: 8),
        ..._regions(context, view, snapshot, weeks),
      ]);
    }
    return Material(
      type: MaterialType.transparency,
      child: Column(
        key: const Key('progress-muscles'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: children,
      ),
    );
  }

  List<Widget> _regions(
    BuildContext context,
    ProgressMusclesView view,
    ProgressSetsSnapshot snapshot,
    int weeks,
  ) {
    final counts = view.periodCounts;
    final ranked = progressMusclesRanked(counts);
    final open = _regionChosen ? _region : ranked.first;
    final largest = counts[ranked.first]!;
    final rows = _RegionRows(
      key: const Key('progress-muscles-regions'),
      ranked: ranked,
      counts: counts,
      ago: _agoFor(AppLocalizations.of(context), snapshot),
      largest: largest,
      open: open,
      rowKeys: _rowKeys,
      foldKeys: _foldKeys,
      onTap: (region) => _toggle(region, open),
      trend: open == null
          ? null
          : _trend(context, view, snapshot.window, weeks, open),
    );
    return [
      _inset(const _Hairline()),
      // A hidden section's folds settle at once and hold no ticker.
      switch (widget.visibility) {
        null => TickerMode(enabled: widget.visible, child: rows),
        final visibility => ValueListenableBuilder<bool>(
          valueListenable: visibility,
          builder: (context, shown, rows) =>
              TickerMode(enabled: widget.visible && shown, child: rows!),
          child: rows,
        ),
      },
    ];
  }

  Widget _trend(
    BuildContext context,
    ProgressMusclesView view,
    ProgressWindow window,
    int weeks,
    WorkloadMuscle region,
  ) {
    final l = AppLocalizations.of(context), t = context.tokens;
    final locale = l.localeName;
    final weekly = view.weeklyCounts(region);
    final starts = window.lastWeeks(weeks);
    var selected = starts.length - 1;
    if (_week != null) {
      final i = starts.indexOf(_week!);
      if (i >= 0) selected = i;
    }
    final name = workloadRegionLabel(context, region);
    String line(int i) => l.progressMusclesRegionWeek(
      weekly[i],
      name,
      fmtDate(starts[i], locale).replaceAll(' ', '\u00A0'),
    );
    final axis = WorkoutType.mono(size: 12, color: t.dim);
    // Its fold is its one entrance: no fade of its own.
    return KeyedSubtree(
      key: ValueKey('progress-muscles-trend-${region.name}'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 2, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            DotColumns(
              key: const Key('progress-muscles-trend'),
              values: weekly,
              height: _trendHeight,
              semanticsLabel: l.progressMusclesChartCaption,
              semanticsValue: line,
              selected: selected,
              onSelected: (i) => setState(() => _week = starts[i]),
              columnKey: (i) => ValueKey('progress-muscles-week-$i'),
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
            const SizedBox(height: 10),
            Semantics(
              container: true,
              liveRegion: true,
              child: FitLabel(
                line(selected),
                key: const Key('progress-muscles-selected-week'),
                maxLines: 3,
                style: WorkoutType.mono(size: 12.5, color: t.dim),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Height of a region's weekly trend.
const double _trendHeight = 54;

Widget _inset(Widget child) =>
    Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: child);

/// The 13 regions ranked by [counts], highest first; ties keep the
/// [WorkloadMuscle] order. Every region is listed, zeros included.
List<WorkloadMuscle> progressMusclesRanked(Map<WorkloadMuscle, int> counts) {
  final ranked = [...WorkloadMuscle.values];
  ranked.sort((a, b) {
    final byCount = (counts[b] ?? 0).compareTo(counts[a] ?? 0);
    return byCount != 0 ? byCount : a.index.compareTo(b.index);
  });
  return ranked;
}

/// Opens "How sets are counted": where the counts come from, what Primary
/// and All count, why region counts are never added up, what the shading
/// shows over [weeks] weeks, and that coverage is partial, with the
/// [unattributedSets] of the view when above zero (null when not known).
Future<void> showProgressMusclesInfo(
  BuildContext context, {
  required int weeks,
  int? unattributedSets,
}) {
  return showWSheet<void>(
    context,
    tall: true,
    builder: (_) =>
        _MusclesInfoSheet(weeks: weeks, unattributedSets: unattributedSets),
  );
}

class _MusclesInfoSheet extends StatelessWidget {
  const _MusclesInfoSheet({required this.weeks, this.unattributedSets});

  final int weeks;
  final int? unattributedSets;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context), t = context.tokens;
    final unattributed = unattributedSets;
    Widget paragraph(String key, String lead, String body) => Padding(
      padding: const EdgeInsets.only(top: 14),
      child: _InfoParagraph(
        key: Key('progress-muscles-info-$key'),
        lead: lead,
        body: body,
      ),
    );
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .9,
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          key: const Key('progress-muscles-info-sheet'),
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: FitLabel(
                        l.progressMusclesInfo,
                        maxLines: 3,
                        style: WorkoutType.display(size: 22, color: t.text),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: l.commonDone,
                    onPressed: () => Navigator.pop(context),
                    icon: const AlkionIcon(AlkionGlyph.close),
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                  ),
                ],
              ),
              paragraph(
                'source',
                l.progressMusclesInfoSourceLead,
                l.progressMusclesSource,
              ),
              paragraph(
                'roles',
                l.progressMusclesInfoRolesLead,
                l.progressMusclesInfoRoles,
              ),
              paragraph(
                'overlap',
                l.progressMusclesInfoOverlapLead,
                l.progressMusclesSharedNote,
              ),
              paragraph(
                'shading',
                l.progressMusclesInfoShadingLead,
                l.progressHeatmapLegendNote(weeks),
              ),
              paragraph(
                'coverage',
                l.progressMusclesInfoCoverageLead,
                [
                  l.progressMusclesInfoCoverage,
                  if (unattributed != null && unattributed > 0)
                    l.progressMusclesInfoUnattributed(unattributed),
                ].join(' '),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One paragraph of the sheet: a bold lead word, then the text, wrapped
/// freely (the sheet scrolls). A word never splits: when the widest word is
/// wider than the line at the user's text size, the whole paragraph shrinks
/// just enough for it to fit.
class _InfoParagraph extends StatelessWidget {
  const _InfoParagraph({super.key, required this.lead, required this.body});

  final String lead, body;

  static const double _size = 14;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final ambient = MediaQuery.textScalerOf(context);
    final leadStyle = WorkoutType.body(
      size: _size,
      weight: FontWeight.w500,
      color: t.text,
    );
    final bodyStyle = WorkoutType.body(size: _size, color: t.dim);
    return LayoutBuilder(
      builder: (context, box) {
        // Lines break at spaces only; a no-break space joins its words.
        var widest = 0.0;
        for (final word in '$lead $body'.split(RegExp('[ \t\n]+'))) {
          if (word.isEmpty) continue;
          final painter = TextPainter(
            text: TextSpan(
              text: word,
              style: DefaultTextStyle.of(context).style.merge(leadStyle),
            ),
            textDirection: Directionality.of(context),
            textScaler: ambient,
            maxLines: 1,
          )..layout();
          widest = math.max(widest, painter.width);
          painter.dispose();
        }
        final scaler = widest <= box.maxWidth
            ? ambient
            : TextScaler.linear(
                ambient.scale(_size) / _size * (box.maxWidth / widest) * .98,
              );
        return Text.rich(
          TextSpan(
            children: [
              TextSpan(text: '$lead ', style: leadStyle),
              TextSpan(text: body),
            ],
          ),
          style: bodyStyle,
          textScaler: scaler,
        );
      },
    );
  }
}

/// Primary and All, on the figure. Primary is the default.
class _RoleToggle extends StatelessWidget {
  const _RoleToggle({required this.role, required this.onChanged});

  final ProgressRoleFilter role;
  final ValueChanged<ProgressRoleFilter> onChanged;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return ProgressPillToggle<ProgressRoleFilter>(
      key: const Key('progress-muscles-roles'),
      label: l.progressMusclesRoleLabel,
      options: [
        for (final option in ProgressRoleFilter.values)
          ProgressPillOption(
            key: ValueKey('progress-muscles-role-${option.name}'),
            value: option,
            label: option == ProgressRoleFilter.primary
                ? l.progressMusclesRolePrimary
                : l.progressMusclesRoleAny,
          ),
      ],
      selected: role,
      onSelected: onChanged,
    );
  }
}

/// "{n} sets not attributed" with a small info glyph; opens the sheet.
class _UnattributedLine extends StatelessWidget {
  const _UnattributedLine({required this.count, required this.onTap});

  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context), t = context.tokens;
    final text = l.progressMusclesUnattributed(count);
    return Semantics(
      container: true,
      button: true,
      label: text,
      child: InkWell(
        key: const Key('progress-muscles-unattributed'),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: ExcludeSemantics(
              // The glyph follows the last word, also when the text wraps.
              // (FitLabel cannot measure an inline glyph; the line has only
              // short words.)
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(text: text),
                    WidgetSpan(
                      alignment: PlaceholderAlignment.middle,
                      child: Padding(
                        padding: const EdgeInsetsDirectional.only(start: 8),
                        child: AlkionIcon(
                          AlkionGlyph.info,
                          size: 15,
                          color: t.dim,
                        ),
                      ),
                    ),
                  ],
                ),
                style: WorkoutType.mono(size: 12.5, color: t.dim),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A 1 dp `line` rule across its parent's width.
class _Hairline extends StatelessWidget {
  const _Hairline();

  @override
  Widget build(BuildContext context) =>
      SizedBox(height: 1, child: ColoredBox(color: context.tokens.line));
}

/// The ranked region rows, each between hairlines, each followed by its
/// trend's [Fold]: the [open] one holds [trend], a closing one keeps the
/// trend it had until it has folded.
///
/// Name, dot bar and count share a line while the widest name and count
/// leave the bar room; otherwise every row puts its bar on a line of its own
/// under the name and count, so a long name or large text never squeezes the
/// bar out or splits a word. How long ago the region was trained has a line of
/// its own under the name in both, at the same size open and closed, so a
/// row's height never changes with its trend.
class _RegionRows extends StatelessWidget {
  const _RegionRows({
    super.key,
    required this.ranked,
    required this.counts,
    required this.ago,
    required this.largest,
    required this.open,
    required this.rowKeys,
    required this.foldKeys,
    required this.onTap,
    required this.trend,
  });

  final List<WorkloadMuscle> ranked;
  final Map<WorkloadMuscle, int> counts;
  final Map<WorkloadMuscle, String> ago;
  final int largest;
  final WorkloadMuscle? open;
  final Map<WorkloadMuscle, GlobalKey> rowKeys, foldKeys;
  final ValueChanged<WorkloadMuscle> onTap;
  final Widget? trend;

  static const double _gap = 16;

  /// The narrowest bar worth a line shared with the name.
  static const double _minBar = 60;

  /// The widest share of the row the name column may take on a shared line.
  static const double _maxNameShare = .45;

  static TextStyle nameStyle(Color color) =>
      WorkoutType.body(size: 15, color: color);

  static TextStyle countStyle(Color color) =>
      WorkoutType.mono(size: 14, color: color);

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final names = {
      for (final region in ranked) region: workloadRegionLabel(context, region),
    };
    return LayoutBuilder(
      builder: (context, box) {
        final inner = box.maxWidth - 32;
        double widest(Iterable<String> texts, TextStyle style) {
          var w = 0.0;
          for (final text in texts) {
            final painter = TextPainter(
              text: TextSpan(
                text: text,
                style: DefaultTextStyle.of(context).style.merge(style),
              ),
              textDirection: Directionality.of(context),
              textScaler: MediaQuery.textScalerOf(context),
              maxLines: 1,
            )..layout();
            w = math.max(w, painter.width);
            painter.dispose();
          }
          return w.ceilToDouble();
        }

        final nameWidth = widest(names.values, nameStyle(t.text));
        final countWidth = widest([
          for (final region in ranked) '${counts[region] ?? 0}',
        ], countStyle(t.text));
        final inline =
            nameWidth <= inner * _maxNameShare &&
            inner - nameWidth - countWidth - 2 * _gap >= _minBar;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final region in ranked) ...[
              KeyedSubtree(
                key: rowKeys[region],
                child: _RegionRow(
                  key: ProgressMusclesSection.regionKey(region),
                  region: region,
                  name: names[region]!,
                  count: counts[region] ?? 0,
                  ago: ago[region]!,
                  largest: largest,
                  isOpen: region == open,
                  nameWidth: inline ? nameWidth : null,
                  countWidth: countWidth,
                  onTap: () => onTap(region),
                ),
              ),
              Fold(
                key: foldKeys[region],
                open: region == open && trend != null,
                child: region == open ? trend : null,
              ),
              _inset(const _Hairline()),
            ],
          ],
        );
      },
    );
  }
}

class _RegionRow extends StatelessWidget {
  const _RegionRow({
    super.key,
    required this.region,
    required this.name,
    required this.count,
    required this.ago,
    required this.largest,
    required this.isOpen,
    required this.nameWidth,
    required this.countWidth,
    required this.onTap,
  });

  final WorkloadMuscle region;
  final String name;

  /// How long ago the region was last trained.
  final String ago;
  final int count, largest;
  final bool isOpen;

  /// The name column on a shared line; null puts the bar on its own line.
  final double? nameWidth;
  final double countWidth;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context), t = context.tokens;
    final color = isOpen ? t.text : t.dim;
    final bar = DotBar(value: count, max: largest, emphasis: isOpen);
    final countText = SizedBox(
      width: countWidth,
      child: Text(
        '$count',
        key: ValueKey('progress-muscles-count-${region.name}'),
        maxLines: 1,
        softWrap: false,
        textAlign: TextAlign.end,
        style: _RegionRows.countStyle(color),
      ),
    );
    final nameWidth = this.nameWidth;
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            if (nameWidth != null) ...[
              SizedBox(
                width: nameWidth,
                child: FitLabel(
                  name,
                  maxLines: 1,
                  style: _RegionRows.nameStyle(color),
                ),
              ),
              const SizedBox(width: _RegionRows._gap),
              Expanded(child: bar),
            ] else
              Expanded(
                child: FitLabel(
                  name,
                  maxLines: 2,
                  style: _RegionRows.nameStyle(color),
                ),
              ),
            const SizedBox(width: _RegionRows._gap),
            countText,
          ],
        ),
        const SizedBox(height: 2),
        FitLabel(
          ago,
          key: ProgressMusclesSection.lastTrainedKey(region),
          maxLines: 2,
          style: WorkoutType.body(size: 12, color: t.dim),
        ),
        if (nameWidth == null) ...[const SizedBox(height: 8), bar],
      ],
    );
    return Semantics(
      container: true,
      button: true,
      expanded: isOpen,
      label: '${l.progressMusclesRegionSets(count, name)}, $ago',
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              heightFactor: 1,
              child: ExcludeSemantics(child: content),
            ),
          ),
        ),
      ),
    );
  }
}
