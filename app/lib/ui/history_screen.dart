import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:provider/provider.dart';

import '../l10n/app_localizations.dart';
import '../data/exercise_repository.dart';
import '../data/history_numeric_evidence.dart';
import '../data/models.dart';
import '../data/session_repository.dart';
import '../data/session_writer.dart' show UnsavedEditors;
import '../store/local_store.dart';
import '../theme/app_theme.dart';
import '../theme/alkion_icon.dart';
import '../theme/motion.dart';
import '../theme/tokens.dart';
import '../theme/typography.dart';
import '../units/unit_format.dart';
import '../units/unit_service.dart';
import '../data/finished_session_store.dart';
import '../session/resume.dart';
import '../session/session_manager.dart';
import '../shell/session_launcher.dart';
import '../catalog_ui/catalog_not_included.dart';
import '../catalog_ui/catalog_picker.dart';
import '../catalog_ui/catalog_scope.dart';
import 'animus_workout_send.dart';
import '../util/dates.dart';
import '../util/group_by_week.dart';
import '../widgets/fit_label.dart';
import '../widgets/stat_band.dart';
import '../util/error_message.dart';
import '../widgets/w_dialog.dart';
import '../widgets/w_toast.dart';
import 'set_editor_sheet.dart';
import 'catalog_history_editor.dart';
import 'history_discard_dialog.dart';
import '../catalog_ui/catalog_set_format.dart';
import '../domain/catalog_execution.dart';
import '../widgets/glyph_loading.dart';
import 'slot_summary.dart' show SlotThumbnail;
import '../widgets/w_sheet.dart';

/// The History tab: a four-week summary band, then flat workout rows grouped
/// by ISO week, each opening in place to its exercises and sets.
class HistoryScreen extends StatefulWidget {
  const HistoryScreen({
    super.key,
    @visibleForTesting this.sessions,
    this.onOpenProfile,
    this.visibility,
    this.clock,
  });

  final VoidCallback? onOpenProfile;

  /// The current time; [DateTime.now] when null (tests fix or move it).
  final DateTime Function()? clock;

  /// Whether History is the shell's current tab. Each time it turns true
  /// the screen rebuilds if the time it last showed is out of date: the
  /// recent window's day, or whether the last finished workout may still be
  /// resumed.
  final ValueListenable<bool>? visibility;

  /// Replaces the stats stream in tests, for rows storage never emits, such
  /// as one without History evidence.
  final Stream<List<HistorySessionRow>>? sessions;

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  late final SessionRepository _sessionRepo;
  late final ExerciseRepository _exerciseRepo;
  // Watched, not read once: the shell's IndexedStack mounts History at
  // startup, so a one-shot read missed every exercise created afterwards and
  // labelled it "Deleted exercise". Cached once per mount (never per build).
  late final Stream<List<Exercise>> _catalogStream = _exerciseRepo
      .watchCatalog();

  /// The full History read, created the first time History is visible: the
  /// shell mounts every tab at startup, and this read must not run inside
  /// the startup reveal. Without [HistoryScreen.visibility] it starts at
  /// once. Created once per mount (never per build).
  Stream<List<HistorySessionRow>>? _statsStream;

  /// Creates [_statsStream] if History is visible and has none; true when it
  /// did.
  bool _subscribeIfVisible() {
    if (_statsStream != null || widget.visibility?.value == false) {
      return false;
    }
    _statsStream = widget.sessions ?? _sessionRepo.watchSessionStats();
    return true;
  }

  /// The time the last build of the list read.
  DateTime? _shownAt;

  DateTime _now() => widget.clock?.call() ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    widget.visibility?.addListener(_visibilityChanged);
    _sessionRepo = SessionRepository.local(context.read<LocalDatabase>());
    _exerciseRepo = ExerciseRepository.local(context.read<LocalDatabase>());
    _subscribeIfVisible();
  }

  @override
  void didUpdateWidget(HistoryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.visibility, widget.visibility)) {
      oldWidget.visibility?.removeListener(_visibilityChanged);
      widget.visibility?.addListener(_visibilityChanged);
      // Built anyway after an update: no setState needed.
      _subscribeIfVisible();
    }
  }

  /// The active workout and the last finished one, as the rows show them:
  /// they change only while the workout route covers History, or with no
  /// route on screen ([CoveredValue]), so a resume from a row changes that
  /// row under the route, not while the route is still see-through.
  CoveredValue<(String?, FinishedSession?)>? _shownSessions;
  SessionManager? _sessionsOwner;

  void _followShownSessions() {
    final manager = Provider.of<SessionManager>(context, listen: false);
    if (identical(_sessionsOwner, manager)) return;
    _sessionsOwner = manager;
    _shownSessions
      ?..removeListener(_shownSessionsChanged)
      ..dispose();
    // Only what the cards need: the manager also notifies on every set tick
    // and rest change of a running workout.
    _shownSessions = CoveredValue<(String?, FinishedSession?)>(
      manager,
      (m) => (m.active?.draftOrNull?.sessionId, m.lastFinished),
    )..addListener(_shownSessionsChanged);
  }

  void _shownSessionsChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _followShownSessions();
  }

  @override
  void dispose() {
    widget.visibility?.removeListener(_visibilityChanged);
    _shownSessions
      ?..removeListener(_shownSessionsChanged)
      ..dispose();
    super.dispose();
  }

  void _visibilityChanged() {
    if (_subscribeIfVisible()) {
      setState(() {});
      return;
    }
    final shownAt = _shownAt;
    if (widget.visibility?.value != true || shownAt == null) return;
    final now = _now();
    final finished = context.read<SessionManager>().lastFinished;
    final stale =
        isoDate(shownAt) != isoDate(now) ||
        (finished != null &&
            isResumable(finished, finished.sessionId, shownAt) !=
                isResumable(finished, finished.sessionId, now));
    if (stale) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    // Rebuild whenever the unit changes.
    final units = context.watch<UnitService>();
    final tokens = context.tokens;

    final (activeSessionId, lastFinished) = _shownSessions!.value;

    return StreamBuilder<List<HistorySessionRow>>(
      stream: _statsStream,
      builder: (context, sessionSnap) {
        final sessions = sessionSnap.data ?? [];

        return StreamBuilder<List<Exercise>>(
          stream: _catalogStream,
          builder: (context, catalogSnap) {
            final catalog = catalogSnap.data ?? [];
            final catalogMap = {for (final e in catalog) e.id: e};

            // The first visit reads the workouts: the title shows from the
            // first frame; below it the shared reveal shows the summary and
            // the rows at once when they arrive within the grace, and
            // otherwise a skeleton that the centre-out wave uncovers.
            return GlyphReveal(
              loading: !sessionSnap.hasData && !sessionSnap.hasError,
              fromMark: true,
              semanticLabel: AppLocalizations.of(context).todayStatLoading,
              skeleton: const _HistorySkeleton(),
              child: _buildBody(
                context,
                tokens,
                units,
                sessions,
                catalogMap,
                activeSessionId,
                lastFinished,
                catalogLoaded: catalogSnap.hasData,
                sessionsLoaded: sessionSnap.hasData,
                sessionsFailed: sessionSnap.hasError,
              ),
            );
          },
        );
      },
    );
  }

  /// The card's Resume action. The state is re-derived at tap time: the card
  /// may have been built before the resume window closed.
  Future<void> _onResume(String sessionId) async {
    // The failure toast's Try again can outlive this State.
    if (!mounted) return;
    final manager = context.read<SessionManager>();
    final state = resumeStateFor(
      activeSessionId: manager.active?.draftOrNull?.sessionId,
      lastFinished: manager.lastFinished,
      sessionId: sessionId,
      now: _now(),
    );
    switch (resumeTapAction(state, hasActive: manager.hasActive)) {
      case ResumeTapAction.openRunning:
        await openActiveSession(context, manager);
      case ResumeTapAction.forgetExpired:
        // Expired since the card was built: forgetting it notifies, and this
        // screen rebuilds without the button.
        manager.forgetFinished(sessionId);
      case ResumeTapAction.blockedByActive:
        final l = AppLocalizations.of(context);
        await showWDialog<void>(
          context,
          title: l.historyResumeBlockedTitle,
          message: l.historyResumeBlockedMessage,
          actions: [WDialogAction(label: l.commonOk, value: null)],
        );
      case ResumeTapAction.resume:
        final l = AppLocalizations.of(context);
        try {
          await resumeFinishedSession(context, sessionId);
        } catch (e) {
          // A DB or draft-file error must not leave the tap doing nothing.
          if (!mounted) {
            return;
          }
          // A plain sentence plus the mapped message, never the exception
          // text, and one action: try the resume again.
          showWToast(
            context,
            '${l.plainHistoryResumeFailed} ${userMessage(l, e).message}',
            error: true,
            action: WToastAction(
              label: l.alkionRetry,
              onPressed: () => _onResume(sessionId),
            ),
          );
        }
    }
  }

  Widget _buildBody(
    BuildContext context,
    WorkoutTokens tokens,
    UnitService units,
    List<HistorySessionRow> sessions,
    Map<String, Exercise> catalogMap,
    String? activeSessionId,
    FinishedSession? lastFinished, {
    bool catalogLoaded = true,
    bool sessionsLoaded = true,
    bool sessionsFailed = false,
  }) {
    // Capture the app-scoped owner before an owed delete can outlive this view.
    final manager = context.read<SessionManager>();
    final l = AppLocalizations.of(context);
    final now = _shownAt = _now();
    final recent = historyWindow(sessions, now);

    // ── Week grouping ────────────────────────────────────────────────────────
    final groups = groupByWeek<HistorySessionRow>(sessions, (r) => r.date);
    final weekKeys = groups.keys.toList()
      ..sort((a, b) => b.compareTo(a)); // newest first

    Widget inset(Widget child, {double top = 0}) =>
        Padding(padding: EdgeInsets.fromLTRB(16, top, 16, 0), child: child);

    // What the read fills in: covered, with the summary's top edge where the
    // first visit's reveal begins.
    Widget read(Widget child, {Key? key, bool top = false}) =>
        GlyphRevealMark(key: key, top: top, child: child);

    // ── Build ────────────────────────────────────────────────────────────────
    // No horizontal padding: workout rows run edge to edge so their press
    // highlight does; everything else, hairlines included, is inset 16 dp.
    return ListView(
      padding: EdgeInsets.fromLTRB(
        0,
        8 + MediaQuery.paddingOf(context).top,
        0,
        bottomNavInset(context),
      ),
      children: [
        // An unread count is never shown as zero.
        inset(
          _Header(
            sessionCount: sessionsLoaded && !sessionsFailed
                ? sessions.length
                : null,
            tokens: tokens,
          ),
        ),
        read(
          top: true,
          inset(
            _Summary(
              window: recent,
              units: units,
              state: sessionsFailed
                  ? _SummaryState.failed
                  : sessionsLoaded
                  ? _SummaryState.read
                  : _SummaryState.loading,
              tokens: tokens,
            ),
            top: 26,
          ),
        ),

        if (sessions.any((s) => !s.dateAvailable))
          read(
            inset(
              Text(
                l.alkionDateWindowUnavailable(
                  sessions.where((s) => !s.dateAvailable).length,
                ),
                style: WorkoutType.mono(size: 12, color: tokens.faint),
              ),
              top: 8,
            ),
          ),
        // Empty state
        if (sessionsLoaded && !sessionsFailed && sessions.isEmpty)
          read(
            inset(
              Center(
                child: Text(
                  l.historyEmpty,
                  style: WorkoutType.body(size: 13, color: tokens.faint),
                ),
              ),
              top: 24,
            ),
          ),

        // Week sections
        for (final wk in weekKeys) ...[
          read(
            key: ValueKey(('week', wk)),
            inset(_WeekHeader(weekKey: wk, tokens: tokens), top: 26),
          ),
          for (final session in groups[wk]!)
            read(
              key: ValueKey(('row', session.id)),
              SessionCard(
                key: ValueKey(session.id),
                session: session,
                onOpenProfile: widget.onOpenProfile,
                catalogMap: catalogMap,
                catalogLoaded: catalogLoaded,
                sessionRepo: _sessionRepo,
                units: units,
                resumeState: resumeStateFor(
                  activeSessionId: activeSessionId,
                  lastFinished: lastFinished,
                  sessionId: session.id,
                  now: now,
                ),
                onResume: () => _onResume(session.id),
                onDeleted: () => manager.forgetFinished(session.id),
              ),
            ),
        ],
      ],
    );
  }
}

/// History's shape below its title while its first read runs: the summary
/// band, then a week of workout rows.
class _HistorySkeleton extends StatelessWidget {
  const _HistorySkeleton();

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.fromLTRB(16, 26, 16, 0),
    child: GlyphSkeleton.blocks([
      GlyphBlock(12, widthFactor: .35),
      GlyphBlock(48, gap: 8),
      GlyphBlock(12, widthFactor: .3, gap: 26),
      GlyphBlock(52, gap: 12),
      GlyphBlock(52, gap: 24),
      GlyphBlock(52, gap: 24),
    ]),
  );
}

/// The sessions in History's four-week window at [now]: from local midnight
/// minus 28 days, inclusive. Sessions without a qualified day stay outside.
List<HistorySessionRow> historyWindow(
  Iterable<HistorySessionRow> sessions,
  DateTime now,
) {
  final cutoff = DateTime(
    now.year,
    now.month,
    now.day,
  ).subtract(const Duration(days: 28));
  return sessions
      .where(
        (s) =>
            qualifiedCalendarDate(
              s.date,
            )?.isAfter(cutoff.subtract(const Duration(seconds: 1))) ??
            false,
      )
      .toList();
}

/// The exact volume evidence of [window], or null when a row carries none:
/// its set count is unknown, so neither the total nor the coverage is.
HistoryVolumeEvidence? historyWindowVolume(Iterable<HistorySessionRow> window) {
  var volume = HistoryVolumeEvidence.empty;
  for (final session in window) {
    final evidence = session.volumeEvidence;
    if (evidence == null) {
      return null;
    }
    volume = volume + evidence;
  }
  return volume;
}

/// The set History shows for one exercise: the first compatible flagged
/// working set; otherwise the exact heaviest qualified working load, the
/// first winning a tie; otherwise the first working set, shown unavailable;
/// with no working set, the first set (a warm-up). Unknown loads are never
/// ranked as zero.
LoggedSet historyTopSet(List<LoggedSet> sets) {
  final working = sets.where((s) => !s.isWarmup).toList();
  if (working.isEmpty) {
    return sets.first;
  }
  return working.firstWhere(
    (s) => s.isTopSet,
    orElse: () {
      LoggedSet? best;
      HistoryDecimal? bestLoad;
      for (final set in working) {
        final load = set.historyLoadKg;
        if (load != null &&
            (bestLoad == null || load.compareTo(bestLoad) > 0)) {
          best = set;
          bestLoad = load;
        }
      }
      return best ?? working.first;
    },
  );
}

/// [set]'s load as a kg double the unchanged formatters can show in [unit];
/// null when its evidence is unknown or beyond the display bound there.
double? historyDisplayLoadKg(LoggedSet set, Unit unit) =>
    set.historyLoadKg?.displayKg(pounds: unit == Unit.lb);

// ── Header ────────────────────────────────────────────────────────────────────

class _Header extends StatelessWidget {
  const _Header({required this.sessionCount, required this.tokens});

  /// Null until the workouts are read (or when they cannot be): the line
  /// stays empty rather than reading as zero.
  final int? sessionCount;
  final WorkoutTokens tokens;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l.historyTitle,
          style: WorkoutType.display(size: 28, color: tokens.text),
        ),
        const SizedBox(height: 8),
        Text(
          switch (sessionCount) {
            final count? => l.historySessionsLogged(count),
            null => '',
          },
          key: const ValueKey('history-sessions-logged'),
          style: WorkoutType.body(size: 14, color: tokens.dim),
        ),
      ],
    );
  }
}

// ── 4-week summary ────────────────────────────────────────────────────────────

/// Whether the summary's workouts are read.
enum _SummaryState {
  /// Not yet: every figure is a `—`, covered by the first visit's reveal,
  /// which says it is loading.
  loading,

  /// The read failed: every figure is a `—` spoken, and shown, as not
  /// loaded.
  failed,

  /// Read: the figures.
  read,
}

/// The four-week summary: its period named once, then one [StatBand] with
/// workouts, PRs and volume. Volume shows exact evidence only, never the
/// legacy tonnage, a clamp or a zero for unknown sets; its detail line names
/// the coverage by the rule a workout's coverage line used to follow.
class _Summary extends StatelessWidget {
  const _Summary({
    required this.window,
    required this.units,
    required this.state,
    required this.tokens,
  });

  final List<HistorySessionRow> window;
  final UnitService units;
  final _SummaryState state;
  final WorkoutTokens tokens;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final workouts = window.length;
    final prs = window.fold<int>(0, (sum, s) => sum + s.prCount);
    // Null when a row carries no evidence: the volume is unknown.
    final volume = historyWindowVolume(window);
    final volumeKg = switch (volume?.state) {
      null || HistoryVolumeState.none => null,
      HistoryVolumeState.empty => 0.0,
      _ => volume!.knownSum.displayKg(pounds: units.unit == Unit.lb),
    };
    // Exact evidence beyond what the unit can show.
    final outOfRange =
        volume != null &&
        (volume.state == HistoryVolumeState.full ||
            volume.state == HistoryVolumeState.partial) &&
        volumeKg == null;

    final read = state == _SummaryState.read;
    // Spoken instead of an unread figure's `—`.
    final unread = switch (state) {
      _SummaryState.loading => l.todayStatLoading,
      _SummaryState.failed => l.plainTodayCouldntLoad,
      _SummaryState.read => null,
    };
    // The number in the value style, its unit small and dim; spoken whole.
    final volumeParts = volumeKg == null
        ? null
        : fmtVolumeParts(volumeKg, units.unit);

    StatCell count(int i, String label, int value) => StatCell(
      key: ValueKey('history-summary-$i'),
      label: label,
      value: read ? '$value' : '—',
      semanticsLabel: unread,
      countTo: read ? value : null,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FitLabel(
          l.historySummaryPeriod.toUpperCase(),
          maxLines: 2,
          style: StatBand.labelStyle(tokens),
        ),
        const SizedBox(height: 8),
        StatBand(
          key: const ValueKey('history-summary-band'),
          cells: [
            count(0, l.historySummarySessions, workouts),
            count(1, l.historySummaryPrs, prs),
            StatCell(
              key: const ValueKey('history-summary-2'),
              label: l.historySummaryVolume,
              value: read ? volumeParts?.value ?? '—' : '—',
              unit: read ? volumeParts?.unit : null,
              semanticsLabel:
                  unread ??
                  (volumeKg == null
                      ? l.alkionVolumeUnavailableLabel
                      : units.fmtVol(volumeKg)),
              detail: read ? historyCoverageLine(l, volume) : null,
            ),
          ],
        ),
        if (state == _SummaryState.failed) ...[
          const SizedBox(height: 8),
          FitLabel(
            l.plainTodayCouldntLoad,
            key: const ValueKey('history-summary-unavailable'),
            maxLines: 2,
            style: WorkoutType.body(size: 12, color: tokens.dim),
          ),
        ],
        if (read && outOfRange) ...[
          const SizedBox(height: 8),
          FitLabel(
            l.alkionVolumeOutOfRange(units.uLabel),
            maxLines: 4,
            style: WorkoutType.mono(size: 12, color: tokens.faint),
          ),
        ],
      ],
    );
  }
}

/// History's coverage line for [evidence], shown under the Volume figure: a
/// partial count names its known sets in short ("9 of 14 sets"); no known
/// evidence, or none at all, says so; full or empty evidence needs no line.
String? historyCoverageLine(
  AppLocalizations l,
  HistoryVolumeEvidence? evidence,
) => switch (evidence?.state) {
  null || HistoryVolumeState.none => l.alkionVolumeNoEvidence,
  HistoryVolumeState.partial => l.historyKnownSetsShort(
    evidence!.known,
    evidence.total,
  ),
  _ => null,
};

// ── Week header ───────────────────────────────────────────────────────────────

/// A week's label over a hairline. Its counts live in the rows below.
class _WeekHeader extends StatelessWidget {
  const _WeekHeader({required this.weekKey, required this.tokens});

  final String weekKey;
  final WorkoutTokens tokens;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final weekLabel = weekKey == unavailableCalendarBucket
        ? l.plainTodayNoDate.toUpperCase()
        : l.historyWeekOf(
            fmtDate(
              weekKey,
              Localizations.localeOf(context).toLanguageTag(),
            ).toUpperCase(),
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FitLabel(weekLabel, maxLines: 2, style: StatBand.labelStyle(tokens)),
        const SizedBox(height: 8),
        _Hairline(tokens: tokens),
      ],
    );
  }
}

/// A 1 dp `line` rule across its parent's width.
class _Hairline extends StatelessWidget {
  const _Hairline({required this.tokens});

  final WorkoutTokens tokens;

  @override
  Widget build(BuildContext context) =>
      SizedBox(height: 1, child: ColoredBox(color: tokens.line));
}
// ── SessionCard ───────────────────────────────────────────────────────────────

/// Follow-up of a History delete, run as part of the same owed write
/// (History forgets the session's finished snapshot here).
typedef HistoryDeleted = Future<void> Function();

/// Deletes [sessionId] and runs [onDeleted] as ONE owed write: it stays owed
/// in [UnsavedEditors] until the snapshot forget (and its file clear)
/// finished, so a persistence flush cannot complete between the delete and
/// the forget.
Future<void> deleteHistorySession(
  SessionRepository repo,
  String sessionId, {
  HistoryDeleted? onDeleted,
  required int observedRevision,
}) async {
  final key =
      'history_delete:${identityHashCode(repo)}:$sessionId:$observedRevision';
  final callback = onDeleted;
  late Future<void> Function() write;
  Future<void>? inFlight;
  var completed = false;
  write = () {
    if (completed) {
      return Future<void>.value();
    }
    final current = inFlight;
    if (current != null) {
      return current;
    }
    late Future<void> attempt;
    attempt =
        () async {
          await repo.deleteSession(
            sessionId,
            observedRevision: observedRevision,
          );
          await callback?.call();
          completed = true;
          UnsavedEditors.instance.paid(key, write);
        }().whenComplete(() {
          if (identical(inFlight, attempt)) {
            inFlight = null;
          }
        });
    inFlight = attempt;
    return attempt;
  };
  UnsavedEditors.instance.owe(key, 'history_delete', write);
  await write();
}

/// One History workout: a flat row between hairlines (date, name, one meta
/// line, PR count, chevron) that opens in place to the workout's exercises
/// and actions. No card: the name is kept for its callers and tests.
class SessionCard extends StatefulWidget {
  const SessionCard({
    super.key,
    required this.session,
    required this.catalogMap,
    required this.sessionRepo,
    required this.units,
    this.resumeState = SessionResumeState.none,
    this.onResume,
    this.onDeleted,
    this.onOpenProfile,
    this.catalogLoaded = true,
  });

  final VoidCallback? onOpenProfile;
  final HistorySessionRow session;
  final Map<String, Exercise> catalogMap;

  /// False while the exercise catalog is still loading: the expanded rows
  /// stay a skeleton instead of reading as deleted exercises.
  final bool catalogLoaded;
  final SessionRepository sessionRepo;
  final UnitService units;

  /// What the expanded footer offers (see [SessionResumeState]).
  final SessionResumeState resumeState;
  final VoidCallback? onResume;

  /// Called after the session was deleted from this card, as part of the
  /// same owed write (see [deleteHistorySession]).
  final HistoryDeleted? onDeleted;

  @override
  State<SessionCard> createState() => _SessionCardState();
}

class _SessionCardState extends State<SessionCard> {
  bool _expanded = false;

  /// The workout's exercise blocks as last read. They outlive a collapse, so
  /// a re-opened row neither reads nor reveals again, until a new row object
  /// replaces this one.
  List<ExerciseBlockData>? _blocks;

  /// The last read failed: the open row shows only its actions.
  bool _failed = false;

  /// The read in flight, if any; a newer read replaces it.
  Future<List<ExerciseBlockData>>? _reading;

  /// Whether [_blocks], or the read in flight, belong to the current row
  /// object. Every watch emission builds new row objects, and a new one may
  /// carry set changes no aggregate shows.
  bool _current = false;

  bool get _loading => !widget.catalogLoaded || _blocks == null && !_failed;

  @override
  void didUpdateWidget(SessionCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.session, widget.session)) {
      _current = false;
      if (_expanded) {
        // Quiet: the open row keeps its blocks until the new ones arrive.
        _read();
      } else {
        // A closed or closing row forgets them, so its next open shows only
        // what the new read returns, never the old sets first. A closing
        // fold still shows the content it was last given.
        _blocks = null;
        _failed = false;
        _reading = null;
      }
    }
  }

  /// Reads the workout's sets. A press starts it on pointer-down, so the
  /// blocks are usually there by the time the row opens; one read per row
  /// object, whether or not the press becomes a tap.
  Future<List<ExerciseBlockData>> _read() {
    final read = widget.sessionRepo
        .setsForSession(widget.session.id)
        .then(groupSetsIntoBlocks);
    _reading = read;
    _current = true;
    read.then(
      (blocks) {
        if (!mounted || !identical(_reading, read)) return;
        setState(() {
          _reading = null;
          _blocks = blocks;
          _failed = false;
        });
      },
      onError: (Object _) {
        if (!mounted || !identical(_reading, read)) return;
        setState(() {
          _reading = null;
          _blocks = null;
          _failed = true;
          _current = false;
        });
      },
    );
    return read;
  }

  void _pointerDown(PointerDownEvent _) {
    if (!_current) _read();
  }

  void _toggle() {
    final open = !_expanded;
    if (open && !_current) _read();
    setState(() => _expanded = open);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final l = AppLocalizations.of(context);
    final localeName = Localizations.localeOf(context).toLanguageTag();
    final session = widget.session;
    final date = qualifiedCalendarDate(session.date);
    // Undated: the day reads "—" and the "No date" line says why; no month.
    final monthLabel = date == null
        ? ''
        : DateFormat.MMM(localeName).format(date);

    // The split label is "name · focus": the name heads the row, the focus
    // opens its meta line.
    final label = session.splitLabel ?? '';
    final dotIdx = label.indexOf(' · ');
    final labelName = dotIdx >= 0 ? label.substring(0, dotIdx) : label;
    final labelFocus = dotIdx >= 0 ? label.substring(dotIdx + 3).trim() : '';
    final meta = [
      if (labelFocus.isNotEmpty) labelFocus,
      l.historyExerciseCountShort(session.exerciseCount),
      if (session.durationMin case final minutes?)
        l.plainHistoryDurationMinutes(minutes),
    ].join(historyMetaSeparator);
    final noteStyle = WorkoutType.body(size: 12, color: tokens.dim);

    final header = TextButton(
      key: ValueKey('history-expand-${session.id}'),
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 48),
        padding: EdgeInsets.zero,
        alignment: Alignment.centerLeft,
        // Square: the press highlight runs edge to edge like the row.
        shape: const RoundedRectangleBorder(),
      ),
      onPressed: _toggle,
      child: Semantics(
        expanded: _expanded,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: _rowMinHeight),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Row(
              children: [
                // Date block
                SizedBox(
                  width: 44,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Scale down rather than wrap "28" at large text.
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          date?.day.toString() ?? '—',
                          maxLines: 1,
                          softWrap: false,
                          style: WorkoutType.mono(
                            size: 20,
                            color: tokens.text,
                            letterSpacing: 0,
                          ),
                        ),
                      ),
                      const SizedBox(height: 3),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          monthLabel.toUpperCase(),
                          maxLines: 1,
                          softWrap: false,
                          style: WorkoutType.mono(
                            size: 12,
                            color: tokens.dim,
                            letterSpacing: .4,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                // Vertical rule
                Container(
                  width: 1,
                  height: 44,
                  color: tokens.line,
                  margin: const EdgeInsets.symmetric(horizontal: 13),
                ),
                // Name over one meta line
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      FitLabel(
                        labelName.isEmpty ? '—' : labelName,
                        maxLines: 2,
                        style: WorkoutType.body(
                          size: 15.5,
                          weight: FontWeight.w500,
                          color: tokens.text,
                        ),
                      ),
                      const SizedBox(height: 3),
                      FitLabel(
                        meta,
                        maxLines: 3,
                        style: WorkoutType.body(size: 12.5, color: tokens.dim),
                      ),
                      if (!session.dateAvailable)
                        FitLabel(
                          l.plainTodayNoDate,
                          maxLines: 2,
                          style: noteStyle,
                        ),
                      if (session.orderUncertain)
                        FitLabel(
                          l.alkionOrderUncertain,
                          maxLines: 3,
                          style: noteStyle,
                        ),
                    ],
                  ),
                ),
                if (session.prCount > 0) ...[
                  const SizedBox(width: 13),
                  _PrCount(count: session.prCount, tokens: tokens),
                ],
                const SizedBox(width: 10),
                FoldChevron(
                  open: _expanded,
                  turns: Directionality.of(context) == TextDirection.rtl
                      ? -0.25
                      : 0.25,
                  child: AlkionIcon(
                    AlkionGlyph.chevronRight,
                    size: 16,
                    color: tokens.dim,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Listener(onPointerDown: _pointerDown, child: header),
        // ── The open workout, in place under its row ─────────────────────
        // Given nothing once closing, the fold keeps showing what the open
        // row last built until it has closed, whatever the row forgets.
        Fold(
          open: _expanded,
          child: _expanded
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                      child: AnimusWorkoutSendPanel(
                        key: ValueKey('animus-send-${session.id}'),
                        sessionId: session.id,
                        onOpenProfile: widget.onOpenProfile,
                      ),
                    ),
                    _openBody(),
                  ],
                )
              : null,
        ),
        // The row's hairline; an open workout ends with it instead.
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: _Hairline(tokens: tokens),
        ),
      ],
    );
  }

  /// The open workout's exercises, through the shared [GlyphReveal]: for
  /// [Motion.grace] while they load, the skeleton's space unpainted (so the
  /// fold keeps moving); then the skeleton, swept away top-down when they
  /// arrive. Exercises that arrive within the grace show at once. The reveal
  /// mounts with the open row, so a re-opened row that kept its exercises
  /// shows them at once.
  Widget _openBody() {
    Widget blocks(BuildContext context) => _ExerciseBlocks(
      session: widget.session,
      blocks: _blocks ?? const [],
      read: _read,
      catalogMap: widget.catalogMap,
      sessionRepo: widget.sessionRepo,
      units: widget.units,
      resumeState: widget.resumeState,
      onResume: widget.onResume,
      onDeleted: widget.onDeleted,
    );
    return GlyphReveal.builder(
      // Until the catalog resolves an exercise cannot be told from a
      // deleted one, so the rows stay a skeleton.
      loading: _loading,
      shape: GlyphRevealShape.sweep,
      skeleton: const Padding(
        key: Key('history-session-loading'),
        padding: EdgeInsets.symmetric(
          horizontal: 16,
          vertical: _skeletonPadding,
        ),
        child: GlyphSkeleton.blocks(_skeletonBlocks),
      ),
      builder: blocks,
    );
  }
}

/// Two exercise blocks of the open-workout skeleton: a name line over its
/// set line.
const _skeletonBlocks = [
  GlyphBlock(14, widthFactor: .5),
  GlyphBlock(12, widthFactor: .8, gap: 8),
  GlyphBlock(14, widthFactor: .42, gap: 16),
  GlyphBlock(12, widthFactor: .7, gap: 8),
];
const double _skeletonPadding = 12;

/// A workout row's minimum height.
const double _rowMinHeight = 76;

/// Joins the parts of a workout row's meta line. The no-break space keeps
/// each dot with the part before it when the line wraps at large text.
const historyMetaSeparator = '\u00a0· ';

/// The accent PR glyph and count at a row's trailing edge, spoken as words.
class _PrCount extends StatelessWidget {
  const _PrCount({required this.count, required this.tokens});

  final int count;
  final WorkoutTokens tokens;

  @override
  Widget build(BuildContext context) => Semantics(
    label: AppLocalizations.of(context).historyPrCount(count),
    child: ExcludeSemantics(
      child: Row(
        key: const Key('history-pr-count'),
        mainAxisSize: MainAxisSize.min,
        children: [
          AlkionIcon(AlkionGlyph.energy, size: 14, color: tokens.accentText),
          const SizedBox(width: 2),
          Text(
            '$count',
            maxLines: 1,
            softWrap: false,
            style: WorkoutType.mono(size: 12, color: tokens.accentText),
          ),
        ],
      ),
    ),
  );
}

// ── Expanded exercise blocks ──────────────────────────────────────────────────

class _ExerciseBlocks extends StatefulWidget {
  const _ExerciseBlocks({
    required this.session,
    required this.blocks,
    required this.read,
    required this.catalogMap,
    required this.sessionRepo,
    required this.units,
    required this.resumeState,
    this.onResume,
    this.onDeleted,
  });

  final HistorySessionRow session;

  /// The blocks the row last read.
  final List<ExerciseBlockData> blocks;

  /// Reads the blocks again through the row, which shows the new ones when
  /// they arrive and keeps the old ones until then, so the open workout
  /// never blanks to a skeleton.
  final Future<List<ExerciseBlockData>> Function() read;
  final Map<String, Exercise> catalogMap;
  final SessionRepository sessionRepo;
  final UnitService units;
  final SessionResumeState resumeState;
  final VoidCallback? onResume;
  final HistoryDeleted? onDeleted;

  @override
  State<_ExerciseBlocks> createState() => _ExerciseBlocksState();
}

class _ExerciseBlocksState extends State<_ExerciseBlocks> {
  /// Quiet reload through the row.
  void _reload() => unawaited(widget.read().then((_) {}, onError: (_) {}));

  /// Owed History editor writes block opening another editor anywhere; an
  /// owed delete of this session blocks editing it. Other owed work (a
  /// delete elsewhere) is retried on the way in but never blocks.
  bool _blocksEditing(({String key, String kind}) owed) =>
      _editorKinds.contains(owed.kind) ||
      owed.kind == 'history_delete' &&
          owed.key.contains(':${widget.session.id}:');

  static const _editorKinds = {'history_sets', 'catalog_history'};

  /// Owed History writes whose user may discard them after they failed for
  /// good (editor writes and session deletes).
  static const _discardableKinds = {..._editorKinds, 'history_delete'};

  /// Permanent failures already offered for discard while not blocking, so
  /// a delete failing elsewhere does not interrupt every editor open.
  static final _offered = <String>{};

  /// True while an editor is being opened: a second tap during the owed
  /// retry or the picker cannot stack a second editor.
  bool _opening = false;

  /// Before a History editor prepares anything, lands what an earlier one
  /// still owes (one closed after a failed save). An editor opened on the
  /// pre-retry revisions would conflict with a write that just landed, and
  /// a second editor beside a write still owed could make that write
  /// conflict for good. So: [open] is false (the failure is shown) while a
  /// blocking write stays owed, and [landed] says the caller must re-read.
  Future<({bool open, bool landed})> _landOwedEdits() async {
    if (UnsavedEditors.instance.owed().isEmpty) {
      return (open: true, landed: false);
    }
    final failures = await UnsavedEditors.instance.retryOwed();
    if (!mounted) return (open: false, landed: true);
    final blocking = UnsavedEditors.instance.owed().where(_blocksEditing);
    if (blocking.isNotEmpty) {
      await _showOwed({
        for (final owed in blocking)
          owed.key:
              failures[owed.key] ??
              const StoreException('unsaved_editor_input'),
      });
      if (mounted) _reload();
      return (open: false, landed: true);
    }
    // Not blocking: still offer a permanently failed one for discard, once.
    final unoffered = {
      for (final MapEntry(:key, :value) in failures.entries)
        if (historyWriteIsPermanent(value) &&
            _discardableKinds.contains(UnsavedEditors.instance.kindOf(key)) &&
            !_offered.contains(key))
          key: value,
    };
    if (unoffered.isNotEmpty) {
      _offered.addAll(unoffered.keys);
      await _showOwed(unoffered);
    }
    return (open: mounted, landed: true);
  }

  /// Shows why earlier History changes are still not saved. A History
  /// write that failed for good ([historyWriteIsPermanent]) is offered an
  /// explicit, confirmed discard that drops only those owed writes.
  Future<void> _showOwed(Map<String, Object> failures) async {
    final l = AppLocalizations.of(context);
    final error = failures.values.isEmpty
        ? const StoreException('unsaved_editor_input')
        : failures.values.first;
    final mapped = userMessage(l, error);
    final permanent = [
      for (final MapEntry(:key, :value) in failures.entries)
        if (historyWriteIsPermanent(value) &&
            _discardableKinds.contains(UnsavedEditors.instance.kindOf(key)))
          key,
    ];
    final discard = await showWDialog<bool>(
      context,
      title: l.editorSaveFailed,
      message: '${l.historyEarlierNotSaved} ${mapped.message}',
      details: mapped.details,
      actions: [
        if (permanent.isNotEmpty)
          WDialogAction(label: l.commonDiscard, value: true, destructive: true),
        WDialogAction(label: l.commonOk, value: false),
      ],
    );
    if (discard != true || !mounted) return;
    // An owed write can hold any number of sets (or a whole workout
    // delete), so the prompt names no count.
    if (!await showHistoryDiscardDialog(context)) return;
    for (final key in permanent) {
      UnsavedEditors.instance.discard(key);
    }
    if (mounted) _reload();
  }

  /// The session's workout revision as stored now: another editor, a retry
  /// or a sheet that just closed may have moved it since this card was
  /// built. Null when the session is gone.
  Future<int?> _currentRevision() async =>
      (await widget.sessionRepo.sessionById(widget.session.id))?.localRevision;

  /// Opens the per-exercise set editor, then reloads.
  Future<void> _editExercise(ExerciseBlockData block) async {
    if (_opening) return;
    _opening = true;
    try {
      await _openEditor(block);
    } finally {
      _opening = false;
    }
  }

  Future<void> _openEditor(ExerciseBlockData block) async {
    final owed = await _landOwedEdits();
    if (!owed.open || !mounted) return;
    if (owed.landed) {
      // Open on what the store holds now, not the pre-retry block.
      final blocks = await widget.read();
      if (!mounted) return;
      final id = block.sets.first.id;
      final fresh =
          blocks.where((b) => b.sets.any((s) => s.id == id)).firstOrNull ??
          blocks.where((b) => b.exerciseId == block.exerciseId).firstOrNull;
      if (fresh == null) return;
      block = fresh;
    }
    if (block.sets.first.catalog != null) {
      await showWSheet<void>(
        context,
        tall: true,
        isDismissible: false,
        enableDrag: false,
        builder: (_) => CatalogHistoryEditor(
          sessionId: widget.session.id,
          block: block,
          repository: widget.sessionRepo,
        ),
      );
      if (mounted) _reload();
      return;
    }
    // A deleted exercise's row is read-only (no tap reaches here); keep the
    // guard for a catalog that changed meanwhile.
    final exercise = widget.catalogMap[block.exerciseId];
    if (exercise == null) {
      return;
    }
    await showWSheet<void>(
      context,
      useSafeArea: false,
      builder: (_) => SetEditorSheet(
        block: block,
        exercise: exercise,
        sessionId: widget.session.id,
        sessionRepo: widget.sessionRepo,
        units: widget.units,
      ),
    );
    if (mounted) {
      _reload();
    }
  }

  /// Picks an exercise, then opens its set editor on an empty block: nothing
  /// is written until "Add set", and dismissing writes nothing.
  Future<void> _addExercise() async {
    if (_opening) return;
    _opening = true;
    try {
      await _addExerciseNow();
    } finally {
      _opening = false;
    }
  }

  Future<void> _addExerciseNow() async {
    final owed = await _landOwedEdits();
    if (!owed.open || !mounted) return;
    if (owed.landed) _reload();
    final scope = CatalogScope.maybeOf(context);
    if (scope == null) {
      await showCatalogNotIncluded(context);
      return;
    }
    // Stored catalog and custom exercises are the picker's own choices.
    final picked = await showCatalogPicker(
      context,
      state: scope,
      immediateSelection: true,
    );
    if (!mounted || picked == null || picked.isEmpty) return;
    final choice = picked.single;
    final CatalogSelectionEvidence selected;
    final String exId;
    try {
      final exercise = await scope.materialize(
        choice,
        ExerciseRepository.local(context.read<LocalDatabase>()),
        locale: Localizations.localeOf(context).languageCode,
      );
      final selection = scope.selectionFor(choice);
      if (!mounted || !scope.active) return;
      if (selection == null) {
        showWToast(context, AppLocalizations.of(context).historyNoSetupToLog);
        return;
      }
      exId = exercise.id;
      selected = selection;
    } catch (_) {
      if (mounted) {
        showWToast(
          context,
          AppLocalizations.of(context).catalogSaveFailed,
          error: true,
        );
      }
      return;
    }
    await widget.sessionRepo.preloadCatalogDependencies(selected);
    // Read after the picker: a write since this card was built moved it.
    final workoutRevision = await _currentRevision();
    if (!mounted || workoutRevision == null) return;
    final row = LoggedSet(
      id: domainUuid.v4(),
      exerciseId: exId,
      setNumber: 0,
      weightKg: 0,
      reps: 0,
      isWarmup: false,
      isTopSet: false,
      isPr: false,
      workoutRevision: workoutRevision,
      blockId: domainUuid.v4(),
      catalog: CatalogSetEvidence(selection: selected, metrics: const {}),
    );
    final block = ExerciseBlockData(
      exerciseId: exId,
      sets: [row],
      topWeight: 0,
      topReps: 0,
      isPr: false,
    );
    await showWSheet<void>(
      context,
      tall: true,
      isDismissible: false,
      enableDrag: false,
      builder: (_) => CatalogHistoryEditor(
        sessionId: widget.session.id,
        block: block,
        repository: widget.sessionRepo,
      ),
    );
    if (mounted) _reload();
  }

  Future<void> _deleteSession() async {
    final repository = widget.sessionRepo;
    final sessionId = widget.session.id;
    final revision = widget.session.localRevision;
    final onDeleted = widget.onDeleted;
    final l = AppLocalizations.of(context);
    final confirmed = await showWConfirm(
      context,
      title: l.historyDeleteSessionTitle,
      message: l.historyDeleteSessionMessage,
      confirmLabel: l.commonDelete,
      destructive: true,
    );
    if (confirmed != true) {
      return;
    }
    // The watchSessionStats stream updates the list automatically afterwards.
    try {
      if (revision == null) {
        throw const StoreException('observed_revision_required');
      }
      await deleteHistorySession(
        repository,
        sessionId,
        onDeleted: onDeleted,
        observedRevision: revision,
      );
    } catch (e) {
      // E.g. refused while the store needs recovery: nothing deleted.
      if (mounted) {
        await showWriteFailed(context, e);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final inProgress = widget.resumeState == SessionResumeState.inProgress;
    return SessionCardBody(
      blocks: widget.blocks,
      catalogMap: widget.catalogMap,
      units: widget.units,
      resumeState: widget.resumeState,
      onResume: widget.onResume,
      // The running workout is where an in-progress session is edited; a
      // History edit here would be overwritten by its next finish.
      onEditExercise: inProgress ? null : _editExercise,
      onAddExercise: _addExercise,
      onDeleteSession: _deleteSession,
    );
  }
}

/// The open workout under a [SessionCard] row: one row per exercise, then
/// the actions. Stateless and database-free. The actions render even for a
/// session with no sets, so it can still be resumed or deleted.
class SessionCardBody extends StatelessWidget {
  const SessionCardBody({
    super.key,
    required this.blocks,
    required this.catalogMap,
    required this.units,
    this.resumeState = SessionResumeState.none,
    this.onResume,
    this.onEditExercise,
    this.onAddExercise,
    this.onDeleteSession,
  });

  final List<ExerciseBlockData> blocks;
  final Map<String, Exercise> catalogMap;
  final UnitService units;
  final SessionResumeState resumeState;
  final VoidCallback? onResume;

  /// Null makes the exercise rows read-only.
  final ValueChanged<ExerciseBlockData>? onEditExercise;
  final VoidCallback? onAddExercise;
  final VoidCallback? onDeleteSession;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final l = AppLocalizations.of(context);
    final edit = onEditExercise;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final block in blocks)
          KeyedSubtree(
            key: ValueKey(block.sets.first.id),
            child: _BlockRow(
              block: block,
              catalogMap: catalogMap,
              units: units,
              // A deleted exercise reads as such and is read-only.
              onTap:
                  edit == null ||
                      block.sets.first.catalog == null &&
                          !catalogMap.containsKey(block.exerciseId)
                  ? null
                  : () => edit(block),
            ),
          ),
        if (blocks.any(
          (b) =>
              b.sets.first.catalog == null &&
              historyDisplayLoadKg(historyTopSet(b.sets), units.unit) == null,
        ))
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: FitLabel(
              l.alkionLoadUnavailable,
              maxLines: 6,
              style: WorkoutType.body(size: 12, color: tokens.faint),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 22,
            children: [
              if (resumeState != SessionResumeState.none)
                _InlineAction(
                  key: const ValueKey('history-resume'),
                  icon: AlkionGlyph.play,
                  label: l.historyResumeWorkout,
                  color: tokens.text,
                  onTap: onResume,
                ),
              if (resumeState != SessionResumeState.inProgress) ...[
                _InlineAction(
                  key: const ValueKey('history-add-exercise'),
                  icon: AlkionGlyph.add,
                  label: l.sessionAddExercise,
                  color: tokens.text,
                  onTap: onAddExercise,
                ),
                _InlineAction(
                  key: const ValueKey('history-delete-session'),
                  icon: AlkionGlyph.delete,
                  label: l.historyDeleteSession,
                  color: tokens.danger,
                  onTap: onDeleteSession,
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// An inline text action (icon + interface label) in an open workout's
/// action row, with a 48 dp target.
class _InlineAction extends StatelessWidget {
  const _InlineAction({
    super.key,
    required this.icon,
    required this.label,
    required this.color,
    this.onTap,
  });

  final AlkionGlyph icon;
  final String label;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return TextButton(
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 48),
        padding: EdgeInsets.zero,
        alignment: Alignment.centerLeft,
      ),
      onPressed: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AlkionIcon(icon, size: 16, color: color),
            const SizedBox(width: 6),
            Flexible(
              child: FitLabel(
                label,
                style: WorkoutType.body(
                  size: 12.5,
                  weight: FontWeight.w500,
                  color: color,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One exercise of an open workout: its artwork, its name and machine, and
/// its sets flowing across the line in logged order.
class _BlockRow extends StatelessWidget {
  const _BlockRow({
    required this.block,
    required this.catalogMap,
    required this.units,
    this.onTap,
  });

  final ExerciseBlockData block;
  final Map<String, Exercise> catalogMap;
  final UnitService units;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final l = AppLocalizations.of(context);
    final nameStyle = WorkoutType.body(size: 14.5, color: tokens.text);
    final catalog = block.sets.first.catalog;
    final String name;
    final String machine;
    final Widget sets;
    if (catalog != null) {
      name = catalog.selection.displayLabel;
      machine = catalog.selection.contextLabel;
      sets = _CatalogSets(sets: block.sets);
    } else {
      final exercise = catalogMap[block.exerciseId];
      name = exercise?.name ?? l.historyDeletedExercise;
      machine = '';
      sets = _TopSetLine(block: block, units: units);
    }
    return Semantics(
      button: onTap != null,
      child: _HistoryRowAction(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 9, 16, 9),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SlotThumbnail(
                  exerciseId: block.exerciseId,
                  selection: catalog?.selection,
                  width: 44,
                  height: 48,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      FitLabel.rich(
                        TextSpan(
                          children: [
                            TextSpan(text: name, style: nameStyle),
                            if (machine.isNotEmpty)
                              TextSpan(
                                text: '  $machine',
                                style: WorkoutType.body(
                                  size: 12,
                                  color: tokens.dim,
                                ),
                              ),
                          ],
                        ),
                        maxLines: 3,
                      ),
                      const SizedBox(height: 5),
                      sets,
                    ],
                  ),
                ),
                if (onTap != null) ...[
                  const SizedBox(width: 8),
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: AlkionIcon(
                      AlkionGlyph.chevronRight,
                      size: 16,
                      color: tokens.faint,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A typed exercise's sets in logged order, wrapping across the width. The
/// unit is written once when every set shares it ([catalogSharedUnit]);
/// otherwise each set keeps its full compact text. Values are the stored
/// text. A stored PR set carries the accent PR glyph.
class _CatalogSets extends StatelessWidget {
  const _CatalogSets({required this.sets});

  final List<LoggedSet> sets;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final l = AppLocalizations.of(context);
    final runs = [for (final s in sets) catalogSetRuns(s.catalog!, l)];
    final shared = catalogSharedUnit(runs);
    final valueStyle = WorkoutType.mono(size: 12.5, color: tokens.text);
    final unitStyle = WorkoutType.mono(size: 12, color: tokens.dim);
    TextStyle style(CatalogSetRunRole role) => switch (role) {
      CatalogSetRunRole.value => valueStyle,
      CatalogSetRunRole.unit => unitStyle,
      CatalogSetRunRole.separator => WorkoutType.mono(
        size: 12,
        color: tokens.faint,
      ),
    };
    Widget item(LoggedSet set, List<CatalogSetRun> setRuns) {
      final shown = shared == null ? setRuns : catalogRunsWithoutUnit(setRuns);
      final text = Text.rich(
        TextSpan(
          children: shown.isEmpty
              ? [TextSpan(text: '—', style: valueStyle)]
              : [
                  for (final run in shown)
                    TextSpan(text: run.text, style: style(run.role)),
                ],
        ),
        maxLines: 1,
        softWrap: false,
      );
      // A set too wide for the line scales down as a whole; a number is
      // never wrapped or cut.
      return FittedBox(
        fit: BoxFit.scaleDown,
        alignment: AlignmentDirectional.centerStart,
        child: !set.isWarmup && set.isPr
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  text,
                  const SizedBox(width: 3),
                  AlkionIcon(
                    AlkionGlyph.energy,
                    key: const Key('history-catalog-pr'),
                    size: 14,
                    color: tokens.accentText,
                    semanticLabel: l.historySetPr,
                  ),
                ],
              )
            : text,
      );
    }

    return Wrap(
      spacing: 14,
      runSpacing: 2,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (shared != null) Text(shared, maxLines: 1, style: unitStyle),
        for (var i = 0; i < sets.length; i++) item(sets[i], runs[i]),
      ],
    );
  }
}

/// A non-catalog exercise's selected set ([historyTopSet]): its load in the
/// display unit, or a spoken `—` when unknown, and its reps.
class _TopSetLine extends StatelessWidget {
  const _TopSetLine({required this.block, required this.units});

  final ExerciseBlockData block;
  final UnitService units;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final l = AppLocalizations.of(context);
    // History's own selection; ExerciseBlockData.topWeight stays Summary's.
    final top = historyTopSet(block.sets);
    final topKg = historyDisplayLoadKg(top, units.unit);
    final loadStyle = WorkoutType.mono(size: 12.5, color: tokens.text);
    return Row(
      children: [
        Flexible(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: RichText(
              textScaler: MediaQuery.textScalerOf(context),
              text: TextSpan(
                children: [
                  if (topKg == null)
                    TextSpan(
                      text: '—',
                      semanticsLabel: l.alkionLoadUnavailableLabel,
                      style: loadStyle,
                    )
                  else ...[
                    TextSpan(text: units.fmtWt(topKg), style: loadStyle),
                    TextSpan(
                      text: units.uLabel,
                      style: WorkoutType.mono(size: 12, color: tokens.dim),
                    ),
                  ],
                  TextSpan(
                    text: top.repsAvailable ? ' ×${top.reps}' : ' ×—',
                    semanticsLabel: top.repsAvailable
                        ? null
                        : ', ${l.alkionRepsUnavailableLabel}',
                    style: WorkoutType.mono(size: 12.5, color: tokens.faint),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (top.isPr) ...[
          const SizedBox(width: 3),
          AlkionIcon(
            AlkionGlyph.energy,
            size: 14,
            color: tokens.accentText,
            semanticLabel: l.historySetPr,
          ),
        ],
      ],
    );
  }
}

/// Read-only set evidence remains content, not an unavailable editing action.
class _HistoryRowAction extends StatelessWidget {
  const _HistoryRowAction({required this.onTap, required this.child});

  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (onTap == null) return child;
    return TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 48),
        padding: EdgeInsets.zero,
        alignment: Alignment.centerLeft,
        // Square and full width, like the workout row.
        shape: const RoundedRectangleBorder(),
      ),
      child: child,
    );
  }
}
