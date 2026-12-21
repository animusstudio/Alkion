import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:alkion/data/bodyweight_repository.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/domain/evidence.dart';
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/settings/bodyweight_goal.dart';
import 'package:alkion/settings/settings_service.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/store/sync_tables.dart';
import 'package:alkion/sync/adapters/store_sync_storage.dart';
import 'package:alkion/sync/connection_record.dart';
import 'package:alkion/sync/engine/sync_storage.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/sync_engine_fixtures.dart';

// Sync engine plan C1 (E1, E2, E4, E7): the engine's storage over the
// migration-10 tables, on a real store in a temporary directory.

const _account = SyncAccountKey(
  serverAddress: 'https://sync.example.test',
  serverId: 'server-1',
  accountId: 'account-1',
);

Uint8List _bytes(Object value) => Uint8List.fromList(utf8.encode('$value'));

FrozenChange _change(String id, {String wireId = 'w-1'}) => FrozenChange(
  changeId: id,
  collection: SyncCollection.workouts,
  wireId: wireId,
  baseVersion: null,
  bytes: _bytes('{"change_id":"$id"}'),
  localRevisions: const [LocalRevision('workout', 'w-1', 1)],
  frozenAt: DateTime.utc(2026, 12, 21, 10),
);

Matcher _sqlFailure(String message) =>
    throwsA(predicate((Object e) => e.toString().contains(message), message));

void main() {
  late Directory root;
  late LocalStore store;
  late StoreSyncStorage storage;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('alkion-sync-storage-');
    final profile = await AlkionProfile.open(
      supportRoot: Directory('${root.path}/dev.animusstudio.alkion.dev'),
    );
    store = await LocalStore.open(
      profile: profile,
      expectedProfileId: profile.profileId,
    );
    storage = StoreSyncStorage(store);
  });
  tearDown(() async {
    await store.close();
    await root.delete(recursive: true);
  });

  Future<int> count(String table) async =>
      (await store.get('SELECT COUNT(*) AS n FROM $table'))['n'] as int;

  test('the connection key is the one the connection record uses', () {
    expect(syncConnectionStateKey, LocalSyncConnectionRecords.key);
  });

  test('account, record, change and kept-aside state read back as written; '
      'a newer kept-aside copy replaces the older', () async {
    await storage.transaction((sync, _) async {
      await sync.putAccount(
        SyncAccountState(
          key: _account,
          epoch: 'e-1',
          feedCursor: 'c-1',
          lastSuccessAt: DateTime.utc(2026, 12, 21, 9, 0, 0, 123),
          firstConnectionDone: true,
          position: const RevisionPosition(7, 3),
          mergeAnswer: SyncMergeAnswer.merge,
          mergeAnsweredAt: DateTime.utc(2026, 12, 21, 8),
        ),
      );
      await sync.putRecord(
        _account,
        SyncRecordState(
          collection: SyncCollection.workouts,
          wireId: 'w-1',
          local: const SyncLocalRecord(SyncLocalKind.workout, 'w-1'),
          serverVersion: 'v3',
          serverDeleted: false,
          settled: const [
            LocalRevision('workout', 'w-1', 2),
            LocalRevision('workoutSet', 's-1', 1),
          ],
          settledAt: DateTime.utc(2026, 12, 21, 9),
          rejection: SyncRejection(
            changeId: 'c-0',
            reason: 'duplicate',
            detail: _bytes('{"duplicate_of":"w-0"}'),
            at: DateTime.utc(2026, 12, 21, 9, 30),
          ),
        ),
      );
      await sync.freeze(_account, _change('change-1'));
      for (final version in ['v1', 'v2']) {
        await sync.keepAside(
          _account,
          KeptAsideCopy(
            collection: SyncCollection.goals,
            wireId: 'g-1',
            serverVersion: version,
            bytes: _bytes(version),
            reason: KeptAsideReason.localWork,
            keptAt: DateTime.utc(2026, 12, 21, 9),
          ),
        );
      }
    });
    await storage.read((sync) async {
      final account = (await sync.account(_account))!;
      expect(account.epoch, 'e-1');
      expect(account.feedCursor, 'c-1');
      expect(account.lastSuccessAt, DateTime.utc(2026, 12, 21, 9, 0, 0, 123));
      expect(account.lastFullCheckAt, isNull);
      expect(account.firstConnectionDone, isTrue);
      expect(account.position, const RevisionPosition(7, 3));
      expect(account.mergeAnswer, SyncMergeAnswer.merge);
      final other = SyncAccountKey(
        serverAddress: _account.serverAddress,
        serverId: _account.serverId,
        accountId: 'account-2',
      );
      expect(await sync.account(other), isNull);
      final record = (await sync.recordFor(
        _account,
        const SyncLocalRecord(SyncLocalKind.workout, 'w-1'),
      ))!;
      expect(record.wireId, 'w-1');
      expect(record.serverVersion, 'v3');
      expect(record.serverDeleted, isFalse);
      expect(record.settled, const [
        LocalRevision('workout', 'w-1', 2),
        LocalRevision('workoutSet', 's-1', 1),
      ]);
      expect(record.rejection!.reason, 'duplicate');
      expect(utf8.decode(record.rejection!.detail!), '{"duplicate_of":"w-0"}');
      final change = (await sync.change('change-1'))!;
      expect(change.state, SyncChangeState.waiting);
      expect(change.bytes, _bytes('{"change_id":"change-1"}'));
      expect(change.localRevisions, const [LocalRevision('workout', 'w-1', 1)]);
      final kept = await sync.keptAside(_account);
      expect(kept, hasLength(1));
      expect(kept.single.serverVersion, 'v2');
      expect(kept.single.bytes, _bytes('v2'));
    });
  });

  test('a frozen change\'s bytes and its answer never change; its state '
      'only moves forward; it leaves only with its whole account', () async {
    await storage.transaction((sync, _) async {
      await sync.putAccount(const SyncAccountState(key: _account));
      await sync.freeze(_account, _change('change-1'));
      await sync.freeze(_account, _change('change-2', wireId: 'w-2'));
      await sync.markSent('change-1', DateTime.utc(2026, 12, 21, 11));
      await sync.answer(
        'change-1',
        _bytes('{"result":"applied"}'),
        DateTime.utc(2026, 12, 21, 11, 1),
      );
    });
    for (final sql in [
      "UPDATE sync_changes SET change_bytes=x'00' WHERE change_id='change-1'",
      "UPDATE sync_changes SET base_version='v9' WHERE change_id='change-2'",
      "UPDATE sync_change_answers SET answer_bytes=x'00'",
      "DELETE FROM sync_changes WHERE change_id='change-2'",
      "DELETE FROM sync_change_answers",
      "DELETE FROM sync_change_states WHERE change_id='change-2'",
    ]) {
      await expectLater(
        store.writeTransaction((tx) => tx.execute(sql)),
        _sqlFailure('immutable_sync_change'),
        reason: sql,
      );
    }
    for (final sql in [
      "UPDATE sync_change_states SET state='sent' WHERE change_id='change-1'",
      "UPDATE sync_change_states SET state='waiting' WHERE change_id='change-2'",
      "UPDATE sync_change_states SET state='answered' WHERE change_id='change-2'",
      "INSERT INTO sync_change_states VALUES((SELECT profile_id FROM profile_state),'change-3','sent',NULL,'x')",
    ]) {
      await expectLater(
        store.writeTransaction((tx) => tx.execute(sql)),
        _sqlFailure('sync_change_state'),
        reason: sql,
      );
    }
    await expectLater(
      storage.transaction(
        (sync, _) => sync.answer(
          'change-1',
          _bytes('{"result":"merged"}'),
          DateTime.utc(2026, 12, 21, 12),
        ),
      ),
      throwsA(isA<Exception>()),
    );
    await storage.transaction(
      (sync, _) => sync.retire('change-2', DateTime.utc(2026, 12, 21, 12)),
    );
    await storage.read((sync) async {
      final changes = await sync.changes(_account);
      expect(changes.map((c) => c.changeId), ['change-1', 'change-2']);
      expect(changes.first.state, SyncChangeState.answered);
      expect(changes.first.answer, _bytes('{"result":"applied"}'));
      expect(changes.first.sentAt, DateTime.utc(2026, 12, 21, 11));
      expect(changes.first.bytes, _bytes('{"change_id":"change-1"}'));
      expect(changes.last.state, SyncChangeState.retired);
      expect(
        (await sync.changes(
          _account,
          states: {SyncChangeState.retired},
        )).map((c) => c.changeId),
        ['change-2'],
      );
    });
    // Removing the account first lets its whole sync state go, once.
    await store.writeTransaction((tx) async {
      for (final table in const [
        'sync_accounts',
        'sync_change_states',
        'sync_change_answers',
        'sync_changes',
      ]) {
        await tx.execute('DELETE FROM $table');
      }
    });
    expect(await count('sync_changes'), 0);
  });

  test('the transaction helper commits the sync writes and the caller\'s '
      'profile write together, or neither', () async {
    Future<void> body(SyncStorageWriter sync, LocalTransaction records) async {
      await sync.putAccount(const SyncAccountState(key: _account));
      await sync.freeze(_account, _change('change-1'));
      await sync.keepAside(
        _account,
        KeptAsideCopy(
          collection: SyncCollection.goals,
          wireId: 'g-1',
          serverVersion: 'v1',
          bytes: _bytes('{}'),
          reason: KeptAsideReason.missingDependency,
          keptAt: DateTime.utc(2026, 12, 21),
        ),
      );
      await records.putLocalState(
        LocalStateKind.semanticSetting,
        'synthetic-applied',
        localBytes({'applied': true}),
        expectedRevision: 0,
      );
    }

    await expectLater(
      storage.transaction((sync, records) async {
        await body(sync, records);
        throw StateError('crash before commit');
      }),
      throwsA(isA<StateError>()),
    );
    for (final table in [
      'sync_accounts',
      'sync_changes',
      'sync_change_states',
      'sync_kept_aside',
    ]) {
      expect(await count(table), 0, reason: table);
    }
    expect(
      await store.getOptional(
        "SELECT 1 FROM local_state WHERE state_key='synthetic-applied'",
      ),
      isNull,
    );
    await storage.transaction(body);
    expect(await count('sync_changes'), 1);
    expect(
      await store.getOptional(
        "SELECT 1 FROM local_state WHERE state_key='synthetic-applied'",
      ),
      isNotNull,
    );
  });

  test('settings history: each synced key gets a revision when its value is '
      'saved, a device-only key and an unchanged value get none', () async {
    final settings = SettingsService.local(store);
    final units = UnitService.local(store);
    await settings.load();
    await units.load();
    final saves = <String, Future<void> Function()>{
      'profile_name': () => settings.setProfileName('Synthetic'),
      'unit': () => units.setUnit(Unit.lb),
      'mode': () => settings.setMode('light'),
      'accent': () => settings.setAccent(accents[2]),
      'locale': () => settings.setLocaleOverride('de'),
      'body_style': () => settings.setBodyStyle('female'),
      'rest_compound_seconds': () => settings.setRestCompoundSeconds(200),
      'rest_isolation_seconds': () => settings.setRestIsolationSeconds(75),
      'training_rep_entry': () => settings.setRepEntry(RepEntry.range),
      'training_rir_controls': () => settings.setRirControls(RirControls.show),
      'training_muscle_targets': () => settings.setMuscleTargetsEnabled(true),
      'bodyweight_goal': () => settings.setBodyweightGoal(BodyweightGoal.bulk),
    };
    expect(saves.keys.toSet(), syncedSettingKeys.keys.toSet());
    // The first save writes every synced key the snapshot holds.
    await settings.setNotificationsExplained();
    await settings.flushPersistence();
    final firstSave = await storage.read((sync) => sync.latestPosition());
    expect(firstSave.settings, syncedSettingKeys.length - 1);
    for (final MapEntry(key: key, value: save) in saves.entries) {
      final before = await storage.read((sync) => sync.settingHistory(key));
      final started = DateTime.now().toUtc();
      await save();
      await settings.flushPersistence();
      await units.flushPersistence();
      final after = await storage.read((sync) => sync.settingHistory(key));
      expect(after, hasLength(before.length + 1), reason: key);
      final latest = after.last;
      expect(latest.origin, 'local');
      expect(
        latest.editedAt.isBefore(
          started.subtract(const Duration(milliseconds: 1)),
        ),
        isFalse,
      );
      final stored = await store.get(
        "SELECT payload_bytes FROM local_state WHERE state_key=?",
        [syncedSettingKeys[key]],
      );
      final payload =
          jsonDecode(utf8.decode((stored['payload_bytes'] as List).cast()))
              as Map;
      expect(latest.valueJson, jsonEncode(payload[key]), reason: key);
      // Saved again unchanged: no new revision.
      await save();
      await settings.flushPersistence();
      await units.flushPersistence();
      expect(
        await storage.read((sync) => sync.settingHistory(key)),
        hasLength(after.length),
        reason: key,
      );
    }
    expect(
      await storage.read(
        (sync) => sync.settingHistory('notifications_explained'),
      ),
      isEmpty,
    );
  });

  test('change detection from a position returns exactly the records with '
      'new revisions, a workout for its set, a settings key, and nothing the '
      'engine applied', () async {
    final seeded = await seedSyncProfile(store);
    final start = await storage.read((sync) => sync.latestPosition());
    expect(
      (await storage.read((sync) => sync.changedSince(start))).records,
      isEmpty,
    );
    // Everything since the beginning: the seeded records and settings.
    final all = await storage.read(
      (sync) => sync.changedSince(RevisionPosition.start),
    );
    expect(all.position, start);
    expect(
      all.records,
      containsAll([
        SyncLocalRecord(SyncLocalKind.workout, seeded.timed.first),
        SyncLocalRecord(
          SyncLocalKind.exercise,
          seeded.clean.catalog.exercise.id,
        ),
        const SyncLocalRecord(SyncLocalKind.setting, 'unit'),
      ]),
    );

    // A set of a finished workout changes.
    final sessions = SessionRepository.local(store);
    final workout = await store.get(
      "SELECT revision FROM sessions WHERE id='catalog-w2'",
    );
    final set = await store.get(
      "SELECT id,revision FROM sets WHERE session_id='catalog-w2' ORDER BY set_number LIMIT 1",
    );
    await sessions.commitPrepared(
      sessions.prepareCatalogSetEdit(
        sessionId: 'catalog-w2',
        workoutRevision: workout['revision'] as int,
        setId: set['id'] as String,
        setRevision: set['revision'] as int,
        evidence: CatalogSetEvidence(
          selection: seeded.clean.catalog.selection,
          metrics: {
            'reported_load': CatalogMetricEvidence.fromInput(
              '67.5',
              metric: 'reported_load',
              unit: 'kg',
            ),
            'repetitions': CatalogMetricEvidence.fromInput(
              '5',
              metric: 'repetitions',
              unit: 'count',
            ),
          },
        ),
      ),
    );
    // A setting changes.
    final settings = SettingsService.local(store);
    await settings.load();
    await settings.setMode('light');
    await settings.flushPersistence();
    // A weigh-in the engine applied from the server, marked as such.
    await BodyweightRepository.local(
      store,
    ).logBodyweight(dateIso: '2026-12-03', kg: 80.5);
    final applied = await store.get(
      "SELECT id,revision FROM bodyweight_logs WHERE date='2026-12-03'",
    );
    final appliedRevision = LocalRevision(
      'bodyweight',
      applied['id'] as String,
      applied['revision'] as int,
    );
    await storage.transaction(
      (sync, _) => sync.recordOrigin(
        RevisionOrigin(
          revision: appliedRevision,
          account: _account,
          collection: SyncCollection.bodyweight,
          wireId: '2026-12-03',
          serverVersion: 'v5',
          appliedAt: DateTime.utc(2026, 12, 21, 13),
        ),
      ),
    );

    final changed = await storage.read((sync) => sync.changedSince(start));
    expect(changed.records, const [
      SyncLocalRecord(SyncLocalKind.workout, 'catalog-w2'),
      SyncLocalRecord(SyncLocalKind.setting, 'mode'),
    ]);
    expect(changed.position.records, greaterThan(start.records));
    expect(changed.position.settings, start.settings + 1);
    expect(
      (await storage.read(
        (sync) => sync.changedSince(changed.position),
      )).records,
      isEmpty,
    );
    // Store reads go first: the store serializes every transaction, so one
    // inside the storage's read would wait for it forever.
    final workoutRevision = (await store.get(
      "SELECT revision FROM sessions WHERE id='catalog-w2'",
    ))['revision'];
    final setCount = (await store.getAll(
      "SELECT 1 FROM sets WHERE session_id='catalog-w2'",
    )).length;
    await storage.read((sync) async {
      expect(await sync.originOf(appliedRevision), isNotNull);
      expect(
        await sync.latestOwnRevision('bodyweight', appliedRevision.id),
        isNull,
      );
      expect(
        await sync.latestOwnRevision('workout', 'catalog-w2'),
        workoutRevision,
      );
      final revisions = await sync.revisionsOf(
        const SyncLocalRecord(SyncLocalKind.workout, 'catalog-w2'),
      );
      expect(revisions.map((r) => r.kind).toSet(), {'workout', 'workoutSet'});
      expect(
        revisions.where((r) => r.kind == 'workoutSet'),
        hasLength(setCount),
      );
      expect(
        await sync.revisionsOf(
          const SyncLocalRecord(SyncLocalKind.setting, 'mode'),
        ),
        [LocalRevision('setting', 'mode', changed.position.settings)],
      );
      expect(
        await sync.revisionsOf(
          const SyncLocalRecord(SyncLocalKind.workout, 'absent'),
        ),
        isEmpty,
      );
    });
  });

  test('finish times read through the storage, for existing and new '
      'workouts', () async {
    final seeded = await seedSyncProfile(store);
    final times = await storage.read(
      (sync) => sync.finishTimes([...seeded.timed, 'catalog-w1', 'absent']),
    );
    expect(times.keys.toSet(), seeded.timed.toSet());
    expect(
      times['timed-w1']!.evidence,
      finishTimeEvidence('2026-11-27T18:30:00.000+01:00', 60),
    );
  });
}
