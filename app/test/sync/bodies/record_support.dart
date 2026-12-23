import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/day_template_repository.dart';
import 'package:alkion/data/exercise_repository.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/domain/evidence.dart';
import 'package:alkion/domain/local_action.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/sync/bodies/record_formats.dart';
import 'package:alkion/sync/engine/body_format.dart';
import 'package:alkion/sync/engine/canonical_json.dart';
import 'package:alkion/sync/engine/sync_storage.dart';
import 'package:crypto/crypto.dart';

import '../engine/engine_support.dart';

// Sync engine plan C4: shared pieces of the record format tests. Synthetic
// data only.

/// The record formats over a phone's store.
List<SyncBodyFormat<LocalTransaction>> records(LocalStore store) =>
    recordFormats(store);

String _protocolPath(String path) {
  for (final base in [
    '../docs/alkion/sync-protocol',
    'docs/alkion/sync-protocol',
  ]) {
    final file = File('$base/$path');
    if (file.existsSync()) return file.path;
  }
  throw StateError('No protocol file $path');
}

Map<String, Object?> _json(String path) =>
    jsonDecode(File(_protocolPath(path)).readAsStringSync())
        as Map<String, Object?>;

/// A protocol example (`examples/<name>.json`).
Map<String, Object?> example(String name) => _json('examples/$name.json');

/// The problems of [value] against the protocol schema `body-<collection>`,
/// read from the schema files with the keywords they use: empty when it
/// conforms.
List<String> schemaProblems(String collection, Object? value) {
  final schema = _json('schemas/body-$collection.schema.json');
  final common = _json('schemas/common.schema.json');
  final problems = <String>[];
  _validate(value, schema, r'$', problems, schema, common);
  return problems;
}

Object? _resolve(
  String ref,
  Map<String, Object?> own,
  Map<String, Object?> common,
) {
  final (doc, pointer) = ref.startsWith('common.schema.json#')
      ? (common, ref.substring('common.schema.json#'.length))
      : ref.startsWith('#')
      ? (own, ref.substring(1))
      : throw StateError('ref $ref');
  Object? node = doc;
  for (final part in pointer.split('/').where((p) => p.isNotEmpty)) {
    node = (node! as Map)[part];
  }
  return node;
}

bool _type(Object? value, String type) => switch (type) {
  'null' => value == null,
  'string' => value is String,
  'integer' => value is int,
  'number' => value is num,
  'boolean' => value is bool,
  'object' => value is Map,
  'array' => value is List,
  _ => throw StateError('type $type'),
};

void _validate(
  Object? value,
  Map<String, Object?> schema,
  String at,
  List<String> problems,
  Map<String, Object?> own,
  Map<String, Object?> common,
) {
  void sub(Object? v, Object? s, String where) {
    if (s is bool) {
      if (!s) problems.add('$where: not allowed');
      return;
    }
    _validate(v, s! as Map<String, Object?>, where, problems, own, common);
  }

  final ref = schema[r'$ref'];
  if (ref is String) {
    final target = _resolve(ref, own, common)! as Map<String, Object?>;
    _validate(
      value,
      target,
      at,
      problems,
      ref.startsWith('common') ? common : own,
      common,
    );
  }
  final type = schema['type'];
  if (type != null) {
    final types = type is List ? type.cast<String>() : [type as String];
    if (!types.any((t) => _type(value, t))) {
      problems.add('$at: not $types');
      return;
    }
  }
  if (schema.containsKey('const') &&
      canonicalJson(schema['const'], strict: false) !=
          canonicalJson(value, strict: false)) {
    problems.add('$at: not ${schema['const']}');
  }
  final values = schema['enum'];
  if (values is List && !values.contains(value)) {
    problems.add('$at: not one of $values');
  }
  if (value is String) {
    final length = value.runes.length;
    if (schema['minLength'] is int && length < (schema['minLength']! as int)) {
      problems.add('$at: too short');
    }
    if (schema['maxLength'] is int && length > (schema['maxLength']! as int)) {
      problems.add('$at: too long');
    }
    if (schema['pattern'] is String &&
        !RegExp(schema['pattern']! as String).hasMatch(value)) {
      problems.add('$at: does not match ${schema['pattern']}');
    }
  }
  if (value is num) {
    if (schema['minimum'] is num && value < (schema['minimum']! as num)) {
      problems.add('$at: below minimum');
    }
    if (schema['maximum'] is num && value > (schema['maximum']! as num)) {
      problems.add('$at: above maximum');
    }
  }
  if (value is Map) {
    for (final key in (schema['required'] as List?) ?? const []) {
      if (!value.containsKey(key)) problems.add('$at: no $key');
    }
    final properties = (schema['properties'] as Map?) ?? const {};
    for (final MapEntry(:key, value: member) in value.entries) {
      if (properties.containsKey(key)) {
        sub(member, properties[key], '$at.$key');
      } else if (schema.containsKey('additionalProperties')) {
        sub(member, schema['additionalProperties'], '$at.$key');
      }
      if (schema['propertyNames'] != null) {
        sub(key, schema['propertyNames'], '$at.$key (name)');
      }
    }
  }
  if (value is List &&
      schema['maxItems'] is int &&
      value.length > (schema['maxItems']! as int)) {
    problems.add('$at: too many items');
  }
  if (value is List && schema['items'] != null) {
    for (var i = 0; i < value.length; i++) {
      sub(value[i], schema['items'], '$at[$i]');
    }
  }
  final anyOf = schema['anyOf'];
  if (anyOf is List) {
    final fits = anyOf.any((s) {
      final found = <String>[];
      _validate(value, s as Map<String, Object?>, at, found, own, common);
      return found.isEmpty;
    });
    if (!fits) problems.add('$at: fits no anyOf branch');
  }
  for (final s in (schema['allOf'] as List?) ?? const []) {
    sub(value, s, at);
  }
  final condition = schema['if'];
  if (condition is Map<String, Object?>) {
    final found = <String>[];
    _validate(value, condition, at, found, own, common);
    final branch = found.isEmpty ? schema['then'] : schema['else'];
    if (branch != null) sub(value, branch, at);
  }
}

/// The body a format reads of [id] on [phone], checked against the
/// protocol's schema and the format's own strict check.
Future<Map<String, Object?>> readBody(
  Phone phone,
  SyncLocalKind kind,
  String id, {
  bool deleted = false,
}) async {
  final built = (await phone.built(kind, id))!;
  final collection = phone.formats
      .firstWhere((f) => f.localKind == kind)
      .collection;
  final problems = schemaProblems(collection.name, built.body);
  if (problems.isNotEmpty) throw StateError('$problems');
  final refused = phone.formats
      .firstWhere((f) => f.localKind == kind)
      .check(built.body);
  if (refused != null) throw StateError('check refused ${refused.reason}');
  if (built.deleted != deleted) throw StateError('deleted ${built.deleted}');
  return built.body;
}

/// Every record of the three collections that travels from [phone]: its
/// `collection/wireId` with its deleted flag and canonical body.
Future<Map<String, String>> recordBodies(Phone phone) async {
  final all = <String, String>{};
  for (final (kind, table) in const [
    (SyncLocalKind.exercise, 'exercises'),
    (SyncLocalKind.trainingDay, 'day_templates'),
    (SyncLocalKind.workout, 'sessions'),
  ]) {
    for (final row in await phone.rows(table)) {
      final built = await phone.built(kind, row['id'] as String);
      if (built == null) continue;
      final collection = phone.formats
          .firstWhere((f) => f.localKind == kind)
          .collection;
      all['${collection.name}/${built.wireId}'] =
          '${built.deleted} ${canonicalJson(built.body)}';
    }
  }
  return all;
}

/// Writes [fields] over the rows of one local action on the record [owner]
/// as a local edit, bypassing the repositories' rules: for states the app
/// cannot reach any more but a phone may hold (an exercise deleted while a
/// set uses it, evidence whose selection pin is gone).
Future<void> rawEdit(
  LocalStore store,
  LocalRef owner,
  LocalActionKind action,
  List<(LocalRef, Map<String, Object?>, bool)> rows,
) async {
  final base = await store.readTransaction((tx) => tx.latestRevision(owner));
  await store.apply(
    LocalAction(
      operationId: newId(),
      target: owner,
      action: action,
      baseLocalRevision: base,
      createdAt: OperationInstant.now(),
      input: {'synthetic': true},
    ),
    (tx) async {
      for (final (ref, fields, deleted) in rows) {
        final row = await tx.record(ref);
        final merged = {if (row != null) ...projectionFields(row), ...fields};
        if (ref.kind == RecordKind.workoutSet) {
          await putWorkoutSet(tx, ref, merged, deleted: deleted);
        } else {
          await putDomain(tx, ref, merged, deleted: deleted);
        }
      }
      return {'synthetic': true};
    },
  );
}

/// Gives every row of [refs] local provenance in one local action on the
/// record [owner], as an import does: a source revision, ancestry that is
/// not a copy's and evidence bytes. Returns the provenance columns written.
Future<Map<String, Object?>> markProvenance(
  LocalStore store,
  LocalRef owner,
  LocalActionKind action,
  List<LocalRef> refs,
) async {
  final source = 'source-${newId()}';
  final raw = Uint8List.fromList(utf8.encode('{"synthetic":"import"}'));
  final digest = sha256.convert(raw).toString();
  final columns = <String, Object?>{
    'source_revision_id': source,
    'ancestry_bytes': localBytes({'imported_from': 'synthetic-source'}),
    'evidence_bytes': localBytes({'synthetic_evidence': 1}),
  };
  final base = await store.readTransaction((tx) => tx.latestRevision(owner));
  await store.apply(
    LocalAction(
      operationId: newId(),
      target: owner,
      action: action,
      baseLocalRevision: base,
      createdAt: OperationInstant.now(),
      input: {'synthetic': true},
    ),
    (tx) async {
      await tx.putArtifact(
        id: 'artifact-$source',
        bytes: raw,
        digest: digest,
        parserVersion: 'synthetic-import/1',
        format: 'synthetic-import',
        disposition: 'selected',
      );
      final kind = SourceOrigin.sourceKinds.elementAt(
        RecordKind.values.indexOf(owner.kind),
      );
      await tx.mapOrigin(
        SourceOrigin(
          profileId: tx.profileId,
          namespace: 'synthetic-import',
          sourceKind: kind,
          externalId: source,
        ),
        owner,
      );
      await tx.execute(
        'INSERT INTO source_revisions VALUES(?,?,?,?,?,?,?,?,?,?,?)',
        [
          tx.profileId,
          source,
          'synthetic-import',
          kind,
          source,
          'artifact-$source',
          digest,
          raw,
          'synthetic-import/1',
          null,
          OperationInstant.now().text,
        ],
      );
      for (final ref in refs) {
        final row = (await tx.record(ref))!;
        final fields = {
          ...projectionFields(row),
          'ancestry_bytes': columns['ancestry_bytes'],
          'evidence_bytes': columns['evidence_bytes'],
        };
        if (ref.kind == RecordKind.workoutSet) {
          await putWorkoutSet(tx, ref, fields, sourceRevisionId: source);
        } else {
          await putDomain(tx, ref, fields, sourceRevisionId: source);
        }
      }
      return {'synthetic': true};
    },
  );
  return columns;
}

/// Makes the one set of the workout [id] name a selection pin this store
/// does not hold (E-A30); returns the stored evidence.
Future<Map<String, Object?>> unresolveSet(LocalStore store, String id) async {
  final set = (await store.getAll(
    'SELECT * FROM sets WHERE session_id=? AND deleted=0',
    [id],
  )).single;
  final evidence = <String, Object?>{
    'format': 'alkion-catalog-set',
    'version': 2,
    'selectionDigest': 'ab' * 32,
    'metrics': {
      'reported_load': {'state': 'valid', 'raw': '65', 'unit': 'kg'},
      'repetitions': {'state': 'valid', 'raw': '6', 'unit': 'count'},
    },
  };
  await rawEdit(
    store,
    LocalRef(store.profileId, RecordKind.workout, id),
    LocalActionKind.workoutEdit,
    [
      (
        LocalRef(store.profileId, RecordKind.workoutSet, set['id'] as String),
        {'catalog_set_bytes': localBytes(evidence)},
        false,
      ),
      (LocalRef(store.profileId, RecordKind.workout, id), const {}, false),
    ],
  );
  return evidence;
}

/// A catalog day named [name] with one item of [selection]; its ID.
Future<String> catalogDay(
  LocalStore store,
  String name,
  CatalogOwnedSelection chosen, {
  String? cloneId,
  int? cloneRevision,
  String? itemId,
  int? weekday = 2,
}) async {
  final repo = DayTemplateRepository.local(store);
  final before = {
    for (final row in await store.getAll('SELECT id FROM day_templates'))
      row['id'],
  };
  await repo.commitPrepared(
    repo.prepareDay(
      DayDraft(
        name: name,
        focus: 'Synthetic focus',
        weekday: weekday,
        slots: [
          SlotDraft(
            itemId: itemId,
            exerciseId: chosen.exercise.id,
            workSets: 3,
            warmupSets: 1,
            repLow: 6,
            repHigh: 10,
            catalog: chosen.selection,
            catalogTargets: {
              'repetitions': CatalogMetricEvidence.fromInput(
                '8',
                metric: 'repetitions',
                unit: 'count',
              ),
            },
          ),
        ],
      ),
      cloneId: cloneId,
      cloneRevision: cloneRevision,
    ),
  );
  return (await store.getAll(
    'SELECT id FROM day_templates',
  )).map((r) => r['id'] as String).firstWhere((id) => !before.contains(id));
}

/// The load of every set of the workout [id] in order, `-` for a removed
/// one.
Future<List<String>> setLoads(LocalStore store, String id) async => [
  for (final row in await store.getAll(
    'SELECT deleted,catalog_set_bytes FROM sets WHERE session_id=? ORDER BY set_number,id',
    [id],
  ))
    row['deleted'] == 1
        ? '-'
        : loadIn(decodeCatalogBytes(row['catalog_set_bytes'] as Object)),
];

/// The load that set evidence, stored or in a clash, reports.
String loadIn(Object? evidence) =>
    (((evidence! as Map)['metrics'] as Map)['reported_load'] as Map)['raw']
        as String;

/// Set [index] of the workout [id] changed to [load] in History, through the
/// app's own edit.
Future<void> relift(LocalStore store, String id, int index, String load) async {
  final repo = SessionRepository.local(store);
  final set = (await repo.setsForSession(
    id,
  )).singleWhere((s) => s.id == '$id-set-$index');
  await repo.commitPrepared(
    repo.prepareCatalogSetEdit(
      sessionId: id,
      workoutRevision: set.workoutRevision!,
      setId: set.id,
      setRevision: set.localRevision!,
      evidence: CatalogSetEvidence(
        selection: set.catalog!.selection,
        metrics: {
          ...set.catalog!.metrics,
          'reported_load': CatalogMetricEvidence.fromInput(
            load,
            metric: 'reported_load',
            unit: 'kg',
          ),
        },
      ),
    ),
  );
}

/// The workout [id] resumed and finished again without its sets [dropped],
/// through the app's own finish: the sets left are written again and
/// numbered from 1.
Future<void> refinish(
  LocalStore store,
  String id, {
  Set<String> dropped = const {},
}) async {
  final session = (await store.getAll(
    'SELECT date,split_label,duration_min,revision FROM sessions WHERE id=?',
    [id],
  )).single;
  final sets = await SessionRepository.local(store).setsForSession(id);
  final bases = {
    for (final row in await store.getAll(
      'SELECT id,revision FROM sets WHERE session_id=?',
      [id],
    ))
      row['id'] as String: row['revision'] as int,
  };
  final earlier = await store.getOptional(
    "SELECT revision FROM local_state WHERE state_kind='draft' AND state_key='active'",
  );
  final draft = {
    'draftId': newId(),
    'sessionId': id,
    'blocks': [
      {
        'exerciseId': sets.first.exerciseId,
        'catalogSelection': sets.first.catalog!.selection.toJson(),
      },
    ],
  };
  final revision = await commitWorkflowState(
    store,
    PreparedWorkflowState(store, draft, {
      'draftId': draft['draftId'],
      'restStart': null,
      'restTotal': 0,
    }, earlier?['revision'] as int? ?? 0),
  );
  final workouts = WorkoutRepository.local(store);
  await workouts.commitPrepared(
    workouts.prepareFinish(
      write: SessionWrite(
        id: id,
        dateIso: session['date'] as String,
        splitLabel: session['split_label'] as String?,
        durationMin: session['duration_min'] as int?,
        sets: [
          for (final (i, set)
              in sets.where((s) => !dropped.contains(s.id)).indexed)
            SetWrite(
              id: set.id,
              exerciseId: set.exerciseId,
              setNumber: i + 1,
              weightKg: null,
              reps: 0,
              rir: set.rir,
              isWarmup: set.isWarmup,
              catalog: set.catalog,
              blockId: '$id-block',
            ),
        ],
      ),
      baseRevision: session['revision'] as int,
      setBases: bases,
      recovery: {
        'sessionId': id,
        'sessionDate': session['date'],
        'draft': draft,
      },
      draftRevision: revision,
      draftId: draft['draftId']! as String,
    ),
  );
}

/// Set [index] of the workout [id] removed in History, with the workout's
/// new revision.
Future<void> dropSet(LocalStore store, String id, int index) => rawEdit(
  store,
  LocalRef(store.profileId, RecordKind.workout, id),
  LocalActionKind.workoutEdit,
  [
    (
      LocalRef(store.profileId, RecordKind.workoutSet, '$id-set-$index'),
      const {},
      true,
    ),
    (LocalRef(store.profileId, RecordKind.workout, id), const {}, false),
  ],
);

/// The day [id] saved as the day editor saves it: every live item is
/// written again, those in [items] with their new fields and those in
/// [dropped] deleted, then the day itself with [day].
Future<void> saveDay(
  LocalStore store,
  String id, {
  Map<String, Object?> day = const {},
  Map<String, Map<String, Object?>> items = const {},
  Set<String> dropped = const {},
}) async {
  final live = await store.getAll(
    'SELECT id FROM day_template_items WHERE day_template_id=? AND deleted=0 ORDER BY position',
    [id],
  );
  LocalRef slot(String id) =>
      LocalRef(store.profileId, RecordKind.trainingSlot, id);
  final owner = LocalRef(store.profileId, RecordKind.trainingDay, id);
  await rawEdit(store, owner, LocalActionKind.planEdit, [
    for (final row in live)
      (
        slot(row['id'] as String),
        items[row['id']] ?? const {},
        dropped.contains(row['id']),
      ),
    for (final MapEntry(:key, :value) in items.entries)
      if (!live.any((row) => row['id'] == key)) (slot(key), value, false),
    (owner, day, false),
  ]);
}
