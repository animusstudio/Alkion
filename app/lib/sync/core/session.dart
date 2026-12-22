// Flutter-free: dart: libraries only.

import 'discovery.dart';
import 'json_fields.dart';
import 'transport.dart';

enum SyncCollection { exercises, splits, workouts, bodyweight, goals, settings }

final class SyncAccount {
  const SyncAccount({required this.id, required this.name});

  /// Stable for the account; `default` on most servers without sign-in.
  final String id;

  /// May be empty.
  final String name;
}

final class SyncLimits {
  const SyncLimits({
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

enum SessionFailureKind {
  /// 401: the token is missing, expired or revoked ("Sign in again").
  signInAgain,

  /// 403 `forbidden`: this account is not allowed on this server.
  forbidden,

  /// 403 `account_unavailable`: the server has no single data set for it.
  accountUnavailable,

  /// 404: the API path or version is unknown; read discovery again.
  notFound,

  /// 429 or 5xx, `unavailable` included: try again later.
  retryLater,

  /// No answer: offline, timed out, or the transport was closed.
  unreachable,

  /// A redirect, another status, or a session document that is invalid.
  invalid,
}

final class SessionFailure implements Exception {
  const SessionFailure(this.kind, {this.message, this.retryAfter});
  final SessionFailureKind kind;

  /// The server's text for the user, from a valid error document.
  final String? message;

  /// From `retry_after` or the `Retry-After` header (seconds only).
  final Duration? retryAfter;

  @override
  String toString() => 'Sync session failure: ${kind.name}';
}

/// The authenticated session document (sync protocol section 5), checked
/// against `session.schema.json`.
final class SyncSession {
  const SyncSession({
    required this.account,
    required this.collections,
    required this.limits,
    required this.epoch,
  });

  static const maxBytes = 64 * 1024;
  static const timeout = Duration(seconds: 15);

  /// The longest wait between retries (sync protocol section 12).
  static const maxRetrySeconds = 15 * 60;
  static final _epoch = RegExp(r'^[!-~]{1,64}$');

  final SyncAccount account;

  /// Only the collections this account may use, each with its writable flag.
  /// A read-only collection is downloaded but not sent.
  final Map<SyncCollection, bool> collections;
  final SyncLimits limits;
  final String epoch;

  /// `GET <api base>/session`. A `none` server gets no [accessToken] and so
  /// no `Authorization` header.
  static Future<SyncSession> fetch(
    SyncTransport transport,
    Discovery discovery, {
    String? accessToken,
  }) async {
    if (transport.server != discovery.address) {
      throw ArgumentError('Discovery of another server');
    }
    final SyncHttpResponse response;
    try {
      response = await transport.get(
        Uri.parse('${discovery.apiBase}/session'),
        bearer: accessToken,
        maxResponseBytes: maxBytes,
        timeout: timeout,
      );
    } on SyncHttpFailure catch (failure) {
      throw SessionFailure(switch (failure.kind) {
        SyncHttpFailureKind.offline ||
        SyncHttpFailureKind.timeout ||
        SyncHttpFailureKind.closed => SessionFailureKind.unreachable,
        _ => SessionFailureKind.invalid,
      });
    }
    final status = response.statusCode;
    if (status == 200) {
      try {
        return parse(response.body);
      } on FormatException {
        throw const SessionFailure(SessionFailureKind.invalid);
      }
    }
    final error = _errorDocument(response.body);
    final message = error?['message'] as String?;
    final code = error?['error'];
    if (status == 401) {
      throw SessionFailure(SessionFailureKind.signInAgain, message: message);
    }
    if (status == 403) {
      throw SessionFailure(
        code == 'account_unavailable'
            ? SessionFailureKind.accountUnavailable
            : SessionFailureKind.forbidden,
        message: message,
      );
    }
    if (status == 404) {
      throw SessionFailure(SessionFailureKind.notFound, message: message);
    }
    if (status == 429 || (status >= 500 && status <= 599)) {
      final seconds =
          error?['retry_after'] as int? ??
          (RegExp(r'^[0-9]{1,9}$').hasMatch(response.retryAfter ?? '')
              ? int.parse(response.retryAfter!)
              : null);
      throw SessionFailure(
        SessionFailureKind.retryLater,
        message: message,
        retryAfter: seconds == null
            ? null
            : Duration(
                seconds: seconds > maxRetrySeconds ? maxRetrySeconds : seconds,
              ),
      );
    }
    throw SessionFailure(SessionFailureKind.invalid, message: message);
  }

  static SyncSession parse(List<int> bytes) {
    final json = decodeSyncObject(bytes);
    final account = jsonObject(json['account']);
    final collections = <SyncCollection, bool>{};
    for (final entry in jsonObject(json['collections']).entries) {
      final collection = SyncCollection.values
          .where((c) => c.name == entry.key)
          .firstOrNull;
      // A collection a newer protocol adds stays unknown here (section 2).
      if (collection == null) continue;
      collections[collection] = jsonBool(jsonObject(entry.value), 'writable');
    }
    final limits = jsonObject(json['limits']);
    final epoch = json['epoch'];
    if (epoch is! String || !_epoch.hasMatch(epoch)) {
      throw const FormatException('Invalid epoch');
    }
    return SyncSession(
      account: SyncAccount(
        id: jsonString(account, 'id', maxLength: 256),
        name: jsonString(account, 'name', minLength: 0, maxLength: 200),
      ),
      collections: Map.unmodifiable(collections),
      limits: SyncLimits(
        maxRequestBytes: jsonInt(limits, 'max_request_bytes', min: 65536),
        maxChanges: jsonInt(limits, 'max_changes', min: 1),
        maxChangeBytes: jsonInt(limits, 'max_change_bytes', min: 16384),
        maxFetch: jsonInt(limits, 'max_fetch', min: 1),
      ),
      epoch: epoch,
    );
  }

  /// The error shape of `error.schema.json`, or null when the body is not one.
  static Map<String, Object?>? _errorDocument(List<int> body) {
    try {
      final json = decodeSyncObject(body);
      final code = json['error'];
      final message = json['message'];
      final retryAfter = json['retry_after'];
      final epoch = json['epoch'];
      if (code is! String ||
          !RegExp(r'^[a-z][a-z0-9_]{0,63}$').hasMatch(code) ||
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
}
