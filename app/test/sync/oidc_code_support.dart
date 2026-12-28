import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../../tool/sync_reference/reference_server.dart';
import 'sign_in_support.dart';

/// The nonce rule of sync protocol section 4.6, written out here a second
/// time from its text, so the app is not checked against itself.
String expectedNonce(String serverAddress, String verifier) => base64Url
    .encode(
      sha256.convert([
        ...ascii.encode('alkion-sync-oidc-code/1'),
        0x0a,
        ...ascii.encode(serverAddress),
        0x0a,
        ...ascii.encode(verifier),
      ]).bytes,
    )
    .replaceAll('=', '');

/// One request to the token or the revocation endpoint.
final class CodeRequest {
  CodeRequest(this.path, this.form, this.headers);
  final String path;
  final Map<String, String> form;
  final HttpHeaders headers;

  /// What was answered, once it was.
  int? status;
}

final class _SignIn {
  _SignIn(this.refresh);
  String refresh;
  String? before;

  /// Every refresh token it ever had.
  final all = <String>{};

  /// Its access tokens, each with the renewal it came from.
  final access = <String, int>{};
  int renewal = 0;

  /// The newest pair reached a sync route.
  bool used = false;
  bool ended = false;
}

/// A server whose sign-in is `oidc_code`, answering exactly the tables of
/// sync protocol section 4.6, and 404 `not_found` at both endpoints while it
/// does not list the method. Its [issuer] is asked in memory: no token of the
/// issuer exists outside. With a [sync] server it passes the sync calls of
/// signed-in phones on to it, so real cycles can run.
final class OidcCodeServer {
  OidcCodeServer._(this._server, this.issuer, this.path, this.sync);

  static Future<OidcCodeServer> start(
    FakeIssuer issuer, {
    String path = '',
    ReferenceServer? sync,
  }) async {
    final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final server = OidcCodeServer._(http, issuer, path, sync);
    http.listen((request) async {
      final call = '${request.method} ${request.uri.path}';
      server.log?.call('$call: asked');
      try {
        await server._handle(request);
        server.log?.call('$call: answered ${request.response.statusCode}');
      } on IOException {
        // A cancel or a dropped answer closed the client's socket.
        server.log?.call('$call: the client was gone');
      }
    });
    return server;
  }

  /// Gets a line for each call when it arrives and when it is answered.
  void Function(String)? log;

  final HttpServer _server;
  final FakeIssuer issuer;
  final String path;

  /// Replaced by a test that restores an older copy of the data.
  ReferenceServer? sync;

  /// Its own public address: the only input the nonce check takes for it.
  String get address => 'http://127.0.0.1:${_server.port}$path';
  Uri get tokenEndpoint => Uri.parse('$address/sign-in/token');
  Uri get revocationEndpoint => Uri.parse('$address/sign-in/revoke');

  String serverId = 'code-server';
  List<String> methods = ['oidc_code'];
  Map<String, Object?> oidc = {};
  Map<String, Object?> code = {};

  /// Replaces the next answers of the token endpoint.
  final tokenAnswers = <Future<void> Function(HttpRequest)>[];

  /// Runs before the answer of the revocation endpoint; false when it already
  /// answered.
  Future<bool> Function(HttpRequest)? onRevoke;

  /// Runs before the answer of the session call, for a token that opens it;
  /// false when it already answered.
  Future<bool> Function(HttpRequest)? onSession;

  /// Sees each push before it is checked; false when it already answered.
  Future<bool> Function(HttpRequest, List<int> body)? onPush;

  final requests = <CodeRequest>[];
  final sessions = <String?>[];

  /// The change IDs of every push received, refused ones included.
  final pushed = <List<String>>[];

  /// What it stored, by phone sign-in.
  final _signIns = <_SignIn>[];
  var _counter = 0;

  Iterable<CodeRequest> get tokenRequests =>
      requests.where((r) => r.path == '/sign-in/token');
  Iterable<CodeRequest> get revocations =>
      requests.where((r) => r.path == '/sign-in/revoke');
  int get living => _signIns.where((s) => !s.ended).length;

  /// Every access token is over; the sign-ins go on.
  void expireAccess() {
    for (final signIn in _signIns) {
      signIn.access.clear();
    }
  }

  void endAll() {
    for (final signIn in _signIns) {
      signIn.ended = true;
    }
  }

  Future<void> close() => _server.close(force: true);

  Map<String, Object?> discovery() => {
    'protocol': 'alkion-sync',
    'versions': [1],
    'api': {'1': 'alkion-sync/v1'},
    'server': {'id': serverId, 'name': 'Code server'},
    'sign_in': {
      'methods': methods,
      'oidc': {
        'issuer': issuer.issuer,
        'client_id': 'alkion',
        'scopes': ['openid', 'offline_access'],
        ...oidc,
      },
      'oidc_code': {
        'issuer': issuer.issuer,
        'client_id': 'alkion',
        'token_endpoint': 'sign-in/token',
        'revocation_endpoint': 'sign-in/revoke',
        ...code,
      }..removeWhere((_, value) => value == null),
    },
  };

  Future<void> _handle(HttpRequest request) async {
    final target = request.uri.path;
    if (!target.startsWith('$path/')) {
      return answerJson(request, 404, {'error': 'not_found'});
    }
    final call = target.substring(path.length);
    switch (call) {
      case '/.well-known/alkion-sync':
        return answerJson(request, 200, discovery());
      case '/sign-in/token' || '/sign-in/revoke':
        final body = await utf8.decodeStream(request);
        final fields = body.isEmpty
            ? const <String, List<String>>{}
            : Uri(query: body).queryParametersAll;
        final form = {for (final e in fields.entries) e.key: e.value.last};
        final received = CodeRequest(call, form, request.headers);
        requests.add(received);
        // A form, no field twice, at most 8 KiB, nothing in the headers.
        final wellFormed =
            request.method == 'POST' &&
            request.headers.contentType?.mimeType ==
                'application/x-www-form-urlencoded' &&
            request.headers.value('authorization') == null &&
            !request.uri.hasQuery &&
            body.length <= 8192 &&
            fields.values.every((v) => v.length == 1);
        await _signInCall(request, received, wellFormed: wellFormed);
        received.status = request.response.statusCode;
        return;
    }
    return _sync(request, call);
  }

  Future<void> _signInCall(
    HttpRequest request,
    CodeRequest received, {
    required bool wellFormed,
  }) async {
    if (!methods.contains('oidc_code')) {
      return answerJson(request, 404, {'error': 'not_found'});
    }
    if (!wellFormed) {
      return answerJson(request, 400, {'error': 'invalid_request'});
    }
    if (received.path == '/sign-in/revoke') {
      if (onRevoke != null && !await onRevoke!(request)) return;
      return revoke(request, received.form);
    }
    if (tokenAnswers.isNotEmpty) return tokenAnswers.removeAt(0)(request);
    final (status, answer) = token(received.form);
    return answerJson(request, status, answer);
  }

  Future<void> revoke(HttpRequest request, Map<String, String> form) {
    if (!_only(form, const {'token', 'client_id'})) {
      return answerJson(request, 400, {'error': 'invalid_request'});
    }
    for (final signIn in _signIns) {
      if (signIn.all.contains(form['token'])) signIn.ended = true;
    }
    return answerJson(request, 200, const <String, Object?>{});
  }

  static bool _only(Map<String, String> form, Set<String> fields) =>
      form.length == fields.length && form.keys.every(fields.contains);

  /// The exchange and the renewal.
  (int, Map<String, Object?>) token(Map<String, String> form) {
    switch (form['grant_type']) {
      case 'authorization_code':
        if (!_only(form, const {
          'grant_type',
          'code',
          'code_verifier',
          'client_id',
          'redirect_uri',
        })) {
          return (400, {'error': 'invalid_request'});
        }
        if (form['client_id'] != 'alkion') {
          return (401, {'error': 'invalid_client'});
        }
        final proof = issuer.redeem(form);
        if (proof == null ||
            proof.nonce != expectedNonce(address, form['code_verifier']!)) {
          return (400, {'error': 'invalid_grant'});
        }
        final signIn = _SignIn('dr-${++_counter}');
        signIn.all.add(signIn.refresh);
        _signIns.add(signIn);
        return (200, _pair(signIn));
      case 'refresh_token':
        if (!_only(form, const {'grant_type', 'refresh_token', 'client_id'})) {
          return (400, {'error': 'invalid_request'});
        }
        if (form['client_id'] != 'alkion') {
          return (401, {'error': 'invalid_client'});
        }
        final sent = form['refresh_token'];
        final signIn = _signIns
            .where((s) => !s.ended && s.all.contains(sent))
            .firstOrNull;
        if (signIn == null) return (400, {'error': 'invalid_grant'});
        if (sent == signIn.refresh) {
          signIn
            ..before = signIn.refresh
            ..refresh = 'dr-${++_counter}'
            ..renewal += 1
            ..used = false
            ..all.add('dr-$_counter');
        } else if (sent != signIn.before || signIn.used) {
          signIn.ended = true;
          return (400, {'error': 'invalid_grant'});
        }
        return (200, _pair(signIn));
    }
    return (400, {'error': 'unsupported_grant_type'});
  }

  Map<String, Object?> _pair(_SignIn signIn) {
    final access = 'da-${++_counter}';
    signIn.access[access] = signIn.renewal;
    return {
      'access_token': access,
      'token_type': 'Bearer',
      'expires_in': 3600,
      'refresh_token': signIn.refresh,
    };
  }

  bool _opens(String? bearer) {
    // At the old setting the issuer's own tokens open the sync.
    if (!methods.contains('oidc_code')) return issuer.access.contains(bearer);
    for (final signIn in _signIns) {
      final renewal = signIn.access[bearer];
      if (renewal == null || signIn.ended) continue;
      if (renewal == signIn.renewal) signIn.used = true;
      return true;
    }
    return false;
  }

  Future<void> _sync(HttpRequest request, String call) async {
    final header = request.headers.value('authorization');
    final bearer = header != null && header.startsWith('Bearer ')
        ? header.substring(7)
        : null;
    if (call == '/alkion-sync/v1/session') sessions.add(bearer);
    final body = await request.fold<List<int>>([], (all, c) => all..addAll(c));
    final isPush = call == '/alkion-sync/v1/push';
    if (isPush) {
      final changes = (jsonDecode(utf8.decode(body)) as Map)['changes'] as List;
      pushed.add([for (final c in changes) (c as Map)['change_id'] as String]);
    }
    if (isPush && onPush != null && !await onPush!(request, body)) return;
    if (!_opens(bearer)) {
      return answerJson(request, 401, {'error': 'unauthorized'});
    }
    if (call == '/alkion-sync/v1/session' &&
        onSession != null &&
        !await onSession!(request)) {
      return;
    }
    final to = sync;
    if (to == null) {
      return call == '/alkion-sync/v1/session'
          ? answerJson(request, 200, {
              'account': {'id': 'account-7f3c', 'name': 'Sam Example'},
              'collections': {
                'workouts': {'writable': true},
              },
              'limits': {
                'max_request_bytes': 1048576,
                'max_changes': 50,
                'max_change_bytes': 262144,
                'max_fetch': 200,
              },
              'epoch': 'e-1',
            })
          : answerJson(request, 404, {'error': 'not_found'});
    }
    final (status, answer) = await forward(request, call, body);
    request.response.statusCode = status;
    request.response.headers.contentType = ContentType.json;
    request.response.add(answer);
    await request.response.close();
  }

  Future<(int, List<int>)> forward(
    HttpRequest request,
    String call,
    List<int> body,
  ) async {
    final client = HttpClient();
    try {
      final out = await client.openUrl(
        request.method,
        Uri.parse(
          '${sync!.address}$call',
        ).replace(query: request.uri.hasQuery ? request.uri.query : null),
      );
      final epoch = request.headers.value('alkion-epoch');
      if (epoch != null) out.headers.set('alkion-epoch', epoch);
      out.contentLength = body.length;
      out.add(body);
      final response = await out.close();
      return (
        response.statusCode,
        await response.fold<List<int>>([], (all, c) => all..addAll(c)),
      );
    } finally {
      client.close(force: true);
    }
  }
}

Future<void> answerJson(
  HttpRequest request,
  int status,
  Object body, {
  Map<String, String> headers = const {},
}) async {
  request.response.statusCode = status;
  headers.forEach(request.response.headers.set);
  request.response.headers.set('cache-control', 'no-store');
  request.response.headers.contentType = ContentType.json;
  request.response.write(jsonEncode(body));
  await request.response.close();
}

/// The request arrived and was handled; its answer never leaves.
Future<void> dropAnswer(HttpRequest request) async {
  final socket = await request.response.detachSocket(writeHeaders: false);
  socket.destroy();
}
