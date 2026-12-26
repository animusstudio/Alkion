import 'dart:async';

import 'package:alkion/sync/signin/browser_port.dart';
import 'package:alkion/sync/core/discovery.dart';
import 'dart:convert';
import 'dart:io';

import 'package:alkion/identity/alkion_identity.dart';
import 'package:alkion/sync/core/tokens.dart';
import 'package:alkion/sync/oidc_sign_in.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sign_in_support.dart';

void main() {
  late FakeIssuer issuer;
  setUp(() async => issuer = await FakeIssuer.start());
  tearDown(() => issuer.close());

  final redirect = Uri.parse('http://127.0.0.1:43219/callback');
  OidcSignIn config() => OidcSignIn(
    issuer: Uri.parse(issuer.issuer),
    clientId: 'alkion',
    scopes: const ['openid', 'offline_access'],
  );
  OidcSyncSignIn signIn(FakeBrowser browser) => OidcSyncSignIn(
    browserFor: (_) => browser,
    redirectUri: () async => redirect,
  );
  Matcher fails(SyncOidcFailureKind kind) =>
      throwsA(isA<SyncOidcFailure>().having((f) => f.kind, 'kind', kind));

  test('both Android builds return to the address the protocol publishes', () {
    const docs = '../docs/alkion/sync-protocol';
    final page = File('$docs.md').readAsStringSync();
    final schema =
        jsonDecode(
              File(
                '$docs/schemas/oidc-code-token-request.schema.json',
              ).readAsStringSync(),
            )
            as Map;
    final address = RegExp(
      ((schema['properties'] as Map)['redirect_uri'] as Map)['pattern']
          as String,
    );
    for (final (variant, build, uri) in [
      (
        AlkionVariant.supported,
        'release builds',
        'com.animusbase.alkion:/oauth2redirect',
      ),
      (
        AlkionVariant.dev,
        'development builds',
        'dev.animusstudio.alkion.dev:/oauth2redirect',
      ),
    ]) {
      expect('${OidcSyncSignIn.androidRedirectUri(variant)}', uri);
      expect(page, contains('| Android, $build | `$uri` |'));
      expect(address.hasMatch(uri), isTrue);
    }
    expect(address.hasMatch('http://127.0.0.1:43219/callback'), isTrue);
    for (final other in [
      'dev.animusstudio.alkion:/oauth2redirect',
      'com.animusbase.alkion.dev:/oauth2redirect',
      'comXanimusbase.alkion:/oauth2redirect',
    ]) {
      expect(address.hasMatch(other), isFalse, reason: other);
    }
  });

  test('authorization code with PKCE against the discovery issuer', () async {
    final browser = FakeBrowser((uri, _, _) async => issuer.authorize(uri));
    final tokens = (await signIn(browser).signIn(config()))!;
    final (request, native) = browser.calls.single;
    expect(native, isTrue, reason: 'the in-app screens are asked first');
    expect(request.origin, issuer.issuer);
    expect(request.path, '/authorize');
    final q = request.queryParameters;
    expect(
      (q['client_id'], q['response_type'], q['code_challenge_method']),
      ('alkion', 'code', 'S256'),
    );
    expect(q['scope'], 'openid offline_access');
    expect(q['redirect_uri'], '$redirect');
    expect(q['state'], hasLength(greaterThanOrEqualTo(43)));
    expect(tokens.method, SyncSignInMethod.oidc);
    expect(tokens.accessToken, startsWith('oidc-at-'));
    expect(tokens.refreshToken, startsWith('oidc-rt-'));
    expect(tokens.tokenEndpoint, issuer.tokenEndpoint);
    expect(issuer.received.map((r) => r.path), [
      '/.well-known/openid-configuration',
      '/token',
    ]);
    expect(issuer.received.every((r) => r.authorization == null), isTrue);
  });

  test(
    'screens that cannot show the provider fall back to the browser',
    () async {
      final browser = FakeBrowser((uri, _, native) async {
        if (native) throw const AnimusSignInUnsupported();
        return issuer.authorize(uri);
      });
      expect(await signIn(browser).signIn(config()), isNotNull);
      expect(browser.calls.map((c) => c.$2), [true, false]);
      final states = browser.calls.map((c) => c.$1.queryParameters['state']);
      expect(states.toSet(), hasLength(2), reason: 'a fresh request');
    },
  );

  test('a cancelled browser stores and returns nothing', () async {
    final browser = FakeBrowser((_, _, _) async => null);
    expect(await signIn(browser).signIn(config()), isNull);
    expect(issuer.received.map((r) => r.path), [
      '/.well-known/openid-configuration',
    ]);
  });

  test(
    'a callback for another request is refused before any exchange',
    () async {
      final browser = FakeBrowser(
        (uri, _, _) async => issuer.authorize(
          uri.replace(
            queryParameters: {...uri.queryParameters, 'state': 'forged'},
          ),
        ),
      );
      await expectLater(
        signIn(browser).signIn(config()),
        fails(SyncOidcFailureKind.invalid),
      );
      expect(issuer.received.where((r) => r.path == '/token'), isEmpty);
    },
  );

  test('an error callback is a refusal', () async {
    final browser = FakeBrowser(
      (uri, redirectUri, _) async => redirectUri.replace(
        queryParameters: {
          'error': 'access_denied',
          'state': uri.queryParameters['state']!,
        },
      ),
    );
    await expectLater(
      signIn(browser).signIn(config()),
      fails(SyncOidcFailureKind.refused),
    );
  });

  test('metadata naming another issuer is refused', () async {
    issuer.issuerOverride = 'https://id.example.org';
    final browser = FakeBrowser((uri, _, _) async => issuer.authorize(uri));
    await expectLater(
      signIn(browser).signIn(config()),
      fails(SyncOidcFailureKind.invalid),
    );
    expect(browser.calls, isEmpty);
  });

  test('cancel during the browser ends with null', () async {
    final opened = Completer<void>();
    final back = Completer<Uri?>();
    final browser = FakeBrowser((_, _, _) {
      opened.complete();
      return back.future;
    });
    final port = signIn(browser);
    final running = port.signIn(config());
    await opened.future;
    await port.cancel();
    expect(browser.cancelled, 1);
    back.complete(null);
    expect(await running, isNull);
  });

  test(
    'C5: the OIDC refresh token goes to the issuer token endpoint only',
    () async {
      final browser = FakeBrowser((uri, _, _) async => issuer.authorize(uri));
      final tokens = (await signIn(browser).signIn(config()))!;
      final fresh = await refreshSyncTokens(tokens);
      final refresh = issuer.received.last;
      expect(refresh.path, '/token');
      expect(refresh.form['grant_type'], 'refresh_token');
      expect(refresh.form['refresh_token'], tokens.refreshToken);
      expect(fresh.tokenEndpoint, issuer.tokenEndpoint);
      expect(fresh.method, SyncSignInMethod.oidc);
    },
  );
}
