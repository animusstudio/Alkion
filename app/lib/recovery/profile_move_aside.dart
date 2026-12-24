import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../export/exclusive_publish.dart';
import '../files/document_access.dart';
import '../identity/alkion_identity.dart';
import '../identity/alkion_profile.dart';
import '../identity/directory_durability.dart';
import '../identity/entry_journal.dart';
import '../store/generation_selection.dart';
import '../store/local_store.dart';

/// The durable record of one Start new (spec D3).
const preservedIntentFormat = 'alkion-preserved-intent/1';

/// A malformed or contradictory move-aside record or tree: kept as found,
/// and launch is refused until it is resolved by hand.
const moveAsideIntentPreserved = 'move_aside_intent_preserved';

/// Named boundaries of [ProfileMoveAside.moveAside], in order, for fault and
/// crash qualification. Production callers pass no checkpoint.
const moveAsidePhases = [
  'move-aside-intent-written',
  'move-aside-intent',
  'move-aside-root-moved',
  'move-aside-moved',
  'move-aside-root-created',
];

final _stampPattern = RegExp(r'^[0-9]{8}T[0-9]{6}Z-[0-9a-f]{8}$');

/// `.<appId>-preserved-intent`, a sibling of [supportRoot].
String preservedIntentPath(String supportRoot) => p.join(
  p.dirname(p.normalize(p.absolute(supportRoot))),
  '.${AlkionIdentity.applicationId}-preserved-intent',
);

/// `.<appId>-preserved-<stamp>`: where Start new keeps the whole old root.
String preservedRootPath(String supportRoot, String stamp) => p.join(
  p.dirname(p.normalize(p.absolute(supportRoot))),
  '.${AlkionIdentity.applicationId}-preserved-$stamp',
);

/// `.<appId>-preserved-<stamp>-fresh-restore`: where Start new keeps a
/// leftover fresh-restore preparation, under the root's stamp.
String preservedPreparationPath(String supportRoot, String stamp) =>
    '${preservedRootPath(supportRoot, stamp)}-fresh-restore';

/// What one Start new set aside. Paths are null for what did not exist.
final class MovedAside {
  const MovedAside({
    required this.stamp,
    required this.root,
    required this.preparation,
  });
  final String stamp;

  /// The preserved old support root, or null when there was none.
  final String? root;

  /// The preserved fresh-restore preparation, or null when there was none.
  final String? preparation;
}

/// Spec D3 Start new: the whole support root, and any leftover fresh-restore
/// preparation, move aside under one durable intent, and a new empty root
/// takes their place. Nothing is ever deleted; the sibling journals
/// (`.<appId>-notification-intents`, `.<appId>-first-entry`) do not move; a
/// leftover pending first-entry reservation is only renamed inside its own
/// journal directory.
///
/// 1. Write `.<appId>-preserved-intent` beside the root, naming the target
///    `.<appId>-preserved-<stamp>`; fsync the file and the parent.
/// 2. Rename the root (and the preparation) to its target; fsync the parent.
/// 3. Create the new empty root, then remove the intent.
///
/// [resume] finishes an interrupted move at launch, before any profile is
/// resolved: intent and root present with the target absent redoes step 2;
/// intent and target present finishes step 3; no intent is an ordinary start.
final class ProfileMoveAside {
  ProfileMoveAside(this.supportRoot, {this.checkpoint, this.clock});
  final Directory supportRoot;

  /// Test seam: called at each of [moveAsidePhases].
  final Future<void> Function(String phase)? checkpoint;

  /// Test seam for the stamp; the wall clock in production.
  final DateTime Function()? clock;

  /// Start new. Refused, changing nothing, while anything holds the profile
  /// (`profile_in_use`). A leftover first-start sign-in reservation is moved
  /// aside, never deleted. An interrupted earlier
  /// move is finished instead of starting a second one. Null when there was
  /// nothing to move: an ordinary first start follows.
  Future<MovedAside?> moveAside() async {
    final root = (await AlkionProfile.checkedRoot(
      supportRoot: supportRoot,
    )).path;
    final intentPath = preservedIntentPath(root);
    if (_present(intentPath)) return resume();
    // A first-start sign-in reservation left by an older build is kept: its
    // journal moves aside inside its own directory, bytes unchanged.
    final journal = EntryJournal(Directory(root));
    final leftover = await journal.read();
    if (leftover != null) await journal.preserve(leftover);
    final preparation = freshPreparationDirectory(
      root,
      AlkionIdentity.applicationId,
    );
    final rootPresent = _directoryOrAbsent(root);
    final preparationPresent = _directoryOrAbsent(preparation);
    if (!rootPresent && !preparationPresent) return null;
    final locks = _lockExisting(root, preparation);
    try {
      final stamp = _newStamp((clock ?? DateTime.now)());
      final intent = <String, Object?>{
        'format': preservedIntentFormat,
        'application_id': AlkionIdentity.applicationId,
        'stamp': stamp,
        'target': rootPresent
            ? p.basename(preservedRootPath(root, stamp))
            : null,
        'preparation_target': preparationPresent
            ? p.basename(preservedPreparationPath(root, stamp))
            : null,
        'created_at': (clock ?? DateTime.now)().toUtc().toIso8601String(),
      };
      for (final target in [
        preservedRootPath(root, stamp),
        preservedPreparationPath(root, stamp),
      ]) {
        if (FileSystemEntity.typeSync(target, followLinks: false) !=
            FileSystemEntityType.notFound) {
          throw const StoreException('move_aside_target_exists');
        }
      }
      final temporary = File('$intentPath.tmp');
      await temporary.writeAsString(jsonEncode(intent), flush: true);
      await checkpoint?.call('move-aside-intent-written');
      flushFile(temporary.path);
      await temporary.rename(intentPath);
      flushDirectory(p.dirname(root));
      await checkpoint?.call('move-aside-intent');
      return await _finish(root, _Intent.parse(intent));
    } finally {
      for (final lock in locks) {
        lock.close();
      }
    }
  }

  /// Finishes an interrupted [moveAside] at launch. Null, touching nothing,
  /// when no intent exists (a leftover temporary intent means step 1 never
  /// completed and nothing moved). A malformed intent, or a tree that
  /// contradicts it, is refused as [moveAsideIntentPreserved] and kept.
  Future<MovedAside?> resume() async {
    if (!_present(preservedIntentPath(supportRoot.path))) return null;
    final root = (await AlkionProfile.checkedRoot(
      supportRoot: supportRoot,
    )).path;
    final intentPath = preservedIntentPath(root);
    final intent = _Intent.read(intentPath);
    final locks = _lockExisting(
      root,
      freshPreparationDirectory(root, AlkionIdentity.applicationId),
    );
    try {
      return await _finish(root, intent);
    } finally {
      for (final lock in locks) {
        lock.close();
      }
    }
  }

  /// Steps 2 and 3 from wherever an earlier run stopped.
  Future<MovedAside> _finish(String root, _Intent intent) async {
    final parent = p.dirname(root);
    final preparation = freshPreparationDirectory(
      root,
      AlkionIdentity.applicationId,
    );
    final rootTarget = intent.root
        ? preservedRootPath(root, intent.stamp)
        : null;
    final preparationTarget = intent.preparation
        ? preservedPreparationPath(root, intent.stamp)
        : null;
    // Check both moves before either runs, so a contradiction changes nothing.
    final moveRoot =
        rootTarget != null && !_directoryOrAbsent(rootTarget, refuse: true);
    if (moveRoot && !_directoryOrAbsent(root, refuse: true)) {
      throw const StoreException(moveAsideIntentPreserved);
    }
    final movePreparation =
        preparationTarget != null &&
        !_directoryOrAbsent(preparationTarget, refuse: true);
    if (preparationTarget != null &&
        movePreparation != _directoryOrAbsent(preparation, refuse: true)) {
      // Either the recorded preparation vanished, or one appeared after it
      // moved: neither can come from this procedure.
      throw const StoreException(moveAsideIntentPreserved);
    }
    if (moveRoot) {
      Directory(root).renameSync(rootTarget);
      flushDirectory(parent);
      await checkpoint?.call('move-aside-root-moved');
    }
    if (movePreparation) {
      Directory(preparation).renameSync(preparationTarget);
      flushDirectory(parent);
    }
    await checkpoint?.call('move-aside-moved');
    if (!_directoryOrAbsent(root, refuse: true)) {
      Directory(root).createSync();
      flushDirectory(parent);
    }
    await checkpoint?.call('move-aside-root-created');
    File(preservedIntentPath(root)).deleteSync();
    flushDirectory(parent);
    return MovedAside(
      stamp: intent.stamp,
      root: rootTarget,
      preparation: preparationTarget,
    );
  }
}

/// The validated intent: which of the two moves it records.
final class _Intent {
  const _Intent(this.stamp, {required this.root, required this.preparation});
  final String stamp;
  final bool root;
  final bool preparation;

  static _Intent read(String path) {
    final file = File(path);
    if (FileSystemEntity.typeSync(path, followLinks: false) !=
            FileSystemEntityType.file ||
        file.lengthSync() > 4096) {
      throw const StoreException(moveAsideIntentPreserved);
    }
    try {
      return parse(
        Map<String, Object?>.from(jsonDecode(file.readAsStringSync()) as Map),
      );
    } on StoreException {
      rethrow;
    } on Object {
      throw const StoreException(moveAsideIntentPreserved);
    }
  }

  static _Intent parse(Map<String, Object?> value) {
    final stamp = value['stamp'];
    if (value.length != 6 ||
        value['format'] != preservedIntentFormat ||
        value['application_id'] != AlkionIdentity.applicationId ||
        stamp is! String ||
        !_stampPattern.hasMatch(stamp) ||
        value['created_at'] is! String ||
        (value['target'] == null && value['preparation_target'] == null)) {
      throw const StoreException(moveAsideIntentPreserved);
    }
    final root = '.${AlkionIdentity.applicationId}-preserved-$stamp';
    final target = value['target'], preparation = value['preparation_target'];
    if ((target != null && target != root) ||
        (preparation != null && preparation != '$root-fresh-restore')) {
      throw const StoreException(moveAsideIntentPreserved);
    }
    return _Intent(
      stamp,
      root: target != null,
      preparation: preparation != null,
    );
  }
}

bool _present(String path) =>
    FileSystemEntity.typeSync(path, followLinks: false) !=
    FileSystemEntityType.notFound;

/// True for a directory, false when absent. Anything else (a file, a link)
/// is refused: as [moveAsideIntentPreserved] once an intent exists
/// ([refuse]), otherwise as an unsafe artifact before anything is written.
bool _directoryOrAbsent(String path, {bool refuse = false}) =>
    switch (FileSystemEntity.typeSync(path, followLinks: false)) {
      FileSystemEntityType.notFound => false,
      FileSystemEntityType.directory => true,
      _ => throw StoreException(
        refuse ? moveAsideIntentPreserved : 'unsafe_store_artifact',
      ),
    };

/// Takes, without creating any, the locks that opening, creating or
/// restoring a profile holds: the root's identity lock, each profile's store
/// owner lock and the fresh-restore preparation lock. Held across the move,
/// so nothing in this or another isolate owns the profile while it moves.
List<ProfileOwnership> _lockExisting(String root, String preparation) {
  final profiles = Directory(p.join(root, 'profiles'));
  final paths = [
    p.join(root, '.identity.lock'),
    if (FileSystemEntity.typeSync(profiles.path, followLinks: false) ==
        FileSystemEntityType.directory)
      for (final entry in profiles.listSync(followLinks: false))
        if (entry is Directory) p.join(entry.path, '.store-owner.lock'),
    p.join(preparation, 'preparation.lock'),
  ];
  final held = <ProfileOwnership>[];
  try {
    for (final path in paths) {
      if (FileSystemEntity.typeSync(path, followLinks: false) !=
          FileSystemEntityType.file) {
        continue;
      }
      try {
        held.add(ProfileOwnership.acquire(path));
      } on FileSystemException {
        throw const StoreException('profile_in_use');
      }
    }
    return held;
  } catch (_) {
    for (final lock in held) {
      lock.close();
    }
    rethrow;
  }
}

String _two(int value) => value.toString().padLeft(2, '0');

/// UTC to the second plus a random suffix, so two moves never share a name.
String _newStamp(DateTime now) {
  final t = now.toUtc();
  final random = Random.secure();
  final suffix = [
    for (var i = 0; i < 4; i++)
      random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();
  return '${t.year.toString().padLeft(4, '0')}${_two(t.month)}${_two(t.day)}'
      'T${_two(t.hour)}${_two(t.minute)}${_two(t.second)}Z-$suffix';
}

/// Spec D9 Save a copy: a raw, uncompressed POSIX (ustar) archive of the
/// whole support root, and of a leftover fresh-restore preparation, written
/// into [into] under a new name and published exclusively. Every file's
/// bytes are copied as found (database, WAL, SHM, identity, locks, restore
/// staging); nothing in the profile is opened as a database or changed.
/// Links and special files are refused. The receipt carries the archive's
/// length and SHA-256 for the provider readback check.
Future<DocumentFile> writeProfileCopy({
  required Directory supportRoot,
  required Directory into,
  DateTime? now,
}) async {
  final root = (await AlkionProfile.checkedRoot(supportRoot: supportRoot)).path;
  final preparation = freshPreparationDirectory(
    root,
    AlkionIdentity.applicationId,
  );
  final entries = [
    ..._collect(root, AlkionIdentity.applicationId),
    ..._collect(preparation, p.basename(preparation)),
  ];
  if (entries.isEmpty) {
    throw const DocumentException('profile_copy_empty');
  }
  final t = (now ?? DateTime.now()).toUtc();
  final name =
      'alkion-profile-copy-${t.year.toString().padLeft(4, '0')}'
      '${_two(t.month)}${_two(t.day)}T${_two(t.hour)}${_two(t.minute)}'
      '${_two(t.second)}Z.tar';
  final target = File(p.join(into.path, name));
  final partial = File(
    p.join(into.path, '.$name.partial-${Random.secure().nextInt(1 << 32)}'),
  );
  try {
    final out = await partial.open(mode: FileMode.writeOnly);
    try {
      for (final entry in entries) {
        await _writeEntry(out, entry);
      }
      await out.writeFrom(Uint8List(1024));
      await out.flush();
    } finally {
      await out.close();
    }
    if (!publishExclusive(partial.path, target.path)) {
      throw const DocumentException('document_destination_exists');
    }
  } finally {
    if (await partial.exists()) await partial.delete();
  }
  flushDirectory(into.path);
  return inspectDocument(target, name: name, maxBytes: await target.length());
}

final class _TarEntry {
  const _TarEntry(this.name, this.path, this.stat);
  final String name;
  final String path;
  final FileStat stat;
  bool get directory => stat.type == FileSystemEntityType.directory;
}

/// [directory] and everything under it as archive entries named from
/// [archiveName], in path order; empty when [directory] is absent.
List<_TarEntry> _collect(String directory, String archiveName) {
  final type = FileSystemEntity.typeSync(directory, followLinks: false);
  if (type == FileSystemEntityType.notFound) return const [];
  if (type != FileSystemEntityType.directory) {
    throw const DocumentException('profile_copy_unsupported_entry');
  }
  final children = Directory(
    directory,
  ).listSync(recursive: true, followLinks: false);
  children.sort((a, b) => a.path.compareTo(b.path));
  final entries = [
    _TarEntry('$archiveName/', directory, FileStat.statSync(directory)),
  ];
  for (final child in children) {
    final stat = FileStat.statSync(child.path);
    if (child is Link ||
        FileSystemEntity.typeSync(child.path, followLinks: false) !=
            stat.type ||
        (stat.type != FileSystemEntityType.file &&
            stat.type != FileSystemEntityType.directory)) {
      throw const DocumentException('profile_copy_unsupported_entry');
    }
    final relative = p.posix.joinAll(
      p.split(p.relative(child.path, from: directory)),
    );
    entries.add(
      _TarEntry(
        stat.type == FileSystemEntityType.directory
            ? '$archiveName/$relative/'
            : '$archiveName/$relative',
        child.path,
        stat,
      ),
    );
  }
  return entries;
}

Future<void> _writeEntry(RandomAccessFile out, _TarEntry entry) async {
  final size = entry.directory ? 0 : entry.stat.size;
  await out.writeFrom(
    _tarHeader(
      entry.name,
      size: size,
      mode: entry.stat.mode & 0x1ff,
      modified: entry.stat.modified.millisecondsSinceEpoch ~/ 1000,
      directory: entry.directory,
    ),
  );
  if (entry.directory) return;
  var copied = 0;
  await for (final chunk in File(entry.path).openRead()) {
    copied += chunk.length;
    if (copied > size) break;
    await out.writeFrom(chunk);
  }
  if (copied != size || File(entry.path).lengthSync() != size) {
    throw const DocumentException('profile_copy_source_changed');
  }
  final padding = (512 - size % 512) % 512;
  if (padding > 0) await out.writeFrom(Uint8List(padding));
}

/// One 512-byte ustar header. A name longer than 100 bytes is split at a
/// slash into the 155-byte prefix field.
Uint8List _tarHeader(
  String name, {
  required int size,
  required int mode,
  required int modified,
  required bool directory,
}) {
  final header = Uint8List(512);
  void put(int offset, int length, List<int> bytes) {
    if (bytes.length > length) {
      throw const DocumentException('profile_copy_name_too_long');
    }
    header.setRange(offset, offset + bytes.length, bytes);
  }

  void octal(int offset, int length, int value) {
    final text = value.toRadixString(8).padLeft(length - 1, '0');
    if (text.length > length - 1) {
      throw const DocumentException('profile_copy_resource_limit');
    }
    put(offset, length - 1, ascii.encode(text));
  }

  final bytes = utf8.encode(name);
  var prefix = <int>[], base = bytes;
  if (bytes.length > 100) {
    final slash = '/'.codeUnitAt(0);
    var split = -1;
    // The last slash that leaves a nonempty base of at most 100 bytes.
    for (var i = bytes.length - 2; i > 0; i--) {
      if (bytes[i] == slash && bytes.length - i - 1 <= 100) split = i;
    }
    if (split < 0 || split > 155) {
      throw const DocumentException('profile_copy_name_too_long');
    }
    prefix = bytes.sublist(0, split);
    base = bytes.sublist(split + 1);
  }
  put(0, 100, base);
  octal(100, 8, mode);
  octal(108, 8, 0);
  octal(116, 8, 0);
  octal(124, 12, size);
  octal(136, 12, modified < 0 ? 0 : modified);
  header.fillRange(148, 156, 0x20);
  header[156] = directory ? 0x35 : 0x30;
  put(257, 6, [...ascii.encode('ustar'), 0]);
  put(263, 2, ascii.encode('00'));
  put(345, 155, prefix);
  final sum = header.fold<int>(0, (total, byte) => total + byte);
  put(148, 8, [...ascii.encode(sum.toRadixString(8).padLeft(6, '0')), 0, 0x20]);
  return header;
}
