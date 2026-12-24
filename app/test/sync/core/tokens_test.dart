import 'dart:convert';
import 'dart:io';

import 'package:alkion/sync/core/server_address.dart';
import 'package:alkion/sync/core/tokens.dart';
import 'package:flutter_test/flutter_test.dart';

import '../oidc_code_support.dart' show expectedNonce;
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

  test('the revocation endpoint of an oidc_code sign-in is kept', () {
    final original = SyncTokens(
      method: SyncSignInMethod.oidc_code,
      accessToken: 'at',
      refreshToken: 'rt',
      tokenEndpoint: Uri.parse('https://sync.example.org/t'),
      revocationEndpoint: Uri.parse('https://sync.example.org/r'),
      clientId: 'alkion',
    );
    final secret = original.toSecret();
    expect((jsonDecode(secret) as Map)['method'], 'oidc_code');
    final back = SyncTokens.fromSecret(secret)!;
    expect(back.method, SyncSignInMethod.oidc_code);
    expect(back.revocationEndpoint, original.revocationEndpoint);
    for (final bad in ['ftp://sync.example.org/r', 'r', '', 7]) {
      final json = jsonDecode(secret) as Map<String, Object?>
        ..['revocation_endpoint'] = bad;
      expect(SyncTokens.fromSecret(jsonEncode(json)), isNull, reason: '$bad');
    }
  });

  test('the nonce of the published examples: an address, one with a port '
      'and one with a path', () {
    const verifier = 'dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk';
    // Computed with openssl, by the command the protocol text shows.
    const nonces = {
      'https://sync.example.org': 'Sh0AG6FH0BPp-2GkLVwhD42vTAcBAgXn6QsjnGS733k',
      'https://sync.example.org:8443':
          'UPGvZWxraSR3LrYx9UD4Z3IiJynw5y6SCeOKBsRjbxw',
      'https://example.org/alkion':
          'E0g4FDv3eFcA2fzKSovF7wdUGyfVXMX3aApyhiGQM94',
    };
    final text = File('../docs/alkion/sync-protocol.md').readAsStringSync();
    expect(text, contains('`$verifier`'));
    for (final MapEntry(key: address, value: nonce) in nonces.entries) {
      expect(text, contains('| `$address` | `$nonce` |'));
      expect(oidcCodeNonce(ServerAddress.parse(address), verifier), nonce);
      expect(expectedNonce(address, verifier), nonce);
    }
    // However it was typed, the normalized address counts.
    for (final typed in [
      'sync.example.org',
      ' HTTPS://Sync.Example.ORG:443/ ',
    ]) {
      expect(
        oidcCodeNonce(ServerAddress.parse(typed), verifier),
        nonces.values.first,
        reason: typed,
      );
    }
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
