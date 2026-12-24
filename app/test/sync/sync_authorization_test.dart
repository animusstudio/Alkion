import 'dart:async';
import 'dart:io';

import 'package:alkion/data/records_in_use.dart';
import 'package:alkion/domain/local_action.dart';
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/sync/connection.dart';
import 'package:alkion/sync/connection_record.dart';
import 'package:alkion/sync/core/tokens.dart';
import 'package:alkion/sync/engine/sync_api.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sign_in_support.dart';

// Sync engine plan C3: the engine's authorization over the connection
// controller (protocol 4.4), and the registry of records in use (E8).

void main() {
  late Directory root;
  late LocalStore store;
  late MemorySecretStore secrets;
  late DateTime now;
  final closers = <Future<void> Function()>[];

  setUp(() async {
    root = await Directory.systemTemp.createTemp('alkion-sync-auth-');
    final profile = await AlkionProfile.open(
      supportRoot: Directory('${root.path}/dev.animusstudio.alkion.dev'),
    );
    store = await LocalStore.open(
      profile: profile,
      expectedProfileId: profile.profileId,
    );
    secrets = MemorySecretStore();
    now = DateTime.now().toUtc();
  });
  tearDown(() async {
    for (final close in closers.reversed) {
      await close();
    }
    closers.clear();
    await store.close();
    await root.delete(recursive: true);
  });

  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 500 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(done(), isTrue);
  }

  Future<FakeSyncServer> fake() async {
    final server = await FakeSyncServer.start();
    server.challenge = (form) =>
        (200, {'authorization_code': server.issueCode(form)});
    closers.add(server.close);
    return server;
  }

  Future<SyncConnectionController> signedIn(FakeSyncServer server) async {
    final c = SyncConnectionController(
      secrets: secrets,
      records: LocalSyncConnectionRecords(store),
      now: () => now,
    );
    closers.add(c.close);
    await c.connect(server.address);
    c.acceptHttpWarning();
    await c.chooseMethod(SyncSignInMethod.steps);
    expect(c.phase, SyncConnectionPhase.connected);
    return c;
  }

  Iterable<Received> refreshes(FakeSyncServer server) => server
      .calls('/sign-in/token')
      .where((r) => r.form['grant_type'] == 'refresh_token');

  test('E-A5 a 401 refreshes once through the controller; the new token '
      'is stored and sent from then on', () async {
    final server = await fake();
    final c = await signedIn(server);
    final auth = c.syncAuthorization(c.connection!);
    final first = await auth.accessToken();
    expect(first, isNotNull);
    server.access.clear();
    expect(await auth.refresh(), isTrue);
    expect(refreshes(server), hasLength(1));
    expect(await auth.accessToken(), 'at-3');
    expect(secrets.writes, hasLength(2));
    expect(c.phase, SyncConnectionPhase.connected);
  });

  test('E-A5 a refused refresh reports Sign in again, once: the spent '
      'refresh token is not tried again', () async {
    final server = await fake();
    final c = await signedIn(server);
    final auth = c.syncAuthorization(c.connection!);
    server.revokeAll();
    expect(await auth.refresh(), isFalse);
    expect(await auth.refresh(), isFalse);
    expect(refreshes(server), hasLength(1));
    // Everything is kept: the record, the tokens, the connection.
    expect((await LocalSyncConnectionRecords(store).load())!.signedIn, isTrue);
    expect(secrets.values, hasLength(1));
  });

  test(
    'protocol 4.4 an expired token is refreshed before it is sent',
    () async {
      final server = await fake()
        ..expiresIn = 60;
      final c = await signedIn(server);
      final auth = c.syncAuthorization(c.connection!);
      expect(await auth.accessToken(), 'at-2');
      now = now.add(const Duration(minutes: 2));
      expect(await auth.accessToken(), 'at-3');
      expect(refreshes(server), hasLength(1));
    },
  );

  test(
    'an unreachable token endpoint is a retry, not a lost sign-in',
    () async {
      final server = await fake();
      final c = await signedIn(server);
      final auth = c.syncAuthorization(c.connection!);
      await server.close();
      await expectLater(
        auth.refresh(),
        throwsA(
          isA<SyncApiFailure>().having(
            (f) => f.kind,
            'kind',
            SyncApiFailureKind.unreachable,
          ),
        ),
      );
    },
  );

  test('fencing: Disconnect during a refresh writes no token and the '
      'refresh is not a success', () async {
    final server = await fake();
    final c = await signedIn(server);
    final auth = c.syncAuthorization(c.connection!);
    server.access.clear();
    server.gateToken = Completer();
    final refreshing = expectLater(
      auth.refresh(),
      throwsA(isA<SyncApiFailure>()),
    );
    await until(() => refreshes(server).isNotEmpty);
    await c.disconnect();
    server.gateToken!.complete();
    await refreshing;
    expect(secrets.values, isEmpty);
    expect(await auth.accessToken(), isNull);
    expect(await auth.refresh(), isFalse);
  });

  test('fencing: a renewal that starts in the same turn as Disconnect leaves '
      'no token', () async {
    for (final start in <Future<Object?> Function(SyncConnectionController)>[
      (c) => c.syncAuthorization(c.connection!).refresh(),
      (c) => c.syncAuthorization(c.connection!).accessToken(),
      (c) => c.checkSession(),
    ]) {
      final server = await fake()
        ..expiresIn = 60;
      final c = await signedIn(server);
      server.access.clear();
      now = now.add(const Duration(minutes: 2));
      server.gateToken = Completer();
      final disconnecting = c.disconnect();
      final renewing = start(c).then<void>((_) {}, onError: (Object _) {});
      await disconnecting;
      server.gateToken!.complete();
      await renewing;
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(secrets.values, isEmpty);
      expect(refreshes(server), isEmpty);
      expect(c.phase, SyncConnectionPhase.disconnected);
      expect(
        (await LocalSyncConnectionRecords(store).load())!.signedIn,
        isFalse,
      );
    }
  });

  test('a Disconnect the secret store refuses leaves sync working', () async {
    final server = await fake();
    final c = await signedIn(server);
    final auth = c.syncAuthorization(c.connection!);
    secrets
      ..gateDelete = Completer()
      ..failNextDelete = true;
    final disconnecting = c.disconnect();
    // Asked meanwhile: "try later", never "the sign-in is gone".
    final later = throwsA(
      isA<SyncApiFailure>().having(
        (f) => f.kind,
        'kind',
        SyncApiFailureKind.unreachable,
      ),
    );
    await expectLater(auth.accessToken(), later);
    await expectLater(auth.refresh(), later);
    secrets.gateDelete!.complete();
    await disconnecting;
    expect(c.error, SyncConnectionError.secureStorageUnavailable);
    expect(await auth.accessToken(), 'at-2');
    server.access.clear();
    expect(await auth.refresh(), isTrue);
    expect(await auth.accessToken(), 'at-3');
  });

  test('an authorization bound to one connection gives no token after '
      'another sign-in replaced it', () async {
    final a = await fake()
      ..tokenPrefix = 'a-';
    final b = await FakeSyncServer.start(serverId: 'other')
      ..tokenPrefix = 'b-';
    closers.add(b.close);
    b.challenge = (form) => (200, {'authorization_code': b.issueCode(form)});
    final c = await signedIn(a);
    final auth = c.syncAuthorization(c.connection!);
    expect(await auth.accessToken(), 'a-at-2');
    c.changeServer();
    await c.connect(b.address);
    c.acceptHttpWarning();
    await c.chooseMethod(SyncSignInMethod.steps);
    expect(c.connection!.identity.serverId, 'other');
    expect(await auth.accessToken(), isNull);
    expect(await auth.refresh(), isFalse);
    expect(await c.syncAuthorization(c.connection!).accessToken(), 'b-at-2');
  });

  group('one refresh at a time (protocol 4.4)', () {
    test('a check that starts while sync refreshes waits for it and uses '
        'its answer: one refresh, still connected', () async {
      final server = await fake();
      final c = await signedIn(server);
      final auth = c.syncAuthorization(c.connection!);
      server.access.clear();
      server.gateToken = Completer();
      final syncing = auth.refresh();
      await until(() => refreshes(server).isNotEmpty);
      final checking = c.checkSession();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      server.gateToken!.complete();
      expect(await syncing, isTrue);
      await checking;
      expect(c.phase, SyncConnectionPhase.connected);
      expect(refreshes(server), hasLength(1));
      expect(await auth.accessToken(), 'at-3');
    });

    test('sync that refreshes while a check refreshes joins it: one '
        'refresh, both succeed', () async {
      final server = await fake();
      final c = await signedIn(server);
      final auth = c.syncAuthorization(c.connection!);
      server.access.clear();
      server.gateToken = Completer();
      final checking = c.checkSession();
      await until(() => refreshes(server).isNotEmpty);
      final syncing = auth.refresh();
      server.gateToken!.complete();
      await checking;
      expect(await syncing, isTrue);
      expect(c.phase, SyncConnectionPhase.connected);
      expect(refreshes(server), hasLength(1));
      expect(await auth.accessToken(), 'at-3');
    });

    test('a refused refresh is not tried again by a later check', () async {
      final server = await fake();
      final c = await signedIn(server);
      final auth = c.syncAuthorization(c.connection!);
      server.revokeAll();
      expect(await auth.refresh(), isFalse);
      await c.checkSession();
      expect(c.phase, SyncConnectionPhase.signInAgain);
      expect(refreshes(server), hasLength(1));
    });
  });

  test('a sync pause for the sign-in shows on the connection, only for the '
      'connection it was made for', () async {
    final a = await fake();
    final c = await signedIn(a);
    final record = c.connection!;
    c.syncSignInLost(
      SyncConnectionRecord(
        identity: record.identity,
        serverName: record.serverName,
        method: record.method,
        accountId: 'another-account',
        accountName: '',
        httpWarningShown: true,
        signedIn: true,
      ),
    );
    expect(c.phase, SyncConnectionPhase.connected);
    c.syncSignInLost(record);
    expect(c.phase, SyncConnectionPhase.signInAgain);
    expect(c.connection!.signedIn, isTrue);
    expect(secrets.values, hasLength(1));
  });

  group('E8 records in use', () {
    test('a hold marks one record until released; two holds need two '
        'releases; a release twice does nothing', () {
      final inUse = RecordsInUse();
      expect(inUse.inUse(RecordKind.exercise, 'e1'), isFalse);
      final first = inUse.hold(RecordKind.exercise, 'e1');
      final second = inUse.hold(RecordKind.exercise, 'e1');
      expect(inUse.inUse(RecordKind.exercise, 'e1'), isTrue);
      expect(inUse.inUse(RecordKind.exercise, 'e2'), isFalse);
      expect(inUse.inUse(RecordKind.workout, 'e1'), isFalse);
      first.release();
      first.release();
      expect(first.released, isTrue);
      expect(inUse.inUse(RecordKind.exercise, 'e1'), isTrue);
      second.release();
      expect(inUse.inUse(RecordKind.exercise, 'e1'), isFalse);
    });

    test('a check names records until it is removed', () {
      final inUse = RecordsInUse();
      var running = 'w1';
      final remove = inUse.addCheck(
        (kind, id) => kind == RecordKind.workout && id == running,
      );
      expect(inUse.inUse(RecordKind.workout, 'w1'), isTrue);
      running = 'w2';
      expect(inUse.inUse(RecordKind.workout, 'w1'), isFalse);
      expect(inUse.inUse(RecordKind.workout, 'w2'), isTrue);
      remove();
      expect(inUse.inUse(RecordKind.workout, 'w2'), isFalse);
    });
  });
}
