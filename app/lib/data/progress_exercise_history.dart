import '../domain/catalog_execution.dart';
import '../store/local_store.dart';
import 'models.dart' show hasQualifiedCalendarDay;
import 're_listenable.dart';

/// One catalog setup (an exact tracking context) as Progress's Exercise
/// section lists and defaults it.
///
/// [loggedDays] counts the distinct qualified session days with at least one
/// working (not warm-up, not deleted) catalog set in this exact context;
/// [lastDate] and [lastCreatedAt] name the most recent of them. Sessions
/// without a qualified calendar day are never counted.
final class ProgressSetupHistory {
  const ProgressSetupHistory({
    required this.selection,
    this.loggedDays = 0,
    this.lastDate,
    this.lastCreatedAt,
  });

  final CatalogSelectionEvidence selection;
  final int loggedDays;
  final String? lastDate;
  final String? lastCreatedAt;

  bool get hasData => loggedDays > 0;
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

/// Read-only catalog history for Progress's Exercise section: every live
/// tracking context of the profile, with its logged days.
///
/// No legacy rows are read: a set without catalog evidence never appears, and
/// a context whose stored selection does not decode is left out. A store whose
/// schema predates catalog tracking contexts holds no catalog evidence, so it
/// reads as an empty list rather than an error.
class ProgressExerciseHistory {
  const ProgressExerciseHistory.local(this.db);

  final LocalDatabase db;

  // One row per context (kind 'c', with its selection bytes) and one per
  // context and session day (kind 'd'), so selection bytes are read once.
  static const _sql =
      "SELECT 'c' AS kind, c.id AS context_id, c.execution_bytes, "
      'NULL AS date, NULL AS created_at '
      'FROM exercise_tracking_contexts c WHERE c.profile_id=? AND c.deleted=0 '
      'UNION ALL '
      "SELECT 'd', s.tracking_context_id, NULL, se.date, MAX(se.created_at) "
      'FROM sets s JOIN sessions se ON se.id=s.session_id AND '
      'se.profile_id=s.profile_id '
      'WHERE s.profile_id=? AND s.tracking_context_id IS NOT NULL AND '
      's.catalog_set_bytes IS NOT NULL AND s.deleted=0 AND se.deleted=0 AND '
      's.is_warmup=0 '
      'GROUP BY s.tracking_context_id, se.date';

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
  final days = <String, List<({String date, String createdAt})>>{};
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
        }
      } catch (_) {
        // Unqualified or unreadable stored evidence: never shown.
      }
    } else {
      final date = row['date'];
      if (date is! String || !hasQualifiedCalendarDay(date)) continue;
      final createdAt = row['created_at'];
      (days[contextId] ??= []).add((
        date: date,
        createdAt: createdAt is String ? createdAt : '',
      ));
    }
  }
  final ids = selections.keys.toList()..sort();
  return [
    for (final id in ids)
      () {
        final logged = days[id] ?? const [];
        ({String date, String createdAt})? last;
        for (final day in logged) {
          if (last == null ||
              day.date.compareTo(last.date) > 0 ||
              (day.date == last.date &&
                  day.createdAt.compareTo(last.createdAt) > 0)) {
            last = day;
          }
        }
        return ProgressSetupHistory(
          selection: selections[id]!,
          loggedDays: logged.length,
          lastDate: last?.date,
          lastCreatedAt: last?.createdAt,
        );
      }(),
  ];
}
