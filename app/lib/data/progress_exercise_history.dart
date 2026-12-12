import '../domain/catalog_execution.dart';
import '../store/local_store.dart';
import 'models.dart' show hasQualifiedCalendarDay;
import 're_listenable.dart';

/// One logged workout: its session id and its qualified calendar day.
typedef ProgressLoggedWorkout = ({String sessionId, String date});

/// One catalog setup (an exact tracking context: a variation on one machine)
/// as Progress's Exercise section lists and defaults it.
///
/// [workouts] are the logged workouts (sessions) with a qualified calendar
/// day and at least one working (not warm-up, not deleted) catalog set in
/// this exact context, oldest first; [workoutCount] counts them, and
/// [lastDate] and [lastCreatedAt] name the most recent. Two workouts on one
/// day are two workouts. Sessions without a qualified calendar day are never
/// counted.
/// [createdAt] is when the tracking context itself was created (its first
/// stored revision), the stable order [progressSetupNumbers] numbers added
/// machines by.
final class ProgressSetupHistory {
  const ProgressSetupHistory({
    required this.selection,
    this.workouts = const [],
    this.lastDate,
    this.lastCreatedAt,
    this.createdAt,
  });

  final CatalogSelectionEvidence selection;

  /// The logged workouts, by day, then session id.
  final List<ProgressLoggedWorkout> workouts;
  final String? lastDate;
  final String? lastCreatedAt;
  final String? createdAt;

  /// The workouts Progress counts for this variation and machine. The
  /// selector and the variation picker read this number.
  int get workoutCount => workouts.length;

  bool get hasData => workouts.isNotEmpty;
  String get contextId => selection.contextId;

  /// Whether this setup was trained more recently than [other]: the later
  /// qualified day, then the later session creation time on that day.
  bool trainedAfter(ProgressSetupHistory other) {
    final a = lastDate, b = other.lastDate;
    if (a == null) return false;
    if (b == null) return true;
    final day = a.compareTo(b);
    if (day != 0) return day > 0;
    return (lastCreatedAt ?? '').compareTo(other.lastCreatedAt ?? '') > 0;
  }
}

/// The most recently trained setup, or null when nothing is logged.
ProgressSetupHistory? lastTrainedSetup(Iterable<ProgressSetupHistory> setups) {
  ProgressSetupHistory? last;
  for (final setup in setups) {
    if (!setup.hasData) continue;
    if (last == null || setup.trainedAfter(last)) last = setup;
  }
  return last;
}

/// The logged workouts of several setups (one exercise's variations and
/// machines) taken together: a workout in which two of them were trained
/// counts once. [workouts] is how many distinct workouts, [lastDate] the
/// latest day among them.
({int workouts, String? lastDate}) progressLoggedWorkouts(
  Iterable<ProgressSetupHistory> setups,
) {
  final sessions = <String>{};
  String? last;
  for (final setup in setups) {
    for (final workout in setup.workouts) {
      sessions.add(workout.sessionId);
      if (last == null || workout.date.compareTo(last) > 0) {
        last = workout.date;
      }
    }
  }
  return (workouts: sessions.length, lastDate: last);
}

/// The number Progress shows for each added (non-default) setup, keyed by
/// context id: per variant (or custom exercise), 2, 3, … in the order the
/// setups were created, so adding a setup never renumbers an older one. The
/// default setup is not numbered. Equal creation times fall back to the
/// context id; a missing or unreadable time sorts last.
Map<String, int> progressSetupNumbers(
  Iterable<ProgressSetupHistory> setups, {
  required bool Function(CatalogSelectionEvidence selection) isDefaultContext,
}) {
  final byVariant = <String, List<ProgressSetupHistory>>{};
  for (final setup in setups) {
    final selection = setup.selection;
    if (isDefaultContext(selection)) continue;
    (byVariant[selection.variantId ?? selection.exerciseId] ??= []).add(setup);
  }
  final numbers = <String, int>{};
  for (final added in byVariant.values) {
    added.sort((a, b) {
      // Instants, not text: ISO strings may differ in fractional digits.
      final x = a.createdAt == null ? null : DateTime.tryParse(a.createdAt!);
      final y = b.createdAt == null ? null : DateTime.tryParse(b.createdAt!);
      if (x != null && y != null && x != y) return x.compareTo(y);
      if (x == null && y != null) return 1;
      if (x != null && y == null) return -1;
      return a.contextId.compareTo(b.contextId);
    });
    for (final (i, setup) in added.indexed) {
      numbers[setup.contextId] = i + 2;
    }
  }
  return numbers;
}

/// Read-only catalog history for Progress's Exercise section: every live
/// tracking context of the profile, with its logged workouts.
///
/// No legacy rows are read: a set without catalog evidence never appears, and
/// a context whose stored selection does not decode is left out. A store whose
/// schema predates catalog tracking contexts holds no catalog evidence, so it
/// reads as an empty list rather than an error.
class ProgressExerciseHistory {
  const ProgressExerciseHistory.local(this.db);

  final LocalDatabase db;

  // One row per context (kind 'c', with its selection bytes and the time its
  // first revision was stored) and one per context and session (kind 'w'),
  // so selection bytes are read once.
  static const _sql =
      "SELECT 'c' AS kind, c.id AS context_id, c.execution_bytes, "
      'NULL AS session_id, NULL AS date, '
      '(SELECT r.created_at FROM record_revisions r WHERE '
      "r.profile_id=c.profile_id AND r.kind='trackingContext' AND "
      'r.record_id=c.id AND r.revision=1) AS created_at '
      'FROM exercise_tracking_contexts c WHERE c.profile_id=? AND c.deleted=0 '
      'UNION ALL '
      "SELECT 'w', s.tracking_context_id, NULL, se.id, se.date, se.created_at "
      'FROM sets s JOIN sessions se ON se.id=s.session_id AND '
      'se.profile_id=s.profile_id '
      'WHERE s.profile_id=? AND s.tracking_context_id IS NOT NULL AND '
      's.catalog_set_bytes IS NOT NULL AND s.deleted=0 AND se.deleted=0 AND '
      's.is_warmup=0 '
      'GROUP BY s.tracking_context_id, se.id';

  Future<bool> _hasTrackingContexts() async =>
      await db.getOptional(
        "SELECT 1 AS present FROM sqlite_master WHERE type='table' "
        "AND name='exercise_tracking_contexts'",
      ) !=
      null;

  /// Every setup, ordered by context id, re-emitted whenever a context or a
  /// set changes.
  Stream<List<ProgressSetupHistory>> watchSetups() => reListenable(
    () => Stream.fromFuture(_hasTrackingContexts()).asyncExpand(
      (present) => present
          ? db
                .watch(_sql, parameters: [db.profileId, db.profileId])
                .map(parseProgressSetupRows)
          : Stream.value(const <ProgressSetupHistory>[]),
    ),
  );
}

/// Parses [ProgressExerciseHistory]'s rows. Exposed for tests.
List<ProgressSetupHistory> parseProgressSetupRows(
  List<Map<String, dynamic>> rows,
) {
  final selections = <String, CatalogSelectionEvidence>{};
  final created = <String, String>{};
  final workouts =
      <String, List<({String sessionId, String date, String createdAt})>>{};
  for (final row in rows) {
    final contextId = row['context_id'];
    if (contextId is! String) continue;
    if (row['kind'] == 'c') {
      final bytes = row['execution_bytes'];
      if (bytes == null) continue;
      try {
        final selection = CatalogSelectionEvidence.fromJson(
          decodeCatalogBytes(bytes),
        );
        if (selection.contextId == contextId) {
          selections[contextId] = selection;
          if (row['created_at'] case final String at) created[contextId] = at;
        }
      } catch (_) {
        // Unqualified or unreadable stored evidence: never shown.
      }
    } else {
      final date = row['date'];
      final sessionId = row['session_id'];
      if (date is! String || !hasQualifiedCalendarDay(date)) continue;
      if (sessionId is! String) continue;
      final createdAt = row['created_at'];
      (workouts[contextId] ??= []).add((
        sessionId: sessionId,
        date: date,
        createdAt: createdAt is String ? createdAt : '',
      ));
    }
  }
  final ids = selections.keys.toList()..sort();
  return [
    for (final id in ids)
      () {
        final logged = [...?workouts[id]]
          ..sort((a, b) {
            final day = a.date.compareTo(b.date);
            return day != 0 ? day : a.sessionId.compareTo(b.sessionId);
          });
        ({String sessionId, String date, String createdAt})? last;
        for (final workout in logged) {
          if (last == null ||
              workout.date.compareTo(last.date) > 0 ||
              (workout.date == last.date &&
                  workout.createdAt.compareTo(last.createdAt) > 0)) {
            last = workout;
          }
        }
        return ProgressSetupHistory(
          selection: selections[id]!,
          workouts: [
            for (final w in logged) (sessionId: w.sessionId, date: w.date),
          ],
          lastDate: last?.date,
          lastCreatedAt: last?.createdAt,
          createdAt: created[id],
        );
      }(),
  ];
}
