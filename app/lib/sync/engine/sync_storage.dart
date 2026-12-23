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

const _keep = Object();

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
    this.collections,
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

  /// The collections the last session named that the engine has checked in
  /// full, each with its writable flag; null before the first session. A
  /// collection missing here is new to the engine (plan E14).
  final Map<SyncCollection, bool>? collections;

  SyncAccountState copyWith({
    Object? epoch = _keep,
    Object? feedCursor = _keep,
    Object? lastSuccessAt = _keep,
    Object? lastFullCheckAt = _keep,
    bool? firstConnectionDone,
    RevisionPosition? position,
    Object? mergeAnswer = _keep,
    Object? mergeAnsweredAt = _keep,
    Object? collections = _keep,
  }) => SyncAccountState(
    key: key,
    epoch: identical(epoch, _keep) ? this.epoch : epoch as String?,
    feedCursor: identical(feedCursor, _keep)
        ? this.feedCursor
        : feedCursor as String?,
    lastSuccessAt: identical(lastSuccessAt, _keep)
        ? this.lastSuccessAt
        : lastSuccessAt as DateTime?,
    lastFullCheckAt: identical(lastFullCheckAt, _keep)
        ? this.lastFullCheckAt
        : lastFullCheckAt as DateTime?,
    firstConnectionDone: firstConnectionDone ?? this.firstConnectionDone,
    position: position ?? this.position,
    mergeAnswer: identical(mergeAnswer, _keep)
        ? this.mergeAnswer
        : mergeAnswer as SyncMergeAnswer?,
    mergeAnsweredAt: identical(mergeAnsweredAt, _keep)
        ? this.mergeAnsweredAt
        : mergeAnsweredAt as DateTime?,
    collections: identical(collections, _keep)
        ? this.collections
        : collections as Map<SyncCollection, bool>?,
  );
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
    this.matched,
    this.rejection,
    this.missingSince,
  });
  final SyncCollection collection;
  final String wireId;

  /// Null while no local record stands for it (a copy kept aside).
  final SyncLocalRecord? local;

  /// The last version the local record is built on, which is the base of
  /// its next change (protocol 8.2), and whether the server held it as
  /// deleted; both null when there is none. A newer version the server
  /// sent that was not adopted is in the record's kept-aside copy.
  final String? serverVersion;
  final bool? serverDeleted;

  /// The local revisions the last settled state was built from
  /// ([SyncStorageReader.revisionsOf] at that time), and when.
  final List<LocalRevision>? settled;
  final DateTime? settledAt;

  /// The revisions whose replacement needs no mark, in this epoch and at
  /// most one per stored row, the newest: the phone's own that a change the
  /// server answered `applied` held, that a server record left standing
  /// when it was adopted or would have when it had to wait, and that the
  /// user gave up with Keep; and what the record had when both sides met
  /// with the same content (protocol 15), whoever wrote it. Null when there
  /// is none.
  final List<LocalRevision>? matched;
  final SyncRejection? rejection;

  /// When the record was found missing on the server (plan E10).
  final DateTime? missingSince;

  SyncRecordState copyWith({
    Object? local = _keep,
    Object? serverVersion = _keep,
    Object? serverDeleted = _keep,
    Object? settled = _keep,
    Object? settledAt = _keep,
    Object? matched = _keep,
    Object? rejection = _keep,
    Object? missingSince = _keep,
  }) => SyncRecordState(
    collection: collection,
    wireId: wireId,
    local: identical(local, _keep) ? this.local : local as SyncLocalRecord?,
    serverVersion: identical(serverVersion, _keep)
        ? this.serverVersion
        : serverVersion as String?,
    serverDeleted: identical(serverDeleted, _keep)
        ? this.serverDeleted
        : serverDeleted as bool?,
    settled: identical(settled, _keep)
        ? this.settled
        : settled as List<LocalRevision>?,
    settledAt: identical(settledAt, _keep)
        ? this.settledAt
        : settledAt as DateTime?,
    matched: identical(matched, _keep)
        ? this.matched
        : matched as List<LocalRevision>?,
    rejection: identical(rejection, _keep)
        ? this.rejection
        : rejection as SyncRejection?,
    missingSince: identical(missingSince, _keep)
        ? this.missingSince
        : missingSince as DateTime?,
  );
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
    this.baseDeleted,
    this.state = SyncChangeState.waiting,
    this.sentAt,
    this.answer,
    this.answeredAt,
  });
  final String changeId;
  final SyncCollection collection;
  final String wireId;
  final String? baseVersion;

  /// Whether the server held [baseVersion] as deleted; null without a base.
  /// Kept with the change so that an answer which is not adopted can put
  /// the whole base back (protocol 8.2).
  final bool? baseDeleted;

  /// The exact canonical bytes of the change.
  final Uint8List bytes;

  /// The local revisions the change was built from.
  final List<LocalRevision> localRevisions;
  final DateTime frozenAt;
  final SyncChangeState state;
  final DateTime? sentAt;

  /// The answer once answered, as the bytes the engine stored: a canonical
  /// re-encoding of the parsed result, not the bytes as received.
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

  /// The record's envelope as the bytes the engine stored: a canonical
  /// re-encoding of the parsed envelope, unknown members included, not the
  /// bytes as received.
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
    this.editedAt,
    this.epoch,
  });

  /// A record revision; never a `setting` one (a setting revision carries
  /// its own origin, [SettingRevision.origin]).
  final LocalRevision revision;
  final SyncAccountKey account;
  final SyncCollection collection;
  final String wireId;
  final String serverVersion;
  final DateTime appliedAt;

  /// The server record's own edit time; null when the revision is not a
  /// server record's content (a copy hidden after a `duplicate` answer).
  final DateTime? editedAt;

  /// The server's epoch when the record was applied
  /// ([ServerWrittenCopy.epoch]).
  final String? epoch;
}

/// The server record a local record's newest revision was written from
/// ([SyncStorageReader.serverCopyOf]): the user has not edited the record
/// since, so what the phone holds is that server's copy.
final class ServerWrittenCopy {
  const ServerWrittenCopy({
    this.account,
    this.collection,
    this.wireId,
    required this.serverVersion,
    this.editedAt,
    this.epoch,
  });

  /// The server and account, collection and wire ID the copy came from;
  /// null for a setting, whose history names only the version.
  final SyncAccountKey? account;
  final SyncCollection? collection;
  final String? wireId;
  final String serverVersion;

  /// That record's edit time on the server, which is the edit time of what
  /// the phone holds; null when none was recorded.
  final DateTime? editedAt;

  /// The server's epoch when the copy was applied (protocol 11). Within one
  /// epoch a server never goes back, so what it holds now of that record
  /// replaces this copy, except that a delete never replaces a live copy
  /// (protocol 15). Null for a setting and when none was recorded.
  final String? epoch;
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

/// A stored row whose current revision one server record wrote over an
/// earlier one ([SyncStorageReader.rowsWrittenBy]).
final class ServerWrittenRow {
  const ServerWrittenRow({
    required this.row,
    required this.previous,
    required this.overOwn,
    required this.removed,
    this.served,
  });

  /// The row's current revision, the server record's.
  final LocalRevision row;

  /// The revision directly before it (a setting: that one's position), and
  /// whether it is the user's own.
  final int previous;
  final bool overOwn;

  /// Whether this revision deleted a row that was live.
  final bool removed;

  /// The newest revision before [row] that the same server and account
  /// wrote in the same epoch; null when there is none. For a setting, whose
  /// history names no server and no epoch, the newest any server wrote.
  final int? served;
}

/// What [SyncStorageReader.supersetsAfter] works out.
final class SyncSupersetReturn {
  const SyncSupersetReturn({
    required this.now,
    required this.after,
    required this.differ,
    required this.ids,
    required this.changed,
  });

  /// The supersets there are now and those there are after the return, each
  /// the exercise IDs of its members in order, and whether they [differ].
  final List<List<Object?>> now, after;
  final bool differ;

  /// The `superset_id` to write, by row ID: of every row that comes back
  /// live, and of every other row that does not hold the right one yet.
  final Map<String, String?> ids;

  /// The live rows whose exercise is in another superset after it.
  final Set<String> changed;
}

/// What a stored row held at one revision. [fields] are the row's columns
/// as the revision kept them, each `..._bytes` member as the JSON value it
/// holds; a set's evidence is in the form that embeds its selection
/// (`alkion-catalog-set` version 1) when the store holds that selection. A
/// setting has the one field `value`.
final class SyncRowContent {
  const SyncRowContent({
    required this.revision,
    required this.deleted,
    required this.fields,
  });
  final int revision;
  final bool deleted;
  final Map<String, Object?> fields;
}

/// What a row is called on the screen, as far as the store knows it.
final class SyncRowPlace {
  const SyncRowPlace({this.exercises = const {}, this.number});

  /// The stored name of every exercise the row names, by its local ID.
  final Map<String, String?> exercises;

  /// For a set of a workout: its number among the live sets of its block,
  /// warm-ups included, from 1. A removed set has the number it had before
  /// the server version that removed it: the sets removed with it count, and
  /// those left count at the place they had.
  final int? number;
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

  /// Every server and account this profile holds sync state for.
  Future<List<SyncAccountState>> accounts();
  Future<SyncRecordState?> record(
    SyncAccountKey key,
    SyncCollection collection,
    String wireId,
  );
  Future<SyncRecordState?> recordFor(SyncAccountKey key, SyncLocalRecord local);
  Future<List<SyncRecordState>> records(SyncAccountKey key);

  /// Those of [records] whose current server version wrote a stored row, in
  /// [epoch], directly over a revision no server wrote, and every setting:
  /// all that [rowsWrittenBy] can find such a row for.
  Future<List<SyncRecordState>> recordsWithReplacedRows(
    SyncAccountKey key,
    String epoch,
  );
  Future<FrozenChange?> change(String changeId);

  /// The account's changes in the order they were frozen, optionally only
  /// those in [states].
  Future<List<FrozenChange>> changes(
    SyncAccountKey key, {
    Set<SyncChangeState>? states,
  });

  /// The record's change that has no answer yet (waiting or sent), if any;
  /// the engine keeps at most one per record (plan E5).
  Future<FrozenChange?> openChange(
    SyncAccountKey key,
    SyncCollection collection,
    String wireId,
  );
  Future<List<KeptAsideCopy>> keptAside(SyncAccountKey key);
  Future<KeptAsideCopy?> keptAsideCopy(
    SyncAccountKey key,
    SyncCollection collection,
    String wireId,
  );

  /// The end of the local revision history now.
  Future<RevisionPosition> latestPosition();

  /// Every synced local record with a revision after [from] that no record
  /// of the server and account [key] wrote ([RevisionOrigin]): a revision
  /// of an exercise's binding or context names the exercise, of a slot its
  /// training day, of a set its workout. What another server or account
  /// wrote is the phone's own data for this one and is listed. A setting's
  /// history names no server: a server-written value is left out only
  /// while it is the state settled with [key]. Built-in template rows are
  /// left out.
  Future<ChangedRecords> changedSince(
    SyncAccountKey key,
    RevisionPosition from,
  );

  /// Every synced local record that exists, whoever wrote its revisions
  /// (the user or a server record), in the order of its first revision:
  /// what a first connection looks at. Built-in template rows are left out.
  Future<List<SyncLocalRecord>> everyRecord();

  /// The server record that wrote the newest revision among the stored
  /// rows [record] is built from: null when that revision is the user's
  /// own, when a row has no history, or when there is no such record.
  Future<ServerWrittenCopy?> serverCopyOf(SyncLocalRecord record);

  /// The current revision of every stored row [record] is built from, in a
  /// fixed order; empty when there is no such record.
  Future<List<LocalRevision>> revisionsOf(SyncLocalRecord record);

  /// Where the record revision [revision] came from; null for the user's own.
  Future<RevisionOrigin?> originOf(LocalRevision revision);

  /// The newest revision no server record wrote of every stored row
  /// [record] is built from, in a fixed order; a row without one is left
  /// out.
  Future<List<LocalRevision>> ownRevisionsOf(SyncLocalRecord record);

  /// The stored rows of [record] whose current revision the server record
  /// [collection]/[wireId] at [serverVersion] wrote over an earlier one,
  /// under [key] and in [epoch], in the order of [revisionsOf]. A setting's
  /// history names only the version, so only that is compared.
  Future<List<ServerWrittenRow>> rowsWrittenBy(
    SyncAccountKey key,
    SyncLocalRecord record, {
    required SyncCollection collection,
    required String wireId,
    required String serverVersion,
    required String epoch,
  });

  /// What the row held at [revision]; null when the history has no such
  /// revision or it cannot be read.
  Future<SyncRowContent?> contentOf(LocalRevision revision);

  /// The supersets of a day or workout before and after a return of the
  /// user's values. Each list holds its items or sets by ID as [contentOf]
  /// gave them: [was] as the user had them before the server's version,
  /// [now] as they are, [after] with each row of [returning] as it comes
  /// back. [moved] are those of [returning] whose superset ID the user had
  /// changed.
  ///
  /// The user's own superset comes back whole where all its exercises are
  /// there side by side; it leaves a superset of the other phone alone
  /// where the user had changed other values only. Everything else stays in
  /// the superset it is in now, as far as its neighbours are still there.
  SyncSupersetReturn supersetsAfter({
    required Iterable<(String, SyncRowContent)> was,
    required Iterable<(String, SyncRowContent)> now,
    required Iterable<(String, SyncRowContent)> after,
    required Set<String> returning,
    required Set<String> moved,
  });

  /// What to call the row [revision] names, whose content may be any of
  /// [contents].
  Future<SyncRowPlace> placeOf(
    LocalRevision revision,
    List<SyncRowContent> contents,
  );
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

  /// Stores the answer's bytes as given (the engine passes a canonical
  /// re-encoding) and marks the change answered.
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

  /// Runs [body], a write through this writer or the store's write context,
  /// and takes back all it wrote, inside this transaction. Never nested; an
  /// error out of [body] must end the transaction.
  Future<T> rehearse<T>(Future<T> Function() body);

  /// Runs [write] as the application of one server record (plan E6): every
  /// record revision the store's write context writes inside it needs no
  /// local action and is recorded as coming from that record, in this
  /// transaction; the revision it replaces stays in the history. A setting
  /// names its origin itself and needs no such scope. Never nested.
  /// [editedAt] is the server record's own edit time, kept with each
  /// revision ([ServerWrittenCopy.editedAt]); null when what is written is
  /// not that record's content. [epoch] is the server's epoch the record
  /// was read under ([ServerWrittenCopy.epoch]), kept the same way.
  Future<T> asServerRecord<T>(
    SyncAccountKey key,
    SyncCollection collection,
    String wireId,
    String serverVersion,
    DateTime at,
    Future<T> Function() write, {
    DateTime? editedAt,
    String? epoch,
  });

  /// Keeps the finish-time evidence of a workout that a server record
  /// brought, unless the workout already has one (it never changes). It
  /// names no local finish.
  Future<void> recordFinishTime(FinishTimeEvidence evidence);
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

  /// Whether [error], thrown out of [read] or [transaction], is a failure
  /// of the store itself (a statement the database could not run, input or
  /// output, a store that is closed or recovering) and not of the one
  /// record a format was handling. The engine ends the cycle on it and
  /// marks no record. A constraint or trigger that refused a statement is
  /// not one: the values written did not fit the tables, which is the
  /// fault of the record they came from.
  bool isStoreFailure(Object error);
}
