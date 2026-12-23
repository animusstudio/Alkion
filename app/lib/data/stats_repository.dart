import 'package:flutter/foundation.dart' show visibleForTesting;

import '../store/local_store.dart';

import '../util/calendar_keys.dart';
import 're_listenable.dart';
import 'volume_attribution.dart';
import 'catalog_load_history.dart';
import 'models.dart' show hasQualifiedCalendarDay;
import 'progress_sets.dart' show ProgressWindow, progressWeekStart;
import 'progress_weeks.dart' show ProgressPrWeeks;
import 'progress_year.dart' show ProgressYear, ProgressYearWorkout;

// Qualification for the pinned SQLite calendar projection. Equality rejects
// SQLite rollover normalization; the original date text stays in its record.
const _qualifiedStatsDay =
    "length(se.date)=10 AND se.date GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]' AND se.date>='0001-01-01' AND date(se.date)=se.date";

/// Weekly working sets by catalog target group, and the sets with none.
///
/// The stream holds every exercise's sets as [unlabeled], per exercise and
/// with the catalog variant its catalog binding links to; they count in
/// [unknownSets] until [attribute] gives them their catalog target groups
/// and moves them into [groups].
final class WeeklyMuscleVolume {
  WeeklyMuscleVolume({
    required List<({String muscle, int sets})> groups,
    required this.unknownSets,
    List<({String exerciseId, String? variantId, int sets})> unlabeled =
        const [],
  }) : groups = List.unmodifiable(groups),
       unlabeled = List.unmodifiable(unlabeled);
  final List<({String muscle, int sets})> groups;
  final int unknownSets;
  final List<({String exerciseId, String? variantId, int sets})> unlabeled;

  /// Counts each [unlabeled] exercise's sets once for each group [targets]
  /// gives it, merged with [groups]. Sets with no target group stay
  /// unknown. Derived at read time: nothing is stored.
  WeeklyMuscleVolume attribute(VolumeTargets targets) {
    final totals = <String, int>{for (final g in groups) g.muscle: g.sets};
    final unknown = <({String exerciseId, String? variantId, int sets})>[];
    var unknownSets = 0;
    for (final row in unlabeled) {
      final groups = targets(row.exerciseId, row.variantId);
      if (groups.isEmpty) {
        unknown.add(row);
        unknownSets += row.sets;
        continue;
      }
      for (final group in groups) {
        totals[group] = (totals[group] ?? 0) + row.sets;
      }
    }
    return WeeklyMuscleVolume(
      groups: [for (final e in totals.entries) (muscle: e.key, sets: e.value)],
      unknownSets: unknownSets,
      unlabeled: unknown,
    );
  }
}

/// Repository for aggregate stats derived from sets + sessions.
///
/// All week-bounded queries accept a [weekStart] (Monday 00:00) and bind
/// its ISO-8601 string via the NAMED `parameters:` argument — consistent
/// with [LocalDatabase.watch]'s API.  The scalar streams map the
/// first row's `n` column; the list streams use the nested `.map` pattern.
class StatsRepository {
  final LocalDatabase db;

  const StatsRepository.local(this.db);

  Stream<({int known, int total})> watchDateCoverage() => reListenable(
    () => db
        .watch(
          'SELECT COUNT(*) AS total,COALESCE(SUM(CASE WHEN $_qualifiedStatsDay THEN 1 ELSE 0 END),0) AS known FROM sessions se WHERE se.deleted=0',
        )
        .map(
          (rows) => (
            known: rows.single['known'] as int,
            total: rows.single['total'] as int,
          ),
        ),
  );

  // ── Scalar week-bounded counts ────────────────────────────────────────────

  /// Live count of working sets logged since [weekStart] (Monday of current week).
  Stream<int> watchSetsThisWeek({required DateTime weekStart}) {
    return reListenable(
      () => db
          .watch(
            'SELECT COUNT(*) AS n '
            'FROM sets s '
            'JOIN sessions se ON se.id = s.session_id '
            'WHERE s.deleted=0 AND se.deleted=0 AND s.is_warmup = 0 AND $_qualifiedStatsDay AND se.date >= ?',
            parameters: [isoDate(weekStart)],
          )
          .map((rs) => rs.first['n'] as int? ?? 0),
    );
  }

  /// Live count of working sets logged in the week before [weekStart]
  /// (`[weekStart − 7 days, weekStart)`), for Today's week-over-week line.
  Stream<int> watchSetsLastWeek({required DateTime weekStart}) {
    // Date-component subtraction (not `Duration(days: 7)`), matching
    // `weekStart()` in util/dates.dart — a `Duration` subtraction crosses a
    // DST change at the local-time boundary and lands on the previous day
    // 23:00, widening this to an 8-day window.
    final from = isoDate(
      DateTime(weekStart.year, weekStart.month, weekStart.day - 7),
    );
    final to = isoDate(weekStart);
    // SQL: SELECT COUNT(*) AS n FROM sets s JOIN sessions se ON se.id = s.session_id
    //      WHERE s.deleted=0 AND se.deleted=0 AND s.is_warmup = 0 AND $_qualifiedStatsDay AND se.date >= ? AND se.date < ?
    return reListenable(
      () => db
          .watch(
            'SELECT COUNT(*) AS n '
            'FROM sets s '
            'JOIN sessions se ON se.id = s.session_id '
            'WHERE s.deleted=0 AND se.deleted=0 AND s.is_warmup = 0 AND $_qualifiedStatsDay AND se.date >= ? AND se.date < ?',
            parameters: [from, to],
          )
          .map((rs) => rs.first['n'] as int? ?? 0),
    );
  }

  /// Live count of PRs logged since [weekStart], by the one PR rule
  /// ([workoutPrCountSql]) History and Progress count with: one per exercise
  /// and machine per workout, summed over the week's workouts.
  Stream<int> watchPrsThisWeek({required DateTime weekStart}) {
    return reListenable(
      () => db
          .watch(prsSinceSql, parameters: [isoDate(weekStart)])
          .map((rs) => rs.first['n'] as int? ?? 0),
    );
  }

  /// [watchPrsThisWeek]' read: the PRs of each workout with one since the
  /// day bound as its parameter, summed.
  @visibleForTesting
  static const prsSinceSql =
      'SELECT COALESCE(SUM(n),0) AS n FROM ('
      'SELECT $workoutPrCountSql AS n '
      'FROM sets s '
      'JOIN sessions se ON se.id = s.session_id AND se.profile_id = s.profile_id '
      'WHERE s.deleted=0 AND se.deleted=0 AND $catalogPrSql = 1 AND $_qualifiedStatsDay AND se.date >= ? '
      'GROUP BY se.id)';

  /// Live PRs per ISO week of [window], for Progress's Overview: one bounded
  /// read of the window's sessions on a qualified calendar day. A workout
  /// counts by the one PR rule ([workoutPrCountSql]), as History and Today
  /// do; the weeks sum their workouts.
  /// Re-listenable; create it once, never in `build`.
  Stream<ProgressPrWeeks> watchPrWeeks(ProgressWindow window) => reListenable(
    () => db
        .watch(
          progressPrWeeksSql,
          parameters: [db.profileId, window.firstWeek, window.endExclusive],
        )
        .map((rows) {
          final counts = <String, int>{};
          for (final row in rows) {
            final date = row['date'];
            // The SQL qualification and the Dart one agree; never throw.
            if (date is! String || !hasQualifiedCalendarDay(date)) continue;
            final week = progressWeekStart(date);
            counts[week] = (counts[week] ?? 0) + (row['n'] as int);
          }
          return ProgressPrWeeks(window: window, counts: counts);
        }),
  );

  /// [watchPrWeeks]' read, one row per workout with a PR. Parameters:
  /// profile id, first week, exclusive end. Uses the session date index.
  @visibleForTesting
  static const progressPrWeeksSql =
      'SELECT se.date AS date, $workoutPrCountSql AS n '
      'FROM sessions se JOIN sets s ON s.profile_id=se.profile_id AND s.session_id=se.id '
      'WHERE se.profile_id=? AND se.deleted=0 AND se.date>=? AND se.date<? '
      'AND $_qualifiedStatsDay AND s.deleted=0 AND $catalogPrSql = 1 '
      'GROUP BY se.id';

  /// Live workouts of [window] with their working sets, for Progress's year of
  /// training: one bounded, grouped read of the window's sessions on a
  /// qualified calendar day, oldest first. A workout without working sets is
  /// in it with zero. Re-listenable; create it once, never in `build`.
  Stream<ProgressYear> watchYear(ProgressWindow window) => reListenable(
    () => db
        .watch(
          progressYearSql,
          parameters: [db.profileId, window.firstWeek, window.endExclusive],
        )
        .map(
          (rows) => ProgressYear(
            window: window,
            workouts: [
              for (final row in rows)
                // The SQL qualification and the Dart one agree; never throw.
                if (row['date'] case final String date
                    when hasQualifiedCalendarDay(date))
                  ProgressYearWorkout(
                    id: row['id'] as String,
                    day: date,
                    name: ProgressYearWorkout.nameOf(
                      row['split_label'] as String?,
                    ),
                    workingSets: row['n'] as int,
                  ),
            ],
          ),
        ),
  );

  /// [watchYear]'s read, one row per workout. Parameters: profile id, first
  /// week, exclusive end. Uses the session date index.
  @visibleForTesting
  static const progressYearSql =
      'SELECT se.id AS id, se.date AS date, se.split_label AS split_label, COUNT(s.id) AS n '
      'FROM sessions se LEFT JOIN sets s ON s.profile_id=se.profile_id AND s.session_id=se.id '
      'AND s.deleted=0 AND s.is_warmup = 0 '
      'WHERE se.profile_id=? AND se.deleted=0 AND se.date>=? AND se.date<? '
      'AND $_qualifiedStatsDay '
      'GROUP BY se.id ORDER BY se.date,se.created_at,se.id';

  /// One-shot lookup of the exercise trained in the most recent working set,
  /// for Progress's default target. Not a watch — call once on open.
  Future<String?> lastTrainedExerciseId() async {
    final rs = await db.getAll(
      'SELECT s.exercise_id '
      'FROM sets s '
      'JOIN sessions se ON se.id = s.session_id '
      'WHERE s.deleted=0 AND se.deleted=0 AND s.is_warmup = 0 '
      'ORDER BY se.date DESC, s.set_number DESC '
      'LIMIT 1',
    );
    if (rs.isEmpty) {
      return null;
    }
    return rs.first['exercise_id'] as String?;
  }

  // ── Profile header ────────────────────────────────────────────────────────

  /// First logged session date (YYYY-MM-DD, or null with no sessions) and the
  /// number of the user's own training days.
  ///
  /// The days filter `is_template IS NOT 1`, as `watchDays` does: synced
  /// template days stay in the local DB next to their absorbed copies, so a
  /// raw count would double them (NULL counts as owned). The query always
  /// returns exactly one row, so an empty DB emits `(null, 0)`.
  Stream<({String? firstSessionDate, int dayCount})> watchTrainingSummary() {
    // Name both tables explicitly so a days-only change refreshes the line.
    return reListenable(
      () => db
          .watch(
            'SELECT (SELECT MIN(date) FROM sessions WHERE deleted=0) AS first, '
            '(SELECT COUNT(*) FROM day_templates WHERE deleted=0 AND is_template IS NOT 1) AS days',
          )
          .map(
            (rs) => (
              firstSessionDate: rs.first['first'] as String?,
              dayCount: rs.first['days'] as int? ?? 0,
            ),
          ),
    );
  }

  /// Live day of the latest PR, for the "last …" line under Today's PR
  /// count: the session date of the newest working set the one PR result
  /// ([catalogPrSql]) marks, as stored (the cell shows "No date" for text
  /// that is not a calendar day; a missing date reads as empty text).
  /// `lastDate` is null when no set is a PR.
  Stream<({String? lastDate})> watchLatestPrDate() {
    return reListenable(
      () => db
          .watch(latestPrDateSql)
          .map(
            (rs) => (
              lastDate: rs.isEmpty ? null : rs.first['date']?.toString() ?? '',
            ),
          ),
    );
  }

  /// [watchLatestPrDate]' read: one row, or none without a PR.
  @visibleForTesting
  static const latestPrDateSql =
      'SELECT se.date AS date '
      'FROM sets s '
      'JOIN sessions se ON se.id = s.session_id AND se.profile_id = s.profile_id '
      'WHERE s.deleted=0 AND se.deleted=0 AND s.is_warmup = 0 AND $catalogPrSql = 1 '
      'ORDER BY se.date DESC, se.created_at DESC '
      'LIMIT 1';

  /// Live stream of working-set volume by muscle group since [weekStart].
  ///
  /// Grouped per exercise so that each exercise keeps its identity and
  /// catalog link for [WeeklyMuscleVolume.attribute]. The
  /// link is the exercise's catalog binding (one per exercise, read-only
  /// here); a store from before catalog execution has none, so it reports no
  /// variants instead of failing.
  Stream<WeeklyMuscleVolume> watchWeeklyVolumeByMuscle({
    required DateTime weekStart,
  }) {
    return reListenable(
      () => Stream.fromFuture(_hasCatalogBindings()).asyncExpand(
        (linked) => db
            .watch(
              'SELECT ex.id AS exercise_id, '
              'COUNT(*) AS sets, '
              '${linked ? _bindingVariantSql : 'NULL'} AS variant_id '
              'FROM sets s '
              'JOIN sessions se ON se.id = s.session_id '
              'JOIN exercises ex ON ex.id = s.exercise_id '
              'WHERE s.deleted=0 AND se.deleted=0 AND s.is_warmup = 0 AND $_qualifiedStatsDay AND se.date >= ? '
              'GROUP BY ex.id '
              'ORDER BY sets DESC',
              parameters: [if (linked) db.profileId, isoDate(weekStart)],
            )
            .map((rows) {
              // Every exercise waits for its catalog target groups.
              final unlabeled = [
                for (final row in rows)
                  (
                    exerciseId: row['exercise_id'] as String,
                    variantId: row['variant_id'] as String?,
                    sets: row['sets'] as int,
                  ),
              ];
              return WeeklyMuscleVolume(
                groups: const [],
                unknownSets: unlabeled.fold(0, (sum, row) => sum + row.sets),
                unlabeled: unlabeled,
              );
            }),
      ),
    );
  }

  /// The variant of the exercise's live catalog binding: one indexed lookup,
  /// fetched for every exercise.
  static const _bindingVariantSql =
      '(SELECT b.variant_id FROM exercise_catalog_bindings b '
      'WHERE b.profile_id=? AND b.exercise_id=ex.id AND b.deleted=0 '
      "AND b.catalog_namespace='$volumeCatalogNamespace')";

  Future<bool> _hasCatalogBindings() async =>
      await db.getOptional(
        "SELECT 1 AS present FROM sqlite_master WHERE type='table' "
        "AND name='exercise_catalog_bindings'",
      ) !=
      null;
}
