import 'dart:async';

import 'package:flutter/foundation.dart' show setEquals;

import '../catalog/catalog.dart';
import '../domain/catalog_execution.dart';
import '../store/local_store.dart';
import '../util/calendar_keys.dart';
import 'body_workload.dart' show WorkloadAvailability;
import 'body_workload_projection.dart'
    show recordedMuscleResolutions, requireWorkloadToken;
import 'catalog_execution_repository.dart';
import 'models.dart' show hasQualifiedCalendarDay;
import 're_listenable.dart';

// Read-only working-set evidence for Progress (Overview and Muscles).
//
// One bounded read per window: the profile's non-deleted sets that carry
// catalog set evidence, in non-deleted sessions whose calendar day falls in
// the window. Nothing is written, cached in the store or stored as an
// aggregate. Sets without catalog evidence are never read, so they can never
// become progress rows. Bucketing lives in `progress_weeks.dart`.

/// The longest Progress period: the widest window ever read.
const progressMaxWeeks = 52;

/// The window Progress reads until a period longer than it is chosen.
const progressReadWeeks = 26;

/// Which muscle profile a saved set is counted with.
///
/// [recorded] is the profile pinned when the set was logged (what the
/// workout summary shows); [current] is the installed catalog's assessment of
/// the same execution, unavailable when no current bundle is given or the
/// execution changed.
enum ProgressMuscleSource { recorded, current }

/// Why a catalog-backed set in the window is not a progress row.
enum ProgressExclusion {
  /// A warm-up set (`is_warmup` 1).
  warmup,

  /// The set's warm-up flag is not 0/1 evidence, so it is neither counted as
  /// working nor as warm-up.
  unknownKind,

  /// The stored catalog set evidence could not be decoded.
  unreadableEvidence,
}

/// The Monday (ISO week start) of a qualified calendar [day], as `yyyy-MM-dd`.
///
/// Calendar arithmetic only (UTC dates), so no DST change can move a day into
/// another week. Throws [FormatException] for an unqualified day.
String progressWeekStart(String day) {
  if (!hasQualifiedCalendarDay(day)) {
    throw const FormatException('Qualified calendar day required');
  }
  final date = _utcDay(day);
  return isoDate(date.subtract(Duration(days: date.weekday - 1)));
}

/// [weekStart] moved by [weeks] whole weeks (negative moves back).
String progressAddWeeks(String weekStart, int weeks) =>
    progressAddDays(weekStart, 7 * weeks);

/// The calendar day [days] days after [day] (negative is before it).
String progressAddDays(String day, int days) =>
    isoDate(_utcDay(day).add(Duration(days: days)));

/// Calendar days from [day] to [today] (both `yyyy-MM-dd`), negative for a
/// day after it. Counted on UTC dates, so a daylight saving change between
/// them never drops or adds a day.
int progressDaysBetween(String day, String today) =>
    _utcDay(today).difference(_utcDay(day)).inDays;

DateTime _utcDay(String day) {
  final parts = day.split('-').map(int.parse).toList();
  return DateTime.utc(parts[0], parts[1], parts[2]);
}

/// A run of whole ISO weeks (Monday start), oldest first, ending with the week
/// that contains "today". Days outside it are not read.
final class ProgressWindow {
  ProgressWindow._(this.firstWeek, this.weekCount);

  /// The [weeks] weeks ending with the week containing [today]'s local
  /// calendar day. Pass one mount-time `DateTime.now()`, as Today does for its
  /// week boundary, so the window does not move while a screen is open.
  factory ProgressWindow.ending(
    DateTime today, {
    int weeks = progressReadWeeks,
  }) {
    if (weeks < 1) throw ArgumentError.value(weeks, 'weeks');
    final current = progressWeekStart(
      isoDate(DateTime(today.year, today.month, today.day)),
    );
    return ProgressWindow._(progressAddWeeks(current, 1 - weeks), weeks);
  }

  /// The [weeks] weeks ending with this window's newest week, so a wider
  /// read never moves the week the screen ends on.
  ProgressWindow widened(int weeks) {
    if (weeks < 1) throw ArgumentError.value(weeks, 'weeks');
    return ProgressWindow._(progressAddWeeks(lastWeek, 1 - weeks), weeks);
  }

  /// Monday of the oldest week, `yyyy-MM-dd`.
  final String firstWeek;
  final int weekCount;

  /// Monday after the newest week: the exclusive end of the read.
  String get endExclusive => progressAddWeeks(firstWeek, weekCount);

  /// Monday of the newest week (the one containing today).
  String get lastWeek => progressAddWeeks(firstWeek, weekCount - 1);

  /// Every week start, oldest first.
  List<String> get weekStarts => [
    for (var i = 0; i < weekCount; i++) progressAddWeeks(firstWeek, i),
  ];

  /// The newest [weeks] week starts, oldest first. Throws [RangeError] when
  /// [weeks] is not within 1..[weekCount].
  List<String> lastWeeks(int weeks) {
    RangeError.checkValueInInterval(weeks, 1, weekCount, 'weeks');
    return weekStarts.sublist(weekCount - weeks);
  }

  bool contains(String day) =>
      day.compareTo(firstWeek) >= 0 && day.compareTo(endExclusive) < 0;

  @override
  bool operator ==(Object other) =>
      other is ProgressWindow &&
      other.firstWeek == firstWeek &&
      other.weekCount == weekCount;
  @override
  int get hashCode => Object.hash(firstWeek, weekCount);
}

/// One working set with catalog evidence on a qualified calendar day: the
/// unit every Progress count is made of.
final class ProgressSetRow {
  ProgressSetRow({
    required this.day,
    required this.sessionId,
    required this.setId,
    required this.exerciseId,
    required this.selection,
  }) : weekStart = progressWeekStart(day),
       muscleKey = selection.muscleResolutionKey;

  /// The session's qualified calendar day, `yyyy-MM-dd`.
  final String day;

  /// Monday of [day]'s ISO week.
  final String weekStart;
  final String sessionId;

  /// The physical set id: counted once per region however often it is seen.
  final String setId;
  final String exerciseId;

  /// The selection recorded in the set's own catalog evidence.
  final CatalogSelectionEvidence selection;

  /// Key into [ProgressSetsSnapshot.resolutions].
  final String muscleKey;

  String? get familyId => selection.familyId;
  String? get variantId => selection.variantId;

  /// The tracking context (setup) the set was logged in.
  String get contextId => selection.contextId;

  /// Physical comparability of the setup; one trend line per key (D4).
  String get setupKey => selection.setupKey;

  /// Measurement profile key, e.g. `load_reps`.
  String get measurementProfile => selection.profile.key;
}

/// A catalog-backed set on a qualified day that is not a progress row.
final class ProgressExcludedSet {
  ProgressExcludedSet({
    required this.day,
    required this.sessionId,
    required this.setId,
    required this.reason,
  }) : weekStart = progressWeekStart(day);
  final String day, weekStart, sessionId, setId;
  final ProgressExclusion reason;
}

/// Parses raw rows of [progressSetsSql] (or equivalent maps with `id`,
/// `session_id`, `exercise_id`, `is_warmup`, `catalog_set_bytes` and `date`).
///
/// Rows without catalog evidence are dropped (never progress rows, A9). Rows
/// whose date is not a qualified calendar day are dropped too: they cannot be
/// placed in a week and are counted per session by [countUnqualifiedSessions].
/// Warm-ups, unknown warm-up flags and evidence that cannot be decoded or
/// resolved become [ProgressExcludedSet]s. [catalog] decodes the evidence;
/// resolve it over [raw] first.
({List<ProgressSetRow> rows, List<ProgressExcludedSet> excluded})
parseProgressSetRows(
  Iterable<Map<String, dynamic>> raw, {
  CatalogSetResolver? catalog,
}) {
  final reads = catalog ?? CatalogSetResolver.preResolved();
  final rows = <ProgressSetRow>[];
  final excluded = <ProgressExcludedSet>[];
  for (final row in raw) {
    final bytes = row['catalog_set_bytes'];
    final date = row['date'];
    if (bytes == null || date is! String || !hasQualifiedCalendarDay(date)) {
      continue;
    }
    final setId = row['id'] as String, sessionId = row['session_id'] as String;
    ProgressExcludedSet exclude(ProgressExclusion reason) =>
        ProgressExcludedSet(
          day: date,
          sessionId: sessionId,
          setId: setId,
          reason: reason,
        );
    final warmup = row['is_warmup'];
    if (warmup is! int) {
      excluded.add(exclude(ProgressExclusion.unknownKind));
      continue;
    }
    if (warmup != 0) {
      excluded.add(exclude(ProgressExclusion.warmup));
      continue;
    }
    final CatalogSetEvidence evidence;
    try {
      evidence = reads.decode(bytes);
    } catch (_) {
      excluded.add(exclude(ProgressExclusion.unreadableEvidence));
      continue;
    }
    rows.add(
      ProgressSetRow(
        day: date,
        sessionId: sessionId,
        setId: setId,
        exerciseId: row['exercise_id'] as String,
        selection: evidence.selection,
      ),
    );
  }
  return (rows: rows, excluded: excluded);
}

/// Rows the read and watch paths handle in one event-loop turn: the
/// synchronous evidence parse and decode yield between runs of this many
/// rows, so a long window never holds the UI isolate for the whole read
/// (A13).
const progressRowsPerTurn = 128;

/// Lets queued work (timers, input, frames) run before the next run of rows.
Future<void> _nextTurn() => Future<void>.delayed(Duration.zero);

/// [CatalogSetResolver.resolve] over the evidence of [raw], [progressRowsPerTurn]
/// rows per turn.
Future<void> _resolveInTurns(
  CatalogSetResolver catalog,
  List<Map<String, dynamic>> raw,
) async {
  for (var i = 0; i < raw.length; i += progressRowsPerTurn) {
    if (i > 0) await _nextTurn();
    await catalog.resolve(
      raw
          .skip(i)
          .take(progressRowsPerTurn)
          .map((row) => row['catalog_set_bytes']),
    );
  }
}

/// [parseProgressSetRows] in runs of [progressRowsPerTurn] rows with a turn
/// of the event loop between them: the same rows in the same order.
Future<({List<ProgressSetRow> rows, List<ProgressExcludedSet> excluded})>
_parseInTurns(
  List<Map<String, dynamic>> raw,
  CatalogSetResolver catalog,
) async {
  final rows = <ProgressSetRow>[];
  final excluded = <ProgressExcludedSet>[];
  for (var i = 0; i < raw.length; i += progressRowsPerTurn) {
    if (i > 0) await _nextTurn();
    final part = parseProgressSetRows(
      raw.skip(i).take(progressRowsPerTurn),
      catalog: catalog,
    );
    rows.addAll(part.rows);
    excluded.addAll(part.excluded);
  }
  return (rows: rows, excluded: excluded);
}

/// Counts the candidate session dates of [progressUnqualifiedSql] that are
/// not qualified calendar days. The SQL prefilter is a superset; this decides.
int countUnqualifiedSessions(Iterable<Object?> dates) => dates
    .where((date) => date is! String || !hasQualifiedCalendarDay(date))
    .length;

/// The window read. Parameters: profile id, first week, exclusive end.
/// Uses the session date index, then the per-session set index.
const progressSetsSql =
    'SELECT s.id,s.session_id,s.exercise_id,s.is_warmup,s.catalog_set_bytes,se.date '
    'FROM sessions se JOIN sets s ON s.profile_id=se.profile_id AND s.session_id=se.id '
    'WHERE se.profile_id=? AND se.deleted=0 AND se.date>=? AND se.date<? '
    'AND s.deleted=0 AND s.catalog_set_bytes IS NOT NULL '
    'ORDER BY se.date,se.created_at,se.id,s.set_number,s.id';

/// Sessions with catalog evidence whose date may be unqualified. Parameter:
/// profile id. Every date SQLite treats as a canonical day of year 1 or later
/// is qualified, so the complement is a superset of unqualified dates;
/// [countUnqualifiedSessions] confirms each one with the Dart rule.
const progressUnqualifiedSql =
    'SELECT se.date FROM sessions se WHERE se.profile_id=? AND se.deleted=0 '
    "AND NOT (typeof(se.date)='text' AND length(se.date)=10 "
    "AND se.date>='0001-01-01' AND date(se.date) IS se.date) "
    'AND EXISTS (SELECT 1 FROM sets s WHERE s.profile_id=se.profile_id '
    'AND s.session_id=se.id AND s.deleted=0 AND s.catalog_set_bytes IS NOT NULL)';

/// Everything Progress derives from, for one [window]. Immutable.
///
/// [availability] is [WorkloadAvailability.ready] only after a successful
/// read; [ProgressSetsSnapshot.loading] and [ProgressSetsSnapshot.unavailable]
/// carry no rows and must render as "-" or a loading/unavailable state, never
/// as zero.
final class ProgressSetsSnapshot {
  ProgressSetsSnapshot.ready({
    required this.window,
    required List<ProgressSetRow> rows,
    List<ProgressExcludedSet> excluded = const [],
    this.unqualifiedSessions = 0,
    Map<String, CatalogMuscleResolution> current = const {},
    Map<String, CatalogMuscleResolution>? recorded,
  }) : availability = WorkloadAvailability.ready,
       rows = List.unmodifiable(rows),
       excluded = List.unmodifiable(excluded),
       _current = Map.unmodifiable(current),
       _recorded = Map.unmodifiable(
         recorded ?? recordedMuscleResolutions(current),
       );

  ProgressSetsSnapshot._empty(this.window, this.availability)
    : rows = const [],
      excluded = const [],
      unqualifiedSessions = 0,
      _current = const {},
      _recorded = const {};

  /// Not read yet.
  factory ProgressSetsSnapshot.loading(ProgressWindow window) =>
      ProgressSetsSnapshot._empty(window, WorkloadAvailability.loading);

  /// The read failed or the store changed under it; nothing is known.
  factory ProgressSetsSnapshot.unavailable(ProgressWindow window) =>
      ProgressSetsSnapshot._empty(window, WorkloadAvailability.unavailable);

  final WorkloadAvailability availability;
  final ProgressWindow window;

  /// Progress rows, ordered by day, session, then set order.
  final List<ProgressSetRow> rows;

  /// Catalog-backed sets in the window that are not progress rows.
  final List<ProgressExcludedSet> excluded;

  /// Profile sessions (any date, not only this window) with catalog evidence
  /// whose calendar day is unqualified: they cannot be placed in any week.
  final int unqualifiedSessions;
  final Map<String, CatalogMuscleResolution> _current, _recorded;

  bool get isReady => availability == WorkloadAvailability.ready;

  /// Muscle resolutions by [ProgressSetRow.muscleKey] for [source].
  Map<String, CatalogMuscleResolution> resolutions(
    ProgressMuscleSource source,
  ) => source == ProgressMuscleSource.recorded ? _recorded : _current;
}

/// Read-only access to the Progress working-set evidence.
class ProgressSetsRepository {
  const ProgressSetsRepository.local(this.db);
  final LocalDatabase db;

  /// One read of [window] (rows and the unqualified count in one read
  /// transaction), then one muscle resolution of the distinct selections.
  /// Throws on a read failure or a store token change; callers present
  /// [ProgressSetsSnapshot.unavailable].
  Future<ProgressSetsSnapshot> load(
    ProgressWindow window, {
    CatalogBundle? currentBundle,
  }) async {
    final token = db.token;
    final (raw, dates, catalog) = await db.readTransaction((tx) async {
      final raw = await tx.getAll(progressSetsSql, [
        tx.profileId,
        window.firstWeek,
        window.endExclusive,
      ]);
      final catalog = catalogSetResolver(tx);
      await _resolveInTurns(catalog, raw);
      return (
        raw,
        await tx.getAll(progressUnqualifiedSql, [tx.profileId]),
        catalog,
      );
    }, expected: token);
    requireWorkloadToken(db, token);
    final parsed = await _parseInTurns(raw, catalog);
    final current = await _resolve(parsed.rows, currentBundle);
    requireWorkloadToken(db, token);
    return ProgressSetsSnapshot.ready(
      window: window,
      rows: parsed.rows,
      excluded: parsed.excluded,
      unqualifiedSessions: countUnqualifiedSessions(
        dates.map((row) => row['date']),
      ),
      current: current,
    );
  }

  /// A live [load]: re-emits after any change to sets or sessions. Errors and
  /// store token changes emit [ProgressSetsSnapshot.unavailable] and end the
  /// stream (a new listen starts again). Re-listenable; create it once in a
  /// `late final` State field, never in `build`. Muscle resolutions are reused
  /// while the distinct selections and [currentBundle] are unchanged.
  Stream<ProgressSetsSnapshot> watch(
    ProgressWindow window, {
    CatalogBundle? currentBundle,
  }) {
    final token = db.token;
    return reListenable(() {
      Set<String>? keys;
      var current = const <String, CatalogMuscleResolution>{};
      return db
          .watch(
            progressSetsSql,
            parameters: [db.profileId, window.firstWeek, window.endExclusive],
          )
          .asyncMap((raw) async {
            requireWorkloadToken(db, token);
            final catalog = catalogSetResolverFor(db, expected: token);
            await _resolveInTurns(catalog, raw);
            final parsed = await _parseInTurns(raw, catalog);
            final dates = await db.getAll(progressUnqualifiedSql, [
              db.profileId,
            ]);
            final next = {for (final row in parsed.rows) row.muscleKey};
            if (keys == null || !setEquals(keys, next)) {
              current = await _resolve(parsed.rows, currentBundle);
              keys = next;
            }
            requireWorkloadToken(db, token);
            return ProgressSetsSnapshot.ready(
              window: window,
              rows: parsed.rows,
              excluded: parsed.excluded,
              unqualifiedSessions: countUnqualifiedSessions(
                dates.map((row) => row['date']),
              ),
              current: current,
            );
          })
          .transform(
            StreamTransformer<
              ProgressSetsSnapshot,
              ProgressSetsSnapshot
            >.fromHandlers(
              handleError: (_, _, sink) {
                sink
                  ..add(ProgressSetsSnapshot.unavailable(window))
                  ..close();
              },
            ),
          );
    });
  }

  Future<Map<String, CatalogMuscleResolution>> _resolve(
    List<ProgressSetRow> rows,
    CatalogBundle? currentBundle,
  ) => CatalogExecutionRepository.local(db).resolveMuscles(
    [for (final row in rows) row.selection],
    currentBundle: currentBundle,
    currentAssessment: true,
  );
}
