import 'dart:io';

import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/store/schema.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/legacy_store_fixtures.dart';

// Storage footprint D8: version 9 marks compact set evidence. Its migration
// runs no statement, so the schema keeps version 8's shape and only the
// migration history grows.

void main() {
  test('D8: migration 9 has no statements and keeps the version-8 shape '
      'digest, on top of the unchanged chain', () {
    final registry = storageFootprintSchemaRegistry();
    final eight = compatViewRemovalSchemaRegistry();
    expect(storageFootprintVersion, 9);
    expect(registry.latestVersion, storageFootprintVersion);
    // Migration 9 stays frozen under version 10 (sync engine), whose
    // registry extends this chain.
    expect(remoteRecoverySchemaRegistry().at(9).digest, registry.at(9).digest);
    final nine = registry.at(storageFootprintVersion);
    expect(nine.statements, isEmpty);
    expect(nine.expectedSchemaDigest, eight.at(8).expectedSchemaDigest);
    expect(nine.digest, isNot(eight.at(8).digest));
    expect(
      [
        for (final m in registry.migrations.take(8))
          (m.version, m.digest, m.expectedSchemaDigest),
      ],
      [
        for (final m in eight.migrations)
          (m.version, m.digest, m.expectedSchemaDigest),
      ],
    );
  });

  late Directory root;
  late AlkionProfile profile;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('alkion-storage-footprint-');
    profile = await AlkionProfile.open(
      supportRoot: Directory('${root.path}/dev.animusstudio.alkion.dev'),
    );
  });
  tearDown(() => root.delete(recursive: true));

  Future<T> using<T>(
    SchemaRegistry schema,
    Future<T> Function(LocalStore store) body,
  ) async {
    final store = await LocalStore.open(
      profile: profile,
      expectedProfileId: profile.profileId,
      schema: schema,
    );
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
      'SELECT sql FROM sqlite_master WHERE sql IS NOT NULL ORDER BY name',
    ))
      row['sql'] as String,
  ];

  Map<String, String> withoutHistory(Map<String, String> digests) =>
      {...digests}..remove('schema_migrations');

  test('D8: a version-8 catalog profile opens at 9 with exactly one more '
      'schema_migrations row and every table and the schema unchanged; '
      'reopening adds none', () async {
    final (history, sql, tables, readBack, seeded) = await using(
      compatViewRemovalSchemaRegistry(),
      (store) async {
        final seeded = await seedCleanCatalogProfile(store);
        expect(await version(store), 8);
        return (
          await migrationHistory(store),
          await schemaSql(store),
          await coveredTableDigests(store),
          await catalogReadBack(store, seeded),
          seeded,
        );
      },
    );
    expect(history, hasLength(8));
    final registry = storageFootprintSchemaRegistry();
    final migrated = await using(registry, (store) async {
      expect(await version(store), 9);
      expect(await migrationHistory(store), [
        ...history,
        (9, registry.at(9).digest),
      ]);
      expect(await schemaSql(store), sql);
      expect(
        schemaSqlDigest(await schemaSql(store)),
        registry.at(9).expectedSchemaDigest,
      );
      final after = await coveredTableDigests(store);
      expect(withoutHistory(after), withoutHistory(tables));
      expect(await catalogReadBack(store, seeded), readBack);
      return after;
    });
    await using(registry, (store) async {
      expect(await version(store), 9);
      expect(await migrationHistory(store), hasLength(9));
      expect(await coveredTableDigests(store), migrated);
    });
  });

  test('D8: a new profile is created at 9 with the migrated profile\'s '
      'shape', () async {
    await using(storageFootprintSchemaRegistry(), (store) async {
      final registry = storageFootprintSchemaRegistry();
      expect(await version(store), 9);
      expect(await migrationHistory(store), [
        for (final m in registry.migrations) (m.version, m.digest),
      ]);
      expect(
        schemaSqlDigest(await schemaSql(store)),
        compatViewRemovalSchemaRegistry().at(8).expectedSchemaDigest,
      );
    });
  });
}
