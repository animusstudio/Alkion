import 'dart:convert';

import 'package:alkion/data/session_repository.dart';
import 'package:alkion/export/alkion_exports.dart';
import 'package:alkion/recovery/backup.dart' show CoveredState;
import 'package:alkion/store/schema.dart';
import 'package:alkion/sync/bodies/all_formats.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../tool/sync_reference/reference_server.dart';
import '../../support/backup_proof.dart' as proof;
import '../../support/finished_catalog_workout.dart';
import '../../support/legacy_store_fixtures.dart';
import '../../support/synthetic_catalog.dart';
import '../../sync/bodies/record_support.dart';
import '../../sync/engine/engine_support.dart';

// Supersets and drop sets T1 (S5, A1): migration 11 adds three nullable
// columns and changes no row, no sync body and no export. Synthetic data only.

void main() {
  test('migration 11 is pinned on top of the unchanged chain 1–10', () {
    final registry = supersetsSchemaRegistry();
    expect(supersetsVersion, 11);
    expect(currentSchemaVersion, supersetsVersion);
    expect(reservedMigrationIds[11], 'supersets-drop-sets');
    expect(remoteRecoverySchemaRegistry().latestVersion, 11);
    expect(
      [
        for (final m in registry.migrations.take(10))
          (m.version, m.digest, m.expectedSchemaDigest),
      ],
      [
        for (final m in syncEngineSchemaRegistry().migrations)
          (m.version, m.digest, m.expectedSchemaDigest),
      ],
    );
    final eleven = registry.at(11);
    expect(eleven.statements, [
      'ALTER TABLE day_template_items ADD COLUMN superset_id TEXT',
      'ALTER TABLE day_template_items ADD COLUMN target_drops INTEGER',
      'ALTER TABLE sets ADD COLUMN superset_id TEXT',
    ]);
    expect(
      eleven.digest,
      '987198ca27ae919e0be686758972e09fb763347b9520bd214a28875d79d795be',
    );
    expect(
      eleven.expectedSchemaDigest,
      '9b580e4b518ac7212f65a5b068acc9fd32e6b1e8ceeacc051697992950faa1a8',
    );
    expect(preservedTablesAt(11), preservedTablesAt(10));
  });

  test('A1: a synced synthetic year at schema 10 opens at 11 with every row, '
      'sync body and the export unchanged, and sends nothing again', () async {
    final server = await ReferenceServer.start(policy: SyncPolicy.merge);
    addTearDown(server.close);
    final phone = await Phone.open(
      server,
      formats: syncBodyFormats,
      schema: schemaRegistryAt(10),
    );
    addTearDown(phone.close);
    final bundle = syntheticCatalogBundle();
    final curl = await seedCatalogExercise(
      phone.store,
      bundle,
      SyntheticVariant.curl,
    );
    final row = await seedCustomExercise(phone.store, bundle, 'Synthetic row');
    final day = await catalogDay(phone.store, 'Synthetic day', curl);
    await catalogDay(
      phone.store,
      'Synthetic copy',
      curl,
      cloneId: day,
      cloneRevision: 1,
    );
    for (var week = 0; week < 52; week++) {
      final monday = DateTime(2025, 12, 1 + 7 * week);
      await finishCatalogWorkout(phone.store, 'week-$week', monday, [
        (curl, '20', '10', true),
        (curl, '${40 + week * 0.5}', '8', false),
        (curl, '${42.5 + week * 0.5}', '6', false),
        (row, '30', '12', false),
      ]);
    }
    final sessions = SessionRepository.local(phone.store);
    await sessions.deleteSession('week-3', observedRevision: 1);

    final first = await phone.synced();
    expect(first.sent, greaterThan(52));
    expect((await phone.synced()).sent, 0);
    Future<Map<String, String>> digests() async {
      final CoveredState state = proof.beforeSupersets(
        await proof.coveredOf(phone.store),
      );
      return {
        for (final table in preservedTablesAt(10))
          if (table != 'schema_migrations') table: state.tableDigest(table),
      };
    }

    Future<String> export() async => utf8.decode(
      exportBytes(
        (await phone.store.readTransaction(
          (tx) => buildHistoryExport(
            tx,
            from: '2025-01-01',
            to: '2027-01-01',
            exportedAt: '2026-12-22T09:00:00.000Z',
          ),
        ))!,
      ),
    );
    final before = (await digests(), await recordBodies(phone), await export());
    expect(before.$2, hasLength(greaterThan(52)));

    await phone.updateApp();

    expect(
      (await phone.store.get('PRAGMA user_version')).values.single,
      supersetsVersion,
    );
    for (final (table, columns) in const [
      ('day_template_items', ['superset_id', 'target_drops']),
      ('sets', ['superset_id']),
    ]) {
      final rows = await phone.store.getAll('SELECT * FROM $table');
      expect(rows, isNotEmpty);
      for (final row in rows) {
        for (final column in columns) {
          expect(row, containsPair(column, null));
        }
      }
    }
    final after = (await digests(), await recordBodies(phone), await export());
    expect(after.$1, before.$1);
    expect(after.$2, before.$2);
    expect(after.$3, before.$3);
    final cycle = await phone.synced(fullCheck: true);
    expect((cycle.sent, cycle.downloaded, cycle.keptAside), (0, 0, 0));
  }, timeout: const Timeout(Duration(minutes: 3)));
}
