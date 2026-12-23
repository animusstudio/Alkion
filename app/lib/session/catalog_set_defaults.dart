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

/// What a drop of a set of [selection] opens with (supersets and drop sets
/// S10), after the part with the values [before]: the set itself or the drop
/// before it.
///
/// First the load and repetitions of [last], the same drop of the same set in
/// the last workout, whole or not at all: an external load must be lighter
/// than [before]'s. Else an external load above zero opens at 80 % of
/// [before]'s in [loadUnit], the displayed unit (`kg` or `lb`), rounded to
/// 2.5 kg or 5 lb from 20 kg or 40 lb on and to 1 below, one such step less
/// when that is not lighter, and never below 0. Any other load, the
/// repetitions and other measurements open as in [before].
Map<String, CatalogMetricEvidence> catalogDropOpening({
  required CatalogSelectionEvidence selection,
  required Map<String, CatalogMetricEvidence> before,
  required String loadUnit,
  Map<String, CatalogMetricEvidence>? last,
}) {
  const own = ['reported_load', 'repetitions'];
  final external = selection.resistanceSource == 'external';
  final values = {
    for (final metric in selection.profile.metrics)
      if (before[metric] case final value? when _usable(value, metric))
        metric: value,
  };
  final load = values['reported_load'];
  final again =
      last?['repetitions'] != null &&
      own.every(
        (metric) => last![metric] == null || _usable(last[metric]!, metric),
      ) &&
      (!external || _lighter(last!['reported_load'], load));
  if (again) {
    for (final metric in own) {
      values.remove(metric);
      if (last![metric] case final value?) values[metric] = value;
    }
  } else if (external && load != null) {
    values['reported_load'] = _droppedLoad(load, loadUnit);
  }
  return values;
}

/// Whether [a] and [b] hold the same evidence for the same metrics.
bool sameCatalogMetrics(
  Map<String, CatalogMetricEvidence> a,
  Map<String, CatalogMetricEvidence> b,
) =>
    a.length == b.length &&
    a.entries.every((entry) {
      final other = b[entry.key];
      return other != null &&
          other.state == entry.value.state &&
          other.raw == entry.value.raw &&
          other.unit == entry.value.unit;
    });

bool _lighter(CatalogMetricEvidence? load, CatalogMetricEvidence? than) {
  final a = load?.loadKg, b = than?.loadKg;
  return a != null && b != null && a.compareTo(b) < 0;
}

CatalogMetricEvidence _droppedLoad(CatalogMetricEvidence before, String unit) {
  final kg = before.loadKg;
  final raw = before.exact?.displayDouble;
  if (kg == null || raw == null || kg.coefficient <= BigInt.zero) return before;
  const kgPerLb = 0.45359237;
  final from = before.unit == unit
      ? raw
      : unit == 'kg'
      ? raw * kgPerLb
      : raw / kgPerLb;
  final target = from * 4 / 5;
  final step = unit == 'kg'
      ? (target >= 20 ? 2.5 : 1.0)
      : (target >= 40 ? 5.0 : 1.0);
  CatalogMetricEvidence at(double steps) {
    final value = steps <= 0 ? 0.0 : steps * step;
    return CatalogMetricEvidence.fromInput(
      value == value.truncateToDouble()
          ? value.toStringAsFixed(0)
          : value.toStringAsFixed(1),
      metric: 'reported_load',
      unit: unit,
    );
  }

  final steps = (target / step).roundToDouble();
  final rounded = at(steps);
  return _lighter(rounded, before) ? rounded : at(steps - 1);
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
