import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:alkion/domain/evidence.dart';
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/recovery/backup.dart';
import 'package:alkion/recovery/restore.dart';
import 'package:alkion/store/generation_selection.dart';
import 'package:alkion/store/local_store.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../../tool/alkion_verify_backup.dart';
import '../../support/backup_proof.dart' as proof;
import '../../support/legacy_store_fixtures.dart' show schemaRegistryAt;

// Storage footprint D9 (acceptance S8): new backups are container version 3,
// one gzip member of the exact snapshot with nothing after it. Restore,
// receiving verification and the host verifier read versions 1 to 3 through an
// allowlist, and every damaged version 3 container is refused before an
// inspection copy or any staging is written.

Matcher _category(Object category) => throwsA(
  isA<StoreException>().having((e) => e.category, 'category', category),
);

/// A container framed by hand: the [header] line, the canonical [manifest]
/// line, then [body] exactly as given.
Uint8List _frame(
  String header,
  Map<String, Object?> manifest,
  List<int> body,
) => Uint8List.fromList([
  ...utf8.encode('$header\n'),
  ...localBytes(manifest),
  10,
  ...body,
]);

/// A version 3 frame of [member] whose `compressed_bytes` matches it.
Uint8List _v3(Map<String, Object?> manifest, List<int> member) => _frame(
  'alkion-backup/3',
  {...manifest, 'compressed_bytes': member.length},
  member,
);

/// What bytes after the member that end in a copy of its trailer are refused
/// as: the decoder either reads them as more snapshot output, past the
/// declared length, or as something the sentinel member then cannot follow.
/// Which one depends on the trailer bytes, so on the snapshot.
final _craftedTailRefusal = isIn(['backup_corrupt', 'backup_length_mismatch']);

/// [member] followed by an unfinished second member that ends in a copy of
/// [member]'s own trailer: a 10-byte gzip header, then those 8 bytes as the
/// start of its deflate data. The decoder takes it as an empty member still
/// waiting for input, and the last 8 bytes still are the trailer.
List<int> _craftedTail(List<int> member) => [
  ...member,
  ...const [0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 3],
  ...member.sublist(member.length - 8),
];

/// The manifest and body of a written container.
(Map<String, Object?>, Uint8List) _parts(Uint8List container) {
  final headerEnd = container.indexOf(10);
  final manifestEnd = container.indexOf(10, headerEnd + 1);
  return (
    Map<String, Object?>.from(
      jsonDecode(utf8.decode(container.sublist(headerEnd + 1, manifestEnd)))
          as Map,
    ),
    Uint8List.sublistView(container, manifestEnd + 1),
  );
}

/// [manifest] as a version 1 or 2 writer recorded it: no compression fields.
Map<String, Object?> _uncompressedManifest(
  Map<String, Object?> manifest,
  int version,
) => {
  for (final entry in manifest.entries)
    if (!const {
      'compression',
      'snapshot_bytes',
      'compressed_bytes',
    }.contains(entry.key))
      entry.key: entry.value,
  'version': version,
  'tool': {
    ...manifest['tool'] as Map,
    'writer': 'alkion-backup-writer/$version',
  },
};

/// A deep copy of [manifest] that a case may change.
Map<String, dynamic> _copy(Map<String, Object?> manifest) =>
    jsonDecode(jsonEncode(manifest)) as Map<String, dynamic>;

/// Every file and directory under [directory] with its exact bytes.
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('alkion-backup-v3-test-');
  });
  tearDown(() => temp.delete(recursive: true));

  /// A seeded profile under [name] backed up by the production writer; the
  /// store opens at [version] when given, so a schema-8 snapshot stays one.
  /// [seeded] false leaves the profile empty.
  Future<(Directory, BackupReceipt, CoveredState)> backedUp(
    String name, {
    int? version,
    bool seeded = true,
  }) async {
    final root = await Directory(p.join(temp.path, name)).create();
    final LocalStore store;
    if (version == null) {
      store = await proof.openStore(root);
    } else {
      final profile = await AlkionProfile.open(
        supportRoot: proof.supportRootOf(root),
      );
      store = await LocalStore.open(
        profile: profile,
        expectedProfileId: profile.profileId,
        schema: schemaRegistryAt(version),
      );
    }
    try {
      if (seeded) await proof.seedBeforeBackup(store);
      if (version != null) {
        expect((await store.get('PRAGMA user_version')).values.single, version);
      }
      final covered = await proof.coveredOf(store);
      final receipt = await createBackup(
        store,
        await Directory(p.join(temp.path, '$name-backups')).create(),
      );
      return (root, receipt, covered);
    } finally {
      await store.close();
    }
  }

  Future<File> write(String name, List<int> bytes) =>
      File(p.join(temp.path, name)).writeAsBytes(bytes, flush: true);

  test(
    'new backups are version 3: one gzip member of the exact snapshot, '
    'nothing after it, and databaseBytes is the uncompressed snapshot',
    () async {
      final (_, receipt, covered) = await backedUp('written');
      final container = await File(receipt.path).readAsBytes();
      expect(
        utf8.decode(container.sublist(0, container.indexOf(10))),
        'alkion-backup/3',
      );
      final (manifest, member) = _parts(container);
      final database = manifest['database'] as Map;
      expect(manifest['version'], 3);
      expect(manifest['compression'], 'gzip');
      expect((manifest['tool'] as Map)['writer'], 'alkion-backup-writer/3');
      expect(manifest['snapshot_bytes'], database['length']);
      // The member runs to the end of the file.
      expect(manifest['compressed_bytes'], member.length);
      expect(member.sublist(0, 3), [0x1f, 0x8b, 8]);
      final snapshot = Uint8List.fromList(GZipCodec().decode(member));
      expect(snapshot.length, database['length']);
      expect(sha256.convert(snapshot).toString(), database['sha256']);
      expect(member.length, lessThan(snapshot.length));
      // The receipt and any receiving verification hand back the uncompressed
      // SQLite snapshot itself, never the compressed member.
      final work = await Directory(p.join(temp.path, 'work')).create();
      final verified = await verifyBackupFile(
        File(receipt.path),
        workDirectory: work,
      );
      for (final bytes in [
        receipt.verified.databaseBytes,
        verified.databaseBytes,
      ]) {
        expect(bytes, snapshot);
        expect(bytes.length, manifest['snapshot_bytes']);
        expect(utf8.decode(bytes.sublist(0, 15)), 'SQLite format 3');
      }
      expect(verified.facts.state.digest(), covered.digest());
      expect(work.listSync(), isEmpty);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test('restore of a schema-8 version 2 backup is unchanged, and the same '
      'snapshot in version 3 restores the same', () async {
    final (_, receipt, _) = await backedUp('schema8', version: 8);
    final snapshot = receipt.verified.databaseBytes;
    final v2 = await write(
      'schema8-v2$backupExtension',
      _frame(
        'alkion-backup/2',
        _uncompressedManifest(receipt.verified.manifest, 2),
        snapshot,
      ),
    );
    final v3 = File(receipt.path);
    for (final (name, file, version) in [('v2', v2, 2), ('v3', v3, 3)]) {
      final verified = await verifyBackupFile(file, workDirectory: temp);
      expect(verified.manifest['version'], version);
      expect(verified.userVersion, 8);
      expect(verified.restorableHere, isTrue);
      expect(verified.databaseBytes, snapshot);
      expect(
        verified.containerSha256,
        sha256.convert(await file.readAsBytes()).toString(),
      );
      final target = await Directory(
        p.join(temp.path, '$name-target'),
      ).create();
      final outcome = await RestoreService(
        proof.supportRootOf(target),
        workDirectory: temp,
      ).restore(file);
      expect(outcome.mode, RestoreMode.fresh);
      final directory = await proof.profileDirectoryOf(target);
      final (restored, metadata) = await proof.rawGeneration(
        p.join(
          generationDirectory(directory, outcome.restoreId),
          generationDatabaseName,
        ),
        temp,
      );
      expect(metadata['write_state'], 'writable');
      expect(
        proof.restoreViolations(
          backup: verified.facts.state,
          previous: null,
          restored: restored,
          intent: outcome.intent,
        ),
        isEmpty,
        reason: name,
      );
    }
  }, timeout: const Timeout(Duration(minutes: 3)));

  test(
    'restore still refuses a schema-7 snapshot as too old in a version 2 '
    'or 3 container, before any staging; the host verifier verifies both',
    () async {
      final (_, receipt, _) = await backedUp(
        'schema7',
        version: 7,
        seeded: false,
      );
      final v2 = await write(
        'schema7-v2$backupExtension',
        _frame(
          'alkion-backup/2',
          _uncompressedManifest(receipt.verified.manifest, 2),
          receipt.verified.databaseBytes,
        ),
      );
      for (final (name, file) in [('v2', v2), ('v3', File(receipt.path))]) {
        final absent = Directory(p.join(temp.path, 'absent', 'work'));
        await expectLater(
          verifyBackupFile(file, workDirectory: absent),
          _category(backupTooOld),
        );
        expect(absent.parent.existsSync(), isFalse, reason: name);
        final target = proof.supportRootOf(
          await Directory(p.join(temp.path, '$name-old-target')).create(),
        );
        await expectLater(
          RestoreService(target, workDirectory: temp).restore(file),
          _category(backupTooOld),
        );
        expect(target.existsSync(), isFalse, reason: name);
        final host = await verifyBackupFile(
          file,
          workDirectory: temp,
          restorableOnly: false,
        );
        expect(host.userVersion, 7);
        expect(host.restorableHere, isFalse);
        expect(host.databaseBytes, receipt.verified.databaseBytes);
      }
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test('the host verifier verifies versions 1 to 3 of one snapshot, and each '
      'yields the same uncompressed snapshot', () async {
    final (_, receipt, _) = await backedUp('host');
    final snapshot = receipt.verified.databaseBytes;
    final files = {
      1: await write(
        'host-v1$backupExtension',
        _frame(
          'alkion-backup/1',
          _uncompressedManifest(receipt.verified.manifest, 1),
          snapshot,
        ),
      ),
      2: await write(
        'host-v2$backupExtension',
        _frame(
          'alkion-backup/2',
          _uncompressedManifest(receipt.verified.manifest, 2),
          snapshot,
        ),
      ),
      3: File(receipt.path),
    };
    for (final MapEntry(key: version, value: file) in files.entries) {
      final report = await verifyReceivedBackup(
        input: file.path,
        output: p.join(temp.path, 'received-v$version'),
      );
      expect(report['result'], 'verified');
      final container = report['container'] as Map;
      expect(container['version'], version);
      expect(container['compression'], version == 3 ? 'gzip' : 'none');
      expect(container['snapshot_bytes'], snapshot.length);
      expect(container['length'], await file.length());
      expect(
        report['inventory'],
        receipt.verified.facts.state.manifestInventory(),
      );
      final verified = await verifyBackupFile(
        file,
        workDirectory: temp,
        restorableOnly: false,
      );
      expect(verified.databaseBytes, snapshot, reason: 'version $version');
    }
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('every damaged version 3 container is refused before an inspection '
      'copy or any staging, leaving no partial file', () async {
    final (source, receipt, _) = await backedUp('damaged');
    final container = await File(receipt.path).readAsBytes();
    final (manifest, member) = _parts(container);
    final snapshot = receipt.verified.databaseBytes;
    final declared = snapshot.length;
    Map<String, Object?> declaring(int length, {String? digest}) =>
        _copy(manifest)
          ..['snapshot_bytes'] = length
          ..['database'] = {
            'length': length,
            'sha256':
                digest ?? (manifest['database'] as Map)['sha256'] as String,
          };
    // Deflate block type 11 is reserved: the stream is invalid from its first
    // block.
    final reservedBlock = Uint8List.fromList(member)..[10] |= 0x06;
    final flipped = Uint8List.fromList(member)..[member.length ~/ 2] ^= 0xff;
    final otherSnapshot = Uint8List.fromList(snapshot)..[declared - 1] ^= 1;
    final bomb = GZipCodec().encode(Uint8List(64 * 1024 * 1024));
    final oversized = GZipCodec().encode([...snapshot, ...Uint8List(1 << 20)]);

    // name: (container, expected category, injected bound).
    final cases = <String, (Uint8List, Object, int)>{
      'truncated file': (
        Uint8List.sublistView(container, 0, container.length - 10),
        'backup_truncated',
        maxBackupBytes,
      ),
      'truncated inside the manifest line': (
        Uint8List.sublistView(container, 0, container.indexOf(10) + 20),
        'backup_truncated',
        maxBackupBytes,
      ),
      'member cut inside its trailer, sizes rewritten': (
        _v3(manifest, member.sublist(0, member.length - 4)),
        'backup_corrupt',
        maxBackupBytes,
      ),
      'member cut inside its deflate data, sizes rewritten': (
        _v3(manifest, member.sublist(0, member.length ~/ 2)),
        'backup_truncated',
        maxBackupBytes,
      ),
      'trailing bytes after the member': (
        Uint8List.fromList([...container, 0]),
        'backup_length_mismatch',
        maxBackupBytes,
      ),
      'an unfinished member after the member (a header and a copy of the '
          'trailer), sizes rewritten': (
        _v3(manifest, _craftedTail(member)),
        _craftedTailRefusal,
        maxBackupBytes,
      ),
      'an empty gzip member and a copy of the trailer, sizes rewritten': (
        _v3(manifest, [
          ...member,
          ...GZipCodec().encode(const <int>[]),
          ...member.sublist(member.length - 8),
        ]),
        _craftedTailRefusal,
        maxBackupBytes,
      ),
      'an empty zlib stream and a copy of the trailer, sizes rewritten': (
        _v3(manifest, [
          ...member,
          ...ZLibCodec().encode(const <int>[]),
          ...member.sublist(member.length - 8),
        ]),
        _craftedTailRefusal,
        maxBackupBytes,
      ),
      'an empty member, junk and a copy of the trailer, sizes rewritten': (
        _v3(manifest, [
          ...member,
          ...GZipCodec().encode(const <int>[]),
          1,
          2,
          3,
          4,
          5,
          ...member.sublist(member.length - 8),
        ]),
        _craftedTailRefusal,
        maxBackupBytes,
      ),
      'trailing zero byte, sizes rewritten': (
        _v3(manifest, [...member, 0]),
        'backup_corrupt',
        maxBackupBytes,
      ),
      'trailing garbage, sizes rewritten': (
        _v3(manifest, [...member, 1, 2, 3]),
        'backup_corrupt',
        maxBackupBytes,
      ),
      'a trailing empty gzip member, sizes rewritten': (
        _v3(manifest, [...member, ...GZipCodec().encode(const <int>[])]),
        'backup_corrupt',
        maxBackupBytes,
      ),
      'a second copy of the member, sizes rewritten': (
        _v3(manifest, [...member, ...member]),
        isIn(['backup_corrupt', 'backup_length_mismatch']),
        maxBackupBytes,
      ),
      'corrupt stream: reserved block type': (
        _v3(manifest, reservedBlock),
        'backup_corrupt',
        maxBackupBytes,
      ),
      'corrupt stream: one byte changed': (
        _v3(manifest, flipped),
        isIn(['backup_corrupt', 'backup_truncated', 'backup_length_mismatch']),
        maxBackupBytes,
      ),
      'not a gzip member: the raw snapshot': (
        _v3(manifest, snapshot),
        'backup_corrupt',
        maxBackupBytes,
      ),
      'not a gzip member: a zlib stream': (
        _v3(manifest, ZLibCodec().encode(snapshot)),
        'backup_corrupt',
        maxBackupBytes,
      ),
      'declared snapshot size over the limit': (
        _v3(declaring(maxBackupBytes + 1), member),
        'backup_resource_limit',
        maxBackupBytes,
      ),
      'declared compressed size over the limit': (
        _frame('alkion-backup/3', {
          ...manifest,
          'compressed_bytes': maxBackupBytes + 1,
        }, member),
        'backup_resource_limit',
        maxBackupBytes,
      ),
      'actual snapshot over the limit': (
        _v3(manifest, oversized),
        'backup_resource_limit',
        declared,
      ),
      'decompression bomb over the limit': (
        _v3(manifest, bomb),
        'backup_resource_limit',
        declared,
      ),
      'decompression bomb over the declared size': (
        _v3(manifest, bomb),
        'backup_length_mismatch',
        maxBackupBytes,
      ),
      'file over the limit': (container, 'backup_resource_limit', 1024),
      'digest mismatch: declared digest': (
        _v3(
          declaring(declared, digest: sha256.convert([0]).toString()),
          member,
        ),
        'backup_digest_mismatch',
        maxBackupBytes,
      ),
      'digest mismatch: another snapshot of the declared length': (
        _v3(manifest, GZipCodec().encode(otherSnapshot)),
        'backup_digest_mismatch',
        maxBackupBytes,
      ),
      'manifest without compression': (
        _v3(_copy(manifest)..remove('compression'), member),
        'backup_manifest_invalid',
        maxBackupBytes,
      ),
      'manifest with another compression': (
        _v3({...manifest, 'compression': 'zstd'}, member),
        'backup_manifest_invalid',
        maxBackupBytes,
      ),
      'manifest snapshot size unlike the database length': (
        _v3({...manifest, 'snapshot_bytes': declared + 1}, member),
        'backup_manifest_invalid',
        maxBackupBytes,
      ),
      'manifest compressed size not a number': (
        _frame('alkion-backup/3', {
          ...manifest,
          'compressed_bytes': '${member.length}',
        }, member),
        'backup_manifest_invalid',
        maxBackupBytes,
      ),
      'version 3 header over a version 2 manifest': (
        _frame('alkion-backup/3', _uncompressedManifest(manifest, 2), snapshot),
        'backup_manifest_invalid',
        maxBackupBytes,
      ),
      'version 4': (
        _frame('alkion-backup/4', {...manifest, 'version': 4}, member),
        'backup_version_unsupported',
        maxBackupBytes,
      ),
      'a version number past any integer': (
        _frame('alkion-backup/99999999999999999999999', manifest, member),
        'backup_version_unsupported',
        maxBackupBytes,
      ),
    };

    final own = proof.supportRootOf(source);
    final ownBefore = _tree(own.path);
    final work = await Directory(p.join(temp.path, 'work')).create();
    for (final MapEntry(key: name, value: (bytes, category, bound))
        in cases.entries) {
      final input = await write('${name.replaceAll(' ', '-')}.bin', bytes);
      // Only that case is refused for its file length alone.
      if (name != 'file over the limit') {
        expect(bytes.length, lessThanOrEqualTo(bound), reason: name);
      }
      // No inspection copy: the work directory's parent does not exist, so
      // any copy would fail differently.
      final absent = Directory(p.join(temp.path, 'absent', 'work'));
      await expectLater(
        verifyBackupFile(input, workDirectory: absent, maxBytes: bound),
        _category(category),
        reason: name,
      );
      expect(absent.parent.existsSync(), isFalse, reason: name);
      // First-start restore: nothing is created at the target.
      final fresh = proof.supportRootOf(Directory(p.join(temp.path, 'fresh')));
      await expectLater(
        RestoreService(
          fresh,
          workDirectory: work,
          maxBytes: bound,
        ).restore(input),
        _category(category),
        reason: name,
      );
      expect(fresh.existsSync(), isFalse, reason: name);
      // Replace restore over its own profile: no byte of it changes and no
      // generation or staging file appears.
      await expectLater(
        RestoreService(
          own,
          workDirectory: work,
          maxBytes: bound,
        ).restore(input),
        _category(category),
        reason: name,
      );
      expect(_tree(own.path), ownBefore, reason: name);
      expect(work.listSync(), isEmpty, reason: name);
      expect(await input.readAsBytes(), bytes, reason: name);
    }
    // The intact container still restores over its own profile.
    final outcome = await RestoreService(
      own,
      workDirectory: work,
    ).restore(File(receipt.path));
    expect(outcome.mode, RestoreMode.replace);
    expect(work.listSync(), isEmpty);
  }, timeout: const Timeout(Duration(minutes: 4)));

  test('bytes after the gzip member are refused in every tested shape, while '
      'the same members without them pass the container checks', () async {
    final random = Random(11);
    final absent = Directory(p.join(temp.path, 'absent', 'work'));
    final emptyGzip = GZipCodec().encode(const <int>[]);
    final emptyZlib = ZLibCodec().encode(const <int>[]);
    const header = [0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 3];
    var pastDecoderAndTrailer = 0;
    for (var trial = 0; trial < 300; trial++) {
      // Sizes around the 64 KiB input step; random, zero and mixed bytes.
      final length =
          const [1, 100, 2000, 65535, 65536, 65537, 200000][random.nextInt(7)] +
          random.nextInt(50);
      final kind = random.nextInt(3);
      final snapshot = Uint8List.fromList(
        List.generate(
          length,
          (i) => switch (kind) {
            0 => random.nextInt(256),
            1 => 0,
            _ => i % 97 < 40 ? random.nextInt(256) : (i ~/ 97) & 0x3f,
          },
        ),
      );
      final manifest = <String, Object?>{
        'format': backupFormat,
        'version': 3,
        'created_at': '2026-12-05T00:00:00Z',
        'database': {
          'length': snapshot.length,
          'sha256': sha256.convert(snapshot).toString(),
        },
        'compression': backupCompression,
        'snapshot_bytes': snapshot.length,
      };
      final member = GZipCodec().encode(snapshot);
      final trailer = member.sublist(member.length - 8);
      // Every tail ends in a copy of the member's trailer.
      final tails = <String, List<int>>{
        'trailer copy': trailer,
        'header': header,
        'empty gzip member': emptyGzip,
        'empty zlib stream': emptyZlib,
        'two empty gzip members': [...emptyGzip, ...emptyGzip],
        'empty member and junk': [...emptyGzip, 1, 2, 3, 4, 5],
        'empty member and 200 junk bytes': [
          ...emptyGzip,
          ...List.filled(200, 9),
        ],
        'empty member and header': [...emptyGzip, ...header],
        'empty member and empty zlib stream': [...emptyGzip, ...emptyZlib],
      };
      for (final MapEntry(key: name, value: tail) in tails.entries) {
        final body = [
          ...member,
          ...tail,
          if (name != 'trailer copy') ...trailer,
        ];
        // The decoder alone, fed the body in one piece, takes many of these:
        // its output is the snapshot, and the last 8 bytes are the trailer.
        final decoded = BytesBuilder();
        try {
          final input = GZipCodec().decoder.startChunkedConversion(
            ByteConversionSink.withCallback(decoded.add),
          );
          input.add(body);
          input.close();
          if (decoded.length == snapshot.length) pastDecoderAndTrailer++;
        } on FormatException {
          // Refused by the decoder alone.
        }
        await expectLater(
          verifyBackupBytes(_v3(manifest, body), workDirectory: absent),
          _category(_craftedTailRefusal),
          reason: 'trial $trial, $name',
        );
      }
      // An intact member passes every container check and reaches the
      // inspection copy, which the absent work directory refuses.
      await expectLater(
        verifyBackupBytes(_v3(manifest, member), workDirectory: absent),
        throwsA(isA<FileSystemException>()),
        reason: 'trial $trial',
      );
    }
    expect(absent.parent.existsSync(), isFalse);
    expect(
      pastDecoderAndTrailer,
      greaterThan(0),
      reason: 'some tails must get past the decoder, or this pins nothing',
    );
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('the host verifier refuses a damaged version 3 file, reports the '
      'category and keeps the received bytes', () async {
    final (_, receipt, _) = await backedUp('host-damaged');
    final container = await File(receipt.path).readAsBytes();
    final (manifest, member) = _parts(container);
    for (final (name, bytes, category) in <(String, Uint8List, Object)>[
      (
        'unfinished-member',
        _v3(manifest, _craftedTail(member)),
        _craftedTailRefusal,
      ),
      (
        'empty-member-after',
        _v3(manifest, [...member, ...GZipCodec().encode(const <int>[])]),
        'backup_corrupt',
      ),
      (
        'truncated',
        Uint8List.sublistView(container, 0, container.length - 10),
        'backup_truncated',
      ),
    ]) {
      final input = await write('host-$name$backupExtension', bytes);
      final out = p.join(temp.path, 'received-$name');
      Object? refusal;
      try {
        await verifyReceivedBackup(input: input.path, output: out);
      } on StoreException catch (error) {
        refusal = error.category;
      }
      expect(refusal, category, reason: name);
      final failure =
          jsonDecode(await File(p.join(out, 'failure.json')).readAsString())
              as Map;
      expect(failure['result'], 'failed', reason: name);
      expect(failure['category'], refusal, reason: name);
      expect(
        File(p.join(out, 'verification.json')).existsSync(),
        isFalse,
        reason: name,
      );
      expect(
        await File(p.join(out, 'source.complete')).readAsBytes(),
        bytes,
        reason: name,
      );
      expect(await input.readAsBytes(), bytes, reason: name);
    }
  }, timeout: const Timeout(Duration(minutes: 2)));
}
