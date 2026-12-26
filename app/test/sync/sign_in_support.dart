import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:alkion/sync/signin/browser_port.dart';
import 'package:alkion/sync/core/secret_store.dart';
import 'package:alkion/sync/core/sign_in_steps.dart';
import 'package:crypto/crypto.dart';

/// One request a fake server received: never logged, only compared.
final class Received {
  Received(this.method, this.path, this.authorization, this.form);
  final String method;
  final String path;
  final String? authorization;
  final Map<String, String> form;
}

String s256(String verifier) => base64Url
    .encode(sha256.convert(ascii.encode(verifier)).bytes)
    .replaceAll('=', '');

/// A [Uri] body is a redirect to it.
Future<void> _send(HttpRequest request, int status, Object? body) async {
  request.response.statusCode = status;
  if (body is Uri) {
    request.response.headers.set(HttpHeaders.locationHeader, '$body');
  } else if (body != null) {
    request.response.headers.contentType = ContentType.json;
    request.response.write(jsonEncode(body));
  }
  await request.response.close();
}

/// A sync server for the cases the reference server lacks: any `steps`
/// script, refresh tokens, revocation, session errors, and an `oidc` entry.
/// [challenge] answers each challenge request with a status and a body; it
/// may call [issueCode].
final class FakeSyncServer {
  FakeSyncServer._(this._server);

  static Future<FakeSyncServer> start({
    String serverId = 'fake-server',
    List<String> methods = const ['steps'],
    Map<String, Object?>? oidc,
    Map<String, Object?>? oidcCode,
    int? port,
  }) async {
    final http = await HttpServer.bind(InternetAddress.loopbackIPv4, port ?? 0);
    final server = FakeSyncServer._(http)
      ..serverId = serverId
      ..methods = methods
      ..oidc = oidc
      ..oidcCode = oidcCode;
    http.listen(server._handle);
    return server;
  }

  final HttpServer _server;
  late String serverId;
  late List<String> methods;
  Map<String, Object?>? oidc, oidcCode;
  (int, Object?) Function(Map<String, String> form)? challenge;

  /// Replaces the session answer; null keeps the bearer check.
  (int, Object?)? Function(String? bearer)? session;

  /// Holds a call open until the test completes it.
  Completer<void>? gateDiscovery, gateToken, gateSession;

  final received = <Received>[];
  final _codes = <String, String>{};
  final access = <String>{};
  final refresh = <String>{};
  var _counter = 0;

  /// Tells this server's tokens apart from another's.
  String tokenPrefix = '';
  String accountId = 'account-7f3c';
  String accountName = 'Sam Example';
  int expiresIn = 3600;

  int get port => _server.port;
  String get address => 'http://127.0.0.1:$port';
  Iterable<Received> calls(String path) =>
      received.where((r) => r.path == path);

  String issueCode(Map<String, String> form) {
    final code = 'code-${++_counter}';
    _codes[code] = form['code_challenge']!;
    return code;
  }

  /// Forgets every token: they are revoked.
  void revokeAll() {
    access.clear();
    refresh.clear();
  }

  Future<void> close() => _server.close(force: true);

  Future<void> _handle(HttpRequest request) async {
    final body = await utf8.decodeStream(request);
    final form = request.method == 'POST'
        ? Uri.splitQueryString(body)
        : const <String, String>{};
    final path = request.uri.path;
    received.add(
      Received(
        request.method,
        path,
        request.headers.value(HttpHeaders.authorizationHeader),
        form,
      ),
    );
    try {
      switch (path) {
        case '/.well-known/alkion-sync':
          await gateDiscovery?.future;
          return _send(request, 200, {
            'protocol': 'alkion-sync',
            'versions': [1],
            'api': {'1': 'alkion-sync/v1'},
            'server': {'id': serverId, 'name': 'Fake server'},
            'sign_in': {
              'methods': methods,
              if (methods.contains('steps'))
                'steps': {
                  'challenge_endpoint': 'sign-in/challenge',
                  'token_endpoint': 'sign-in/token',
                  'client_id': 'alkion',
                },
              'oidc': ?oidc,
              'oidc_code': ?oidcCode,
            },
          });
        case '/sign-in/challenge':
          final (status, answer) = challenge!(form);
          return _send(request, status, answer);
        case '/sign-in/token':
          await gateToken?.future;
          final (status, answer) = _token(form);
          return _send(request, status, answer);
        case '/alkion-sync/v1/session':
          await gateSession?.future;
          final header = request.headers.value(HttpHeaders.authorizationHeader);
          final bearer = header != null && header.startsWith('Bearer ')
              ? header.substring(7)
              : null;
          final override = session?.call(bearer);
          if (override != null) {
            return _send(request, override.$1, override.$2);
          }
          if (!methods.contains('none') && !access.contains(bearer)) {
            return _send(request, 401, {'error': 'unauthorized'});
          }
          return _send(request, 200, sessionBody());
      }
      return _send(request, 404, {'error': 'not_found'});
    } on IOException {
      // A cancel closed the client socket.
    }
  }

  Map<String, Object?> sessionBody() => {
    'account': {'id': accountId, 'name': accountName},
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
  };

  (int, Object?) _token(Map<String, String> form) {
    if (form['grant_type'] == 'authorization_code') {
      final challenge = _codes.remove(form['code']);
      final verifier = form['code_verifier'];
      if (challenge == null ||
          verifier == null ||
          s256(verifier) != challenge) {
        return (400, {'error': 'invalid_grant'});
      }
    } else if (form['grant_type'] == 'refresh_token') {
      if (!refresh.remove(form['refresh_token'])) {
        return (400, {'error': 'invalid_grant'});
      }
    } else {
      return (400, {'error': 'unsupported_grant_type'});
    }
    final n = ++_counter;
    access.add('${tokenPrefix}at-$n');
    refresh.add('${tokenPrefix}rt-$n');
    return (
      200,
      {
        'access_token': '${tokenPrefix}at-$n',
        'token_type': 'Bearer',
        'expires_in': expiresIn,
        'refresh_token': '${tokenPrefix}rt-$n',
      },
    );
  }
}

/// A 403 `insufficient_authorization` body asking for [step].
Map<String, Object?> stepBody(String session, Map<String, Object?> step) => {
  'error': 'insufficient_authorization',
  'auth_session': session,
  'step': step,
};

/// An OIDC issuer: metadata, and a token endpoint that checks PKCE and the
/// redirect address. [authorize] is what the fake browser calls.
final class FakeIssuer {
  FakeIssuer._(this._server);

  static Future<FakeIssuer> start() async {
    final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final issuer = FakeIssuer._(http);
    http.listen(issuer._handle);
    return issuer;
  }

  final HttpServer _server;
  final received = <Received>[];
  final _codes = <String, (String, String, String?)>{};
  final access = <String>{};
  final refresh = <String>{};
  var _counter = 0;
  String? issuerOverride;

  /// Replace members of the metadata; a null value removes one.
  Map<String, Object?> metadataOverride = {};

  /// Answers the authorization endpoint, which is not found without it.
  Future<void> Function(HttpRequest)? page;

  String get issuer => 'http://127.0.0.1:${_server.port}';
  Uri get tokenEndpoint => Uri.parse('$issuer/token');

  Future<void> close() => _server.close(force: true);

  /// What the authorization endpoint does after the user signed in.
  Uri authorize(Uri request) {
    final q = request.queryParameters;
    final code = 'oidc-code-${++_counter}';
    _codes[code] = (q['code_challenge']!, q['redirect_uri']!, q['nonce']);
    return Uri.parse(
      q['redirect_uri']!,
    ).replace(queryParameters: {'code': code, 'state': q['state']!});
  }

  /// Exchanges a code once, as its token endpoint does: null when it does not
  /// fit, else what the ID token would carry.
  ({String? nonce})? redeem(Map<String, String> form) {
    final entry = _codes[form['code']];
    if (entry == null ||
        s256(form['code_verifier'] ?? '') != entry.$1 ||
        form['redirect_uri'] != entry.$2 ||
        form['client_id'] != 'alkion') {
      return null;
    }
    _codes.remove(form['code']);
    return (nonce: entry.$3);
  }

  Future<void> _handle(HttpRequest request) async {
    final body = await utf8.decodeStream(request);
    final form = request.method == 'POST'
        ? Uri.splitQueryString(body)
        : const <String, String>{};
    received.add(
      Received(
        request.method,
        request.uri.path,
        request.headers.value(HttpHeaders.authorizationHeader),
        form,
      ),
    );
    switch (request.uri.path) {
      case '/.well-known/openid-configuration':
        return _send(
          request,
          200,
          <String, Object?>{
            'issuer': issuerOverride ?? issuer,
            'authorization_endpoint': '$issuer/authorize',
            'token_endpoint': '$issuer/token',
            'jwks_uri': '$issuer/jwks',
            'response_types_supported': ['code'],
            'subject_types_supported': ['public'],
            'id_token_signing_alg_values_supported': ['RS256'],
            'code_challenge_methods_supported': ['S256'],
            ...metadataOverride,
          }..removeWhere((_, value) => value == null),
        );
      case '/authorize' when page != null:
        return page!(request);
      case '/token':
        if (form['grant_type'] == 'authorization_code') {
          if (redeem(form) == null) {
            return _send(request, 400, {'error': 'invalid_grant'});
          }
        } else if (!refresh.remove(form['refresh_token'])) {
          return _send(request, 400, {'error': 'invalid_grant'});
        }
        final n = ++_counter;
        access.add('oidc-at-$n');
        refresh.add('oidc-rt-$n');
        return _send(request, 200, {
          'access_token': 'oidc-at-$n',
          'token_type': 'Bearer',
          'expires_in': 300,
          'refresh_token': 'oidc-rt-$n',
          'id_token': 'unused',
        });
    }
    return _send(request, 404, {'error': 'not_found'});
  }
}

/// The system browser and the in-app screens, played by the test.
final class FakeBrowser implements AnimusBrowserPort {
  FakeBrowser(this.onAuthorize);

  final Future<Uri?> Function(Uri authorizationUri, Uri redirect, bool native)
  onAuthorize;
  final calls = <(Uri, bool)>[];
  var cancelled = 0;

  @override
  Future<Uri?> authorize({
    required Uri authorizationUri,
    required Uri redirectUri,
    bool native = false,
  }) {
    calls.add((authorizationUri, native));
    return onAuthorize(authorizationUri, redirectUri, native);
  }

  @override
  bool get authorizePending => false;
  @override
  bool get windowElapsed => false;
  @override
  Future<void> cancel() async => cancelled++;
  @override
  Future<void> close() async {}
}

/// Answers each step with the next function of [script]; records the steps.
final class ScriptedPresenter implements SignInPresenter {
  ScriptedPresenter(this.script);
  final List<FutureOr<SignInAnswer> Function(SignInStep)> script;
  final steps = <SignInStep>[];

  @override
  Future<SignInAnswer> ask(SignInStep step) async {
    steps.add(step);
    return script[steps.length - 1](step);
  }
}

/// The OS secret store, in memory, with every operation counted.
final class MemorySecretStore implements SyncSecretStore {
  final values = <String, String>{};
  final writes = <String>[];
  final deletes = <String>[];

  /// Holds the next writes until completed; [writePending] says one waits.
  Completer<void>? gateWrite;
  var writePending = false;

  /// Refuses the next write, once, as the OS store would.
  var failNextWrite = false;

  /// Holds the next deletes until completed.
  Completer<void>? gateDelete;

  /// Refuses the next delete, once.
  var failNextDelete = false;

  @override
  Future<String?> read(SyncSecretKey key) async => values[key.storageKey];

  @override
  Future<void> write(SyncSecretKey key, String value) async {
    final gate = gateWrite;
    if (gate != null) {
      writePending = true;
      await gate.future;
      writePending = false;
    }
    if (failNextWrite) {
      failNextWrite = false;
      throw const SyncSecretStoreUnavailable();
    }
    writes.add(key.storageKey);
    values[key.storageKey] = value;
  }

  @override
  Future<void> delete(SyncSecretKey key) async {
    await gateDelete?.future;
    if (failNextDelete) {
      failNextDelete = false;
      throw const SyncSecretStoreUnavailable();
    }
    deletes.add(key.storageKey);
    values.remove(key.storageKey);
  }
}
