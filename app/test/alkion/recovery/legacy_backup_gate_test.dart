import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:alkion/data/bodyweight_repository.dart';
import 'package:alkion/domain/evidence.dart';
import 'package:alkion/identity/alkion_identity.dart';
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/main.dart';
import 'package:alkion/recovery/backup.dart';
import 'package:alkion/recovery/restore.dart';
import 'package:alkion/store/generation_selection.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/store/schema.dart';
import 'package:alkion/ui/alkion_recovery/legacy_profile_screen.dart';
import 'package:alkion/util/error_message.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as sqlite;

import '../../../tool/alkion_verify_backup.dart';
import '../../support/backup_proof.dart' as proof;
import '../../support/legacy_store_fixtures.dart';
import '../../support/recording_notification.dart';

// Spec D7 (plan T3): in-app verification and restore accept only snapshots at
// user_version 8 or newer and refuse older ones before any staging; the host
// receiving verifier still verifies 1 to 8; pending work an older build began
// from such a backup is never completed (S8, S12, S14).

Matcher _storeCategory(String category) => throwsA(
  isA<StoreException>().having((e) => e.category, 'category', category),
);

/// Every file under [directory] (and the directories themselves) with the
/// exact bytes, so "nothing changed" covers WAL, SHM, locks and markers.
Map<String, String> _tree(String directory) {
  if (!Directory(directory).existsSync()) return const {};
  return {
    for (final entry in Directory(directory).listSync(
      recursive: true,
      followLinks: false,
    )..sort((a, b) => a.path.compareTo(b.path)))
      p.relative(entry.path, from: directory): entry is File
          ? sha256.convert(entry.readAsBytesSync()).toString()
          : entry.runtimeType.toString(),
  };
}

final _artifactBytes = Uint8List.fromList(
  utf8.encode('synthetic legacy source export'),
);

/// A spec D1 marker: one retained source artifact.
Future<void> _sourceArtifact(LocalStore store) => store.writeTransaction(
  (tx) => tx.putArtifact(
    id: 'legacy-artifact',
    bytes: _artifactBytes,
    digest: sha256.convert(_artifactBytes).toString(),
    parserVersion: 'synthetic/1',
    format: 'synthetic',
    disposition: 'retained',
  ),
);

/// Exact evidence that is not a D1 marker at any version.
Future<void> _bodyweight(LocalStore store) async {
  final bodyweight = BodyweightRepository.local(store);
  await bodyweight.commitPrepared(
    bodyweight.prepareMeasurement(
      dateIso: '2026-10-13',
      kg: const DecimalEvidence(ValueState.valid, '80.125000000000000001'),
    ),
  );
}

String _slug(String name) => name.replaceAll(RegExp('[^a-z]+'), '-');

/// The pending restore [id] is abandoned once: [reason] is journaled in the
/// kept generation, which is writable again, and recorded in its marker.
Future<void> _expectAbandoned(
  String directory,
  String id,
  String reason,
  Directory scratch,
) async {
  expect(pendingRestoreIds(directory), isEmpty);
  final marker =
      jsonDecode(
            File(
              p.join(generationDirectory(directory, id), restoreAbandonedName),
            ).readAsStringSync(),
          )
          as Map;
  expect(marker['reason'], reason);
  final (kept, metadata) = await proof.rawGeneration(
    p.join(directory, generationDatabaseName),
    scratch,
  );
  expect(metadata['write_state'], 'writable');
  final journal = kept.tables['restore_journal']!
      .where((row) => row['restore_id'] == id)
      .single;
  expect(journal['entry_id'], 'abandoned');
  expect(
    jsonDecode(
      utf8.decode(
        base64.decode((journal['entry_bytes'] as Map)['blob_base64'] as String),
      ),
    )['decision'],
    reason,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('alkion-backup-gate-test-');
  });
  tearDown(() => temp.delete(recursive: true));

  Directory support(String name) => proof.supportRootOf(
    Directory(p.join(temp.path, name))..createSync(recursive: true),
  );

  Future<LocalStore> openAt(Directory supportRoot, int version) async {
    final profile = await AlkionProfile.open(supportRoot: supportRoot);
    return LocalStore.open(
      profile: profile,
      expectedProfileId: profile.profileId,
      schema: schemaRegistryAt(version),
    );
  }

  /// A backup of a fresh profile at [version], written by [seed] while the
  /// store is open (so a D1 marker can be backed up at any version).
  Future<BackupReceipt> backupAt(
    String name,
    int version,
    Future<void> Function(LocalStore store) seed,
  ) async {
    final store = await openAt(support(name), version);
    try {
      await seed(store);
      expect((await store.get('PRAGMA user_version')).values.single, version);
      return await createBackup(
        store,
        await Directory(p.join(temp.path, '$name-backups')).create(),
      );
    } finally {
      await store.close();
    }
  }

  Future<Map<String, Object?>> hostVerify(String backup, String name) =>
      verifyReceivedBackup(
        input: backup,
        output: p.join(temp.path, 'received-$name'),
      );

  test('the refusal code maps to the plain "can\'t be restored here" '
      'message bucket', () {
    expect(restorableUserVersion, compatViewRemovalVersion);
    expect(
      errorBucket(const StoreException(backupTooOld)),
      ErrorBucket.foreignBackup,
    );
    expect(restorableSince(remoteRecoverySchemaRegistry()), 8);
    expect(restorableSince(attachmentReleaseSchemaRegistry()), 1);
  });

  test('S8: a version-8 backup verifies in-app and restores; the restored '
      'profile reads back the same', () async {
    // Written at 8 exactly: the current build writes 9 (storage footprint).
    final source = await openAt(support('v8'), compatViewRemovalVersion);
    late final CleanCatalogProfile seeded;
    late final Map<String, Object?> readBack;
    late final BackupReceipt receipt;
    try {
      seeded = await seedCleanCatalogProfile(source);
      readBack = await catalogReadBack(source, seeded);
      receipt = await createBackup(
        source,
        await Directory(p.join(temp.path, 'v8-backups')).create(),
      );
    } finally {
      await source.close();
    }
    final verified = await verifyBackupFile(
      File(receipt.path),
      workDirectory: temp,
    );
    expect(verified.userVersion, 8);
    expect(verified.restorableHere, isTrue);
    final target = support('v8-target');
    final outcome = await RestoreService(
      target,
      workDirectory: temp,
    ).restore(File(receipt.path));
    expect(outcome.mode, RestoreMode.fresh);
    // Read back at 8, so the restored history is the backup's; opening at
    // the current version adds only the statement-free migration 9.
    final restored = await openAt(target, compatViewRemovalVersion);
    try {
      expect(await catalogReadBack(restored, seeded), readBack);
      expect(
        proof.restoreViolations(
          backup: verified.facts.state,
          previous: null,
          restored: await proof.coveredOf(restored),
          intent: outcome.intent,
        ),
        isEmpty,
      );
    } finally {
      await restored.close();
    }
  }, timeout: const Timeout(Duration(minutes: 2)));

  test(
    'S8: a version-7 backup, clean or legacy, is refused in-app before any '
    'staging; frame 1 still reads and unknown versions stay refused',
    () async {
      for (final kind in ['clean', 'legacy']) {
        final receipt = await backupAt('v7-$kind', 7, (store) async {
          await seedCleanCatalogProfile(store);
          if (kind == 'legacy') await _sourceArtifact(store);
        });
        final backup = File(receipt.path);
        final backupBytes = backup.readAsBytesSync();
        // Refused once the container is checked, before an inspection copy:
        // the work directory's parent does not exist, so any copy would fail
        // differently.
        final absent = Directory(p.join(temp.path, 'absent', 'work'));
        await expectLater(
          verifyBackupFile(backup, workDirectory: absent),
          _storeCategory(backupTooOld),
        );
        expect(Directory(absent.parent.path).existsSync(), isFalse);
        // First-start restore onto an empty target: nothing is created.
        final fresh = support('v7-$kind-fresh');
        await expectLater(
          RestoreService(fresh, workDirectory: temp).restore(backup),
          _storeCategory(backupTooOld),
        );
        expect(fresh.existsSync(), isFalse);
        expect(
          FileSystemEntity.typeSync(
            freshPreparationDirectory(fresh.path, AlkionIdentity.applicationId),
          ),
          FileSystemEntityType.notFound,
        );
        expect(
          (await RestoreService(fresh).freshState())!.canStartLocal,
          isTrue,
        );
        // Replace restore onto its own profile: no byte of it changes, and
        // no generation is staged.
        final own = support('v7-$kind');
        if (kind == 'clean') {
          // The same profile, migrated to 8 by this build.
          await (await proof.openStore(own.parent)).close();
        }
        final before = _tree(own.path);
        await expectLater(
          RestoreService(own, workDirectory: temp).restore(backup),
          _storeCategory(backupTooOld),
        );
        expect(_tree(own.path), before);
        expect(
          before.keys.where(
            (path) => p.split(path).contains(generationsDirectoryName),
          ),
          isEmpty,
        );
        expect(backup.readAsBytesSync(), backupBytes);
      }

      // The reader still accepts frame 1 of a version-8 snapshot.
      final store = await openAt(support('f1'), compatViewRemovalVersion);
      late final BackupReceipt v8;
      try {
        await _bodyweight(store);
        v8 = await createBackup(
          store,
          await Directory(p.join(temp.path, 'f1-backups')).create(),
        );
      } finally {
        await store.close();
      }
      // An uncompressed frame, as versions 1 and 2 were written.
      Uint8List frame(int header, int manifestVersion) => Uint8List.fromList([
        ...utf8.encode('alkion-backup/$header\n'),
        ...localBytes(
          {...v8.verified.manifest, 'version': manifestVersion}
            ..remove('compression')
            ..remove('snapshot_bytes')
            ..remove('compressed_bytes'),
        ),
        10,
        ...v8.verified.databaseBytes,
      ]);
      expect((await verifyBackupBytes(frame(1, 1))).userVersion, 8);
      await expectLater(
        verifyBackupBytes(frame(4, 4)),
        _storeCategory('backup_version_unsupported'),
      );
      await expectLater(
        verifyBackupBytes(frame(2, 3)),
        _storeCategory('backup_manifest_invalid'),
      );
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test('a version-7 legacy backup holding source artifacts is refused in-app '
      'before any staging; the host verifier verifies it with exact counts '
      'and digests and reports it not restorable here', () async {
    late final Map<String, Object?> expectedInventory;
    final receipt = await backupAt('v7-artifact', 7, (store) async {
      await seedCleanCatalogProfile(store);
      await _sourceArtifact(store);
      // The store's own covered state, independent of the container.
      expectedInventory = (await readCoveredState(
        store.getAll,
      )).manifestInventory();
    });
    final backupBytes = File(receipt.path).readAsBytesSync();
    final tables = expectedInventory['tables'] as Map;
    expect((tables['source_artifacts'] as Map)['rows'], 1);

    final report = await hostVerify(receipt.path, 'artifact');
    expect(report['result'], 'verified');
    expect(report['inventory_result'], 'all_covered_rows_match');
    expect((report['schema'] as Map)['user_version'], 7);
    expect(
      report['in_app_restore'],
      'not restorable here: schema user_version 7 is older than 8, the '
      'oldest this build restores',
    );
    expect(report['inventory'], expectedInventory);
    expect(report['inventory'], receipt.verified.manifest['inventory']);
    expect(
      (report['container'] as Map)['sha256'],
      sha256.convert(backupBytes).toString(),
    );
    final written =
        jsonDecode(
              File(
                p.join(temp.path, 'received-artifact', 'verification.json'),
              ).readAsStringSync(),
            )
            as Map;
    expect(written['in_app_restore'], report['in_app_restore']);
    // The artifact's exact bytes are in the verified snapshot.
    final hostView = await verifyBackupFile(
      File(receipt.path),
      workDirectory: temp,
      restorableOnly: false,
    );
    expect(hostView.restorableHere, isFalse);
    final artifact = hostView.facts.state.tables['source_artifacts']!.single;
    expect(
      base64.decode((artifact['raw_bytes'] as Map)['blob_base64'] as String),
      _artifactBytes,
    );

    await expectLater(
      verifyBackupFile(File(receipt.path), workDirectory: temp),
      _storeCategory(backupTooOld),
    );
    final fresh = support('artifact-fresh');
    await expectLater(
      RestoreService(fresh, workDirectory: temp).restore(File(receipt.path)),
      _storeCategory(backupTooOld),
    );
    expect(fresh.existsSync(), isFalse);
    expect(File(receipt.path).readAsBytesSync(), backupBytes);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('the host verifier accepts versions 1 to 8 and reports those before 8 '
      'as not restorable here; in-app verification refuses them', () async {
    for (var version = 1; version <= 8; version++) {
      final receipt = await backupAt('host-v$version', version, _bodyweight);
      final report = await hostVerify(receipt.path, 'v$version');
      expect(report['result'], 'verified', reason: 'v$version');
      expect((report['schema'] as Map)['user_version'], version);
      expect(
        report['in_app_restore'],
        version == 8
            ? 'restorable here'
            : 'not restorable here: schema user_version $version is older '
                  'than 8, the oldest this build restores',
      );
      if (version < 8) {
        await expectLater(
          verifyBackupFile(File(receipt.path), workDirectory: temp),
          _storeCategory(backupTooOld),
          reason: 'v$version',
        );
      } else {
        expect(
          (await verifyBackupFile(
            File(receipt.path),
            workDirectory: temp,
          )).restorableHere,
          isTrue,
        );
      }
    }
  }, timeout: const Timeout(Duration(minutes: 4)));

  test('the running app refuses to check or restore a version-7 backup and '
      'stays open', () async {
    final receipt = await backupAt('runtime-v7', 7, _bodyweight);
    final root = support('runtime');
    final runtime = await AlkionRuntime.open(
      root,
      notifications: RecordingNotification(),
    );
    final presented = <Widget>[];
    try {
      final host = RuntimeRecoveryHost(
        runtime,
        relaunch: () async {},
        present: presented.add,
        backupDirectory: () async =>
            Directory(p.join(temp.path, 'runtime-backups'))..createSync(),
      );
      await expectLater(
        host.verifyBackup(receipt.path),
        _storeCategory(backupTooOld),
      );
      await expectLater(
        host.restoreBackup(receipt.path),
        _storeCategory(backupTooOld),
      );
      expect(presented, isEmpty);
      expect(runtime.store.admission, isNot(StoreAdmission.closed));
      await _bodyweight(runtime.store);
    } finally {
      await runtime.close();
    }
    expect(
      Directory(
        await proof.profileDirectoryOf(root.parent),
      ).listSync().map((e) => p.basename(e.path)),
      isNot(contains(generationsDirectoryName)),
    );
  }, timeout: const Timeout(Duration(minutes: 2)));

  group('S12: pending work an older build began from a version-7 backup', () {
    /// A version-7 profile with work before and after its version-7 backup.
    Future<(Directory, BackupReceipt)> olderProfile(String name) async {
      final root = support(name);
      final store = await openAt(root, 7);
      try {
        await proof.seedBeforeBackup(store);
        final receipt = await createBackup(
          store,
          await Directory(p.join(temp.path, '$name-backups')).create(),
        );
        await proof.postBackupWork(store);
        return (root, receipt);
      } finally {
        await store.close();
      }
    }

    /// The older build: its registry stops at 7, so it restored any version.
    RestoreService olderBuild(Directory root, String cut) => RestoreService(
      root,
      schema: schemaRegistryAt(7),
      workDirectory: temp,
      checkpoint: (phase) async {
        if (phase == cut) throw StateError('interrupted at $cut');
      },
    );

    for (final cut in ['restore-intent', 'restore-fenced']) {
      test(
        'a replace restore interrupted at $cut is abandoned at launch through '
        'the abandon path, never completed; the kept generation then opens '
        'through the gate',
        () async {
          final (root, receipt) = await olderProfile('replace-$cut');
          final directory = await proof.profileDirectoryOf(root.parent);
          final storePath = p.join(directory, generationDatabaseName);
          final (previous, _) = await proof.rawGeneration(storePath, temp);
          await expectLater(
            olderBuild(root, cut).restore(File(receipt.path)),
            throwsStateError,
          );
          final id = pendingRestoreIds(directory).single;
          await expectLater(
            proof.openStore(root.parent),
            throwsA(
              isA<GenerationSelectionException>().having(
                (e) => e.category,
                'category',
                'restore_interrupted',
              ),
            ),
          );

          // Completing it is refused and changes nothing.
          final before = _tree(directory);
          await expectLater(
            RestoreService(root, workDirectory: temp).complete(id),
            _storeCategory(backupTooOld),
          );
          expect(_tree(directory), before);
          expect(pendingRestoreIds(directory), [id]);

          // Launch: a plain notice names the abandoned restore; never the
          // interrupted screen, which would have nothing to finish.
          final presented = <Widget>[];
          await launchAlkion(root, present: presented.add);
          final notice = presented.single as AlkionLegacyProfileApp;
          expect(notice.isSetAside, isTrue);
          expect(notice.restoreIds, [id]);
          expect(pendingRestoreIds(directory), isEmpty);
          final generation = generationDirectory(directory, id);
          final marker =
              jsonDecode(
                    File(
                      p.join(generation, restoreAbandonedName),
                    ).readAsStringSync(),
                  )
                  as Map;
          expect(marker['reason'], unrestorableAbandonReason);
          expect(
            File(p.join(generation, restoreSelectedName)).existsSync(),
            isFalse,
          );
          final intent =
              jsonDecode(
                    File(
                      p.join(generation, restoreIntentName),
                    ).readAsStringSync(),
                  )
                  as Map;
          expect(
            sha256
                .convert(
                  File(generationDatabasePath(directory, id)).readAsBytesSync(),
                )
                .toString(),
            (intent['staged'] as Map)['sha256'],
            reason: 'staging is retained',
          );

          // The kept generation: every covered row as before, writable, with
          // the decision journaled.
          final (kept, metadata) = await proof.rawGeneration(storePath, temp);
          const decided = {'profile_state', 'restore_journal'};
          expect(
            kept.digest(excluding: decided),
            previous.digest(excluding: decided),
          );
          expect(metadata['write_state'], 'writable');
          final journal = kept.tables['restore_journal']!.single;
          expect(journal['entry_id'], 'abandoned');
          expect(
            jsonDecode(
              utf8.decode(
                base64.decode(
                  (journal['entry_bytes'] as Map)['blob_base64'] as String,
                ),
              ),
            )['decision'],
            unrestorableAbandonReason,
          );
          expect(
            await RestoreService(root).abandonUnrestorable(),
            isEmpty,
            reason: 'repeating the resolution is a no-op',
          );
          await expectLater(
            RestoreService(root).complete(id),
            _storeCategory('restore_not_pending'),
          );

          // Then judged on open like any profile: clean, so it migrates to
          // the current version.
          final store = await proof.openStore(root.parent);
          try {
            expect(
              (await store.get('PRAGMA user_version')).values.single,
              currentSchemaVersion,
            );
            final opened = proof.beforeSupersets(await proof.coveredOf(store));
            // Migration 10 adds its tables, with rows derived from the ones
            // compared.
            const added = {...syncStateTables, ...syncHistoryTables};
            expect(
              opened.digest(
                excluding: {...decided, 'schema_migrations', ...added},
              ),
              kept.digest(excluding: {...decided, 'schema_migrations'}),
            );
          } finally {
            await store.close();
          }
        },
        timeout: const Timeout(Duration(minutes: 2)),
      );
    }

    test('a pending restore whose abandonment is refused stays pending and is '
        'still never completed', () async {
      final (root, receipt) = await olderProfile('refused-abandon');
      final directory = await proof.profileDirectoryOf(root.parent);
      await expectLater(
        olderBuild(root, 'restore-intent').restore(File(receipt.path)),
        throwsStateError,
      );
      final id = pendingRestoreIds(directory).single;
      // The previous generation changed after staging (synthetic damage
      // to the boundary): the abandon path refuses it.
      final db = sqlite.sqlite3.open(p.join(directory, generationDatabaseName));
      try {
        db.execute(
          "UPDATE bodyweight_logs SET weight_kg='70.11' WHERE id='bw-1'",
        );
      } finally {
        db.close();
      }
      final before = _tree(directory);
      final service = RestoreService(root, workDirectory: temp);
      expect(await service.abandonUnrestorable(), isEmpty);
      expect((await service.pending()).map((r) => r.restoreId), [id]);
      await expectLater(service.complete(id), _storeCategory(backupTooOld));
      expect(_tree(directory), before);
      expect(
        File(
          p.join(generationDirectory(directory, id), restoreSelectedName),
        ).existsSync(),
        isFalse,
      );
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('the launch resolution returns the abandoned ids once; a repeat '
        'and pending() return nothing and change nothing', () async {
      final (root, receipt) = await olderProfile('repeat');
      await expectLater(
        olderBuild(root, 'restore-fenced').restore(File(receipt.path)),
        throwsStateError,
      );
      final directory = await proof.profileDirectoryOf(root.parent);
      final id = pendingRestoreIds(directory).single;
      final service = RestoreService(root, workDirectory: temp);
      expect(await service.abandonUnrestorable(), [id]);
      final resolved = _tree(root.path);
      expect(await service.abandonUnrestorable(), isEmpty);
      expect(_tree(root.path), resolved);
      expect(await service.pending(), isEmpty);
      expect(_tree(root.path), resolved);
    }, timeout: const Timeout(Duration(minutes: 2)));

    /// A pending older-build restore whose abandon decision is committed in
    /// the kept generation while its marker is still missing; returns the
    /// reason that decision was journaled with.
    final committedWithoutMarker =
        <String, Future<String> Function(Directory root, String id)>{
          'a crash after the launch resolution committed': (root, id) async {
            await expectLater(
              RestoreService(
                root,
                checkpoint: (phase) async {
                  if (phase == 'restore-abandon-committed') {
                    throw StateError('killed after commit');
                  }
                },
              ).abandonUnrestorable(),
              throwsStateError,
            );
            return unrestorableAbandonReason;
          },
          'an older build\'s keep current data killed after commit':
              (root, id) async {
                await expectLater(
                  olderBuild(root, 'restore-abandon-committed').abandon(id),
                  throwsStateError,
                );
                return explicitAbandonReason;
              },
        };
    for (final MapEntry(key: name, value: interrupt)
        in committedWithoutMarker.entries) {
      test('after $name, the next launch completes the abandonment as '
          'journaled', () async {
        final (root, receipt) = await olderProfile('bridge-${_slug(name)}');
        await expectLater(
          olderBuild(root, 'restore-fenced').restore(File(receipt.path)),
          throwsStateError,
        );
        final directory = await proof.profileDirectoryOf(root.parent);
        final id = pendingRestoreIds(directory).single;
        final reason = await interrupt(root, id);
        expect(pendingRestoreIds(directory), [id], reason: 'no marker yet');
        expect(await RestoreService(root).pending(), isEmpty);
        await _expectAbandoned(directory, id, reason, temp);
      }, timeout: const Timeout(Duration(minutes: 2)));
    }

    test('when the launch resolution\'s marker write fails, keep current '
        'data in the same session completes it as journaled', () async {
      final (root, receipt) = await olderProfile('marker-failure');
      await expectLater(
        olderBuild(root, 'restore-fenced').restore(File(receipt.path)),
        throwsStateError,
      );
      final directory = await proof.profileDirectoryOf(root.parent);
      final id = pendingRestoreIds(directory).single;
      var failed = false;
      final service = RestoreService(
        root,
        workDirectory: temp,
        checkpoint: (phase) async {
          if (phase == 'restore-abandon-committed' && !failed) {
            failed = true;
            throw const FileSystemException('synthetic marker failure');
          }
        },
      );
      // The failure is swallowed: the restore is still offered.
      expect((await service.pending()).map((r) => r.restoreId), [id]);
      expect(failed, isTrue);
      await service.abandon(id);
      await _expectAbandoned(directory, id, unrestorableAbandonReason, temp);
    }, timeout: const Timeout(Duration(minutes: 2)));

    for (final MapEntry(key: name, value: corrupt)
        in <String, void Function(Map<String, Object?> intent)>{
          'missing backup evidence': (intent) => intent.remove('backup'),
          'a missing schema version': (intent) =>
              (intent['backup'] as Map).remove('schema_user_version'),
          'a malformed schema version': (intent) =>
              (intent['backup'] as Map)['schema_user_version'] = '7',
        }.entries) {
      test('a pending intent with $name is refused as invalid, never '
          'abandoned or completed', () async {
        final (root, receipt) = await olderProfile('invalid-${_slug(name)}');
        await expectLater(
          olderBuild(root, 'restore-intent').restore(File(receipt.path)),
          throwsStateError,
        );
        final directory = await proof.profileDirectoryOf(root.parent);
        final id = pendingRestoreIds(directory).single;
        final file = File(
          p.join(generationDirectory(directory, id), restoreIntentName),
        );
        final intent = Map<String, Object?>.from(
          jsonDecode(file.readAsStringSync()) as Map,
        );
        corrupt(intent);
        file.writeAsStringSync(jsonEncode(intent), flush: true);
        final before = _tree(root.path);
        final service = RestoreService(root, workDirectory: temp);
        const invalid = 'restore_intent_invalid';
        await expectLater(
          service.abandonUnrestorable(),
          _storeCategory(invalid),
        );
        await expectLater(service.pending(), _storeCategory(invalid));
        await expectLater(service.complete(id), _storeCategory(invalid));
        expect(_tree(root.path), before);
        expect(pendingRestoreIds(directory), [id]);
      }, timeout: const Timeout(Duration(minutes: 2)));
    }

    for (final cut in [
      'fresh-preparation',
      'restore-staged',
      'restore-before-identity',
    ]) {
      test(
        'a first-start restore interrupted at $cut is never completed; launch '
        'refuses it plainly and changes nothing',
        () async {
          final (_, receipt) = await olderProfile('fresh-source-$cut');
          final target = support('fresh-$cut');
          await expectLater(
            olderBuild(target, cut).restore(File(receipt.path)),
            throwsStateError,
          );
          final preparation = freshPreparationDirectory(
            target.path,
            AlkionIdentity.applicationId,
          );
          expect(Directory(preparation).existsSync(), isTrue);
          final rootBefore = _tree(target.path);
          final preparationBefore = _tree(preparation);
          final older = await olderBuild(target, 'none').freshState();
          expect(older!.pending, isNotNull, reason: 'older build resumes it');

          final service = RestoreService(target, workDirectory: temp);
          await expectLater(service.freshState(), _storeCategory(backupTooOld));
          await expectLater(
            service.completeFresh(older.pending!.restoreId),
            _storeCategory(backupTooOld),
          );
          expect(await service.pending(), isEmpty);
          final presented = <Widget>[];
          await launchAlkion(target, present: presented.add);
          // The refusal screen, whose Start new moves the preparation aside.
          final screen = presented.single as AlkionLegacyProfileApp;
          expect(screen.reason, LegacyProfileReason.olderRestore);
          expect(_tree(target.path), rootBefore);
          expect(_tree(preparation), preparationBefore);
          expect(
            await AlkionProfile.existing(supportRoot: target),
            isNull,
            reason: 'no identity: the restore was not completed',
          );
        },
        timeout: const Timeout(Duration(minutes: 2)),
      );
    }
  });

  test(
    'a same-profile replace restore over a legacy-refused profile is refused '
    'before staging; the legacy generation stays as found (spec D2, D4)',
    () async {
      final caseRoot = Directory(p.join(temp.path, 'legacy'));
      final store = await proof.openStore(caseRoot);
      late final BackupReceipt receipt;
      try {
        await proof.seedBeforeBackup(store);
        receipt = await createBackup(
          store,
          await Directory(p.join(temp.path, 'legacy-backups')).create(),
        );
        // A D1 marker written at 8 makes the same profile legacy.
        await _sourceArtifact(store);
      } finally {
        await store.close();
      }
      expect(receipt.verified.userVersion, currentSchemaVersion);
      await expectLater(
        proof.openStore(caseRoot),
        _storeCategory(legacyProfilePreserved),
      );
      final root = proof.supportRootOf(caseRoot);
      final before = _tree(root.path);
      await expectLater(
        RestoreService(root, workDirectory: temp).restore(File(receipt.path)),
        _storeCategory(legacyProfilePreserved),
      );
      expect(_tree(root.path), before);
      expect(
        before.keys.where(
          (path) => p.split(path).contains(generationsDirectoryName),
        ),
        isEmpty,
      );
      expect(await RestoreService(root).pending(), isEmpty);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'S14: restoring the same version-8 backup twice selects a new generation '
    'each time with equal covered state; reopening changes nothing',
    () async {
      final caseRoot = Directory(p.join(temp.path, 'replay'));
      final store = await proof.openStore(caseRoot);
      late final BackupReceipt receipt;
      try {
        await proof.seedBeforeBackup(store);
        receipt = await createBackup(
          store,
          await Directory(p.join(temp.path, 'replay-backups')).create(),
        );
        await proof.postBackupWork(store);
      } finally {
        await store.close();
      }
      final root = proof.supportRootOf(caseRoot);
      const lineage = {
        'profile_state',
        'local_state',
        'reviews',
        'review_decisions',
        'restore_journal',
      };
      Future<CoveredState> covered() async {
        final opened = await proof.openStore(caseRoot);
        try {
          return await proof.coveredOf(opened);
        } finally {
          await opened.close();
        }
      }

      final backup = receipt.verified.facts.state;
      final outcomes = <RestoreOutcome>[];
      final states = <CoveredState>[];
      for (var round = 0; round < 2; round++) {
        final previous = await covered();
        final outcome = await RestoreService(
          root,
          workDirectory: temp,
        ).restore(File(receipt.path));
        final restored = await covered();
        expect(
          proof.restoreViolations(
            backup: backup,
            previous: previous,
            restored: restored,
            intent: outcome.intent,
          ),
          isEmpty,
          reason: 'round $round',
        );
        expect(
          restored.digest(excluding: lineage),
          backup.digest(excluding: lineage),
        );
        outcomes.add(outcome);
        states.add(restored);
      }
      expect(outcomes[1].restoreId, isNot(outcomes[0].restoreId));
      expect(
        outcomes[1].selectedGeneration,
        greaterThan(outcomes[0].selectedGeneration),
      );
      expect(
        states[1].digest(excluding: lineage),
        states[0].digest(excluding: lineage),
      );
      List<Map<String, Object?>> stamped(CoveredState state) => [
        for (final row in state.tables['local_state']!)
          {...row}..remove('generation'),
      ];
      expect(jsonEncode(stamped(states[1])), jsonEncode(stamped(states[0])));
      // Reopening the restored, migrated profile changes nothing.
      final reopened = [await covered(), await covered()];
      expect(reopened[0].digest(), states[1].digest());
      expect(reopened[1].digest(), states[1].digest());
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
