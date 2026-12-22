import 'dart:convert';
import 'dart:io';

import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/store/schema.dart';
import 'package:alkion/store/sync_tables.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/legacy_store_fixtures.dart';
import '../../support/sync_engine_fixtures.dart';

// Sync engine plan C1 (E2, E-A33): migration 10 only adds tables, indexes
// and triggers. A profile at schema 9 opens at 10 with every row of every
// existing table unchanged, and passes the open-time validation.

Matcher _refused(String category) => throwsA(
  isA<StoreException>().having((e) => e.category, 'category', category),
);

Map<String, String> _withoutHistory(Map<String, String> digests) =>
    {...digests}..remove('schema_migrations');

void main() {
  test('migration 10 is pinned on top of the unchanged chain 1–9', () {
    final registry = syncEngineSchemaRegistry();
    final nine = storageFootprintSchemaRegistry();
    expect(syncEngineVersion, 10);
    expect(reservedMigrationIds[10], 'sync-engine');
    expect(registry.latestVersion, 10);
    expect(
      [
        for (final m in registry.migrations.take(9))
          (m.version, m.digest, m.expectedSchemaDigest),
      ],
      [
        for (final m in nine.migrations)
          (m.version, m.digest, m.expectedSchemaDigest),
      ],
    );
    final ten = registry.at(10);
    expect(
      ten.digest,
      'dfb56e91915b2c83f2aee999788afadba077f80a156db22059d5397e6de32819',
    );
    expect(
      ten.expectedSchemaDigest,
      '4019885e40bd779b8f1d8f1c80331cb7c5181004d974b855f5d1465c5d4dd93f',
    );
    // Only additions: no ALTER, DROP, UPDATE or DELETE statement, and every
    // INSERT fills one of the new tables.
    for (final sql in ten.statements) {
      expect(
        RegExp(r'^\s*(ALTER|DROP|UPDATE|DELETE)\b').hasMatch(sql),
        isFalse,
        reason: sql,
      );
      final insert = RegExp(
        r'INSERT (?:OR IGNORE )?INTO (\w+)',
      ).firstMatch(sql);
      if (insert != null) {
        expect([
          ...syncStateTables,
          ...syncHistoryTables,
        ], contains(insert.group(1)));
      }
    }
    expect(preservedTablesAt(9), attachmentReleasePreservedTables);
    expect(preservedTablesAt(10), [
      ...attachmentReleasePreservedTables,
      ...syncStateTables,
      ...syncHistoryTables,
    ]);
  });

  late Directory root;
  late AlkionProfile profile;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('alkion-sync-migration-');
    profile = await AlkionProfile.open(
      supportRoot: Directory('${root.path}/dev.animusstudio.alkion.dev'),
    );
  });
  tearDown(() => root.delete(recursive: true));

  Future<LocalStore> open({
    SchemaRegistry? schema,
    MigrationCheckpoint? checkpoint,
  }) => LocalStore.open(
    profile: profile,
    expectedProfileId: profile.profileId,
    schema: schema ?? syncEngineSchemaRegistry(),
    migrationCheckpoint: checkpoint,
  );

  Future<T> using<T>(
    Future<LocalStore> opening,
    Future<T> Function(LocalStore store) body,
  ) async {
    final store = await opening;
    try {
      return await body(store);
    } finally {
      await store.close();
    }
  }

  Future<int> version(LocalStore store) async =>
      (await store.get('PRAGMA user_version')).values.single as int;

  Future<List<String>> schemaSql(LocalStore store) async => [
    for (final row in await store.getAll(
      'SELECT sql FROM sqlite_master WHERE sql IS NOT NULL',
    ))
      row['sql'] as String,
  ];

  /// A seeded schema-9 profile: its seed, covered table digests, migration
  /// history and repository read-back, taken before it closes.
  Future<
    (
      SyncProfile,
      Map<String, String>,
      List<(int, String)>,
      Map<String, Object?>,
    )
  >
  seededV9() =>
      using(open(schema: storageFootprintSchemaRegistry()), (store) async {
        final seeded = await seedSyncProfile(store);
        expect(await version(store), 9);
        // Data in every domain table, settings and journal rows.
        for (final table in [
          ...domainTables,
          'record_revisions',
          'operations',
          'local_state',
          'derived_results',
          'catalog_pins',
        ]) {
          expect(
            await store.getAll('SELECT 1 FROM $table'),
            isNotEmpty,
            reason: table,
          );
        }
        return (
          seeded,
          await coveredTableDigests(store),
          await migrationHistory(store),
          await catalogReadBack(store, seeded.clean),
        );
      });

  Future<void> expectStillV9(
    Map<String, String> digests,
    List<(int, String)> history,
  ) => using(open(schema: storageFootprintSchemaRegistry()), (store) async {
    expect(await version(store), 9);
    expect(await migrationHistory(store), history);
    expect(await coveredTableDigests(store), digests);
  });

  /// Version 10 once, the registry's shape, and every version-9 table's
  /// rows unchanged.
  Future<void> expectMigratedOnce(
    Map<String, String> digests,
    List<(int, String)> history,
  ) => using(open(), (store) async {
    final registry = syncEngineSchemaRegistry();
    expect(await version(store), 10);
    expect(await migrationHistory(store), [
      ...history,
      (10, registry.at(10).digest),
    ]);
    expect(
      schemaSqlDigest(await schemaSql(store)),
      registry.at(10).expectedSchemaDigest,
    );
    final after = await coveredTableDigests(store);
    expect(
      _withoutHistory({for (final table in digests.keys) table: after[table]!}),
      _withoutHistory(digests),
    );
  });

  test('E-A33: a schema-9 profile with data in every domain table opens at '
      '10 with every existing row byte-identical, passes the open-time '
      'validation on reopen, and reads back the same', () async {
    final (seeded, digests, history, readBack) = await seededV9();
    expect(digests.keys.toSet(), attachmentReleasePreservedTables.toSet());
    await expectMigratedOnce(digests, history);
    // The reopen runs the preflight (history, shape, integrity, gate).
    final migrated = await using(open(), (store) async {
      expect(await catalogReadBack(store, seeded.clean), readBack);
      // The sync state starts empty.
      for (final table in syncStateTables) {
        expect(await store.getAll('SELECT 1 FROM $table'), isEmpty);
      }
      expect(
        await store.getAll('SELECT 1 FROM sync_revision_origins'),
        isEmpty,
      );
      return coveredTableDigests(store);
    });
    await using(open(), (store) async {
      expect(await version(store), 10);
      expect(await migrationHistory(store), hasLength(10));
      expect(await coveredTableDigests(store), migrated);
    });
  });

  test('migration 10 seeds each stored synced setting once, with its stored '
      'value and the row\'s save time, and no device-only key', () async {
    final (_, _, _, _) = await seededV9();
    final stored = await using(
      open(schema: storageFootprintSchemaRegistry()),
      (store) async => {
        for (final row in await store.getAll(
          "SELECT state_key,payload_bytes,updated_at FROM local_state WHERE state_kind='semanticSetting'",
        ))
          row['state_key'] as String: (
            jsonDecode(utf8.decode((row['payload_bytes'] as List).cast()))
                as Map,
            row['updated_at'] as String,
          ),
      },
    );
    await using(open(), (store) async {
      final rows = await store.getAll(
        'SELECT * FROM sync_setting_revisions ORDER BY position',
      );
      final expected = [
        for (final MapEntry(key: key, value: row) in syncedSettingKeys.entries)
          if (stored[row]!.$1.containsKey(key)) key,
      ];
      expect(rows.map((r) => r['setting_key']), expected);
      expect(expected, containsAll(['profile_name', 'unit', 'accent']));
      expect(rows.map((r) => r['position']), [
        for (var i = 1; i <= expected.length; i++) i,
      ]);
      for (final row in rows) {
        final key = row['setting_key'] as String;
        final (payload, updatedAt) = stored[syncedSettingKeys[key]]!;
        expect(row['value_json'], jsonEncode(payload[key]), reason: key);
        expect(row['origin'], 'migration');
        expect(row['server_version'], isNull);
        expect(row['edited_at'], utcMillis(DateTime.parse(updatedAt)));
      }
      expect(
        rows.where((r) => r['setting_key'] == 'notifications_explained'),
        isEmpty,
      );
    });
  });

  test('migration 10 fills the finish times of existing finished workouts '
      'from their finish actions, exactly as stored', () async {
    final (seeded, _, _, _) = await seededV9();
    await using(open(), (store) async {
      final rows = {
        for (final row in await store.getAll(
          'SELECT * FROM sync_finish_times ORDER BY workout_id',
        ))
          row['workout_id']: row,
      };
      // The clean profile's finishes carry no evidence; the timed ones do.
      expect(rows.keys, seeded.timed);
      for (final id in seeded.timed) {
        final finish = await store.get(
          "SELECT family,operation_id,input_bytes FROM operations WHERE target_kind='workout' AND target_id=? AND base_local_revision=0",
          [id],
        );
        final input =
            jsonDecode(utf8.decode((finish['input_bytes'] as List).cast()))
                as Map;
        expect(rows[id]!['operation_id'], finish['operation_id']);
        expect(rows[id]!['family'], 'workouts');
        expect(
          jsonDecode(rows[id]!['evidence_json'] as String),
          (input['input'] as Map)['finish_time_evidence'],
        );
      }
    });
  });

  test('a new profile is created at 10 with the migrated shape and no '
      'seeded rows', () async {
    await using(open(), (store) async {
      final registry = syncEngineSchemaRegistry();
      expect(await version(store), 10);
      expect(await migrationHistory(store), [
        for (final m in registry.migrations) (m.version, m.digest),
      ]);
      expect(
        schemaSqlDigest(await schemaSql(store)),
        registry.at(10).expectedSchemaDigest,
      );
      for (final table in [...syncStateTables, ...syncHistoryTables]) {
        expect(await store.getAll('SELECT 1 FROM $table'), isEmpty);
      }
    });
  });

  test('odd schema-9 rows migrate: an empty journal and settings, a settings '
      'payload that is not JSON, an empty one, finish actions whose input is '
      'not JSON or whose evidence is not an object, and finishes with no '
      'evidence seed nothing and keep their bytes', () async {
    Future<void> migratesAndSeedsNothing(AlkionProfile at) async {
      final digests = await using(
        LocalStore.open(
          profile: at,
          expectedProfileId: at.profileId,
          schema: storageFootprintSchemaRegistry(),
        ),
        (store) async {
          expect(await version(store), 9);
          return coveredTableDigests(store);
        },
      );
      await using(
        LocalStore.open(
          profile: at,
          expectedProfileId: at.profileId,
          schema: syncEngineSchemaRegistry(),
        ),
        (store) async {
          expect(await version(store), 10);
          final after = await coveredTableDigests(store);
          expect(
            _withoutHistory({
              for (final table in digests.keys) table: after[table]!,
            }),
            _withoutHistory(digests),
          );
          for (final table in [...syncStateTables, ...syncHistoryTables]) {
            expect(
              await store.getAll('SELECT 1 FROM $table'),
              isEmpty,
              reason: table,
            );
          }
        },
      );
    }

    // An empty journal and no settings rows.
    await using(open(schema: storageFootprintSchemaRegistry()), (store) async {
      expect(await store.getAll('SELECT 1 FROM operations'), isEmpty);
      expect(
        await store.getAll(
          "SELECT 1 FROM local_state WHERE state_kind='semanticSetting'",
        ),
        isEmpty,
      );
    });
    await migratesAndSeedsNothing(profile);

    // Odd rows, planted raw at 9 next to finishes that carry no evidence.
    final odd = await AlkionProfile.open(
      supportRoot: Directory('${root.path}/odd/dev.animusstudio.alkion.dev'),
    );
    await using(
      LocalStore.open(
        profile: odd,
        expectedProfileId: odd.profileId,
        schema: storageFootprintSchemaRegistry(),
      ),
      (store) async {
        await seedCleanCatalogProfile(store);
        expect(
          await store.getAll(
            "SELECT 1 FROM operations WHERE target_kind='workout' AND base_local_revision=0 AND action IN ('catalogWorkoutFinish','workoutFinish')",
          ),
          isNotEmpty,
        );
        await store.writeTransaction((tx) async {
          for (final (key, payload) in [
            ('settings', utf8.encode('{"profile_name": not json')),
            ('units', utf8.encode('{}')),
          ]) {
            await tx.execute(
              'INSERT OR REPLACE INTO local_state VALUES(?,?,?,?,?,?,?,?)',
              [
                store.profileId,
                'semanticSetting',
                key,
                store.token.generation,
                1,
                payload,
                'active',
                '2026-11-30T08:00:00.000Z',
              ],
            );
          }
          for (final (id, input) in [
            ('odd-not-json', [0xff, 0xfe, 0x7b]),
            (
              'odd-text-evidence',
              utf8.encode(
                jsonEncode({
                  'input': {'finish_time_evidence': '2026-11-30T09:00:00Z'},
                }),
              ),
            ),
            ('odd-no-input', utf8.encode('[1,2,3]')),
          ]) {
            await tx.execute(
              'INSERT INTO operations VALUES(?,?,?,?,?,?,?,?,?,?,?,?)',
              [
                store.profileId,
                'workouts',
                'op-$id',
                'workout',
                id,
                'workoutFinish',
                1,
                0,
                'localOnly',
                input,
                'synthetic-hash-$id',
                utf8.encode('{}'),
              ],
            );
          }
        });
      },
    );
    await migratesAndSeedsNothing(odd);
  });

  group('an interrupted migration leaves version 9', () {
    final last = syncEngineMigrationStatements.length - 1;
    for (final phase in [
      'migration-10-begin',
      'migration-10-statement-0',
      'migration-10-statement-$last',
      'migration-10-rows',
      'migrations-before-commit',
    ]) {
      test('fault at $phase; the next open migrates once', () async {
        final (_, digests, history, _) = await seededV9();
        await expectLater(
          open(
            checkpoint: (reached, tx) async {
              if (reached == phase) throw StateError('injected at $phase');
            },
          ),
          throwsA(isA<StateError>()),
        );
        await expectStillV9(digests, history);
        await expectMigratedOnce(digests, history);
      });
    }
  });

  test('a row changed inside the migration transaction aborts it, back to '
      '9', () async {
    final (_, digests, history, _) = await seededV9();
    for (final (phase, sql) in [
      (
        'migration-10-statement-0',
        "UPDATE exercises SET name=name||' changed' WHERE deleted=0",
      ),
      (
        'migration-10-rows',
        "UPDATE local_state SET updated_at=updated_at||'+changed' WHERE state_key='settings'",
      ),
    ]) {
      await expectLater(
        open(
          checkpoint: (reached, tx) async {
            if (reached == phase) await tx.execute(sql);
          },
        ),
        _refused('migration_rows_changed'),
      );
      await expectStillV9(digests, history);
    }
    await expectMigratedOnce(digests, history);
  });

  test('a finish after the migration records its finish time in the same '
      'transaction; one without evidence records none', () async {
    final (seeded, _, _, _) = await seededV9();
    await using(open(), (store) async {
      final evidence = finishTimeEvidence('2026-12-01T20:00:00.000+01:00', 60);
      await finishWorkout(
        store,
        'after-w1',
        '2026-12-01',
        seeded.clean.catalog.selection,
        evidence: evidence,
      );
      await finishWorkout(
        store,
        'after-w2',
        '2026-12-02',
        seeded.clean.catalog.selection,
      );
      final rows = await store.getAll(
        "SELECT workout_id,evidence_json FROM sync_finish_times WHERE workout_id LIKE 'after-%'",
      );
      expect(rows, hasLength(1));
      expect(rows.single['workout_id'], 'after-w1');
      expect(jsonDecode(rows.single['evidence_json'] as String), evidence);
      // Immutable evidence.
      await expectLater(
        store.writeTransaction(
          (tx) => tx.execute(
            "UPDATE sync_finish_times SET evidence_json='{}' WHERE workout_id='after-w1'",
          ),
        ),
        throwsA(isA<Exception>()),
      );
    });
  });
}
