import '../data/catalog_load_history.dart' show CatalogLastSet;
import '../domain/catalog_execution.dart';
import '../domain/evidence.dart' show ValueState;

/// The values a new catalog set opens with, per metric of [selection]'s
/// measurement profile, in this order:
///
/// 1. for a working set, a slot-fixed value: a [slotTargets] entry, then
///    `repetitions` from [fixedReps] (an authored rep pair with low == high).
///    A warm-up never takes the working prescription; it uses its own history;
/// 2. the same-numbered set of the last session: the [index]-th warm-up for a
///    warm-up, the [index]-th working set for a working set ([lastSets] in
///    `set_number` order);
/// 3. the last session's top set ([lastTop]), for working sets only: a
///    warm-up never inherits the top set's load;
/// 4. nothing: the metric stays absent here; [catalogSetOpening] then
///    carries a log's value or seeds it ([catalogSetSeed]).
///
/// Only `valid` evidence is copied, verbatim (state, raw text and unit), so a
/// prefilled set that is logged stores the same bytes as typing that text.
/// Pure: no input is modified.
Map<String, CatalogMetricEvidence> catalogSetDefaults({
  required CatalogSelectionEvidence selection,
  required bool isWarmup,
  required int index,
  Map<String, CatalogMetricEvidence> slotTargets = const {},
  int? fixedReps,
  List<CatalogLastSet> lastSets = const [],
  Map<String, CatalogMetricEvidence>? lastTop,
}) {
  final sameNumbered = index < 0
      ? null
      : lastSets
            .where((set) => set.isWarmup == isWarmup)
            .elementAtOrNull(index);
  final values = <String, CatalogMetricEvidence>{};
  for (final metric in selection.profile.metrics) {
    final candidates = [
      if (!isWarmup) slotTargets[metric],
      if (metric == 'repetitions' && !isWarmup && fixedReps != null)
        CatalogMetricEvidence.fromInput(
          '$fixedReps',
          metric: metric,
          unit: CatalogMetricEvidence.defaultUnit(metric),
        ),
      sameNumbered?.metrics[metric],
      if (!isWarmup) lastTop?[metric],
    ];
    for (final candidate in candidates) {
      if (candidate != null && _usable(candidate, metric)) {
        values[metric] = candidate;
        break;
      }
    }
  }
  return values;
}

/// Where a pending set's value came from when neither the plan nor history
/// gave one (`docs/plans/2026-12-18-live-workout-usability.md`, D1).
/// A value without a mark is the set's own: from the plan, history, the
/// user, or a draft written before marks existed. Only marked values follow
/// a log.
enum CatalogValueOrigin {
  /// [catalogSetSeed]: the plan's low rep end or 8, and a load of 0.
  seed,

  /// A logged set's value, carried to the pending sets of its kind.
  carried,
}

/// The metrics [catalogSetSeed] can open, where the profile requires them;
/// other measurements stay unset.
const catalogSeedMetrics = {'repetitions', 'reported_load'};

/// The repetitions a set opens with when the plan has no rep range.
const catalogSeedRepetitions = 8;

/// The seed of a new set, for the REQUIRED metrics of [selection]'s profile
/// among [catalogSeedMetrics]: `repetitions` at [planRepLow] (the low end of
/// the slot's rep range) for a working set, else [catalogSeedRepetitions]; a
/// warm-up never takes the working prescription, so it always opens at
/// [catalogSeedRepetitions]. `reported_load` opens at `0` in [loadUnit], the
/// displayed unit (`kg` or `lb`). Each value is the evidence typing its text
/// in that unit authors.
///
/// An optional measurement is never seeded: a logged seed is stored as if
/// typed, so seeding one would store a load or a rep count the user never
/// chose (a plank's load, a rope's repetitions, a pull-up's added load). It
/// stays unset until the user gives it, and then a log carries it.
Map<String, CatalogMetricEvidence> catalogSetSeed({
  required CatalogSelectionEvidence selection,
  required bool isWarmup,
  required String loadUnit,
  int? planRepLow,
}) {
  final reps = !isWarmup && planRepLow != null && planRepLow > 0
      ? planRepLow
      : catalogSeedRepetitions;
  final metrics = selection.profile.requiredMetrics;
  return {
    if (metrics.contains('repetitions'))
      'repetitions': CatalogMetricEvidence.fromInput(
        '$reps',
        metric: 'repetitions',
        unit: CatalogMetricEvidence.defaultUnit('repetitions'),
      ),
    if (metrics.contains('reported_load'))
      'reported_load': CatalogMetricEvidence.fromInput(
        '0',
        metric: 'reported_load',
        unit: loadUnit,
      ),
  };
}

/// What a set opens with, per metric of [selection]'s profile: the
/// [catalogSetDefaults] value (the plan or history, no mark), else a valid
/// [carried] value (a log's, marked [CatalogValueOrigin.carried]), else the
/// [seed] (marked [CatalogValueOrigin.seed]), else nothing.
({
  Map<String, CatalogMetricEvidence> metrics,
  Map<String, CatalogValueOrigin> origins,
})
catalogSetOpening({
  required CatalogSelectionEvidence selection,
  required Map<String, CatalogMetricEvidence> defaults,
  Map<String, CatalogMetricEvidence> carried = const {},
  Map<String, CatalogMetricEvidence> seed = const {},
}) {
  final metrics = <String, CatalogMetricEvidence>{};
  final origins = <String, CatalogValueOrigin>{};
  for (final metric in selection.profile.metrics) {
    if (defaults[metric] case final value?) {
      metrics[metric] = value;
    } else if (carried[metric] case final value? when _usable(value, metric)) {
      metrics[metric] = value;
      origins[metric] = CatalogValueOrigin.carried;
    } else if (seed[metric] case final value?) {
      metrics[metric] = value;
      origins[metric] = CatalogValueOrigin.seed;
    }
  }
  return (metrics: metrics, origins: origins);
}

/// Whether [value] is valid evidence for [metric], the only kind a set opens
/// with or carries.
bool catalogValueUsable(CatalogMetricEvidence value, String metric) =>
    _usable(value, metric);

bool _usable(CatalogMetricEvidence value, String metric) {
  if (value.state != ValueState.valid) return false;
  try {
    value.validate(metric);
    return true;
  } on FormatException {
    return false;
  }
}
