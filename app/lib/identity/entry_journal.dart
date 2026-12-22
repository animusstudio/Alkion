import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../files/private_directory.dart';
import '../store/local_store.dart';
import 'alkion_identity.dart';
import 'alkion_profile.dart';
import 'directory_durability.dart';

/// A first-start sign-in reservation left by a build that wrote one. Nothing
/// writes these any more (the first-use Animus sign-in is retired); a leftover
/// one is only read, and moved aside with its bytes by Start new.
final class EntryReservation {
  const EntryReservation({
    required this.entryId,
    required this.installationId,
    required this.profileId,
    this.creating = false,
  });
  final String entryId, installationId, profileId;
  final bool creating;
}

/// Variant-scoped sibling storage leaves the normal restore target fresh.
/// Immutable phase files recover their own exact temporary bytes; malformed,
/// newer or conflicting artifacts fail closed and are never removed.
final class EntryJournal {
  EntryJournal(this.supportRoot);
  final Directory supportRoot;
  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
  );

  String get directory => p.join(
    p.dirname(p.normalize(p.absolute(supportRoot.path))),
    '.${AlkionIdentity.applicationId}-first-entry',
  );
  String get _pending => p.join(directory, 'pending');

  Future<T> _owned<T>(Future<T> Function() action) async {
    await AlkionProfile.checkedRoot(supportRoot: supportRoot);
    refuseDirectoryLinks(directory);
    final type = FileSystemEntity.typeSync(directory, followLinks: false);
    if (type != FileSystemEntityType.notFound &&
        type != FileSystemEntityType.directory) {
      _invalid();
    }
    if (type == FileSystemEntityType.notFound) return action();
    final lockPath = p.join(directory, 'entry.lock');
    refuseDirectoryLinks(lockPath);
    final owner = ProfileOwnership.acquire(lockPath);
    try {
      for (final entry in Directory(directory).listSync(followLinks: false)) {
        final name = p.basename(entry.path);
        refuseDirectoryLinks(entry.path);
        if (name == 'entry.lock' && entry is File) continue;
        if (entry is Directory &&
            (name == 'pending' ||
                (name.startsWith('retained-') &&
                    _uuid.hasMatch(name.substring(9))))) {
          continue;
        }
        _invalid();
      }
      return await action();
    } finally {
      owner.close();
    }
  }

  Future<EntryReservation?> read() => _owned(_read);

  Future<EntryReservation?> _read() async {
    refuseDirectoryLinks(_pending);
    final type = FileSystemEntity.typeSync(_pending, followLinks: false);
    if (type == FileSystemEntityType.notFound) return null;
    if (type != FileSystemEntityType.directory) _invalid();
    const names = {
      'reservation.json',
      'reservation.json.tmp',
      'creating.json',
      'creating.json.tmp',
    };
    for (final entry in Directory(_pending).listSync(followLinks: false)) {
      if (entry is! File || !names.contains(p.basename(entry.path))) _invalid();
      refuseDirectoryLinks(entry.path);
    }
    final bytes = await _recoverFile('reservation.json');
    if (bytes == null) {
      // An exclusively claimed directory can precede the first durable write.
      // It carries no identity and remains safe to reserve on the next tap.
      if (Directory(_pending).listSync().isNotEmpty) _invalid();
      return null;
    }
    late Map value;
    try {
      value = jsonDecode(bytes) as Map;
      if (value.length != 6 ||
          value['format'] != 'alkion-first-entry/1' ||
          value['application_id'] != AlkionIdentity.applicationId ||
          value['generation'] != 1 ||
          ![
            value['entry_id'],
            value['installation_id'],
            value['profile_id'],
          ].every((id) => id is String && _uuid.hasMatch(id))) {
        _invalid();
      }
    } on Object {
      _invalid();
    }
    final creation = await _recoverFile('creating.json');
    if (creation != null && creation != bytes) _invalid();
    return EntryReservation(
      entryId: value['entry_id'] as String,
      installationId: value['installation_id'] as String,
      profileId: value['profile_id'] as String,
      creating: creation != null,
    );
  }

  /// Move the whole journal aside before local/restore actions. No byte inside
  /// the restore target is created, removed or adopted by abandonment.
  Future<void> preserve(EntryReservation? reservation) => _owned(() async {
    final current = await _read();
    if (current == null) return;
    _same(current, reservation);
    final retained = p.join(directory, 'retained-${current.entryId}');
    refuseDirectoryLinks(retained);
    if (FileSystemEntity.typeSync(retained, followLinks: false) !=
        FileSystemEntityType.notFound) {
      _invalid();
    }
    await Directory(_pending).rename(retained);
    flushDirectory(directory);
  });

  Future<String?> _recoverFile(String name) async {
    final published = File(p.join(_pending, name));
    final temporary = File('${published.path}.tmp');
    for (final file in [published, temporary]) {
      refuseDirectoryLinks(file.path);
      final type = FileSystemEntity.typeSync(file.path, followLinks: false);
      if (type != FileSystemEntityType.notFound &&
          (type != FileSystemEntityType.file || file.lengthSync() > 4096)) {
        _invalid();
      }
    }
    final bytes = published.existsSync() ? published.readAsStringSync() : null;
    if (temporary.existsSync()) {
      final pending = temporary.readAsStringSync();
      if (bytes != null && pending != bytes) _invalid();
      // Validation precedes publication in _read; a lone temp is read as-is.
      return bytes ?? pending;
    }
    return bytes;
  }

  void _same(EntryReservation? actual, EntryReservation? expected) {
    if (actual == null ||
        expected == null ||
        actual.entryId != expected.entryId ||
        actual.installationId != expected.installationId ||
        actual.profileId != expected.profileId) {
      _invalid();
    }
  }

  Never _invalid() => throw const StoreException('entry_journal_invalid');
}
