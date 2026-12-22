import 'dart:convert';
import 'dart:io';

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/domain/local_action.dart' show RecordKind;
import 'package:alkion/main.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/sync/connection.dart';
import 'package:alkion/sync/connection_record.dart';
import 'package:alkion/sync/core/server_address.dart';
import 'package:alkion/sync/core/server_identity.dart';
import 'package:alkion/sync/core/tokens.dart';
import 'package:alkion/sync/engine/sync_engine.dart';
import 'package:alkion/sync/engine/sync_storage.dart';
import 'package:alkion/sync/profile_sync.dart';
import 'package:alkion/sync/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/sync_reference/reference_server.dart';
import '../catalog/catalog_fixture.dart';
import 'engine/engine_support.dart';
import 'sign_in_support.dart';

CatalogBundle _bundle() =>
    CatalogBundle.fromJsonString(jsonEncode(syntheticCatalog()));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temporary;
  AlkionRuntime? runtime;
  setUp(() async {
    runtime = null;
    temporary = await Directory.systemTemp.createTemp('alkion-sync-wiring-');
  });
  tearDown(() async {
    await runtime?.close();
    await temporary.delete(recursive: true);
  });

  Directory root() =>
      Directory('${temporary.path}/dev.animusstudio.alkion.dev');

  SyncConnectionRecord record() => SyncConnectionRecord(
    identity: ServerIdentity(
      ServerAddress.parse('http://127.0.0.1:9'),
      'server-1',
    ),
    serverName: 'Wiring server',
    method: SyncSignInMethod.none,
    accountId: 'default',
    accountName: '',
    httpWarningShown: true,
    signedIn: true,
  );

  test('C1: a new profile has a sync connection with no server, no engine '
      'and no request', () async {
    runtime = await AlkionRuntime.open(root(), catalogBundle: _bundle());
    final sync = runtime!.sync!;
    expect(sync.connection, isNull);
    expect(sync.phase, SyncConnectionPhase.disconnected);
    expect(runtime!.syncHost!.current.value, isNull);
  });

  test('D10: a profile started with a connection keeps it and reads it at '
      'open without the connection contacting the server', () async {
    final transports = <ServerAddress>[];
    runtime = await AlkionRuntime.open(
      root(),
      catalogBundle: _bundle(),
      syncRecord: record(),
      syncFactory: (store) => SyncConnectionController(
        secrets: MemorySecretStore(),
        records: LocalSyncConnectionRecords(store),
        transportFor: (origin) {
          transports.add(origin);
          throw StateError('no network at open');
        },
      ),
    );
    final sync = runtime!.sync!;
    for (
      var i = 0;
      i < 200 && sync.phase != SyncConnectionPhase.connected;
      i++
    ) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(sync.phase, SyncConnectionPhase.connected);
    expect(sync.connection!.serverName, 'Wiring server');
    expect(transports, isEmpty);
    expect(
      (await LocalSyncConnectionRecords(runtime!.store).load())!.signedIn,
      isTrue,
    );
    // The engine of a signed-in profile starts at open (plan E12): its own
    // cycle is covered by the next tests, against a reference server.
  });

  test('C3, E-A11: the workout in progress and the exercises it uses are '
      'in use for sync; nothing else is', () async {
    runtime = await AlkionRuntime.open(root(), catalogBundle: _bundle());
    final sessions = runtime!.sessions;
    final inUse = runtime!.recordsInUse;
    expect(inUse.inUse(RecordKind.workout, 'synthetic-workout'), isFalse);
    final exercise = Exercise(
      id: 'synthetic-row',
      name: 'Synthetic row',
      slug: 'synthetic-row',
      compound: true,
      isTemplate: false,
    );
    final controller = ActiveSessionController.fromDraft(
      SessionDraft(
        templateId: null,
        name: 'Synthetic workout',
        focus: '',
        startedAt: DateTime.now().subtract(const Duration(minutes: 5)),
        sessionId: 'synthetic-workout',
        blocks: [
          BlockState(
            exercise: exercise,
            resolved: ResolvedSlot(
              exercise: exercise,
              workSets: 1,
              warmupSets: 0,
              repLow: 5,
              repHigh: 8,
              rirLow: 1,
              rirHigh: 2,
            ),
            warmupSets: [],
            workingSets: [],
            expanded: true,
          ),
        ],
      ),
      draftStore: sessions.draftStore,
    );
    sessions.register(controller);
    expect(inUse.inUse(RecordKind.workout, 'synthetic-workout'), isTrue);
    expect(inUse.inUse(RecordKind.exercise, 'synthetic-row'), isTrue);
    expect(inUse.inUse(RecordKind.workout, 'another-workout'), isFalse);
    expect(inUse.inUse(RecordKind.exercise, 'another-exercise'), isFalse);
    expect(inUse.inUse(RecordKind.bodyweight, 'synthetic-workout'), isFalse);
    sessions.clear();
    controller.dispose();
    expect(inUse.inUse(RecordKind.workout, 'synthetic-workout'), isFalse);
  });

  test('C3, E12: a connected profile runs its engine from open; a finished '
      'workout runs a cycle; closing the profile ends it', () async {
    // The test binding answers every HttpClient with 400; this test talks
    // to the in-process reference server on loopback.
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = overrides);
    final server = await ReferenceServer.start();
    addTearDown(server.close);
    final connection = SyncConnectionRecord(
      identity: ServerIdentity(
        ServerAddress.parse(server.address),
        'alkion-sync-reference',
      ),
      serverName: 'Reference',
      method: SyncSignInMethod.none,
      accountId: 'default',
      accountName: '',
      httpWarningShown: true,
      signedIn: true,
    );
    runtime = await AlkionRuntime.open(
      root(),
      catalogBundle: _bundle(),
      syncRecord: connection,
      syncFactory: (store) => SyncConnectionController(
        secrets: MemorySecretStore(),
        records: LocalSyncConnectionRecords(store),
      ),
      syncHostFactory: (runtime, sync) => ProfileSyncHost(
        controller: sync,
        database: runtime.store,
        settings: runtime.settings,
        units: runtime.units,
        inUse: runtime.recordsInUse,
        formats: (_) => [
          TargetFormat(runtime.store, collection: SyncCollection.exercises),
        ],
      ),
    );
    final host = runtime!.syncHost!;
    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 500 && !done(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(done(), isTrue);
    }

    await until(
      () =>
          host.current.value?.scheduler.state.last?.outcome ==
          SyncCycleOutcome.completed,
    );
    final scheduler = host.current.value!.scheduler;
    expect(scheduler.started, [SyncTrigger.start]);
    runtime!.sessions.onWorkoutFinished!();
    await until(() => scheduler.started.length == 2 && !scheduler.running);
    expect(scheduler.started.last, SyncTrigger.finish);
    await runtime!.close();
    expect(host.current.value, isNull);
    expect(runtime!.sessions.onWorkoutFinished, isNull);
  });
}
