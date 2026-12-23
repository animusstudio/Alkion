// Flutter-free: no Flutter import (sync engine plan C5).

import '../../data/exercise_repository.dart';
import '../../domain/evidence.dart';
import '../../domain/local_action.dart';
import '../../store/local_store.dart';
import '../engine/body_format.dart';
import '../engine/sync_api.dart';
import '../engine/sync_storage.dart';
import 'measure_support.dart';
import 'record_body_support.dart' show UnsendableRecord;

/// The weigh-ins (`bodyweight`, `alkion-bodyweight` version 1, protocol 7.4).
///
/// The wire ID is the local calendar day. The store holds each weight as
/// exact decimal text in kilograms (the display unit only changes how the
/// add-weight sheet reads and shows it), so the body carries that text
/// verbatim: no number, no conversion, no rounding anywhere. A missing
/// weight travels as null; text that is not a decimal (also empty text)
/// makes the record unsendable, so it is never sent as something else.
///
/// The store may hold several rows for one day (a weigh-in logged, deleted
/// and logged again, or old imports). The row that speaks for the day is the
/// live one, otherwise the deleted one; of several, the most recently
/// edited (ties: the greater ID). The others stay local and are never sent.
final class BodyweightFormat implements SyncBodyFormat<LocalTransaction> {
  BodyweightFormat(this.store);
  final LocalDatabase store;

  static const _format = 'alkion-bodyweight';
  static const _members = {
    'format',
    'version',
    'date',
    'weight_kg',
    'created_at',
    'legacy',
  };

  @override
  SyncCollection get collection => SyncCollection.bodyweight;
  @override
  SyncLocalKind get localKind => SyncLocalKind.bodyweight;

  LocalRef _ref(LocalRead tx, String id) =>
      LocalRef(tx.profileId, RecordKind.bodyweight, id);

  /// The row's day when it is a real calendar day, else null (the row never
  /// travels).
  static String? _dayOf(Map<String, dynamic> row) {
    final date = row['date'];
    if (date is! String) return null;
    try {
      CalendarDay(date);
      return date;
    } on FormatException {
      return null;
    }
  }

  /// The weight as the body carries it.
  static String? _weightOf(Map<String, dynamic> row) {
    final weight = row['weight_kg'];
    if (weight == null) return null;
    if (weight is String && ExactDecimal.tryParse(weight) != null) {
      return weight;
    }
    throw const UnsendableRecord('the weight');
  }

  static Map<String, Object?> _bodyOf(String date, Map<String, dynamic> row) {
    final created = recordedTimeOf(row);
    return {
      'format': _format,
      'version': 1,
      'date': date,
      'weight_kg': _weightOf(row),
      'created_at': ?created,
    };
  }

  Future<String?> _speaker(LocalRead tx, String date) async => speakerOf(
    await speakerCandidates(
      tx,
      RecordKind.bodyweight,
      'bodyweight_logs',
      'date',
      date,
    ),
  );

  @override
  Future<String?> wireIdOf(LocalTransaction records, String localId) async {
    final row = await records.record(_ref(records, localId));
    return row == null ? null : _dayOf(row);
  }

  @override
  Future<String?> localIdFor(LocalTransaction records, String wireId) async {
    try {
      CalendarDay(wireId);
    } on FormatException {
      return null;
    }
    return _speaker(records, wireId);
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
    final date = _dayOf(row);
    if (date == null || await _speaker(records, date) != localId) return null;
    return SyncLocalBody(
      wireId: date,
      body: _bodyOf(date, row),
      deleted: row['deleted'] == 1,
      editedAt: await revisionTime(
        records,
        RecordKind.bodyweight,
        localId,
        row['revision'] as int,
      ),
    );
  }

  @override
  SyncApplyRefused? check(Map<String, Object?> body) {
    final envelope = checkEnvelope(body, _format);
    if (envelope != null) return envelope;
    final date = body['date'];
    final weight = body['weight_kg'];
    if (date is! String ||
        !body.containsKey('weight_kg') ||
        !(weight == null ||
            (weight is String && ExactDecimal.tryParse(weight) != null)) ||
        !isRecordedTime(body) ||
        (body.containsKey('legacy') && body['legacy'] is! Map)) {
      return const SyncApplyRefused.malformed();
    }
    try {
      CalendarDay(date);
    } on FormatException {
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
    final date = body['date']! as String;
    if (date != record.wireId) return const SyncApplyRefused.malformed();
    final old = localId == null
        ? null
        : await records.record(_ref(records, localId));
    if (old != null) {
      final oldDate = _dayOf(old);
      if (oldDate != null &&
          oldDate == date &&
          (old['deleted'] == 1) == record.deleted &&
          echoes(() => _bodyOf(oldDate, old), body)) {
        // The row already says this (an echo): its stored text stays.
        return SyncApplied(localId!);
      }
    }
    final id = old == null ? newLocalId() : localId!;
    final fields = old == null
        ? <String, Object?>{'user_id': null}
        : projectionFields(old);
    fields
      ..['date'] = date
      ..['weight_kg'] = body['weight_kg']
      ..['created_at'] = body['created_at'];
    await putDomain(
      records,
      _ref(records, id),
      fields,
      deleted: record.deleted,
      sourceRevisionId: old?['source_revision_id'] as String?,
    );
    return SyncApplied(id);
  }

  @override
  Future<void> hide(LocalTransaction records, String localId) =>
      hideRow(records, RecordKind.bodyweight, localId);

  @override
  Future<SyncReturnOutcome> returnRows(
    String localId,
    List<SyncRowReturn> rows,
  ) => returnRow(
    store,
    kind: RecordKind.bodyweight,
    localId: localId,
    rows: rows,
    actions: (
      edit: LocalActionKind.bodyweightEdit,
      delete: LocalActionKind.bodyweightDelete,
      restore: LocalActionKind.bodyweightRestore,
    ),
    // A live weigh-in may come back when no other live one holds the day.
    free: (tx, fields) async => (await tx.getAll(
      'SELECT id FROM bodyweight_logs WHERE profile_id=? AND date=? AND deleted=0 AND id<>?',
      [tx.profileId, fields['date'], localId],
    )).isEmpty,
  );
}
