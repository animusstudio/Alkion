import 'dart:async';
import 'dart:math' show max;

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show ValueListenable, listEquals;
import 'package:provider/provider.dart';

import '../data/bodyweight_repository.dart';
import '../data/body_workload.dart';
import '../data/body_workload_adapters.dart';
import '../data/body_workload_projection.dart';
import '../data/catalog_execution_repository.dart';
import '../catalog/catalog.dart';
import '../catalog_ui/catalog_scope.dart';
import '../data/day_template_repository.dart';
import '../data/exercise_repository.dart';
import '../data/models.dart';
import '../data/muscle_target_repository.dart';
import '../data/session_repository.dart';
import '../data/stats_repository.dart';
import '../l10n/app_localizations.dart';
import '../session/active_session_controller.dart';
import '../session/live_weekly_volume.dart';
import '../session/session_manager.dart';
import '../settings/settings_service.dart';
import '../store/local_store.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/tokens.dart';
import '../theme/typography.dart';
import '../units/unit_service.dart';
import '../util/clock_format.dart';
import '../util/dates.dart';
import '../widgets/fit_label.dart';
import '../widgets/plan_form.dart';
import '../widgets/prescription_controls.dart';
import '../widgets/section_label.dart';
import '../widgets/split_card.dart';
import 'body_figure.dart';
import '../widgets/stat_band.dart';
import '../widgets/volume_bars.dart';
import '../widgets/week_strip.dart';
import '../widgets/glyph_loading.dart';
import 'today_labels.dart';
import 'today_stat_tiles.dart';

/// Resolves the title shown for the active workout: the live day name when
/// the draft is bound to a template (so a since-renamed day stays current),
/// else the draft's own name, else the Custom Session label. Shared by the
/// greeting header and the resume hero so they never disagree.
String resumeSessionTitle(
  ActiveSessionController controller,
  List<DayTemplate> dayList,
  AppLocalizations l,
) {
  final draft = controller.draftOrNull;
  if (draft == null) {
    return l.todayCustomSession;
  }
  if (draft.templateId != null) {
    for (final d in dayList) {
      if (d.id == draft.templateId) {
        return d.name;
      }
    }
  }
  return draft.name.isEmpty ? l.todayCustomSession : draft.name;
}

/// The Today dashboard — the landing screen of the app.
///
/// Composes 5 sections:
///   1. Greeting header (avatar, rotation-only date/next-day or active-workout
///      line, 'Ready to train' / 'Workout in progress'), then the sync-paused
///      banner while the session is expired
///   2. SplitCard hero pager (split picker + Start button)
///   3. This week (WeekStrip)
///   4. Stat band (bodyweight / sets this week / PRs this week)
///   5. Weekly volume (VolumeBars vs targets)
///
/// Nothing is a box: the heroes (the split pager with Start, the running
/// workout with Resume) sit on the page too, as wide as the screen so their
/// figure meets its edge; everything else is labels, hairline rows and
/// figures inset 16 dp, hairlines included.
///
/// All repos are instantiated from the global [db]. Stream-fed sections are
/// wrapped in [StreamBuilder] and degrade gracefully when data is absent.
class TodayScreen extends StatefulWidget {
  const TodayScreen({
    super.key,
    required this.onStart,
    required this.onOpenExercise,
    required this.onOpenProfile,
    required this.onResume,
    this.onOpenPlan,
    this.auth,
    this.visible = true,
    this.visibility,
    this.clock,
    this.starting,
  });

  /// True while a start runs, until its workout's screen has opened: the
  /// Start control then shows it is busy and takes no taps.
  final ValueListenable<bool>? starting;

  /// Called when the user taps Start on a SplitCard slide.
  /// Receives the chosen [DayTemplate], or null for a custom session.
  final void Function(DayTemplate?) onStart;

  /// Called when the user taps the bodyweight tile, with `__bodyweight__`.
  final void Function(String exId) onOpenExercise;

  /// Called when the user taps the avatar.
  final VoidCallback onOpenProfile;

  /// Called when the user taps Resume on the active-workout hero.
  final VoidCallback onResume;
  final VoidCallback? onOpenPlan;

  /// Its session-expired flag drives the sync-paused banner, and the
  /// banner's sign-in-again flow logs in through it.
  final Object? auth;

  /// Whether Today is the shell's current tab. A [visibility] listenable,
  /// when given, must also be true; the shell passes one so that showing
  /// and hiding the tab does not rebuild the screen.
  final bool visible;
  final ValueListenable<bool>? visibility;

  /// The current time for the calendar day and the week; [DateTime.now] when null (tests fix it). The resume hero's clock and
  /// rest countdown always read the real time its workout started from.
  final DateTime Function()? clock;

  @override
  State<TodayScreen> createState() => _TodayScreenState();
}

class _TodayScreenState extends State<TodayScreen> {
  // ── Repositories ─────────────────────────────────────────────────────────────
  late final StatsRepository _stats;
  late final BodyweightRepository _bw;
  late final MuscleTargetRepository _targets;
  late final DayTemplateRepository _days;
  late final SessionRepository _sessions;
  late final ExerciseRepository _exercises;
  late final LocalDatabase _workloadDatabase;
  late final StoreToken _workloadToken;

  // ── nextInRotation resolved once; refreshed reactively via stream ─────────────
  DayTemplate? _nextDay;
  bool _rotationLoaded = false;

  /// The day the hero shows, chosen on the strip or by swiping; null follows
  /// the rotation's next day.
  int? _selectedIndex;

  /// The id of the newest session as of the last recompute — tracked so a
  /// finished workout resets [_selectedIndex] even when it doesn't move the
  /// rotation pick (e.g. finishing a repeated day).
  String? _newestSessionId;

  // ── Recent sessions: the rotation's last day and this week's trained days ────
  List<SessionSummaryRow> _recentSessions = [];

  // ── Stream subscriptions ──────────────────────────────────────────────────────
  StreamSubscription<List<SessionSummaryRow>>? _sessionsSub;
  StreamSubscription<List<DayTemplate>>? _daysSub;

  // ── Current days list (for SplitCard + WeekStrip) ────────────────────────────
  List<DayTemplate> _allDays = [];
  List<DayTemplate> _dayList = [];
  List<Exercise>? _workloadCatalog;
  bool _workloadReadFailed = false;
  bool _daysReadFailed = false;
  bool _muscleReadFailed = false;
  Map<String, CatalogMuscleResolution>? _muscleResolutions;
  CatalogBundle? _muscleBundle;
  int _muscleReadEpoch = 0;

  /// The active workout as Today shows it: it changes only while the workout
  /// route covers Today, or with no route on screen ([CoveredValue]).
  CoveredValue<ActiveSessionController?>? _shownActive;

  void _followShownActive() {
    final manager = Provider.of<SessionManager>(context, listen: false);
    if (identical(_activeOwner, manager)) return;
    _activeOwner = manager;
    _shownActive
      ?..removeListener(_shownActiveChanged)
      ..dispose();
    _shownActive = CoveredValue<ActiveSessionController?>(
      manager,
      (m) => m.active,
    )..addListener(_shownActiveChanged);
  }

  SessionManager? _activeOwner;

  void _shownActiveChanged() {
    if (!mounted) return;
    setState(() {});
    // A workout can run on a day outside the rotation, whose muscles are not
    // read yet.
    final day = _runningDay(_shownActive!.value);
    if (day != null && !day.isActive) _loadWorkloadProfiles();
  }

  /// The plan day the workout in [active] was started from, if it still
  /// exists; the day may have left the rotation since.
  DayTemplate? _runningDay(ActiveSessionController? active) {
    final id = active?.draftOrNull?.templateId;
    if (id == null) return null;
    for (final day in _allDays) {
      if (day.id == id) return day;
    }
    return null;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _followShownActive();
    final bundle = CatalogScope.maybeOf(context)?.bundle;
    final database = Provider.of<LocalDatabase>(context);
    if (!identical(database, _workloadDatabase) ||
        database.token.profileId != _workloadToken.profileId ||
        database.token.generation != _workloadToken.generation) {
      _muscleReadEpoch++;
      _muscleResolutions = null;
      _muscleReadFailed = true;
      return;
    }
    if (!identical(bundle, _muscleBundle)) {
      _muscleBundle = bundle;
      _loadWorkloadProfiles();
    }
  }

  Future<void> _loadWorkloadProfiles() async {
    final epoch = ++_muscleReadEpoch;
    final database = context.read<LocalDatabase>();
    final token = database.token;
    _muscleResolutions = null;
    if (!identical(database, _workloadDatabase) ||
        token.profileId != _workloadToken.profileId ||
        token.generation != _workloadToken.generation) {
      _muscleReadFailed = true;
      return;
    }
    final running = _runningDay(_shownActive?.value);
    try {
      final results = await CatalogExecutionRepository.local(database)
          .resolveMuscles(
            [
              for (final day in [
                ..._dayList,
                if (running != null && !running.isActive) running,
              ])
                for (final slot in day.slots)
                  if (slot.catalog != null) slot.catalog!,
            ],
            currentBundle: _muscleBundle,
            currentAssessment: true,
          );
      requireWorkloadToken(database, token);
      if (!mounted ||
          epoch != _muscleReadEpoch ||
          !identical(database, context.read<LocalDatabase>())) {
        return;
      }
      setState(() {
        _muscleResolutions = results;
        _muscleReadFailed = false;
      });
    } catch (_) {
      if (!mounted || epoch != _muscleReadEpoch) return;
      setState(() => _muscleReadFailed = true);
    }
  }

  StreamSubscription<List<Exercise>>? _workloadCatalogSub;

  // ── Cached section streams ────────────────────────────────────────────────────
  // Created ONCE in initState (never in build) so the StreamBuilders subscribe
  // exactly once. Building these in build() re-issued all 8 db.watch queries on
  // every rebuild (unit/session-manager ticks) and is the "Stream already
  // listened" crash class. The week-dependent ones bind to [_weekStart], a
  // single mount-time boundary shared with the week strip for consistency.
  late final DateTime _weekStart;
  late final Stream<List<BodyweightEntry>> _bwStream;
  late final Stream<int> _setsWeekStream;
  late final Stream<({int known, int total})> _dateCoverageStream;
  late final Stream<int> _setsLastWeekStream;
  late final Stream<int> _prsWeekStream;
  late final Stream<TodayLatestPr> _latestPrStream;
  late final Stream<List<Exercise>> _catalogStream;
  late final Stream<WeeklyMuscleVolume> _volumeStream;
  late final Stream<List<MuscleTarget>> _targetsStream;

  /// The calendar day the last build showed (the date line).
  String? _shownDay;

  DateTime _now() => widget.clock?.call() ?? DateTime.now();

  /// Shown again by the shell: rebuilds once if the day changed since the
  /// last build, as the date line reads it.
  void _visibilityChanged() {
    if (widget.visibility?.value != true) return;
    if (_shownDay != isoDate(_now())) setState(() {});
  }

  @override
  void didUpdateWidget(TodayScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.visibility, widget.visibility)) {
      oldWidget.visibility?.removeListener(_visibilityChanged);
      widget.visibility?.addListener(_visibilityChanged);
    }
  }

  @override
  void initState() {
    super.initState();
    widget.visibility?.addListener(_visibilityChanged);
    _workloadDatabase = context.read<LocalDatabase>();
    _workloadToken = _workloadDatabase.token;
    _stats = StatsRepository.local(context.read<LocalDatabase>());
    _bw = BodyweightRepository.local(context.read<LocalDatabase>());
    _targets = MuscleTargetRepository.local(context.read<LocalDatabase>());
    _days = DayTemplateRepository.local(context.read<LocalDatabase>());
    _sessions = SessionRepository.local(context.read<LocalDatabase>());
    _exercises = ExerciseRepository.local(context.read<LocalDatabase>());

    // One mount-time week boundary, shared by the stat/volume streams and the
    // week strip so they never disagree (a week rollover with the app open is
    // corrected on the next launch).
    _weekStart = weekStart(_now());
    _bwStream = _bw.watchSeriesAsc();
    _dateCoverageStream = _stats.watchDateCoverage();
    _setsWeekStream = _stats.watchSetsThisWeek(weekStart: _weekStart);
    _setsLastWeekStream = _stats.watchSetsLastWeek(weekStart: _weekStart);
    _prsWeekStream = _stats.watchPrsThisWeek(weekStart: _weekStart);
    _latestPrStream = _stats.watchLatestPrDate();
    _catalogStream = _exercises.watchCatalog();
    _workloadCatalogSub = _catalogStream.listen(
      (catalog) {
        if (!mounted) return;
        setState(() {
          _workloadCatalog = catalog;
          _workloadReadFailed = false;
        });
      },
      onError: (Object error) {
        if (mounted) setState(() => _workloadReadFailed = true);
      },
    );
    _volumeStream = _stats.watchWeeklyVolumeByMuscle(weekStart: _weekStart);
    _targetsStream = _targets.watchTargets();

    // Subscribe to sessions + day templates; recompute the rotation pick when
    // EITHER changes (finishing a workout updates sessions, not days).
    //
    // Both need onError: a single unmappable row (a NULL exercise_id or
    // day_template_id) otherwise becomes an uncaught async error that kills the
    // subscription for good, leaving Home stuck on its placeholder forever.
    // Keep the last good data and let the next emission recover.
    _sessionsSub = _sessions
        .watchRecentSessions(limit: 100)
        .listen(
          (rows) {
            if (!mounted) {
              return;
            }
            setState(() {
              _recentSessions = rows;
              _recomputeRotation();
            });
          },
          onError: (Object e, StackTrace st) {
            debugPrint('today: recent-sessions stream error: $e');
          },
        );
    _daysSub = _days.watchDays().listen(
      (days) {
        if (!mounted) {
          return;
        }
        setState(() {
          _daysReadFailed = false;
          final active = days.where((day) => day.isActive).toList();
          if (!listEquals(
            _dayList.map((d) => d.id).toList(),
            active.map((d) => d.id).toList(),
          )) {
            _selectedIndex = null;
          }
          _allDays = days;
          _dayList = active;
          _rotationLoaded = true;
          _recomputeRotation();
        });
        _loadWorkloadProfiles();
      },
      onError: (Object e, StackTrace st) {
        // Mark the rotation as loaded so the UI shows its real empty state
        // rather than an indefinite placeholder.
        if (!mounted) {
          return;
        }
        setState(() {
          _rotationLoaded = true;
          _daysReadFailed = true;
        });
        debugPrint('today: days stream error: $e');
      },
    );
  }

  /// Recompute the next-in-rotation pick from the current sessions + days.
  /// Pure (no setState) — callers invoke it inside their own setState.
  void _recomputeRotation() {
    final previous = _nextDay?.id;
    final lastId = _recentSessions.isEmpty
        ? null
        : _recentSessions
              .firstWhere(
                (s) => s.dayTemplateId != null,
                orElse: () => _recentSessions.first,
              )
              .dayTemplateId;
    _nextDay = selectNextDay(_allDays, lastId);
    final newest = _recentSessions.isEmpty ? null : _recentSessions.first.id;
    if (_nextDay?.id != previous || newest != _newestSessionId) {
      _selectedIndex = null;
    }
    _newestSessionId = newest;
  }

  @override
  void dispose() {
    widget.visibility?.removeListener(_visibilityChanged);
    _sessionsSub?.cancel();
    _daysSub?.cancel();
    _workloadCatalogSub?.cancel();
    _muscleReadEpoch++;
    _shownActive
      ?..removeListener(_shownActiveChanged)
      ..dispose();
    super.dispose();
  }

  // ── Build ─────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    // Reactive unit service — rebuild whenever unit changes.
    final units = context.watch<UnitService>();
    // Only what this build shows of the workout manager: what the active
    // workout's title reads from it. The manager also notifies on every set
    // and rest change; the hero and the volume card follow the workout
    // themselves, and which workout is active comes from [_shownActive].
    context.select<SessionManager, (String?, String?)>(
      (m) => (m.active?.draftOrNull?.templateId, m.active?.draftOrNull?.name),
    );
    final active = _shownActive!.value;
    final hasActive = active != null;
    final tokens = context.tokens;
    final localeName = Localizations.localeOf(context).toLanguageTag();
    final now = _now();
    _shownDay = isoDate(now);

    final activeName = hasActive
        ? resumeSessionTitle(active, _allDays, l)
        : null;
    final header = todayHeaderLine(
      l,
      date: fmtDate(isoDate(now), localeName, weekday: true),
      nextName: _nextDay?.name,
      activeName: activeName,
    );

    return ListView(
      padding: EdgeInsets.only(
        top: 8 + MediaQuery.paddingOf(context).top,
        bottom: bottomNavInset(context),
      ),
      children: [
        // ── 1. Greeting header ────────────────────────────────────────────────
        _TodaySection(
          index: 0,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _inset(
                _GreetingHeader(
                  dateLabel: header,
                  inProgress: hasActive,
                  onTapProfile: widget.onOpenProfile,
                ),
              ),
              const SizedBox(height: 24),
            ],
          ),
        ),

        // ── 2. SplitCard hero ─────────────────────────────────────────────────
        _TodaySection(
          index: 1,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (hasActive)
                _ResumeHero(
                  key: ObjectKey(active),
                  controller: active,
                  title: activeName!,
                  planned: _runningWorkload(active),
                  visible: widget.visible,
                  visibility: widget.visibility,
                  routeState: _activeOwner!.routeState,
                  onResume: widget.onResume,
                )
              else
                // The hero-shaped skeleton holds the hero's height, so there
                // is no layout jump when the rotation arrives.
                GlyphReveal.builder(
                  loading: !_rotationLoaded,
                  shape: GlyphRevealShape.sweep,
                  skeleton: const _SplitCardSkeleton(),
                  builder: (_) => _buildSplitCard(),
                ),
              const SizedBox(height: 24),
            ],
          ),
        ),

        // ── 3. This week ──────────────────────────────────────────────────────
        // No training days (or the days stream hasn't loaded yet): no strip.
        if (_rotationLoaded && _dayList.isNotEmpty)
          _TodaySection(
            index: 2,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _inset(SectionLabel(label: l.todayThisWeek)),
                const SizedBox(height: 10),
                _inset(_buildWeekStrip(_weekStart, hasActive)),
                const SizedBox(height: 24),
              ],
            ),
          ),

        // ── 4. Stat band ───────────────────────────────────────────────────────
        _TodaySection(
          index: 3,
          child: _inset(
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildStatBand(units),
                StreamBuilder<({int known, int total})>(
                  stream: _dateCoverageStream,
                  builder: (context, snapshot) {
                    final coverage = snapshot.data;
                    if (coverage == null || coverage.known == coverage.total) {
                      return const SizedBox.shrink();
                    }
                    return Text(
                      l.alkionDateWindowUnavailable(
                        coverage.total - coverage.known,
                      ),
                      style: WorkoutType.body(size: 12, color: tokens.dim),
                    );
                  },
                ),
                const SizedBox(height: 24),
              ],
            ),
          ),
        ),

        // ── 5. Weekly volume ───────────────────────────────────────────────────
        _TodaySection(
          index: 4,
          child: _inset(_buildWeeklyVolume(tokens, active)),
        ),
      ],
    );
  }

  // ── Section builders ──────────────────────────────────────────────────────────

  /// The page's content inset: 16 dp from each screen edge.
  static Widget _inset(Widget child) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    child: child,
  );

  /// Returns the index of [_nextDay] in [_dayList], or 0 if unresolved.
  int _nextIndex() {
    if (_nextDay == null) {
      return 0;
    }
    final idx = _dayList.indexWhere((d) => d.id == _nextDay!.id);
    return idx >= 0 ? idx : 0;
  }

  /// The hero/strip selection, clamped so a deleted day can't leave it
  /// pointing past the end (`_dayList.length` is the Custom slide).
  int _heroIndex() =>
      (_selectedIndex ?? _nextIndex()).clamp(0, _dayList.length);

  /// Each day's planned workload over the inputs it was computed from, so a
  /// rebuild that changes none of them computes nothing.
  final _dayWorkloads = <String, WorkoutWorkload>{};
  Object? _dayWorkloadInputs;

  WorkoutWorkload _dayWorkload(DayTemplate day) {
    final inputs = (
      _allDays,
      _workloadCatalog,
      _muscleResolutions,
      _workloadReadFailed,
      _muscleReadFailed,
      _daysReadFailed,
    );
    if (inputs != _dayWorkloadInputs) {
      _dayWorkloadInputs = inputs;
      _dayWorkloads.clear();
    }
    return _dayWorkloads[day.id] ??= _computeDayWorkload(day);
  }

  WorkoutWorkload _computeDayWorkload(DayTemplate day) {
    const mode = WorkoutWorkloadMode.planned;
    if (_daysReadFailed || _workloadReadFailed || _muscleReadFailed) {
      return WorkoutWorkload.unavailable(mode);
    }
    final catalog = _workloadCatalog;
    if (catalog == null) return WorkoutWorkload.loading(mode);
    final byId = {for (final exercise in catalog) exercise.id: exercise};
    final slots = <ResolvedSlot>[];
    try {
      for (final slot in day.slots) {
        final exercise = byId[slot.exerciseId];
        // No profile the app opens holds a slot without a selection (catalog
        // send follow-ups D3); such a slot has no planned workload.
        if (exercise == null || slot.catalog == null) {
          return WorkoutWorkload.unavailable(mode);
        }
        slots.add(resolveSlot(slot, exercise));
      }
      final selections = [for (final slot in day.slots) slot.catalog];
      if (selections.any((selection) => selection != null) &&
          _muscleResolutions == null) {
        return WorkoutWorkload.loading(mode);
      }
      return plannedWorkoutWorkload(
        slots,
        selections: selections,
        resolutions: _muscleResolutions ?? const {},
      );
    } on FreshSessionLimitException {
      return WorkoutWorkload.unavailable(mode);
    }
  }

  /// The planned workload of the day the running workout was started from,
  /// or null when it has none (a custom workout, a deleted day): its hero
  /// then shows the sets it has done.
  WorkoutWorkload? _runningWorkload(ActiveSessionController active) {
    final day = _runningDay(active);
    if (day != null) return _dayWorkload(day);
    return active.draftOrNull?.templateId != null && !_rotationLoaded
        ? WorkoutWorkload.loading(WorkoutWorkloadMode.planned)
        : null;
  }

  Widget _buildSplitCard() {
    final l = AppLocalizations.of(context);
    final entries = [
      for (final day in _dayList)
        (
          day: day,
          exerciseCount: day.slots.length,
          workload: _dayWorkload(day),
        ),
    ];

    final card = SplitCard(
      visible: widget.visible,
      visibility: widget.visibility,
      days: entries,
      nextIndex: _nextIndex(),
      selectedIndex: _heroIndex(),
      onSelectedChanged: (i) => setState(() => _selectedIndex = i),
      onStart: widget.onStart,
      starting: widget.starting,
    );
    if (_allDays.isEmpty || _dayList.isNotEmpty) return card;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        card,
        const SizedBox(height: 12),
        _inset(
          Text(
            l.trainingNoActiveDays,
            style: WorkoutType.body(color: context.tokens.dim),
          ),
        ),
        if (widget.onOpenPlan != null)
          _inset(
            TrainingAction(
              _allDays.any((d) => d.active == false)
                  ? l.trainingEnableDayInPlan
                  : l.trainingOpenPlan,
              onTap: widget.onOpenPlan,
            ),
          ),
      ],
    );
  }

  Widget _buildWeekStrip(DateTime ws, bool hasActive) {
    // Compute which days were trained this week.
    final wsIso = isoDate(ws);
    final trainedIds = <String>{};
    for (final s in _recentSessions) {
      if (s.dayTemplateId != null && s.date.compareTo(wsIso) >= 0) {
        trainedIds.add(s.dayTemplateId!);
      }
    }

    final chips = _dayList.map((day) {
      return (
        name: day.name,
        weekday: day.scheduledWeekday,
        isNext: _nextDay?.id == day.id,
        done: trainedIds.contains(day.id),
      );
    }).toList();

    return WeekStrip(
      days: chips,
      selectedIndex: _heroIndex(),
      onSelect: hasActive ? null : (i) => setState(() => _selectedIndex = i),
    );
  }

  /// The stat band: bodyweight, sets this week and PRs this week, in the
  /// shared [StatBand].
  Widget _buildStatBand(UnitService units) {
    return StreamBuilder<List<BodyweightEntry>>(
      stream: _bwStream,
      builder: (context, bwSnap) => StreamBuilder<int>(
        stream: _setsWeekStream,
        builder: (context, setsSnap) => StreamBuilder<int>(
          stream: _setsLastWeekStream,
          builder: (context, lastWeekSnap) => StreamBuilder<int>(
            stream: _prsWeekStream,
            builder: (context, prsSnap) => StreamBuilder<TodayLatestPr>(
              stream: _latestPrStream,
              builder: (context, latestSnap) {
                final l = AppLocalizations.of(context);
                final localeName = Localizations.localeOf(
                  context,
                ).toLanguageTag();
                return UnitSwap(
                  unitKey: units.uLabel,
                  child: StatBand(
                    key: const Key('today-stats-band'),
                    cells: [
                      _bodyweightCell(l, units, bwSnap, localeName),
                      todaySetsCell(
                        l,
                        thisWeek: setsSnap,
                        lastWeek: lastWeekSnap,
                      ),
                      todayPrsCell(
                        l,
                        localeName: localeName,
                        prs: prsSnap,
                        latest: latestSnap,
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  /// The bodyweight figure: the latest entry, or the dash with a line that
  /// says why (no value on its day, or no day) and the last known day.
  StatCell _bodyweightCell(
    AppLocalizations l,
    UnitService units,
    AsyncSnapshot<List<BodyweightEntry>> bwSnap,
    String localeName,
  ) {
    final bwEntries = bwSnap.data ?? [];
    final knownEntries = bwEntries
        .where(
          (e) => e.dateAvailable && e.weightKg != null && e.weightKg!.isFinite,
        )
        .toList();
    final uncertainDay = bwEntries.where((e) => !e.dateAvailable).firstOrNull;
    final current = bwEntries.isEmpty || uncertainDay != null
        ? null
        : bwEntries.last.weightKg;
    final hasBw = current != null && current.isFinite;
    final detail = !hasBw && bwEntries.isNotEmpty
        ? [
            uncertainDay != null
                ? l.plainTodayNoDate
                : l.alkionUnavailableOn(
                    todayDateLabel(l, bwEntries.last.date, localeName),
                  ),
            if (knownEntries.isNotEmpty)
              l.alkionOlderKnownOn(
                todayDateLabel(l, knownEntries.last.date, localeName),
              ),
          ].join('\n')
        : null;
    return StatCell(
      key: const Key('today-stat-bodyweight'),
      label: l.todayBodyweight,
      value: hasBw ? units.fmtBw(current) : l.plainTodayNoValue,
      unit: hasBw ? units.uLabel : null,
      detail: detail,
      // The dash speaks why: the detail line says it for an entry; with
      // none, the read's state does.
      semanticsLabel: hasBw || detail != null
          ? (hasBw ? null : '')
          : bwSnap.hasError
          ? l.plainTodayCouldntLoad
          : bwSnap.hasData
          ? l.bodyweightEmpty
          : l.todayStatLoading,
      onTap: () => widget.onOpenExercise('__bodyweight__'),
    );
  }

  /// Weekly volume vs targets. While a workout is in progress ([active]),
  /// its sets show as live segments and the bars follow its changes; with
  /// none running the card keeps its single fill.
  Widget _buildWeeklyVolume(
    WorkoutTokens tokens,
    ActiveSessionController? active,
  ) {
    return StreamBuilder<WeeklyMuscleVolume>(
      stream: _volumeStream,
      builder: (context, volSnap) {
        return StreamBuilder<List<MuscleTarget>>(
          stream: _targetsStream,
          // Always the same follower (an empty merge with no workout), so
          // the bars keep their state when a workout starts or ends.
          builder: (context, targetSnap) => _FollowWhileShown(
            listenable: Listenable.merge([?active]),
            builder: (context) => _weeklyVolumeContent(
              context,
              tokens,
              volSnap,
              targetSnap,
              active,
            ),
          ),
        );
      },
    );
  }

  /// Working sets marked done in [draft] that the weekly stat does not hold
  /// yet, each counted once. Same scope as [DraftVolume.of]: this week's
  /// workout only, warm-ups and already-logged rows left out.
  int _draftDoneSets(SessionDraft? draft) {
    if (draft == null) return 0;
    final date =
        draft.sessionDate ?? (draft.sessionId == null ? isoDate(_now()) : '');
    if (date.compareTo(isoDate(_weekStart)) < 0) return 0;
    var count = 0;
    for (final block in draft.blocks) {
      for (final set in block.workingSets) {
        if (set.done && !set.isWarmup && !draft.setBases.containsKey(set.id)) {
          count++;
        }
      }
    }
    return count;
  }

  Widget _weeklyVolumeContent(
    BuildContext context,
    WorkoutTokens tokens,
    AsyncSnapshot<WeeklyMuscleVolume> volSnap,
    AsyncSnapshot<List<MuscleTarget>> targetSnap,
    ActiveSessionController? active,
  ) {
    final l = AppLocalizations.of(context);
    final unavailable = volSnap.hasError || targetSnap.hasError;
    final loading = !volSnap.hasData || !targetSnap.hasData;
    final volume = volSnap.data;
    final catalog = catalogVolumeAttribution(context);
    final attributed = volume?.attribute(catalog.targets);
    final volRows = attributed?.groups ?? [];
    final targetList = targetSnap.data ?? [];

    final targetMap = {for (final t in targetList) t.muscle: t.targetSets};
    final draft = active?.draftOrNull;
    final combined = LiveWeeklyVolume.combine(
      volume: volRows,
      unknownSets: attributed?.unknownSets ?? 0,
      targets: targetMap,
      draft: draft == null
          ? null
          : DraftVolume.of(
              draft,
              weekStart: _weekStart,
              now: _now(),
              targets: catalog.targets,
            ),
    );
    final unknownSets = combined.unknownSets;
    // Every working set the totals cover, counted once: the finished ones
    // (each set is in exactly one row before attribution) plus the sets
    // marked done in the workout that the stat does not hold yet.
    final totalSets = max(
      unknownSets,
      (volume?.unknownSets ?? 0) +
          (volume?.groups.fold<int>(0, (sum, g) => sum + g.sets) ?? 0) +
          _draftDoneSets(draft),
    );
    final rows = [
      for (final r in combined.rows)
        (
          muscle: volumeGroupLabel(context, r.muscle, catalog.browse),
          sets: r.sets,
          target: r.target,
        ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionLabel(label: l.todayWeeklyVolume),
        const SizedBox(height: 10),
        if (unavailable)
          _EmptyState(tokens: tokens, message: l.plainTodayCouldntLoad)
        else if (loading)
          Semantics(
            key: const Key('today-volume-loading'),
            label: l.todayVolumeLoading,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: GlyphSkeleton.lines(
                widths: const [.9, .72, .8, .5],
                lineHeight: 10,
                gap: 10,
              ),
            ),
          )
        else ...[
          if (unknownSets > 0) ...[
            _EmptyState(
              tokens: tokens,
              message: l.plainTodayBasedOnSets(
                totalSets - unknownSets,
                totalSets,
              ),
            ),
            const SizedBox(height: 10),
          ],
          if (rows.isNotEmpty)
            VolumeBars(rows: rows, live: combined.live)
          else if (unknownSets == 0)
            _EmptyState(tokens: tokens, message: l.todayNoSetsLogged),
        ],
      ],
    );
  }
}

/// Rebuilds [builder] when [listenable] notifies, only while this route is on
/// screen: while another route covers it (the live workout) its tickers are
/// off and the notifications are not followed. Shown again, it rebuilds at
/// once, so what it shows is current on the first frame.
class _FollowWhileShown extends StatefulWidget {
  const _FollowWhileShown({required this.listenable, required this.builder});

  final Listenable listenable;
  final WidgetBuilder builder;

  @override
  State<_FollowWhileShown> createState() => _FollowWhileShownState();
}

class _FollowWhileShownState extends State<_FollowWhileShown> {
  ValueListenable<TickerModeData>? _mode;
  bool _following = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final mode = TickerMode.getValuesNotifier(context);
    if (identical(mode, _mode)) return;
    _mode?.removeListener(_shownChanged);
    _mode = mode..addListener(_shownChanged);
    _follow(mode.value.enabled);
  }

  @override
  void didUpdateWidget(_FollowWhileShown oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_following && oldWidget.listenable != widget.listenable) {
      oldWidget.listenable.removeListener(_changed);
      widget.listenable.addListener(_changed);
    }
  }

  void _follow(bool follow) {
    if (follow == _following) return;
    _following = follow;
    if (follow) {
      widget.listenable.addListener(_changed);
    } else {
      widget.listenable.removeListener(_changed);
    }
  }

  void _shownChanged() {
    final shown = _mode!.value.enabled;
    if (shown == _following) return;
    _follow(shown);
    if (shown) setState(() {});
  }

  void _changed() => setState(() {});

  @override
  void dispose() {
    _mode?.removeListener(_shownChanged);
    _follow(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}

// ── Greeting header ───────────────────────────────────────────────────────────

class _GreetingHeader extends StatelessWidget {
  const _GreetingHeader({
    required this.dateLabel,
    required this.inProgress,
    required this.onTapProfile,
  });

  final String dateLabel;
  final bool inProgress;
  final VoidCallback onTapProfile;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final tokens = context.tokens;
    final initials = context.select<SettingsService, String>(
      (s) => s.profileInitials,
    );

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Semantics(
          button: true,
          label: l.profileTitle,
          excludeSemantics: true,
          onTap: onTapProfile,
          child: IconButton(
            onPressed: onTapProfile,
            style: IconButton.styleFrom(
              minimumSize: const Size(48, 48),
              fixedSize: const Size(48, 48),
              padding: const EdgeInsets.all(8),
              // The initials on the page, as Profile shows its name: no
              // disc; the press highlight keeps the round target.
              foregroundColor: tokens.text,
              shape: const CircleBorder(),
            ),
            icon: FittedBox(
              child: Text(
                initials,
                style: WorkoutType.body(
                  size: 18,
                  weight: FontWeight.w500,
                  color: tokens.text,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              FitLabel(
                inProgress ? l.todayWorkoutInProgress : l.todayGreeting,
                maxLines: 2,
                style: WorkoutType.display(
                  size: 28,
                  weight: FontWeight.w500,
                  color: tokens.text,
                ),
              ),
              const SizedBox(height: 8),
              FitLabel(
                dateLabel.toUpperCase(),
                maxLines: 2,
                style: WorkoutType.body(size: 12, color: tokens.dim),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// One of Today's sections, with its staggered entrance unless it mounts
/// while Today is hidden under the live workout route (its tickers off): a
/// section brought into the list there, by the hero changing under cover,
/// would otherwise fade in as the route uncovers it. The choice holds while
/// the section is mounted.
class _TodaySection extends StatefulWidget {
  const _TodaySection({required this.index, required this.child});

  final int index;
  final Widget child;

  @override
  State<_TodaySection> createState() => _TodaySectionState();
}

class _TodaySectionState extends State<_TodaySection> {
  bool? _enter;

  @override
  Widget build(BuildContext context) {
    final enter = _enter ??= TickerMode.valuesOf(context).enabled;
    return enter
        ? StaggeredEntrance(index: widget.index, child: widget.child)
        : widget.child;
  }
}

// ── Empty state ───────────────────────────────────────────────────────────────

/// A small muted placeholder shown when a section has no data yet.
class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.tokens, required this.message});

  final WorkoutTokens tokens;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Text(
          message,
          style: WorkoutType.body(size: 12, color: tokens.dim),
        ),
      ),
    );
  }
}

/// The hero's shape while the rotation loads: the text and bars beside the
/// body figure, at the height [splitCardLoadingHeight] measures for the hero.
class _SplitCardSkeleton extends StatelessWidget {
  const _SplitCardSkeleton();

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      const pad = AppSpacing.pad;
      final figureWidth = heroFigureWidth(context, box.maxWidth);
      final stacked = heroStacked(context, box.maxWidth);
      final text = GlyphSkeleton.blocks(const [
        GlyphBlock(26, widthFactor: .85),
        GlyphBlock(12, widthFactor: .4, gap: 12),
        GlyphBlock(12, widthFactor: .6, gap: 10),
        GlyphBlock(26, gap: 26),
        GlyphBlock(26, gap: 22),
        GlyphBlock(26, gap: 22),
        GlyphBlock(26, gap: 22),
      ]);
      final figure = GlyphSkeleton.box(
        width: figureWidth,
        height: BodyFigure.artHeightFor(figureWidth),
      );
      return SizedBox(
        height: splitCardLoadingHeight(context, box.maxWidth),
        child: stacked
            ? Padding(
                padding: const EdgeInsets.symmetric(horizontal: pad),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    text,
                    const SizedBox(height: 24),
                    Center(child: figure),
                  ],
                ),
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(width: pad),
                  Expanded(child: text),
                  const SizedBox(width: 12),
                  figure,
                ],
              ),
      );
    },
  );
}

// ── Resume hero ─────────────────────────────────────────────────────────────

/// Replaces the split pager on Today while a workout is active, in the same
/// layout: the active day, "Active now", the live clock (an accent rest
/// countdown while resting) with the sets done, the day's main muscles and
/// the figure, and Resume.
class _ResumeHero extends StatefulWidget {
  const _ResumeHero({
    super.key,
    required this.controller,
    required this.title,
    required this.planned,
    required this.visible,
    required this.visibility,
    required this.routeState,
    required this.onResume,
  });
  final ActiveSessionController controller;
  final String title;

  /// The planned workload of the workout's day; null without a plan day,
  /// when the hero shows the sets done so far.
  final WorkoutWorkload? planned;
  final bool visible;
  final ValueListenable<bool>? visibility;

  /// Where the live workout's route is.
  final ValueListenable<WorkoutRouteState> routeState;
  final VoidCallback onResume;

  @override
  State<_ResumeHero> createState() => _ResumeHeroState();
}

class _ResumeHeroState extends State<_ResumeHero> {
  /// Follows the done sets of a workout with no plan day, only while this
  /// route is on screen: under the live workout every ruler step would
  /// otherwise recompute it.
  ActiveWorkloadProjection? _done;
  WorkoutWorkload? _doneWorkload;

  /// Whether this route is on screen: false while another one, such as the
  /// live workout, covers it. The figure, a native view, exists only then.
  bool _shown = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _shown = TickerMode.valuesOf(context).enabled;
    _followDone();
  }

  @override
  void didUpdateWidget(_ResumeHero oldWidget) {
    super.didUpdateWidget(oldWidget);
    _followDone();
  }

  void _followDone() {
    if (!_shown || widget.planned != null) {
      _done?.dispose();
      _done = null;
      return;
    }
    if (_done != null) return;
    _done = ActiveWorkloadProjection(
      widget.controller,
      context.read<LocalDatabase>(),
    )..addListener(_doneChanged);
    _takeDone();
  }

  void _doneChanged() {
    if (mounted) setState(_takeDone);
  }

  /// Keeps the last counts while a new projection reads its muscles.
  void _takeDone() {
    final next = _done!.workload;
    if (_doneWorkload == null ||
        next.availability != WorkloadAvailability.loading) {
      _doneWorkload = next;
    }
  }

  @override
  void dispose() {
    _done?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    if (widget.controller.draftOrNull == null) {
      return const SizedBox.shrink();
    }
    return LayoutBuilder(
      builder: (context, box) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ConstrainedBox(
            // The muscles arriving move nothing below.
            constraints: BoxConstraints(
              minHeight: heroHeight(context, box.maxWidth, (
                title: widget.title,
                state: l.todayActiveNow,
                line: _ResumeClock.longest(context, widget.controller),
                lineLines: _ResumeClock.maxLines,
              )),
            ),
            // Making the figure's native view costs frames: it waits until
            // the live workout has closed.
            child: ValueListenableBuilder<WorkoutRouteState>(
              valueListenable: widget.routeState,
              builder: (context, route, _) => HeroLayout(
                title: widget.title,
                state: l.todayActiveNow,
                line: _ResumeClock(controller: widget.controller),
                workload: widget.planned ?? _doneWorkload,
                bodyVisible:
                    widget.visible &&
                    _shown &&
                    route != WorkoutRouteState.closing,
                bodyVisibility: widget.visibility,
              ),
            ),
          ),
          const SizedBox(height: 16),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: PrimaryBtn(
              l.todayResumeWorkout,
              enabled: true,
              onTap: widget.onResume,
              glitch: true,
            ),
          ),
        ],
      ),
    );
  }
}

/// The running workout's line: how long it has run, or the rest left, and
/// the sets done. Its own 1 s ticker rebuilds only this line. It keeps the
/// height of [longest], so a rest starting or ending moves nothing below.
class _ResumeClock extends StatefulWidget {
  const _ResumeClock({required this.controller});

  final ActiveSessionController controller;

  static const maxLines = 2;
  static TextStyle _style([Color? color]) =>
      WorkoutType.body(size: 14, color: color);

  /// The line with its longest rest, as the live workout would start one:
  /// the words around the time, its digits (minutes take two from ten on) and
  /// every set done.
  static InlineSpan longest(
    BuildContext context,
    ActiveSessionController controller,
  ) {
    final settings = Provider.of<SettingsService?>(context, listen: false);
    var rest = controller.restTotal;
    for (final block in controller.draft.blocks) {
      rest = max(
        rest,
        block.exercise.defaultRestSeconds ??
            (block.exercise.compound
                ? settings?.restCompoundSeconds
                : settings?.restIsolationSeconds) ??
            0,
      );
    }
    final l = AppLocalizations.of(context);
    return _span(
      l,
      time: l.todayRestTimer(rest < 600 ? '0:00' : '00:00'),
      done: controller.totalWork,
      total: controller.totalWork,
    );
  }

  /// [time], then the sets; no sets are counted while there are none. Only
  /// the gap between the two breaks onto a second line.
  static InlineSpan _span(
    AppLocalizations l, {
    required String time,
    Color? timeColor,
    required int done,
    required int total,
  }) => TextSpan(
    children: [
      TextSpan(
        text: time.replaceAll(' ', '\u00a0'),
        style: WorkoutType.mono(size: 14, color: timeColor),
      ),
      if (total > 0)
        TextSpan(
          text:
              ' · ${l.sessionSetsProgress(done, total).replaceAll(' ', '\u00a0')}',
        ),
    ],
  );

  @override
  State<_ResumeClock> createState() => _ResumeClockState();
}

class _ResumeClockState extends State<_ResumeClock> {
  Timer? _ticker;

  /// Whether this route is on screen (its tickers are on): false while
  /// another route covers it, such as the live workout.
  ValueListenable<TickerModeData>? _mode;
  bool get _isShown => _mode?.value.enabled ?? true;
  bool _wasShown = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final mode = TickerMode.getValuesNotifier(context);
    if (identical(mode, _mode)) return;
    _mode?.removeListener(_shownChanged);
    _mode = mode..addListener(_shownChanged);
    _wasShown = _isShown;
    _syncTicker();
  }

  /// The clock ticks once a second only while it is on screen; shown
  /// again, it rebuilds at once with the current time.
  void _shownChanged() {
    final shown = _isShown;
    if (shown == _wasShown) return;
    _wasShown = shown;
    _syncTicker();
    if (shown) setState(() {});
  }

  void _syncTicker() {
    final shown = _isShown;
    if (!shown) {
      _ticker?.cancel();
      _ticker = null;
      return;
    }
    _ticker ??= Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _mode?.removeListener(_shownChanged);
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final tokens = context.tokens;
    final controller = widget.controller;
    final draft = controller.draftOrNull;
    if (draft == null) return const SizedBox.shrink();
    final now = DateTime.now();
    final restStart = controller.restStart;
    final restRemaining = restStart == null
        ? 0
        : controller.restTotal - now.difference(restStart).inSeconds;
    final resting = restRemaining > 0;
    return LayoutBuilder(
      builder: (context, box) => ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: spanHeight(
            context,
            _ResumeClock.longest(context, controller),
            _ResumeClock._style(),
            lines: _ResumeClock.maxLines,
            space: box.maxWidth,
          ),
        ),
        child: FitLabel.rich(
          _ResumeClock._span(
            l,
            time: resting
                ? l.todayRestTimer(fmtClock(Duration(seconds: restRemaining)))
                : fmtClock(now.difference(draft.startedAt)),
            timeColor: resting ? tokens.accentText : tokens.text,
            done: controller.doneWork,
            total: controller.totalWork,
          ),
          maxLines: _ResumeClock.maxLines,
          style: _ResumeClock._style(tokens.dim),
        ),
      ),
    );
  }
}
