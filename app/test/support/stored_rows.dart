import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:alkion/domain/evidence.dart';
import 'package:alkion/domain/local_action.dart';
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/store/local_store.dart';

/// The stored-record kind of each table in a synthetic data map.
const storedKinds = {
  'exercises': RecordKind.exercise,
  'day_templates': RecordKind.trainingDay,
  'day_template_items': RecordKind.trainingSlot,
  'sessions': RecordKind.workout,
  'sets': RecordKind.workoutSet,
  'bodyweight_logs': RecordKind.bodyweight,
  'muscle_targets': RecordKind.muscleTarget,
};

/// Synthetic fixture bytes under `test/fixtures/alkion/`, read exactly.
Uint8List fixture(String name) =>
    File('test/fixtures/alkion/$name').readAsBytesSync();

/// The `data` map of a synthetic JSON document under `test/fixtures/alkion/`.
Map<String, Object?> fixtureData(String name) => dataOf(fixture(name));

/// The `data` map of synthetic JSON [bytes] shaped `{"data": {table: rows}}`.
Map<String, Object?> dataOf(Uint8List bytes) =>
    ((jsonDecode(utf8.decode(bytes)) as Map)['data'] as Map)
        .cast<String, Object?>();

/// Writes synthetic stored rows the way older builds held selected source
/// rows: a `sourceSelection` revision and its record, with no domain action
/// and no outbox entry. [data] maps table names to rows that carry an `id`;
/// unknown tables and fields a table does not have are skipped. The row ids
/// are the stored ids. Returns the stored ids per table.
///
/// It writes the rows as given, through `putRecord`, past the write refusal:
/// an exercise, plan slot or set without catalog bytes is planted as is, so
/// a test can show what a branch for such rows does. Pass
/// `catalogStoredRows(data)` (`catalog_rows.dart`) for rows a current
/// profile can hold.
Future<Map<String, List<String>>> seedStoredRows(
  LocalDatabase db,
  Map<String, Object?> data,
) => db.writeTransaction((tx) async {
  final stored = <String, List<String>>{};
  for (final MapEntry(key: table, value: rows) in data.entries) {
    final kind = storedKinds[table];
    if (kind == null) continue;
    final columns =
        {
          for (final row in await tx.getAll('PRAGMA table_info($table)'))
            row['name'] as String,
        }..removeAll(const {
          'profile_id',
          'id',
          'kind',
          'revision',
          'deleted',
          'source_revision_id',
        });
    for (final row in (rows as List).cast<Map>()) {
      final id = row['id'] as String;
      final fields = {
        for (final MapEntry(:key, :value) in row.entries)
          if (columns.contains(key)) key as String: value,
      };
      final ref = LocalRef(tx.profileId, kind, id);
      final revision = await tx.writeRevision(
        ref,
        localBytes(fields),
        layer: 'sourceSelection',
      );
      await tx.putRecord(ref, revision, fields);
      (stored[table] ??= []).add(id);
    }
  }
  return stored;
});

/// A disposable profile and its current-schema store.
final class StoreHarness {
  StoreHarness._(this.root, this.profile, this.store);
  final Directory root;
  final AlkionProfile profile;
  LocalStore store;

  static Future<StoreHarness> open([String prefix = 'store']) async {
    final root = await Directory.systemTemp.createTemp('alkion-$prefix-');
    final profile = await AlkionProfile.open(
      supportRoot: Directory('${root.path}/dev.animusstudio.alkion.dev'),
    );
    return StoreHarness._(root, profile, await _open(profile));
  }

  static Future<LocalStore> _open(AlkionProfile profile) =>
      LocalStore.open(profile: profile, expectedProfileId: profile.profileId);

  /// Closes, reopens twice independently and returns the second inventory
  /// after asserting both reopens observe identical complete inventories.
  Future<Map<String, Object?>> reopenTwice() async {
    await store.close();
    final first = await _open(profile);
    final a = await first.inventory();
    await first.close();
    store = await _open(profile);
    final b = await store.inventory();
    if (inventoryDigest(a) != inventoryDigest(b)) {
      throw StateError('Independent reopens differ');
    }
    return b;
  }

  Future<void> close() async {
    await store.close();
    if (root.path.startsWith(Directory.systemTemp.path)) {
      await root.delete(recursive: true);
    }
  }
}
