import 'dart:convert';

import '../catalog/catalog_bundle.dart' show catalogCanonicalJson;
import '../domain/catalog_execution.dart';
import '../domain/evidence.dart';
import 'config.dart' show isCanonicalAnimusUuid;
import 'workout_translation.dart';

/// The catalog workout send contract, and the server capability it needs
/// beside the v2 per-kind versions ([animusDefinitionV2], [animusWorkoutV2]).
const animusCatalogWorkoutTranslation = 'alkion-catalog-workout-send/1';
const animusCatalogWorkoutCapability = 'workout_catalog_sets_v1';

/// The server's bounds of one fresh workout.
const animusWorkoutBlockLimit = 100;
const animusWorkoutSetLimit = 1000;

// The server's bounds of a free label (UTF-8 bytes) and of a custom
// exercise's personal groups.
const _labelBytes = 1024;
const _groupLimit = 100;

/// Why a catalog workout stays local. Each is decided before anything is
/// sent; the sender maps it to the issue it shows.
enum CatalogSendRefusal {
  /// Not a fresh catalog finish: a native, edited or resumed workout.
  unsupportedWorkout,

  /// The finish holds no usable time evidence.
  missingTimeEvidence,

  /// A set lacks a required metric: absent, missing or empty.
  missingMetric,

  /// A metric's state is other than valid, missing or empty.
  metricState,

  /// Unreadable set evidence, or a set, id or label outside the server's
  /// rules.
  invalidValues,

  /// An exercise that is neither a catalog selection nor a custom execution
  /// definition, or whose selections cannot share one definition.
  unsupportedExercise,

  /// Over the server's set or block bounds, or its wire or canonical budget.
  tooLarge,
}

final class CatalogWorkoutRefused implements Exception {
  const CatalogWorkoutRefused(this.reason);
  final CatalogSendRefusal reason;
  @override
  String toString() => 'Catalog workout stays local: ${reason.name}';
}

Never _refuse(CatalogSendRefusal reason) => throw CatalogWorkoutRefused(reason);

/// The v2 definition of one block exercise. Its target is the local exercise
/// id. A catalog definition holds stable identity only (exercise, namespace,
/// variant, measurement profile); a custom one its label, personal groups
/// and profile. Revision pins travel only in the workout's selections.
final class CatalogDefinitionV2 {
  CatalogDefinitionV2._(this.exerciseId, this.body, {required this.custom});
  final String exerciseId;
  final bool custom;

  /// The `definition` object as sent.
  final Map<String, Object?> body;

  /// The command that creates this definition, or edits it at
  /// [baseRevision].
  Map<String, Object?> command({
    required String operationId,
    int baseRevision = 0,
    List<String> dependencies = const [],
  }) => _v2Command(
    operationId: operationId,
    target: _exerciseRef(exerciseId),
    baseRevision: baseRevision,
    version: animusDefinitionV2,
    dependencies: dependencies,
    definition: {
      'action': baseRevision == 0 ? 'create' : 'edit',
      'definition': body,
    },
  );
}

/// One finished catalog workout as v2 commands: its definitions, then its
/// finish, normalized as the server's finish rules leave it.
final class CatalogWorkoutTranslation {
  CatalogWorkoutTranslation._({
    required this.operationId,
    required this.workoutId,
    required this.finishedAt,
    required this.elapsedSeconds,
    required this.metadata,
    required this.definitions,
    required this.selections,
    required this.blocks,
  });

  /// The finish's own operation id, and the workout's id: its session id.
  final String operationId, workoutId;

  /// The stored finish instant.
  final String finishedAt;

  /// The stored elapsed seconds of the workout's timer.
  final int elapsedSeconds;

  /// The workout text the finish holds (`split_label`, `notes`), as sent.
  final Map<String, Object?> metadata;

  /// One definition per block exercise, in block order.
  final List<CatalogDefinitionV2> definitions;

  /// Each distinct selection once, exactly as stored, with its id in this
  /// workout (`s1`, `s2`, … in order of first use); and the blocks, whose
  /// thin sets reference them.
  final List<Map<String, Object?>> selections, blocks;

  /// The normalized form the server records for this finish: its
  /// `selections` and `blocks`, with text as the server reads it. A
  /// read-back matches when its members of the same names have the same
  /// [catalogCanonicalJson].
  Map<String, Object?> get normalized =>
      _wellFormed({'selections': selections, 'blocks': blocks})
          as Map<String, Object?>;

  /// The finish command. It pins each definition at its acknowledged
  /// revision in [definitionRevisions] (by exercise id, one for each of
  /// [definitions]) and depends on [dependencies], the operations of this
  /// send that wrote them.
  Map<String, Object?> finishCommand({
    required Map<String, int> definitionRevisions,
    List<String> dependencies = const [],
  }) {
    if (definitionRevisions.length != definitions.length ||
        definitions.any((d) => (definitionRevisions[d.exerciseId] ?? 0) < 1)) {
      throw ArgumentError.value(
        definitionRevisions,
        'definitionRevisions',
        'One acknowledged revision per definition',
      );
    }
    return _v2Command(
      operationId: operationId,
      target: {'id': workoutId, 'kind': 'workout'},
      baseRevision: 0,
      version: animusWorkoutV2,
      dependencies: dependencies,
      workout: {
        'action': 'finish',
        'definition_bases': [
          for (final d in definitions)
            {
              'revision': definitionRevisions[d.exerciseId],
              'target': _exerciseRef(d.exerciseId),
            },
        ],
        // The app stores a finish and an elapsed timer, not a start: the
        // start is null (the member is required) and the elapsed seconds
        // are the stored ones, so no instant is invented.
        'draft': {
          'blocks': blocks,
          'elapsed_seconds': elapsedSeconds,
          'selections': selections,
          'started_at': null,
        },
        'finished_at': finishedAt,
        'workout': metadata,
      },
    );
  }
}

/// The bytes of a v2 [command], or a [CatalogSendRefusal.tooLarge] refusal
/// when its wire or canonical form is over the server's budget.
AnimusCommandBytes catalogCommandBytes(Map<String, Object?> command) {
  final bytes = AnimusCommandBytes(
    _wellFormed(command) as Map<String, Object?>,
  );
  if (!bytes.withinBudget) _refuse(CatalogSendRefusal.tooLarge);
  return bytes;
}

// The server reads a lone UTF-16 surrogate in stored text as U+FFFD; a v2
// command and the normalized form say the same, so their bytes are the
// server's.
Object? _wellFormed(Object? value) => switch (value) {
  final String text => _wellFormedText(text),
  final Map map => {
    for (final MapEntry(:key, :value) in map.entries)
      _wellFormedText(key as String): _wellFormed(value),
  },
  final List list => [for (final item in list) _wellFormed(item)],
  _ => value,
};

String _wellFormedText(String text) {
  bool lone(int rune) => rune >= 0xd800 && rune <= 0xdfff;
  return text.runes.any(lone)
      ? String.fromCharCodes(text.runes.map((r) => lone(r) ? 0xfffd : r))
      : text;
}

/// Translates one finished catalog workout, as the app stores it, to the v2
/// commands the server accepts, or refuses it ([CatalogWorkoutRefused]).
///
/// [finish] is the stored local action of a fresh `catalogWorkoutFinish`
/// (`WorkoutRepository.prepareFinish`). [executionDefinitions] holds, by
/// exercise id, the stored `alkion-execution-definition` of each custom
/// exercise the workout uses, as its bytes or its decoded object; a catalog
/// exercise needs none. Set evidence of `alkion-catalog-set` version 1
/// embeds its selection; version 2 names it by digest, and the finish carries
/// it under `selections`. Both are read through a [CatalogSetResolver].
///
/// Pure: no store, clock or random id. Each remote id is the local one: the
/// session id, the stored block and set ids, and each exercise id as the
/// target of its definition. The commands the sender can build from the
/// result are checked against the budgets here, before anything is sent.
CatalogWorkoutTranslation translateCatalogWorkout(
  Map<String, dynamic> finish, {
  Map<String, Object?> executionDefinitions = const {},
}) {
  const unsupported = CatalogSendRefusal.unsupportedWorkout;
  final target = _object(finish['target'], unsupported);
  final input = _object(finish['input'], unsupported);
  if (finish['action'] != 'catalogWorkoutFinish' ||
      finish['base_local_revision'] != 0 ||
      target['kind'] != 'workout' ||
      input['catalog_contract'] != 1) {
    _refuse(unsupported);
  }
  final operationId = _uuid(finish['operation_id']),
      workoutId = _uuid(target['id']);
  final session = _object(input['session'], CatalogSendRefusal.invalidValues);
  final time = _finishTime(input['finish_time_evidence'], session['date']);
  final metadata = _metadata(session);
  final stored = input['sets'];
  if (stored is! List || stored.isEmpty) {
    _refuse(CatalogSendRefusal.invalidValues);
  }
  if (stored.length > animusWorkoutSetLimit) {
    _refuse(CatalogSendRefusal.tooLarge);
  }
  final resolver = CatalogSetResolver.preResolved(
    _carriedSelections(input['selections']),
  );
  // Blocks in the order of their first stored set, and each block's sets in
  // stored order, which is the order the app numbered them in.
  final grouped = <String, _Block>{};
  final setIds = <String>{};
  for (final raw in stored) {
    final set = _object(raw, CatalogSendRefusal.invalidValues);
    final document = set['catalog_set_bytes'];
    if (document == null) _refuse(CatalogSendRefusal.unsupportedExercise);
    final id = _uuid(set['id']),
        exerciseId = _uuid(set['exercise_id']),
        blockId = _uuid(set['block_id']);
    if (!setIds.add(id)) _refuse(CatalogSendRefusal.invalidValues);
    final evidence = _evidence(resolver, document);
    _checkSelection(evidence.selection, exerciseId);
    _checkMetrics(evidence);
    final warmup = switch (set['is_warmup']) {
      0 => false,
      1 => true,
      _ => _refuse(CatalogSendRefusal.invalidValues),
    };
    final rir = switch (set['rir']) {
      null => null,
      final int value when value >= 0 && value <= 5 => value,
      _ => _refuse(CatalogSendRefusal.invalidValues),
    };
    final block = grouped.putIfAbsent(blockId, () => _Block(exerciseId));
    if (block.exerciseId != exerciseId) {
      _refuse(CatalogSendRefusal.invalidValues);
    }
    block.sets.add((id: id, warmup: warmup, rir: rir, evidence: evidence));
  }
  if (grouped.length > animusWorkoutBlockLimit) {
    _refuse(CatalogSendRefusal.tooLarge);
  }
  if (!grouped.values.any((b) => b.sets.any((s) => !s.warmup))) {
    _refuse(CatalogSendRefusal.invalidValues);
  }
  // The server's finish rules, applied first. A stored finish holds done
  // sets only; warm-ups lead their block, in stored order, then its working
  // sets; set numbers run 1…N across the workout; a warm-up has no RIR.
  final selectionIds = <String, String>{};
  final selections = <Map<String, Object?>>[];
  final definitions = <String, CatalogDefinitionV2>{};
  final blocks = <Map<String, Object?>>[];
  var number = 0;
  for (final MapEntry(key: blockId, value: block) in grouped.entries) {
    final sets = <Map<String, Object?>>[];
    for (final set in [
      ...block.sets.where((s) => s.warmup),
      ...block.sets.where((s) => !s.warmup),
    ]) {
      final selection = set.evidence.selection;
      var selectionId = selectionIds[selection.digest];
      if (selectionId == null) {
        selectionId = selectionIds[selection.digest] =
            's${selectionIds.length + 1}';
        selections.add({'id': selectionId, 'selection': selection.toJson()});
        _addDefinition(
          definitions,
          selection,
          executionDefinitions[selection.exerciseId],
        );
      }
      final metrics = set.evidence.metrics;
      sets.add({
        'id': set.id,
        'is_warmup': set.warmup,
        'measurements': {
          for (final key in metrics.keys.toList()..sort())
            key: metrics[key]!.toJson(),
        },
        'rir': set.warmup ? null : set.rir,
        'selection_id': selectionId,
        'set_number': ++number,
      });
    }
    blocks.add({
      'exercise': _exerciseRef(block.exerciseId),
      'id': blockId,
      'sets': sets,
    });
  }
  final translation = CatalogWorkoutTranslation._(
    operationId: operationId,
    workoutId: workoutId,
    finishedAt: time.finishedAt,
    elapsedSeconds: time.elapsedSeconds,
    metadata: metadata,
    definitions: List.unmodifiable(definitions.values),
    selections: List.unmodifiable(selections),
    blocks: List.unmodifiable(blocks),
  );
  // The widest commands the sender can build from it: each definition a
  // dependency, and each revision as wide as any the server holds.
  for (final definition in translation.definitions) {
    catalogCommandBytes(
      definition.command(operationId: _widestId, baseRevision: _widestRevision),
    );
  }
  catalogCommandBytes(
    translation.finishCommand(
      definitionRevisions: {
        for (final d in translation.definitions) d.exerciseId: _widestRevision,
      },
      dependencies: [for (final _ in translation.definitions) _widestId],
    ),
  );
  return translation;
}

// An operation id and a revision as wide as any: a revision has at most 19
// digits.
const _widestId = 'ffffffff-ffff-4fff-bfff-ffffffffffff';
const _widestRevision = 1000000000000000000;

final class _Block {
  _Block(this.exerciseId);
  final String exerciseId;
  final sets =
      <({String id, bool warmup, int? rir, CatalogSetEvidence evidence})>[];
}

// The envelope and payload in the order the captured requests use (keys
// sorted). An empty dependency list is left out: the server reads its
// absence as none.
Map<String, Object?> _v2Command({
  required String operationId,
  required Map<String, Object?> target,
  required int baseRevision,
  required String version,
  required List<String> dependencies,
  Map<String, Object?>? definition,
  Map<String, Object?>? workout,
}) => {
  'base_revision': baseRevision,
  if (definition != null) 'definition': definition,
  if (dependencies.isNotEmpty) 'dependencies': [...dependencies],
  'operation_id': operationId,
  'semantic_version': version,
  'target': target,
  if (workout != null) 'workout': workout,
};

Map<String, Object?> _exerciseRef(String id) => {'id': id, 'kind': 'exercise'};

Map<String, dynamic> _object(Object? value, CatalogSendRefusal reason) =>
    value is Map ? Map<String, dynamic>.from(value) : _refuse(reason);

String _uuid(Object? value) => value is String && isCanonicalAnimusUuid(value)
    ? value
    : _refuse(CatalogSendRefusal.invalidValues);

bool _label(String text, {bool empty = false}) =>
    (empty || text.trim().isNotEmpty) &&
    utf8.encode(text).length <= _labelBytes;

final _offsetInstant = RegExp(
  r'^(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})(\.\d+)?(Z|([+-])(\d{2}):(\d{2}))$',
);

// The server refuses elapsed seconds it cannot round to minutes.
const _elapsedLimit = 0x7fffffffffffffff - 30;

/// The stored finish instant and elapsed seconds, from the finish's time
/// evidence (`alkion-native-finish-time/1`).
({String finishedAt, int elapsedSeconds}) _finishTime(
  Object? value,
  Object? day,
) {
  Never missing() => _refuse(CatalogSendRefusal.missingTimeEvidence);
  if (value is! Map) missing();
  final finished = value['finished_at'],
      offsetMinutes = value['offset_minutes'],
      timezone = value['timezone'],
      elapsed = value['elapsed_seconds'];
  if (value['format'] != 'alkion-native-finish-time/1' ||
      finished is! String ||
      offsetMinutes is! int ||
      timezone is! String ||
      timezone.isEmpty ||
      elapsed is! int ||
      elapsed < 0 ||
      elapsed > _elapsedLimit) {
    missing();
  }
  final match = _offsetInstant.firstMatch(finished);
  if (match == null) missing();
  try {
    OperationInstant(finished);
  } on FormatException {
    missing();
  }
  final offset = match[3] == 'Z'
      ? 0
      : (int.parse(match[5]!) * 60 + int.parse(match[6]!)) *
            (match[4] == '-' ? -1 : 1);
  if (offset != offsetMinutes || day != finished.substring(0, 10)) missing();
  return (finishedAt: finished, elapsedSeconds: elapsed);
}

// A fresh finish has no earlier record: text it does not hold is left out,
// which the server records as null; held text is sent as stored.
Map<String, Object?> _metadata(Map<String, dynamic> session) => {
  for (final field in const ['notes', 'split_label'])
    if (session[field] != null)
      field: switch (session[field]) {
        final String text => {
          'raw': text,
          'state': text.isEmpty ? 'empty' : 'valid',
          'value': text,
        },
        _ => _refuse(CatalogSendRefusal.invalidValues),
      },
};

// The selections a finish carries by digest. One that does not decode is
// left out: a set naming it is then unresolved.
Map<String, CatalogSelectionEvidence> _carriedSelections(Object? carried) {
  if (carried is! Map) return const {};
  final out = <String, CatalogSelectionEvidence>{};
  for (final MapEntry(:key, :value) in carried.entries) {
    try {
      out[key as String] = CatalogSelectionEvidence.fromJson(
        catalogEvidenceObject(value),
      );
    } on Object {
      continue;
    }
  }
  return out;
}

// Stored evidence is its object, or the bytes older writers nested.
CatalogSetEvidence _evidence(CatalogSetResolver resolver, Object document) {
  try {
    return document is Map
        ? resolver.fromJson(catalogEvidenceObject(document))
        : resolver.decode(document);
  } on Object {
    _refuse(CatalogSendRefusal.invalidValues);
  }
}

// The server requires each selection's exercise to be its block's, and
// checks these ids and labels.
void _checkSelection(CatalogSelectionEvidence selection, String exerciseId) {
  final binding = selection.bindingId;
  if (selection.exerciseId != exerciseId ||
      !isCanonicalAnimusUuid(selection.contextId) ||
      (binding != null && !isCanonicalAnimusUuid(binding)) ||
      !_label(selection.displayLabel) ||
      !_label(selection.contextLabel, empty: true)) {
    _refuse(CatalogSendRefusal.invalidValues);
  }
}

const _sendableStates = {
  ValueState.valid,
  ValueState.missing,
  ValueState.empty,
};

void _checkMetrics(CatalogSetEvidence evidence) {
  if (evidence.metrics.values.any((m) => !_sendableStates.contains(m.state))) {
    _refuse(CatalogSendRefusal.metricState);
  }
  if (evidence.selection.profile.requiredMetrics.any(
    (key) => evidence.metrics[key]?.state != ValueState.valid,
  )) {
    _refuse(CatalogSendRefusal.missingMetric);
  }
}

// One definition per exercise: every selection of it must yield the same.
void _addDefinition(
  Map<String, CatalogDefinitionV2> definitions,
  CatalogSelectionEvidence selection,
  Object? stored,
) {
  final definition = selection.variantId == null
      ? _customDefinition(selection, stored)
      : CatalogDefinitionV2._(selection.exerciseId, {
          'catalogNamespace': selection.catalogNamespace,
          'exerciseId': selection.exerciseId,
          'profile': selection.profile.toJson(),
          'variantId': selection.variantId,
        }, custom: false);
  final known = definitions.putIfAbsent(selection.exerciseId, () => definition);
  if (known.custom != definition.custom ||
      catalogCanonicalJson(known.body) !=
          catalogCanonicalJson(definition.body)) {
    _refuse(CatalogSendRefusal.unsupportedExercise);
  }
}

// A custom exercise is its stored execution definition, whose profile is
// the one its selections use.
CatalogDefinitionV2 _customDefinition(
  CatalogSelectionEvidence selection,
  Object? stored,
) {
  if (stored == null) _refuse(CatalogSendRefusal.unsupportedExercise);
  final CatalogExecutionDefinition definition;
  try {
    definition = CatalogExecutionDefinition.fromJson(
      stored is Map
          ? catalogEvidenceObject(stored)
          : decodeCatalogBytes(stored),
    );
  } on Object {
    _refuse(CatalogSendRefusal.unsupportedExercise);
  }
  if (catalogCanonicalJson(definition.profile.toJson()) !=
      catalogCanonicalJson(selection.profile.toJson())) {
    _refuse(CatalogSendRefusal.unsupportedExercise);
  }
  final groups = definition.personalGroups.toList()..sort();
  if (!_label(definition.displayLabel) ||
      groups.length > _groupLimit ||
      !groups.every(_label)) {
    _refuse(CatalogSendRefusal.invalidValues);
  }
  return CatalogDefinitionV2._(selection.exerciseId, {
    'displayLabel': definition.displayLabel,
    'personalGroups': groups,
    'profile': definition.profile.toJson(),
  }, custom: true);
}
