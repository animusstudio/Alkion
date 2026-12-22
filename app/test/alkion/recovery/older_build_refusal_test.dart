import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:alkion/data/catalog_execution_repository.dart'
    show catalogSelectionPinNamespace;
import 'package:alkion/domain/evidence.dart';
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/recovery/backup.dart';
import 'package:alkion/recovery/restore.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/store/schema.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../support/backup_proof.dart' as proof;
import '../../support/legacy_store_fixtures.dart';

// Storage footprint S9 (b, c): a build capped at schema 8 reads only version 1
// set evidence, so it must never reach the version 2 evidence of a schema-9
// profile. Its registry is the production chain cut at 8. It refuses a
// schema-9 snapshot as newer, in a version 2 container as in version 3, and
// refuses to open a schema-9 store as newer. Both refusals are the version
// gate, which reads `PRAGMA user_version` before any table row: no row, so no
// version 2 evidence, is read. Nothing is staged, left behind or changed.
// S9a, the schema-8 verifier at the baseline refusing a version 3 container
// with `backup_version_unsupported`, is a host check recorded in the plan.

Matcher _category(Object category) => throwsA(
  isA<StoreException>().having((e) => e.category, 'category', category),
);

/// The version 2 container of a version 3 backup's [verified] snapshot, as
/// the version 2 writer framed it: no compression fields, the snapshot bytes
/// as they are.
Uint8List _version2(VerifiedBackup verified) {
  final manifest = <String, Object?>{
    for (final entry in verified.manifest.entries)
      if (!const {
        'compression',
        'snapshot_bytes',
        'compressed_bytes',
      }.contains(entry.key))
        entry.key: entry.value,
    'version': 2,
    'tool': {
      ...verified.manifest['tool'] as Map,
      'writer': 'alkion-backup-writer/2',
    },
  };
  return Uint8List.fromList([
    ...utf8.encode('alkion-backup/2\n'),
    ...localBytes(manifest),
    10,
    ...verified.databaseBytes,
  ]);
}

/// Every stored set's evidence document: the clean catalog profile's sets,
/// written at schema 9, are all version 2, naming their selection by digest.
Future<List<Map<String, dynamic>>> _storedEvidence(LocalStore store) async => [
  for (final row in await store.getAll(
    'SELECT catalog_set_bytes FROM sets WHERE catalog_set_bytes IS NOT NULL '
    'ORDER BY id, revision',
  ))
    jsonDecode(utf8.decode(row['catalog_set_bytes'] as List<int>))
        as Map<String, dynamic>,
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('alkion-older-build-');
  });
  tearDown(() => temp.delete(recursive: true));

  final eight = schemaRegistryAt(8);

  test('the older-build registry is the production chain cut at 8', () {
    expect(eight.latestVersion, 8);
    // The newer store below is held at 9 (the first schema after 8), not at
    // the current version.
    expect(currentSchemaVersion, greaterThan(8));
    expect(
      [for (final m in eight.migrations) (m.version, m.digest)],
      [
        for (final m in remoteRecoverySchemaRegistry().migrations.take(8))
          (m.version, m.digest),
      ],
    );
  });

  /// A schema-9 profile under [name] written by the production writers: its
  /// sets hold version 2 evidence over selection pins. Returns the case root,
  /// the store path, what was seeded, its read-back and its backup receipt.
  Future<
    (
      Directory,
      String,
      CleanCatalogProfile,
      Map<String, Object?>,
      BackupReceipt,
    )
  >
  schema9(String name) async {
    final root = await Directory(p.join(temp.path, name)).create();
    final store = await proof.openStore(root, schema: schemaRegistryAt(9));
    try {
      final seeded = await seedCleanCatalogProfile(store);
      expect((await store.get('PRAGMA user_version')).values.single, 9);
      final evidence = await _storedEvidence(store);
      expect(evidence, isNotEmpty);
      for (final document in evidence) {
        expect(document['format'], 'alkion-catalog-set');
        expect(document['version'], 2);
        expect(document, contains('selectionDigest'));
        expect(document, isNot(contains('selection')));
      }
      expect(
        await store.getAll('SELECT 1 FROM catalog_pins WHERE namespace=?', [
          catalogSelectionPinNamespace,
        ]),
        isNotEmpty,
      );
      final readBack = await catalogReadBack(store, seeded);
      final receipt = await createBackup(
        store,
        await Directory(p.join(temp.path, '$name-backups')).create(),
      );
      expect(receipt.verified.userVersion, 9);
      return (root, store.path, seeded, readBack, receipt);
    } finally {
      await store.close();
    }
  }

  test(
    'S9b: a schema-9 snapshot is refused as backup_newer_schema by a '
    'schema-8 registry, in a version 2 container as in version 3, before '
    'any row is read: no inspection copy, staging or target profile is left',
    () async {
      final (_, _, _, _, receipt) = await schema9('backup');
      final v3 = File(receipt.path);
      final v2 = await File(
        p.join(temp.path, 'schema9-v2$backupExtension'),
      ).writeAsBytes(_version2(receipt.verified), flush: true);
      for (final (name, file, version) in [('v2', v2, 2), ('v3', v3, 3)]) {
        // The container itself is intact: this build reads it and its
        // snapshot as schema 9.
        final current = await verifyBackupFile(file, workDirectory: temp);
        expect(current.manifest['version'], version, reason: name);
        expect(current.userVersion, 9, reason: name);
        expect(current.databaseBytes, receipt.verified.databaseBytes);

        final work = await Directory(p.join(temp.path, '$name-work')).create();
        await expectLater(
          verifyBackupFile(file, schema: eight, workDirectory: work),
          _category('backup_newer_schema'),
        );
        await expectLater(
          verifyBackupFile(
            file,
            schema: eight,
            workDirectory: work,
            restorableOnly: false,
          ),
          _category('backup_newer_schema'),
        );
        expect(work.listSync(), isEmpty, reason: name);

        final target = proof.supportRootOf(
          await Directory(p.join(temp.path, '$name-target')).create(),
        );
        await expectLater(
          RestoreService(
            target,
            schema: eight,
            workDirectory: work,
          ).restore(file),
          _category('backup_newer_schema'),
        );
        expect(target.existsSync(), isFalse, reason: name);
        expect(work.listSync(), isEmpty, reason: name);
      }
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'S9b: restoring a schema-9 backup over a schema-8 build\'s existing '
    'profile is refused as backup_newer_schema, and that profile is unchanged',
    () async {
      final (_, _, _, _, receipt) = await schema9('replace-source');
      final root = await Directory(p.join(temp.path, 'replace')).create();
      final profile = await AlkionProfile.open(
        supportRoot: proof.supportRootOf(root),
      );
      final store = await LocalStore.open(
        profile: profile,
        expectedProfileId: profile.profileId,
        schema: eight,
      );
      final String path;
      try {
        await proof.seedBeforeBackup(store);
        expect((await store.get('PRAGMA user_version')).values.single, 8);
        path = store.path;
      } finally {
        await store.close();
      }
      final before = storeArtifacts(path);
      final directory = await proof.profileDirectoryOf(root);
      final tree = Directory(directory)
          .listSync(recursive: true)
          .map((e) => p.relative(e.path, from: directory))
          .toSet();
      final work = await Directory(p.join(temp.path, 'replace-work')).create();
      for (final file in [
        File(receipt.path),
        await File(
          p.join(temp.path, 'replace-v2$backupExtension'),
        ).writeAsBytes(_version2(receipt.verified), flush: true),
      ]) {
        await expectLater(
          RestoreService(
            proof.supportRootOf(root),
            schema: eight,
            workDirectory: work,
          ).restore(file),
          _category('backup_newer_schema'),
        );
        expect(storeArtifacts(path), before);
        expect(
          Directory(directory)
              .listSync(recursive: true)
              .map((e) => p.relative(e.path, from: directory))
              .toSet(),
          tree,
        );
        expect(work.listSync(), isEmpty);
      }
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test('S9c: opening a schema-9 store with a schema-8 registry is refused as '
      'newer_schema_preserved, every time, and leaves the store byte for byte; '
      'this build then opens it and reads it the same', () async {
    final (root, path, seeded, readBack, _) = await schema9('store');
    final profile = (await AlkionProfile.existing(
      supportRoot: proof.supportRootOf(root),
    ))!;
    final before = storeArtifacts(path);
    for (var attempt = 0; attempt < 2; attempt++) {
      await expectLater(
        LocalStore.open(
          profile: profile,
          expectedProfileId: profile.profileId,
          schema: eight,
        ),
        _category('newer_schema_preserved'),
      );
      expect(storeArtifacts(path), before, reason: 'attempt $attempt');
    }
    final store = await LocalStore.open(
      profile: profile,
      expectedProfileId: profile.profileId,
      schema: remoteRecoverySchemaRegistry(),
    );
    try {
      expect(
        (await store.get('PRAGMA user_version')).values.single,
        currentSchemaVersion,
      );
      expect((await _storedEvidence(store)).map((d) => d['version']).toSet(), {
        2,
      });
      expect(await catalogReadBack(store, seeded), readBack);
    } finally {
      await store.close();
    }
  }, timeout: const Timeout(Duration(minutes: 2)));
}
