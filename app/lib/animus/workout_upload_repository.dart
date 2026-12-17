import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:uuid/uuid.dart';

import '../domain/catalog_execution.dart' show decodeCatalogBytes;
import '../domain/evidence.dart';
import '../domain/local_action.dart';
import '../store/local_store.dart';
import 'catalog_workout_translation.dart';
import 'config.dart';
import 'contracts.dart';
import 'workout_send_models.dart';
import 'workout_translation.dart';

const _attachmentKey = 'animus.native-workout.attachment/1';
const _selectionPrefix = 'animus.native-workout.selection/1/';
const _selectionFormat = 'alkion-catalog-workout-selection/1';
const _nativeSelectionFormat = 'alkion-native-workout-selection/1';
const _uuid = Uuid();

Map<String, dynamic> _decode(Object? bytes) =>
    uploadMap(jsonDecode(utf8.decode((bytes as List).cast<int>())));
String _hash(Object? value) => sha256.convert(localBytes(value)).toString();
Never _block(AnimusWorkoutSendIssue reason) =>
    throw WorkoutUploadBlocked(reason);

/// The issue a workout that stays local shows for [reason].
AnimusWorkoutSendIssue catalogRefusalIssue(CatalogSendRefusal reason) =>
    switch (reason) {
      CatalogSendRefusal.unsupportedWorkout =>
        AnimusWorkoutSendIssue.unsupportedWorkout,
      CatalogSendRefusal.missingTimeEvidence =>
        AnimusWorkoutSendIssue.missingTimeEvidence,
      CatalogSendRefusal.missingMetric ||
      CatalogSendRefusal.metricState ||
      CatalogSendRefusal.invalidValues => AnimusWorkoutSendIssue.invalidValues,
      CatalogSendRefusal.unsupportedExercise =>
        AnimusWorkoutSendIssue.unsupportedDefinition,
      CatalogSendRefusal.tooLarge => AnimusWorkoutSendIssue.requestTooLarge,
    };

/// An attachment contains identity and allocation evidence only, never tokens.
Map<String, dynamic> workoutBinding(
  String installation,
  StoreToken token,
  AnimusConfig config,
  AnimusIdentity identity,
) => {
  'format': 'alkion-native-workout-binding/1',
  'translation': animusCatalogWorkoutTranslation,
  'installation_id': installation,
  'profile_id': token.profileId,
  'generation': token.generation,
  'issuer': identity.issuer.toString(),
  'subject': identity.subject,
  'api_origin': config.apiOrigin.toString(),
  'client_id': config.clientId,
  'data_space_id': config.dataSpaceId,
};

/// One selected finished workout, frozen with the stored finish and the
/// custom exercise definitions it is sent with. Remote ids are the local
/// ids: the workout targets its session id, each definition its exercise id.
final class FrozenWorkoutSelection {
  FrozenWorkoutSelection(this.data);
  final Map<String, dynamic> data;
  String get id => data['selection_id'] as String;
  String get sessionId => data['session_id'] as String;
  String get operationId => uploadMap(data['finish'])['operation_id'] as String;
  Map<String, dynamic> get binding => uploadMap(data['binding']);

  /// Frozen for the catalog send. An older native selection stays readable
  /// as recovery evidence only; it is never sent again.
  bool get catalog => data['format'] == _selectionFormat;

  /// One entry per definition of [translate], in its order: the exercise id
  /// (`local_id`, `target_id`), the operation id this selection writes it
  /// with when it must (the local operation of the exercise's revision when
  /// selected, which another selection of the same revision shares), and
  /// its label.
  List<Map<String, dynamic>> get definitions =>
      (data['definitions'] as List).map(uploadMap).toList();

  /// Every operation this selection may send: its definitions', then its
  /// finish.
  List<String> get operations => [
    for (final d in definitions)
      if (d['operation_id'] case final String op) op,
    operationId,
  ];

  /// The v2 commands of the frozen finish. Pure: the same bytes every time.
  CatalogWorkoutTranslation translate() {
    try {
      return translateCatalogWorkout(
        uploadMap(data['finish']),
        executionDefinitions: uploadMap(data['execution_definitions']),
      );
    } on CatalogWorkoutRefused catch (e) {
      _block(catalogRefusalIssue(e.reason));
    }
  }

  AnimusWorkoutSelection summary({
    AnimusWorkoutSendStatus status = AnimusWorkoutSendStatus.ready,
    AnimusWorkoutSendIssue? issue,
    bool verified = false,
    String? serverReason,
    int? httpStatus,
  }) => AnimusWorkoutSelection(
    sessionId: sessionId,
    selectionId: id,
    exerciseCount: definitions.length,
    setCount:
        (uploadMap(uploadMap(data['finish'])['input'])['sets'] as List).length,
    exerciseNames: List.unmodifiable(
      definitions.map((d) => d['name'] as String? ?? ''),
    ),
    status: status,
    issue: issue,
    workoutLabel:
        uploadMap(
              uploadMap(uploadMap(data['finish'])['input'])['session'],
            )['split_label']
            as String? ??
        '',
    savedDay:
        uploadMap(
              uploadMap(uploadMap(data['finish'])['input'])['session'],
            )['date']
            as String? ??
        '',
    readBackVerified: verified,
    serverReason: serverReason,
    httpStatus: httpStatus,
  );
}

final class WorkoutUploadAttempt {
  WorkoutUploadAttempt(this.row);
  final Map<String, dynamic> row;
  String get operationId => row['operation_id'] as String;
  String get id => row['attempt_id'] as String;
  Uint8List get bytes =>
      Uint8List.fromList((row['request_bytes'] as List).cast<int>());
  Map<String, dynamic> get command => uploadMap(jsonDecode(utf8.decode(bytes)));
}

/// Existing callback-scoped transactions are the only persistence boundary.
/// Every reservation/attempt/outcome is backup-covered by the existing schema.
final class WorkoutUploadRepository {
  WorkoutUploadRepository(this.db, this.installationId);
  final LocalDatabase db;
  final String installationId;

  Future<void> gate(
    LocalRead tx,
    Map<String, dynamic> binding, {
    FrozenWorkoutSelection? selection,
    Iterable<String> localRecords = const [],
  }) async {
    final p = await tx.get('SELECT * FROM profile_state WHERE singleton=1');
    if (p['installation_id'] != installationId ||
        p['profile_id'] != binding['profile_id'] ||
        p['generation'] != binding['generation'] ||
        p['write_state'] != 'writable') {
      _block(AnimusWorkoutSendIssue.differentScope);
    }
    final blocking = await tx.getOptional(
      "SELECT 1 FROM reviews r LEFT JOIN review_decisions d ON d.profile_id=r.profile_id AND d.review_id=r.review_id WHERE r.profile_id=? AND d.review_id IS NULL AND r.category IN ('restore_newer_work','queue_read_failed','queue_malformed','queue_uncertain_entries','uncertain_queue_entry') LIMIT 1",
      [tx.profileId],
    );
    if (blocking != null) _block(AnimusWorkoutSendIssue.recoveryBlocked);
    final attachment = await tx.localState(
      LocalStateKind.semanticSetting,
      _attachmentKey,
    );
    if (attachment != null) {
      final stored = _decode(attachment['payload_bytes'])['binding'];
      if (_hash(stored) != _hash(binding)) {
        // The retired native send's attachment under this same account and
        // space differs only in its translation. Changing the account cannot
        // lift it: it is told apart, kept and never released here.
        _block(
          stored is Map &&
                  stored['translation'] == animusWorkoutTranslation &&
                  _hash({...stored, 'translation': binding['translation']}) ==
                      _hash(binding)
              ? AnimusWorkoutSendIssue.retiredSendRecords
              : AnimusWorkoutSendIssue.differentScope,
        );
      }
    }
    final recoveryRow = await tx.localState(
      LocalStateKind.semanticSetting,
      'animus.recovery.active-stage/1/${_hash(binding)}',
    );
    if (recoveryRow != null) {
      final recovery = _decode(recoveryRow['payload_bytes']);
      final blockedRecords = recovery['blocked_local_records'] as List? ?? [];
      final blockedOperations = recovery['blocked_operations'] as List? ?? [];
      if (localRecords.any(blockedRecords.contains) ||
          selection != null &&
              (blockedRecords.contains('workout/${selection.sessionId}') ||
                  selection.definitions.any(
                    (d) => blockedRecords.contains('exercise/${d['local_id']}'),
                  ) ||
                  selection.operations.any(blockedOperations.contains))) {
        _block(AnimusWorkoutSendIssue.recoveryBlocked);
      }
    }
    if (selection != null) {
      if (_hash(selection.binding) != _hash(binding)) {
        _block(AnimusWorkoutSendIssue.differentScope);
      }
      // Changed/replaced/deleted/source-backed workouts must never be relabelled
      // as the original selected finish. Definitions use frozen evidence.
      final w = await tx.record(
        LocalRef(tx.profileId, RecordKind.workout, selection.sessionId),
      );
      if (w == null ||
          w['revision'] != 1 ||
          w['deleted'] != 0 ||
          w['source_revision_id'] != null) {
        _block(AnimusWorkoutSendIssue.unsupportedWorkout);
      }
    }
  }

  Future<void> check(
    Map<String, dynamic> binding,
    FrozenWorkoutSelection selection,
  ) => db.readTransaction(
    (tx) => gate(tx, binding, selection: selection),
    expected: db.token,
  );

  Future<FrozenWorkoutSelection?> load(String sessionId) =>
      db.readTransaction((tx) async {
        final row = await tx.localState(
          LocalStateKind.semanticSetting,
          '$_selectionPrefix$sessionId',
        );
        return row == null ? null : _frozen(_decode(row['payload_bytes']));
      });

  Future<FrozenWorkoutSelection> select(
    String sessionId,
    Map<String, dynamic> binding,
    void Function() current, {
    Future<void> Function(LocalTransaction, FrozenWorkoutSelection)?
    prepareOrigins,
  }) => db.writeTransaction((tx) async {
    current();
    await gate(tx, binding, localRecords: ['workout/$sessionId']);
    current();
    final old = await tx.localState(
      LocalStateKind.semanticSetting,
      '$_selectionPrefix$sessionId',
    );
    if (old != null) {
      final selected = _frozen(_decode(old['payload_bytes']));
      if (!selected.catalog) _block(AnimusWorkoutSendIssue.unsupportedWorkout);
      await gate(tx, binding, selection: selected);
      current();
      return selected;
    }
    // Only a fresh catalog finish is sent: the server has nothing else. A
    // workout edited in History or resumed after finishing stays local.
    final workout = await tx.record(
      LocalRef(tx.profileId, RecordKind.workout, sessionId),
    );
    if (workout == null ||
        workout['revision'] != 1 ||
        workout['deleted'] != 0 ||
        workout['source_revision_id'] != null) {
      _block(AnimusWorkoutSendIssue.unsupportedWorkout);
    }
    final revisions = await tx.getAll(
      'SELECT * FROM record_revisions WHERE profile_id=? AND kind=? AND record_id=? ORDER BY revision',
      [tx.profileId, 'workout', sessionId],
    );
    if (revisions.length != 1 ||
        revisions.single['layer'] != 'authored' ||
        revisions.single['source_revision_id'] != null) {
      _block(AnimusWorkoutSendIssue.unsupportedWorkout);
    }
    final finishRow = await tx.getOptional(
      'SELECT * FROM operations WHERE profile_id=? AND family=? AND operation_id=?',
      [tx.profileId, 'workouts', revisions.single['operation_id']],
    );
    if (finishRow == null ||
        finishRow['action'] != LocalActionKind.catalogWorkoutFinish.name ||
        finishRow['base_local_revision'] != 0 ||
        finishRow['target_id'] != sessionId) {
      _block(AnimusWorkoutSendIssue.unsupportedWorkout);
    }
    final finish = _finishAction(finishRow, tx.profileId);
    // The stored definitions of the workout's custom exercises; the
    // translation checks everything else the finish holds.
    final stored = uploadMap(finish['input'])['sets'];
    final exerciseIds = <String>{
      if (stored is List)
        for (final set in stored)
          if (set is Map && set['exercise_id'] is String)
            set['exercise_id'] as String,
    };
    final executions = <String, Object?>{};
    for (final id in exerciseIds) {
      await gate(tx, binding, localRecords: ['exercise/$id']);
      final row = await tx.record(
        LocalRef(tx.profileId, RecordKind.exercise, id),
      );
      if (row == null ||
          row['deleted'] != 0 ||
          row['source_revision_id'] != null ||
          row['is_template'] != 0) {
        _block(AnimusWorkoutSendIssue.unsupportedDefinition);
      }
      final bytes = row['execution_definition_bytes'];
      if (bytes != null) {
        try {
          executions[id] = decodeCatalogBytes(bytes);
        } on Object {
          _block(AnimusWorkoutSendIssue.unsupportedDefinition);
        }
      }
    }
    final CatalogWorkoutTranslation translation;
    try {
      translation = translateCatalogWorkout(
        finish,
        executionDefinitions: executions,
      );
    } on CatalogWorkoutRefused catch (e) {
      _block(catalogRefusalIssue(e.reason));
    }
    final actualSets = await tx.getAll(
      'SELECT id,revision,deleted,source_revision_id FROM sets WHERE profile_id=? AND session_id=?',
      [tx.profileId, sessionId],
    );
    if (actualSets.length != (stored as List).length ||
        actualSets.any(
          (s) =>
              s['revision'] != 1 ||
              s['deleted'] != 0 ||
              s['source_revision_id'] != null,
        )) {
      _block(AnimusWorkoutSendIssue.unsupportedWorkout);
    }
    final attachmentRow = await tx.localState(
      LocalStateKind.semanticSetting,
      _attachmentKey,
    );
    final attachment = attachmentRow == null
        ? <String, dynamic>{
            'format': 'alkion-native-workout-attachment/1',
            'binding': binding,
            'exercises': <String, dynamic>{},
          }
        : _decode(attachmentRow['payload_bytes']);
    // Each remote id is the local one, recorded as an identity allocation.
    // A definition is written with the operation of the exercise's current
    // revision: the local action whose state it sends.
    final allocations = uploadMap(attachment['exercises']);
    final operations = <String>{finishRow['operation_id'] as String};
    final written = <String, String>{};
    for (final definition in translation.definitions) {
      final id = definition.exerciseId;
      if ((allocations[id] ??= id) != id) {
        _block(AnimusWorkoutSendIssue.unsupportedDefinition);
      }
      final revision = await tx.getOptional(
        'SELECT family,operation_id FROM record_revisions WHERE profile_id=? AND kind=? AND record_id=? ORDER BY revision DESC LIMIT 1',
        [tx.profileId, 'exercise', id],
      );
      final op = revision?['operation_id'];
      if (op is! String ||
          revision!['family'] != 'workouts' ||
          !isCanonicalAnimusUuid(op) ||
          !operations.add(op)) {
        _block(AnimusWorkoutSendIssue.unsupportedDefinition);
      }
      written[id] = op;
    }
    final selected = FrozenWorkoutSelection({
      'format': _selectionFormat,
      'translation': animusCatalogWorkoutTranslation,
      'selection_id': _uuid.v4(),
      'session_id': sessionId,
      'target_id': translation.workoutId,
      'binding': binding,
      'finish': finish,
      'execution_definitions': {
        for (final d in translation.definitions)
          if (d.custom) d.exerciseId: executions[d.exerciseId],
      },
      'definitions': [
        for (final d in translation.definitions)
          {
            'local_id': d.exerciseId,
            'target_id': d.exerciseId,
            'operation_id': written[d.exerciseId],
            'name': translation.selections
                .map((e) => uploadMap(e['selection']))
                .firstWhere(
                  (s) => s['exerciseId'] == d.exerciseId,
                )['displayLabel'],
          },
      ],
    });
    if (prepareOrigins != null) await prepareOrigins(tx, selected);
    current();
    attachment['exercises'] = allocations;
    await tx.putLocalState(
      LocalStateKind.semanticSetting,
      _attachmentKey,
      localBytes(attachment),
      expectedRevision: attachmentRow?['revision'] as int? ?? 0,
    );
    await tx.putLocalState(
      LocalStateKind.semanticSetting,
      '$_selectionPrefix$sessionId',
      localBytes(selected.data),
      expectedRevision: 0,
    );
    current();
    return selected;
  }, expected: db.token);

  FrozenWorkoutSelection _frozen(Map<String, dynamic> data) {
    final format = data['format'], translation = data['translation'];
    if (!(format == _selectionFormat &&
            translation == animusCatalogWorkoutTranslation ||
        format == _nativeSelectionFormat &&
            translation == animusWorkoutTranslation)) {
      _block(AnimusWorkoutSendIssue.differentScope);
    }
    return FrozenWorkoutSelection(data);
  }

  // The stored local action of the finish, exactly as committed. Its
  // eligibility was written before catalog finishes could be sent; only an
  // explicitly local-only action stays local.
  Map<String, dynamic> _finishAction(Map<String, dynamic> row, String profile) {
    final action = _decode(row['input_bytes']);
    if (action['format'] != 'alkion-local-action/1' ||
        action['semantic_version'] != 1 ||
        action['origin'] != null ||
        ![
          SyncEligibility.awaitingAttachment.name,
          SyncEligibility.unsupportedMapping.name,
        ].contains(action['eligibility']) ||
        uploadMap(action['target'])['profile_id'] != profile ||
        !isCanonicalAnimusUuid(action['operation_id'] as String? ?? '') ||
        sha256.convert((row['input_bytes'] as List).cast<int>()).toString() !=
            row['input_hash']) {
      _block(AnimusWorkoutSendIssue.unsupportedWorkout);
    }
    return action;
  }

  Future<WorkoutUploadAttempt?> attempt(
    String operationId,
  ) => db.readTransaction((tx) async {
    final rows = await tx.getAll(
      'SELECT * FROM operation_attempts WHERE profile_id=? AND family=? AND operation_id=? ORDER BY attempted_at,attempt_id',
      [tx.profileId, 'workouts', operationId],
    );
    if (rows.length > 1) _block(AnimusWorkoutSendIssue.differentScope);
    return rows.isEmpty ? null : WorkoutUploadAttempt(rows.single);
  });

  /// Every definition attempt of [binding] that targets [exerciseId], by base
  /// revision, then in the order they were made.
  Future<List<WorkoutUploadAttempt>> definitionAttempts(
    Map<String, dynamic> binding,
    String exerciseId,
  ) => db.readTransaction((tx) async {
    final rows = await tx.getAll(
      'SELECT * FROM operation_attempts WHERE profile_id=? AND family=? AND translation_version=? ORDER BY attempted_at,attempt_id',
      [tx.profileId, 'workouts', animusCatalogWorkoutTranslation],
    );
    final found = [
      for (final row in rows)
        if (_hash(_decode(row['binding_bytes'])) == _hash(binding))
          WorkoutUploadAttempt(row),
    ];
    final matching = [
      for (final (index, attempt) in found.indexed)
        if (attempt.command case {
          'semantic_version': animusDefinitionV2,
          'target': {'kind': 'exercise', 'id': final String id},
          'base_revision': final int base,
        } when id == exerciseId)
          (base: base, index: index, attempt: attempt),
    ]..sort((a, b) => a.base != b.base ? a.base - b.base : a.index - b.index);
    return [for (final m in matching) m.attempt];
  });

  /// Whether [operation] wrote a later local revision of exercise
  /// [exerciseId] than [than] did; true when either wrote none.
  Future<bool> laterRevision(
    String exerciseId,
    String operation, {
    required String than,
  }) => db.readTransaction((tx) async {
    Future<int?> revision(String op) async =>
        (await tx.get(
              'SELECT MAX(revision) AS revision FROM record_revisions WHERE profile_id=? AND kind=? AND record_id=? AND operation_id=?',
              [tx.profileId, 'exercise', exerciseId, op],
            ))['revision']
            as int?;
    final later = await revision(operation), earlier = await revision(than);
    return later == null || earlier == null || later > earlier;
  });

  Future<WorkoutUploadAttempt> freezeAttempt(
    FrozenWorkoutSelection selection,
    Map<String, dynamic> binding,
    Map<String, dynamic> command,
    void Function() current,
  ) async {
    final AnimusCommandBytes encoded;
    try {
      encoded = catalogCommandBytes(command);
    } on CatalogWorkoutRefused {
      _block(AnimusWorkoutSendIssue.requestTooLarge);
    }
    return db.writeTransaction((tx) async {
      current();
      await gate(tx, binding, selection: selection);
      current();
      final op = command['operation_id'] as String;
      final existing = await tx.getAll(
        'SELECT * FROM operation_attempts WHERE profile_id=? AND family=? AND operation_id=?',
        [tx.profileId, 'workouts', op],
      );
      if (existing.isNotEmpty) {
        final row = existing.single;
        if (_hash(_decode(row['binding_bytes'])) != _hash(binding) ||
            row['translation_version'] != animusCatalogWorkoutTranslation ||
            row['request_hash'] != encoded.wireHash) {
          _block(AnimusWorkoutSendIssue.differentScope);
        }
        return WorkoutUploadAttempt(row);
      }
      final id = _uuid.v4(), now = OperationInstant.now().text;
      final row = <String, dynamic>{
        'operation_id': op,
        'attempt_id': id,
        'request_bytes': encoded.wire,
        'request_hash': encoded.wireHash,
        'translation_version': animusCatalogWorkoutTranslation,
        'binding_bytes': localBytes(binding),
        'server_base_revision': '${command['base_revision']}',
        'attempted_at': now,
      };
      await tx.execute(
        'INSERT INTO operation_attempts VALUES(?,?,?,?,?,?,?,?,?,?)',
        [
          tx.profileId,
          'workouts',
          op,
          id,
          animusCatalogWorkoutTranslation,
          encoded.wire,
          encoded.wireHash,
          localBytes(binding),
          row['server_base_revision'],
          now,
        ],
      );
      current();
      return WorkoutUploadAttempt(row);
    }, expected: db.token);
  }

  /// The outcomes recorded for [attempt], oldest first.
  Future<List<Map<String, dynamic>>> outcomes(
    WorkoutUploadAttempt attempt,
  ) => db.readTransaction((tx) async {
    final rows = await tx.getAll(
      'SELECT outcome_bytes FROM attempt_outcomes WHERE profile_id=? AND family=? AND operation_id=? AND attempt_id=? ORDER BY received_at,outcome_id',
      [tx.profileId, 'workouts', attempt.operationId, attempt.id],
    );
    return [for (final row in rows) _decode(row['outcome_bytes'])];
  });

  Future<Map<String, dynamic>?> acknowledged(
    WorkoutUploadAttempt attempt,
  ) async {
    for (final out in (await outcomes(attempt)).reversed) {
      if (out['kind'] == 'acknowledged') return out;
    }
    return null;
  }

  Future<void> outcome(
    FrozenWorkoutSelection selection,
    Map<String, dynamic> binding,
    WorkoutUploadAttempt attempt,
    Map<String, dynamic> evidence,
    void Function() current,
  ) => db.writeTransaction((tx) async {
    current();
    await gate(tx, binding, selection: selection);
    current();
    if (_hash(_decode(attempt.row['binding_bytes'])) != _hash(binding) ||
        sha256.convert(attempt.bytes).toString() !=
            attempt.row['request_hash']) {
      _block(AnimusWorkoutSendIssue.differentScope);
    }
    final id = _uuid.v4();
    String? review;
    if (evidence['kind'] != 'acknowledged' && evidence['kind'] != 'read_back') {
      review = 'animus-upload-$id';
      await tx.addReview(
        id: review,
        category: 'animus_workout_upload',
        evidence: localBytes({
          'attempt_id': attempt.id,
          'operation_id': attempt.operationId,
          ...evidence,
        }),
      );
    }
    await tx.execute('INSERT INTO attempt_outcomes VALUES(?,?,?,?,?,?,?,?)', [
      tx.profileId,
      'workouts',
      attempt.operationId,
      attempt.id,
      id,
      localBytes({'format': 'alkion-native-workout-outcome/1', ...evidence}),
      review,
      OperationInstant.now().text,
    ]);
    current();
  }, expected: db.token);

  Future<AnimusWorkoutSelection> summary(
    FrozenWorkoutSelection selection,
  ) async {
    var a = await attempt(selection.operationId);
    if (a == null) {
      for (final op in selection.operations) {
        final dependency = await attempt(op);
        if (dependency != null && await acknowledged(dependency) == null) {
          a = dependency;
          break;
        }
      }
      if (a == null) return selection.summary();
    }
    final decoded = await outcomes(a);
    if (decoded.any((o) => o['kind'] == 'acknowledged')) {
      return selection.summary(
        status: AnimusWorkoutSendStatus.sent,
        verified: decoded.any((o) => o['kind'] == 'read_back'),
        issue: decoded.any((o) => o['kind'] == 'read_back')
            ? null
            : AnimusWorkoutSendIssue.readBackFailed,
      );
    }
    final last = decoded.isEmpty ? null : decoded.last;
    final command = a.command;
    // A native rejection of a workout's values was once recorded as a
    // dependency failure; its retained evidence keeps that reading.
    final issue =
        last?['kind'] == 'rejected' &&
            last?['http_status'] == 400 &&
            command['workout'] != null &&
            command['semantic_version'] != animusWorkoutV2
        ? AnimusWorkoutSendIssue.invalidValues
        : last == null
        ? null
        : AnimusWorkoutSendIssue.values
              .where((v) => v.name == last['issue'])
              .firstOrNull;
    return selection.summary(
      status: last?['kind'] == 'rejected'
          ? AnimusWorkoutSendStatus.needsReview
          : AnimusWorkoutSendStatus.uncertain,
      issue: issue,
      serverReason: last?['kind'] == 'rejected'
          ? last!['reason'] as String?
          : null,
      httpStatus: last?['kind'] == 'rejected'
          ? last!['http_status'] as int?
          : null,
    );
  }
}
