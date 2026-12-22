import 'dart:io';
import 'dart:typed_data';

import 'package:alkion/data/exercise_repository.dart';
import 'package:alkion/domain/local_action.dart';
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/recovery/backup.dart';
import 'package:alkion/recovery/restore.dart';
import 'package:alkion/store/generation_selection.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/store/schema.dart';
import 'package:alkion/sync/adapters/store_sync_storage.dart';
import 'package:alkion/sync/connection_record.dart';
import 'package:alkion/sync/core/server_address.dart';
import 'package:alkion/sync/core/server_identity.dart';
import 'package:alkion/sync/core/tokens.dart';
import 'package:alkion/sync/engine/sync_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../support/backup_proof.dart' as proof;
import '../../support/legacy_store_fixtures.dart' show schemaRegistryAt;
import '../../support/sync_engine_fixtures.dart';

// Sync engine plan C1 (E11, E-A33): a backup carries no sync state, a
// restored profile starts unconnected, and the settings history and the
// finish times, the user's own data, survive. A backup made before
// migration 10 restores.

const _account = SyncAccountKey(
  serverAddress: 'https://sync.example.test',
  serverId: 'server-1',
  accountId: 'account-1',
);

Future<void> _connect(LocalStore store) =>
    LocalSyncConnectionRecords(store).save(
      SyncConnectionRecord(
        identity: ServerIdentity(
          ServerAddress.parse('https://sync.example.test'),
          'server-1',
        ),
        serverName: 'Synthetic server',
        method: SyncSignInMethod.none,
        accountId: 'account-1',
        accountName: 'Synthetic account',
        httpWarningShown: false,
        signedIn: true,
      ),
    );

/// Sync state in every sync-state table, and one revision applied from the
/// server.
Future<void> _syncState(LocalStore store) async {
  final storage = StoreSyncStorage(store);
  await storage.transaction((sync, tx) async {
    await sync.putAccount(
      const SyncAccountState(
        key: _account,
        epoch: 'e-1',
        feedCursor: 'c-9',
        firstConnectionDone: true,
      ),
    );
    await sync.putRecord(
      _account,
      const SyncRecordState(
        collection: SyncCollection.workouts,
        wireId: 'timed-w1',
        local: SyncLocalRecord(SyncLocalKind.workout, 'timed-w1'),
        serverVersion: 'v1',
        serverDeleted: false,
      ),
    );
    for (final id in ['change-1', 'change-2']) {
      await sync.freeze(
        _account,
        FrozenChange(
          changeId: id,
          collection: SyncCollection.workouts,
          wireId: 'timed-w1',
          baseVersion: null,
          bytes: Uint8List.fromList(id.codeUnits),
          localRevisions: const [],
          frozenAt: DateTime.utc(2026, 12, 21),
        ),
      );
    }
    await sync.answer(
      'change-1',
      Uint8List.fromList('applied'.codeUnits),
      DateTime.utc(2026, 12, 21, 1),
    );
    await sync.keepAside(
      _account,
      KeptAsideCopy(
        collection: SyncCollection.goals,
        wireId: 'g-1',
        serverVersion: 'v2',
        bytes: Uint8List.fromList('{}'.codeUnits),
        reason: KeptAsideReason.unknownBody,
        keptAt: DateTime.utc(2026, 12, 21),
      ),
    );
    // A goal a server record brought: its revision names that record.
    await sync.asServerRecord(
      _account,
      SyncCollection.goals,
      'g-9',
      'v1',
      DateTime.utc(2026, 12, 21, 2),
      () => putDomain(
        tx,
        LocalRef(tx.profileId, RecordKind.muscleTarget, 'server-goal'),
        const {
          'user_id': null,
          'muscle': 'example-muscle-from-server',
          'target_sets': 6,
          'created_at': '2026-12-21T02:00:00Z',
        },
      ),
    );
  });
}

Future<List<Map<String, dynamic>>> _rows(LocalStore store, String table) =>
    store.getAll('SELECT * FROM $table ORDER BY rowid');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('alkion-sync-restore-');
  });
  tearDown(() => temp.delete(recursive: true));

  Future<LocalStore> openAt(Directory caseRoot, int version) async {
    final profile = await AlkionProfile.open(
      supportRoot: proof.supportRootOf(caseRoot),
    );
    return LocalStore.open(
      profile: profile,
      expectedProfileId: profile.profileId,
      schema: schemaRegistryAt(version),
    );
  }

  Future<BackupReceipt> backup(LocalStore store, String name) async =>
      createBackup(
        store,
        await Directory(p.join(temp.path, '$name-backups')).create(),
      );

  /// The restored generation's covered state, raw and before it opens.
  Future<CoveredState> restoredState(
    Directory target,
    RestoreOutcome outcome,
  ) async {
    final directory = await proof.profileDirectoryOf(target);
    final (state, _) = await proof.rawGeneration(
      p.join(
        generationDirectory(directory, outcome.restoreId),
        generationDatabaseName,
      ),
      temp,
    );
    return state;
  }

  test('E-A33: a backup made at schema 9 (with a connection record of the '
      'flag build) restores; the profile opens unconnected, with its '
      'settings seeded and its finish times derived', () async {
    final source = await Directory(p.join(temp.path, 'v9')).create();
    final store = await openAt(source, 9);
    final BackupReceipt receipt;
    try {
      await seedSyncProfile(store);
      await _connect(store);
      receipt = await backup(store, 'v9');
    } finally {
      await store.close();
    }
    expect(receipt.verified.userVersion, 9);
    final target = await Directory(p.join(temp.path, 'v9-target')).create();
    final outcome = await RestoreService(
      proof.supportRootOf(target),
      workDirectory: temp,
    ).restore(File(receipt.path));
    expect(
      proof.restoreViolations(
        backup: receipt.verified.facts.state,
        previous: null,
        restored: await restoredState(target, outcome),
        intent: outcome.intent,
      ),
      isEmpty,
    );
    final restored = await proof.openStore(target);
    try {
      expect(
        (await restored.get('PRAGMA user_version')).values.single,
        currentSchemaVersion,
      );
      expect(await LocalSyncConnectionRecords(restored).load(), isNull);
      expect(
        (await _rows(
          restored,
          'sync_finish_times',
        )).map((r) => r['workout_id']),
        ['timed-w1', 'timed-w2'],
      );
      expect(await _rows(restored, 'sync_setting_revisions'), isNotEmpty);
      expect(
        await restored.getAll("SELECT 1 FROM sessions WHERE deleted=0"),
        hasLength(4),
      );
    } finally {
      await restored.close();
    }
  });

  // Supersets and drop sets A5: the columns migration 11 adds are no work
  // either.
  for (final version in const [8, 9, 10]) {
    test('a schema-$version backup restored over the same profile after its '
        'migration finds no newer work in what the migrations added', () async {
      final source = await Directory(p.join(temp.path, 'same')).create();
      var store = await openAt(source, version);
      final BackupReceipt receipt;
      try {
        await seedSyncProfile(store);
        receipt = await backup(store, 'same');
      } finally {
        await store.close();
      }
      store = await proof.openStore(source);
      final CoveredState previous;
      try {
        expect(await _rows(store, 'sync_setting_revisions'), isNotEmpty);
        previous = await proof.coveredOf(store);
      } finally {
        await store.close();
      }
      final outcome = await RestoreService(
        proof.supportRootOf(source),
        workDirectory: temp,
      ).restore(File(receipt.path));
      expect(outcome.mode, RestoreMode.replace);
      expect(outcome.reconciliation['newer_work'], 'none');
      expect(
        proof.restoreViolations(
          backup: receipt.verified.facts.state,
          previous: previous,
          restored: await restoredState(source, outcome),
          intent: outcome.intent,
        ),
        isEmpty,
      );
    });
  }

  test('a schema-9 backup restored over the same profile keeps for review '
      'a finish time a server record brought since: no operation of the '
      'backup derives it again', () async {
    final source = await Directory(p.join(temp.path, 'brought')).create();
    var store = await openAt(source, 9);
    final BackupReceipt receipt;
    try {
      await seedSyncProfile(store);
      receipt = await backup(store, 'brought');
    } finally {
      await store.close();
    }
    store = await proof.openStore(source);
    final CoveredState previous;
    try {
      await StoreSyncStorage(store).transaction(
        (sync, _) => sync.recordFinishTime(
          const FinishTimeEvidence('server-w1', {
            'finished_at': '2026-12-01T10:00:00.000Z',
          }),
        ),
      );
      expect(
        (await _rows(
          store,
          'sync_finish_times',
        )).map((r) => [r['workout_id'], r['operation_id'] == null]),
        [
          ['timed-w1', false],
          ['timed-w2', false],
          ['server-w1', true],
        ],
      );
      previous = await proof.coveredOf(store);
    } finally {
      await store.close();
    }
    final outcome = await RestoreService(
      proof.supportRootOf(source),
      workDirectory: temp,
    ).restore(File(receipt.path));
    expect(outcome.reconciliation['newer_work'], 'retained_for_review');
    expect(outcome.reconciliation['counts'], {
      'sync_finish_times.newer_than_backup': 1,
    });
    expect(
      proof.restoreViolations(
        backup: receipt.verified.facts.state,
        previous: previous,
        restored: await restoredState(source, outcome),
        intent: outcome.intent,
      ),
      isEmpty,
    );
  });

  test('E11: a backup of a connected profile carries no sync state '
      'and no connection record; restored fresh or over the profile, it '
      'starts unconnected with the user\'s data, settings history, origins '
      'and finish times intact', () async {
    final source = await Directory(p.join(temp.path, 'v10')).create();
    var store = await proof.openStore(source);
    final BackupReceipt receipt;
    final Map<String, List<Map<String, dynamic>>> kept;
    final CoveredState previous;
    try {
      await seedSyncProfile(store);
      await _connect(store);
      await _syncState(store);
      for (final table in syncStateTables) {
        expect(await _rows(store, table), isNotEmpty, reason: table);
      }
      kept = {
        for (final table in [
          ...syncHistoryTables,
          'record_revisions',
          'operations',
          'sessions',
          'sets',
        ])
          table: await _rows(store, table),
      };
      expect(kept['sync_revision_origins'], hasLength(1));
      receipt = await backup(store, 'v10');
      previous = await proof.coveredOf(store);
    } finally {
      await store.close();
    }
    // What the backup carries.
    final state = receipt.verified.facts.state;
    expect(receipt.verified.userVersion, currentSchemaVersion);
    for (final table in syncStateTables) {
      expect(state.tables[table], isEmpty, reason: table);
    }
    expect(
      state.tables['local_state']!.where(
        (r) => r['state_key'] == LocalSyncConnectionRecords.key,
      ),
      isEmpty,
    );
    for (final table in syncHistoryTables) {
      expect(state.tables[table], hasLength(kept[table]!.length));
    }
    expect(
      (receipt.verified.manifest['exclusions'] as Map).keys,
      contains('sync_state'),
    );

    Future<void> expectUnconnected(Directory root) async {
      final restored = await proof.openStore(root);
      try {
        expect(await LocalSyncConnectionRecords(restored).load(), isNull);
        for (final table in syncStateTables) {
          expect(await _rows(restored, table), isEmpty, reason: table);
        }
        expect(
          await StoreSyncStorage(restored).read((s) => s.account(_account)),
          isNull,
        );
        for (final MapEntry(key: table, value: rows) in kept.entries) {
          expect(await _rows(restored, table), rows, reason: table);
        }
      } finally {
        await restored.close();
      }
    }

    final fresh = await Directory(p.join(temp.path, 'v10-target')).create();
    final freshOutcome = await RestoreService(
      proof.supportRootOf(fresh),
      workDirectory: temp,
    ).restore(File(receipt.path));
    expect(
      proof.restoreViolations(
        backup: state,
        previous: null,
        restored: await restoredState(fresh, freshOutcome),
        intent: freshOutcome.intent,
      ),
      isEmpty,
    );
    await expectUnconnected(fresh);

    final over = await RestoreService(
      proof.supportRootOf(source),
      workDirectory: temp,
    ).restore(File(receipt.path));
    expect(over.mode, RestoreMode.replace);
    // The previous generation's sync state and connection are not work.
    expect(over.reconciliation['newer_work'], 'none');
    expect(
      proof.restoreViolations(
        backup: state,
        previous: previous,
        restored: await restoredState(source, over),
        intent: over.intent,
      ),
      isEmpty,
    );
    await expectUnconnected(source);
  });
}
