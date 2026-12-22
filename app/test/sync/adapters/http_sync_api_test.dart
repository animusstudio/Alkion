import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:alkion/sync/adapters/http_sync_api.dart';
import 'package:alkion/sync/core/server_identity.dart';
import 'package:alkion/sync/core/transport.dart';
import 'package:alkion/sync/engine/sync_api.dart';
import 'package:alkion/sync/engine/sync_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support.dart';

// Sync engine plan C2 (E15): the engine's five calls over the connection's
// transport, against a scripted loopback server.

final class _Token implements SyncAuthorization {
  String? token = 't-1';
  int refreshes = 0;

  @override
  Future<String?> accessToken() async => token;

  @override
  Future<bool> refresh() async {
    refreshes++;
    return true;
  }
}

List<int> _json(Object? value) => utf8.encode(jsonEncode(value));

Map<String, Object?> _record(String id, {String version = 'v1'}) => {
  'collection': 'goals',
  'id': id,
  'version': version,
  'deleted': false,
  'edited_at': '2026-12-21T10:00:00.000Z',
  'body': {'format': 'x', 'version': 1},
  'later_member': true,
};

void main() {
  final loopback = Loopback();
  late StubServer stub;
  late SyncTransport transport;
  late HttpSyncApi api;
  late _Token token;
  var serverId = 'server-1';
  late Future<void> Function(HttpRequest) data;
  final bodies = <String>[];

  setUp(() async {
    serverId = 'server-1';
    bodies.clear();
    data = answer(200, _json({}));
    stub = await loopback.serve((request) async {
      if (request.uri.path == '/.well-known/alkion-sync') {
        return answer(
          200,
          _json({
            'protocol': 'alkion-sync',
            'versions': [1],
            'api': {'1': 'alkion-sync/v1'},
            'server': {'id': serverId, 'name': 'Example'},
            'sign_in': {
              'methods': ['none'],
            },
          }),
        )(request);
      }
      bodies.add(await utf8.decodeStream(request));
      await data(request);
    });
    transport = SyncTransport(stub.address);
    token = _Token();
    api = HttpSyncApi(
      transport: transport,
      identity: ServerIdentity(stub.address, 'server-1'),
      authorization: token,
    );
  });
  tearDown(() async {
    await transport.close();
    await loopback.close();
  });

  Iterable<HttpRequest> calls() => stub.requests.where(
    (request) => request.uri.path != '/.well-known/alkion-sync',
  );

  Future<SyncApiFailure> failure(Future<Object?> call) async {
    try {
      await call;
    } on SyncApiFailure catch (failure) {
      return failure;
    }
    fail('The call succeeded');
  }

  test('building it makes no request; a push carries each change\'s bytes '
      'unchanged, the epoch and the token', () async {
    expect(stub.requests, isEmpty);
    data = answer(
      200,
      _json({
        'results': [
          {'change_id': 'c-1', 'result': 'applied', 'record': _record('g-1')},
          {
            'change_id': 'c-2',
            'result': 'rejected',
            'record': null,
            'reason': 'duplicate',
            'duplicate_of': 'g-9',
          },
        ],
      }),
    );
    // Not canonical on purpose: the bytes travel as stored.
    final one = Uint8List.fromList(utf8.encode('{"change_id":"c-1" , "n":1}'));
    final two = Uint8List.fromList(utf8.encode('{"change_id":"c-2"}'));
    final results = await api.push('e-1', [one, two]);
    expect(
      bodies.single,
      '{"changes":[{"change_id":"c-1" , "n":1},{"change_id":"c-2"}]}',
    );
    final request = calls().single;
    expect(request.method, 'POST');
    expect(request.uri.path, '/alkion-sync/v1/push');
    expect(request.headers.value('alkion-epoch'), 'e-1');
    expect(stub.authorizations.last, 'Bearer t-1');
    expect([results[0].changeId, results[0].result], ['c-1', 'applied']);
    expect(results[0].record!.version, 'v1');
    expect(results[0].record!.envelope['later_member'], isTrue);
    expect(results[1].record, isNull);
    expect(results[1].members['duplicate_of'], 'g-9');
  });

  test('feed, listing and fetch send what the protocol names and read the '
      'answers', () async {
    data = answer(
      200,
      _json({
        'records': [_record('g-1')],
        'cursor': 'c.1',
        'more': true,
      }),
    );
    final page = await api.feed('e-1', cursor: 'c.0', limit: 7);
    expect(
      [page.records.single.id, page.cursor, page.more],
      ['g-1', 'c.1', true],
    );
    expect(calls().last.uri.queryParameters, {'limit': '7', 'cursor': 'c.0'});
    await api.feed('e-1', limit: 7);
    expect(calls().last.uri.queryParameters, {'limit': '7'});

    data = answer(
      200,
      _json({
        'entries': [
          {'id': 'g-1', 'version': 'v1', 'deleted': true},
        ],
        'next_page': 'p-2',
      }),
    );
    final listing = await api.listing(
      'e-1',
      SyncCollection.goals,
      page: 'p-1',
      limit: 3,
    );
    expect(listing.nextPage, 'p-2');
    expect(
      [listing.entries.single.id, listing.entries.single.deleted],
      ['g-1', true],
    );
    expect(calls().last.uri.queryParameters, {
      'collection': 'goals',
      'limit': '3',
      'page': 'p-1',
    });

    data = answer(
      200,
      _json({
        'records': [_record('g-1', version: 'v4')],
      }),
    );
    final fetched = await api.fetch('e-1', const [
      SyncRecordRef(SyncCollection.goals, 'g-1'),
      SyncRecordRef(SyncCollection.goals, 'g-2'),
    ]);
    expect(fetched.single.version, 'v4');
    expect(jsonDecode(bodies.last), {
      'records': [
        {'collection': 'goals', 'id': 'g-1'},
        {'collection': 'goals', 'id': 'g-2'},
      ],
    });
  });

  test('the error table: each status becomes the failure the engine acts '
      'on', () async {
    Future<SyncApiFailure> after(
      int status,
      Object? body, {
      Map<String, String> headers = const {},
    }) {
      data = answer(status, _json(body), headers: headers);
      return failure(api.feed('e-1', limit: 1));
    }

    expect(
      (await after(401, {'error': 'unauthorized'})).kind,
      SyncApiFailureKind.unauthorized,
    );
    final forbidden = await after(403, {
      'error': 'forbidden',
      'message': 'No.',
    });
    expect(
      [forbidden.kind, forbidden.message],
      [SyncApiFailureKind.forbidden, 'No.'],
    );
    expect(
      (await after(403, {'error': 'account_unavailable'})).kind,
      SyncApiFailureKind.accountUnavailable,
    );
    final epoch = await after(409, {'error': 'epoch_mismatch', 'epoch': 'e-2'});
    expect(
      [epoch.kind, epoch.epoch],
      [SyncApiFailureKind.epochMismatch, 'e-2'],
    );
    // A 409 that names no epoch is not an epoch change, and like any 4xx
    // the protocol gives no meaning it is not the server's word on the
    // request's content.
    expect(
      (await after(409, {'error': 'epoch_mismatch'})).kind,
      SyncApiFailureKind.refused,
    );
    for (final status in [405, 415, 422]) {
      expect(
        (await after(status, {'error': 'no'})).kind,
        SyncApiFailureKind.refused,
      );
    }
    expect(
      (await after(410, {'error': 'cursor_expired'})).kind,
      SyncApiFailureKind.cursorExpired,
    );
    expect(
      (await after(413, {'error': 'too_large'})).kind,
      SyncApiFailureKind.tooLarge,
    );
    expect(
      (await after(400, {'error': 'invalid_request'})).kind,
      SyncApiFailureKind.invalidRequest,
    );
    final busy = await after(429, {'error': 'rate_limited', 'retry_after': 7});
    expect(
      [busy.kind, busy.retryAfter],
      [SyncApiFailureKind.retryLater, const Duration(seconds: 7)],
    );
    final down = await after(503, 'down', headers: {'retry-after': '12'});
    expect(
      [down.kind, down.retryAfter],
      [SyncApiFailureKind.retryLater, const Duration(seconds: 12)],
    );
    expect(
      (await after(200, ['not', 'an', 'object'])).kind,
      SyncApiFailureKind.invalidResponse,
    );
    expect(
      (await after(200, {
        'records': [_record('not an id')],
        'cursor': 'c',
        'more': false,
      })).kind,
      SyncApiFailureKind.invalidResponse,
    );
    expect(token.refreshes, 0);
    expect(await api.reauthorize(), isTrue);
    expect(token.refreshes, 1);
  });

  test('a 404 reads discovery again once; a server that then names another '
      'identity gets no further request', () async {
    data = answer(404, _json({'error': 'not_found'}));
    expect(
      (await failure(api.feed('e-1', limit: 1))).kind,
      SyncApiFailureKind.notFound,
    );
    final discoveries = stub.requests
        .where((r) => r.uri.path == '/.well-known/alkion-sync')
        .length;
    expect(discoveries, 2);
    expect(calls(), hasLength(2));

    serverId = 'server-2';
    final before = calls().length;
    expect(
      (await failure(api.feed('e-1', limit: 1))).kind,
      SyncApiFailureKind.serverChanged,
    );
    // One call with the identity known before, then discovery, then nothing.
    expect(calls(), hasLength(before + 1));
  });

  test('no answer is unreachable', () async {
    await loopback.close();
    expect(
      (await failure(api.feed('e-1', limit: 1))).kind,
      SyncApiFailureKind.unreachable,
    );
  });

  test('a transport of another server is refused', () {
    expect(
      () => HttpSyncApi(
        transport: transport,
        identity: ServerIdentity(StubServer(stub.port + 1).address, 'server-1'),
      ),
      throwsArgumentError,
    );
  });
}
