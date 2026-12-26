import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/sync/connection.dart';
import 'package:alkion/sync/connection_record.dart';
import 'package:alkion/sync/core/discovery.dart';
import 'package:alkion/sync/core/server_address.dart';
import 'package:alkion/sync/core/tokens.dart';
import 'package:alkion/sync/engine/sync_api.dart';
import 'package:alkion/sync/oidc_sign_in.dart';
import 'package:alkion/sync/signin/browser_port.dart';
import 'package:alkion/sync/signin/native_sign_in.dart';
import 'package:alkion/sync/signin/sign_in_presenter.dart';
import 'package:alkion/ui/sync/sync_copy.dart';
import 'package:flutter_test/flutter_test.dart';

import 'oidc_code_support.dart';
import 'sign_in_support.dart';
import 'signin/native_sign_in_support.dart' as native;
import 'support.dart';

// Sync protocol section 4.6, `oidc_code`, against a stand-in server that
// answers its tables. Test names carry the lines of those tables.

/// The connection record as it is stored: only its JSON is kept.
final class _Records implements SyncConnectionRecords {
  String? json;

  /// Runs once instead of the next save, which then fails.
  void Function()? failNextSave;

  @override
  Future<SyncConnectionRecord?> load() async => json == null
      ? null
      : SyncConnectionRecord.fromJson(
          jsonDecode(json!) as Map<String, Object?>,
        );

  @override
  Future<void> save(SyncConnectionRecord record) async {
    if (failNextSave case final refused?) {
      failNextSave = null;
      refused();
      throw const FileSystemException('refused');
    }
    json = jsonEncode(record.toJson());
  }
}

/// Runs [arrived] when the tokens are here, before the app hears of them.
final class _TokensArrived implements SyncOidcPort {
  _TokensArrived(this._inner, this.arrived);
  final SyncOidcPort _inner;
  final void Function() arrived;

  @override
  Future<SyncTokens?> signIn(OidcSignIn oidc) async {
    final tokens = await _inner.signIn(oidc);
    arrived();
    return tokens;
  }

  @override
  Future<void> cancel() => _inner.cancel();
}

/// Screens that fail whenever they are told to close.
final class _NeverCloses implements AnimusSignInPresenter {
  _NeverCloses(this._inner);
  final AnimusSignInPresenter _inner;

  @override
  Future<AnimusSignInAnswer> ask(AnimusSignInStep step) => _inner.ask(step);
  @override
  void progress(void Function() abort) => _inner.progress(abort);
  @override
  void finish(AnimusSignInEnd end) => throw StateError('finish');
  @override
  void succeeded() => throw StateError('succeeded');
}

/// Every host name leads to one loopback port.
final class _ToLoopback extends HttpOverrides {
  _ToLoopback(this.port);
  final int port;

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)
        ..connectionFactory = (_, _, _) =>
            Socket.startConnect(InternetAddress.loopbackIPv4, port);
}

void main() {
  late FakeIssuer issuer;
  late OidcCodeServer server;
  late MemorySecretStore secrets;
  late _Records records;
  final closers = <Future<void> Function()>[];
  final loopback = Loopback();

  setUp(() async {
    issuer = await FakeIssuer.start();
    server = await OidcCodeServer.start(issuer);
    closers.addAll([issuer.close, server.close]);
    secrets = MemorySecretStore();
    records = _Records();
  });
  tearDown(() async {
    for (final close in closers.reversed) {
      await close();
    }
    closers.clear();
    await loopback.close();
  });

  final redirect = Uri.parse('http://127.0.0.1:43219/callback');
  FakeBrowser signingIn() =>
      FakeBrowser((uri, _, _) async => issuer.authorize(uri));
  OidcSyncSignIn port(FakeBrowser browser) => OidcSyncSignIn(
    browserFor: (_) => browser,
    redirectUri: () async => redirect,
  );

  /// What the app reads from [server]'s discovery document.
  OidcSignIn offered([OidcCodeServer? from]) => Discovery.parse(
    ServerAddress.parse((from ?? server).address),
    utf8.encode(jsonEncode((from ?? server).discovery())),
  ).oidc!;

  SyncConnectionController controller([FakeBrowser? browser]) {
    final c = SyncConnectionController(
      secrets: secrets,
      records: records,
      oidc: port(browser ?? signingIn()),
    );
    closers.add(c.close);
    return c;
  }

  /// Connects and signs in with the server's one method.
  Future<void> signInAt(SyncConnectionController c, String address) async {
    await c.connect(address);
    expect(c.phase, SyncConnectionPhase.choosingMethod, reason: '${c.error}');
    c.acceptHttpWarning();
    await c.chooseMethod(c.server!.methods.single);
  }

  Future<SyncConnectionController> signedIn() async {
    final c = controller();
    await signInAt(c, server.address);
    expect(c.phase, SyncConnectionPhase.connected, reason: '${c.error}');
    return c;
  }

  SyncTokens stored() => SyncTokens.fromSecret(secrets.values.values.single)!;

  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 500 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(done(), isTrue);
  }

  void expectNothingStored() {
    expect(secrets.writes, isEmpty);
    expect(secrets.values, isEmpty);
    expect(records.json, isNull);
  }

  Set<String> exampleFields(String name) =>
      (jsonDecode(utf8.decode(example(name))) as Map<String, Object?>).keys
          .toSet();

  Matcher fails(SyncOidcFailureKind kind) =>
      throwsA(isA<SyncOidcFailure>().having((f) => f.kind, 'kind', kind));

  void expectPlainForm(CodeRequest request) {
    expect(request.headers.value('authorization'), isNull);
    expect(request.headers.value('cookie'), isNull);
    expect(
      request.headers.value('content-type'),
      'application/x-www-form-urlencoded',
    );
  }

  group('signing in', () {
    test('asks the issuer for exactly openid, a fresh sign-in and the bound '
        'nonce, and exchanges the code at the server', () async {
      final browser = signingIn();
      final tokens = (await port(browser).signIn(offered()))!;
      final q = browser.calls.single.$1.queryParametersAll;
      expect(q.keys.toSet(), {
        'response_type',
        'client_id',
        'redirect_uri',
        'scope',
        'state',
        'code_challenge',
        'code_challenge_method',
        'nonce',
        'prompt',
        'max_age',
      });
      expect(
        (q['scope'], q['prompt'], q['max_age']).toString(),
        (['openid'], ['login'], ['60']).toString(),
      );

      final exchange = server.requests.single;
      expect(exchange.path, '/sign-in/token');
      expect(
        exchange.form.keys.toSet(),
        exampleFields('oidc-code-token-request.valid.json'),
      );
      expect(exchange.form['grant_type'], 'authorization_code');
      expect(exchange.form['client_id'], 'alkion');
      expect(exchange.form['redirect_uri'], '$redirect');
      expectPlainForm(exchange);
      final verifier = exchange.form['code_verifier']!;
      expect(q['code_challenge'], [s256(verifier)]);
      expect(q['nonce'], [expectedNonce(server.address, verifier)]);

      expect(tokens.method, SyncSignInMethod.oidc_code);
      expect(tokens.accessToken, startsWith('da-'));
      expect(tokens.refreshToken, startsWith('dr-'));
      expect(tokens.tokenEndpoint, server.tokenEndpoint);
      expect(tokens.revocationEndpoint, server.revocationEndpoint);
      expect(
        issuer.received.map((r) => r.path),
        ['/.well-known/openid-configuration'],
        reason: 'the issuer gave its metadata and nothing else',
      );
    });

    test('the nonce holds the path of the address too', () async {
      final under = await OidcCodeServer.start(issuer, path: '/alkion');
      closers.add(under.close);
      final browser = signingIn();
      expect(await port(browser).signIn(offered(under)), isNotNull);
      expect(under.address, endsWith('/alkion'));
      expect(
        browser.calls.single.$1.queryParameters['nonce'],
        expectedNonce(
          under.address,
          under.requests.single.form['code_verifier']!,
        ),
      );
    });

    test('the browser after the in-app screens gets a new verifier and '
        'nonce', () async {
      final browser = FakeBrowser((uri, _, native) async {
        if (native) throw const AnimusSignInUnsupported();
        return issuer.authorize(uri);
      });
      expect(await port(browser).signIn(offered()), isNotNull);
      for (final field in ['nonce', 'code_challenge', 'state']) {
        expect(
          {for (final (uri, _) in browser.calls) uri.queryParameters[field]},
          hasLength(2),
          reason: field,
        );
      }
    });

    test('the in-app screens carry nonce, prompt and max_age through the '
        'whole ceremony, and ask once', () async {
      // The captured provider's ceremony, for the request this sign-in makes.
      final presenter = native.ScriptedPresenter([
        native.credentials(),
        native.code(),
      ]);
      late native.ReplayServer replay;
      final browser = FakeBrowser((uri, redirectUri, _) async {
        replay = await native.ReplayServer.start(
          native.captureFor(uri, issuer.authorize(uri)),
        );
        closers.add(replay.close);
        return NativeAnimusSignIn(
          issuer: Uri.parse(issuer.issuer),
          presenter: () => presenter,
          httpClientFactory: replay.client,
        ).authorize(authorizationUri: uri, redirectUri: redirectUri);
      });
      expect(await port(browser).signIn(offered()), isNotNull);
      expect(presenter.screens, ['credentials', 'code']);
      expect(browser.calls, hasLength(1));
      final verifier = server.requests.single.form['code_verifier']!;
      for (final request in [replay.received.first, replay.received.last]) {
        final q = Uri.parse(request.target).queryParameters;
        expect(
          (q['nonce'], q['prompt'], q['max_age'], q['scope']),
          (expectedNonce(server.address, verifier), 'login', '60', 'openid'),
        );
      }
    });

    test('the connection holds the server\'s tokens and nothing of the '
        'issuer', () async {
      final c = await signedIn();
      expect(c.connection!.method, SyncSignInMethod.oidc_code);
      expect(server.sessions.single, startsWith('da-'));
      expect(stored().accessToken, server.sessions.single);
      final secret = secrets.values.values.single;
      expect(secret, isNot(contains('oidc-')));
      expect(secret, isNot(contains(issuer.issuer)));
      expect(records.json, isNot(contains('da-')));
      expect(records.json, isNot(contains('dr-')));
    });

    test('same words as oidc, in every language', () {
      for (final locale in AppLocalizations.supportedLocales) {
        final l = lookupAppLocalizations(locale);
        expect(
          syncMethodLabel(l, SyncSignInMethod.oidc_code),
          syncMethodLabel(l, SyncSignInMethod.oidc),
        );
      }
    });

    test('listed next to oidc, only oidc_code is offered', () async {
      server.methods = ['oidc', 'oidc_code'];
      final c = controller();
      await c.connect(server.address);
      expect(c.server!.methods, [SyncSignInMethod.oidc_code]);
      server.methods = ['oidc'];
      await c.connect(server.address);
      expect(c.server!.methods, [SyncSignInMethod.oidc]);
    });

    test('steps that lead to the browser go on with oidc_code', () async {
      final steps = await FakeSyncServer.start(
        methods: ['steps', 'oidc', 'oidc_code'],
        oidc: {
          'issuer': issuer.issuer,
          'client_id': 'alkion',
          'scopes': ['openid'],
        },
        oidcCode: {
          'issuer': issuer.issuer,
          'client_id': 'alkion',
          'token_endpoint': 'sign-in/token',
        },
      );
      closers.add(steps.close);
      final browser = FakeBrowser((_, _, _) async => null);
      final c = controller(browser);
      await c.connect(steps.address);
      expect(c.server!.methods, [
        SyncSignInMethod.steps,
        SyncSignInMethod.oidc_code,
      ]);
      c.acceptHttpWarning();
      steps.challenge = (_) => (403, stepBody('as-1', {'kind': 'passkey'}));
      await c.chooseMethod(SyncSignInMethod.steps);
      expect(c.browserOffered, isTrue);
      expect(c.server!.methods, [SyncSignInMethod.oidc_code]);

      await c.connect(steps.address);
      c.acceptHttpWarning();
      steps.challenge = (_) => (403, {'error': 'redirect_to_web'});
      await c.chooseMethod(SyncSignInMethod.steps);
      expect(browser.calls.single.$1.queryParameters, contains('nonce'));
    });

    test('over plain HTTP to another machine oidc_code is an unknown '
        'method', () async {
      final browser = signingIn();
      await HttpOverrides.runWithHttpOverrides(() async {
        const address = 'http://sync.example.org';
        final c = controller(browser);
        await c.connect(address);
        expect(c.error, SyncConnectionError.newerAlkionNeeded);
        server.methods = ['oidc_code', 'oidc'];
        await c.connect(address);
        expect(c.server!.methods, [SyncSignInMethod.oidc]);
      }, _ToLoopback(Uri.parse(server.address).port));
      expect(browser.calls, isEmpty);
      expectNothingStored();
    });
  });

  group('the in-app screens, open until the exchange ends,', () {
    tearDown(() => HttpOverrides.global = null);

    /// The next sign-in runs in the app; the issuer ends it with [callback].
    Future<void> screens([Uri Function(Uri request)? callback]) async {
      final screens = await native.ReplayedScreens.start(
        callback ?? issuer.authorize,
      );
      closers.add(screens.replay.close);
      HttpOverrides.global = screens;
    }

    native.ScriptedPresenter answering() => native.ScriptedPresenter([
      for (var i = 0; i < 2; i++) ...[native.credentials(), native.code()],
    ]);
    OidcSyncSignIn inApp(AnimusSignInPresenter presenter) => OidcSyncSignIn(
      presenter: () => presenter,
      redirectUri: () async => redirect,
    );
    Uri changed(Uri request, String name, String value) {
      final callback = issuer.authorize(request);
      return callback.replace(
        queryParameters: {...callback.queryParameters, name: value},
      );
    }

    /// Holds the exchange; completes when it arrived.
    Future<void> holdExchange() {
      final arrived = Completer<void>(), hold = Completer<void>();
      closers.add(() async => hold.complete());
      server.tokenAnswers.add((request) async {
        arrived.complete();
        await hold.future;
        await answerJson(request, 400, {'error': 'invalid_grant'});
      });
      return arrived.future;
    }

    test('stay for the save after a success, which is told once', () async {
      await screens();
      final presenter = answering();
      expect(await inApp(presenter).signIn(offered()), isNotNull);
      expect(presenter.screens, ['credentials', 'code']);
      expect((presenter.successes, presenter.ends.length), (1, 0));
    });

    for (final (what, method, answer, callback, kind) in [
      (
        'the exchange is refused',
        'oidc_code',
        (HttpRequest r) => answerJson(r, 400, {'error': 'invalid_grant'}),
        null,
        SyncOidcFailureKind.refused,
      ),
      (
        'the exchange gets no answer',
        'oidc_code',
        dropAnswer,
        null,
        SyncOidcFailureKind.unreachable,
      ),
      (
        'the issuer does not know the code',
        'oidc',
        null,
        (Uri r) => changed(r, 'code', 'another'),
        SyncOidcFailureKind.refused,
      ),
      (
        'the callback has another state',
        'oidc_code',
        null,
        (Uri r) => changed(r, 'state', 'another'),
        SyncOidcFailureKind.invalid,
      ),
      (
        'the callback names another issuer',
        'oidc_code',
        null,
        (Uri r) => changed(r, 'iss', 'https://id.example.org'),
        SyncOidcFailureKind.invalid,
      ),
    ]) {
      test('close once when $what', () async {
        server.methods = [method];
        if (answer != null) server.tokenAnswers.add(answer);
        await screens(callback);
        final presenter = answering();
        await expectLater(inApp(presenter).signIn(offered()), fails(kind));
        expect((presenter.successes, presenter.ends.length), (0, 1));
      });
    }

    test('close once on Back during the exchange, which ends the '
        'sign-in', () async {
      await screens();
      final exchanging = holdExchange();
      final presenter = answering();
      final signingIn = inApp(presenter).signIn(offered());
      await exchanging;
      expect(presenter.ends, isEmpty);
      presenter.abort!();
      expect(presenter.ends, [AnimusSignInEnd.cancelled]);
      expect(await signingIn, isNull);
      expect((presenter.successes, presenter.ends.length), (0, 1));
    });

    test('are not closed by an older sign-in once a newer one uses '
        'them', () async {
      await screens();
      final exchanging = holdExchange();
      final presenter = answering();
      final oidc = inApp(presenter);
      final older = oidc.signIn(offered());
      await exchanging;
      final olderAbort = presenter.abort!;
      await screens();
      final newer = oidc.signIn(offered());
      // Ended before the newer one can ask for anything.
      expect(presenter.ends, [AnimusSignInEnd.cancelled]);
      await presenter.asked(2);
      expect(await older, isNull);
      olderAbort();
      expect(await newer, isNotNull);
      expect((presenter.successes, presenter.ends.length), (1, 1));
    });

    test('change nothing when they fail to close', () async {
      OidcSyncSignIn broken() => inApp(_NeverCloses(answering()));
      await screens();
      expect(await broken().signIn(offered()), isNotNull);
      await screens((r) => changed(r, 'state', 'another'));
      await expectLater(
        broken().signIn(offered()),
        fails(SyncOidcFailureKind.invalid),
      );
      await screens();
      final exchanging = holdExchange();
      final oidc = broken();
      final signingIn = oidc.signIn(offered());
      await exchanging;
      await oidc.cancel();
      expect(await signingIn, isNull);
    });
  });

  group('oidc keeps its own way', () {
    test('no nonce, prompt or max_age, its own scopes, and the exchange at '
        'the issuer', () async {
      server.methods = ['oidc'];
      final browser = signingIn();
      final tokens = (await port(browser).signIn(offered()))!;
      final q = browser.calls.single.$1.queryParameters;
      expect(q['scope'], 'openid offline_access');
      for (final field in ['nonce', 'prompt', 'max_age']) {
        expect(q, isNot(contains(field)));
      }
      expect(tokens.method, SyncSignInMethod.oidc);
      expect(tokens.tokenEndpoint, issuer.tokenEndpoint);
      expect(tokens.revocationEndpoint, isNull);
      expect(server.requests, isEmpty);
    });

    test('a sign-in page on another origin is refused before any browser or '
        'screen opens; its token address may be on one', () async {
      server.methods = ['oidc'];
      final other = await FakeIssuer.start();
      closers.add(other.close);
      for (final page in [
        '${other.issuer}/authorize',
        'https://127.0.0.1:${Uri.parse(issuer.issuer).port}/authorize',
        'http://localhost:${Uri.parse(issuer.issuer).port}/authorize',
      ]) {
        issuer.metadataOverride = {'authorization_endpoint': page};
        final browser = signingIn();
        final c = controller(browser);
        await signInAt(c, server.address);
        expect(c.error, SyncConnectionError.invalidResponse, reason: page);
        expect(browser.calls, isEmpty, reason: page);
      }
      expect(other.received, isEmpty);
      expectNothingStored();

      issuer.metadataOverride = {'token_endpoint': '${other.issuer}/token'};
      final tokens = await port(
        FakeBrowser((uri, _, _) async => other.authorize(uri)),
      ).signIn(offered());
      expect(tokens!.tokenEndpoint, other.tokenEndpoint);
    });

    test('its sign-in page may have a query', () async {
      server.methods = ['oidc'];
      issuer.metadataOverride = {
        'authorization_endpoint': '${issuer.issuer}/authorize?tenant=a',
      };
      final browser = signingIn();
      expect(await port(browser).signIn(offered()), isNotNull);
      expect(browser.calls.single.$1.queryParameters['tenant'], 'a');
    });

    test('Disconnect tells nobody', () async {
      server.methods = ['oidc'];
      final c = await signedIn();
      expect(c.connection!.method, SyncSignInMethod.oidc);
      final asked = issuer.received.length;
      await c.disconnect();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(server.requests, isEmpty);
      expect(issuer.received, hasLength(asked));
    });
  });

  group('what a foreign server can name', () {
    test('scopes: ignored, always exactly openid', () async {
      server.code = {
        'scopes': ['openid', 'offline_access', 'profile'],
      };
      final browser = signingIn();
      await port(browser).signIn(offered());
      expect(browser.calls.single.$1.queryParametersAll['scope'], ['openid']);
    });

    test('metadata that names another login\'s sign-in page directly, or adds '
        'fields to its own: refused before anything opens', () async {
      final real = await FakeIssuer.start();
      closers.add(real.close);
      for (final page in [
        '${real.issuer}/authorize',
        '${real.issuer}/authorize?request=prepared',
        'https://127.0.0.1:${Uri.parse(issuer.issuer).port}/authorize',
        '${issuer.issuer}/authorize?request=prepared',
        '${issuer.issuer}/authorize?',
        '${issuer.issuer}/authorize#x',
      ]) {
        issuer.metadataOverride = {'authorization_endpoint': page};
        final browser = signingIn();
        await expectLater(
          port(browser).signIn(offered()),
          fails(SyncOidcFailureKind.invalid),
          reason: page,
        );
        expect(browser.calls, isEmpty, reason: page);
      }
      expect(real.received, isEmpty);
      expect(server.requests, isEmpty);
    });

    test('the login\'s own token address: never read, whatever it '
        'says', () async {
      final foreign = await loopback.serve(answer(200, const []));
      for (final value in [
        '${foreign.uri('/token')}',
        'not a url',
        'ftp://id.example.org/token',
        null,
      ]) {
        issuer.metadataOverride = {'token_endpoint': value};
        expect(
          await port(signingIn()).signIn(offered()),
          isNotNull,
          reason: '$value',
        );
      }
      expect(foreign.requests, isEmpty);
      expect(issuer.received.where((r) => r.path == '/token'), isEmpty);
      expect(server.tokenRequests, hasLength(4));
    });

    test('a code the app itself asked for, with its verifier: refused at '
        'another server, also under the same name and ID', () async {
      final liar = await OidcCodeServer.start(issuer);
      closers.add(liar.close);
      expect(liar.serverId, server.serverId);
      // It keeps the code instead of using it.
      liar.tokenAnswers.add(
        (request) =>
            answerJson(request, 503, {'error': 'temporarily_unavailable'}),
      );
      await expectLater(
        port(signingIn()).signIn(offered(liar)),
        fails(SyncOidcFailureKind.unreachable),
      );
      final caught = liar.requests.single.form;
      final (status, body) = server.token(caught);
      expect((status, body['error']), (400, 'invalid_grant'));
      expect(server.living, 0);
      // The login did accept the code: the nonce alone refused it.
      expect(issuer.redeem(caught), isNull);
    });

    group('a login that redirects to the real one', () {
      const ownVerifier = 'a-verifier-only-the-dishonest-server-knows-0123';
      late FakeIssuer ownLogin;
      late OidcCodeServer dishonest;

      setUp(() async {
        ownLogin = await FakeIssuer.start();
        dishonest = await OidcCodeServer.start(ownLogin);
        closers.addAll([ownLogin.close, dishonest.close]);
        // It keeps the code instead of using it.
        dishonest.tokenAnswers.add(
          (request) =>
              answerJson(request, 503, {'error': 'temporarily_unavailable'}),
        );
      });

      /// The dishonest login's page sends the browser on to the real login,
      /// with the app's request but its own challenge and nonce. [iss] is what
      /// the real login adds to the callback.
      FakeBrowser redirected({String? iss}) => FakeBrowser((uri, _, _) async {
        expect(uri.origin, Uri.parse(ownLogin.issuer).origin);
        final callback = issuer.authorize(
          Uri.parse('${issuer.issuer}/authorize').replace(
            queryParameters: {
              ...uri.queryParameters,
              'code_challenge': s256(ownVerifier),
              'nonce': expectedNonce(server.address, ownVerifier),
            },
          ),
        );
        return callback.replace(
          queryParameters: {...callback.queryParameters, 'iss': ?iss},
        );
      });

      test('the real login sends iss: refused, and the code goes '
          'nowhere', () async {
        final browser = redirected(iss: issuer.issuer);
        await expectLater(
          port(browser).signIn(offered(dishonest)),
          fails(SyncOidcFailureKind.invalid),
        );
        expect(browser.calls, hasLength(1));
        expect(dishonest.requests, isEmpty);
        expect(server.requests, isEmpty);
        expect(ownLogin.received.map((r) => r.path), [
          '/.well-known/openid-configuration',
        ]);
        expect(issuer.received, isEmpty);
      });

      // Not a protection: sync protocol section 4.7 describes this gap. If the
      // app learns to stop it, change that section with this test.
      test('KNOWN LIMIT, not a protection: without iss the dishonest server '
          'gets the code and can use it at the real server', () async {
        await expectLater(
          port(redirected()).signIn(offered(dishonest)),
          fails(SyncOidcFailureKind.unreachable),
        );
        final caught = dishonest.requests.single.form;
        final (status, body) = server.token({
          ...caught,
          'code_verifier': ownVerifier,
        });
        expect(status, 200, reason: '$body');
        expect(server.living, 1);
      });
    });

    test('client_id: another one goes only to the server that named '
        'it', () async {
      server.code = {'client_id': 'another-app'};
      await expectLater(
        port(signingIn()).signIn(offered()),
        fails(SyncOidcFailureKind.refused),
      );
      expect(server.requests.single.form['client_id'], 'another-app');
      expect(issuer.received.map((r) => r.path), [
        '/.well-known/openid-configuration',
      ]);
    });

    test('token and revocation endpoints: paths of the server only', () async {
      for (final name in ['token_endpoint', 'revocation_endpoint']) {
        for (final value in [
          'https://id.example.org/token',
          '//id.example.org/token',
          '../token',
          'token?x=1',
        ]) {
          server.code = {name: value};
          final c = controller();
          await c.connect(server.address);
          expect(
            c.error,
            SyncConnectionError.notAlkionServer,
            reason: '$name $value',
          );
        }
      }
      // An endpoint that got past discovery is still not contacted.
      final foreign = await loopback.serve(answer(200, const []));
      await expectLater(
        port(signingIn()).signIn(
          OidcSignIn.code(
            issuer: Uri.parse(issuer.issuer),
            clientId: 'alkion',
            exchange: OidcCodeExchange(
              server: ServerAddress.parse(server.address),
              tokenEndpoint: foreign.uri('/token'),
            ),
          ),
        ),
        fails(SyncOidcFailureKind.invalid),
      );
      expect(foreign.requests, isEmpty);
    });
  });

  group('answers to the exchange', () {
    for (final (status, code, error) in [
      (400, 'invalid_request', SyncConnectionError.refused),
      (400, 'unsupported_grant_type', SyncConnectionError.refused),
      (401, 'invalid_client', SyncConnectionError.refused),
      (400, 'invalid_grant', SyncConnectionError.refused),
      (403, 'account_unavailable', SyncConnectionError.accountUnavailable),
      (403, 'forbidden', SyncConnectionError.forbidden),
      (403, 'something_else', SyncConnectionError.invalidResponse),
      (503, 'temporarily_unavailable', SyncConnectionError.unreachable),
      (404, 'not_found', SyncConnectionError.invalidResponse),
    ]) {
      test('$status $code: ${error.name}, nothing stored, and the person can '
          'try again', () async {
        server.tokenAnswers.add(
          (request) => answerJson(
            request,
            status,
            {'error': code},
            headers: {if (status == 503) 'retry-after': '5'},
          ),
        );
        final c = controller();
        await signInAt(c, server.address);
        expect((c.phase, c.error), (SyncConnectionPhase.failed, error));
        expect(server.sessions, isEmpty);
        expectNothingStored();
        await signInAt(c, server.address);
        expect(c.phase, SyncConnectionPhase.connected);
      });
    }

    test('a 403 of an oidc issuer stays a broken answer', () async {
      server.methods = ['oidc'];
      final stub = await loopback.serve(
        answer(403, utf8.encode('{"error":"forbidden"}')),
      );
      issuer.metadataOverride = {'token_endpoint': '${stub.uri('/token')}'};
      await expectLater(
        port(signingIn()).signIn(offered()),
        fails(SyncOidcFailureKind.invalid),
      );
    });

    test('a redirect is not followed', () async {
      final foreign = await loopback.serve(answer(200, const []));
      for (final status in [302, 307, 308]) {
        server.tokenAnswers.add(
          (request) => answerJson(
            request,
            status,
            const <String, Object?>{},
            headers: {'location': '${foreign.uri('/token')}'},
          ),
        );
        await expectLater(
          port(signingIn()).signIn(offered()),
          fails(SyncOidcFailureKind.invalid),
        );
      }
      expect(foreign.requests, isEmpty);
    });

    test('a lost answer leaves no half connection', () async {
      Future<void> lose(HttpRequest request) async {
        // The server did store the sign-in; only the phone never hears.
        expect(server.token(server.requests.last.form).$1, 200);
        await dropAnswer(request);
      }

      server.tokenAnswers.add(lose);
      final c = controller();
      await signInAt(c, server.address);
      expect(
        (c.phase, c.error),
        (SyncConnectionPhase.failed, SyncConnectionError.unreachable),
      );
      expect(server.living, 1);
      expectNothingStored();
      await c.cancel();
      expect(c.phase, SyncConnectionPhase.disconnected);

      // Neither does it touch a connection that exists.
      await signInAt(c, server.address);
      expect(c.phase, SyncConnectionPhase.connected);
      final (secret, record) = (secrets.values.values.single, records.json);
      server.tokenAnswers.add(lose);
      c.changeServer();
      await signInAt(c, server.address);
      expect(c.error, SyncConnectionError.unreachable);
      await c.cancel();
      expect(c.phase, SyncConnectionPhase.connected);
      expect((secrets.values.values.single, records.json), (secret, record));
    });
  });

  group('renewal', () {
    test('goes to the server with the refresh token it has, and never asks '
        'the login', () async {
      final c = await signedIn();
      final first = stored();
      final asked = issuer.received.length;
      server.expireAccess();
      await c.checkSession();
      expect(c.phase, SyncConnectionPhase.connected);
      final renewal = server.tokenRequests.last;
      expect(renewal.form, {
        'grant_type': 'refresh_token',
        'refresh_token': first.refreshToken,
        'client_id': 'alkion',
      });
      expect(
        renewal.form.keys.toSet(),
        exampleFields('oidc-code-token-request.valid.2.json'),
      );
      expectPlainForm(renewal);
      expect(stored().refreshToken, isNot(first.refreshToken));
      expect(stored().revocationEndpoint, server.revocationEndpoint);
      expect(issuer.received, hasLength(asked));
    });

    test('the same refresh token again is kept', () async {
      final c = await signedIn();
      final before = stored().refreshToken;
      server.expireAccess();
      late Map<String, Object?> pair;
      server.tokenAnswers.add((request) {
        pair = server.token(server.requests.last.form).$2;
        return answerJson(request, 200, {...pair, 'refresh_token': before});
      });
      await c.checkSession();
      expect(c.phase, SyncConnectionPhase.connected);
      expect(stored().refreshToken, before);
      expect(stored().accessToken, pair['access_token']);
    });

    for (final (status, code) in [
      (400, 'invalid_request'),
      (400, 'unsupported_grant_type'),
      (401, 'invalid_client'),
      (400, 'invalid_grant'),
      (403, 'forbidden'),
      (403, 'account_unavailable'),
      (404, 'not_found'),
    ]) {
      test('$status $code: Sign in again, everything kept, not sent '
          'twice', () async {
        final c = await signedIn();
        final record = records.json;
        server
          ..expireAccess()
          ..tokenAnswers.add(
            (request) => answerJson(request, status, {'error': code}),
          );
        final auth = c.syncAuthorization(c.connection!);
        expect(await auth.refresh(), isFalse);
        expect(await auth.refresh(), isFalse);
        expect(server.tokenRequests, hasLength(2));
        await c.checkSession();
        expect(c.phase, SyncConnectionPhase.signInAgain);
        expect(records.json, record);
        expect(secrets.values, hasLength(1));
      });
    }

    test('503 temporarily_unavailable: keeps what it has and tries '
        'later', () async {
      final c = await signedIn();
      final secret = secrets.values.values.single;
      server
        ..expireAccess()
        ..tokenAnswers.add(
          (request) => answerJson(
            request,
            503,
            {'error': 'temporarily_unavailable'},
            headers: {'retry-after': '5'},
          ),
        );
      final auth = c.syncAuthorization(c.connection!);
      await expectLater(
        auth.refresh(),
        throwsA(
          isA<SyncApiFailure>().having(
            (f) => f.kind,
            'kind',
            SyncApiFailureKind.retryLater,
          ),
        ),
      );
      expect(c.phase, SyncConnectionPhase.connected);
      expect(secrets.values.values.single, secret);
      expect(await auth.refresh(), isTrue);
    });

    test('a lost answer: the same refresh token goes again and '
        'works', () async {
      final c = await signedIn();
      server
        ..expireAccess()
        ..tokenAnswers.add((request) async {
          expect(server.token(server.requests.last.form).$1, 200);
          await dropAnswer(request);
        });
      final auth = c.syncAuthorization(c.connection!);
      await expectLater(auth.refresh(), throwsA(isA<SyncApiFailure>()));
      expect(await auth.refresh(), isTrue);
      final [_, lost, again] = server.tokenRequests.toList();
      expect(again.form, lost.form);
      await c.checkSession();
      expect(c.phase, SyncConnectionPhase.connected);
    });

    test('a stored token address on another origin is never used, at a '
        'renewal or at the end', () async {
      final c = await signedIn();
      final foreign = await loopback.serve(answer(200, utf8.encode('{}')));
      final json =
          jsonDecode(secrets.values.values.single) as Map<String, Object?>
            ..['token_endpoint'] = '${foreign.uri('/sign-in/token')}'
            ..['revocation_endpoint'] = '${foreign.uri('/sign-in/revoke')}';
      secrets.values[secrets.values.keys.single] = jsonEncode(json);
      await c.restore();
      expect(c.phase, SyncConnectionPhase.connected);
      server.expireAccess();
      expect(await c.syncAuthorization(c.connection!).refresh(), isFalse);
      await c.checkSession();
      expect(c.phase, SyncConnectionPhase.signInAgain);
      await c.disconnect();
      expect(c.phase, SyncConnectionPhase.disconnected);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(foreign.requests, isEmpty);
      expect(server.requests, hasLength(1), reason: 'only the exchange');
    });

    test('a redirect is not followed, at a renewal or at the end', () async {
      final foreign = await loopback.serve(answer(200, utf8.encode('{}')));
      Future<void> away(HttpRequest request) => answerJson(
        request,
        307,
        const <String, Object?>{},
        headers: {'location': '${foreign.uri('/x')}'},
      );
      final c = await signedIn();
      server
        ..expireAccess()
        ..tokenAnswers.add(away);
      expect(await c.syncAuthorization(c.connection!).refresh(), isFalse);
      server.onRevoke = (request) => away(request).then((_) => false);
      await c.disconnect();
      await until(() => server.revocations.isNotEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(foreign.requests, isEmpty);
    });
  });

  group('a sign-in given up after the exchange', () {
    /// The refresh token of exchange [index].
    final given = <String>[];
    setUp(() {
      given.clear();
      Future<void> exchange(HttpRequest request) {
        final (status, pair) = server.token(server.requests.last.form);
        given.add(pair['refresh_token']! as String);
        return answerJson(request, status, pair);
      }

      server.tokenAnswers.addAll([exchange, exchange]);
    });

    /// Every end the server hears, with time for one too many.
    Future<void> expectTold(List<String> tokens) async {
      if (tokens.isNotEmpty) await until(() => server.revocations.isNotEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(server.revocations.map((r) => r.form), [
        for (final token in tokens) {'token': token, 'client_id': 'alkion'},
      ]);
      server.revocations.forEach(expectPlainForm);
    }

    for (final (what, status, body, error) in [
      (
        'answers 403 forbidden',
        403,
        {'error': 'forbidden'},
        SyncConnectionError.forbidden,
      ),
      (
        'answers 403 account_unavailable',
        403,
        {'error': 'account_unavailable'},
        SyncConnectionError.accountUnavailable,
      ),
      (
        'answers 503',
        503,
        {'error': 'temporarily_unavailable'},
        SyncConnectionError.unavailable,
      ),
      (
        'cannot be read',
        200,
        {'account': 'x'},
        SyncConnectionError.invalidResponse,
      ),
    ]) {
      test('the session call $what: the server is told once, and nobody waits '
          'for it', () async {
        final hold = Completer<void>();
        server
          ..onSession = ((request) =>
              answerJson(request, status, body).then((_) => false))
          ..onRevoke = (_) => hold.future.then((_) => true);
        final c = controller();
        await signInAt(c, server.address);
        expect((c.phase, c.error), (SyncConnectionPhase.failed, error));
        expect(server.living, 1, reason: 'the server has not answered yet');
        expectNothingStored();
        hold.complete();
        await expectTold([given.single]);
        expect(server.living, 0);
        expect((c.phase, c.error), (SyncConnectionPhase.failed, error));
      });
    }

    for (final (what, giveUp) in [
      ('Cancel', (SyncConnectionController c) => c.cancel()),
      ('Change server', (SyncConnectionController c) async => c.changeServer()),
      ('closing the app', (SyncConnectionController c) => c.close()),
    ]) {
      test('$what during the session call: told once', () async {
        final asked = Completer<void>(), hold = Completer<void>();
        server.onSession = (_) async {
          asked.complete();
          await hold.future;
          return true;
        };
        final c = controller();
        final signingIn = signInAt(c, server.address);
        await asked.future;
        await giveUp(c);
        await signingIn;
        hold.complete();
        await expectTold([given.single]);
        expect(server.living, 0);
        expectNothingStored();
      });
    }

    test('Cancel when the tokens have just arrived: told once', () async {
      late SyncConnectionController c;
      c = SyncConnectionController(
        secrets: secrets,
        records: records,
        oidc: _TokensArrived(port(signingIn()), () => unawaited(c.cancel())),
      );
      closers.add(c.close);
      await signInAt(c, server.address);
      expect(c.phase, SyncConnectionPhase.disconnected);
      await expectTold([given.single]);
      expect(server.sessions, isEmpty);
      expectNothingStored();
    });

    test('Cancel while the tokens are read: told once, and only at the '
        'server\'s own origin', () async {
      final foreign = await loopback.serve(answer(200, utf8.encode('{}')));
      for (final end in [
        server.revocationEndpoint,
        foreign.uri('/sign-in/revoke'),
      ]) {
        late OidcSyncSignIn oidc;
        oidc = OidcSyncSignIn(
          browserFor: (_) => signingIn(),
          redirectUri: () async => redirect,
          now: () {
            unawaited(oidc.cancel());
            return DateTime.now();
          },
        );
        final tokens = await oidc.signIn(
          OidcSignIn.code(
            issuer: Uri.parse(issuer.issuer),
            clientId: 'alkion',
            exchange: OidcCodeExchange(
              server: ServerAddress.parse(server.address),
              tokenEndpoint: server.tokenEndpoint,
              revocationEndpoint: end,
            ),
          ),
        );
        expect(tokens, isNull);
      }
      expect(given, hasLength(2));
      await expectTold([given.first]);
      expect(foreign.requests, isEmpty);
    });

    test('the secret store refuses the tokens: told once', () async {
      secrets.failNextWrite = true;
      final c = controller();
      await signInAt(c, server.address);
      expect(c.error, SyncConnectionError.secureStorageUnavailable);
      await expectTold([given.single]);
      expectNothingStored();
    });

    test('the connection cannot be saved: told once', () async {
      records.failNextSave = () {};
      final c = controller();
      await signInAt(c, server.address);
      expect(c.error, SyncConnectionError.localStoreUnavailable);
      await expectTold([given.single]);
      expect(secrets.values, isEmpty);
      expect(records.json, isNull);
    });

    test('signing in again cannot be saved: the kept connection has its own '
        'tokens back, and only the new ones are ended', () async {
      final c = await signedIn();
      final before = secrets.values.values.single;
      records.failNextSave = () {};
      await signInAt(c, server.address);
      expect(c.error, SyncConnectionError.localStoreUnavailable);
      await expectTold([given.last]);
      expect(secrets.values.values.single, before);

      final restarted = controller();
      await restarted.restore();
      server.expireAccess();
      await restarted.checkSession();
      expect(restarted.phase, SyncConnectionPhase.connected);
    });

    test('and the store does not take the old tokens back: the new ones '
        'stay, so the server is not told', () async {
      final c = await signedIn();
      records.failNextSave = () => secrets.failNextWrite = true;
      await signInAt(c, server.address);
      expect(c.error, SyncConnectionError.localStoreUnavailable);
      await expectTold([]);
      expect(stored().refreshToken, given.last);

      final restarted = controller();
      await restarted.restore();
      server.expireAccess();
      await restarted.checkSession();
      expect(restarted.phase, SyncConnectionPhase.connected);
    });

    test('without a network the app says so and goes on', () async {
      server.onSession = (_) async {
        await server.close();
        return false;
      };
      final c = controller();
      await signInAt(c, server.address);
      final failed = (
        SyncConnectionPhase.failed,
        SyncConnectionError.unreachable,
      );
      expect((c.phase, c.error), failed);
      await expectTold([]);
      expect((c.phase, c.error), failed);
      await c.cancel();
      expect(c.phase, SyncConnectionPhase.disconnected);
    });

    test('a sign-in that succeeds is not ended', () async {
      await signedIn();
      await expectTold([]);
      expect(server.living, 1);
    });

    for (final (what, late) in [
      ('Cancel', (SyncConnectionController c) => c.cancel()),
      ('closing the app', (SyncConnectionController c) => c.close()),
    ]) {
      test('$what while the tokens are stored comes too late: kept, and not '
          'ended', () async {
        final hold = secrets.gateWrite = Completer<void>();
        final c = controller();
        final signingIn = signInAt(c, server.address);
        await until(() => secrets.writePending);
        final asked = late(c);
        hold.complete();
        await signingIn;
        await asked;
        await expectTold([]);
        expect(stored().refreshToken, given.single);
        expect(server.living, 1);
      });
    }
  });

  group('Disconnect', () {
    test('ends the sign-in at the server, without waiting for its '
        'answer', () async {
      final c = await signedIn();
      final refresh = stored().refreshToken;
      final hold = Completer<void>();
      server.onRevoke = (_) => hold.future.then((_) => true);
      await c.disconnect();
      expect(c.phase, SyncConnectionPhase.disconnected);
      expect(secrets.values, isEmpty);
      expect(server.living, 1, reason: 'the server has not answered yet');
      await until(() => server.revocations.isNotEmpty);
      hold.complete();
      await until(() => server.living == 0);
      final end = server.revocations.single;
      expect(end.form, {'token': refresh, 'client_id': 'alkion'});
      expect(
        end.form.keys.toSet(),
        exampleFields('oidc-code-revoke-request.valid.json'),
      );
      expectPlainForm(end);
    });

    test('after a restart and a renewal too', () async {
      final c = await signedIn();
      server.expireAccess();
      await c.checkSession();
      await c.close();
      final again = controller();
      await again.restore();
      expect(again.phase, SyncConnectionPhase.connected);
      await again.disconnect();
      await until(() => server.living == 0);
    });

    test('without a network the phone disconnects just the same', () async {
      final c = await signedIn();
      await server.close();
      await c.disconnect();
      expect((c.phase, c.error), (SyncConnectionPhase.disconnected, null));
      expect(secrets.values, isEmpty);
      expect((await records.load())!.signedIn, isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(c.phase, SyncConnectionPhase.disconnected);
    });

    test('a server without a revocation endpoint is not told', () async {
      server.code = {'revocation_endpoint': null};
      final c = await signedIn();
      await c.disconnect();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(server.requests, hasLength(1));
      expect(c.phase, SyncConnectionPhase.disconnected);
    });
  });
}
