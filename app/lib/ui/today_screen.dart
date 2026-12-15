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
import '../widgets/card.dart';
import '../widgets/fit_label.dart';
import '../widgets/plan_form.dart';
import '../widgets/prescription_controls.dart';
import '../widgets/section_label.dart';
import '../widgets/sparkline.dart';
import '../widgets/split_card.dart';
import 'body_figure.dart';
import '../widgets/stat_tile.dart';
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
/// Composes 6 sections:
///   1. Greeting header (avatar, rotation-only date/next-day or active-workout
///      line, 'Ready to train' / 'Workout in progress'), then the sync-paused
///      banner while the session is expired
///   2. SplitCard hero pager (split picker + Start button)
///   3. This week (WeekStrip)
///   4. Stat tiles (bodyweight / sets this week / PRs this week)
///   5. Recent PRs (up to 4 rows)
///   6. Weekly volume (VolumeBars vs targets)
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

  /// Called when the user taps a Recent PR row or the bodyweight tile.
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

  /// The current time for the calendar day, the week and "days ago";
  /// [DateTime.now] when null (tests fix it). The resume hero's clock and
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

  // ── Session map: templateId → most-recent session date ───────────────────────
  // Populated from watchRecentSessions to provide per-day "last trained" labels.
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
    if (mounted) setState(() {});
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
    try {
      final results = await CatalogExecutionRepository.local(database)
          .resolveMuscles(
            [
              for (final day in _dayList)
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
  late final Stream<List<TodayRecentPr>> _recentPrsStream;
  late final Stream<List<Exercise>> _catalogStream;
  late final Stream<WeeklyMuscleVolume> _volumeStream;
  late final Stream<List<MuscleTarget>> _targetsStream;

  /// The calendar day the last build showed (the date line, "days ago").
  String? _shownDay;

  DateTime _now() => widget.clock?.call() ?? DateTime.now();

  /// Shown again by the shell: rebuilds once if the day changed since the
  /// last build, as the date line and the "days ago" labels read it.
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
    _recentPrsStream = _stats.watchRecentPrs(limit: 6);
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

  // ── Helpers ───────────────────────────────────────────────────────────────────

  /// Returns the most-recent session date (ISO string) for a given
  /// [dayTemplateId], or null if that day has never been trained.
  String? _lastDateForDay(String dayId) {
    for (final s in _recentSessions) {
      if (s.dayTemplateId == dayId) {
        return s.date;
      }
    }
    return null;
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
        left: 16,
        right: 16,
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
              ColoredBox(
                color: tokens.bg,
                child: _GreetingHeader(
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
                  controller: active,
                  dayList: _allDays,
                  onResume: widget.onResume,
                )
              else ...[
                // The card-shaped skeleton holds the card's height, so there
                // is no layout jump when the rotation arrives.
                GlyphReveal.builder(
                  loading: !_rotationLoaded,
                  shape: GlyphRevealShape.sweep,
                  skeleton: const _SplitCardSkeleton(),
                  builder: (_) => _buildSplitCard(),
                ),
                const SizedBox(height: 24),
              ],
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
                ColoredBox(
                  color: tokens.bg,
                  child: SectionLabel(label: l.todayThisWeek),
                ),
                const SizedBox(height: 10),
                _buildWeekStrip(_weekStart, hasActive),
                const SizedBox(height: 24),
              ],
            ),
          ),

        // ── 4. Stat tiles ──────────────────────────────────────────────────────
        _TodaySection(
          index: 3,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: tokens.bg,
                  border: Border.symmetric(
                    horizontal: BorderSide(color: tokens.line),
                  ),
                ),
                child: _buildStatTiles(units, tokens),
              ),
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

        // ── 5. Recent PRs ──────────────────────────────────────────────────────
        _TodaySection(
          index: 4,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ColoredBox(
                color: tokens.bg,
                child: _buildRecentPrs(units, tokens),
              ),
              const SizedBox(height: 24),
            ],
          ),
        ),

        // ── 6. Weekly volume ───────────────────────────────────────────────────
        _TodaySection(
          index: 5,
          child: ColoredBox(
            color: tokens.bg,
            child: _buildWeeklyVolume(tokens, active),
          ),
        ),
      ],
    );
  }

  // ── Section builders ──────────────────────────────────────────────────────────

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

  WorkoutWorkload _selectedWorkload() {
    const mode = WorkoutWorkloadMode.planned;
    if (_daysReadFailed) return WorkoutWorkload.unavailable(mode);
    final index = _heroIndex();
    if (index >= _dayList.length) {
      return calculateWorkoutWorkload(mode: mode, exercises: const []);
    }
    if (_workloadReadFailed || _muscleReadFailed) {
      return WorkoutWorkload.unavailable(mode);
    }
    final catalog = _workloadCatalog;
    if (catalog == null) return WorkoutWorkload.loading(mode);
    final byId = {for (final exercise in catalog) exercise.id: exercise};
    final slots = <ResolvedSlot>[];
    try {
      for (final slot in _dayList[index].slots) {
        final exercise = byId[slot.exerciseId];
        if (exercise == null) return WorkoutWorkload.unavailable(mode);
        slots.add(
          slot.catalog == null
              ? resolveFreshPrescription(slot, exercise)
              : resolveSlot(slot, exercise),
        );
      }
      final selections = [
        for (final slot in _dayList[index].slots) slot.catalog,
      ];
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
    } on FreshPrescriptionUnavailableException {
      return WorkoutWorkload.unavailable(mode);
    }
  }

  Widget _buildSplitCard() {
    final l = AppLocalizations.of(context);
    // Build SplitCard entries: exerciseCount from slots, lastAgo from sessions.
    final entries = _dayList.map((day) {
      final lastDate = _lastDateForDay(day.id);
      final lastAgo = lastDate != null
          ? todayDaysAgoLabel(l, lastDate)
          : l.plainTodayNoValue;
      return (day: day, exerciseCount: day.slots.length, lastAgo: lastAgo);
    }).toList();

    final card = SplitCard(
      workload: _selectedWorkload(),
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
        Text(
          l.trainingNoActiveDays,
          style: WorkoutType.body(color: context.tokens.dim),
        ),
        if (widget.onOpenPlan != null)
          TrainingAction(
            _allDays.any((d) => d.active == false)
                ? l.trainingEnableDayInPlan
                : l.trainingOpenPlan,
            onTap: widget.onOpenPlan,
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

  Widget _buildStatTiles(UnitService units, WorkoutTokens tokens) {
    return StreamBuilder<List<BodyweightEntry>>(
      stream: _bwStream,
      builder: (context, bwSnap) {
        final l = AppLocalizations.of(context);
        final localeName = Localizations.localeOf(context).toLanguageTag();
        final bwEntries = bwSnap.data ?? [];
        final knownEntries = bwEntries
            .where(
              (e) =>
                  e.dateAvailable && e.weightKg != null && e.weightKg!.isFinite,
            )
            .toList();
        final known = bwEntries
            .where((e) => e.dateAvailable)
            .map((e) => e.weightKg)
            .whereType<double>()
            .where((kg) => kg.isFinite)
            .toList();
        final lastUpTo18 = known.length > 18
            ? known.sublist(known.length - 18)
            : known;
        final uncertainDay = bwEntries
            .where((e) => !e.dateAvailable)
            .firstOrNull;
        final current = bwEntries.isEmpty || uncertainDay != null
            ? null
            : bwEntries.last.weightKg;
        final hasBw = current != null && current.isFinite;
        final bwValue = current != null && current.isFinite
            ? units.fmtBw(current)
            : l.plainTodayNoValue;
        final bwUnit = hasBw ? units.uLabel : null;
        final sparkValues = lastUpTo18;

        final tiles = <Widget>[
          UnitSwap(
            unitKey: bwUnit ?? '',
            child: StatTile(
              label: l.todayBodyweight,
              value: bwValue,
              unit: bwUnit,
              spark: !hasBw && bwEntries.isNotEmpty
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        FitLabel(
                          uncertainDay != null
                              ? l.plainTodayNoDate
                              : l.alkionUnavailableOn(
                                  todayDateLabel(
                                    l,
                                    bwEntries.last.date,
                                    localeName,
                                  ),
                                ),
                          style: WorkoutType.body(size: 12, color: tokens.dim),
                          maxLines: 3,
                        ),
                        if (sparkValues.length >= 2)
                          Sparkline(values: sparkValues, stroke: tokens.dim),
                        if (knownEntries.isNotEmpty)
                          FitLabel(
                            l.alkionOlderKnownOn(
                              todayDateLabel(
                                l,
                                knownEntries.last.date,
                                localeName,
                              ),
                            ),
                            style: WorkoutType.body(
                              size: 12,
                              color: tokens.dim,
                            ),
                            maxLines: 3,
                          ),
                      ],
                    )
                  : sparkValues.length >= 2
                  ? Sparkline(values: sparkValues, stroke: tokens.dim)
                  : null,
              onTap: () => widget.onOpenExercise('__bodyweight__'),
            ),
          ),
          StreamBuilder<int>(
            stream: _setsWeekStream,
            builder: (context, setsSnap) => StreamBuilder<int>(
              stream: _setsLastWeekStream,
              builder: (context, lastWeekSnap) =>
                  TodaySetsTile(thisWeek: setsSnap, lastWeek: lastWeekSnap),
            ),
          ),
          StreamBuilder<int>(
            stream: _prsWeekStream,
            builder: (context, prsSnap) => StreamBuilder<List<TodayRecentPr>>(
              stream: _recentPrsStream,
              builder: (context, recentSnap) =>
                  TodayPrsTile(prs: prsSnap, recent: recentSnap),
            ),
          ),
        ];
        return LayoutBuilder(
          builder: (context, box) {
            final stacked =
                box.maxWidth < 360 &&
                MediaQuery.textScalerOf(context).scale(12) > 18;
            return stacked
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < tiles.length; i++) ...[
                        if (i > 0) const SizedBox(height: 12),
                        tiles[i],
                      ],
                    ],
                  )
                : IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < tiles.length; i++) ...[
                          if (i > 0) const SizedBox(width: 12),
                          Expanded(child: tiles[i]),
                        ],
                      ],
                    ),
                  );
          },
        );
      },
    );
  }

  Widget _buildRecentPrs(UnitService units, WorkoutTokens tokens) {
    return StreamBuilder<List<TodayRecentPr>>(
      stream: _recentPrsStream,
      builder: (context, prsSnap) {
        final l = AppLocalizations.of(context);
        final placeholder = todayRecentPrsPlaceholder(context, prsSnap);
        final displayPrs = (prsSnap.data ?? const <TodayRecentPr>[])
            .take(4)
            .toList();

        return StreamBuilder<List<Exercise>>(
          stream: _catalogStream,
          builder: (context, exSnap) {
            final exMap = {for (final ex in (exSnap.data ?? [])) ex.id: ex};

            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SectionLabel(label: l.todayRecentPrs),
                if (placeholder != null) ...[
                  const SizedBox(height: 10),
                  placeholder,
                ] else ...[
                  const SizedBox(height: 10),
                  Column(
                    children: [
                      for (final pr in displayPrs)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: _PrRow(
                            pr: pr,
                            exercise: exMap[pr.exerciseId],
                            units: units,
                            tokens: tokens,
                            onTap: () => widget.onOpenExercise(pr.exerciseId),
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            );
          },
        );
      },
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
              backgroundColor: tokens.surface2,
              foregroundColor: tokens.text,
              side: BorderSide(color: tokens.line),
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

// ── PR row ────────────────────────────────────────────────────────────────────

class _PrRow extends StatelessWidget {
  const _PrRow({
    required this.pr,
    required this.exercise,
    required this.units,
    required this.tokens,
    required this.onTap,
  });

  final TodayRecentPr pr;
  final Exercise? exercise;
  final UnitService units;
  final WorkoutTokens tokens;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final name = exercise?.name ?? pr.exerciseId;

    return TextButton(
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 48),
        padding: EdgeInsets.zero,
        alignment: Alignment.centerLeft,
        backgroundColor: tokens.bg,
      ),
      onPressed: onTap,

      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: tokens.line)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: FitLabel(
                    name,
                    maxLines: 2,
                    style: WorkoutType.body(
                      size: 16,
                      weight: FontWeight.w500,
                      color: tokens.text,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: FitLabel(
                    todayDateLabel(
                      l,
                      pr.date,
                      Localizations.localeOf(context).toLanguageTag(),
                      weekday: true,
                    ),
                    maxLines: 2,
                    style: WorkoutType.body(size: 12, color: tokens.dim),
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
                            text: pr.weight == null
                                ? l.plainTodayNoValue
                                : units.fmtWt(pr.weight!),
                            style: WorkoutType.mono(
                              size: 16,
                              weight: FontWeight.w400,
                              color: tokens.text,
                            ),
                          ),
                          TextSpan(
                            text: units.uLabel,
                            style: WorkoutType.mono(
                              size: 12,
                              color: tokens.dim,
                            ),
                          ),
                          TextSpan(
                            text: ' ×${pr.reps ?? l.plainTodayNoValue}',
                            style: WorkoutType.mono(
                              size: 14,
                              color: tokens.dim,
                            ),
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
          ],
        ),
      ),
    );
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

/// The split card's shape while the rotation loads: the day text beside the
/// body figure, at the height [splitCardLoadingHeight] measures for the card.
class _SplitCardSkeleton extends StatelessWidget {
  const _SplitCardSkeleton();

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      // Card padding and border, as in SplitCard.
      final inner = box.maxWidth - 34;
      final figureWidth = splitFigureWidth(context, inner);
      final stacked = splitOverviewStacked(context, inner);
      final text = GlyphSkeleton.blocks(const [
        GlyphBlock(12, widthFactor: .4),
        GlyphBlock(22, widthFactor: .85, gap: 12),
        GlyphBlock(14, widthFactor: .6, gap: 10),
        GlyphBlock(12, widthFactor: .7, gap: 24),
        GlyphBlock(12, widthFactor: .5, gap: 8),
      ]);
      final figure = GlyphSkeleton.box(
        width: figureWidth,
        height: BodyFigure.artHeightFor(figureWidth),
      );
      return SizedBox(
        height: splitCardLoadingHeight(context, box.maxWidth),
        child: Padding(
          padding: const EdgeInsets.all(17),
          child: stacked
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    text,
                    const SizedBox(height: 24),
                    Center(child: figure),
                  ],
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: text),
                    const SizedBox(width: 12),
                    figure,
                  ],
                ),
        ),
      );
    },
  );
}

// ── Resume hero ─────────────────────────────────────────────────────────────

/// Replaces the SplitCard hero pager on Today while a workout is active: a
/// single card showing the active day, live elapsed (accent rest countdown
/// while resting), and a Resume button. Its own 1s ticker keeps the clock live.
class _ResumeHero extends StatefulWidget {
  const _ResumeHero({
    required this.controller,
    required this.dayList,
    required this.onResume,
  });
  final ActiveSessionController controller;
  final List<DayTemplate> dayList;
  final VoidCallback onResume;

  @override
  State<_ResumeHero> createState() => _ResumeHeroState();
}

class _ResumeHeroState extends State<_ResumeHero> {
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

  /// The clock ticks once a second only while the hero is on screen; shown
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
    final draft = widget.controller.draftOrNull;
    if (draft == null) {
      return const SizedBox.shrink();
    }
    DayTemplate? day;
    if (draft.templateId != null) {
      for (final d in widget.dayList) {
        if (d.id == draft.templateId) {
          day = d;
          break;
        }
      }
    }
    final title = resumeSessionTitle(widget.controller, widget.dayList, l);
    final focus = day?.focus ?? draft.focus;
    final exCount = day?.slots.length ?? draft.blocks.length;
    final now = DateTime.now();
    var restRemaining = 0;
    final rs = widget.controller.restStart;
    if (rs != null) {
      restRemaining =
          widget.controller.restTotal - now.difference(rs).inSeconds;
      if (restRemaining < 0) {
        restRemaining = 0;
      }
    }
    final resting = restRemaining > 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WCard(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // A long single-word name shrinks, then ellipsizes; the full
              // name stays the label's text and semantics, never split.
              FitLabel(
                title,
                maxLines: 3,
                style: WorkoutType.display(size: 28, color: tokens.text),
              ),
              Text(
                l.todayActiveNow,
                style: WorkoutType.body(
                  size: 12,
                  weight: FontWeight.w500,
                  color: tokens.accentText,
                ),
              ),
              const SizedBox(height: 10),
              if (focus.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  focus,
                  style: WorkoutType.body(size: 16, color: tokens.dim),
                ),
              ],
              const SizedBox(height: 14),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  Text(
                    resting
                        ? l.todayRestTimer(
                            fmtClock(Duration(seconds: restRemaining)),
                          )
                        : fmtClock(now.difference(draft.startedAt)),
                    style: WorkoutType.mono(
                      size: 14,
                      weight: FontWeight.w400,
                      color: resting ? tokens.accentText : tokens.text,
                    ),
                  ),
                  Text(
                    l.todayExerciseCount(exCount),
                    style: WorkoutType.body(size: 12, color: tokens.dim),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              PrimaryBtn(
                l.todayResumeWorkout,
                enabled: true,
                onTap: widget.onResume,
                glitch: true,
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
      ],
    );
  }
}
