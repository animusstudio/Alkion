import 'dart:convert';
import 'dart:io';

import 'package:alkion/identity/alkion_identity.dart';
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/recovery/backup.dart';
import 'package:alkion/recovery/restore.dart';
import 'package:alkion/store/generation_selection.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/backup_proof.dart' as proof;
import '../../support/link_free_temp.dart';
import 'backup_restore_test.dart' show storeCategory;

/// Restores with one interruption at [boundary], as after a killed app.
Future<void> _interrupted(
  Directory root,
  BackupReceipt backup,
  String boundary,
) => expectLater(
  RestoreService(
    root,
    checkpoint: (phase) async {
      if (phase == boundary) throw StateError('interrupted');
    },
  ).restore(File(backup.path)),
  throwsStateError,
);

Future<void> _expectRestored(
  Directory target,
  BackupReceipt backup,
  RestoreOutcome outcome, {
  CoveredState? previous,
}) async {
  final store = await proof.openStore(target);
  try {
    expect(store.profile.profileId, backup.verified.profileId);
    expect(
      proof.restoreViolations(
        backup: backup.verified.facts.state,
        previous: previous,
        restored: await proof.coveredOf(store),
        intent: outcome.intent,
      ),
      isEmpty,
    );
  } finally {
    await store.close();
  }
}

void main() {
  late Directory temp;
  setUp(() async => temp = await linkFreeTemp('alkion-store-version-'));
  tearDown(() async {
    AlkionIdentity.variantForTesting = null;
    await temp.delete(recursive: true);
  });

  test('a backup of the development version restores in the store version, '
      'also after an interruption and again over its own profile', () async {
    final backups = await Directory('${temp.path}/backups').create();
    final source = await proof.openStore(
      await Directory('${temp.path}/source').create(),
    );
    late BackupReceipt first, second;
    try {
      await proof.seedBeforeBackup(source);
      first = await createBackup(source, backups);
      await proof.postBackupWork(source);
      second = await createBackup(source, backups);
    } finally {
      await source.close();
    }

    AlkionIdentity.variantForTesting = AlkionVariant.supported;
    for (final boundary in ['fresh-preparation', 'restore-intent']) {
      final target = await Directory('${temp.path}/$boundary').create();
      final root = proof.supportRootOf(target);
      expect(root.path, endsWith('/com.animusbase.alkion'));
      await _interrupted(root, first, boundary);
      final service = RestoreService(root);
      final state = (await service.freshState())!;
      final outcome = state.canComplete
          ? await service.completeFresh(state.pending!.restoreId)
          : await service.restore(File(first.path));
      await _expectRestored(target, first, outcome);
      final profile = (await AlkionProfile.existing(supportRoot: root))!;
      expect(profile.installationId, isNot(first.verified.installationId));
    }

    final target = Directory('${temp.path}/restore-intent');
    final root = proof.supportRootOf(target);
    final before = await proof.openStore(target);
    late CoveredState previous;
    try {
      previous = await proof.coveredOf(before);
    } finally {
      await before.close();
    }
    await _interrupted(root, second, 'restore-intent');
    final directory = await proof.profileDirectoryOf(target);
    await _expectRestored(
      target,
      second,
      await RestoreService(root).complete(pendingRestoreIds(directory).single),
      previous: previous,
    );
  });

  test('the store version refuses a backup of any other app', () async {
    final source = await proof.openStore(
      await Directory('${temp.path}/source').create(),
    );
    late BackupReceipt backup;
    try {
      await proof.seedBeforeBackup(source);
      backup = await createBackup(
        source,
        await Directory('${temp.path}/backups').create(),
      );
    } finally {
      await source.close();
    }
    AlkionIdentity.variantForTesting = AlkionVariant.supported;
    final target = await Directory('${temp.path}/target').create();
    for (final writer in ['dev.animusstudio.alkion', 'other.app', null]) {
      final manifest =
          jsonDecode(jsonEncode(backup.verified.manifest))
              as Map<String, dynamic>;
      (manifest['tool'] as Map)['application_id'] = writer;
      final foreign = await File('${temp.path}/foreign.alkionbackup')
          .writeAsBytes(
            backupContainer(manifest, backup.verified.databaseBytes),
            flush: true,
          );
      await expectLater(
        RestoreService(proof.supportRootOf(target)).restore(foreign),
        storeCategory('backup_foreign_variant'),
        reason: '$writer',
      );
      expect(target.listSync(), isEmpty);
    }
  });
}
