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

/// The Progress periods (D3), in weeks.
const progressPeriods = [4, 12, 26];

/// The Overview's default period.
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

/// Sessions and working sets in one ISO week (Monday start).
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

/// The Overview's weekly series (A2).
final class ProgressWeeklySummary {
  ProgressWeeklySummary._({
    required this.availability,
    required List<ProgressWeek> weeks,
    required this.unqualifiedSessions,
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

  /// Whether any week has a session (false on a fresh profile: empty state).
  bool get hasSessions => weeks.any((week) => week.hasSessions);
}

/// Sessions and working sets for the newest [weeks] weeks of [snapshot]
/// (4, 12 or 26; at most the snapshot's window). Throws [RangeError] for a
/// [weeks] outside the window.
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
  final sessions = <String, Set<String>>{};
  final working = <String, int>{};
  final excluded = <String, Map<ProgressExclusion, int>>{};
  for (final row in snapshot.rows) {
    (sessions[row.weekStart] ??= {}).add(row.sessionId);
    working[row.weekStart] = (working[row.weekStart] ?? 0) + 1;
  }
  for (final set in snapshot.excluded) {
    (sessions[set.weekStart] ??= {}).add(set.sessionId);
    final byReason = excluded[set.weekStart] ??= {};
    byReason[set.reason] = (byReason[set.reason] ?? 0) + 1;
  }
  return ProgressWeeklySummary._(
    availability: WorkloadAvailability.ready,
    unqualifiedSessions: snapshot.unqualifiedSessions,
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

/// Muscle counts for the newest [weeks] weeks of [snapshot] (4, 12 or 26),
/// with profiles from [source]. Each week and the whole period are separate
/// saved-mode [calculateWorkoutWorkload] calls, so a set counts once per
/// region in its week and once per region in the period. Throws [RangeError]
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
        muscleGroup: null,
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
