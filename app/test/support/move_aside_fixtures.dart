import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:alkion/identity/alkion_identity.dart';
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/identity/entry_journal.dart';
import 'package:alkion/recovery/backup.dart';
import 'package:alkion/recovery/restore.dart';
import 'package:alkion/session/notification_envelope.dart';
import 'package:alkion/store/generation_selection.dart';
import 'package:alkion/store/local_store.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'backup_proof.dart' as proof;
import 'legacy_store_fixtures.dart';

// Synthetic, disposable fixtures for spec D3/D4/D9 (plan T4): a legacy
// profile, the two sibling journals, a leftover older-build fresh-restore
// preparation and version-8/version-7 backups. Never an owner profile.

Matcher refusedWith(String category) => throwsA(
  isA<StoreException>().having((e) => e.category, 'category', category),
);

/// Every file and directory under [directory] with exact file bytes, so
/// "unchanged" covers the database, WAL, SHM, locks and markers. Empty when
/// [directory] is absent.
Map<String, String> fileTree(String directory) {
  if (!Directory(directory).existsSync()) return const {};
  final entries = Directory(
    directory,
  ).listSync(recursive: true, followLinks: false);
  entries.sort((a, b) => a.path.compareTo(b.path));
  return {
    for (final entry in entries)
      p.relative(entry.path, from: directory): switch (entry) {
        File() => sha256.convert(entry.readAsBytesSync()).toString(),
        Link() => 'link',
        _ => 'directory',
      },
  };
}

/// The names in the support root's parent: the root and its siblings.
Set<String> siblingNames(Directory root) => {
  for (final entry in root.parent.listSync(followLinks: false))
    p.basename(entry.path),
};

final _artifactBytes = Uint8List.fromList(
  utf8.encode('synthetic legacy source export'),
);

/// A spec D1 marker: one retained source artifact.
Future<void> writeLegacyMarker(LocalStore store) => store.writeTransaction(
  (tx) => tx.putArtifact(
    id: 'legacy-artifact',
    bytes: _artifactBytes,
    digest: sha256.convert(_artifactBytes).toString(),
    parserVersion: 'synthetic/1',
    format: 'synthetic',
    disposition: 'retained',
  ),
);

/// The notification journal and first-entry journal directories.
List<Directory> siblingJournals(Directory root) => [
  notificationJournalDirectory(root),
  Directory(EntryJournal(root).directory),
];

/// Both journals with synthetic contents: one notification entry, and a
/// first-entry journal with its lock and a retained (not pending) sign-in.
void seedSiblingJournals(Directory root) {
  final [notifications, entry] = siblingJournals(root);
  notifications.createSync(recursive: true);
  File(
    p.join(notifications.path, '1-synthetic.json'),
  ).writeAsStringSync('synthetic notification intent bytes');
  entry.createSync(recursive: true);
  File(p.join(entry.path, 'entry.lock')).createSync();
  final retained = Directory(
    p.join(entry.path, 'retained-00000000-0000-4000-8000-000000000001'),
  )..createSync();
  File(
    p.join(retained.path, 'reservation.json'),
  ).writeAsStringSync('synthetic retained sign-in bytes');
}

/// The entry id of [plantPendingEntry].
const plantedEntryId = '11111111-1111-4111-8111-111111111111';

/// A pending first-start sign-in reservation of the kind an older build left
/// after a crash, written by hand (nothing in the app writes one now).
void plantPendingEntry(Directory root) {
  final pending = Directory(p.join(EntryJournal(root).directory, 'pending'))
    ..createSync(recursive: true);
  File(p.join(pending.path, 'reservation.json')).writeAsStringSync(
    jsonEncode({
      'format': 'alkion-first-entry/1',
      'application_id': AlkionIdentity.applicationId,
      'entry_id': plantedEntryId,
      'installation_id': '22222222-2222-4222-8222-222222222222',
      'profile_id': '33333333-3333-4333-8333-333333333333',
      'generation': 1,
    }),
  );
}

Map<String, Map<String, String>> journalTrees(Directory root) => {
  for (final journal in siblingJournals(root))
    p.basename(journal.path): fileTree(journal.path),
};

/// A profile the store refuses as legacy (a D1 marker written at 8, over
/// stored workouts, actions and a draft), with both sibling journals.
Future<Directory> legacyProfile(Directory caseRoot) async {
  final store = await proof.openStore(caseRoot);
  try {
    await proof.seedBeforeBackup(store);
    await writeLegacyMarker(store);
  } finally {
    await store.close();
  }
  await expectLater(
    proof.openStore(caseRoot),
    refusedWith(legacyProfilePreserved),
  );
  final root = proof.supportRootOf(caseRoot);
  seedSiblingJournals(root);
  return root;
}

/// A synthetic fresh-restore preparation directory beside [root], for the
/// move itself (its bytes are moved, never interpreted).
void seedSyntheticPreparation(Directory root) {
  final directory = Directory(
    freshPreparationDirectory(root.path, AlkionIdentity.applicationId),
  )..createSync();
  File(
    p.join(directory.path, 'preparation.json'),
  ).writeAsStringSync('{"synthetic":"preparation bytes"}');
  File(p.join(directory.path, 'preparation.lock')).createSync();
}

/// A version-8 backup of a separate synthetic profile.
Future<BackupReceipt> currentBackup(Directory temp, String name) async {
  final store = await proof.openStore(Directory(p.join(temp.path, name)));
  try {
    await proof.seedBeforeBackup(store);
    return await createBackup(
      store,
      await Directory(p.join(temp.path, '$name-backups')).create(),
    );
  } finally {
    await store.close();
  }
}

/// A version-7 backup of a separate synthetic profile, as an older build
/// wrote it.
Future<BackupReceipt> olderBackup(Directory temp, String name) async {
  final profile = await AlkionProfile.open(
    supportRoot: proof.supportRootOf(Directory(p.join(temp.path, name))),
  );
  final store = await LocalStore.open(
    profile: profile,
    expectedProfileId: profile.profileId,
    schema: schemaRegistryAt(7),
  );
  try {
    await proof.seedBeforeBackup(store);
    return await createBackup(
      store,
      await Directory(p.join(temp.path, '$name-backups')).create(),
    );
  } finally {
    await store.close();
  }
}

/// A first-start restore an older build (registry at 7) prepared from a
/// version-7 backup and was interrupted at [cut]: the leftover this build
/// refuses with [backupTooOld]. Returns the target support root.
Future<Directory> olderFreshPreparation(
  Directory temp,
  String name, {
  String cut = 'restore-staged',
}) async {
  final receipt = await olderBackup(temp, '$name-source');
  final target = proof.supportRootOf(
    Directory(p.join(temp.path, name))..createSync(),
  );
  await expectLater(
    RestoreService(
      target,
      schema: schemaRegistryAt(7),
      workDirectory: temp,
      checkpoint: (phase) async {
        if (phase == cut) throw StateError('interrupted at $cut');
      },
    ).restore(File(receipt.path)),
    throwsStateError,
  );
  await expectLater(
    RestoreService(target).freshState(),
    refusedWith(backupTooOld),
  );
  return target;
}
