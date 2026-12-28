import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as sqlite;

import '../domain/evidence.dart';
import '../export/exclusive_publish.dart';
import '../identity/alkion_identity.dart';
import '../identity/directory_durability.dart';
import '../store/local_store.dart';
import '../store/schema.dart';
import '../store/sync_tables.dart';
import '../store/writing_connection.dart';

/// Manual Alkion backup container, version 3 (readers also accept 1 and 2).
///
/// Bytes: the ASCII line `alkion-backup/3`, one line of canonical local JSON
/// (the manifest), then exactly one gzip member holding the exact SQLite
/// snapshot bytes, with nothing after it. Versions 1 and 2 carry the snapshot
/// bytes uncompressed after the manifest line. The manifest records version,
/// tool, profile, generation, schema, boundary, covered-state inventory,
/// snapshot length and digest (always over the uncompressed snapshot),
/// exclusions and, from version 3, `compression`, `snapshot_bytes` and
/// `compressed_bytes`. Only a name without the `.partial-` prefix is ever
/// published, and only after its bytes are flushed.
const backupFormat = 'alkion-backup';
const backupVersion = 3;
const backupWriter = 'alkion-backup-writer/3';
const backupExtension = '.alkionbackup';

/// The bound on a backup file, on its declared sizes and on the snapshot a
/// version 3 container decompresses to.
const maxBackupBytes = 512 * 1024 * 1024;

/// Container versions this build reads. Any other is refused with
/// `backup_version_unsupported`, never guessed.
const readableBackupVersions = {1, 2, 3};

/// The only `compression` a version 3 manifest may declare.
const backupCompression = 'gzip';
final Uint8List _header = Uint8List.fromList(
  utf8.encode('$backupFormat/$backupVersion\n'),
);

/// Compressed input fed to the decoder per step. One step can expand to many
/// output pieces; each piece is checked against the bound before it is kept.
const _inflateStep = 64 * 1024;

/// The oldest snapshot schema this build restores (spec D7). Every older
/// snapshot, including every backup of a legacy profile, is refused in-app
/// with [backupTooOld] before any staging; the host receiving verifier still
/// inspects every known version and reports older ones as not restorable here.
const restorableUserVersion = 8;

/// In-app refusal of a backup, or of a pending restore's backup, older than
/// [restorableUserVersion].
const backupTooOld = 'restore_backup_too_old';

/// In-app refusal of a backup at [restorableUserVersion] or newer whose
/// snapshot the open-time legacy gate would refuse
/// ([LocalStore.legacyMarkerPresent]): rows without catalog data, the gate's
/// other legacy markers, or a stored draft or finish recovery with a block
/// without a catalog selection (catalog send follow-ups D4). Refused before
/// anything is staged, moved or selected; a pending restore an older build
/// staged is not judged here.
const backupLegacyProfile = 'restore_backup_legacy_profile';

/// The oldest snapshot schema a build with [registry] restores: dated
/// registries before version 8 model older builds, which restored any known
/// version.
int restorableSince(SchemaRegistry registry) =>
    registry.latestVersion >= restorableUserVersion ? restorableUserVersion : 1;

/// Whether a snapshot at [userVersion] (null when not recorded) can be
/// restored by a build with [registry].
bool restorableUserVersionFor(SchemaRegistry registry, Object? userVersion) =>
    userVersion is int && userVersion >= restorableSince(registry);

/// Named boundary observed by fault and crash qualification. Production
/// callers pass none.
typedef RecoveryCheckpoint = Future<void> Function(String phase);

/// What a backup intentionally does not carry, recorded in every manifest.
const backupExclusions = <String, String>{
  'credentials':
      'Alkion stores no account credentials or tokens; none are exported or imported',
  'installation_identity':
      'local-profile.json installation ID stays with its storage; restore assigns the target installation',
  'ownership_locks': 'lock files are process state',
  'sqlite_sidecars':
      '-wal/-shm files are not copied; committed WAL content is inside the snapshot',
  'other_generations':
      'fenced previous generations and restore staging stay on their storage',
  'exported_files': 'domain/history/transfer exports are separate artifacts',
  'os_notifications_alarms':
      'post-commit effects only; timer truth is local_state in the snapshot',
  'device_preferences': 'none are retained outside SQLite',
  'sync_state':
      'sync state, frozen changes, kept-aside server copies and the sync connection record are removed from the snapshot; a restored profile starts unconnected',
};

/// A recovery worker isolate failed without an error that could reach the
/// caller: it threw something that cannot be sent between isolates, or it
/// ended without a result. Nothing is known about the cause, so it reads as
/// unexpected; what the worker had written is kept as its checks left it.
const recoveryWorkerFailed = 'recovery_worker_failed';

/// Runs [computation] on a short-lived background isolate and returns its
/// result, which moves back without a copy. Backup creation, receiving
/// verification and restore staging do their byte work (file reads, gzip,
/// CRC-32, SHA-256) and their snapshot inspection and covered-state digests
/// through it, so the UI isolate keeps dispatching input while a large
/// backup is handled. An error thrown there is rethrown to the caller as the
/// same type: a [StoreException] keeps its category. One that cannot be sent
/// back, or a worker that ends without a result, arrives from
/// [Isolate.run] as a [RemoteError], an [Error] that `on Exception` callers
/// would miss; it is rethrown as a [StoreException] with
/// [recoveryWorkerFailed], never with the remote error's text.
///
/// The worker's copy of [computation] and everything it captures is taken
/// within this call, before it returns.
///
/// Call it from a top-level function whose parameters are everything the
/// computation needs: a closure captures its whole enclosing scope, and a
/// store, a checkpoint callback or a large unused buffer must never be
/// copied into the worker.
Future<R> runOffUiIsolate<R>(FutureOr<R> Function() computation) async {
  try {
    return await Isolate.run(computation, debugName: 'alkion-recovery');
  } on RemoteError {
    throw const StoreException(recoveryWorkerFailed);
  }
}

/// Covered state: every preserved table, rows in canonical form (BLOBs as
/// `{"blob_base64": ...}`) ordered by primary key. The rows are never changed
/// after construction, so each table digest is computed once.
final class CoveredState {
  CoveredState(this.tables, this.keys);
  final Map<String, List<Map<String, Object?>>> tables;
  final Map<String, List<String>> keys;
  final _tableDigests = <String, String>{};

  String tableDigest(String table) => _tableDigests[table] ??= sha256
      .convert(localBytes(tables[table]))
      .toString();

  /// Digest over the listed tables (all covered tables by default).
  String digest({Set<String> excluding = const {}}) => sha256
      .convert(
        localBytes({
          for (final table in tables.keys)
            if (!excluding.contains(table)) table: tableDigest(table),
        }),
      )
      .toString();

  int get rowCount =>
      tables.values.fold(0, (count, rows) => count + rows.length);

  Map<String, Object?> manifestInventory() => {
    'tables': {
      for (final table in tables.keys)
        table: {'rows': tables[table]!.length, 'sha256': tableDigest(table)},
    },
    'rows': rowCount,
    'sha256': digest(),
  };

  String rowKey(String table, Map<String, Object?> row) =>
      _rowKey(keys[table]!, row);
}

String _rowKey(List<String> keys, Map<String, Object?> row) =>
    jsonEncode([for (final key in keys) row[key]]);

Object? canonicalValue(Object? value) =>
    value is List ? {'blob_base64': base64.encode(value.cast<int>())} : value;

Object? sqlValue(Object? value) =>
    value is Map && value.length == 1 && value['blob_base64'] is String
    ? Uint8List.fromList(base64.decode(value['blob_base64'] as String))
    : value;

typedef SqlSelect = Future<List<Map<String, Object?>>> Function(String sql);

SqlSelect rawSelect(sqlite.Database db) =>
    (sql) async => [
      for (final row in db.select(sql)) Map<String, Object?>.from(row),
    ];

/// The covered tables' rows exactly as read (BLOBs as bytes, in read order)
/// and each table's primary key columns: what [coveredStateOf] turns into
/// [CoveredState]. Reading costs little; the canonical form, the order and
/// the digests are the CPU work, which a worker isolate can do.
final class CoveredRows {
  CoveredRows(this.tables, this.keys);
  final Map<String, List<Map<String, Object?>>> tables;
  final Map<String, List<String>> keys;
}

/// Reads the covered rows through one caller-provided snapshot context.
Future<CoveredRows> readCoveredRows(
  SqlSelect select, {
  Set<String> excluding = const {},
}) async {
  final version =
      (await select('PRAGMA user_version')).single.values.single as int;
  final coveredTables = preservedTablesAt(
    version,
  ).where((t) => !excluding.contains(t));
  final tables = <String, List<Map<String, Object?>>>{};
  final keys = <String, List<String>>{};
  for (final table in coveredTables) {
    final columns =
        (await select(
            'PRAGMA table_info($table)',
          )).where((column) => (column['pk'] as int) > 0).toList()
          ..sort((a, b) => (a['pk'] as int).compareTo(b['pk'] as int));
    keys[table] = [for (final column in columns) column['name'] as String];
    tables[table] = await select('SELECT * FROM $table');
  }
  return CoveredRows(tables, keys);
}

/// [rows] in canonical form, each table ordered by primary key.
CoveredState coveredStateOf(CoveredRows rows) {
  final tables = <String, List<Map<String, Object?>>>{
    for (final MapEntry(key: table, value: read) in rows.tables.entries)
      table:
          [
            for (final row in read)
              {
                for (final entry in row.entries)
                  entry.key: canonicalValue(entry.value),
              },
          ]..sort(
            (a, b) => _rowKey(
              rows.keys[table]!,
              a,
            ).compareTo(_rowKey(rows.keys[table]!, b)),
          ),
  };
  return CoveredState(tables, rows.keys);
}

/// Reads the covered state through one caller-provided snapshot context.
Future<CoveredState> readCoveredState(
  SqlSelect select, {
  Set<String> excluding = const {},
}) async => coveredStateOf(await readCoveredRows(select, excluding: excluding));

/// Schema/profile facts and covered state of one closed snapshot file.
final class SnapshotFacts {
  SnapshotFacts(this.schema, this.profile, this.state);
  final Map<String, Object?> schema;
  final Map<String, Object?> profile;
  final CoveredState state;
}

/// Inspects a single-file (rollback-journal mode) snapshot READONLY. Refuses
/// unknown/newer/corrupt schema, uncovered tables and non-writable metadata.
Future<SnapshotFacts> inspectSnapshot(
  String path,
  SchemaRegistry registry,
) async {
  sqlite.Database? db;
  try {
    db = sqlite.sqlite3.open(path, mode: sqlite.OpenMode.readOnly);
    Object? scalar(String sql) => db!.select(sql).single.values.single;
    final application = scalar('PRAGMA application_id');
    final version = scalar('PRAGMA user_version');
    if (application != alkionApplicationId || version is! int || version < 1) {
      throw const StoreException('backup_unknown_schema');
    }
    if (version > registry.latestVersion) {
      throw const StoreException('backup_newer_schema');
    }
    final migrations = [
      for (final row in db.select(
        'SELECT version,digest FROM schema_migrations ORDER BY version',
      ))
        {'version': row['version'], 'digest': row['digest']},
    ];
    final sqlDigest = schemaSqlDigest(
      db
          .select('SELECT sql FROM sqlite_master WHERE sql IS NOT NULL')
          .map((row) => row['sql'] as String),
    );
    if (migrations.length != version ||
        sqlDigest != registry.at(version).expectedSchemaDigest) {
      throw const StoreException('backup_unknown_schema');
    }
    for (var i = 0; i < migrations.length; i++) {
      if (migrations[i]['version'] != i + 1 ||
          migrations[i]['digest'] != registry.at(i + 1).digest) {
        throw const StoreException('backup_unknown_schema');
      }
    }
    if (scalar('PRAGMA integrity_check') != 'ok' ||
        db.select('PRAGMA foreign_key_check').isNotEmpty) {
      throw const StoreException('backup_corrupt');
    }
    final tables = db
        .select(
          "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'",
        )
        .map((row) => row['name'] as String);
    final expectedTables = preservedTablesAt(version);
    if (tables.length != expectedTables.length ||
        tables.any((table) => !expectedTables.contains(table))) {
      throw const StoreException('backup_uncovered_table');
    }
    final metadata = db.select('SELECT * FROM profile_state');
    if (metadata.length != 1 || metadata.single['write_state'] != 'writable') {
      throw const StoreException('backup_profile_invalid');
    }
    return SnapshotFacts(
      {
        'user_version': version,
        'application_id': application,
        'migrations': migrations,
        'sql_sha256': sqlDigest,
      },
      {
        'profile_id': metadata.single['profile_id'],
        'installation_id': metadata.single['installation_id'],
        'generation': metadata.single['generation'],
      },
      await readCoveredState(rawSelect(db)),
    );
  } on StoreException {
    rethrow;
  } on sqlite.SqliteException {
    throw const StoreException('backup_corrupt');
  } finally {
    db?.close();
  }
}

/// Whether the closed single-file snapshot at [path], which [inspectSnapshot]
/// accepted at [version], holds what the open-time gate refuses: the gate's
/// own rule ([LocalStore.legacyMarkerPresent]) over a READONLY connection.
/// A snapshot that cannot be opened or read is `backup_corrupt`, as in
/// [inspectSnapshot].
@visibleForTesting
bool snapshotHoldsLegacyMarker(String path, int version) {
  sqlite.Database? db;
  try {
    final open = db = sqlite.sqlite3.open(path, mode: sqlite.OpenMode.readOnly);
    return LocalStore.legacyMarkerPresent(version, (sql) => open.select(sql));
  } on sqlite.SqliteException {
    throw const StoreException('backup_corrupt');
  } finally {
    db?.close();
  }
}

/// A backup whose container, digests, schema, integrity, profile metadata and
/// complete covered inventory were all checked on the receiving side.
final class VerifiedBackup {
  VerifiedBackup._(
    this.manifest,
    this.manifestSha256,
    this.containerSha256,
    this.databaseBytes,
    this.facts,
  );
  final Map<String, Object?> manifest;
  final String manifestSha256;
  final String containerSha256;

  /// The exact uncompressed SQLite snapshot, whatever the container version.
  final Uint8List databaseBytes;
  final SnapshotFacts facts;
  String get profileId => facts.profile['profile_id'] as String;
  String get installationId => facts.profile['installation_id'] as String;
  int get generation => facts.profile['generation'] as int;
  String get createdAt => manifest['created_at'] as String;
  int get userVersion => facts.schema['user_version'] as int;

  /// Whether this build can restore it (spec D7).
  bool get restorableHere => userVersion >= restorableUserVersion;

  /// Receiving inspection is variant-neutral; an actual restore takes only the
  /// backups [AlkionVariant.restoresBackupOf] names.
  void requireWriterVariant() {
    final tool = manifest['tool'];
    if (tool is! Map ||
        !AlkionIdentity.current.restoresBackupOf(tool['application_id'])) {
      throw const StoreException('backup_foreign_variant');
    }
  }
}

/// Receiving-side verification of a backup file at any location.
///
/// In-app callers keep [restorableOnly]: a snapshot older than
/// [restorableSince] is refused with [backupTooOld] once the container and
/// its digest are checked, before an inspection copy is written, and one the
/// open-time legacy gate would refuse with [backupLegacyProfile] after every
/// other check of the inspection copy. Only the host receiving verifier and
/// a backup's own publication readback inspect every known version, and
/// they do not apply the gate's rule.
///
/// [maxBytes] bounds the file, its declared sizes and the decompressed
/// snapshot; only tests pass a smaller bound than [maxBackupBytes].
///
/// Everything, from the file type check and the read to the inventory
/// comparison, runs on a worker isolate ([runOffUiIsolate]), which reads the
/// file itself. The verified backup, its snapshot bytes included, moves back
/// without a copy.
Future<VerifiedBackup> verifyBackupFile(
  File file, {
  SchemaRegistry? schema,
  Directory? workDirectory,
  bool restorableOnly = true,
  int maxBytes = maxBackupBytes,
}) => _verifyFileOffUi(
  file.path,
  schema,
  workDirectory?.path,
  restorableOnly,
  maxBytes,
);

Future<VerifiedBackup> _verifyFileOffUi(
  String path,
  SchemaRegistry? schema,
  String? workDirectory,
  bool restorableOnly,
  int maxBytes,
) => runOffUiIsolate(
  () => _verifyFile(
    File(path),
    schema: schema,
    workDirectory: workDirectory == null ? null : Directory(workDirectory),
    restorableOnly: restorableOnly,
    maxBytes: maxBytes,
  ),
);

Future<VerifiedBackup> _verifyFile(
  File file, {
  SchemaRegistry? schema,
  Directory? workDirectory,
  bool restorableOnly = true,
  int maxBytes = maxBackupBytes,
}) async {
  if (FileSystemEntity.typeSync(file.path, followLinks: false) !=
      FileSystemEntityType.file) {
    throw const StoreException('backup_unreadable');
  }
  if (file.lengthSync() > maxBytes) {
    throw const StoreException('backup_resource_limit');
  }
  return _verifyBytes(
    await file.readAsBytes(),
    schema: schema,
    workDirectory: workDirectory,
    restorableOnly: restorableOnly,
    maxBytes: maxBytes,
  );
}

/// [verifyBackupFile] over bytes already read. Every container check,
/// including a version 3 decompression, runs in memory before an inspection
/// copy is written. The bytes are copied once into the worker isolate; the
/// app verifies files through [verifyBackupFile], whose worker reads them.
Future<VerifiedBackup> verifyBackupBytes(
  Uint8List bytes, {
  SchemaRegistry? schema,
  Directory? workDirectory,
  bool restorableOnly = true,
  int maxBytes = maxBackupBytes,
}) => _verifyBytesOffUi(
  bytes,
  schema,
  workDirectory?.path,
  restorableOnly,
  maxBytes,
);

Future<VerifiedBackup> _verifyBytesOffUi(
  Uint8List bytes,
  SchemaRegistry? schema,
  String? workDirectory,
  bool restorableOnly,
  int maxBytes,
) => runOffUiIsolate(
  () => _verifyBytes(
    bytes,
    schema: schema,
    workDirectory: workDirectory == null ? null : Directory(workDirectory),
    restorableOnly: restorableOnly,
    maxBytes: maxBytes,
  ),
);

Future<VerifiedBackup> _verifyBytes(
  Uint8List bytes, {
  SchemaRegistry? schema,
  Directory? workDirectory,
  bool restorableOnly = true,
  int maxBytes = maxBackupBytes,
}) async {
  final registry = schema ?? remoteRecoverySchemaRegistry();
  if (bytes.length > maxBytes) {
    throw const StoreException('backup_resource_limit');
  }
  final headerEnd = bytes.indexOf(10);
  final header = headerEnd < 0
      ? ''
      : latin1.decode(bytes.sublist(0, headerEnd), allowInvalid: true);
  final version = RegExp(r'^alkion-backup/(\d+)$').firstMatch(header);
  if (version == null) {
    throw const StoreException('backup_format_unsupported');
  }
  // An unparseable number is outside the allowlist too.
  final containerVersion = int.tryParse(version.group(1)!);
  if (!readableBackupVersions.contains(containerVersion)) {
    throw const StoreException('backup_version_unsupported');
  }
  final manifestEnd = bytes.indexOf(10, headerEnd + 1);
  if (manifestEnd < 0) {
    throw const StoreException('backup_truncated');
  }
  final manifestBytes = Uint8List.sublistView(
    bytes,
    headerEnd + 1,
    manifestEnd,
  );
  final body = Uint8List.sublistView(bytes, manifestEnd + 1);
  late final Map<String, Object?> manifest;
  late final int declaredLength;
  late final String declaredDigest;
  int? compressedLength;
  try {
    final decoded = jsonDecode(const Utf8Decoder().convert(manifestBytes));
    manifest = Map<String, Object?>.from(decoded as Map);
    if (manifest['format'] != backupFormat ||
        manifest['version'] != containerVersion ||
        !_sameBytes(localBytes(manifest), manifestBytes)) {
      throw const FormatException('manifest');
    }
    OperationInstant(manifest['created_at'] as String);
    final declared = manifest['database'] as Map;
    declaredLength = declared['length'] as int;
    declaredDigest = declared['sha256'] as String;
    if (containerVersion == 3) {
      // Versions 1 and 2 are read exactly as before; these fields carry no
      // meaning there.
      final snapshotLength = manifest['snapshot_bytes'] as int;
      compressedLength = manifest['compressed_bytes'] as int;
      if (manifest['compression'] != backupCompression ||
          snapshotLength != declaredLength ||
          snapshotLength < 0 ||
          compressedLength < 0) {
        throw const FormatException('compression');
      }
    }
  } on FormatException {
    throw const StoreException('backup_manifest_invalid');
  } on TypeError {
    throw const StoreException('backup_manifest_invalid');
  }
  final Uint8List database;
  if (compressedLength != null) {
    database = _inflateSnapshot(
      body,
      snapshotLength: declaredLength,
      compressedLength: compressedLength,
      maxBytes: maxBytes,
    );
  } else {
    if (body.length < declaredLength) {
      throw const StoreException('backup_truncated');
    }
    if (body.length != declaredLength) {
      throw const StoreException('backup_length_mismatch');
    }
    database = body;
  }
  if (sha256.convert(database).toString() != declaredDigest) {
    throw const StoreException('backup_digest_mismatch');
  }
  // An intact container that declares an older schema is refused before any
  // byte is written. A false declaration fails the schema check below.
  final declaredVersion = switch (manifest['schema']) {
    final Map schema => schema['user_version'],
    _ => null,
  };
  if (restorableOnly &&
      declaredVersion is int &&
      !restorableUserVersionFor(registry, declaredVersion)) {
    throw const StoreException(backupTooOld);
  }
  final work = await (workDirectory ?? Directory.systemTemp).createTemp(
    'alkion-backup-inspection-',
  );
  try {
    final path = p.join(work.path, 'inspection.sqlite');
    await File(path).writeAsBytes(database, flush: true);
    final facts = await inspectSnapshot(path, registry);
    if (restorableOnly &&
        !restorableUserVersionFor(registry, facts.schema['user_version'])) {
      throw const StoreException(backupTooOld);
    }
    if (!_canonicalEqual(manifest['profile'], facts.profile)) {
      throw const StoreException('backup_profile_mismatch');
    }
    if (!_canonicalEqual(manifest['schema'], facts.schema)) {
      throw const StoreException('backup_schema_mismatch');
    }
    if (!_canonicalEqual(
      manifest['inventory'],
      facts.state.manifestInventory(),
    )) {
      throw const StoreException('backup_inventory_mismatch');
    }
    // Plan D4: what the open-time gate would refuse is refused here, on the
    // inspection copy at the snapshot's own version, as the gate judges a
    // store before migrating it. Last, like the gate, so every check above
    // keeps its code. Only for the app's restore, and only at
    // [restorableUserVersion] or newer: no older snapshot is judged by it.
    final userVersion = facts.schema['user_version']! as int;
    if (restorableOnly &&
        userVersion >= restorableUserVersion &&
        snapshotHoldsLegacyMarker(path, userVersion)) {
      throw const StoreException(backupLegacyProfile);
    }
    return VerifiedBackup._(
      manifest,
      sha256.convert(manifestBytes).toString(),
      sha256.convert(bytes).toString(),
      // A version 1 or 2 snapshot is a view of the whole container; a
      // decompressed one is already its own buffer.
      compressedLength == null ? Uint8List.fromList(database) : database,
      facts,
    );
  } finally {
    await work.delete(recursive: true);
  }
}

/// The snapshot of a version 3 body, which must be exactly one gzip member
/// with nothing after it. Declared sizes are checked against [maxBytes] and
/// the actual body length before decompressing; the member is then
/// decompressed in steps, stopping as soon as the output would pass the
/// declared snapshot length; the final byte goes in on its own. A one-byte
/// sentinel member fed after the body must then decode on its own, and the
/// member's trailer (CRC-32 and length of the snapshot) must be the body's
/// last 8 bytes. These refuse every tested shape of bytes after the member;
/// against a crafted file the guarantee is the snapshot's exact length and
/// digest, which the caller checks.
Uint8List _inflateSnapshot(
  Uint8List body, {
  required int snapshotLength,
  required int compressedLength,
  required int maxBytes,
}) {
  if (snapshotLength > maxBytes || compressedLength > maxBytes) {
    throw const StoreException('backup_resource_limit');
  }
  if (body.length < compressedLength) {
    throw const StoreException('backup_truncated');
  }
  if (body.length != compressedLength) {
    throw const StoreException('backup_length_mismatch');
  }
  // Gzip: a 10-byte header (magic, deflate method), the deflate data, then
  // the 8-byte trailer. The decoder alone would also take a zlib stream.
  if (body.length < 18 || body[0] != 0x1f || body[1] != 0x8b || body[2] != 8) {
    throw const StoreException('backup_corrupt');
  }
  final output = _BoundedSnapshot(snapshotLength, maxBytes);
  final sentinel = Random.secure().nextInt(256);
  try {
    final input = GZipCodec().decoder.startChunkedConversion(output);
    // The last byte goes in on its own: within one add, the decoder drops
    // without an error whatever follows a member that decodes to nothing, so
    // an empty member could otherwise hide the bytes after it.
    final last = body.length - 1;
    for (var start = 0; start < last; start += _inflateStep) {
      input.add(
        Uint8List.sublistView(body, start, min(start + _inflateStep, last)),
      );
    }
    input.add(Uint8List.sublistView(body, last));
    if (output.length < snapshotLength) {
      throw const StoreException('backup_truncated');
    }
    // The body must end exactly where its member ends. A fresh member of one
    // random byte fed after it decodes on its own only then; after anything
    // else (an unfinished member, garbage) its bytes are read as part of
    // what came before, so the output is not the snapshot plus that byte.
    output.sentinel = true;
    input.add(GZipCodec().encode([sentinel]));
    input.close();
  } on FormatException {
    throw const StoreException('backup_corrupt');
  }
  if (output.length != snapshotLength + 1 ||
      output.at(snapshotLength) != sentinel) {
    throw const StoreException('backup_corrupt');
  }
  final snapshot = output.snapshot;
  // The sentinel still decodes after a complete empty member appended to the
  // body, so the member's own trailer (CRC-32 and length of the snapshot)
  // must close the body. (A member cut inside its trailer is already refused
  // above: the sentinel's bytes are read as the rest of that trailer.)
  final trailer = ByteData.sublistView(body, body.length - 8);
  if (trailer.getUint32(0, Endian.little) != _crc32(snapshot) ||
      trailer.getUint32(4, Endian.little) != (snapshotLength & 0xffffffff)) {
    throw const StoreException('backup_corrupt');
  }
  return snapshot;
}

/// Decompressed output kept only up to [snapshotLength] bytes (itself at most
/// [maxBytes]), plus one sentinel byte once [sentinel] is set. The piece that
/// would pass the snapshot is refused before it is kept:
/// `backup_resource_limit` once the output would also pass [maxBytes],
/// `backup_length_mismatch` otherwise; output past the sentinel byte means
/// the body did not end with its member (`backup_corrupt`). The buffer grows
/// with the actual output, so a small file declaring a large snapshot does
/// not allocate it up front.
final class _BoundedSnapshot implements Sink<List<int>> {
  _BoundedSnapshot(this.snapshotLength, this.maxBytes)
    : _buffer = Uint8List(min(snapshotLength + 1, 1 << 20));
  final int snapshotLength;
  final int maxBytes;

  /// Set once the whole body is fed: what follows is the sentinel member's.
  bool sentinel = false;
  Uint8List _buffer;
  int length = 0;

  @override
  void add(List<int> piece) {
    final end = length + piece.length;
    if (sentinel && end > snapshotLength + 1) {
      throw const StoreException('backup_corrupt');
    }
    if (!sentinel && end > snapshotLength) {
      throw StoreException(
        end > maxBytes ? 'backup_resource_limit' : 'backup_length_mismatch',
      );
    }
    if (end > _buffer.length) {
      final grown = Uint8List(
        min(snapshotLength + 1, max(end, _buffer.length * 2)),
      );
      grown.setRange(0, length, _buffer);
      _buffer = grown;
    }
    _buffer.setRange(length, end, piece);
    length = end;
  }

  @override
  void close() {}

  int at(int index) => _buffer[index];

  /// The first [snapshotLength] bytes.
  Uint8List get snapshot => Uint8List.sublistView(_buffer, 0, snapshotLength);
}

final Uint32List _crcTable = () {
  final table = Uint32List(256);
  for (var n = 0; n < 256; n++) {
    var c = n;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
    }
    table[n] = c;
  }
  return table;
}();

/// CRC-32 (ISO-HDLC, as in the gzip trailer) of [bytes].
int _crc32(Uint8List bytes) {
  var crc = 0xffffffff;
  for (var i = 0; i < bytes.length; i++) {
    crc = _crcTable[(crc ^ bytes[i]) & 0xff] ^ (crc >>> 8);
  }
  return crc ^ 0xffffffff;
}

/// Container bytes for [manifest] and the uncompressed snapshot [database]:
/// the `alkion-backup/3` header, the canonical manifest line and one gzip
/// member of [database], nothing after it. [manifest] must already carry the
/// snapshot length/digest (`database`, `snapshot_bytes`); `compressed_bytes`
/// is set here from the member written.
Uint8List backupContainer(Map<String, Object?> manifest, Uint8List database) {
  final member = GZipCodec().encode(database);
  return (BytesBuilder(copy: false)
        ..add(_header)
        ..add(localBytes({...manifest, 'compressed_bytes': member.length}))
        ..addByte(10)
        ..add(member))
      .takeBytes();
}

/// Manifest for a closed single-file snapshot that [inspectSnapshot] accepted.
/// [backupContainer] adds `compressed_bytes`.
Map<String, Object?> backupManifest({
  required SnapshotFacts facts,
  required Uint8List database,
  required String createdAt,
}) => {
  'format': backupFormat,
  'version': backupVersion,
  'created_at': createdAt,
  'tool': {
    'writer': backupWriter,
    'application_id': AlkionIdentity.applicationId,
    'sqlite_async': '0.14.7',
    'sqlite3_package': '3.5.0',
    'sqlite_native': sqlite.sqlite3.version.libVersion,
  },
  'profile': facts.profile,
  'schema': facts.schema,
  'boundary': {
    'coherence': 'sqlite_online_backup_single_owned_read_lease',
    'committed_wal_content': 'included',
    'durable_input': 'flushed_by_caller_before_snapshot',
    'uncommitted_keystrokes': 'excluded_no_durability_guarantee',
    'newer_work': 'work after this boundary is not in this backup',
  },
  'inventory': facts.state.manifestInventory(),
  'database': {
    'length': database.length,
    'sha256': sha256.convert(database).toString(),
  },
  'compression': backupCompression,
  'snapshot_bytes': database.length,
  'exclusions': backupExclusions,
};

final class BackupReceipt {
  const BackupReceipt(this.path, this.verified);
  final String path;
  final VerifiedBackup verified;
}

String _nonce() => List.generate(
  8,
  (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'),
).join();

void rejectLinkedPath(String path) {
  var current = p.rootPrefix(path);
  for (final part in p.split(path).skip(1)) {
    current = p.join(current, part);
    if (FileSystemEntity.typeSync(current, followLinks: false) ==
        FileSystemEntityType.link) {
      throw const StoreException('recovery_path_link');
    }
  }
}

Future<(Uint8List, String)> _containerOffUi(
  String snapshot,
  SchemaRegistry schema,
  String profileId,
  String createdAt,
) => runOffUiIsolate(
  () => _snapshotContainer(snapshot, schema, profileId, createdAt),
);

/// Container bytes and their SHA-256 for the closed [snapshot] of the
/// profile [profileId]: rollback-journal mode, READONLY inspection, then the
/// manifest and the gzip member over the snapshot bytes read here.
Future<(Uint8List, String)> _snapshotContainer(
  String snapshot,
  SchemaRegistry schema,
  String profileId,
  String createdAt,
) async {
  final raw = openSideWriter(snapshot);
  try {
    if (raw.select('PRAGMA journal_mode=DELETE').single.values.single !=
        'delete') {
      throw const StoreException('backup_snapshot_mode');
    }
    _withoutSyncState(raw);
  } finally {
    raw.close();
  }
  final facts = await inspectSnapshot(snapshot, schema);
  if (facts.profile['profile_id'] != profileId) {
    throw const StoreException('backup_profile_mismatch');
  }
  final database = await File(snapshot).readAsBytes();
  final bytes = backupContainer(
    backupManifest(facts: facts, database: database, createdAt: createdAt),
    database,
  );
  return (bytes, sha256.convert(bytes).toString());
}

/// Removes the sync state and the connection record from the private
/// snapshot copy (sync engine E11), in one transaction, with the freed
/// pages zeroed. A snapshot without them is left byte-identical.
void _withoutSyncState(sqlite.Database snapshot) {
  snapshot.execute('PRAGMA foreign_keys = ON');
  snapshot.execute('PRAGMA secure_delete = ON');
  snapshot.execute('BEGIN IMMEDIATE');
  try {
    purgeSyncState(snapshot);
    snapshot.execute('COMMIT');
  } catch (_) {
    if (!snapshot.autocommit) snapshot.execute('ROLLBACK');
    rethrow;
  }
}

/// Creates and durably publishes one manual backup of [store] into
/// [destination]. Callers flush owed durable input first. The snapshot uses
/// the T1-qualified online backup under the store's ordered ownership, so
/// committed WAL-only work is included and later writes are excluded. The
/// published file is re-read and verified like any received copy; this is
/// publication evidence, not proof that an off-device copy exists.
///
/// The snapshot runs in the store's own SQLite isolate; inspection, digests,
/// gzip and the readback verification run on worker isolates
/// ([runOffUiIsolate]). The UI isolate only writes the finished container,
/// publishes it and runs the [checkpoint]s.
Future<BackupReceipt> createBackup(
  LocalStore store,
  Directory destination, {
  RecoveryCheckpoint? checkpoint,
}) async {
  final directory = p.normalize(p.absolute(destination.path));
  rejectLinkedPath(directory);
  if (FileSystemEntity.typeSync(directory, followLinks: false) !=
      FileSystemEntityType.directory) {
    throw const StoreException('backup_destination_invalid');
  }
  final createdAt = OperationInstant.now().text;
  final nonce = _nonce();
  final stamp = createdAt.substring(0, 19).replaceAll(RegExp('[-:]'), '');
  final name =
      'alkion-backup-${store.profileId.substring(0, 8)}-${stamp}Z-${nonce.substring(0, 6)}$backupExtension';
  final target = p.join(directory, name);
  final work = Directory(p.join(directory, '.alkion-backup-work-$nonce'));
  final partial = File(p.join(directory, '.$name.partial-$nonce'));
  await work.create();
  try {
    final snapshot = p.join(work.path, 'snapshot.sqlite');
    await store.backupTo(snapshot);
    await checkpoint?.call('backup-snapshot');
    // Inspection, the manifest's digests, gzip and the container digest run
    // on a worker isolate, which reads the snapshot itself.
    final (bytes, containerSha256) = await _containerOffUi(
      snapshot,
      store.schema,
      store.profileId,
      createdAt,
    );
    final handle = await partial.open(mode: FileMode.writeOnly);
    try {
      final half = bytes.length ~/ 2;
      await handle.writeFrom(bytes, 0, half);
      await handle.flush();
      await checkpoint?.call('backup-partial-written');
      await handle.writeFrom(bytes, half);
      await handle.flush();
    } finally {
      await handle.close();
    }
    await checkpoint?.call('backup-before-publish');
    if (!publishExclusive(partial.path, target)) {
      throw const StoreException('backup_destination_exists');
    }
    await checkpoint?.call('backup-published');
    if (await partial.exists()) await partial.delete();
    flushDirectory(directory);
    // Publication evidence for this exact file, whatever the store's version.
    final verified = await verifyBackupFile(
      File(target),
      schema: store.schema,
      workDirectory: work,
      restorableOnly: false,
    );
    if (verified.containerSha256 != containerSha256) {
      throw const StoreException('backup_publication_mismatch');
    }
    return BackupReceipt(target, verified);
  } finally {
    // Only this writer's own unpublished temporary names are removed. A
    // published name is never removed or rewritten.
    if (await partial.exists()) {
      await partial.delete();
    }
    if (await work.exists()) {
      await work.delete(recursive: true);
    }
  }
}

bool _canonicalEqual(Object? a, Object? b) =>
    _sameBytes(localBytes(a), localBytes(b));

bool _sameBytes(List<int> a, List<int> b) {
  if (a.length != b.length) {
    return false;
  }
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) {
      return false;
    }
  }
  return true;
}
