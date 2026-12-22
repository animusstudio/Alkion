import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:meta/meta.dart';
import 'package:sqlite3/common.dart' show CommonDatabase;
import 'package:uuid/uuid.dart';

import '../catalog/catalog.dart';
import '../domain/catalog_execution.dart';
import '../domain/evidence.dart';
import '../domain/local_action.dart';
import '../store/local_store.dart';
import 'exercise_repository.dart';
import 'models.dart';

final class CatalogMuscleResolution {
  const CatalogMuscleResolution({
    this.profile,
    this.recordedProfile,
    this.reason,
    this.currentAssessment = false,
  });
  final CatalogMuscleProfile? profile, recordedProfile;
  final String? reason;
  final bool currentAssessment;
  bool get available => profile != null;
}

CatalogMuscleProfile _legacyMusclePin(
  Map<String, dynamic> pin,
  CatalogSelectionEvidence selection,
) {
  final execution = <String, dynamic>{
    'variant_id': pin['variantId'],
    'variant_revision': pin['variantRevision'],
    'family_id': pin['familyId'],
    'equipment_kind': pin['equipmentKind'],
    'facets': pin['facets'],
    'measurement_profile': (pin['measurementProfile'] as Map)['key'],
  };
  return CatalogMuscleProfile.fromSnapshot({
    'format': 'alkion-muscle-pin',
    'version': 2,
    'legacy': true,
    'sourceNamespace': selection.catalogNamespace,
    'sourceRevision': 'legacy-unavailable',
    'sourceBundleSha256': pin['bundleDigest'],
    'catalogNamespace': selection.catalogNamespace,
    'execution': execution,
    'executionSha256': catalogHash(catalogCanonicalJson(execution)),
    'profile': {
      'coverage': pin['muscleCoverage'],
      'relationships': [
        for (final r in pin['muscleRelationships'] as List)
          {
            'anatomy_node_id': r['anatomyNodeId'],
            'kind': 'strength',
            'role': r['role'],
          },
      ],
    },
    'assessment': {'assessment_status': 'legacy_unavailable'},
    'anatomy': {'revision': 'legacy-unavailable', 'nodes': <dynamic>[]},
    'semanticMap': {
      'revision': null,
      'regions': <dynamic>[],
      'mappings': <dynamic>[],
    },
    'claims': <dynamic>[],
    'sources': <dynamic>[],
  });
}

/// Whether [row] stores a shared muscle part intact under [digest].
bool _sharedPartIntact(Map<String, dynamic> row, String digest) {
  final bytes = row['raw_bytes'];
  return row['pin_id'] == digest &&
      row['digest'] == digest &&
      row['schema_version'] == catalogMuscleSharedSchema &&
      bytes is List<int> &&
      sha256.convert(bytes).toString() == digest;
}

/// Stored version 2 pins predate the public schema, so their profile is
/// checked on the fields this reader uses.
void _checkStoredV2Profile(Map<String, dynamic> pin) {
  final profile = pin['profile'];
  bool text(dynamic v) => v is String && v.isNotEmpty;
  final relationships = profile is Map ? profile['relationships'] : null;
  if (profile is! Map<String, dynamic> ||
      !text(profile['id']) ||
      profile['revision'] is! int ||
      !const {'unknown', 'partial', 'complete'}.contains(profile['coverage']) ||
      !const {
        'unspecified',
        'bilateral',
        'left',
        'right',
      }.contains(profile['side_scope']) ||
      relationships is! List ||
      relationships.isEmpty != (profile['coverage'] == 'unknown') ||
      !relationships.every(
        (r) =>
            r is Map<String, dynamic> &&
            text(r['anatomy_node_id']) &&
            catalogMuscleRoleValid(r) &&
            const {
              'unassessed',
              'low',
              'moderate',
              'high',
            }.contains(r['confidence']) &&
            const {
              'direct',
              'biomechanical_inference',
            }.contains(r['evidence_basis']),
      )) {
    throw const FormatException('Invalid stored muscle profile');
  }
}

/// Shared muscle parts that passed [validateCatalogMuscleSharedPart], frozen,
/// with a private copy of the bytes that hashed to their digest, keyed by
/// part key and digest, for this isolate. Shared rows are immutable and
/// content-addressed, so a part checked once is not decoded, checked or
/// frozen again. Every read still requires its own intact row: the row must
/// name the digest and schema and hold exactly the verified bytes, which
/// therefore hash to the digest. Only successes are held. The least recently
/// used parts go once the cache holds more than [_verifiedSharedPartLimit]
/// parts or [_verifiedSharedPartByteLimit] verified bytes: room for every
/// part a year of training names (one scope part per execution beside the
/// three common parts) while memory stays bounded per isolate.
final _verifiedSharedParts =
    <(String, String), (Uint8List, Map<String, dynamic>)>{};
const _verifiedSharedPartLimit = 256;
const _verifiedSharedPartByteLimit = 12 * 1024 * 1024;
var _verifiedSharedPartBytes = 0;

/// Holds [part] verified from [bytes] as the most recently used entry, then
/// evicts the least recently used beyond either limit.
void _keepVerifiedSharedPart(
  (String, String) key,
  (Uint8List, Map<String, dynamic>) part,
) {
  final old = _verifiedSharedParts.remove(key);
  if (old != null) _verifiedSharedPartBytes -= old.$1.length;
  _verifiedSharedParts[key] = part;
  _verifiedSharedPartBytes += part.$1.length;
  while (_verifiedSharedParts.isNotEmpty &&
      (_verifiedSharedParts.length > _verifiedSharedPartLimit ||
          _verifiedSharedPartBytes > _verifiedSharedPartByteLimit)) {
    final evicted = _verifiedSharedParts.remove(
      _verifiedSharedParts.keys.first,
    );
    _verifiedSharedPartBytes -= evicted!.$1.length;
  }
}

/// How many shared parts were decoded and checked since the last
/// [resetCatalogSharedPartCache].
@visibleForTesting
int get catalogSharedPartChecks => _sharedPartChecks;
int _sharedPartChecks = 0;

/// Empties the verified shared-part cache and its check count.
@visibleForTesting
void resetCatalogSharedPartCache() {
  _verifiedSharedParts.clear();
  _verifiedSharedPartBytes = 0;
  _sharedPartChecks = 0;
}

bool _sameBytes(List<int> a, Uint8List b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < b.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// The verified part [key] stored as [row] under [digest], or null when the
/// row is not intact or the part fails its schema.
Map<String, dynamic>? _verifiedSharedPart(
  String key,
  String digest,
  Map<String, dynamic> row,
) {
  final cacheKey = (key, digest);
  final cached = _verifiedSharedParts[cacheKey];
  final bytes = row['raw_bytes'];
  if (cached != null) {
    _keepVerifiedSharedPart(cacheKey, cached);
    if (row['pin_id'] == digest &&
        row['digest'] == digest &&
        row['schema_version'] == catalogMuscleSharedSchema &&
        bytes is List<int> &&
        _sameBytes(bytes, cached.$1)) {
      return cached.$2;
    }
  }
  // Any other row is hashed and checked as if nothing were cached.
  if (!_sharedPartIntact(row, digest)) return null;
  final raw = bytes as List<int>;
  _sharedPartChecks++;
  final Map<String, dynamic> part;
  try {
    final fields = decodeCatalogBytes(raw);
    validateCatalogMuscleSharedPart(key, fields);
    part = catalogFrozenSharedPart(fields);
  } on Object {
    return null;
  }
  _keepVerifiedSharedPart(cacheKey, (Uint8List.fromList(raw), part));
  return part;
}

final class _CatalogDecodedPin {
  _CatalogDecodedPin(this.hash, this.fields);
  final String hash;
  final Map<String, dynamic> fields;
  CatalogMuscleProfile? profile;
}

/// [digests] in chunks below SQLite's portable parameter limit.
List<List<String>> _sharedChunks(Iterable<String> digests) {
  final all = digests.toList();
  return [
    for (var offset = 0; offset < all.length; offset += 250)
      all.skip(offset).take(250).toList(),
  ];
}

/// Reads every `catalog_pins` row of one profile's shared muscle parts named
/// by the `count` digests that follow the profile id and namespace.
String _sharedPartsSql(int count) =>
    'SELECT * FROM catalog_pins WHERE profile_id=? AND namespace=? AND '
    'pin_id IN (${List.filled(count, '?').join(',')})';

/// One read's pin rows. Decoded pins and shared parts are cached, so each row
/// is decoded once per read; a shared part checked by any earlier read is
/// reused ([_verifiedSharedParts]) once its row here is intact.
final class _CatalogMusclePinRead {
  _CatalogMusclePinRead(List<Map<String, dynamic>> rows) {
    _add(rows);
  }
  final _namespaces = <Object?, List<Map<String, dynamic>>>{};
  final _ids = <(Object?, Object?), List<Map<String, dynamic>>>{};
  final _decoded =
      HashMap<Map<String, dynamic>, _CatalogDecodedPin?>.identity();
  final _shared = <(String, String), Map<String, dynamic>?>{};

  void _add(List<Map<String, dynamic>> rows) {
    for (final row in rows) {
      (_namespaces[row['namespace']] ??= []).add(row);
      (_ids[(row['namespace'], row['pin_id'])] ??= []).add(row);
    }
  }

  /// The shared part digests named by the version 3 pins read so far that
  /// this read does not hold yet, in chunks below SQLite's portable
  /// parameter limit.
  List<List<String>> _missingSharedChunks() {
    final digests = <String>{};
    for (final row in _namespaces[catalogMusclePinNamespace] ?? const []) {
      if (row['schema_version'] != catalogMusclePinSchema) continue;
      final parts = decode(row)?.fields['sharedParts'];
      if (parts is Map) digests.addAll(parts.values.whereType<String>());
    }
    digests.removeWhere(
      (digest) => _ids.containsKey((catalogMuscleSharedNamespace, digest)),
    );
    return _sharedChunks(digests);
  }

  /// Adds the shared part rows named by the version 3 pins read so far.
  Future<void> loadShared(LocalRead tx) async {
    for (final chunk in _missingSharedChunks()) {
      _add(
        await tx.getAll(_sharedPartsSql(chunk.length), [
          tx.profileId,
          catalogMuscleSharedNamespace,
          ...chunk,
        ]),
      );
    }
  }

  /// [loadShared] on a connection worker: [getAll] reads [profileId]'s rows
  /// synchronously from the worker's connection.
  void loadSharedFrom(
    List<Map<String, dynamic>> Function(String sql, List<Object?> parameters)
    getAll,
    String profileId,
  ) {
    for (final chunk in _missingSharedChunks()) {
      _add(
        getAll(_sharedPartsSql(chunk.length), [
          profileId,
          catalogMuscleSharedNamespace,
          ...chunk,
        ]),
      );
    }
  }

  /// The frozen shared part [key] stored under [digest], or null when its
  /// row is missing, its bytes do not hash to [digest] or it fails its
  /// schema.
  Map<String, dynamic>? shared(String key, String digest) =>
      _shared.putIfAbsent((key, digest), () {
        final rows = _ids[(catalogMuscleSharedNamespace, digest)];
        if (rows == null || rows.length != 1) return null;
        return _verifiedSharedPart(key, digest, rows.single);
      });

  /// Rows hashed and decoded so far.
  int decodes = 0;

  List<Map<String, dynamic>> matching(CatalogSelectionEvidence selection) =>
      selection.musclePinDigest == null
      ? _namespaces['${selection.catalogNamespace}:execution'] ?? const []
      : _ids[(selection.musclePinNamespace, selection.musclePinDigest)] ??
            const [];

  _CatalogDecodedPin? decode(Map<String, dynamic> row) {
    if (_decoded.containsKey(row)) return _decoded[row];
    decodes++;
    try {
      final bytes = (row['raw_bytes'] as List).cast<int>();
      return _decoded[row] = _CatalogDecodedPin(
        sha256.convert(bytes).toString(),
        decodeCatalogBytes(bytes),
      );
    } on Object {
      _decoded[row] = null;
      return null;
    }
  }
}

CatalogMuscleResolution _resolveRecordedMuscle(
  CatalogSelectionEvidence selection,
  _CatalogMusclePinRead pins,
) {
  if (selection.variantId == null) {
    return const CatalogMuscleResolution(reason: 'unbound');
  }
  final explicit = selection.musclePinDigest != null;
  if (explicit &&
      (selection.musclePinNamespace != catalogMusclePinNamespace ||
          selection.catalogNamespace != 'alkion-exercises')) {
    return const CatalogMuscleResolution(reason: 'namespace_mismatch');
  }
  final candidates = <String, CatalogMuscleProfile>{};
  var corrupt = false;
  for (final row in pins.matching(selection)) {
    if (row['namespace'] !=
        (explicit
            ? selection.musclePinNamespace
            : '${selection.catalogNamespace}:execution')) {
      continue;
    }
    if (explicit && row['pin_id'] != selection.musclePinDigest) continue;
    try {
      final decoded = pins.decode(row);
      if (decoded == null) {
        corrupt = true;
        continue;
      }
      final hash = decoded.hash;
      final pin = decoded.fields;
      if (explicit) {
        // Version 3 is written; version 2 rows from earlier builds stay
        // readable.
        final v3 = row['schema_version'] == catalogMusclePinSchema;
        if ((!v3 && row['schema_version'] != 'alkion-muscle-pin/2') ||
            hash != row['digest'] ||
            hash != row['pin_id'] ||
            hash != selection.musclePinDigest ||
            pin['format'] != 'alkion-muscle-pin' ||
            pin['version'] != (v3 ? 3 : 2) ||
            pin['catalogNamespace'] != selection.catalogNamespace ||
            pin['sourceCatalogSha256'] != selection.bundleDigest ||
            pin['sourceNamespace'] != 'alkion.exercise-catalog' ||
            pin['executionSha256'] != selection.executionSha256 ||
            (pin['execution'] as Map)['variant_id'] != selection.variantId ||
            (pin['execution'] as Map)['variant_revision'] !=
                selection.variantRevision ||
            catalogHash(catalogCanonicalJson(pin['execution'])) !=
                pin['executionSha256']) {
          corrupt = true;
          continue;
        }
        if (decoded.profile == null) {
          if (v3) {
            final digests = pin['sharedParts'];
            final shared = <String, dynamic>{
              if (digests is Map)
                for (final e in digests.entries)
                  if (e.key is String && e.value is String)
                    e.key as String: pins.shared(
                      e.key as String,
                      e.value as String,
                    ),
            };
            if (shared.values.any((part) => part == null)) {
              corrupt = true;
              continue;
            }
            decoded.profile = CatalogMuscleProfile.fromPin(pin, shared);
          } else {
            _checkStoredV2Profile(pin);
            decoded.profile = CatalogMuscleProfile.fromSnapshot(pin);
          }
        }
        if ((pin['profile'] as Map)['variant_id'] != selection.variantId ||
            (pin['profile'] as Map)['variant_revision'] !=
                selection.variantRevision ||
            (pin['profile'] as Map)['execution_sha256'] !=
                selection.executionSha256 ||
            (pin['execution'] as Map)['family_id'] != selection.familyId) {
          corrupt = true;
          continue;
        }
        candidates[hash] = decoded.profile!;
      } else {
        if (pin['variantId'] != selection.variantId ||
            pin['variantRevision'] != selection.variantRevision ||
            pin['bundleDigest'] != selection.bundleDigest) {
          continue;
        }
        if (row['schema_version'] != 'alkion-execution-pin/1' ||
            hash != row['digest'] ||
            hash != row['pin_id'] ||
            pin['familyId'] != selection.familyId ||
            catalogCanonicalJson(pin['measurementProfile']) !=
                catalogCanonicalJson(selection.profile.toJson()) ||
            pin['equipmentKind'] is! String ||
            pin['facets'] is! Map) {
          corrupt = true;
          continue;
        }
        candidates[hash] = decoded.profile ??= _legacyMusclePin(pin, selection);
      }
    } on Object {
      corrupt = true;
    }
  }
  if (corrupt) return const CatalogMuscleResolution(reason: 'corrupt_pin');
  if (candidates.isEmpty) {
    return const CatalogMuscleResolution(reason: _missingPin);
  }
  if (candidates.length != 1) {
    return const CatalogMuscleResolution(reason: 'conflicting_pins');
  }
  return CatalogMuscleResolution(profile: candidates.values.single);
}

/// The `catalog_pins` namespace of canonical selections that stored set
/// evidence names by digest (storage footprint D1). Its rows are keyed like
/// muscle pins: `pin_id` and `digest` are the SHA-256 of `raw_bytes`.
const catalogSelectionPinNamespace = 'alkion-exercises:selection';

/// Loads the canonical selections stored in [tx]'s profile under [digests]
/// (the batch behind a [CatalogSetResolver]). Works inside a read or a write
/// transaction. A row is trusted only when its `pin_id`, its `digest` and
/// the SHA-256 of its `raw_bytes` agree and the bytes are a selection's
/// canonical encoding; any other digest is left out, so its evidence reads
/// as unreadable.
Future<Map<String, CatalogSelectionEvidence>> loadCatalogSelectionPins(
  LocalRead tx,
  Set<String> digests,
) async {
  final found = <String, CatalogSelectionEvidence>{};
  final wanted = digests.toList();
  // Stay below SQLite's portable parameter limit.
  for (var offset = 0; offset < wanted.length; offset += 250) {
    final chunk = wanted.skip(offset).take(250).toList();
    for (final row in await tx.getAll(
      'SELECT pin_id,digest,raw_bytes FROM catalog_pins WHERE profile_id=? '
      'AND namespace=? AND pin_id IN (${List.filled(chunk.length, '?').join(',')})',
      [tx.profileId, catalogSelectionPinNamespace, ...chunk],
    )) {
      try {
        final bytes = (row['raw_bytes'] as List).cast<int>();
        final hash = sha256.convert(bytes).toString();
        if (hash != row['pin_id'] || hash != row['digest']) continue;
        final selection = CatalogSelectionEvidence.fromJson(
          decodeCatalogBytes(bytes),
        );
        if (selection.digest != hash) continue;
        found[hash] = selection;
      } on Object {
        // Not trusted: the digest stays unresolved.
      }
    }
  }
  return found;
}

/// Writes the selection pins a prepared finish, history add or edit carries
/// (storage footprint D1, D4), in its transaction [tx].
///
/// [carried] is the intent's `selections` (digest to canonical selection);
/// [referenced] the digests its set evidence names, which must be exactly
/// the carried ones. Each selection must be canonical and hash to its
/// digest. It is inserted with `INSERT OR IGNORE`, and the stored row is then
/// checked against its digest, so a pin already held is reused only when it
/// is intact. Any failure throws a [StoreException], which aborts the whole
/// transaction: no pin, row or outbox entry is stored.
Future<void> writeCatalogSelectionPins(
  LocalTransaction tx,
  Object? carried,
  Set<String> referenced, {
  required String createdAt,
}) async {
  if (carried == null && referenced.isEmpty) return;
  if (carried is! Map) throw const StoreException('catalog_pin_missing');
  final selections = <String, (Uint8List, CatalogSelectionEvidence)>{};
  for (final MapEntry(:key, :value) in carried.entries) {
    final Uint8List bytes;
    final CatalogSelectionEvidence selection;
    try {
      bytes = localBytes(value);
      selection = CatalogSelectionEvidence.fromJson(
        catalogEvidenceObject(value),
      );
    } on Object {
      // A wrong-typed field fails a cast, not only a format check.
      throw const StoreException('malformed_catalog_set');
    }
    // Only the canonical encoding is pinned, so one selection has one pin.
    if (key is! String ||
        base64Encode(selection.canonicalBytes) != base64Encode(bytes)) {
      throw const StoreException('malformed_catalog_set');
    }
    if (selection.digest != key) {
      throw const StoreException('catalog_pin_mismatch');
    }
    selections[key] = (bytes, selection);
  }
  if (referenced.any((digest) => !selections.containsKey(digest))) {
    throw const StoreException('catalog_pin_missing');
  }
  if (selections.keys.any((digest) => !referenced.contains(digest))) {
    throw const StoreException('malformed_catalog_set');
  }
  for (final MapEntry(key: digest, value: (bytes, selection))
      in selections.entries) {
    await tx
        .execute('INSERT OR IGNORE INTO catalog_pins VALUES(?,?,?,?,?,?,?,?)', [
          tx.profileId,
          catalogSelectionPinNamespace,
          digest,
          digest,
          'alkion-catalog-selection/${selection.toJson()['version']}',
          bytes,
          localBytes(const <String, Object?>{}),
          createdAt,
        ]);
  }
  final stored = await loadCatalogSelectionPins(tx, selections.keys.toSet());
  if (stored.length != selections.length) {
    throw const StoreException('catalog_pin_mismatch');
  }
}

/// The `catalog_pins` rows a [selection] that came from another phone needs
/// and this store does not hold, rebuilt from [bundle]: its muscle pin and
/// the shared parts that pin names which this store lacks. Reads only, and
/// never throws for what it finds: write the rows with
/// [insertCatalogPinRows].
///
/// Empty when the selection names no muscle pin, when the store holds it,
/// or when [bundle] cannot rebuild it exactly: its muscle profile for the
/// variant does not hash to the pin's digest or does not pass the pin
/// schema, or a shared part the store already holds is not intact. Then the
/// selection's records still apply and show, and work that already names it
/// can be saved. New work moves its setup to the current bundle
/// ([catalogSelectionMatches]) or refuses it (`catalog_missing_pin`).
Future<List<List<Object?>>> catalogMusclePinRows(
  LocalRead tx,
  CatalogSelectionEvidence selection,
  CatalogBundle bundle, {
  required String createdAt,
}) async {
  final digest = selection.musclePinDigest;
  final variant = selection.variantId;
  if (digest == null ||
      variant == null ||
      selection.musclePinNamespace != catalogMusclePinNamespace) {
    return const [];
  }
  Future<Map<String, dynamic>?> held(String namespace, String id) =>
      tx.getOptional(
        'SELECT pin_id,digest,schema_version,raw_bytes FROM catalog_pins '
        'WHERE profile_id=? AND namespace=? AND pin_id=?',
        [tx.profileId, namespace, id],
      );
  if (await held(catalogMusclePinNamespace, digest) != null) return const [];
  final built = _musclePinFrom(bundle, variant, digest);
  if (built == null) return const [];
  final rows = <List<Object?>>[];
  for (final (key, partDigest, partBytes) in built.parts) {
    final stored = await held(catalogMuscleSharedNamespace, partDigest);
    if (stored != null) {
      if (!_sharedPartIntact(stored, partDigest)) return const [];
      continue;
    }
    rows.add([
      tx.profileId,
      catalogMuscleSharedNamespace,
      partDigest,
      partDigest,
      catalogMuscleSharedSchema,
      partBytes,
      localBytes({'part': key}),
      createdAt,
    ]);
  }
  rows.add([
    tx.profileId,
    catalogMusclePinNamespace,
    digest,
    digest,
    catalogMusclePinSchema,
    built.bytes,
    localBytes({'source_bundle_sha256': built.source}),
    createdAt,
  ]);
  return rows;
}

/// The muscle pin of [variant] in [bundle] with its shared parts, checked
/// as [CatalogExecutionRepository] checks a pin it stores, when it hashes
/// to [digest]; else null.
({
  Uint8List bytes,
  Object? source,
  List<(String key, String digest, Uint8List bytes)> parts,
})?
_musclePinFrom(CatalogBundle bundle, String variant, String digest) {
  try {
    final muscle = bundle.muscleProfileFor(variant);
    if (muscle == null) return null;
    final pin = catalogEvidenceObject(muscle.toJson());
    final bytes = localBytes(pin);
    if (sha256.convert(bytes).toString() != digest) return null;
    validateCatalogMusclePin(pin);
    final parts = <(String, String, Uint8List)>[];
    for (final MapEntry(:key, :value)
        in (pin['sharedParts'] as Map<String, dynamic>).entries) {
      final part = muscle.sharedPart(key)!;
      final partBytes = localBytes(part);
      if (sha256.convert(partBytes).toString() != value) return null;
      validateCatalogMuscleSharedPart(key, part);
      parts.add((key, value as String, partBytes));
    }
    return (bytes: bytes, source: pin['sourceBundleSha256'], parts: parts);
  } on Object {
    // The bundle holds no pin this store can keep under [digest].
    return null;
  }
}

/// Writes the rows [catalogMusclePinRows] built. Each row is new to the
/// store when built; a row stored meanwhile is kept as it is.
Future<void> insertCatalogPinRows(
  LocalTransaction tx,
  Iterable<List<Object?>> rows,
) async {
  for (final row in rows) {
    await tx.execute(
      'INSERT OR IGNORE INTO catalog_pins VALUES(?,?,?,?,?,?,?,?)',
      row,
    );
  }
}

/// The [CatalogSetResolver] for evidence read in [tx], a read or a write
/// transaction: referenced selections load from the same transaction.
CatalogSetResolver catalogSetResolver(LocalRead tx) =>
    CatalogSetResolver((digests) => loadCatalogSelectionPins(tx, digests));

/// The [CatalogSetResolver] for evidence read from [db] outside a
/// transaction, such as a watch's rows. Referenced selections load in one
/// read transaction that must still see [expected] (default: [db]'s current
/// token), so a replaced generation never supplies them.
CatalogSetResolver catalogSetResolverFor(
  LocalDatabase db, {
  StoreToken? expected,
}) {
  final token = expected ?? db.token;
  return CatalogSetResolver(
    (digests) => db.readTransaction(
      (tx) => loadCatalogSelectionPins(tx, digests),
      expected: token,
    ),
  );
}

/// The version 2 set evidence an intent submits, as [bytes] (its canonical
/// encoding), decoded by [catalog] after [writeCatalogSelectionPins] pinned
/// its selection. Refuses, aborting the transaction, evidence whose
/// selection is not pinned (`catalog_pin_missing`) and evidence that does
/// not decode or is not the canonical version 2 form
/// (`malformed_catalog_set`), so a new write never stores version 1.
CatalogSetEvidence decodeSubmittedCatalogSet(
  CatalogSetResolver catalog,
  Uint8List bytes,
) {
  final CatalogSetEvidence evidence;
  try {
    evidence = catalog.decode(bytes);
  } on UnresolvedCatalogSelection {
    throw const StoreException('catalog_pin_missing');
  } on Object {
    // A wrong-typed field fails a cast, not only a format check.
    throw const StoreException('malformed_catalog_set');
  }
  if (base64Encode(evidence.storedBytes) != base64Encode(bytes)) {
    throw const StoreException('malformed_catalog_set');
  }
  return evidence;
}

final class CatalogOwnedSelection {
  const CatalogOwnedSelection({
    required this.exercise,
    required this.selection,
    this.dependencies = const [],
  });
  final Exercise exercise;
  final CatalogSelectionEvidence selection;
  final List<OperationDependency> dependencies;
}

final class PreparedCatalogSelection {
  const PreparedCatalogSelection(this.selection, this.intent, this.token);
  final CatalogSelectionEvidence selection;
  final PreparedDomainAction? intent;
  final StoreToken token;
}

/// The context part of [_catalogSelectionHistoryFailure]: null when [context]
/// holds the whole [selection].
String? _contextHistoryFailure(
  CatalogSelectionEvidence selection,
  Map<String, dynamic>? context,
) {
  if (context == null || context['deleted'] == 1) {
    return 'catalog_context_unavailable';
  }
  try {
    final fields = decodeCatalogBytes(context['payload_bytes']!);
    final pinned = CatalogSelectionEvidence.fromJson(
      decodeCatalogBytes(fields['execution_bytes']!),
    );
    return catalogCanonicalJson(pinned.toJson()) ==
            catalogCanonicalJson(selection.toJson())
        ? null
        : 'catalog_context_mismatch';
  } on Object {
    return 'catalog_context_corrupt';
  }
}

/// Checks historical payloads only. Mutable projection tombstones do not erase
/// the exact revisions retained by an active or recorded selection.
String? _catalogSelectionHistoryFailure(
  CatalogSelectionEvidence selection,
  Map<String, dynamic>? context,
  Map<String, dynamic>? binding,
) {
  final contextFailure = _contextHistoryFailure(selection, context);
  if (contextFailure == 'catalog_context_unavailable') return contextFailure;
  if (selection.bindingId != null &&
      (binding == null || binding['deleted'] == 1)) {
    return 'catalog_binding_unavailable';
  }
  if (contextFailure != null) return contextFailure;
  if (selection.bindingId != null) {
    try {
      final fields = decodeCatalogBytes(binding!['payload_bytes']!);
      if (fields['exercise_id'] != selection.exerciseId ||
          fields['variant_id'] != selection.variantId ||
          fields['variant_revision'] != selection.variantRevision ||
          fields['bundle_digest'] != selection.bundleDigest ||
          fields['family_id'] != selection.familyId ||
          fields['catalog_namespace'] != selection.catalogNamespace ||
          fields['label_policy'] != selection.labelPolicy ||
          base64Encode(localBytes(selection.profile.toJson())) !=
              base64Encode(
                (fields['measurement_profile_bytes'] as List).cast<int>(),
              )) {
        return 'catalog_binding_mismatch';
      }
    } on Object {
      return 'catalog_binding_corrupt';
    }
  }
  return null;
}

const _exactRevisionSql =
    'SELECT revision,payload_bytes,deleted,operation_id FROM record_revisions '
    'WHERE profile_id=? AND kind=? AND record_id=? AND revision=?';

/// The revisions of one context or binding that a server record wrote with
/// a given revision label (`sync_revision_origins.label`), newest first.
const _labelledRevisionSql =
    'SELECT r.revision,r.payload_bytes,r.deleted,r.operation_id '
    'FROM record_revisions r JOIN sync_revision_origins o '
    'ON o.profile_id=r.profile_id AND o.kind=r.kind '
    'AND o.record_id=r.record_id AND o.revision=r.revision '
    'WHERE r.profile_id=? AND r.kind=? AND r.record_id=? AND o.label=? '
    'ORDER BY r.revision DESC';

/// Whether the store records revision labels (schema 10 and later).
const _labelsHeldSql =
    "SELECT 1 FROM sqlite_master WHERE type='table' AND name='sync_revision_origins'";

typedef _SelectionHistory = ({
  Map<String, dynamic>? context,
  Map<String, dynamic>? binding,
  String? failure,

  /// Whether a candidate context revision holds the whole selection, whatever
  /// became of its binding.
  bool contextHeld,
});

/// The first pair of candidate revisions [selection] matches, else the
/// first pair of revisions that exist with its failure, else the first
/// pair. The first candidates are the revisions numbered as the
/// selection's labels, so a store that never applied a server record
/// answers exactly as before.
_SelectionHistory _firstHistory(
  CatalogSelectionEvidence selection,
  List<Map<String, dynamic>?> contexts,
  List<Map<String, dynamic>?> bindings,
) {
  _SelectionHistory? first, held;
  for (final context in contexts) {
    for (final binding in bindings) {
      final failure = _catalogSelectionHistoryFailure(
        selection,
        context,
        binding,
      );
      final found = (
        context: context,
        binding: binding,
        failure: failure,
        contextHeld: failure == null,
      );
      if (failure == null) return found;
      first ??= found;
      if (context != null && (binding != null || selection.bindingId == null)) {
        held ??= found;
      }
    }
  }
  final (:context, :binding, :failure, contextHeld: _) = held ?? first!;
  return (
    context: context,
    binding: binding,
    failure: failure,
    contextHeld: contexts.any(
      (context) => _contextHistoryFailure(selection, context) == null,
    ),
  );
}

/// The context and binding revisions [selection] names.
///
/// A selection names them by revision label. A revision this phone wrote
/// itself is labelled with its number. One written from a server record
/// carries the label the record gave it (a phone that joined later, or
/// that lost a concurrent change, numbers its revisions differently), and
/// is found by that label. Either way the revision's stored content must
/// match the selection: a context's whole selection, which holds the label,
/// and a binding's catalog fields.
Future<_SelectionHistory> _selectionHistory(
  LocalRead tx,
  CatalogSelectionEvidence selection,
) async {
  final context = await tx.getOptional(_exactRevisionSql, [
    tx.profileId,
    RecordKind.trackingContext.name,
    selection.contextId,
    selection.contextRevision,
  ]);
  final binding = selection.bindingId == null
      ? null
      : await tx.getOptional(_exactRevisionSql, [
          tx.profileId,
          RecordKind.catalogBinding.name,
          selection.bindingId,
          selection.bindingRevision,
        ]);
  final exact = _firstHistory(selection, [context], [binding]);
  if (exact.failure == null || await tx.getOptional(_labelsHeldSql) == null) {
    return exact;
  }
  return _firstHistory(
    selection,
    [
      context,
      ...await tx.getAll(_labelledRevisionSql, [
        tx.profileId,
        RecordKind.trackingContext.name,
        selection.contextId,
        selection.contextRevision,
      ]),
    ],
    [
      binding,
      if (selection.bindingId != null)
        ...await tx.getAll(_labelledRevisionSql, [
          tx.profileId,
          RecordKind.catalogBinding.name,
          selection.bindingId,
          selection.bindingRevision,
        ]),
    ],
  );
}

/// The revision label of [kind] [id] at [revision]: the label the server
/// record that wrote it carried, else its number (a revision this phone
/// wrote, or one before the sync engine's schema).
Future<int> catalogRevisionLabel(
  LocalRead tx,
  RecordKind kind,
  String id,
  int revision,
) async {
  if (await tx.getOptional(_labelsHeldSql) == null) return revision;
  final row = await tx.getOptional(
    'SELECT label FROM sync_revision_origins WHERE profile_id=? AND kind=? AND record_id=? AND revision=?',
    [tx.profileId, kind.name, id, revision],
  );
  return row?['label'] as int? ?? revision;
}

/// Verifies the pinned revision, never the mutable current context label.
/// The revision is the one carrying the selection's labels
/// ([_selectionHistory]).
///
/// With [unpinned], a selection whose muscle pin is only missing passes: its
/// muscles stay unknown. With [live], so does the setup's current selection
/// whose binding revision this store never received, when the live binding is
/// the same exercise ([_liveSelection]). Corrupt revisions and corrupt,
/// conflicting or foreign pins never pass.
Future<void> validateCatalogSelection(
  LocalRead tx,
  CatalogSelectionEvidence selection, {
  bool unpinned = false,
  bool live = false,
}) async {
  final failure = (await _selectionHistory(tx, selection)).failure;
  if (failure != null &&
      !(live &&
          _notReceived.contains(failure) &&
          await _liveSelection(tx, selection))) {
    throw StoreException(failure);
  }
  await _validateMusclePin(tx, selection, unpinned: unpinned);
}

/// Verifies [selection] for saving work that already names it (saved data
/// across catalogs D7): as [validateCatalogSelection], except that a missing
/// muscle pin passes, and that one whose revisions were never received here
/// passes in two cases: it is identical to one of [stored], the selections
/// this store already holds for that work, or a revision of its setup holds
/// it whole and only its binding revision is missing, while the live binding
/// is the same exercise. The setup may have moved on since the work took it.
/// A phone that joined by sync holds only each setup's current revision.
Future<void> validateSavedCatalogSelection(
  LocalRead tx,
  CatalogSelectionEvidence selection, {
  Iterable<CatalogSelectionEvidence?> stored = const [],
}) async {
  final history = await _selectionHistory(tx, selection);
  if (history.failure case final failure?
      when !(_notReceived.contains(failure) &&
          (stored.any((held) => held?.digest == selection.digest) ||
              (history.contextHeld && await _liveBinding(tx, selection))))) {
    throw StoreException(failure);
  }
  await _validateMusclePin(tx, selection, unpinned: true);
}

/// The history failures of a selection whose context or binding revision
/// this store does not hold: no revision has its label, or another one has.
const _notReceived = {
  'catalog_context_unavailable',
  'catalog_context_mismatch',
  'catalog_binding_unavailable',
  'catalog_binding_mismatch',
};

/// Whether [selection] is its setup's live selection and [_liveBinding].
Future<bool> _liveSelection(
  LocalRead tx,
  CatalogSelectionEvidence selection,
) async {
  final context = await tx.record(
    LocalRef(tx.profileId, RecordKind.trackingContext, selection.contextId),
  );
  return context != null &&
      context['deleted'] == 0 &&
      CatalogSelectionEvidence.fromJson(
            decodeCatalogBytes(context['execution_bytes']!),
          ).digest ==
          selection.digest &&
      await _liveBinding(tx, selection);
}

/// Whether the live binding of [selection] still is its exercise: the same
/// variant, variant revision, family, namespace and profile, whatever bundle
/// the binding was last written with.
Future<bool> _liveBinding(
  LocalRead tx,
  CatalogSelectionEvidence selection,
) async {
  final bindingId = selection.bindingId;
  if (bindingId == null) return false;
  final binding = await tx.record(
    LocalRef(tx.profileId, RecordKind.catalogBinding, bindingId),
  );
  return binding != null &&
      binding['deleted'] == 0 &&
      binding['exercise_id'] == selection.exerciseId &&
      binding['variant_id'] == selection.variantId &&
      binding['variant_revision'] == selection.variantRevision &&
      binding['family_id'] == selection.familyId &&
      binding['catalog_namespace'] == selection.catalogNamespace &&
      base64Encode(
            (binding['measurement_profile_bytes'] as List).cast<int>(),
          ) ==
          base64Encode(localBytes(selection.profile.toJson()));
}

Future<void> _validateMusclePin(
  LocalRead tx,
  CatalogSelectionEvidence selection, {
  required bool unpinned,
}) async {
  if (selection.musclePinDigest == null) return;
  final pins = _CatalogMusclePinRead(
    await tx.getAll(
      'SELECT * FROM catalog_pins WHERE profile_id=? AND namespace=? AND pin_id=?',
      [tx.profileId, selection.musclePinNamespace, selection.musclePinDigest],
    ),
  );
  await pins.loadShared(tx);
  final resolution = _resolveRecordedMuscle(selection, pins);
  if (!resolution.available &&
      !(unpinned && resolution.reason == _missingPin)) {
    throw StoreException('catalog_${resolution.reason}');
  }
}

const _missingPin = 'missing_pin';

/// Whether [selection], saved with any bundle, is the execution [bundle]
/// calls the same variant (saved data across catalogs D5): the same variant
/// revision, family, execution digest and measurement profile, all as the
/// selection itself records them. A version 1 selection records no execution
/// and never is.
bool catalogSelectionMatches(
  CatalogSelectionEvidence selection,
  CatalogBundle bundle,
) {
  final variant = bundle.variants[selection.variantId];
  return variant != null &&
      selection.executionSha256 != null &&
      selection.catalogNamespace == 'alkion-exercises' &&
      variant.revision == selection.variantRevision &&
      variant.familyId == selection.familyId &&
      bundle.muscleProfileFor(variant.id)?.executionSha256 ==
          selection.executionSha256 &&
      catalogCanonicalJson(selection.profile.toJson()) ==
          catalogCanonicalJson(
            CatalogMeasurementProfileEvidence.fromCatalog(
              bundle.measurementFor(variant),
            ).toJson(),
          );
}

Future<List<OperationDependency>> catalogSelectionDependencies(
  LocalRead tx,
  CatalogSelectionEvidence selection,
) async {
  final ids = <String>{};
  final history = await _selectionHistory(tx, selection);
  for (final row in [history.context, history.binding]) {
    if (row?['operation_id'] != null) ids.add(row!['operation_id'] as String);
  }
  return [
    for (final id in ids)
      OperationDependency(tx.profileId, GrantFamily.workouts, id),
  ];
}

/// The deterministic catalog id of [key] in [profileId]'s store.
String _catalogId(String profileId, String key) =>
    const Uuid().v5(Namespace.url.value, 'alkion-catalog:$profileId:$key');

/// The local id [CatalogExecutionRepository] gives [key] in [profileId]'s
/// store: `exercise:<namespace>:<variant>` or `exercise:custom:<id>` for an
/// exercise, `binding:<namespace>:<variant>` for its catalog binding and
/// `context:<exercise id>:default` for its default tracking context. The
/// sync body formats give a downloaded record the same local ids, so the
/// picker finds it as its own.
String catalogLocalId(String profileId, String key) =>
    _catalogId(profileId, key);

/// A muscle resolution worker failed: its reads or its checks threw, or the
/// connection worker ended without a result. Callers present it as
/// unavailable, never as an empty workload.
const muscleResolutionWorkerFailed = 'muscle_resolution_worker_failed';

/// Test seam: while true, every muscle resolution worker throws on the
/// connection worker, so a worker failure reaches callers.
@visibleForTesting
bool debugFailMuscleResolutionWorker = false;

/// Muscle pins hashed and decoded by [CatalogExecutionRepository.resolveMuscles]
/// workers for this isolate so far: a cached resolution adds none.
@visibleForTesting
int get debugResolvedMusclePinDecodes => _resolvedMusclePinDecodes;
var _resolvedMusclePinDecodes = 0;

/// Shared muscle parts hashed, decoded and checked by
/// [CatalogExecutionRepository.resolveMuscles] workers so far, summed over
/// every connection worker (each keeps its own verified parts). A part a
/// worker verified before is compared in SQLite and adds none.
@visibleForTesting
int get debugResolvedSharedPartChecks => _resolvedSharedPartChecks;
var _resolvedSharedPartChecks = 0;

/// Distinct shared parts of kept version 3 successes that workers checked
/// again so far: once per part per call.
@visibleForTesting
int get debugRecheckedSharedParts => _recheckedSharedParts;
var _recheckedSharedParts = 0;

/// How far one selection's recorded resolution got on the worker.
enum _MuscleStage { foreign, history, recorded }

/// What the connection worker found for one selection: a refusal before its
/// recorded pin was consulted, or the recorded resolution itself. Everything
/// here is sendable between isolates.
final class _RecordedMuscle {
  const _RecordedMuscle(
    this.stage,
    this.resolution, {
    this.namespace,
    this.namespaceRows,
  });
  final _MuscleStage stage;

  /// The refusal's reason, or the recorded resolution.
  final CatalogMuscleResolution resolution;

  /// A version 1 selection's execution namespace and how many pins it held
  /// when resolved. Pins are only ever added, so the same count is the same
  /// candidate set.
  final String? namespace;
  final int? namespaceRows;
}

/// The worker's answer for one call: per resolution key, and how many pins
/// it hashed and decoded.
final class _RecordedMuscles {
  const _RecordedMuscles(
    this.selections,
    this.decodes, {
    required this.sharedChecks,
    required this.sharedRechecks,
  });
  final Map<String, _RecordedMuscle> selections;
  final int decodes;

  /// Shared parts hashed, decoded and checked on the worker.
  final int sharedChecks;

  /// Distinct shared parts of kept version 3 successes checked again.
  final int sharedRechecks;
}

/// Successful recorded resolutions of one store generation and profile
/// (plan D2), by selection resolution key. A recorded success cannot change
/// within a generation: pins and record revisions are immutable and only
/// ever added, its explicit pin is one primary key, and a version 1
/// namespace is rechecked by count. A version 3 success is rechecked against
/// its stored shared parts on every use (public catalog part A: a drifted
/// part is refused). Failures are never kept, because a later write can
/// supply what was missing.
final class _RecordedMuscleCache {
  _RecordedMuscleCache(this.profileId, this.generation);
  final String profileId;
  final int generation;
  final entries = <String, _RecordedMuscle>{};

  static final _byDatabase = Expando<_RecordedMuscleCache>(
    'recorded muscle resolutions',
  );

  /// [db]'s cache for [token]'s profile and generation; another profile or
  /// generation starts an empty one.
  static _RecordedMuscleCache of(LocalDatabase db, StoreToken token) {
    final cache = _byDatabase[db];
    if (cache != null &&
        cache.profileId == token.profileId &&
        cache.generation == token.generation) {
      return cache;
    }
    return _byDatabase[db] = _RecordedMuscleCache(
      token.profileId,
      token.generation,
    );
  }
}

/// Resolves [selections] (by resolution key) recorded in [tx] on its
/// connection worker (plan D1): their pins and record revisions are read,
/// hashed, decoded and checked there, so pin bytes never reach the UI
/// isolate. Top-level, so the worker copy captures only these arguments.
/// A [StoreException] (the worker's own [muscleResolutionWorkerFailed], or
/// one from [tx] such as an expired transaction context) is rethrown
/// unchanged; any other failure of the worker throws
/// [muscleResolutionWorkerFailed].
///
/// [recheck] holds kept version 3 successes (by resolution key) with the
/// shared part digests they were resolved from: each is answered again only
/// when one of those parts is no longer stored intact.
Future<_RecordedMuscles> _recordedMusclesOffUi(
  LocalRead tx,
  Map<String, CatalogSelectionEvidence> selections, {
  Map<String, (CatalogSelectionEvidence, Map<String, String>)> recheck =
      const {},
  required bool fail,
}) async {
  final profileId = tx.profileId;
  try {
    return await tx.computeWithDatabase(
      (db) async => _recordedMusclesIn(
        db,
        profileId,
        selections,
        recheck: recheck,
        fail: fail,
      ),
    );
  } on StoreException {
    // The worker's own failure, or the transaction's (an expired context):
    // its category is kept.
    rethrow;
  } on Object {
    // Anything else: the worker ended without a result, or its answer could
    // not be sent.
    throw const StoreException(muscleResolutionWorkerFailed);
  }
}

/// The worker side of [_recordedMusclesOffUi]: one profile-scoped read
/// supplies every pin and history revision [selections] use, then each is
/// checked as [CatalogExecutionRepository.resolveMuscles] always has.
/// Version 3 pins load and verify their shared parts here too. A [recheck]
/// entry whose shared parts are all still intact is left out of the answer;
/// any other is resolved again with [requested].
_RecordedMuscles _recordedMusclesIn(
  CommonDatabase db,
  String profileId,
  Map<String, CatalogSelectionEvidence> requested, {
  required Map<String, (CatalogSelectionEvidence, Map<String, String>)> recheck,
  required bool fail,
}) {
  try {
    if (fail) throw StateError('muscle resolution worker fault');
    List<Map<String, dynamic>> getAll(String sql, List<Object?> parameters) => [
      for (final row in db.select(sql, parameters))
        Map<String, dynamic>.from(row),
    ];
    final selections = {...requested};
    final checksBefore = _sharedPartChecks;
    var rechecked = 0;
    if (recheck.isNotEmpty) {
      // Each distinct part is checked once per call, however many kept
      // selections name it.
      final intact = <(String, String), bool>{
        for (final (_, digests) in recheck.values)
          for (final MapEntry(:key, :value) in digests.entries)
            (key, value): false,
      };
      rechecked = intact.length;
      // A part this isolate verified before is compared with its row inside
      // SQLite, so its bytes are neither read back nor hashed again. The row
      // is keyed by profile, namespace and digest, so it is the only one.
      final unverified = <String>{};
      for (final part in intact.keys) {
        final cached = _verifiedSharedParts[part];
        if (cached != null &&
            db.select(
              'SELECT 1 FROM catalog_pins WHERE profile_id=? AND namespace=? '
              'AND pin_id=? AND digest=? AND schema_version=? AND raw_bytes=?',
              [
                profileId,
                catalogMuscleSharedNamespace,
                part.$2,
                part.$2,
                catalogMuscleSharedSchema,
                cached.$1,
              ],
            ).isNotEmpty) {
          _keepVerifiedSharedPart(part, cached);
          intact[part] = true;
        } else {
          unverified.add(part.$2);
        }
      }
      // Any other part: the same check as a first read. Its row must be the
      // only one under its digest, hash to the digest and pass its schema.
      if (unverified.isNotEmpty) {
        final stored = <Object?, List<Map<String, dynamic>>>{};
        for (final chunk in _sharedChunks(unverified)) {
          for (final row in getAll(_sharedPartsSql(chunk.length), [
            profileId,
            catalogMuscleSharedNamespace,
            ...chunk,
          ])) {
            (stored[row['pin_id']] ??= []).add(row);
          }
        }
        for (final part in intact.keys.toList()) {
          if (intact[part]!) continue;
          final rows = stored[part.$2];
          intact[part] =
              rows != null &&
              rows.length == 1 &&
              _verifiedSharedPart(part.$1, part.$2, rows.single) != null;
        }
      }
      for (final MapEntry(:key, value: (selection, digests))
          in recheck.entries) {
        if (!digests.entries.every((e) => intact[(e.key, e.value)]!)) {
          selections[key] = selection;
        }
      }
    }
    final rows = <Map<String, dynamic>>[];
    final explicitPins = {
      for (final selection in selections.values)
        if (selection.musclePinDigest != null)
          (selection.musclePinNamespace, selection.musclePinDigest),
    }.toList();
    for (var offset = 0; offset < explicitPins.length; offset += 250) {
      final chunk = explicitPins.skip(offset).take(250).toList();
      rows.addAll(
        getAll(
          'SELECT * FROM catalog_pins WHERE profile_id=? AND '
          '(${List.filled(chunk.length, '(namespace=? AND pin_id=?)').join(' OR ')})',
          [
            profileId,
            for (final ref in chunk) ...[ref.$1, ref.$2],
          ],
        ),
      );
    }
    // V1 has no pin pointer; only its execution namespace can supply candidates.
    final legacyNamespaces = {
      for (final selection in selections.values)
        if (selection.musclePinDigest == null && selection.variantId != null)
          '${selection.catalogNamespace}:execution',
    };
    final namespaceRows = <String, int>{};
    for (final namespace in legacyNamespaces) {
      final found = getAll(
        'SELECT * FROM catalog_pins WHERE profile_id=? AND namespace=?',
        [profileId, namespace],
      );
      namespaceRows[namespace] = found.length;
      rows.addAll(found);
    }
    final references = <(String, String, int)>{
      for (final selection in selections.values) ...[
        ('trackingContext', selection.contextId, selection.contextRevision),
        if (selection.bindingId != null)
          ('catalogBinding', selection.bindingId!, selection.bindingRevision!),
      ],
    }.toList();
    final history = <(String, String, int), Map<String, dynamic>>{};
    // Stay below SQLite's portable parameter limit while batching exact refs.
    for (var offset = 0; offset < references.length; offset += 250) {
      final chunk = references.skip(offset).take(250).toList();
      for (final row in getAll(
        'SELECT kind,record_id,revision,payload_bytes,deleted FROM record_revisions '
        'WHERE profile_id=? AND (${List.filled(chunk.length, '(kind=? AND record_id=? AND revision=?)').join(' OR ')})',
        [
          profileId,
          for (final ref in chunk) ...[ref.$1, ref.$2, ref.$3],
        ],
      )) {
        history[(
              row['kind'] as String,
              row['record_id'] as String,
              row['revision'] as int,
            )] =
            row;
      }
    }
    final pins = _CatalogMusclePinRead(rows)..loadSharedFrom(getAll, profileId);
    bool? labelsHeld;
    _RecordedMuscle resolve(CatalogSelectionEvidence selection) {
      if (selection.variantId != null &&
          selection.exerciseId !=
              _catalogId(
                profileId,
                'exercise:${selection.catalogNamespace}:${selection.variantId}',
              )) {
        return const _RecordedMuscle(
          _MuscleStage.foreign,
          CatalogMuscleResolution(reason: 'foreign_profile_or_namespace'),
        );
      }
      final context =
          history[(
            'trackingContext',
            selection.contextId,
            selection.contextRevision,
          )];
      final binding =
          history[(
            'catalogBinding',
            selection.bindingId,
            selection.bindingRevision,
          )];
      var failure = _catalogSelectionHistoryFailure(
        selection,
        context,
        binding,
      );
      // As [_selectionHistory]: the revisions a server record wrote with
      // the selection's labels.
      if (failure != null &&
          (labelsHeld ??= getAll(_labelsHeldSql, const []).isNotEmpty)) {
        List<Map<String, dynamic>> labelled(
          String kind,
          String id,
          int label,
        ) => getAll(_labelledRevisionSql, [profileId, kind, id, label]);
        failure = _firstHistory(
          selection,
          [
            context,
            ...labelled(
              'trackingContext',
              selection.contextId,
              selection.contextRevision,
            ),
          ],
          [
            binding,
            if (selection.bindingId != null)
              ...labelled(
                'catalogBinding',
                selection.bindingId!,
                selection.bindingRevision!,
              ),
          ],
        ).failure;
      }
      if (failure != null) {
        return _RecordedMuscle(
          _MuscleStage.history,
          CatalogMuscleResolution(reason: failure),
        );
      }
      final namespace =
          selection.musclePinDigest == null && selection.variantId != null
          ? '${selection.catalogNamespace}:execution'
          : null;
      return _RecordedMuscle(
        _MuscleStage.recorded,
        _resolveRecordedMuscle(selection, pins),
        namespace: namespace,
        namespaceRows: namespaceRows[namespace],
      );
    }

    final resolved = {
      for (final MapEntry(:key, value: selection) in selections.entries)
        key: resolve(selection),
    };
    return _RecordedMuscles(
      resolved,
      pins.decodes,
      sharedChecks: _sharedPartChecks - checksBefore,
      sharedRechecks: rechecked,
    );
  } on Object {
    // Only a sendable error may leave the worker.
    throw const StoreException(muscleResolutionWorkerFailed);
  }
}

final class CatalogExecutionRepository {
  const CatalogExecutionRepository.local(this.db);
  final LocalDatabase db;
  String _id(String key) => _catalogId(db.profileId, key);
  String defaultContextIdFor(String exerciseId) =>
      _id('context:$exerciseId:default');
  bool isDefaultContext(CatalogSelectionEvidence selection) =>
      selection.contextId == defaultContextIdFor(selection.exerciseId);

  Future<PreparedCatalogSelection> prepareSelection({
    CatalogBundle? bundle,
    String? variantId,
    required String displayLabel,
    String setupId = 'default',
    String? nickname,
    String? customId,
    CatalogMeasurementProfileEvidence? profile,
    Set<String> personalGroups = const {},
    String catalogNamespace = 'alkion-exercises',
    String labelPolicy = 'eligible-familiar/1',
    String resistanceSource = 'unknown',
    String loadConvention = 'unknown',
    String? operationId,
  }) async {
    final token = db.token;
    return db.readTransaction(
      (tx) => prepareSelectionIn(
        tx,
        bundle: bundle,
        variantId: variantId,
        displayLabel: displayLabel,
        setupId: setupId,
        nickname: nickname,
        customId: customId,
        profile: profile,
        personalGroups: personalGroups,
        catalogNamespace: catalogNamespace,
        labelPolicy: labelPolicy,
        resistanceSource: resistanceSource,
        loadConvention: loadConvention,
        operationId: operationId,
      ),
      expected: token,
    );
  }

  /// [prepareSelection] inside the read [tx], for a caller that reads more
  /// in the same transaction.
  Future<PreparedCatalogSelection> prepareSelectionIn(
    LocalRead tx, {
    CatalogBundle? bundle,
    String? variantId,
    required String displayLabel,
    String setupId = 'default',
    String? nickname,
    String? customId,
    CatalogMeasurementProfileEvidence? profile,
    Set<String> personalGroups = const {},
    String catalogNamespace = 'alkion-exercises',
    String labelPolicy = 'eligible-familiar/1',
    String resistanceSource = 'unknown',
    String loadConvention = 'unknown',
    String? operationId,
  }) async {
    final token = tx.token;
    final assessed = bundle?.isPublic ?? false;
    if (assessed && catalogNamespace != 'alkion-exercises') {
      throw const StoreException('catalog_namespace_mismatch');
    }
    final variant = variantId == null ? null : bundle?.variants[variantId];
    if ((variantId != null && variant == null) ||
        (variantId == null && (customId == null || profile == null))) {
      throw const StoreException('catalog_unavailable');
    }
    final metricProfile = variant == null
        ? profile!
        : CatalogMeasurementProfileEvidence.fromCatalog(
            bundle!.measurementFor(variant),
          );
    final definitionKey = variant == null
        ? 'custom:$customId'
        : '$catalogNamespace:$variantId';
    final exerciseId = _id('exercise:$definitionKey');
    final bindingId = variant == null ? null : _id('binding:$definitionKey');
    final contextId = setupId == 'default'
        ? defaultContextIdFor(exerciseId)
        : setupId;
    final binding = bindingId == null
        ? null
        : await tx.record(
            LocalRef(tx.profileId, RecordKind.catalogBinding, bindingId),
          );
    if (binding != null &&
        (binding['deleted'] == 1 ||
            binding['variant_revision'] != variant!.revision ||
            binding['catalog_namespace'] != catalogNamespace)) {
      throw const StoreException('incompatible_catalog_revision');
    }
    final context = await tx.record(
      LocalRef(tx.profileId, RecordKind.trackingContext, contextId),
    );
    final previousSelection = context == null
        ? null
        : CatalogSelectionEvidence.fromJson(
            decodeCatalogBytes(context['execution_bytes']!),
          );
    // The label selections use for the binding's current revision.
    final bindingLabel = binding == null
        ? null
        : await catalogRevisionLabel(
            tx,
            RecordKind.catalogBinding,
            bindingId!,
            binding['revision'] as int,
          );
    final upgradingBinding =
        binding != null && binding['bundle_digest'] != bundle?.digest;
    final upgradingContext =
        previousSelection != null &&
        previousSelection.bundleDigest != bundle?.digest;
    if (previousSelection != null) {
      if (context!['deleted'] == 1 ||
          previousSelection.exerciseId != exerciseId ||
          previousSelection.variantId != variantId ||
          previousSelection.catalogNamespace != catalogNamespace) {
        throw const StoreException('catalog_context_mismatch');
      }
      final upgrading = upgradingContext || upgradingBinding;
      await validateCatalogSelection(
        tx,
        previousSelection,
        live: true,
        unpinned: upgrading,
      );
      if (!upgrading) {
        return PreparedCatalogSelection(previousSelection, null, token);
      }
    }
    if (upgradingBinding || upgradingContext) {
      // A binding can have several contexts. Use its exact immutable selection,
      // never a label or a current definition as evidence of compatibility.
      CatalogSelectionEvidence? observed = previousSelection;
      if (upgradingBinding &&
          (observed == null || observed.bindingRevision != bindingLabel)) {
        final contexts = await tx.getAll(
          'SELECT execution_bytes FROM exercise_tracking_contexts WHERE profile_id=? AND binding_id=? AND binding_revision=?',
          [tx.profileId, bindingId, bindingLabel],
        );
        if (contexts.isNotEmpty) {
          observed = CatalogSelectionEvidence.fromJson(
            decodeCatalogBytes(contexts.first['execution_bytes']!),
          );
        }
      }
      // Only the pins these selections name: a version 1 selection names
      // its namespace, a later one its own pin.
      final pins = _CatalogMusclePinRead([
        for (final (namespace, id) in {
          for (final named in {?previousSelection, ?observed})
            named.musclePinDigest == null
                ? ('${named.catalogNamespace}:execution', null)
                : (named.musclePinNamespace, named.musclePinDigest),
        })
          ...await tx.getAll(
            'SELECT * FROM catalog_pins WHERE profile_id=? AND namespace=?'
            '${id == null ? '' : ' AND pin_id=?'}',
            [tx.profileId, namespace, ?id],
          ),
      ]);
      await pins.loadShared(tx);
      final current = bundle?.muscleProfileFor(variantId!);
      bool compatible(CatalogSelectionEvidence observed) {
        final old = _resolveRecordedMuscle(observed, pins);
        // Without its pin, what the selection itself records decides.
        if (old.reason == _missingPin) {
          return bundle != null && catalogSelectionMatches(observed, bundle);
        }
        return old.profile != null &&
            current != null &&
            old.profile!.executionSha256 == current.executionSha256 &&
            (old.profile!.isLegacy ||
                current.isLegacy ||
                catalogCanonicalJson(old.profile!.measurementDefinition) ==
                    catalogCanonicalJson(current.measurementDefinition)) &&
            catalogCanonicalJson(observed.profile.toJson()) ==
                catalogCanonicalJson(metricProfile.toJson());
      }

      // The binding and the setup can come from different bundles.
      if (observed == null ||
          !compatible(observed) ||
          (previousSelection != null &&
              !identical(previousSelection, observed) &&
              !compatible(previousSelection))) {
        throw const StoreException('incompatible_catalog_revision');
      }
    }
    final exercise = await tx.record(
      LocalRef(tx.profileId, RecordKind.exercise, exerciseId),
    );
    if (exercise != null && exercise['deleted'] == 1) {
      throw const StoreException('deleted_target');
    }
    if (exercise != null && variant == null) {
      final definition = CatalogExecutionDefinition.fromJson(
        decodeCatalogBytes(exercise['execution_definition_bytes']!),
      );
      if (jsonEncode(definition.profile.toJson()) !=
          jsonEncode(metricProfile.toJson())) {
        throw const StoreException('catalog_definition_mismatch');
      }
    }
    final muscle = assessed ? bundle!.muscleProfileFor(variantId!) : null;
    if (assessed && muscle == null) {
      throw const StoreException('catalog_unavailable');
    }
    // A shared part goes inline only when this profile does not hold it
    // yet; execution stores it with the pin. Held rows are immutable, so a
    // corrupt one could never be replaced: refuse before preparing.
    final digests = muscle?.sharedPartDigests ?? const <String, String>{};
    final held = <String>{};
    if (digests.isNotEmpty) {
      for (final row in await tx.getAll(
        'SELECT pin_id,digest,schema_version,raw_bytes FROM catalog_pins '
        'WHERE profile_id=? AND namespace=? AND '
        'pin_id IN (${List.filled(digests.length, '?').join(',')})',
        [tx.profileId, catalogMuscleSharedNamespace, ...digests.values],
      )) {
        final digest = row['pin_id'] as String;
        if (!_sharedPartIntact(row, digest)) {
          throw const StoreException('catalog_pin_part_corrupt');
        }
        held.add(digest);
      }
    }
    final inlineShared = {
      for (final e in digests.entries)
        if (!held.contains(e.value)) e.value: muscle!.sharedPart(e.key),
    };
    final label =
        binding?['stable_label'] as String? ??
        exercise?['name'] as String? ??
        displayLabel;
    final selection = CatalogSelectionEvidence(
      exerciseId: exerciseId,
      contextId: contextId,
      contextRevision: (context?['revision'] as int? ?? 0) + 1,
      bindingId: bindingId,
      // A new binding revision is this phone's: labelled with its number.
      bindingRevision: bindingId == null
          ? null
          : binding == null
          ? 1
          : upgradingBinding
          ? (binding['revision'] as int) + 1
          : bindingLabel,
      familyId: variant?.familyId,
      variantId: variantId,
      variantRevision: variant?.revision,
      bundleDigest: bundle?.digest,
      musclePinNamespace: muscle == null ? null : catalogMusclePinNamespace,
      musclePinDigest: muscle == null
          ? null
          : sha256.convert(localBytes(muscle.toJson())).toString(),
      executionSha256: muscle?.executionSha256,
      catalogNamespace: catalogNamespace,
      // A newer presentation policy never relabels a saved binding/context.
      labelPolicy:
          previousSelection?.labelPolicy ??
          (binding?['label_policy'] as String?) ??
          labelPolicy,
      profile: metricProfile,
      displayLabel: label,
      contextLabel: previousSelection?.contextLabel ?? nickname?.trim() ?? '',
      resistanceSource: previousSelection?.resistanceSource ?? resistanceSource,
      loadConvention: previousSelection?.loadConvention ?? loadConvention,
    );
    final definition = CatalogExecutionDefinition(
      profile: metricProfile,
      displayLabel: label,
      personalGroups: personalGroups,
    );
    final input = <String, Object?>{
      'catalog_contract': 1,
      'selection': selection.toJson(),
      'definition': definition.toJson(),
      'create_exercise': exercise == null,
      'create_binding': bindingId != null && binding == null,
      'upgrade_binding': upgradingBinding,
      'binding_base': binding?['revision'],
      'context_base': context?['revision'] ?? 0,
      if (muscle != null) 'muscle_pin': muscle.toJson(),
      if (inlineShared.isNotEmpty) 'muscle_shared': inlineShared,
      if (variant != null)
        'pin': {
          'variantId': variant.id,
          'variantRevision': variant.revision,
          'familyId': variant.familyId,
          'bundleDigest': bundle!.digest,
          'names': variant.names,
          'facets': variant.facets,
          'equipmentKind': variant.equipmentKind,
          'muscleCoverage': variant.muscleCoverage,
          'muscleRelationships': [
            for (final relationship in variant.muscleRelationships)
              {
                'anatomyNodeId': relationship.anatomyNodeId,
                'role': relationship.role,
              },
          ],
          'measurementProfile': metricProfile.toJson(),
        },
    };
    final intent = prepareDomain(
      db,
      exercise == null ? RecordKind.exercise : RecordKind.trackingContext,
      exercise == null
          ? LocalActionKind.catalogDefinitionCreate
          : LocalActionKind.catalogContextCreate,
      exercise == null ? exerciseId : contextId,
      exercise == null ? 0 : (context?['revision'] as int? ?? 0),
      input,
      operationId: operationId,
      dependencies: binding == null
          ? const []
          : [
              for (final row in await tx.getAll(
                "SELECT operation_id FROM record_revisions WHERE profile_id=? AND kind='catalogBinding' AND record_id=? AND revision=? AND operation_id IS NOT NULL",
                [tx.profileId, bindingId, binding['revision']],
              ))
                OperationDependency(
                  tx.profileId,
                  GrantFamily.workouts,
                  row['operation_id'] as String,
                ),
            ],
      eligibility: SyncEligibility.unsupportedMapping,
    );
    return PreparedCatalogSelection(selection, intent, token);
  }

  Future<CatalogOwnedSelection> commitPrepared(
    PreparedCatalogSelection prepared,
  ) async {
    final intent = prepared.intent;
    if (intent != null) {
      try {
        await db.apply(
          intent.action,
          (tx) => executePreparedInTransaction(tx, intent),
          expected: intent.token,
        );
      } on StoreException catch (error) {
        // Another independently prepared first selection may have won. Only a
        // certain revision conflict may resolve to exactly the same durable IDs.
        if (error.category != 'revision_conflict') rethrow;
        await db.readTransaction(
          (tx) => validateCatalogSelection(tx, prepared.selection),
          expected: prepared.token,
        );
      }
    }
    return db.readTransaction(
      (tx) => ownedSelectionIn(tx, prepared.selection),
      expected: prepared.token,
    );
  }

  /// The committed [selection] with its exercise and dependencies, read in
  /// [tx] after validating it, as [commitPrepared] returns it.
  Future<CatalogOwnedSelection> ownedSelectionIn(
    LocalRead tx,
    CatalogSelectionEvidence selection,
  ) async {
    await validateCatalogSelection(tx, selection, live: true);
    final row = await tx.record(
      LocalRef(tx.profileId, RecordKind.exercise, selection.exerciseId),
    );
    if (row == null || row['deleted'] == 1) {
      throw const StoreException('missing_reference');
    }
    return CatalogOwnedSelection(
      exercise: Exercise.fromRow(row),
      selection: selection,
      dependencies: await catalogSelectionDependencies(tx, selection),
    );
  }

  Future<Object?> executePreparedInTransaction(
    LocalTransaction tx,
    PreparedDomainAction intent,
  ) async {
    if (tx.action?.hash != intent.action.hash ||
        intent.input['catalog_contract'] != 1) {
      throw const StoreException('prepared_action_mismatch');
    }
    final input = intent.input;
    final selection = CatalogSelectionEvidence.fromJson(
      catalogEvidenceObject(input['selection']),
    );
    if (intent.action.action == LocalActionKind.catalogContextRename) {
      final previous = await observedRecord(
        tx,
        intent.action.target,
        intent.action.baseLocalRevision,
      );
      final oldSelection = CatalogSelectionEvidence.fromJson(
        decodeCatalogBytes(previous['execution_bytes']!),
      );
      if (selection.contextId != intent.action.target.id ||
          selection.contextRevision != intent.action.baseLocalRevision + 1 ||
          !sameCatalogCompatibilityKey(
            oldSelection.compatibilityKey,
            selection.compatibilityKey,
          )) {
        throw const StoreException('catalog_context_mismatch');
      }
      await putDomain(tx, intent.action.target, {
        ...projectionFields(previous),
        'label': selection.contextLabel,
        'execution_bytes': localBytes(selection.toJson()),
      });
      await validateCatalogSelection(tx, selection, live: true, unpinned: true);
      return {
        'context_id': selection.contextId,
        'context_revision': selection.contextRevision,
      };
    }
    if (await tx.latestRevision(
          LocalRef(
            tx.profileId,
            RecordKind.trackingContext,
            selection.contextId,
          ),
        ) !=
        (input['context_base'] ?? 0)) {
      throw const StoreException('revision_conflict');
    }
    if (input['upgrade_binding'] == true) {
      await observedRecord(
        tx,
        LocalRef(tx.profileId, RecordKind.catalogBinding, selection.bindingId!),
        input['binding_base'] as int,
      );
    }
    if (input['create_exercise'] == true) {
      final ref = LocalRef(
        tx.profileId,
        RecordKind.exercise,
        selection.exerciseId,
      );
      if (await tx.latestRevision(ref) != 0) {
        throw const StoreException('revision_conflict');
      }
      await putDomain(tx, ref, {
        'name': selection.displayLabel,
        'slug': uniqueSlug(selection.displayLabel, selection.exerciseId),
        'muscle_group': '',
        'compound': 0,
        'base_weight_kg': null,
        'plate_step_kg': null,
        'default_warmup_sets': 0,
        'default_working_sets': 1,
        'is_template': 0,
        'created_at': intent.createdAt,
        'execution_definition_bytes': localBytes(input['definition']),
      });
    }
    if (input['create_binding'] == true || input['upgrade_binding'] == true) {
      await putDomain(
        tx,
        LocalRef(tx.profileId, RecordKind.catalogBinding, selection.bindingId!),
        {
          'exercise_id': selection.exerciseId,
          'catalog_namespace': selection.catalogNamespace,
          'family_id': selection.familyId,
          'variant_id': selection.variantId,
          'variant_revision': selection.variantRevision,
          'bundle_digest': selection.bundleDigest,
          'label_policy': selection.labelPolicy,
          'stable_label': selection.displayLabel,
          'measurement_profile_bytes': localBytes(selection.profile.toJson()),
        },
      );
    }
    if (input['pin'] != null) {
      final pinBytes = localBytes(input['pin']);
      final digest = sha256.convert(pinBytes).toString();
      await tx.execute(
        'INSERT OR IGNORE INTO catalog_pins VALUES(?,?,?,?,?,?,?,?)',
        [
          tx.profileId,
          '${selection.catalogNamespace}:execution',
          digest,
          digest,
          'alkion-execution-pin/1',
          pinBytes,
          localBytes({'bundle_digest': selection.bundleDigest}),
          intent.createdAt,
        ],
      );
    }
    if (input['muscle_pin'] != null) {
      await _storeMusclePin(tx, intent, selection);
    }
    final exercise = await tx.record(
      LocalRef(tx.profileId, RecordKind.exercise, selection.exerciseId),
    );
    if (exercise == null || exercise['deleted'] == 1) {
      throw const StoreException('missing_reference');
    }
    await putDomain(
      tx,
      LocalRef(tx.profileId, RecordKind.trackingContext, selection.contextId),
      {
        'exercise_id': selection.exerciseId,
        'binding_id': selection.bindingId,
        'binding_revision': selection.bindingRevision,
        'label': selection.contextLabel,
        'resistance_source': selection.resistanceSource,
        'load_convention': selection.loadConvention,
        'execution_bytes': localBytes(selection.toJson()),
      },
    );
    await validateCatalogSelection(tx, selection, live: true);
    return {
      'exercise_id': selection.exerciseId,
      'context_id': selection.contextId,
    };
  }

  /// Writes the version 3 pin and the shared parts it carries inline; every
  /// other shared part must already be held intact, or the pin is refused.
  Future<void> _storeMusclePin(
    LocalTransaction tx,
    PreparedDomainAction intent,
    CatalogSelectionEvidence selection,
  ) async {
    final input = intent.input;
    final pin = catalogEvidenceObject(input['muscle_pin']);
    final bytes = localBytes(pin);
    final parts = pin['sharedParts'];
    final inline = input['muscle_shared'] == null
        ? const <String, dynamic>{}
        : catalogEvidenceObject(input['muscle_shared']);
    bool valid(void Function() check) {
      try {
        check();
        return true;
      } on Object {
        return false;
      }
    }

    if (sha256.convert(bytes).toString() != selection.musclePinDigest ||
        !valid(() => validateCatalogMusclePin(pin)) ||
        parts is! Map<String, dynamic> ||
        !inline.keys.every(parts.values.contains)) {
      throw const StoreException('catalog_pin_mismatch');
    }
    for (final MapEntry(:key, :value) in parts.entries) {
      final digest = value as String, part = inline[digest];
      if (part != null) {
        final partBytes = localBytes(part);
        if (sha256.convert(partBytes).toString() != digest ||
            part is! Map<String, dynamic> ||
            !valid(() => validateCatalogMuscleSharedPart(key, part))) {
          throw const StoreException('catalog_pin_mismatch');
        }
        await tx.execute(
          'INSERT OR IGNORE INTO catalog_pins VALUES(?,?,?,?,?,?,?,?)',
          [
            tx.profileId,
            catalogMuscleSharedNamespace,
            digest,
            digest,
            catalogMuscleSharedSchema,
            partBytes,
            localBytes({'part': key}),
            intent.createdAt,
          ],
        );
      }
      // An ignored insert keeps an existing row, so every part, inline or
      // held, must now be stored intact under its digest; inline bytes never
      // stand in for a stored row.
      final stored = await tx.getOptional(
        'SELECT pin_id,digest,schema_version,raw_bytes FROM catalog_pins '
        'WHERE profile_id=? AND namespace=? AND pin_id=?',
        [tx.profileId, catalogMuscleSharedNamespace, digest],
      );
      if (stored == null) {
        throw const StoreException('catalog_pin_incomplete');
      }
      if (!_sharedPartIntact(stored, digest)) {
        throw const StoreException('catalog_pin_part_corrupt');
      }
    }
    await tx.execute(
      'INSERT OR IGNORE INTO catalog_pins VALUES(?,?,?,?,?,?,?,?)',
      [
        tx.profileId,
        selection.musclePinNamespace,
        selection.musclePinDigest,
        selection.musclePinDigest,
        catalogMusclePinSchema,
        bytes,
        localBytes({'source_bundle_sha256': pin['sourceBundleSha256']}),
        intent.createdAt,
      ],
    );
  }

  /// One profile-scoped read supplies every pin used by the workout. Current
  /// definitions and their tombstones do not erase immutable historical pins.
  ///
  /// The recorded resolution runs on the read transaction's connection
  /// worker (plan D1), and its successes are kept for this store generation
  /// and profile (D2); the comparison with [currentBundle] stays here. A
  /// worker failure throws, so callers present it as unavailable.
  Future<Map<String, CatalogMuscleResolution>> resolveMuscles(
    List<CatalogSelectionEvidence> selections, {
    CatalogBundle? currentBundle,
    bool currentAssessment = false,
    bool newUse = false,
  }) => db.readTransaction(
    (tx) => resolveMusclesIn(
      tx,
      selections,
      currentBundle: currentBundle,
      currentAssessment: currentAssessment,
      newUse: newUse,
    ),
  );

  /// [resolveMuscles] inside the read [tx].
  ///
  /// [newUse] is for work that is planned or starting, never for recorded
  /// sets: the current assessment is then also given for a selection whose
  /// pin or revisions this store never received, when the selection itself
  /// records the current execution ([catalogSelectionMatches]). Such a
  /// resolution has no recorded profile and keeps the `reason` there is none
  /// (saved data across catalogs D6).
  Future<Map<String, CatalogMuscleResolution>> resolveMusclesIn(
    LocalRead tx,
    List<CatalogSelectionEvidence> selections, {
    CatalogBundle? currentBundle,
    bool currentAssessment = false,
    bool newUse = false,
  }) async {
    final unique = {
      for (final selection in selections)
        selection.muscleResolutionKey: selection,
    };
    if (unique.isEmpty) return {};
    final recorded = await _recordedMuscles(tx, unique);
    return {
      for (final MapEntry(:key, value: selection) in unique.entries)
        key: _forNewUse(
          selection,
          _assessCurrent(
            selection,
            recorded[key]!,
            currentBundle: currentBundle,
            currentAssessment: currentAssessment || newUse,
          ),
          newUse ? currentBundle : null,
        ),
    };
  }

  /// The recorded stage of [unique] in [tx]: this generation's cached
  /// successes whose evidence is unchanged, and the rest from the worker.
  Future<Map<String, _RecordedMuscle>> _recordedMuscles(
    LocalRead tx,
    Map<String, CatalogSelectionEvidence> unique,
  ) async {
    final cache = _RecordedMuscleCache.of(db, tx.token);
    final found = <String, _RecordedMuscle>{
      for (final key in unique.keys)
        if (cache.entries[key] case final hit?) key: hit,
    };
    // A version 1 success holds while its namespace gained no pin.
    final namespaces = {
      for (final hit in found.values)
        if (hit.namespace case final namespace?) namespace,
    }.toList();
    if (namespaces.isNotEmpty) {
      final counts = {
        for (final row in await tx.getAll(
          'SELECT namespace,COUNT(*) AS n FROM catalog_pins WHERE profile_id=? '
          'AND namespace IN (${List.filled(namespaces.length, '?').join(',')}) '
          'GROUP BY namespace',
          [tx.profileId, ...namespaces],
        ))
          row['namespace']: row['n'],
      };
      found.removeWhere((key, hit) {
        final stale =
            hit.namespace != null && counts[hit.namespace] != hit.namespaceRows;
        if (stale) cache.entries.remove(key);
        return stale;
      });
    }
    final missing = {
      for (final MapEntry(:key, :value) in unique.entries)
        if (!found.containsKey(key)) key: value,
    };
    // A version 3 success also needs its shared parts still intact: the
    // worker checks them without decoding a pin and answers again for any
    // that is not, so a drifted part is refused, never served from here.
    final recheck = {
      for (final MapEntry(:key, value: hit) in found.entries)
        if (hit.resolution.profile?.sharedPartDigests case final digests?)
          key: (unique[key]!, digests),
    };
    if (missing.isEmpty && recheck.isEmpty) return found;
    final resolved = await _recordedMusclesOffUi(
      tx,
      missing,
      recheck: recheck,
      fail: debugFailMuscleResolutionWorker,
    );
    _resolvedMusclePinDecodes += resolved.decodes;
    _resolvedSharedPartChecks += resolved.sharedChecks;
    _recheckedSharedParts += resolved.sharedRechecks;
    for (final MapEntry(:key, :value) in resolved.selections.entries) {
      found[key] = value;
      if (value.stage == _MuscleStage.recorded && value.resolution.available) {
        cache.entries[key] = value;
      } else {
        cache.entries.remove(key);
      }
    }
    return found;
  }

  /// [resolution], or with a [bundle] for new use the current assessment of a
  /// [selection] of which this store only lacks the pin or the revisions.
  static CatalogMuscleResolution _forNewUse(
    CatalogSelectionEvidence selection,
    CatalogMuscleResolution resolution,
    CatalogBundle? bundle,
  ) =>
      bundle == null ||
          !(resolution.reason == _missingPin ||
              _notReceived.contains(resolution.reason)) ||
          !catalogSelectionMatches(selection, bundle)
      ? resolution
      : CatalogMuscleResolution(
          profile: bundle.muscleProfileFor(selection.variantId!),
          reason: resolution.reason,
          currentAssessment: true,
        );

  /// The selection new work on [selection]'s setup starts from: [selection]
  /// itself while this store holds the revisions it names, else the setup's
  /// live selection when it is the same setup (`setupKey`). A plan slot can
  /// quote a revision a phone that joined by sync never received.
  Future<CatalogSelectionEvidence> heldSelectionIn(
    LocalRead tx,
    CatalogSelectionEvidence selection,
  ) async {
    final failure = (await _selectionHistory(tx, selection)).failure;
    if (!_notReceived.contains(failure)) return selection;
    final context = await tx.record(
      LocalRef(tx.profileId, RecordKind.trackingContext, selection.contextId),
    );
    if (context == null || context['deleted'] == 1) return selection;
    final live = CatalogSelectionEvidence.fromJson(
      decodeCatalogBytes(context['execution_bytes']!),
    );
    return live.setupKey == selection.setupKey ? live : selection;
  }

  /// [selection]'s resolution from what [found] recorded, compared with the
  /// current assessment of [currentBundle] when [currentAssessment] is set.
  static CatalogMuscleResolution _assessCurrent(
    CatalogSelectionEvidence selection,
    _RecordedMuscle found, {
    required CatalogBundle? currentBundle,
    required bool currentAssessment,
  }) {
    switch (found.stage) {
      case _MuscleStage.foreign:
        return found.resolution;
      case _MuscleStage.history:
        return CatalogMuscleResolution(
          reason: found.resolution.reason,
          currentAssessment: currentAssessment,
        );
      case _MuscleStage.recorded:
        break;
    }
    final recorded = found.resolution;
    if (!currentAssessment) return recorded;
    final current = currentBundle?.muscleProfileFor(selection.variantId ?? '');
    if (recorded.profile == null) {
      return CatalogMuscleResolution(
        reason: recorded.reason,
        currentAssessment: true,
      );
    }
    if (current == null) {
      return CatalogMuscleResolution(
        recordedProfile: recorded.profile,
        reason: 'current_unavailable',
        currentAssessment: true,
      );
    }
    if (selection.catalogNamespace != 'alkion-exercises' ||
        current.executionSha256 != recorded.profile!.executionSha256 ||
        (!current.isLegacy &&
            !recorded.profile!.isLegacy &&
            catalogCanonicalJson(current.measurementDefinition) !=
                catalogCanonicalJson(
                  recorded.profile!.measurementDefinition,
                ))) {
      return CatalogMuscleResolution(
        recordedProfile: recorded.profile,
        reason: 'incompatible_current_execution',
        currentAssessment: true,
      );
    }
    return CatalogMuscleResolution(
      profile: current,
      recordedProfile: recorded.profile,
      currentAssessment: true,
    );
  }

  static const _selectionsSql =
      'SELECT execution_bytes FROM exercise_tracking_contexts WHERE profile_id=? AND exercise_id=? AND deleted=0 ORDER BY id';

  /// The current selection of each of the exercise's setups, read in [tx].
  Future<List<CatalogSelectionEvidence>> selectionsForExerciseIn(
    LocalRead tx,
    String id,
  ) async => [
    for (final row in await tx.getAll(_selectionsSql, [tx.profileId, id]))
      CatalogSelectionEvidence.fromJson(
        decodeCatalogBytes(row['execution_bytes']!),
      ),
  ];

  Future<List<OperationDependency>> dependenciesForSelection(
    CatalogSelectionEvidence selection,
  ) => db.readTransaction((tx) => catalogSelectionDependencies(tx, selection));

  PreparedCatalogSelection prepareNewContext(
    CatalogSelectionEvidence previous, {
    String? contextId,
    String? nickname,
    String? operationId,
    List<OperationDependency> dependencies = const [],
  }) {
    final selection = CatalogSelectionEvidence.fromJson({
      ...previous.toJson(),
      'contextId': contextId ?? domainUuid.v4(),
      'contextRevision': 1,
      'contextLabel': nickname?.trim() ?? '',
    });
    final intent = prepareDomain(
      db,
      RecordKind.trackingContext,
      LocalActionKind.catalogContextCreate,
      selection.contextId,
      0,
      {
        'catalog_contract': 1,
        'selection': selection.toJson(),
        'create_exercise': false,
        'create_binding': false,
      },
      operationId: operationId,
      dependencies: dependencies,
      eligibility: SyncEligibility.unsupportedMapping,
    );
    return PreparedCatalogSelection(selection, intent, db.token);
  }

  PreparedDomainAction prepareRenameContext(
    CatalogSelectionEvidence selection,
    String label, {
    String? operationId,
    List<OperationDependency> dependencies = const [],
  }) => prepareDomain(
    db,
    RecordKind.trackingContext,
    LocalActionKind.catalogContextRename,
    selection.contextId,
    selection.contextRevision,
    {
      'catalog_contract': 1,
      'selection': selection
          .withContextLabel(label, selection.contextRevision + 1)
          .toJson(),
    },
    operationId: operationId,
    dependencies: dependencies,
    eligibility: SyncEligibility.unsupportedMapping,
  );
  Future<LocalActionResult> commitContextPrepared(
    PreparedDomainAction intent,
  ) => db.apply(
    intent.action,
    (tx) => executePreparedInTransaction(tx, intent),
    expected: intent.token,
  );
}
