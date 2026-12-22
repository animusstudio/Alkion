// Flutter-free: no Flutter import (sync engine plan C5).

import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../../data/exercise_repository.dart';
import '../../domain/evidence.dart';
import '../../domain/local_action.dart';
import '../../store/local_store.dart';
import '../engine/body_format.dart';
import '../engine/canonical_json.dart';
import 'record_body_support.dart' show UnsendableRecord;

// What the three measure formats (weigh-ins, goals, settings) share: the
// strict checks of a body's envelope and times, the choice of the one local
// record that speaks for a wire ID (sync protocol 6.7), and Restore my
// version for a stored row.

const _uuid = Uuid();

/// A new local record ID, as the app makes them.
String newLocalId() => _uuid.v4();

/// Whether [value] is a whole number a body may carry.
bool isWholeNumber(Object? value) => value is int;

/// Number of characters (code points) of [text], as the schemas count them.
int characters(String text) => text.runes.length;

/// The refusal for a body that is not of [format] version 1: a body of
/// another format or without a numeric version is malformed, a version this
/// app does not know is unknown (protocol 7.8). Null when it is of version 1.
SyncApplyRefused? checkEnvelope(Map<String, Object?> body, String format) {
  if (body['format'] != format || body['version'] is! int) {
    return const SyncApplyRefused.malformed();
  }
  if (body['version'] != 1) return const SyncApplyRefused.unknownVersion();
  return null;
}

/// Whether [body] holds a member outside [known].
bool hasUnknownMember(Map<String, Object?> body, Set<String> known) =>
    !body.keys.every(known.contains);

/// A creation time as a body carries it (`recordedTime`): absent, null or
/// text of at most 64 characters.
bool isRecordedTime(Map<String, Object?> body) {
  final value = body['created_at'];
  return value == null || (value is String && characters(value) <= 64);
}

/// The stored creation time of a row as a body carries it, or null when the
/// row has none. Text the protocol cannot carry (not text, or longer than 64
/// characters) makes the record unsendable rather than dropping it.
String? recordedTimeOf(Map<String, dynamic> row) {
  final value = row['created_at'];
  if (value == null) return null;
  if (value is String && characters(value) <= 64) return value;
  throw const UnsendableRecord('created_at');
}

/// Whether two bodies are the same JSON value.
bool sameBody(Map<String, Object?> a, Map<String, Object?> b) =>
    canonicalJson(a, strict: false) == canonicalJson(b, strict: false);

/// Whether the body a stored row reads as ([stored]) already says what a
/// server [body] says: the same JSON value, where an explicit null
/// `created_at` says the same as none. A row that cannot be read as a body
/// says nothing.
bool echoes(Map<String, Object?> Function() stored, Map<String, Object?> body) {
  final Map<String, Object?> mine;
  try {
    mine = stored();
  } on UnsendableRecord {
    return false;
  }
  Map<String, Object?> plain(Map<String, Object?> b) =>
      b.containsKey('created_at') && b['created_at'] == null
      ? ({...b}..remove('created_at'))
      : b;
  return sameBody(plain(mine), plain(body));
}

final _epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

/// An instant of the store (a revision's time), or the epoch for text that
/// is none.
DateTime instantOf(Object? text) =>
    (text is String ? DateTime.tryParse(text)?.toUtc() : null) ?? _epoch;

/// One local record that could speak for a wire ID.
typedef SpeakerCandidate = ({String id, bool deleted, DateTime edited});

/// The rows of [table] whose [column] equals [key], each with the time of
/// its current revision.
Future<List<SpeakerCandidate>> speakerCandidates(
  LocalRead tx,
  RecordKind kind,
  String table,
  String column,
  Object key,
) async => [
  for (final row in await tx.getAll(
    'SELECT t.id AS id,t.deleted AS deleted,r.created_at AS at FROM $table t '
    'LEFT JOIN record_revisions r ON r.profile_id=t.profile_id AND r.kind=? '
    'AND r.record_id=t.id AND r.revision=t.revision '
    'WHERE t.profile_id=? AND t.$column=?',
    [kind.name, tx.profileId, key],
  ))
    (
      id: row['id'] as String,
      deleted: row['deleted'] == 1,
      edited: instantOf(row['at']),
    ),
];

/// The one record that speaks for a wire ID (protocol 6.7): a live one,
/// otherwise a deleted one; of several, the most recently edited, and of
/// those the greatest ID, so the choice never flips without an edit.
String? speakerOf(Iterable<SpeakerCandidate> candidates) {
  final sorted = candidates.toList()
    ..sort((a, b) {
      if (a.deleted != b.deleted) return a.deleted ? 1 : -1;
      final byTime = b.edited.compareTo(a.edited);
      return byTime != 0 ? byTime : b.id.compareTo(a.id);
    });
  return sorted.isEmpty ? null : sorted.first.id;
}

/// When the current revision of a stored row was written: the edit time of
/// the state the row holds.
Future<DateTime> revisionTime(
  LocalRead tx,
  RecordKind kind,
  String id,
  int revision,
) async => instantOf(
  (await tx.getOptional(
    'SELECT created_at FROM record_revisions WHERE profile_id=? AND kind=? AND record_id=? AND revision=?',
    [tx.profileId, kind.name, id, revision],
  ))?['created_at'],
);

/// Writes [localId] deleted, as a duplicate answer asks (protocol 8.4); the
/// previous state stays in the revision history.
Future<void> hideRow(
  LocalTransaction tx,
  RecordKind kind,
  String localId,
) async {
  final ref = LocalRef(tx.profileId, kind, localId);
  final row = await tx.record(ref);
  if (row == null || row['deleted'] == 1) return;
  await putDomain(
    tx,
    ref,
    projectionFields(row),
    deleted: true,
    sourceRevisionId: row['source_revision_id'] as String?,
  );
}

/// Thrown inside a restore that finds the row changed meanwhile.
final class _RowChanged implements Exception {
  const _RowChanged();
}

/// Restore my version for one stored row (the contract's `restoreOwn`):
/// writes the fields and deletion the row had at its own revision back as a
/// new local edit, through the store's action path. False, with nothing
/// written, when the row has no own revision, changed meanwhile, already
/// holds that state or [free] says the state cannot be live now (another
/// live record holds its key).
Future<bool> restoreRow(
  LocalDatabase store, {
  required RecordKind kind,
  required String localId,
  required List<SyncOwnRevision> rows,
  required ({
    LocalActionKind edit,
    LocalActionKind delete,
    LocalActionKind restore,
  })
  actions,
  required Future<bool> Function(LocalRead tx, Map<String, Object?> fields)
  free,
}) async {
  if (rows.length != 1) return false;
  final entry = rows.single;
  final own = entry.own;
  if (own == null) return false;
  final history = await store.getOptional(
    'SELECT payload_bytes,deleted FROM record_revisions WHERE profile_id=? AND kind=? AND record_id=? AND revision=?',
    [store.profileId, kind.name, localId, own],
  );
  if (history == null) return false;
  final decoded = jsonDecode(
    utf8.decode((history['payload_bytes'] as List).cast<int>()),
  );
  if (decoded is! Map) return false;
  final fields = Map<String, Object?>.from(decoded);
  final toDeleted = history['deleted'] == 1;
  final ref = LocalRef(store.profileId, kind, localId);

  Future<LocalActionKind?> plan(LocalRead tx) async {
    final row = await tx.record(ref);
    if (row == null || row['revision'] != entry.row.revision) {
      throw const _RowChanged();
    }
    final wasDeleted = row['deleted'] == 1;
    final current = projectionFields(row);
    if (wasDeleted == toDeleted &&
        canonicalJson(_plain(current), strict: false) ==
            canonicalJson(_plain(fields), strict: false)) {
      return null;
    }
    if (wasDeleted && toDeleted) return null;
    if (!toDeleted && !await free(tx, fields)) return null;
    return toDeleted
        ? actions.delete
        : wasDeleted
        ? actions.restore
        : actions.edit;
  }

  try {
    final action = await store.readTransaction(plan);
    if (action == null) return false;
    await store.apply(
      LocalAction(
        operationId: _uuid.v4(),
        target: ref,
        action: action,
        baseLocalRevision: entry.row.revision,
        createdAt: OperationInstant.now(),
        input: {'restore_own': own},
      ),
      (tx) async {
        if (await plan(tx) == null) throw const _RowChanged();
        final row = (await tx.record(ref))!;
        final revision = await putDomain(
          tx,
          ref,
          fields,
          deleted: toDeleted,
          sourceRevisionId: row['source_revision_id'] as String?,
        );
        return {'revision': revision};
      },
    );
    return true;
  } on _RowChanged {
    return false;
  } on StoreException catch (e) {
    if (e.category == 'revision_conflict' || e.category == 'deleted_target') {
      return false;
    }
    rethrow;
  }
}

/// A row's fields as JSON values, bytes as lists, to compare two states.
Map<String, Object?> _plain(Map<String, Object?> fields) => {
  for (final MapEntry(:key, :value) in fields.entries)
    key: value is List ? List<Object?>.from(value) : value,
};
