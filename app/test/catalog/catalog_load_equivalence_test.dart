// The loaded catalog and every refusal, compared with a record taken from
// the loader that hashed and decoded each file twice (spec
// 2026-12-14-startup-draft-saving, A9 and A10). The accepted cases are the
// real bundle and every synthetic fixture that loads; the refused cases are
// every tampered, mismatched or malformed fixture of the reader, loader,
// muscle, catalog and browse suites, each with its exact refusal message.
import 'dart:convert';
import 'dart:io';

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/catalog/catalog_loader.dart';
import 'package:alkion/catalog/catalog_public_bundle.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/synthetic_catalog.dart';
import 'catalog_fingerprint.dart';
import 'catalog_fixture.dart';
import 'catalog_load_record.dart';
import 'muscle_fixture.dart';
import 'public_catalog_bundle_fixture.dart';
import 'public_catalog_fixture.dart';

String _sha(List<int> bytes) => sha256.convert(bytes).toString();

Map<String, dynamic> _json(List<int> bytes) =>
    jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;

List<int> _flipped(List<int> bytes) {
  final copy = [...bytes];
  copy[copy.length ~/ 2] ^= 0x01;
  return copy;
}

/// The committed bundle as read from disk, keyed like the asset read.
Map<String, List<int>> _committedFiles() {
  final root = Directory('assets/catalog');
  return {
    for (final file in root.listSync(recursive: true).whereType<File>())
      file.path.substring(root.path.length + 1).replaceAll(r'\', '/'): file
          .readAsBytesSync(),
  };
}

const _dataPaths = [
  'browse.json',
  'catalog.json',
  'muscle-scopes.json',
  'muscles.json',
];

/// The outcome of [run]: the message of the catalog refusal it throws,
/// `accepted` when it returns, or the type of any other error.
String _code(Object? Function() run) {
  try {
    run();
    return 'accepted';
  } on CatalogFormatException catch (e) {
    return e.message;
  } on Object catch (e) {
    return 'error ${e.runtimeType}';
  }
}

/// [map] as Dart source, for recording.
String _dart(Map<String, String> map) {
  String quote(String s) =>
      "'${s.replaceAll(r'\', r'\\').replaceAll("'", r"\'").replaceAll(r'$', r'\$').replaceAll('\n', r'\n')}'";
  return [
    '{',
    for (final MapEntry(:key, :value) in map.entries)
      '  ${quote(key)}: ${quote(value)},',
    '}',
  ].join('\n');
}

// --- Reader fixtures (public_catalog_bundle_test.dart) ---------------------

typedef _Edit = void Function(PublicCatalogFixture f);
typedef _ManifestEdit = void Function(Map<String, dynamic> m);

Map<String, List<int>> _bundle() => publicBundleFiles(PublicCatalogFixture());

Map<String, List<int>> _full({bool schemas = true}) => publicBundleFiles(
  PublicCatalogFixture(),
  extra: {...publicBundleNotices(), if (schemas) ...publicBundleSchemaCopies()},
);

/// A bundle whose data files [edit] changed after the fixture bound them,
/// re-pinned unless [repin] is false (public_catalog_bundle_test.dart).
Map<String, List<int>> _edited(_Edit edit, {bool repin = true}) {
  final f = PublicCatalogFixture();
  edit(f);
  if (repin) {
    f.catalog['muscle_bundle_ref']['sha256'] = _sha(f.muscleBytes);
    f.browse['projection_sha256'] = _sha(f.catalogBytes);
  }
  return publicBundleFiles(f);
}

Map<String, dynamic> _copyRow(dynamic rows, String id, String newId) => {
  ...jsonDecode(jsonEncode((rows as List).firstWhere((r) => r['id'] == id)))
      as Map<String, dynamic>,
  'id': newId,
};

// --- Matrix fixtures (public_catalog_matrix_test.dart) ---------------------

Map<String, List<int>> _sealed(_Edit edit) {
  final f = PublicCatalogFixture();
  edit(f);
  f.rebind();
  return publicBundleFiles(f);
}

Map<String, List<int>> _repinned(
  _Edit edit, {
  bool registry = true,
  bool muscle = true,
  bool browse = true,
}) {
  final f = PublicCatalogFixture();
  edit(f);
  if (registry) {
    f.muscles['scope_registry_ref'] = {
      'revision': f.scopes['revision'],
      'sha256': catalogHash(catalogCanonicalJson(f.scopes)),
    };
  }
  if (muscle) f.catalog['muscle_bundle_ref']['sha256'] = _sha(f.muscleBytes);
  if (browse) f.browse['projection_sha256'] = _sha(f.catalogBytes);
  return publicBundleFiles(f);
}

Map<String, dynamic> _pProfile(PublicCatalogFixture f, String key) =>
    (f.muscles['profiles'] as List).firstWhere(
          (p) => p['variant_id'] == f.variantId(key),
        )
        as Map<String, dynamic>;

Map<String, dynamic> _pAssessment(PublicCatalogFixture f, String key) =>
    (f.muscles['assessments'] as List).firstWhere(
          (a) => a['variant_id'] == f.variantId(key),
        )
        as Map<String, dynamic>;

Map<String, dynamic> _pRelationship(PublicCatalogFixture f) =>
    (_pProfile(f, 'neutral_curl')['relationships'] as List).first
        as Map<String, dynamic>;

Map<String, dynamic> _pClaim(PublicCatalogFixture f, String id) =>
    (f.muscles['claims'] as List).firstWhere((c) => c['id'] == id)
        as Map<String, dynamic>;

Map<String, dynamic> _pScope(PublicCatalogFixture f, String id) =>
    (f.scopes['scopes'] as List).firstWhere((s) => s['id'] == id)
        as Map<String, dynamic>;

Map<String, dynamic> _pVariant(PublicCatalogFixture f, String key) =>
    (f.catalog['variants'] as List).firstWhere((v) => v['key'] == key)
        as Map<String, dynamic>;

const _oneByte = {
  'browse.json': (
    '"classification_revision":"synthetic-public-browse.1"',
    '"classification_revision":"synthetic-public-browse.2"',
  ),
  'catalog.json': (
    '"catalog_revision":"synthetic-public-catalog.1"',
    '"catalog_revision":"synthetic-public-catalog.2"',
  ),
  'muscle-scopes.json': (
    '"revision":"synthetic-public-scopes.1"',
    '"revision":"synthetic-public-scopes.2"',
  ),
  'muscles.json': (
    '"revision":"synthetic-public-muscle.1"',
    '"revision":"synthetic-public-muscle.2"',
  ),
};

List<int> _oneByteChange(String path, List<int> bytes) {
  final text = utf8.decode(bytes);
  final (from, to) =
      _oneByte[path] ??
      (path.startsWith('schemas/') ? (':1"', ':2"') : ('S', 'T'));
  return utf8.encode(text.replaceFirst(from, to));
}

// --- Muscle fixtures (catalog_muscle_test.dart) ----------------------------

typedef _MuscleEdit = void Function(SyntheticMuscleCatalog f);

Map<String, dynamic> _mProfile(SyntheticMuscleCatalog f) =>
    (f.bundle['profiles'] as List).first as Map<String, dynamic>;
Map<String, dynamic> _mRelationship(SyntheticMuscleCatalog f) =>
    (_mProfile(f)['relationships'] as List).first as Map<String, dynamic>;
Map<String, dynamic> _mClaim(SyntheticMuscleCatalog f, [int i = 0]) =>
    (f.bundle['claims'] as List)[i] as Map<String, dynamic>;

SyntheticMuscleCatalog _highConfidenceFixture() {
  final f = SyntheticMuscleCatalog();
  (f.bundle['sources'] as List).add({
    ...((f.bundle['sources'] as List).single as Map),
    'id': 'synthetic_source_two',
    'publisher_id': 'synthetic_publisher_two',
    'url': 'https://second-publisher.example/execution',
  });
  (f.bundle['claims'] as List).add({
    ..._mClaim(f),
    'id': 'synthetic_claim_two',
    'source_id': 'synthetic_source_two',
  });
  _mRelationship(f)
    ..['confidence'] = 'high'
    ..['claim_ids'] = ['synthetic_claim', 'synthetic_claim_two'];
  f.rebind();
  return f;
}

SyntheticMuscleCatalog _inferredFixture() {
  final f = SyntheticMuscleCatalog();
  _mRelationship(f)['evidence_basis'] = 'biomechanical_inference';
  final c = _mClaim(f)
    ..['claim_kind'] = 'execution_mechanics'
    ..['anatomy_node_id'] = null
    ..['kind'] = null
    ..['role'] = null
    ..['granularity'] = 'movement_only'
    ..['exact_setup_match'] = false;
  (f.bundle['claims'] as List).add({
    ...c,
    'id': 'synthetic_anatomy_claim',
    'claim_kind': 'anatomy_action',
    'variant_id': null,
    'variant_revision': null,
    'execution_sha256': null,
    'anatomy_node_id': 'synthetic_elbow',
    'granularity': 'muscle',
  });
  _mRelationship(f)['claim_ids'] = [
    'synthetic_claim',
    'synthetic_anatomy_claim',
  ];
  f.rebind();
  return f;
}

/// One refusal case per change, built like catalog_muscle_test's `_refused`.
Iterable<(String, Object? Function())> _muscleCases(
  String group,
  List<_MuscleEdit> changes, {
  SyntheticMuscleCatalog Function() fixture = SyntheticMuscleCatalog.new,
  bool rebind = true,
}) sync* {
  for (final (i, change) in changes.indexed) {
    yield (
      'muscle $group #$i',
      () {
        final f = fixture();
        change(f);
        rebind ? f.rebind() : f.refreshPointer();
        return f.load();
      },
    );
  }
}

// --- Browse fixtures (catalog_browse_test.dart) ----------------------------

const _browseSource =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

List<int> _browseCatalogBytes() => utf8.encode(jsonEncode(syntheticCatalog()));

Map<String, dynamic> _browseFile(CatalogBundle original) =>
    jsonDecode(jsonEncode(_browseValue(original))) as Map<String, dynamic>;

Map<String, dynamic> _browseValue(CatalogBundle original) => {
  'format': 'alkion-catalog-browse',
  'schema_version': 1,
  'classification_revision': 'synthetic.1',
  'source_sha256': _browseSource,
  'catalog_revision': original.catalogRevision,
  'projection_sha256': original.digest,
  'groups': [
    {
      'key': 'biceps',
      'kind': 'muscle',
      'names': {
        for (final locale in CatalogBrowse.locales) locale: 'Synthetic group',
      },
      'synonyms': {
        for (final locale in CatalogBrowse.locales)
          locale: ['Synthetic synonym'],
      },
    },
    {
      'key': 'mobility',
      'kind': 'activity',
      'names': {
        for (final locale in CatalogBrowse.locales)
          locale: 'Synthetic mobility',
      },
      'synonyms': {
        for (final locale in CatalogBrowse.locales) locale: <String>[],
      },
    },
  ],
  'variants': [
    for (final v in original.variants.values)
      {
        'variant_id': v.id,
        'variant_revision': v.revision,
        'status': 'reviewed',
        'target_groups': ['biceps'],
        'secondary_groups': <String>[],
        'activity_groups': <String>[],
      },
  ],
};

final _browseMutations = <void Function(Map<String, dynamic>)>[
  (b) => b['source_sha256'] = 'bad',
  (b) => b['projection_sha256'] = 'bad',
  (b) => b['schema_version'] = 2,
  (b) => b['schema_version'] = 1.0,
  (b) => b['classification_revision'] = 'stale',
  (b) => b['variants'][0]['variant_revision'] = 2,
  (b) => b['variants'][0]['variant_id'] = 'unknown',
  (b) => b['variants'].removeLast(),
  (b) => b['variants'].add(b['variants'][0]),
  (b) => b['groups'].add(b['groups'][0]),
  (b) => b['groups'][0]['key'] = 'unsupported',
  (b) => b['variants'][0]['target_groups'] = ['unknown'],
  (b) => b['variants'][0]['target_groups'] = ['biceps', 'biceps'],
  (b) => b['variants'][0]['secondary_groups'] = ['biceps'],
  (b) => b['variants'][0]['status'] = 'unresolved',
  (b) => b['variants'][0]['target_groups'] = <String>[],
  (b) {
    b['variants'][0]['target_groups'] = <String>[];
    b['variants'][0]['secondary_groups'] = ['biceps'];
  },
  (b) => b['variants'][0]['activity_groups'] = ['biceps'],
  (b) => b['groups'][0]['names'].remove('de'),
  (b) => b['groups'][0]['synonyms']['de'] = ['same', 'same'],
  (b) => b['private_note'] = '/synthetic/private-note',
];

/// The browse case [i] (or the valid file) through the bundle, as
/// catalog_browse_test's `load` builds it.
CatalogBundle _browseLoad({int? mutation, String? expectedDigest}) {
  final catalogBytes = _browseCatalogBytes();
  final browse = _browseFile(CatalogBundle.fromBytes(catalogBytes));
  if (mutation != null) _browseMutations[mutation](browse);
  final text = jsonEncode(browse);
  return CatalogBundle.fromBytes(
    catalogBytes,
    browseBytes: utf8.encode(text),
    browseSha256: expectedDigest ?? catalogHash(text),
    browseRevision: 'synthetic.1',
    sourceSha256: _browseSource,
  );
}

/// The same browse case read on its own, for the refusal message the
/// bundle turns into `invalid`.
CatalogBrowse _browseAlone({int? mutation, String? expectedDigest}) {
  final catalogBytes = _browseCatalogBytes();
  final original = CatalogBundle.fromBytes(catalogBytes);
  final browse = _browseFile(original);
  if (mutation != null) _browseMutations[mutation](browse);
  final text = jsonEncode(browse);
  return CatalogBrowse.fromBytes(
    utf8.encode(text),
    catalogDigest: original.digest,
    catalogRevision: original.catalogRevision,
    catalogVariants: original.variants,
    sourceSha256: _browseSource,
    expectedSha256: expectedDigest ?? catalogHash(text),
    expectedRevision: 'synthetic.1',
  );
}

// --- Accepted cases --------------------------------------------------------

String _readFingerprint(
  Map<String, List<int>> files, {
  PublicCatalogApproval? expected,
}) {
  final read = readPublicCatalogBundle(files, expectedApproval: expected);
  return catalogFingerprint(read.bundle, approval: read.approval);
}

Map<String, String Function()> _acceptedCases() => {
  'reader real bundle': () =>
      _readFingerprint(_committedFiles(), expected: approvedPublicCatalog),
  'reader synthetic data files only': () => _readFingerprint(_bundle()),
  'reader synthetic with notices and schema copies': () {
    final files = _full();
    return _readFingerprint(files, expected: publicBundleApproval(files));
  },
  for (final field in [
    'muscle_bundle_sha256',
    'scope_registry_sha256',
    'browse_classification_sha256',
  ])
    'reader resealed source artifact $field': () => _readFingerprint(
      withPublicManifest(
        _bundle(),
        (m) => m['source_artifacts'][field] = 'e' * 64,
      ),
    ),
  'reader vocabulary only a selector names': () => _readFingerprint(
    _edited((f) {
      (f.catalog['equipment_kinds'] as List).add('kettlebell');
      (f.catalog['facet_vocabulary']['grip'] as List).add('pronated');
      (f.catalog['collections'] as List).add({
        'id': '0c0c0c0c-0c0c-4c0c-8c0c-0c0c0c0c0c0c',
        'key': 'synthetic_selector_vocabulary',
        'names': {'en': 'Synthetic selector', 'it': 'Selettore sintetico'},
        'selector': {
          'equipment_kinds': ['dumbbell', 'kettlebell'],
        },
      });
      (f.catalog['aliases'] as List).add({
        'id': 'synthetic-selector-alias',
        'locale': 'en',
        'text': 'synthetic selector alias',
        'target': {
          'kind': 'family',
          'id': (f.catalog['families'] as List).first['id'],
        },
        'selector': {
          'excluded_facets': {
            'grip': ['pronated'],
          },
        },
      });
    }),
  ),
  'reader facet value only a positive selector names': () => _readFingerprint(
    _edited((f) {
      (f.catalog['facet_vocabulary']['grip'] as List).add('pronated');
      (f.catalog['collections'] as List).add({
        'id': '0d0d0d0d-0d0d-4d0d-8d0d-0d0d0d0d0d0d',
        'key': 'synthetic_positive_facets',
        'names': {'en': 'Synthetic facets', 'it': 'Facette sintetiche'},
        'selector': {
          'facets': {
            'grip': ['neutral', 'pronated'],
          },
        },
      });
    }),
  ),
  for (final (table, id) in [
    ('scoped_terms', 'synthetic-scoped-vocabulary'),
    ('abbreviations', 'synthetic-abbreviation-vocabulary'),
  ])
    'reader vocabulary only a $table row names': () => _readFingerprint(
      _edited((f) {
        (f.catalog['equipment_kinds'] as List).add('kettlebell');
        (f.catalog[table] as List).add({
          'id': id,
          'locale': 'en',
          'text': id,
          'target': {
            'kind': 'family',
            'id': (f.catalog['families'] as List).first['id'],
          },
          'selector': {
            'equipment_kinds': ['dumbbell', 'kettlebell'],
          },
        });
      }),
    ),
  'reader sealed neutral scope edit': () => _readFingerprint(
    _sealed(
      (f) => _pScope(f, 'synthetic-curl-scope')['declared_on'] =
          '2026-11-24T00:00:00Z',
    ),
  ),
  'reader repinned source title': () => _readFingerprint(
    _repinned(
      (f) => (f.muscles['sources'] as List).first['title'] =
          'Synthetic retitled reference',
    ),
  ),
  'bytes public fixture with browse': () =>
      catalogFingerprint(PublicCatalogFixture().load()),
  'bytes public fixture without browse': () =>
      catalogFingerprint(PublicCatalogFixture().load(withBrowse: false)),
  'bytes legacy synthetic catalog': () => catalogFingerprint(
    CatalogBundle.fromJsonString(jsonEncode(syntheticCatalog())),
  ),
  'bytes legacy synthetic catalog with expected digest': () {
    final json = jsonEncode(syntheticCatalog());
    return catalogFingerprint(
      CatalogBundle.fromJsonString(
        json,
        expectedSha256: _sha(utf8.encode(json)),
      ),
    );
  },
  'bytes support synthetic catalog': () =>
      catalogFingerprint(syntheticCatalogBundle()),
  'bytes support synthetic catalog with browse': () => catalogFingerprint(
    syntheticCatalogBundle(targetGroups: syntheticTargetGroups),
  ),
  'bytes muscle fixture': () =>
      catalogFingerprint(SyntheticMuscleCatalog().load()),
  'bytes muscle fixture legacy': () =>
      catalogFingerprint(SyntheticMuscleCatalog().loadV1()),
  'bytes muscle fixture unknown execution': () => catalogFingerprint(
    (SyntheticMuscleCatalog()..addUnknownExecution()).load(),
  ),
  'bytes muscle fixture next revision': () => catalogFingerprint(
    SyntheticMuscleCatalog(
      previous: SyntheticMuscleCatalog(),
      role: 'secondary',
    ).load(),
  ),
  'bytes muscle fixture high confidence': () =>
      catalogFingerprint(_highConfidenceFixture().load()),
  'bytes muscle fixture inferred': () =>
      catalogFingerprint(_inferredFixture().load()),
  'bytes muscle fixture partial coverage': () {
    final f = SyntheticMuscleCatalog();
    _mProfile(f)['coverage'] = 'partial';
    f.rebind();
    return catalogFingerprint(f.load());
  },
  'bytes muscle fixture second scope revision': () {
    final f = SyntheticMuscleCatalog();
    final old = (f.scopes['scopes'] as List).single;
    (f.scopes['scopes'] as List).add({...old, 'revision': 2});
    f.rebind();
    return catalogFingerprint(f.load());
  },
  'bytes browse valid': () => catalogFingerprint(_browseLoad()),
  'bytes browse expected digest bad': () =>
      catalogFingerprint(_browseLoad(expectedDigest: 'bad')),
  for (var i = 0; i < _browseMutations.length; i++)
    'bytes browse mutation #$i': () =>
        catalogFingerprint(_browseLoad(mutation: i)),
  'bytes browse malformed JSON': () => catalogFingerprint(
    CatalogBundle.fromBytes(
      _browseCatalogBytes(),
      browseBytes: utf8.encode('{bad json'),
    ),
  ),
};

// --- Refused cases ---------------------------------------------------------

Object? _read(
  Map<String, List<int>> files, {
  PublicCatalogApproval? expected,
}) => readPublicCatalogBundle(files, expectedApproval: expected);

Iterable<(String, Object? Function())> _refusedCases() sync* {
  // public_catalog_bundle_test.dart: the manifest.
  yield ('manifest missing', () => _read(_bundle()..remove('manifest.json')));
  for (final (i, edit) in <_ManifestEdit>[
    (m) => m['schema_version'] = 2,
    (m) => m['schema_version'] = '1',
    (m) => m['schema_version'] = true,
    (m) => m.remove('schema_version'),
    (m) => m['format'] = 'alkion-public-catalog-manifest-next',
    (m) => m['format'] = 'alkion-catalog-development-manifest',
  ].indexed) {
    yield (
      'manifest version #$i',
      () => _read(withPublicManifest(_bundle(), edit)),
    );
  }
  for (final (i, edit) in <_ManifestEdit>[
    (m) => m['extra'] = 1,
    (m) => m['counts']['extra'] = 0,
    (m) => m['source_artifacts']['extra'] = '0' * 64,
    (m) => (m['files'] as List).first['extra'] = true,
    (m) => m['licence'] = 'CC-BY-4.0',
    (m) => m.remove('editorial_status'),
    (m) => m['counts']['variants'] = -1,
  ].indexed) {
    yield (
      'manifest closed schema #$i',
      () => _read(withPublicManifest(_bundle(), edit)),
    );
  }
  for (var i = 0; i < 4; i++) {
    yield (
      'manifest non-canonical #$i',
      () {
        final files = _bundle();
        final manifest = _json(files['manifest.json']!);
        final canonical = utf8.decode(files['manifest.json']!);
        final text = [
          '${const JsonEncoder.withIndent(' ').convert(manifest)}\n',
          canonical.trimRight(),
          '$canonical\n',
          canonical.replaceFirst('{', '{"browse_classification_revision":"x",'),
        ][i];
        return _read({...files, 'manifest.json': utf8.encode(text)});
      },
    );
  }
  for (final (i, which) in ['export', 'manifest'].indexed) {
    yield (
      'manifest expected pair differs #$i',
      () {
        final files = _bundle();
        final pair = publicBundleApproval(files);
        return _read(
          files,
          expected: PublicCatalogApproval(
            exportDigest: which == 'export' ? '0' * 64 : pair.exportDigest,
            manifestSha256: which == 'manifest'
                ? '0' * 64
                : pair.manifestSha256,
          ),
        );
      },
    );
  }
  for (final field in [
    'muscle_bundle_sha256',
    'scope_registry_sha256',
    'browse_classification_sha256',
  ]) {
    yield (
      'manifest resealed $field with the expected pair',
      () {
        final files = _bundle();
        return _read(
          withPublicManifest(
            files,
            (m) => m['source_artifacts'][field] = 'e' * 64,
          ),
          expected: publicBundleApproval(files),
        );
      },
    );
  }

  // The file set.
  for (final (i, extra) in <Map<String, List<int>> Function()>[
    () => {'extra.json': utf8.encode('{}\n')},
    () => {'LICENSE.txt': publicBundleNotices()['LICENSE.txt']!},
    () => {
      'schemas/catalog.schema.json':
          publicBundleSchemaCopies()['schemas/catalog.schema.json']!,
    },
  ].indexed) {
    yield ('file set unlisted #$i', () => _read({..._bundle(), ...extra()}));
  }
  for (final path in [..._dataPaths, 'NOTICE.md']) {
    yield (
      'file set listed absent $path',
      () => _read(_full(schemas: false)..remove(path)),
    );
  }
  for (final path in _dataPaths) {
    yield (
      'file set missing data file $path',
      () => _read(withPublicFile(_full(schemas: false), path, null)),
    );
  }
  for (final path in [
    'README.md',
    'extra.json',
    'schemas/other.schema.json',
    'notes/NOTICE.md',
  ]) {
    yield (
      'file set unsupported $path',
      () => _read(withPublicFile(_bundle(), path, utf8.encode('{}\n'))),
    );
  }
  for (final path in [
    'schemas/../catalog.json',
    'Catalog.json',
    'catalog.json\n',
    '/catalog.json',
    r'schemas\catalog.schema.json',
  ]) {
    yield (
      'file set path trick unlisted ${jsonEncode(path)}',
      () {
        final files = _bundle();
        return _read({...files, path: files['catalog.json']!});
      },
    );
    yield (
      'file set path trick listed ${jsonEncode(path)}',
      () {
        final files = _bundle();
        return _read(withPublicFile(files, path, files['catalog.json']!));
      },
    );
  }
  yield (
    'file set duplicate listing',
    () => _read(
      withPublicManifest(_bundle(), (m) {
        (m['files'] as List).insert(1, {
          'path': 'catalog.json',
          'sha256': '0' * 64,
        });
      }),
    ),
  );
  yield (
    'file set unsorted listing',
    () => _read(
      withPublicManifest(_bundle(), (m) {
        m['files'] = (m['files'] as List).reversed.toList();
      }),
    ),
  );
  yield (
    'file set self listing',
    () {
      final files = _bundle();
      final digest = _sha(files['manifest.json']!);
      return _read(
        withPublicManifest(files, (m) {
          (m['files'] as List).insert(2, {
            'path': 'manifest.json',
            'sha256': digest,
          });
        }),
      );
    },
  );

  // Digests.
  final fullPaths = _full().keys.where((p) => p != 'manifest.json').toList();
  for (final path in fullPaths) {
    yield (
      'digest flipped $path',
      () {
        final full = _full();
        return _read({...full, path: _flipped(full[path]!)});
      },
    );
  }
  for (var i = 0; i < 4; i++) {
    yield (
      'digest export #$i',
      () {
        final files = _bundle();
        final entries = [
          for (final e in _json(files['manifest.json']!)['files'] as List)
            '${e['sha256']}  ${e['path']}\n',
        ];
        final digest = [
          '0' * 64,
          _sha(utf8.encode(entries.join().replaceAll('  ', ' '))),
          _sha(utf8.encode(entries.reversed.join())),
          _sha(utf8.encode(entries.join().trimRight())),
        ][i];
        return _read(
          withPublicManifest(files, (m) => m['export_digest'] = digest),
        );
      },
    );
  }

  // Canonical bytes.
  for (final path in _dataPaths) {
    for (var i = 0; i < 6; i++) {
      yield (
        'canonical $path #$i',
        () {
          final files = _bundle();
          final value = _json(files[path]!);
          final canonical = utf8.decode(files[path]!);
          final first = (value.keys.toList()..sort()).first;
          final text = [
            '${const JsonEncoder.withIndent(' ').convert(value)}\n',
            canonical.trimRight(),
            '$canonical\n',
            '${jsonEncode({for (final k in value.keys.toList().reversed) k: value[k]})}\n',
            canonical.replaceFirst('{', '{"$first":null,'),
            canonical.replaceFirst('"format":', r'"form\u0061t":'),
          ][i];
          return _read(withPublicFile(files, path, utf8.encode(text)));
        },
      );
    }
  }
  for (var i = 0; i < 3; i++) {
    yield (
      'canonical catalog not strict UTF-8 JSON #$i',
      () {
        final files = _bundle();
        final bytes = [
          [0xEF, 0xBB, 0xBF, ...files['catalog.json']!],
          [...files['catalog.json']!]..[1] = 0xFF,
          utf8.encode('[]\n'),
        ][i];
        return _read(withPublicFile(files, 'catalog.json', bytes));
      },
    );
  }

  // Schema copies.
  for (final path in publicBundleSchemaCopies().keys) {
    yield (
      'schema copy drift $path',
      () {
        final schema = _json(publicBundleSchemaCopies()[path]!);
        schema[r'$id'] = (schema[r'$id'] as String).replaceFirst(
          RegExp(r':1$'),
          ':2',
        );
        return _read(
          withPublicFile(
            _bundle(),
            path,
            utf8.encode('${jsonEncode(schema)}\n'),
          ),
        );
      },
    );
  }
  for (final (i, bytes) in [
    utf8.encode('{"\$id":\n'),
    [0x7B, 0xFF, 0x7D, 0x0A],
  ].indexed) {
    yield (
      'schema copy invalid JSON #$i',
      () => _read(
        withPublicFile(_bundle(), 'schemas/catalog.schema.json', bytes),
      ),
    );
  }

  // Lineage.
  for (final field in [
    'catalog_revision',
    'search_revision',
    'browse_classification_revision',
  ]) {
    yield (
      'lineage manifest $field',
      () => _read(withPublicManifest(_bundle(), (m) => m[field] = 'other.2')),
    );
  }
  yield (
    'lineage manifest execution digest',
    () => _read(
      withPublicManifest(
        _bundle(),
        (m) => m['execution_catalog_sha256'] = 'a' * 64,
      ),
    ),
  );
  yield (
    'lineage muscle execution digest',
    () => _read(
      _edited(
        (f) =>
            f.muscles['catalog_binding']['execution_catalog_sha256'] = 'a' * 64,
      ),
    ),
  );
  yield (
    'lineage muscle catalog revision',
    () => _read(
      _edited(
        (f) => f.muscles['catalog_binding']['catalog_revision'] =
            'other-catalog.2',
      ),
    ),
  );
  for (final (i, edit) in <_ManifestEdit>[
    (m) => m['muscle_bundle_ref']['revision'] = 'other-muscle.2',
    (m) => m['muscle_bundle_ref']['sha256'] = 'a' * 64,
  ].indexed) {
    yield (
      'lineage manifest muscle reference #$i',
      () => _read(withPublicManifest(_bundle(), edit)),
    );
  }
  yield (
    'lineage catalog muscle reference not repinned',
    () => _read(
      _edited(
        (f) => f.catalog['muscle_bundle_ref']['sha256'] = 'a' * 64,
        repin: false,
      ),
    ),
  );
  for (final (i, edit) in <_Edit>[
    (f) => f.catalog['muscle_bundle_ref']['revision'] = 'other-muscle.2',
    (f) => f.muscles['namespace'] = 'other.namespace',
  ].indexed) {
    yield ('lineage catalog muscle reference #$i', () => _read(_edited(edit)));
  }
  for (final (i, edit) in <_ManifestEdit>[
    (m) => m['scope_registry_ref']['revision'] = 'other-scopes.2',
    (m) => m['scope_registry_ref']['sha256'] = 'a' * 64,
  ].indexed) {
    yield (
      'lineage manifest scope reference #$i',
      () => _read(withPublicManifest(_bundle(), edit)),
    );
  }
  yield (
    'lineage muscle scope registry digest',
    () => _read(
      _edited((f) => f.muscles['scope_registry_ref']['sha256'] = 'a' * 64),
    ),
  );
  yield (
    'lineage muscle scope registry revision',
    () => _read(
      _edited(
        (f) => f.muscles['scope_registry_ref']['revision'] = 'other-scopes.2',
      ),
    ),
  );
  yield (
    'lineage browse projection not repinned',
    () => _read(
      _edited((f) => f.browse['projection_sha256'] = 'a' * 64, repin: false),
    ),
  );
  yield (
    'lineage browse catalog revision',
    () => _read(_edited((f) => f.browse['catalog_revision'] = 'other.2')),
  );
  yield (
    'lineage manifest source catalog',
    () => _read(
      withPublicManifest(
        _bundle(),
        (m) => m['source_artifacts']['catalog_sha256'] = 'a' * 64,
      ),
    ),
  );
  for (final key
      in (_json(_bundle()['manifest.json']!)['counts'] as Map).keys) {
    yield (
      'lineage count $key',
      () => _read(withPublicManifest(_bundle(), (m) => m['counts'][key] += 1)),
    );
  }
  for (final key in publicBundleEditorialKeys) {
    yield (
      'lineage editorial status $key',
      () => _read(
        withPublicManifest(
          _bundle(),
          (m) => m['editorial_status'][key]['unreviewed'] += 1,
        ),
      ),
    );
  }
  yield (
    'lineage browse schema',
    () => _read(
      _edited(
        (f) => (f.browse['groups'] as List).first['names']['en'] = 'x' * 201,
      ),
    ),
  );
  yield (
    'lineage browse does not load',
    () => _read(_edited((f) => (f.browse['variants'] as List).removeLast())),
  );
  yield (
    'lineage catalog not public',
    () =>
        _read(_edited((f) => f.catalog['format'] = 'alkion-exercise-catalog')),
  );

  // Reachable rows and vocabulary.
  yield (
    'reachable orphan claim',
    () => _read(
      _edited(
        (f) => (f.muscles['claims'] as List).add(
          _copyRow(
            f.muscles['claims'],
            'claim-elbow-flexion-anatomy',
            'claim-orphan',
          ),
        ),
      ),
    ),
  );
  yield (
    'reachable orphan source',
    () => _read(
      _edited(
        (f) => (f.muscles['sources'] as List).add(
          _copyRow(f.muscles['sources'], 'source-anatomy', 'source-orphan'),
        ),
      ),
    ),
  );
  for (final (i, copy) in <Map<String, dynamic> Function(PublicCatalogFixture)>[
    (f) => _copyRow(
      f.scopes['scopes'],
      'synthetic-curl-scope',
      'synthetic-orphan-scope',
    ),
    (f) => {
      ..._copyRow(
        f.scopes['scopes'],
        'synthetic-curl-scope',
        'synthetic-curl-scope',
      ),
      'revision': 2,
    },
  ].indexed) {
    yield (
      'reachable orphan scope #$i',
      () => _read(
        _edited((f) {
          (f.scopes['scopes'] as List).add(copy(f));
          f.rebind();
        }),
      ),
    );
  }
  for (final (i, edit) in <_Edit>[
    (f) => (f.catalog['equipment_kinds'] as List).add('kettlebell'),
    (f) => (f.catalog['facet_vocabulary']['grip'] as List).add('pronated'),
    (f) => f.catalog['facet_vocabulary']['stance'] = ['sumo'],
  ].indexed) {
    yield ('vocabulary unused #$i', () => _read(_edited(edit)));
  }

  // public_catalog_matrix_test.dart: malformed.
  List<int> invalidUtf8(List<int> b) => [b[0], b[1], 0xFF, ...b.sublist(2)];
  List<int> surrogateUtf8(List<int> b) => [
    b[0],
    b[1],
    0xED,
    0xA0,
    0x80,
    ...b.sublist(2),
  ];
  List<int> truncated(List<int> b) => b.sublist(0, b.length ~/ 2);
  List<int> unclosed(List<int> b) => b.sublist(0, b.length - 2);
  List<int> array(List<int> b) => [0x5B, ...b.sublist(0, b.length - 1), 0x5D];
  for (final path in _dataPaths) {
    for (final (kind, change) in [
      ('invalid UTF-8', invalidUtf8),
      ('encoded surrogate', surrogateUtf8),
      ('truncated', truncated),
      ('unclosed', unclosed),
      ('array', array),
    ]) {
      yield (
        'malformed $path $kind',
        () {
          final files = _bundle();
          return _read(withPublicFile(files, path, change(files[path]!)));
        },
      );
    }
  }
  for (final (i, edit) in <_Edit>[
    (f) => (f.catalog['variants'] as List)[0] = 'variant',
    (f) => (f.catalog['aliases'] as List)[0] = 1,
    (f) => (f.muscles['claims'] as List)[0] = <dynamic>[],
    (f) => (f.muscles['anatomy']['nodes'] as List)[0] = null,
    (f) => (f.scopes['scopes'] as List)[0] = 'scope',
    (f) => (f.browse['groups'] as List)[0] = <dynamic>[],
    (f) => (f.browse['variants'] as List)[0] = true,
  ].indexed) {
    yield ('malformed non-object row #$i', () => _read(_repinned(edit)));
  }
  for (final (kind, change) in [
    ('invalid UTF-8', invalidUtf8),
    ('encoded surrogate', surrogateUtf8),
    ('truncated', truncated),
    ('unclosed', unclosed),
    ('array', array),
  ]) {
    yield (
      'malformed manifest $kind',
      () {
        final files = _bundle();
        return _read({
          ...files,
          'manifest.json': change(files['manifest.json']!),
        });
      },
    );
  }
  for (final (i, edit) in <_ManifestEdit>[
    (m) => (m['files'] as List)[0] = 'browse.json',
    (m) => (m['files'] as List)[0] = <dynamic>[],
    (m) => m['counts'] = <dynamic>[],
    (m) => m['editorial_status']['families'] = 1,
    (m) => m['source_artifacts'] = null,
    (m) => m['muscle_bundle_ref'] = 'muscles.json',
  ].indexed) {
    yield (
      'malformed manifest row #$i',
      () => _read(withPublicManifest(_bundle(), edit)),
    );
  }

  // Newer or other versions.
  for (final version in ['1.0', '2', '0', '-1', 'null', '[1]']) {
    yield (
      'version manifest spelling $version',
      () {
        final files = _bundle();
        final text = utf8.decode(files['manifest.json']!);
        return _read({
          ...files,
          'manifest.json': utf8.encode(
            text.replaceFirst(
              '"schema_version":1,',
              '"schema_version":$version,',
            ),
          ),
        });
      },
    );
  }
  for (final (i, edit) in <_ManifestEdit>[
    (m) => m.remove('format'),
    (m) => m['format'] = null,
    (m) => m['format'] = 'ALKION-PUBLIC-CATALOG-MANIFEST',
    (m) => m['format'] = 'alkion-public-catalog-manifest/2',
    (m) => m
      ..['format'] = 'alkion-public-catalog-manifest-next'
      ..['schema_version'] = 2,
  ].indexed) {
    yield (
      'version manifest format #$i',
      () => _read(withPublicManifest(_bundle(), edit)),
    );
  }
  for (final (i, edit) in <_Edit>[
    (f) => f.catalog['schema_version'] = 2,
    (f) => f.catalog['schema_version'] = 0,
    (f) => f.catalog['schema_version'] = '1',
    (f) => f.catalog.remove('schema_version'),
    (f) => f.catalog['format'] = 'alkion-exercise-catalog',
    (f) => f.catalog
      ..['format'] = 'alkion-exercise-catalog'
      ..['schema_version'] = 2,
    (f) => f.catalog['format'] = 'alkion-public-exercise-catalog-next',
  ].indexed) {
    yield ('version catalog #$i', () => _read(_repinned(edit)));
  }
  for (final (i, edit) in <_Edit>[
    (f) => f.muscles['schema_version'] = 2,
    (f) => f.muscles['format'] = 'alkion-muscle-assessment-bundle',
    (f) => f.muscles
      ..['format'] = 'alkion-muscle-assessment-bundle'
      ..['schema_version'] = 2,
    (f) => f.muscles['format'] = 'alkion-public-muscle-bundle-next',
  ].indexed) {
    yield ('version muscles #$i', () => _read(_repinned(edit)));
  }
  for (final (i, edit) in <_Edit>[
    (f) => f.scopes['format'] = 'alkion-muscle-scope-registry',
    (f) => f.scopes['schema_version'] = 2,
    (f) => f.scopes
      ..['format'] = 'alkion-muscle-scope-registry'
      ..['schema_version'] = 2,
  ].indexed) {
    yield ('version scopes #$i', () => _read(_repinned(edit)));
  }
  for (final (i, edit) in <_Edit>[
    (f) => f.browse['schema_version'] = 2,
    (f) => f.browse['schema_version'] = 0,
    (f) => f.browse['format'] = 'alkion-catalog-browse-next',
    (f) => f.browse['format'] = 'alkion-public-catalog-browse',
  ].indexed) {
    yield ('version browse #$i', () => _read(_repinned(edit)));
  }

  // Digest matrix over the full bundle.
  for (final path in fullPaths) {
    yield (
      'digest one canonical byte $path',
      () {
        final full = _full();
        return _read({...full, path: _oneByteChange(path, full[path]!)});
      },
    );
    for (final at in ['first', 'last']) {
      yield (
        'digest raw $at byte $path',
        () {
          final full = _full();
          final index = at == 'first' ? 0 : full[path]!.length - 1;
          return _read({
            ...full,
            path: [...full[path]!]..[index] ^= 0x20,
          });
        },
      );
    }
    yield (
      'digest re-listed without export digest $path',
      () {
        final full = _full();
        final changed = _oneByteChange(path, full[path]!);
        return _read(
          withPublicManifest({...full, path: changed}, (m) {
            for (final e in m['files'] as List) {
              if (e['path'] == path) e['sha256'] = _sha(changed);
            }
          }),
        );
      },
    );
    yield (
      'digest resealed with the old approval pair $path',
      () {
        final full = _full();
        return _read(
          withPublicFile(full, path, _oneByteChange(path, full[path]!)),
          expected: publicBundleApproval(full),
        );
      },
    );
  }

  // Forbidden keys, each sealed.
  final forbidden = <(String, String, _Edit)>[
    (
      'catalog.json',
      'legacy_muscle_profiles',
      (f) => f.catalog['legacy_muscle_profiles'] = <dynamic>[],
    ),
    (
      'catalog.json',
      'source_refs',
      (f) => _pVariant(f, 'neutral_curl')['source_refs'] = <dynamic>[],
    ),
    (
      'catalog.json',
      'source_refs',
      (f) => f.catalog['source_refs'] = <dynamic>[],
    ),
    (
      'catalog.json',
      'evidence',
      (f) => _pVariant(f, 'neutral_curl')['evidence'] = <dynamic>[],
    ),
    (
      'catalog.json',
      'review_status',
      (f) => _pVariant(f, 'neutral_curl')['review_status'] = 'reviewed',
    ),
    for (final key in [
      'actors',
      'search_log',
      'legacy_evidence',
      'legacy_source_refs',
      'profile_history',
    ])
      ('muscles.json', key, (f) => f.muscles[key] = <dynamic>[]),
    for (final (key, value) in [
      ('locator', 'Synthetic section 2'),
      ('establishes', 'Synthetic primary role'),
      ('setup_comparison', 'Synthetic exact setup'),
      ('url', 'https://reference.example/claim'),
    ])
      (
        'muscles.json',
        key,
        (f) => _pClaim(f, 'claim-neutral-curl-direct-a')[key] = value,
      ),
    for (final (key, value) in <(String, Object)>[
      ('rationale', 'Synthetic rationale.'),
      ('reasoning_chain', <dynamic>[]),
      ('confidence_criteria', <String, dynamic>{}),
      ('phase', 'concentric'),
    ])
      ('muscles.json', key, (f) => _pRelationship(f)[key] = value),
    for (final (key, value) in <(String, Object)>[
      ('coverage_note', 'Synthetic note.'),
      ('human_review', {'status': 'pending'}),
      ('change_rationale', 'Synthetic change.'),
    ])
      ('muscles.json', key, (f) => _pProfile(f, 'neutral_curl')[key] = value),
    for (final (key, value) in <(String, Object)>[
      ('researcher_id', 'synthetic-researcher'),
      ('reconciler_id', 'synthetic-reconciler'),
      ('reconciliation', {'status': 'pending'}),
      ('search_log', <dynamic>[]),
      ('setup', <String, dynamic>{}),
      ('dispositions', <dynamic>[]),
      ('unresolved', <dynamic>[]),
      ('contradictions', <dynamic>[]),
      ('omitted_claims', <dynamic>[]),
      ('closure_rationale', 'Synthetic closure.'),
    ])
      (
        'muscles.json',
        key,
        (f) => _pAssessment(f, 'neutral_curl')[key] = value,
      ),
    (
      'muscles.json',
      'evidence_ids',
      (f) => (f.muscles['anatomy']['nodes'] as List).first['evidence_ids'] =
          <dynamic>[],
    ),
    (
      'muscles.json',
      'evidence_ids',
      (f) =>
          (f.muscles['semantic_map']['mappings'] as List)
                  .first['evidence_ids'] =
              <dynamic>[],
    ),
    (
      'muscle-scopes.json',
      'declared_by',
      (f) =>
          _pScope(f, 'synthetic-curl-scope')['declared_by'] = 'synthetic-agent',
    ),
  ];
  for (final (i, (path, key, edit)) in forbidden.indexed) {
    yield ('forbidden $path $key #$i', () => _read(_sealed(edit)));
  }

  // Matrix lineage.
  yield (
    'matrix lineage muscle binding catalog revision',
    () => _read(
      _repinned(
        (f) => f.muscles['catalog_binding']['catalog_revision'] =
            'synthetic-public-catalog.2',
      ),
    ),
  );
  yield (
    'matrix lineage execution digest of fewer variants',
    () => _read(
      _repinned(
        (f) => f.muscles['catalog_binding']['execution_catalog_sha256'] =
            catalogExecutionCatalogHash({
              ...f.catalog,
              'variants': (f.catalog['variants'] as List).sublist(1),
            }),
      ),
    ),
  );
  yield (
    'matrix lineage measurement meaning changed',
    () => _read(
      _repinned(
        (f) => (f.catalog['measurement_profiles'] as List).first['notes'] =
            'Synthetic changed note.',
      ),
    ),
  );
  for (final (i, edit) in <_Edit>[
    (f) {
      _pProfile(f, 'neutral_curl')['variant_revision'] = 2;
      _pAssessment(f, 'neutral_curl')['variant_revision'] = 2;
    },
    (f) {
      _pProfile(f, 'neutral_curl')['execution_sha256'] = 'f' * 64;
      _pAssessment(f, 'neutral_curl')['execution_sha256'] = 'f' * 64;
    },
    (f) {
      final other = _pProfile(f, 'preacher_neutral_curl');
      _pProfile(f, 'neutral_curl')['execution_sha256'] =
          other['execution_sha256'];
      _pAssessment(f, 'neutral_curl')['execution_sha256'] =
          other['execution_sha256'];
    },
  ].indexed) {
    yield ('matrix lineage profile binding #$i', () => _read(_sealed(edit)));
  }
  for (final (i, edit) in <_Edit>[
    (f) => _pClaim(f, 'claim-neutral-curl-direct-a')['variant_revision'] = 2,
    (f) => _pClaim(f, 'claim-standing-press-mechanics')['execution_sha256'] =
        'f' * 64,
  ].indexed) {
    yield ('matrix lineage claim binding #$i', () => _read(_sealed(edit)));
  }
  for (final (i, edit) in <_Edit>[
    (f) => _pScope(f, 'synthetic-curl-scope')['declared_on'] =
        '2026-11-24T00:00:00Z',
    (f) => f.scopes['revision'] = 'synthetic-public-scopes.2',
  ].indexed) {
    yield (
      'matrix lineage stale registry digest #$i',
      () => _read(_repinned(edit, registry: false)),
    );
  }
  yield (
    'matrix lineage profile scope digest',
    () => _read(
      _repinned(
        (f) => _pScope(f, 'synthetic-curl-scope')['declared_on'] =
            '2026-11-24T00:00:00Z',
      ),
    ),
  );
  yield (
    'matrix lineage scope binding dropped',
    () => _read(
      _sealed((f) {
        final id = f.variantId('neutral_curl');
        (_pScope(f, 'synthetic-curl-scope')['execution_bindings'] as List)
            .removeWhere((b) => b['variant_id'] == id);
      }),
    ),
  );
  yield (
    'matrix lineage scope binding execution',
    () => _read(
      _sealed((f) {
        final id = f.variantId('neutral_curl');
        for (final b
            in _pScope(f, 'synthetic-curl-scope')['execution_bindings']
                as List) {
          if (b['variant_id'] == id) b['execution_sha256'] = 'f' * 64;
        }
      }),
    ),
  );
  yield (
    'matrix lineage stale muscle reference',
    () => _read(
      _repinned(
        (f) => (f.muscles['sources'] as List).first['title'] =
            'Synthetic retitled reference',
        muscle: false,
      ),
    ),
  );
  yield (
    'matrix lineage stale browse projection',
    () => _read(
      _repinned(
        (f) => (f.catalog['families'] as List).first['names']['en'] =
            'Synthetic renamed family',
        browse: false,
      ),
    ),
  );
  yield (
    'matrix lineage browse variant revision',
    () => _read(
      _repinned(
        (f) => (f.browse['variants'] as List).first['variant_revision'] = 2,
      ),
    ),
  );

  // catalog_loader_test.dart, read directly: the synthetic full bundle.
  for (final (i, which) in ['approved', 'export', 'manifest'].indexed) {
    yield (
      'loader synthetic other pair #$i',
      () {
        final files = _full();
        final pair = publicBundleApproval(files);
        return _read(
          files,
          expected: switch (which) {
            'approved' => approvedPublicCatalog,
            'export' => PublicCatalogApproval(
              exportDigest: pair.exportDigest,
              manifestSha256: approvedPublicCatalog.manifestSha256,
            ),
            _ => PublicCatalogApproval(
              exportDigest: approvedPublicCatalog.exportDigest,
              manifestSha256: pair.manifestSha256,
            ),
          },
        );
      },
    );
  }
  for (final path in _full().keys) {
    yield (
      'loader synthetic changed $path',
      () {
        final files = _full();
        return _read({
          ...files,
          path: _flipped(files[path]!),
        }, expected: publicBundleApproval(files));
      },
    );
    yield (
      'loader synthetic missing $path',
      () {
        final files = _full();
        return _read(
          {...files}..remove(path),
          expected: publicBundleApproval(files),
        );
      },
    );
  }
  yield (
    'loader synthetic extra file',
    () {
      final files = _full();
      return _read({
        ...files,
        'review.json': files['catalog.json']!,
      }, expected: publicBundleApproval(files));
    },
  );
  yield (
    'loader synthetic extra schema',
    () {
      final files = _full();
      return _read({
        ...files,
        'schemas/review.schema.json': files['schemas/catalog.schema.json']!,
      }, expected: publicBundleApproval(files));
    },
  );
  // The real bundle with one changed byte in each file.
  for (final path in _committedFiles().keys) {
    yield (
      'loader real changed $path',
      () {
        final files = _committedFiles();
        return _read({
          ...files,
          path: _flipped(files[path]!),
        }, expected: approvedPublicCatalog);
      },
    );
  }

  // catalog_muscle_test.dart, through the bytes path.
  yield (
    'muscle public catalog without muscle files',
    () => CatalogBundle.fromJsonString(
      jsonEncode(SyntheticMuscleCatalog().catalog),
    ),
  );
  yield (
    'muscle bytes with trailing whitespace',
    () {
      final f = SyntheticMuscleCatalog();
      return CatalogBundle.fromBytes(
        f.catalogBytes,
        muscleBundleBytes: [...f.bundleBytes, 32],
        trustedScopeRegistryBytes: f.scopeBytes,
      );
    },
  );
  yield (
    'muscle legacy with an unknown execution',
    () => (SyntheticMuscleCatalog()..addUnknownExecution()).loadV1(),
  );
  yield* _muscleCases('inference', fixture: _inferredFixture, [
    (f) => _mClaim(f, 1)['action'] = 'different action',
    (f) => _mClaim(f)['action'] = 'different action',
    (f) => _mRelationship(f)['claim_ids'] = ['synthetic_anatomy_claim'],
    (f) => _mClaim(f)['claim_kind'] = 'execution_relationship',
  ]);
  yield* _muscleCases('high confidence', fixture: _highConfidenceFixture, [
    (f) => (f.bundle['sources'] as List).last['publisher_id'] =
        'synthetic_publisher',
    (f) => _mRelationship(f)['claim_ids'] = ['synthetic_claim'],
    (f) =>
        (f.bundle['sources'] as List).last['publication_status'] = 'retracted',
  ]);
  yield* _muscleCases('support', [
    (f) => _mClaim(f)['support_status'] = 'contradicts',
    (f) => _mClaim(f)['support_status'] = 'unverified',
    (f) => _mClaim(f)['access_result'] = 'blocked',
    (f) => (f.bundle['sources'] as List).single['publication_status'] =
        'withdrawn',
    (f) => _mClaim(f)['exact_setup_match'] = false,
    (f) => _mClaim(f)['action'] = 'unrelated action',
    (f) => _mClaim(f)['role'] = 'secondary',
  ]);
  yield* _muscleCases('coverage', [
    (f) => (f.bundle['assessments'] as List).single['assessment_status'] =
        'pending',
    (f) => _mProfile(f)['coverage'] = 'unknown',
    (f) {
      _mProfile(f)['relationships'] = <dynamic>[];
      f.bundle['claims'] = <dynamic>[];
      f.bundle['sources'] = <dynamic>[];
    },
  ]);
  yield* _muscleCases('fail closed', [
    (f) => f.catalog['schema_version'] = 7,
    (f) => f.catalog['schema_version'] = 2,
    (f) => f.catalog['format'] = 'alkion-exercise-catalog',
    (f) => f.bundle['schema_version'] = 2,
    (f) => f.bundle['format'] = 'alkion-muscle-assessment-bundle',
    (f) => f.scopes['schema_version'] = 2,
    (f) => _mProfile(f)['side_scope'] = 'bilateral',
    (f) => f.bundle['unrecognized'] = true,
    (f) => _mClaim(f)['source_id'] = 'missing',
    (f) => _mClaim(f)['granularity'] = 'group',
    (f) =>
        (f.bundle['semantic_map']['mappings'] as List)
            .single['render_region_ids'] = [
          'missing',
        ],
    (f) => (f.bundle['anatomy']['nodes'] as List).single['parent_id'] =
        'synthetic_elbow',
    (f) => _mRelationship(f)['cell_id'] = 'missing',
    (f) => _mRelationship(f)['anatomy_node_id'] = 'missing',
    (f) => _mClaim(f)['variant_revision'] = 2,
    (f) => (f.scopes['scopes'] as List).single['anatomy_revision'] =
        'synthetic-anatomy.2',
    (f) => (f.scopes['scopes'] as List).single['cells'][0]['action'] =
        'undeclared action',
    (f) =>
        (f.scopes['scopes'] as List).single['execution_bindings'] = <dynamic>[],
    (f) => _mProfile(f)['execution_sha256'] = 'f' * 64,
  ]);
  yield* _muscleCases('stale', rebind: false, [
    (f) => f.scopes['revision'] = 'different',
    (f) => (f.scopes['scopes'] as List).single['declared_on'] =
        '2026-11-04T00:00:00Z',
    (f) => _mProfile(f)['revision'] = 9,
    (f) => f.bundle['catalog_binding']['catalog_revision'] = 'other',
    (f) => f.catalog['catalog_revision'] = 'synthetic.9',
    (f) =>
        (f.bundle['assessments'] as List).single['anatomy_revision'] = 'other',
  ]);
  yield* _muscleCases('forbidden', [
    (f) => f.bundle['legacy_evidence'] = <dynamic>[],
    (f) => f.bundle['legacy_source_refs'] = <dynamic>[],
    (f) => f.bundle['actors'] = <dynamic>[],
    (f) => f.bundle['profile_history'] = <dynamic>[],
    (f) => (f.bundle['assessments'] as List).single['search_log'] = <dynamic>[],
    (f) =>
        (f.bundle['assessments'] as List).single['dispositions'] = <dynamic>[],
    (f) => (f.bundle['assessments'] as List).single['researcher_id'] = 'a',
    (f) => _mClaim(f)['locator'] = 'Synthetic section',
    (f) => _mClaim(f)['establishes'] = 'Synthetic role',
    (f) => _mClaim(f)['setup_comparison'] = 'Exact synthetic setup',
    (f) => _mClaim(f)['url'] = 'https://catalog.example/execution',
    (f) => _mRelationship(f)['rationale'] = 'Synthetic relation.',
    (f) => _mRelationship(f)['reasoning_chain'] = <dynamic>[],
    (f) => _mRelationship(f)['confidence_criteria'] = <String, dynamic>{},
    (f) => _mProfile(f)['human_review'] = {'status': 'pending'},
    (f) => _mProfile(f)['coverage_note'] = 'Synthetic note.',
    (f) => (f.bundle['anatomy']['nodes'] as List).single['evidence_ids'] =
        <dynamic>[],
    (f) =>
        (f.bundle['semantic_map']['mappings'] as List)
                .single['mapping_status'] =
            'editorial_candidate',
    (f) => (f.scopes['scopes'] as List).single['declared_by'] = 'agent',
    (f) => f.scopes['source_refs'] = <dynamic>[],
    (f) => f.catalog['legacy_muscle_profiles'] = <dynamic>[],
    (f) => f.catalog['muscle_profiles'] = <dynamic>[],
    (f) => f.catalog['equipment_models'] = <dynamic>[],
    (f) => (f.catalog['variants'] as List).single['source_refs'] = <dynamic>[],
    (f) => (f.catalog['variants'] as List).single['evidence'] = <dynamic>[],
    (f) => (f.catalog['families'] as List).single['review_status'] = 'x',
    (f) => (f.catalog['measurement_profiles'] as List).single['phase'] = 'x',
  ]);

  // catalog_test.dart: the legacy catalog through the bytes path.
  yield ('legacy truncated JSON', () => CatalogBundle.fromJsonString('{'));
  yield (
    'legacy expected digest differs',
    () => CatalogBundle.fromJsonString(
      jsonEncode(syntheticCatalog()),
      expectedSha256: '0' * 64,
    ),
  );
  for (final (i, mutate) in <void Function(Map<String, dynamic>)>[
    (j) => j['schema_version'] = 2,
    (j) => j['families'][0]['id'] = 'temporary-name',
    (j) => j['variants'][0]['family_id'] = 'missing',
    (j) => j['variants'][0]['measurement_profile'] = 'bogus',
    (j) => j['variants'][0]['facets']['grip'] = 'assumed',
    (j) => j['muscle_profiles'].removeLast(),
    (j) => j['muscle_profiles'][0]['variant_revision'] = 2,
    (j) => j['muscle_profiles'][0]['relationships'][0]['anatomy_node_id'] =
        'missing',
    (j) => j['muscle_profiles'][0]['relationships'].add(
      j['muscle_profiles'][0]['relationships'][0],
    ),
    (j) => j['muscle_profiles'][1]['relationships'].add({
      'anatomy_node_id': 'elbow_flexors',
      'role': 'primary',
    }),
    (j) => j['measurement_profiles'][0]['required_metrics'] = ['duration'],
    (j) => j['aliases'][0]['target']['id'] = 'missing',
    (j) => j['equipment_models'].add({
      'id': 'bogus',
      'verification_status': 'candidate',
    }),
  ].indexed) {
    yield (
      'legacy mutation #$i',
      () {
        final j = syntheticCatalog();
        mutate(j);
        return CatalogBundle.fromJsonString(jsonEncode(j));
      },
    );
  }

  // catalog_browse_test.dart: the browse file read on its own.
  yield (
    'browse expected digest bad',
    () => _browseAlone(expectedDigest: 'bad'),
  );
  for (var i = 0; i < _browseMutations.length; i++) {
    yield ('browse mutation #$i', () => _browseAlone(mutation: i));
  }
  yield (
    'browse malformed JSON',
    () {
      final original = CatalogBundle.fromBytes(_browseCatalogBytes());
      final bytes = utf8.encode('{bad json');
      return CatalogBrowse.fromBytes(
        bytes,
        catalogDigest: original.digest,
        catalogRevision: original.catalogRevision,
        catalogVariants: original.variants,
        sourceSha256: '',
        expectedSha256: _sha(bytes),
        expectedRevision: '',
      );
    },
  );
  yield (
    'browse core digest still enforced',
    () => CatalogBundle.fromBytes(_browseCatalogBytes(), expectedSha256: 'bad'),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'every accepted fixture loads the recorded catalog',
    () {
      final observed = {
        for (final MapEntry(:key, :value) in _acceptedCases().entries)
          key: value(),
      };
      expect(
        observed,
        recordedCatalogFingerprints,
        reason: 'observed:\n${_dart(observed)}',
      );
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test(
    'every refused fixture keeps its recorded refusal',
    () {
      final observed = <String, String>{};
      for (final (name, run) in _refusedCases()) {
        expect(observed.containsKey(name), isFalse, reason: 'duplicate $name');
        observed[name] = _code(run);
      }
      expect(
        observed,
        recordedCatalogRefusals,
        reason: 'observed:\n${_dart(observed)}',
      );
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test(
    'the startup loader agrees with the reader on every bundle',
    () async {
      // The bundled assets through the worker, then a refused bundle.
      final real = await loadBundledCatalog(approval: approvedPublicCatalog);
      expect(
        catalogFingerprint(real.bundle!),
        catalogFingerprint(
          readPublicCatalogBundle(
            _committedFiles(),
            expectedApproval: approvedPublicCatalog,
          ).bundle,
        ),
      );
      final files = _full();
      final synthetic = await loadBundledCatalog(
        approval: publicBundleApproval(files),
        readFiles: () async => files,
      );
      expect(
        catalogFingerprint(synthetic.bundle!),
        catalogFingerprint(
          readPublicCatalogBundle(
            files,
            expectedApproval: publicBundleApproval(files),
          ).bundle,
        ),
      );
      final refused = await loadBundledCatalog(
        approval: publicBundleApproval(files),
        readFiles: () async => {
          ...files,
          'review.json': files['catalog.json']!,
        },
      );
      expect(refused.unavailable, isTrue);
      expect(refused.bundle, isNull);
      final failed = await loadBundledCatalog(
        approval: publicBundleApproval(files),
        readFiles: () async => throw const FileSystemException('synthetic'),
      );
      expect(failed.unavailable, isTrue);
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
