import 'dart:math';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import '../data/models.dart';
import '../data/body_workload.dart';
import '../ui/body_figure.dart';
import '../ui/workload_top_muscles.dart';
import '../l10n/app_localizations.dart';
import '../theme/alkion_icon.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/tokens.dart';
import '../theme/typography.dart';
import '../util/dates.dart';
import '../theme/press_feedback.dart';
import 'fit_label.dart';
import 'row_spinner.dart';
import 'text_motion.dart';

// ── HeroLayout ────────────────────────────────────────────────────────────────

/// The gap between the info column and the figure.
const _figureGap = 12.0;

/// The info column keeps this width beside the figure.
const _heroInfoWidth = 152.0;

/// The widest figure of the hero, about 1.35 times the day view's.
const _heroFigureWidth = 240.0;

/// The muscles the hero lists.
const _heroMuscles = 4;

const _titleLines = 4, _stateLines = 4, _messageLines = 5;

/// A long word in the title shrinks this far before it is cut.
const _titleMinScale = .6;

const _titleGap = 6.0, _stateGap = 4.0, _musclesGap = 16.0, _entryGap = 8.0;

TextStyle _titleStyle([Color? color]) =>
    WorkoutType.display(size: 28, color: color);
TextStyle _stateStyle([Color? color]) =>
    WorkoutType.body(size: 13, color: color);
TextStyle _lineStyle([Color? color]) =>
    WorkoutType.body(size: 14, color: color);

/// Whether the hero on a screen [width] wide stacks the figure under its
/// text: from about 1.33 times the normal text size, earlier than the other
/// overviews ([splitOverviewStacked]), because its larger figure leaves too
/// little room for a long word beside it.
bool heroStacked(BuildContext context, double width) =>
    width - 2 * AppSpacing.pad < 240 ||
    MediaQuery.textScalerOf(context).scale(12) > 16;

/// The hero figure's width on a screen [width] wide. Beside the info it takes
/// what the info column leaves, up to the screen's end edge; stacked under
/// the info it is the size every other screen shows.
double heroFigureWidth(BuildContext context, double width) {
  if (heroStacked(context, width)) {
    return max(1, min(BodyFigure.largeWidth, width - 2 * AppSpacing.pad));
  }
  return (width - AppSpacing.pad - _figureGap - _heroInfoWidth).clamp(
    BodyFigure.compactWidth,
    _heroFigureWidth,
  );
}

/// The lines above the muscles, for measuring: the same texts the layout
/// draws. [lineLines] is how many lines [line] may take.
typedef HeroText = ({
  String title,
  String? state,
  InlineSpan line,
  int lineLines,
});

/// The height a [HeroLayout] on a screen [width] wide needs for [text]. It
/// always leaves room for four muscles, so a workload that arrives, or has
/// fewer, moves nothing below.
double heroHeight(
  BuildContext context,
  double width,
  HeroText text, {
  bool muscles = true,
}) {
  final stacked = heroStacked(context, width);
  final figureWidth = heroFigureWidth(context, width);
  final figureHeight = BodyFigure.artHeightFor(figureWidth);
  final space =
      width -
      AppSpacing.pad -
      (stacked ? AppSpacing.pad : _figureGap + figureWidth);
  double height(String text, TextStyle style, int lines) =>
      labelHeight(context, text, style, lines: lines, space: space);
  final l = AppLocalizations.of(context);
  final info =
      height(text.title, _titleStyle(), _titleLines) +
      _titleGap +
      (text.state == null
          ? 0
          : height(text.state!, _stateStyle(), _stateLines) + _stateGap) +
      spanHeight(
        context,
        text.line,
        _lineStyle(),
        lines: text.lineLines,
        space: space,
      ) +
      (muscles
          ? _musclesGap +
                [
                  WorkloadTopMuscles.accentBarsHeight(context, _heroMuscles),
                  for (final message in [l.bodyEmpty, l.plainTodayCouldntLoad])
                    height(message, _lineStyle(), _messageLines),
                ].reduce(max)
          : 0) +
      _entryGap +
      _entryHeight(context);
  return (stacked
          ? info + AppSpacing.md + figureHeight
          : max(info, figureHeight))
      .ceilToDouble();
}

double _entryHeight(BuildContext context) => max(
  AppSpacing.touch,
  labelHeight(context, '0', _lineStyle(), space: double.infinity),
);

/// Today's hero, flat on the page and as wide as the screen: the workout's
/// name, its state and one line, its main muscles as dot bars and the way to
/// the whole workload, beside a body figure that runs to the screen's end
/// edge. Large text stacks the figure below. The figure's box never meets
/// the text's. The day pages and the running workout use it.
class HeroLayout extends StatefulWidget {
  const HeroLayout({
    super.key,
    required this.title,
    this.state,
    required this.line,
    this.muscles = true,
    this.workload,
    this.bodyVisible = true,
    this.bodyVisibility,
  });

  final String title;

  /// Why this workout is shown ("Up next"), in the accent; the empty workout
  /// has none.
  final String? state;

  /// The line below the state, such as the exercise count.
  final Widget line;

  /// Whether the main muscles are listed; the empty workout plans none.
  final bool muscles;

  /// Null reads as loading.
  final WorkoutWorkload? workload;
  final bool bodyVisible;

  /// When given, must also be true for the body to show; only the body
  /// follows its changes.
  final ValueListenable<bool>? bodyVisibility;

  @override
  State<HeroLayout> createState() => _HeroLayoutState();
}

class _HeroLayoutState extends State<HeroLayout> {
  final _figure = BodyFigureController();

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final workload =
        widget.workload ?? WorkoutWorkload.loading(WorkoutWorkloadMode.planned);
    return LayoutBuilder(
      builder: (context, box) {
        final stacked = heroStacked(context, box.maxWidth);
        final width = heroFigureWidth(context, box.maxWidth);
        // The figure's space is the same with and without it.
        Widget figureFor(bool shown) => SizedBox(
          key: const Key('hero-figure'),
          width: width,
          height: BodyFigure.artHeightFor(width),
          child: shown
              ? BodyFigure(
                  // Every page shares Today's one intro turn.
                  introKey: SplitCard,
                  width: width,
                  workload: workload,
                  controller: _figure,
                  // Drags beside the body swipe the day pages.
                  turnFraction: .5,
                  // The figure sits on the page: its box takes `bg`.
                  background: t.bg,
                )
              : null,
        );
        final visibility = widget.bodyVisibility;
        final figure = visibility == null
            ? figureFor(widget.bodyVisible)
            : ValueListenableBuilder<bool>(
                valueListenable: visibility,
                builder: (context, shown, _) =>
                    figureFor(widget.bodyVisible && shown),
              );
        final information = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            FitLabel(
              widget.title,
              maxLines: _titleLines,
              minScale: _titleMinScale,
              style: _titleStyle(t.text),
            ),
            const SizedBox(height: _titleGap),
            if (widget.state case final state?) ...[
              FitLabel(
                state,
                maxLines: _stateLines,
                style: _stateStyle(t.accentText),
              ),
              const SizedBox(height: _stateGap),
            ],
            widget.line,
            if (widget.muscles) ...[
              const SizedBox(height: _musclesGap),
              _HeroMuscles(workload: workload),
            ],
            const SizedBox(height: _entryGap),
            _HeroWorkloadEntry(onPressed: _figure.openWorkload),
          ],
        );
        if (stacked) {
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.pad),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                information,
                const SizedBox(height: AppSpacing.md),
                Center(child: figure),
              ],
            ),
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(width: AppSpacing.pad),
            Expanded(child: information),
            const SizedBox(width: _figureGap),
            figure,
          ],
        );
      },
    );
  }
}

/// The hero's main muscles, or one short line when there are none to show.
/// Loading holds the height of the full list.
class _HeroMuscles extends StatelessWidget {
  const _HeroMuscles({required this.workload});

  final WorkoutWorkload workload;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    Widget message(String text) => FitLabel(
      text,
      key: const Key('hero-muscles-state'),
      maxLines: _messageLines,
      style: _lineStyle(context.tokens.dim),
    );
    const list = _heroMuscles;
    switch (workload.availability) {
      case WorkloadAvailability.unavailable:
        return message(l.plainTodayCouldntLoad);
      case WorkloadAvailability.loading:
        return SizedBox(
          height: WorkloadTopMuscles.accentBarsHeight(context, list),
          child: WorkloadTopMuscles(workload: workload, limit: list),
        );
      case WorkloadAvailability.ready:
        if (topWorkloadMuscles(workload, 1).isEmpty) {
          return message(l.bodyEmpty);
        }
        return Semantics(
          container: true,
          excludeSemantics: true,
          label: WorkloadTopMuscles.spoken(context, workload, list),
          child: WorkloadTopMuscles(
            workload: workload,
            limit: list,
            bars: true,
            accent: true,
          ),
        );
    }
  }
}

/// The hero's way to the whole workload: a text button in the info column,
/// speaking the full sheet title as the other entries do.
class _HeroWorkloadEntry extends StatelessWidget {
  const _HeroWorkloadEntry({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context), t = context.tokens;
    return TextButton(
      key: const Key('body-workload-entry'),
      onPressed: onPressed,
      style: TextButton.styleFrom(
        minimumSize: const Size.square(AppSpacing.touch),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.standard,
        alignment: AlignmentDirectional.centerStart,
        foregroundColor: t.dim,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.control),
        ),
      ).copyWith(overlayColor: pressOverlay(t)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Semantics(
              label: l.bodyWorkload,
              child: ExcludeSemantics(
                child: FitLabel(l.bodyWorkloadEntry, style: _lineStyle(t.dim)),
              ),
            ),
          ),
          const SizedBox(width: 4),
          AlkionIcon(AlkionGlyph.chevronRight, size: 16, color: t.dim),
        ],
      ),
    );
  }
}

// ── DaySlide ──────────────────────────────────────────────────────────────────

/// "Up next" for the rotation's next day, else "Switch to" and the day's
/// weekday, or its name without a valid one.
String _dayState(BuildContext context, DayTemplate day, {required bool next}) {
  final l = AppLocalizations.of(context);
  if (next) return l.splitNextInRotation;
  final weekday = day.scheduledWeekday;
  return l.splitSwitchTo(
    weekday != null && weekday >= 0 && weekday <= 6
        ? weekdayShort(weekday, Localizations.localeOf(context).toLanguageTag())
        : day.name,
  );
}

/// One page of the split-picker pager showing a single day template.
///
/// [index] is the slide's position among all slides (0-based).
/// [nextIndex] is the rotation target, which keys the state line, never the
/// literal first page.
class DaySlide extends StatelessWidget {
  const DaySlide({
    super.key,
    required this.day,
    required this.exerciseCount,
    required this.index,
    required this.nextIndex,
    this.workload,
    this.bodyVisible = true,
    this.bodyVisibility,
  });

  /// The day's own planned workload; null reads as loading.
  final WorkoutWorkload? workload;
  final bool bodyVisible;

  /// See [HeroLayout.bodyVisibility].
  final ValueListenable<bool>? bodyVisibility;
  final DayTemplate day;
  final int exerciseCount;

  /// Position of this slide within the full slides list.
  final int index;

  /// Index of the rotation target (passed through from [SplitCard]).
  final int nextIndex;

  @override
  Widget build(BuildContext context) => HeroLayout(
    workload: workload,
    bodyVisible: bodyVisible,
    bodyVisibility: bodyVisibility,
    title: day.name,
    state: _dayState(context, day, next: index == nextIndex),
    line: FitLabel(
      AppLocalizations.of(context).todayExerciseCount(exerciseCount),
      style: _lineStyle(context.tokens.dim),
    ),
  );
}

/// Whether an overview [width] wide stacks the figure under its info.
bool splitOverviewStacked(BuildContext context, double width) =>
    width < 240 || MediaQuery.textScalerOf(context).scale(12) > 18;

/// The info column of Plan's volume block and the day view keeps at least
/// this width beside the figure.
const _minInfoWidth = 140.0;

/// The body figure's width on an overview [width] wide, as Plan's volume
/// block and the day view show it. Beside the info it takes
/// what the info column leaves, from [BodyFigure.compactWidth] up to
/// [BodyFigure.largeWidth]; stacked under the info it is full size, centred.
double splitFigureWidth(BuildContext context, double width) {
  if (splitOverviewStacked(context, width)) {
    return min(BodyFigure.largeWidth, width);
  }
  return (width - _figureGap - _minInfoWidth).clamp(
    BodyFigure.compactWidth,
    BodyFigure.largeWidth,
  );
}

/// One day page: the template, its exercise count and its own planned
/// workload.
typedef SplitDayEntry = ({
  DayTemplate day,
  int exerciseCount,
  WorkoutWorkload workload,
});

const _startGap = 16.0;

/// The pager height on a screen [width] wide: the tallest of the Custom page
/// and every day in [days], so paging never moves Start.
double splitPagerHeight(
  BuildContext context,
  double width,
  List<SplitDayEntry> days,
) {
  final l = AppLocalizations.of(context);
  var tallest = heroHeight(context, width, (
    title: l.todayCustomSession,
    state: null,
    line: TextSpan(text: l.plainTodayEmptyWorkout),
    lineLines: _messageLines,
  ), muscles: false);
  for (final entry in days) {
    // A day's state changes with the rotation; either fits.
    for (final next in [true, false]) {
      tallest = max(
        tallest,
        heroHeight(context, width, (
          title: entry.day.name,
          state: _dayState(context, entry.day, next: next),
          line: TextSpan(text: l.todayExerciseCount(entry.exerciseCount)),
          lineLines: 1,
        )),
      );
    }
  }
  return tallest;
}

/// The Start button's height on a screen [width] wide showing [label].
double _startHeight(BuildContext context, double width, String label) {
  final density = Theme.of(context).visualDensity.baseSizeAdjustment.dy;
  final text = labelHeight(
    context,
    label,
    WorkoutType.body(size: 16, weight: FontWeight.w500),
    lines: 2,
    space: width - 2 * AppSpacing.pad - 32,
  );
  return max(56.0, text + 24) + density;
}

/// The whole hero's height on a screen [width] wide for [days], opened on a
/// day page (or on Custom when [days] is empty). Shared with Today's skeleton.
double splitCardHeight(
  BuildContext context,
  double width,
  List<SplitDayEntry> days,
) {
  final l = AppLocalizations.of(context);
  return splitPagerHeight(context, width, days) +
      _startGap +
      _startHeight(
        context,
        width,
        days.isEmpty ? l.splitStartEmpty : l.splitStartWorkout,
      );
}

/// The height Today reserves while its rotation loads, before any day is
/// known: the Custom page and one reference day with a one-line name, through
/// the same measure as the hero. A loaded day whose name needs more lines
/// than that can only grow the hero when it reveals; the days are not known
/// any earlier.
double splitCardLoadingHeight(BuildContext context, double width) {
  return splitCardHeight(context, width, [
    (
      day: const DayTemplate(id: '', name: 'A', position: 0, slots: []),
      exerciseCount: 5,
      workload: WorkoutWorkload.loading(WorkoutWorkloadMode.planned),
    ),
  ]);
}

// ── CustomSlide ───────────────────────────────────────────────────────────────

/// The final page of the split-picker pager for a free-form custom session:
/// its title and one line, [AppLocalizations.plainTodayEmptyWorkout].
class CustomSlide extends StatelessWidget {
  const CustomSlide({super.key, this.bodyVisible = true, this.bodyVisibility});
  final bool bodyVisible;
  final ValueListenable<bool>? bodyVisibility;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return HeroLayout(
      bodyVisible: bodyVisible,
      bodyVisibility: bodyVisibility,
      workload: calculateWorkoutWorkload(
        mode: WorkoutWorkloadMode.planned,
        exercises: const [],
      ),
      title: l.todayCustomSession,
      muscles: false,
      line: FitLabel(
        l.plainTodayEmptyWorkout,
        maxLines: _messageLines,
        style: _lineStyle(context.tokens.dim),
      ),
    );
  }
}

// ── SplitCard ─────────────────────────────────────────────────────────────────

/// The hero split-picker pager on the Today dashboard.
///
/// Renders a [PageView] of [DaySlide]s plus a final [CustomSlide], flat on the
/// page: no card, border or fill. It takes the screen's full width, so pages
/// swipe from edge to edge and the figure meets the screen's edge; the text
/// and the fixed Start button below the pager keep the page's 16 dp inset.
/// The pager responds to both swipes and outside selection control.
class SplitCard extends StatefulWidget {
  const SplitCard({
    super.key,
    required this.days,
    required this.nextIndex,
    required this.onStart,
    this.selectedIndex,
    this.onSelectedChanged,
    this.visible = true,
    this.visibility,
    this.starting,
  });

  /// While true the Start button is busy: it holds its pressed look, shows
  /// a spinner and takes no taps.
  final ValueListenable<bool>? starting;
  final bool visible;

  /// When given, must also be true for the shown slide's body to show; only
  /// the body follows its changes, so the pager is not rebuilt.
  final ValueListenable<bool>? visibility;

  /// Day slides data. Each page shows its own day's workload, so a swipe
  /// never shows one day's muscles under another's name.
  final List<SplitDayEntry> days;

  /// Index (within [days]) of the rotation target.
  ///
  /// The pager opens on this slide. The state line on the matching slide reads
  /// "Up next"; all others read "Switch to · {weekday}".
  final int nextIndex;

  /// Called when the user taps Start.
  ///
  /// Receives the selected [DayTemplate], or `null` if the Custom slide is
  /// active (meaning the user wants an empty free-form session).
  final void Function(DayTemplate?) onStart;

  /// The page to show, from the parent (index `days.length` is Custom).
  ///
  /// `null` keeps the pager self-driven from `nextIndex`.
  final int? selectedIndex;

  /// Called when the user swipes to a page.
  final ValueChanged<int>? onSelectedChanged;

  @override
  State<SplitCard> createState() => _SplitCardState();
}

class _SplitCardState extends State<SplitCard> {
  late PageController _pageController;
  late int _currentPage;

  /// The page a programmatic [_goTo] is currently driving the pager toward,
  /// or null when the pager isn't being driven (idle, or mid-swipe).
  ///
  /// While set: `onPageChanged` swallows reports for every intermediate page
  /// the animation crosses (only the target page gets reported), and
  /// `_onStart` treats this as the "current" page so a tap that lands mid
  /// animation launches the destination day, not whatever page the pager
  /// happened to be passing through.
  int? _driveTarget;

  @override
  void initState() {
    super.initState();
    _currentPage = (widget.selectedIndex ?? widget.nextIndex).clamp(
      0,
      widget.days.length,
    );
    _pageController = PageController(initialPage: _currentPage);
  }

  @override
  void didUpdateWidget(SplitCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final sel = widget.selectedIndex;
    // `sel != _currentPage` breaks the parent round-trip: a swipe already
    // reports the new page via onSelectedChanged, the parent's setState
    // feeds it straight back as `selectedIndex`, and by the time this widget
    // rebuilds `_currentPage` already matches `sel` — re-driving here would
    // needlessly re-animate the pager back to the page it just settled on.
    if (sel != null && sel != oldWidget.selectedIndex && sel != _currentPage) {
      _goTo(sel);
    }
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  int get _totalSlides => widget.days.length + 1; // days + Custom

  bool get _isCustom => _currentPage >= widget.days.length;

  void _goTo(int page) {
    final target = page.clamp(0, _totalSlides - 1);
    final duration = Motion.of(context, Motion.slow);
    _driveTarget = target;
    if (duration == Duration.zero) {
      // A synchronous jumpToPage here would fire onPageChanged during THIS
      // build (didUpdateWidget runs mid-build), which calls the parent's
      // setState mid-build too. Defer to a post-frame callback instead.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_pageController.hasClients) return;
        _pageController.jumpToPage(target);
        if (_driveTarget == target) _driveTarget = null;
      });
      return;
    }
    _pageController
        .animateToPage(target, duration: duration, curve: Motion.curve)
        .then((_) {
          if (_driveTarget == target) _driveTarget = null;
        });
  }

  void _onStart() {
    final page = _driveTarget ?? _currentPage;
    if (page >= widget.days.length) {
      widget.onStart(null);
    } else {
      widget.onStart(widget.days[page].day);
    }
  }

  /// The Start button; [busy] holds the pressed highlight over its plate,
  /// adds a spinner at its end and ignores taps.
  Widget _startButton(
    String label,
    Color background,
    Color ink, {
    required bool busy,
  }) {
    final tokens = context.tokens;
    return GlitchTap(
      enabled: !busy,
      child: IgnorePointer(
        ignoring: busy,
        child: FilledButton(
          key: const Key('today-start'),
          onPressed: _onStart,
          style: FilledButton.styleFrom(
            minimumSize: const Size(double.infinity, 56),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            backgroundColor: busy
                ? Color.alphaBlend(pressHighlight(tokens), background)
                : background,
            foregroundColor: ink,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadius.control),
            ),
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    child: GlitchLabel(
                      label,
                      fit: true,
                      maxLines: 2,
                      style: WorkoutType.body(
                        size: 16,
                        weight: FontWeight.w500,
                        color: ink,
                      ),
                    ),
                  ),
                ],
              ),
              if (busy)
                PositionedDirectional(
                  end: 0,
                  child: RowSpinner(
                    key: const Key('today-start-busy'),
                    color: ink,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final tokens = context.tokens;

    // Start button colours
    final btnBg = tokens.action;
    final btnInk = tokens.onAction;
    final btnLabel = _isCustom ? l.splitStartEmpty : l.splitStartWorkout;

    return LayoutBuilder(
      builder: (context, box) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // ── Pager ──────────────────────────────────────────────────────────
          SizedBox(
            height: splitPagerHeight(context, box.maxWidth, widget.days),
            child: ClipRect(
              child: PageView.builder(
                controller: _pageController,
                itemCount: _totalSlides,
                onPageChanged: (page) {
                  setState(() => _currentPage = page);
                  // While a programmatic _goTo is driving the pager, PageView
                  // reports every intermediate page the animation crosses —
                  // swallow those so the strip/parent only ever hear about
                  // the final target.
                  if (_driveTarget != null && page != _driveTarget) {
                    return;
                  }
                  widget.onSelectedChanged?.call(page);
                },
                itemBuilder: (context, i) {
                  final bodyVisible =
                      widget.visible &&
                      i == _currentPage &&
                      (_driveTarget == null || i == _driveTarget);
                  if (i < widget.days.length) {
                    final entry = widget.days[i];
                    return DaySlide(
                      workload: entry.workload,
                      bodyVisibility: widget.visibility,
                      bodyVisible: bodyVisible,
                      day: entry.day,
                      exerciseCount: entry.exerciseCount,
                      index: i,
                      nextIndex: widget.nextIndex,
                    );
                  }
                  return CustomSlide(
                    bodyVisibility: widget.visibility,
                    bodyVisible: bodyVisible,
                  );
                },
              ),
            ),
          ),
          const SizedBox(height: _startGap),
          // ── Start button ───────────────────────────────────────────────────
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.pad),
            child: widget.starting == null
                ? _startButton(btnLabel, btnBg, btnInk, busy: false)
                : ValueListenableBuilder<bool>(
                    valueListenable: widget.starting!,
                    builder: (context, busy, _) =>
                        _startButton(btnLabel, btnBg, btnInk, busy: busy),
                  ),
          ),
        ],
      ),
    );
  }
}
