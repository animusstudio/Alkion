import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:alkion/data/exercise_repository.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/domain/evidence.dart';
import 'package:alkion/domain/local_action.dart';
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
import 'package:sqlite3/common.dart' show SqliteException;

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
  late AlkionProfile profile;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('alkion-sync-storage-');
    profile = await AlkionProfile.open(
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

  test('A3 looking for replaced rows walks the revisions the servers wrote '
      'once, and each record from its own rows by key', () async {
    Future<List<String>> plan(String sql, int parameters) async => [
      for (final row in await store.getAll(
        'EXPLAIN QUERY PLAN $sql',
        List.filled(parameters, null),
      ))
        row['detail'] as String,
    ];
    final all = await plan(StoreSyncStorage.replacedRowsSql, 6);
    expect(all.where((step) => step.startsWith('SCAN')), isEmpty);
    expect(
      all.singleWhere((step) => step.startsWith('SEARCH q ')),
      contains('kind=? AND record_id=? AND revision=?'),
    );
    for (final kind in SyncLocalKind.values) {
      if (kind == SyncLocalKind.setting) continue;
      final one = await plan(StoreSyncStorage.writtenRowsSql(kind), 9);
      expect(one.where((step) => step.startsWith('SCAN')), isEmpty);
      for (final alias in ['o', 'n', 'p', 'q', 's']) {
        expect(
          one.where((step) => step.startsWith('SEARCH $alias ')),
          allOf(
            isNotEmpty,
            everyElement(contains('kind=? AND record_id=? AND revision')),
          ),
          reason: '$kind',
        );
      }
    }
  });

  test('a rehearsal keeps its result and none of its writes, and leaves '
      'what the transaction wrote before', () async {
    Future<int> put(LocalTransaction tx, String key) => tx.putLocalState(
      LocalStateKind.semanticSetting,
      key,
      _bytes('{}'),
      expectedRevision: 0,
    );
    await storage.transaction((sync, tx) async {
      await put(tx, 'before');
      expect(await sync.rehearse(() => put(tx, 'tried')), 1);
      await put(tx, 'after');
    });
    expect(
      [
        for (final row in await store.getAll(
          "SELECT state_key FROM local_state WHERE state_key IN ('before','tried','after') ORDER BY state_key",
        ))
          row['state_key'],
      ],
      ['after', 'before'],
    );
  });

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
      // A change keeps its base whole: the version and whether the server
      // held it deleted.
      await sync.freeze(
        _account,
        FrozenChange(
          changeId: 'change-based',
          collection: SyncCollection.goals,
          wireId: 'g-1',
          baseVersion: 'v3',
          baseDeleted: true,
          bytes: _bytes('{"change_id":"change-based"}'),
          localRevisions: const [LocalRevision('muscleTarget', 't-1', 1)],
          frozenAt: DateTime.utc(2026, 12, 21, 10),
        ),
      );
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
      expect([change.baseVersion, change.baseDeleted], [null, null]);
      final based = (await sync.change('change-based'))!;
      expect([based.baseVersion, based.baseDeleted], ['v3', true]);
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
      'body_style': () => settings.restoreSynced('body_style', 'female'),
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
      (await storage.read(
        (sync) => sync.changedSince(_account, start),
      )).records,
      isEmpty,
    );
    // Everything since the beginning: the seeded records and settings.
    final all = await storage.read(
      (sync) => sync.changedSince(_account, RevisionPosition.start),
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
    // A weigh-in the engine applied from the server: written in the
    // server-record scope, so its revision names the server record.
    const appliedRevision = LocalRevision('bodyweight', 'server-weigh-in', 1);
    await storage.transaction(
      (sync, tx) => sync.asServerRecord(
        _account,
        SyncCollection.bodyweight,
        '2026-12-03',
        'v5',
        DateTime.utc(2026, 12, 21, 13),
        () => putDomain(
          tx,
          LocalRef(tx.profileId, RecordKind.bodyweight, appliedRevision.id),
          const {
            'user_id': null,
            'date': '2026-12-03',
            'weight_kg': '80.5',
            'created_at': '2026-12-03T08:00:00Z',
          },
        ),
      ),
    );

    final changed = await storage.read(
      (sync) => sync.changedSince(_account, start),
    );
    expect(changed.records, const [
      SyncLocalRecord(SyncLocalKind.workout, 'catalog-w2'),
      SyncLocalRecord(SyncLocalKind.setting, 'mode'),
    ]);
    // What one server and account wrote is the phone's own data for any
    // other: a change to send there.
    const elsewhere = SyncAccountKey(
      serverAddress: 'https://other.example/',
      serverId: 'other',
      accountId: 'account-1',
    );
    expect(
      (await storage.read(
        (sync) => sync.changedSince(elsewhere, start),
      )).records,
      [
        const SyncLocalRecord(SyncLocalKind.workout, 'catalog-w2'),
        SyncLocalRecord(SyncLocalKind.bodyweight, appliedRevision.id),
        const SyncLocalRecord(SyncLocalKind.setting, 'mode'),
      ],
    );
    expect(changed.position.records, greaterThan(start.records));
    expect(changed.position.settings, start.settings + 1);
    // A first connection looks at every record, whoever wrote it.
    final every = await storage.read((sync) => sync.everyRecord());
    expect(
      every,
      containsAll([
        ...changed.records,
        SyncLocalRecord(SyncLocalKind.bodyweight, appliedRevision.id),
      ]),
    );
    expect(every.toSet(), hasLength(every.length));
    expect(
      (await storage.read(
        (sync) => sync.changedSince(_account, changed.position),
      )).records,
      isEmpty,
    );
    // Store reads go first: the store serializes every transaction, so one
    // inside the storage's read would wait for it forever.
    final workoutRevision =
        (await store.get(
              "SELECT revision FROM sessions WHERE id='catalog-w2'",
            ))['revision']
            as int;
    final setCount = (await store.getAll(
      "SELECT 1 FROM sets WHERE session_id='catalog-w2'",
    )).length;
    await storage.read((sync) async {
      expect(await sync.originOf(appliedRevision), isNotNull);
      expect(
        await sync.ownRevisionsOf(
          SyncLocalRecord(SyncLocalKind.bodyweight, appliedRevision.id),
        ),
        isEmpty,
      );
      expect(
        await sync.ownRevisionsOf(
          const SyncLocalRecord(SyncLocalKind.workout, 'catalog-w2'),
        ),
        contains(LocalRevision('workout', 'catalog-w2', workoutRevision)),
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

    // A setting a server wrote: its history names no server, so the value
    // is that account's only while it is the state settled with it.
    const mode = SyncLocalRecord(SyncLocalKind.setting, 'mode');
    await storage.transaction((sync, tx) async {
      await recordSettingRevisions(
        tx,
        'settings',
        utf8.encode(jsonEncode({'mode': 'dark'})),
        origin: SettingOrigin.server,
        serverVersion: 'v9',
      );
      await sync.putAccount(const SyncAccountState(key: _account));
      await sync.putAccount(const SyncAccountState(key: elsewhere));
    });
    Future<List<SyncLocalRecord>> since(SyncAccountKey key) async =>
        (await storage.read(
          (sync) => sync.changedSince(key, changed.position),
        )).records;
    expect(await since(_account), [mode]);
    await storage.transaction((sync, tx) async {
      await sync.putRecord(
        _account,
        SyncRecordState(
          collection: SyncCollection.settings,
          wireId: 'mode',
          local: mode,
          serverVersion: 'v9',
          serverDeleted: false,
          settled: await sync.revisionsOf(mode),
          settledAt: DateTime.utc(2026, 12, 21, 14),
        ),
      );
    });
    expect(await since(_account), isEmpty);
    expect(await since(elsewhere), [mode]);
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

  // Sync engine plan C2: what the engine core added to the interface.

  test('the collections of the last session, every account, a record\'s '
      'open change and its kept-aside copy read back', () async {
    const other = SyncAccountKey(
      serverAddress: 'https://other.example.test',
      serverId: 'server-2',
      accountId: 'account-1',
    );
    await storage.transaction((sync, _) async {
      await sync.putAccount(
        const SyncAccountState(
          key: _account,
          collections: {
            SyncCollection.workouts: true,
            SyncCollection.goals: false,
          },
        ),
      );
      await sync.putAccount(const SyncAccountState(key: other));
      await sync.putRecord(
        _account,
        const SyncRecordState(
          collection: SyncCollection.workouts,
          wireId: 'w-1',
        ),
      );
      await sync.freeze(_account, _change('change-1'));
      await sync.keepAside(
        _account,
        KeptAsideCopy(
          collection: SyncCollection.workouts,
          wireId: 'w-1',
          serverVersion: 'v2',
          bytes: _bytes('v2'),
          reason: KeptAsideReason.localWork,
          keptAt: DateTime.utc(2026, 12, 21, 9),
        ),
      );
    });
    await storage.read((sync) async {
      expect((await sync.account(_account))!.collections, {
        SyncCollection.workouts: true,
        SyncCollection.goals: false,
      });
      final accounts = await sync.accounts();
      expect([for (final a in accounts) a.key], [_account, other]);
      expect(accounts.last.collections, isNull);
      expect(
        (await sync.openChange(
          _account,
          SyncCollection.workouts,
          'w-1',
        ))!.changeId,
        'change-1',
      );
      expect(
        await sync.openChange(_account, SyncCollection.workouts, 'w-2'),
        isNull,
      );
      expect(
        await sync.openChange(other, SyncCollection.workouts, 'w-1'),
        isNull,
      );
      final kept = (await sync.keptAsideCopy(
        _account,
        SyncCollection.workouts,
        'w-1',
      ))!;
      expect(
        [kept.serverVersion, kept.reason],
        ['v2', KeptAsideReason.localWork],
      );
      expect(
        await sync.keptAsideCopy(_account, SyncCollection.goals, 'w-1'),
        isNull,
      );
    });
    // A sent change is still open; an answered one is not. Forgetting the
    // collections writes null.
    final at = DateTime.utc(2026, 12, 21, 10);
    await storage.transaction((sync, _) async {
      await sync.markSent('change-1', at);
      expect(
        await sync.openChange(_account, SyncCollection.workouts, 'w-1'),
        isNotNull,
      );
      await sync.answer('change-1', _bytes('{}'), at);
      expect(
        await sync.openChange(_account, SyncCollection.workouts, 'w-1'),
        isNull,
      );
      final own = (await sync.account(_account))!;
      await sync.putAccount(own.copyWith(collections: null, epoch: 'e-2'));
    });
    final own = (await storage.read((sync) => sync.account(_account)))!;
    expect([own.collections, own.epoch], [null, 'e-2']);
  });

  test('a server record is written with no local action and no journal row, '
      'each revision names it, and the scope is refused where it does not '
      'belong', () async {
    LocalRef ref(String id) =>
        LocalRef(store.profileId, RecordKind.muscleTarget, id);
    const fields = {
      'user_id': null,
      'muscle': 'example-muscle',
      'target_sets': 10,
      'created_at': '2026-12-21T10:00:00Z',
    };
    final at = DateTime.utc(2026, 12, 21, 11, 0, 0, 5);
    final edited = DateTime.utc(2026, 12, 20, 9, 30, 0, 250);
    const target = SyncLocalRecord(SyncLocalKind.muscleTarget, 't-1');
    await storage.transaction((sync, tx) async {
      await sync.putAccount(const SyncAccountState(key: _account));
      final revision = await sync.asServerRecord(
        _account,
        SyncCollection.goals,
        'g-1',
        'v7',
        at,
        () => putDomain(tx, ref('t-1'), fields),
        editedAt: edited,
        epoch: 'e-1',
      );
      expect(revision, 1);
    });
    expect(await count('operations'), 0);
    expect(
      (await store.get('SELECT * FROM muscle_targets'))['target_sets'],
      10,
    );
    await storage.read((sync) async {
      final origin = (await sync.originOf(
        const LocalRevision('muscleTarget', 't-1', 1),
      ))!;
      expect(origin.account, _account);
      expect(
        [
          origin.collection,
          origin.wireId,
          origin.serverVersion,
          origin.appliedAt,
        ],
        [SyncCollection.goals, 'g-1', 'v7', at],
      );
      // The server's own edit time is kept with the revision: what the
      // phone holds is that server's copy until the user edits it.
      expect(origin.editedAt, edited);
      // So is the epoch it was read under: within it the server's later
      // copy replaces this one.
      expect(origin.epoch, 'e-1');
      final copy = (await sync.serverCopyOf(target))!;
      expect(
        [
          copy.account,
          copy.collection,
          copy.wireId,
          copy.serverVersion,
          copy.editedAt,
          copy.epoch,
        ],
        [_account, SyncCollection.goals, 'g-1', 'v7', edited, 'e-1'],
      );
      expect(await sync.everyRecord(), [target]);
      expect(await sync.ownRevisionsOf(target), isEmpty);
      // What a server record wrote is not this phone's change.
      expect(
        (await sync.changedSince(_account, RevisionPosition.start)).records,
        isEmpty,
      );
    });

    // Outside the scope an authored write still needs its action.
    await expectLater(
      storage.transaction((sync, tx) => putDomain(tx, ref('t-2'), fields)),
      _sqlFailure('domain_action_required'),
    );
    // A refused write is the record's, and so is a statement a constraint
    // refuses; a statement the database cannot run is the store's, and so
    // is a store that cannot be used.
    expect(
      storage.isStoreFailure(const StoreException('domain_action_required')),
      isFalse,
    );
    expect(
      storage.isStoreFailure(const StoreException('recovery_required')),
      isTrue,
    );
    Object? aborted;
    try {
      await storage.transaction(
        (sync, tx) => tx.execute('INSERT INTO no_such_table VALUES(1)'),
      );
    } catch (error) {
      aborted = error;
    }
    expect(storage.isStoreFailure(aborted!), isTrue);
    Object? refused;
    try {
      await storage.transaction(
        (sync, tx) => tx.execute(
          'INSERT INTO sync_setting_revisions(profile_id,position,setting_key,'
          "value_json,edited_at,origin) VALUES(?,0,'mode','1',"
          "'2026-12-21T10:00:00.000Z','local')",
          [tx.profileId],
        ),
      );
    } catch (error) {
      refused = error;
    }
    expect(refused, isA<SqliteException>());
    expect(storage.isStoreFailure(refused!), isFalse);
    // The store is usable again after either.
    expect(await count('muscle_targets'), 1);
    // Never nested, and never inside a local action.
    await expectLater(
      storage.transaction(
        (sync, tx) => sync.asServerRecord(
          _account,
          SyncCollection.goals,
          'g-2',
          'v1',
          at,
          () => sync.asServerRecord(
            _account,
            SyncCollection.goals,
            'g-3',
            'v1',
            at,
            () async {},
          ),
        ),
      ),
      _sqlFailure('server_record_scope'),
    );
    await expectLater(
      store.apply(
        LocalAction(
          operationId: 'op-1',
          target: ref('t-1'),
          action: LocalActionKind.targetSet,
          baseLocalRevision: 1,
          createdAt: OperationInstant.now(),
          input: const {'target_sets': 12},
        ),
        (tx) => tx.asServerRecord(
          ServerRecordSource(
            serverAddress: _account.serverAddress,
            serverId: _account.serverId,
            accountId: _account.accountId,
            collection: 'goals',
            wireId: 'g-1',
            serverVersion: 'v8',
            appliedAt: at,
          ),
          () async => const <String, Object?>{},
        ),
      ),
      _sqlFailure('server_record_scope'),
    );
    expect(await count('muscle_targets'), 1);
    expect(await count('sync_revision_origins'), 1);

    // A local edit replaces it through its action; the server's revision
    // stays in the history with its origin.
    await store.apply(
      LocalAction(
        operationId: 'op-2',
        target: ref('t-1'),
        action: LocalActionKind.targetSet,
        baseLocalRevision: 1,
        createdAt: OperationInstant.now(),
        input: const {'target_sets': 12},
      ),
      (tx) async => {
        'revision': await putDomain(tx, ref('t-1'), {
          ...fields,
          'target_sets': 12,
        }),
      },
    );
    await storage.read((sync) async {
      expect(await sync.ownRevisionsOf(target), const [
        LocalRevision('muscleTarget', 't-1', 2),
      ]);
      // Edited by the user: no longer the server's copy.
      expect(await sync.serverCopyOf(target), isNull);
      expect(
        await sync.originOf(const LocalRevision('muscleTarget', 't-1', 2)),
        isNull,
      );
      expect(
        await sync.originOf(const LocalRevision('muscleTarget', 't-1', 1)),
        isNotNull,
      );
    });
    expect(await count('record_revisions'), 2);

    // The store opens again with a server-written revision in its history.
    await store.close();
    store = await LocalStore.open(
      profile: profile,
      expectedProfileId: profile.profileId,
    );
    expect(await count('sync_revision_origins'), 1);
    expect(
      (await store.get('SELECT * FROM muscle_targets'))['target_sets'],
      12,
    );
  });

  test('a finish time a server record brought is kept once and names no '
      'local finish', () async {
    final evidence = finishTimeEvidence('2026-12-01T10:00:00.000Z', 0);
    await storage.transaction((sync, _) async {
      await sync.recordFinishTime(FinishTimeEvidence('w-9', evidence));
      // The first one stays: a finish time never changes.
      await sync.recordFinishTime(
        FinishTimeEvidence(
          'w-9',
          finishTimeEvidence('2026-12-02T10:00:00.000Z', 0),
        ),
      );
    });
    final row = await store.get('SELECT * FROM sync_finish_times');
    expect(
      [row['workout_id'], row['family'], row['operation_id']],
      ['w-9', null, null],
    );
    final times = await storage.read((sync) => sync.finishTimes(['w-9']));
    expect(times['w-9']!.evidence, evidence);
    expect(await count('operations'), 0);
    // A finish time names a whole local finish or none.
    await expectLater(
      store.writeTransaction(
        (tx) => tx.execute(
          "INSERT INTO sync_finish_times VALUES((SELECT profile_id FROM profile_state),'w-10','native',NULL,'{}')",
        ),
      ),
      _sqlFailure('CHECK constraint failed'),
    );
    expect(await count('sync_finish_times'), 1);
  });
}
