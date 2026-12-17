import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:alkion/domain/evidence.dart';
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/recovery/backup.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/store/schema.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../support/backup_proof.dart' as proof;
import '../../support/legacy_store_fixtures.dart';

// Catalog send follow-ups D4 (plan T4): backups the open-time legacy gate
// would refuse, built honestly. A clean catalog profile is written at
// schema 8 or 9 through the production repositories and backed up with the
// app's own backup code; each case then plants one row the gate refuses in
// a copy of that profile, with raw SQL, and backs the copy up the same way.
// Raw SQL because the data layer refuses an exercise, plan slot or set row
// without catalog bytes (`catalog_bytes_required`) and no app path writes the
// other markers; backup creation applies no gate, so the backup holds the row
// exactly as stored. Synthetic data in disposable directories only.

const _now = '2026-12-17T00:00:00Z';

Uint8List _bytes(Object? value) => localBytes(value);

/// One row the open-time gate refuses, written with raw SQL in [tx].
typedef LegacyPlant = Future<void> Function(LocalTransaction tx);

Future<String> _liveCatalogExercise(LocalTransaction tx) async =>
    (await tx.get(
          'SELECT id FROM exercises WHERE deleted=0 AND '
          'execution_definition_bytes IS NOT NULL ORDER BY id LIMIT 1',
        ))['id']
        as String;

/// A domain row and its revision, both raw. [kind] is the record kind's
/// stored name; [columns] are the row's own columns besides the key.
Future<void> _domainRow(
  LocalTransaction tx,
  String table,
  String kind,
  String id,
  Map<String, Object?> columns, {
  bool deleted = false,
}) async {
  await tx.execute(
    'INSERT INTO record_revisions VALUES(?,?,?,?,?,?,?,?,?,?,?)',
    [
      tx.profileId,
      kind,
      id,
      1,
      deleted ? 1 : 0,
      'sourceSelection',
      _bytes({...columns, 'deleted': deleted}),
      null,
      null,
      null,
      _now,
    ],
  );
  final row = <String, Object?>{
    'profile_id': tx.profileId,
    'id': id,
    'kind': kind,
    'revision': 1,
    'deleted': deleted ? 1 : 0,
    ...columns,
  };
  await tx.execute(
    'INSERT INTO $table(${row.keys.join(',')}) '
    'VALUES(${List.filled(row.length, '?').join(',')})',
    row.values.toList(),
  );
}

Future<void> _set(LocalTransaction tx, {bool deleted = false}) async =>
    _domainRow(tx, 'sets', 'workoutSet', 'legacy-set', {
      'session_id':
          (await tx.get(
                'SELECT id FROM sessions WHERE deleted=0 ORDER BY id LIMIT 1',
              ))['id']
              as String,
      'exercise_id': await _liveCatalogExercise(tx),
      'set_number': 99,
      'weight_kg': '60.0',
      'reps': 5,
      'rir': 2,
      'is_warmup': 0,
    }, deleted: deleted);

Future<void> _artifact(LocalTransaction tx) {
  final raw = utf8.encode('synthetic legacy source');
  return tx.execute('INSERT INTO source_artifacts VALUES(?,?,?,?,?,?,?,?,?)', [
    tx.profileId,
    'legacy-artifact',
    sha256.convert(raw).toString(),
    Uint8List.fromList(raw),
    'synthetic/1',
    'synthetic',
    'retained',
    null,
    _now,
  ]);
}

Future<void> _origin(LocalTransaction tx) =>
    tx.execute('INSERT INTO origin_mappings VALUES(?,?,?,?,?,?)', [
      tx.profileId,
      'synthetic',
      'exercises',
      'external-1',
      'exercise',
      'mapped-exercise',
    ]);

Future<void> _importGeneration(LocalTransaction tx) async {
  await _artifact(tx);
  await tx.execute('INSERT INTO import_generations VALUES(?,?,?,?,?,?,?)', [
    tx.profileId,
    'synthetic',
    'legacy-import',
    'legacy-artifact',
    'complete',
    1,
    _bytes({'synthetic': true}),
  ]);
}

/// A stored workflow state row, raw, at the profile's generation.
Future<void> _localState(
  LocalTransaction tx,
  String kind,
  String key,
  Uint8List payload,
) async {
  final generation =
      (await tx.get('SELECT generation FROM profile_state'))['generation']
          as int;
  await tx.execute(
    'INSERT INTO local_state VALUES(?,?,?,?,1,?,?,?) '
    'ON CONFLICT(profile_id,state_kind,state_key) DO UPDATE SET '
    'revision=revision+1,payload_bytes=excluded.payload_bytes,'
    'status=excluded.status,updated_at=excluded.updated_at',
    [tx.profileId, kind, key, generation, payload, 'active', _now],
  );
}

/// A draft with one catalog block, copied from a seeded finish recovery,
/// and one block without a selection.
Future<Map<String, Object?>> _draftWithUncatalogedBlock(
  LocalTransaction tx,
) async {
  final stored = (await tx.get(
    "SELECT payload_bytes FROM local_state WHERE state_kind='finishedRecovery' "
    'ORDER BY state_key LIMIT 1',
  ))['payload_bytes'];
  final recovery = jsonDecode(utf8.decode((stored as List).cast<int>())) as Map;
  final catalogBlock = ((recovery['draft'] as Map)['blocks'] as List).first;
  if (catalogBlock is! Map || catalogBlock['catalogSelection'] == null) {
    throw StateError('the seeded recovery block has no catalog selection');
  }
  return {
    'draftId': 'legacy-draft',
    'blocks': [
      catalogBlock,
      {'exerciseId': 'legacy-exercise', 'exerciseName': 'Synthetic legacy'},
    ],
  };
}

/// One case per marker query of the open-time gate (a row without catalog
/// data in each of the three tables, each other marker family, the stored
/// draft and finish recovery), plus a tombstoned row. A marker whose table
/// has a foreign key also writes the parent rows it cannot exist without;
/// those parents are markers themselves and have their own cases, as in the
/// gate's own tests.
final legacyBackupCases = <String, LegacyPlant>{
  'an exercise without catalog data': (tx) => _domainRow(
    tx,
    'exercises',
    'exercise',
    'legacy-exercise',
    {'name': 'Synthetic legacy', 'is_template': 0},
  ),
  'a plan slot without catalog data': (tx) async =>
      _domainRow(tx, 'day_template_items', 'trainingSlot', 'legacy-slot', {
        'day_template_id':
            (await tx.get(
                  'SELECT id FROM day_templates WHERE deleted=0 ORDER BY id '
                  'LIMIT 1',
                ))['id']
                as String,
        'exercise_id': await _liveCatalogExercise(tx),
        'position': 9,
        'target_working_sets': 3,
        'is_template': 0,
      }),
  'a set without catalog data': (tx) => _set(tx),
  'a tombstoned set without catalog data': (tx) => _set(tx, deleted: true),
  'a reps-compat/1 derived result': (tx) =>
      tx.execute('INSERT INTO derived_results VALUES(?,?,?,?,?,?,?,?)', [
        tx.profileId,
        'workout-set:legacy-set:1',
        'reps-compat/1',
        'legacy-local',
        _bytes(const []),
        _bytes({'is_top_set': 1, 'is_pr': 0}),
        _bytes(const {}),
        _now,
      ]),
  'a correction without a source revision': (tx) =>
      tx.execute('INSERT INTO corrections VALUES(?,?,?,?,?,?,?,?,?,?)', [
        tx.profileId,
        'legacy-correction',
        'exercise',
        'legacy-exercise',
        0,
        null,
        'synthetic',
        _bytes({'name': 'Corrected'}),
        'available',
        _now,
      ]),
  'a source artifact': _artifact,
  'an origin mapping': _origin,
  'a source revision': (tx) async {
    await _artifact(tx);
    await _origin(tx);
    await tx.execute(
      'INSERT INTO source_revisions VALUES(?,?,?,?,?,?,?,?,?,?,?)',
      [
        tx.profileId,
        'legacy-revision',
        'synthetic',
        'exercises',
        'external-1',
        'legacy-artifact',
        'synthetic-digest',
        _bytes({'name': 'Synthetic legacy'}),
        'synthetic/1',
        null,
        _now,
      ],
    );
  },
  'an import generation': _importGeneration,
  'an import journal entry': (tx) async {
    await _importGeneration(tx);
    await tx.execute('INSERT INTO import_journal VALUES(?,?,?,?,?,?)', [
      tx.profileId,
      'synthetic',
      'legacy-import',
      'entry-1',
      _bytes({'synthetic': true}),
      _now,
    ]);
  },
  'a correspondence row': (tx) async {
    await _origin(tx);
    await tx.execute(
      'INSERT INTO correspondence VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)',
      [
        tx.profileId,
        'synthetic',
        'exercises',
        'external-1',
        'legacy-correspondence',
        'synthetic-account',
        'synthetic-space',
        'synthetic-source',
        'definition',
        'synthetic-logical',
        null,
        'unresolved',
        _bytes({'synthetic': true}),
      ],
    );
  },
  'a stored draft with a block without a selection': (tx) async => _localState(
    tx,
    'draft',
    'active',
    _bytes(await _draftWithUncatalogedBlock(tx)),
  ),
  'a stored finish recovery with a block without a selection': (tx) async =>
      _localState(
        tx,
        'finishedRecovery',
        'legacy-workout',
        _bytes({
          'sessionId': 'legacy-workout',
          'sessionDate': '2026-11-27',
          'draft': await _draftWithUncatalogedBlock(tx),
        }),
      ),
};

/// Not a marker: a stored draft whose payload cannot be decoded is left to
/// the launch quarantine, at open as here.
Future<void> plantUndecodableDraft(LocalTransaction tx) => _localState(
  tx,
  'draft',
  'active',
  Uint8List.fromList(utf8.encode('{"draftId":"synthetic", "blocks": [')),
);

String caseSlug(String name) =>
    name.replaceAll(RegExp('[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-|-$'), '');

/// The registry a profile at [version] is written with.
SchemaRegistry registryAt(int version) => version == currentSchemaVersion
    ? remoteRecoverySchemaRegistry()
    : schemaRegistryAt(version);

Future<LocalStore> openAtVersion(Directory caseRoot, int version) async {
  final profile = await AlkionProfile.open(
    supportRoot: proof.supportRootOf(caseRoot),
  );
  return LocalStore.open(
    profile: profile,
    expectedProfileId: profile.profileId,
    schema: registryAt(version),
  );
}

/// Backups of one clean profile at [version], all written by [createBackup]:
/// the clean one, one per case of [legacyBackupCases] (the same profile
/// with that case's row planted), and one with an undecodable draft.
final class LegacyBackups {
  LegacyBackups(
    this.version,
    this.base,
    this.clean,
    this.cases,
    this.undecodable,
  );
  final int version;

  /// The clean profile's case root (closed), to copy for a target that is
  /// the same profile.
  final Directory base;
  final BackupReceipt clean;
  final Map<String, BackupReceipt> cases;
  final BackupReceipt undecodable;
  String get profileId => clean.verified.profileId;
}

Future<LegacyBackups> buildLegacyBackups(Directory temp, int version) async {
  final base = Directory(p.join(temp.path, 'v$version-base'));
  final store = await openAtVersion(base, version);
  late final BackupReceipt clean;
  try {
    await seedCleanCatalogProfile(store);
    clean = await createBackup(
      store,
      await Directory(p.join(temp.path, 'v$version-clean-backup')).create(),
    );
  } finally {
    await store.close();
  }
  Future<BackupReceipt> planted(String slug, LegacyPlant plant) async {
    final copy = Directory(p.join(temp.path, 'v$version-$slug'));
    await proof.copyTree(base, copy);
    final copied = await openAtVersion(copy, version);
    try {
      // Raw SQL: the write refusal blocks the normal path (see above).
      await copied.writeTransaction(plant);
      final receipt = await createBackup(
        copied,
        await Directory(p.join(temp.path, 'v$version-$slug-backup')).create(),
      );
      if (receipt.verified.userVersion != version ||
          receipt.verified.profileId != clean.verified.profileId) {
        throw StateError('$slug: backed up at the wrong version or profile');
      }
      return receipt;
    } finally {
      await copied.close();
    }
  }

  return LegacyBackups(version, base, clean, {
    for (final MapEntry(key: name, value: plant) in legacyBackupCases.entries)
      name: await planted(caseSlug(name), plant),
  }, await planted('undecodable-draft', plantUndecodableDraft));
}

/// Every entry under [directory], recursively, with its type, size and
/// SHA-256: "unchanged" then covers the store files and their sidecars,
/// locks, markers, staging and any preserved sibling. Empty when absent.
Map<String, String> treeListing(Directory directory) {
  if (!directory.existsSync()) return const {};
  final entries = directory.listSync(recursive: true, followLinks: false)
    ..sort((a, b) => a.path.compareTo(b.path));
  return {
    for (final entry in entries)
      p.relative(entry.path, from: directory.path): switch (entry) {
        File() =>
          'file ${entry.lengthSync()} '
              '${sha256.convert(entry.readAsBytesSync())}',
        Link() => 'link ${entry.targetSync()}',
        _ => 'directory',
      },
  };
}
