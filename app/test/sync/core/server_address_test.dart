import 'package:alkion/sync/core/server_address.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('normalizes what the user types into one canonical address', () {
    const cases = {
      'https://sync.example.org': 'https://sync.example.org',
      '  HTTPS://Sync.Example.ORG/  ': 'https://sync.example.org',
      'sync.example.org': 'https://sync.example.org',
      'https://sync.example.org:443/': 'https://sync.example.org',
      'http://192.0.2.10:80': 'http://192.0.2.10',
      'http://192.0.2.10:8080/backup': 'http://192.0.2.10:8080/backup',
      'http://192.0.2.10:8080/backup/': 'http://192.0.2.10:8080/backup',
      'http://192.0.2.10:8080/Back_Up.v1~x':
          'http://192.0.2.10:8080/Back_Up.v1~x',
      'localhost:8443': 'https://localhost:8443',
      'http://my_box.lan:3000': 'http://my_box.lan:3000',
      'http://[::1]:8080/a': 'http://[::1]:8080/a',
    };
    for (final MapEntry(:key, :value) in cases.entries) {
      final address = ServerAddress.parse(key);
      expect(address.toString(), value, reason: key);
      expect(address, ServerAddress.parse(value), reason: key);
    }
    final address = ServerAddress.parse('http://192.0.2.10:8080/backup/');
    expect(address.origin, 'http://192.0.2.10:8080');
    expect(address.basePath, '/backup');
    expect(
      address.discoveryUri.toString(),
      'http://192.0.2.10:8080/backup/.well-known/alkion-sync',
    );
    expect(
      ServerAddress.parse('https://a.example').discoveryUri.toString(),
      'https://a.example/.well-known/alkion-sync',
    );
  });

  test('reports plain HTTP so the UI can warn', () {
    expect(ServerAddress.parse('http://192.0.2.10').plainHttp, isTrue);
    expect(ServerAddress.parse('https://sync.example.org').plainHttp, isFalse);
    expect(ServerAddress.parse('sync.example.org').plainHttp, isFalse);
  });

  test('refuses what the protocol cannot use, with a reason', () {
    const cases = {
      '': ServerAddressError.empty,
      '   ': ServerAddressError.empty,
      'https://sync example.org': ServerAddressError.malformed,
      'https://sync.example.org\\x': ServerAddressError.malformed,
      'https://': ServerAddressError.malformed,
      'https://ex%41mple.org': ServerAddressError.malformed,
      'https://exämple.org': ServerAddressError.malformed,
      'https://example.org.': ServerAddressError.malformed,
      'https://example.org:0': ServerAddressError.malformed,
      'https://example.org:70000': ServerAddressError.malformed,
      'ftp://example.org': ServerAddressError.scheme,
      'file:///etc/passwd': ServerAddressError.scheme,
      'https://user:pw@example.org': ServerAddressError.userInfo,
      'https://example.org/?a=1': ServerAddressError.queryOrFragment,
      'https://example.org/#top': ServerAddressError.queryOrFragment,
      'https://example.org/a/../b': ServerAddressError.path,
      'https://example.org/./b': ServerAddressError.path,
      'https://example.org/a//b': ServerAddressError.path,
      'https://example.org//': ServerAddressError.path,
      'https://example.org/a%20b': ServerAddressError.path,
    };
    for (final MapEntry(:key, :value) in cases.entries) {
      expect(
        () => ServerAddress.parse(key),
        throwsA(
          isA<ServerAddressException>().having((e) => e.error, 'error', value),
        ),
        reason: key,
      );
    }
    expect(
      () => ServerAddress.parse('https://${'a' * 2050}.org'),
      throwsA(isA<ServerAddressException>()),
    );
  });

  test('appends discovery paths under the address, never outside it', () {
    final address = ServerAddress.parse('http://192.0.2.10:8080/backup');
    expect(
      address.resolve('alkion-sync/v1').toString(),
      'http://192.0.2.10:8080/backup/alkion-sync/v1',
    );
    expect(
      address.resolve('/alkion-sync/v1/').toString(),
      'http://192.0.2.10:8080/backup/alkion-sync/v1',
    );
    expect(address.resolve('').toString(), 'http://192.0.2.10:8080/backup');
    for (final bad in [
      'https://elsewhere.example.net/x',
      '//elsewhere.example.net/x',
      '../x',
      'a/./b',
      'a?b',
      'a#b',
      'a b',
      'x' * 513,
    ]) {
      expect(ServerAddress.isRelativePath(bad), isFalse, reason: bad);
      expect(() => address.resolve(bad), throwsArgumentError, reason: bad);
    }
  });

  test('same origin means scheme, host and port', () {
    final address = ServerAddress.parse('http://192.0.2.10:8080/backup');
    expect(address.sameOrigin(Uri.parse('http://192.0.2.10:8080/x')), isTrue);
    expect(address.sameOrigin(Uri.parse('http://192.0.2.10:8081/x')), isFalse);
    expect(address.sameOrigin(Uri.parse('https://192.0.2.10:8080/x')), isFalse);
    expect(address.sameOrigin(Uri.parse('http://192.0.2.11:8080/x')), isFalse);
    expect(address.sameOrigin(Uri.parse('mailto:a@192.0.2.10')), isFalse);
  });
}
