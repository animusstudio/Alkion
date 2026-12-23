import 'dart:math' show max;

import '../data/day_template_repository.dart'; // resolveSlot
import '../data/exercise_repository.dart';
import '../data/finished_session_store.dart';
import '../data/models.dart';
import '../store/local_store.dart';
import '../data/session_repository.dart';
import '../data/catalog_execution_repository.dart';
import '../l10n/app_localizations.dart';
import '../util/dates.dart';
import '../domain/catalog_execution.dart';
import 'active_session_controller.dart';
import 'catalog_set_defaults.dart' show sameCatalogMetrics;
import 'workout_order.dart' show tidySupersets;

// Resuming a just-finished workout: which finished session may be resumed,
// and how its live draft is rebuilt from the finish-time snapshot plus the
// rows now in the database.

/// How long after its last finish a workout stays resumable once the
/// calendar day has changed ("finished at 23:50, noticed at 00:20").
const resumeGrace = Duration(hours: 1);

/// Whether the finished session [sessionId] may be resumed at [now]: [f] is
/// its snapshot, and the session belongs to the current calendar day or was
/// finished within [resumeGrace].
///
/// The day branch uses the session's own date, not the finish time: a
/// workout re-finished just after midnight keeps its original date and must
/// not stay resumable for the whole next day. A negative difference (the
/// clock moved back) counts as within the grace period.
bool isResumable(FinishedSession? f, String sessionId, DateTime now) {
  if (f == null || f.sessionId != sessionId) {
    return false;
  }
  if (f.sessionDate == isoDate(now)) {
    return true;
  }
  return now.difference(f.finishedAt) <= resumeGrace;
}

/// The moment [f] stops being resumable: the later of the end of its
/// session's day and its grace period.
DateTime resumableUntil(FinishedSession f) {
  final day = qualifiedCalendarDate(f.sessionDate);
  final endOfGrace = f.finishedAt.add(resumeGrace);
  if (day == null) {
    return endOfGrace;
  }
  final endOfDay = DateTime(day.year, day.month, day.day + 1);
  return endOfDay.isAfter(endOfGrace) ? endOfDay : endOfGrace;
}

/// What a History card offers for its session.
enum SessionResumeState {
  /// Nothing — the usual edit/add/delete actions.
  none,

  /// "Resume workout", plus the usual actions.
  available,

  /// The session is the running (resumed) workout: only "Resume workout",
  /// which reopens it.
  inProgress,
}

/// The [SessionResumeState] of the History card for [sessionId].
/// [activeSessionId] is the running workout's `sessionId` (null for none, or
/// for a fresh workout).
SessionResumeState resumeStateFor({
  required String? activeSessionId,
  required FinishedSession? lastFinished,
  required String sessionId,
  required DateTime now,
}) {
  // Checked first: during a resumed workout the kept snapshot matches too.
  if (activeSessionId != null && activeSessionId == sessionId) {
    return SessionResumeState.inProgress;
  }
  if (isResumable(lastFinished, sessionId, now)) {
    return SessionResumeState.available;
  }
  return SessionResumeState.none;
}

/// What a tap on a History card's Resume action does, in this order.
enum ResumeTapAction { openRunning, forgetExpired, blockedByActive, resume }

/// The [ResumeTapAction] for a card in [state]; [hasActive] is whether any
/// workout is running.
///
/// `inProgress` reopens the running workout whatever [hasActive] says: that
/// running workout is the resumed one.
ResumeTapAction resumeTapAction(
  SessionResumeState state, {
  required bool hasActive,
}) => switch (state) {
  SessionResumeState.inProgress => ResumeTapAction.openRunning,
  SessionResumeState.none => ResumeTapAction.forgetExpired,
  SessionResumeState.available =>
    hasActive ? ResumeTapAction.blockedByActive : ResumeTapAction.resume,
};

/// Logged rows no snapshot set knows: one run, consecutive in `set_number`
/// order, of one block and selection context.
typedef UnmatchedRows = ({String exerciseId, List<LoggedSet> rows});

/// The evidence of a stored set as the live workout holds it: its own values,
/// and its drops apart ([_loggedDrops]).
CatalogSetEvidence? _ownValues(LoggedSet r) => r.catalog?.drops.isEmpty ?? true
    ? r.catalog
    : r.catalog!.withDrops(const []);

List<DropState> _loggedDrops(LoggedSet r) => [
  for (final metrics in r.catalog?.drops ?? const [])
    DropState(metrics: metrics, done: true),
];

/// A logged row as a done set of the live workout.
SetState loggedToSetState(LoggedSet r) => SetState(
  id: r.id,
  weightKg: r.weightKg,
  reps: r.reps,
  rir: r.isWarmup ? null : r.rir,
  isWarmup: r.isWarmup,
  done: true,
  originalWeight: r.weightEvidence?.raw,
  rawFields: Map<String, Object?>.from(r.rawFields),
  localRevision: r.localRevision,
  catalog: _ownValues(r),
  drops: _loggedDrops(r),
)..weightUnavailable = r.weightEvidence?.raw == null;

/// Merges the finish-time [source] draft with the session's logged [rows].
/// The DB is the truth for what was logged; the snapshot supplies only what
/// the DB cannot hold (planned sets, order, targets, baselines).
///
/// Keyed on set id, never on the snapshot's `done` flag:
/// - a snapshot set whose id is in [rows] → done, with the row's weight,
///   reps and RIR (a History edit wins; a set logged after a newer, lost
///   snapshot is still recognised), with the row's drops and then those
///   that were open at the finish ([_reconcileDrops]);
/// - a done snapshot set missing from [rows] → dropped (deleted in History);
/// - an undone snapshot set missing from [rows] → kept (planned);
/// - a row matching no snapshot set (added in History) → reported in
///   `unmatched`, done: the unmatched rows in `set_number` order are cut into
///   runs, a new run starting wherever the block or the selection context
///   (`compatibilityKey`) changes, so each run becomes its own block;
/// - a block left with no sets at all → dropped.
///
/// The supersets and the rounds are the snapshot's.
///
/// Every block of [source] has a catalog selection and every row catalog
/// data: no profile the app opens holds anything else (catalog send
/// follow-ups D3). A block without a selection or a row without catalog
/// data fails as `catalog_bytes_required` ([catalogBytesRequired]), as rows
/// without a qualified set number fail as `set_order_review_required`.
///
/// Pure: [source] is not modified.
({SessionDraft draft, List<UnmatchedRows> unmatched}) mergeLoggedSets(
  SessionDraft source,
  List<LoggedSet> rows,
) {
  if (rows.any((row) => row.qualifiedSetNumber == null)) {
    throw const StoreException('set_order_review_required');
  }
  if (source.blocks.any((block) => block.catalogSelection == null) ||
      rows.any((row) => row.catalog == null)) {
    throw const StoreException(catalogBytesRequired);
  }
  final copy = source.deepCopy();
  final byId = {for (final r in rows) r.id: r};
  final matched = <String>{};

  List<SetState> reconcile(BlockState block, List<SetState> sets) {
    final out = <SetState>[];
    for (final s in sets) {
      final r = byId[s.id];
      if (r != null) {
        matched.add(s.id);
        final wasDone = s.done, before = _lastLogged(s);
        s
          ..weightKg = r.weightKg
          ..originalWeight = r.weightEvidence?.raw
          ..weightUnavailable = r.weightEvidence?.raw == null
          ..weightTouched = false
          ..localRevision = r.localRevision
          ..reps = r.reps
          ..rir = s.isWarmup ? null : r.rir
          ..rawFields = Map<String, Object?>.from(r.rawFields)
          ..repsTouched = false
          ..rirTouched = false
          ..catalog = _ownValues(r)
          ..catalogTouched = false
          ..done = true;
        _reconcileDrops(block, s, r, wasDone: wasDone, before: before);
        out.add(s);
      } else if (!s.done) {
        out.add(s);
      }
    }
    return out;
  }

  for (final b in copy.blocks) {
    b.warmupSets = reconcile(b, b.warmupSets);
    b.workingSets = reconcile(b, b.workingSets);
  }

  // Rows no snapshot set knows, in set order, cut into runs of one block and
  // selection context.
  final unmatched = <UnmatchedRows>[];
  final ordered = rows.where((r) => !matched.contains(r.id)).toList()
    ..sort((a, b) => a.setNumber.compareTo(b.setNumber));
  String? previousKey;
  List<LoggedSet>? run;
  for (final row in ordered) {
    final key = '${row.blockId}:${row.catalog!.selection.compatibilityKey}';
    if (key != previousKey) {
      run = <LoggedSet>[];
      unmatched.add((exerciseId: row.exerciseId, rows: run));
      previousKey = key;
    }
    run!.add(row);
  }

  return (
    draft: SessionDraft(
      templateId: copy.templateId,
      name: copy.name,
      focus: copy.focus,
      startedAt: copy.startedAt,
      blocks: copy.blocks.where((b) => b.allSets.isNotEmpty).toList(),
      sessionId: copy.sessionId,
      sessionDate: copy.sessionDate,
      identity: copy.draftId,
      localRevision: copy.localRevision,
      setBases: copy.setBases,
      sessionDateEvidence: copy.sessionDateEvidence,
      restStart: copy.restStart,
      restTotal: copy.restTotal,
      restEndedAt: copy.restEndedAt,
      focusedSetId: copy.focusedSetId,
      rirPromptSetId: copy.rirPromptSetId,
    ),
    unmatched: unmatched,
  );
}

/// Gives [set] the drops of its stored [row], then those that were open at the
/// finish, as many as a set may hold. When the snapshot did not know the set
/// as logged ([wasDone] false), the row's drops are its first planned ones.
///
/// An open drop nobody touched is worked out again when a History edit changed
/// the part before it, in that part's unit: the live screen does so again when
/// it shows another one.
void _reconcileDrops(
  BlockState block,
  SetState set,
  LoggedSet row, {
  required bool wasDone,
  required Map<String, CatalogMetricEvidence>? before,
}) {
  final logged = _loggedDrops(row);
  final open = set.drops
      .where((drop) => !drop.done)
      .skip(wasDone ? 0 : logged.length)
      .take(maxCatalogDrops - logged.length)
      .toList();
  set.drops
    ..clear()
    ..addAll(logged)
    ..addAll(open);
  final now = _lastLogged(set)!;
  if (before == null || !sameCatalogMetrics(before, now)) {
    refillDrops(block, set, now['reported_load']?.unit ?? 'kg');
  }
}

/// The values of [set]'s last logged part: its last logged drop, else its own.
Map<String, CatalogMetricEvidence>? _lastLogged(SetState set) =>
    set.drops.where((drop) => drop.done).lastOrNull?.metrics ??
    set.catalog?.metrics;

/// Rebuilds the live draft for resuming the finished session [f] from its
/// snapshot and its current [rows] (see [mergeLoggedSets]).
///
/// - A block with nothing logged whose exercise was deleted since is dropped:
///   its planned sets were never stored and cannot reference a missing exercise.
///   A block with logged sets keeps its exercise: deleting an exercise is
///   refused while logged sets reference it.
/// - Each unmatched run becomes a block of exactly its logged rows in its
///   rows' selection context, with an exercise placeholder named after its
///   id if the exercise is gone (the fallback History shows), and a baseline
///   that ignores this session.
/// - A block without a selection or a row without catalog data fails as
///   `catalog_bytes_required` before any lookup (see [mergeLoggedSets]).
/// - The clock continues from the finish: `startedAt` is [now] minus the
///   longer of the snapshot's elapsed time and the row's [durationMin], so a
///   stale snapshot cannot roll it back.
Future<SessionDraft> restoreFinishedDraft(
  FinishedSession f,
  List<LoggedSet> rows, {
  required int? durationMin,
  required ExerciseRepository exerciseRepo,
  required SessionRepository sessionRepo,
  required DateTime now,
}) async {
  final merged = mergeLoggedSets(f.draft, rows);
  final blocks = <BlockState>[];
  for (final b in merged.draft.blocks) {
    final hasLogged = b.allSets.any((s) => s.done);
    if (!hasLogged && await exerciseRepo.byId(b.exercise.id) == null) {
      continue;
    }
    blocks.add(b);
  }

  for (final g in merged.unmatched) {
    final sourceBlock = g.rows.first.blockId == null
        ? null
        : merged.draft.blocks
              .where((b) => b.blockId == g.rows.first.blockId)
              .firstOrNull;
    final exercise =
        sourceBlock?.exercise ??
        await exerciseRepo.byId(g.exerciseId) ??
        _placeholderExercise(g.exerciseId);
    final resolved =
        sourceBlock?.resolved ??
        resolveSlot(
          Slot(exerciseId: g.exerciseId, position: blocks.length),
          exercise,
        );
    // Every unmatched row has catalog data ([mergeLoggedSets] refuses one
    // without).
    final selection = g.rows.first.catalog!.selection;
    final catalogReference = await sessionRepo.catalogLoadReference(
      selection,
      excludeSessionId: f.sessionId,
      includeLastSets: true,
    );
    final last = catalogReference.last;
    blocks.add(
      BlockState(
        blockId: g.rows.first.blockId,
        originSlotId: g.rows.first.originSlotId ?? sourceBlock?.originSlotId,
        originSlotRevision:
            g.rows.first.originSlotRevision ?? sourceBlock?.originSlotRevision,
        catalogSelection: selection,
        targetRepRange: sourceBlock != null
            ? sourceBlock.targetRepRange
            : authoredRepRangeFor(
                Slot(exerciseId: exercise.id, position: blocks.length),
                exercise,
              ),
        catalogBaselines: {
          if (catalogReference.bestMetrics?['reported_load'] case final best?)
            selection.compatibilityKey: best,
        },
        catalogLastSets: {
          if (catalogReference.lastSets.isNotEmpty)
            selection.compatibilityKey: catalogReference.lastSets,
        },
        exercise: exercise,
        resolved: resolved,
        warmupSets: [
          for (final r in g.rows)
            if (r.isWarmup) loggedToSetState(r),
        ],
        workingSets: [
          for (final r in g.rows)
            if (!r.isWarmup) loggedToSetState(r),
        ],
        expanded: true,
        bestKg: catalogReference.bestKg,
        lastTop: last == null
            ? null
            : (weight: last.weightKg, reps: last.reps, date: last.date),
      ),
    );
  }

  tidySupersets(blocks);

  final elapsed = max(f.elapsedSeconds, (durationMin ?? 0) * 60);
  final executions = CatalogExecutionRepository.local(sessionRepo.db);
  for (final block in blocks) {
    final selections = {
      for (final set in block.allSets)
        if (set.catalog != null)
          set.catalog!.selection.compatibilityKey: set.catalog!.selection,
    };
    for (final selection in selections.values) {
      for (final dependency in await executions.dependenciesForSelection(
        selection,
      )) {
        if (!block.catalogDependencies.any(
          (known) => known.operationId == dependency.operationId,
        )) {
          block.catalogDependencies.add(dependency);
        }
      }
      final key = selection.compatibilityKey;
      final needsBaseline = !block.catalogBaselines.containsKey(key);
      // Only the reference is filled, so sets appended later can prefill;
      // the stored and planned sets are never rewritten.
      final needsLastSets = !block.catalogLastSets.containsKey(key);
      if (needsBaseline || needsLastSets) {
        final reference = await sessionRepo.catalogLoadReference(
          selection,
          excludeSessionId: f.sessionId,
          includeLastSets: needsLastSets,
        );
        if (needsBaseline) {
          if (reference.bestMetrics?['reported_load'] case final best?) {
            block.catalogBaselines[key] = best;
          }
          if (reference.lastMetrics case final metrics?) {
            block.catalogLastMetrics[key] = metrics;
          }
        }
        if (needsLastSets && reference.lastSets.isNotEmpty) {
          block.catalogLastSets[key] = reference.lastSets;
        }
      }
    }
  }
  return SessionDraft(
    templateId: merged.draft.templateId,
    name: merged.draft.name,
    focus: merged.draft.focus,
    startedAt: now.subtract(Duration(seconds: elapsed)),
    blocks: blocks,
    sessionId: f.sessionId,
    sessionDate: f.sessionDate,
    identity: merged.draft.draftId,
    localRevision: merged.draft.localRevision,
    setBases: {for (final row in rows) row.id: row.localRevision ?? 0},
    sessionDateEvidence: merged.draft.sessionDateEvidence,
  );
}

/// Title and message of the discard confirm. Discarding a resumed workout is
/// not destructive — its finished session stays in History untouched — so it
/// must not warn that the logged sets will be lost.
({String title, String message}) discardDialogCopy(
  AppLocalizations l,
  SessionDraft draft,
) => draft.sessionId != null
    ? (
        title: l.sessionDiscardChangesTitle,
        message: l.sessionDiscardChangesMessage,
      )
    : (
        title: l.sessionDiscardTitle,
        // "Logged sets will be lost" only when some are; a draft that was
        // only edited (values, sets or exercises) or restored says so.
        message: draft.blocks.any((b) => b.allSets.any((s) => s.done))
            ? l.sessionDiscardMessage
            : l.sessionDiscardChangesOnlyMessage,
      );

Exercise _placeholderExercise(String id) =>
    Exercise(id: id, name: id, slug: '', compound: false, isTemplate: false);
