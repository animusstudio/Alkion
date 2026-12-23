// Flutter-free: no Flutter import (sync engine plan C5).

import 'dart:convert';

import '../../data/exercise_repository.dart';
import '../../domain/evidence.dart';
import '../../domain/local_action.dart';
import '../../store/local_store.dart';
import '../engine/body_format.dart';
import '../engine/sync_api.dart';
import '../engine/sync_storage.dart';
import 'measure_support.dart';

/// The weekly set goals (`goals`, `alkion-goal` version 1, protocol 7.5).
///
/// The wire ID is derived from the muscle exactly as stored
/// (`goal:<muscle>`, protocol 6.7), so the same muscle's goal made on two
/// profiles is one record. The local ID never changes. A deleted goal
/// travels with `target_sets` 0. A live goal whose stored target is not a
/// whole number from 1 to 40, or whose muscle is blank or longer than 200
/// characters, is not representable and stays local.
///
/// Several rows for one muscle: the live one speaks, otherwise the most
/// recently edited; the others are never sent (protocol 6.7).
final class GoalFormat implements SyncBodyFormat<LocalTransaction> {
  GoalFormat(this.store);
  final LocalDatabase store;

  static const _format = 'alkion-goal';
  static const _members = {
    'format',
    'version',
    'muscle',
    'target_sets',
    'created_at',
    'legacy',
  };
  static final _visible = RegExp(r'\S');

  @override
  SyncCollection get collection => SyncCollection.goals;
  @override
  SyncLocalKind get localKind => SyncLocalKind.muscleTarget;

  LocalRef _ref(LocalRead tx, String id) =>
      LocalRef(tx.profileId, RecordKind.muscleTarget, id);

  static bool _validMuscle(Object? muscle) =>
      muscle is String &&
      characters(muscle) <= 200 &&
      _visible.hasMatch(muscle);

  /// The row's wire ID when the row can travel, else null.
  static String? _wireOf(Map<String, dynamic> row) {
    final muscle = row['muscle'];
    if (!_validMuscle(muscle)) return null;
    final sets = row['target_sets'];
    if (row['deleted'] != 1 && (sets is! int || sets < 1 || sets > 40)) {
      return null;
    }
    return derivedSyncWireId('goal:$muscle');
  }

  static Map<String, Object?> _bodyOf(Map<String, dynamic> row) {
    final created = recordedTimeOf(row);
    return {
      'format': _format,
      'version': 1,
      'muscle': row['muscle'],
      'target_sets': row['deleted'] == 1 ? 0 : row['target_sets'],
      'created_at': ?created,
    };
  }

  Future<String?> _speaker(LocalRead tx, String muscle) async => speakerOf(
    await speakerCandidates(
      tx,
      RecordKind.muscleTarget,
      'muscle_targets',
      'muscle',
      muscle,
    ),
  );

  @override
  Future<String?> wireIdOf(LocalTransaction records, String localId) async {
    final row = await records.record(_ref(records, localId));
    return row == null ? null : _wireOf(row);
  }

  @override
  Future<String?> localIdFor(LocalTransaction records, String wireId) async {
    final muscles = await records.getAll(
      'SELECT DISTINCT muscle FROM muscle_targets WHERE profile_id=?',
      [records.profileId],
    );
    for (final row in muscles) {
      final muscle = row['muscle'];
      if (_validMuscle(muscle) && derivedSyncWireId('goal:$muscle') == wireId) {
        return _speaker(records, muscle as String);
      }
    }
    return null;
  }

  @override
  List<SyncRecordRef> referencesOf(Map<String, Object?> body) => const [];

  @override
  Future<SyncLocalBody?> read(
    LocalTransaction records,
    SyncStorageReader sync,
    SyncIds<LocalTransaction> ids,
    String localId,
  ) async {
    final row = await records.record(_ref(records, localId));
    if (row == null) return null;
    final wireId = _wireOf(row);
    if (wireId == null ||
        await _speaker(records, row['muscle'] as String) != localId) {
      return null;
    }
    return SyncLocalBody(
      wireId: wireId,
      body: _bodyOf(row),
      deleted: row['deleted'] == 1,
      editedAt: await revisionTime(
        records,
        RecordKind.muscleTarget,
        localId,
        row['revision'] as int,
      ),
    );
  }

  @override
  SyncApplyRefused? check(Map<String, Object?> body) {
    final envelope = checkEnvelope(body, _format);
    if (envelope != null) return envelope;
    final sets = body['target_sets'];
    if (!_validMuscle(body['muscle']) ||
        sets is! int ||
        sets < 0 ||
        sets > 40 ||
        !isRecordedTime(body) ||
        (body.containsKey('legacy') && body['legacy'] is! Map)) {
      return const SyncApplyRefused.malformed();
    }
    // `legacy` is in the schema but the store has nowhere to keep it, so a
    // body that holds it cannot be carried through (protocol 7.8).
    return hasUnknownMember(body, _members) || body.containsKey('legacy')
        ? const SyncApplyRefused.unknownMembers()
        : null;
  }

  @override
  Future<SyncApplyResult> apply(
    LocalTransaction records,
    SyncStorageWriter sync,
    SyncIds<LocalTransaction> ids,
    SyncIncomingRecord record, {
    String? localId,
  }) async {
    final body = record.body;
    final refusal = check(body);
    if (refusal != null) return refusal;
    final muscle = body['muscle']! as String;
    final sets = body['target_sets']! as int;
    if (derivedSyncWireId('goal:$muscle') != record.wireId ||
        // A live goal holds 1 to 40; 0 is what a deleted one holds.
        (!record.deleted && sets < 1)) {
      return const SyncApplyRefused.malformed();
    }
    final old = localId == null
        ? null
        : await records.record(_ref(records, localId));
    if (old != null &&
        old['muscle'] == muscle &&
        (old['deleted'] == 1) == record.deleted &&
        _wireOf(old) != null &&
        echoes(() => _bodyOf(old), body)) {
      return SyncApplied(localId!);
    }
    final id = old == null ? newLocalId() : localId!;
    final fields = old == null
        ? <String, Object?>{'user_id': null}
        : projectionFields(old);
    fields
      ..['muscle'] = muscle
      ..['target_sets'] = sets
      ..['created_at'] = body['created_at'];
    await putDomain(
      records,
      _ref(records, id),
      fields,
      deleted: record.deleted,
      sourceRevisionId: old?['source_revision_id'] as String?,
    );
    // The set-up state the goals screen keeps says the goals were set up
    // once a live goal exists (as a local save writes it).
    if (!record.deleted) {
      final state = await records.localState(
        LocalStateKind.goalInitialization,
        'targets',
      );
      final current = state == null
          ? null
          : (jsonDecode(
                  utf8.decode((state['payload_bytes'] as List).cast<int>()),
                )
                as Map)['state'];
      if (current != 'explicitlyInitialized') {
        await records.putLocalState(
          LocalStateKind.goalInitialization,
          'targets',
          localBytes({'state': 'explicitlyInitialized'}),
          expectedRevision: state?['revision'] as int? ?? 0,
        );
      }
    }
    return SyncApplied(id);
  }

  @override
  Future<void> hide(LocalTransaction records, String localId) =>
      hideRow(records, RecordKind.muscleTarget, localId);

  @override
  Future<SyncReturnOutcome> returnRows(
    String localId,
    List<SyncRowReturn> rows,
  ) => returnRow(
    store,
    kind: RecordKind.muscleTarget,
    localId: localId,
    rows: rows,
    actions: (
      edit: LocalActionKind.targetSet,
      delete: LocalActionKind.targetDelete,
      restore: LocalActionKind.targetRestore,
    ),
    // A live goal may come back when no other live one holds the muscle.
    free: (tx, fields) async => (await tx.getAll(
      'SELECT id FROM muscle_targets WHERE profile_id=? AND muscle=? AND deleted=0 AND id<>?',
      [tx.profileId, fields['muscle'], localId],
    )).isEmpty,
  );
}
