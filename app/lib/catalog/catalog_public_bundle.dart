// Reader for a complete public catalog bundle (contract C1): `manifest.json`
// (`alkion-public-catalog-manifest` 1) plus the files it lists. Pure Dart over
// bytes with no Flutter bindings, so a caller can run it in `Isolate.run`.

import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'catalog_bundle.dart';
import 'catalog_muscle.dart';
import 'muscle_schema.dart';

/// `alkion-public-catalog-manifest` 1; any other format or version is refused.
const catalogManifestFormat = 'alkion-public-catalog-manifest';
const catalogManifestVersion = 1;

const _manifestPath = 'manifest.json';
const _catalogPath = 'catalog.json';
const _musclePath = 'muscles.json';
const _scopesPath = 'muscle-scopes.json';
const _browsePath = 'browse.json';
const _dataPaths = [_browsePath, _catalogPath, _scopesPath, _musclePath];
const _noticePaths = {'LICENSE.txt', 'NOTICE.md', 'PROVENANCE.md'};

/// Each optional schema copy must equal, as canonical JSON, the schema this
/// build embeds, so a schema version drift fails.
final _schemaCopies = {
  'schemas/browse.schema.json': publicBrowseSchemaJson,
  'schemas/catalog.schema.json': publicCatalogSchemaJson,
  'schemas/manifest.schema.json': publicManifestSchemaJson,
  'schemas/muscle-scopes.schema.json': publicScopeRegistrySchemaJson,
  'schemas/muscles.schema.json': publicMuscleSchemaJson,
};

/// The approval pair (G2): the manifest's export digest and the SHA-256 of
/// the `manifest.json` bytes. The export digest cannot cover the manifest, so
/// an approval names both.
final class PublicCatalogApproval {
  const PublicCatalogApproval({
    required this.exportDigest,
    required this.manifestSha256,
  });
  final String exportDigest;
  final String manifestSha256;

  @override
  bool operator ==(Object other) =>
      other is PublicCatalogApproval &&
      other.exportDigest == exportDigest &&
      other.manifestSha256 == manifestSha256;

  @override
  int get hashCode => Object.hash(exportDigest, manifestSha256);

  @override
  String toString() =>
      'PublicCatalogApproval(exportDigest: $exportDigest, '
      'manifestSha256: $manifestSha256)';
}

/// A verified public catalog bundle and the approval pair it was read with.
final class VerifiedPublicCatalog {
  const VerifiedPublicCatalog._(this.bundle, this.approval);
  final CatalogBundle bundle;
  final PublicCatalogApproval approval;
}

/// Reads every file of a public catalog bundle, keyed by its path relative to
/// the bundle folder, and returns the verified catalog, or throws
/// [CatalogFormatException].
///
/// Refused: a missing manifest; any manifest format or version other than
/// [catalogManifestFormat] [catalogManifestVersion]; a manifest outside its
/// closed schema; a present file the manifest does not list, a listed file
/// that is absent, a duplicate or unsorted listing and any file outside the
/// public bundle layout; a file or export digest mismatch; non-canonical bytes
/// in the manifest or a data file; a schema copy that differs from the
/// embedded one; and any lineage mismatch between the manifest and the files,
/// including counts. The browse file must load. When [expectedApproval] is
/// given, both values of the pair must match.
VerifiedPublicCatalog readPublicCatalogBundle(
  Map<String, List<int>> files, {
  PublicCatalogApproval? expectedApproval,
}) {
  try {
    return _read(files, expectedApproval);
  } on CatalogFormatException {
    rethrow;
  } on Object catch (e) {
    throw CatalogFormatException(
      'Malformed public catalog bundle: ${e.runtimeType}',
    );
  }
}

VerifiedPublicCatalog _read(
  Map<String, List<int>> files,
  PublicCatalogApproval? expectedApproval,
) {
  final manifestBytes = files[_manifestPath];
  if (manifestBytes == null) {
    throw const CatalogFormatException('Missing bundle manifest');
  }
  final manifest = _decodeObject(manifestBytes, _manifestPath);
  if (manifest['format'] != catalogManifestFormat ||
      manifest['schema_version'] is! int ||
      manifest['schema_version'] != catalogManifestVersion) {
    throw const CatalogFormatException('Unsupported manifest format/version');
  }
  _requireCanonical(manifest, manifestBytes, _manifestPath);
  if (!publicManifestSchema.accepts(manifest)) {
    throw const CatalogFormatException('Manifest violates its schema');
  }

  // The file set: exactly the listed files, each with its digest.
  final entries = [
    for (final row in manifest['files'] as List) row as Map<String, dynamic>,
  ];
  final listed = <String, String>{};
  String? previous;
  for (final entry in entries) {
    final path = entry['path'] as String;
    if (path == _manifestPath) {
      throw const CatalogFormatException('Manifest lists itself');
    }
    if (listed.containsKey(path)) {
      throw CatalogFormatException('Duplicate listed file: $path');
    }
    if (previous != null && _compareCodePoints(previous, path) >= 0) {
      throw const CatalogFormatException('Manifest files are not path-sorted');
    }
    if (!_dataPaths.contains(path) &&
        !_noticePaths.contains(path) &&
        !_schemaCopies.containsKey(path)) {
      throw CatalogFormatException('Unsupported bundle file: $path');
    }
    listed[path] = entry['sha256'] as String;
    previous = path;
  }
  if (files.keys.any((p) => p != _manifestPath && !listed.containsKey(p))) {
    throw const CatalogFormatException('Bundle file not listed in manifest');
  }
  for (final MapEntry(key: path, value: digest) in listed.entries) {
    final bytes = files[path];
    if (bytes == null) {
      throw CatalogFormatException('Listed bundle file missing: $path');
    }
    if (_sha256(bytes) != digest) {
      throw CatalogFormatException('File digest mismatch: $path');
    }
  }
  final exportDigest = manifest['export_digest'] as String;
  if (publicCatalogExportDigest(listed) != exportDigest) {
    throw const CatalogFormatException('Export digest mismatch');
  }
  final approval = PublicCatalogApproval(
    exportDigest: exportDigest,
    manifestSha256: _sha256(manifestBytes),
  );
  if (expectedApproval != null && expectedApproval != approval) {
    throw const CatalogFormatException('Approval pair mismatch');
  }

  // Data files: present, strict and canonical. Schema copies: unchanged.
  final data = <String, Map<String, dynamic>>{};
  for (final path in _dataPaths) {
    if (!listed.containsKey(path)) {
      throw CatalogFormatException('Missing data file: $path');
    }
    final bytes = files[path]!;
    final value = _decodeObject(bytes, path);
    _requireCanonical(value, bytes, path);
    data[path] = value;
  }
  for (final MapEntry(key: path, value: embedded) in _schemaCopies.entries) {
    final bytes = files[path];
    if (bytes == null) continue;
    if (!_sameBytes(
      publicCanonicalBytes(_decode(bytes, path)),
      publicCanonicalBytes(jsonDecode(embedded)),
    )) {
      throw CatalogFormatException('Schema copy differs: $path');
    }
  }

  final catalog = data[_catalogPath]!, muscles = data[_musclePath]!;
  final scopes = data[_scopesPath]!, browse = data[_browsePath]!;
  if (catalog['format'] != catalogPublicFormat ||
      catalog['schema_version'] is! int ||
      catalog['schema_version'] != 1) {
    throw const CatalogFormatException('Bundle catalog is not public');
  }
  if (!publicBrowseSchema.accepts(browse)) {
    throw const CatalogFormatException('Browse violates its schema');
  }
  _checkLineage(manifest, listed, catalog, muscles, scopes, browse);

  final bundle = CatalogBundle.fromBytes(
    files[_catalogPath]!,
    expectedSha256: listed[_catalogPath],
    muscleBundleBytes: files[_musclePath],
    trustedScopeRegistryBytes: files[_scopesPath],
    browseBytes: files[_browsePath],
    browseSha256: listed[_browsePath],
    browseRevision: manifest['browse_classification_revision'] as String,
    sourceSha256:
        _object(manifest['source_artifacts'])['catalog_sha256'] as String,
  );
  // Unlike the optional development browse input, a public bundle's browse
  // file is part of the approved export.
  if (bundle.browse == null) {
    throw const CatalogFormatException('Bundle browse did not load');
  }
  return VerifiedPublicCatalog._(bundle, approval);
}

/// Manifest lineage, with no legacy fields: revisions, the execution digest,
/// the muscle and scope registry references, the browse binding and counts.
void _checkLineage(
  Map<String, dynamic> manifest,
  Map<String, String> listed,
  Map<String, dynamic> catalog,
  Map<String, dynamic> muscles,
  Map<String, dynamic> scopes,
  Map<String, dynamic> browse,
) {
  void require(bool ok, String message) {
    if (!ok) throw CatalogFormatException(message);
  }

  require(
    manifest['catalog_revision'] == catalog['catalog_revision'],
    'Manifest catalog revision mismatch',
  );
  require(
    manifest['search_revision'] == catalog['search_revision'],
    'Manifest search revision mismatch',
  );

  final binding = _object(muscles['catalog_binding']);
  final execution = manifest['execution_catalog_sha256'];
  require(
    execution == catalogExecutionCatalogHash(catalog) &&
        execution == binding['execution_catalog_sha256'] &&
        binding['catalog_revision'] == catalog['catalog_revision'],
    'Manifest execution digest mismatch',
  );

  final muscleRef = _object(manifest['muscle_bundle_ref']);
  require(
    _sameJson(muscleRef, catalog['muscle_bundle_ref']) &&
        muscleRef['sha256'] == listed[_musclePath] &&
        muscleRef['revision'] == muscles['revision'] &&
        muscleRef['namespace'] == muscles['namespace'],
    'Manifest muscle bundle reference mismatch',
  );

  final scopeRef = _object(manifest['scope_registry_ref']);
  require(
    _sameJson(scopeRef, muscles['scope_registry_ref']) &&
        scopeRef['revision'] == scopes['revision'] &&
        scopeRef['sha256'] == catalogHash(catalogCanonicalJson(scopes)),
    'Manifest scope registry reference mismatch',
  );

  require(
    manifest['browse_classification_revision'] ==
        browse['classification_revision'],
    'Manifest browse revision mismatch',
  );
  require(
    browse['projection_sha256'] == listed[_catalogPath] &&
        browse['catalog_revision'] == catalog['catalog_revision'],
    'Browse catalog binding mismatch',
  );
  require(
    browse['source_sha256'] ==
        _object(manifest['source_artifacts'])['catalog_sha256'],
    'Browse source binding mismatch',
  );

  final counts = _object(manifest['counts']);
  final derived = publicCatalogCounts(
    catalog: catalog,
    muscles: muscles,
    scopes: scopes,
    browse: browse,
  );
  for (final MapEntry(:key, :value) in derived.entries) {
    require(counts[key] == value, 'Manifest count mismatch: $key');
  }
  for (final MapEntry(:key, :value) in _object(
    manifest['editorial_status'],
  ).entries) {
    final status = _object(value);
    require(
      (status['unreviewed'] as int) + (status['reviewed'] as int) ==
          derived[key],
      'Manifest editorial status mismatch: $key',
    );
  }
}

/// The manifest `counts` as the files define them (contract C1): row counts
/// of the catalog tables, the muscle file's anatomy nodes, semantic mappings,
/// profiles, relationships over all profiles, claims and sources, the scope
/// registry's scopes and the browse groups.
Map<String, int> publicCatalogCounts({
  required Map<String, dynamic> catalog,
  required Map<String, dynamic> muscles,
  required Map<String, dynamic> scopes,
  required Map<String, dynamic> browse,
}) {
  int rows(Map<String, dynamic> root, String key) =>
      catalogList(root[key], key).length;
  final profiles = catalogList(muscles['profiles'], 'profiles');
  return {
    for (final key in const [
      'families',
      'variants',
      'collections',
      'aliases',
      'scoped_terms',
      'abbreviations',
      'measurement_profiles',
      'anatomy_nodes',
    ])
      key: rows(catalog, key),
    'muscle_anatomy_nodes': rows(_object(muscles['anatomy']), 'nodes'),
    'semantic_mappings': rows(_object(muscles['semantic_map']), 'mappings'),
    'profiles': profiles.length,
    'relationships': profiles.fold(
      0,
      (sum, p) => sum + rows(_object(p), 'relationships'),
    ),
    'claims': rows(muscles, 'claims'),
    'sources': rows(muscles, 'sources'),
    'scopes': rows(scopes, 'scopes'),
    'browse_groups': rows(browse, 'groups'),
  };
}

/// SHA-256 of the `sha256sum`-style lines (`<sha256>  <path>\n`) of the
/// listed files in byte-wise path order; [digests] maps path to SHA-256.
String publicCatalogExportDigest(Map<String, String> digests) {
  final paths = digests.keys.toList()..sort(_compareCodePoints);
  return _sha256(
    utf8.encode([for (final p in paths) '${digests[p]}  $p\n'].join()),
  );
}

/// Canonical public file bytes (contract C1): sorted keys, no spaces, UTF-8
/// and exactly one trailing newline; Python's `json.dumps(value,
/// ensure_ascii=False, sort_keys=True, separators=(",", ":"))` plus `\n`.
/// Keys sort by code point. Only JSON values with integer numbers are
/// encoded; a non-integer number or an unpaired surrogate is refused.
List<int> publicCanonicalBytes(Object? value) {
  final out = StringBuffer();
  _writeCanonical(out, value);
  out.write('\n');
  return utf8.encode(out.toString());
}

void _writeCanonical(StringBuffer out, Object? value) {
  switch (value) {
    case null:
      out.write('null');
    case bool():
      out.write(value ? 'true' : 'false');
    case int():
      out.write(value);
    case String():
      _writeString(out, value);
    case List():
      out.write('[');
      for (var i = 0; i < value.length; i++) {
        if (i > 0) out.write(',');
        _writeCanonical(out, value[i]);
      }
      out.write(']');
    case Map():
      final keys = value.keys.cast<String>().toList()..sort(_compareCodePoints);
      out.write('{');
      for (var i = 0; i < keys.length; i++) {
        if (i > 0) out.write(',');
        _writeString(out, keys[i]);
        out.write(':');
        _writeCanonical(out, value[keys[i]]);
      }
      out.write('}');
    default:
      throw const CatalogFormatException('Unsupported canonical JSON value');
  }
}

void _writeString(StringBuffer out, String value) {
  out.write('"');
  var start = 0;
  for (var i = 0; i < value.length; i++) {
    final c = value.codeUnitAt(i);
    if (c >= 0xD800 && c <= 0xDFFF) {
      if (c <= 0xDBFF &&
          i + 1 < value.length &&
          (value.codeUnitAt(i + 1) & 0xFC00) == 0xDC00) {
        i++;
        continue;
      }
      throw const CatalogFormatException('Unpaired surrogate in JSON string');
    }
    final escape = switch (c) {
      0x22 => r'\"',
      0x5C => r'\\',
      0x0A => r'\n',
      0x0D => r'\r',
      0x09 => r'\t',
      0x08 => r'\b',
      0x0C => r'\f',
      < 0x20 => '\\u${c.toRadixString(16).padLeft(4, '0')}',
      _ => null,
    };
    if (escape == null) continue;
    out
      ..write(value.substring(start, i))
      ..write(escape);
    start = i + 1;
  }
  out
    ..write(value.substring(start))
    ..write('"');
}

/// Code point order for UTF-16 strings: a surrogate pair sorts above every
/// BMP code unit, as Python's `sort_keys` and a byte-wise UTF-8 sort do.
int _compareCodePoints(String a, String b) {
  final length = a.length < b.length ? a.length : b.length;
  for (var i = 0; i < length; i++) {
    final x = a.codeUnitAt(i), y = b.codeUnitAt(i);
    if (x != y) return _codePointOrder(x) - _codePointOrder(y);
  }
  return a.length - b.length;
}

int _codePointOrder(int unit) =>
    unit >= 0xD800 ? (unit >= 0xE000 ? unit - 0x800 : unit + 0x2000) : unit;

Object? _decode(List<int> bytes, String path) {
  try {
    return jsonDecode(utf8.decode(bytes));
  } on FormatException {
    throw CatalogFormatException('Invalid JSON: $path');
  }
}

Map<String, dynamic> _decodeObject(List<int> bytes, String path) {
  final value = _decode(bytes, path);
  if (value is! Map<String, dynamic>) {
    throw CatalogFormatException('Expected JSON object: $path');
  }
  return value;
}

/// Re-encodes [value] and compares bytes; this also refuses duplicate keys,
/// which decoding keeps only once.
void _requireCanonical(Object? value, List<int> bytes, String path) {
  if (!_sameBytes(publicCanonicalBytes(value), bytes)) {
    throw CatalogFormatException('Non-canonical file: $path');
  }
}

Map<String, dynamic> _object(Object? value) => catalogObject(value, 'object');

bool _sameJson(Object? a, Object? b) =>
    _sameBytes(publicCanonicalBytes(a), publicCanonicalBytes(b));

bool _sameBytes(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

String _sha256(List<int> bytes) => sha256.convert(bytes).toString();
