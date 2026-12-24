import 'dart:convert';
import 'dart:io';

import 'package:alkion/sync/core/discovery.dart';
import 'package:alkion/sync/core/server_address.dart';
import 'package:alkion/sync/core/server_identity.dart';
import 'package:alkion/sync/core/transport.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support.dart';

void main() {
  final loopback = Loopback();
  final transports = <SyncTransport>[];
  tearDown(() async {
    for (final transport in transports) {
      await transport.close();
    }
    transports.clear();
    await loopback.close();
  });

  Future<Discovery> fetchFrom(StubServer server, {String path = ''}) {
    final transport = SyncTransport(
      ServerAddress.parse('http://127.0.0.1:${server.port}$path'),
    );
    transports.add(transport);
    return Discovery.fetch(transport);
  }

  Matcher failure(DiscoveryFailureKind kind) =>
      throwsA(isA<DiscoveryFailure>().having((f) => f.kind, 'kind', kind));

  final address = ServerAddress.parse('http://192.0.2.10:8080/backup');
  Map<String, Object?> valid() =>
      jsonDecode(utf8.decode(example('discovery.valid.json')))
          as Map<String, Object?>;
  Discovery parse(Object? json) =>
      Discovery.parse(address, utf8.encode(jsonEncode(json)));

  test(
    'C2: reads the well-known document and lists the server methods',
    () async {
      final server = await loopback.serve(
        answer(200, example('discovery.valid.json')),
      );
      final discovery = await fetchFrom(server, path: '/backup/');
      expect(
        server.requests.single.uri.path,
        '/backup/.well-known/alkion-sync',
      );
      expect(server.authorizations.single, isNull);
      expect(discovery.serverName, 'Example home server');
      expect(
        discovery.identity,
        ServerIdentity(
          ServerAddress.parse('http://127.0.0.1:${server.port}/backup'),
          'example-server-0001',
        ),
      );
      expect(
        discovery.address.toString(),
        'http://127.0.0.1:${server.port}/backup',
      );
      expect(discovery.version, 1);
      expect(
        discovery.apiBase.toString(),
        'http://127.0.0.1:${server.port}/backup/alkion-sync/v1',
      );
      expect(discovery.methods, ['steps', 'oidc']);
      expect(
        discovery.steps!.challengeEndpoint.toString(),
        'http://127.0.0.1:${server.port}/backup/alkion-sync/sign-in/challenge',
      );
      expect(
        discovery.steps!.tokenEndpoint.toString(),
        'http://127.0.0.1:${server.port}/backup/alkion-sync/sign-in/token',
      );
      expect(discovery.steps!.clientId, 'alkion');
      expect(discovery.steps!.scopes, isEmpty);
      expect(discovery.oidc!.issuer.toString(), 'https://id.example.org');
      expect(discovery.oidc!.scopes, ['openid', 'offline_access']);

      final none = Discovery.parse(address, example('discovery.valid.2.json'));
      expect(none.methods, ['none']);
      expect(none.steps, isNull);
      expect(none.oidc, isNull);
      expect(none.identity, ServerIdentity(address, 'backup-box'));
    },
  );

  test('ignores unknown members and keeps methods a later version adds', () {
    final json = valid()
      ..['extra'] = {'any': true}
      ..['sign_in'] = {
        'methods': ['passkey', 'oidc'],
        'oidc': (valid()['sign_in']! as Map)['oidc'],
        'later': 1,
      };
    expect(parse(json).methods, ['passkey', 'oidc']);
  });

  test('picks the highest common version and its API prefix', () {
    final json = valid()
      ..['versions'] = [1, 2]
      ..['api'] = {'1': '/v1/', '2': 'v2'};
    final discovery = parse(json);
    expect(discovery.version, 1);
    expect(discovery.apiBase.toString(), 'http://192.0.2.10:8080/backup/v1');

    expect(
      () => parse(
        valid()
          ..['versions'] = [2]
          ..['api'] = {'2': 'v2'},
      ),
      throwsA(
        isA<DiscoveryFailure>().having(
          (f) => f.kind,
          'kind',
          DiscoveryFailureKind.unsupportedVersion,
        ),
      ),
    );
  });

  test('C3: every invalid document is "not an Alkion server"', () {
    final notAlkion = failure(DiscoveryFailureKind.notAlkionServer);
    for (final name in [
      'discovery.invalid.json',
      'discovery.invalid.2.json',
      'discovery.invalid.3.json',
    ]) {
      expect(
        () => Discovery.parse(address, example(name)),
        notAlkion,
        reason: name,
      );
    }
    Map<String, Object?> signIn() =>
        Map.of(valid()['sign_in']! as Map<String, Object?>);
    final cases = <String, Object?>{
      'not JSON': null,
      'array': [1],
      'wrong protocol': valid()..['protocol'] = 'other',
      'no protocol': valid()..remove('protocol'),
      'carries the epoch': valid()..['epoch'] = 'e-1',
      'no versions': valid()..['versions'] = [],
      'duplicate version': valid()..['versions'] = [1, 1],
      'version zero': valid()..['versions'] = [0, 1],
      'version not int': valid()..['versions'] = ['1'],
      'empty api': valid()..['api'] = {},
      'api key': valid()..['api'] = {'01': 'v1', '1': 'v1'},
      'api absolute': valid()..['api'] = {'1': 'https://x.example/v1'},
      'api protocol-relative': valid()..['api'] = {'1': '//x.example/v1'},
      'api dot segment': valid()..['api'] = {'1': 'a/../v1'},
      'api query': valid()..['api'] = {'1': 'v1?x=1'},
      'no prefix for the version': valid()..['api'] = {'2': 'v2'},
      'no server id': valid()..['server'] = {'name': 'x'},
      'empty server id': valid()..['server'] = {'id': '', 'name': 'x'},
      'long server id': valid()..['server'] = {'id': 'a' * 129, 'name': 'x'},
      'empty server name': valid()..['server'] = {'id': 'a', 'name': ''},
      'no methods': valid()..['sign_in'] = {'methods': []},
      'duplicate method': valid()
        ..['sign_in'] = {
          'methods': ['none', 'none'],
        },
      'none with another': valid()
        ..['sign_in'] = (signIn()..['methods'] = ['none', 'oidc']),
      'steps without object': valid()
        ..['sign_in'] = (signIn()..remove('steps')),
      'steps endpoint absolute': valid()
        ..['sign_in'] = (signIn()
          ..['steps'] = {
            'challenge_endpoint': 'https://evil.example/c',
            'token_endpoint': 't',
            'client_id': 'alkion',
          }),
      'steps without client': valid()
        ..['sign_in'] = (signIn()
          ..['steps'] = {'challenge_endpoint': 'c', 'token_endpoint': 't'}),
      'oidc issuer not http': valid()
        ..['sign_in'] = (signIn()
          ..['oidc'] = {
            'issuer': 'ftp://id.example.org',
            'client_id': 'a',
            'scopes': ['openid'],
          }),
      'oidc without scopes': valid()
        ..['sign_in'] = (signIn()
          ..['oidc'] = {
            'issuer': 'https://id.example.org',
            'client_id': 'a',
            'scopes': [],
          }),
      'oidc scope with a space': valid()
        ..['sign_in'] = (signIn()
          ..['oidc'] = {
            'issuer': 'https://id.example.org',
            'client_id': 'a',
            'scopes': ['openid email'],
          }),
    };
    for (final MapEntry(:key, :value) in cases.entries) {
      final bytes = key == 'not JSON'
          ? utf8.encode('<html>not json</html>')
          : utf8.encode(jsonEncode(value));
      expect(() => Discovery.parse(address, bytes), notAlkion, reason: key);
    }
    expect(
      () => Discovery.parse(
        address,
        utf8.encode('{"protocol":"alkion-sync","protocol":"alkion-sync"}'),
      ),
      notAlkion,
      reason: 'duplicate member',
    );
    expect(
      () => Discovery.parse(address, [0xff, 0xfe]),
      notAlkion,
      reason: 'not UTF-8',
    );
  });

  test('C3: answers that are not a document map to typed failures', () async {
    final redirect = await loopback.serve((request) async {
      request.response
        ..statusCode = 301
        ..headers.set(HttpHeaders.locationHeader, 'https://127.0.0.1/');
      await request.response.close();
    });
    await expectLater(
      fetchFrom(redirect),
      failure(DiscoveryFailureKind.notAlkionServer),
    );
    final missing = await loopback.serve(answer(404, utf8.encode('no')));
    await expectLater(
      fetchFrom(missing),
      failure(DiscoveryFailureKind.notAlkionServer),
    );
    final html = await loopback.serve(answer(200, utf8.encode('<html>')));
    await expectLater(
      fetchFrom(html),
      failure(DiscoveryFailureKind.notAlkionServer),
    );
    final huge = await loopback.serve(
      answer(200, List.filled(Discovery.maxBytes + 1, 32)),
    );
    await expectLater(
      fetchFrom(huge),
      failure(DiscoveryFailureKind.notAlkionServer),
    );
    final busy = await loopback.serve(answer(503, const []));
    await expectLater(
      fetchFrom(busy),
      failure(DiscoveryFailureKind.unavailable),
    );
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    await expectLater(
      fetchFrom(StubServer(port)),
      failure(DiscoveryFailureKind.unreachable),
    );
  });

  test('an HTTPS server cannot name a plain-HTTP issuer', () {
    final json = valid()
      ..['sign_in'] = {
        'methods': ['oidc'],
        'oidc': {
          'issuer': 'http://id.example.org',
          'client_id': 'alkion',
          'scopes': ['openid'],
        },
      };
    final bytes = utf8.encode(jsonEncode(json));
    expect(
      () => Discovery.parse(
        ServerAddress.parse('https://sync.example.org'),
        bytes,
      ),
      failure(DiscoveryFailureKind.notAlkionServer),
    );
    // A plain-HTTP server may: it is no downgrade.
    expect(
      Discovery.parse(address, bytes).oidc!.issuer.toString(),
      'http://id.example.org',
    );
  });

  group('oidc_code', () {
    final https = ServerAddress.parse('https://sync.example.org/alkion');
    Map<String, Object?> document([Map<String, Object?> code = const {}]) {
      final json =
          jsonDecode(utf8.decode(example('discovery.valid.3.json')))
              as Map<String, Object?>;
      final signIn = json['sign_in']! as Map<String, Object?>;
      signIn['oidc_code'] = {...signIn['oidc_code']! as Map, ...code}
        ..removeWhere((_, value) => value == null);
      return json;
    }

    Discovery read(Map<String, Object?> json, [ServerAddress? at]) =>
        Discovery.parse(at ?? https, utf8.encode(jsonEncode(json)));

    test('is read with both endpoints under the server address', () {
      final oidc = read(document()).oidc!;
      expect(oidc.issuer.toString(), 'https://id.example.org');
      expect(oidc.clientId, 'alkion');
      expect(oidc.scopes, ['openid']);
      expect(oidc.exchange!.server, https);
      expect(
        oidc.exchange!.tokenEndpoint.toString(),
        'https://sync.example.org/alkion/alkion-sync/sign-in/token',
      );
      expect(
        oidc.exchange!.revocationEndpoint.toString(),
        'https://sync.example.org/alkion/alkion-sync/sign-in/revoke',
      );
      expect(
        read(
          document({'revocation_endpoint': null}),
        ).oidc!.exchange!.revocationEndpoint,
        isNull,
      );
    });

    test('its scopes are ignored, whatever they are', () {
      for (final scopes in [
        ['openid', 'offline_access'],
        ['a b'],
        7,
      ]) {
        expect(read(document({'scopes': scopes})).oidc!.scopes, ['openid']);
      }
    });

    test('is preferred to oidc when listed, and only then', () {
      final oidc = (valid()['sign_in']! as Map)['oidc'];
      Map<String, Object?> listing(List<String> methods) {
        final json = document();
        (json['sign_in']! as Map)
          ..['methods'] = methods
          ..['oidc'] = oidc;
        return json;
      }

      expect(read(listing(['oidc', 'oidc_code'])).oidc!.exchange, isNotNull);
      expect(read(listing(['oidc'])).oidc!.exchange, isNull);
    });

    test('over plain HTTP it is an unknown method, except on this '
        'device', () {
      for (final own in [
        'http://127.0.0.1:8080',
        'http://127.8.9.1',
        'http://localhost:8080',
        'http://[::1]:8080',
      ]) {
        expect(
          read(document(), ServerAddress.parse(own)).oidc,
          isNotNull,
          reason: own,
        );
      }
      for (final other in [
        'http://sync.example.org',
        'http://192.0.2.10:8080',
        'http://10.0.2.2',
        'http://127.0.0.1.example.org',
        'http://localhost.example.org',
        'http://[2001:db8::1]',
      ]) {
        // Unknown means that its object is not looked at either.
        for (final json in [
          document(),
          document({'token_endpoint': 7}),
        ]) {
          final found = read(json, ServerAddress.parse(other));
          expect(found.oidc, isNull, reason: other);
          expect(found.methods, ['oidc_code']);
        }
      }
    });

    test('an invalid object is "not an Alkion server"', () {
      final notAlkion = failure(DiscoveryFailureKind.notAlkionServer);
      for (final name in [
        'discovery.invalid.4.json',
        'discovery.invalid.5.json',
      ]) {
        expect(
          () => Discovery.parse(https, example(name)),
          notAlkion,
          reason: name,
        );
      }
      for (final code in <Map<String, Object?>>[
        {'token_endpoint': null},
        {'token_endpoint': '//id.example.org/token'},
        {'token_endpoint': 'a/../token'},
        {'token_endpoint': 'token?x=1'},
        {'revocation_endpoint': 'https://id.example.org/revoke'},
        {'revocation_endpoint': 7},
        {'client_id': ''},
        {'issuer': 'http://id.example.org'},
        {'issuer': 'https://id.example.org?x=1'},
        {'issuer': 'https://user@id.example.org'},
      ]) {
        expect(() => read(document(code)), notAlkion, reason: '$code');
      }
    });
  });

  test('D3: identity is the address and the server ID together', () {
    final known = ServerIdentity(address, 'example-server-0001');
    expect(
      ServerIdentity(
        ServerAddress.parse('HTTP://192.0.2.10:8080/backup/'),
        'example-server-0001',
      ),
      known,
    );
    // A different ID at a known address is a new server.
    expect(ServerIdentity(address, 'example-server-0002'), isNot(known));
    // A known ID at another address is a new server.
    expect(
      ServerIdentity(
        ServerAddress.parse('http://192.0.2.10:8080/other'),
        'example-server-0001',
      ),
      isNot(known),
    );
    expect(() => ServerIdentity(address, ''), throwsArgumentError);
  });
}
