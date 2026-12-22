// Flutter-free: dart: libraries only (sync engine plan E1).

import 'dart:typed_data';

import 'sync_storage.dart';

/// A record of a collection by its wire ID.
final class SyncRecordRef {
  const SyncRecordRef(this.collection, this.wireId);
  final SyncCollection collection;
  final String wireId;

  @override
  bool operator ==(Object other) =>
      other is SyncRecordRef &&
      other.collection == collection &&
      other.wireId == wireId;

  @override
  int get hashCode => Object.hash(collection, wireId);

  @override
  String toString() => '${collection.name}/$wireId';
}

/// A record in its envelope (sync protocol 6.1) as a server sent it.
final class SyncWireRecord {
  const SyncWireRecord({
    required this.collection,
    required this.id,
    required this.version,
    required this.deleted,
    required this.editedAt,
    required this.body,
    required this.envelope,
  });

  /// The collection's wire name; a later protocol may name one this app
  /// does not know.
  final String collection;
  final String id;
  final String version;
  final bool deleted;
  final String editedAt;
  final Map<String, Object?> body;

  /// The whole envelope as parsed, members this app does not know included.
  final Map<String, Object?> envelope;
}

final class SyncSessionLimits {
  const SyncSessionLimits({
    required this.maxRequestBytes,
    required this.maxChanges,
    required this.maxChangeBytes,
    required this.maxFetch,
  });
  final int maxRequestBytes;
  final int maxChanges;
  final int maxChangeBytes;
  final int maxFetch;
}

/// The session document (sync protocol 5) as the engine needs it.
final class SyncSessionInfo {
  const SyncSessionInfo({
    required this.accountId,
    required this.collections,
    required this.limits,
    required this.epoch,
  });
  final String accountId;

  /// Only the collections this account may use, each with its writable flag.
  final Map<SyncCollection, bool> collections;
  final SyncSessionLimits limits;
  final String epoch;
}

/// One result of a push (sync protocol 8.3).
final class SyncPushResult {
  const SyncPushResult({
    required this.changeId,
    required this.result,
    required this.record,
    required this.members,
  });
  final String changeId;

  /// `applied`, `merged`, `superseded` or `rejected`.
  final String result;

  /// The server's record after the change; null when it holds none.
  final SyncWireRecord? record;

  /// The whole result as parsed: `reason`, `detail`, `duplicate_of`,
  /// `missing` and anything a server adds.
  final Map<String, Object?> members;
}

final class SyncFeedPage {
  const SyncFeedPage({
    required this.records,
    required this.cursor,
    required this.more,
  });
  final List<SyncWireRecord> records;
  final String cursor;
  final bool more;
}

final class SyncListingEntry {
  const SyncListingEntry(this.id, this.version, {required this.deleted});
  final String id;
  final String version;
  final bool deleted;
}

final class SyncListingPage {
  const SyncListingPage(this.entries, this.nextPage);
  final List<SyncListingEntry> entries;
  final String? nextPage;
}

enum SyncApiFailureKind {
  /// No answer: offline, timed out or closed.
  unreachable,

  /// 429 or 5xx: retry later.
  retryLater,

  /// 401.
  unauthorized,

  /// 403 `forbidden`: this account is not allowed on this server.
  forbidden,

  /// 403 `account_unavailable`.
  accountUnavailable,

  /// 404 after discovery was read again.
  notFound,

  /// Discovery now names another server at this address.
  serverChanged,

  /// 409: the epoch changed; [SyncApiFailure.epoch] is the new one.
  epochMismatch,

  /// 410: the feed cursor can no longer be read.
  cursorExpired,

  /// 413: the request was over the limits.
  tooLarge,

  /// 400: the server read the request and calls it invalid. Final for that
  /// request; for a push of one change, for that change (protocol 8.5).
  invalidRequest,

  /// The server answered a 4xx the protocol gives no meaning. It rejects
  /// no change: a push of one change is held for the rest of the cycle and
  /// tried again in the next; any other request ends the cycle.
  refused,

  /// The request was not sent: the transport refused it before any I/O.
  /// It says nothing about any change: the cycle ends, nothing is marked.
  notSent,

  /// The answer was larger than this app reads in one piece.
  responseTooLarge,

  /// An answer that is not what the protocol defines.
  invalidResponse,
}

final class SyncApiFailure implements Exception {
  const SyncApiFailure(this.kind, {this.message, this.retryAfter, this.epoch});
  final SyncApiFailureKind kind;

  /// The server's text for the user, when it sent one.
  final String? message;
  final Duration? retryAfter;
  final String? epoch;

  @override
  String toString() => 'Sync API failure: ${kind.name}';
}

/// The five calls of the sync protocol (section 1) for one server and
/// account. The engine holds no network code: an adapter implements this.
/// Every call throws [SyncApiFailure] when it does not succeed.
abstract interface class SyncApi {
  /// The most bytes one request body may have on this transport.
  int get maxRequestBytes;

  Future<SyncSessionInfo> session();

  /// Sends [changes], each the exact stored bytes of one change, placed
  /// unchanged in the request. One result per change, in request order.
  Future<List<SyncPushResult>> push(String epoch, List<Uint8List> changes);
  Future<SyncFeedPage> feed(String epoch, {String? cursor, required int limit});
  Future<SyncListingPage> listing(
    String epoch,
    SyncCollection collection, {
    String? page,
    required int limit,
  });

  /// The records the server holds among [records]; the rest are missing.
  Future<List<SyncWireRecord>> fetch(String epoch, List<SyncRecordRef> records);

  /// Asked once per cycle after a 401: refreshes the sign-in. False when
  /// that is not possible or failed ("Sign in again").
  Future<bool> reauthorize();
}
