import 'dart:io';

import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/store/schema.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/legacy_store_fixtures.dart';

Matcher _refused(String category) => throwsA(
  isA<StoreException>().having((e) => e.category, 'category', category),
);

/// The tables a version-7 profile already has; migration 8 adds none.
Map<String, String> _withoutHistory(Map<String, String> digests) =>
    {...digests}..remove('schema_migrations');

void main() {
  test('migration 5–8 digests and the version-8 schema digest are pinned', () {
    const expected = {
      5: (
        'c97446bd202674b86cf40317a90de2d276938a649ae646ed82bee1fdb203f7e8',
        '23d5a47e2b24649b11e4e1df7b47460ff219798f2fb32c9a925b4df262fffe38',
      ),
      6: (
        'b4fbedd58d42fd059c419102b172057810f97375b726ba64d45671a500b0aa42',
        '56239232f2e356262d716d62368041e9ee1f80e38191e3a4cb934f7809c0ece5',
      ),
      7: (
        '703cfdbcfe109132c7a7e2af0d7840a83a5ac2c9a90cf5e1dd1d7528203e59af',
        '196ba43823100a4eecbf9118808762baac354ff79bd34ddefec6266628c9b5ab',
      ),
      8: (
        '375b25e0ecd1a87b026cc63b1fed4d693e599ae4731eacc65bb2abed7b40e9ef',
        'b29c447d8e6c00ce3f2e50b71c4d276b227aa6c8a679c83f8c107f277f6ed52a',
      ),
    };
    // Migration 8 stays frozen under version 9 (storage footprint), whose
    // registry extends this chain.
    final registry = compatViewRemovalSchemaRegistry();
    expect(registry.latestVersion, compatViewRemovalVersion);
    expect(attachmentReleaseSchemaRegistry().latestVersion, 7);
    for (final MapEntry(key: version, value: (digest, shape))
        in expected.entries) {
      expect(registry.at(version).digest, digest, reason: 'v$version');
      expect(registry.at(version).expectedSchemaDigest, shape);
    }
    // Migration 8 drops migration 3's three views and nothing else.
    expect(registry.at(8).statements, hasLength(3));
    expect(
      registry.at(8).statements.every((s) => s.startsWith('DROP VIEW ')),
      isTrue,
    );
    expect(
      registry
          .at(3)
          .statements
          .where((s) => s.startsWith('CREATE VIEW '))
          .map((s) => s.split(' ')[2]),
      registry.at(8).statements.map((s) => s.split(' ')[2]),
    );
  });

  late Directory root;
  late AlkionProfile profile;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('alkion-compat-view-');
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
    // This file qualifies migration 8 itself: by default, the chain ending
    // at 8. The production registry adds the statement-free version 9.
    schema: schema ?? compatViewRemovalSchemaRegistry(),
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

  /// A clean version-7 catalog profile: its seed, covered table digests,
  /// migration history and repository read-back, taken before it closes.
  Future<
    (
      CleanCatalogProfile,
      Map<String, String>,
      List<(int, String)>,
      Map<String, Object?>,
    )
  >
  cleanV7() => using(open(schema: attachmentReleaseSchemaRegistry()), (
    store,
  ) async {
    final seeded = await seedCleanCatalogProfile(store);
    // The fixture really holds what S1 names.
    for (final (sql, count) in [
      ('SELECT * FROM exercises WHERE deleted=1', 1),
      ('SELECT * FROM sessions WHERE deleted=1', 1),
      ('SELECT * FROM sessions WHERE deleted=0', 2),
      ('SELECT * FROM day_template_items', 1),
      ('SELECT * FROM exercise_catalog_bindings', 1),
    ]) {
      expect(await store.getAll(sql), hasLength(count), reason: sql);
    }
    expect(
      await store.getAll(
        "SELECT * FROM derived_results WHERE profile_version='catalog-load/1'",
      ),
      isNotEmpty,
    );
    expect(await compatViews(store), hasLength(3));
    return (
      seeded,
      await coveredTableDigests(store),
      await migrationHistory(store),
      await catalogReadBack(store, seeded),
    );
  });

  /// Version 7, the same history and every table's digest unchanged.
  Future<void> expectStillV7(
    Map<String, String> digests,
    List<(int, String)> history,
  ) => using(open(schema: attachmentReleaseSchemaRegistry()), (store) async {
    expect(await version(store), 7);
    expect(await migrationHistory(store), history);
    expect(await coveredTableDigests(store), digests);
    expect(await compatViews(store), hasLength(3));
  });

  /// Version 8 with one history row per version, the views gone, the
  /// registry's version-8 shape, and every table but the history unchanged.
  Future<void> expectMigratedOnce(
    Map<String, String> digests,
    List<(int, String)> history,
  ) => using(open(), (store) async {
    final registry = compatViewRemovalSchemaRegistry();
    expect(await version(store), 8);
    expect(await migrationHistory(store), [
      ...history,
      (8, registry.at(8).digest),
    ]);
    expect(await compatViews(store), isEmpty);
    expect(
      schemaSqlDigest(
        (await store.getAll(
          'SELECT sql FROM sqlite_master WHERE sql IS NOT NULL',
        )).map((r) => r['sql'] as String),
      ),
      registry.at(8).expectedSchemaDigest,
    );
    expect(
      _withoutHistory(await coveredTableDigests(store)),
      _withoutHistory(digests),
    );
  });

  test('S1/S2: a clean v7 catalog profile migrates to 8 with every table '
      'and every read unchanged; reopening changes nothing', () async {
    final (seeded, digests, history, readBack) = await cleanV7();
    expect((readBack['history'] as List), hasLength(2));
    expect((readBack['sets'] as Map)['catalog-w1'], hasLength(4));
    expect((readBack['progress'] as Map)[seeded.catalog.exercise.id], [
      isNotEmpty,
      isNotEmpty,
    ]);
    expect(
      ((readBack['top'] as Map)[seeded.catalog.exercise.id] as List)[1],
      65.0,
    );
    await expectMigratedOnce(digests, history);
    final migrated = await using(open(), (store) async {
      expect(await catalogReadBack(store, seeded), readBack);
      return coveredTableDigests(store);
    });
    await using(open(), (store) async {
      expect(await coveredTableDigests(store), migrated);
      expect(await catalogReadBack(store, seeded), readBack);
    });
  });

  test('S2/D8: a new profile is created at 8 through the same chain, with '
      'the migrated profile\'s shape', () async {
    await using(open(), (store) async {
      final registry = compatViewRemovalSchemaRegistry();
      expect(await version(store), 8);
      expect(await migrationHistory(store), [
        for (final m in registry.migrations) (m.version, m.digest),
      ]);
      expect(await compatViews(store), isEmpty);
      expect(
        schemaSqlDigest(
          (await store.getAll(
            'SELECT sql FROM sqlite_master WHERE sql IS NOT NULL',
          )).map((r) => r['sql'] as String),
        ),
        registry.at(8).expectedSchemaDigest,
      );
    });
  });

  test('a clean v5 catalog profile runs 6, 7 and 8 in one transaction with '
      'its rows unchanged', () async {
    final (seeded, before, readBack) = await using(
      open(schema: catalogExecutionSchemaRegistry()),
      (store) async {
        final seeded = await seedCleanCatalogProfile(store);
        return (
          seeded,
          await coveredTableDigests(store),
          await catalogReadBack(store, seeded),
        );
      },
    );
    await using(open(), (store) async {
      expect(await version(store), 8);
      expect(await compatViews(store), isEmpty);
      final after = await coveredTableDigests(store);
      expect({
        for (final table in before.keys)
          if (table != 'schema_migrations') table: after[table],
      }, _withoutHistory(before));
      expect(await catalogReadBack(store, seeded), readBack);
    });
  });

  group('S5: an interrupted migration leaves version 7', () {
    for (final phase in [
      'migration-8-begin',
      'migration-8-statement-0',
      'migration-8-statement-1',
      'migration-8-statement-2',
      'migration-8-rows',
      'migrations-before-commit',
    ]) {
      test('fault at $phase; the next open migrates once', () async {
        final (_, digests, history, _) = await cleanV7();
        await expectLater(
          open(
            checkpoint: (reached, tx) async {
              if (reached == phase) throw StateError('injected at $phase');
            },
          ),
          throwsA(isA<StateError>()),
        );
        await expectStillV7(digests, history);
        await expectMigratedOnce(digests, history);
      });
    }

    for (final cut in ['migration-8-statement-1', 'migrations-before-commit']) {
      test('process killed at $cut; the next open migrates once', () async {
        final (_, digests, history, _) = await cleanV7();
        final result = await Process.run(
          'make',
          [
            '--no-print-directory',
            '-C',
            Directory.current.path,
            if (Platform.environment['ALKION_TEST_DART'] case final dart?)
              'DART=$dart',
            r'--eval=compat-view-crash:;$(DART) run test/support/compat_view_removal_crash.dart "$$CV_ROOT" "$$CV_CUT"',
            'compat-view-crash',
          ],
          environment: {'CV_ROOT': profile.root.path, 'CV_CUT': cut},
        ).timeout(const Duration(seconds: 60));
        // make maps the fixture's intentional exit 86 to its own failure 2.
        expect(result.exitCode, 2, reason: result.stderr.toString());
        expect(result.stdout.toString(), contains('migration-cut:$cut'));
        await expectStillV7(digests, history);
        await expectMigratedOnce(digests, history);
      });
    }
  });

  test('S6: a row changed inside the migration transaction aborts it, back '
      'to 7', () async {
    final (_, digests, history, _) = await cleanV7();
    for (final (phase, sql) in [
      (
        'migration-8-statement-0',
        "UPDATE exercises SET name=name||' changed' WHERE deleted=0",
      ),
      (
        'migration-8-rows',
        "UPDATE local_state SET updated_at=updated_at||'+changed' WHERE state_kind='draft'",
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
      await expectStillV7(digests, history);
    }
    await expectMigratedOnce(digests, history);
  });

  test('D6: the in-transaction D1 recheck refuses a legacy row before any '
      'statement', () async {
    final (_, digests, history, _) = await cleanV7();
    await expectLater(
      open(
        checkpoint: (reached, tx) async {
          if (reached != 'migration-8-begin') return;
          await tx.execute(
            "INSERT INTO derived_results VALUES(?,'workout-set:x:1','reps-compat/1','legacy-local',x'',x'',x'','2026-11-30T00:00:00Z')",
            [profile.profileId],
          );
        },
      ),
      _refused(legacyProfilePreserved),
    );
    await expectStillV7(digests, history);
  });
}
