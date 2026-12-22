import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:alkion/domain/evidence.dart';
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/main.dart';
import 'package:alkion/recovery/backup.dart';
import 'package:alkion/recovery/restore.dart';
import 'package:alkion/store/generation_selection.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/store/schema.dart';
import 'package:alkion/ui/alkion_recovery/recovery_app.dart';
import 'package:alkion/util/error_message.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as sqlite;

import '../../../tool/alkion_verify_backup.dart';
import '../../support/backup_proof.dart' as proof;
import '../../support/legacy_store_fixtures.dart' show seedCleanCatalogProfile;
import '../../support/recording_notification.dart';
import 'legacy_backup_fixtures.dart';

// Catalog send follow-ups D4, F6 and F7 (plan T4): a backup at schema 8 or 9
// that the open-time legacy gate would refuse is refused by the app's
// restore before a byte changes, with its own category: through the Profile
// restore (the running app's host), the first-use restore, and the replace
// restore the Profile restore runs once the app is closed. The same backup
// without the planted row restores as before. The legacy profile screen,
// which moves the whole root aside before restoring, and the messages are in
// legacy_backup_refusal_screens_test.dart.

Matcher _refused(String category) => throwsA(
  isA<StoreException>().having((e) => e.category, 'category', category),
);

/// Tables a restore itself writes or replaces, outside the backup's rows,
/// and the tables migration 10 adds to the schema-8 backup on open, whose
/// rows it derives from the rows compared.
const _lineage = {
  'profile_state',
  'local_state',
  'reviews',
  'review_decisions',
  'restore_journal',
  'schema_migrations',
  ...syncStateTables,
  ...syncHistoryTables,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  final built = <int, Future<LegacyBackups>>{};
  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp(
      'alkion-legacy-backup-refusal-',
    );
  });
  tearDownAll(() => temp.delete(recursive: true));

  /// Built once per version, by the first test that needs it.
  Future<LegacyBackups> backups(int version) =>
      built[version] ??= buildLegacyBackups(temp, version);

  var serial = 0;
  Directory caseRoot(String name) =>
      Directory(p.join(temp.path, 'case-${serial++}-$name'))..createSync();

  /// A copy of the clean profile the backups came from: the same profile.
  Future<Directory> sameProfile(LegacyBackups built, String name) async {
    final root = caseRoot(name);
    await proof.copyTree(built.base, root);
    return root;
  }

  test('the refusal maps to the restore screens\' bucket, apart from the '
      'too-old one', () {
    expect(backupLegacyProfile, isNot(backupTooOld));
    expect(
      errorBucket(const StoreException(backupLegacyProfile)),
      ErrorBucket.foreignBackup,
    );
  });

  for (final version in [currentSchemaVersion, compatViewRemovalVersion]) {
    group('a backup at schema $version', () {
      test(
        'every case is a profile the open-time gate refuses, backed up by the '
        'app\'s own backup code at $version; the clean profile and the '
        'undecodable draft open',
        () async {
          final built = await backups(version);
          expect(built.cases.keys, legacyBackupCases.keys);
          for (final name in legacyBackupCases.keys) {
            final source = Directory(
              p.join(temp.path, 'v$version-${caseSlug(name)}'),
            );
            await expectLater(
              openAtVersion(source, version),
              _refused(legacyProfilePreserved),
              reason: name,
            );
            expect(built.cases[name]!.verified.userVersion, version);
          }
          for (final source in ['base', 'undecodable-draft']) {
            await (await openAtVersion(
              Directory(p.join(temp.path, 'v$version-$source')),
              version,
            )).close();
          }
        },
        timeout: const Timeout(Duration(minutes: 4)),
      );

      test(
        'in-app verification refuses each case with its own category, on the '
        'inspection copy, in a version 3 or 2 container; the host view is '
        'unchanged and the host verifier reports the app\'s refusal; the '
        'clean backup verifies and is reported restorable',
        () async {
          final built = await backups(version);
          for (final MapEntry(key: name, value: receipt)
              in built.cases.entries) {
            final file = File(receipt.path);
            final bytes = file.readAsBytesSync();
            final work = Directory(
              p.join(temp.path, 'work-$version-${caseSlug(name)}'),
            )..createSync();
            await expectLater(
              verifyBackupFile(file, workDirectory: work),
              _refused(backupLegacyProfile),
              reason: name,
            );
            expect(work.listSync(), isEmpty, reason: '$name: copy removed');
            // The same snapshot framed as version 2 wrote it (uncompressed).
            final version2 = Uint8List.fromList([
              ...utf8.encode('alkion-backup/2\n'),
              ...localBytes(
                {...receipt.verified.manifest, 'version': 2}
                  ..remove('compression')
                  ..remove('snapshot_bytes')
                  ..remove('compressed_bytes'),
              ),
              10,
              ...receipt.verified.databaseBytes,
            ]);
            await expectLater(
              verifyBackupBytes(version2),
              _refused(backupLegacyProfile),
              reason: '$name, version 2',
            );
            // The host's view, as before this change: verified, restorable
            // by version, with the planted row's bytes in the snapshot. Its
            // report follows the app's restore, which refuses the backup.
            final host = await verifyBackupFile(file, restorableOnly: false);
            expect(host.userVersion, version);
            expect(host.restorableHere, isTrue);
            expect(
              host.facts.state.digest(),
              receipt.verified.facts.state.digest(),
            );
            final report = await verifyReceivedBackup(
              input: receipt.path,
              output: p.join(temp.path, 'host-$version-${caseSlug(name)}'),
            );
            expect(report['result'], 'verified', reason: name);
            expect(report['inventory_result'], 'all_covered_rows_match');
            expect(
              report['in_app_restore'],
              'not restorable here: restore_backup_legacy_profile, the '
              'snapshot holds data the app refuses to open',
              reason: name,
            );
            expect(report['inventory'], receipt.verified.manifest['inventory']);
            expect(file.readAsBytesSync(), bytes, reason: name);
          }
          final clean = await verifyBackupFile(File(built.clean.path));
          expect(clean.userVersion, version);
          expect(clean.restorableHere, isTrue);
          final cleanReport = await verifyReceivedBackup(
            input: built.clean.path,
            output: p.join(temp.path, 'host-$version-clean'),
          );
          expect(cleanReport['result'], 'verified');
          expect(cleanReport['in_app_restore'], 'restorable here');
        },
        timeout: const Timeout(Duration(minutes: 4)),
      );

      test('Profile restore: the running app refuses to check or restore each '
          'case and stays open, its support root byte for byte as before; '
          'the clean backup then restores', () async {
        final built = await backups(version);
        final caseDir = await sameProfile(built, 'profile');
        final root = proof.supportRootOf(caseDir);
        final runtime = await AlkionRuntime.open(
          root,
          notifications: RecordingNotification(),
        );
        final presented = <Widget>[];
        try {
          expect(runtime.store.profileId, built.profileId);
          final host = RuntimeRecoveryHost(
            runtime,
            relaunch: () async {},
            present: presented.add,
            backupDirectory: () async =>
                Directory(p.join(temp.path, 'profile-backups-$version'))
                  ..createSync(),
          );
          for (final MapEntry(key: name, value: receipt)
              in built.cases.entries) {
            final before = treeListing(caseDir);
            await expectLater(
              host.verifyBackup(receipt.path),
              _refused(backupLegacyProfile),
              reason: name,
            );
            await expectLater(
              host.restoreBackup(receipt.path),
              _refused(backupLegacyProfile),
              reason: name,
            );
            expect(treeListing(caseDir), before, reason: name);
            expect(presented, isEmpty, reason: name);
            expect(runtime.store.admission, isNot(StoreAdmission.closed));
            expect(runtime.sessions.launching, isFalse);
          }
          expect(
            treeListing(caseDir).keys.where(
              (path) => p.split(path).contains(generationsDirectoryName),
            ),
            isEmpty,
            reason: 'nothing was ever staged',
          );

          // F7: the same backup without the planted row.
          await host.restoreBackup(built.clean.path);
          expect(runtime.store.admission, StoreAdmission.closed);
          expect(presented.first, isA<AlkionRestoringApp>());
          final done = presented.last as AlkionRecoveryApp;
          expect(done.error, isNull);
        } finally {
          if (runtime.store.admission != StoreAdmission.closed) {
            await runtime.close();
          }
        }
        final restored = await proof.openStore(caseDir);
        try {
          expect(
            proof
                .beforeSupersets(await proof.coveredOf(restored))
                .digest(excluding: _lineage),
            proof
                .beforeSupersets(built.clean.verified.facts.state)
                .digest(excluding: _lineage),
          );
        } finally {
          await restored.close();
        }
      }, timeout: const Timeout(Duration(minutes: 4)));

      test('first-use restore: the screen\'s check and the restore refuse each '
          'case; nothing is created; the clean backup then restores', () async {
        final built = await backups(version);
        final caseDir = caseRoot('first-use');
        final root = proof.supportRootOf(caseDir);
        final service = RestoreService(root);
        for (final MapEntry(key: name, value: receipt) in built.cases.entries) {
          final before = treeListing(caseDir);
          // What the first-use screen runs, in order.
          await expectLater(
            verifyBackupFile(File(receipt.path)),
            _refused(backupLegacyProfile),
            reason: name,
          );
          await expectLater(
            service.restore(File(receipt.path)),
            _refused(backupLegacyProfile),
            reason: name,
          );
          expect(treeListing(caseDir), before, reason: name);
          expect(root.existsSync(), isFalse, reason: name);
        }
        expect((await service.freshState())!.canStartLocal, isTrue);

        // F7.
        final outcome = await service.restore(File(built.clean.path));
        expect(outcome.mode, RestoreMode.fresh);
        final profile = (await AlkionProfile.existing(supportRoot: root))!;
        expect(profile.profileId, built.profileId);
        final restored = await proof.openStore(caseDir);
        try {
          expect(
            proof
                .beforeSupersets(await proof.coveredOf(restored))
                .digest(excluding: _lineage),
            proof
                .beforeSupersets(built.clean.verified.facts.state)
                .digest(excluding: _lineage),
          );
        } finally {
          await restored.close();
        }
      }, timeout: const Timeout(Duration(minutes: 4)));

      test('replace restore (the step the Profile restore runs once the app is '
          'closed) refuses each case before it opens the store: nothing '
          'changes or is staged; the clean backup then replaces it', () async {
        final built = await backups(version);
        final caseDir = await sameProfile(built, 'replace');
        final root = proof.supportRootOf(caseDir);
        final service = RestoreService(root);
        for (final MapEntry(key: name, value: receipt) in built.cases.entries) {
          final before = treeListing(caseDir);
          await expectLater(
            service.restore(File(receipt.path)),
            _refused(backupLegacyProfile),
            reason: name,
          );
          expect(treeListing(caseDir), before, reason: name);
        }
        expect(
          treeListing(caseDir).keys.where(
            (path) => p.split(path).contains(generationsDirectoryName),
          ),
          isEmpty,
        );

        // F7.
        final outcome = await service.restore(File(built.clean.path));
        expect(outcome.mode, RestoreMode.replace);
        final restored = await proof.openStore(caseDir);
        try {
          expect(
            proof
                .beforeSupersets(await proof.coveredOf(restored))
                .digest(excluding: _lineage),
            proof
                .beforeSupersets(built.clean.verified.facts.state)
                .digest(excluding: _lineage),
          );
        } finally {
          await restored.close();
        }
      }, timeout: const Timeout(Duration(minutes: 4)));

      test('a stored draft that cannot be decoded is not refused for this '
          'reason: it verifies, restores and opens, its bytes kept', () async {
        final built = await backups(version);
        final receipt = built.undecodable;
        final verified = await verifyBackupFile(File(receipt.path));
        expect(verified.userVersion, version);
        final caseDir = caseRoot('undecodable');
        await RestoreService(
          proof.supportRootOf(caseDir),
        ).restore(File(receipt.path));
        final restored = await proof.openStore(caseDir);
        try {
          final draft = await restored.get(
            "SELECT payload_bytes FROM local_state WHERE state_kind='draft' "
            "AND state_key='active'",
          );
          expect(
            utf8.decode((draft['payload_bytes'] as List).cast<int>()),
            '{"draftId":"synthetic", "blocks": [',
          );
        } finally {
          await restored.close();
        }
      }, timeout: const Timeout(Duration(minutes: 4)));
    });
  }

  test('a version 7 backup holding a row without catalog data still answers '
      'backupTooOld, before any inspection copy, and the host verifier '
      'reports it as before', () async {
    final caseDir = caseRoot('v7-source');
    final store = await openAtVersion(caseDir, 7);
    late final BackupReceipt receipt;
    try {
      await seedCleanCatalogProfile(store);
      await store.writeTransaction(
        legacyBackupCases['an exercise without catalog data']!,
      );
      receipt = await createBackup(
        store,
        await Directory(p.join(caseDir.path, 'backups')).create(),
      );
    } finally {
      await store.close();
    }
    expect(receipt.verified.userVersion, 7);
    // The work directory's parent does not exist: an inspection copy would
    // fail differently, so the refusal comes before one is written.
    final absent = Directory(p.join(temp.path, 'absent-v7', 'work'));
    await expectLater(
      verifyBackupFile(File(receipt.path), workDirectory: absent),
      _refused(backupTooOld),
    );
    expect(absent.parent.existsSync(), isFalse);
    final target = caseRoot('v7-target');
    await expectLater(
      RestoreService(proof.supportRootOf(target)).restore(File(receipt.path)),
      _refused(backupTooOld),
    );
    expect(treeListing(target), isEmpty);
    final report = await verifyReceivedBackup(
      input: receipt.path,
      output: p.join(temp.path, 'host-v7'),
    );
    expect(report['result'], 'verified');
    expect(
      report['in_app_restore'],
      'not restorable here: schema user_version 7 is older than 8, the '
      'oldest this build restores',
    );
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('a snapshot the legacy check cannot open is refused as corrupt, '
      'never read as holding no marker', () {
    final missing = p.join(temp.path, 'no-such-snapshot.sqlite');
    expect(
      () => snapshotHoldsLegacyMarker(missing, currentSchemaVersion),
      _refused('backup_corrupt'),
    );
    expect(File(missing).existsSync(), isFalse);
  });

  test('a snapshot on which a marker query fails is refused as corrupt, '
      'never read as holding no marker', () {
    // A real SQLite file without the store's tables: the first marker query
    // fails on it (no such table).
    final empty = p.join(temp.path, 'empty-snapshot.sqlite');
    sqlite.sqlite3.open(empty)
      ..execute('CREATE TABLE unrelated (id INTEGER)')
      ..close();
    expect(
      () => snapshotHoldsLegacyMarker(empty, currentSchemaVersion),
      _refused('backup_corrupt'),
    );
  });

  test('the clean backup\'s planted twins differ from it only by the planted '
      'rows', () async {
    final built = await backups(currentSchemaVersion);
    final clean = built.clean.verified.facts.state;
    for (final MapEntry(key: name, value: receipt) in built.cases.entries) {
      final planted = receipt.verified.facts.state;
      final changed = {
        for (final table in planted.tables.keys)
          if (planted.tableDigest(table) != clean.tableDigest(table)) table,
      };
      expect(changed, isNotEmpty, reason: name);
      // Only the planted rows' tables, and their revisions for a domain row.
      expect(
        changed.difference({
          'exercises',
          'day_template_items',
          'sets',
          'record_revisions',
          'derived_results',
          'corrections',
          'source_artifacts',
          'origin_mappings',
          'source_revisions',
          'import_generations',
          'import_journal',
          'correspondence',
          'local_state',
        }),
        isEmpty,
        reason: name,
      );
    }
  }, timeout: const Timeout(Duration(minutes: 4)));
}
