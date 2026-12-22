import 'dart:async';
import 'dart:collection';
import 'notification_action.dart';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../data/active_session_draft.dart';
import '../catalog/catalog.dart';
import '../data/day_template_repository.dart'; // resolveSlot, DayTemplate
import '../data/exercise_repository.dart';
import '../data/finished_session_store.dart';
import '../data/models.dart';
import '../data/session_repository.dart';
import '../data/session_writer.dart';
import '../util/calendar_keys.dart';
import '../util/prescription_format.dart';
import '../store/local_store.dart';
import '../domain/catalog_execution.dart';
import '../domain/local_action.dart';
import '../domain/supersets.dart' show SupersetsByBlock;
import '../domain/evidence.dart';
import '../data/catalog_execution_repository.dart';
import '../data/catalog_load_history.dart' show readCatalogLoadReference;
import 'catalog_set_defaults.dart';
import 'workout_order.dart';

const uuid = Uuid();

void _draftFields(Map<String, dynamic> json, Set<String> fields) {
  if (json.keys.any((key) => !fields.contains(key))) {
    throw const FormatException('Unknown session draft field');
  }
}

// ── Pure helpers ─────────────────────────────────────────────────────────────

/// Conservative fresh-generation limits, independent of imported/resumed data.
const freshTemplateSlotLimit = 100;
const freshGeneratedSetLimit = 1000;

enum FreshSessionLimit { workingSets, warmupSets, templateSlots, generatedSets }

/// A prescription needs explicit correction; the source remains untouched.
class FreshSessionLimitException implements Exception {
  const FreshSessionLimitException(this.limit, {this.count, this.exerciseName});
  final FreshSessionLimit limit;
  final int? count;
  final String? exerciseName;
}

/// Throws the named [FreshSessionLimit.workingSets] or
/// [FreshSessionLimit.warmupSets] limit, with its count and exercise name,
/// when [resolved] asks for no working sets or more than 99 of either.
void _validateSetCounts(ResolvedSlot resolved) {
  if (resolved.workSets < 1 || resolved.workSets > 99) {
    throw FreshSessionLimitException(
      FreshSessionLimit.workingSets,
      count: resolved.workSets,
      exerciseName: resolved.exercise.name,
    );
  }
  if (resolved.warmupSets < 0 || resolved.warmupSets > 99) {
    throw FreshSessionLimitException(
      FreshSessionLimit.warmupSets,
      count: resolved.warmupSets,
      exerciseName: resolved.exercise.name,
    );
  }
}

/// Only authored target bounds count for presentation. Resolver defaults and
/// actual set seeds are not prescription evidence.
RepPair? authoredRepRangeFor(Slot slot, Exercise exercise) {
  if (slot.repLow != null ||
      slot.repHigh != null ||
      slot.rawFields['target_rep_low'] != null ||
      slot.rawFields['target_rep_high'] != null) {
    return qualifiedRepPair(
      slot.repLow,
      slot.repHigh,
      rawFields: slot.rawFields,
    );
  }
  return qualifiedRepPair(
    exercise.defaultRepLow,
    exercise.defaultRepHigh,
    rawFields: exercise.rawFields,
    lowKey: 'default_rep_low',
    highKey: 'default_rep_high',
  );
}

/// Catalog quantities have their own policy. Numeric compatibility defaults
/// are deliberately inert; only the per-set evidence is authored at finish.
///
/// Each set opens with [catalogSetDefaults]: the slot's valid [targets], a
/// fixed authored [repRange] (low == high), then [reference]'s last session
/// (same-numbered set, then top set for working sets). A metric none of them
/// fills is seeded ([catalogSetSeed]: [repRange]'s low end or 8 repetitions,
/// a load of 0 in [loadUnit], the displayed unit) and marked as seeded.
/// Prefilled and seeded sets stay untouched (`catalogTouched == false`).
/// [reference] is attached to the block with [attachCatalogReference].
/// [plannedDrops] drops follow the last working set, each opened with
/// [catalogDropOpening].
BlockState buildCatalogBlock({
  required ResolvedSlot resolved,
  required CatalogSelectionEvidence selection,
  Map<String, CatalogMetricEvidence> targets = const {},
  RepPair? repRange,
  String? originSlotId,
  int? originSlotRevision,
  CatalogLoadReference reference = const CatalogLoadReference(),
  String loadUnit = 'kg',
  int? plannedDrops,
}) {
  _validateSetCounts(resolved);
  final fixedReps = repRange != null && repRange.low == repRange.high
      ? repRange.low
      : null;
  SetState fresh(bool warmup, int index) {
    final opening = catalogSetOpening(
      selection: selection,
      defaults: catalogSetDefaults(
        selection: selection,
        isWarmup: warmup,
        index: index,
        slotTargets: targets,
        fixedReps: fixedReps,
        lastSets: reference.lastSets,
        lastTop: reference.lastMetrics,
      ),
      seed: catalogSetSeed(
        selection: selection,
        isWarmup: warmup,
        planRepLow: repRange?.low,
        loadUnit: loadUnit,
      ),
    );
    return SetState(
      id: uuid.v4(),
      weightKg: 0,
      reps: 0,
      rir: null,
      isWarmup: warmup,
      done: false,
      catalog: CatalogSetEvidence(
        selection: selection,
        metrics: opening.metrics,
      ),
      catalogOrigins: opening.origins,
    )..weightUnavailable = true;
  }

  final block = BlockState(
    exercise: resolved.exercise,
    resolved: resolved,
    originSlotId: originSlotId,
    originSlotRevision: originSlotRevision,
    catalogSelection: selection,
    targetRepRange: repRange,
    warmupSets: List.generate(resolved.warmupSets, (i) => fresh(true, i)),
    workingSets: List.generate(resolved.workSets, (i) => fresh(false, i)),
    expanded: true,
  );
  attachCatalogReference(block, selection, reference);
  if (plannedDrops != null && selection.offersDrops) {
    final last = block.workingSets.last;
    last.drops.addAll(List.generate(plannedDrops, (_) => DropState()));
    refillDrops(block, last, loadUnit);
  }
  return block;
}

/// Works out again what each open drop of [set] that nobody touched opens
/// with ([catalogDropOpening]), in [loadUnit], following the part before it.
/// Whether any value changed. The same set of the last workout is the one
/// with its number among [block]'s working sets of that setup.
bool refillDrops(BlockState block, SetState set, String loadUnit) {
  final evidence = set.catalog;
  if (evidence == null || set.drops.isEmpty) return false;
  final selection = evidence.selection;
  final index = block.workingSets
      .where((other) => other.catalog?.selection.setupKey == selection.setupKey)
      .toList()
      .indexOf(set);
  final last = index < 0
      ? null
      : (block.catalogLastSets[selection.compatibilityKey] ?? const [])
            .where((other) => !other.isWarmup)
            .elementAtOrNull(index)
            ?.drops;
  var changed = false;
  var before = evidence.metrics;
  for (final (i, drop) in set.drops.indexed) {
    if (!drop.done && !drop.touched) {
      final opening = catalogDropOpening(
        selection: selection,
        before: before,
        loadUnit: loadUnit,
        last: last?.elementAtOrNull(i),
      );
      if (!sameCatalogMetrics(drop.metrics, opening)) {
        drop.metrics = opening;
        changed = true;
      }
    }
    before = drop.metrics;
  }
  return changed;
}

/// Whether a refused selection upgrade is about the catalog evidence itself,
/// so the workout starts on the recorded selection; anything else (a closed
/// or replaced store) ends the start.
bool _keepsRecordedSelection(String category) =>
    category.startsWith('catalog_') ||
    category == 'incompatible_catalog_revision' ||
    category == 'deleted_target';

/// Attaches [selection]'s exact-context [reference] to [block]: the best and
/// last top set, the PR baseline, and the last session's sets that later
/// appended sets prefill from. Shared by every site that reads a reference.
void attachCatalogReference(
  BlockState block,
  CatalogSelectionEvidence selection,
  CatalogLoadReference reference,
) {
  final key = selection.compatibilityKey;
  block.bestKg = reference.bestKg;
  if (reference.lastMetrics case final metrics?) {
    block.catalogLastMetrics[key] = metrics;
  }
  if (reference.bestMetrics?['reported_load'] case final best?) {
    block.catalogBaselines[key] = best;
  }
  if (reference.lastSets.isNotEmpty) {
    block.catalogLastSets[key] = List.of(reference.lastSets);
  }
  final last = reference.last;
  block.lastTop = last == null
      ? null
      : (weight: last.weightKg, reps: last.reps, date: last.date);
}

/// A set together with the block it belongs to.
typedef LiveSet = ({BlockState block, SetState set});

/// A fresh workout opens with only its first exercise or superset expanded;
/// the live set expands the others as the workout reaches them.
void expandOnlyFirst(List<BlockState> blocks) {
  for (final (i, group) in exerciseGroups(blocks).indexed) {
    for (final block in group) {
      block.expanded = i == 0;
    }
  }
}

// ── Data classes ─────────────────────────────────────────────────────────────

/// One drop of a set during an active session: a lighter part done right after
/// it (supersets and drop sets S9). Its [id] is of the draft only: the tapped
/// part, the rest and Undo know it by that, and the store keeps the drop
/// inside its set without one.
class DropState {
  DropState({
    String? id,
    Map<String, CatalogMetricEvidence> metrics = const {},
    this.done = false,
    this.touched = false,
  }) : id = id ?? uuid.v4(),
       _metrics = Map.unmodifiable(metrics);

  final String id;

  /// Its own values, by the metrics of its set's selection.
  Map<String, CatalogMetricEvidence> get metrics => _metrics;
  set metrics(Map<String, CatalogMetricEvidence> value) =>
      _metrics = Map.unmodifiable(value);
  Map<String, CatalogMetricEvidence> _metrics;

  bool done;

  /// Whether the user gave it a value. Until then, and while it is open, it
  /// follows the part before it ([refillDrops]).
  bool touched;

  Map<String, dynamic> toJson() => {
    'id': id,
    'done': done,
    'touched': touched,
    'metrics': {
      for (final MapEntry(:key, :value) in _metrics.entries)
        key: value.toJson(),
    },
  };

  factory DropState.fromJson(Object? raw) {
    if (raw is! Map) throw const FormatException('Invalid draft drop');
    final json = Map<String, dynamic>.from(raw);
    _draftFields(json, {'id', 'done', 'touched', 'metrics'});
    return DropState(
      id: json['id'] as String,
      done: json['done'] as bool,
      touched: json['touched'] as bool,
      metrics: _metricsFromJson(json['metrics']),
    );
  }
}

Map<String, CatalogMetricEvidence> _metricsFromJson(Object? raw) =>
    (raw as Map).map(
      (metric, value) => MapEntry(
        metric as String,
        CatalogMetricEvidence.fromJson(Map<String, dynamic>.from(value as Map)),
      ),
    );

/// Mutable state for a single set during an active session.
class SetState {
  final String id;
  double _weightKg;
  double get weightKg => _weightKg;
  set weightKg(double v) {
    weightTouched = true;
    _weightKg = v;
  }

  Object? originalWeight;
  bool weightUnavailable = false;
  bool weightTouched;
  int? localRevision;
  String get weightText => weightTouched
      ? _weightKg.toStringAsFixed(2)
      : originalWeight?.toString() ?? '';
  Object? get persistedWeight => weightTouched
      ? _weightKg.toStringAsFixed(2)
      : (weightUnavailable ? null : originalWeight);
  int _reps;
  int get reps => _reps;
  set reps(int value) {
    repsTouched = true;
    _reps = value;
  }

  int? _rir;
  int? get rir => _rir;
  set rir(int? value) {
    rirTouched = true;
    _rir = value;
  }

  Map<String, Object?> rawFields;
  bool repsTouched, rirTouched;
  bool get repsAvailable =>
      repsTouched || !rawFields.containsKey('reps') || rawFields['reps'] is int;
  bool get weightAvailable =>
      weightTouched ||
      !weightUnavailable && double.tryParse(weightText)?.isFinite == true;
  Map<String, Object?> get rawUntouched => {
    if (!repsTouched && rawFields.containsKey('reps'))
      'reps': rawFields['reps'],
    if (!rirTouched && rawFields.containsKey('rir')) 'rir': rawFields['rir'],
    if (rawFields.containsKey('is_warmup')) 'is_warmup': rawFields['is_warmup'],
  };
  final bool isWarmup;
  bool done;

  /// The performed execution and exact typed input belong to this set. A
  /// block's default is never used to reinterpret an existing observation.
  /// It never holds drops: those are [drops], and only [loggedCatalog] puts
  /// the logged ones back.
  CatalogSetEvidence? get catalog => _catalog;

  /// Assigned evidence is the set's own: every mark of [catalogOrigins] is
  /// dropped. Only the seed and carry paths keep marks ([_open]).
  set catalog(CatalogSetEvidence? value) {
    assert(value == null || value.drops.isEmpty, 'Drops belong in drops');
    _catalog = value;
    _origins.clear();
  }

  /// The drops done right after this set, in order, open and logged. Only a
  /// working set is given any; a stored warm-up that holds some keeps them.
  final List<DropState> drops;

  /// The round of its superset this working set belongs to, or null outside
  /// one. Kept in the draft and in a finish's recovery snapshot; only
  /// `workout_order.dart` assigns it.
  int? round;

  /// Whether nothing of this set is open: its own values and every drop.
  bool get complete => done && drops.every((drop) => drop.done);

  /// What Finish stores of this set: its evidence with its logged drops.
  CatalogSetEvidence? get loggedCatalog {
    final logged = [
      for (final drop in drops)
        if (drop.done) drop.metrics,
    ];
    return logged.isEmpty ? _catalog : _catalog?.withDrops(logged);
  }

  /// Whether Finish can store this logged set: its own values and each logged
  /// drop are valid, or stored so before and untouched since.
  bool get storable {
    final evidence = _catalog;
    if (evidence == null) return true;
    final stored = localRevision != null;
    return (evidence.validForLogging || (stored && !catalogTouched)) &&
        drops.every(
          (drop) =>
              !drop.done ||
              evidence.validPart(drop.metrics) ||
              (stored && !drop.touched),
        );
  }

  CatalogSetEvidence? _catalog;
  bool catalogTouched;

  /// Per metric of [catalog], where a value came from when neither the plan
  /// nor history gave one: the seed or a carried log (live workout usability
  /// D1). An unmarked value is the set's own and never follows a log. A
  /// draft keeps the marks; a finish's recovery snapshot does not.
  Map<String, CatalogValueOrigin> get catalogOrigins =>
      UnmodifiableMapView(_origins);
  final Map<String, CatalogValueOrigin> _origins;

  /// Opens this set with [evidence], [origins] marking the values that came
  /// from the seed or a carried log.
  void _open(
    CatalogSetEvidence evidence,
    Map<String, CatalogValueOrigin> origins,
  ) {
    final marks = Map.of(origins);
    _catalog = evidence;
    _origins
      ..clear()
      ..addAll(marks);
  }

  /// Whether this set's marked or absent values may take a log's values:
  /// catalog-backed, not logged, never touched and never stored. A stored
  /// set's evidence is never replaced, also when it is marked not done.
  bool get _followsLog =>
      _catalog != null && !done && !catalogTouched && localRevision == null;

  SetState({
    required this.id,
    required double weightKg,
    this.originalWeight,
    this.weightTouched = false,
    this.localRevision,
    required int reps,
    required int? rir,
    this.rawFields = const {},
    this.repsTouched = false,
    this.rirTouched = false,
    required this.isWarmup,
    required this.done,
    CatalogSetEvidence? catalog,
    this.catalogTouched = false,
    Map<String, CatalogValueOrigin> catalogOrigins = const {},
    List<DropState> drops = const [],
    this.round,
  }) : _weightKg = weightKg,
       _reps = reps,
       _rir = rir,
       _catalog = catalog,
       _origins = Map.of(catalogOrigins),
       drops = List.of(drops) {
    assert(catalog == null || catalog.drops.isEmpty, 'Drops belong in drops');
    assert(
      catalogOrigins.keys.every((m) => catalog?.metrics.containsKey(m) == true),
      'A value origin needs its value',
    );
    originalWeight ??= weightKg.toString();
  }

  /// The keys of [rawFields] a set reads, through [repsAvailable] and
  /// [rawUntouched]. A finish's recovery snapshot keeps only these.
  static const _readRawFields = {'reps', 'rir', 'is_warmup'};

  /// The self-contained form an active draft keeps: its evidence embeds its
  /// selection ([CatalogSetEvidence.toJson]).
  Map<String, dynamic> toJson() => _toJson(recovery: false);

  /// The form a finish's recovery snapshot carries (storage footprint D3,
  /// D4): its evidence as version 2, naming its selection by digest, which
  /// the finish carries once under `selections`. Of [rawFields], only the
  /// keys a set reads; a resumed set's stored row, `*_bytes` columns
  /// included, is never copied.
  Map<String, dynamic> toRecoveryJson() => _toJson(recovery: true);

  Map<String, dynamic> _toJson({required bool recovery}) => {
    'id': id,
    'weightKg': weightKg,
    'originalWeight': persistedWeight,
    'weightUnavailable': weightUnavailable,
    'weightTouched': weightTouched,
    'localRevision': localRevision,
    'rawFields': recovery
        ? {
            for (final MapEntry(:key, :value) in rawFields.entries)
              if (_readRawFields.contains(key)) key: value,
          }
        : rawFields,
    'repsTouched': repsTouched,
    'rirTouched': rirTouched,
    'reps': reps,
    'rir': rir,
    'isWarmup': isWarmup,
    'done': done,
    if (catalog != null)
      'catalog': recovery ? catalog!.toStoredJson() : catalog!.toJson(),
    'catalogTouched': catalogTouched,
    // Written only when a value is marked, and never into a finish's
    // recovery snapshot: a build before marks refuses an unknown key.
    if (!recovery && _origins.isNotEmpty)
      'catalogOrigins': {
        for (final MapEntry(:key, :value) in _origins.entries) key: value.name,
      },
    // Each written only when used, in both forms: Resume brings back the
    // rounds and the open drops of a finished workout.
    if (round != null) 'round': round,
    if (drops.isNotEmpty) 'drops': [for (final drop in drops) drop.toJson()],
  };

  /// Reads [toJson] and [toRecoveryJson]. Version 2 evidence resolves
  /// through [selections], the selections its draft carries; without them
  /// only evidence that embeds its selection decodes.
  factory SetState.fromJson(
    Map<String, dynamic> json, [
    CatalogSetResolver? selections,
  ]) {
    _draftFields(json, {
      'id',
      'weightKg',
      'originalWeight',
      'weightUnavailable',
      'weightTouched',
      'localRevision',
      'rawFields',
      'repsTouched',
      'rirTouched',
      'reps',
      'rir',
      'isWarmup',
      'done',
      'catalog',
      'catalogTouched',
      'catalogOrigins',
      'round',
      'drops',
    });
    final catalog = json['catalog'] == null
        ? null
        : selections == null
        ? CatalogSetEvidence.fromJson(
            Map<String, dynamic>.from(json['catalog'] as Map),
          )
        : selections.fromJson(
            Map<String, dynamic>.from(json['catalog'] as Map),
          );
    // Absent in drafts written before marks: every value there is the set's
    // own, and a resume seeds or carries only what a set holds no value for.
    final origins = <String, CatalogValueOrigin>{};
    if (json['catalogOrigins'] case final Object raw) {
      if (raw is! Map || catalog == null) {
        throw const FormatException('Invalid draft value origins');
      }
      for (final MapEntry(:key, :value) in raw.entries) {
        final origin = CatalogValueOrigin.values
            .where((o) => o.name == value)
            .firstOrNull;
        if (key is! String ||
            origin == null ||
            !catalog.metrics.containsKey(key)) {
          throw const FormatException('Invalid draft value origins');
        }
        origins[key] = origin;
      }
    }
    final drops = [
      for (final raw in json['drops'] as List? ?? const [])
        DropState.fromJson(raw),
    ];
    if (catalog?.drops.isNotEmpty == true ||
        drops.isNotEmpty && catalog == null) {
      throw const FormatException('Invalid draft drops');
    }
    // Refuses too many drops and a metric outside the set's profile.
    if (drops.isNotEmpty) {
      catalog!.withDrops([for (final drop in drops) drop.metrics]);
    }
    final value = SetState(
      id: json['id'] as String,
      weightKg: (json['weightKg'] as num).toDouble(),
      originalWeight: json.containsKey('originalWeight')
          ? json['originalWeight']
          : (json['weightKg'] as num).toString(),
      weightTouched: json['weightTouched'] as bool? ?? false,
      localRevision: json['localRevision'] as int?,
      rawFields: Map<String, Object?>.from(json['rawFields'] as Map? ?? {}),
      repsTouched: json['repsTouched'] == true,
      rirTouched: json['rirTouched'] == true,
      reps: json['reps'] as int,
      rir: json['rir'] as int?,
      isWarmup: json['isWarmup'] as bool,
      done: json['done'] as bool,
      catalog: catalog,
      catalogTouched: json['catalogTouched'] == true,
      catalogOrigins: origins,
      drops: drops,
      round: json['round'] as int?,
    );
    value.weightUnavailable = json['weightUnavailable'] == true;
    return value;
  }
}

/// The values the last log of one kind (warm-up or working) in one exact
/// context of a block left for its pending sets and for sets added later
/// (live workout usability D1): the logged set's valid evidence, verbatim.
/// [setId] names that set, so correcting it carries again and correcting an
/// older set does not.
final class CatalogCarry {
  CatalogCarry({
    required this.isWarmup,
    required this.compatibilityKey,
    required this.setId,
    required Map<String, CatalogMetricEvidence> metrics,
  }) : metrics = Map.unmodifiable(metrics);
  final bool isWarmup;
  final String compatibilityKey;
  final String setId;
  final Map<String, CatalogMetricEvidence> metrics;

  bool matches(bool warmup, String key) =>
      isWarmup == warmup && sameCatalogCompatibilityKey(compatibilityKey, key);

  Map<String, Object?> toJson() => {
    'isWarmup': isWarmup,
    'context': compatibilityKey,
    'setId': setId,
    'metrics': {
      for (final MapEntry(:key, :value) in metrics.entries) key: value.toJson(),
    },
  };

  factory CatalogCarry.fromJson(Object? raw) {
    if (raw is! Map) throw const FormatException('Invalid draft carry');
    final json = Map<String, dynamic>.from(raw);
    _draftFields(json, {'isWarmup', 'context', 'setId', 'metrics'});
    return CatalogCarry(
      isWarmup: json['isWarmup'] as bool,
      compatibilityKey: json['context'] as String,
      setId: json['setId'] as String,
      metrics: _metricsFromJson(json['metrics']),
    );
  }
}

/// State for one exercise block (accordion) in the active session.
class BlockState {
  final String blockId;
  final String? originSlotId;
  final int? originSlotRevision;

  /// The ID this exercise shares with its neighbours in a superset
  /// ([exerciseGroups] reads it), or null. Only `workout_order.dart` and a
  /// start change it.
  String? supersetId;
  CatalogSelectionEvidence? catalogSelection;
  final RepPair? targetRepRange;
  final Map<String, CatalogMetricEvidence> catalogBaselines;
  final List<OperationDependency> catalogDependencies;
  final Map<String, Map<String, CatalogMetricEvidence>> catalogLastMetrics;

  /// The last session's sets per exact context (`compatibilityKey`), in
  /// `set_number` order, so sets appended later prefill like built ones.
  final Map<String, List<CatalogLastSet>> catalogLastSets;

  /// What this workout's logs left to carry, at most one per kind and exact
  /// context ([CatalogCarry]). Kept in the draft, not in a finish's
  /// recovery snapshot.
  final List<CatalogCarry> catalogCarried;
  final Exercise exercise;
  final ResolvedSlot resolved;
  List<SetState> warmupSets;
  List<SetState> workingSets;
  bool expanded;

  /// The all-time best top-set weight for this exercise (loaded from the DB
  /// at session build time). Used for live PR detection.
  double? bestKg;

  /// The most-recent (last-session) top set for this exercise — weight, reps,
  /// and ISO date. Shown as the "Last · {ago}" reference row in the UI.
  ({double weight, int reps, String date})? lastTop;
  bool lastTopUnavailable;

  BlockState({
    String? blockId,
    this.originSlotId,
    this.originSlotRevision,
    this.supersetId,
    this.catalogSelection,
    this.targetRepRange,
    Map<String, CatalogMetricEvidence> catalogBaselines = const {},
    List<OperationDependency> catalogDependencies = const [],
    Map<String, Map<String, CatalogMetricEvidence>> catalogLastMetrics =
        const {},
    Map<String, List<CatalogLastSet>> catalogLastSets = const {},
    List<CatalogCarry> catalogCarried = const [],
    required this.exercise,
    required this.resolved,
    required this.warmupSets,
    required this.workingSets,
    required this.expanded,
    this.bestKg,
    this.lastTop,
    this.lastTopUnavailable = false,
  }) : blockId = blockId ?? uuid.v4(),
       catalogBaselines = Map.of(catalogBaselines),
       catalogDependencies = List.of(catalogDependencies),
       catalogLastMetrics = Map.of(catalogLastMetrics),
       catalogLastSets = Map.of(catalogLastSets),
       catalogCarried = List.of(catalogCarried);

  /// This block under a new [blockId].
  BlockState _withNewId() =>
      BlockState.fromJson(toJson()..['blockId'] = uuid.v4());

  /// All sets in display order: warm-ups first, then working.
  List<SetState> get allSets => [...warmupSets, ...workingSets];

  /// The self-contained form an active draft keeps.
  Map<String, dynamic> toJson() => _toJson(recovery: false);

  /// The form a finish's recovery snapshot carries: the selection as its
  /// digest, and each set as [SetState.toRecoveryJson].
  Map<String, dynamic> toRecoveryJson() => _toJson(recovery: true);

  Map<String, dynamic> _toJson({required bool recovery}) => {
    'blockId': blockId,
    'originSlotId': originSlotId,
    'originSlotRevision': originSlotRevision,
    if (supersetId != null) 'supersetId': supersetId,
    if (catalogSelection != null)
      'catalogSelection': recovery
          ? catalogSelection!.digest
          : catalogSelection!.toJson(),
    'targetRepRange': targetRepRange == null
        ? null
        : {'low': targetRepRange!.low, 'high': targetRepRange!.high},
    'catalogBaselines': {
      for (final entry in catalogBaselines.entries)
        entry.key: entry.value.toJson(),
    },
    'catalogDependencies': [
      for (final dependency in catalogDependencies)
        {
          'profileId': dependency.profileId,
          'family': dependency.family.name,
          'operationId': dependency.operationId,
        },
    ],
    'catalogLastMetrics': {
      for (final entry in catalogLastMetrics.entries)
        entry.key: {
          for (final metric in entry.value.entries)
            metric.key: metric.value.toJson(),
        },
    },
    'catalogLastSets': {
      for (final entry in catalogLastSets.entries)
        entry.key: [
          for (final set in entry.value)
            {
              'isWarmup': set.isWarmup,
              'metrics': {
                for (final metric in set.metrics.entries)
                  metric.key: metric.value.toJson(),
              },
              if (set.drops.isNotEmpty)
                'drops': [
                  for (final drop in set.drops)
                    {
                      for (final metric in drop.entries)
                        metric.key: metric.value.toJson(),
                    },
                ],
            },
        ],
    },
    // Only when a log left values, and never in a recovery snapshot: a build
    // before carrying refuses an unknown key.
    if (!recovery && catalogCarried.isNotEmpty)
      'catalogCarried': [for (final carry in catalogCarried) carry.toJson()],
    'exerciseId': exercise.id,
    'exerciseName': exercise.name,
    'exerciseSlug': exercise.slug,
    'exerciseEquip': exercise.equip,
    'exerciseCompound': exercise.compound,
    'exerciseDefaultRepLow': exercise.defaultRepLow,
    'exerciseDefaultRepHigh': exercise.defaultRepHigh,
    'exerciseDefaultWarmupSets': exercise.defaultWarmupSets,
    'exerciseDefaultWorkingSets': exercise.defaultWorkingSets,
    'exerciseDefaultRirLow': exercise.defaultRirLow,
    'exerciseDefaultRirHigh': exercise.defaultRirHigh,
    'exerciseDefaultRestSeconds': exercise.defaultRestSeconds,
    'resolvedWorkSets': resolved.workSets,
    'resolvedWarmupSets': resolved.warmupSets,
    'resolvedRepLow': resolved.repLow,
    'resolvedRepHigh': resolved.repHigh,
    'resolvedRirLow': resolved.rirLow,
    'resolvedRirHigh': resolved.rirHigh,
    'resolvedRirState': resolved.rirState.name,
    'resolvedRirPolicy': resolved.rirPolicy,
    'warmupSets': [
      for (final set in warmupSets)
        recovery ? set.toRecoveryJson() : set.toJson(),
    ],
    'workingSets': [
      for (final set in workingSets)
        recovery ? set.toRecoveryJson() : set.toJson(),
    ],
    'expanded': expanded,
    'bestKg': bestKg,
    'lastTopWeight': lastTop?.weight,
    'lastTopReps': lastTop?.reps,
    'lastTopDate': lastTop?.date,
    'lastTopUnavailable': lastTopUnavailable,
  };

  /// Reads [toJson] and [toRecoveryJson]. A selection named by digest, and
  /// version 2 set evidence, resolve through [selections], the selections
  /// its draft carries.
  factory BlockState.fromJson(
    Map<String, dynamic> json, [
    CatalogSetResolver? selections,
  ]) {
    _draftFields(json, {
      'blockId',
      'originSlotId',
      'originSlotRevision',
      'supersetId',
      'catalogSelection',
      'catalogRepRange',
      'targetRepRange',
      'catalogBaselines',
      'catalogDependencies',
      'catalogLastMetrics',
      'catalogLastSets',
      'catalogCarried',
      'exerciseId',
      'exerciseName',
      'exerciseSlug',
      // Written by earlier builds: accepted so their drafts load, then ignored.
      'exerciseMuscleGroup',
      'exerciseEquip',
      'exerciseCompound',
      'exerciseBaseWeightKg',
      'exercisePlateStepKg',
      'exerciseDefaultRepLow',
      'exerciseDefaultRepHigh',
      'exerciseDefaultWarmupSets',
      'exerciseDefaultWorkingSets',
      'exerciseDefaultRirLow',
      'exerciseDefaultRirHigh',
      'exerciseDefaultRestSeconds',
      'resolvedWorkSets',
      'resolvedWarmupSets',
      'resolvedRepLow',
      'resolvedRepHigh',
      'resolvedRirLow',
      'resolvedRirHigh',
      'resolvedRirState',
      'resolvedRirPolicy',
      'warmupSets',
      'workingSets',
      'expanded',
      'bestKg',
      'lastTopWeight',
      'lastTopReps',
      'lastTopDate',
      'lastTopUnavailable',
    });
    final exercise = Exercise(
      id: json['exerciseId'] as String,
      name: json['exerciseName'] as String,
      slug: json['exerciseSlug'] as String? ?? '',
      equip: json['exerciseEquip'] as String?,
      compound: json['exerciseCompound'] as bool? ?? false,
      defaultRepLow: json['exerciseDefaultRepLow'] as int?,
      defaultRepHigh: json['exerciseDefaultRepHigh'] as int?,
      defaultWarmupSets: json['exerciseDefaultWarmupSets'] as int?,
      defaultWorkingSets: json['exerciseDefaultWorkingSets'] as int?,
      defaultRirLow: json['exerciseDefaultRirLow'] as int?,
      defaultRirHigh: json['exerciseDefaultRirHigh'] as int?,
      defaultRestSeconds: json['exerciseDefaultRestSeconds'] as int?,
      isTemplate: false,
    );
    final rirLow = json['resolvedRirLow'] as int?;
    final rirHigh = json['resolvedRirHigh'] as int?;
    final rirPolicy = json['resolvedRirPolicy'] as String?;
    final qualifiedRir =
        rirLow != null &&
        rirHigh != null &&
        rirLow >= rirMin &&
        rirHigh <= rirMax &&
        rirLow <= rirHigh;
    final hasRirMetadata =
        json.containsKey('resolvedRirPolicy') ||
        json.containsKey('resolvedRirState');
    final RirTargetState rirState;
    if (hasRirMetadata) {
      // New metadata is an admission boundary. Unknown literals must stay in
      // the original draft bytes, never become an enabled target or normalize
      // into a known value when the draft is reserialized.
      if (rirPolicy != null &&
          !const {
            RirPolicy.inherit,
            RirPolicy.off,
            RirPolicy.target,
          }.contains(rirPolicy)) {
        throw const FormatException('Unknown draft RIR policy');
      }
      rirState = switch (json['resolvedRirState']) {
        'available' => RirTargetState.available,
        'unavailable' => RirTargetState.unavailable,
        'absent' => RirTargetState.absent,
        _ => throw const FormatException('Unknown draft RIR state'),
      };
      if (rirState == RirTargetState.available &&
          (!qualifiedRir || rirPolicy == RirPolicy.off)) {
        throw const FormatException('Unqualified draft RIR target');
      }
    } else {
      // Old numeric drafts remain readable, including retained invalid pairs.
      // Their bounds/observations stay exact; invalid targets are unavailable.
      rirState = qualifiedRir
          ? RirTargetState.available
          : rirLow == null && rirHigh == null
          ? RirTargetState.absent
          : RirTargetState.unavailable;
    }
    final resolved = ResolvedSlot(
      exercise: exercise,
      workSets: json['resolvedWorkSets'] as int,
      warmupSets: json['resolvedWarmupSets'] as int,
      repLow: json['resolvedRepLow'] as int,
      repHigh: json['resolvedRepHigh'] as int,
      rirLow: rirLow,
      rirHigh: rirHigh,
      rirPolicy: rirPolicy,
      rirState: rirState,
    );
    final ltWeight = (json['lastTopWeight'] as num?)?.toDouble();
    final ltReps = json['lastTopReps'] as int?;
    final ltDate = json['lastTopDate'] as String?;
    final lastTop = (ltWeight != null && ltReps != null && ltDate != null)
        ? (weight: ltWeight, reps: ltReps, date: ltDate)
        : null;

    if (json.containsKey('targetRepRange') &&
        json.containsKey('catalogRepRange')) {
      throw const FormatException('Ambiguous draft rep range');
    }
    // Old drafts without display metadata cannot prove slot targets from the
    // resolved seed pair. Only their snapshotted exercise defaults qualify.
    RepPair? targetRepRange =
        json.containsKey('targetRepRange') ||
            json.containsKey('catalogRepRange')
        ? null
        : authoredRepRangeFor(
            Slot(exerciseId: exercise.id, position: 0),
            exercise,
          );
    if ((json['targetRepRange'] ?? json['catalogRepRange'])
        case final Object rawRange) {
      if (rawRange is! Map ||
          rawRange.keys.toSet().difference({'low', 'high'}).isNotEmpty ||
          rawRange['low'] is! int ||
          rawRange['high'] is! int) {
        throw const FormatException('Invalid draft rep range');
      }
      targetRepRange = qualifiedRepPair(
        rawRange['low'] as int,
        rawRange['high'] as int,
      );
      if (targetRepRange == null) {
        throw const FormatException('Invalid draft rep range');
      }
    }
    final block = BlockState(
      blockId: json['blockId'] as String?,
      targetRepRange: targetRepRange,
      originSlotId: json['originSlotId'] as String?,
      originSlotRevision: json['originSlotRevision'] as int?,
      supersetId: json['supersetId'] as String?,
      catalogSelection: switch (json['catalogSelection']) {
        null => null,
        final String digest =>
          (selections ?? CatalogSetResolver.preResolved()).selection(digest),
        final raw => CatalogSelectionEvidence.fromJson(
          Map<String, dynamic>.from(raw as Map),
        ),
      },
      catalogBaselines: (json['catalogBaselines'] as Map? ?? {}).map(
        (key, value) => MapEntry(
          key as String,
          CatalogMetricEvidence.fromJson(
            Map<String, dynamic>.from(value as Map),
          ),
        ),
      ),
      catalogDependencies: [
        for (final raw in json['catalogDependencies'] as List? ?? [])
          OperationDependency(
            (raw as Map)['profileId'] as String,
            GrantFamily.values.byName(raw['family'] as String),
            raw['operationId'] as String,
          ),
      ],
      catalogLastMetrics: (json['catalogLastMetrics'] as Map? ?? {}).map(
        (key, values) => MapEntry(
          key as String,
          (values as Map).map(
            (metric, value) => MapEntry(
              metric as String,
              CatalogMetricEvidence.fromJson(
                Map<String, dynamic>.from(value as Map),
              ),
            ),
          ),
        ),
      ),
      // Absent in drafts written before prefill: read as empty.
      catalogLastSets: (json['catalogLastSets'] as Map? ?? {}).map(
        (key, sets) => MapEntry(key as String, [
          for (final raw in sets as List) _lastSetFromJson(raw),
        ]),
      ),
      // Absent in drafts written before carrying, and when nothing was
      // logged: nothing to carry.
      catalogCarried: [
        for (final raw in json['catalogCarried'] as List? ?? const [])
          CatalogCarry.fromJson(raw),
      ],
      exercise: exercise,
      resolved: resolved,
      warmupSets: (json['warmupSets'] as List)
          .map((e) => SetState.fromJson(e as Map<String, dynamic>, selections))
          .toList(),
      workingSets: (json['workingSets'] as List)
          .map((e) => SetState.fromJson(e as Map<String, dynamic>, selections))
          .toList(),
      expanded: json['expanded'] as bool? ?? true,
      bestKg: (json['bestKg'] as num?)?.toDouble(),
      lastTop: lastTop,
      lastTopUnavailable: json['lastTopUnavailable'] == true,
    );
    if ((block.catalogSelection != null &&
            block.allSets.any((set) => set.catalog == null)) ||
        (block.catalogSelection == null &&
            block.allSets.any((set) => set.catalog != null))) {
      throw const FormatException('Missing per-set execution evidence');
    }
    return block;
  }
}

/// A draft block that holds catalog state, which only a versioned draft
/// may carry.
bool _catalogBlockJson(Object? block) =>
    block is Map &&
    (block.keys.any(
          const {
            'blockId',
            'originSlotId',
            'originSlotRevision',
            'supersetId',
            'catalogSelection',
            'catalogBaselines',
            'catalogDependencies',
            'catalogLastMetrics',
            'catalogLastSets',
            'catalogCarried',
          }.contains,
        ) ||
        [block['warmupSets'], block['workingSets']].any(
          (sets) =>
              sets is List &&
              sets.any(
                (set) =>
                    set is Map &&
                    set.keys.any(
                      const {
                        'catalog',
                        'catalogTouched',
                        'catalogOrigins',
                        'round',
                        'drops',
                      }.contains,
                    ),
              ),
        ));

/// A draft's `selections`: each canonical selection under its digest. A
/// selection that is not the one its key names makes the draft unreadable.
CatalogSetResolver _draftSelections(Object? raw) {
  if (raw is! Map) throw const FormatException('Invalid draft selections');
  final selections = <String, CatalogSelectionEvidence>{};
  for (final MapEntry(:key, :value) in raw.entries) {
    final selection = CatalogSelectionEvidence.fromJson(
      catalogEvidenceObject(value),
    );
    if (key is! String || selection.digest != key) {
      throw const FormatException('Catalog selection digest mismatch');
    }
    selections[key] = selection;
  }
  return CatalogSetResolver.preResolved(selections);
}

CatalogLastSet _lastSetFromJson(Object? raw) {
  if (raw is! Map) throw const FormatException('Invalid draft last set');
  final json = Map<String, dynamic>.from(raw);
  _draftFields(json, {'isWarmup', 'metrics', 'drops'});
  return CatalogLastSet(
    isWarmup: json['isWarmup'] as bool,
    metrics: _metricsFromJson(json['metrics']),
    drops: [
      for (final drop in json['drops'] as List? ?? const [])
        _metricsFromJson(drop),
    ],
  );
}

/// The in-memory model for an ongoing session, held by [ActiveSessionController].
class SessionDraft {
  final String? templateId;
  final String name;
  final String focus;
  final DateTime startedAt;
  final List<BlockState> blocks;

  /// The `sessions.id` this draft was resumed from, or null for a fresh
  /// workout. When set, finishing replaces that session in place.
  final String? sessionId;

  /// The `sessions.date` of the resumed session, kept when it is finished
  /// again so the workout stays on the day it was done. Null for a fresh
  /// workout.
  final String? sessionDate;
  final Map<String, Object?>? sessionDateEvidence;
  final String? identity;
  String get draftId => identity ?? 'draft:${startedAt.toIso8601String()}';
  final int? localRevision;
  final Map<String, int> setBases;
  final DateTime? restStart, restEndedAt;
  final int restTotal;

  /// The ID of the tapped part (a set or a drop), and of the set whose RIR
  /// strip is open.
  final String? focusedSetId, rirPromptSetId;
  Map<String, Object?> get timerJson => {
    'draftId': draftId,
    'startedAt': startedAt.toIso8601String(),
    'restStart': restStart?.toIso8601String(),
    'restTotal': restTotal,
    'restEndedAt': restEndedAt?.toIso8601String(),
  };

  const SessionDraft({
    required this.templateId,
    required this.name,
    required this.focus,
    required this.startedAt,
    required this.blocks,
    this.sessionId,
    this.sessionDate,
    this.sessionDateEvidence,
    this.identity,
    this.localRevision,
    this.setBases = const {},
    this.restStart,
    this.restTotal = 0,
    this.restEndedAt,
    this.focusedSetId,
    this.rirPromptSetId,
  });

  /// The self-contained form `draft/active` keeps: every set's evidence
  /// embeds its selection, so a resumed draft needs no store.
  Map<String, dynamic> toJson() => _toJson(recovery: false);

  /// The draft as a finish's recovery snapshot carries it (storage footprint
  /// D3, D4): each block's selection as its digest and each set's evidence
  /// as version 2, every one of them among [recoverySelections], which the
  /// finish carries once under `selections`. No set copies its stored row.
  /// The finish stores it with those selections under `selections`
  /// ([finishedRecoveryPayload]), which [SessionDraft.fromJson] reads.
  Map<String, dynamic> toRecoveryJson() => _toJson(recovery: true);

  /// Each selection [toRecoveryJson] names, by digest.
  Map<String, CatalogSelectionEvidence> get recoverySelections => {
    for (final block in blocks) ...{
      if (block.catalogSelection case final selection?)
        selection.digest: selection,
      for (final set in block.allSets)
        if (set.catalog case final evidence?)
          evidence.selection.digest: evidence.selection,
    },
  };

  Map<String, dynamic> _toJson({required bool recovery}) => {
    'format': 'alkion-session-draft',
    'version': 2,
    'templateId': templateId,
    'name': name,
    'focus': focus,
    'startedAt': startedAt.toIso8601String(),
    'blocks': [
      for (final block in blocks)
        recovery ? block.toRecoveryJson() : block.toJson(),
    ],
    'sessionId': sessionId,
    'sessionDate': sessionDate,
    'sessionDateEvidence': sessionDateEvidence,
    'draftId': draftId,
    'localRevision': localRevision,
    'setBases': setBases,
    'restStart': restStart?.toIso8601String(),
    'restTotal': restTotal,
    'restEndedAt': restEndedAt?.toIso8601String(),
    'focusedSetId': focusedSetId,
    'rirPromptSetId': rirPromptSetId,
  };

  /// Reads [toJson], and a recovery snapshot's draft: [toRecoveryJson]
  /// beside the `selections` it names, each canonical selection under its
  /// digest.
  factory SessionDraft.fromJson(Map<String, dynamic> json) {
    _draftFields(json, {
      'format',
      'version',
      'selections',
      'templateId',
      'name',
      'focus',
      'startedAt',
      'blocks',
      'sessionId',
      'sessionDate',
      'sessionDateEvidence',
      'draftId',
      'localRevision',
      'setBases',
      'restStart',
      'restTotal',
      'restEndedAt',
      'focusedSetId',
      'rirPromptSetId',
    });
    final versioned = json.containsKey('format') || json.containsKey('version');
    if (versioned &&
        (json['format'] != 'alkion-session-draft' || json['version'] != 2)) {
      throw const FormatException('Unsupported session draft');
    }
    if (!versioned) {
      final blocks = json['blocks'];
      if (json.containsKey('selections') ||
          blocks is List && blocks.any(_catalogBlockJson)) {
        throw const FormatException('Catalog draft requires a version');
      }
    }
    final selections = json.containsKey('selections')
        ? _draftSelections(json['selections'])
        : null;
    return SessionDraft(
      templateId: json['templateId'] as String?,
      name: json['name'] as String,
      focus: json['focus'] as String,
      startedAt: DateTime.parse(json['startedAt'] as String),
      blocks: (json['blocks'] as List)
          .map(
            (e) => BlockState.fromJson(e as Map<String, dynamic>, selections),
          )
          .toList(),
      // Absent in drafts written by older builds → a fresh workout.
      sessionId: json['sessionId'] as String?,
      sessionDate: json['sessionDate'] as String?,
      sessionDateEvidence: json['sessionDateEvidence'] == null
          ? null
          : Map<String, Object?>.from(json['sessionDateEvidence'] as Map),
      identity: json['draftId'] as String?,
      localRevision: json['localRevision'] as int?,
      setBases: Map<String, int>.from(json['setBases'] as Map? ?? {}),
      restStart: DateTime.tryParse(json['restStart'] as String? ?? ''),
      restTotal: json['restTotal'] as int? ?? 0,
      restEndedAt: DateTime.tryParse(json['restEndedAt'] as String? ?? ''),
      focusedSetId: json['focusedSetId'] as String?,
      rirPromptSetId: json['rirPromptSetId'] as String?,
    );
  }

  /// An independent copy made through the same JSON path the draft files use,
  /// so no [BlockState]/[SetState] is shared with this draft.
  SessionDraft deepCopy() => SessionDraft.fromJson(
    jsonDecode(jsonEncode(toJson())) as Map<String, dynamic>,
  );
}

/// One selection upgrade [ActiveSessionController.buildFromTemplate] left
/// for [ActiveSessionController.upgradeSelections]: the bundle and the first
/// slot selection it was requested for, and each block built on an older
/// selection with the same muscle resolution key, with that selection, its
/// slot's targets and the block as built ([_upgradeFingerprint]).
final class _PendingUpgrade {
  _PendingUpgrade(this.bundle, this.request);
  final CatalogBundle bundle;
  final CatalogSelectionEvidence request;
  final blocks =
      <
        ({
          BlockState block,
          CatalogSelectionEvidence selection,
          Map<String, CatalogMetricEvidence> targets,
          String fingerprint,
        })
      >[];
}

/// Everything [block] holds but whether it is expanded, which only shows or
/// hides it, and its superset and rounds, which say nothing of its values.
String _upgradeFingerprint(BlockState block) => jsonEncode({
  ...block.toJson()
    ..remove('expanded')
    ..remove('supersetId'),
  'workingSets': [
    for (final set in block.workingSets) set.toJson()..remove('round'),
  ],
});

// ── ActiveSessionController ──────────────────────────────────────────────────

/// Manages the in-memory state of an active workout session.
///
/// Call [buildFromTemplate] to initialise from a [DayTemplate]; or
/// [seedForTest] in unit tests to inject a ready-made draft.
///
/// All state mutations (toggleDone, addSet, etc.) call [notifyListeners] so
/// that Provider-wired widgets rebuild automatically.
typedef _RestState = ({DateTime? start, int total, DateTime? endedAt});

/// Creates the timer of a timed draft save: [Timer.new] in the app.
typedef SaveTimerFactory =
    Timer Function(Duration duration, void Function() callback);

class ActiveSessionController extends ChangeNotifier {
  /// [draftStore] enables autosave of the in-progress draft (used for
  /// resume-on-launch). Null (e.g. in unit tests) disables persistence.
  /// [saveTimer] lets a test drive the timed save's clock.
  ActiveSessionController({
    DraftStore? draftStore,
    @visibleForTesting SaveTimerFactory? saveTimer,
  }) : _draftStore = draftStore,
       _createSaveTimer = saveTimer ?? Timer.new;

  /// Adopts a previously persisted draft (resume-on-launch / crash recovery).
  ActiveSessionController.fromDraft(
    SessionDraft draft, {
    DraftStore? draftStore,
    @visibleForTesting SaveTimerFactory? saveTimer,
  }) : _draftStore = draftStore,
       _createSaveTimer = saveTimer ?? Timer.new,
       _draft = draft {
    restStart = draft.restStart;
    restTotal = draft.restTotal;
    restEndedAt = draft.restEndedAt;
    _focusedSetId = draft.focusedSetId;
    _rirPromptSetId = draft.rirPromptSetId;
    // Whether blocks or sets were added, removed or moved is not in the
    // draft file, so an adopted draft counts as edited: Discard asks first.
    _structureEdited = true;
    tidySupersets(draft.blocks);
    _openEmptyPendingSets(draft);
  }

  /// A resumed draft's pending sets that hold no value for a seedable metric
  /// ([catalogSeedMetrics]) open like a set added now: the value the
  /// block's last log of that kind and context left ([CatalogCarry]), else
  /// the seed. Only a set that may follow a log (`_followsLog`: untouched,
  /// not logged, never stored) is opened, and only its absent metrics: a
  /// value it holds, marked or not, is kept exactly. A draft from this build
  /// holds every seedable value already, so this changes nothing there; a
  /// draft from a build before marks (live workout usability A17) has its
  /// empty pending sets seeded, as it carries no log values.
  void _openEmptyPendingSets(SessionDraft draft) {
    for (final block in draft.blocks) {
      for (final set in block.allSets) {
        final evidence = set.catalog;
        if (evidence == null || !set._followsLog) continue;
        final selection = evidence.selection;
        final absent = selection.profile.metrics.where(
          (metric) =>
              catalogSeedMetrics.contains(metric) &&
              !evidence.metrics.containsKey(metric),
        );
        if (absent.isEmpty) continue;
        final opening = catalogSetOpening(
          selection: selection,
          defaults: evidence.metrics,
          carried: _carriedFor(block, set.isWarmup, selection),
          seed: catalogSetSeed(
            selection: selection,
            isWarmup: set.isWarmup,
            planRepLow: block.targetRepRange?.low,
            loadUnit: _loadUnit,
          ),
        );
        final metrics = {
          ...evidence.metrics,
          for (final metric in absent)
            if (opening.metrics[metric] case final value?) metric: value,
        };
        set._open(evidence.withMetrics(metrics), {
          ...set._origins,
          for (final metric in absent)
            if (opening.origins[metric] case final origin?) metric: origin,
        });
        refillDrops(block, set, _loadUnit);
      }
    }
  }

  /// The values [block]'s last log of that kind in [selection]'s exact
  /// context left to carry, or none.
  static Map<String, CatalogMetricEvidence> _carriedFor(
    BlockState block,
    bool isWarmup,
    CatalogSelectionEvidence selection,
  ) =>
      block.catalogCarried
          .where((c) => c.matches(isWarmup, selection.compatibilityKey))
          .firstOrNull
          ?.metrics ??
      const {};

  /// The unit a seeded load opens in: the displayed unit, `kg` or `lb`. The
  /// live screen keeps it in step with the unit setting.
  String get loadUnit => _loadUnit;
  String _loadUnit = 'kg';

  /// Sets [loadUnit]. A seeded load that still follows a log (its set
  /// untouched, not logged, never stored) is re-expressed as `0` in [unit],
  /// so logging it stores what typing `0` in the displayed unit would. A
  /// carried, prefilled or logged value is never converted. An open drop
  /// nobody touched is worked out again in [unit]. Listeners are
  /// not told, because it may run while the screen builds: the header sets
  /// it on mount and the log bar before it reads. Whatever prints a seed
  /// with its unit (a pending row, the bar, the rest row) must depend on
  /// the unit setting, so it rebuilds on a unit change and reads the
  /// converted value. The draft saves it with the timed save. Nothing
  /// changes while a Finish is pending. A selection upgrade the build left
  /// still applies to a block this alone changed.
  set loadUnit(String unit) {
    if (unit != 'kg' && unit != 'lb') {
      throw ArgumentError.value(unit, 'unit', 'kg or lb');
    }
    if (unit == _loadUnit) return;
    _loadUnit = unit;
    final d = _draft;
    if (d == null || finishPending) return;
    final unchanged = [
      for (final upgrade in _pendingUpgrades)
        for (final (index, entry) in upgrade.blocks.indexed)
          if (_upgradeFingerprint(entry.block) == entry.fingerprint)
            (upgrade, index),
    ];
    var changed = false;
    for (final block in d.blocks) {
      for (final set in block.allSets) {
        final evidence = set.catalog;
        if (evidence != null &&
            set._followsLog &&
            set._origins['reported_load'] == CatalogValueOrigin.seed &&
            evidence.metrics['reported_load']?.unit != unit) {
          set._open(
            evidence.withMetrics({
              ...evidence.metrics,
              'reported_load': CatalogMetricEvidence.fromInput(
                '0',
                metric: 'reported_load',
                unit: unit,
              ),
            }),
            Map.of(set._origins),
          );
          changed = true;
        }
        if (refillDrops(block, set, unit)) changed = true;
      }
    }
    if (!changed) return;
    for (final (upgrade, index) in unchanged) {
      final entry = upgrade.blocks[index];
      upgrade.blocks[index] = (
        block: entry.block,
        selection: entry.selection,
        targets: entry.targets,
        fingerprint: _upgradeFingerprint(entry.block),
      );
    }
    if (_draftStore != null) {
      _savePending = true;
      _valueTicks++;
      _armTimedSave();
    }
  }

  final DraftStore? _draftStore;
  final SaveTimerFactory _createSaveTimer;

  /// The armed timed save, if any, and the save epoch it was armed in.
  Timer? _saveTimer;
  int _saveTimerEpoch = -1;

  /// The store the draft autosaves to, or null when it is not persisted.
  DraftStore? get draftStore => _draftStore;

  /// How long after it is armed the timed save runs: a value tick is
  /// written at most once per interval (exposed for tests).
  static const timedSaveInterval = Duration(seconds: 1);

  SessionDraft? _draft;

  /// Fences autosaves: each immediate change, flush, finish, discard,
  /// notification action and dispose moves it on, and an autosave whose
  /// epoch is no longer current never writes — not even one whose timer
  /// already fired and is waiting for admission. A value tick leaves it
  /// alone, so the timed save it shares is never dropped by a later tick.
  int _saveEpoch = 0;

  /// A change is not saved yet: it waits for the timed save or a flush,
  /// happened while callbacks were frozen, or its save failed.
  bool _savePending = false;

  /// Counts value ticks. A save that took its copy before a tick leaves
  /// [_savePending] set, because the tick does not move [_saveEpoch].
  int _valueTicks = 0;

  /// Counts immediate changes (every change but a value tick) made while
  /// the draft is saved; [_savedChanges] is the count the last landed write
  /// of the current state had copied ([immediateChangeOwed]).
  int _changes = 0, _savedChanges = 0;

  /// True while listeners hear a value tick ([valueChanged]).
  bool _valueTick = false;
  bool _notificationActionPending = false;
  List<_RestState Function(_RestState)>? _notificationRestEdits;
  bool get notificationActionUncertain =>
      _draftStore?.pendingNotificationIntent != null;

  /// Whether autosave and rest changes wait: a prepared Finish has not
  /// committed yet (in flight, or failed and awaiting retry), or a
  /// notification's rest action is being saved.
  bool get callbacksFrozen =>
      _pendingFinish != null || _notificationActionPending;

  /// [callbacksFrozen] as a listenable, for what the screen shows as
  /// unavailable meanwhile (the +30s and Skip rest chips).
  /// Kept apart from [notifyListeners], which schedules an autosave.
  ValueListenable<bool> get callbacksFrozenListenable => _callbacksFrozen;
  final _callbacksFrozen = ValueNotifier<bool>(false);

  /// An immediate change: every listener hears it, and the owning
  /// `SessionManager` saves it at once.
  @override
  void notifyListeners() {
    _scheduleSave();
    _notify();
  }

  /// Notifies listeners without scheduling a save. [valueTick] is what
  /// [notifyingValueTick] reads while they run; a notification nested in a
  /// value tick's listeners is still immediate unless it says otherwise.
  void _notify({bool valueTick = false}) {
    final outer = _valueTick;
    _valueTick = valueTick;
    try {
      super.notifyListeners();
    } finally {
      _valueTick = outer;
    }
  }

  /// Whether the notification listeners are hearing is a value tick: a value
  /// of a set that is not logged moved while no Finish is pending. The
  /// timed save covers it within [timedSaveInterval], so the owning
  /// `SessionManager` neither flushes nor refreshes the notification for it.
  bool get notifyingValueTick => _valueTick;

  /// A value of [set] changed: a moving ruler, a typed value or an RIR chip
  /// in the live editor, already applied by the caller. While [set] is not
  /// logged and no Finish is pending this is a value tick: listeners hear it
  /// with [notifyingValueTick] set, the save is owed and the timed save is
  /// armed unless it is armed already, so a continuous drag saves its newest
  /// value at most once per [timedSaveInterval], and a tick is durable no
  /// later than that interval plus the write itself after it. Otherwise it
  /// is an immediate change like any other.
  ///
  /// With [drop] the value is of that drop of [set].
  void valueChanged(SetState set, {DropState? drop}) {
    if ((drop?.done ?? set.done) || finishPending) {
      notifyListeners();
      return;
    }
    // After [dispose] this arms a timer before the debug assert in
    // [_notify] fires; a registered controller is not disposed while its
    // screen can still report ticks.
    if (_draftStore != null && _draft != null) {
      _savePending = true;
      _valueTicks++;
      _armTimedSave();
    }
    _notify(valueTick: true);
  }

  void _scheduleSave() {
    final store = _draftStore;
    final d = _draft;
    if (store == null || d == null || finishPending) {
      return;
    }
    _saveTimer?.cancel();
    _saveTimer = null;
    ++_saveEpoch;
    _changes++;
    _savePending = true;
    if (callbacksFrozen) {
      return;
    }
    _armTimedSave();
  }

  /// Arms the timed save in the current save epoch unless it is armed
  /// already: a later value tick never pushes it back. It copies the state
  /// when it runs, so it writes the newest values.
  void _armTimedSave() {
    if (_draftStore == null || _draft == null) return;
    if ((_saveTimer?.isActive ?? false) && _saveTimerEpoch == _saveEpoch) {
      return;
    }
    _saveTimer?.cancel();
    final epoch = _saveTimerEpoch = _saveEpoch;
    _saveTimer = _createSaveTimer(timedSaveInterval, () => _timedSave(epoch));
  }

  /// Waits until no save queued on the persistence tail is left (tests).
  @visibleForTesting
  Future<void> persistenceWorkIdle() async {
    Future<void> seen;
    do {
      seen = _persistenceTail;
      await seen;
      await Future<void>.delayed(Duration.zero);
    } while (!identical(seen, _persistenceTail));
  }

  Object? persistenceError;

  /// Hears a failed timed autosave, which has no caller to rethrow to.
  /// The owning `SessionManager` sets it while this controller is active.
  void Function(Object error)? onAutosaveError;

  /// Hears a timed autosave that landed, so a failure reported through
  /// [onAutosaveError] can be withdrawn.
  void Function()? onAutosaveSaved;
  Future<void> _persistenceTail = Future.value();

  /// Whether any work is not yet durably written: a change of any kind (a
  /// value tick waiting for its timed save included), an earlier write that
  /// failed or an undecided notification action.
  bool get persistenceOwed =>
      _savePending ||
      _draftStore?.pending != null ||
      notificationActionUncertain;

  /// Whether an immediate change (anything but a value tick) is not yet
  /// durably written, a write is in flight or left frozen by a failure, or
  /// a notification action is undecided. A value tick waiting for its timed
  /// save alone leaves it false, so what follows the save of a logged set
  /// (the "logged" cue) is not held back by a later tick.
  bool get immediateChangeOwed =>
      _savedChanges < _changes ||
      _draftStore?.pending != null ||
      notificationActionUncertain;

  /// Writes the current state, or first re-commits an earlier write left
  /// frozen by a failure (the store writes those bytes instead). A write of
  /// the current state that lands holds every immediate change made before
  /// it copied.
  Future<void> _saveCurrent(DraftStore store) async {
    final changes = _changes;
    final current = store.pending == null;
    await store.save(snapshot());
    if (current && changes > _savedChanges) _savedChanges = changes;
  }

  void _beginNotificationRest() {
    _notificationRestEdits = [];
  }

  /// Adopts the committed rest, including its `restEndedAt`, then replays the
  /// rest edits made while the intent was in flight.
  bool _adoptNotificationRest(CommittedRestChange? committed) {
    if (committed != null) {
      _RestState state = (
        start: committed.restStart,
        total: committed.restTotal,
        endedAt: committed.restEndedAt,
      );
      for (final edit
          in _notificationRestEdits ?? <_RestState Function(_RestState)>[]) {
        state = edit(state);
      }
      _setRest(state);
    }
    final intent = _draftStore?.pendingNotificationIntent;
    if (intent != null) {
      _draftStore!.acknowledgeNotificationAction(intent);
    }
    _notificationRestEdits = null;
    return committed != null;
  }

  Future<bool> _reconcileNotificationAction(DraftStore store) async =>
      (await _reconcilePendingNotification(store))?.change != null;

  /// Decides a retained uncertain intent, if any, and adopts what it
  /// committed. Null when nothing was pending.
  Future<NotificationConsumption?> _reconcilePendingNotification(
    DraftStore store,
  ) async {
    if (store.pendingNotificationIntent == null) return null;
    final outcome = await store.reconcileNotificationAction();
    _adoptNotificationRest(outcome?.change);
    persistenceError = null;
    return outcome;
  }

  SessionDraft snapshot() {
    final json = draft.toJson()
      ..addAll({
        'restStart': restStart?.toIso8601String(),
        'restTotal': restTotal,
        'restEndedAt': restEndedAt?.toIso8601String(),
        'focusedSetId': _focusedSetId,
        'rirPromptSetId': _rirPromptSetId,
      });
    return SessionDraft.fromJson(json);
  }

  /// The timed save armed in [epoch]. Superseded when the epoch moved on (an
  /// immediate change, flush, finish, discard, notification action or
  /// dispose, each of which saves or cancels the owed work itself). Held
  /// while callbacks are frozen: the work stays owed and is armed again when
  /// they unfreeze; a pending Finish saves it before its commit. Copies the
  /// state when it runs. A failure is reported and leaves the work owed for
  /// the next save.
  void _timedSave(int epoch) {
    final store = _draftStore;
    if (store == null || epoch != _saveEpoch || callbacksFrozen) return;
    _persistenceTail = _persistenceTail.then((_) async {
      if (epoch != _saveEpoch || callbacksFrozen) return;
      var reconciled = false;
      try {
        reconciled = await _reconcileNotificationAction(store);
        if (!_savePending && store.pending == null) return;
        // Settle an older save that failed with its frozen bytes first.
        if (store.pending != null) await _saveCurrent(store);
        if (epoch != _saveEpoch || callbacksFrozen) return;
        if (_savePending) {
          final ticks = _valueTicks;
          await _saveCurrent(store);
          if (epoch == _saveEpoch && ticks == _valueTicks) {
            _savePending = false;
          }
        }
        persistenceError = null;
        onAutosaveSaved?.call();
      } catch (e) {
        persistenceError = e;
        _savePending = true;
        onAutosaveError?.call(e);
      } finally {
        if (reconciled) _notify();
      }
    });
  }

  /// Lifecycle/transfer/backup/close barrier. Saves every owed change, an
  /// owed value tick included, and cancels the timed save. Failures leave
  /// exact work owed.
  Future<void> flushPersistence() {
    final finishing = _finishInFlight;
    if (finishing != null) return finishing.then<void>((_) {});
    _saveTimer?.cancel();
    final epoch = ++_saveEpoch;
    final work = _persistenceTail.then<void>((_) async {
      final store = _draftStore;
      if (store == null || _draft == null) return;
      if (_pendingFinish != null) {
        throw const StoreException('finish_retry_required');
      }
      var reconciled = false;
      try {
        reconciled = await _reconcileNotificationAction(store);
        if (_pendingFinish != null) {
          throw const StoreException('finish_retry_required');
        }
        if (!_savePending && store.pending == null) return;
        // Settle the already frozen older save. Finish may have prepared while
        // that write awaited SQL; it owns the next transition from this base.
        if (store.pending != null) {
          await _saveCurrent(store);
          if (_pendingFinish != null) {
            throw const StoreException('finish_retry_required');
          }
        }
        final ticks = _valueTicks;
        await _saveCurrent(store);
        if (epoch == _saveEpoch && ticks == _valueTicks) _savePending = false;
        persistenceError = null;
      } catch (error) {
        persistenceError = error;
        _savePending = true;
        rethrow;
      } finally {
        if (reconciled) _notify();
      }
    });
    // Every explicit flush and autosave shares one tail. Keep the returned
    // failure visible while allowing recovery/Finish to await a settled tail.
    _persistenceTail = work.then<void>(
      (_) {},
      onError: (Object error, StackTrace stack) {},
    );
    // A queued flush may meet Finish after admission. Join its outcome only
    // outside the internal tail that Finish itself waits for.
    return work.catchError((Object error, StackTrace stack) {
      final finishing = _finishInFlight;
      if (finishing != null &&
          error is StoreException &&
          error.category == 'finish_retry_required') {
        return finishing.then<void>((_) {});
      }
      Error.throwWithStackTrace(error, stack);
    });
  }

  /// An older build's +30s, tapped with a bare token (spec D2): step 1 of an
  /// add under a fresh intent, decided like a journaled one. True when it
  /// committed.
  Future<bool> applyNotificationAction(NotificationAction action) async =>
      (await applyNotificationIntent(
        legacyNotificationIntent(action),
      ))?.outcome ==
      NotificationOutcome.applied;

  /// Decides one notification intent through the autosave tail. Pending edits
  /// settle first; no older snapshot may overwrite the committed rest, and
  /// finish cannot prepare from the old revision while the intent is in
  /// flight. Null when it was not attempted (no store or draft, callbacks
  /// frozen, Finish pending): the intent waits. Throws when COMMIT is
  /// uncertain; the exact intent is then retained until SQL answers it.
  Future<NotificationConsumption?> applyNotificationIntent(
    NotificationIntent intent,
  ) {
    final store = _draftStore;
    if (store == null || _draft == null || callbacksFrozen) {
      return Future.value(null);
    }
    _notificationActionPending = true;
    _callbacksFrozen.value = true;
    _saveTimer?.cancel();
    final epoch = ++_saveEpoch;
    final previous = store.pendingNotificationIntent;
    if (previous == null) _beginNotificationRest();
    final work = _persistenceTail.then((_) async {
      var adopted = false;
      try {
        final reconciled = await _reconcilePendingNotification(store);
        adopted = reconciled?.change != null;
        if (_savePending || store.pending != null) {
          if (store.pending != null) await _saveCurrent(store);
          final ticks = _valueTicks;
          await _saveCurrent(store);
          if (epoch == _saveEpoch && ticks == _valueTicks) {
            _savePending = false;
          }
        }
        if (finishPending || _draft == null) {
          return null;
        }
        if (previous?.encode() == intent.encode()) return reconciled;
        if (_notificationRestEdits == null) _beginNotificationRest();
        final outcome = await store.consumeAction(intent);
        adopted = _adoptNotificationRest(outcome?.change) || adopted;
        persistenceError = null;
        // An applied rest is already durable. Ordinary listeners must not
        // autosave the pre-action rest or create a second consumption.
        return outcome;
      } catch (error) {
        persistenceError = error;
        rethrow;
      } finally {
        _notificationActionPending = false;
        _callbacksFrozen.value = callbacksFrozen;
        // Callbacks unfreeze: work still owed (a value moved meanwhile, or
        // a failed save) gets the timed save again.
        if (_savePending) _scheduleSave();
        if (!notificationActionUncertain) {
          _notificationRestEdits = null;
        }
        if (adopted) _notify();
      }
    });
    _persistenceTail = work.then<void>((_) {}, onError: (Object error) {});
    return work;
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _saveTimer?.cancel();
    _saveEpoch++;
    _callbacksFrozen.dispose();
    super.dispose();
  }

  SessionDraft get draft {
    assert(_draft != null, 'No active session — call buildFromTemplate first.');
    return _draft!;
  }

  /// Null-safe read for widgets that may render a frame while the draft is
  /// being torn down. `draft`'s assert is stripped in release, leaving a bare
  /// `!` that would crash instead.
  SessionDraft? get draftOrNull => _draft;

  bool get hasSession => _draft != null;

  // ── Build ─────────────────────────────────────────────────────────────────

  /// Initialises the controller from a [DayTemplate].
  ///
  /// Resolves each slot's catalog selection, reads its load reference for
  /// the prefill and PR detection, then builds the block list. A slot
  /// without a selection fails as `catalog_bytes_required`
  /// ([catalogBytesRequired]) before anything is built or stored: no
  /// profile the app opens holds one.
  Future<void> buildFromTemplate(
    DayTemplate template, {
    required ExerciseRepository exerciseRepo,
    required SessionRepository sessionRepo,
    CatalogBundle? currentBundle,
  }) async {
    // Count all slots, including unresolved references, before any lookup.
    if (template.slots.length > freshTemplateSlotLimit) {
      throw FreshSessionLimitException(
        FreshSessionLimit.templateSlots,
        count: template.slots.length,
      );
    }
    if (template.slots.any((slot) => slot.catalog == null)) {
      throw const StoreException(catalogBytesRequired);
    }
    final prescriptions = <ResolvedSlot>[];
    final originSlotIds = <String?>[];
    final originSlotRevisions = <int?>[];
    final selections = <CatalogSelectionEvidence>[];
    final catalogTargets = <Map<String, CatalogMetricEvidence>>[];
    final authoredRepRanges = <RepPair?>[];
    final plannedDrops = <int?>[], supersetIds = <String?>[];
    final supersets = slotSupersets(template.slots).byBlock;
    // The muscle resolution key of each slot whose upgrade writes, by slot.
    final upgrades = <int, String>{};
    final upgradeRequests = <String, CatalogSelectionEvidence>{};
    final references = <CatalogLoadReference>[];
    final dependencies = <List<OperationDependency>>[];
    final repository = CatalogExecutionRepository.local(sessionRepo.db);
    // Every slot is read in one transaction; nothing is written.
    await sessionRepo.db.readTransaction((tx) async {
      var remaining = freshGeneratedSetLimit;
      for (final slot in template.slots) {
        final exercise = await exerciseRepo.byIdIn(tx, slot.exerciseId);
        if (exercise == null) {
          continue;
        }

        final resolved = resolveSlot(slot, exercise);
        _validateSetCounts(resolved);
        // Subtract only validated bounded counts; stop before exceeding the cap.
        if (resolved.workSets > remaining ||
            resolved.warmupSets > remaining - resolved.workSets) {
          throw FreshSessionLimitException(
            FreshSessionLimit.generatedSets,
            exerciseName: exercise.name,
          );
        }
        remaining -= resolved.workSets + resolved.warmupSets;
        prescriptions.add(resolved);
        originSlotIds.add(slot.id);
        originSlotRevisions.add(slot.localRevision);
        selections.add(slot.catalog!);
        catalogTargets.add(slot.catalogTargets);
        authoredRepRanges.add(authoredRepRangeFor(slot, exercise));
        plannedDrops.add(slot.plannedDrops);
        supersetIds.add(supersets[slot]?.id);
      }

      // The planned current assessment becomes an immutable active selection.
      // Upgrade only an exact compatible execution; unavailable/incompatible
      // current choices retain recorded selections and their evidence. An
      // upgrade that needs no write (the context is already current) applies
      // here; one that writes waits for [upgradeSelections].
      if (currentBundle != null) {
        final resolutions = await repository.resolveMusclesIn(
          tx,
          selections,
          currentBundle: currentBundle,
          newUse: true,
        );
        final upgraded = <String, CatalogSelectionEvidence>{};
        for (var i = 0; i < selections.length; i++) {
          final resolution = resolutions[selections[i].muscleResolutionKey];
          if (resolution?.profile == null) continue;
          final recorded = selections[i];
          // Something this phone never received: the slot may quote a
          // revision it does not hold.
          if (resolution!.recordedProfile == null) {
            selections[i] = await repository.heldSelectionIn(tx, selections[i]);
          }
          final selection = selections[i];
          if (selection.bundleDigest == currentBundle.digest) continue;
          final key = selection.muscleResolutionKey;
          if (upgradeRequests.containsKey(key)) {
            upgrades[i] = key;
            continue;
          }
          var frozen = upgraded[key];
          if (frozen == null) {
            final PreparedCatalogSelection prepared;
            try {
              prepared = await repository.prepareSelectionIn(
                tx,
                bundle: currentBundle,
                variantId: selection.variantId,
                setupId: selection.contextId,
                catalogNamespace: selection.catalogNamespace,
                displayLabel: selection.displayLabel,
              );
            } on StoreException catch (error) {
              // A setup that may not move keeps what the slot recorded.
              if (!_keepsRecordedSelection(error.category)) rethrow;
              selections[i] = recorded;
              continue;
            }
            if (prepared.intent != null) {
              upgradeRequests[key] = selection;
              upgrades[i] = key;
              continue;
            }
            frozen = (await repository.ownedSelectionIn(
              tx,
              prepared.selection,
            )).selection;
            upgraded[key] = frozen;
          }
          selections[i] = frozen;
        }
      }
      for (final selection in selections) {
        references.add(
          await readCatalogLoadReference(tx, selection, includeLastSets: true),
        );
        dependencies.add(await catalogSelectionDependencies(tx, selection));
      }
    });
    // No generated block, per-set UUID or draft mutation precedes preflight.
    final blocks = <BlockState>[];
    final pending = <String, _PendingUpgrade>{
      for (final MapEntry(:key, value: request) in upgradeRequests.entries)
        key: _PendingUpgrade(currentBundle!, request),
    };
    for (var i = 0; i < prescriptions.length; i++) {
      final selection = selections[i];
      final block = buildCatalogBlock(
        resolved: prescriptions[i],
        selection: selection,
        targets: catalogTargets[i],
        repRange: authoredRepRanges[i],
        originSlotId: originSlotIds[i],
        originSlotRevision: originSlotRevisions[i],
        reference: references[i],
        loadUnit: _loadUnit,
        plannedDrops: plannedDrops[i],
      )..supersetId = supersetIds[i];
      block.catalogDependencies.addAll(dependencies[i]);
      blocks.add(block);
      if (upgrades[i] case final key?) {
        pending[key]!.blocks.add((
          block: block,
          selection: selection,
          targets: catalogTargets[i],
          fingerprint: _upgradeFingerprint(block),
        ));
      }
    }

    tidySupersets(blocks);
    expandOnlyFirst(blocks);
    _pendingUpgrades
      ..clear()
      ..addAll(pending.values);
    _setsEdited.clear();
    _draft = SessionDraft(
      templateId: template.id,
      name: template.name,
      focus: template.focus ?? '',
      startedAt: DateTime.now(),
      blocks: blocks,
    );
    notifyListeners();
  }

  /// The selection upgrades [buildFromTemplate] left because they write.
  final _pendingUpgrades = <_PendingUpgrade>[];

  /// Blocks a set was added to, removed from or restored to since the
  /// build, until [upgradeSelections] has run.
  final _setsEdited = Set<BlockState>.identity();

  /// Commits the selection upgrades [buildFromTemplate] left, as the build
  /// before the live screen did: one new context revision per older
  /// selection whose current catalog assessment is compatible. Each block
  /// built on that older selection whose sets are still the untouched
  /// prefilled ones then takes the upgraded selection, its load reference
  /// and its dependencies, so the workout equals one built after the
  /// upgrade. A block the user changed in any way since the build (a set
  /// added, removed or restored, even if undone, or any value, log or
  /// evidence of its own) keeps its older selection for all of its sets,
  /// which stays committed and valid. Nothing changes in memory once the
  /// workout is disposed or its finish has begun. Runs once; a failure
  /// leaves the workout as built and the next start upgrades again.
  Future<void> upgradeSelections(SessionRepository sessionRepo) async {
    final pending = List.of(_pendingUpgrades);
    _pendingUpgrades.clear();
    if (pending.isEmpty) return;
    try {
      await _upgradeSelections(sessionRepo, pending);
    } finally {
      _setsEdited.clear();
    }
  }

  Future<void> _upgradeSelections(
    SessionRepository sessionRepo,
    List<_PendingUpgrade> pending,
  ) async {
    final repository = CatalogExecutionRepository.local(sessionRepo.db);
    final owned = <CatalogOwnedSelection>[];
    for (final upgrade in pending) {
      final request = upgrade.request;
      owned.add(
        await repository.commitPrepared(
          await repository.prepareSelection(
            bundle: upgrade.bundle,
            variantId: request.variantId,
            setupId: request.contextId,
            catalogNamespace: request.catalogNamespace,
            displayLabel: request.displayLabel,
          ),
        ),
      );
    }
    final references = await sessionRepo.db.readTransaction(
      (tx) async => [
        for (final o in owned)
          await readCatalogLoadReference(
            tx,
            o.selection,
            includeLastSets: true,
          ),
      ],
    );
    final draft = _draft;
    if (_disposed || draft == null || finishPending) return;
    var changed = false;
    for (final (index, upgrade) in pending.indexed) {
      for (final (:block, :selection, :targets, :fingerprint)
          in upgrade.blocks) {
        if (!draft.blocks.contains(block) ||
            !identical(block.catalogSelection, selection) ||
            _setsEdited.contains(block) ||
            _upgradeFingerprint(block) != fingerprint) {
          continue;
        }
        final fresh = buildCatalogBlock(
          resolved: block.resolved,
          selection: owned[index].selection,
          targets: targets,
          repRange: block.targetRepRange,
          originSlotId: block.originSlotId,
          originSlotRevision: block.originSlotRevision,
          reference: references[index],
          loadUnit: _loadUnit,
        );
        // The sets keep their ids; only their prefilled or seeded evidence
        // and its marks change.
        for (final (i, set) in block.warmupSets.indexed) {
          final built = fresh.warmupSets[i];
          set._open(built.catalog!, built._origins);
        }
        for (final (i, set) in block.workingSets.indexed) {
          final built = fresh.workingSets[i];
          set._open(built.catalog!, built._origins);
        }
        block.catalogSelection = fresh.catalogSelection;
        block.catalogBaselines
          ..clear()
          ..addAll(fresh.catalogBaselines);
        block.catalogLastMetrics
          ..clear()
          ..addAll(fresh.catalogLastMetrics);
        block.catalogLastSets
          ..clear()
          ..addAll(fresh.catalogLastSets);
        for (final set in block.workingSets) {
          refillDrops(block, set, _loadUnit);
        }
        block.catalogDependencies
          ..clear()
          ..addAll(owned[index].dependencies);
        block.bestKg = fresh.bestKg;
        block.lastTop = fresh.lastTop;
        changed = true;
      }
    }
    if (changed) notifyListeners();
  }

  /// Seeds an empty session with no blocks (custom / ad-hoc workout).
  ///
  /// Used by the launcher's "Start empty" option before pushing
  /// [ActiveSessionScreen].
  void seedEmpty({required String name, required String focus}) {
    _draft = SessionDraft(
      templateId: null,
      name: name,
      focus: focus,
      startedAt: DateTime.now(),
      blocks: [],
    );
    notifyListeners();
  }

  /// Seeds the controller directly — for use in tests only.
  @visibleForTesting
  void seedForTest(SessionDraft draft) {
    tidySupersets(draft.blocks);
    _draft = draft;
    notifyListeners();
  }

  // ── Rest timer (app-scoped so it survives minimizing the screen) ─────────
  DateTime? restStart;
  int restTotal = 0;

  /// When the last rest ended (ran out or was skipped), for the header's
  /// "rested" count-up. In memory only, like the live set: null after a
  /// resume, and cleared when the next rest starts.
  DateTime? restEndedAt;

  bool get resting => restStart != null;

  /// Sets the rest. A running rest ends the wait of a round.
  void _setRest(_RestState state) {
    restStart = state.start;
    restTotal = state.total;
    restEndedAt = state.endedAt;
    if (restStart != null) _waiting = const [];
  }

  /// Changes the rest by [edit], also on the one a notification action in
  /// flight commits: its queued edits are replayed there in order.
  void _editRest(_RestState Function(_RestState) edit) {
    _notificationRestEdits?.add(edit);
    _setRest(edit((start: restStart, total: restTotal, endedAt: restEndedAt)));
  }

  void startRest(int seconds) {
    if (finishPending) {
      throw const StoreException('finish_retry_required');
    }
    final start = DateTime.now();
    // Log Set remains responsive. Its new rest is ordered after the in-flight
    // notification, with the tap's absolute start rather than a later retry.
    _editRest((_) => (start: start, total: seconds, endedAt: null));
    notifyListeners();
  }

  /// Extends the running rest. Refused while [callbacksFrozen]: the
  /// extension is shown as unavailable then, never applied silently.
  void addRestTime(int seconds) {
    if (finishPending) {
      throw const StoreException('finish_retry_required');
    }
    if (restStart == null || callbacksFrozen) {
      return;
    }
    _editRest(
      (state) => (
        start: state.start,
        total: state.start == null ? state.total : state.total + seconds,
        endedAt: state.endedAt,
      ),
    );
    notifyListeners();
  }

  /// Ends the rest. A late call (the app was backgrounded when it ran out)
  /// dates the end to when the countdown reached zero, not to now.
  void stopRest() {
    if (finishPending) {
      throw const StoreException('finish_retry_required');
    }
    if (restStart == null) {
      return;
    }
    _endRest();
    notifyListeners();
  }

  void _endRest() {
    final now = DateTime.now();
    _editRest((state) {
      final deadline = state.start?.add(Duration(seconds: state.total));
      return (
        start: null,
        total: 0,
        endedAt: deadline == null
            ? state.endedAt
            : now.isBefore(deadline)
            ? now
            : deadline,
      );
    });
  }

  /// Sets rest state directly (used to reconcile after a background +30s tap
  /// that the live controller didn't see). No-op if unchanged.
  void setRestRaw(DateTime? restStart, int restTotal) {
    if (finishPending) {
      throw const StoreException('finish_retry_required');
    }
    if (this.restStart == restStart && this.restTotal == restTotal) {
      return;
    }
    _editRest(
      (state) => (start: restStart, total: restTotal, endedAt: state.endedAt),
    );
    notifyListeners();
  }

  // ── One rest per round (supersets and drop sets S8) ──────────────────────
  //
  // A round is what [WorkoutPart.sameRound] says: outside a superset one
  // working set with its drops. A newly logged part either completes its
  // round, and the rest starts, or leaves something open, and the round
  // waits. All of this is in memory only, like the live set's open bit.

  /// The rest of an exercise in seconds: its own setting, else the app's for
  /// its kind. The live screen supplies it from the settings.
  int Function(BlockState block) restSecondsOf = _defaultRestSeconds;

  static int _defaultRestSeconds(BlockState block) =>
      block.exercise.defaultRestSeconds ?? (block.exercise.compound ? 180 : 90);

  /// The logged parts of the round that waits, in the order they were logged;
  /// empty when none waits.
  List<String> _waiting = const [];

  /// Whether a round waits: something of it is logged, something is open, and
  /// no rest runs. The rest row then says "No rest" and offers [restNow].
  bool get roundWaiting => _waiting.isNotEmpty;

  /// Every part logged in this workout since it was opened, in the order it
  /// was logged.
  final _logOrder = <String>[];

  /// The rest a round started: when, the round's logged parts with the last
  /// one at the end, and the "rested" mark it replaced.
  ({DateTime start, List<String> parts, DateTime? endedBefore})? _roundRest;

  /// What the rest row said before the last log, for its Undo. A rest that
  /// ran then does not come back.
  ({String part, List<String> waiting, DateTime? endedAt})? _beforeLog;

  /// The same for the last deleted part, with what the deletion left, and for
  /// a set the block and set it was: Undo changes the rest only while nothing
  /// else has.
  ({
    String part,
    BlockState block,
    SetState? set,
    List<String> waiting,
    DateTime? start,
    DateTime? endedAt,
    List<String> waitingAfter,
    DateTime? startAfter,
  })?
  _beforeRemoval;

  /// The parts of [part]'s round, open and logged.
  List<WorkoutPart> _roundOf(WorkoutPart part) =>
      parts.where(part.sameRound).toList();

  /// The logged ones of [round], in the order they were logged.
  List<String> _loggedIn(List<WorkoutPart> round) {
    final logged = {
      for (final part in round)
        if (part.done) part.id,
    };
    return [
      ...logged.where((id) => !_logOrder.contains(id)),
      ..._logOrder.where(logged.contains),
    ];
  }

  void _startRoundRest(List<String> logged, int seconds) {
    final start = DateTime.now();
    _roundRest = (start: start, parts: logged, endedBefore: restEndedAt);
    _editRest((_) => (start: start, total: seconds, endedAt: null));
  }

  /// Starts the rest of [round]: the longest of its exercises'.
  void _restAfterRound(List<WorkoutPart> round) => _startRoundRest(
    _loggedIn(round),
    round.map((part) => restSecondsOf(part.block)).reduce(math.max),
  );

  /// Lets [round] wait: a running rest ends.
  void _waitFor(List<WorkoutPart> round) {
    if (resting) _endRest();
    _waiting = _loggedIn(round);
  }

  /// After a change of the parts: a round goes on waiting while one of its
  /// logged parts has an open one in its round. Else the rest starts for the
  /// round that now holds the last of them, or nothing when none is left.
  void _settleWaiting() {
    if (_waiting.isEmpty || finishPending) return;
    final all = parts.toList();
    final logged = [
      for (final id in _waiting) ...all.where((p) => p.id == id && p.done),
    ];
    final waiting = [
      for (final part in logged)
        if (all.any((other) => !other.done && other.sameRound(part))) part.id,
    ];
    if (waiting.isEmpty && logged.isNotEmpty) {
      _restAfterRound(_roundOf(logged.last));
    } else {
      _waiting = waiting;
    }
  }

  /// "Rest now": starts the rest of the round that waits early. Works while a
  /// notification action is being saved, as a log does.
  void restNow() {
    if (finishPending) {
      throw const StoreException('finish_retry_required');
    }
    final last = parts.where((part) => part.id == _waiting.lastOrNull);
    if (last.isEmpty) return;
    _restAfterRound(_roundOf(last.first));
    notifyListeners();
  }

  // ── Live set ───────────────────────────────────────────────────────────
  //
  // One source for "the part the log bar acts on": [livePart], a set or a
  // drop. The rest row's and the notification's next line read it through
  // [nextPart]. Whether that part's editor is open is one more bit,
  // [liveSetOpen], so at most one part is open and it is always the bar's.
  // The tapped part and the RIR strip are saved with the draft; open or
  // closed is not. Every call that takes a `drop` acts on that drop of the
  // set, and on the set's own values without one.

  String? _focusedSetId;
  String? _rirPromptSetId;

  /// Whether the live set's editor is open (plan 2026-12-18 D8). In memory
  /// only: a resumed workout opens the bar's set. A log, an undo and a
  /// removal leave it as it is, so with the set closed the next one stays
  /// closed; only [closeLiveSet] closes and only [focusSet] opens.
  bool _liveSetOpen = true;
  bool get liveSetOpen => _liveSetOpen;

  /// Whether the live set's values are on screen: its editor is open and its
  /// exercise shows its sets. When false the log bar names the values (D9).
  bool get liveSetShown {
    final live = livePart;
    return live != null && _liveSetOpen && live.block.expanded;
  }

  /// Folds the open set into a row (a tap on its title row). The bar keeps
  /// logging the same set. Nothing of this is saved.
  void closeLiveSet() {
    if (!_liveSetOpen) return;
    _liveSetOpen = false;
    _notify();
  }

  /// Closes the RIR strip. It has no timer: only an action on another set or
  /// a change to the set list closes it. The strip of [unlessOf] stays, for
  /// an action on one of that set's drops.
  void _closeRirPrompt({SetState? unlessOf}) {
    if (unlessOf?.id != _rirPromptSetId) _rirPromptSetId = null;
  }

  /// Whether any set in the workout has been logged (warm-ups included): the
  /// header keeps its rest row from then on.
  bool get hasLoggedSet =>
      _draft?.blocks.any(
        (b) => b.allSets.any((s) => s.done || s.drops.any((d) => d.done)),
      ) ??
      false;

  /// Every part of the workout in the order it is done ([workoutOrder]).
  Iterable<WorkoutPart> get parts => workoutOrder(_draft?.blocks ?? const []);

  /// [set]'s part, or its [drop]'s, or null when it is not in the workout.
  WorkoutPart? partOf(SetState set, {DropState? drop}) =>
      parts.where((part) => part.id == (drop?.id ?? set.id)).firstOrNull;

  /// The part the log bar acts on: the tapped one while it still exists, else
  /// the first open one in the workout's order. Null when nothing is open.
  WorkoutPart? get livePart {
    final focused = _focusedSetId;
    WorkoutPart? open;
    for (final part in parts) {
      if (part.id == focused) return part;
      if (!part.done) {
        if (focused == null) return part;
        open ??= part;
      }
    }
    return open;
  }

  /// What the header's "Next ·" line and the notification name: the live part
  /// while it is still to do, otherwise the first one still to do. A logged
  /// part open for correction is never "next".
  WorkoutPart? get nextPart {
    final live = livePart;
    if (live != null && !live.done) {
      return live;
    }
    return parts.where((part) => !part.done).firstOrNull;
  }

  /// The set of [livePart]; it may be logged while one of its drops is live.
  LiveSet? get liveSet => _setOf(livePart);

  /// The set of [nextPart].
  LiveSet? get nextPendingSet => _setOf(nextPart);

  static LiveSet? _setOf(WorkoutPart? part) =>
      part == null ? null : (block: part.block, set: part.set);

  /// The logged set whose RIR strip is open, or null.
  String? get rirPromptSetId => _rirPromptSetId;

  /// Makes [set] the live set and opens it (a tap on its row, the closed
  /// row of the live set included). Closes the RIR strip: a tap on another
  /// set moves on, and a tap on the prompted set turns it into the open set.
  /// A tap on a [drop] of the prompted set leaves the strip.
  void focusSet(SetState set, {DropState? drop}) {
    if (finishPending) {
      throw const StoreException('finish_retry_required');
    }
    final id = drop?.id ?? set.id;
    final keepsStrip = drop != null && _rirPromptSetId == set.id;
    if (_focusedSetId == id &&
        (_rirPromptSetId == null || keepsStrip) &&
        _liveSetOpen) {
      return;
    }
    _focusedSetId = id;
    _liveSetOpen = true;
    if (!keepsStrip) _closeRirPrompt();
    notifyListeners();
  }

  /// The log bar: logs the live part ([logLiveSet]), then decides the rest of
  /// its round (S8). A newly logged part that leaves something open in its
  /// round ends a running rest and lets the round wait; else the round's rest
  /// starts. A warm-up and a correction change no rest.
  ({BlockState block, SetState set, DropState? drop, bool newlyDone})?
  logLivePart({bool? showRir}) {
    if (finishPending) {
      throw const StoreException('finish_retry_required');
    }
    final logged = logLiveSet(showRir: showRir);
    if (logged == null || !logged.newlyDone || logged.set.isWarmup) {
      return logged;
    }
    final part = partOf(logged.set, drop: logged.drop)!;
    final round = _roundOf(part);
    _rememberLog(part.id);
    if (round.every((part) => part.done)) {
      _restAfterRound(round);
    } else {
      _waitFor(round);
    }
    notifyListeners();
    return logged;
  }

  void _rememberLog(String part) =>
      _beforeLog = (part: part, waiting: _waiting, endedAt: restEndedAt);

  /// Logs the live part without its rest, or — when it is already logged —
  /// confirms the correction made in the live card. Focus then falls back to
  /// the first open part; when that is in another exercise or superset, the
  /// one just finished collapses (only if everything in it is done) and the
  /// next one expands. A valid target may offer the optional RIR strip;
  /// no-target logging closes it, and logging a drop leaves the strip of its
  /// set. The logged values are carried to the pending sets that follow a log
  /// ([_carryFrom]); a drop's are not. Returns null when nothing is live.
  ({BlockState block, SetState set, DropState? drop, bool newlyDone})?
  logLiveSet({bool? showRir}) {
    final live = livePart;
    if (live == null) {
      return null;
    }
    if (!live.loggable) {
      throw const StoreException('catalog_measurements_required');
    }
    final newlyDone = !live.done;
    if (live.drop case final drop?) {
      drop.done = true;
    } else {
      live.set.done = true;
      _carryFrom(live.block, live.set, newlyDone: newlyDone);
    }
    if (newlyDone && !live.isWarmup) {
      _logOrder
        ..remove(live.id)
        ..add(live.id);
    }
    _focusedSetId = null;
    if (live.drop != null) {
      _closeRirPrompt(unlessOf: live.set);
    } else if (newlyDone &&
        !live.set.isWarmup &&
        (showRir ?? live.block.resolved.hasRirTarget)) {
      _rirPromptSetId = live.set.id;
    } else {
      _closeRirPrompt();
    }
    final next = livePart;
    if (next != null && !live.group.contains(next.block)) {
      if (live.group.every((b) => b.allSets.every((s) => s.complete))) {
        _expand(live.group, false);
      }
      _expand(next.group, true);
    }
    notifyListeners();
    return (
      block: live.block,
      set: live.set,
      drop: live.drop,
      newlyDone: newlyDone,
    );
  }

  /// Un-logs [set] and makes it the live set. Use [undoLog] for a user's
  /// Undo or "Mark as not done": it also stops the rest that log started.
  /// No value changes, on [set] or on the sets its log carried to; [set]
  /// keeps its marks, so an untouched one follows later logs again. When
  /// [set] is in another exercise than the live set was, that exercise
  /// opens, as a log moving on does. A round that waited for it settles.
  void markNotDone(SetState set, {DropState? drop}) {
    final before = livePart?.block;
    if (drop == null) {
      set.done = false;
    } else {
      drop.done = false;
    }
    _focusedSetId = drop?.id ?? set.id;
    _logOrder.remove(_focusedSetId);
    _closeRirPrompt(unlessOf: drop == null ? null : set);
    _openLiveBlock(before);
    _settleWaiting();
    notifyListeners();
  }

  static void _expand(List<BlockState> group, bool expanded) {
    for (final block in group) {
      block.expanded = expanded;
    }
  }

  /// Opens or closes [block]'s sets (a tap on its header) and saves that
  /// with the draft. Any exercise can be closed, the one holding the live
  /// set included; the log bar keeps logging that set. The exercises of a
  /// superset open and close together.
  void setExpanded(BlockState block, bool expanded) {
    final group = exerciseGroupOf(draft.blocks, block);
    if (group.every((b) => b.expanded == expanded)) return;
    _expand(group, expanded);
    notifyListeners();
  }

  /// Opens the exercise or superset holding the live part when an edit moved
  /// the live part out of the one of [before]. One the user closed stays
  /// closed while the live part stays in it.
  void _openLiveBlock(BlockState? before) {
    final after = livePart;
    if (after != null && !after.group.contains(before)) {
      _expand(after.group, true);
    }
  }

  /// Starts a rest of [seconds] after [set] was newly logged, remembering that
  /// this log started it so [undoLog] can stop exactly this rest.
  /// [logLivePart] decides by the round instead.
  void startRestAfterLog(SetState set, int seconds) {
    if (finishPending) {
      throw const StoreException('finish_retry_required');
    }
    _rememberLog(set.id);
    _startRoundRest([set.id], seconds);
    notifyListeners();
  }

  /// Whether the running rest is the one logging [set] (or its [drop])
  /// started: an older rest, or one started (or restarted) since, is not.
  bool restStartedBy(SetState set, {DropState? drop}) =>
      _restRunning && _roundRest!.parts.last == (drop?.id ?? set.id);

  /// Whether the running rest is the one [_roundRest] tells of.
  bool get _restRunning => resting && _roundRest?.start == restStart;

  /// Undo of a log: [set] (or its [drop]) is not done again and becomes the
  /// live part. The rest stops only if this log started it ([restStartedBy]),
  /// and the rest row says again what it said before the log (the "rested"
  /// mark, or a round that waited), but no rest that had been running — also
  /// when a notification rest action is still saving. False, with nothing
  /// changed, when it is no longer a logged part of this workout or a Finish
  /// is pending (a late toast action after the workout moved on).
  bool undoLog(SetState set, {DropState? drop}) {
    final part = partOf(set, drop: drop);
    if (finishPending || part == null || !part.done) {
      return false;
    }
    final before = _beforeLog?.part == part.id ? _beforeLog : null;
    final stops = restStartedBy(set, drop: drop);
    final waited = _waiting.lastOrNull == part.id;
    if (stops) {
      _dropRest(
        restStart,
        before == null ? _roundRest!.endedBefore : before.endedAt,
      );
    } else if (waited && before != null) {
      _dropRest(null, before.endedAt);
    }
    if (before != null) {
      _beforeLog = null;
      if (stops || waited) _waiting = before.waiting;
    }
    markNotDone(set, drop: drop);
    return true;
  }

  /// Leaves no rest and the mark [endedAt], if the rest is still the one that
  /// started at [start] (+30s keeps the start; a skip or a new rest does not).
  /// A notification rest action in flight replays this on its committed rest.
  void _dropRest(DateTime? start, DateTime? endedAt) => _editRest(
    (state) => state.start == start
        ? (start: null, total: 0, endedAt: endedAt)
        : state,
  );

  /// A tap on the RIR strip: stores [rir]; the strip stays open.
  void setRirFromPrompt(SetState set, int? rir) {
    set.rir = rir;
    _rirPromptSetId = set.id;
    notifyListeners();
  }

  // ── Computed getters ──────────────────────────────────────────────────────

  /// Wall-clock elapsed since the session started.
  Duration get elapsed => DateTime.now().difference(draft.startedAt);

  /// Number of working sets that have been ticked done.
  int get doneWork =>
      draft.blocks.expand((b) => b.workingSets).where((s) => s.done).length;

  /// Total number of working sets (done + not done).
  int get totalWork => draft.blocks.fold(0, (n, b) => n + b.workingSets.length);

  /// Working sets not logged yet; warm-ups never count. Finishing leaves
  /// these out of the saved workout, so Finish asks first while any remain.
  /// A set with an open drop counts as one of them.
  int get unloggedWorkingSets => draft.blocks
      .expand((b) => b.workingSets)
      .where((s) => !s.complete)
      .length;

  /// Whether discarding would lose anything the user did: a set is done or
  /// one of its values was touched, or blocks or sets were added, removed
  /// or moved. A pristine fresh draft discards without asking.
  bool get hasEdits {
    final d = _draft;
    if (d == null) return false;
    return _structureEdited ||
        d.blocks.any(
          (b) => b.allSets.any(
            (s) =>
                s.done ||
                s.weightTouched ||
                s.repsTouched ||
                s.rirTouched ||
                s.catalogTouched ||
                s.drops.any((d) => d.done || d.touched),
          ),
        );
  }

  bool _structureEdited = false;

  /// Whether the session can be finished (at least one working set done).
  bool get canFinish =>
      doneWork >= 1 &&
      !draft.blocks.expand((b) => b.allSets).any((s) => s.done && !s.storable);

  /// Number of exercise contexts that have beaten their best in this
  /// session, using the current local best evidence: per block, each
  /// setup (`setupKey`) of its done working sets counts once. As for the set
  /// badge (`catalogTopForSet`), a context with no previous best has no PR,
  /// and a block without a selection has none (catalog send follow-ups D3).
  int get prCount {
    var count = 0;
    for (final block in draft.blocks) {
      if (block.catalogSelection == null) continue;
      final contexts = <String, List<SetState>>{};
      for (final set in block.workingSets.where((s) => s.done)) {
        final selection = set.catalog?.selection;
        if (selection?.supportsLoadProgression == true) {
          (contexts[selection!.setupKey] ??= []).add(set);
        }
      }
      for (final sets in contexts.values) {
        // The baselines are kept per exact context, so each set looks up its
        // own.
        if (sets.any((s) {
          final evidence = s.catalog!;
          final best = block
              .catalogBaselines[evidence.selection.compatibilityKey]
              ?.loadKg;
          final load = evidence.metrics['reported_load']?.loadKg;
          return best != null && load != null && load.compareTo(best) > 0;
        })) {
          count++;
        }
      }
    }
    return count;
  }

  // ── Mutations ─────────────────────────────────────────────────────────────

  /// Stores [text] as [set]'s [metric]. With [asValueChange] (the live
  /// editor's ruler, typed value or removal) listeners hear it through
  /// [valueChanged]; otherwise it is an immediate change. With [drop] the
  /// value is that drop's. The open drops after it that nobody touched follow
  /// ([refillDrops]).
  void updateCatalogMetric(
    SetState set,
    String metric,
    String text, {
    String? unit,
    bool asValueChange = false,
    DropState? drop,
  }) {
    final evidence = set.catalog;
    if (evidence == null) throw const StoreException('catalog_set_required');
    final current = drop?.metrics ?? evidence.metrics;
    final changed = evidence.withMetrics({
      ...current,
      metric: CatalogMetricEvidence.fromInput(
        text,
        metric: metric,
        unit:
            unit ??
            current[metric]?.unit ??
            CatalogMetricEvidence.defaultUnit(metric),
      ),
    });
    if (drop == null) {
      set.catalog = changed;
      set.catalogTouched = true;
    } else {
      drop
        ..metrics = changed.metrics
        ..touched = true;
    }
    _refillDrops(set);
    if (asValueChange) {
      valueChanged(set, drop: drop);
    } else {
      notifyListeners();
    }
  }

  void _refillDrops(SetState set) {
    if (set.drops.isEmpty) return;
    final block = draft.blocks.where((b) => b.workingSets.contains(set));
    if (block.isNotEmpty) refillDrops(block.first, set, _loadUnit);
  }

  /// Appends one new occurrence and preserves all prior pending/logged sets,
  /// their measurements and the running timer.
  ///
  /// The new set prefills from the last session in [selection]'s setup
  /// (rules 2-4 of [catalogSetDefaults]: the same-numbered set among this
  /// block's sets of that kind and setup, then the top set for a
  /// working set). A metric that gives nothing takes what this workout's
  /// last log of that kind and context left ([CatalogCarry]), else the seed
  /// ([catalogSetSeed]), each marked. It stays untouched. When the new set
  /// becomes the live set in another exercise than the live set was in,
  /// that exercise opens, as a log moving on does. In a superset the set is
  /// for this exercise alone and goes into the first round after its last
  /// one; [addRound] adds one to every exercise.
  SetState appendCatalogSet(
    BlockState block,
    CatalogSelectionEvidence selection, {
    bool isWarmup = false,
    List<OperationDependency> dependencies = const [],
  }) {
    if (finishPending) throw const StoreException('finish_retry_required');
    final before = livePart?.block;
    final group = exerciseGroupOf(draft.blocks, block);
    final added = _addSet(
      block,
      selection,
      isWarmup: isWarmup,
      dependencies: dependencies,
      round: isWarmup || group.length == 1
          ? null
          : roundForAddedSet(group, block),
    );
    _setsAdded(before);
    return added;
  }

  void _setsAdded(BlockState? before) {
    _structureEdited = true;
    _closeRirPrompt();
    // Added to a finished exercise above the live one, the new set is the
    // live set: its exercise opens. Added to the live exercise it changes
    // nothing, and an exercise the user closed stays closed.
    _openLiveBlock(before);
    notifyListeners();
  }

  /// "Add round": one new set of every exercise of [block]'s superset, in one
  /// new round at the end; each opens as [appendCatalogSet] says. Outside a
  /// superset it adds one set.
  void addRound(BlockState block) {
    if (finishPending) throw const StoreException('finish_retry_required');
    final group = exerciseGroupOf(draft.blocks, block);
    if (group.any((b) => b.catalogSelection == null)) {
      throw const StoreException(catalogBytesRequired);
    }
    final before = livePart?.block;
    final round = group.length == 1 ? null : newRound(group);
    for (final member in group) {
      _addSet(member, member.catalogSelection!, round: round);
    }
    _setsAdded(before);
  }

  SetState _addSet(
    BlockState block,
    CatalogSelectionEvidence selection, {
    bool isWarmup = false,
    List<OperationDependency> dependencies = const [],
    int? round,
  }) {
    final key = selection.compatibilityKey;
    final index = (isWarmup ? block.warmupSets : block.workingSets)
        .where((set) => set.catalog?.selection.setupKey == selection.setupKey)
        .length;
    final opening = catalogSetOpening(
      selection: selection,
      defaults: catalogSetDefaults(
        selection: selection,
        isWarmup: isWarmup,
        index: index,
        lastSets: block.catalogLastSets[key] ?? const [],
        lastTop: block.catalogLastMetrics[key],
      ),
      carried: _carriedFor(block, isWarmup, selection),
      seed: catalogSetSeed(
        selection: selection,
        isWarmup: isWarmup,
        planRepLow: block.targetRepRange?.low,
        loadUnit: _loadUnit,
      ),
    );
    final added = SetState(
      id: uuid.v4(),
      weightKg: 0,
      reps: 0,
      rir: null,
      isWarmup: isWarmup,
      done: false,
      catalog: CatalogSetEvidence(
        selection: selection,
        metrics: opening.metrics,
      ),
      catalogOrigins: opening.origins,
      round: round,
    )..weightUnavailable = true;
    block.catalogSelection = selection;
    for (final dependency in dependencies) {
      if (!block.catalogDependencies.any(
        (known) => known.operationId == dependency.operationId,
      )) {
        block.catalogDependencies.add(dependency);
      }
    }
    (isWarmup ? block.warmupSets : block.workingSets).add(added);
    _setsEdited.add(block);
    return added;
  }

  // ── Drops (supersets and drop sets S9, S10) ───────────────────────────────

  /// Whether [set] offers "Add drop": a working set that records a load and
  /// repetitions and has room for one more.
  bool canAddDrop(SetState set) =>
      !set.isWarmup &&
      set.drops.length < maxCatalogDrops &&
      (set.catalog?.selection.offersDrops ?? false);

  /// "Add drop": adds one after [set]'s last part, opened with
  /// [catalogDropOpening]. On a logged set it becomes the live part and opens,
  /// unless a part of this set is live and still open; if the set's round
  /// started the running rest, that rest ends and the round waits. Null, with
  /// nothing changed, when [canAddDrop] is false.
  DropState? addDrop(BlockState block, SetState set) {
    if (finishPending) throw const StoreException('finish_retry_required');
    if (!canAddDrop(set)) return null;
    final live = livePart;
    final drop = DropState();
    set.drops.add(drop);
    refillDrops(block, set, _loadUnit);
    _setsEdited.add(block);
    _structureEdited = true;
    _closeRirPrompt(unlessOf: set);
    if (set.done && !(live != null && identical(live.set, set) && !live.done)) {
      _focusedSetId = drop.id;
      _liveSetOpen = true;
      _openLiveBlock(live?.block);
    }
    if (set.done && _restRunning) {
      final round = _roundOf(partOf(set)!);
      if (round.any((part) => _roundRest!.parts.contains(part.id))) {
        _waitFor(round);
      }
    }
    notifyListeners();
    return drop;
  }

  /// Removes [drop] from [set] and returns its place there (-1 if it was not
  /// there), for [restoreDrop]. The drops after it follow the part before.
  int removeDrop(BlockState block, SetState set, DropState drop) {
    final before = livePart?.block;
    final index = set.drops.indexOf(drop);
    if (index < 0) return index;
    _removePart(drop.id, block, null, () => set.drops.remove(drop));
    refillDrops(block, set, _loadUnit);
    if (_focusedSetId == drop.id) _focusedSetId = null;
    _setsEdited.add(block);
    _structureEdited = true;
    _closeRirPrompt(unlessOf: set);
    _openLiveBlock(before);
    notifyListeners();
    return index;
  }

  /// Undo for [removeDrop]: puts [drop] back at [index] (clamped), and the
  /// rest row back to what it said before. A no-op once [set] or its exercise
  /// has left the workout or [set] is full.
  void restoreDrop(BlockState block, SetState set, DropState drop, int index) {
    if (partOf(set) == null || set.drops.length >= maxCatalogDrops) return;
    final before = livePart?.block;
    set.drops.insert(index.clamp(0, set.drops.length), drop);
    refillDrops(block, set, _loadUnit);
    _setsEdited.add(block);
    _closeRirPrompt(unlessOf: set);
    _restoreRest(drop.id);
    _openLiveBlock(before);
    notifyListeners();
  }

  /// Takes a part out of the workout by [remove] and settles a round that
  /// waited, keeping what Undo needs ([_restoreRest]).
  void _removePart(
    String part,
    BlockState block,
    SetState? set,
    void Function() remove,
  ) {
    final waiting = _waiting, start = restStart, endedAt = restEndedAt;
    remove();
    _settleWaiting();
    _beforeRemoval = (
      part: part,
      block: block,
      set: set,
      waiting: waiting,
      start: start,
      endedAt: endedAt,
      waitingAfter: _waiting,
      startAfter: restStart,
    );
  }

  /// Undo of a delete: stops the rest the deletion started and brings back
  /// the round that waited before it, unless the rest row changed since.
  void _restoreRest(String part) {
    final was = _beforeRemoval;
    if (was == null || was.part != part) return;
    _beforeRemoval = null;
    if (finishPending ||
        restStart != was.startAfter ||
        !listEquals(_waiting, was.waitingAfter)) {
      return;
    }
    if (was.startAfter != was.start) _dropRest(was.startAfter, was.endedAt);
    _waiting = was.waiting;
    _settleWaiting();
  }

  /// Toggles [set] within [block] between done and not done.
  void toggleDone(BlockState block, SetState set) {
    if (finishPending) {
      throw const StoreException('finish_retry_required');
    }
    if (!set.done && set.catalog != null && !set.catalog!.validForLogging) {
      throw const StoreException('catalog_measurements_required');
    }
    set.done = !set.done;
    if (set.done) _carryFrom(block, set, newlyDone: true);
    notifyListeners();
  }

  /// Carries [logged]'s valid values to the pending sets of its kind
  /// (warm-up or working) and exact context in [block] (live workout
  /// usability D1), and keeps them for sets added later ([CatalogCarry]).
  ///
  /// A set takes them per metric, where its value is marked (seeded or
  /// carried) or absent, and only while it may follow a log: untouched, not
  /// logged and never stored (`_followsLog`). A value from the plan or
  /// history, and every value of a touched set, stays. Warm-ups and working
  /// sets never feed each other, nor do two contexts of one block.
  ///
  /// A new log always carries ([newlyDone]); a correction of a logged set
  /// (its Update) carries only when that set is the one the kind's last log
  /// came from, so correcting an older set changes only that set. Marking a
  /// set as not done changes no value anywhere.
  void _carryFrom(
    BlockState block,
    SetState logged, {
    required bool newlyDone,
  }) {
    final evidence = logged.catalog;
    if (evidence == null) return;
    final key = evidence.selection.compatibilityKey;
    final at = block.catalogCarried.indexWhere(
      (c) => c.matches(logged.isWarmup, key),
    );
    if (!newlyDone && (at < 0 || block.catalogCarried[at].setId != logged.id)) {
      return;
    }
    final values = {
      for (final MapEntry(key: metric, :value) in evidence.metrics.entries)
        if (catalogValueUsable(value, metric)) metric: value,
    };
    final carry = CatalogCarry(
      isWarmup: logged.isWarmup,
      compatibilityKey: key,
      setId: logged.id,
      metrics: values,
    );
    if (at < 0) {
      block.catalogCarried.add(carry);
    } else {
      block.catalogCarried[at] = carry;
    }
    for (final set in logged.isWarmup ? block.warmupSets : block.workingSets) {
      final current = set.catalog;
      if (identical(set, logged) ||
          current == null ||
          !set._followsLog ||
          !sameCatalogCompatibilityKey(
            current.selection.compatibilityKey,
            key,
          )) {
        continue;
      }
      final metrics = {...current.metrics};
      final origins = {...set._origins};
      var changed = false;
      for (final MapEntry(key: metric, :value) in values.entries) {
        if (!current.selection.profile.metrics.contains(metric) ||
            (metrics.containsKey(metric) && !origins.containsKey(metric))) {
          continue;
        }
        metrics[metric] = value;
        origins[metric] = CatalogValueOrigin.carried;
        changed = true;
      }
      if (changed) {
        set._open(current.withMetrics(metrics), origins);
        refillDrops(block, set, _loadUnit);
      }
    }
  }

  /// Appends a new working set to [block]: a catalog set in its selection's
  /// context ([appendCatalogSet]). A block without a selection fails as
  /// `catalog_bytes_required` ([catalogBytesRequired]) before anything
  /// changes: no profile the app opens holds one (catalog send follow-ups
  /// D3).
  void addSet(BlockState block) {
    final selection = block.catalogSelection;
    if (selection == null) throw const StoreException(catalogBytesRequired);
    appendCatalogSet(block, selection);
  }

  /// Removes [set] (warm-up or working) from [block] and returns its index in
  /// its own list (-1 if it was not there), for [restoreSet]. No other set
  /// changes its round.
  int removeSet(BlockState block, SetState set) {
    final before = livePart?.block;
    final list = set.isWarmup ? block.warmupSets : block.workingSets;
    final index = list.indexOf(set);
    _removePart(set.id, block, set, () => list.remove(set));
    if (_focusedSetId == set.id ||
        set.drops.any((drop) => drop.id == _focusedSetId)) {
      _focusedSetId = null;
    }
    _setsEdited.add(block);
    _structureEdited = true;
    _closeRirPrompt();
    _openLiveBlock(before);
    notifyListeners();
    return index;
  }

  /// Undo for [removeSet]: puts [set] back at [index] (clamped) in its own
  /// list, and the rest row back to what it said before. In a superset it
  /// comes back into its round, or into a new last round when that is taken.
  /// A no-op when the session has since finished/been discarded, or
  /// [block] has since left the workout.
  void restoreSet(BlockState block, SetState set, int index) {
    final d = draftOrNull;
    if (d == null || !d.blocks.contains(block)) {
      return;
    }
    final before = livePart?.block;
    final list = set.isWarmup ? block.warmupSets : block.workingSets;
    var at = index.clamp(0, list.length);
    if (!set.isWarmup) {
      final group = exerciseGroupOf(d.blocks, block);
      if (group.length == 1) {
        set.round = null;
      } else {
        at = placeRestoredSet(group, block, set);
      }
    }
    list.insert(at, set);
    _setsEdited.add(block);
    _closeRirPrompt();
    _restoreRest(set.id);
    _openLiveBlock(before);
    notifyListeners();
  }

  /// Appends a warm-up set to [block]: a catalog set in its selection's
  /// context ([appendCatalogSet]). A block without a selection fails as
  /// `catalog_bytes_required` ([catalogBytesRequired]) before anything
  /// changes, as in [addSet].
  void addWarmupSet(BlockState block) {
    final selection = block.catalogSelection;
    if (selection == null) throw const StoreException(catalogBytesRequired);
    appendCatalogSet(block, selection, isWarmup: true);
  }

  /// The exercises as the workout shows them ([exerciseGroups]).
  List<List<BlockState>> get groups =>
      exerciseGroups(_draft?.blocks ?? const []);

  /// Moves the block at [from] so it ends up at [to] (both indexes into the
  /// current list; [to] is the block's final position). Drag-and-drop uses
  /// this; an out-of-range or no-op move is ignored. An exercise of a superset
  /// moves inside it; to a place outside it takes the whole superset along,
  /// and nothing ever lands between the exercises of one.
  void moveBlockTo(int from, int to) {
    if (finishPending) {
      throw const StoreException('finish_retry_required');
    }
    final blocks = draft.blocks;
    if (from == to ||
        from < 0 ||
        to < 0 ||
        from >= blocks.length ||
        to >= blocks.length) {
      return;
    }
    final groups = this.groups;
    int groupAt(int index) =>
        groups.indexWhere((group) => group.contains(blocks[index]));
    final source = groupAt(from), target = groupAt(to);
    if (source != target) return moveGroupTo(source, target);
    _move(() => blocks.insert(to, blocks.removeAt(from)));
  }

  /// Moves the exercise or superset at [from] so it ends up at [to], both
  /// indexes into [groups]. An out-of-range or no-op move is ignored.
  void moveGroupTo(int from, int to) {
    if (finishPending) {
      throw const StoreException('finish_retry_required');
    }
    final groups = this.groups;
    if (from == to ||
        from < 0 ||
        to < 0 ||
        from >= groups.length ||
        to >= groups.length) {
      return;
    }
    groups.insert(to, groups.removeAt(from));
    _move(() => draft.blocks.setAll(0, [for (final group in groups) ...group]));
  }

  void _move(void Function() move) {
    final before = livePart?.block;
    move();
    _structureEdited = true;
    _closeRirPrompt();
    _openLiveBlock(before);
    notifyListeners();
  }

  /// Removes [block] from the session. A superset left with one exercise
  /// ends, and a round that waited settles.
  void removeBlock(BlockState block) {
    if (finishPending) {
      throw const StoreException('finish_retry_required');
    }
    final before = livePart?.block;
    draft.blocks.remove(block);
    tidySupersets(draft.blocks);
    _settleWaiting();
    _structureEdited = true;
    _closeRirPrompt();
    _openLiveBlock(before);
    notifyListeners();
  }

  // ── Supersets (supersets and drop sets S11) ───────────────────────────────

  /// The exercises done in turns with [block], in order, or [block] alone.
  List<BlockState> groupOf(BlockState block) =>
      exerciseGroupOf(draft.blocks, block);

  /// Adds [added] at the end of [anchor]'s superset, or makes one of the two
  /// ([addToSuperset]). It leaves its own superset first.
  void joinSuperset(BlockState anchor, BlockState added) {
    final blocks = draft.blocks;
    if (!blocks.contains(anchor) ||
        !blocks.contains(added) ||
        groupOf(anchor).contains(added)) {
      return;
    }
    _regroup(() => _join(anchor, added));
  }

  void _join(BlockState anchor, BlockState added) {
    final removed = _beforeRemoval;
    if (identical(removed?.block, added)) removed!.set?.round = null;
    addToSuperset(
      draft.blocks,
      anchor,
      added,
      newId: uuid.v4(),
      removed: removed != null && groupOf(anchor).contains(removed.block)
          ? removed.set
          : null,
    );
  }

  /// Takes [block] out of its superset, to just below it. A superset of two
  /// ends instead, both exercises staying where they are.
  void leaveSuperset(BlockState block) =>
      _regroup(() => takeOutOfSuperset(draft.blocks, block));

  /// Ends [block]'s superset: its exercises become ordinary ones where they
  /// are.
  void splitSuperset(BlockState block) =>
      _regroup(() => endSuperset(draft.blocks, block));

  /// Changes a superset: no value, log or running rest changes, and the live
  /// part stays live as if it had been tapped. Only a round that waits may
  /// end by it ([_settleWaiting]).
  void _regroup(void Function() change) {
    if (finishPending) throw const StoreException('finish_retry_required');
    final live = livePart;
    change();
    if (live != null) _focusedSetId = live.id;
    _structureEdited = true;
    _closeRirPrompt();
    _settleWaiting();
    notifyListeners();
  }

  /// Appends a block for [exercise] in [catalogSelection]'s context
  /// ([addCatalogBlock]). Without a selection it fails as
  /// `catalog_bytes_required` ([catalogBytesRequired]) before anything is
  /// read, built or stored: every exercise the app adds carries one.
  Future<void> addBlock(
    Exercise exercise, {
    required SessionRepository sessionRepo,
    bool allowRepeat = false,
    CatalogSelectionEvidence? catalogSelection,
    BlockState? supersetWith,
  }) async {
    if (catalogSelection == null) {
      throw const StoreException(catalogBytesRequired);
    }
    await addCatalogBlock(
      exercise,
      catalogSelection,
      sessionRepo: sessionRepo,
      allowRepeat: allowRepeat,
      supersetWith: supersetWith,
    );
  }

  /// Appends a block for [exercise] in [selection]'s exact context, without
  /// recomputing any existing block. Its sets prefill from the last session
  /// in that context, as a block built from a plan does, which also gives
  /// the "Last" row and the PR baseline; a resumed workout's own finished
  /// rows are left out. Does nothing if the workout already has a block in
  /// that context, unless [allowRepeat]. With [supersetWith], still in the
  /// workout by then, the new block joins that exercise's superset
  /// ([joinSuperset]).
  Future<void> addCatalogBlock(
    Exercise exercise,
    CatalogSelectionEvidence selection, {
    required SessionRepository sessionRepo,
    bool allowRepeat = false,
    BlockState? supersetWith,
  }) async {
    final current = draft;
    final reference = await sessionRepo.catalogLoadReference(
      selection,
      excludeSessionId: current.sessionId,
      includeLastSets: true,
    );
    final dependencies = await CatalogExecutionRepository.local(
      sessionRepo.db,
    ).dependenciesForSelection(selection);
    if (!identical(draftOrNull, current) || finishPending) return;
    if (!allowRepeat &&
        current.blocks.any(
          (b) => b.catalogSelection?.setupKey == selection.setupKey,
        )) {
      return;
    }
    final resolved = resolveSlot(
      Slot(exerciseId: exercise.id, position: current.blocks.length),
      exercise,
    );
    final block = buildCatalogBlock(
      resolved: resolved,
      selection: selection,
      repRange: authoredRepRangeFor(
        Slot(exerciseId: exercise.id, position: current.blocks.length),
        exercise,
      ),
      reference: reference,
      loadUnit: _loadUnit,
    );
    block.catalogDependencies.addAll(dependencies);
    if (supersetWith != null && current.blocks.contains(supersetWith)) {
      _regroup(() {
        current.blocks.add(block);
        _join(supersetWith, block);
      });
      return;
    }
    current.blocks.add(block);
    _structureEdited = true;
    _closeRirPrompt();
    notifyListeners();
  }

  // ── Finish ────────────────────────────────────────────────────────────────

  /// Snapshot of the last successful [finish]; null before one, and never set
  /// by [discard]. `shell/session_launcher.dart`'s `finishWorkout` is the
  /// production path: it hands this to `SessionManager.recordFinished` once
  /// the write transaction has COMMITTED — [finish] runs, and notifies,
  /// inside the transaction, before the commit.
  FinishedSession? get lastFinished => _lastFinished;
  FinishedSession? _lastFinished;

  /// Prepared finish intent and snapshot retained until the local workflow
  /// commits or reconciles. Preserve a resumed workout's identity and date;
  /// only publish [lastFinished] after commitFinish succeeds.
  PreparedDomainAction? _pendingFinish;
  FinishedSession? _pendingRecovery;
  Future<String>? _finishInFlight;
  PreparedDomainAction? get pendingFinish => _pendingFinish;
  bool get finishPending => _pendingFinish != null;

  /// The prepared Finish saves the draft once before its commit: a change
  /// (a value tick in particular) was still owed when it prepared. Its draft
  /// revision counts that save.
  bool _finishSaveOwed = false;

  PreparedDomainAction prepareFinish(
    WorkoutRepository repository, {
    DateTime? at,
  }) {
    if (_notificationActionPending || notificationActionUncertain) {
      throw const StoreException('notification_action_pending');
    }
    if (_pendingFinish != null) {
      return _pendingFinish!;
    }
    final now = at ?? DateTime.now();
    final d = snapshot();
    final sessionId = d.sessionId ?? uuid.v4();
    final dateIso = d.sessionDate ?? (d.sessionId == null ? isoDate(now) : '');
    final splitLabel = d.focus.isEmpty
        ? d.name
        : '${d.name} · ${d.focus}'; // omit empty focus

    // Every block, logged or not, goes into the finish's recovery snapshot,
    // and a stored snapshot with a block without a catalog selection makes
    // the next open refuse the profile: such a block fails the finish as
    // `catalog_bytes_required` before anything is prepared or stored.
    if (d.blocks.any((block) => block.catalogSelection == null)) {
      throw const StoreException(catalogBytesRequired);
    }

    // A set added in History comes back as a section of its own with its
    // exercise's block ID. Two sections with one ID would read as one exercise
    // that lies apart and end a superset (S14), so in a workout with a
    // superset the later one gets an ID of its own.
    final supersets = exerciseGroups(d.blocks);
    if (supersets.length < d.blocks.length) {
      final seen = <String>{};
      for (final (i, block) in d.blocks.indexed) {
        if (!seen.add(block.blockId)) d.blocks[i] = block._withNewId();
      }
    }

    // Collect the done sets per block, exercise by exercise also in a
    // superset. set_number runs across the whole workout (not per exercise) —
    // it is the only persisted record of exercise order: History and the
    // summary order exercises by their first set_number (see
    // SessionRepository.setsForSession).
    final sets = <SetWrite>[];
    var setNum = 1;
    for (final block in d.blocks) {
      for (final s in block.allSets.where((s) => s.done)) {
        final evidence = s.loggedCatalog;
        if (evidence == null || !s.storable) {
          throw const StoreException('catalog_measurements_required');
        }
        sets.add(
          SetWrite(
            id: s.id,
            exerciseId: evidence.selection.exerciseId,
            setNumber: setNum++,
            weightKg: null,
            reps: 0,
            rir: s.isWarmup ? null : s.rir,
            isWarmup: s.isWarmup,
            catalog: evidence,
            rawUntouched: s.rawUntouched,
            blockId: block.blockId,
            originSlotId: block.originSlotId,
            originSlotRevision: block.originSlotRevision,
            supersetId: block.supersetId,
          ),
        );
      }
    }

    final elapsedAtFinish = now.difference(d.startedAt);
    final write = SessionWrite(
      id: sessionId,
      dateIso: dateIso,
      dayTemplateId: d.templateId,
      splitLabel: splitLabel,
      durationMin: (elapsedAtFinish.inSeconds / 60).round(),
      sets: sets,
    );

    final store = _draftStore;
    if (store == null || store.database == null) {
      throw const StoreException('local_store_required');
    }
    // The snapshot names its selections by digest; the finish carries each
    // once (storage footprint D3, D4). What the finish stores is decoded
    // back, so the adopted snapshot is exactly the one a later launch reads.
    final recovery = FinishedSession(
      sessionId: sessionId,
      sessionDate: dateIso,
      finishedAt: now,
      elapsedSeconds: elapsedAtFinish.inSeconds,
      draft: d,
    ).toJson()..['draft'] = d.toRecoveryJson();
    final recoverySelections = d.recoverySelections;
    _pendingRecovery = FinishedSession.fromJson(
      jsonDecode(
            utf8.decode(
              localBytes(
                finishedRecoveryPayload(recovery, {
                  for (final MapEntry(:key, :value)
                      in recoverySelections.entries)
                    key: value.toJson(),
                }),
              ),
            ),
          )
          as Map<String, dynamic>,
    );
    // An owed change is saved once before the commit (see _commitFinish),
    // after any uncertain earlier save settles: the commit expects both.
    final saveOwed = _savePending;
    _pendingFinish = repository.prepareFinish(
      write: write,
      baseRevision: d.localRevision ?? 0,
      setBases: d.setBases,
      recovery: recovery,
      recoverySelections: recoverySelections.values,
      draftRevision:
          (store.pending == null
              ? store.persistedRevision
              : store.pending!.expectedRevision + 1) +
          (saveOwed ? 1 : 0),
      draftId: d.draftId,
      finishTimeEvidence: d.sessionId == null
          ? {
              'format': 'alkion-native-finish-time/1',
              'finished_at': _explicitOffsetInstant(now),
              'offset_minutes': now.timeZoneOffset.inMinutes,
              'timezone': now.timeZoneName,
              'elapsed_seconds': elapsedAtFinish.inSeconds,
            }
          : null,
      dependencies: {
        for (final block in d.blocks)
          for (final dependency in block.catalogDependencies)
            dependency.operationId: dependency,
      }.values.toList(),
    );
    _finishSaveOwed = saveOwed;
    _saveTimer?.cancel();
    _saveEpoch++;
    _callbacksFrozen.value = true;
    _notify();
    return _pendingFinish!;
  }

  Future<String> commitFinish(WorkoutRepository repository) {
    final finishing = _finishInFlight;
    if (finishing != null) return finishing;
    final previousPersistence = _persistenceTail;
    final completion = Completer<String>();
    // Install before prepareFinish synchronously notifies persistence listeners.
    _finishInFlight = completion.future;
    _commitFinish(repository, previousPersistence).then(
      (id) {
        _finishInFlight = null;
        completion.complete(id);
      },
      onError: (Object error, StackTrace stack) {
        _finishInFlight = null;
        completion.completeError(error, stack);
      },
    );
    return completion.future;
  }

  Future<String> _commitFinish(
    WorkoutRepository repository,
    Future<void> previousPersistence,
  ) async {
    final intent = prepareFinish(repository);
    final finished = _pendingRecovery!;
    await previousPersistence;
    final store = _draftStore;
    if (store?.pending != null) {
      await _saveCurrent(store!);
    }
    // The change owed when Finish prepared, so the stored draft equals the
    // workout while the Finish is pending or has failed. Cleared first: a
    // failed save stays as the store's pending save, which a retry settles
    // above.
    if (_finishSaveOwed) {
      _finishSaveOwed = false;
      await _saveCurrent(store!);
      _savePending = false;
    }
    await repository.commitPrepared(intent);
    // Only successfully awaited COMMIT or exact-byte replay adopts success.
    _lastFinished = finished;
    persistenceError = null;
    _draftStore?.completed();
    _pendingFinish = null;
    _pendingRecovery = null;
    _callbacksFrozen.value = false;
    _saveTimer?.cancel();
    _saveEpoch++;
    _savePending = false;
    _savedChanges = _changes;
    _draft = null;
    restStart = null;
    restTotal = 0;
    restEndedAt = null;
    _resetLive();
    _notify();
    return intent.action.target.id;
  }

  void _resetLive() {
    _waiting = const [];
    _logOrder.clear();
    _roundRest = null;
    _beforeLog = null;
    _beforeRemoval = null;
    _focusedSetId = null;
    _rirPromptSetId = null;
    _liveSetOpen = true;
  }

  Future<String> finish(
    SqlExecutor executor, {
    DraftStore? draftStore,
    DateTime? now,
  }) => Future.error(const StoreException('prepared_workout_required'));

  Future<void> discard() async {
    if (_notificationActionPending) {
      throw const StoreException('notification_action_pending');
    }
    if (_pendingFinish != null) {
      throw const StoreException('finish_retry_required');
    }
    _saveTimer?.cancel();
    _saveEpoch++;
    await _persistenceTail;
    final store = _draftStore;
    if (store != null) {
      try {
        await _reconcileNotificationAction(store);
        if (store.pending != null) {
          await _saveCurrent(store);
        }
        await store.clear();
      } catch (_) {
        // The workout stays: work still owed gets the timed save again.
        if (_savePending && !callbacksFrozen) _armTimedSave();
        rethrow;
      }
    }
    _draft = null;
    restStart = null;
    restTotal = 0;
    restEndedAt = null;
    _resetLive();
    _savePending = false;
    _savedChanges = _changes;
    _notify();
  }
}

// Dart local ISO strings omit the offset. Preserve the observed wall clock and
// numeric offset together before the immutable local finish is prepared.
String _explicitOffsetInstant(DateTime at) {
  if (at.isUtc) return at.toIso8601String();
  final minutes = at.timeZoneOffset.inMinutes;
  final sign = minutes < 0 ? '-' : '+';
  final magnitude = minutes.abs();
  return '${at.toIso8601String()}$sign${(magnitude ~/ 60).toString().padLeft(2, '0')}:${(magnitude % 60).toString().padLeft(2, '0')}';
}
