import 'dart:async';
import 'dart:io';

import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/sync/connection.dart';
import 'package:alkion/sync/connection_record.dart';
import 'package:alkion/sync/core/secret_store.dart';
import 'package:alkion/sync/core/server_address.dart';
import 'package:alkion/sync/core/sign_in_steps.dart';
import 'package:alkion/sync/core/tokens.dart';
import 'package:alkion/sync/oidc_sign_in.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/sync_reference/reference_server.dart';
import 'sign_in_support.dart';
import 'support.dart';

void main() {
  late Directory root;
  late LocalStore store;
  late MemorySecretStore secrets;
  final closers = <Future<void> Function()>[];
  final loopback = Loopback();

  Future<LocalStore> openStore() async {
    final profile = await AlkionProfile.open(
      supportRoot: Directory('${root.path}/dev.animusstudio.alkion.dev'),
    );
    return LocalStore.open(
      profile: profile,
      expectedProfileId: profile.profileId,
    );
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('alkion-sync-connection');
    store = await openStore();
    secrets = MemorySecretStore();
  });
  tearDown(() async {
    for (final close in closers.reversed) {
      await close();
    }
    closers.clear();
    await loopback.close();
    await store.close();
    await root.delete(recursive: true);
  });

  SyncConnectionController controller({SyncOidcPort? oidc}) {
    final c = SyncConnectionController(
      secrets: secrets,
      records: LocalSyncConnectionRecords(store),
      oidc: oidc,
    );
    closers.add(c.close);
    return c;
  }

  Future<SyncConnectionRecord?> stored() =>
      LocalSyncConnectionRecords(store).load();

  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 500 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(done(), isTrue);
  }

  Future<FakeSyncServer> fake({
    String serverId = 'fake-server',
    List<String> methods = const ['steps'],
    Map<String, Object?>? oidc,
    bool immediateCode = true,
  }) async {
    final server = await FakeSyncServer.start(
      serverId: serverId,
      methods: methods,
      oidc: oidc,
    );
    if (immediateCode) {
      server.challenge = (form) =>
          (200, {'authorization_code': server.issueCode(form)});
    }
    closers.add(server.close);
    return server;
  }

  /// Connects and signs in with [method], accepting the HTTP warning.
  Future<void> signIn(
    SyncConnectionController c,
    String address, [
    SyncSignInMethod method = SyncSignInMethod.steps,
  ]) async {
    await c.connect(address);
    expect(c.phase, SyncConnectionPhase.choosingMethod);
    c.acceptHttpWarning();
    await c.chooseMethod(method);
    expect(c.phase, SyncConnectionPhase.connected, reason: '${c.error}');
  }

  Future<void> expectNothingStored() async {
    expect(secrets.writes, isEmpty);
    expect(secrets.values, isEmpty);
    expect(await stored(), isNull);
  }

  test('D10: construction and restore make no network call', () async {
    final server = await fake();
    final c = controller();
    await c.restore();
    expect(c.phase, SyncConnectionPhase.disconnected);
    expect(server.received, isEmpty);
  });

  test('C2, C6: a none server connects after the warning, once', () async {
    final reference = await ReferenceServer.start();
    closers.add(reference.close);
    final c = controller();
    await c.connect(reference.address);
    expect(c.server!.methods, [SyncSignInMethod.none]);
    expect(c.server!.name, 'Alkion reference server');
    expect(c.needsHttpWarning, isTrue);
    await c.chooseMethod(SyncSignInMethod.none);
    expect(c.phase, SyncConnectionPhase.choosingMethod);
    c.acceptHttpWarning();
    await c.chooseMethod(SyncSignInMethod.none);
    expect(c.phase, SyncConnectionPhase.connected);
    final record = c.connection!;
    expect((record.accountId, record.accountName), ('default', ''));
    expect(
      (record.serverName, record.identity.serverId),
      ('Alkion reference server', 'alkion-sync-reference'),
    );
    expect(record.httpWarningShown, isTrue);
    expect(secrets.writes, isEmpty, reason: 'none has no token');
    expect((await stored())!.signedIn, isTrue);

    await c.disconnect();
    await c.connect(reference.address);
    expect(c.needsHttpWarning, isFalse, reason: 'shown once per server');
  });

  test('C2: the methods are exactly those the server lists', () async {
    final both = await fake(
      methods: ['steps', 'oidc'],
      oidc: {
        'issuer': 'http://127.0.0.1:9',
        'client_id': 'alkion',
        'scopes': ['openid'],
      },
    );
    final c = controller();
    await c.connect(both.address);
    expect(c.server!.methods, [SyncSignInMethod.steps, SyncSignInMethod.oidc]);
    final unknown = await fake(methods: ['passkey']);
    await c.connect(unknown.address);
    expect(c.error, SyncConnectionError.newerAlkionNeeded);
  });

  test('C3: no valid discovery document stores nothing', () async {
    final stub = await loopback.serve(answer(404, const []));
    final c = controller();
    await c.connect('http://127.0.0.1:${stub.port}');
    expect(
      (c.phase, c.error),
      (SyncConnectionPhase.failed, SyncConnectionError.notAlkionServer),
    );
    await c.connect('ftp://example.org');
    expect(c.error, SyncConnectionError.invalidAddress);
    expect(c.addressError, ServerAddressError.scheme);
    await expectNothingStored();
  });

  test('C4: steps at the reference server, a wrong password retried, '
      'no token before success', () async {
    final reference = await ReferenceServer.start(
      credentials: true,
      user: 'sam',
      password: 'correct horse',
    );
    closers.add(reference.close);
    final c = controller();
    await c.connect(reference.address);
    c.acceptHttpWarning();
    final running = c.chooseMethod(SyncSignInMethod.steps);
    await until(() => c.step != null);
    expect(c.step, isA<CredentialsStep>());
    await expectNothingStored();
    c.answer(CredentialsAnswer(username: 'sam', password: 'wrong'));
    await until(() => c.step?.repeated ?? false);
    expect(c.step!.message, 'Wrong username or password.');
    await expectNothingStored();
    c.answer(CredentialsAnswer(username: 'sam', password: 'correct horse'));
    await running;
    expect(c.phase, SyncConnectionPhase.connected);
    final key = c.connection!.secretKey;
    expect(secrets.values.keys, [key.storageKey]);
    expect(
      SyncTokens.fromSecret(secrets.values[key.storageKey]!)!.method,
      SyncSignInMethod.steps,
    );
  });

  test('C4: an unknown step offers the browser only with oidc', () async {
    for (final withOidc in [true, false]) {
      final server = await fake(
        methods: ['steps', if (withOidc) 'oidc'],
        oidc: withOidc
            ? {
                'issuer': 'http://127.0.0.1:9',
                'client_id': 'alkion',
                'scopes': ['openid'],
              }
            : null,
        immediateCode: false,
      );
      server.challenge = (_) => (403, stepBody('as-1', {'kind': 'passkey'}));
      final c = controller();
      await c.connect(server.address);
      c.acceptHttpWarning();
      await c.chooseMethod(SyncSignInMethod.steps);
      if (withOidc) {
        expect(
          (c.phase, c.browserOffered),
          (SyncConnectionPhase.choosingMethod, true),
        );
        expect(c.server!.methods, [SyncSignInMethod.oidc]);
      } else {
        expect(c.error, SyncConnectionError.newerAlkionNeeded);
      }
    }
    await expectNothingStored();
  });

  test(
    'C5: a known server ID at another address gets no stored token',
    () async {
      final a = await fake(serverId: 'same')
        ..tokenPrefix = 'a-';
      final b = await fake(serverId: 'same')
        ..tokenPrefix = 'b-';
      final c = controller();
      await signIn(c, a.address);
      final first = c.connection!;
      await c.connect(b.address);
      final atB = SyncSecretKey(c.server!.identity, first.accountId);
      expect(await secrets.read(atB), isNull);
      c.acceptHttpWarning();
      await c.chooseMethod(SyncSignInMethod.steps);
      expect(c.phase, SyncConnectionPhase.connected);
      expect(
        b.received.map((r) => r.authorization),
        everyElement(anyOf(isNull, startsWith('Bearer b-'))),
      );
      // The new server replaced the old one: its tokens are gone.
      expect(secrets.values.keys, [atB.storageKey]);
      expect(secrets.deletes, [first.secretKey.storageKey]);
    },
  );

  test(
    'C5: another server ID at the connected address gets no token',
    () async {
      final server = await fake();
      final c = controller();
      await signIn(c, server.address);
      final sessions = server.calls('/alkion-sync/v1/session').length;
      server.serverId = 'replaced';
      await c.checkSession();
      expect(c.error, SyncConnectionError.serverChanged);
      expect(server.calls('/alkion-sync/v1/session'), hasLength(sessions));
    },
  );

  test('C7: forbidden and account_unavailable have their own errors', () async {
    final server = await fake(methods: ['none']);
    final c = controller();
    for (final (code, error) in [
      ('forbidden', SyncConnectionError.forbidden),
      ('account_unavailable', SyncConnectionError.accountUnavailable),
    ]) {
      server.session = (_) => (403, {'error': code, 'message': 'Text $code'});
      await c.connect(server.address);
      c.acceptHttpWarning();
      await c.chooseMethod(SyncSignInMethod.none);
      expect(
        (c.phase, c.error, c.message),
        (SyncConnectionPhase.failed, error, 'Text $code'),
      );
    }
    await expectNothingStored();

    server.session = null;
    await signIn(c, server.address, SyncSignInMethod.none);
    server.session = (_) => (403, {'error': 'forbidden'});
    await c.checkSession();
    expect(c.error, SyncConnectionError.forbidden);
    expect(c.phase, isNot(SyncConnectionPhase.signInAgain));
    expect((await stored())!.signedIn, isTrue);
  });

  test('C8: Disconnect removes the tokens and keeps the rest; signing in '
      'again finds the same identity', () async {
    final server = await fake();
    final c = controller();
    await signIn(c, server.address);
    final first = c.connection!;
    await c.disconnect();
    expect(c.phase, SyncConnectionPhase.disconnected);
    expect(secrets.values, isEmpty);
    expect(secrets.deletes, [first.secretKey.storageKey]);
    final kept = (await stored())!;
    expect(kept.signedIn, isFalse);
    expect(
      (kept.identity, kept.accountId, kept.httpWarningShown),
      (first.identity, first.accountId, true),
    );
    await c.connect(server.address);
    expect(c.needsHttpWarning, isFalse);
    await c.chooseMethod(SyncSignInMethod.steps);
    expect(c.connection!.identity, first.identity);
    expect(c.connection!.secretKey, first.secretKey);
    expect(secrets.values.keys, [first.secretKey.storageKey]);
  });

  test(
    'C9: a revoked token reports Sign in again and keeps everything',
    () async {
      var reference = await ReferenceServer.start(
        credentials: true,
        user: 'sam',
        password: 'correct horse',
      );
      final port = Uri.parse(reference.address).port;
      final c = controller();
      await c.connect(reference.address);
      c.acceptHttpWarning();
      final running = c.chooseMethod(SyncSignInMethod.steps);
      await until(() => c.step != null);
      c.answer(CredentialsAnswer(username: 'sam', password: 'correct horse'));
      await running;
      expect(c.phase, SyncConnectionPhase.connected);
      // A restarted reference server has forgotten every token.
      await reference.close();
      reference = await ReferenceServer.start(
        port: port,
        credentials: true,
        user: 'sam',
        password: 'correct horse',
      );
      closers.add(reference.close);
      await c.checkSession();
      expect(c.phase, SyncConnectionPhase.signInAgain);
      expect((await stored())!.signedIn, isTrue);
      expect(secrets.values, hasLength(1));
    },
  );

  test('C9: an expired token refreshes once at the server; a refused '
      'refresh asks to sign in again', () async {
    final server = await fake();
    final c = controller();
    await signIn(c, server.address);
    server.access.clear();
    await c.checkSession();
    expect(c.phase, SyncConnectionPhase.connected);
    final refreshes = server
        .calls('/sign-in/token')
        .where((r) => r.form['grant_type'] == 'refresh_token');
    expect(refreshes, hasLength(1));
    expect(secrets.writes, hasLength(2));
    server.revokeAll();
    await c.checkSession();
    expect(c.phase, SyncConnectionPhase.signInAgain);
    expect((await stored())!.signedIn, isTrue);
  });

  group('cancel leaves nothing behind', () {
    test('while reading the server', () async {
      final server = await fake();
      server.gateDiscovery = Completer();
      final c = controller();
      final connecting = c.connect(server.address);
      await until(() => server.received.isNotEmpty);
      expect(c.phase, SyncConnectionPhase.readingServer);
      await c.cancel();
      server.gateDiscovery!.complete();
      await connecting;
      expect(c.phase, SyncConnectionPhase.disconnected);
      await expectNothingStored();
    });

    test('while choosing a method', () async {
      final server = await fake();
      final c = controller();
      await c.connect(server.address);
      await c.cancel();
      expect((c.phase, c.server), (SyncConnectionPhase.disconnected, null));
      await expectNothingStored();
    });

    test('on a step', () async {
      final server = await fake(immediateCode: false);
      server.challenge = (_) => (403, stepBody('as-1', {'kind': 'code'}));
      final c = controller();
      await c.connect(server.address);
      c.acceptHttpWarning();
      final running = c.chooseMethod(SyncSignInMethod.steps);
      await until(() => c.step != null);
      await c.cancel();
      await running;
      expect((c.phase, c.step), (SyncConnectionPhase.disconnected, null));
      await expectNothingStored();
    });

    test('during the code exchange', () async {
      final server = await fake();
      server.gateToken = Completer();
      final c = controller();
      await c.connect(server.address);
      c.acceptHttpWarning();
      final running = c.chooseMethod(SyncSignInMethod.steps);
      await until(() => server.calls('/sign-in/token').isNotEmpty);
      await c.cancel();
      server.gateToken!.complete();
      await running;
      expect(c.phase, SyncConnectionPhase.disconnected);
      await expectNothingStored();
    });

    test('in the browser', () async {
      final issuer = await FakeIssuer.start();
      closers.add(issuer.close);
      final server = await fake(
        methods: ['oidc'],
        oidc: {
          'issuer': issuer.issuer,
          'client_id': 'alkion',
          'scopes': ['openid'],
        },
      );
      final back = Completer<Uri?>();
      final browser = FakeBrowser((_, _, _) => back.future);
      final c = controller(
        oidc: OidcSyncSignIn(
          browserFor: (_) => browser,
          redirectUri: () async => Uri.parse('http://127.0.0.1:43219/callback'),
        ),
      );
      await c.connect(server.address);
      c.acceptHttpWarning();
      final running = c.chooseMethod(SyncSignInMethod.oidc);
      await until(() => browser.calls.isNotEmpty);
      await c.cancel();
      back.complete(null);
      await running;
      expect(c.phase, SyncConnectionPhase.disconnected);
      expect(browser.cancelled, 1);
      await expectNothingStored();
    });
  });

  test(
    'oidc: tokens from the issuer; the refresh token goes there only',
    () async {
      final issuer = await FakeIssuer.start();
      closers.add(issuer.close);
      final server = await fake(
        methods: ['oidc'],
        oidc: {
          'issuer': issuer.issuer,
          'client_id': 'alkion',
          'scopes': ['openid', 'offline_access'],
        },
      );
      server.session = (bearer) => issuer.access.contains(bearer)
          ? (200, server.sessionBody())
          : (401, {'error': 'unauthorized'});
      final c = controller(
        oidc: OidcSyncSignIn(
          browserFor: (_) =>
              FakeBrowser((uri, _, _) async => issuer.authorize(uri)),
          redirectUri: () async => Uri.parse('http://127.0.0.1:43219/callback'),
        ),
      );
      await signIn(c, server.address, SyncSignInMethod.oidc);
      expect(c.connection!.method, SyncSignInMethod.oidc);
      issuer.access.clear();
      await c.checkSession();
      expect(c.phase, SyncConnectionPhase.connected);
      expect(issuer.received.last.form['grant_type'], 'refresh_token');
      expect(
        server.received.expand((r) => r.form.keys),
        isNot(contains('refresh_token')),
      );
    },
  );

  test('a restart restores the connection from the record and the secret '
      'store, with no network', () async {
    final server = await fake();
    final c = controller();
    await signIn(c, server.address);
    final first = c.connection!;
    final calls = server.received.length;
    await c.close();
    await store.close();
    store = await openStore();
    final again = controller();
    await again.restore();
    expect(again.phase, SyncConnectionPhase.connected);
    expect(
      (again.connection!.serverName, again.connection!.accountName),
      ('Fake server', 'Sam Example'),
    );
    expect(again.connection!.secretKey, first.secretKey);
    expect(server.received, hasLength(calls));
    await again.checkSession();
    expect(again.phase, SyncConnectionPhase.connected);
  });

  test(
    'a restored connection without its token asks to sign in again',
    () async {
      final server = await fake();
      final c = controller();
      await signIn(c, server.address);
      secrets.values.clear();
      await c.restore();
      expect(c.phase, SyncConnectionPhase.signInAgain);
    },
  );

  test('Change server keeps the connection until Cancel or success', () async {
    final a = await fake();
    final b = await fake(serverId: 'other');
    final c = controller();
    await signIn(c, a.address);
    final first = c.connection!;
    c.changeServer();
    expect(
      (c.phase, c.changingServer),
      (SyncConnectionPhase.disconnected, true),
    );
    await c.connect(b.address);
    await c.cancel();
    expect(c.phase, SyncConnectionPhase.connected);
    expect(c.connection, same(first));
    expect(secrets.values.keys, [first.secretKey.storageKey]);
  });

  group('review findings', () {
    Iterable<Received> refreshes(FakeSyncServer server) => server
        .calls('/sign-in/token')
        .where((r) => r.form['grant_type'] == 'refresh_token');

    test('a refresh answer after Disconnect writes no token', () async {
      final server = await fake();
      final c = controller();
      await signIn(c, server.address);
      server.access.clear();
      server.gateToken = Completer();
      final checking = c.checkSession();
      await until(() => refreshes(server).isNotEmpty);
      await c.disconnect();
      expect(secrets.values, isEmpty);
      server.gateToken!.complete();
      await checking;
      expect(secrets.values, isEmpty);
      expect(c.phase, SyncConnectionPhase.disconnected);
    });

    test('a refresh answer after Change server and a new sign-in writes no '
        'token for the old slot', () async {
      final a = await fake()
        ..tokenPrefix = 'a-';
      final b = await fake(serverId: 'other')
        ..tokenPrefix = 'b-';
      final c = controller();
      await signIn(c, a.address);
      final old = c.connection!.secretKey;
      a.access.clear();
      a.gateToken = Completer();
      final checking = c.checkSession();
      await until(() => refreshes(a).isNotEmpty);
      c.changeServer();
      await signIn(c, b.address);
      a.gateToken!.complete();
      await checking;
      expect(c.phase, SyncConnectionPhase.connected);
      expect(c.connection!.identity.serverId, 'other');
      expect(secrets.values.keys, [c.connection!.secretKey.storageKey]);
      expect(secrets.values.containsKey(old.storageKey), isFalse);
    });

    test('C5: a steps refresh to another origin is refused before any '
        'request', () async {
      final server = await fake();
      final other = await fake(serverId: 'elsewhere');
      final c = controller();
      await signIn(c, server.address);
      final key = c.connection!.secretKey;
      final real = SyncTokens.fromSecret(secrets.values[key.storageKey]!)!;
      secrets.values[key.storageKey] = SyncTokens(
        method: SyncSignInMethod.steps,
        accessToken: real.accessToken,
        refreshToken: real.refreshToken,
        tokenEndpoint: Uri.parse('${other.address}/sign-in/token'),
        clientId: 'alkion',
      ).toSecret();
      await c.restore();
      expect(c.phase, SyncConnectionPhase.connected);
      server.access.clear();
      final writes = secrets.writes.length;
      await c.checkSession();
      expect(c.phase, SyncConnectionPhase.signInAgain);
      expect(other.received, isEmpty);
      expect(refreshes(server), isEmpty);
      expect(secrets.writes, hasLength(writes));
    });

    test('cancel during the session read after the exchange leaves nothing '
        'behind', () async {
      final server = await fake();
      server.gateSession = Completer();
      final c = controller();
      await c.connect(server.address);
      c.acceptHttpWarning();
      final running = c.chooseMethod(SyncSignInMethod.steps);
      await until(() => server.calls('/alkion-sync/v1/session').isNotEmpty);
      await c.cancel();
      server.gateSession!.complete();
      await running;
      expect(c.phase, SyncConnectionPhase.disconnected);
      await expectNothingStored();
    });

    test('Disconnect during the commit takes effect after it', () async {
      final server = await fake();
      final gate = secrets.gateWrite = Completer();
      final c = controller();
      await c.connect(server.address);
      c.acceptHttpWarning();
      final running = c.chooseMethod(SyncSignInMethod.steps);
      await until(() => secrets.writePending);
      final disconnecting = c.disconnect();
      expect(c.phase, SyncConnectionPhase.signingIn);
      secrets.gateWrite = null;
      gate.complete();
      await running;
      await disconnecting;
      expect(c.phase, SyncConnectionPhase.disconnected);
      expect(secrets.values, isEmpty);
      expect((await stored())!.signedIn, isFalse);
    });

    test('checkSession during a sign-in does not disturb it', () async {
      final a = await fake();
      final b = await fake(serverId: 'other', immediateCode: false);
      b.challenge = (form) => form['auth_session'] == null
          ? (403, stepBody('as-1', {'kind': 'code'}))
          : (200, {'authorization_code': b.issueCode(form)});
      final c = controller();
      await signIn(c, a.address);
      final calls = a.received.length;
      c.changeServer();
      await c.connect(b.address);
      c.acceptHttpWarning();
      final running = c.chooseMethod(SyncSignInMethod.steps);
      await until(() => c.step != null);
      await c.checkSession();
      expect(c.phase, SyncConnectionPhase.signingIn);
      expect(c.step, isA<CodeStep>());
      expect(a.received, hasLength(calls));
      c.answer(CodeAnswer('123456'));
      await running;
      expect(c.phase, SyncConnectionPhase.connected);
      expect(c.connection!.identity.serverId, 'other');
    });
  });

  group('final review', () {
    Iterable<Received> refreshes(FakeSyncServer server) => server
        .calls('/sign-in/token')
        .where((r) => r.form['grant_type'] == 'refresh_token');

    /// Starts a steps sign-in to [server] and holds it in the commit, at the
    /// token write. Returns the running sign-in and the gate to release.
    Future<(Future<void>, Completer<void>)> holdCommit(
      SyncConnectionController c,
      FakeSyncServer server,
    ) async {
      final gate = secrets.gateWrite = Completer();
      await c.connect(server.address);
      c.acceptHttpWarning();
      final running = c.chooseMethod(SyncSignInMethod.steps);
      await until(() => secrets.writePending);
      return (running, gate);
    }

    test('a Disconnect asked for during the commit is not replaced by a '
        'later Cancel or restore', () async {
      final server = await fake();
      final c = controller();
      final (running, gate) = await holdCommit(c, server);
      final disconnecting = c.disconnect();
      final cancelling = c.cancel();
      final restoring = c.restore();
      secrets.gateWrite = null;
      gate.complete();
      await running;
      await Future.wait([disconnecting, cancelling, restoring]);
      expect(c.phase, SyncConnectionPhase.disconnected);
      expect(secrets.values, isEmpty);
      expect((await stored())!.signedIn, isFalse);
    });

    test('connect after a Disconnect asked for during the commit runs after '
        'it', () async {
      final server = await fake();
      final other = await fake(serverId: 'other');
      final c = controller();
      final (running, gate) = await holdCommit(c, server);
      final disconnecting = c.disconnect();
      final connecting = c.connect(other.address);
      secrets.gateWrite = null;
      gate.complete();
      await running;
      await Future.wait([disconnecting, connecting]);
      expect(c.phase, SyncConnectionPhase.choosingMethod);
      expect(c.server!.identity.serverId, 'other');
      expect(secrets.values, isEmpty);
      expect((await stored())!.signedIn, isFalse);
    });

    test(
      'a refreshed token the store refuses stays usable for the run',
      () async {
        final server = await fake();
        final c = controller();
        await signIn(c, server.address);
        final key = c.connection!.secretKey.storageKey;
        final kept = secrets.values[key];
        server.access.clear();
        secrets.failNextWrite = true;
        await c.checkSession();
        expect(
          (c.phase, c.error),
          (
            SyncConnectionPhase.failed,
            SyncConnectionError.secureStorageUnavailable,
          ),
        );
        expect(refreshes(server), hasLength(1));
        expect(secrets.values[key], kept, reason: 'the store is unchanged');
        expect((await stored())!.signedIn, isTrue);
        // The new token, held in memory, still opens the session.
        await c.checkSession();
        expect(c.phase, SyncConnectionPhase.connected);
        expect(refreshes(server), hasLength(1));
      },
    );

    test('Disconnect during a refresh write deletes after it', () async {
      final server = await fake();
      final c = controller();
      await signIn(c, server.address);
      server.access.clear();
      final gate = secrets.gateWrite = Completer();
      final checking = c.checkSession();
      await until(() => secrets.writePending);
      final deletes = secrets.deletes.length;
      final disconnecting = c.disconnect();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(secrets.deletes, hasLength(deletes), reason: 'waits the write');
      secrets.gateWrite = null;
      gate.complete();
      await disconnecting;
      await checking;
      expect(secrets.deletes, hasLength(deletes + 1));
      expect(secrets.values, isEmpty);
      expect(c.phase, SyncConnectionPhase.disconnected);
    });
  });
}
