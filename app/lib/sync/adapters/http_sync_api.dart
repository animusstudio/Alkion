import 'dart:convert';
import 'dart:typed_data';

import '../core/discovery.dart';
import '../core/json_fields.dart';
import '../core/server_identity.dart';
import '../core/session.dart' as core;
import '../core/transport.dart';
import '../engine/sync_api.dart';
import '../engine/sync_storage.dart';

/// Where the access token of a cycle comes from. The connection owns the
/// tokens and their refresh; the engine only asks.
abstract interface class SyncAuthorization {
  /// The token to send, or null for a server without sign-in.
  Future<String?> accessToken();

  /// Refreshes the token after a 401. False when there is nothing to
  /// refresh with or the refresh failed.
  Future<bool> refresh();
}

/// A server whose only sign-in method is `none`: no token is ever sent.
final class NoSyncAuthorization implements SyncAuthorization {
  const NoSyncAuthorization();

  @override
  Future<String?> accessToken() async => null;

  @override
  Future<bool> refresh() async => false;
}

/// The engine's calls (sync protocol sections 5 and 8 to 10) over the
/// connection's one transport, which sends only to the server's own origin
/// and follows no redirect. Construction performs no I/O. Discovery is read
/// before the first call and again after a 404; a server that then names
/// another identity gets no token and no data.
final class HttpSyncApi implements SyncApi {
  HttpSyncApi({
    required this.transport,
    required this.identity,
    this.authorization = const NoSyncAuthorization(),
  }) {
    if (transport.server != identity.address) {
      throw ArgumentError('A transport of another server');
    }
  }

  final SyncTransport transport;
  final ServerIdentity identity;
  final SyncAuthorization authorization;
  Discovery? _discovery;

  static const _timeout = Duration(seconds: 30);
  static final _recordId = RegExp(r'^[A-Za-z0-9._~-]{1,64}$');
  static final _epoch = RegExp(r'^[!-~]{1,64}$');

  @override
  int get maxRequestBytes => SyncTransport.maxRequestBytes;

  Future<Discovery> _discover({bool again = false}) async {
    final known = _discovery;
    if (known != null && !again) return known;
    final Discovery found;
    try {
      found = await Discovery.fetch(transport);
    } on DiscoveryFailure catch (failure) {
      throw SyncApiFailure(switch (failure.kind) {
        DiscoveryFailureKind.unreachable => SyncApiFailureKind.unreachable,
        DiscoveryFailureKind.unavailable => SyncApiFailureKind.retryLater,
        _ => SyncApiFailureKind.notFound,
      });
    }
    if (found.identity != identity) {
      throw const SyncApiFailure(SyncApiFailureKind.serverChanged);
    }
    return _discovery = found;
  }

  /// Runs [call]; a 404 reads discovery again once (protocol 12).
  Future<T> _withDiscovery<T>(Future<T> Function(Discovery) call) async {
    var again = false;
    while (true) {
      final discovery = await _discover(again: again);
      try {
        return await call(discovery);
      } on SyncApiFailure catch (failure) {
        if (failure.kind != SyncApiFailureKind.notFound || again) rethrow;
        again = true;
      }
    }
  }

  @override
  Future<SyncSessionInfo> session() => _withDiscovery((discovery) async {
    final core.SyncSession session;
    try {
      session = await core.SyncSession.fetch(
        transport,
        discovery,
        accessToken: await authorization.accessToken(),
      );
    } on core.SessionFailure catch (failure) {
      throw SyncApiFailure(
        switch (failure.kind) {
          core.SessionFailureKind.signInAgain =>
            SyncApiFailureKind.unauthorized,
          core.SessionFailureKind.forbidden => SyncApiFailureKind.forbidden,
          core.SessionFailureKind.accountUnavailable =>
            SyncApiFailureKind.accountUnavailable,
          core.SessionFailureKind.notFound => SyncApiFailureKind.notFound,
          core.SessionFailureKind.retryLater => SyncApiFailureKind.retryLater,
          core.SessionFailureKind.unreachable => SyncApiFailureKind.unreachable,
          core.SessionFailureKind.invalid => SyncApiFailureKind.invalidResponse,
        },
        message: failure.message,
        retryAfter: failure.retryAfter,
      );
    }
    return SyncSessionInfo(
      accountId: session.account.id,
      collections: {
        for (final entry in session.collections.entries)
          SyncCollection.values.byName(entry.key.name): entry.value,
      },
      limits: SyncSessionLimits(
        maxRequestBytes: session.limits.maxRequestBytes,
        maxChanges: session.limits.maxChanges,
        maxChangeBytes: session.limits.maxChangeBytes,
        maxFetch: session.limits.maxFetch,
      ),
      epoch: session.epoch,
    );
  });

  @override
  Future<bool> reauthorize() => authorization.refresh();

  /// One data call: the epoch header, the bearer token, and the protocol's
  /// error table (section 12) for anything but 200.
  Future<Map<String, Object?>> _data(
    String call,
    String epoch, {
    Map<String, String>? query,
    List<int>? body,
  }) => _withDiscovery((discovery) async {
    var uri = Uri.parse('${discovery.apiBase}/$call');
    if (query != null) uri = uri.replace(queryParameters: query);
    final token = await authorization.accessToken();
    final headers = {'Alkion-Epoch': epoch};
    final SyncHttpResponse response;
    try {
      response = body == null
          ? await transport.get(
              uri,
              bearer: token,
              headers: headers,
              maxResponseBytes: SyncTransport.maxResponseLimit,
              timeout: _timeout,
            )
          : await transport.post(
              uri,
              body: body,
              contentType: SyncContentType.json,
              bearer: token,
              headers: headers,
              maxResponseBytes: SyncTransport.maxResponseLimit,
              timeout: _timeout,
            );
    } on SyncHttpFailure catch (failure) {
      throw SyncApiFailure(switch (failure.kind) {
        SyncHttpFailureKind.offline ||
        SyncHttpFailureKind.timeout ||
        SyncHttpFailureKind.closed => SyncApiFailureKind.unreachable,
        SyncHttpFailureKind.responseTooLarge =>
          SyncApiFailureKind.responseTooLarge,
        // Refused before any I/O: not the server's word on the request.
        _ => SyncApiFailureKind.notSent,
      });
    }
    final status = response.statusCode;
    if (status == 200) {
      try {
        return decodeSyncObject(response.body);
      } on FormatException {
        throw const SyncApiFailure(SyncApiFailureKind.invalidResponse);
      }
    }
    final error = _errorDocument(response.body);
    final code = error?['error'];
    final message = error?['message'] as String?;
    if (status == 429 || (status >= 500 && status <= 599)) {
      final seconds =
          error?['retry_after'] as int? ??
          (RegExp(r'^[0-9]{1,9}$').hasMatch(response.retryAfter ?? '')
              ? int.parse(response.retryAfter!)
              : null);
      throw SyncApiFailure(
        SyncApiFailureKind.retryLater,
        message: message,
        retryAfter: seconds == null
            ? null
            : Duration(
                seconds: seconds > core.SyncSession.maxRetrySeconds
                    ? core.SyncSession.maxRetrySeconds
                    : seconds,
              ),
      );
    }
    throw SyncApiFailure(
      switch (status) {
        401 => SyncApiFailureKind.unauthorized,
        403 =>
          code == 'account_unavailable'
              ? SyncApiFailureKind.accountUnavailable
              : SyncApiFailureKind.forbidden,
        404 => SyncApiFailureKind.notFound,
        409 when code == 'epoch_mismatch' => SyncApiFailureKind.epochMismatch,
        410 => SyncApiFailureKind.cursorExpired,
        413 => SyncApiFailureKind.tooLarge,
        400 => SyncApiFailureKind.invalidRequest,
        >= 400 && < 500 => SyncApiFailureKind.refused,
        _ => SyncApiFailureKind.invalidResponse,
      },
      message: message,
      epoch: error?['epoch'] as String?,
    );
  });

  /// The error shape of `error.schema.json`, or null when the body is not
  /// one. An `epoch_mismatch` without a valid epoch is not one.
  static Map<String, Object?>? _errorDocument(List<int> body) {
    try {
      final json = decodeSyncObject(body);
      final code = json['error'];
      final message = json['message'];
      final retryAfter = json['retry_after'];
      final epoch = json['epoch'];
      if (code is! String ||
          (message != null && (message is! String || message.length > 1000)) ||
          (retryAfter != null &&
              (retryAfter is! int ||
                  retryAfter < 0 ||
                  retryAfter > 999999999)) ||
          (epoch != null && (epoch is! String || !_epoch.hasMatch(epoch))) ||
          (code == 'epoch_mismatch' && epoch == null)) {
        return null;
      }
      return json;
    } on FormatException {
      return null;
    }
  }

  static T _parsed<T>(T Function() parse) {
    try {
      return parse();
    } on FormatException {
      throw const SyncApiFailure(SyncApiFailureKind.invalidResponse);
    }
  }

  /// A record envelope (`record.schema.json`). The edit time stays text:
  /// the body format checks it where it uses it.
  static SyncWireRecord _record(Object? value) {
    final json = jsonObject(value);
    final id = jsonString(json, 'id', maxLength: 64);
    if (!_recordId.hasMatch(id)) throw const FormatException('Invalid ID');
    return SyncWireRecord(
      collection: jsonString(json, 'collection', maxLength: 64),
      id: id,
      version: jsonString(json, 'version', maxLength: 256),
      deleted: jsonBool(json, 'deleted'),
      editedAt: jsonString(json, 'edited_at', maxLength: 64),
      body: jsonObject(json['body']),
      envelope: json,
    );
  }

  @override
  Future<List<SyncPushResult>> push(
    String epoch,
    List<Uint8List> changes,
  ) async {
    // Each change's stored bytes go into the request unchanged (8.2).
    final body = BytesBuilder(copy: false)..add(utf8.encode('{"changes":['));
    for (var i = 0; i < changes.length; i++) {
      if (i > 0) body.addByte(0x2c);
      body.add(changes[i]);
    }
    body.add(utf8.encode(']}'));
    final json = await _data('push', epoch, body: body.takeBytes());
    return _parsed(
      () => [
        for (final entry in jsonList(json, 'results'))
          () {
            final result = jsonObject(entry);
            final record = result['record'];
            return SyncPushResult(
              changeId: jsonString(result, 'change_id', maxLength: 64),
              result: jsonString(result, 'result', maxLength: 64),
              record: record == null ? null : _record(record),
              members: result,
            );
          }(),
      ],
    );
  }

  @override
  Future<SyncFeedPage> feed(
    String epoch, {
    String? cursor,
    required int limit,
  }) async {
    final json = await _data(
      'feed',
      epoch,
      query: {'limit': '$limit', 'cursor': ?cursor},
    );
    return _parsed(
      () => SyncFeedPage(
        records: [
          for (final record in jsonList(json, 'records')) _record(record),
        ],
        cursor: jsonString(json, 'cursor', maxLength: 4096),
        more: jsonBool(json, 'more'),
      ),
    );
  }

  @override
  Future<SyncListingPage> listing(
    String epoch,
    SyncCollection collection, {
    String? page,
    required int limit,
  }) async {
    final json = await _data(
      'listing',
      epoch,
      query: {'collection': collection.name, 'limit': '$limit', 'page': ?page},
    );
    return _parsed(() {
      final next = json['next_page'];
      if (next != null && (next is! String || next.isEmpty)) {
        throw const FormatException('Invalid page token');
      }
      return SyncListingPage([
        for (final value in jsonList(json, 'entries'))
          () {
            final entry = jsonObject(value);
            final id = jsonString(entry, 'id', maxLength: 64);
            if (!_recordId.hasMatch(id)) {
              throw const FormatException('Invalid ID');
            }
            return SyncListingEntry(
              id,
              jsonString(entry, 'version', maxLength: 256),
              deleted: jsonBool(entry, 'deleted'),
            );
          }(),
      ], next as String?);
    });
  }

  @override
  Future<List<SyncWireRecord>> fetch(
    String epoch,
    List<SyncRecordRef> records,
  ) async {
    final json = await _data(
      'fetch',
      epoch,
      body: utf8.encode(
        jsonEncode({
          'records': [
            for (final ref in records)
              {'collection': ref.collection.name, 'id': ref.wireId},
          ],
        }),
      ),
    );
    return _parsed(
      () => [for (final record in jsonList(json, 'records')) _record(record)],
    );
  }
}
