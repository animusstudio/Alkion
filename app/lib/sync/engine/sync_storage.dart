// Flutter-free: dart: libraries only (sync engine plan E1).

import 'dart:typed_data';

/// The six collections of the sync protocol (section 6.2), by wire name.
enum SyncCollection { exercises, splits, workouts, bodyweight, goals, settings }

/// The local record a wire record stands for: the record that owns the
/// rows a body is built from (an exercise with its binding and contexts, a
/// training day with its items, a workout with its sets), or a setting key.
/// The names are the store's record kinds; a setting's [SyncLocalRecord.id]
/// is its key.
enum SyncLocalKind {
  exercise,
  trainingDay,
  workout,
  bodyweight,
  muscleTarget,
  setting,
}

final class SyncLocalRecord {
  const SyncLocalRecord(this.kind, this.id);
  final SyncLocalKind kind;

  /// The local ID, which never changes (plan E3).
  final String id;

  @override
  bool operator ==(Object other) =>
      other is SyncLocalRecord && other.kind == kind && other.id == id;

  @override
  int get hashCode => Object.hash(kind, id);

  @override
  String toString() => 'SyncLocalRecord(${kind.name}, $id)';
}

/// A server (its normalized address and the ID its discovery names) and an
/// account on it: what all sync state is kept under.
final class SyncAccountKey {
  const SyncAccountKey({
    required this.serverAddress,
    required this.serverId,
    required this.accountId,
  });
  final String serverAddress;
  final String serverId;
  final String accountId;

  @override
  bool operator ==(Object other) =>
      other is SyncAccountKey &&
      other.serverAddress == serverAddress &&
      other.serverId == serverId &&
      other.accountId == accountId;

  @override
  int get hashCode => Object.hash(serverAddress, serverId, accountId);
}

/// A position in the append-only local revision history (plan E4): the last
/// record revision and the last setting revision read.
final class RevisionPosition {
  const RevisionPosition(this.records, this.settings);
  static const start = RevisionPosition(0, 0);
  final int records;
  final int settings;

  @override
  bool operator ==(Object other) =>
      other is RevisionPosition &&
      other.records == records &&
      other.settings == settings;

  @override
  int get hashCode => Object.hash(records, settings);

  @override
  String toString() => 'RevisionPosition($records, $settings)';
}

/// One local revision of one stored row: a record kind of the store
/// (`exercise`, `catalogBinding`, `trackingContext`, `trainingDay`,
/// `trainingSlot`, `workout`, `workoutSet`, `bodyweight`, `muscleTarget`),
/// its row ID and revision; or `setting` with the key and the setting
/// revision's position.
final class LocalRevision {
  const LocalRevision(this.kind, this.id, this.revision);
  final String kind;
  final String id;
  final int revision;

  @override
  bool operator ==(Object other) =>
      other is LocalRevision &&
      other.kind == kind &&
      other.id == id &&
      other.revision == revision;

  @override
  int get hashCode => Object.hash(kind, id, revision);

  @override
  String toString() => 'LocalRevision($kind, $id, $revision)';
}

/// The user's answer to "this phone holds data synced elsewhere" for one
/// server and account (plan E-A22).
enum SyncMergeAnswer { merge, decline }

/// Sync state per server and account.
final class SyncAccountState {
  const SyncAccountState({
    required this.key,
    this.epoch,
    this.feedCursor,
    this.lastSuccessAt,
    this.lastFullCheckAt,
    this.firstConnectionDone = false,
    this.position = RevisionPosition.start,
    this.mergeAnswer,
    this.mergeAnsweredAt,
  });
  final SyncAccountKey key;
  final String? epoch;
  final String? feedCursor;
  final DateTime? lastSuccessAt;
  final DateTime? lastFullCheckAt;
  final bool firstConnectionDone;

  /// How far the change detection has read the local history.
  final RevisionPosition position;
  final SyncMergeAnswer? mergeAnswer;
  final DateTime? mergeAnsweredAt;
}

/// A change the server rejected (protocol 8.3, 8.4): the mark the user sees
/// until the record is edited.
final class SyncRejection {
  const SyncRejection({
    required this.changeId,
    required this.reason,
    required this.at,
    this.detail,
  });
  final String changeId;
  final String reason;

  /// The rejection's other members as the answer gave them (`detail`,
  /// `duplicate_of`, `missing`), as bytes the engine chose.
  final Uint8List? detail;
  final DateTime at;
}

/// What the engine keeps per wire record for one server and account.
final class SyncRecordState {
  const SyncRecordState({
    required this.collection,
    required this.wireId,
    this.local,
    this.serverVersion,
    this.serverDeleted,
    this.settled,
    this.settledAt,
    this.rejection,
    this.missingSince,
  });
  final SyncCollection collection;
  final String wireId;

  /// Null while no local record stands for it (a copy kept aside).
  final SyncLocalRecord? local;

  /// The last version seen, and whether the server held it as deleted;
  /// both null when none was seen.
  final String? serverVersion;
  final bool? serverDeleted;

  /// The local revisions the last settled state was built from
  /// ([SyncStorageReader.revisionsOf] at that time), and when.
  final List<LocalRevision>? settled;
  final DateTime? settledAt;
  final SyncRejection? rejection;

  /// When the record was found missing on the server (plan E10).
  final DateTime? missingSince;
}

enum SyncChangeState { waiting, sent, answered, retired }

/// A frozen change (protocol 8.2). [bytes] and [answer] never change once
/// stored.
final class FrozenChange {
  const FrozenChange({
    required this.changeId,
    required this.collection,
    required this.wireId,
    required this.baseVersion,
    required this.bytes,
    required this.localRevisions,
    required this.frozenAt,
    this.state = SyncChangeState.waiting,
    this.sentAt,
    this.answer,
    this.answeredAt,
  });
  final String changeId;
  final SyncCollection collection;
  final String wireId;
  final String? baseVersion;

  /// The exact canonical bytes of the change.
  final Uint8List bytes;

  /// The local revisions the change was built from.
  final List<LocalRevision> localRevisions;
  final DateTime frozenAt;
  final SyncChangeState state;
  final DateTime? sentAt;

  /// The answer's exact bytes, once answered.
  final Uint8List? answer;
  final DateTime? answeredAt;
}

enum KeptAsideReason {
  localWork,
  missingDependency,
  unknownBody,
  malformedBody,
}

/// A server copy kept aside (plan E8, protocol 15). A newer copy of the
/// same record replaces it.
final class KeptAsideCopy {
  const KeptAsideCopy({
    required this.collection,
    required this.wireId,
    required this.serverVersion,
    required this.bytes,
    required this.reason,
    required this.keptAt,
  });
  final SyncCollection collection;
  final String wireId;
  final String serverVersion;

  /// The record's exact bytes as received.
  final Uint8List bytes;
  final KeptAsideReason reason;
  final DateTime keptAt;
}

/// That a local record revision was written by applying a server record
/// (plan E6).
final class RevisionOrigin {
  const RevisionOrigin({
    required this.revision,
    required this.account,
    required this.collection,
    required this.wireId,
    required this.serverVersion,
    required this.appliedAt,
  });

  /// A record revision; never a `setting` one (a setting revision carries
  /// its own origin, [SettingRevision.origin]).
  final LocalRevision revision;
  final SyncAccountKey account;
  final SyncCollection collection;
  final String wireId;
  final String serverVersion;
  final DateTime appliedAt;
}

/// One revision of a synced setting: its value as JSON text, when it was
/// edited (UTC, milliseconds) and where it came from: `migration` (the value
/// stored before migration 10, edited at the latest at [editedAt]),
/// `local` or `server`.
final class SettingRevision {
  const SettingRevision({
    required this.position,
    required this.key,
    required this.valueJson,
    required this.editedAt,
    required this.origin,
    this.serverVersion,
  });
  final int position;
  final String key;
  final String valueJson;
  final DateTime editedAt;
  final String origin;
  final String? serverVersion;
}

/// A finished workout's finish-time evidence as its finish stored it
/// (`alkion-native-finish-time/1`), exactly; the body format checks it.
final class FinishTimeEvidence {
  const FinishTimeEvidence(this.workoutId, this.evidence);
  final String workoutId;
  final Map<String, Object?> evidence;
}

/// The local records with a new revision since a position, in the order of
/// their first such revision, and the position to read from next time.
final class ChangedRecords {
  const ChangedRecords(this.records, this.position);
  final List<SyncLocalRecord> records;
  final RevisionPosition position;
}

abstract interface class SyncStorageReader {
  Future<SyncAccountState?> account(SyncAccountKey key);
  Future<SyncRecordState?> record(
    SyncAccountKey key,
    SyncCollection collection,
    String wireId,
  );
  Future<SyncRecordState?> recordFor(SyncAccountKey key, SyncLocalRecord local);
  Future<List<SyncRecordState>> records(SyncAccountKey key);
  Future<FrozenChange?> change(String changeId);

  /// The account's changes in the order they were frozen, optionally only
  /// those in [states].
  Future<List<FrozenChange>> changes(
    SyncAccountKey key, {
    Set<SyncChangeState>? states,
  });
  Future<List<KeptAsideCopy>> keptAside(SyncAccountKey key);

  /// The end of the local revision history now.
  Future<RevisionPosition> latestPosition();

  /// Every synced local record with a revision after [from] that no server
  /// record wrote ([RevisionOrigin]): a revision of an exercise's binding or
  /// context names the exercise, of a slot its training day, of a set its
  /// workout. Built-in template rows and settings written from the server
  /// are left out.
  Future<ChangedRecords> changedSince(RevisionPosition from);

  /// The current revision of every stored row [record] is built from, in a
  /// fixed order; empty when there is no such record.
  Future<List<LocalRevision>> revisionsOf(SyncLocalRecord record);

  /// Where the record revision [revision] came from; null for the user's own.
  Future<RevisionOrigin?> originOf(LocalRevision revision);

  /// The highest revision of the stored row [kind]/[id] that no server
  /// record wrote: what Restore my version starts from. Null when none.
  Future<int?> latestOwnRevision(String kind, String id);
  Future<List<SettingRevision>> settingHistory(String key);
  Future<Map<String, FinishTimeEvidence>> finishTimes(
    Iterable<String> workoutIds,
  );
}

abstract interface class SyncStorageWriter implements SyncStorageReader {
  /// Creates or replaces the state of [state]'s account.
  Future<void> putAccount(SyncAccountState state);

  /// Creates or replaces one record's state; its account must exist.
  Future<void> putRecord(SyncAccountKey key, SyncRecordState state);

  /// Stores a new change as waiting. Its ID must be new.
  Future<void> freeze(SyncAccountKey key, FrozenChange change);
  Future<void> markSent(String changeId, DateTime at);

  /// Stores the answer's exact bytes and marks the change answered.
  Future<void> answer(String changeId, Uint8List answer, DateTime at);

  /// Retires a change that was never answered (protocol 11).
  Future<void> retire(String changeId, DateTime at);

  /// Keeps a server copy aside, replacing an older one of the same record.
  Future<void> keepAside(SyncAccountKey key, KeptAsideCopy copy);
  Future<void> dropKeptAside(
    SyncAccountKey key,
    SyncCollection collection,
    String wireId,
  );
  Future<void> recordOrigin(RevisionOrigin origin);
}

/// The engine's one way into the profile store (plan E1). [D] is the
/// store's own write context, opaque here: the engine hands it to the body
/// mappers that write the profile's records.
abstract interface class SyncStorage<D> {
  Future<T> read<T>(Future<T> Function(SyncStorageReader sync) body);

  /// Runs [body] in one write transaction: everything written through the
  /// [SyncStorageWriter] and through [D] commits together or not at all
  /// (plan E7). The handles are valid only during [body].
  Future<T> transaction<T>(
    Future<T> Function(SyncStorageWriter sync, D records) body,
  );
}
