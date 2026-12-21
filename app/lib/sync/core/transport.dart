// Flutter-free: dart: libraries only.

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'server_address.dart';

enum SyncHttpFailureKind {
  offline,
  timeout,
  responseTooLarge,

  /// Refused before any I/O: the request's origin is not the server's.
  crossOrigin,

  /// Refused before any I/O: a bound, header or bearer the transport forbids.
  invalidRequest,
  closed,
}

final class SyncHttpFailure implements Exception {
  const SyncHttpFailure(this.kind);
  final SyncHttpFailureKind kind;

  @override
  String toString() => 'Sync HTTP failure: ${kind.name}';
}

enum SyncContentType {
  json('application/json; charset=utf-8'),
  form('application/x-www-form-urlencoded');

  const SyncContentType(this.header);
  final String header;
}

final class SyncHttpResponse {
  SyncHttpResponse({
    required this.statusCode,
    this.retryAfter,
    required List<int> body,
  }) : body = Uint8List.fromList(body).asUnmodifiableView();

  final int statusCode;

  /// The raw `Retry-After` header, the one response header kept.
  final String? retryAfter;
  final Uint8List body;

  @override
  String toString() => 'SyncHttpResponse($statusCode, body redacted)';
}

/// The foreground transport of one server (plan D4, sync protocol section
/// 4.5). It sends only to the server's own origin, so a bearer token never
/// leaves it; it follows no redirect (a 3xx comes back with an empty body),
/// keeps no cookies and never retries. Each request has a fresh client, a
/// response bound and an overall timeout. Construction performs no I/O.
final class SyncTransport {
  SyncTransport(this.server);

  final ServerAddress server;
  static const maxResponseLimit = 8 * 1024 * 1024;
  static const maxRequestBytes = 8 * 1024 * 1024;
  static const _reservedHeaders = {
    'authorization',
    'cookie',
    'host',
    'content-type',
    'content-length',
    'accept-encoding',
  };
  final _pending = <_Request>{};
  bool _closed = false;

  Future<SyncHttpResponse> get(
    Uri uri, {
    String? bearer,
    Map<String, String> headers = const {},
    required int maxResponseBytes,
    required Duration timeout,
  }) => _request(
    'GET',
    uri,
    bearer,
    headers,
    null,
    null,
    maxResponseBytes,
    timeout,
  );

  Future<SyncHttpResponse> post(
    Uri uri, {
    required List<int> body,
    required SyncContentType contentType,
    String? bearer,
    Map<String, String> headers = const {},
    required int maxResponseBytes,
    required Duration timeout,
  }) => _request(
    'POST',
    uri,
    bearer,
    headers,
    body,
    contentType,
    maxResponseBytes,
    timeout,
  );

  /// Fails every request still running; later requests fail as closed.
  Future<void> close() async {
    _closed = true;
    for (final pending in _pending.toList()) {
      pending.fail(SyncHttpFailureKind.closed);
    }
  }

  Future<SyncHttpResponse> _request(
    String method,
    Uri uri,
    String? bearer,
    Map<String, String> headers,
    List<int>? body,
    SyncContentType? contentType,
    int maxResponseBytes,
    Duration timeout,
  ) {
    if (_closed) {
      return Future.error(const SyncHttpFailure(SyncHttpFailureKind.closed));
    }
    if (!server.sameOrigin(uri)) {
      return Future.error(
        const SyncHttpFailure(SyncHttpFailureKind.crossOrigin),
      );
    }
    final names = headers.keys.map((name) => name.toLowerCase()).toSet();
    if (uri.userInfo.isNotEmpty ||
        uri.hasFragment ||
        maxResponseBytes < 1 ||
        maxResponseBytes > maxResponseLimit ||
        timeout <= Duration.zero ||
        (body != null && body.length > maxRequestBytes) ||
        (bearer != null && !_isHeaderToken(bearer)) ||
        names.length != headers.length ||
        names.any(_reservedHeaders.contains) ||
        headers.values.any((value) => value.contains(RegExp(r'[\r\n]')))) {
      return Future.error(
        const SyncHttpFailure(SyncHttpFailureKind.invalidRequest),
      );
    }
    final client = HttpClient()
      ..autoUncompress = false
      ..connectionTimeout = timeout
      ..maxConnectionsPerHost = 1
      ..userAgent = null
      // Credentials never go through an environment proxy.
      ..findProxy = ((_) => 'DIRECT');
    final pending = _Request(client);
    _pending.add(pending);
    pending.timer = Timer(
      timeout,
      () => pending.fail(SyncHttpFailureKind.timeout),
    );
    unawaited(
      _read(
        pending,
        method,
        uri,
        {
          ...headers,
          HttpHeaders.acceptHeader: 'application/json',
          HttpHeaders.acceptEncodingHeader: 'identity',
          if (bearer != null) HttpHeaders.authorizationHeader: 'Bearer $bearer',
        },
        body,
        contentType,
        maxResponseBytes,
      ),
    );
    return pending.result.future.whenComplete(() => _pending.remove(pending));
  }

  static bool _isHeaderToken(String value) =>
      value.isNotEmpty &&
      value.length <= 8192 &&
      value.codeUnits.every((c) => c > 32 && c < 127);

  Future<void> _read(
    _Request pending,
    String method,
    Uri uri,
    Map<String, String> headers,
    List<int>? body,
    SyncContentType? contentType,
    int limit,
  ) async {
    try {
      final request = await pending.client.openUrl(method, uri);
      pending.request = request;
      if (pending.done) {
        request.abort();
        return;
      }
      request
        ..followRedirects = false
        ..maxRedirects = 0;
      for (final entry in headers.entries) {
        request.headers.set(entry.key, entry.value);
      }
      if (body != null) {
        request.headers.set(HttpHeaders.contentTypeHeader, contentType!.header);
        request.contentLength = body.length;
        request.add(body);
      }
      final response = await request.close();
      if (pending.done) return;
      final retryAfter = response.headers[HttpHeaders.retryAfterHeader]?.join(
        ',',
      );
      if (response.statusCode >= 300 && response.statusCode < 400) {
        pending.succeed(
          SyncHttpResponse(statusCode: response.statusCode, body: const []),
        );
        return;
      }
      if (response.contentLength > limit) {
        pending.fail(SyncHttpFailureKind.responseTooLarge);
        return;
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response) {
        if (pending.done) return;
        if (chunk.length > limit - bytes.length) {
          pending.fail(SyncHttpFailureKind.responseTooLarge);
          return;
        }
        bytes.add(chunk);
      }
      pending.succeed(
        SyncHttpResponse(
          statusCode: response.statusCode,
          retryAfter: retryAfter,
          body: bytes.takeBytes(),
        ),
      );
    } on TimeoutException {
      pending.fail(SyncHttpFailureKind.timeout);
    } on SocketException {
      pending.fail(SyncHttpFailureKind.offline);
    } on HandshakeException {
      pending.fail(SyncHttpFailureKind.offline);
    } catch (_) {
      // Native messages can hold URLs, headers or response fragments.
      pending.fail(SyncHttpFailureKind.offline);
    }
  }
}

final class _Request {
  _Request(this.client);

  final HttpClient client;
  final result = Completer<SyncHttpResponse>();
  HttpClientRequest? request;
  Timer? timer;
  bool get done => result.isCompleted;

  void fail(SyncHttpFailureKind kind) {
    if (done) return;
    result.completeError(SyncHttpFailure(kind));
    _release();
  }

  void succeed(SyncHttpResponse response) {
    if (done) return;
    result.complete(response);
    _release();
  }

  void _release() {
    timer?.cancel();
    request?.abort();
    client.close(force: true);
  }
}
