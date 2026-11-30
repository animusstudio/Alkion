// Qualification probe for the in-app Animus sign-in. Build it with
// `dart compile exe tool/animus_native_signin_probe.dart` and run it only
// inside an isolated qualification network.
//
// It drives the real NativeAnimusSignIn with a scripted presenter, then
// redeems the code with its own token POST (PKCE verifier, no Cookie). It does
// not exercise the app's SDK exchange; host tests and the phone run do.
//
// The source holds no host, slug or credential. One JSON object on stdin
// supplies them at run time:
//
//   {
//     "issuer": "<issuer URL with trailing slash>",
//     "client_id": "<public client id>",
//     "redirect_uri": "<registered callback>",
//     "connect": "<host:port every socket connects to>",
//     "expect_policy": "<optional expected policy claim value>",
//     "answers": [
//       {"screen": "credentials", "username": "...", "password": "..."},
//       {"screen": "code", "totp_key_hex": "...", "wrong": false,
//        "pause_seconds": 0}
//     ]
//   }
//
// When the answers run out the scripted user closes the screen. stdout gets
// one line, `ALKIONPROBE <json>`, with the outcome, the screens, request
// counts, the structural trace, and for the token reply only its status, key
// names, ID-token claim names and booleans. The ID token is read without
// verifying it. No password, code, cookie, verifier or token is printed.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:alkion/animus/adapters/browser_port.dart';
import 'package:alkion/animus/adapters/native_sign_in.dart';
import 'package:alkion/animus/adapters/sign_in_presenter.dart';
import 'package:crypto/crypto.dart';

Future<void> main() async {
  final result = <String, Object?>{};
  try {
    final input =
        jsonDecode(await utf8.decoder.bind(stdin).join())
            as Map<String, dynamic>;
    await _probe(input, result);
  } on Object catch (error) {
    // The class only: an error's text could carry request data.
    result['probe_error'] = error.runtimeType.toString();
  }
  stdout.writeln('ALKIONPROBE ${jsonEncode(result)}');
  await stdout.flush();
  exit(result.containsKey('probe_error') ? 2 : 0);
}

Future<void> _probe(
  Map<String, dynamic> input,
  Map<String, Object?> out,
) async {
  final issuer = Uri.parse(input['issuer'] as String);
  final clientId = input['client_id'] as String;
  final redirect = input['redirect_uri'] as String;
  final connect = (input['connect'] as String).split(':');
  final connectHost = connect.first;
  final connectPort = int.parse(connect.last);
  final expectPolicy = input['expect_policy'] as String?;
  final answers = [
    for (final answer in input['answers'] as List)
      answer as Map<String, dynamic>,
  ];

  HttpClient client() => HttpClient()
    ..autoUncompress = false
    ..userAgent = null
    ..findProxy = ((_) => 'DIRECT')
    ..connectionFactory = (uri, proxyHost, proxyPort) =>
        Socket.startConnect(connectHost, connectPort);

  final trace = <Map<String, Object>>[];
  final http = client();
  try {
    // The SDK's discovery GET, as the app's SDK sends it.
    final discoveryUri = issuer.resolve('.well-known/openid-configuration');
    final discovery = await _json(
      http,
      'GET',
      discoveryUri,
      const {},
      kind: 'discovery',
      trace: trace,
    );
    final metadata = discovery.body;
    if (discovery.status != 200 || metadata is! Map<String, dynamic>) {
      out['outcome'] = 'discovery_failed';
      return;
    }
    final authorizeEndpoint = metadata['authorization_endpoint'];
    final tokenEndpoint = metadata['token_endpoint'];
    out['discovery'] = {
      'issuer_matches': metadata['issuer'] == issuer.toString(),
      'token_endpoint_on_issuer_origin':
          tokenEndpoint is String &&
          Uri.parse(tokenEndpoint).origin == issuer.origin,
    };
    if (authorizeEndpoint is! String || tokenEndpoint is! String) {
      out['outcome'] = 'discovery_failed';
      return;
    }

    final random = Random.secure();
    String token(int bytes) => base64Url
        .encode(List<int>.generate(bytes, (_) => random.nextInt(256)))
        .replaceAll('=', '');
    final verifier = token(48);
    final state = token(16);
    final challenge = base64Url
        .encode(sha256.convert(ascii.encode(verifier)).bytes)
        .replaceAll('=', '');
    final parameters = [
      ('client_id', clientId),
      ('redirect_uri', redirect),
      ('response_type', 'code'),
      ('scope', 'openid profile offline_access'),
      ('state', state),
      ('nonce', token(16)),
      ('code_challenge', challenge),
      ('code_challenge_method', 'S256'),
      ('prompt', 'login'),
    ];
    final authorizeUri = Uri.parse('$authorizeEndpoint?${_form(parameters)}');

    final presenter = _ScriptedPresenter(answers);
    final native = NativeAnimusSignIn(
      issuer: issuer,
      presenter: () => presenter,
      httpClientFactory: client,
      trace: trace.add,
    );
    Uri? callback;
    try {
      callback = await native.authorize(
        authorizationUri: authorizeUri,
        redirectUri: Uri.parse(redirect),
        native: true,
      );
      out['outcome'] = callback == null ? 'cancelled' : 'code';
    } on AnimusSignInRefused {
      out['outcome'] = 'refused';
    } on AnimusSignInUnsupported {
      out['outcome'] = 'unsupported';
    } on AnimusBrowserTimedOut {
      out['outcome'] = 'timed_out';
    } on AnimusSignInUnavailable {
      out['outcome'] = 'unavailable';
    } finally {
      await native.close();
    }
    out['screens'] = presenter.screens;
    out['ends'] = presenter.ends;
    out['posts'] = trace.where((t) => t['method'] == 'POST').length;
    if (callback == null) {
      out['token'] = {'redeemed': false};
      return;
    }
    final query = Uri.splitQueryString(callback.query);
    out['callback'] = {
      'query_keys': query.keys.toList()..sort(),
      'state_matches': query['state'] == state,
      'fetched': false,
    };

    // The token POST: form body, PKCE verifier, no Cookie.
    final tokenUri = Uri.parse(tokenEndpoint);
    final form = [
      ('grant_type', 'authorization_code'),
      ('code', query['code'] ?? ''),
      ('redirect_uri', redirect),
      ('client_id', clientId),
      ('code_verifier', verifier),
    ];
    final redeemed = await _json(
      http,
      'POST',
      tokenUri,
      {'Content-Type': 'application/x-www-form-urlencoded'},
      body: utf8.encode(_form(form)),
      bodyKeys: [for (final (k, _) in form) k],
      kind: 'token',
      trace: trace,
    );
    final body = redeemed.body;
    final tokenReport = <String, Object?>{
      'status': redeemed.status,
      // Observed on the request as sent, not assumed.
      'cookie_header_sent': redeemed.headerNames.any(
        (name) => name.toLowerCase() == 'cookie',
      ),
      'response_keys': body is Map ? (body.keys.toList()..sort()) : const [],
    };
    out['token'] = tokenReport;
    final idToken = body is Map ? body['id_token'] : null;
    if (redeemed.status != 200 || idToken is! String) {
      tokenReport['redeemed'] = false;
      return;
    }
    final parts = idToken.split('.');
    final claims =
        jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))))
            as Map<String, dynamic>;
    final factor = claims['hub_factor_time'];
    final authTime = claims['auth_time'];
    tokenReport.addAll({
      'redeemed': true,
      'signature_verified': false,
      'claim_names': claims.keys.toList()..sort(),
      'policy_claim_present': claims.containsKey('hub_authentication_policy'),
      if (expectPolicy != null)
        'policy_matches': claims['hub_authentication_policy'] == expectPolicy,
      'factor_before_auth_time':
          factor is int && authTime is int && factor <= authTime,
      'issuer_matches': claims['iss'] == issuer.toString(),
    });
    (body as Map).clear();
  } finally {
    http.close(force: true);
    out['trace'] = trace;
  }
}

String _form(List<(String, String)> pairs) => [
  for (final (key, value) in pairs)
    '${animusQuotePlus(key)}=${animusQuotePlus(value)}',
].join('&');

/// One request of the probe's own (discovery, token). Its trace entry lists
/// the header names actually set on the request, read back from it just
/// before sending; `Host` and `Content-Length` are left out as transport
/// framing, as in the harness trace.
Future<({int status, Object? body, List<String> headerNames})> _json(
  HttpClient client,
  String method,
  Uri uri,
  Map<String, String> headers, {
  required String kind,
  required List<Map<String, Object>> trace,
  List<int>? body,
  List<String> bodyKeys = const [],
}) async {
  final request = await client
      .openUrl(method, uri)
      .timeout(NativeAnimusSignIn.defaultRequestTimeout);
  request.followRedirects = false;
  request.headers.removeAll(HttpHeaders.acceptEncodingHeader);
  request.headers.set('Accept', 'application/json', preserveHeaderCase: true);
  request.headers.set('User-Agent', 'Alkion', preserveHeaderCase: true);
  headers.forEach(
    (name, value) => request.headers.set(name, value, preserveHeaderCase: true),
  );
  final bytes = body == null ? null : Uint8List.fromList(body);
  // The length first: until it is set the request defaults to chunked.
  if (bytes != null) request.contentLength = bytes.length;
  final headerNames = <String>[];
  request.headers.forEach((name, _) {
    final lower = name.toLowerCase();
    if (lower != 'host' && lower != 'content-length') headerNames.add(name);
  });
  headerNames.sort();
  trace.add({
    'kind': kind,
    'method': method,
    'path': uri.path,
    'query_keys': [
      for (final part in uri.query.split('&'))
        if (part.isNotEmpty) Uri.decodeQueryComponent(part.split('=').first),
    ],
    'header_names': headerNames,
    'body_keys': [...bodyKeys]..sort(),
  });
  if (bytes != null) request.add(bytes);
  try {
    final response = await request.close().timeout(
      NativeAnimusSignIn.defaultRequestTimeout,
    );
    final received = await response
        .fold<List<int>>([], (all, chunk) => all..addAll(chunk))
        .timeout(NativeAnimusSignIn.defaultRequestTimeout);
    Object? json;
    try {
      json = jsonDecode(utf8.decode(received));
    } on FormatException {
      json = null;
    }
    return (status: response.statusCode, body: json, headerNames: headerNames);
  } finally {
    bytes?.fillRange(0, bytes.length, 0);
  }
}

/// Answers in order; a screen that does not match the next answer, or no
/// answer left, is a Close.
final class _ScriptedPresenter implements AnimusSignInPresenter {
  _ScriptedPresenter(this.answers);
  final List<Map<String, dynamic>> answers;
  final screens = <String>[];
  final ends = <String>[];

  @override
  Future<AnimusSignInAnswer> ask(AnimusSignInStep step) async {
    screens.add(
      step.retry == null
          ? step.screen.name
          : '${step.screen.name}:${step.retry!.name}',
    );
    if (answers.isEmpty || answers.first['screen'] != step.screen.name) {
      return const AnimusSignInCancel();
    }
    final answer = answers.removeAt(0);
    final pause = answer['pause_seconds'];
    if (pause is num && pause > 0) {
      await Future<void>.delayed(
        Duration(milliseconds: (pause * 1000).round()),
      );
    }
    return switch (step.screen) {
      AnimusSignInScreen.credentials => AnimusSignInCredentials(
        username: answer['username'] as String,
        password: answer['password'] as String,
      ),
      AnimusSignInScreen.code => AnimusSignInCode(
        answer['code'] as String? ??
            _totp(
              answer['totp_key_hex'] as String,
              wrong: answer['wrong'] == true,
            ),
      ),
    };
  }

  @override
  void progress(void Function() abort) {}

  @override
  void finish(AnimusSignInEnd end) => ends.add(end.name);

  @override
  void succeeded() {}
}

/// RFC 6238 SHA-1, 30 s steps, 6 digits. `wrong` gives a different code.
String _totp(String keyHex, {required bool wrong}) {
  final key = [
    for (var i = 0; i < keyHex.length; i += 2)
      int.parse(keyHex.substring(i, i + 2), radix: 16),
  ];
  final step = DateTime.now().millisecondsSinceEpoch ~/ 1000 ~/ 30;
  final counter = ByteData(8)..setUint64(0, step);
  final digest = Hmac(sha1, key).convert(counter.buffer.asUint8List()).bytes;
  final offset = digest.last & 15;
  final value =
      ((digest[offset] & 0x7F) << 24 |
          digest[offset + 1] << 16 |
          digest[offset + 2] << 8 |
          digest[offset + 3]) %
      1000000;
  return ((wrong ? value + 1 : value) % 1000000).toString().padLeft(6, '0');
}
