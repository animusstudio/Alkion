import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:alkion/domain/evidence.dart';
import 'package:alkion/domain/local_action.dart';
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/store/schema.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

import '../../support/legacy_store_fixtures.dart';

const _now = '2026-11-30T00:00:00Z';

Future<void> _domainRow(
  LocalTransaction tx,
  RecordKind kind,
  String id,
  Map<String, Object?> fields, {
  bool deleted = false,
}) async {
  final ref = LocalRef(tx.profileId, kind, id);
  final revision = await tx.writeRevision(
    ref,
    localBytes(fields),
    deleted: deleted,
    layer: 'sourceSelection',
  );
  await tx.putRecord(ref, revision, fields, deleted: deleted);
}

Future<void> _artifact(LocalTransaction tx) {
  final bytes = Uint8List.fromList(utf8.encode('synthetic legacy source'));
  return tx.putArtifact(
    id: 'legacy-artifact',
    bytes: bytes,
    digest: sha256.convert(bytes).toString(),
    parserVersion: 'synthetic/1',
    format: 'synthetic',
    disposition: 'retained',
  );
}

Future<void> _origin(LocalTransaction tx) => tx.mapOrigin(
  SourceOrigin(
    profileId: tx.profileId,
    namespace: 'synthetic',
    sourceKind: 'exercises',
    externalId: 'external-1',
  ),
  LocalRef(tx.profileId, RecordKind.exercise, 'mapped-exercise'),
);

Future<void> _importGeneration(LocalTransaction tx) async {
  await _artifact(tx);
  await tx.execute('INSERT INTO import_generations VALUES(?,?,?,?,?,?,?)', [
    tx.profileId,
    'synthetic',
    'legacy-import',
    'legacy-artifact',
    'complete',
    1,
    localBytes({'synthetic': true}),
  ]);
}

/// One writer per spec D1 marker. A marker whose table has an immediate
/// foreign key also writes the parent rows it cannot exist without; those
/// parents (source artifact, origin mapping, import generation) are D1
/// markers themselves and each has its own fixture alone.
final _markers = <String, Future<void> Function(LocalTransaction tx)>{
  'definition': (tx) => _domainRow(tx, RecordKind.exercise, 'legacy-exercise', {
    'name': 'Synthetic legacy',
  }),
  'tombstoned definition': (tx) => _domainRow(
    tx,
    RecordKind.exercise,
    'legacy-exercise',
    {'name': 'Synthetic legacy'},
    deleted: true,
  ),
  'set': (tx) => _domainRow(tx, RecordKind.workoutSet, 'legacy-set', {
    'set_number': 1,
    'weight_kg': '60.0',
    'reps': 5,
  }),
  'tombstoned set': (tx) => _domainRow(
    tx,
    RecordKind.workoutSet,
    'legacy-set',
    {'set_number': 1, 'weight_kg': '60.0', 'reps': 5},
    deleted: true,
  ),
  'slot': (tx) =>
      _domainRow(tx, RecordKind.trainingSlot, 'legacy-slot', {'position': 1}),
  'reps-compat/1 derived result': (tx) =>
      tx.execute('INSERT INTO derived_results VALUES(?,?,?,?,?,?,?,?)', [
        tx.profileId,
        'workout-set:legacy-set:1',
        'reps-compat/1',
        'legacy-local',
        localBytes(const []),
        localBytes({'is_top_set': 1, 'is_pr': 0}),
        localBytes(const {}),
        _now,
      ]),
  'correction without source revision': (tx) =>
      tx.execute('INSERT INTO corrections VALUES(?,?,?,?,?,?,?,?,?,?)', [
        tx.profileId,
        'legacy-correction',
        'exercise',
        'legacy-exercise',
        0,
        null,
        'synthetic',
        localBytes({'name': 'Corrected'}),
        'available',
        _now,
      ]),
  'source artifact': _artifact,
  'origin mapping': _origin,
  'source revision': (tx) async {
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
        localBytes({'name': 'Synthetic legacy'}),
        'synthetic/1',
        null,
        _now,
      ],
    );
  },
  'import generation': _importGeneration,
  'import journal entry': (tx) async {
    await _importGeneration(tx);
    await tx.execute('INSERT INTO import_journal VALUES(?,?,?,?,?,?)', [
      tx.profileId,
      'synthetic',
      'legacy-import',
      'entry-1',
      localBytes({'synthetic': true}),
      _now,
    ]);
  },
  'correspondence': (tx) async {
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
        localBytes({'synthetic': true}),
      ],
    );
  },
  'draft block without catalog selection': (tx) => tx.putLocalState(
    LocalStateKind.draft,
    'active',
    localBytes({
      'draftId': 'legacy-draft',
      'blocks': [
        {'exerciseId': 'legacy-exercise', 'exerciseName': 'Synthetic legacy'},
      ],
    }),
    expectedRevision: 0,
  ),
  'finished-recovery block without catalog selection': (tx) => tx.putLocalState(
    LocalStateKind.finishedRecovery,
    'last',
    localBytes({
      'sessionId': 'legacy-workout',
      'draft': {
        'draftId': 'legacy-draft',
        'blocks': [
          {'exerciseId': 'legacy-exercise'},
        ],
      },
    }),
    expectedRevision: 0,
  ),
};

/// Every version 1 to 8: below 5 (no catalog bytes columns), 5–7, and 8
/// itself. The gate judges every open, so a profile written legacy at 8 is
/// refused too.
const _versions = [1, 2, 3, 4, 5, 6, 7, 8];

/// Every table's rows through the producer connection itself, whatever the
/// stored version (a newer one may lack tables the registry would name).
String _rows(sqlite.Database db) => sha256
    .convert(
      utf8.encode(
        jsonEncode({
          for (final table in db.select(
            "SELECT name FROM sqlite_master WHERE type='table' ORDER BY name",
          ))
            table['name']: [
              for (final row in db.select(
                'SELECT * FROM "${table['name']}" ORDER BY rowid',
              ))
                [
                  for (final value in row.values)
                    value is List<int> ? {'blob': base64Encode(value)} : value,
                ],
            ],
        }),
      ),
    )
    .toString();

Matcher _refused(String category) => throwsA(
  isA<StoreException>().having((e) => e.category, 'category', category),
);

void main() {
  late Directory root;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('alkion-legacy-gate-');
  });
  tearDown(() => root.delete(recursive: true));

  Future<(AlkionProfile, String)> fixture(
    int version,
    Future<void> Function(LocalTransaction tx) marker,
  ) async {
    final profile = await AlkionProfile.open(
      supportRoot: Directory('${root.path}/dev.animusstudio.alkion.dev'),
    );
    final store = await LocalStore.open(
      profile: profile,
      expectedProfileId: profile.profileId,
      schema: schemaRegistryAt(version),
    );
    try {
      expect((await store.get('PRAGMA user_version')).values.single, version);
      await store.writeTransaction(marker);
    } finally {
      await store.close();
    }
    return (profile, store.path);
  }

  /// A live producer holds committed WAL frames, so the main file, WAL and
  /// SHM all exist while the gate inspects them; each refusal must leave all
  /// three byte-identical, and the rows unchanged.
  Future<void> expectRefused(
    AlkionProfile profile,
    String path,
    int version,
    String category,
  ) async {
    final producer = sqlite.sqlite3.open(path);
    try {
      producer
        ..execute('PRAGMA journal_mode=WAL')
        ..execute('PRAGMA wal_autocheckpoint=0')
        ..execute('PRAGMA user_version=${producer.userVersion}');
      expect(storeArtifacts(path).keys, containsAll(['', '-wal', '-shm']));
      final rows = _rows(producer);
      for (var attempt = 0; attempt < 2; attempt++) {
        final bytes = storeArtifacts(path);
        await expectLater(
          LocalStore.open(
            profile: profile,
            expectedProfileId: profile.profileId,
          ),
          _refused(category),
        );
        expect(storeArtifacts(path), bytes, reason: 'attempt $attempt');
        expect(_rows(producer), rows, reason: 'attempt $attempt');
      }
    } finally {
      producer.close();
    }
  }

  group('S3/S4: each D1 marker alone is refused', () {
    for (final version in _versions) {
      for (final MapEntry(key: name, value: write) in _markers.entries) {
        test('$name at version $version', () async {
          final (profile, path) = await fixture(version, write);
          await expectRefused(profile, path, version, legacyProfilePreserved);
          // The producer closed: the refusal holds on the main file alone.
          final bytes = storeArtifacts(path);
          await expectLater(
            LocalStore.open(
              profile: profile,
              expectedProfileId: profile.profileId,
              schema: schemaRegistryAt(version),
            ),
            _refused(legacyProfilePreserved),
          );
          expect(storeArtifacts(path), bytes);
        });
      }
    }
  });

  test(
    'an empty profile at every version is clean and migrates to 8',
    () async {
      for (final version in [1, 2, 3, 4, 5, 6, 7]) {
        final parent = await Directory('${root.path}/v$version').create();
        final profile = await AlkionProfile.open(
          supportRoot: Directory('${parent.path}/dev.animusstudio.alkion.dev'),
        );
        await (await LocalStore.open(
          profile: profile,
          expectedProfileId: profile.profileId,
          schema: schemaRegistryAt(version),
        )).close();
        final store = await LocalStore.open(
          profile: profile,
          expectedProfileId: profile.profileId,
        );
        try {
          expect(
            (await store.get('PRAGMA user_version')).values.single,
            currentSchemaVersion,
          );
          expect(
            (await store.getAll(
              'SELECT version FROM schema_migrations ORDER BY version',
            )).map((r) => r['version']),
            [for (var v = 1; v <= currentSchemaVersion; v++) v],
          );
        } finally {
          await store.close();
        }
      }
    },
  );

  group('S11: an existing preserved refusal wins over the legacy one', () {
    for (final (name, category, damage) in <(String, String, String)>[
      (
        'newer',
        'newer_schema_preserved',
        'PRAGMA user_version=${currentSchemaVersion + 1}',
      ),
      (
        'foreign',
        'foreign_profile',
        "UPDATE profile_state SET installation_id='foreign-installation'",
      ),
      (
        'corrupt',
        'corrupt_schema_preserved',
        "INSERT INTO sets(profile_id,id,kind,revision) SELECT profile_id,'orphan-set','workoutSet',1 FROM profile_state",
      ),
      (
        'unknown history',
        'unknown_schema_preserved',
        "INSERT INTO schema_migrations VALUES(99,'synthetic','$_now')",
      ),
      (
        'altered shape',
        'unknown_schema_preserved',
        'DROP TRIGGER operations_update_immutable',
      ),
    ]) {
      for (final version in const [4, 7]) {
        test('$name legacy profile at version $version', () async {
          final (profile, path) = await fixture(
            version,
            _markers['definition']!,
          );
          final native = sqlite.sqlite3.open(path);
          try {
            // Raw damage, outside the store: no triggers or FK enforcement.
            native
              ..execute('PRAGMA foreign_keys=OFF')
              ..execute(damage);
          } finally {
            native.close();
          }
          await expectRefused(profile, path, version, category);
        });
      }
    }
  });
}
