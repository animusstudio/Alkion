// Complete synthetic public catalog bundle: the four data files of
// [PublicCatalogFixture], optional synthetic notices and schema copies, and a
// manifest (`alkion-public-catalog-manifest` 1) built from them the way the
// contract describes it. Synthetic only; never an export or its example.
//
// Counts and the export digest are derived here independently of the reader,
// so a reader derivation error cannot agree with itself.
import 'dart:convert';

import 'package:alkion/catalog/catalog_public_bundle.dart';
import 'package:alkion/catalog/muscle_schema.dart';
import 'package:crypto/crypto.dart';

import 'public_catalog_fixture.dart';

String _sha(List<int> bytes) => sha256.convert(bytes).toString();

Map<String, dynamic> _json(List<int> bytes) =>
    jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;

/// Synthetic stand-ins for the source artifact digests; not digests of any
/// real artifact. `catalog_sha256` is the browse file's `source_sha256`.
const publicBundleSourceArtifacts = {
  'catalog_sha256': PublicCatalogFixture.browseSourceSha256,
  'muscle_bundle_sha256':
      '6b6b6b6b6b6b6b6b6b6b6b6b6b6b6b6b6b6b6b6b6b6b6b6b6b6b6b6b6b6b6b6b',
  'scope_registry_sha256':
      '7c7c7c7c7c7c7c7c7c7c7c7c7c7c7c7c7c7c7c7c7c7c7c7c7c7c7c7c7c7c7c7c',
  'browse_classification_sha256':
      '8d8d8d8d8d8d8d8d8d8d8d8d8d8d8d8d8d8d8d8d8d8d8d8d8d8d8d8d8d8d8d8d',
};

/// The editorial status tables the manifest names.
const publicBundleEditorialKeys = [
  'families',
  'variants',
  'collections',
  'aliases',
  'scoped_terms',
  'abbreviations',
  'anatomy_nodes',
  'muscle_anatomy_nodes',
  'semantic_mappings',
  'profiles',
];

/// Synthetic licence, notice and provenance texts.
Map<String, List<int>> publicBundleNotices() => {
  'LICENSE.txt': utf8.encode('Synthetic licence text.\n'),
  'NOTICE.md': utf8.encode('# Synthetic notice\n'),
  'PROVENANCE.md': utf8.encode('# Synthetic provenance\n'),
};

/// Copies of the five embedded public schemas, indented as a schema file
/// would be (a copy is compared as canonical JSON, not as bytes).
Map<String, List<int>> publicBundleSchemaCopies() => {
  for (final (name, text) in [
    ('browse', publicBrowseSchemaJson),
    ('catalog', publicCatalogSchemaJson),
    ('manifest', publicManifestSchemaJson),
    ('muscle-scopes', publicScopeRegistrySchemaJson),
    ('muscles', publicMuscleSchemaJson),
  ])
    'schemas/$name.schema.json': utf8.encode(
      '${const JsonEncoder.withIndent('  ').convert(jsonDecode(text))}\n',
    ),
};

/// The manifest `counts` for the data files in [files] (contract C1).
Map<String, int> publicBundleCounts(Map<String, List<int>> files) {
  final catalog = _json(files['catalog.json']!);
  final muscles = _json(files['muscles.json']!);
  final scopes = _json(files['muscle-scopes.json']!);
  final browse = _json(files['browse.json']!);
  int length(dynamic list) => (list as List).length;
  return {
    'families': length(catalog['families']),
    'variants': length(catalog['variants']),
    'collections': length(catalog['collections']),
    'aliases': length(catalog['aliases']),
    'scoped_terms': length(catalog['scoped_terms']),
    'abbreviations': length(catalog['abbreviations']),
    'measurement_profiles': length(catalog['measurement_profiles']),
    'anatomy_nodes': length(catalog['anatomy_nodes']),
    'muscle_anatomy_nodes': length(muscles['anatomy']['nodes']),
    'semantic_mappings': length(muscles['semantic_map']['mappings']),
    'profiles': length(muscles['profiles']),
    'relationships': [
      for (final p in muscles['profiles'] as List) length(p['relationships']),
    ].fold(0, (a, b) => a + b),
    'claims': length(muscles['claims']),
    'sources': length(muscles['sources']),
    'scopes': length(scopes['scopes']),
    'browse_groups': length(browse['groups']),
  };
}

/// The `files` entries and `export_digest` for every file in [files] other
/// than the manifest: path-sorted, digest `sha256sum` lines.
({List<Map<String, String>> entries, String exportDigest}) publicBundleListing(
  Map<String, List<int>> files,
) {
  final paths = files.keys.where((p) => p != 'manifest.json').toList()..sort();
  final entries = [
    for (final p in paths) {'path': p, 'sha256': _sha(files[p]!)},
  ];
  final lines = [for (final e in entries) '${e['sha256']}  ${e['path']}\n'];
  return (entries: entries, exportDigest: _sha(utf8.encode(lines.join())));
}

/// The manifest for the files in [files] (data files required).
Map<String, dynamic> publicBundleManifest(Map<String, List<int>> files) {
  final catalog = _json(files['catalog.json']!);
  final muscles = _json(files['muscles.json']!);
  final browse = _json(files['browse.json']!);
  final counts = publicBundleCounts(files);
  final listing = publicBundleListing(files);
  return {
    'format': 'alkion-public-catalog-manifest',
    'schema_version': 1,
    'licence': 'CC-BY-SA-4.0',
    'catalog_revision': catalog['catalog_revision'],
    'search_revision': catalog['search_revision'],
    'execution_catalog_sha256':
        muscles['catalog_binding']['execution_catalog_sha256'],
    'muscle_bundle_ref': catalog['muscle_bundle_ref'],
    'scope_registry_ref': muscles['scope_registry_ref'],
    'browse_classification_revision': browse['classification_revision'],
    'source_artifacts': publicBundleSourceArtifacts,
    'counts': counts,
    'editorial_status': {
      for (final key in publicBundleEditorialKeys)
        key: {
          'unreviewed': counts[key]! - counts[key]!.clamp(0, 1),
          'reviewed': counts[key]!.clamp(0, 1),
        },
    },
    'files': listing.entries,
    'export_digest': listing.exportDigest,
  };
}

/// Every file of a complete bundle: [fixture]'s data files, [extra] files and
/// the manifest built from them.
Map<String, List<int>> publicBundleFiles(
  PublicCatalogFixture fixture, {
  Map<String, List<int>> extra = const {},
}) {
  final files = {...fixture.files, ...extra};
  return {
    ...files,
    'manifest.json': publicCatalogFileBytes(publicBundleManifest(files)),
  };
}

/// [files] with its manifest changed by [edit] and re-encoded canonically.
Map<String, List<int>> withPublicManifest(
  Map<String, List<int>> files,
  void Function(Map<String, dynamic> manifest) edit,
) {
  final manifest = _json(files['manifest.json']!);
  edit(manifest);
  return {...files, 'manifest.json': publicCatalogFileBytes(manifest)};
}

/// [files] with [path] set to [bytes] (or removed when null), and only the
/// manifest's file list and export digest updated to match.
Map<String, List<int>> withPublicFile(
  Map<String, List<int>> files,
  String path,
  List<int>? bytes,
) {
  final changed = {...files}..remove(path);
  if (bytes != null) changed[path] = bytes;
  final listing = publicBundleListing(changed);
  return withPublicManifest(changed, (m) {
    m['files'] = listing.entries;
    m['export_digest'] = listing.exportDigest;
  });
}

/// The approval pair of [files], computed from the manifest bytes.
PublicCatalogApproval publicBundleApproval(Map<String, List<int>> files) =>
    PublicCatalogApproval(
      exportDigest: _json(files['manifest.json']!)['export_digest'] as String,
      manifestSha256: _sha(files['manifest.json']!),
    );
