import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as sqlite;
import 'package:uuid/uuid.dart';

import '../domain/evidence.dart';
import '../identity/alkion_profile.dart';
import '../identity/alkion_identity.dart';
import '../files/private_directory.dart';
import '../identity/directory_durability.dart';
import '../store/generation_selection.dart';
import '../store/local_store.dart';
import '../store/schema.dart';
import '../store/sync_tables.dart';
import '../store/writing_connection.dart';
import 'backup.dart';

const restoreIntentFormat = 'alkion-restore-intent/1';
const restoreJournalFormat = 'alkion-restore-journal/1';
const reconciliationFormat = 'alkion-restore-reconciliation/1';
const freshPreparationFormat = 'alkion-fresh-restore-preparation/1';

/// Null from [RestoreService.freshState] means an identity already exists.
final class FreshRestoreState {
  const FreshRestoreState({required this.canStartLocal, this.pending});
  final bool canStartLocal;
  final PendingRestore? pending;
  bool get canComplete => pending?.intent['staged'] is Map;
}

/// Review categories written into a restored generation. Every row of the
/// previous generation that the backup lacks or holds differently gets one
/// [newerWorkCategory] review with its exact bytes; nothing is merged,
/// replayed or discarded silently.
const newerWorkCategory = 'restore_newer_work';
const reconciliationCategory = 'restore_reconciliation';

/// Disposition of the single review recorded when the previous generation
/// could not be read: its newer work is an explicit unknown loss boundary.
const unknownNewerWork = 'unknown_previous_unreadable';

/// Why a pending restore was abandoned, journaled in the kept generation and
/// in its staging marker: the owner's explicit keep-current choice, or the
/// launch resolution of a restore whose backup this build cannot restore.
const explicitAbandonReason = 'explicit_keep_current_generation';
const unrestorableAbandonReason = 'backup_not_restorable_here';
const _abandonReasons = [explicitAbandonReason, unrestorableAbandonReason];

/// Never compared as newer work: metadata replaced by the selection itself.
const _selectionMetadata = {'profile_state', 'schema_migrations'};

enum RestoreMode { replace, fresh }

final class RestoreOutcome {
  const RestoreOutcome(this.intent);
  final Map<String, Object?> intent;
  String get restoreId => intent['restore_id'] as String;
  RestoreMode get mode => RestoreMode.values.byName(intent['mode'] as String);
  String get profileId => intent['profile_id'] as String;
  int get selectedGeneration => (intent['staged'] as Map)['generation'] as int;
  String get previousState => (intent['previous'] as Map)['state'] as String;
  Map<String, Object?> get reconciliation =>
      Map<String, Object?>.from(intent['reconciliation'] as Map);
}

/// One interrupted restore: durable intent, neither selected nor abandoned.
final class PendingRestore {
  const PendingRestore(this.restoreId, this.intent);
  final String restoreId;
  final Map<String, Object?> intent;
}

/// The previous generation as observed before staging. A readable one keeps
/// its covered rows as read; the staging worker turns them into covered
/// state, so the UI isolate never canonicalizes or hashes them.
final class _Previous {
  _Previous.readable(this.path, this.generation, this.rows)
    : category = null,
      evidence = null;
  _Previous.unreadable(this.category, this.evidence)
    : path = null,
      generation = null,
      rows = null;
  _Previous.absent()
    : path = null,
      generation = null,
      rows = null,
      category = null,
      evidence = null;
  final String? path;
  final int? generation;

  /// A readable generation's rows until [releaseRows].
  CoveredRows? rows;
  final String? category;
  final List<Map<String, Object?>>? evidence;

  bool get readable => path != null;

  /// Drops this isolate's reference to [rows] once a worker holds its own
  /// copy, so a replace restore does not keep them twice while it stages.
  void releaseRows() => rows = null;

  /// [state] is [rows] as covered state, null unless readable.
  Map<String, Object?> describe(CoveredState? state) => state != null
      ? {
          'state': 'readable',
          'path': path,
          'generation': generation,
          'covered_sha256': state.digest(excluding: const {'profile_state'}),
          'rows': state.rowCount,
        }
      : category != null
      ? {'state': 'unreadable', 'category': category, 'files': evidence}
      : {'state': 'absent'};
}

/// Manual restore onto Alkion staging, followed by one atomic generation
/// selection. Mutation stays closed for the whole procedure: the previous
/// store is read through the qualified opener, closed, then fenced and
/// deselected under the profile owner lock. No credential import, transport
/// or automatic replay exists.
final class RestoreService {
  RestoreService(
    this.supportRoot, {
    SchemaRegistry? schema,
    this.checkpoint,
    this.workDirectory,
    this.maxBytes = maxBackupBytes,
  }) : schema = schema ?? remoteRecoverySchemaRegistry();
  final Directory supportRoot;
  final SchemaRegistry schema;
  final RecoveryCheckpoint? checkpoint;
  final Directory? workDirectory;

  /// The bound [verifyBackupFile] applies; only tests pass a smaller one.
  final int maxBytes;

  /// Verifies [backup] on the receiving side, then restores it. The same
  /// profile is replaced with preservation and reconciliation; an empty
  /// support root receives the profile as separate storage; any other
  /// profile, a backup older than [restorableSince] ([backupTooOld]), a
  /// backup the open-time gate would refuse ([backupLegacyProfile], checked
  /// in verification before the previous store is opened) and a legacy
  /// profile ([legacyProfilePreserved]) are refused before a byte changes.
  /// Every container version this build reads restores the same way: a
  /// version 3 snapshot is decompressed and checked in memory first.
  Future<RestoreOutcome> restore(File backup) async {
    final verified = await verifyBackupFile(
      backup,
      schema: schema,
      workDirectory: workDirectory,
      maxBytes: maxBytes,
    );
    verified.requireWriterVariant();
    final existing = await AlkionProfile.existing(supportRoot: supportRoot);
    if (existing == null) {
      return _restoreFresh(verified);
    }
    if (existing.profileId != verified.profileId) {
      throw const StoreException('foreign_profile');
    }
    return _restoreReplace(existing, verified);
  }

  Future<RestoreOutcome> _restoreReplace(
    AlkionProfile profile,
    VerifiedBackup verified,
  ) async {
    final profileDirectory = await profile.profileDirectory(
      expectedProfileId: profile.profileId,
    );
    late final _Previous previous;
    LocalStore? store;
    try {
      store = await LocalStore.open(
        profile: profile,
        expectedProfileId: profile.profileId,
        schema: schema,
      );
    } on StoreException catch (error) {
      // A legacy profile is not an unreadable generation to replace: it stays
      // as found and leaves only through Start new (spec D2, D4). Nothing is
      // staged or selected.
      if (error.category == 'profile_in_use' ||
          error.category == legacyProfilePreserved) {
        rethrow;
      }
      previous = _Previous.unreadable(
        error.category,
        await _fileEvidence(profileDirectory),
      );
    } on GenerationSelectionException catch (error) {
      if (error.category == 'restore_interrupted') {
        rethrow;
      }
      previous = _Previous.unreadable(
        error.category,
        await _fileEvidence(profileDirectory),
      );
    }
    if (store != null) {
      try {
        // One read transaction: the reconciliation boundary, WAL included.
        // The rows stay as read; the staging worker canonicalizes them. They
        // are held only by [_Previous.rows], which staging releases once the
        // worker has its copy.
        previous = _Previous.readable(
          p.relative(store.path, from: profileDirectory),
          store.token.generation,
          await store.readTransaction(
            (tx) => readCoveredRows((sql) => tx.getAll(sql)),
          ),
        );
      } finally {
        await store.close();
      }
    }
    final restoreId = _newRestoreId();
    final intent = await _stage(
      profileDirectory,
      restoreId,
      RestoreMode.replace,
      profile.installationId,
      verified,
      previous,
    );
    return _select(profileDirectory, intent);
  }

  Future<RestoreOutcome> _restoreFresh(VerifiedBackup verified) async {
    final root = (await AlkionProfile.checkedRoot(
      supportRoot: supportRoot,
    )).path;
    _checkFreshTarget(root, verified.profileId);
    if (_readPreparation(root) == null &&
        Directory(root).existsSync() &&
        Directory(root)
            .listSync(followLinks: false)
            .any((entry) => p.basename(entry.path) != '.identity.lock')) {
      throw const StoreException('restore_target_not_empty');
    }
    final owner = _acquireFresh(root);
    try {
      if (File(p.join(root, 'local-profile.json')).existsSync()) {
        throw const StoreException('restore_source_changed');
      }
      return await _restoreFreshOwned(verified);
    } finally {
      owner.close();
    }
  }

  ProfileOwnership _acquireFresh(String root) {
    _readPreparation(root);
    final directory = _preparationDirectory(root);
    if (!Directory(directory).existsSync()) {
      claimPrivateDirectory(directory);
      flushDirectory(p.dirname(directory));
    }
    final path = p.join(directory, 'preparation.lock');
    rejectLinkedPath(path);
    try {
      return ProfileOwnership.acquire(path);
    } on FileSystemException {
      throw const StoreException('profile_in_use');
    }
  }

  Future<RestoreOutcome> _restoreFreshOwned(VerifiedBackup verified) async {
    final root = (await AlkionProfile.checkedRoot(
      supportRoot: supportRoot,
    )).path;
    final profileDirectory = p.join(root, 'profiles', verified.profileId);
    final preparation = await _prepareFresh(root, verified);
    final state = (await freshState())!;
    final resumable = state.canComplete ? state.pending!.restoreId : null;
    if (resumable != null) {
      final intent = _readIntent(profileDirectory, resumable);
      final outcome = await _select(profileDirectory, intent);
      await AlkionProfile.adoptRestored(
        supportRoot: Directory(root),
        profileId: verified.profileId,
        installationId: intent['installation_id'] as String,
      );
      return outcome;
    }
    await Directory(profileDirectory).create(recursive: true);
    rejectLinkedPath(profileDirectory);
    final installationId = preparation['installation_id'] as String;
    final intent = await _stage(
      profileDirectory,
      _newRestoreId(),
      RestoreMode.fresh,
      installationId,
      verified,
      _Previous.absent(),
    );
    final outcome = await _select(profileDirectory, intent);
    await checkpoint?.call('restore-before-identity');
    await AlkionProfile.adoptRestored(
      supportRoot: Directory(root),
      profileId: verified.profileId,
      installationId: installationId,
    );
    return outcome;
  }

  String _preparationDirectory(String root) =>
      p.join(freshPreparationDirectory(root, AlkionIdentity.applicationId));

  Map<String, Object?>? _readPreparation(String root) {
    final directory = _preparationDirectory(root);
    rejectLinkedPath(directory);
    final type = FileSystemEntity.typeSync(directory, followLinks: false);
    if (type == FileSystemEntityType.notFound) return null;
    if (type != FileSystemEntityType.directory) {
      throw const StoreException('fresh_restore_preparation_invalid');
    }
    for (final entry in Directory(directory).listSync(followLinks: false)) {
      if (![
        'preparation.json',
        'preparation.json.tmp',
        'preparation.lock',
      ].contains(p.basename(entry.path))) {
        throw const StoreException('fresh_restore_preparation_invalid');
      }
      rejectLinkedPath(entry.path);
      if (entry is! File) {
        throw const StoreException('fresh_restore_preparation_invalid');
      }
    }
    final published = File(p.join(directory, 'preparation.json'));
    final temporary = File('${published.path}.tmp');
    if (published.existsSync() &&
        temporary.existsSync() &&
        (temporary.lengthSync() > 16384 ||
            published.lengthSync() > 16384 ||
            temporary.readAsStringSync() != published.readAsStringSync())) {
      throw const StoreException('fresh_restore_preparation_invalid');
    }
    final file = published.existsSync() ? published : temporary;
    if (!file.existsSync()) {
      return null; // Claim interrupted before first bytes.
    }
    if (file.lengthSync() > 16384) {
      throw const StoreException('fresh_restore_preparation_invalid');
    }
    try {
      final value = Map<String, Object?>.from(
        jsonDecode(file.readAsStringSync()) as Map,
      );
      final uuid = RegExp(
        r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
      );
      final evidence = value['backup'] as Map;
      if (value['format'] != freshPreparationFormat ||
          value['support_root'] != root ||
          value['application_id'] != AlkionIdentity.applicationId ||
          !uuid.hasMatch(value['profile_id'] as String) ||
          !uuid.hasMatch(value['installation_id'] as String) ||
          !restoreIdPattern.hasMatch(value['request_id'] as String) ||
          !AlkionIdentity.current.restoresBackupOf(
            evidence['application_id'],
          ) ||
          !RegExp(
            r'^[a-f0-9]{64}$',
          ).hasMatch(evidence['container_sha256'] as String) ||
          !RegExp(
            r'^[a-f0-9]{64}$',
          ).hasMatch(evidence['manifest_sha256'] as String) ||
          !RegExp(
            r'^[a-f0-9]{64}$',
          ).hasMatch(evidence['inventory_sha256'] as String) ||
          evidence['profile_generation'] is! int ||
          (evidence['profile_generation'] as int) < 0 ||
          evidence['schema_user_version'] is! int ||
          (evidence['schema_user_version'] as int) < 1 ||
          (evidence['schema_user_version'] as int) > schema.latestVersion ||
          evidence.length != 7 ||
          value.length != 8) {
        throw const FormatException();
      }
      OperationInstant(value['created_at'] as String);
      OperationInstant(evidence['created_at'] as String);
      return value;
    } catch (_) {
      throw const StoreException('fresh_restore_preparation_invalid');
    }
  }

  void _checkFreshTarget(String root, String profileId) {
    rejectLinkedPath(root);
    final rootType = FileSystemEntity.typeSync(root, followLinks: false);
    if (rootType == FileSystemEntityType.notFound) return;
    if (rootType != FileSystemEntityType.directory) {
      throw const StoreException('restore_target_not_empty');
    }
    for (final entry in Directory(root).listSync(followLinks: false)) {
      final name = p.basename(entry.path);
      rejectLinkedPath(entry.path);
      if (['.identity.lock', 'local-profile.json.tmp'].contains(name) &&
          entry is File) {
        continue;
      }
      if (name != 'profiles' || entry is! Directory) {
        throw const StoreException('restore_target_not_empty');
      }
      final profiles = entry.listSync(followLinks: false);
      if (profiles.length != 1 ||
          p.basename(profiles.single.path) != profileId ||
          profiles.single is! Directory) {
        throw const StoreException('restore_target_not_empty');
      }
      for (final child in (profiles.single as Directory).listSync(
        followLinks: false,
      )) {
        rejectLinkedPath(child.path);
        if (![
          'generations',
          selectionFileName,
          '.store-owner.lock',
        ].contains(p.basename(child.path))) {
          throw const StoreException('restore_target_not_empty');
        }
      }
    }
  }

  Future<Map<String, Object?>> _prepareFresh(
    String root,
    VerifiedBackup verified,
  ) async {
    _checkFreshTarget(root, verified.profileId);
    final prior = _readPreparation(root);
    if (prior != null) {
      if (prior['profile_id'] != verified.profileId ||
          !_same(
            Map<String, Object?>.from(prior['backup'] as Map),
            _backupEvidence(verified),
          )) {
        throw const StoreException('fresh_restore_backup_mismatch');
      }
      return prior;
    }
    final directory = _preparationDirectory(root);
    if (!Directory(directory).existsSync()) {
      claimPrivateDirectory(directory);
      flushDirectory(p.dirname(directory));
    }
    final preparation = <String, Object?>{
      'format': freshPreparationFormat,
      'support_root': root,
      'application_id': AlkionIdentity.applicationId,
      'request_id': _newRestoreId(),
      'profile_id': verified.profileId,
      'installation_id': const Uuid().v4(),
      'created_at': OperationInstant.now().text,
      'backup': _backupEvidence(verified),
    };
    await _writeDurable(
      File(p.join(directory, 'preparation.json')),
      localBytes(preparation),
    );
    await checkpoint?.call('fresh-preparation');
    return preparation;
  }

  /// Inspect only the selected target and its variant-scoped preparation. No
  /// identity/store is created; incomplete preparation always blocks local start.
  Future<FreshRestoreState?> freshState() async {
    final root = (await AlkionProfile.checkedRoot(
      supportRoot: supportRoot,
    )).path;
    if (File(p.join(root, 'local-profile.json')).existsSync()) {
      await AlkionProfile.existing(supportRoot: supportRoot);
      return null;
    }
    final preparation = _readPreparation(root);
    final directory = _preparationDirectory(root);
    if (preparation == null) {
      // Empty claimed preparation is honest reselection, never an empty profile.
      if (Directory(directory).existsSync()) {
        return const FreshRestoreState(canStartLocal: false);
      }
      await AlkionProfile.existing(supportRoot: supportRoot);
      if (Directory(root).existsSync() &&
          Directory(
            root,
          ).listSync().any((e) => p.basename(e.path) != '.identity.lock')) {
        throw const StoreException('restore_target_not_empty');
      }
      return const FreshRestoreState(canStartLocal: true);
    }
    // A first-start restore an older build prepared from a backup this build
    // cannot restore is never completed (spec D7, S12). It leaves through
    // Start new, which moves the root and this preparation aside.
    if (!_restorable(
      preparation,
      invalid: 'fresh_restore_preparation_invalid',
    )) {
      throw const StoreException(backupTooOld);
    }
    final profileId = preparation['profile_id'] as String;
    _checkFreshTarget(root, profileId);
    final identityTemporary = File(p.join(root, 'local-profile.json.tmp'));
    if (identityTemporary.existsSync()) {
      final expected = jsonEncode({
        'version': 1,
        'application_id': AlkionIdentity.applicationId,
        'installation_id': preparation['installation_id'],
        'profile_id': profileId,
      });
      if (identityTemporary.lengthSync() > 4096 ||
          identityTemporary.readAsStringSync() != expected) {
        throw const StoreException('fresh_restore_preparation_invalid');
      }
    }
    final profileDirectory = p.join(root, 'profiles', profileId);
    final generations = Directory(
      p.join(profileDirectory, generationsDirectoryName),
    );
    final candidates = <PendingRestore>[];
    if (generations.existsSync()) {
      rejectLinkedPath(generations.path);
      for (final entry in generations.listSync(followLinks: false)) {
        final id = p.basename(entry.path);
        if (!restoreIdPattern.hasMatch(id) || entry is! Directory) {
          throw const StoreException('fresh_restore_preparation_invalid');
        }
        rejectLinkedPath(entry.path);
        final intentFile = File(p.join(entry.path, restoreIntentName));
        if (!intentFile.existsSync()) continue;
        if (intentFile.lengthSync() > 16384) {
          throw const StoreException('fresh_restore_preparation_invalid');
        }
        final intent = _readIntent(profileDirectory, id);
        if (intent['mode'] != 'fresh' ||
            intent['profile_id'] != profileId ||
            intent['installation_id'] != preparation['installation_id'] ||
            !_same(
              Map<String, Object?>.from(intent['backup'] as Map),
              Map<String, Object?>.from(preparation['backup'] as Map),
            ) ||
            (intent['staged'] as Map)['database'] !=
                p.relative(
                  generationDatabasePath(profileDirectory, id),
                  from: profileDirectory,
                )) {
          throw const StoreException('fresh_restore_preparation_invalid');
        }
        candidates.add(PendingRestore(id, intent));
      }
    }
    if (candidates.length > 1) {
      throw const StoreException('fresh_restore_preparation_invalid');
    }
    return FreshRestoreState(
      canStartLocal: false,
      pending: candidates.isEmpty
          ? PendingRestore(preparation['request_id'] as String, preparation)
          : candidates.single,
    );
  }

  Future<RestoreOutcome> completeFresh(String restoreId) async {
    final initial = await freshState();
    if (initial == null ||
        !initial.canComplete ||
        initial.pending?.restoreId != restoreId) {
      throw const StoreException('restore_not_pending');
    }
    final root = (await AlkionProfile.checkedRoot(
      supportRoot: supportRoot,
    )).path;
    final owner = _acquireFresh(root);
    try {
      return await _completeFreshOwned(restoreId);
    } finally {
      owner.close();
    }
  }

  Future<RestoreOutcome> _completeFreshOwned(String restoreId) async {
    final state = await freshState();
    final pending = state?.pending;
    if (pending == null ||
        !state!.canComplete ||
        pending.restoreId != restoreId) {
      throw const StoreException('restore_not_pending');
    }
    final intent = pending.intent;
    final root = (await AlkionProfile.checkedRoot(
      supportRoot: supportRoot,
    )).path;
    final directory = p.join(root, 'profiles', intent['profile_id'] as String);
    final outcome = await _select(directory, intent);
    await checkpoint?.call('restore-before-identity');
    await AlkionProfile.adoptRestored(
      supportRoot: Directory(root),
      profileId: intent['profile_id'] as String,
      installationId: intent['installation_id'] as String,
    );
    return outcome;
  }

  /// Writes the verified snapshot into a new generation directory and turns it
  /// into the next generation in one SQLite transaction: target installation,
  /// new generation, local state adopted into it with this installation's own
  /// answers to its one-time questions, carried restore lineage and
  /// one review per newer row of the previous generation.
  Future<Map<String, Object?>> _stage(
    String profileDirectory,
    String restoreId,
    RestoreMode mode,
    String installationId,
    VerifiedBackup verified,
    _Previous previous,
  ) async {
    final generations = Directory(
      p.join(profileDirectory, generationsDirectoryName),
    );
    await generations.create();
    rejectLinkedPath(generations.path);
    final directory = Directory(
      generationDirectory(profileDirectory, restoreId),
    );
    if (directory.existsSync()) {
      throw const StoreException('restore_id_collision');
    }
    await directory.create();
    final database = p.join(directory.path, generationDatabaseName);
    final partial = File('$database.partial');
    await partial.writeAsBytes(verified.databaseBytes, flush: true);
    flushFile(partial.path);
    await partial.rename(database);
    flushDirectory(directory.path);
    flushDirectory(generations.path);
    flushDirectory(profileDirectory);
    await checkpoint?.call('restore-staged-bytes');
    final previousGeneration = previous.generation;
    final generation =
        max(
          previousGeneration == null ? 0 : previousGeneration + 1,
          verified.generation,
        ) +
        1;
    final now = OperationInstant.now().text;
    // The staged snapshot's covered state, its comparison with the verified
    // backup, the reconciliation and the staged digests run on a worker
    // isolate. Small values cross into it, plus a replace restore's previous
    // rows as read; never the snapshot bytes, which the worker reads from
    // the staged file.
    final staging = _stageOffUi(
      _Staging(
        database: database,
        directory: directory.path,
        restoreId: restoreId,
        mode: mode.name,
        installationId: installationId,
        generation: generation,
        now: now,
        profileId: verified.profileId,
        backupInstallationId: verified.installationId,
        backupGeneration: verified.generation,
        backupCoveredSha256: verified.facts.state.digest(),
        backupEvidence: _backupEvidence(verified),
        previous: previous,
      ),
    );
    // The worker copied the previous rows when it was spawned, within the
    // call above; this isolate needs them no more.
    previous.releaseRows();
    final staged = await staging;
    final intent = <String, Object?>{
      'format': restoreIntentFormat,
      'restore_id': restoreId,
      'mode': mode.name,
      'profile_id': verified.profileId,
      'installation_id': installationId,
      'created_at': now,
      'backup': _backupEvidence(verified),
      'staged': {
        'database': p.relative(database, from: profileDirectory),
        'sha256': staged.sha256,
        'inventory_sha256': staged.inventory,
        'generation': generation,
      },
      'previous': staged.previous,
      'reconciliation': staged.reconciliation,
    };
    if (mode == RestoreMode.fresh) {
      await _writeDurable(
        File(p.join(directory.path, restoreIntentName)),
        localBytes(intent),
      );
    }
    await checkpoint?.call('restore-staged');
    return intent;
  }

  /// Takes the profile owner lock, records the durable intent, then fences
  /// the previous generation and switches the selection.
  Future<RestoreOutcome> _select(
    String profileDirectory,
    Map<String, Object?> intent,
  ) async {
    final restoreId = intent['restore_id'] as String;
    final owner = _acquire(profileDirectory);
    try {
      final file = File(
        p.join(
          generationDirectory(profileDirectory, restoreId),
          restoreIntentName,
        ),
      );
      if (!file.existsSync()) {
        await _writeDurable(file, localBytes(intent));
      }
      await checkpoint?.call('restore-intent');
      await _finish(profileDirectory, intent);
      return RestoreOutcome(intent);
    } finally {
      owner.close();
    }
  }

  /// Requires the owner lock. Idempotent across interruption.
  Future<void> _finish(
    String profileDirectory,
    Map<String, Object?> intent,
  ) async {
    final restoreId = intent['restore_id'] as String;
    final directory = generationDirectory(profileDirectory, restoreId);
    final staged = intent['staged'] as Map;
    final expectedPath = p.relative(
      generationDatabasePath(profileDirectory, restoreId),
      from: profileDirectory,
    );
    if (staged['database'] != expectedPath) {
      throw const StoreException('restore_staging_changed');
    }
    rejectLinkedPath(p.join(profileDirectory, expectedPath));
    if (FileSystemEntity.typeSync(
          p.join(profileDirectory, expectedPath),
          followLinks: false,
        ) !=
        FileSystemEntityType.file) {
      throw const StoreException('restore_staging_changed');
    }
    if (await _fileDigest(p.join(profileDirectory, staged['database'])) !=
        staged['sha256']) {
      throw const StoreException('restore_staging_changed');
    }
    final previous = intent['previous'] as Map;
    if (previous['state'] == 'readable') {
      try {
        await _fenceOffUi(
          p.join(profileDirectory, previous['path'] as String),
          previous['covered_sha256'] as String,
          previous['generation'] as int,
        );
      } on StoreException catch (error) {
        if (error.category == 'restore_source_changed') {
          await _writeDurable(
            File(p.join(directory, restoreAbandonedName)),
            localBytes({
              'restore_id': restoreId,
              'reason': 'restore_source_changed',
              'at': OperationInstant.now().text,
            }),
          );
        }
        rethrow;
      }
      await checkpoint?.call('restore-fenced');
    }
    // A prior selection interrupted before its marker stays completed, not
    // pending, once this selection replaces it.
    final prior = selectedRestoreId(profileDirectory);
    final priorMarker = prior == null
        ? null
        : File(
            p.join(
              generationDirectory(profileDirectory, prior),
              restoreSelectedName,
            ),
          );
    if (prior != restoreId &&
        priorMarker != null &&
        !priorMarker.existsSync()) {
      await _writeDurable(
        priorMarker,
        localBytes({
          'restore_id': prior,
          'selected_at': 'before:${OperationInstant.now().text}',
        }),
      );
    }
    await _writeDurable(
      File(p.join(profileDirectory, selectionFileName)),
      localBytes({
        'format': selectionFormat,
        'version': 1,
        'restore_id': restoreId,
      }),
    );
    await checkpoint?.call('restore-selected');
    await _writeDurable(
      File(p.join(directory, restoreSelectedName)),
      localBytes({
        'restore_id': restoreId,
        'selected_at': OperationInstant.now().text,
      }),
    );
  }

  /// Interrupted restores of the existing profile, oldest ID first: what the
  /// interrupted-restore screen offers at launch. Restores an older build
  /// staged from a backup this build cannot restore are first resolved by
  /// [abandonUnrestorable], so they are never offered for completion.
  Future<List<PendingRestore>> pending() async {
    await abandonUnrestorable();
    final profile = await AlkionProfile.existing(supportRoot: supportRoot);
    if (profile == null) {
      return const [];
    }
    final directory = await profile.profileDirectory(
      expectedProfileId: profile.profileId,
    );
    return [
      for (final id in pendingRestoreIds(directory))
        PendingRestore(id, _readIntent(directory, id)),
    ];
  }

  /// Spec D7, S12: at launch, before any store opens, a pending restore whose
  /// backup predates [restorableSince] (only an older build staged one) is
  /// abandoned through [abandon]'s path, recorded with its own reason
  /// [unrestorableAbandonReason]. The kept generation is then judged on open
  /// like any other. Returns the abandoned restore IDs, the notice; empty when
  /// there is nothing to resolve, so a repeated call changes nothing. A
  /// restore whose abandonment is refused stays pending, and [complete] still
  /// refuses it. An intent without valid backup evidence is never abandoned
  /// here: it refuses the call as `restore_intent_invalid`.
  Future<List<String>> abandonUnrestorable() async {
    final profile = await AlkionProfile.existing(supportRoot: supportRoot);
    if (profile == null) return const [];
    final directory = await profile.profileDirectory(
      expectedProfileId: profile.profileId,
    );
    // Every pending intent is read first: an invalid one refuses the whole
    // resolution before anything is abandoned.
    final unrestorable = [
      for (final id in pendingRestoreIds(directory))
        if (!_restorable(_readIntent(directory, id))) id,
    ];
    final abandoned = <String>[];
    for (final id in unrestorable) {
      try {
        await _abandon(id, unrestorableAbandonReason);
        abandoned.add(id);
      } on Exception {
        // Left pending with its bytes: the screen still offers keep current.
      }
    }
    return abandoned;
  }

  /// Explicitly completes an interrupted restore from its verified staging.
  Future<RestoreOutcome> complete(String restoreId) async {
    final (directory, intent) = await _pendingIntent(restoreId);
    final restorable = _restorable(intent);
    if (!AlkionIdentity.current.restoresBackupOf(
      (intent['backup'] as Map)['application_id'],
    )) {
      throw const StoreException('backup_foreign_variant');
    }
    if (!restorable) {
      throw const StoreException(backupTooOld);
    }
    final owner = _acquire(directory);
    try {
      await _finish(directory, intent);
    } finally {
      owner.close();
    }
    return RestoreOutcome(intent);
  }

  /// Explicitly keeps the current generation: removes this restore's own fence
  /// (generation stays advanced, so earlier tokens remain stale), journals the
  /// decision there and marks the restore abandoned. Staging is retained.
  Future<void> abandon(String restoreId) =>
      _abandon(restoreId, explicitAbandonReason);

  /// [abandon]'s path, journaled and marked with [reason]. A decision
  /// already committed for this restore, with either known reason, is
  /// completed as journaled: its marker records that reason.
  Future<void> _abandon(String restoreId, String reason) async {
    final (directory, _) = await _pendingIntent(restoreId);
    final owner = _acquire(directory);
    var markerReason = reason;
    try {
      // Re-read identity, intent and pending selection while holding ownership.
      final (lockedDirectory, intent) = await _pendingIntent(restoreId);
      if (lockedDirectory != directory) {
        throw const StoreException('foreign_profile');
      }
      if (pendingRestoreIds(directory).any((id) => id != restoreId)) {
        throw const StoreException('restore_source_changed');
      }
      final staged = intent['staged'] as Map;
      final stagedPath = p.relative(
        generationDatabasePath(directory, restoreId),
        from: directory,
      );
      if (staged['database'] != stagedPath) {
        throw const StoreException('restore_staging_changed');
      }
      final stagedFile = p.join(directory, stagedPath);
      rejectLinkedPath(stagedFile);
      if (FileSystemEntity.typeSync(stagedFile, followLinks: false) !=
              FileSystemEntityType.file ||
          await _fileDigest(stagedFile) != staged['sha256']) {
        throw const StoreException('restore_staging_changed');
      }
      final previous = intent['previous'] as Map;
      // Both covered-state reads and the decision's transaction run on
      // worker isolates; the checkpoint follows the committed decision.
      await _checkAbandonStagingOffUi(stagedFile, intent, previous, restoreId);
      if (previous['state'] == 'readable') {
        final selected = selectedRestoreId(directory);
        final selectedPath = selected == null
            ? generationDatabaseName
            : p.relative(
                generationDatabasePath(directory, selected),
                from: directory,
              );
        if (previous['path'] != selectedPath ||
            previous['generation'] is! int ||
            (previous['generation'] as int) < 1) {
          throw const StoreException('restore_source_changed');
        }
        final path = p.join(directory, selectedPath);
        rejectLinkedPath(path);
        if (FileSystemEntity.typeSync(path, followLinks: false) !=
            FileSystemEntityType.file) {
          throw const StoreException('restore_source_changed');
        }
        markerReason = await _journalAbandonOffUi(
          path,
          intent,
          previous,
          restoreId,
          reason,
          stagedPath,
        );
        await checkpoint?.call('restore-abandon-committed');
      }
      await _writeDurable(
        File(
          p.join(
            generationDirectory(directory, restoreId),
            restoreAbandonedName,
          ),
        ),
        localBytes({
          'restore_id': restoreId,
          'reason': markerReason,
          'at': OperationInstant.now().text,
        }),
      );
    } finally {
      owner.close();
    }
  }

  Future<(String, Map<String, Object?>)> _pendingIntent(
    String restoreId,
  ) async {
    final profile = await AlkionProfile.existing(supportRoot: supportRoot);
    if (profile == null || !restoreIdPattern.hasMatch(restoreId)) {
      throw const StoreException('restore_not_pending');
    }
    final directory = await profile.profileDirectory(
      expectedProfileId: profile.profileId,
    );
    if (!pendingRestoreIds(directory).contains(restoreId)) {
      throw const StoreException('restore_not_pending');
    }
    final intent = _readIntent(directory, restoreId);
    if (intent['profile_id'] != profile.profileId ||
        intent['installation_id'] != profile.installationId) {
      throw const StoreException('foreign_profile');
    }
    return (directory, intent);
  }

  /// Whether the backup evidence recorded in [record] (an intent, or a
  /// validated preparation) names a snapshot this build restores (spec D7).
  /// Missing or malformed evidence is never read as "too old": it is refused
  /// as [invalid].
  bool _restorable(
    Map<String, Object?> record, {
    String invalid = 'restore_intent_invalid',
  }) {
    final backup = record['backup'];
    final version = backup is Map ? backup['schema_user_version'] : null;
    if (version is! int) throw StoreException(invalid);
    return restorableUserVersionFor(schema, version);
  }

  ProfileOwnership _acquire(String profileDirectory) {
    final path = p.join(profileDirectory, '.store-owner.lock');
    rejectLinkedPath(path);
    try {
      return ProfileOwnership.acquire(path);
    } on FileSystemException {
      throw const StoreException('profile_in_use');
    }
  }
}

/// What the staging worker needs, all plain values: never the verified
/// backup's snapshot bytes, a store or a checkpoint callback.
final class _Staging {
  _Staging({
    required this.database,
    required this.directory,
    required this.restoreId,
    required this.mode,
    required this.installationId,
    required this.generation,
    required this.now,
    required this.profileId,
    required this.backupInstallationId,
    required this.backupGeneration,
    required this.backupCoveredSha256,
    required this.backupEvidence,
    required this.previous,
  });
  final String database;
  final String directory;
  final String restoreId;
  final String mode;
  final String installationId;
  final int generation;
  final String now;
  final String profileId;
  final String backupInstallationId;
  final int backupGeneration;
  final String backupCoveredSha256;
  final Map<String, Object?> backupEvidence;
  final _Previous previous;
}

/// The staged generation's reconciliation, inventory digest, file digest and
/// the previous generation's description, as the intent records them.
typedef _Staged = ({
  Map<String, Object?> reconciliation,
  String inventory,
  String sha256,
  Map<String, Object?> previous,
});

Future<_Staged> _stageOffUi(_Staging staging) =>
    runOffUiIsolate(() => _stageDatabase(staging));

/// Turns the staged snapshot into the next generation in one SQLite
/// transaction (see [RestoreService._stage]), then flushes its directory and
/// digests the staged file. Runs on a worker isolate.
Future<_Staged> _stageDatabase(_Staging staging) async {
  final _Staging(
    :database,
    :restoreId,
    :installationId,
    :generation,
    :now,
    :previous,
  ) = staging;
  final db = openSideWriter(database);
  late final Map<String, Object?> reconciliation;
  late final String stagedInventory;
  late final Map<String, Object?> described;
  try {
    db.execute('PRAGMA foreign_keys = ON');
    db.execute('PRAGMA synchronous = FULL');
    final backup = await readCoveredState(rawSelect(db));
    if (backup.digest() != staging.backupCoveredSha256) {
      throw const StoreException('restore_staging_mismatch');
    }
    final rows = previous.rows;
    if (previous.readable && rows == null) {
      // The rows were released before this worker copied them.
      throw StateError('previous rows released before staging');
    }
    final previousState = rows == null ? null : coveredStateOf(rows);
    described = previous.describe(previousState);
    final plan = _reconcile(previousState, backup, restoreId, now);
    if (previous.category != null) {
      // Newer work of an unreadable previous generation is unknown, not
      // absent: an undecided review keeps it visible and gates transport.
      plan.counts[unknownNewerWork] = 1;
      plan.reviews.add({
        'profile_id': staging.profileId,
        'review_id': _reviewId(restoreId, unknownNewerWork, ''),
        'family': null,
        'operation_id': null,
        'category': newerWorkCategory,
        'evidence_bytes': {
          'blob_base64': base64.encode(
            localBytes({
              'format': reconciliationFormat,
              'restore_id': restoreId,
              'table': null,
              'key': const <Object?>[],
              'disposition': unknownNewerWork,
              'previous_row': null,
              'backup_row': null,
              'previous': described,
            }),
          ),
        },
        'created_at': now,
      });
    }
    reconciliation = {
      'newer_work': previousState == null
          ? (previous.category == null
                ? 'none_no_previous_generation'
                : unknownNewerWork)
          : plan.reviews.isEmpty
          ? 'none'
          : 'retained_for_review',
      'counts': plan.counts,
      'carried_restore_lineage': {
        for (final entry in plan.carry.entries) entry.key: entry.value.length,
      },
    };
    final adoptedFrom = {
      for (final row in backup.tables['local_state']!) row['generation'],
    }.toList()..sort((a, b) => (a as int).compareTo(b as int));
    db.execute('BEGIN IMMEDIATE');
    try {
      db.execute(
        "UPDATE profile_state SET installation_id=?, generation=?, write_state='writable' WHERE singleton=1",
        [installationId, generation],
      );
      db.execute('UPDATE local_state SET generation=?', [generation]);
      _keepInstallationSettings(
        db,
        previousState,
        generation: generation,
        ownBackup: installationId == staging.backupInstallationId,
      );
      // Sync engine E11: the restored profile starts unconnected. A backup
      // of this build carries no sync state; one that does loses it here.
      db.execute('PRAGMA secure_delete = ON');
      purgeSyncState(db);
      for (final entry in plan.carry.entries) {
        for (final row in entry.value) {
          _insert(db, entry.key, row);
        }
      }
      for (final row in plan.reviews) {
        _insert(db, 'reviews', row);
      }
      _insert(db, 'reviews', {
        'profile_id': staging.profileId,
        'review_id': _reviewId(restoreId, 'summary', ''),
        'family': null,
        'operation_id': null,
        'category': reconciliationCategory,
        'evidence_bytes': {
          'blob_base64': base64.encode(
            localBytes({
              'format': reconciliationFormat,
              'restore_id': restoreId,
              'previous': described,
              ...reconciliation,
            }),
          ),
        },
        'created_at': now,
      });
      _insert(db, 'restore_journal', {
        'profile_id': staging.profileId,
        'restore_id': restoreId,
        'entry_id': 'selection',
        'from_generation': previous.generation ?? 0,
        'to_generation': generation,
        'entry_bytes': {
          'blob_base64': base64.encode(
            localBytes({
              'format': restoreJournalFormat,
              'restore_id': restoreId,
              'mode': staging.mode,
              'backup': staging.backupEvidence,
              'previous': described,
              'adopted': {
                'installation_id_from': staging.backupInstallationId,
                'installation_id_to': installationId,
                'backup_generation': staging.backupGeneration,
                'local_state_generations_from': adoptedFrom,
                'generation_to': generation,
              },
              'reconciliation': reconciliation,
              'credentials': 'none_imported',
              'transport': 'none_started',
            }),
          ),
        },
        'created_at': now,
      });
      db.execute('COMMIT');
    } catch (_) {
      if (!db.autocommit) {
        db.execute('ROLLBACK');
      }
      rethrow;
    }
    if (db.select('PRAGMA integrity_check').single.values.single != 'ok' ||
        db.select('PRAGMA foreign_key_check').isNotEmpty) {
      throw const StoreException('restore_staging_corrupt');
    }
    stagedInventory = (await readCoveredState(rawSelect(db))).digest();
  } finally {
    db.close();
  }
  flushDirectory(staging.directory);
  return (
    reconciliation: reconciliation,
    inventory: stagedInventory,
    sha256: await _fileDigest(database),
    previous: described,
  );
}

Future<void> _fenceOffUi(String path, String coveredSha256, int generation) =>
    runOffUiIsolate(() => _fence(path, coveredSha256, generation));

Future<void> _checkAbandonStagingOffUi(
  String stagedFile,
  Map<String, Object?> intent,
  Map previous,
  String restoreId,
) => runOffUiIsolate(
  () => _checkAbandonStaging(stagedFile, intent, previous, restoreId),
);

/// Before an abandonment: the staged generation still holds exactly what
/// [intent] recorded, including its selection journal entry's source
/// boundary. Runs on a worker isolate.
Future<void> _checkAbandonStaging(
  String stagedFile,
  Map<String, Object?> intent,
  Map previous,
  String restoreId,
) async {
  final staged = intent['staged'] as Map;
  final stagedDb = sqlite.sqlite3.open(
    stagedFile,
    mode: sqlite.OpenMode.readOnly,
  );
  try {
    final stagedState = await readCoveredState(rawSelect(stagedDb));
    final metadata = stagedState.tables['profile_state']!.single;
    if (metadata['profile_id'] != intent['profile_id'] ||
        metadata['installation_id'] != intent['installation_id'] ||
        metadata['generation'] != staged['generation'] ||
        stagedState.digest() != staged['inventory_sha256']) {
      throw const StoreException('restore_staging_changed');
    }
    // Staging already carries the immutable source boundary from the
    // original selection transaction. The pending intent must still agree.
    final selection = stagedState.tables['restore_journal']!
        .where(
          (entry) =>
              entry['restore_id'] == restoreId &&
              entry['entry_id'] == 'selection',
        )
        .singleOrNull;
    if (selection == null) {
      throw const StoreException('restore_staging_changed');
    }
    final evidence =
        jsonDecode(
              utf8.decode(
                base64.decode(
                  (selection['entry_bytes'] as Map)['blob_base64'] as String,
                ),
              ),
            )
            as Map;
    if (selection['from_generation'] != (previous['generation'] ?? 0) ||
        selection['to_generation'] != staged['generation'] ||
        evidence['restore_id'] != restoreId ||
        evidence['mode'] != intent['mode'] ||
        !_same(
          Map<String, Object?>.from(evidence['previous'] as Map),
          Map<String, Object?>.from(previous),
        )) {
      throw const StoreException('restore_source_changed');
    }
  } finally {
    stagedDb.close();
  }
}

Future<String> _journalAbandonOffUi(
  String path,
  Map<String, Object?> intent,
  Map previous,
  String restoreId,
  String reason,
  String stagedPath,
) => runOffUiIsolate(
  () => _journalAbandon(path, intent, previous, restoreId, reason, stagedPath),
);

/// Journals the abandonment in the kept generation at [path] in one
/// transaction, after checking its covered state against the boundary
/// recorded before staging, and returns the reason the marker records. A
/// decision already committed for this restore is checked and kept, and its
/// own reason returned. Runs on a worker isolate.
Future<String> _journalAbandon(
  String path,
  Map<String, Object?> intent,
  Map previous,
  String restoreId,
  String reason,
  String stagedPath,
) async {
  var markerReason = reason;
  final db = openSideWriter(path);
  try {
    db.execute('PRAGMA foreign_keys = ON');
    db.execute('PRAGMA synchronous = FULL');
    db.execute('BEGIN IMMEDIATE');
    try {
      final state = await readCoveredState(rawSelect(db));
      final row = state.tables['profile_state']!.single;
      if (row['profile_id'] != intent['profile_id'] ||
          row['installation_id'] != intent['installation_id']) {
        throw const StoreException('foreign_profile');
      }
      final generation = previous['generation'] as int;
      Map<String, Object?> decisionFor(String reason) => {
        'blob_base64': base64.encode(
          localBytes({
            'format': restoreJournalFormat,
            'restore_id': restoreId,
            'decision': reason,
            'staging_retained': stagedPath,
          }),
        ),
      };
      final decision = decisionFor(reason);
      final decisions = state.tables['restore_journal']!
          .where((entry) => entry['restore_id'] == restoreId)
          .toList();
      if (decisions.isNotEmpty) {
        // Only this restore's exact committed decision, for a known
        // reason, can bridge the marker gap. Remove just that row to
        // re-check every pre-decision work byte.
        final entry = decisions.singleOrNull;
        final journaled = entry == null
            ? null
            : _abandonReasons
                  .where(
                    (known) => _same(
                      entry['entry_bytes'] as Map<String, Object?>,
                      decisionFor(known),
                    ),
                  )
                  .singleOrNull;
        if (entry == null ||
            journaled == null ||
            entry['profile_id'] != intent['profile_id'] ||
            entry['entry_id'] != 'abandoned' ||
            entry['from_generation'] != row['generation'] ||
            entry['to_generation'] != row['generation'] ||
            row['write_state'] != 'writable' ||
            (row['generation'] != generation &&
                row['generation'] != generation + 1)) {
          throw const StoreException('restore_source_changed');
        }
        markerReason = journaled;
        final beforeDecision = CoveredState({
          ...state.tables,
          'restore_journal': [
            for (final candidate in state.tables['restore_journal']!)
              if (!identical(candidate, entry)) candidate,
          ],
        }, state.keys);
        if (beforeDecision.digest(excluding: const {'profile_state'}) !=
            previous['covered_sha256']) {
          throw const StoreException('restore_source_changed');
        }
      } else {
        if (state.digest(excluding: const {'profile_state'}) !=
            previous['covered_sha256']) {
          throw const StoreException('restore_source_changed');
        }
        if (row['write_state'] == 'fenced' &&
            row['generation'] == generation + 1) {
          db.execute(
            "UPDATE profile_state SET write_state='writable' WHERE singleton=1",
          );
        } else if (row['write_state'] != 'writable' ||
            row['generation'] != generation) {
          throw const StoreException('restore_source_changed');
        }
        _insert(db, 'restore_journal', {
          'profile_id': intent['profile_id'],
          'restore_id': restoreId,
          'entry_id': 'abandoned',
          'from_generation': row['generation'],
          'to_generation': row['generation'],
          'entry_bytes': decision,
          'created_at': OperationInstant.now().text,
        });
      }
      db.execute('COMMIT');
    } catch (_) {
      if (!db.autocommit) {
        db.execute('ROLLBACK');
      }
      rethrow;
    }
  } finally {
    db.close();
  }
  return markerReason;
}

/// Fences the previous generation in place after checking that its covered
/// state is exactly the reconciliation boundary. Repeating it is a no-op.
/// Runs on a worker isolate ([_fenceOffUi]).
Future<void> _fence(String path, String coveredSha256, int generation) async {
  final db = openSideWriter(path);
  try {
    db.execute('PRAGMA foreign_keys = ON');
    db.execute('PRAGMA synchronous = FULL');
    db.execute('BEGIN IMMEDIATE');
    try {
      final state = await readCoveredState(rawSelect(db));
      final row = db
          .select(
            'SELECT generation,write_state FROM profile_state WHERE singleton=1',
          )
          .single;
      final same =
          state.digest(excluding: const {'profile_state'}) == coveredSha256;
      if (same &&
          row['write_state'] == 'writable' &&
          row['generation'] == generation) {
        db.execute(
          "UPDATE profile_state SET generation=generation+1,write_state='fenced' WHERE singleton=1",
        );
      } else if (!same ||
          row['write_state'] != 'fenced' ||
          row['generation'] != generation + 1) {
        throw const StoreException('restore_source_changed');
      }
      db.execute('COMMIT');
    } catch (_) {
      if (!db.autocommit) {
        db.execute('ROLLBACK');
      }
      rethrow;
    }
  } finally {
    db.close();
  }
}

final class _Plan {
  final carry = <String, List<Map<String, Object?>>>{};
  final reviews = <Map<String, Object?>>[];
  final counts = <String, int>{};
}

bool _restoreLineageReview(Map<String, Object?> review) =>
    (review['category'] as String).startsWith('restore_');

/// Classifies every covered row of the previous generation against the
/// backup. Restore lineage (journal entries, restore reviews and their
/// decisions) is carried forward verbatim; all other differences become
/// exact-byte reviews. Local-state generation stamps are not work.
_Plan _reconcile(
  CoveredState? previous,
  CoveredState backup,
  String restoreId,
  String now,
) {
  final plan = _Plan();
  if (previous == null) {
    return plan;
  }
  final profileId =
      backup.tables['profile_state']!.single['profile_id'] as String;
  final lineageReviews = {
    for (final row in previous.tables['reviews']!)
      if (_restoreLineageReview(row)) row['review_id'],
  };
  bool lineage(String table, Map<String, Object?> row) => switch (table) {
    'restore_journal' => true,
    'reviews' => _restoreLineageReview(row),
    'review_decisions' => lineageReviews.contains(row['review_id']),
    _ => false,
  };
  Map<String, Object?> comparable(String table, Map<String, Object?> row) {
    final value = Map<String, Object?>.from(row);
    if (table == 'local_state') value.remove('generation');
    // Bare forward migration is not authored work. Nonnull metadata is always
    // retained as newer-work evidence when the backup predates these columns.
    const nullableCatalogColumns = {
      'exercises': {'execution_definition_bytes'},
      'day_template_items': {
        'tracking_context_id',
        'catalog_selection_bytes',
        'catalog_targets_bytes',
        'superset_id',
        'target_drops',
      },
      'sets': {
        'tracking_context_id',
        'catalog_set_bytes',
        'block_id',
        'origin_slot_id',
        'origin_slot_revision',
        'superset_id',
      },
    };
    for (final key in nullableCatalogColumns[table] ?? const <String>{}) {
      if (value[key] == null) value.remove(key);
    }
    return value;
  }

  for (final table in {...backup.tables.keys, ...previous.tables.keys}) {
    if (_selectionMetadata.contains(table) || syncStateTables.contains(table)) {
      continue;
    }
    final backupHasTable = backup.tables.containsKey(table);
    final before = {
      for (final row in backup.tables[table] ?? const <Map<String, Object?>>[])
        backup.rowKey(table, row): row,
    };
    final after = {
      for (final row
          in previous.tables[table] ?? const <Map<String, Object?>>[])
        previous.rowKey(table, row): row,
    };
    void review(
      String key,
      String disposition,
      Map<String, Object?>? current,
      Map<String, Object?>? backed,
    ) {
      plan.counts['$table.$disposition'] =
          (plan.counts['$table.$disposition'] ?? 0) + 1;
      plan.reviews.add({
        'profile_id': profileId,
        'review_id': _reviewId(restoreId, table, key),
        'family': null,
        'operation_id': null,
        'category': newerWorkCategory,
        'evidence_bytes': {
          'blob_base64': base64.encode(
            localBytes({
              'format': reconciliationFormat,
              'restore_id': restoreId,
              'table': table,
              'key': jsonDecode(key),
              'disposition': disposition,
              'previous_row': current,
              'backup_row': backed,
            }),
          ),
        },
        'created_at': now,
      });
    }

    for (final entry in after.entries) {
      if (_notWork(table, entry.value, backupHasTable)) continue;
      final backed = before[entry.key];
      if (backed == null && lineage(table, entry.value)) {
        (plan.carry[table] ??= []).add(entry.value);
      } else if (backed == null) {
        review(entry.key, 'newer_than_backup', entry.value, null);
      } else if (!_same(
            comparable(table, backed),
            comparable(table, entry.value),
          ) &&
          !_onlyInstallationSettingsDiffer(table, backed, entry.value)) {
        review(entry.key, 'changed_since_backup', entry.value, backed);
      }
    }
    for (final entry in before.entries) {
      if (_notWork(table, entry.value, backupHasTable)) continue;
      if (!after.containsKey(entry.key)) {
        review(entry.key, 'absent_from_previous', null, entry.value);
      }
    }
  }
  return plan;
}

bool _isSettings(Map<String, Object?> row) =>
    row['state_kind'] == 'semanticSetting' && row['state_key'] == 'settings';

/// The settings a `local_state` row holds, or null when they cannot be read.
Map<String, Object?>? _settingsOf(Object? payload) {
  try {
    final bytes = (sqlValue(payload)! as List).cast<int>();
    return Map<String, Object?>.from(jsonDecode(utf8.decode(bytes)) as Map);
  } on Object {
    return null;
  }
}

/// Gives the staged settings the answers of [installationSettingKeys] this
/// installation has: those of its [previous] generation, and the backup's only
/// when this installation made it ([ownBackup]). So another phone, or the store
/// version after the development version, asks again, and an older backup does
/// not. Everything else, and a row that needs no change, stays byte for byte.
void _keepInstallationSettings(
  sqlite.Database db,
  CoveredState? previous, {
  required int generation,
  required bool ownBackup,
}) {
  const where = "state_kind='semanticSetting' AND state_key='settings'";
  final row = db
      .select('SELECT payload_bytes FROM local_state WHERE $where')
      .singleOrNull;
  final backed = row == null
      ? const <String, Object?>{}
      : _settingsOf(row['payload_bytes']);
  if (backed == null) return;
  final before = previous?.tables['local_state']!
      .where(_isSettings)
      .singleOrNull;
  final own = _settingsOf(before?['payload_bytes']) ?? const {};
  final kept = {
    for (final MapEntry(:key, :value) in backed.entries)
      if (ownBackup || !installationSettingKeys.contains(key)) key: value,
    for (final key in installationSettingKeys)
      if (own[key] == true) key: true,
  };
  if (_same(backed, kept)) return;
  if (row != null) {
    db.execute('UPDATE local_state SET payload_bytes=? WHERE $where', [
      localBytes(kept),
    ]);
  } else {
    _insert(db, 'local_state', {
      ...before!,
      'generation': generation,
      'payload_bytes': localBytes(kept),
    });
  }
}

/// Whether two settings rows hold the same settings, the answers of
/// [installationSettingKeys] aside: a restore keeps those, and the revision
/// their save took is no newer work.
bool _onlyInstallationSettingsDiffer(
  String table,
  Map<String, Object?> backed,
  Map<String, Object?> current,
) {
  if (table != 'local_state' || !_isSettings(backed)) return false;
  final a = _settingsOf(backed['payload_bytes']);
  final b = _settingsOf(current['payload_bytes']);
  if (a == null || b == null) return false;
  for (final key in installationSettingKeys) {
    a.remove(key);
    b.remove(key);
  }
  return _same(a, b);
}

/// Rows that are not work, so never compared (sync engine E11): the sync
/// connection record, which a restore drops with the sync state, and when
/// the backup predates migration 10, what that migration derives again when
/// the restored generation opens (the finish times of this phone's own
/// finishes, from the journal the backup holds, and the settings it seeds
/// from their stored values). A finish time a server record brought names
/// no operation and cannot be derived again: it is compared like any row.
bool _notWork(String table, Map<String, Object?> row, bool backupHasTable) =>
    (table == 'local_state' &&
        row['state_kind'] == 'semanticSetting' &&
        row['state_key'] == syncConnectionStateKey) ||
    (!backupHasTable &&
        ((table == 'sync_finish_times' && row['operation_id'] != null) ||
            (table == 'sync_setting_revisions' &&
                row['origin'] == 'migration')));

bool _same(Map<String, Object?> a, Map<String, Object?> b) {
  final x = localBytes(a), y = localBytes(b);
  if (x.length != y.length) {
    return false;
  }
  for (var i = 0; i < x.length; i++) {
    if (x[i] != y[i]) {
      return false;
    }
  }
  return true;
}

String _reviewId(String restoreId, String table, String key) =>
    'rv-${sha256.convert(utf8.encode('$restoreId|$table|$key')).toString().substring(0, 40)}';

void _insert(sqlite.Database db, String table, Map<String, Object?> row) {
  final columns = row.keys.toList();
  db.execute(
    'INSERT INTO $table(${columns.join(',')}) VALUES(${List.filled(columns.length, '?').join(',')})',
    [for (final column in columns) sqlValue(row[column])],
  );
}

Map<String, Object?> _backupEvidence(VerifiedBackup verified) => {
  'application_id': (verified.manifest['tool'] as Map)['application_id'],
  'container_sha256': verified.containerSha256,
  'manifest_sha256': verified.manifestSha256,
  'created_at': verified.createdAt,
  'profile_generation': verified.generation,
  'schema_user_version': verified.facts.schema['user_version'],
  'inventory_sha256': verified.facts.state.digest(),
};

Map<String, Object?> _readIntent(String profileDirectory, String restoreId) {
  final file = File(
    p.join(generationDirectory(profileDirectory, restoreId), restoreIntentName),
  );
  rejectLinkedPath(file.path);
  try {
    final value = Map<String, Object?>.from(
      jsonDecode(file.readAsStringSync()) as Map,
    );
    if (value['format'] != restoreIntentFormat ||
        value['restore_id'] != restoreId) {
      throw const FormatException('intent');
    }
    return value;
  } on FormatException {
    throw const StoreException('restore_intent_invalid');
  } on TypeError {
    throw const StoreException('restore_intent_invalid');
  }
}

/// Exact digests of the previous selection's bytes when it cannot be read as
/// a store; they are preserved in place and reported as unknown newer work.
Future<List<Map<String, Object?>>> _fileEvidence(
  String profileDirectory,
) async {
  final names = <String>{
    selectionFileName,
    for (final suffix in ['', '-wal', '-shm', '-journal'])
      '$generationDatabaseName$suffix',
  };
  try {
    final selected = selectedRestoreId(profileDirectory);
    if (selected != null) {
      for (final suffix in ['', '-wal', '-shm', '-journal']) {
        names.add(
          p.relative(
            '${generationDatabasePath(profileDirectory, selected)}$suffix',
            from: profileDirectory,
          ),
        );
      }
    }
  } on GenerationSelectionException {
    // The selection bytes themselves are recorded below.
  }
  return [
    for (final name in names.toList()..sort())
      if (FileSystemEntity.typeSync(
            p.join(profileDirectory, name),
            followLinks: false,
          ) ==
          FileSystemEntityType.file)
        {
          'path': name,
          'length': File(p.join(profileDirectory, name)).lengthSync(),
          'sha256': await _fileDigest(p.join(profileDirectory, name)),
        },
  ];
}

Future<String> _fileDigest(String path) async =>
    (await sha256.bind(File(path).openRead()).first).toString();

String _newRestoreId() =>
    'rs-${List.generate(16, (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';

/// Flushed temporary bytes, atomic rename, directory fsync.
Future<void> _writeDurable(File file, Uint8List bytes) async {
  final temporary = File('${file.path}.tmp');
  await temporary.writeAsBytes(bytes, flush: true);
  flushFile(temporary.path);
  await temporary.rename(file.path);
  flushDirectory(file.parent.path);
}
