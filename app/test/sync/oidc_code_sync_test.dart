import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:alkion/data/records_in_use.dart';
import 'package:alkion/domain/evidence.dart' show localBytes;
import 'package:alkion/domain/local_action.dart';
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/settings/settings_service.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/sync/connection.dart';
import 'package:alkion/sync/connection_record.dart';
import 'package:alkion/sync/core/tokens.dart';
import 'package:alkion/sync/engine/sync_engine.dart';
import 'package:alkion/sync/engine/sync_storage.dart';
import 'package:alkion/sync/oidc_sign_in.dart';
import 'package:alkion/sync/profile_sync.dart';
import 'package:alkion/sync/scheduler.dart';
import 'package:alkion/sync/signin/composite_browser.dart';
import 'package:alkion/sync/signin/native_sign_in.dart';
import 'package:alkion/sync/signin/sign_in_presenter.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/oidc_code_stand_in.dart';
import '../../tool/sync_reference/reference_server.dart';
import 'engine/engine_support.dart';
import 'oidc_code_support.dart';
import 'sign_in_support.dart';

// `oidc_code` (sync protocol section 4.6) with real cycles: the engine over a
// real store, the stand-in sign-in in front of the in-process reference
// server. Body formats are the stand-ins of engine_support.dart.

/// The in-app screens, for a server they cannot show.
final class _UnusedScreens implements AnimusSignInPresenter {
  final ends = <AnimusSignInEnd>[];
  @override
  Future<AnimusSignInAnswer> ask(AnimusSignInStep step) =>
      throw StateError('asked for $step');
  @override
  void progress(void Function() abort) {}
  @override
  void finish(AnimusSignInEnd end) => ends.add(end);
  @override
  void succeeded() => throw StateError('signed in with the in-app screens');
}

Future<(int, String)> _get(Uri uri) async {
  final client = HttpClient();
  try {
    final response = await (await client.getUrl(uri)).close();
    return (response.statusCode, await utf8.decodeStream(response));
  } finally {
    client.close(force: true);
  }
}

void main() {
  late Directory root;
  late LocalStore store;
  late SettingsService settings;
  late UnitService units;
  late MemorySecretStore secrets;
  late FakeIssuer issuer;
  late ReferenceServer reference;
  late OidcCodeServer server;
  late String dataFile;
  final closers = <Future<void> Function()>[];

  Future<ReferenceServer> serveData() async {
    final started = await ReferenceServer.start(
      policy: SyncPolicy.merge,
      dataFile: dataFile,
    );
    closers.add(started.close);
    return started;
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('alkion-oidc-code-');
    final profile = await AlkionProfile.open(
      supportRoot: Directory('${root.path}/dev.animusstudio.alkion.dev'),
    );
    store = await LocalStore.open(
      profile: profile,
      expectedProfileId: profile.profileId,
    );
    settings = SettingsService.local(store);
    units = UnitService.local(store);
    await settings.load();
    await units.load();
    secrets = MemorySecretStore();
    dataFile = '${root.path}/reference.json';
    reference = await serveData();
    issuer = await FakeIssuer.start();
    server = await OidcCodeServer.start(issuer, sync: reference);
    closers.addAll([issuer.close, server.close]);
  });
  tearDown(() async {
    for (final close in closers.reversed) {
      await close();
    }
    closers.clear();
    settings.dispose();
    units.dispose();
    await store.close();
    await root.delete(recursive: true);
  });

  Future<void> until(bool Function() done, {String? reason}) async {
    for (var i = 0; i < 500 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(done(), isTrue, reason: reason);
  }

  SyncConnectionController controller([SyncOidcPort? oidc]) {
    final c = SyncConnectionController(
      secrets: secrets,
      records: LocalSyncConnectionRecords(store),
      oidc:
          oidc ??
          OidcSyncSignIn(
            browserFor: (_) =>
                FakeBrowser((uri, _, _) async => issuer.authorize(uri)),
            redirectUri: () async =>
                Uri.parse('http://127.0.0.1:43219/callback'),
          ),
    );
    closers.add(c.close);
    return c;
  }

  Future<void> signIn(SyncConnectionController c, {String? address}) async {
    await c.connect(address ?? server.address);
    c.acceptHttpWarning();
    await c.chooseMethod(c.server!.methods.single);
    expect(c.phase, SyncConnectionPhase.connected, reason: '${c.error}');
  }

  /// Runs cycles only when a test asks for one, after the first.
  ProfileSyncHost host(SyncConnectionController c) {
    final h = ProfileSyncHost(
      controller: c,
      database: store,
      settings: settings,
      units: units,
      inUse: RecordsInUse(),
      formats: (_) => [
        TargetFormat(store, collection: SyncCollection.exercises),
        LogFormat(store),
      ],
      scheduler: (runner) =>
          SyncScheduler(runner: runner, editDelay: const Duration(minutes: 5)),
    )..attach();
    closers.add(h.close);
    return h;
  }

  /// The end of the cycle a sign-in or the start began.
  Future<SyncCycleResult?> settled(ProfileSyncHost h) async {
    await until(() {
      final scheduler = h.current.value?.scheduler;
      return scheduler != null &&
          !scheduler.running &&
          scheduler.state.last != null;
    }, reason: 'a cycle ended');
    return h.current.value!.scheduler.state.last!.result;
  }

  Future<SyncCycleOutcome> syncNow(ProfileSyncHost h) async =>
      (await h.current.value!.scheduler.syncNow()).last!.outcome;

  Future<String> target(String muscle, int sets) async {
    final id = newId();
    await localWrite(store, RecordKind.muscleTarget, id, {
      'muscle': muscle,
      'target_sets': sets,
      'user_id': null,
      'created_at': '2026-12-21T10:00:00Z',
    });
    return id;
  }

  Future<void> edit(String id, int sets) =>
      localWrite(store, RecordKind.muscleTarget, id, {'target_sets': sets});

  /// Muscle to sets, on the phone.
  Future<Map<String, int>> onPhone() async => {
    for (final row in await store.getAll(
      'SELECT muscle,target_sets FROM muscle_targets WHERE deleted=0',
    ))
      row['muscle'] as String: row['target_sets'] as int,
  };

  Map<String, Object?> data() =>
      jsonDecode(File(dataFile).readAsStringSync()) as Map<String, Object?>;

  /// Muscle to sets, on the server; every record is there once.
  Map<String, int> onServer() {
    final bodies = [
      for (final record in data()['records']! as List)
        (record as Map)['body'] as Map,
    ];
    final all = {
      for (final body in bodies)
        body['muscle'] as String: body['target_sets'] as int,
    };
    expect(all, hasLength(bodies.length));
    return all;
  }

  test('syncs both ways with the server\'s own token, across a '
      'renewal', () async {
    final other = await Phone.open(reference);
    closers.add(other.close);
    await target('chest', 10);
    final c = controller();
    final h = host(c);
    await signIn(c);
    await settled(h);
    expect(onServer(), {'chest': 10});

    server.expireAccess();
    await other.serverPut(ex, wire('back'), targetBody('back', 8));
    await target('legs', 6);
    expect(await syncNow(h), SyncCycleOutcome.completed);
    expect(await onPhone(), {'chest': 10, 'back': 8, 'legs': 6});
    expect(onServer(), {'chest': 10, 'back': 8, 'legs': 6});
    expect(server.tokenRequests, hasLength(2));
    expect(server.sessions, everyElement(startsWith('da-')));
    expect(issuer.received, hasLength(1), reason: 'the metadata, once');
  });

  test('the runnable stand-in: the in-app screens give way to the browser, '
      'the page\'s link signs in, and the reference server\'s data '
      'arrives', () async {
    final other = await Phone.open(reference);
    closers.add(other.close);
    await other.serverPut(ex, wire('back'), targetBody('back', 8));
    await reference.close();

    final log = <String>[];
    final standIn = await OidcCodeStandIn.start(
      dataFile: dataFile,
      log: log.add,
    );
    closers.add(standIn.close);
    final screens = _UnusedScreens();
    Uri? asked;
    final c = controller(
      OidcSyncSignIn(
        presenter: () => screens,
        redirectUri: () async => Uri.parse(standInRedirect),
        browserFor: (issuer) => CompositeAnimusBrowser(
          native: NativeAnimusSignIn(issuer: issuer, presenter: () => screens),
          // What the system's window and a tap do.
          browser: FakeBrowser((uri, _, _) async {
            asked = uri;
            final (status, page) = await _get(uri);
            expect(status, 200);
            return Uri.parse(
              RegExp(
                'href="([^"]*)"',
              ).allMatches(page).single[1]!.replaceAll('&amp;', '&'),
            );
          }),
        ),
      ),
    );
    final h = host(c);
    await signIn(c, address: standIn.address);
    expect((await settled(h))!.outcome, SyncCycleOutcome.completed);
    expect(screens.ends, [AnimusSignInEnd.unsupported]);
    expect(await onPhone(), {'back': 8});
    await target('legs', 6);
    expect(await syncNow(h), SyncCycleOutcome.completed);
    expect(onServer(), {'back': 8, 'legs': 6});

    // Another return address gets no link.
    final (status, page) = await _get(
      asked!.replace(
        queryParameters: {
          ...asked!.queryParameters,
          'redirect_uri': 'http://127.0.0.1:43219/callback',
        },
      ),
    );
    expect(status, 400);
    expect(page, isNot(contains('href')));
    expect(log.where((line) => line.startsWith('Sign-in page')), [
      'Sign-in page: shown, asked by Alkion',
      startsWith('Sign-in page: shown, asked by Dart'),
      startsWith('Sign-in page: refused, asked by Dart'),
    ]);
    expect(
      log,
      containsAllInOrder([
        'POST /sign-in/token: asked',
        'POST /sign-in/token: answered 200',
        'GET /alkion-sync/v1/session: answered 200',
      ]),
    );
  });

  test('a cycle during a Disconnect that fails does not pause sync', () async {
    final c = controller();
    final h = host(c);
    await signIn(c);
    await settled(h);
    await target('chest', 10);
    secrets
      ..gateDelete = Completer()
      ..failNextDelete = true;
    final disconnecting = c.disconnect();
    expect(await syncNow(h), SyncCycleOutcome.unreachable);
    expect(h.current.value!.scheduler.state.pause, isNull);
    secrets.gateDelete!.complete();
    await disconnecting;
    expect(c.error, SyncConnectionError.secureStorageUnavailable);
    expect(server.revocations, isEmpty);
    expect(await syncNow(h), SyncCycleOutcome.completed);
    expect(onServer(), {'chest': 10});
  });

  test('waiting changes keep their IDs across Sign in again', () async {
    final chest = await target('chest', 10);
    final c = controller();
    final h = host(c);
    await signIn(c);
    await settled(h);
    await edit(chest, 14);
    await target('legs', 6);

    // The phone is removed between the session and the push.
    server.onPush = (_, _) async {
      server.endAll();
      return true;
    };
    final sent = server.pushed.length;
    await h.current.value!.scheduler.syncNow();
    await until(() => c.phase == SyncConnectionPhase.signInAgain);
    final refused = server.pushed.sublist(sent).expand((ids) => ids).toSet();
    expect(refused, hasLength(2));
    expect(onServer(), {'chest': 10}, reason: 'nothing was stored');
    expect(await onPhone(), {'chest': 14, 'legs': 6});

    server.onPush = null;
    final again = server.pushed.length;
    await signIn(c);
    final result = await settled(h);
    expect(result!.firstConnection, isFalse);
    expect(server.pushed.sublist(again).expand((ids) => ids).toSet(), refused);
    expect(onServer(), {'chest': 14, 'legs': 6});
  });

  test('a push whose answer was lost, repeated after signing in again, is '
      'stored once', () async {
    final chest = await target('chest', 10);
    final c = controller();
    final h = host(c);
    await signIn(c);
    await settled(h);
    await edit(chest, 14);

    // Stored, but the phone never hears; then its sign-in ends.
    server.onPush = (request, body) async {
      final (status, _) = await server.forward(
        request,
        '/alkion-sync/v1/push',
        body,
      );
      expect(status, 200);
      server.endAll();
      await dropAnswer(request);
      return false;
    };
    expect(await syncNow(h), isNot(SyncCycleOutcome.completed));
    final lost = server.pushed.last;
    expect(onServer(), {'chest': 14});
    final counter = data()['counter'];

    server.onPush = null;
    await h.current.value!.scheduler.syncNow();
    await until(() => c.phase == SyncConnectionPhase.signInAgain);
    await signIn(c);
    await settled(h);
    expect(server.pushed.last, lost);
    expect(data()['counter'], counter, reason: 'the first answer came back');
    expect((data()['answers']! as Map).keys, containsAll(lost));
    expect(await onPhone(), {'chest': 14});
    expect(onServer(), {'chest': 14});
  });

  test('after a restore and a new sign-in the app compares everything '
      'under the new epoch, and both sides hold the same records', () async {
    final chest = await target('chest', 10);
    await target('back', 8);
    final c = controller();
    final h = host(c);
    await signIn(c);
    await settled(h);
    final older = File(dataFile).readAsStringSync();
    await edit(chest, 14);
    await target('legs', 6);
    expect(await syncNow(h), SyncCycleOutcome.completed);
    expect(onServer(), {'chest': 14, 'back': 8, 'legs': 6});

    // The older copy comes back, and every sign-in has ended.
    await reference.close();
    File(
      dataFile,
    ).writeAsStringSync(older.replaceFirst(reference.epoch, 'e-restored'));
    server
      ..sync = await serveData()
      ..endAll();
    expect(onServer(), {'chest': 10, 'back': 8});
    await target('arms', 4);
    await h.current.value!.scheduler.syncNow();
    await until(() => c.phase == SyncConnectionPhase.signInAgain);

    await signIn(c);
    expect((await settled(h))!.firstConnection, isTrue);
    expect(await syncNow(h), SyncCycleOutcome.completed);
    final all = {'chest': 14, 'back': 8, 'legs': 6, 'arms': 4};
    expect(await onPhone(), all);
    expect(onServer(), all);
  });

  group('a server that switches its method', () {
    /// What the published version (0b2b7dde) stored for an `oidc` server.
    Future<void> publishedConnection() async {
      server.methods = ['oidc'];
      issuer
        ..access.add('oidc-at-0')
        ..refresh.add('oidc-rt-0');
      final record = {
        'format': 'alkion-sync-connection/1',
        'address': server.address,
        'server_id': 'code-server',
        'server_name': 'Code server',
        'method': 'oidc',
        'account_id': 'default',
        'account_name': '',
        'http_warning_shown': true,
        'signed_in': true,
      };
      await store.writeTransaction(
        (tx) => tx.putLocalState(
          LocalStateKind.semanticSetting,
          'alkion.sync.connection/1',
          localBytes(record),
          expectedRevision: 0,
        ),
      );
      final key = SyncConnectionRecord.fromJson(record)!.secretKey.storageKey;
      secrets.values[key] =
          '{"format":"alkion-sync-tokens/1","method":"oidc",'
          '"access_token":"oidc-at-0","refresh_token":"oidc-rt-0",'
          '"expires_at":"2099-01-01T00:00:00.000Z",'
          '"token_endpoint":"${issuer.issuer}/token","client_id":"alkion"}';
    }

    test('a connection stored by the published version is read, renews at '
        'its login and goes on', () async {
      await publishedConnection();
      await target('chest', 10);
      final c = controller();
      await c.restore();
      expect(c.phase, SyncConnectionPhase.connected);
      expect(c.connection!.method, SyncSignInMethod.oidc);
      final h = host(c);
      expect((await settled(h))!.outcome, SyncCycleOutcome.completed);
      expect(server.sessions.toSet(), {'oidc-at-0'});
      issuer.access.clear();
      await target('legs', 6);
      expect(await syncNow(h), SyncCycleOutcome.completed);
      expect(onServer(), {'chest': 10, 'legs': 6});
      final renewal = issuer.received.single;
      expect(renewal.path, '/token');
      expect(renewal.form, {
        'grant_type': 'refresh_token',
        'refresh_token': 'oidc-rt-0',
        'client_id': 'alkion',
      });
      expect(server.requests, isEmpty);
    });

    test('a stored oidc sign-in whose login has its page elsewhere keeps '
        'syncing and renewing; only a new sign-in is refused', () async {
      issuer.metadataOverride = {
        'authorization_endpoint': 'https://login.example.org/authorize',
      };
      await publishedConnection();
      await target('chest', 10);
      final c = controller();
      await c.restore();
      final h = host(c);
      await settled(h);
      issuer.access.clear();
      await target('legs', 6);
      expect(await syncNow(h), SyncCycleOutcome.completed);
      expect(onServer(), {'chest': 10, 'legs': 6});
      expect(issuer.received.map((r) => r.path), ['/token']);

      await c.connect(server.address);
      c.acceptHttpWarning();
      await c.chooseMethod(SyncSignInMethod.oidc);
      expect(c.error, SyncConnectionError.invalidResponse);
      await c.cancel();
      expect(c.phase, SyncConnectionPhase.connected);
      expect(await syncNow(h), SyncCycleOutcome.completed);
    });

    test('on and back keeps every record; what was changed while signed out '
        'arrives once', () async {
      await publishedConnection();
      final chest = await target('chest', 10);
      final c = controller();
      await c.restore();
      final h = host(c);
      await settled(h);
      final identity = c.connection!.identity;

      Future<void> switchTo(String method, Future<void> Function() work) async {
        server.methods = [method];
        await work();
        await h.current.value!.scheduler.syncNow();
        await until(() => c.phase == SyncConnectionPhase.signInAgain);
        final before = await onPhone();
        await signIn(c);
        expect(c.connection!.method.name, method);
        expect(c.connection!.identity, identity);
        expect(secrets.values, hasLength(1));
        final result = await settled(h);
        expect(result!.outcome, SyncCycleOutcome.completed);
        expect(result.firstConnection, isFalse);
        expect(await onPhone(), before);
        expect(onServer(), before);
      }

      await switchTo('oidc_code', () async {
        await edit(chest, 14);
        await target('legs', 6);
      });
      expect(server.sessions.last, startsWith('da-'));
      await switchTo('oidc', () => target('arms', 4));
      expect(server.sessions.last, startsWith('oidc-at-'));
      final renewal = server.tokenRequests.last;
      expect(
        (renewal.form['grant_type'], renewal.status),
        ('refresh_token', 404),
        reason: 'the method is off',
      );
      expect(onServer(), {'chest': 14, 'legs': 6, 'arms': 4});
      final ids = server.pushed.expand((ids) => ids).toList();
      expect(ids.toSet(), hasLength(ids.length), reason: 'each sent once');
    });
  });
}
