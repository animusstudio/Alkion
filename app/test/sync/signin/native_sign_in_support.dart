// Replays redacted provider captures (fixtures/native_signin/README.md) over a
// loopback HTTP server. No external host is contacted: every connection goes
// to 127.0.0.1 while requests keep the fixture host in their URL and Host.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:alkion/sync/signin/native_sign_in.dart';
import 'package:alkion/sync/signin/sign_in_presenter.dart';

const fixtureIssuer = 'http://identity.example.test/application/o/test-client/';
const fixtureOrigin = 'http://identity.example.test';
const fixtureRedirect = 'dev.animusstudio.alkion.dev:/oauth2redirect';

/// One captured request and the provider's reply.
final class CapturedExchange {
  CapturedExchange({
    required this.kind,
    required this.method,
    required this.url,
    required this.headerNames,
    required this.bodyKeys,
    required this.status,
    required this.headers,
    required this.body,
  });

  factory CapturedExchange.fromJson(Map<String, dynamic> json) {
    final request = json['request'] as Map<String, dynamic>;
    final response = json['response'] as Map<String, dynamic>;
    return CapturedExchange(
      kind: json['kind'] as String,
      method: request['method'] as String,
      url: request['url'] as String,
      headerNames: List<String>.from(request['header_names'] as List),
      bodyKeys: List<String>.from(request['body_keys'] as List),
      status: response['status'] as int,
      headers: [
        for (final pair in response['headers'] as List)
          (pair[0] as String, pair[1] as String),
      ],
      body: response['body'] as Map<String, dynamic>?,
    );
  }

  final String kind;
  final String method;
  final String url;
  final List<String> headerNames;
  final List<String> bodyKeys;
  final int status;
  final List<(String, String)> headers;
  final Map<String, dynamic>? body;

  String? header(String name) {
    for (final (key, value) in headers) {
      if (key == name) return value;
    }
    return null;
  }

  /// A mutation of this capture, for negative cases the provider never sent.
  CapturedExchange copyWith({
    int? status,
    List<(String, String)>? headers,
    Map<String, dynamic>? body,
    bool clearBody = false,
  }) => CapturedExchange(
    kind: kind,
    method: method,
    url: url,
    headerNames: headerNames,
    bodyKeys: bodyKeys,
    status: status ?? this.status,
    headers: headers ?? this.headers,
    body: clearBody ? null : (body ?? this.body),
  );

  /// The same reply with the `location` replaced.
  CapturedExchange withLocation(String location) => copyWith(
    headers: [
      for (final (key, value) in headers)
        if (key != 'location') (key, value),
      ('location', location),
    ],
  );

  CapturedExchange rewrite(String Function(String) map) => CapturedExchange(
    kind: kind,
    method: method,
    url: map(url),
    headerNames: headerNames,
    bodyKeys: bodyKeys,
    status: status,
    headers: [for (final (key, value) in headers) (key, map(value))],
    body: body == null
        ? null
        : _rewriteJson(body!, map) as Map<String, dynamic>,
  );
}

Object? _rewriteJson(Object? value, String Function(String) map) =>
    switch (value) {
      String() => map(value),
      Map() => {
        for (final entry in value.entries)
          entry.key as String: _rewriteJson(entry.value, map),
      },
      List() => [for (final item in value) _rewriteJson(item, map)],
      _ => value,
    };

List<CapturedExchange> loadCapture(String name) {
  final json =
      jsonDecode(
            File(
              'test/sync/signin/fixtures/native_signin/$name.json',
            ).readAsStringSync(),
          )
          as Map<String, dynamic>;
  return [
    for (final exchange in json['exchanges'] as List)
      CapturedExchange.fromJson(exchange as Map<String, dynamic>),
  ];
}

/// The happy capture for [request], the authorization request of another
/// issuer, ending in [callback].
List<CapturedExchange> captureFor(Uri request, Uri callback) {
  final capture = loadCapture('happy');
  final from = capture.first.url.substring(fixtureOrigin.length);
  final to = '$request'.substring(request.origin.length);
  const q = animusQuotePlus;
  final script = [
    for (final e in capture)
      e.rewrite(
        (s) => s
            .replaceAll(from, to)
            .replaceAll(q(from), q(to))
            .replaceAll(q(q(from)), q(q(to)))
            .replaceAll(fixtureOrigin, request.origin),
      ),
  ];
  script.last = script.last.withLocation('$callback');
  return script;
}

/// What the replay server received, as raw as `HttpServer` exposes it.
final class ReceivedRequest {
  ReceivedRequest(this.method, this.target, this.headers, this.body);
  final String method;

  /// Path and query of the request line.
  final String target;
  final Map<String, List<String>> headers;
  final List<int> body;

  String? header(String name) => headers[name.toLowerCase()]?.single;
}

/// Serves [script] in order, one exchange per request.
final class ReplayServer {
  ReplayServer._(this._server, this.script);

  static Future<ReplayServer> start(List<CapturedExchange> script) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final replay = ReplayServer._(server, script);
    server.listen(replay._handle);
    return replay;
  }

  final HttpServer _server;
  final List<CapturedExchange> script;
  final received = <ReceivedRequest>[];

  /// Holds the reply to request [holdIndex] (0-based) until [hold] completes.
  int? holdIndex;
  Completer<void>? hold;
  final _arrived = <int, Completer<void>>{};

  /// Closes the socket instead of replying to request [dropIndex].
  int? dropIndex;

  /// Requests whose reply is sent chunked, with no Content-Length.
  final chunked = <int>{};

  /// Called with the full URL of the first request.
  void Function(String url)? onFirst;

  int get port => _server.port;

  Future<void> arrived(int index) =>
      _arrived.putIfAbsent(index, Completer<void>.new).future;

  /// The proxy host each connection was asked to use (null: direct).
  final proxyHosts = <String?>[];

  HttpClient client() =>
      HttpClient()
        ..connectionFactory = (uri, proxyHost, proxyPort) {
          proxyHosts.add(proxyHost);
          return Socket.startConnect(InternetAddress.loopbackIPv4, port);
        };

  Future<void> _handle(HttpRequest request) async {
    final body = await request.fold<List<int>>(
      [],
      (bytes, chunk) => bytes..addAll(chunk),
    );
    final headers = <String, List<String>>{};
    request.headers.forEach((name, values) => headers[name] = values);
    final index = received.length;
    received.add(
      ReceivedRequest(request.method, request.uri.toString(), headers, body),
    );
    if (index == 0) onFirst?.call('$fixtureOrigin${request.uri}');
    _arrived.putIfAbsent(index, Completer<void>.new).complete();
    if (index == holdIndex) await hold?.future;
    if (index == dropIndex) {
      final socket = await request.response.detachSocket(writeHeaders: false);
      socket.destroy();
      return;
    }
    final response = request.response;
    if (index >= script.length) {
      response.statusCode = 599;
      await response.close();
      return;
    }
    final exchange = script[index];
    response.statusCode = exchange.status;
    response.headers.clear();
    for (final (name, value) in exchange.headers) {
      response.headers.add(name, value);
    }
    final json = exchange.body;
    final bytes = json == null ? const <int>[] : utf8.encode(jsonEncode(json));
    if (chunked.contains(index)) {
      response.headers.chunkedTransferEncoding = true;
      // Several chunks, so the client reads a stream of unknown length.
      for (var at = 0; at < bytes.length; at += 64 * 1024) {
        response.add(
          bytes.sublist(at, (at + 64 * 1024).clamp(0, bytes.length)),
        );
        await response.flush();
      }
    } else {
      response.contentLength = bytes.length;
      response.add(bytes);
    }
    await response.close();
  }

  Future<void> close() => _server.close(force: true);
}

/// Sends what the in-app screens ask of an issuer to a [ReplayServer] of the
/// happy capture and every other request where it goes, so a whole sign-in can
/// run. One ceremony each; [callback] ends it, as the issuer answers it.
final class ReplayedScreens extends HttpOverrides {
  ReplayedScreens._(this.replay);

  static Future<ReplayedScreens> start(
    Uri Function(Uri request) callback,
  ) async {
    final replay = await ReplayServer.start([]);
    replay.onFirst = (url) {
      final origin = replay.received.first.header('origin')!;
      final request = Uri.parse(url.replaceFirst(fixtureOrigin, origin));
      replay.script.addAll(captureFor(request, callback(request)));
    };
    return ReplayedScreens._(replay);
  }

  final ReplayServer replay;

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)
        ..connectionFactory = (uri, _, _) => Socket.startConnect(
          InternetAddress.loopbackIPv4,
          uri.path == '/authorize' || uri.path.startsWith('/api/v3/flows/')
              ? replay.port
              : uri.port,
        );
}

/// Scripted answers; records every call. Values never appear in [toString].
final class ScriptedPresenter implements AnimusSignInPresenter {
  ScriptedPresenter(this.answers);

  /// Each entry answers one [ask]: an answer, or a function of the step.
  final List<Object> answers;
  final steps = <AnimusSignInStep>[];
  final ends = <AnimusSignInEnd>[];
  void Function()? abort;
  int progressCalls = 0;
  int successes = 0;

  /// When set, [ask] waits on it before answering.
  Completer<void>? gate;
  final _asked = <int, Completer<void>>{};

  Future<void> asked(int index) =>
      _asked.putIfAbsent(index, Completer<void>.new).future;

  @override
  Future<AnimusSignInAnswer> ask(AnimusSignInStep step) async {
    final index = steps.length;
    steps.add(step);
    _asked.putIfAbsent(index, Completer<void>.new).complete();
    await gate?.future;
    if (index >= answers.length) return const AnimusSignInCancel();
    final answer = answers[index];
    return answer is AnimusSignInAnswer Function(AnimusSignInStep)
        ? answer(step)
        : answer as AnimusSignInAnswer;
  }

  @override
  void progress(void Function() abort) {
    progressCalls++;
    this.abort = abort;
  }

  @override
  void finish(AnimusSignInEnd end) => ends.add(end);

  @override
  void succeeded() => successes++;

  List<String> get screens => [
    for (final step in steps)
      '${step.screen.name}${step.retry == null ? '' : ':${step.retry!.name}'}',
  ];
}

/// Test-only credential values, distinctive so a leak is easy to find.
const testUser = 'synthetic-person';
const testPassword = 'pw-never-printed-7Qx';
const testCode = '135790';

AnimusSignInCredentials credentials({String password = testPassword}) =>
    AnimusSignInCredentials(username: testUser, password: password);

AnimusSignInCode code([String value = testCode]) => AnimusSignInCode(value);

/// One native port over [server], with every test hook attached.
final class NativeHarness {
  NativeHarness(
    this.server, {
    AnimusSignInPresenter? presenter,
    bool noPresenter = false,
    DateTime Function()? wallClock,
    Duration Function()? monotonicClock,
    Duration tick = const Duration(milliseconds: 20),
    Duration requestTimeout = NativeAnimusSignIn.defaultRequestTimeout,
  }) {
    port = NativeAnimusSignIn(
      issuer: Uri.parse(fixtureIssuer),
      presenter: () => noPresenter ? null : presenter,
      httpClientFactory: server.client,
      wallClock: wallClock,
      monotonicClock: monotonicClock,
      tick: tick,
      requestTimeout: requestTimeout,
      trace: traces.add,
      onJar: jars.add,
      onRequestBody: bodies.add,
    );
  }

  final ReplayServer server;
  late final NativeAnimusSignIn port;
  final traces = <Map<String, Object>>[];
  final jars = <NativeAnimusCookieJar>[];
  final bodies = <List<int>>[];

  Future<Uri?> authorize(String authorizationUri) => port.authorize(
    authorizationUri: Uri.parse(authorizationUri),
    redirectUri: Uri.parse(fixtureRedirect),
    native: true,
  );
}

/// Adjustable clocks for window tests.
final class TestClocks {
  DateTime now = DateTime.utc(2026, 11, 30, 12);
  Duration monotonicNow = const Duration(hours: 1);
  DateTime wall() => now;
  Duration monotonic() => monotonicNow;
  void advance(Duration by, {bool monotonicToo = true}) {
    now = now.add(by);
    if (monotonicToo) monotonicNow += by;
  }
}
