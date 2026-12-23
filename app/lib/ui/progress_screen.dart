import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/body_workload.dart' show WorkloadAvailability;
import '../data/progress_sets.dart';
import '../data/progress_weeks.dart';
import '../data/progress_year.dart';
import '../data/stats_repository.dart';
import '../l10n/app_localizations.dart';
import '../store/local_store.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/tokens.dart';
import '../theme/typography.dart';
import '../util/dates.dart';
import '../util/timing_log.dart';
import '../widgets/fit_label.dart';
import '../widgets/settle.dart';
import 'bodyweight_view.dart';
import 'progress_exercise.dart';
import 'progress_heatmap.dart' show ProgressBodySurfaceBuilder;
import 'progress_muscles.dart';
import 'progress_overview.dart';
import 'progress_period.dart';
import 'progress_segments.dart';
import 'progress_year.dart';

/// The sentinel value used to represent the Bodyweight target.
const String bwId = '__bodyweight__';

/// Progress's sections, in switcher order. Overview is the default.
enum ProgressSection { overview, muscles, exercise, bodyweight }

/// Progress tab: a title, a line naming the scope on screen (the period and
/// its dates for Overview and Muscles, all time for Exercise and Bodyweight)
/// and one switcher over the four sections (A4).
///
/// Opens on Overview. An [initialTarget] (a row on Today) opens on its
/// section instead: [bwId] opens Bodyweight, anything else is an exercise id
/// the Exercise section opens on. Each new [targetRequest] applies the
/// current [initialTarget] again, so a repeated tap on the same Today row
/// still lands on it. The target never pins the screen: the switcher reaches
/// every section afterwards.
///
/// Whether the Progress tab is the shell's current tab is read from
/// [visibility] when given, else from [visible]. The shell passes a
/// listenable, so showing and hiding the tab does not rebuild the screen,
/// and opens a target with [ProgressScreenState.openTarget], which acts as a
/// new [initialTarget] and [targetRequest] do. Nothing is built and nothing
/// is read until the tab is first shown (the shell's IndexedStack builds
/// every tab at launch). A section is then built the first time it is shown
/// and kept, with its own period, role, region, metric and scroll choices,
/// while another section is shown. The Muscles body is mounted only while
/// the tab is shown AND Muscles is shown.
///
/// Overview and Muscles share one period (4, 12, 26 or 52 weeks, default 12,
/// kept while the screen lives, never stored) and one snapshot stream over
/// one window, with the Overview's PR weeks over the same window. The window
/// is [progressReadWeeks] weeks until 52 is chosen; that replaces the shared
/// reads with one [progressMaxWeeks]-week read under the same streams, so
/// both sections keep what they show until it arrives. A shorter period
/// later needs no new read. The streams are created when Overview or Muscles
/// is first shown and created again (rebuilding both sections over them)
/// when:
/// - Overview or Muscles is shown, or a period is chosen, after the last
///   snapshot was unavailable or the stream ended, so a store that recovers
///   is read again. The window is then the chosen period's, at least
///   [progressReadWeeks]: after a failed wider read, a shorter period gets
///   back the data shown before it;
/// - the tab becomes visible in a later week than the window's newest week.
///
/// At the same moments a failed PR-weeks read alone is read again.
///
/// A section shown again is the widget built for it before, so switching
/// sections or returning to the tab rebuilds only the switcher, and the
/// header when its scope line changes. A section is built anew when what it
/// shows changes, and once when the calendar day has changed since it was
/// built (its dates and windows read the day).
class ProgressScreen extends StatefulWidget {
  const ProgressScreen({
    super.key,
    this.initialTarget,
    this.targetRequest = 0,
    this.visible = true,
    this.visibility,
    this.now,
    this.clock,
    this.bodySurface,
    this.watchSnapshots,
    this.watchPrWeeks,
    this.watchYear,
  }) : assert(now == null || clock == null, 'Pass now or clock, not both');

  final String? initialTarget;
  final int targetRequest;
  final bool visible;

  /// Whether the Progress tab is the shell's current tab; when given it is
  /// read instead of [visible].
  final ValueListenable<bool>? visibility;

  /// A fixed day the Overview, Muscles and Bodyweight windows end on (tests).
  /// Null reads [clock], or [DateTime.now], each time a window is made.
  final DateTime? now;

  /// The current time, read each time a window is made; defaults to
  /// [DateTime.now] (tests move it across a week).
  final DateTime Function()? clock;

  /// Replaces the Muscles native body (tests).
  @visibleForTesting
  final ProgressBodySurfaceBuilder? bodySurface;

  /// Replaces the local [ProgressSetsRepository.watch] behind Overview and
  /// Muscles (tests). Called once per shared stream; the result must be
  /// re-listenable.
  @visibleForTesting
  final Stream<ProgressSetsSnapshot> Function(ProgressWindow window)?
  watchSnapshots;

  /// Replaces the local [StatsRepository.watchPrWeeks] behind the Overview
  /// (tests). Called once per window; the result must be re-listenable.
  @visibleForTesting
  final Stream<ProgressPrWeeks> Function(ProgressWindow window)? watchPrWeeks;

  /// Replaces [StatsRepository.watchYear] (tests): called once per window
  /// the year of training is read for.
  @visibleForTesting
  final Stream<ProgressYear> Function(ProgressWindow window)? watchYear;

  @override
  State<ProgressScreen> createState() => ProgressScreenState();
}

ProgressSection? _sectionFor(String? target) => switch (target) {
  null => null,
  bwId => ProgressSection.bodyweight,
  _ => ProgressSection.exercise,
};

bool _readsSnapshots(ProgressSection section) =>
    section == ProgressSection.overview || section == ProgressSection.muscles;

class ProgressScreenState extends State<ProgressScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late ProgressSection _section;
  final _built = <ProgressSection>{};

  /// Each built section's widget and the inputs it was built from.
  final _sections = <ProgressSection, (Object?, Widget)>{};

  /// The calendar day the sections were last built for.
  String? _sectionsDay;

  /// The header last built and the inputs it was built from, so a section
  /// change that keeps the title and scope does not rebuild it.
  (Object?, Widget)? _header;

  /// Whether the Muscles body may show: the tab is visible and Muscles is
  /// the selected section.
  final _musclesVisible = ValueNotifier<bool>(false);

  /// The exercise the Exercise section opens on, and a generation that
  /// rebuilds it fresh for each new exercise target.
  String? _exerciseTarget;
  int _exerciseGeneration = 0;

  /// The section control's marker and the content's settle for a section
  /// change, one clock for both. Its ticker runs only while a change moves.
  late final SettleClock _settle;

  // Shared by Overview and Muscles; null until one of them is first shown.
  // [_connect] replaces them together and bumps [_snapshotGeneration], which
  // keys both sections so they subscribe to the new streams. [_widen] keeps
  // the streams and replaces what they read.
  ProgressWindow? _window;
  SharedLatest<ProgressSetsSnapshot>? _snapshots;
  SharedLatest<ProgressPrWeeks>? _prWeeks;
  ProgressOverviewSource? _overview;

  // The Overview's year of training: its own window, whatever the period, so
  // a wider or repeated read of the others leaves it as it is.
  SharedLatest<ProgressYear>? _yearRead;
  ProgressYearSource? _year;
  int _snapshotGeneration = 0;

  /// The chosen period, which the period rows show.
  int _weeks = progressDefaultWeeks;

  /// The period the sections and the scope line show: [_weeks] once the
  /// read holding it has arrived, the previous period until then.
  int _shownWeeks = progressDefaultWeeks;

  /// Weeks every new read covers: [progressReadWeeks] until a longer period
  /// is chosen.
  int _readWeeks = progressReadWeeks;

  /// Waits for the wider read while [_shownWeeks] lags [_weeks].
  StreamSubscription<ProgressSetsSnapshot>? _widening;

  DateTime _clock() => widget.now ?? widget.clock?.call() ?? DateTime.now();

  bool get _visible => widget.visibility?.value ?? widget.visible;

  @override
  void initState() {
    super.initState();
    _section = ProgressSection.overview;
    widget.visibility?.addListener(_visibilityChanged);
    WidgetsBinding.instance.addObserver(this);
    _applyTarget(widget.initialTarget);
    _settle = SettleClock(vsync: this, slot: _section.index);
    if (_visible) _show();
    _syncMusclesVisible();
  }

  void _syncMusclesVisible() =>
      _musclesVisible.value = _visible && _section == ProgressSection.muscles;

  /// The shell showed or hid the tab. Showing it runs what a return runs;
  /// the screen rebuilds only when that changed something it shows.
  void _visibilityChanged() {
    if (_visible) {
      final before = _shownState;
      _show(returning: true);
      if (before != _shownState || _sectionsDay != isoDate(_clock())) {
        setState(() {});
      }
    } else {
      // Hidden: nothing left moving.
      _settle.snap();
    }
    _syncMusclesVisible();
  }

  /// The app coming back to the front is a return too: it may be another day,
  /// and what the sections call today would be wrong.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _visible) _visibilityChanged();
  }

  /// What [_show] may change; the objects compare by identity.
  (Object?, Object?, int, int, Object?) get _shownState =>
      (_snapshots, _prWeeks, _snapshotGeneration, _built.length, _overview);

  /// Opens [target] as a new [ProgressScreen.initialTarget] and
  /// [ProgressScreen.targetRequest] do: [bwId] opens Bodyweight, anything
  /// else the Exercise section on that exercise. While the tab is hidden the
  /// section is built when the tab is next shown.
  void openTarget(String target) {
    final from = _section;
    setState(() {
      _applyTarget(target);
      if (_visible) _show();
    });
    _syncMusclesVisible();
    if (_section != from) _moveSettle();
  }

  void _applyTarget(String? target) {
    _section = _sectionFor(target) ?? _section;
    if (target != null && target != bwId) {
      _exerciseTarget = target;
      _exerciseGeneration++;
    }
  }

  /// Builds the current section and connects or reconnects the shared
  /// snapshots it needs. [returning] is a hidden-to-visible change, the only
  /// time the window may move to a new week.
  void _show({bool returning = false}) {
    _built.add(_section);
    final shared = _snapshots;
    if (shared == null) {
      if (_readsSnapshots(_section)) _connect();
      return;
    }
    final moved =
        returning &&
        ProgressWindow.ending(_clock()).lastWeek != _window!.lastWeek;
    final reads = _readsSnapshots(_section);
    if (reads && _failed(shared)) {
      _retry();
    } else if (moved) {
      _connect();
    } else if (reads && _prsFailed) {
      _retryPrs();
    }
    if (_section == ProgressSection.overview && _yearFailed) _retryYear();
  }

  /// The shared read ended, errored or reported the store unavailable: only
  /// a new read shows anything else.
  static bool _failed(SharedLatest<Object> shared) {
    final latest = shared.latest;
    return shared.ended ||
        shared.errored ||
        (latest is ProgressSetsSnapshot &&
            latest.availability == WorkloadAvailability.unavailable);
  }

  bool get _prsFailed {
    final prWeeks = _prWeeks;
    return prWeeks != null && _failed(prWeeks);
  }

  bool get _yearFailed {
    final year = _yearRead;
    return year != null && _failed(year);
  }

  void _retryYear() {
    _connectYear();
    _overview = _overviewSource();
  }

  /// Reads again after a failed read: the chosen period's window, and the
  /// default [progressReadWeeks] window for a period it holds, so a failed
  /// wider read gives back the data shown before it.
  void _retry() {
    _readWeeks = math.max(progressReadWeeks, _weeks);
    _connect();
  }

  /// The Overview's source over the current reads.
  ProgressOverviewSource _overviewSource() => ProgressOverviewSource(
    window: _window!,
    snapshots: _snapshots!.stream,
    prWeeks: _prWeeks!.stream,
    year: _year,
  );

  /// Reads the year of training ending in the current week, unless it is
  /// already read or loading.
  void _connectYear() {
    final window = ProgressWindow.ending(_clock(), weeks: progressYearWeeks);
    final held = _yearRead;
    if (held != null && _year!.window == window && !_failed(held)) return;
    final read = SharedLatest(
      widget.watchYear?.call(window) ??
          StatsRepository.local(
            context.read<LocalDatabase>(),
          ).watchYear(window),
    );
    _yearRead = read;
    _year = ProgressYearSource(window: window, year: read.stream);
  }

  /// A new PR-weeks read over the current window, after the last one failed;
  /// the snapshots stay as they are.
  void _retryPrs() {
    final window = _window!;
    final prWeeks = SharedLatest(_readPrWeeks(window));
    _prWeeks = prWeeks;
    _overview = _overviewSource();
  }

  Stream<ProgressSetsSnapshot> _readSnapshots(ProgressWindow window) =>
      widget.watchSnapshots?.call(window) ??
      ProgressSetsRepository.local(context.read<LocalDatabase>()).watch(window);

  Stream<ProgressPrWeeks> _readPrWeeks(ProgressWindow window) =>
      widget.watchPrWeeks?.call(window) ??
      StatsRepository.local(context.read<LocalDatabase>()).watchPrWeeks(window);

  /// A new window, new upstream watches and a new Overview source over them.
  void _connect() {
    final window = ProgressWindow.ending(_clock(), weeks: _readWeeks);
    final shared = SharedLatest(_readSnapshots(window));
    final prWeeks = SharedLatest(_readPrWeeks(window));
    _window = window;
    _snapshots = shared;
    _prWeeks = prWeeks;
    _connectYear();
    _overview = _overviewSource();
    _snapshotGeneration++;
    _stopWidening();
    _shownWeeks = _weeks;
  }

  /// One [_readWeeks]-week read under the same streams, ending in the same
  /// week, so the sections keep what they show until it arrives.
  void _widen() {
    final shared = _snapshots;
    if (shared == null) return;
    if (_failed(shared)) {
      _connect();
      return;
    }
    final window = _window!.widened(_readWeeks);
    _window = window;
    shared.replace(_readSnapshots(window));
    _prWeeks!.replace(_readPrWeeks(window));
    _overview = _overviewSource();
  }

  /// Weeks the snapshot on screen holds; none yet counts as the window's.
  int get _arrivedWeeks =>
      _snapshots?.latest?.window.weekCount ?? _window?.weekCount ?? _readWeeks;

  /// Shows [_weeks] once a read holding it has arrived; until then keeps the
  /// shown period and waits for it.
  void _settleShown() {
    if (_weeks <= _arrivedWeeks) {
      _shownWeeks = _weeks;
      _stopWidening();
      return;
    }
    _widening ??= _snapshots?.stream.listen(
      (_) => _arrived(),
      onError: (Object _) => _arrived(failed: true),
      onDone: () => _arrived(failed: true),
    );
  }

  void _arrived({bool failed = false}) {
    if (!mounted) return;
    setState(() {
      if (failed) {
        // The sections show the failed read's state at the chosen period.
        _shownWeeks = _weeks;
        _stopWidening();
      } else {
        _settleShown();
      }
    });
  }

  void _stopWidening() {
    final widening = _widening;
    _widening = null;
    widening?.cancel();
  }

  /// A period choice. After a failed read the choice is also the retry, even
  /// of the period already chosen: the snapshots (see [_retry]), the PR weeks
  /// or the year are read again.
  void _choosePeriod(int weeks) {
    final shared = _snapshots;
    final failed = shared != null && _failed(shared);
    // The chosen period tapped again only retries a failed read.
    if (weeks == _weeks && !failed && !_prsFailed && !_yearFailed) return;
    setState(() {
      _weeks = weeks;
      if (failed) {
        _retry();
        return;
      }
      if (_prsFailed) _retryPrs();
      if (_yearFailed) _retryYear();
      if (weeks > _readWeeks) {
        _readWeeks = weeks;
        _widen();
      }
      _settleShown();
    });
  }

  @override
  void didUpdateWidget(ProgressScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final targeted =
        widget.initialTarget != null &&
        (widget.targetRequest != oldWidget.targetRequest ||
            widget.initialTarget != oldWidget.initialTarget);
    if (!identical(widget.visibility, oldWidget.visibility)) {
      oldWidget.visibility?.removeListener(_visibilityChanged);
      widget.visibility?.addListener(_visibilityChanged);
    }
    final wasVisible = oldWidget.visibility?.value ?? oldWidget.visible;
    final returning = _visible && !wasVisible;
    final from = _section;
    if (wasVisible && !_visible) _settle.snap();
    if (targeted) _applyTarget(widget.initialTarget);
    if (_visible && (targeted || returning)) {
      _show(returning: returning);
    }
    _syncMusclesVisible();
    if (_section != from) _moveSettle();
  }

  @override
  void dispose() {
    widget.visibility?.removeListener(_visibilityChanged);
    WidgetsBinding.instance.removeObserver(this);
    _stopWidening();
    _settle.dispose();
    _musclesVisible.dispose();
    super.dispose();
  }

  /// Moves the marker and the content to the section now shown: over
  /// [Motion.fast] while the tab is shown, at once while it is hidden (a
  /// section opened for a target moves with the tab change).
  void _moveSettle() => _settle.moveTo(
    _section.index,
    duration: _visible ? Motion.of(context, Motion.fast) : Duration.zero,
  );

  void _select(ProgressSection section) {
    final from = _section;
    setState(() {
      _section = section;
      _show();
    });
    _syncMusclesVisible();
    if (section != from) {
      if (timingLogEnabled) markTimingNavigation('section-${section.name}');
      _moveSettle();
    }
  }

  String _label(AppLocalizations l, ProgressSection section) =>
      switch (section) {
        ProgressSection.overview => l.progressSectionOverview,
        ProgressSection.muscles => l.progressSectionMuscles,
        ProgressSection.exercise => l.progressSectionExercise,
        ProgressSection.bodyweight => l.progressSectionBodyweight,
      };

  /// The widget built for [section] from [inputs] before, or a new one from
  /// [build] when the inputs differ.
  Widget _held(
    ProgressSection section,
    Object? inputs,
    Widget Function() build,
  ) {
    final held = _sections[section];
    if (held != null && held.$1 == inputs) return held.$2;
    final built = build();
    _sections[section] = (inputs, built);
    return built;
  }

  Widget _child(ProgressSection section, String day) {
    if (!_built.contains(section)) return const SizedBox.shrink();
    final now = widget.now ?? widget.clock?.call();
    return switch (section) {
      ProgressSection.overview => _held(
        section,
        (day, _snapshotGeneration, _overview, _weeks, _shownWeeks),
        () => _SectionScroll(
          child: ProgressOverviewSection(
            key: ValueKey('progress-overview-$_snapshotGeneration'),
            source: _overview,
            weeks: _weeks,
            shownWeeks: _shownWeeks,
            onWeeksChanged: _choosePeriod,
            today: _clock(),
          ),
        ),
      ),
      ProgressSection.muscles => _held(
        section,
        (
          day,
          _snapshotGeneration,
          _window,
          _snapshots,
          _weeks,
          _shownWeeks,
          widget.bodySurface,
        ),
        () => _SectionScroll(
          horizontal: 0,
          child: ProgressMusclesSection(
            key: ValueKey('progress-muscles-$_snapshotGeneration'),
            window: _window,
            snapshots: _snapshots?.stream,
            weeks: _weeks,
            shownWeeks: _shownWeeks,
            onWeeksChanged: _choosePeriod,
            today: _clock(),
            visible: true,
            visibility: _musclesVisible,
            bodySurface: widget.bodySurface,
          ),
        ),
      ),
      ProgressSection.exercise => _held(
        section,
        (day, _exerciseGeneration, _exerciseTarget, now),
        () => ProgressExerciseSection(
          key: ValueKey('progress-exercise-$_exerciseGeneration'),
          initialExerciseId: _exerciseTarget,
          now: now,
        ),
      ),
      ProgressSection.bodyweight => _held(section, (
        day,
        now,
      ), () => BodyweightView(now: now)),
    };
  }

  /// The scope line: the period shown and its dates, or all time.
  String _scope(AppLocalizations l) {
    final window = _window;
    if (!_readsSnapshots(_section)) return l.progressScopeAllTime;
    if (window == null) return l.progressPeriodWeeks(_shownWeeks);
    return progressPeriodScope(l, window, _shownWeeks);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.tokens;
    final top = MediaQuery.paddingOf(context).top;
    final day = _sectionsDay = isoDate(_clock());
    final headerInputs = (l.progressTitle, _scope(l), t, top);
    final heldHeader = _header;
    final header = heldHeader != null && heldHeader.$1 == headerInputs
        ? heldHeader.$2
        : Padding(
            padding: EdgeInsets.fromLTRB(16, top + 12, 16, 0),
            child: _ProgressHeader(
              title: headerInputs.$1,
              scope: headerInputs.$2,
              tokens: t,
            ),
          );
    _header = (headerInputs, header);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: ProgressSegments(
            key: const Key('progress-sections'),
            label: l.progressSectionsLabel,
            position: _settle,
            options: [
              for (final section in ProgressSection.values)
                (
                  key: ValueKey('progress-section-${section.name}'),
                  label: _label(l, section),
                  selected: section == _section,
                  onTap: () => _select(section),
                ),
            ],
          ),
        ),
        Expanded(
          // The switcher above already holds the status-bar inset; the
          // Exercise and Bodyweight lists pad by it themselves.
          child: MediaQuery.removePadding(
            context: context,
            removeTop: true,
            child: SettleTransform(
              clock: _settle,
              child: IndexedStack(
                index: _section.index,
                children: [
                  for (final section in ProgressSection.values)
                    KeyedSubtree(
                      key: ValueKey('progress-section-body-${section.name}'),
                      child: _child(section, day),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Overview and Muscles do not scroll by themselves. Muscles insets its own
/// content ([horizontal] 0), so its rows reach the screen edges.
class _SectionScroll extends StatelessWidget {
  const _SectionScroll({required this.child, this.horizontal = 16});

  final Widget child;
  final double horizontal;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: EdgeInsets.fromLTRB(
      horizontal,
      8,
      horizontal,
      bottomNavInset(context),
    ),
    child: child,
  );
}

/// The page title and the scope line under it. Both stay above the scrolling
/// content, so their text scale is capped (the title is already large): at
/// large text the header leaves most of a small screen to the content.
class _ProgressHeader extends StatelessWidget {
  const _ProgressHeader({
    required this.title,
    required this.scope,
    required this.tokens,
  });

  final String title, scope;
  final WorkoutTokens tokens;

  /// The largest text scale the 28 sp title follows.
  static const double titleMaxScale = 1.3;

  /// The largest text scale the 14 sp scope line follows.
  static const double scopeMaxScale = 1.6;

  @override
  Widget build(BuildContext context) {
    return Column(
      key: const Key('progress-header'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        MediaQuery.withClampedTextScaling(
          maxScaleFactor: titleMaxScale,
          child: Semantics(
            header: true,
            child: FitLabel(
              title,
              key: const Key('progress-title'),
              style: WorkoutType.display(size: 28, color: tokens.text),
            ),
          ),
        ),
        const SizedBox(height: 6),
        MediaQuery.withClampedTextScaling(
          maxScaleFactor: scopeMaxScale,
          child: FitLabel(
            scope,
            key: const Key('progress-scope'),
            maxLines: 2,
            style: WorkoutType.body(size: 14, color: tokens.dim),
          ),
        ),
      ],
    );
  }
}

/// One upstream subscription shared by every listener of [stream], with the
/// latest value replayed to a new one.
///
/// The upstream starts with the first listener and is cancelled when the last
/// one leaves. When the upstream ends, every listener is closed; a later
/// listener starts it again, so the source must be re-listenable (as
/// [ProgressSetsRepository.watch] is). [ended] and [errored] tell the owner
/// that the stream needs replacing rather than another listen: a closed
/// listener (a StreamBuilder) does not listen again by itself.
@visibleForTesting
final class SharedLatest<T extends Object> {
  SharedLatest(this._source);

  Stream<T> _source;
  final _listeners = <MultiStreamController<T>>{};
  StreamSubscription<T>? _upstream;
  T? _latest;
  bool _ended = false, _errored = false;

  /// The shared stream; listen to it as often as needed.
  late final Stream<T> stream = Stream.multi(_listen);

  /// The newest value the upstream sent, kept across upstream restarts.
  T? get latest => _latest;

  /// The upstream ended (done) and has not been started again.
  bool get ended => _ended;

  /// The upstream's last event was an error.
  bool get errored => _errored;

  /// Reads [source] instead from now on. A running upstream is cancelled and
  /// [source] started in its place; listeners stay subscribed and [latest]
  /// is kept (and replayed) until [source] sends its first value. Without
  /// listeners, [source] starts with the next one.
  void replace(Stream<T> source) {
    _source = source;
    _ended = false;
    _errored = false;
    final running = _upstream;
    if (running == null) return;
    _upstream = _start();
    unawaited(running.cancel());
  }

  void _listen(MultiStreamController<T> controller) {
    final cached = _latest;
    if (cached != null) controller.add(cached);
    _listeners.add(controller);
    _upstream ??= _start();
    controller.onCancel = () {
      // Already gone when the upstream ended and closed it.
      if (!_listeners.remove(controller) || _listeners.isNotEmpty) return null;
      final sub = _upstream;
      _upstream = null;
      return sub?.cancel();
    };
  }

  StreamSubscription<T> _start() {
    _ended = false;
    return _source.listen(
      (value) {
        _latest = value;
        _errored = false;
        for (final listener in [..._listeners]) {
          listener.add(value);
        }
      },
      onError: (Object error, StackTrace stack) {
        _errored = true;
        for (final listener in [..._listeners]) {
          listener.addError(error, stack);
        }
      },
      onDone: () {
        _upstream = null;
        _ended = true;
        final closing = [..._listeners];
        _listeners.clear();
        for (final listener in closing) {
          listener.close();
        }
      },
    );
  }
}
