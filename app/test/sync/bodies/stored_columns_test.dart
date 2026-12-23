import 'package:alkion/data/muscle_target_repository.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/sync/bodies/all_formats.dart';
import 'package:alkion/sync/engine/body_format.dart';
import 'package:alkion/sync/engine/canonical_json.dart';
import 'package:alkion/sync/engine/sync_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../tool/sync_reference/reference_server.dart';
import '../../support/finished_catalog_workout.dart';
import '../../support/synthetic_catalog.dart';
import '../engine/engine_support.dart';
import 'measure_support.dart' show weigh;
import 'record_support.dart';

// Supersets and drop sets A20: every column of the tables the bodies are
// built from is in a body, or named here as staying on the phone. A new
// column fails until its body carries it or it is named. Synthetic data only.

/// What stays on the phone for every record: where an import took the row
/// from.
const _local = {'source_revision_id', 'evidence_bytes'};

/// Each table with the kind of record its rows belong to, the column that
/// names that record, and what else of it stays on the phone: this phone's
/// revision numbers and, where no record is a copy of another, ancestry.
const _tables = <(String, SyncLocalKind, String, Set<String>)>[
  ('exercises', SyncLocalKind.exercise, 'id', {'revision', 'ancestry_bytes'}),
  // Its revision is the label `binding.revision`.
  (
    'exercise_catalog_bindings',
    SyncLocalKind.exercise,
    'exercise_id',
    {'ancestry_bytes'},
  ),
  (
    'exercise_tracking_contexts',
    SyncLocalKind.exercise,
    'exercise_id',
    {'revision', 'ancestry_bytes'},
  ),
  ('day_templates', SyncLocalKind.trainingDay, 'id', {'revision'}),
  (
    'day_template_items',
    SyncLocalKind.trainingDay,
    'day_template_id',
    {'revision'},
  ),
  ('sessions', SyncLocalKind.workout, 'id', {'revision', 'ancestry_bytes'}),
  ('sets', SyncLocalKind.workout, 'session_id', {'revision', 'ancestry_bytes'}),
  // `user_id`: a body names no account.
  (
    'bodyweight_logs',
    SyncLocalKind.bodyweight,
    'id',
    {'revision', 'ancestry_bytes', 'user_id'},
  ),
  (
    'muscle_targets',
    SyncLocalKind.muscleTarget,
    'id',
    {'revision', 'ancestry_bytes', 'user_id'},
  ),
];

final class _Undo implements Exception {
  const _Undo();
}

void main() {
  test('A20 every stored column of a record that travels is in its body or '
      'named as local', () async {
    final server = await ReferenceServer.start(policy: SyncPolicy.merge);
    addTearDown(server.close);
    final phone = await Phone.open(server, formats: syncBodyFormats);
    addTearDown(phone.close);
    final store = phone.store;
    final curl = await seedCatalogExercise(
      store,
      syntheticCatalogBundle(),
      SyntheticVariant.curl,
    );
    final day = await catalogDay(store, 'Synthetic day', curl);
    final item = (await phone.rows('day_template_items')).single;
    final copy = await catalogDay(
      store,
      'Synthetic copy',
      curl,
      cloneId: day,
      cloneRevision: 1,
      itemId: item['id'] as String,
    );
    await finishCatalogWorkout(store, 'w', DateTime(2026, 12, 7), [
      (curl, '60', '8', false),
    ]);
    await weigh(store, '2026-12-07', '80');
    await MuscleTargetRepository.local(store).setTarget(
      muscle: 'synthetic-muscle',
      sets: 12,
      userId: 'local',
      existing: null,
    );

    /// What travels of the record [id]: null for nothing, and the refusal
    /// when a value cannot travel, which is no silent loss either.
    Future<String?> travels(
      SyncStorageReader sync,
      LocalTransaction tx,
      SyncLocalKind kind,
      String id,
    ) async {
      final SyncLocalBody? built;
      try {
        built = await phone.formats
            .firstWhere((f) => f.localKind == kind)
            .read(tx, sync, phone.engine.ids, id);
      } on Object catch (error) {
        return 'refused: $error';
      }
      return built == null
          ? null
          : '${built.wireId} ${built.deleted} ${canonicalJson(built.body)}';
    }

    // A column whose change does not show in what travels.
    final onPhone = <String, Set<String>>{};
    for (final (table, kind, owner, _) in _tables) {
      final columns = {
        for (final column in await store.getAll('PRAGMA table_info($table)'))
          column['name'] as String: column['type'] as String,
      };
      final row = table.startsWith('day_template')
          ? await store.get(
              'SELECT * FROM $table WHERE ${table == 'day_templates' ? 'id' : 'day_template_id'}=?',
              [copy],
            )
          : (await phone.rows(table)).single;
      final id = row[owner] as String;
      final silent = <String>{};
      // Whose row it is, and the one kind its table takes.
      columns
        ..remove('profile_id')
        ..remove('kind');
      for (final MapEntry(key: column, value: type) in columns.entries) {
        final value = row[column];
        final other = switch (type.split(' ').first.toUpperCase()) {
          'INTEGER' =>
            value is int
                ? (value == 1 && column.startsWith('is_') ? 0 : value + 1)
                : 1,
          'BLOB' => [123, 125],
          _ => value == '7' ? '8' : '7',
        };
        try {
          await phone.storage.transaction((sync, tx) async {
            await tx.execute('PRAGMA defer_foreign_keys=ON');
            final before = await travels(sync, tx, kind, id);
            expect(before, contains(' false {'), reason: table);
            await tx.execute(
              'UPDATE $table SET $column=? WHERE profile_id=? AND id=?',
              [other, tx.profileId, row['id']],
            );
            if (await travels(sync, tx, kind, id) == before) silent.add(column);
            throw const _Undo();
          });
        } on _Undo {
          // The row is as it was.
        }
      }
      onPhone[table] = silent;
    }
    expect(onPhone, {
      for (final (table, _, _, named) in _tables) table: {..._local, ...named},
    });
  });
}
