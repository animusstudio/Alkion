import '../catalog/catalog.dart' show CatalogMuscleKind;
import 'body_workload.dart';
import 'catalog_execution_repository.dart' show CatalogMuscleResolution;
import 'progress_sets.dart';
import 'progress_weeks.dart';

// Period heatmap bins and the per-view numbers of the Progress Muscles
// section (A3, A4, A5). Pure: no database access.
//
// Honest numbers: every value here is a count of distinct working sets.
// Region counts overlap, so nothing here sums them across regions.

/// The per-workout bins of `workloadCountBins`, as inclusive count ranges
/// ({lower, upper}; upper null for the open top bin), read from
/// [workloadCountScore] so a change to the per-workout bins carries over.
final List<({int lower, int? upper})> _workoutBins = () {
  final bins = <({int lower, int? upper})>[];
  var lower = 0;
  var score = workloadCountScore(0);
  // The per-workout scale tops out at "11+"; 1000 is far past any edge.
  for (var count = 1; count <= 1000; count++) {
    final next = workloadCountScore(count);
    if (next != score) {
      bins.add((lower: lower, upper: count - 1));
      lower = count;
      score = next;
    }
  }
  bins.add((lower: lower, upper: null));
  return List<({int lower, int? upper})>.unmodifiable(bins);
}();

/// Period bins, rescaled from the per-workout bins by the period length.
///
/// The rule: a region with [count] sets over [weeks] weeks is coloured as a
/// single workout with `ceil(count / weeks)` sets would be, i.e. by its
/// average sets per week rounded up. Equivalently, each per-workout edge is
/// multiplied by [weeks]: per-workout `0, 1, 2–3, 4–6, 7–10, 11+` becomes
/// `0, 1–4, 5–12, 13–24, 25–40, 41+` over 4 weeks. The labels are absolute
/// set counts for the period, never activation. One week reproduces the
/// per-workout bins exactly.
///
/// Returns the renderer's discrete score (0, .2 … 1), as
/// [workloadCountScore] does.
double progressPeriodScore(int count, int weeks) {
  if (weeks < 1) throw ArgumentError.value(weeks, 'weeks');
  if (count <= 0) return workloadCountScore(0);
  return workloadCountScore((count + weeks - 1) ~/ weeks);
}

/// The bin index (0 = none, last = the open top bin) of [count] over [weeks].
int progressPeriodBin(int count, int weeks) {
  final score = progressPeriodScore(count, weeks);
  return _workoutBins.indexWhere(
    (bin) => workloadCountScore(bin.lower) == score,
  );
}

/// The legend labels of the period bins over [weeks], lowest first, in the
/// per-workout style (`0`, `1–4`, `5–12`, …, `41+`).
List<String> progressPeriodBinLabels(int weeks) {
  if (weeks < 1) throw ArgumentError.value(weeks, 'weeks');
  return [
    for (final bin in _workoutBins)
      () {
        final lower = bin.lower == 0 ? 0 : (bin.lower - 1) * weeks + 1;
        final upper = bin.upper == null ? null : bin.upper! * weeks;
        if (upper == null) return '$lower+';
        if (upper == lower) return '$lower';
        return '$lower–$upper';
      }(),
  ];
}

/// What the Muscles section shows for one period and role (one "view").
final class ProgressMusclesView {
  ProgressMusclesView._({
    required this.weeks,
    required this.role,
    required this.summary,
    required Map<WorkloadMuscle, int> periodCounts,
    required this.eligibleSets,
    required this.attributedSets,
    required this.hasAnyRows,
  }) : periodCounts = Map.unmodifiable(periodCounts);

  /// The period length (4, 12 or 26).
  final int weeks;
  final ProgressRoleFilter role;

  /// The data layer's summary for the period (weekly series per region).
  final ProgressMuscleSummary summary;

  bool get isReady => summary.isReady;
  WorkloadAvailability get availability => summary.availability;

  /// Distinct strength sets touching each region in the period and [role]:
  /// the heatmap's counts, and the A3 chart's counts summed over its weeks
  /// (each set is in exactly one week). Empty when not ready. Counts overlap
  /// across regions and are never summed.
  final Map<WorkloadMuscle, int> periodCounts;

  /// Working sets in the period (warm-ups never count).
  final int eligibleSets;

  /// Distinct sets in the period that touch at least one strength region
  /// under [role]: "attributed in this view". A set attributed only through
  /// a secondary or stabilizer relationship, or only through a non-strength
  /// kind, is not attributed in the primary view.
  final int attributedSets;

  /// Whether the snapshot holds any working or excluded set at all (false
  /// on a fresh profile).
  final bool hasAnyRows;

  /// "Not attributed to a muscle" in this view.
  int get unattributedSets => eligibleSets - attributedSets;

  /// Some set reaches a region in this view; otherwise the section shows an
  /// empty state instead of a cold body.
  bool get hasAttributedSets => attributedSets > 0;

  /// Weekly counts for [region] under [role], oldest first.
  List<int> weeklyCounts(WorkloadMuscle region) =>
      summary.weeklyCounts(region, role: role);

  /// Period scores for the renderer, per [progressPeriodScore].
  Map<WorkloadMuscle, double> get periodScores => {
    for (final entry in periodCounts.entries)
      entry.key: progressPeriodScore(entry.value, weeks),
  };
}

/// The view for the newest [weeks] weeks of [snapshot] under [role], from
/// [summary] when the caller already holds it for the same snapshot and
/// period (it does not depend on [role]). A supplied [summary] carries its
/// own muscle source, which then decides attribution; [source] applies only
/// when no summary is given.
ProgressMusclesView progressMusclesView(
  ProgressSetsSnapshot snapshot, {
  required int weeks,
  ProgressRoleFilter role = ProgressRoleFilter.primary,
  ProgressMuscleSource source = ProgressMuscleSource.recorded,
  ProgressMuscleSummary? summary,
}) {
  final s =
      summary ?? progressMuscleSummary(snapshot, weeks: weeks, source: source);
  if (!s.isReady) {
    return ProgressMusclesView._(
      weeks: weeks,
      role: role,
      summary: s,
      periodCounts: const {},
      eligibleSets: 0,
      attributedSets: 0,
      hasAnyRows: false,
    );
  }
  final first = snapshot.window.lastWeeks(weeks).first;
  final resolutions = snapshot.resolutions(s.source);
  final rows = [
    for (final row in snapshot.rows)
      if (row.weekStart.compareTo(first) >= 0) row,
  ];
  final attributedKeys = _attributedKeys(rows, resolutions, role);
  final eligible = <String>{}, attributed = <String>{};
  for (final row in rows) {
    eligible.add(row.setId);
    if (attributedKeys.contains(row.muscleKey)) attributed.add(row.setId);
  }
  return ProgressMusclesView._(
    weeks: weeks,
    role: role,
    summary: s,
    periodCounts: {
      for (final entry in s.periodCounts(role: role)!.entries)
        entry.key: entry.value.count,
    },
    eligibleSets: eligible.length,
    attributedSets: attributed.length,
    hasAnyRows: snapshot.rows.isNotEmpty || snapshot.excluded.isNotEmpty,
  );
}

/// The muscle keys whose resolution reaches at least one strength region
/// under [role]. Attribution depends only on a set's resolution, so one
/// unchanged calculation per distinct selection decides it for all its sets.
Set<String> _attributedKeys(
  List<ProgressSetRow> rows,
  Map<String, CatalogMuscleResolution> resolutions,
  ProgressRoleFilter role,
) {
  final firstByKey = <String, ProgressSetRow>{};
  for (final row in rows) {
    firstByKey.putIfAbsent(row.muscleKey, () => row);
  }
  return {
    for (final entry in firstByKey.entries)
      if (progressWorkload([entry.value], resolutions)
          .regionCounts(kind: CatalogMuscleKind.strength, role: role.role)
          .values
          .any((region) => region.count > 0))
        entry.key,
  };
}
