import 'dart:io';

import 'package:alkion/data/records_in_use.dart';
import 'package:alkion/domain/local_action.dart';
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/settings/settings_service.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/sync/adapters/http_sync_api.dart';
import 'package:alkion/sync/connection.dart';
import 'package:alkion/sync/connection_record.dart';
import 'package:alkion/sync/core/server_address.dart';
import 'package:alkion/sync/core/server_identity.dart';
import 'package:alkion/sync/core/sign_in_steps.dart';
import 'package:alkion/sync/core/tokens.dart';
import 'package:alkion/sync/core/transport.dart';
import 'package:alkion/sync/engine/sync_api.dart';
import 'package:alkion/sync/engine/sync_engine.dart';
import 'package:alkion/sync/engine/sync_storage.dart';
import 'package:alkion/sync/profile_sync.dart';
import 'package:alkion/sync/scheduler.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/sync_reference/reference_server.dart';
import 'engine/engine_support.dart';
import 'sign_in_support.dart';
import 'support.dart';

// Sync engine plan C3: the scheduler wired to a real engine over a real
// store, the connection controller and the in-process reference server.
// Body formats are the stand-ins of engine_support.dart (tasks C4, C5 write
// the real ones). Test names carry the plan's acceptance IDs.

void main() {
  late Directory root;
  late LocalStore store;
  late SettingsService settings;
  late UnitService units;
  late RecordsInUse inUse;
  late MemorySecretStore secrets;
  final closers = <Future<void> Function()>[];

  setUp(() async {
    root = await Directory.systemTemp.createTemp('alkion-profile-sync-');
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
    inUse = RecordsInUse();
    secrets = MemorySecretStore();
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

  Future<ReferenceServer> serve({
    int port = 0,
    bool credentials = false,
    String? dataFile,
  }) async {
    final server = await ReferenceServer.start(
      policy: SyncPolicy.merge,
      port: port,
      credentials: credentials,
      user: 'sam',
      password: 'synthetic',
      dataFile: dataFile,
    );
    closers.add(server.close);
    return server;
  }

  Future<Phone> otherPhone(ReferenceServer server) async {
    final phone = await Phone.open(
      server,
      formats: (s) => [...standInFormats(s), SettingFormat(s)],
    );
    closers.add(phone.close);
    return phone;
  }

  SyncConnectionController controller() {
    final c = SyncConnectionController(
      secrets: secrets,
      records: LocalSyncConnectionRecords(store),
    );
    closers.add(c.close);
    return c;
  }

  /// A `none` server's connection, saved as the first page saves it, and
  /// read back as the app does at open: no request.
  Future<SyncConnectionController> connectedTo(String address) async {
    await LocalSyncConnectionRecords(store).save(
      SyncConnectionRecord(
        identity: ServerIdentity(
          ServerAddress.parse(address),
          'alkion-sync-reference',
        ),
        serverName: 'Reference',
        method: SyncSignInMethod.none,
        accountId: 'default',
        accountName: '',
        httpWarningShown: true,
        signedIn: true,
      ),
    );
    final c = controller();
    await c.restore();
    expect(c.phase, SyncConnectionPhase.connected);
    return c;
  }

  Future<void> signInSteps(SyncConnectionController c, String address) async {
    await c.connect(address);
    c.acceptHttpWarning();
    final running = c.chooseMethod(SyncSignInMethod.steps);
    await until(() => c.step != null);
    c.answer(CredentialsAnswer(username: 'sam', password: 'synthetic'));
    await running;
    expect(c.phase, SyncConnectionPhase.connected, reason: '${c.error}');
  }

  ProfileSyncHost host(
    SyncConnectionController c, {
    bool enabled = true,
    SyncTransport Function(ServerAddress)? transportFor,
  }) {
    final h = ProfileSyncHost(
      controller: c,
      database: store,
      settings: settings,
      units: units,
      inUse: inUse,
      enabled: enabled,
      transportFor: transportFor,
      formats: (_) => [
        TargetFormat(store, collection: SyncCollection.exercises),
        LogFormat(store),
        SettingFormat(store),
      ],
      scheduler: (runner) => SyncScheduler(
        runner: runner,
        editDelay: const Duration(milliseconds: 100),
      ),
    );
    closers.add(h.close);
    return h;
  }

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

  Future<Map<String, dynamic>?> targetRow(String id) =>
      store.getOptional('SELECT * FROM muscle_targets WHERE id=?', [id]);

  Future<Map<String, SyncWireRecord>> onServer(Phone viewer) =>
      viewer.serverRecords();

  SyncScheduler schedulerOf(ProfileSyncHost h) => h.current.value!.scheduler;

  Future<void> idle(ProfileSyncHost h) => until(
    () =>
        h.current.value != null &&
        !schedulerOf(h).running &&
        schedulerOf(h).state.last != null,
    reason: 'a cycle ended',
  );

  group('E-A1 no server, no request', () {
    test('with the build flag off, or without a signed-in connection, no '
        'engine, no timer and no request', () async {
      final loopback = Loopback();
      closers.add(loopback.close);
      final stub = await loopback.serve(answer(500, const []));
      var transports = 0;
      SyncTransport counting(ServerAddress address) {
        transports++;
        return SyncTransport(address);
      }

      final none = controller();
      await none.restore();
      final unconnected = host(none, transportFor: counting)..attach();
      unconnected.workoutFinished();
      await target('legs', 6);
      expect(unconnected.current.value, isNull);

      final connected = await connectedTo(stub.address.toString());
      final off = host(connected, enabled: false, transportFor: counting)
        ..attach();
      off.lifecycle(foreground: false);
      off.lifecycle(foreground: true);
      off.workoutFinished();
      await target('chest', 10);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(off.current.value, isNull);

      await connected.disconnect();
      final disconnected = host(connected, transportFor: counting)..attach();
      expect(disconnected.current.value, isNull);
      await target('back', 8);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(transports, 0);
      expect(stub.requests, isEmpty);
    });
  });

  group('E-A4 triggers on a real engine', () {
    test('E12: a connected profile syncs at start; a local edit goes out a '
        'moment later; a finished workout and resume run a cycle; a '
        'download is not taken for an edit', () async {
      final server = await serve();
      final b = await otherPhone(server);
      final chest = await target('chest', 10);
      final h = host(await connectedTo(server.address))..attach();
      await idle(h);
      final scheduler = schedulerOf(h);
      expect(scheduler.started, [SyncTrigger.start]);
      expect(scheduler.state.last!.result!.firstConnection, isTrue);
      expect(await onServer(b), contains('exercises/${wire('chest')}'));

      await localWrite(store, RecordKind.muscleTarget, chest, {
        'target_sets': 12,
      });
      await until(() => scheduler.started.length == 2);
      expect(scheduler.started.last, SyncTrigger.edit);
      await idle(h);
      expect(
        (await onServer(b))['exercises/${wire('chest')}']!.body['target_sets'],
        12,
      );

      h.workoutFinished();
      await until(() => scheduler.started.length == 3);
      expect(scheduler.started.last, SyncTrigger.finish);
      await idle(h);

      h.lifecycle(foreground: false);
      h.lifecycle(foreground: true);
      await until(() => scheduler.started.length == 4);
      expect(scheduler.started.last, SyncTrigger.resume);
      await idle(h);

      // E-A9: a change made elsewhere shows after the next cycle, and the
      // records it wrote are announced; it is not a local edit.
      final applied = <SyncAppliedRecord>[];
      final listening = h.current.value!.applied.listen(applied.addAll);
      closers.add(listening.cancel);
      await b.synced();
      await b.target('back', 6);
      await b.synced();
      await scheduler.syncNow();
      expect(applied.map((r) => r.wireId), [wire('back')]);
      expect(
        await store.getOptional(
          "SELECT * FROM muscle_targets WHERE muscle='back'",
        ),
        isNotNull,
      );
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(scheduler.started.last, SyncTrigger.syncNow);
    });

    test('E-A26 Disconnect ends the engine and its timers; signing in again '
        'resumes without a first connection and sends what waited', () async {
      final server = await serve();
      final b = await otherPhone(server);
      await target('chest', 10);
      final c = await connectedTo(server.address);
      final h = host(c)..attach();
      await idle(h);
      final first = h.current.value!;
      await c.disconnect();
      expect(h.current.value, isNull);
      await until(() => first.scheduler.state.nextAt == null);
      await target('legs', 4);
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(first.scheduler.started, [SyncTrigger.start]);
      expect(await onServer(b), isNot(contains('exercises/${wire('legs')}')));

      await c.connect(server.address);
      c.acceptHttpWarning();
      await c.chooseMethod(SyncSignInMethod.none);
      expect(c.phase, SyncConnectionPhase.connected);
      await idle(h);
      final again = h.current.value!;
      expect(again, isNot(same(first)));
      expect(again.scheduler.state.last!.result!.firstConnection, isFalse);
      expect(await onServer(b), contains('exercises/${wire('legs')}'));
    });
  });

  test('E-A5 a revoked sign-in pauses with Sign in again and keeps every '
      'waiting change; signing in again sends them', () async {
    final dataFile = '${root.path}/reference.json';
    var server = await serve(credentials: true, dataFile: dataFile);
    final port = Uri.parse(server.address).port;
    final chest = await target('chest', 10);
    final c = controller();
    final h = host(c)..attach();
    await signInSteps(c, server.address);
    await idle(h);
    expect(schedulerOf(h).started, [SyncTrigger.start]);
    expect(schedulerOf(h).state.last!.outcome, SyncCycleOutcome.completed);

    // A restarted reference server has forgotten every token.
    await server.close();
    server = await serve(port: port, credentials: true, dataFile: dataFile);
    final scheduler = schedulerOf(h);
    await localWrite(store, RecordKind.muscleTarget, chest, {
      'target_sets': 14,
    });
    await until(
      () => scheduler.state.phase == SyncSchedulerPhase.paused,
      reason: 'paused',
    );
    expect(scheduler.state.pause, SyncPauseReason.signInAgain);
    // The connection shows it too: the Profile row and the scheduler agree.
    await until(() => c.phase == SyncConnectionPhase.signInAgain);
    expect(c.connection!.signedIn, isTrue);
    expect(h.current.value?.scheduler, same(scheduler));
    final engine = h.current.value!.engine;
    final waiting = await engine.status();
    expect(waiting.waiting + waiting.unread, greaterThan(0));
    await target('back', 8);
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(scheduler.started, [SyncTrigger.start, SyncTrigger.edit]);

    await signInSteps(c, server.address);
    await idle(h);
    final resumed = schedulerOf(h);
    expect(resumed.state.last!.outcome, SyncCycleOutcome.completed);
    // Read with the reference server's own API: sign-in is not its subject.
    final records = await _signedInRecords(server);
    expect(records['exercises/${wire('chest')}'], 14);
    expect(records, contains('exercises/${wire('back')}'));
  });

  test('E-A11, E-A12 a record in use is not replaced by a download; the '
      'server copy applies once it is free', () async {
    final server = await serve();
    final b = await otherPhone(server);
    final chest = await target('chest', 10);
    final h = host(await connectedTo(server.address))..attach();
    await idle(h);
    await b.synced();
    final hold = inUse.hold(RecordKind.muscleTarget, chest);
    await b.editTarget((await b.targetOf('chest'))!['id'] as String, {
      'target_sets': 20,
    });
    await b.synced();
    final scheduler = schedulerOf(h);
    final kept = await scheduler.syncNow();
    expect(kept.last!.result!.keptAside, 1);
    expect((await targetRow(chest))!['target_sets'], 10);
    hold.release();
    await scheduler.syncNow();
    expect((await targetRow(chest))!['target_sets'], 20);
  });

  test('an applied setting reloads the preferences, so the next save is '
      'built on it and goes out', () async {
    final server = await serve();
    final b = await otherPhone(server);
    await settings.setMode('dark');
    final h = host(await connectedTo(server.address))..attach();
    await idle(h);
    await b.synced();
    await b.setting('mode', 'light');
    await b.synced();
    await schedulerOf(h).syncNow();
    await until(() => settings.mode == 'light', reason: 'reloaded');
    await settings.setMode('dark');
    await settings.flushPersistence();
    await until(() => schedulerOf(h).started.last == SyncTrigger.edit);
    await idle(h);
    await b.synced();
    expect(await b.settingValue('mode'), 'dark');
  });
}

/// Every record on a server that wants a sign-in, read with a token of
/// its own sign-in steps: `collection/id` to the target count.
Future<Map<String, Object?>> _signedInRecords(ReferenceServer server) async {
  final secrets = MemorySecretStore();
  final root = await Directory.systemTemp.createTemp('alkion-viewer-');
  try {
    final profile = await AlkionProfile.open(
      supportRoot: Directory('${root.path}/dev.animusstudio.alkion.dev'),
    );
    final store = await LocalStore.open(
      profile: profile,
      expectedProfileId: profile.profileId,
    );
    final c = SyncConnectionController(
      secrets: secrets,
      records: LocalSyncConnectionRecords(store),
    );
    await c.connect(server.address);
    c.acceptHttpWarning();
    final running = c.chooseMethod(SyncSignInMethod.steps);
    for (var i = 0; i < 500 && c.step == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    c.answer(CredentialsAnswer(username: 'sam', password: 'synthetic'));
    await running;
    final address = ServerAddress.parse(server.address);
    final transport = SyncTransport(address);
    final api = HttpSyncApi(
      transport: transport,
      identity: c.connection!.identity,
      authorization: c.syncAuthorization(c.connection!),
    );
    final all = <String, Object?>{};
    for (final collection in SyncCollection.values) {
      final listing = await api.listing(server.epoch, collection, limit: 500);
      final refs = [
        for (final entry in listing.entries)
          SyncRecordRef(collection, entry.id),
      ];
      if (refs.isEmpty) continue;
      for (final record in await api.fetch(server.epoch, refs)) {
        all['${record.collection}/${record.id}'] = record.body['target_sets'];
      }
    }
    await transport.close();
    await c.close();
    await store.close();
    return all;
  } finally {
    await root.delete(recursive: true);
  }
}
