import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:alkion/sync/core/discovery.dart';
import 'package:alkion/sync/core/session.dart';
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

  const token = 'synthetic-access-token';

  /// A server whose discovery is the `none` example and whose session
  /// answers with [session].
  Future<(StubServer, Future<SyncSession> Function({String? token}))> serve(
    Future<void> Function(HttpRequest) session,
  ) async {
    final discovery = example('discovery.valid.2.json');
    final server = await loopback.serve((request) async {
      if (request.uri.path == '/.well-known/alkion-sync') {
        return answer(200, discovery)(request);
      }
      expect(request.uri.path, '/alkion-sync/v1/session');
      await session(request);
    });
    final transport = SyncTransport(server.address);
    transports.add(transport);
    final found = await Discovery.fetch(transport);
    return (
      server,
      ({String? token}) =>
          SyncSession.fetch(transport, found, accessToken: token),
    );
  }

  Matcher failure(SessionFailureKind kind, {String? message, int? seconds}) =>
      throwsA(
        isA<SessionFailure>()
            .having((f) => f.kind, 'kind', kind)
            .having((f) => f.message, 'message', message)
            .having(
              (f) => f.retryAfter,
              'retryAfter',
              seconds == null ? null : Duration(seconds: seconds),
            ),
      );

  List<int> error(String code, {String? message, int? retryAfter}) =>
      utf8.encode(
        jsonEncode({
          'error': code,
          'message': ?message,
          'retry_after': ?retryAfter,
        }),
      );

  test('C2: reads the session; a none server gets no Authorization', () async {
    final (server, fetch) = await serve(
      answer(200, example('session.valid.2.json')),
    );
    final session = await fetch();
    expect(server.authorizations, [null, null]);
    expect(session.account.id, 'default');
    expect(session.account.name, '');
    expect(session.collections, {
      SyncCollection.workouts: true,
      SyncCollection.exercises: true,
    });
    expect(session.limits.maxRequestBytes, 1048576);
    expect(session.limits.maxChanges, 50);
    expect(session.limits.maxChangeBytes, 262144);
    expect(session.limits.maxFetch, 200);
    expect(session.epoch, '1');
  });

  test('sends the bearer token to its own server', () async {
    final (server, fetch) = await serve(
      answer(200, example('session.valid.json')),
    );
    final session = await fetch(token: token);
    expect(server.authorizations.last, 'Bearer $token');
    expect(session.account.name, 'Sam Example');
    expect(session.collections[SyncCollection.goals], isFalse);
    expect(session.collections, hasLength(6));
  });

  test('C9: 401 is "Sign in again", whatever the body', () async {
    final (_, fetch) = await serve(answer(401, error('unauthorized')));
    await expectLater(
      fetch(token: token),
      failure(SessionFailureKind.signInAgain),
    );
    final (_, proxy) = await serve(answer(401, utf8.encode('<html>')));
    await expectLater(
      proxy(token: token),
      failure(SessionFailureKind.signInAgain),
    );
  });

  test(
    'C7: forbidden and account_unavailable are their own outcomes',
    () async {
      final (_, forbidden) = await serve(
        answer(403, error('forbidden', message: 'Not on this server.')),
      );
      await expectLater(
        forbidden(token: token),
        failure(SessionFailureKind.forbidden, message: 'Not on this server.'),
      );
      final (_, unavailable) = await serve(
        answer(403, error('account_unavailable', message: 'Ask the admin.')),
      );
      await expectLater(
        unavailable(token: token),
        failure(
          SessionFailureKind.accountUnavailable,
          message: 'Ask the admin.',
        ),
      );
    },
  );

  test('503 and 5xx retry later, with retry_after or Retry-After', () async {
    final (_, body) = await serve(answer(503, example('error.valid.2.json')));
    await expectLater(
      body(),
      failure(SessionFailureKind.retryLater, seconds: 120),
    );
    final (_, header) = await serve(
      answer(502, const [], headers: {'retry-after': '30'}),
    );
    await expectLater(
      header(),
      failure(SessionFailureKind.retryLater, seconds: 30),
    );
    final (_, busy) = await serve(answer(429, utf8.encode('slow down')));
    await expectLater(busy(), failure(SessionFailureKind.retryLater));
  });

  test('404 asks for discovery again; other answers are invalid', () async {
    final (_, missing) = await serve(answer(404, error('not_found')));
    await expectLater(missing(), failure(SessionFailureKind.notFound));
    final (_, bad) = await serve(answer(400, error('invalid_request')));
    await expectLater(bad(), failure(SessionFailureKind.invalid));
    final (_, moved) = await serve((request) async {
      request.response
        ..statusCode = 307
        ..headers.set(HttpHeaders.locationHeader, 'http://127.0.0.1:1/');
      await request.response.close();
    });
    await expectLater(moved(token: token), failure(SessionFailureKind.invalid));
    final (_, huge) = await serve(
      answer(200, List.filled(SyncSession.maxBytes + 1, 32)),
    );
    await expectLater(huge(), failure(SessionFailureKind.invalid));
  });

  test('a transport failure is unreachable', () async {
    final hold = Completer<void>();
    addTearDown(hold.complete);
    final (_, slow) = await serve((request) => hold.future);
    // The session's own timeout is 15 s; closing stands in for it here.
    final unreachable = expectLater(
      slow(),
      failure(SessionFailureKind.unreachable),
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await transports.last.close();
    await unreachable;
  });

  test('strict parsing rejects every invalid session document', () async {
    expect(
      () => SyncSession.parse(example('session.invalid.2.json')),
      throwsFormatException,
    );
    Map<String, Object?> valid() =>
        jsonDecode(utf8.decode(example('session.valid.json')))
            as Map<String, Object?>;
    final limits = valid()['limits']! as Map<String, Object?>;
    final cases = <String, Object?>{
      'no account': valid()..remove('account'),
      'empty account id': valid()..['account'] = {'id': '', 'name': 'x'},
      'no account name': valid()..['account'] = {'id': 'a'},
      'writable not bool': valid()
        ..['collections'] = {
          'workouts': {'writable': 'yes'},
        },
      'collection not object': valid()..['collections'] = {'workouts': true},
      'small request limit': valid()
        ..['limits'] = (Map.of(limits)..['max_request_bytes'] = 1000),
      'limit as float': valid()
        ..['limits'] = (Map.of(limits)..['max_changes'] = 1.5),
      'zero fetch': valid()..['limits'] = (Map.of(limits)..['max_fetch'] = 0),
      'no epoch': valid()..remove('epoch'),
      'epoch with a space': valid()..['epoch'] = 'e 1',
      'long epoch': valid()..['epoch'] = 'e' * 65,
    };
    for (final MapEntry(:key, :value) in cases.entries) {
      expect(
        () => SyncSession.parse(utf8.encode(jsonEncode(value))),
        throwsFormatException,
        reason: key,
      );
    }
    final extra = valid()..['later'] = {'x': 1};
    expect(
      SyncSession.parse(utf8.encode(jsonEncode(extra))).epoch,
      'e-2026-12-21-a',
    );
  });

  test('a collection the app does not know is skipped, not refused', () {
    final session = SyncSession.parse(example('session.invalid.json'));
    expect(session.collections, isEmpty);
    final mixed = SyncSession.parse(
      utf8.encode(
        jsonEncode(
          jsonDecode(utf8.decode(example('session.valid.json')))
            ..['collections'] = {
              'photos': {'writable': true, 'later': 1},
              'goals': {'writable': false},
            },
        ),
      ),
    );
    expect(mixed.collections, {SyncCollection.goals: false});
  });

  test('a retry delay is clamped to fifteen minutes', () async {
    final (_, body) = await serve(
      answer(503, error('unavailable', retryAfter: 86400)),
    );
    await expectLater(
      body(),
      failure(SessionFailureKind.retryLater, seconds: 900),
    );
    final (_, header) = await serve(
      answer(500, const [], headers: {'retry-after': '3600'}),
    );
    await expectLater(
      header(),
      failure(SessionFailureKind.retryLater, seconds: 900),
    );
  });

  test('a session the app cannot read is invalid', () async {
    final (_, invalid) = await serve(
      answer(200, example('session.invalid.2.json')),
    );
    await expectLater(invalid(), failure(SessionFailureKind.invalid));
  });
}
