import 'dart:math' as math;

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
import '../units/unit_service.dart';
import '../widgets/pressable.dart';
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
import '../widgets/card.dart';
import '../widgets/fit_label.dart';
import '../widgets/pr_badge.dart';
import '../util/error_message.dart';
import '../widgets/w_dialog.dart';
import '../widgets/w_toast.dart';
import 'set_editor_sheet.dart';
import 'catalog_history_editor.dart';
import 'history_discard_dialog.dart';
import '../catalog_ui/catalog_set_format.dart';
import '../domain/catalog_execution.dart';
import '../widgets/glyph_loading.dart';

/// The History tab — sessions grouped by ISO week, expandable to per-exercise
/// top sets.
class HistoryScreen extends StatefulWidget {
  const HistoryScreen({
    super.key,
    @visibleForTesting this.sessions,
    this.onOpenProfile,
  });

  final VoidCallback? onOpenProfile;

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
  late final Stream<List<HistorySessionRow>> _statsStream =
      widget.sessions ?? _sessionRepo.watchSessionStats();

  @override
  void initState() {
    super.initState();
    _sessionRepo = SessionRepository.local(context.read<LocalDatabase>());
    _exerciseRepo = ExerciseRepository.local(context.read<LocalDatabase>());
  }

  @override
  Widget build(BuildContext context) {
    // Rebuild whenever the unit changes.
    final units = context.watch<UnitService>();
    final tokens = context.tokens;

    // Only what the cards need: the manager also notifies on every set tick
    // and rest change of a running workout.
    final (activeSessionId, lastFinished) = context
        .select<SessionManager, (String?, FinishedSession?)>(
          (m) => (m.active?.draftOrNull?.sessionId, m.lastFinished),
        );

    return StreamBuilder<List<HistorySessionRow>>(
      stream: _statsStream,
      builder: (context, sessionSnap) {
        final sessions = sessionSnap.data ?? [];

        return StreamBuilder<List<Exercise>>(
          stream: _catalogStream,
          builder: (context, catalogSnap) {
            final catalog = catalogSnap.data ?? [];
            final catalogMap = {for (final e in catalog) e.id: e};

            return _buildBody(
              context,
              tokens,
              units,
              sessions,
              catalogMap,
              activeSessionId,
              lastFinished,
              catalogLoaded: catalogSnap.hasData,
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
      now: DateTime.now(),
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
  }) {
    // Capture the app-scoped owner before an owed delete can outlive this view.
    final manager = context.read<SessionManager>();
    final l = AppLocalizations.of(context);
    // ── Header data ─────────────────────────────────────────────────────────
    final now = DateTime.now();
    final recent = historyWindow(sessions, now);

    final monthPrs = recent.fold<int>(0, (sum, s) => sum + s.prCount);
    // Exact evidence only: never the legacy tonnage, a clamp or a zero for
    // unknown sets. Null means the tile shows an explained `—`.
    final volume = historyWindowVolume(recent);
    final monthVolumeKg = switch (volume?.state) {
      null || HistoryVolumeState.none => null,
      HistoryVolumeState.empty => 0.0,
      _ => volume!.knownSum.displayKg(pounds: units.unit == Unit.lb),
    };
    final volumeNote = switch (volume?.state) {
      null || HistoryVolumeState.none => l.alkionVolumeNoEvidence,
      HistoryVolumeState.empty => null,
      _ =>
        monthVolumeKg == null ? l.alkionVolumeOutOfRange(units.uLabel) : null,
    };

    // ── Week grouping ────────────────────────────────────────────────────────
    final groups = groupByWeek<HistorySessionRow>(sessions, (r) => r.date);
    final weekKeys = groups.keys.toList()
      ..sort((a, b) => b.compareTo(a)); // newest first

    // ── Build ────────────────────────────────────────────────────────────────
    return ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        8 + MediaQuery.paddingOf(context).top,
        16,
        bottomNavInset(context),
      ),
      children: [
        // Header
        _Header(sessionCount: sessions.length, tokens: tokens),
        const SizedBox(height: 18),

        // 4-week summary
        _SummaryRow(
          sessionCount: recent.length,
          prCount: monthPrs,
          volumeDisplay: monthVolumeKg == null
              ? '—'
              : units.fmtVol(monthVolumeKg),
          volumeSemantics: monthVolumeKg == null
              ? l.alkionVolumeUnavailableLabel
              : null,
          tokens: tokens,
        ),
        const SizedBox(height: 8),
        if (volume != null && volume.known != volume.total)
          Text(
            l.plainHistoryKnownSets(volume.known, volume.total),
            style: WorkoutType.body(size: 12, color: tokens.faint),
          ),
        if (volumeNote != null)
          FitLabel(
            volumeNote,
            maxLines: 4,
            style: WorkoutType.mono(size: 12, color: tokens.faint),
          ),
        const SizedBox(height: 24),

        if (sessions.any((s) => !s.dateAvailable))
          Text(
            AppLocalizations.of(context).alkionDateWindowUnavailable(
              sessions.where((s) => !s.dateAvailable).length,
            ),
            style: WorkoutType.mono(size: 12, color: tokens.faint),
          ),
        // Empty state
        if (sessions.isEmpty)
          Center(
            child: Text(
              AppLocalizations.of(context).historyEmpty,
              style: WorkoutType.body(size: 13, color: tokens.faint),
            ),
          ),

        // Week sections
        for (final wk in weekKeys) ...[
          _WeekHeader(weekKey: wk, sessions: groups[wk]!, tokens: tokens),
          const SizedBox(height: 10),
          for (final session in groups[wk]!)
            Padding(
              key: ValueKey(session.id),
              padding: const EdgeInsets.only(bottom: 12),
              child: SessionCard(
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
          const SizedBox(height: 8),
        ],
      ],
    );
  }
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

  final int sessionCount;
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
          l.historySessionsLogged(sessionCount),
          style: WorkoutType.body(size: 14, color: tokens.dim),
        ),
      ],
    );
  }
}

// ── 4-week summary ────────────────────────────────────────────────────────────

class _SummaryRow extends StatelessWidget {
  const _SummaryRow({
    required this.sessionCount,
    required this.prCount,
    required this.volumeDisplay,
    this.volumeSemantics,
    required this.tokens,
  });

  final int sessionCount;
  final int prCount;
  final String volumeDisplay;

  /// Spoken instead of an unavailable volume's `—`.
  final String? volumeSemantics;
  final WorkoutTokens tokens;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    // (label, displayValue, intValue?, semantics?) — intValue animates via
    // CountUp when set.
    final cards = <(String, String, int?, String?)>[
      (l.historySummarySessions, '$sessionCount', sessionCount, null),
      (l.historySummaryPrs, '$prCount', prCount, null),
      (l.historySummaryVolume, volumeDisplay, null, volumeSemantics),
    ];
    // A flat band like Today's stat tiles: hairlines above and below, equal
    // sections split by 1 px rules, no boxes. Three columns are used only when
    // every label wraps at its natural size and every value stays readable;
    // otherwise the sections stack (rules between) at natural height.
    return LayoutBuilder(
      builder: (context, box) {
        final labelLines = _summaryRowLabelLines(context, box.maxWidth, [
          for (final c in cards) (l.historySummarySuffix(c.$1), c.$2),
        ]);
        final stacked = labelLines == null;
        final sections = [
          for (var i = 0; i < cards.length; i++)
            _SummarySection(
              key: ValueKey('history-summary-$i'),
              label: l.historySummarySuffix(cards[i].$1),
              value: cards[i].$2,
              intValue: cards[i].$3,
              semanticsLabel: cards[i].$4,
              tokens: tokens,
              stacked: stacked,
              labelLines: labelLines ?? 1,
            ),
        ];
        Widget rule({required bool vertical}) => ColoredBox(
          color: tokens.line,
          child: SizedBox(
            width: vertical ? 1 : null,
            height: vertical ? null : 1,
          ),
        );
        return DecoratedBox(
          key: const ValueKey('history-summary-band'),
          decoration: BoxDecoration(
            border: Border.symmetric(
              horizontal: BorderSide(color: tokens.line),
            ),
          ),
          child: stacked
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < sections.length; i++) ...[
                      if (i > 0) rule(vertical: false),
                      sections[i],
                    ],
                  ],
                )
              : IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < sections.length; i++) ...[
                        if (i > 0) rule(vertical: true),
                        Expanded(child: sections[i]),
                      ],
                    ],
                  ),
                ),
        );
      },
    );
  }
}

const double _summarySectionPad = 6;

/// Smallest effective value size (sp) a three-column band may shrink to.
const double _summaryMinValueSp = 18;

/// Most lines a label may wrap into in the three-column band: "Workouts ·
/// last 4 weeks" needs three in narrower columns.
const int _summaryMaxLabelLines = 3;

TextStyle _summaryValueStyle(WorkoutTokens tokens) =>
    WorkoutType.mono(size: 22, weight: FontWeight.w400, color: tokens.text);

TextStyle _summaryLabelStyle(WorkoutTokens tokens) =>
    WorkoutType.mono(size: 12, color: tokens.faint, letterSpacing: 0.07 * 9.5);

TextPainter _summaryPainter(
  BuildContext context,
  String text,
  TextStyle style,
) {
  return TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
  );
}

/// The label lines three equal columns reserve for [items] (label, value),
/// or null when they do not hold them legibly: each label must wrap into at
/// most [_summaryMaxLabelLines] lines at full size without breaking a word,
/// and each value needs no more shrinking than [_summaryMinValueSp] allows.
/// Every column reserves the lines of the longest label, at least two.
int? _summaryRowLabelLines(
  BuildContext context,
  double maxWidth,
  List<(String, String)> items,
) {
  final tokens = context.tokens;
  final inner = (maxWidth - 2) / 3 - 2 * _summarySectionPad;
  final scaler = MediaQuery.textScalerOf(context);
  final neededFit = math.min(1.0, _summaryMinValueSp / scaler.scale(22));
  var fits = true;
  var lines = 2;
  for (final (label, value) in items) {
    for (final word in label.split(' ')) {
      final p = _summaryPainter(context, word, _summaryLabelStyle(tokens))
        ..layout();
      if (p.width > inner + 0.01) fits = false;
      p.dispose();
    }
    final wrapped = _summaryPainter(context, label, _summaryLabelStyle(tokens))
      ..maxLines = _summaryMaxLabelLines
      ..layout(maxWidth: inner);
    if (wrapped.didExceedMaxLines) fits = false;
    lines = math.max(lines, wrapped.computeLineMetrics().length);
    wrapped.dispose();
    final v = _summaryPainter(context, value, _summaryValueStyle(tokens))
      ..maxLines = 1
      ..layout();
    if (inner < v.width * neededFit - 0.01) fits = false;
    v.dispose();
  }
  return fits ? lines : null;
}

/// One section of the 4-week band. In the three-column row the value box and
/// the label box have fixed heights (one value line, [labelLines] label
/// lines, at the current text scale), so every section is the same height
/// whatever the locale or value length. Stacked, a section is compact and natural-height:
/// value and label on one line when they fit, else the label under the value.
class _SummarySection extends StatelessWidget {
  const _SummarySection({
    super.key,
    required this.label,
    required this.value,
    required this.tokens,
    required this.stacked,
    this.intValue,
    this.semanticsLabel,
    this.labelLines = 2,
  });

  /// Label lines the three-column row reserves (the same in every section).
  final int labelLines;

  /// The whole label, suffix included.
  final String label;
  final String value;
  final int? intValue;
  final String? semanticsLabel;
  final WorkoutTokens tokens;
  final bool stacked;

  @override
  Widget build(BuildContext context) {
    final intValue = this.intValue;
    if (intValue != null) {
      return CountUp(value: intValue, builder: (v) => _build(context, '$v'));
    }
    return _build(context, value);
  }

  static double _lineHeight(BuildContext context, TextStyle style) {
    final painter = _summaryPainter(context, 'Ag', style)
      ..maxLines = 1
      ..layout();
    final height = painter.height;
    painter.dispose();
    return height;
  }

  Widget _build(BuildContext context, String value) {
    final valueStyle = _summaryValueStyle(tokens);
    final labelStyle = _summaryLabelStyle(tokens);
    Widget valueText() => Text(
      value,
      semanticsLabel: semanticsLabel,
      maxLines: 1,
      softWrap: false,
      style: valueStyle,
    );
    Widget fittedValue() => SizedBox(
      height: _lineHeight(context, valueStyle),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: valueText(),
      ),
    );
    final Widget body;
    if (stacked) {
      body = LayoutBuilder(
        builder: (context, box) {
          final v = _summaryPainter(context, value, valueStyle)
            ..maxLines = 1
            ..layout();
          final l = _summaryPainter(context, label, labelStyle)
            ..maxLines = 1
            ..layout();
          final sideBySide = v.width + 12 + l.width <= box.maxWidth;
          v.dispose();
          l.dispose();
          return sideBySide
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    valueText(),
                    const SizedBox(width: 12),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        softWrap: false,
                        style: labelStyle,
                      ),
                    ),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    fittedValue(),
                    FitLabel(label, maxLines: 2, style: labelStyle),
                  ],
                );
        },
      );
    } else {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          fittedValue(),
          const SizedBox(height: 6),
          SizedBox(
            height: _lineHeight(context, labelStyle) * labelLines,
            width: double.infinity,
            child: Align(
              alignment: Alignment.topLeft,
              child: FitLabel(label, maxLines: labelLines, style: labelStyle),
            ),
          ),
        ],
      );
    }
    return MergeSemantics(
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: _summarySectionPad,
          vertical: stacked ? 8 : 12,
        ),
        child: body,
      ),
    );
  }
}

// ── Week header ───────────────────────────────────────────────────────────────

class _WeekHeader extends StatelessWidget {
  const _WeekHeader({
    required this.weekKey,
    required this.sessions,
    required this.tokens,
  });

  final String weekKey;
  final List<HistorySessionRow> sessions;
  final WorkoutTokens tokens;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final prs = sessions.fold<int>(0, (sum, s) => sum + s.prCount);
    final countLabel =
        l.historyWeekSessions(sessions.length) +
        (prs > 0 ? l.sessionPrCount(prs) : '');
    final weekLabel = weekKey == unavailableCalendarBucket
        ? l.plainTodayNoDate
        : l.historyWeekOf(
            fmtDate(
              weekKey,
              Localizations.localeOf(context).toLanguageTag(),
            ).toUpperCase(),
          );
    final weekStyle = WorkoutType.body(
      size: 12,
      weight: FontWeight.w500,
      color: tokens.faint,
      letterSpacing: 0.08 * 11,
    );
    final countStyle = WorkoutType.body(size: 12, color: tokens.dim);

    return Padding(
      padding: const EdgeInsets.only(left: 2, right: 2),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final scaler = MediaQuery.textScalerOf(context);
          final direction = Directionality.of(context);
          double widthOf(String text, TextStyle style) {
            final painter = TextPainter(
              text: TextSpan(text: text, style: style),
              textDirection: direction,
              textScaler: scaler,
              maxLines: 1,
            )..layout();
            final width = painter.width;
            painter.dispose();
            return width;
          }

          // Side by side when both fit with a 12 dp gap; otherwise the count
          // drops to its own line instead of colliding with the week.
          final sideBySide =
              widthOf(weekLabel, weekStyle) +
                  12 +
                  widthOf(countLabel, countStyle) <=
              constraints.maxWidth;
          if (sideBySide) {
            return Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(weekLabel, maxLines: 1, style: weekStyle),
                Text(countLabel, maxLines: 1, style: countStyle),
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              FitLabel(weekLabel, style: weekStyle, maxLines: 2),
              const SizedBox(height: 2),
              FitLabel(countLabel, style: countStyle, maxLines: 2),
            ],
          );
        },
      ),
    );
  }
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

    // Parse split_label into name + focus parts.
    final label = session.splitLabel ?? '';
    final dotIdx = label.indexOf(' · ');
    final labelName = dotIdx >= 0 ? label.substring(0, dotIdx) : label;
    final labelFocus = dotIdx >= 0 ? label.substring(dotIdx + 3) : null;
    final coverageLine = _coverageLine(l, session.volumeEvidence);

    return PressableScale(
      child: WCard(
        padding: EdgeInsets.zero,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.radius),
          child: Column(
            children: [
              // ── Tappable header ──────────────────────────────────────────────
              TextButton(
                key: ValueKey('history-expand-${session.id}'),
                style: TextButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  padding: EdgeInsets.zero,
                  alignment: Alignment.centerLeft,
                  overlayColor: tokens.focus.withValues(alpha: .16),
                ),
                onPressed: () => setState(() => _expanded = !_expanded),

                child: Semantics(
                  expanded: _expanded,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 13,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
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
                                        weight: FontWeight.w400,
                                        color: tokens.text,
                                        letterSpacing: 0,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      monthLabel.toUpperCase(),
                                      maxLines: 1,
                                      softWrap: false,
                                      style: WorkoutType.mono(
                                        size: 12,
                                        color: tokens.faint,
                                        letterSpacing: 0.04 * 9.5,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),

                            // Vertical divider
                            Container(
                              width: 1,
                              height: 44,
                              color: tokens.line,
                              margin: const EdgeInsets.symmetric(
                                horizontal: 13,
                              ),
                            ),

                            // Middle: split label + meta row
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  // Split label
                                  if (label.isEmpty)
                                    Text(
                                      '—',
                                      style: WorkoutType.body(
                                        size: 14.5,
                                        weight: FontWeight.w500,
                                        color: tokens.text,
                                      ),
                                    )
                                  else
                                    FitLabel.rich(
                                      TextSpan(
                                        children: [
                                          TextSpan(
                                            text: labelName,
                                            style: WorkoutType.body(
                                              size: 14.5,
                                              weight: FontWeight.w500,
                                              color: tokens.text,
                                            ),
                                          ),
                                          if (labelFocus != null)
                                            TextSpan(
                                              text: ' · $labelFocus',
                                              style: WorkoutType.body(
                                                size: 14.5,
                                                weight: FontWeight.w500,
                                                color: tokens.faint,
                                              ),
                                            ),
                                        ],
                                      ),
                                      maxLines: 2,
                                    ),
                                  const SizedBox(height: 4),
                                  if (!session.dateAvailable)
                                    Text(
                                      l.plainTodayNoDate,
                                      style: WorkoutType.body(
                                        size: 12,
                                        color: tokens.faint,
                                      ),
                                    ),
                                  if (session.orderUncertain)
                                    Text(
                                      l.alkionOrderUncertain,
                                      style: WorkoutType.body(
                                        size: 12,
                                        color: tokens.faint,
                                      ),
                                    ),
                                  // Meta — wraps to a second line instead of running
                                  // under the PR badge at large text.
                                  Wrap(
                                    spacing: 12,
                                    runSpacing: 2,
                                    children: [
                                      Text(
                                        AppLocalizations.of(
                                          context,
                                        ).historyExerciseCountShort(
                                          session.exerciseCount,
                                        ),
                                        style: WorkoutType.mono(
                                          size: 12,
                                          color: tokens.faint,
                                        ),
                                      ),
                                      if (session.durationMin
                                          case final minutes?)
                                        Text(
                                          l.plainHistoryDurationMinutes(
                                            minutes,
                                          ),
                                          style: WorkoutType.mono(
                                            size: 12,
                                            color: tokens.faint,
                                          ),
                                        ),
                                      // Undated: the "No date" line above
                                      // says it, never the raw string.
                                      if (session.dateAvailable)
                                        Text(
                                          localizedDaysAgo(l, session.date),
                                          style: WorkoutType.mono(
                                            size: 12,
                                            color: tokens.faint,
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),

                            // PR badge (if any)
                            if (session.prCount > 0) ...[
                              const SizedBox(width: 8),
                              const PRBadge(small: true),
                            ],

                            // Chevron
                            const SizedBox(width: 8),
                            AnimatedRotation(
                              turns: _expanded
                                  ? (Directionality.of(context) ==
                                            TextDirection.rtl
                                        ? -0.25
                                        : 0.25)
                                  : 0,
                              duration: Motion.of(
                                context,
                                const Duration(milliseconds: 150),
                              ),
                              child: AlkionIcon(
                                AlkionGlyph.chevronRight,
                                size: 16,
                                color: tokens.faint,
                              ),
                            ),
                          ],
                        ),
                        // Its own full-width row: the header's middle column
                        // is too narrow at large text to show the count whole.
                        if (coverageLine != null) ...[
                          const SizedBox(height: 8),
                          FitLabel(
                            coverageLine,
                            maxLines: 2,
                            style: WorkoutType.body(
                              size: 12,
                              color: tokens.faint,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),

              if (_expanded)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: AnimusWorkoutSendPanel(
                    key: ValueKey('animus-send-${session.id}'),
                    sessionId: session.id,
                    onOpenProfile: widget.onOpenProfile,
                  ),
                ),

              // ── Expanded exercise blocks ──────────────────────────────────────
              AnimatedSize(
                duration: Motion.of(context, Motion.base),
                curve: Motion.curve,
                alignment: Alignment.topCenter,
                child: _expanded
                    ? _ExerciseBlocks(
                        session: widget.session,
                        catalogMap: widget.catalogMap,
                        catalogLoaded: widget.catalogLoaded,
                        sessionRepo: widget.sessionRepo,
                        units: widget.units,
                        resumeState: widget.resumeState,
                        onResume: widget.onResume,
                        onDeleted: widget.onDeleted,
                      )
                    : const SizedBox(width: double.infinity),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A card's History coverage line: a partial session names its known count;
/// a session with no known evidence, or none at all, says so; a full or empty
/// one shows nothing.
String? _coverageLine(AppLocalizations l, HistoryVolumeEvidence? evidence) =>
    switch (evidence?.state) {
      null || HistoryVolumeState.none => l.alkionVolumeNoEvidence,
      HistoryVolumeState.partial => l.plainHistoryKnownSets(
        evidence!.known,
        evidence.total,
      ),
      _ => null,
    };

// ── Expanded exercise blocks ──────────────────────────────────────────────────

class _ExerciseBlocks extends StatefulWidget {
  const _ExerciseBlocks({
    required this.session,
    required this.catalogMap,
    required this.sessionRepo,
    required this.units,
    required this.resumeState,
    this.onResume,
    this.onDeleted,
    this.catalogLoaded = true,
  });

  final HistorySessionRow session;
  final Map<String, Exercise> catalogMap;
  final bool catalogLoaded;
  final SessionRepository sessionRepo;
  final UnitService units;
  final SessionResumeState resumeState;
  final VoidCallback? onResume;
  final HistoryDeleted? onDeleted;

  @override
  State<_ExerciseBlocks> createState() => _ExerciseBlocksState();
}

class _ExerciseBlocksState extends State<_ExerciseBlocks> {
  late Future<List<ExerciseBlockData>> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  @override
  void didUpdateWidget(covariant _ExerciseBlocks oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Every watchSessionStats emission follows a commit on sessions/sets and
    // builds NEW row objects (reListenable does not dedupe), so a new object
    // means this session's sets may have changed — including RIR or warm-up
    // changes no aggregate reflects, like a resumed workout finished again.
    if (!identical(oldWidget.session, widget.session)) {
      _future = _load();
    }
  }

  Future<List<ExerciseBlockData>> _load() => widget.sessionRepo
      .setsForSession(widget.session.id)
      .then(groupSetsIntoBlocks);

  /// Quiet reload: the FutureBuilder keeps showing the previous blocks until
  /// the new ones arrive, so the card never blanks to a spinner or replays
  /// its Reveal rows.
  ///
  /// A block body, not an arrow: setState must not be handed a closure that
  /// returns the new Future (a debug assertion after the set editor closes).
  void _reload() => setState(() {
    _future = _load();
  });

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
      final blocks = await _load();
      if (!mounted) return;
      setState(() {
        _future = Future.value(blocks);
      });
      final id = block.sets.first.id;
      final fresh =
          blocks.where((b) => b.sets.any((s) => s.id == id)).firstOrNull ??
          blocks.where((b) => b.exerciseId == block.exerciseId).firstOrNull;
      if (fresh == null) return;
      block = fresh;
    }
    if (block.sets.first.catalog != null) {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        isDismissible: false,
        enableDrag: false,
        useSafeArea: true,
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
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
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
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      isDismissible: false,
      enableDrag: false,
      useSafeArea: true,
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
    final tokens = context.tokens;
    return FutureBuilder<List<ExerciseBlockData>>(
      future: _future,
      builder: (context, snap) {
        final blocks = snap.data;
        final inProgress = widget.resumeState == SessionResumeState.inProgress;
        // Skeleton only for the very first load; a reload keeps the old data.
        return GlyphReveal.builder(
          // Until the catalog resolves an exercise cannot be told from a
          // deleted one, so the rows stay a skeleton.
          loading:
              !widget.catalogLoaded ||
              blocks == null && snap.connectionState == ConnectionState.waiting,
          cover: tokens.surface,
          // Two exercise blocks: a name line over its set line.
          skeleton: Padding(
            key: const Key('history-session-loading'),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: GlyphSkeleton.blocks(const [
              GlyphBlock(14, widthFactor: .5),
              GlyphBlock(12, widthFactor: .8, gap: 8),
              GlyphBlock(14, widthFactor: .42, gap: 16),
              GlyphBlock(12, widthFactor: .7, gap: 8),
            ]),
          ),
          builder: (context) => SessionCardBody(
            blocks: blocks ?? const [],
            catalogMap: widget.catalogMap,
            units: widget.units,
            resumeState: widget.resumeState,
            onResume: widget.onResume,
            // The running workout is where an in-progress session is edited; a
            // History edit here would be overwritten by its next finish.
            onEditExercise: inProgress ? null : _editExercise,
            onAddExercise: _addExercise,
            onDeleteSession: _deleteSession,
          ),
        );
      },
    );
  }
}

/// The expanded body of a [SessionCard]: the per-exercise rows plus the
/// footer actions. Stateless and database-free. The footer renders even for a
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
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Column(
        children: [
          Divider(color: tokens.line, height: 1, thickness: 1),
          const SizedBox(height: 8),
          for (final block in blocks)
            Reveal(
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
            SizedBox(
              width: double.infinity,
              child: FitLabel(
                l.alkionLoadUnavailable,
                maxLines: 6,
                style: WorkoutType.body(size: 12, color: tokens.faint),
              ),
            ),
          const SizedBox(height: 6),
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
            const SizedBox(height: 8),
            Divider(color: tokens.line, height: 1, thickness: 1),
            const SizedBox(height: 8),
            _InlineAction(
              key: const ValueKey('history-delete-session'),
              icon: AlkionGlyph.delete,
              label: l.historyDeleteSession,
              color: tokens.danger,
              onTap: onDeleteSession,
              verticalPadding: 0,
            ),
          ],
        ],
      ),
    );
  }
}

/// A centred inline text action (icon + interface label) in the card footer.
class _InlineAction extends StatelessWidget {
  const _InlineAction({
    super.key,
    required this.icon,
    required this.label,
    required this.color,
    this.onTap,
    this.verticalPadding = 6,
  });

  final AlkionGlyph icon;
  final String label;
  final Color color;
  final VoidCallback? onTap;
  final double verticalPadding;

  @override
  Widget build(BuildContext context) {
    return TextButton(
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 48),
        padding: EdgeInsets.zero,
        alignment: Alignment.centerLeft,
        overlayColor: context.tokens.focus.withValues(alpha: .16),
      ),
      onPressed: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Center(
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: verticalPadding),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                AlkionIcon(icon, size: 16, color: color),
                const SizedBox(width: 6),
                Flexible(
                  child: FitLabel(
                    label,
                    style: WorkoutType.body(
                      size: 12,
                      weight: FontWeight.w500,
                      color: color,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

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
    if (block.sets.first.catalog case final evidence?) {
      return Semantics(
        button: onTap != null,
        child: _HistoryRowAction(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // The stored catalog PR (its derived result, read only)
                  // takes the legacy row's PR glyph.
                  Row(
                    children: [
                      Expanded(
                        child: FitLabel(
                          evidence.selection.displayLabel,
                          maxLines: 3,
                          style: WorkoutType.body(size: 14, color: tokens.text),
                        ),
                      ),
                      if (block.sets.any((s) => !s.isWarmup && s.isPr)) ...[
                        const SizedBox(width: 8),
                        AlkionIcon(
                          AlkionGlyph.energy,
                          key: const Key('history-catalog-pr'),
                          size: 16,
                          color: tokens.accentText,
                        ),
                      ],
                    ],
                  ),
                  if (evidence.selection.contextLabel.isNotEmpty)
                    Text(
                      evidence.selection.contextLabel,
                      style: WorkoutType.body(size: 12, color: tokens.dim),
                    ),
                  const SizedBox(height: 8),
                  for (final set in block.sets)
                    CatalogSetText(
                      set.catalog!,
                      size: 12.5,
                      weight: FontWeight.w400,
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    final exercise = catalogMap[block.exerciseId];
    final isCompound = exercise?.compound ?? false;
    final name = exercise?.name ?? l.historyDeletedExercise;
    final dotColor = isCompound ? tokens.accentText : tokens.lineStrong;
    // History's own selection; ExerciseBlockData.topWeight stays Summary's.
    final top = historyTopSet(block.sets);
    final topKg = historyDisplayLoadKg(top, units.unit);
    final loadStyle = WorkoutType.mono(
      size: 12.5,
      weight: FontWeight.w400,
      color: tokens.text,
    );

    return Semantics(
      button: onTap != null,
      child: _HistoryRowAction(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: dotColor,
                        borderRadius: BorderRadius.circular(AppRadius.pill),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FitLabel(
                        name,
                        maxLines: 2,
                        style: WorkoutType.body(
                          size: 14,
                          weight: FontWeight.w500,
                          color: tokens.text,
                        ),
                      ),
                    ),
                    if (top.isPr) ...[
                      const SizedBox(width: 8),
                      AlkionIcon(
                        AlkionGlyph.energy,
                        size: 16,
                        color: tokens.accentText,
                      ),
                    ],
                    if (onTap != null) ...[
                      const SizedBox(width: 8),
                      AlkionIcon(
                        AlkionGlyph.chevronRight,
                        size: 16,
                        color: tokens.dim,
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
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
                            TextSpan(
                              text: units.fmtWt(topKg),
                              style: loadStyle,
                            ),
                            TextSpan(
                              text: units.uLabel,
                              style: WorkoutType.mono(
                                size: 12,
                                color: tokens.faint,
                              ),
                            ),
                          ],
                          TextSpan(
                            text: top.repsAvailable ? ' ×${top.reps}' : ' ×—',
                            semanticsLabel: top.repsAvailable
                                ? null
                                : ', ${l.alkionRepsUnavailableLabel}',
                            style: WorkoutType.mono(
                              size: 12.5,
                              color: tokens.faint,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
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
        overlayColor: context.tokens.focus.withValues(alpha: .16),
      ),
      child: child,
    );
  }
}
