import 'dart:io';

import 'package:alkion/sync/core/tokens.dart';
import 'package:flutter_test/flutter_test.dart';

import '../sign_in_support.dart';
import '../support.dart';

void main() {
  final loopback = Loopback();
  final closers = <Future<void> Function()>[];
  tearDown(() async {
    for (final close in closers) {
      await close();
    }
    closers.clear();
    await loopback.close();
  });

  SyncTokens tokens(Uri endpoint, {String? refresh = 'rt-old'}) => SyncTokens(
    method: SyncSignInMethod.steps,
    accessToken: 'at-old',
    refreshToken: refresh,
    expiresAt: DateTime.utc(2026, 12, 21),
    tokenEndpoint: endpoint,
    clientId: 'alkion',
  );

  test('a secret round-trips and never shows a token', () {
    final original = tokens(Uri.parse('https://sync.example.org/t'));
    final secret = original.toSecret();
    final back = SyncTokens.fromSecret(secret)!;
    expect(
      (back.accessToken, back.refreshToken, back.expiresAt, back.clientId),
      ('at-old', 'rt-old', DateTime.utc(2026, 12, 21), 'alkion'),
    );
    expect(back.tokenEndpoint, original.tokenEndpoint);
    expect('$original $back', isNot(contains('rt-old')));
    expect(SyncTokens.fromSecret('{"format":"other"}'), isNull);
    expect(SyncTokens.fromSecret('not json'), isNull);
  });

  test('refresh goes to the token endpoint only, and rotates', () async {
    final server = await FakeSyncServer.start();
    closers.add(server.close);
    server.refresh.add('rt-old');
    final fresh = await refreshSyncTokens(
      tokens(Uri.parse('${server.address}/sign-in/token')),
      now: () => DateTime.utc(2026, 12, 21, 12),
    );
    final call = server.received.single;
    expect((call.path, call.authorization), ('/sign-in/token', null));
    expect(call.form, {
      'grant_type': 'refresh_token',
      'refresh_token': 'rt-old',
      'client_id': 'alkion',
    });
    expect(fresh.accessToken, startsWith('at-'));
    expect(fresh.refreshToken, isNot('rt-old'));
    expect(fresh.expiresAt, DateTime.utc(2026, 12, 21, 13));
  });

  test('a refused refresh token asks for sign-in again', () async {
    final server = await FakeSyncServer.start();
    closers.add(server.close);
    await expectLater(
      refreshSyncTokens(tokens(Uri.parse('${server.address}/sign-in/token'))),
      throwsA(
        isA<SyncTokenFailure>().having(
          (f) => f.kind,
          'kind',
          SyncTokenFailureKind.rejected,
        ),
      ),
    );
    await expectLater(
      refreshSyncTokens(
        tokens(Uri.parse('${server.address}/t'), refresh: null),
      ),
      throwsA(isA<SyncTokenFailure>()),
    );
    expect(server.received, hasLength(1));
  });

  test('C5: a redirect from the token endpoint is not followed', () async {
    final other = await loopback.serve(answer(200, const []));
    final server = await loopback.serve((request) async {
      request.response
        ..statusCode = 307
        ..headers.set(HttpHeaders.locationHeader, '${other.uri('/token')}');
      await request.response.close();
    });
    await expectLater(
      refreshSyncTokens(tokens(server.uri('/token'))),
      throwsA(
        isA<SyncTokenFailure>().having(
          (f) => f.kind,
          'kind',
          SyncTokenFailureKind.invalid,
        ),
      ),
    );
    expect(other.requests, isEmpty);
  });
}
