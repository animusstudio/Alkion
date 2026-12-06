import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:alkion/animus/adapters/auth.dart';
import 'package:alkion/animus/adapters/browser_port.dart';
import 'package:alkion/animus/adapters/composite_browser.dart';
import 'package:alkion/animus/adapters/native_sign_in.dart';
import 'package:alkion/animus/adapters/sign_in_presenter.dart';
import 'package:alkion/animus/config.dart';
import 'package:alkion/animus/contracts.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:oidc/oidc.dart' show OidcAuthorizeRequest;

import 'auth_fixture.dart';
import 'native_sign_in_support.dart';
import 'support.dart';

/// The fixture profile: private HTTP on Android, as the LAN build uses it,
/// with generic public values. Its fingerprint is pinned below.
Map<String, String> nativeValues() =>
    syntheticAnimusValues(platform: AnimusPlatform.android)
      ..['ALKION_ANIMUS_ALLOW_PRIVATE_HTTP'] = 'true'
      ..['ALKION_ANIMUS_API_ORIGIN'] = 'http://api.example.test'
      ..['ALKION_ANIMUS_ISSUER'] = fixtureIssuer
      ..['ALKION_ANIMUS_CLIENT_ID'] = 'test-client';

AnimusConfig nativeConfig() => AnimusConfig.fromEnvironment(
  nativeValues(),
  platform: AnimusPlatform.android,
)!;

/// The capture with the SDK's real authorize query in place of the
/// redactor's placeholders, the way the provider echoes whatever it gets.
List<CapturedExchange> liveCapture(
  List<CapturedExchange> capture,
  String liveUrl,
) {
  final captured = Uri.parse(capture.first.url).query;
  final live = Uri.parse(liveUrl);
  final state = live.queryParameters['state']!;
  String map(String text) => text
      .replaceAll(
        animusQuotePlus(animusQuotePlus(captured)),
        animusQuotePlus(animusQuotePlus(live.query)),
      )
      .replaceAll(animusQuotePlus(captured), animusQuotePlus(live.query))
      .replaceAll(captured, live.query)
      .replaceAll('state=state-1', 'state=${animusQuotePlus(state)}');
  return [for (final exchange in capture) exchange.rewrite(map)];
}

/// Records what the SDK's own requests carry (the token POST included).
final class _Recording extends http.BaseClient {
  _Recording(this.inner, this.headers);
  final http.Client inner;
  final List<Map<String, String>> headers;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    headers.add({...request.headers});
    return inner.send(request);
  }

  @override
  void close() => inner.close();
}

void main() {
  late AuthFixture fixture;
  final servers = <ReplayServer>[];
  final closers = <Future<void> Function()>[];
  final sdkHeaders = <Map<String, String>>[];

  setUp(() async {
    fixture = AuthFixture(config: nativeConfig());
    await fixture.initialize();
    fixture
      ..authorizationEndpoint = '$fixtureOrigin/application/o/authorize/'
      ..tokenEndpoint = '$fixtureOrigin/application/o/token/'
      ..jwksEndpoint = '${fixtureIssuer}jwks/'
      ..revocationEndpoint = '$fixtureOrigin/application/o/revoke/';
    sdkHeaders.clear();
  });

  tearDown(() async {
    for (final close in closers.reversed) {
      await close();
    }
    closers.clear();
    for (final server in servers) {
      await server.close();
    }
    servers.clear();
    await fixture.close();
  });

  Matcher failure(AnimusAuthFailureKind kind) =>
      throwsA(isA<AnimusAuthFailure>().having((f) => f.kind, 'kind', kind));

  Future<
    ({
      OidcAnimusAuth auth,
      ReplayServer server,
      NativeAnimusSignIn native,
      List<NativeAnimusCookieJar> jars,
    })
  >
  build(
    String capture, {
    AnimusSignInPresenter? presenter,
    Duration signInTimeout = const Duration(seconds: 360),
    TestClocks? clocks,
    Duration tick = const Duration(milliseconds: 20),
  }) async {
    final script = loadCapture(capture);
    final server = await ReplayServer.start(List.of(script));
    servers.add(server);
    server.onFirst = (url) {
      fixture.browser.lastAuthorization = Uri.parse(url);
      server.script.setAll(0, liveCapture(script, url));
    };
    final jars = <NativeAnimusCookieJar>[];
    final native = NativeAnimusSignIn(
      issuer: Uri.parse(fixtureIssuer),
      presenter: () => presenter,
      httpClientFactory: server.client,
      wallClock: clocks?.wall,
      monotonicClock: clocks?.monotonic,
      tick: tick,
      onJar: jars.add,
    );
    final auth = OidcAnimusAuth(
      scope: fixture.scope,
      secrets: fixture.secrets,
      browser: CompositeAnimusBrowser(browser: fixture.browser, native: native),
      httpClientFactory: () => _Recording(fixture.client(), sdkHeaders),
      signInTimeout: signInTimeout,
    );
    closers.add(auth.close);
    return (auth: auth, server: server, native: native, jars: jars);
  }

  test(
    'in-app sign-in: the real SDK exchanges the native callback with '
    'PKCE, no browser, no Cookie on the token POST, nothing retained',
    () async {
      final presenter = ScriptedPresenter([credentials(), code()]);
      final run = await build('happy', presenter: presenter);
      final session = await run.auth.authorize();
      expect(session, isNotNull);
      expect(session!.identity.subject, fixture.subject);
      expect(fixture.browser.launches, 0);
      expect(fixture.exchanges, 1);
      expect(fixture.validPkce, isTrue);
      expect(presenter.screens, ['credentials', 'code']);
      expect(presenter.ends, isEmpty);
      expect(run.server.received, hasLength(8));
      final query = Uri.parse(
        '$fixtureOrigin${run.server.received.first.target}',
      ).queryParametersAll;
      expect(query['prompt'], ['login']);
      expect(query['code_challenge_method'], ['S256']);
      expect(query.containsKey('max_age'), isFalse);
      for (final headers in sdkHeaders) {
        expect(
          headers.keys.map((k) => k.toLowerCase()),
          isNot(contains('cookie')),
        );
      }
      expect(fixture.secrets.values, isEmpty);
      expect(run.jars.single.isEmpty, isTrue);
    },
  );

  test(
    'routing: native only for signIn with a presenter; signInBrowser, '
    'no presenter and enrollment use the browser with prompt=login',
    () async {
      // The adapter asks for native only on a plain sign-in.
      final plain = OidcAnimusAuth(
        scope: fixture.scope,
        secrets: fixture.secrets,
        browser: fixture.browser,
        httpClientFactory: fixture.client,
      );
      closers.add(plain.close);
      await plain.authorize();
      await plain.authorize(intent: AnimusAuthIntent.signInBrowser);
      expect(fixture.browser.nativeRequests, [true, false]);
      fixture.browser.nativeRequests.clear();
      fixture.browser.launches = 0;

      final run = await build('happy');
      // No presenter registered: a plain sign-in falls back to the browser.
      expect(await run.auth.authorize(), isNotNull);
      expect(fixture.browser.launches, 1);
      expect(run.server.received, isEmpty);

      final presenter = ScriptedPresenter([credentials(), code()]);
      final withPresenter = await build('happy', presenter: presenter);
      expect(
        await withPresenter.auth.authorize(
          intent: AnimusAuthIntent.signInBrowser,
        ),
        isNotNull,
      );
      expect(fixture.browser.launches, 2);
      expect(fixture.browser.lastAuthorization!.queryParametersAll['prompt'], [
        'login',
      ]);
      expect(withPresenter.server.received, isEmpty);
      expect(presenter.steps, isEmpty);
    },
  );

  test('signInBrowser is held to the same prepared request as signIn', () {
    final config = nativeConfig();
    OidcAuthorizeRequest request({List<String>? prompt}) =>
        OidcAuthorizeRequest(
          responseType: const ['code'],
          clientId: config.clientId,
          redirectUri: config.redirectUri,
          scope: const ['openid'],
          state: 's',
          nonce: 'n',
          codeChallenge: 'c',
          codeChallengeMethod: 'S256',
          prompt: prompt,
        );
    for (final intent in [
      AnimusAuthIntent.signIn,
      AnimusAuthIntent.signInBrowser,
    ]) {
      expect(
        animusAuthorizeRequestAccepted(
          request(prompt: ['login']),
          config,
          intent,
        ),
        isTrue,
      );
      expect(
        animusAuthorizeRequestAccepted(request(), config, intent),
        isFalse,
      );
      expect(
        animusAuthorizeRequestAccepted(
          request(prompt: ['consent']),
          config,
          intent,
        ),
        isFalse,
      );
    }
    expect(
      animusAuthorizeRequestAccepted(
        request(),
        config,
        AnimusAuthIntent.createAccount,
      ),
      isTrue,
    );
  });

  for (final (capture, kind) in [
    ('notice-outside-group', AnimusAuthFailureKind.refused),
    ('no-device', AnimusAuthFailureKind.refused),
    ('rollback-first-prompt', AnimusAuthFailureKind.unsupported),
  ]) {
    test(
      '$capture maps to ${kind.name}, with no exchange and no session',
      () async {
        final presenter = ScriptedPresenter([credentials(), code()]);
        final run = await build(capture, presenter: presenter);
        await expectLater(run.auth.authorize(), failure(kind));
        expect(fixture.exchanges, 0);
        expect(fixture.browser.launches, 0);
        expect(fixture.secrets.values, isEmpty);
        expect(run.jars.single.isEmpty, isTrue);
      },
    );
  }

  test('an unreachable server maps to unavailable', () async {
    final presenter = ScriptedPresenter([credentials(), code()]);
    final run = await build('happy', presenter: presenter);
    run.server.dropIndex = 0;
    await expectLater(
      run.auth.authorize(),
      failure(AnimusAuthFailureKind.unavailable),
    );
    expect(presenter.ends, [AnimusSignInEnd.unavailable]);
  });

  test('a submit with under 5 s left maps to timed out', () async {
    final clocks = TestClocks();
    final presenter = ScriptedPresenter([
      (AnimusSignInStep _) {
        clocks.advance(const Duration(seconds: 297));
        return credentials();
      },
    ]);
    final run = await build('happy', presenter: presenter, clocks: clocks);
    await expectLater(
      run.auth.authorize(),
      failure(AnimusAuthFailureKind.timedOut),
    );
    expect(run.server.received, hasLength(2));
    expect(fixture.exchanges, 0);
  });

  test('Back during a request is a plain cancel', () async {
    final presenter = ScriptedPresenter([credentials(), code()]);
    final run = await build('happy', presenter: presenter);
    run.server
      ..holdIndex = 2
      ..hold = Completer<void>();
    final pending = run.auth.authorize();
    await run.server.arrived(2);
    presenter.abort!();
    expect(await pending, isNull);
    run.server.hold!.complete();
    expect(presenter.ends, [AnimusSignInEnd.cancelled]);
    expect(run.jars.single.isEmpty, isTrue);
    expect(fixture.exchanges, 0);
  });

  group('D8 through the composite', () {
    test('a native sign-in frozen past the outer bound with its window '
        'elapsed is timed out, and the ceremony is dropped', () async {
      final clocks = TestClocks();
      final presenter = ScriptedPresenter([credentials(), code()])
        ..gate = Completer<void>();
      final run = await build(
        'happy',
        presenter: presenter,
        clocks: clocks,
        signInTimeout: const Duration(seconds: 1),
        // Only the outer bound may notice: the port's own tick never runs.
        tick: const Duration(hours: 1),
      );
      final outcome = expectLater(
        run.auth.authorize(),
        failure(AnimusAuthFailureKind.timedOut),
      );
      await presenter.asked(0);
      expect(run.native.authorizePending, isTrue);
      clocks.advance(const Duration(seconds: 301), monotonicToo: false);
      await outcome;
      expect(presenter.ends, [AnimusSignInEnd.cancelled]);
      expect(run.jars.single.isEmpty, isTrue);
      presenter.gate!.complete();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(run.server.received, hasLength(2));
      expect(fixture.exchanges, 0);
    });

    test('a hung native request inside its window is unavailable at the '
        'outer bound, and the request is dropped', () async {
      final presenter = ScriptedPresenter([credentials(), code()]);
      final run = await build(
        'happy',
        presenter: presenter,
        signInTimeout: const Duration(seconds: 1),
      );
      run.server
        ..holdIndex = 2
        ..hold = Completer<void>();
      await expectLater(
        run.auth.authorize(),
        failure(AnimusAuthFailureKind.unavailable),
      );
      expect(presenter.ends, [AnimusSignInEnd.cancelled]);
      expect(run.jars.single.isEmpty, isTrue);
      run.server.hold!.complete();
    });

    for (final (label, action)
        in <(String, Future<void> Function(OidcAnimusAuth))>[
          ('Connect pre-clear', (auth) => auth.clearForConnect()),
          ('cancel', (auth) => auth.cancel()),
          ('sign-out', (auth) async => auth.signOut()),
          ('close', (auth) => auth.close()),
        ]) {
      test(
        '$label during a native request cancels it and drops the jar',
        () async {
          final presenter = ScriptedPresenter([credentials(), code()]);
          final run = await build('happy', presenter: presenter);
          run.server
            ..holdIndex = 2
            ..hold = Completer<void>();
          final pending = run.auth.authorize();
          final settled = expectLater(
            pending,
            throwsA(isA<AnimusAuthFailure>()),
          );
          await run.server.arrived(2);
          await action(run.auth);
          await settled;
          expect(presenter.ends, [AnimusSignInEnd.cancelled]);
          expect(run.jars.single.isEmpty, isTrue);
          expect(run.native.authorizePending, isFalse);
          run.server.hold!.complete();
          await Future<void>.delayed(const Duration(milliseconds: 50));
          expect(run.server.received, hasLength(3));
          expect(fixture.exchanges, 0);
        },
      );
    }
  });

  test(
    'the runtime default is the composite port; construction does no I/O',
    () {
      final browser = animusDefaultBrowser(nativeConfig());
      expect(browser, isA<CompositeAnimusBrowser>());
      expect(browser.authorizePending, isFalse);
      expect(browser.windowElapsed, isFalse);
    },
  );

  test('a late-unwinding earlier call never clears the active port of a '
      'newer call', () async {
    final browser = _HeldPort();
    final composite = CompositeAnimusBrowser(
      browser: browser,
      native: NativeAnimusSignIn(issuer: Uri.parse(fixtureIssuer)),
    );
    final uri = Uri.parse('$fixtureOrigin/application/o/authorize/?a=1');
    final redirect = Uri.parse(fixtureRedirect);
    final first = composite.authorize(
      authorizationUri: uri,
      redirectUri: redirect,
    );
    final second = composite.authorize(
      authorizationUri: uri,
      redirectUri: redirect,
    );
    expect(browser.pending, hasLength(2));
    browser.pending.first.complete(null);
    expect(await first, isNull);
    expect(composite.authorizePending, isTrue, reason: 'second still runs');
    browser.elapsed = true;
    expect(composite.windowElapsed, isTrue);
    browser.pending.last.complete(null);
    expect(await second, isNull);
    expect(composite.authorizePending, isFalse);
  });

  test('the presenter registry holds one presenter', () {
    final registry = AnimusSignInPresenters();
    final one = ScriptedPresenter([]), two = ScriptedPresenter([]);
    registry.register(one);
    registry.unregister(two);
    expect(registry.current, same(one));
    registry.register(two);
    registry.unregister(one);
    expect(registry.current, same(two));
    registry.unregister(two);
    expect(registry.current, isNull);
  });

  test('the fixture profile fingerprint and storage key are byte-identical '
      'to the base tree (no config change)', () {
    // Pinned at Alkion d99543a8, before this change, as base64 of the
    // SHA-256 digests.
    List<int> bytes(String hex) => [
      for (var i = 0; i < hex.length; i += 2)
        int.parse(hex.substring(i, i + 2), radix: 16),
    ];
    final config = nativeConfig();
    expect(
      base64.encode(bytes(config.fingerprint)),
      'Ytzp3pgsjaHQ7XkdrhVa/2rV+qKve9IdOsxwQzgT+ss=',
    );
    final key = syntheticAnimusScope(config: config).storageKey;
    expect(key, startsWith('alkion.animus.v1.'));
    expect(
      base64.encode(bytes(key.substring('alkion.animus.v1.'.length))),
      'HS6+21gNebBSwTCouX26IqNIiqta9EkhLBVKDnErOM4=',
    );
  });

  test('import boundaries: lib/ never imports tool/, and the sign-in core '
      'is Flutter-free', () {
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      expect(
        entity.readAsStringSync(),
        isNot(matches(RegExp(r'''import\s+['"][^'"]*tool/'''))),
        reason: entity.path,
      );
    }
    for (final core in [
      'browser_port.dart',
      'sign_in_window.dart',
      'sign_in_presenter.dart',
      'native_sign_in.dart',
      'composite_browser.dart',
    ]) {
      final text = File('lib/animus/adapters/$core').readAsStringSync();
      expect(text, isNot(contains('package:flutter')), reason: core);
      expect(text, isNot(contains('dart:ui')), reason: core);
      for (final match in RegExp(
        r'''^import\s+'([^']+)';''',
        multiLine: true,
      ).allMatches(text)) {
        final target = match.group(1)!;
        expect(
          target.startsWith('dart:') ||
              target.startsWith('package:meta/') ||
              const {
                'browser_port.dart',
                'sign_in_window.dart',
                'sign_in_presenter.dart',
                'native_sign_in.dart',
              }.contains(target),
          isTrue,
          reason: '$core imports $target',
        );
      }
    }
  });
}

/// A browser port whose calls stay open until a test completes them.
final class _HeldPort implements AnimusBrowserPort {
  final pending = <Completer<Uri?>>[];
  bool elapsed = false;

  @override
  Future<Uri?> authorize({
    required Uri authorizationUri,
    required Uri redirectUri,
    bool native = false,
  }) {
    final call = Completer<Uri?>();
    pending.add(call);
    return call.future;
  }

  @override
  bool get authorizePending => pending.any((call) => !call.isCompleted);

  @override
  bool get windowElapsed => authorizePending && elapsed;

  @override
  Future<void> cancel() async {}

  @override
  Future<void> close() async {}
}
