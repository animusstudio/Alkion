import 'dart:io';

import 'package:alkion/data/exercise_repository.dart' show catalogBytesRequired;
import 'package:alkion/store/local_store.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/catalog_rows.dart';
import '../support/screen_harness.dart';

/// The test fixture store applies the app's write refusal
/// (`requireCatalogBytes`): a raw seed row of an exercise, plan slot or set
/// without catalog bytes fails and publishes nothing, unless the test opts
/// out by name with [FixtureDatabase.plantWithoutCatalogBytes].
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late FixtureDatabase db;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('alkion-fixture-refusal');
    db = await FixtureDatabase.open(dir);
    await db.execute(
      'INSERT INTO sessions (id, date, split_label, duration_min) '
      'VALUES (?, ?, ?, ?)',
      ['w', '2026-10-01', 'Synthetic', 40],
    );
    await db.execute(
      'INSERT INTO day_templates (id, name, position, is_template) '
      'VALUES (?, ?, 0, 0)',
      ['day', 'Synthetic day'],
    );
    await db.execute(
      'INSERT INTO exercises (id, slug, name, is_template, '
      'execution_definition_bytes) VALUES (?, ?, ?, 0, ?)',
      ['custom', 'custom', 'Custom', syntheticDefinitionBytes('custom')],
    );
    await seedSyntheticContext(db, 'custom');
  });

  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  final rows = <(String, String, List<Object?>)>[
    (
      'exercises',
      'INSERT INTO exercises (id, slug, name, is_template) VALUES (?, ?, ?, 0)',
      ['plain', 'plain', 'Plain'],
    ),
    (
      'day_template_items',
      'INSERT INTO day_template_items (id, day_template_id, exercise_id, '
          'position, is_template) VALUES (?, ?, ?, 1, 0)',
      ['plain', 'day', 'custom'],
    ),
    (
      'sets',
      'INSERT INTO sets (id, session_id, exercise_id, set_number, weight_kg, '
          'reps, rir, is_warmup, is_top_set, is_pr) '
          "VALUES (?, ?, ?, 1, '50.00', 5, 1, 0, 0, 0)",
      ['plain', 'w', 'custom'],
    ),
  ];

  for (final (table, sql, args) in rows) {
    test(
      'a $table row without catalog bytes is refused and not stored',
      () async {
        final before = await db.store.inventory();
        await expectLater(
          db.execute(sql, args),
          throwsA(
            isA<StoreException>().having(
              (e) => e.category,
              'category',
              catalogBytesRequired,
            ),
          ),
        );
        expect(
          await db.getAll('SELECT id FROM $table WHERE id = ?', ['plain']),
          isEmpty,
        );
        expect(await db.store.inventory(), before);
      },
    );

    test('a $table row without catalog bytes is stored when the test opts '
        'out by name', () async {
      await db.plantWithoutCatalogBytes(
        'the fixture store refusal test plants it on purpose',
        sql,
        args,
      );
      expect(
        await db.getAll('SELECT id FROM $table WHERE id = ?', ['plain']),
        hasLength(1),
      );
    });
  }

  test('an update that drops a set\'s catalog bytes is refused', () async {
    final catalog = syntheticSetFields('custom', '50.00', '5');
    await db.execute(
      'INSERT INTO sets (id, session_id, exercise_id, set_number, weight_kg, '
      'reps, rir, is_warmup, is_top_set, is_pr, tracking_context_id, '
      "block_id, catalog_set_bytes) VALUES (?, ?, ?, 1, '50.00', 5, 1, 0, 0, "
      '0, ?, ?, ?)',
      [
        'typed',
        'w',
        'custom',
        catalog['tracking_context_id'],
        catalog['block_id'],
        catalog['catalog_set_bytes'],
      ],
    );
    await expectLater(
      db.execute('UPDATE sets SET catalog_set_bytes = NULL WHERE id = ?', [
        'typed',
      ]),
      throwsA(isA<StoreException>()),
    );
    expect(
      (await db.get('SELECT catalog_set_bytes FROM sets WHERE id = ?', [
        'typed',
      ]))['catalog_set_bytes'],
      isNotNull,
    );
  });

  test('the opt-out needs a reason', () async {
    expect(
      () => db.plantWithoutCatalogBytes(' ', rows.first.$2, rows.first.$3),
      throwsArgumentError,
    );
  });
}
