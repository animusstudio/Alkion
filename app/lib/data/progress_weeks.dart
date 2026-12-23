import '../catalog/catalog.dart' show CatalogMuscleKind, CatalogMuscleRole;
import 'body_workload.dart';
import 'catalog_execution_repository.dart' show CatalogMuscleResolution;
import 'progress_sets.dart';

// Pure per-week and per-period derivations over a [ProgressSetsSnapshot].
// No database access: every function here is deterministic in its inputs.
//
// Honest numbers: a region count is the number of distinct sets touching that
// region. Counts across regions (and across roles) overlap and are never
// summed; nothing here offers a total across regions.

/// The Progress periods, in weeks, shared by Overview and Muscles. The
/// longest is [progressMaxWeeks].
const progressPeriods = [4, 12, 26, progressMaxWeeks];

/// The default period of Overview and Muscles.
const progressDefaultWeeks = 12;

/// Which muscle relationships a region count includes (D2).
enum ProgressRoleFilter {
  /// Only primary relationships: the default.
  primary,

  /// Primary, secondary and stabilizer relationships.
  any;

  CatalogMuscleRole? get role =>
      this == primary ? CatalogMuscleRole.primary : null;
}

/// Workouts and working sets in one ISO week (Monday start). A workout is a
/// session with at least one catalog-backed set.
final class ProgressWeek {
  const ProgressWeek({
    required this.weekStart,
    required this.sessions,
    required this.workingSets,
    this.warmupSets = 0,
    this.unknownKindSets = 0,
    this.unreadableSets = 0,
  });

  /// Monday of the week, `yyyy-MM-dd`.
  final String weekStart;

  /// Distinct sessions on a qualified day with at least one catalog-backed
  /// set (working or not). Zero means "no sessions", a known fact.
  final int sessions;

  /// Catalog-backed working sets ([ProgressSetRow]s).
  final int workingSets;

  /// Excluded catalog-backed sets in this week, by reason.
  final int warmupSets, unknownKindSets, unreadableSets;

  bool get hasSessions => sessions > 0;
}

/// The Overview's weekly series and period figures.
final class ProgressWeeklySummary {
  ProgressWeeklySummary._({
    required this.availability,
    required List<ProgressWeek> weeks,
    required this.unqualifiedSessions,
    this.exercises = 0,
  }) : weeks = List.unmodifiable(weeks);

  /// Not ready means loading or unavailable: render "-" or a state, never 0.
  final WorkloadAvailability availability;

  /// Exactly the requested number of weeks, oldest first, when ready;
  /// empty otherwise. Weeks without sessions are present with zeros.
  final List<ProgressWeek> weeks;

  /// Sessions left out because their calendar day is unqualified (profile
  /// wide: such a day cannot be placed in any week).
  final int unqualifiedSessions;

  bool get isReady => availability == WorkloadAvailability.ready;

  /// Distinct exercises with a working set in the period, counted as the
  /// exercise picker lists them ([progressExerciseKey]). Zero when not ready.
  final int exercises;

  /// Whether any week has a session (false on a fresh profile: empty state).
  bool get hasSessions => weeks.any((week) => week.hasSessions);
}

/// An exercise as the exercise picker lists it: its catalog family, or a
/// custom exercise (no family) as itself.
String progressExerciseKey(ProgressSetRow row) => row.familyId != null
    ? 'family:${row.familyId}'
    : 'exercise:${row.exerciseId}';

/// Workouts and working sets for the newest [weeks] weeks of [snapshot]
/// (one of [progressPeriods]; at most the snapshot's window). Throws
/// [RangeError] for a [weeks] outside the window.
ProgressWeeklySummary progressWeeklySummary(
  ProgressSetsSnapshot snapshot, {
  int weeks = progressDefaultWeeks,
}) {
  final starts = snapshot.window.lastWeeks(weeks);
  if (!snapshot.isReady) {
    return ProgressWeeklySummary._(
      availability: snapshot.availability,
      weeks: const [],
      unqualifiedSessions: 0,
    );
  }
  final first = starts.first;
  final sessions = <String, Set<String>>{};
  final working = <String, int>{};
  final excluded = <String, Map<ProgressExclusion, int>>{};
  final exercises = <String>{};
  for (final row in snapshot.rows) {
    (sessions[row.weekStart] ??= {}).add(row.sessionId);
    working[row.weekStart] = (working[row.weekStart] ?? 0) + 1;
    if (row.weekStart.compareTo(first) >= 0) {
      exercises.add(progressExerciseKey(row));
    }
  }
  for (final set in snapshot.excluded) {
    (sessions[set.weekStart] ??= {}).add(set.sessionId);
    final byReason = excluded[set.weekStart] ??= {};
    byReason[set.reason] = (byReason[set.reason] ?? 0) + 1;
  }
  return ProgressWeeklySummary._(
    availability: WorkloadAvailability.ready,
    unqualifiedSessions: snapshot.unqualifiedSessions,
    exercises: exercises.length,
    weeks: [
      for (final start in starts)
        ProgressWeek(
          weekStart: start,
          sessions: sessions[start]?.length ?? 0,
          workingSets: working[start] ?? 0,
          warmupSets: excluded[start]?[ProgressExclusion.warmup] ?? 0,
          unknownKindSets: excluded[start]?[ProgressExclusion.unknownKind] ?? 0,
          unreadableSets:
              excluded[start]?[ProgressExclusion.unreadableEvidence] ?? 0,
        ),
    ],
  );
}

/// PRs per ISO week over one read [window], as one bounded query counts them
/// (`StatsRepository.watchPrWeeks`): the PR rule Today and History use.
final class ProgressPrWeeks {
  ProgressPrWeeks({required this.window, required Map<String, int> counts})
    : counts = Map.unmodifiable(counts);

  final ProgressWindow window;

  /// PRs by week start (Monday, `yyyy-MM-dd`); a week without PRs is absent.
  final Map<String, int> counts;

  /// Whether every week of [weekStarts] lies in [window], so a missing week
  /// means no PRs rather than not read.
  bool covers(List<String> weekStarts) =>
      weekStarts.every((week) => window.contains(week));

  int of(String weekStart) => counts[weekStart] ?? 0;
}

/// The Overview's six figures for one period (D8). Build them only from a
/// ready summary; an unknown figure is null, never zero.
final class ProgressOverviewFigures {
  const ProgressOverviewFigures._({
    required this.weeks,
    required this.workouts,
    required this.workingSets,
    required this.activeWeeks,
    required this.exercises,
    required this.busiest,
    required this.prs,
  });

  /// The period's length in weeks.
  final int weeks;
  final int workouts, workingSets;

  /// Weeks with at least one workout.
  final int activeWeeks;

  /// Distinct exercises as the exercise picker lists them.
  final int exercises;

  /// The week with the most working sets (the newest of a tie); null when
  /// no week has one.
  final ProgressWeek? busiest;

  /// PRs in the period; null while they are not read or could not be.
  final int? prs;

  /// Workouts per week, one decimal ("3.0"); null with no weeks.
  String? get workoutsPerWeek {
    if (weeks <= 0) return null;
    final tenths = (workouts * 20 + weeks) ~/ (weeks * 2);
    return '${tenths ~/ 10}.${tenths % 10}';
  }

  /// Working sets per workout, rounded half up; null with no workouts.
  int? get setsPerWorkout =>
      workouts <= 0 ? null : (workingSets * 2 + workouts) ~/ (workouts * 2);
}

/// The figures of a ready [summary], with PRs from [prs] when it covers the
/// summary's weeks. Throws [StateError] for a summary that is not ready.
ProgressOverviewFigures progressOverviewFigures(
  ProgressWeeklySummary summary, {
  ProgressPrWeeks? prs,
}) {
  if (!summary.isReady) throw StateError('Overview figures need a ready read');
  final weeks = summary.weeks;
  ProgressWeek? busiest;
  for (final week in weeks) {
    if (week.workingSets > 0 &&
        (busiest == null || week.workingSets >= busiest.workingSets)) {
      busiest = week;
    }
  }
  final starts = [for (final week in weeks) week.weekStart];
  return ProgressOverviewFigures._(
    weeks: weeks.length,
    workouts: weeks.fold(0, (n, week) => n + week.sessions),
    workingSets: weeks.fold(0, (n, week) => n + week.workingSets),
    activeWeeks: weeks.where((week) => week.hasSessions).length,
    exercises: summary.exercises,
    busiest: busiest,
    prs: prs != null && prs.covers(starts)
        ? starts.fold<int>(0, (n, week) => n + prs.of(week))
        : null,
  );
}

/// Attribution counters of one workload. Each counts distinct sets; they
/// overlap (an unknown-profile set is also unattributed) and are never summed.
final class ProgressMuscleCounters {
  const ProgressMuscleCounters._(this.coverage);
  factory ProgressMuscleCounters.of(WorkoutWorkload workload) =>
      ProgressMuscleCounters._(workload.coverage!);

  /// The calculator's coverage, for anything not surfaced below.
  final WorkloadCoverage coverage;

  /// Working sets considered (every progress row in scope).
  int get eligibleSets => coverage.eligibleSets;

  /// Sets that reached at least one surface region (any kind or role).
  int get attributedSets => coverage.mappedSets;

  /// "Not attributed to a muscle": eligible sets with no surface region,
  /// including sets without a usable profile.
  int get unattributedSets => coverage.unmappedSets;

  /// Sets whose profile is missing or rated unknown.
  int get unknownProfileSets => coverage.unknownProfileSets;

  /// Sets whose profile is rated partial.
  int get partialProfileSets => coverage.partialProfileSets;

  WorkloadCoverageStatus get status => coverage.status;

  /// True whenever some set is not fully covered. Muscle coverage is partial
  /// by plan (no variant is rated complete), so every muscle view states it
  /// regardless; this flag only tells whether these sets show it.
  bool get coveragePartial =>
      status == WorkloadCoverageStatus.partial ||
      status == WorkloadCoverageStatus.unmapped;

  /// No set reached a surface region: show an empty state, not a cold body.
  bool get hasAttributedSets => attributedSets > 0;
}

/// One week's muscle workload.
final class ProgressMuscleWeek {
  ProgressMuscleWeek._(this.weekStart, this.workload);

  /// Monday of the week, `yyyy-MM-dd`.
  final String weekStart;

  /// The unchanged saved-mode calculation over this week's rows.
  final WorkoutWorkload workload;

  /// Distinct strength sets touching [region] this week.
  int count(
    WorkloadMuscle region, {
    ProgressRoleFilter role = ProgressRoleFilter.primary,
  }) => counts(role: role)[region]!.count;

  /// Strength counts for every region.
  Map<WorkloadMuscle, MuscleWorkload> counts({
    ProgressRoleFilter role = ProgressRoleFilter.primary,
  }) =>
      workload.regionCounts(kind: CatalogMuscleKind.strength, role: role.role);

  ProgressMuscleCounters get counters => ProgressMuscleCounters.of(workload);
}

/// The Muscles section's data for one period (A3, A4, A5).
final class ProgressMuscleSummary {
  ProgressMuscleSummary._({
    required this.availability,
    required this.source,
    required List<ProgressMuscleWeek> weeks,
    required this.period,
  }) : weeks = List.unmodifiable(weeks);

  /// Not ready means loading or unavailable: render "-" or a state, never 0.
  final WorkloadAvailability availability;
  final ProgressMuscleSource source;

  /// Exactly the requested number of weeks, oldest first, when ready;
  /// empty otherwise.
  final List<ProgressMuscleWeek> weeks;

  /// The whole period in one calculation (each set once), for the heatmap;
  /// [WorkoutWorkload.loading]/[WorkoutWorkload.unavailable] when not ready.
  final WorkoutWorkload period;

  bool get isReady => availability == WorkloadAvailability.ready;

  /// Weekly counts for [region], oldest first (the A3 chart). Empty when not
  /// ready.
  List<int> weeklyCounts(
    WorkloadMuscle region, {
    ProgressRoleFilter role = ProgressRoleFilter.primary,
  }) => [for (final week in weeks) week.count(region, role: role)];

  /// Period strength counts for every region (the A4 heatmap; the same set
  /// counting as [weeklyCounts], but a set counts once for the whole period).
  /// [MuscleWorkload.score] is the per-workout bin; rescale for a period.
  /// Null when not ready.
  Map<WorkloadMuscle, MuscleWorkload>? periodCounts({
    ProgressRoleFilter role = ProgressRoleFilter.primary,
  }) => isReady
      ? period.regionCounts(kind: CatalogMuscleKind.strength, role: role.role)
      : null;

  /// Period counters (unattributed, unknown profile, partial). Null when not
  /// ready.
  ProgressMuscleCounters? get counters =>
      isReady ? ProgressMuscleCounters.of(period) : null;
}

/// Muscle counts for the newest [weeks] weeks of [snapshot] (one of
/// [progressPeriods]), with profiles from [source]. Each week and the whole
/// period are separate saved-mode [calculateWorkoutWorkload] calls, so a set
/// counts once per region in its week and once per region in the period. Throws [RangeError]
/// for a [weeks] outside the window.
ProgressMuscleSummary progressMuscleSummary(
  ProgressSetsSnapshot snapshot, {
  int weeks = progressDefaultWeeks,
  ProgressMuscleSource source = ProgressMuscleSource.recorded,
}) {
  final starts = snapshot.window.lastWeeks(weeks);
  if (!snapshot.isReady) {
    return ProgressMuscleSummary._(
      availability: snapshot.availability,
      source: source,
      weeks: const [],
      period: snapshot.availability == WorkloadAvailability.loading
          ? WorkoutWorkload.loading(WorkoutWorkloadMode.saved)
          : WorkoutWorkload.unavailable(WorkoutWorkloadMode.saved),
    );
  }
  final resolutions = snapshot.resolutions(source);
  final first = starts.first;
  final byWeek = <String, List<ProgressSetRow>>{};
  for (final row in snapshot.rows) {
    if (row.weekStart.compareTo(first) < 0) continue;
    (byWeek[row.weekStart] ??= []).add(row);
  }
  return ProgressMuscleSummary._(
    availability: WorkloadAvailability.ready,
    source: source,
    weeks: [
      for (final start in starts)
        ProgressMuscleWeek._(
          start,
          progressWorkload(byWeek[start] ?? const [], resolutions),
        ),
    ],
    period: progressWorkload([
      for (final start in starts) ...?byWeek[start],
    ], resolutions),
  );
}

/// The newest day (`yyyy-MM-dd`) with a working set that counts for each
/// region under [role], over everything [snapshot] holds, whatever the shown
/// period. A region without one is absent; empty when not ready.
///
/// A set counts for a region exactly as in [progressMuscleSummary]: the sets
/// of one muscle key share one resolution, so the newest row of each key goes
/// through the same calculation.
Map<WorkloadMuscle, String> progressLastTrained(
  ProgressSetsSnapshot snapshot, {
  ProgressRoleFilter role = ProgressRoleFilter.primary,
  ProgressMuscleSource source = ProgressMuscleSource.recorded,
}) {
  if (!snapshot.isReady) return const {};
  final newest = <String, ProgressSetRow>{};
  for (final row in snapshot.rows) {
    final held = newest[row.muscleKey];
    if (held == null || row.day.compareTo(held.day) > 0) {
      newest[row.muscleKey] = row;
    }
  }
  final resolutions = snapshot.resolutions(source);
  final days = <WorkloadMuscle, String>{};
  for (final row in newest.values) {
    final counts = progressWorkload(
      [row],
      resolutions,
    ).regionCounts(kind: CatalogMuscleKind.strength, role: role.role);
    for (final MapEntry(key: region, value: count) in counts.entries) {
      if (count.count == 0) continue;
      final held = days[region];
      if (held == null || row.day.compareTo(held) > 0) days[region] = row.day;
    }
  }
  return Map.unmodifiable(days);
}

/// The unchanged saved-mode calculation over [rows]: every row is a
/// completed, non-warm-up, catalog-backed set identified by its physical id.
WorkoutWorkload progressWorkload(
  Iterable<ProgressSetRow> rows,
  Map<String, CatalogMuscleResolution> resolutions,
) => calculateWorkoutWorkload(
  mode: WorkoutWorkloadMode.saved,
  exercises: [
    for (final row in rows)
      WorkloadExerciseInput(
        catalogBacked: true,
        resolution: resolutions[row.muscleKey],
        sets: [
          WorkloadSetInput(
            physicalId: row.setId,
            completed: true,
            isWarmup: false,
          ),
        ],
      ),
  ],
);
