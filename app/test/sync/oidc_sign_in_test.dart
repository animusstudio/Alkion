import 'dart:async';
import 'dart:io';

import 'package:alkion/sync/signin/browser_port.dart';
import 'package:alkion/sync/core/discovery.dart';
import 'dart:convert';

import 'package:alkion/identity/alkion_identity.dart';
import 'package:alkion/sync/core/tokens.dart';
import 'package:alkion/sync/oidc_sign_in.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oidc_platform_interface/oidc_platform_interface.dart';

import 'sign_in_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeIssuer issuer;
  setUp(() async {
    // The binding answers every request with a mock 400; the issuer is real.
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = overrides);
    issuer = await FakeIssuer.start();
  });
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

  group('iOS', () {
    const address = 'dev.animusstudio.alkion.dev:/oauth2redirect';

    test(
      'the return address is the one of this build and the protocol',
      () async {
        final uri = await OidcSyncSignIn.publishedRedirectUri(isIOS: true);
        expect('$uri', address);
        // The iOS build has no flavors: every configuration has this identity.
        final identifiers = RegExp('PRODUCT_BUNDLE_IDENTIFIER = (.*);')
            .allMatches(
              File('ios/Runner.xcodeproj/project.pbxproj').readAsStringSync(),
            )
            .map((match) => match.group(1));
        // The Live Activity's extension adds its own name to it.
        expect(identifiers.toSet(), {
          uri.scheme,
          '${uri.scheme}.WorkoutActivity',
        });
        expect(
          File('../docs/alkion/sync-protocol.md').readAsStringSync(),
          contains('| iOS, development builds | `$address` |'),
        );
      },
    );

    test('A3, A6: the private window of the system, end to end', () async {
      final asked = <List<Object?>>[];
      late List<Object?> Function(Uri uri) answer;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      for (final (call, reply) in [
        (
          'authorizeApple',
          (Object? message) {
            asked.add(message! as List<Object?>);
            return answer(Uri.parse(asked.last.first! as String));
          },
        ),
        ('cancelApple', (Object? _) => <Object?>[null]),
      ]) {
        final channel = BasicMessageChannel<Object?>(
          'dev.flutter.pigeon.oidc_platform_interface.OidcAppleHostApi.$call',
          OidcAppleHostApi.pigeonChannelCodec,
        );
        messenger.setMockDecodedMessageHandler<Object?>(
          channel,
          (message) async => reply(message),
        );
        addTearDown(
          () => messenger.setMockDecodedMessageHandler<Object?>(channel, null),
        );
      }
      final port = OidcSyncSignIn(isIOS: true, presenter: () => null);
      int exchanges() =>
          issuer.received.where((r) => r.path == '/token').length;

      // Closed without signing in: nothing happened, and it opens again.
      answer = (_) => [OidcNativeErrorCodes.userCancelled, 'closed', null];
      expect(await port.signIn(config()), isNull);
      expect(exchanges(), 0);

      // Another address, or a window that could not open, is a failure
      // without the platform's words.
      for (final refused in <List<Object?>>[
        ['dev.animusstudio.alkion.dev:/other?code=private-code'],
        ['START_FAILED', 'private-detail', null],
      ]) {
        answer = (_) => refused;
        await expectLater(
          port.signIn(config()),
          throwsA(
            isA<SyncOidcFailure>()
                .having((f) => f.kind, 'kind', SyncOidcFailureKind.unreachable)
                .having((f) => '$f', 'text', isNot(contains('private'))),
          ),
        );
      }
      expect(exchanges(), 0);

      answer = (uri) => ['${issuer.authorize(uri)}'];
      final tokens = await port.signIn(config());
      expect(tokens?.accessToken, startsWith('oidc-at-'));
      final [_, redirectUri, scheme, private, options] = asked.last;
      expect((redirectUri, scheme), (address, 'dev.animusstudio.alkion.dev'));
      expect(private, isTrue);
      expect(options, {'flowTimeoutSeconds': 300});
    });
  });
}
