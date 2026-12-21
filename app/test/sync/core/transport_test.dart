import 'dart:async';
import 'dart:io';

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

  SyncTransport transportFor(StubServer server) {
    final transport = SyncTransport(server.address);
    transports.add(transport);
    return transport;
  }

  Matcher failure(SyncHttpFailureKind kind) =>
      throwsA(isA<SyncHttpFailure>().having((f) => f.kind, 'kind', kind));

  const token = 'synthetic-access-token';
  const limit = 1024;
  const timeout = Duration(seconds: 2);

  test('C5: a bearer token is never sent to another origin', () async {
    final own = await loopback.serve(answer(200, '{}'.codeUnits));
    final other = await loopback.serve(answer(200, '{}'.codeUnits));
    final transport = transportFor(own);
    await expectLater(
      transport.get(
        other.uri('/session'),
        bearer: token,
        maxResponseBytes: limit,
        timeout: timeout,
      ),
      failure(SyncHttpFailureKind.crossOrigin),
    );
    await expectLater(
      transport.post(
        other.uri('/token'),
        body: 'password=x'.codeUnits,
        contentType: SyncContentType.form,
        maxResponseBytes: limit,
        timeout: timeout,
      ),
      failure(SyncHttpFailureKind.crossOrigin),
    );
    // Same host, another port or scheme is another origin too.
    await expectLater(
      transport.get(
        Uri.parse('https://127.0.0.1:${own.port}/session'),
        bearer: token,
        maxResponseBytes: limit,
        timeout: timeout,
      ),
      failure(SyncHttpFailureKind.crossOrigin),
    );
    expect(other.requests, isEmpty);
    expect(own.requests, isEmpty);

    final response = await transport.get(
      own.uri('/session'),
      bearer: token,
      maxResponseBytes: limit,
      timeout: timeout,
    );
    expect(response.statusCode, 200);
    expect(own.authorizations.single, 'Bearer $token');
  });

  test('C5: a redirect to another origin is not followed', () async {
    final other = await loopback.serve(answer(200, '{}'.codeUnits));
    final own = await loopback.serve((request) async {
      request.response
        ..statusCode = 302
        ..headers.set(HttpHeaders.locationHeader, other.uri('/x').toString())
        ..write('redirect-payload');
      await request.response.close();
    });
    final response = await transportFor(own).get(
      own.uri('/session'),
      bearer: token,
      maxResponseBytes: limit,
      timeout: timeout,
    );
    expect(response.statusCode, 302);
    expect(response.body, isEmpty);
    expect(own.requests, hasLength(1));
    expect(other.requests, isEmpty);
  });

  test('no Authorization header without a bearer; no cookies kept', () async {
    final own = await loopback.serve((request) async {
      expect(request.cookies, isEmpty);
      expect(
        request.headers.value(HttpHeaders.acceptEncodingHeader),
        'identity',
      );
      request.response
        ..cookies.add(Cookie('session', 'synthetic-cookie'))
        ..write('{}');
      await request.response.close();
    });
    final transport = transportFor(own);
    for (var i = 0; i < 2; i++) {
      await transport.get(
        own.uri('/x'),
        maxResponseBytes: limit,
        timeout: timeout,
      );
    }
    expect(own.authorizations, [null, null]);
  });

  test('refuses forbidden headers and bounds before any I/O', () async {
    final own = await loopback.serve(answer(200, '{}'.codeUnits));
    final transport = transportFor(own);
    for (final uri in [
      Uri.parse('http://user:pw@127.0.0.1:${own.port}/x'),
      Uri.parse('http://127.0.0.1:${own.port}/x#fragment'),
    ]) {
      await expectLater(
        transport.get(
          uri,
          bearer: token,
          maxResponseBytes: limit,
          timeout: timeout,
        ),
        failure(SyncHttpFailureKind.invalidRequest),
        reason: '$uri',
      );
    }
    for (final headers in [
      {'Authorization': 'Bearer smuggled'},
      {'Cookie': 'a=b'},
      {'X-A': '1', 'x-a': '2'},
      {'X-A': 'a\r\nInjected: 1'},
    ]) {
      await expectLater(
        transport.get(
          own.uri('/x'),
          headers: headers,
          maxResponseBytes: limit,
          timeout: timeout,
        ),
        failure(SyncHttpFailureKind.invalidRequest),
        reason: '$headers',
      );
    }
    for (final bearer in ['', 'a b', 'a\nb']) {
      await expectLater(
        transport.get(
          own.uri('/x'),
          bearer: bearer,
          maxResponseBytes: limit,
          timeout: timeout,
        ),
        failure(SyncHttpFailureKind.invalidRequest),
      );
    }
    await expectLater(
      transport.get(
        own.uri('/x'),
        maxResponseBytes: SyncTransport.maxResponseLimit + 1,
        timeout: timeout,
      ),
      failure(SyncHttpFailureKind.invalidRequest),
    );
    expect(own.requests, isEmpty);
  });

  test('oversize responses fail, declared or streamed', () async {
    final declared = await loopback.serve(answer(200, List.filled(2048, 32)));
    await expectLater(
      transportFor(
        declared,
      ).get(declared.uri('/x'), maxResponseBytes: limit, timeout: timeout),
      failure(SyncHttpFailureKind.responseTooLarge),
    );
    final streamed = await loopback.serve((request) async {
      request.response.bufferOutput = false;
      for (var i = 0; i < 8; i++) {
        request.response.add(List.filled(512, 32));
        await request.response.flush();
      }
      await request.response.close();
    });
    await expectLater(
      transportFor(
        streamed,
      ).get(streamed.uri('/x'), maxResponseBytes: limit, timeout: timeout),
      failure(SyncHttpFailureKind.responseTooLarge),
    );
  });

  test('a slow server times out; an absent one is offline', () async {
    final release = Completer<void>();
    final slow = await loopback.serve((request) async {
      await release.future;
      await request.response.close();
    });
    await expectLater(
      transportFor(slow).get(
        slow.uri('/x'),
        maxResponseBytes: limit,
        timeout: const Duration(milliseconds: 200),
      ),
      failure(SyncHttpFailureKind.timeout),
    );
    release.complete();

    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    final absent = StubServer(port);
    await expectLater(
      transportFor(
        absent,
      ).get(absent.uri('/x'), maxResponseBytes: limit, timeout: timeout),
      failure(SyncHttpFailureKind.offline),
    );
  });

  test('close fails running and later requests', () async {
    final hold = Completer<void>();
    final own = await loopback.serve((request) async {
      await hold.future;
      await request.response.close();
    });
    final transport = transportFor(own);
    final running = transport.get(
      own.uri('/x'),
      maxResponseBytes: limit,
      timeout: timeout,
    );
    final closed = expectLater(running, failure(SyncHttpFailureKind.closed));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await transport.close();
    await closed;
    await expectLater(
      transport.get(own.uri('/x'), maxResponseBytes: limit, timeout: timeout),
      failure(SyncHttpFailureKind.closed),
    );
    hold.complete();
  });

  test('posts a form body with its content type', () async {
    final own = await loopback.serve((request) async {
      expect(
        request.headers.contentType?.mimeType,
        'application/x-www-form-urlencoded',
      );
      expect(await request.fold<int>(0, (n, c) => n + c.length), 10);
      request.response.write('{}');
      await request.response.close();
    });
    final response = await transportFor(own).post(
      own.uri('/t'),
      body: 'code=12345'.codeUnits,
      contentType: SyncContentType.form,
      maxResponseBytes: limit,
      timeout: timeout,
    );
    expect(response.statusCode, 200);
    expect(own.authorizations.single, isNull);
  });
}
