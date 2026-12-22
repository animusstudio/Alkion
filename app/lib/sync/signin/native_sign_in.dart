// Flutter-free: dart: libraries and package:meta only.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:meta/meta.dart';

import 'browser_port.dart';
import 'sign_in_presenter.dart';
import 'sign_in_window.dart';

/// Python's `urllib.parse.quote_plus`, pinned byte for byte: space becomes
/// `+`, every UTF-8 byte other than `A-Z a-z 0-9 _ . - ~` becomes upper-case
/// `%XX`. Written out instead of Dart's `Uri` helpers so the executor URL
/// equals the provider's own redirect target exactly.
String animusQuotePlus(String text) {
  const hex = '0123456789ABCDEF';
  final out = StringBuffer();
  for (final byte in utf8.encode(text)) {
    if ((byte >= 0x41 && byte <= 0x5A) ||
        (byte >= 0x61 && byte <= 0x7A) ||
        (byte >= 0x30 && byte <= 0x39) ||
        byte == 0x5F ||
        byte == 0x2E ||
        byte == 0x2D ||
        byte == 0x7E) {
      out.writeCharCode(byte);
    } else if (byte == 0x20) {
      out.write('+');
    } else {
      out
        ..write('%')
        ..write(hex[byte >> 4])
        ..write(hex[byte & 15]);
    }
  }
  return out.toString();
}

/// In-app sign-in that drives the provider's flow executor (Authentik) the way
/// its own web page does, for one SDK-built authorization request, and returns
/// the provider's callback without fetching it. See the Animus connection
/// contract. Only the two known screens are answered; any other step ends the
/// ceremony as [AnimusSignInUnsupported] and sends nothing more.
///
/// Nothing here logs, prints or stores a password, code, cookie, callback or
/// token. Each ceremony has its own in-memory cookie jar and HTTP client, both
/// dropped however it ends.
final class NativeAnimusSignIn implements AnimusBrowserPort {
  /// [trace] receives one structural record per request: kind, method, path
  /// template, query keys, header names and body keys. It never carries a
  /// value; qualification compares it with the harness's own trace.
  NativeAnimusSignIn({
    required Uri issuer,
    AnimusSignInPresenter? Function()? presenter,
    HttpClient Function()? httpClientFactory,
    this.windowLength = AnimusSignInWindow.maxLength,
    @visibleForTesting DateTime Function()? wallClock,
    @visibleForTesting Duration Function()? monotonicClock,
    @visibleForTesting Duration tick = const Duration(seconds: 1),
    @visibleForTesting Duration requestTimeout = defaultRequestTimeout,
    void Function(Map<String, Object>)? trace,
    @visibleForTesting void Function(NativeAnimusCookieJar)? onJar,
    @visibleForTesting void Function(Uint8List)? onRequestBody,
  }) : assert(
         windowLength > Duration.zero &&
             windowLength <= AnimusSignInWindow.maxLength,
       ),
       _origin = _originOf(issuer),
       _presenter = presenter ?? (() => animusSignInPresenters.current),
       _httpClientFactory = httpClientFactory ?? HttpClient.new,
       _wallClock = wallClock ?? DateTime.now,
       _monotonicClock = monotonicClock ?? animusMonotonicNow,
       _tick = tick,
       _requestTimeout = requestTimeout,
       _trace = trace,
       _onJar = onJar,
       _onRequestBody = onRequestBody;

  /// At most this many requests between two user actions. The qualification
  /// run measured 8 between the code answer and the callback.
  static const requestBound = 12;
  static const defaultRequestTimeout = Duration(seconds: 20);
  static const bodyLimit = 1024 * 1024;

  /// A submit or resume with less than this left reports timed out at once.
  static const minimumLeft = Duration(seconds: 5);

  static const csrfCookie = 'authentik_csrf';
  static final _slugPath = RegExp(r'^/if/flow/([A-Za-z0-9_-]{1,64})/$');

  final Duration windowLength;
  final String? _origin;
  final AnimusSignInPresenter? Function() _presenter;
  final HttpClient Function() _httpClientFactory;
  final DateTime Function() _wallClock;
  final Duration Function() _monotonicClock;
  final Duration _tick;
  final Duration _requestTimeout;
  final void Function(Map<String, Object>)? _trace;
  final void Function(NativeAnimusCookieJar)? _onJar;
  final void Function(Uint8List)? _onRequestBody;
  _Ceremony? _active;
  bool _closed = false;

  /// Whether a native ceremony can start now: a presenter is registered.
  bool get available => !_closed && _presenter() != null;

  @override
  bool get authorizePending => _active != null;

  @override
  bool get windowElapsed => _active?.window.elapsed ?? false;

  @override
  Future<Uri?> authorize({
    required Uri authorizationUri,
    required Uri redirectUri,
    bool native = false,
  }) async {
    if (_closed) return null;
    await cancel();
    if (_closed) return null;
    final presenter = _presenter();
    if (presenter == null) throw const AnimusSignInUnsupported();
    final window = AnimusSignInWindow.start(
      length: windowLength,
      wallClock: _wallClock,
      monotonicClock: _monotonicClock,
    );
    final origin = _origin;
    final jar = NativeAnimusCookieJar(
      origin: origin == null ? Uri() : Uri.parse(origin),
      clock: _wallClock,
    );
    final client = _httpClientFactory()
      ..autoUncompress = false
      ..userAgent = null
      ..connectionTimeout = _requestTimeout
      ..maxConnectionsPerHost = 1
      // Credentials never go through an environment proxy.
      ..findProxy = ((_) => 'DIRECT');
    final ceremony = _Ceremony(window, presenter, jar, client);
    _active = ceremony;
    _onJar?.call(jar);
    ceremony.ticker = Timer.periodic(_tick, (_) => _checkWindow(ceremony));
    try {
      final callback = await _run(ceremony, authorizationUri, redirectUri);
      _check(ceremony);
      // A callback that arrives after the window is never exchanged.
      if (ceremony.window.elapsed) {
        throw const _Ending(AnimusSignInEnd.timedOut);
      }
      return callback;
    } on _Ending catch (ending) {
      return _conclude(ceremony, ending.end);
    } on Object {
      return _conclude(ceremony, AnimusSignInEnd.unavailable);
    } finally {
      ceremony.ticker?.cancel();
      jar.clear();
      client.close(force: true);
      if (identical(_active, ceremony)) _active = null;
    }
  }

  /// Drops the running ceremony: the request in flight is aborted, the jar is
  /// cleared, the presenter is told `cancelled` and `authorize` returns null.
  @override
  Future<void> cancel() async {
    final ceremony = _active;
    if (ceremony == null) return;
    ceremony.cancelled = true;
    _finish(ceremony, AnimusSignInEnd.cancelled);
    ceremony.stop(AnimusSignInEnd.cancelled);
  }

  @override
  Future<void> close() async {
    _closed = true;
    await cancel();
  }

  Uri? _conclude(_Ceremony ceremony, AnimusSignInEnd end) {
    final effective = ceremony.cancelled ? AnimusSignInEnd.cancelled : end;
    _finish(ceremony, effective);
    switch (effective) {
      case AnimusSignInEnd.cancelled:
        return null;
      case AnimusSignInEnd.refused:
        throw const AnimusSignInRefused();
      case AnimusSignInEnd.unsupported:
        throw const AnimusSignInUnsupported();
      case AnimusSignInEnd.timedOut:
        ceremony.window.timerFired = true;
        throw const AnimusBrowserTimedOut();
      case AnimusSignInEnd.unavailable:
        throw const AnimusSignInUnavailable();
    }
  }

  void _finish(_Ceremony ceremony, AnimusSignInEnd end) {
    if (ceremony.finished) return;
    ceremony.finished = true;
    try {
      ceremony.presenter.finish(end);
    } on Object {
      // The presenter's own failure never changes how the ceremony ended.
    }
  }

  void _checkWindow(_Ceremony ceremony) {
    final window = ceremony.window;
    if (window.elapsed || (ceremony.asking && window.left < minimumLeft)) {
      window.timerFired = true;
      ceremony.stop(AnimusSignInEnd.timedOut);
    }
  }

  void _progress(_Ceremony ceremony) {
    try {
      ceremony.presenter.progress(() {
        if (identical(_active, ceremony)) unawaited(cancel());
      });
    } on Object {
      // Display only.
    }
  }

  Future<T> _guard<T>(_Ceremony ceremony, Future<T> future) => Future.any<T>([
    future,
    ceremony.stopped.future.then<T>((end) => throw _Ending(end)),
  ]);

  void _check(_Ceremony ceremony) {
    final end = ceremony.end;
    if (end != null) throw _Ending(end);
  }

  Future<AnimusSignInAnswer> _ask(
    _Ceremony ceremony,
    AnimusSignInScreen screen,
    AnimusSignInRetry? retry,
  ) async {
    _check(ceremony);
    if (ceremony.window.left < minimumLeft) {
      throw const _Ending(AnimusSignInEnd.timedOut);
    }
    final AnimusSignInAnswer answer;
    ceremony.asking = true;
    try {
      answer = await _guard(
        ceremony,
        Future.sync(
          () => ceremony.presenter.ask(
            AnimusSignInStep(
              screen: screen,
              retry: retry,
              windowEndsAt: ceremony.window.endsAt,
            ),
          ),
        ),
      );
    } on _Ending {
      rethrow;
    } on Object {
      throw const _Ending(AnimusSignInEnd.cancelled);
    } finally {
      ceremony.asking = false;
    }
    _check(ceremony);
    final expected = switch (screen) {
      AnimusSignInScreen.credentials => answer is AnimusSignInCredentials,
      AnimusSignInScreen.code => answer is AnimusSignInCode,
    };
    if (!expected) throw const _Ending(AnimusSignInEnd.cancelled);
    // On submit: a window that passed, or almost did, sends nothing.
    if (ceremony.window.left < minimumLeft) {
      throw const _Ending(AnimusSignInEnd.timedOut);
    }
    ceremony.sinceAction = 0;
    _progress(ceremony);
    return answer;
  }

  Future<Uri> _run(
    _Ceremony ceremony,
    Uri authorizationUri,
    Uri redirectUri,
  ) async {
    final origin = _origin;
    final authorize = authorizationUri.toString();
    final redirect = redirectUri.toString();
    // Step 1, before any request: the authorization endpoint is on the issuer
    // origin and the request survives its own round trip unchanged.
    if (origin == null ||
        _originOf(authorizationUri) != origin ||
        authorizationUri.userInfo.isNotEmpty ||
        authorizationUri.hasFragment ||
        !authorizationUri.hasQuery ||
        !authorize.startsWith('$origin/') ||
        Uri.tryParse(authorize)?.toString() != authorize ||
        redirect.isEmpty ||
        redirect.contains('?') ||
        redirect.contains('#')) {
      throw const _Ending(AnimusSignInEnd.unsupported);
    }
    final authorizePathQuery = authorize.substring(origin.length);
    _progress(ceremony);

    // Step 2: the first authorize names the flow.
    final first = await _send(ceremony, 'authorize', 'GET', authorize);
    final executor = _executorUrl(
      first,
      authorizationUri,
      authorizePathQuery,
      origin,
      redirect,
    );
    final executorPathQuery = executor.substring(origin.length);

    // Steps 3-5: one executor URL for every GET and POST.
    var reply = await _send(ceremony, 'executor', 'GET', executor);
    String? answered;
    while (true) {
      if (reply.isRedirect) {
        final location = reply.location;
        if (location != null && _isCallback(location, redirect)) {
          throw const _Ending(AnimusSignInEnd.refused);
        }
        if (reply.status != HttpStatus.found ||
            (location != executorPathQuery && location != executor)) {
          throw const _Ending(AnimusSignInEnd.unsupported);
        }
        answered = null;
        reply = await _send(ceremony, 'executor', 'GET', executor);
        continue;
      }
      // Only a 200 JSON object is a challenge. Any other executor reply (a
      // 4xx or 5xx, HTML, a body over 1 MiB) is unsupported: nothing more
      // is sent and the browser stays available.
      final data = reply.json;
      if (data == null) throw const _Ending(AnimusSignInEnd.unsupported);
      final component = data['component'];
      if (component == 'xak-flow-redirect') {
        final to = data['to'];
        final last = data['final_redirect'];
        if (to is String && _isCallback(to, redirect)) {
          throw const _Ending(AnimusSignInEnd.refused);
        }
        if (last == false && (to == executorPathQuery || to == executor)) {
          answered = null;
          reply = await _send(ceremony, 'executor', 'GET', executor);
          continue;
        }
        if (last == true && to == authorizePathQuery) break;
        throw const _Ending(AnimusSignInEnd.unsupported);
      }
      if (component == 'ak-stage-access-denied' ||
          component == 'ak-stage-flow-error') {
        throw const _Ending(AnimusSignInEnd.refused);
      }
      if (component == 'ak-stage-identification') {
        if (!_identificationSupported(data)) {
          throw const _Ending(AnimusSignInEnd.unsupported);
        }
        final retry = _rejected(data, answered, component as String);
        final answer = await _ask(
          ceremony,
          AnimusSignInScreen.credentials,
          retry ? AnimusSignInRetry.incorrect : null,
        );
        final values = (answer as AnimusSignInCredentials).take();
        answered = component;
        reply = await _send(
          ceremony,
          'executor',
          'POST',
          executor,
          body: [
            ('component', component),
            ('uid_field', values.username),
            ('password', values.password),
          ],
        );
        continue;
      }
      if (component == 'ak-stage-authenticator-validate') {
        if (!_validateSupported(data)) {
          throw const _Ending(AnimusSignInEnd.unsupported);
        }
        final retry = _rejected(data, answered, component as String);
        final answer = await _ask(
          ceremony,
          AnimusSignInScreen.code,
          retry ? AnimusSignInRetry.codeRejected : null,
        );
        final code = (answer as AnimusSignInCode).take();
        answered = component;
        reply = await _send(
          ceremony,
          'executor',
          'POST',
          executor,
          body: [('component', component), ('code', code)],
        );
        continue;
      }
      throw const _Ending(AnimusSignInEnd.unsupported);
    }

    // Step 6: the second authorize answers with the callback, never fetched.
    final second = await _send(ceremony, 'authorize', 'GET', authorize);
    return _callback(second, redirect);
  }

  /// Decision 1 step 2, checked in order: resolve, origin, raw path, `next`.
  String _executorUrl(
    _Reply first,
    Uri authorizationUri,
    String authorizePathQuery,
    String origin,
    String redirect,
  ) {
    const unsupported = _Ending(AnimusSignInEnd.unsupported);
    final location = first.location;
    if (first.isRedirect &&
        location != null &&
        _isCallback(location, redirect)) {
      // Silent issuance with no ceremony, or an error callback.
      throw const _Ending(AnimusSignInEnd.refused);
    }
    if (first.status != HttpStatus.found || location == null) throw unsupported;
    if (location.contains('\\') || location.contains('#')) throw unsupported;
    final queryAt = location.indexOf('?');
    final rawPath = queryAt < 0 ? location : location.substring(0, queryAt);
    final query = queryAt < 0 ? '' : location.substring(queryAt + 1);
    final Uri resolved;
    try {
      resolved = authorizationUri.resolve(location);
    } on FormatException {
      throw unsupported;
    }
    if (_originOf(resolved) != origin) throw unsupported;
    final path = rawPath.startsWith('$origin/')
        ? rawPath.substring(origin.length)
        : rawPath;
    final match = _slugPath.firstMatch(path);
    if (match == null || path != resolved.path) throw unsupported;
    final List<(String, String)> pairs;
    try {
      pairs = _pairs(query);
    } on FormatException {
      throw unsupported;
    }
    final next = [
      for (final (key, value) in pairs)
        if (key == 'next') value,
    ];
    if (next.length != 1 ||
        next.single != authorizePathQuery ||
        pairs.any(
          (pair) => pair.$1 == 'flow_token' || pair.$1 == 'inspector',
        )) {
      throw unsupported;
    }
    return '$origin/api/v3/flows/executor/${match.group(1)}/'
        '?query=${animusQuotePlus(query)}';
  }

  Uri _callback(_Reply reply, String redirect) {
    const refused = _Ending(AnimusSignInEnd.refused);
    final location = reply.location;
    if (reply.status != HttpStatus.found ||
        location == null ||
        location.contains('#') ||
        !_isCallback(location, redirect)) {
      throw refused;
    }
    final query = location.length > redirect.length
        ? location.substring(redirect.length + 1)
        : '';
    final List<(String, String)> pairs;
    try {
      pairs = _pairs(query);
    } on FormatException {
      throw refused;
    }
    // An error callback is never handed to the SDK.
    if (!pairs.any((pair) => pair.$1 == 'code') ||
        pairs.any((pair) => pair.$1 == 'error')) {
      throw refused;
    }
    final callback = Uri.tryParse(location);
    if (callback == null) throw refused;
    return callback;
  }

  /// Whether a challenge reports a refused answer. A refused answer must
  /// follow a POST of that same component; a fresh challenge must not.
  bool _rejected(
    Map<String, dynamic> data,
    String? answered,
    String component,
  ) {
    final errors = data['response_errors'];
    final rejected = switch (errors) {
      null => false,
      Map() => errors.isNotEmpty,
      _ => throw const _Ending(AnimusSignInEnd.unsupported),
    };
    if (rejected ? answered != component : answered != null) {
      throw const _Ending(AnimusSignInEnd.unsupported);
    }
    return rejected;
  }

  static bool _identificationSupported(Map<String, dynamic> data) {
    final users = data['user_fields'];
    final sources = data['sources'];
    return data['password_fields'] == true &&
        users is List &&
        users.length == 1 &&
        users.single == 'username' &&
        data['flow_designation'] == 'authentication' &&
        data['captcha_stage'] == null &&
        data['passkey_challenge'] == null &&
        (sources == null || (sources is List && sources.isEmpty));
  }

  static bool _validateSupported(Map<String, dynamic> data) {
    final devices = data['device_challenges'];
    final configuration = data['configuration_stages'];
    return devices is List &&
        devices.length == 1 &&
        devices.single is Map &&
        (devices.single as Map)['device_class'] == 'totp' &&
        configuration is List &&
        configuration.isEmpty;
  }

  Future<_Reply> _send(
    _Ceremony ceremony,
    String kind,
    String method,
    String url, {
    List<(String, String)>? body,
  }) async {
    _check(ceremony);
    if (++ceremony.sinceAction > requestBound) {
      throw const _Ending(AnimusSignInEnd.unsupported);
    }
    final origin = _origin!;
    final uri = Uri.parse(url);
    final headers = <String, String>{
      'Accept': 'application/json',
      'Origin': origin,
      'Referer': '$origin/',
      'User-Agent': 'Alkion',
      if (body != null) 'Content-Type': 'application/json',
    };
    final cookie = ceremony.jar.header(uri);
    if (cookie != null) headers['Cookie'] = cookie;
    final csrf = ceremony.jar.value(csrfCookie, uri);
    if (csrf != null) headers['X-Authentik-CSRF'] = csrf;
    _trace?.call({
      'kind': kind,
      'method': method,
      'path': kind == 'executor' ? '/api/v3/flows/executor/{slug}/' : uri.path,
      'query_keys': [for (final (key, _) in _pairs(uri.query)) key],
      'header_names': headers.keys.toList()..sort(),
      'body_keys': [for (final (key, _) in body ?? const []) key]..sort(),
    });
    final bytes = body == null ? null : _jsonBytes(body);
    if (bytes != null) _onRequestBody?.call(bytes);
    try {
      final reply = await _guard(
        ceremony,
        _exchange(ceremony.client, method, uri, headers, bytes).timeout(
          _requestTimeout,
          onTimeout: () => throw const _Ending(AnimusSignInEnd.unavailable),
        ),
      );
      ceremony.jar.receive(reply.setCookies, requestUri: uri);
      return reply;
    } on _Ending {
      rethrow;
    } on Object {
      throw const _Ending(AnimusSignInEnd.unavailable);
    } finally {
      // The answer leaves memory once its response arrived (or never will).
      bytes?.fillRange(0, bytes.length, 0);
    }
  }

  static Future<_Reply> _exchange(
    HttpClient client,
    String method,
    Uri uri,
    Map<String, String> headers,
    Uint8List? body,
  ) async {
    final request = await client.openUrl(method, uri);
    request.followRedirects = false;
    request.headers.removeAll(HttpHeaders.acceptEncodingHeader);
    request.headers.removeAll(HttpHeaders.userAgentHeader);
    headers.forEach(
      (name, value) =>
          request.headers.set(name, value, preserveHeaderCase: true),
    );
    if (body != null) {
      request.contentLength = body.length;
      request.add(body);
    }
    final response = await request.close();
    // A reply over 1 MiB, declared or streamed, ends the ceremony as
    // unsupported, whatever request it answers.
    if (response.contentLength > bodyLimit) {
      throw const _Ending(AnimusSignInEnd.unsupported);
    }
    final received = BytesBuilder(copy: false);
    await for (final chunk in response) {
      if (received.length + chunk.length > bodyLimit) {
        throw const _Ending(AnimusSignInEnd.unsupported);
      }
      received.add(chunk);
    }
    final locations = response.headers[HttpHeaders.locationHeader];
    final types = response.headers[HttpHeaders.contentTypeHeader];
    Map<String, dynamic>? json;
    // Redirects first: executor 302s come as text/html with an empty body.
    if (response.statusCode == HttpStatus.ok &&
        types != null &&
        types.length == 1 &&
        types.single.split(';').first.trim().toLowerCase() ==
            'application/json') {
      try {
        final decoded = jsonDecode(utf8.decode(received.takeBytes()));
        if (decoded is Map<String, dynamic>) json = decoded;
      } on FormatException {
        json = null;
      }
    }
    return _Reply(
      status: response.statusCode,
      location: locations != null && locations.length == 1
          ? locations.single
          : null,
      setCookies: response.headers[HttpHeaders.setCookieHeader] ?? const [],
      json: json,
    );
  }
}

/// One ceremony's cookies: memory only, bound to the issuer origin, never
/// shared. Each `Set-Cookie` value is parsed on its own. Host-only, at most
/// [maxCookies] of up to [maxCookieBytes] each; `Secure` cookies only over
/// HTTPS; deletion honoured.
final class NativeAnimusCookieJar {
  NativeAnimusCookieJar({required Uri origin, DateTime Function()? clock})
    : _origin = _originOf(origin),
      _https = origin.scheme == 'https',
      _host = origin.host.toLowerCase(),
      _clock = clock ?? DateTime.now;

  static const maxCookies = 16;
  static const maxCookieBytes = 4096;

  final String? _origin;
  final bool _https;
  final String _host;
  final DateTime Function() _clock;
  final List<_JarCookie> _cookies = [];

  int get length => _cookies.length;
  bool get isEmpty => _cookies.isEmpty;

  void clear() => _cookies.clear();

  void receive(Iterable<String> setCookies, {required Uri requestUri}) {
    if (_origin == null || _originOf(requestUri) != _origin) return;
    final now = _clock();
    for (final raw in setCookies) {
      final cookie = _parse(raw, requestUri, now);
      if (cookie == null) continue;
      final index = _cookies.indexWhere(
        (c) => c.name == cookie.name && c.path == cookie.path,
      );
      if (cookie.deletes) {
        if (index >= 0) _cookies.removeAt(index);
      } else if (index >= 0) {
        _cookies[index] = cookie;
      } else if (_cookies.length < maxCookies) {
        _cookies.add(cookie);
      }
    }
  }

  String? header(Uri requestUri) {
    final matching = _matching(requestUri);
    if (matching.isEmpty) return null;
    return matching.map((c) => '${c.name}=${c.value}').join('; ');
  }

  String? value(String name, Uri requestUri) {
    for (final cookie in _matching(requestUri)) {
      if (cookie.name == name) return cookie.value;
    }
    return null;
  }

  List<_JarCookie> _matching(Uri requestUri) {
    if (_origin == null || _originOf(requestUri) != _origin) return const [];
    final now = _clock();
    _cookies.removeWhere((c) => c.expires != null && !c.expires!.isAfter(now));
    final path = requestUri.path.isEmpty ? '/' : requestUri.path;
    final matching = [
      for (final cookie in _cookies)
        if ((!cookie.secure || _https) && _pathMatches(path, cookie.path))
          cookie,
    ];
    // Longer paths first; the stable sort keeps creation order otherwise.
    _sortByPath(matching);
    return matching;
  }

  static void _sortByPath(List<_JarCookie> cookies) {
    for (var i = 1; i < cookies.length; i++) {
      final current = cookies[i];
      var j = i - 1;
      while (j >= 0 && cookies[j].path.length < current.path.length) {
        cookies[j + 1] = cookies[j];
        j--;
      }
      cookies[j + 1] = current;
    }
  }

  _JarCookie? _parse(String raw, Uri requestUri, DateTime now) {
    final parts = raw.split(';');
    final pair = parts.first;
    final equals = pair.indexOf('=');
    if (equals <= 0) return null;
    final name = pair.substring(0, equals).trim();
    var value = pair.substring(equals + 1).trim();
    if (value.length >= 2 && value.startsWith('"') && value.endsWith('"')) {
      value = value.substring(1, value.length - 1);
    }
    if (name.isEmpty ||
        !name.codeUnits.every(_tokenChar) ||
        !value.codeUnits.every(_cookieOctet) ||
        utf8.encode(name).length + utf8.encode(value).length > maxCookieBytes) {
      return null;
    }
    String? path;
    DateTime? expires;
    int? maxAge;
    var secure = false;
    for (final attribute in parts.skip(1)) {
      final at = attribute.indexOf('=');
      final key = (at < 0 ? attribute : attribute.substring(0, at))
          .trim()
          .toLowerCase();
      final argument = at < 0 ? '' : attribute.substring(at + 1).trim();
      switch (key) {
        case 'expires':
          try {
            expires = HttpDate.parse(argument);
          } on Object {
            expires = null;
          }
        case 'max-age':
          maxAge = RegExp(r'^-?[0-9]{1,10}$').hasMatch(argument)
              ? int.parse(argument)
              : maxAge;
        case 'domain':
          var domain = argument.toLowerCase();
          if (domain.startsWith('.')) domain = domain.substring(1);
          if (domain.isNotEmpty && domain != _host) return null;
        case 'path':
          path = argument.startsWith('/') ? argument : null;
        case 'secure':
          secure = true;
      }
    }
    if (secure && !_https) return null;
    final DateTime? until = maxAge != null
        ? now.add(Duration(seconds: maxAge))
        : expires;
    return _JarCookie(
      name: name,
      value: value,
      path: path ?? _defaultPath(requestUri.path),
      expires: until,
      secure: secure,
      deletes: until != null && !until.isAfter(now),
    );
  }

  static String _defaultPath(String path) {
    if (!path.startsWith('/')) return '/';
    final last = path.lastIndexOf('/');
    return last <= 0 ? '/' : path.substring(0, last);
  }

  static bool _pathMatches(String requestPath, String cookiePath) =>
      requestPath == cookiePath ||
      (requestPath.startsWith(cookiePath) &&
          (cookiePath.endsWith('/') ||
              requestPath.codeUnitAt(cookiePath.length) == 0x2F));

  static bool _tokenChar(int c) =>
      c > 0x20 && c < 0x7F && !'()<>@,;:\\"/[]?={}'.codeUnits.contains(c);

  static bool _cookieOctet(int c) =>
      c == 0x21 ||
      (c >= 0x23 && c <= 0x2B) ||
      (c >= 0x2D && c <= 0x3A) ||
      (c >= 0x3C && c <= 0x5B) ||
      (c >= 0x5D && c <= 0x7E);

  @override
  String toString() => 'NativeAnimusCookieJar(${_cookies.length})';
}

final class _JarCookie {
  const _JarCookie({
    required this.name,
    required this.value,
    required this.path,
    required this.expires,
    required this.secure,
    required this.deletes,
  });
  final String name;
  final String value;
  final String path;
  final DateTime? expires;
  final bool secure;
  final bool deletes;
}

final class _Ceremony {
  _Ceremony(this.window, this.presenter, this.jar, this.client);
  final AnimusSignInWindow window;
  final AnimusSignInPresenter presenter;
  final NativeAnimusCookieJar jar;
  final HttpClient client;
  final Completer<AnimusSignInEnd> stopped = Completer<AnimusSignInEnd>();
  Timer? ticker;
  AnimusSignInEnd? end;
  bool asking = false;
  bool cancelled = false;
  bool finished = false;
  int sinceAction = 0;

  /// Wakes every guarded wait and aborts the request in flight.
  void stop(AnimusSignInEnd reason) {
    end ??= reason;
    if (!stopped.isCompleted) stopped.complete(end);
    client.close(force: true);
    jar.clear();
  }
}

final class _Ending implements Exception {
  const _Ending(this.end);
  final AnimusSignInEnd end;
  @override
  String toString() => 'Animus sign-in ended: ${end.name}';
}

final class _Reply {
  const _Reply({
    required this.status,
    required this.location,
    required this.setCookies,
    required this.json,
  });
  final int status;
  final String? location;
  final List<String> setCookies;
  final Map<String, dynamic>? json;
  bool get isRedirect => status >= 300 && status < 400;
}

String? _originOf(Uri uri) {
  if ((uri.scheme != 'http' && uri.scheme != 'https') ||
      !uri.hasAuthority ||
      uri.host.isEmpty) {
    return null;
  }
  try {
    return uri.origin;
  } on Object {
    return null;
  }
}

bool _isCallback(String location, String redirect) =>
    location == redirect ||
    location.startsWith('$redirect?') ||
    location.startsWith('$redirect#');

/// `application/x-www-form-urlencoded` pairs in order, like Python's
/// `parse_qsl(keep_blank_values=True)`. Throws [FormatException] on a bad
/// escape.
List<(String, String)> _pairs(String query) => [
  for (final part in query.split('&'))
    if (part.isNotEmpty)
      () {
        final at = part.indexOf('=');
        return (
          Uri.decodeQueryComponent(at < 0 ? part : part.substring(0, at)),
          at < 0 ? '' : Uri.decodeQueryComponent(part.substring(at + 1)),
        );
      }(),
];

/// A flat JSON object of strings, written straight into one buffer so the
/// caller can zero it: no intermediate body string or growing copies.
Uint8List _jsonBytes(List<(String, String)> fields) {
  var length = 2 + (fields.isEmpty ? 0 : fields.length - 1);
  for (final (key, value) in fields) {
    length += _escapedLength(key) + 1 + _escapedLength(value);
  }
  final out = Uint8List(length);
  var at = 0;
  out[at++] = 0x7B;
  for (var i = 0; i < fields.length; i++) {
    if (i > 0) out[at++] = 0x2C;
    at = _writeEscaped(out, at, fields[i].$1);
    out[at++] = 0x3A;
    at = _writeEscaped(out, at, fields[i].$2);
  }
  out[at++] = 0x7D;
  assert(at == length);
  return out;
}

int _escapedLength(String text) {
  var length = 2;
  for (final rune in text.runes) {
    length += _runeLength(rune);
  }
  return length;
}

int _runeLength(int rune) {
  if (rune == 0x22 || rune == 0x5C) return 2;
  if (rune < 0x20) return 6;
  if (rune < 0x80) return 1;
  if (rune < 0x800) return 2;
  if (rune >= 0xD800 && rune <= 0xDFFF) return 3; // lone surrogate → U+FFFD
  if (rune < 0x10000) return 3;
  return 4;
}

int _writeEscaped(Uint8List out, int at, String text) {
  const hex = '0123456789abcdef';
  out[at++] = 0x22;
  for (var rune in text.runes) {
    if (rune == 0x22 || rune == 0x5C) {
      out[at++] = 0x5C;
      out[at++] = rune;
    } else if (rune < 0x20) {
      out[at++] = 0x5C;
      out[at++] = 0x75;
      out[at++] = 0x30;
      out[at++] = 0x30;
      out[at++] = hex.codeUnitAt(rune >> 4);
      out[at++] = hex.codeUnitAt(rune & 15);
    } else if (rune < 0x80) {
      out[at++] = rune;
    } else if (rune < 0x800) {
      out[at++] = 0xC0 | (rune >> 6);
      out[at++] = 0x80 | (rune & 0x3F);
    } else {
      if (rune >= 0xD800 && rune <= 0xDFFF) rune = 0xFFFD;
      if (rune < 0x10000) {
        out[at++] = 0xE0 | (rune >> 12);
        out[at++] = 0x80 | ((rune >> 6) & 0x3F);
        out[at++] = 0x80 | (rune & 0x3F);
      } else {
        out[at++] = 0xF0 | (rune >> 18);
        out[at++] = 0x80 | ((rune >> 12) & 0x3F);
        out[at++] = 0x80 | ((rune >> 6) & 0x3F);
        out[at++] = 0x80 | (rune & 0x3F);
      }
    }
  }
  out[at++] = 0x22;
  return at;
}
