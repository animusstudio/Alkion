import '../domain/catalog_execution.dart';
import '../store/local_store.dart';
import 'models.dart' show hasQualifiedCalendarDay;
import 're_listenable.dart';

/// One catalog setup (an exact tracking context: a variation on one machine)
/// as Progress's Exercise section lists and defaults it.
///
/// [days] are the distinct qualified session days, ascending, with at least
/// one working (not warm-up, not deleted) catalog set in this exact context;
/// [loggedDays] counts them, and [lastDate] and [lastCreatedAt] name the most
/// recent. Sessions without a qualified calendar day are never counted.
/// [createdAt] is when the tracking context itself was created (its first
/// stored revision), the stable order [progressSetupNumbers] numbers added
/// machines by.
final class ProgressSetupHistory {
  const ProgressSetupHistory({
    required this.selection,
    this.days = const [],
    this.lastDate,
    this.lastCreatedAt,
    this.createdAt,
  });

  final CatalogSelectionEvidence selection;

  /// Distinct qualified days, ascending; one per day, however many workouts.
  final List<String> days;
  final String? lastDate;
  final String? lastCreatedAt;
  final String? createdAt;

  /// The workouts Progress counts for this variation and machine: its
  /// distinct logged days. The selector, the variation picker and the log
  /// header all read this one number.
  int get loggedDays => days.length;

  bool get hasData => days.isNotEmpty;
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

/// The logged days of several setups (one exercise's variations and
/// machines) taken together: a day on which two of them were trained counts
/// once. [days] is how many distinct days, [lastDate] the latest of them.
({int days, String? lastDate}) progressLoggedDays(
  Iterable<ProgressSetupHistory> setups,
) {
  final all = <String>{for (final setup in setups) ...setup.days};
  String? last;
  for (final day in all) {
    if (last == null || day.compareTo(last) > 0) last = day;
  }
  return (days: all.length, lastDate: last);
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
/// tracking context of the profile, with its logged days.
///
/// No legacy rows are read: a set without catalog evidence never appears, and
/// a context whose stored selection does not decode is left out. A store whose
/// schema predates catalog tracking contexts holds no catalog evidence, so it
/// reads as an empty list rather than an error.
class ProgressExerciseHistory {
  const ProgressExerciseHistory.local(this.db);

  final LocalDatabase db;

  // One row per context (kind 'c', with its selection bytes and the time its
  // first revision was stored) and one per context and session day (kind
  // 'd'), so selection bytes are read once.
  static const _sql =
      "SELECT 'c' AS kind, c.id AS context_id, c.execution_bytes, "
      'NULL AS date, (SELECT r.created_at FROM record_revisions r WHERE '
      "r.profile_id=c.profile_id AND r.kind='trackingContext' AND "
      'r.record_id=c.id AND r.revision=1) AS created_at '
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
  final created = <String, String>{};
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
          if (row['created_at'] case final String at) created[contextId] = at;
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
          days: [for (final day in logged) day.date]..sort(),
          lastDate: last?.date,
          lastCreatedAt: last?.createdAt,
          createdAt: created[id],
        );
      }(),
  ];
}
