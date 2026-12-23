import '../domain/evidence.dart';
import '../domain/catalog_execution.dart';
import '../domain/supersets.dart';
import 'history_numeric_evidence.dart';

// Retained display models. Exact evidence is the source of untouched writes.
//
// Retained legacy/import rows use `Map<String, dynamic>` with:
// - NUMERIC columns → TEXT, and may be '' or NULL. Parse via `double.tryParse`,
//   NEVER `double.parse` — `double.parse('')` throws and one bad row kills the
//   whole list stream's map() (this crashed the catalog in v0.12.10).
// - boolean columns → int 0/1 (compare with `!= 0`)
// - dates/timestamps → TEXT (ISO-8601)

/// Retained source calendars may be unavailable; never normalize a rollover.
bool hasQualifiedCalendarDay(String? value) {
  if (value == null) {
    return false;
  }
  try {
    CalendarDay(value);
    return true;
  } catch (_) {
    return false;
  }
}

// ── RIR adapter ──────────────────────────────────────────────────────────────

/// Parses a RIR display string into a `(low, high)` record.
///
/// `'1'` → `(low: 1, high: 1)`, `'0–1'` or `'1–0'` → `(low: 0, high: 1)`.
/// Normalizes so `low <= high`.
/// Throws on empty / partial / non-numeric input.
({int low, int high}) rirParse(String s) {
  // Handle both hyphen '-' and en-dash '–'
  final parts = s.split(RegExp(r'[-–]'));
  if (parts.length == 1) {
    final v = int.parse(parts[0].trim());
    return (low: v, high: v);
  }
  final a = int.parse(parts[0].trim());
  final b = int.parse(parts[1].trim());
  return a <= b ? (low: a, high: b) : (low: b, high: a);
}

/// Converts a RIR (low, high) pair to a display string.
///
/// `low == high` → `'$low'`, otherwise `'$low–$high'` (en-dash).
String rirToString(int low, int high) {
  return low == high ? '$low' : '$low–$high';
}

/// The RIR range, 0–5: the bounds of every RIR picker and editor stepper.
const int rirMin = 0;
const int rirMax = 5;

/// A RIR range with its bounds in order: an inverted pair (from old data) is
/// swapped rather than trusted.
({int low, int high}) rirOrdered(int a, int b) =>
    a <= b ? (low: a, high: b) : (low: b, high: a);

/// The range after the low bound is set to [v] (stepped or typed), clamped to
/// [rirMin]–[rirMax]. A low past [high] drags the high along, so the range
/// stays ordered.
({int low, int high}) rirWithLow(int low, int high, int v) {
  final l = v.clamp(rirMin, rirMax);
  return (low: l, high: high < l ? l : high);
}

/// The range after the high bound is set to [v], clamped to [rirMin]–[rirMax].
/// A high below [low] drags the low down with it.
({int low, int high}) rirWithHigh(int low, int high, int v) {
  final h = v.clamp(rirMin, rirMax);
  return (low: low > h ? h : low, high: h);
}

/// Persisted RIR policies. Null alone retains the pre-policy slot override
/// semantics. Unknown strings are never interpreted as inheritance.
abstract final class RirPolicy {
  static const inherit = 'inherit';
  static const off = 'off';
  static const target = 'target';
}

enum RirTargetState { absent, available, unavailable }

// ── Exercise ─────────────────────────────────────────────────────────────────

class Exercise {
  final String id;
  final String name;
  final String slug;
  final String? equip;
  final bool compound;
  final int? defaultRepLow;
  final int? defaultRepHigh;
  final int? defaultWarmupSets;
  final int? defaultWorkingSets;
  final int? defaultRirLow;
  final int? defaultRirHigh;
  final int? defaultRestSeconds;
  final bool isTemplate;
  final int? localRevision;
  final Map<String, Object?> rawFields;
  final CatalogExecutionDefinition? executionDefinition;
  CatalogMeasurementProfileEvidence? get measurementProfile =>
      executionDefinition?.profile;

  const Exercise({
    required this.id,
    required this.name,
    required this.slug,
    this.equip,
    required this.compound,
    this.defaultRepLow,
    this.defaultRepHigh,
    this.defaultWarmupSets,
    this.defaultWorkingSets,
    this.defaultRirLow,
    this.defaultRirHigh,
    this.defaultRestSeconds,
    required this.isTemplate,
    this.localRevision,
    this.rawFields = const {},
    this.executionDefinition,
  });

  factory Exercise.fromRow(Map<String, dynamic> row) {
    return Exercise(
      id: row['id'] as String,
      name: row['name'] as String,
      slug: row['slug'] as String? ?? '',
      equip: row['equip'] as String?,
      compound: (row['compound'] as int? ?? 0) != 0,
      defaultRepLow: row['default_rep_low'] is int
          ? row['default_rep_low'] as int
          : null,
      defaultRepHigh: row['default_rep_high'] is int
          ? row['default_rep_high'] as int
          : null,
      defaultWarmupSets: row['default_warmup_sets'] as int?,
      defaultWorkingSets: row['default_working_sets'] as int?,
      defaultRirLow: row['default_rir_low'] is int
          ? row['default_rir_low'] as int
          : null,
      defaultRirHigh: row['default_rir_high'] is int
          ? row['default_rir_high'] as int
          : null,
      defaultRestSeconds: row['default_rest_seconds'] as int?,
      isTemplate: (row['is_template'] as int? ?? 0) != 0,
      localRevision: row['revision'] as int?,
      rawFields: Map.unmodifiable(row),
      executionDefinition: row['execution_definition_bytes'] == null
          ? null
          : CatalogExecutionDefinition.fromJson(
              decodeCatalogBytes(row['execution_definition_bytes']!),
            ),
    );
  }
}

/// The `superset_id` of a stored row, or null when it holds no text.
String? _supersetIdOf(Map<String, dynamic> row) =>
    row['superset_id'] is String ? row['superset_id'] as String : null;

// ── Slot (from day_template_items) ───────────────────────────────────────────

/// The most drops a plan slot can ask for (supersets and drop sets S4).
const maxPlannedDrops = 5;

class Slot {
  /// The row id from `day_template_items`; null for slots not loaded from DB.
  final String? id;
  final String exerciseId;
  final int position;
  final int? workSets;
  final int? warmupSets;
  final int? repLow;
  final int? repHigh;
  final int? rirLow;
  final int? rirHigh;
  final String? rirPolicy;
  final int? localRevision;
  final Map<String, Object?> rawFields;
  final CatalogSelectionEvidence? catalog;
  final Map<String, CatalogMetricEvidence> catalogTargets;

  /// The stored `superset_id`. Alone it means nothing: [slotSupersets] reads
  /// which slots of the day form a superset.
  final String? supersetId;

  /// The stored `target_drops`, any number. [plannedDrops] reads it.
  final int? targetDrops;

  /// How many drops follow the last working set (1 to 5), or null: also for
  /// any other stored number, and for a slot whose sets can have no drops.
  int? get plannedDrops => switch (targetDrops) {
    final int drops
        when drops >= 1 &&
            drops <= maxPlannedDrops &&
            (catalog?.offersDrops ?? false) =>
      drops,
    _ => null,
  };

  const Slot({
    this.id,
    required this.exerciseId,
    required this.position,
    this.workSets,
    this.warmupSets,
    this.repLow,
    this.repHigh,
    this.rirLow,
    this.rirHigh,
    this.rirPolicy,
    this.localRevision,
    this.rawFields = const {},
    this.catalog,
    this.catalogTargets = const {},
    this.supersetId,
    this.targetDrops,
  });

  factory Slot.fromRow(Map<String, dynamic> row) {
    final catalog = row['catalog_selection_bytes'] == null
        ? null
        : CatalogSelectionEvidence.fromJson(
            decodeCatalogBytes(row['catalog_selection_bytes']!),
          );
    return Slot(
      id: row['id'] as String?,
      exerciseId: row['exercise_id'] as String,
      position: row['position'] as int? ?? 0,
      workSets: row['target_working_sets'] as int?,
      warmupSets: row['target_warmup_sets'] as int?,
      repLow: row['target_rep_low'] is int
          ? row['target_rep_low'] as int
          : null,
      repHigh: row['target_rep_high'] is int
          ? row['target_rep_high'] as int
          : null,
      rirLow: row['target_rir_low'] is int
          ? row['target_rir_low'] as int
          : null,
      rirHigh: row['target_rir_high'] is int
          ? row['target_rir_high'] as int
          : null,
      rirPolicy: row['rir_policy']?.toString(),
      localRevision: row['revision'] as int?,
      rawFields: Map.unmodifiable(row),
      catalog: catalog,
      catalogTargets: row['catalog_targets_bytes'] == null
          ? const {}
          : decodeCatalogTargets(
              row['catalog_targets_bytes']!,
              catalog ??
                  (throw const FormatException('Targets without selection')),
            ),
      supersetId: _supersetIdOf(row),
      targetDrops: row['target_drops'] is int
          ? row['target_drops'] as int
          : null,
    );
  }
}

// ── ResolvedSlot ─────────────────────────────────────────────────────────────

/// A resolved slot with an optional qualified RIR target. Raw evidence lives
/// on the source Slot/Exercise; unavailable never becomes an invented target.
class ResolvedSlot {
  final Exercise exercise;
  final int workSets;
  final int warmupSets;
  final int repLow;
  final int repHigh;
  final int? rirLow;
  final int? rirHigh;
  final RirTargetState? _rirState;
  RirTargetState get rirState =>
      _rirState ??
      (rirLow != null && rirHigh != null
          ? RirTargetState.available
          : RirTargetState.absent);
  final String? rirPolicy;
  bool get hasRirTarget =>
      rirState == RirTargetState.available && rirLow != null && rirHigh != null;
  bool get rirUnavailable => rirState == RirTargetState.unavailable;

  const ResolvedSlot({
    required this.exercise,
    required this.workSets,
    required this.warmupSets,
    required this.repLow,
    required this.repHigh,
    required this.rirLow,
    required this.rirHigh,
    RirTargetState? rirState,
    this.rirPolicy,
  }) : _rirState = rirState;
}

// ── DayTemplate ──────────────────────────────────────────────────────────────

class DayTemplate {
  final String id;
  final String? slug;
  final String name;
  final String? focus;
  final int? scheduledWeekday;
  final int position;
  final List<Slot> slots;
  final bool isTemplate;
  final int? localRevision;
  final String? notes;

  /// null is an unknown/unqualified flag, distinct from explicitly inactive.
  final bool? active;
  bool get isActive => active == true;
  final Map<String, Object?> rawFields;

  const DayTemplate({
    required this.id,
    this.slug,
    required this.name,
    this.focus,
    this.scheduledWeekday,
    required this.position,
    required this.slots,
    this.isTemplate = false,
    this.localRevision,
    this.notes,
    this.active = true,
    this.rawFields = const {},
  });
}

// ── Draft models (for plan editors) ──────────────────────────────────────────

/// Mutable draft for a single slot in a training day. [itemId] is null for new
/// slots; non-null for slots loaded from the DB (carry their row id for PATCH).
class SlotDraft {
  String? itemId;
  String exerciseId;
  int? workSets;
  int? warmupSets;
  int? repLow;
  int? repHigh;
  int? rirLow;
  int? rirHigh;
  String? rirPolicy;
  int? localRevision;
  Map<String, Object?> rawFields;
  Set<String>? changedFields;
  CatalogSelectionEvidence? catalog;
  Map<String, CatalogMetricEvidence> catalogTargets;

  /// `superset_id` and `target_drops` as Save writes them; a slot loaded from
  /// the DB names a changed one in [changedFields]. Save writes no ID that
  /// forms no superset.
  String? supersetId;
  int? targetDrops;

  SlotDraft({
    this.itemId,
    required this.exerciseId,
    this.workSets,
    this.warmupSets,
    this.repLow,
    this.repHigh,
    this.rirLow,
    this.rirHigh,
    this.rirPolicy,
    this.localRevision,
    this.rawFields = const {},
    this.changedFields,
    this.catalog,
    this.catalogTargets = const {},
    this.supersetId,
    this.targetDrops,
  });
}

/// Mutable draft for a training day (DayTemplate).
class DayDraft {
  String name;
  String? focus;
  int? weekday;
  List<SlotDraft> slots;
  int? localRevision;
  String? notes;
  Map<String, Object?> rawFields;
  Set<String>? changedFields;

  DayDraft({
    required this.name,
    this.focus,
    this.weekday,
    required this.slots,
    this.localRevision,
    this.notes,
    this.rawFields = const {},
    this.changedFields,
  });
}

/// Mutable draft for an exercise.
class ExerciseDraft {
  String? id;
  String name;
  String? equip;
  bool compound;
  int? defaultRepLow;
  int? defaultRepHigh;
  int? defaultWarmupSets;
  int? defaultWorkingSets;
  int? defaultRirLow;
  int? defaultRirHigh;
  int? defaultRestSeconds;
  int? localRevision;
  CatalogExecutionDefinition? executionDefinition;

  ExerciseDraft({
    this.id,
    required this.name,
    this.equip,
    required this.compound,
    this.defaultRepLow,
    this.defaultRepHigh,
    this.defaultWarmupSets,
    this.defaultWorkingSets,
    this.defaultRirLow,
    this.defaultRirHigh,
    this.defaultRestSeconds,
    this.localRevision,
    this.executionDefinition,
    this.rawFields = const {},
    this.changedFields,
  });
  Map<String, Object?> rawFields;
  Set<String>? changedFields;
}

// ── LoggedSet ────────────────────────────────────────────────────────────────

class LoggedSet {
  final String id;
  final String exerciseId;
  final int setNumber;
  final double weightKg;
  final int reps;
  final int? rir;
  final bool isWarmup;
  final bool isTopSet;
  final bool isPr;
  final CatalogSetEvidence? catalog;
  final String? blockId, originSlotId;
  final int? originSlotRevision;

  /// The stored `superset_id`. Alone it means nothing: [setSupersets] reads
  /// which exercises of the workout form a superset.
  final String? supersetId;

  /// weightKg may show the named legacy zero fallback; this evidence never does.
  final DecimalEvidence? weightEvidence;
  final Map<String, Object?> rawFields;
  final int? localRevision;
  final int? workoutRevision;
  final FieldEvidence? repsEvidence;
  final FieldEvidence? setNumberEvidence;
  int? get qualifiedSetNumber => setNumberEvidence == null
      ? setNumber
      : setNumberEvidence!.raw is int
      ? setNumberEvidence!.raw as int
      : null;
  bool get repsAvailable => repsEvidence == null || repsEvidence!.raw is int;
  bool get weightAvailable =>
      weightEvidence == null ||
      weightEvidence!.state == ValueState.valid &&
          weightEvidence!.exact?.displayDouble?.isFinite == true;

  /// History's exact load in kg, or null when unknown. Valid decimal text is
  /// known even when no double can show it; a set built without evidence
  /// keeps the [weightAvailable] convention through its double's exact value.
  HistoryDecimal? get historyLoadKg {
    final evidence = weightEvidence;
    if (evidence == null) {
      return HistoryDecimal.ofDouble(weightKg);
    }
    final exact = evidence.state == ValueState.valid ? evidence.exact : null;
    return exact == null ? null : HistoryDecimal.of(exact);
  }

  const LoggedSet({
    required this.id,
    required this.exerciseId,
    required this.setNumber,
    required this.weightKg,
    required this.reps,
    this.rir,
    required this.isWarmup,
    required this.isTopSet,
    required this.isPr,
    this.weightEvidence,
    this.rawFields = const {},
    this.localRevision,
    this.workoutRevision,
    this.repsEvidence,
    this.setNumberEvidence,
    this.catalog,
    this.blockId,
    this.originSlotId,
    this.originSlotRevision,
    this.supersetId,
  });

  /// Synchronous: a row whose catalog evidence references a selection needs
  /// [catalog] already resolved over the read's rows. Without it, only
  /// evidence that embeds its selection decodes.
  factory LoggedSet.fromRow(
    Map<String, dynamic> row, {
    CatalogSetResolver? catalog,
  }) {
    final wt = row['weight_kg'];
    final bytes = row['catalog_set_bytes'];
    final evidence = bytes == null
        ? null
        : (catalog ?? CatalogSetResolver.preResolved()).decode(bytes);
    return LoggedSet(
      id: row['id'] as String,
      exerciseId: row['exercise_id'] as String,
      setNumber: row['set_number'] is int ? row['set_number'] as int : 0,
      weightKg: double.tryParse(wt?.toString() ?? '') ?? 0.0,
      reps: row['reps'] is int ? row['reps'] as int : 0,
      rir: row['rir'] is int ? row['rir'] as int : null,
      isWarmup: row['is_warmup'] is int && row['is_warmup'] != 0,
      // Only the stored catalog derived result flags a set; the sets
      // table's is_top_set/is_pr stay 0 for catalog sets.
      isTopSet: row['catalog_top'] is int && row['catalog_top'] != 0,
      isPr: row['catalog_pr'] is int && row['catalog_pr'] != 0,
      rawFields: Map.unmodifiable(row),
      localRevision: row['revision'] as int?,
      workoutRevision: row['workout_revision'] as int?,
      weightEvidence: DecimalEvidence.fromRow(row, 'weight_kg'),
      repsEvidence: _integerEvidence(row, 'reps'),
      setNumberEvidence: _integerEvidence(row, 'set_number'),
      catalog: evidence,
      blockId: row['block_id'] as String?,
      originSlotId: row['origin_slot_id'] as String?,
      originSlotRevision: row['origin_slot_revision'] as int?,
      supersetId: _supersetIdOf(row),
    );
  }
}

/// The supersets of a day's [slots], in their order. Each slot is an exercise.
List<Superset<Slot>> slotSupersets(List<Slot> slots) =>
    readSupersets(slots, block: (s) => s, supersetId: (s) => s.supersetId);

/// The supersets of a workout's live [sets], by block, read in the order of
/// their set numbers whatever order they come in. A set without a block ID
/// counts for its exercise.
List<Superset<String>> setSupersets(Iterable<LoggedSet> sets) => readSupersets(
  [...sets]..sort((a, b) {
    final order = a.setNumber.compareTo(b.setNumber);
    return order != 0 ? order : a.id.compareTo(b.id);
  }),
  block: (s) => s.blockId ?? s.exerciseId,
  supersetId: (s) => s.supersetId,
);

/// The exact load (kg) and reps a catalog working set counts with by its own
/// values, without its drops: the one rule Progress, PRs and volume share. It
/// counts only when its selection supports load progression (`load_reps`,
/// `external`, `reported_mass`), `reported_load` has an exact kg value and
/// `repetitions` is a valid positive integer. Any other set (bodyweight,
/// assistance, band or unknown resistance, a missing or invalid value) is
/// null: unknown, never zero. Whether the set is a warm-up is for the caller
/// to decide.
CatalogPartLoad? catalogWorkingLoad(CatalogSetEvidence evidence) =>
    _partLoad(evidence.selection, evidence.metrics);

/// The exact load (kg) and reps of one part of a set.
typedef CatalogPartLoad = ({ExactDecimal load, int reps});

/// What a catalog working set counts with for lifted weight: its own load and
/// reps, then those of each drop, each by the rule of [catalogWorkingLoad].
/// Null when one of them cannot be counted: the weight of the whole set is
/// then unknown, never partly counted. Everything else reads
/// [catalogWorkingLoad].
List<CatalogPartLoad>? catalogLiftedParts(CatalogSetEvidence evidence) {
  final parts = <CatalogPartLoad>[];
  for (final part in [evidence.metrics, ...evidence.drops]) {
    final counted = _partLoad(evidence.selection, part);
    if (counted == null) return null;
    parts.add(counted);
  }
  return parts;
}

/// [catalogLiftedParts] in kg as a double, or null when it is unknown or no
/// double can show one of its loads.
double? catalogLiftedKg(CatalogSetEvidence evidence) {
  final parts = catalogLiftedParts(evidence);
  if (parts == null) return null;
  var total = 0.0;
  for (final part in parts) {
    final kg = part.load.displayDouble;
    if (kg == null || !kg.isFinite) return null;
    total += kg * part.reps;
  }
  return total;
}

CatalogPartLoad? _partLoad(
  CatalogSelectionEvidence selection,
  Map<String, CatalogMetricEvidence> metrics,
) {
  if (!selection.supportsLoadProgression) return null;
  final load = metrics['reported_load']?.loadKg;
  final repetition = metrics['repetitions'];
  final reps = repetition?.state == ValueState.valid
      ? int.tryParse(repetition!.raw as String)
      : null;
  return load != null && reps != null && reps > 0
      ? (load: load, reps: reps)
      : null;
}

/// Coverage of the sets' volume: a catalog set by its evidence
/// ([catalogLiftedKg]), any other by its numeric `weight_kg`/`reps`
/// fields. The old formatter may display zero; only [knownSubtotal]
/// describes values supported by evidence.
class CompatibilityCoverage {
  const CompatibilityCoverage({
    required this.total,
    required this.known,
    required this.knownSubtotal,
  });
  final int total, known;
  final double knownSubtotal;
  bool get complete => known == total;
  bool get unavailable => total > 0 && known == 0;
  factory CompatibilityCoverage.sets(Iterable<LoggedSet> sets) {
    var total = 0, known = 0;
    var subtotal = 0.0;
    for (final set in sets.where((s) => !s.isWarmup)) {
      total++;
      if (set.catalog case final evidence?) {
        final kg = catalogLiftedKg(evidence);
        if (_warmupKnown(set) && kg != null) {
          known++;
          subtotal += kg;
        }
        continue;
      }
      final weight = set.weightEvidence;
      final reps = set.repsEvidence;
      final validWeight =
          weight == null ||
          (weight.state == ValueState.valid &&
              weight.exact?.displayDouble?.isFinite == true);
      final validReps =
          reps == null || (reps.state == ValueState.valid && reps.raw is int);
      if (validWeight && validReps && _warmupKnown(set)) {
        known++;
        subtotal += set.weightKg * set.reps;
      }
    }
    return CompatibilityCoverage(
      total: total,
      known: known,
      knownSubtotal: subtotal,
    );
  }
}

/// Whether [set]'s stored `is_warmup` is an integer. A working set without
/// one is unknown for volume.
bool _warmupKnown(LoggedSet set) =>
    set.rawFields.isEmpty || set.rawFields['is_warmup'] is int;

/// History volume evidence of one session's live sets. A warm-up (integer
/// `is_warmup` other than 0) is excluded. A working set is known only with an
/// integer `is_warmup` and, for a catalog set, the parts [catalogLiftedParts]
/// counts, or for any other set an exact load and integer reps; otherwise it
/// counts in the total and never as zero. A set with drops counts once.
HistoryVolumeEvidence historyVolumeOf(Iterable<LoggedSet> sets) {
  var evidence = HistoryVolumeEvidence.empty;
  for (final set in sets.where((s) => !s.isWarmup)) {
    final HistoryDecimal? contribution;
    if (set.catalog case final catalog?) {
      contribution = catalogLiftedParts(catalog)
          ?.map((part) => HistoryDecimal.of(part.load).times(part.reps))
          .reduce((a, b) => a + b);
    } else {
      final load = set.historyLoadKg;
      contribution = load != null && set.repsAvailable
          ? load.times(set.reps)
          : null;
    }
    evidence = evidence.add(_warmupKnown(set) ? contribution : null);
  }
  return evidence;
}

// ── ExerciseBlockData ─────────────────────────────────────────────────────────

/// Aggregated data for one exercise within a session (for the summary/history views).
class ExerciseBlockData {
  String? get blockId => sets.isEmpty ? null : sets.first.blockId;
  CatalogSelectionEvidence? get catalog =>
      sets.isEmpty ? null : sets.first.catalog?.selection;
  final String exerciseId;
  final List<LoggedSet> sets;
  final double topWeight;
  final int topReps;
  final bool isPr;
  CompatibilityCoverage get coverage => CompatibilityCoverage.sets(sets);

  const ExerciseBlockData({
    required this.exerciseId,
    required this.sets,
    required this.topWeight,
    required this.topReps,
    required this.isPr,
  });
}

// ── SessionSummaryRow ─────────────────────────────────────────────────────────

class SessionSummaryRow {
  final String id;
  final int? localRevision;
  final String date;
  final String? splitLabel;
  final String? dayTemplateId;
  final int? durationMin;
  final FieldEvidence? durationEvidence;
  final Map<String, Object?> rawFields;

  final FieldEvidence? dateEvidence;
  bool get dateAvailable => hasQualifiedCalendarDay(date);
  const SessionSummaryRow({
    required this.id,
    this.localRevision,
    required this.date,
    this.dateEvidence,
    this.splitLabel,
    this.dayTemplateId,
    this.durationMin,
    this.durationEvidence,
    this.rawFields = const {},
  });

  factory SessionSummaryRow.fromRow(Map<String, dynamic> row) {
    return SessionSummaryRow(
      id: row['id'] as String,
      localRevision: row['revision'] as int?,
      date: row['date']?.toString() ?? '',
      dateEvidence: FieldEvidence.fromRow(row, 'date'),
      splitLabel: row['split_label'] as String?,
      dayTemplateId: row['day_template_id'] as String?,
      durationMin: row['duration_min'] is int
          ? row['duration_min'] as int
          : null,
      durationEvidence: _integerEvidence(row, 'duration_min'),
      rawFields: Map.unmodifiable(row),
    );
  }
}

// ── BodyweightEntry ───────────────────────────────────────────────────────────

class BodyweightEntry {
  final String date;

  /// Compatibility display value only. Unavailable evidence has no number.
  final double? weightKg;
  final String? id;
  final int? localRevision;
  final DecimalEvidence? weightEvidence;

  final FieldEvidence? dateEvidence;
  bool get dateAvailable => hasQualifiedCalendarDay(date);
  const BodyweightEntry({
    required this.date,
    this.dateEvidence,
    required this.weightKg,
    this.id,
    this.localRevision,
    this.weightEvidence,
  });

  factory BodyweightEntry.fromRow(Map<String, dynamic> row) {
    final evidence = DecimalEvidence.fromRow(row, 'weight_kg');
    final numeric = evidence.state == ValueState.valid
        ? evidence.exact?.displayDouble
        : null;
    return BodyweightEntry(
      date: row['date']?.toString() ?? '',
      dateEvidence: FieldEvidence.fromRow(row, 'date'),
      weightKg: numeric != null && numeric.isFinite ? numeric : null,
      id: row['id'] as String?,
      localRevision: row['revision'] as int?,
      weightEvidence: evidence,
    );
  }
}

// ── HistorySessionRow ─────────────────────────────────────────────────────────

class HistorySessionRow {
  final String id, date;
  final int? localRevision;
  final bool orderUncertain;
  final String? splitLabel;
  final int? durationMin;
  final FieldEvidence? durationEvidence;
  final Map<String, Object?> rawFields;
  final int exerciseCount;
  final int prCount;

  /// Legacy SQL tonnage, kept as a named compatibility value. Not for
  /// display: it can be infinite, NaN or a substituted zero. History reads
  /// [volumeEvidence].
  final double tonnageKg;
  final CompatibilityCoverage? coverage;

  /// Exact History volume evidence. Rows read from storage carry it; a row
  /// built without it has an unknown volume, never zero.
  final HistoryVolumeEvidence? volumeEvidence;
  final FieldEvidence? dateEvidence;
  bool get dateAvailable => hasQualifiedCalendarDay(date);
  HistorySessionRow({
    required this.id,
    this.localRevision,
    this.orderUncertain = false,
    required this.date,
    this.dateEvidence,
    this.splitLabel,
    this.durationMin,
    this.durationEvidence,
    this.rawFields = const {},
    required this.exerciseCount,
    required this.prCount,
    required this.tonnageKg,
    this.coverage,
    this.volumeEvidence,
  });
  factory HistorySessionRow.fromRow(Map<String, dynamic> r) =>
      HistorySessionRow(
        id: r['id'] as String,
        localRevision: r['revision'] as int?,
        orderUncertain: r['order_uncertain'] == 1,
        date: r['date']?.toString() ?? '',
        dateEvidence: FieldEvidence.fromRow(r, 'date'),
        splitLabel: r['split_label'] as String?,
        durationMin: r['duration_min'] is int ? r['duration_min'] as int : null,
        durationEvidence: _integerEvidence(r, 'duration_min'),
        rawFields: Map.unmodifiable(r),
        exerciseCount: (r['ex_count'] as num?)?.toInt() ?? 0,
        prCount: (r['pr_count'] as num?)?.toInt() ?? 0,
        tonnageKg: (r['tonnage'] as num?)?.toDouble() ?? 0,
      );
}

// ── ProgressPoint ─────────────────────────────────────────────────────────────

class ProgressPoint {
  final String date;
  final double topWeightKg;
  final int topReps;
  final bool isPr;
  final double volumeKg;
  final CompatibilityCoverage? coverage;
  final bool topAvailable;

  final FieldEvidence? dateEvidence;
  bool get dateAvailable => hasQualifiedCalendarDay(date);
  const ProgressPoint({
    required this.date,
    this.dateEvidence,
    required this.topWeightKg,
    required this.topReps,
    required this.isPr,
    required this.volumeKg,
    this.coverage,
    this.topAvailable = true,
  });

  factory ProgressPoint.fromRow(Map<String, dynamic> r) => ProgressPoint(
    date: r['date']?.toString() ?? '',
    dateEvidence: FieldEvidence.fromRow(r, 'date'),
    topWeightKg: (r['top_weight'] as num?)?.toDouble() ?? 0,
    topReps: (r['top_reps'] as num?)?.toInt() ?? 0,
    isPr: ((r['is_pr'] as num?) ?? 0) != 0,
    volumeKg: (r['volume'] as num?)?.toDouble() ?? 0,
  );
}

/// Epley formula: estimated 1-rep max in kg (rounded to nearest kg).
int est1rm(double weightKg, int reps) => (weightKg * (1 + reps / 30)).round();

// ── MuscleTarget ──────────────────────────────────────────────────────────────

class MuscleTarget {
  final String id;
  final String muscle;
  final int targetSets;
  final int? localRevision;

  const MuscleTarget({
    required this.id,
    required this.muscle,
    required this.targetSets,
    this.localRevision,
  });

  factory MuscleTarget.fromRow(Map<String, dynamic> row) {
    return MuscleTarget(
      id: row['id'] as String,
      muscle: row['muscle'] as String,
      targetSets: row['target_sets'] as int? ?? 0,
      localRevision: row['revision'] as int?,
    );
  }
}

FieldEvidence _integerEvidence(Map<String, dynamic> row, String key) {
  final evidence = FieldEvidence.fromRow(row, key);
  return evidence.state == ValueState.valid && evidence.raw is! int
      ? FieldEvidence(ValueState.invalid, raw: evidence.raw)
      : evidence;
}
