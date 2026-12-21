import 'dart:async';
import 'dart:convert';

import 'package:alkion/data/day_template_repository.dart';
import 'package:alkion/data/records_in_use.dart';
import 'package:alkion/domain/local_action.dart';
import 'package:alkion/settings/settings_service.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/sync/bodies/all_formats.dart';
import 'package:alkion/sync/bodies/setting_format.dart';
import 'package:alkion/sync/connection.dart';
import 'package:alkion/sync/connection_record.dart';
import 'package:alkion/sync/core/server_address.dart';
import 'package:alkion/sync/core/server_identity.dart';
import 'package:alkion/sync/core/tokens.dart';
import 'package:alkion/sync/engine/body_format.dart';
import 'package:alkion/sync/engine/sync_api.dart';
import 'package:alkion/sync/engine/sync_storage.dart';
import 'package:alkion/sync/profile_sync.dart';
import 'package:alkion/sync/scheduler.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/sync_reference/reference_server.dart';
import '../support/sync_engine_fixtures.dart';
import '../support/synthetic_catalog.dart';
import 'bodies/measure_support.dart'
    show editGoal, goal, goalRows, localBodies, reweigh, save, stored, weigh;
import 'bodies/record_support.dart' show catalogDay, rawEdit, recordBodies;
import 'engine/engine_support.dart' hide SettingFormat;
import 'sign_in_support.dart';

// Sync engine plan C4, C5: the app's composition. `ProfileSyncHost` with
// its default formats (`syncBodyFormats`) syncs every collection with the
// in-process reference server, over real stores in temporary directories.
// Synthetic data only.

void main() {
  final closers = <Future<void> Function()>[];
  final bundle = syntheticCatalogBundle();

  tearDown(() async {
    for (final close in closers.reversed) {
      await close();
    }
    closers.clear();
  });

  Future<ReferenceServer> serve() async {
    final server = await ReferenceServer.start(policy: SyncPolicy.merge);
    closers.add(server.close);
    return server;
  }

  Future<Phone> phone(
    ReferenceServer server, {
    List<SyncBodyFormat<LocalTransaction>> Function(LocalStore)? formats,
  }) async {
    final phone = await Phone.open(server, formats: formats ?? syncBodyFormats);
    closers.add(phone.close);
    return phone;
  }

  Future<void> until(bool Function() done, {String? reason}) async {
    for (var i = 0; i < 500 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(done(), isTrue, reason: reason);
  }

  /// The app's host over [store], connected to [server] as the first page
  /// saves a `none` server, with the default formats.
  Future<ProfileSyncHost> host(
    LocalStore store,
    ReferenceServer server,
    SettingsService settings,
  ) async {
    await LocalSyncConnectionRecords(store).save(
      SyncConnectionRecord(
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
      ),
    );
    final controller = SyncConnectionController(
      secrets: MemorySecretStore(),
      records: LocalSyncConnectionRecords(store),
    );
    closers.add(controller.close);
    await controller.restore();
    expect(controller.phase, SyncConnectionPhase.connected);
    final units = UnitService.local(store);
    await units.load();
    closers.add(() async => units.dispose());
    final h = ProfileSyncHost(
      controller: controller,
      database: store,
      settings: settings,
      units: units,
      inUse: RecordsInUse(),
      enabled: true,
      scheduler: (runner) => SyncScheduler(
        runner: runner,
        editDelay: const Duration(milliseconds: 100),
      ),
    );
    closers.add(h.close);
    return h;
  }

  SyncScheduler schedulerOf(ProfileSyncHost h) => h.current.value!.scheduler;

  Future<void> idle(ProfileSyncHost h) => until(
    () =>
        h.current.value != null &&
        !schedulerOf(h).running &&
        schedulerOf(h).state.last != null,
    reason: 'a cycle ended',
  );

  Future<Map<String, String>> everything(Phone p) async => {
    ...await recordBodies(p),
    ...await localBodies(p),
  };

  test('the host syncs every collection with the real formats: two profiles, '
      'a full round trip and an edit back, with no drift', () async {
    final server = await serve();
    final a = await phone(server);
    final curl = await seedCatalogExercise(
      a.store,
      bundle,
      SyntheticVariant.curl,
    );
    final custom = await seedCustomExercise(a.store, bundle, 'Synthetic row');
    final day = await catalogDay(a.store, 'Synthetic pull day', curl);
    final workout = newId();
    await finishWorkout(a.store, workout, '2026-06-01', custom.selection);
    await weigh(a.store, '2026-06-01', '72.4');
    await goal(a.store, 'chest', 10);
    final settings = SettingsService.local(a.store);
    closers.add(() async => settings.dispose());
    await settings.load();
    await settings.setMode('light');
    await settings.setProfileName('Synthetic Name');

    final h = await host(a.store, server, settings)
      ..attach();
    await idle(h);
    final first = schedulerOf(h).state.last!.result!;
    expect(first.ok, isTrue, reason: '${first.failure} ${first.error}');
    final held = await a.serverRecords();
    for (final collection in SyncCollection.values) {
      expect(
        held.keys.where((k) => k.startsWith('${collection.name}/')),
        isNotEmpty,
        reason: collection.name,
      );
    }
    expect(await a.drift(), isEmpty);

    final b = await phone(server);
    final got = await b.synced();
    expect([got.keptAside, got.sent], [0, 0]);
    expect(got.downloaded, held.length);
    expect(await everything(b), await everything(a));
    expect(await b.drift(), isEmpty);

    // An edit of each collection on B reaches A through the host.
    await later();
    final days = DayTemplateRepository.local(b.store);
    await days.commitPrepared(
      days.prepareSetActive(
        day,
        (await b.row('day_templates', day))!['revision'] as int,
        false,
      ),
    );
    await rawEditNotes(b.store, workout, 'Synthetic note');
    await rawEditName(b.store, custom.exercise.id, 'Synthetic row renamed');
    await reweigh(
      b.store,
      (await b.store.getAll(
            "SELECT id FROM bodyweight_logs WHERE date='2026-06-01'",
          )).single['id']
          as String,
      '71.9',
    );
    await editGoal(
      b.store,
      (await goalRows(b.store, 'chest')).first['id'] as String,
      12,
    );
    await save(b.store, 'mode', 'dark');
    expect((await b.synced()).sent, 6);

    await schedulerOf(h).syncNow();
    await idle(h);
    expect((await a.row('day_templates', day))!['is_active'], 0);
    expect((await a.row('sessions', workout))!['notes'], 'Synthetic note');
    expect(await stored(a.store, 'mode'), 'dark');
    await until(() => settings.mode == 'dark', reason: 'the service reloads');
    expect(await everything(a), await everything(b));
    expect(await a.drift(), isEmpty);
    expect(await b.drift(), isEmpty);
  });

  test('a setting the real setting format writes while a preference save is '
      'built on the old row lets that save rebuild itself; both values stay '
      'and travel', () async {
    final server = await serve();
    final held = _HeldSettings();
    final a = await phone(
      server,
      formats: (s) => [held.wrap(SettingFormat(s))],
    );
    final b = await phone(server);
    final settings = SettingsService.local(a.store);
    closers.add(() async => settings.dispose());
    await settings.load();
    await settings.setMode('dark');
    await a.synced();
    await b.synced();
    await later();
    await save(b.store, 'mode', 'light');
    await b.synced();

    Future<List<(String, String, String)>> history() async => [
      for (final r in await a.store.getAll(
        'SELECT setting_key,value_json,origin FROM sync_setting_revisions '
        'ORDER BY position',
      ))
        (
          r['setting_key'] as String,
          r['value_json'] as String,
          r['origin'] as String,
        ),
    ];
    final before = await history();
    final inside = Completer<void>(), release = Completer<void>();
    held
      ..inside = inside
      ..release = release.future;
    final cycle = a.synced();
    await inside.future;
    // Built on the row the format is replacing: its base is now stale.
    final saving = settings.setProfileName('Synthetic Name');
    release.complete();
    final result = await cycle;
    await saving;
    await settings.flushPersistence();
    expect(result.downloaded, 1);

    final row = await a.store.getOptional(
      "SELECT payload_bytes FROM local_state WHERE state_key='settings'",
    );
    final value =
        jsonDecode(utf8.decode((row!['payload_bytes'] as List).cast<int>()))
            as Map<String, Object?>;
    expect(value, containsPair('mode', 'light'));
    expect(value, containsPair('profile_name', 'Synthetic Name'));
    expect([settings.mode, settings.profileName], ['light', 'Synthetic Name']);
    expect(settings.saveOwed, isFalse);
    expect((await history()).skip(before.length), [
      ('mode', '"light"', 'server'),
      ('profile_name', '"Synthetic Name"', 'local'),
    ]);

    expect((await a.synced()).sent, 1);
    await b.synced();
    expect(await stored(b.store, 'profile_name'), 'Synthetic Name');
    expect(await stored(b.store, 'mode'), 'light');
    expect(await a.drift(), isEmpty);
    expect(await b.drift(), isEmpty);
  });
}

/// A workout's notes edited on [store] as a History edit writes them.
Future<void> rawEditNotes(LocalStore store, String id, String notes) {
  final ref = LocalRef(store.profileId, RecordKind.workout, id);
  return rawEdit(store, ref, LocalActionKind.workoutEdit, [
    (ref, {'notes': notes}, false),
  ]);
}

/// An exercise renamed on [store].
Future<void> rawEditName(LocalStore store, String id, String name) {
  final ref = LocalRef(store.profileId, RecordKind.exercise, id);
  return rawEdit(store, ref, LocalActionKind.definitionEdit, [
    (ref, {'name': name}, false),
  ]);
}

/// Holds the write transaction of the next setting it applies, after the
/// real format wrote it, until [release] completes.
final class _HeldSettings {
  Completer<void>? inside;
  Future<void>? release;

  SyncBodyFormat<LocalTransaction> wrap(
    SyncBodyFormat<LocalTransaction> inner,
  ) => _Held(this, inner);
}

final class _Held implements SyncBodyFormat<LocalTransaction> {
  _Held(this.gate, this.inner);
  final _HeldSettings gate;
  final SyncBodyFormat<LocalTransaction> inner;

  @override
  SyncCollection get collection => inner.collection;
  @override
  SyncLocalKind get localKind => inner.localKind;
  @override
  Future<SyncLocalBody?> read(
    LocalTransaction records,
    SyncStorageReader sync,
    SyncIds<LocalTransaction> ids,
    String localId,
  ) => inner.read(records, sync, ids, localId);
  @override
  Future<String?> wireIdOf(LocalTransaction records, String localId) =>
      inner.wireIdOf(records, localId);
  @override
  Future<String?> localIdFor(LocalTransaction records, String wireId) =>
      inner.localIdFor(records, wireId);
  @override
  List<SyncRecordRef> referencesOf(Map<String, Object?> body) =>
      inner.referencesOf(body);
  @override
  SyncApplyRefused? check(Map<String, Object?> body) => inner.check(body);
  @override
  Future<SyncApplyResult> apply(
    LocalTransaction records,
    SyncStorageWriter sync,
    SyncIds<LocalTransaction> ids,
    SyncIncomingRecord record, {
    String? localId,
  }) async {
    final result = await inner.apply(
      records,
      sync,
      ids,
      record,
      localId: localId,
    );
    final inside = gate.inside;
    if (inside != null && !inside.isCompleted) {
      inside.complete();
      await gate.release;
    }
    return result;
  }

  @override
  Future<void> hide(LocalTransaction records, String localId) =>
      inner.hide(records, localId);
  @override
  Future<bool> restoreOwn(String localId, List<SyncOwnRevision> rows) =>
      inner.restoreOwn(localId, rows);
}
