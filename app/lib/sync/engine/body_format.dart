// Flutter-free: dart: libraries only (sync engine plan E1).

import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'sync_api.dart';
import 'sync_storage.dart';

/// The namespace of derived wire IDs (sync protocol 6.7).
const syncWireIdNamespace = '80d3ed94-d6dc-4f27-b428-340c9672e323';

final _wireId = RegExp(r'^[A-Za-z0-9._~-]{1,64}$');

/// Whether [id] may travel as a record ID (sync protocol 6.1).
bool isSyncWireId(String id) => _wireId.hasMatch(id);

/// A derived wire ID (sync protocol 6.7): UUID version 5 over the protocol's
/// namespace and [name] as UTF-8, in 36 lowercase characters. A catalog
/// exercise passes `exercise:<catalog namespace>:<variant ID>`, a goal
/// `goal:<muscle>`.
String derivedSyncWireId(String name) {
  final namespace = [
    for (var i = 0; i < 32; i += 2)
      int.parse(
        syncWireIdNamespace.replaceAll('-', '').substring(i, i + 2),
        radix: 16,
      ),
  ];
  final hash = sha1.convert([...namespace, ...utf8.encode(name)]).bytes;
  final bytes = hash.sublist(0, 16);
  bytes[6] = (bytes[6] & 0x0f) | 0x50;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

/// What one local record sends: the output of [SyncBodyFormat.read].
final class SyncLocalBody {
  const SyncLocalBody({
    required this.wireId,
    required this.body,
    required this.deleted,
    required this.editedAt,
  });

  /// The record's ID on the wire: a client-made ID or a derived one.
  final String wireId;

  /// The full body, with every reference as a wire ID. It holds only JSON
  /// values a change may carry: no floating-point number (protocol 8.2).
  final Map<String, Object?> body;

  /// Whether the record is deleted on this phone. A deleted record still
  /// has its last body.
  final bool deleted;

  /// When the user made the last edit of this state. A format may give
  /// the time the record's newest revision was written: for a state that a
  /// server record wrote and the user has not edited since, the engine
  /// sends that record's own edit time instead, which the store keeps with
  /// the revision ([ServerWrittenCopy.editedAt]).
  final DateTime editedAt;
}

/// A server record handed to [SyncBodyFormat.apply].
final class SyncIncomingRecord {
  const SyncIncomingRecord({
    required this.wireId,
    required this.version,
    required this.deleted,
    required this.editedAt,
    required this.body,
    this.rehearsal = false,
  });
  final String wireId;
  final String version;
  final bool deleted;

  /// The envelope's edit time as text; the format checks it when it uses it.
  final String editedAt;
  final Map<String, Object?> body;

  /// The engine only asks what the record would write and takes it all back
  /// ([SyncStorageWriter.rehearse]): a workout in progress is then no
  /// reason to refuse.
  final bool rehearsal;
}

sealed class SyncApplyResult {
  const SyncApplyResult();
}

/// The record was written; [localId] is the local record that now holds it.
final class SyncApplied extends SyncApplyResult {
  const SyncApplied(this.localId);
  final String localId;
}

/// Nothing was written. The engine keeps the server's copy aside with
/// [reason] and tries again later (protocol 15, "Checking downloads").
final class SyncApplyRefused extends SyncApplyResult {
  /// The body's format version is not one this app knows.
  const SyncApplyRefused.unknownVersion()
    : reason = KeptAsideReason.unknownBody,
      missing = const [];

  /// The body holds a member this app's format does not know (protocol
  /// 7.8). The app cannot carry it through, so the body is treated like one
  /// of an unknown version: kept aside, never applied in part, and its
  /// record is not sent while it stays so.
  const SyncApplyRefused.unknownMembers()
    : reason = KeptAsideReason.unknownBody,
      missing = const [];

  /// The body does not match its format.
  const SyncApplyRefused.malformed()
    : reason = KeptAsideReason.malformedBody,
      missing = const [];

  /// The body references records the phone does not hold yet.
  const SyncApplyRefused.missingDependency(this.missing)
    : reason = KeptAsideReason.missingDependency;

  /// Local state the record may not replace now (a workout in progress
  /// that uses it): the record waits until that ends.
  const SyncApplyRefused.localWork()
    : reason = KeptAsideReason.localWork,
      missing = const [];

  final KeptAsideReason reason;
  final List<SyncRecordRef> missing;
}

/// Translation between local records and wire IDs, the same for every
/// collection (plan E3): the engine answers from the formats themselves.
abstract interface class SyncIds<D> {
  /// The wire ID [local] travels under; null when it does not travel.
  Future<String?> wireId(D records, SyncLocalRecord local);

  /// The local record that speaks for a wire ID; null when the phone holds
  /// none.
  Future<SyncLocalRecord?> local(
    D records,
    SyncCollection collection,
    String wireId,
  );
}

/// One row a record is built from, for [SyncBodyFormat.returnRows].
final class SyncRowReturn {
  const SyncRowReturn(this.row, this.to, {this.superset});

  /// The row's current revision.
  final LocalRevision row;

  /// The earlier revision whose content the row takes again; null for a row
  /// that stays as it is and is only compared.
  final int? to;

  /// The `superset_id` the row is given, whatever [to] held; null to leave
  /// it. It is the one field that a row without [to] may change.
  final ({String? id})? superset;
}

/// How [SyncBodyFormat.returnRows] ended. Only [done] wrote something.
enum SyncReturnOutcome {
  done,

  /// A row is no longer at the revision named.
  changed,

  /// Another live record holds the place the row would take again (the day
  /// of a weigh-in, the muscle of a goal).
  placeTaken,
}

/// One collection's body format: the only code that knows what a record of
/// the collection looks like, on the phone and on the wire. Bodies are
/// opaque to the engine. [D] is the store's write context of the running
/// transaction ([SyncStorage.transaction]): a format reads and writes the
/// profile's records only through it, and never opens a transaction of its
/// own inside [read], [wireIdOf], [localIdFor], [apply] or [hide].
///
/// A format parses strictly. It cannot carry a member it does not know
/// through to the next change, so a body that holds one, at any depth the
/// format reads, is refused whole with [SyncApplyRefused.unknownMembers]
/// (protocol 7.8), like a body of a version it does not know
/// ([SyncApplyRefused.unknownVersion]). The engine then keeps the server's
/// copy aside with the reason `unknownBody`, marks the record, applies none
/// of it and sends no change of that record while the copy stays.
///
/// A format checks, then refuses or writes. What it cannot apply it
/// refuses ([SyncApplyRefused]); an error it throws in [read], [wireIdOf],
/// [localIdFor], [apply] or [hide] is taken as a fault of that one record,
/// which is set aside while the rest of the page goes on. It never lets a
/// statement the database cannot run escape as its way of refusing: that
/// is a failure of the store ([SyncStorage.isStoreFailure]), which ends
/// the whole cycle, marks no record and is tried again by the next cycle.
/// A value a table's constraint or trigger refuses is still taken as the
/// record's fault, so that one such record cannot stop every cycle, but it
/// costs the whole step: the transaction rolls back, the store reopens its
/// connections and the step runs again without the record. A format checks
/// what it can before it writes.
///
/// A format whose bodies can differ and still hold the same content also
/// implements [SyncBodyComparison]; for every other format two bodies are
/// the same content when they are equal as canonical JSON.
abstract interface class SyncBodyFormat<D> {
  SyncCollection get collection;

  /// The kind of local record that owns a body of this collection.
  SyncLocalKind get localKind;

  /// Builds what the local record [localId] sends, or null when it does
  /// not travel: it does not exist, is never synced (a built-in template
  /// row, a workout in progress, a device-only setting), or another local
  /// record speaks for its wire ID (protocol 6.7: the live one, otherwise
  /// the most recently edited). Never writes.
  Future<SyncLocalBody?> read(
    D records,
    SyncStorageReader sync,
    SyncIds<D> ids,
    String localId,
  );

  /// The wire ID of [localId] without building its body; null when
  /// [read] would return null because the record does not exist or is
  /// never synced.
  Future<String?> wireIdOf(D records, String localId);

  /// The local record that speaks for [wireId] (for a derived ID, found by
  /// what the ID is derived from); null when the phone holds none.
  Future<String?> localIdFor(D records, String wireId);

  /// Every record [body] references (protocol 6.3) that must be on the
  /// server or the phone first: a workout's exercises, not a set's link to
  /// its split item. Pure, and total: an unreadable body references nothing.
  List<SyncRecordRef> referencesOf(Map<String, Object?> body);

  /// Whether this app can read [body] in full, without reading or writing
  /// any record: null when it can, otherwise the refusal [apply] would give
  /// for it ([SyncApplyRefused.unknownVersion],
  /// [SyncApplyRefused.unknownMembers] or [SyncApplyRefused.malformed]).
  /// The engine asks this for a server record it does not apply because of
  /// local work. Pure.
  SyncApplyRefused? check(Map<String, Object?> body);

  /// Writes [record] over the local record [localId], or as a new local
  /// record when [localId] is null, deleted when the server holds it
  /// deleted. Everything is checked before the first write: a refusal, or
  /// an error, leaves nothing written, and the record is never applied in
  /// part. The engine runs this inside the store's server-record scope, so
  /// each revision written is recorded as coming from the server.
  Future<SyncApplyResult> apply(
    D records,
    SyncStorageWriter sync,
    SyncIds<D> ids,
    SyncIncomingRecord record, {
    String? localId,
  });

  /// Hides the local record [localId] in favour of another record the
  /// server already holds (a `duplicate` answer, protocol 8.4): writes it
  /// deleted, inside the same server-record scope; its history stays.
  Future<void> hide(D records, String localId);

  /// Use mine: in one new local edit, through the store's normal action
  /// path, so the engine sends it as the next change, each row of [rows]
  /// with a [SyncRowReturn.to] takes the content and the deletion it had at
  /// that revision. [rows] names every row of the record at its current
  /// revision; when the store holds one of them at another, nothing is
  /// written. A row without a [SyncRowReturn.to] changes nothing but its
  /// [SyncRowReturn.superset].
  /// Called outside any storage transaction.
  Future<SyncReturnOutcome> returnRows(
    String localId,
    List<SyncRowReturn> rows,
  );
}

/// What a [SyncBodyFormat] also implements when equal content does not mean
/// equal bodies: a list whose sequence carries no meaning (protocol 6.2: a
/// list without an `order` part, which a server may return in any sequence),
/// an ID that only names an entry inside the body (a workout's selection,
/// protocol 7.3), or an optional member that may be missing or hold nothing
/// (`superset_id` and drops, protocol 7.2 and 7.3).
abstract interface class SyncBodyComparison {
  /// [body], built by [SyncBodyFormat.read] or received from a server, in
  /// the form in which two bodies of the same content are equal as
  /// canonical JSON: such a list in the order of its entries' IDs, such an
  /// ID replaced by one taken from the entry's content, such a member that
  /// holds nothing left out. The engine only
  /// compares the result, to see whether a record it meets for the first
  /// time is the one the phone already holds; it never sends or stores it.
  /// Pure, and total: a body the format cannot read is returned as given.
  Map<String, Object?> comparable(Map<String, Object?> body);
}

/// [body] in [format]'s comparable form ([SyncBodyComparison]); the body
/// itself for a format that names none.
Map<String, Object?> comparableBody<D>(
  SyncBodyFormat<D> format,
  Map<String, Object?> body,
) => switch (format) {
  final SyncBodyComparison comparison => comparison.comparable(body),
  _ => body,
};
