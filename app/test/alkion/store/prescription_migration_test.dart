import 'dart:io';

import 'package:alkion/data/day_template_repository.dart';
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/store/schema.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/stored_rows.dart';

Future<LocalStore> open(AlkionProfile profile, SchemaRegistry registry) =>
    LocalStore.open(
      profile: profile,
      expectedProfileId: profile.profileId,
      schema: registry,
    );
Future<AlkionProfile> profileAt(Directory root, String name) =>
    AlkionProfile.open(
      supportRoot: Directory('${root.path}/$name/dev.animusstudio.alkion.dev'),
    );

/// The rich synthetic rows a pre-catalog profile can hold and still open:
/// below version 5 every definition, slot and set is a legacy-profile marker
/// (spec D1), so only days, workouts, bodyweight and targets remain.
Map<String, Object?> _withoutLegacyMarkers() => {
  for (final entry in fixtureData('full-rich-synthetic-v1.json').entries)
    if (!const {'exercises', 'day_template_items', 'sets'}.contains(entry.key))
      entry.key: entry.value,
};

void main() {
  late Directory root;
  setUp(() async {
    root = await Directory.systemTemp.createTemp(
      'alkion-prescription-migration-',
    );
  });
  tearDown(() async {
    await root.delete(recursive: true);
  });

  for (final version in [1, 3]) {
    test(
      'populated v$version advances to v4 twice without rewriting immutable evidence',
      () async {
        final profile = await profileAt(root, 'v$version');
        var store = await open(
          profile,
          version == 1 ? SchemaRegistry() : workflowSchemaRegistry(),
        );
        try {
          await seedStoredRows(store, _withoutLegacyMarkers());
          final before = await store.inventory();
          for (var pass = 0; pass < 2; pass++) {
            await store.close();
            store = await open(profile, prescriptionSchemaRegistry());
            expect((await store.get('PRAGMA user_version')).values.single, 4);
            final actual = await store.getAll(
              'SELECT sql FROM sqlite_master WHERE sql IS NOT NULL',
            );
            expect(
              schemaSqlDigest(actual.map((r) => r['sql'] as String)),
              prescriptionSchemaRegistry().at(4).expectedSchemaDigest,
            );
            final after = await store.inventory();
            for (final table in before.keys.where(
              (t) => t != 'schema_migrations',
            )) {
              if (table == 'day_templates' || table == 'day_template_items') {
                final oldRows = (before[table] as List).cast<Map>();
                final newRows = (after[table] as List).cast<Map>();
                expect([
                  for (final row in newRows)
                    Map.of(row)..remove(
                      table == 'day_templates' ? 'is_active' : 'rir_policy',
                    ),
                ], oldRows);
              } else {
                expect(after[table], before[table], reason: table);
              }
            }
            final day = (await DayTemplateRepository.local(
              store,
            ).allDays()).single;
            expect(day.active, isTrue);
            expect(day.slots, isEmpty);
            final oldMigrations = (before['schema_migrations'] as List);
            expect(
              (after['schema_migrations'] as List)
                  .take(oldMigrations.length)
                  .toList(),
              oldMigrations,
            );
          }
        } finally {
          await store.close();
        }
      },
    );
  }

  test(
    'failed v4 shape and deferred COMMIT roll back ALTERs, version and all evidence',
    () async {
      final profile = await profileAt(root, 'rollback');
      var store = await open(profile, workflowSchemaRegistry());
      try {
        await seedStoredRows(store, _withoutLegacyMarkers());
        final before = await store.inventory();
        for (final commitFailure in [false, true]) {
          await store.close();
          final migration = prescriptionSchemaRegistry().at(4);
          final bad = SchemaRegistry(
            forward: [
              ...workflowSchemaRegistry().migrations.skip(1),
              ForwardMigration(
                version: 4,
                statements: [
                  ...migration.statements,
                  if (commitFailure)
                    "INSERT INTO operation_dependencies VALUES('${profile.profileId}','workouts','missing-owner','missing-dependency')",
                ],
                expectedSchemaDigest: commitFailure
                    ? migration.expectedSchemaDigest
                    : List.filled(64, '0').join(),
              ),
            ],
          );
          await expectLater(open(profile, bad), throwsA(anything));
          store = await open(profile, workflowSchemaRegistry());
          expect(await store.inventory(), before);
          expect((await store.get('PRAGMA user_version')).values.single, 3);
        }
        await store.close();
        store = await open(profile, prescriptionSchemaRegistry());
        expect((await store.get('PRAGMA user_version')).values.single, 4);
      } finally {
        await store.close();
      }
    },
  );

  test('newer/unknown store admission preserves original main bytes', () async {
    final profile = await profileAt(root, 'unknown');
    final store = await open(profile, prescriptionSchemaRegistry());
    await store.writeTransaction((tx) => tx.execute('PRAGMA user_version=99'));
    final path = store.path;
    await store.close();
    final before = await File(path).readAsBytes();
    await expectLater(
      open(profile, prescriptionSchemaRegistry()),
      throwsA(
        isA<StoreException>().having(
          (e) => e.category,
          'category',
          'newer_schema_preserved',
        ),
      ),
    );
    expect(await File(path).readAsBytes(), before);
  });
}
