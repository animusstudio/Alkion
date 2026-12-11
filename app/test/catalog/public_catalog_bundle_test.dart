import 'dart:convert';
import 'dart:isolate';

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/catalog/catalog_public_bundle.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import 'public_catalog_bundle_fixture.dart';
import 'public_catalog_fixture.dart';

String _sha(List<int> bytes) => sha256.convert(bytes).toString();

Map<String, dynamic> _json(List<int> bytes) =>
    jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;

Matcher _refused(String message) => throwsA(
  isA<CatalogFormatException>().having(
    (e) => e.message,
    'message',
    contains(message),
  ),
);

VerifiedPublicCatalog _read(
  Map<String, List<int>> files, {
  PublicCatalogApproval? expected,
}) => readPublicCatalogBundle(files, expectedApproval: expected);

List<int> _flipped(List<int> bytes) {
  final copy = [...bytes];
  copy[copy.length ~/ 2] ^= 0x01;
  return copy;
}

/// A bundle whose data files [edit] changed after the fixture bound them.
/// Unless [repin] is false, the catalog's muscle reference and the browse
/// projection are re-pinned to the changed bytes, so only the edit itself
/// stays visible to the reader.
Map<String, List<int>> _edited(
  void Function(PublicCatalogFixture f) edit, {
  bool repin = true,
}) {
  final f = PublicCatalogFixture();
  edit(f);
  if (repin) {
    f.catalog['muscle_bundle_ref']['sha256'] = _sha(f.muscleBytes);
    f.browse['projection_sha256'] = _sha(f.catalogBytes);
  }
  return publicBundleFiles(f);
}

/// A deep copy of the row with [id] in [rows], renamed to [newId].
Map<String, dynamic> _copyRow(dynamic rows, String id, String newId) => {
  ...jsonDecode(jsonEncode((rows as List).firstWhere((r) => r['id'] == id)))
      as Map<String, dynamic>,
  'id': newId,
};

const _dataPaths = [
  'browse.json',
  'catalog.json',
  'muscle-scopes.json',
  'muscles.json',
];

void main() {
  late Map<String, List<int>> files;
  setUp(() => files = publicBundleFiles(PublicCatalogFixture()));

  group('a valid bundle', () {
    test('loads and exposes the verified approval pair', () {
      final manifest = _json(files['manifest.json']!);
      final read = _read(files);
      expect(read.approval.exportDigest, manifest['export_digest']);
      expect(read.approval.manifestSha256, _sha(files['manifest.json']!));
      expect(read.approval, publicBundleApproval(files));
      expect(read.bundle.isPublic, isTrue);
      expect(read.bundle.digest, _sha(files['catalog.json']!));
      expect(read.bundle.browse, isNotNull);
      expect(read.bundle.browseUnavailableReason, isNull);
      expect(
        read.bundle.variants.length,
        (_json(files['catalog.json']!)['variants'] as List).length,
      );
      expect(
        _read(files, expected: publicBundleApproval(files)).approval,
        read.approval,
      );
    });

    test('lists, digests and accepts notices and schema copies', () {
      final full = publicBundleFiles(
        PublicCatalogFixture(),
        extra: {...publicBundleNotices(), ...publicBundleSchemaCopies()},
      );
      expect(
        (_json(full['manifest.json']!)['files'] as List).length,
        _dataPaths.length + 8,
      );
      final read = _read(full, expected: publicBundleApproval(full));
      expect(read.approval, isNot(publicBundleApproval(files)));
    });

    test('runs as a pure function in Isolate.run', () async {
      final bytes = files;
      final read = await Isolate.run(() => readPublicCatalogBundle(bytes));
      expect(read.approval, publicBundleApproval(files));
      expect(read.bundle.variants, isNotEmpty);
    });

    test('derives every count key from the files', () {
      final counts = publicCatalogCounts(
        catalog: _json(files['catalog.json']!),
        muscles: _json(files['muscles.json']!),
        scopes: _json(files['muscle-scopes.json']!),
        browse: _json(files['browse.json']!),
      );
      expect(counts, publicBundleCounts(files));
      expect(
        counts.keys.toSet(),
        (_json(files['manifest.json']!)['counts'] as Map).keys.toSet(),
      );
      // The synthetic muscle content (see PublicCatalogFixture).
      expect(counts, containsPair('profiles', 13));
      expect(counts, containsPair('relationships', 4));
      expect(counts, containsPair('claims', 7));
      expect(counts, containsPair('sources', 3));
      expect(counts, containsPair('scopes', 2));
      expect(counts, containsPair('muscle_anatomy_nodes', 5));
      expect(counts, containsPair('semantic_mappings', 3));
      expect(counts, containsPair('anatomy_nodes', 1));
      expect(counts, containsPair('browse_groups', 4));
    });
  });

  group('the manifest', () {
    test('is required', () {
      expect(
        () => _read({...files}..remove('manifest.json')),
        _refused('Missing bundle manifest'),
      );
    });

    test('refuses any other format or version, newer included', () {
      for (final edit in <void Function(Map<String, dynamic>)>[
        (m) => m['schema_version'] = 2,
        (m) => m['schema_version'] = '1',
        (m) => m['schema_version'] = true,
        (m) => m.remove('schema_version'),
        (m) => m['format'] = 'alkion-public-catalog-manifest-next',
        (m) => m['format'] = 'alkion-catalog-development-manifest',
      ]) {
        expect(
          () => _read(withPublicManifest(files, edit)),
          _refused('Unsupported manifest format/version'),
        );
      }
    });

    test('refuses a key or value outside its closed schema', () {
      for (final edit in <void Function(Map<String, dynamic>)>[
        (m) => m['extra'] = 1,
        (m) => m['counts']['extra'] = 0,
        (m) => m['source_artifacts']['extra'] = '0' * 64,
        (m) => (m['files'] as List).first['extra'] = true,
        (m) => m['licence'] = 'CC-BY-4.0',
        (m) => m.remove('editorial_status'),
        (m) => m['counts']['variants'] = -1,
      ]) {
        expect(
          () => _read(withPublicManifest(files, edit)),
          _refused('Manifest violates its schema'),
        );
      }
    });

    test('refuses non-canonical manifest bytes', () {
      final manifest = _json(files['manifest.json']!);
      final canonical = utf8.decode(files['manifest.json']!);
      for (final text in [
        '${const JsonEncoder.withIndent(' ').convert(manifest)}\n',
        canonical.trimRight(),
        '$canonical\n',
        canonical.replaceFirst('{', '{"browse_classification_revision":"x",'),
      ]) {
        expect(
          () => _read({...files, 'manifest.json': utf8.encode(text)}),
          _refused('Non-canonical file: manifest.json'),
        );
      }
    });

    test('refuses an expected approval pair that differs', () {
      final pair = publicBundleApproval(files);
      for (final expected in [
        PublicCatalogApproval(
          exportDigest: '0' * 64,
          manifestSha256: pair.manifestSha256,
        ),
        PublicCatalogApproval(
          exportDigest: pair.exportDigest,
          manifestSha256: '0' * 64,
        ),
      ]) {
        expect(
          () => _read(files, expected: expected),
          _refused('Approval pair mismatch'),
        );
      }
    });

    test('only the expected pair pins fields nothing else binds', () {
      final pair = publicBundleApproval(files);
      for (final field in [
        'muscle_bundle_sha256',
        'scope_registry_sha256',
        'browse_classification_sha256',
      ]) {
        // Re-sealed: the manifest is canonical again and the export digest,
        // which never covers the manifest, is unchanged.
        final resealed = withPublicManifest(
          files,
          (m) => m['source_artifacts'][field] = 'e' * 64,
        );
        final read = _read(resealed);
        expect(read.approval.exportDigest, pair.exportDigest, reason: field);
        expect(read.approval.manifestSha256, isNot(pair.manifestSha256));
        expect(
          () => _read(resealed, expected: pair),
          _refused('Approval pair mismatch'),
          reason: field,
        );
      }
    });
  });

  group('the file set', () {
    test('refuses a present file the manifest does not list', () {
      for (final extra in [
        {'extra.json': utf8.encode('{}\n')},
        {'LICENSE.txt': publicBundleNotices()['LICENSE.txt']!},
        {
          'schemas/catalog.schema.json':
              publicBundleSchemaCopies()['schemas/catalog.schema.json']!,
        },
      ]) {
        expect(
          () => _read({...files, ...extra}),
          _refused('Bundle file not listed in manifest'),
        );
      }
    });

    test('refuses a listed file that is absent', () {
      final full = publicBundleFiles(
        PublicCatalogFixture(),
        extra: publicBundleNotices(),
      );
      for (final path in [..._dataPaths, 'NOTICE.md']) {
        expect(
          () => _read({...full}..remove(path)),
          _refused('Listed bundle file missing: $path'),
        );
      }
    });

    test('refuses a missing required data file', () {
      final full = publicBundleFiles(
        PublicCatalogFixture(),
        extra: publicBundleNotices(),
      );
      for (final path in _dataPaths) {
        expect(
          () => _read(withPublicFile(full, path, null)),
          _refused('Missing data file: $path'),
        );
      }
    });

    test('refuses a listed path outside the public bundle layout', () {
      for (final path in [
        'README.md',
        'extra.json',
        'schemas/other.schema.json',
        'notes/NOTICE.md',
      ]) {
        expect(
          () => _read(withPublicFile(files, path, utf8.encode('{}\n'))),
          _refused('Unsupported bundle file: $path'),
        );
      }
    });

    test('refuses path tricks, listed or not', () {
      final bytes = files['catalog.json']!;
      for (final (path, listedMessage) in [
        ('schemas/../catalog.json', 'Manifest violates its schema'),
        ('Catalog.json', 'Unsupported bundle file: Catalog.json'),
        ('catalog.json\n', 'Manifest violates its schema'),
        ('/catalog.json', 'Manifest violates its schema'),
        (r'schemas\catalog.schema.json', 'Manifest violates its schema'),
      ]) {
        expect(
          () => _read({...files, path: bytes}),
          _refused('Bundle file not listed in manifest'),
          reason: path,
        );
        expect(
          () => _read(withPublicFile(files, path, bytes)),
          _refused(listedMessage),
          reason: path,
        );
      }
    });

    test('refuses duplicate, unsorted or self listings', () {
      final digest = _sha(files['manifest.json']!);
      expect(
        () => _read(
          withPublicManifest(files, (m) {
            (m['files'] as List).insert(1, {
              'path': 'catalog.json',
              'sha256': '0' * 64,
            });
          }),
        ),
        _refused('Duplicate listed file: catalog.json'),
      );
      expect(
        () => _read(
          withPublicManifest(files, (m) {
            m['files'] = (m['files'] as List).reversed.toList();
          }),
        ),
        _refused('Manifest files are not path-sorted'),
      );
      expect(
        () => _read(
          withPublicManifest(files, (m) {
            (m['files'] as List).insert(2, {
              'path': 'manifest.json',
              'sha256': digest,
            });
          }),
        ),
        _refused('Manifest lists itself'),
      );
    });
  });

  group('digests', () {
    test('one changed byte in any listed file fails its digest', () {
      final full = publicBundleFiles(
        PublicCatalogFixture(),
        extra: {...publicBundleNotices(), ...publicBundleSchemaCopies()},
      );
      final paths = full.keys.where((p) => p != 'manifest.json').toList();
      expect(paths, containsAll(_dataPaths));
      for (final path in paths) {
        expect(
          () => _read({...full, path: _flipped(full[path]!)}),
          _refused('File digest mismatch: $path'),
        );
      }
    });

    test('refuses an export digest that is not the sha256sum lines', () {
      final entries = [
        for (final e in _json(files['manifest.json']!)['files'] as List)
          '${e['sha256']}  ${e['path']}\n',
      ];
      for (final digest in [
        '0' * 64,
        _sha(utf8.encode(entries.join().replaceAll('  ', ' '))),
        _sha(utf8.encode(entries.reversed.join())),
        _sha(utf8.encode(entries.join().trimRight())),
      ]) {
        expect(
          () => _read(
            withPublicManifest(files, (m) => m['export_digest'] = digest),
          ),
          _refused('Export digest mismatch'),
        );
      }
    });
  });

  group('canonical bytes', () {
    test('every data file must be canonical JSON', () {
      for (final path in _dataPaths) {
        final value = _json(files[path]!);
        final canonical = utf8.decode(files[path]!);
        final first = (value.keys.toList()..sort()).first;
        for (final text in [
          '${const JsonEncoder.withIndent(' ').convert(value)}\n',
          canonical.trimRight(),
          '$canonical\n',
          '${jsonEncode({for (final k in value.keys.toList().reversed) k: value[k]})}\n',
          canonical.replaceFirst('{', '{"$first":null,'),
          canonical.replaceFirst('"format":', r'"form\u0061t":'),
        ]) {
          expect(
            () => _read(withPublicFile(files, path, utf8.encode(text))),
            _refused('Non-canonical file: $path'),
            reason: '$path: ${text.substring(0, 40)}',
          );
        }
      }
    });

    test('a data file that is not strict UTF-8 JSON is refused', () {
      for (final bytes in [
        [0xEF, 0xBB, 0xBF, ...files['catalog.json']!],
        [...files['catalog.json']!]..[1] = 0xFF,
        utf8.encode('[]\n'),
      ]) {
        expect(
          () => _read(withPublicFile(files, 'catalog.json', bytes)),
          throwsA(isA<CatalogFormatException>()),
        );
      }
    });

    test('the encoder matches the contract encoding byte for byte', () {
      // Python json.dumps(..., ensure_ascii=False, sort_keys=True,
      // separators=(",", ":")) plus a newline, UTF-8, as hex.
      const expected =
          '7b2261223a5b22c3a9222c225c75303030315c7530303166222c225c225c5c5c6e'
          '5c745c725c625c66222c22f09f9880222c222f222c22e280a8225d2c2262223a31'
          '2c22626967223a393030373139393235343734303939332c2266223a66616c7365'
          '2c226e223a6e756c6c2c226e6567223a2d352c2274223a747275652c22efbfbf22'
          '3a302c22f09f9880223a317d0a';
      final bytes = publicCanonicalBytes({
        'b': 1,
        'a': ['é', '\u0001\u001f', '"\\\n\t\r\b\f', '\u{1F600}', '/', ' '],
        '\u{FFFF}': 0,
        '\u{1F600}': 1,
        'n': null,
        't': true,
        'f': false,
        'neg': -5,
        'big': 9007199254740993,
      });
      expect(
        bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
        expected,
      );
      expect(
        () => publicCanonicalBytes({'a': 1.5}),
        throwsA(isA<CatalogFormatException>()),
      );
      expect(
        () => publicCanonicalBytes(['\uD800']),
        throwsA(isA<CatalogFormatException>()),
      );
    });
  });

  group('schema copies', () {
    test('a copy that drifts from the embedded schema is refused', () {
      final copies = publicBundleSchemaCopies();
      for (final MapEntry(key: path, value: bytes) in copies.entries) {
        final schema = _json(bytes);
        schema[r'$id'] = (schema[r'$id'] as String).replaceFirst(
          RegExp(r':1$'),
          ':2',
        );
        expect(
          () => _read(
            withPublicFile(files, path, utf8.encode('${jsonEncode(schema)}\n')),
          ),
          _refused('Schema copy differs: $path'),
        );
      }
    });

    test('a copy that is not strict UTF-8 JSON is refused', () {
      const path = 'schemas/catalog.schema.json';
      for (final bytes in [
        utf8.encode('{"\$id":\n'),
        [0x7B, 0xFF, 0x7D, 0x0A],
      ]) {
        expect(
          () => _read(withPublicFile(files, path, bytes)),
          _refused('Invalid JSON: $path'),
        );
      }
    });
  });

  group('lineage', () {
    test('manifest revisions bind the catalog and browse files', () {
      for (final (field, message) in [
        ('catalog_revision', 'Manifest catalog revision mismatch'),
        ('search_revision', 'Manifest search revision mismatch'),
        ('browse_classification_revision', 'Manifest browse revision mismatch'),
      ]) {
        expect(
          () => _read(withPublicManifest(files, (m) => m[field] = 'other.2')),
          _refused(message),
        );
      }
    });

    test('the execution digest binds the catalog and the muscle file', () {
      expect(
        () => _read(
          withPublicManifest(
            files,
            (m) => m['execution_catalog_sha256'] = 'a' * 64,
          ),
        ),
        _refused('Manifest execution digest mismatch'),
      );
      // The muscle file and manifest agree, but not with the catalog.
      expect(
        () => _read(
          _edited(
            (f) => f.muscles['catalog_binding']['execution_catalog_sha256'] =
                'a' * 64,
          ),
        ),
        _refused('Manifest execution digest mismatch'),
      );
      // The catalog and manifest agree; the muscle file binds another
      // catalog revision.
      expect(
        () => _read(
          _edited(
            (f) => f.muscles['catalog_binding']['catalog_revision'] =
                'other-catalog.2',
          ),
        ),
        _refused('Manifest execution digest mismatch'),
      );
    });

    test('the muscle bundle reference is the catalog one, re-pinned', () {
      for (final edit in <void Function(Map<String, dynamic>)>[
        (m) => m['muscle_bundle_ref']['revision'] = 'other-muscle.2',
        (m) => m['muscle_bundle_ref']['sha256'] = 'a' * 64,
      ]) {
        expect(
          () => _read(withPublicManifest(files, edit)),
          _refused('Manifest muscle bundle reference mismatch'),
        );
      }
      // The catalog and manifest agree, but not with the muscle file bytes.
      expect(
        () => _read(
          _edited(
            (f) => f.catalog['muscle_bundle_ref']['sha256'] = 'a' * 64,
            repin: false,
          ),
        ),
        _refused('Manifest muscle bundle reference mismatch'),
      );
      // The catalog and manifest agree, but not with the muscle file's
      // revision or namespace.
      for (final edit in <void Function(PublicCatalogFixture)>[
        (f) => f.catalog['muscle_bundle_ref']['revision'] = 'other-muscle.2',
        (f) => f.muscles['namespace'] = 'other.namespace',
      ]) {
        expect(
          () => _read(_edited(edit)),
          _refused('Manifest muscle bundle reference mismatch'),
        );
      }
    });

    test('the scope registry reference binds the registry digest', () {
      for (final edit in <void Function(Map<String, dynamic>)>[
        (m) => m['scope_registry_ref']['revision'] = 'other-scopes.2',
        (m) => m['scope_registry_ref']['sha256'] = 'a' * 64,
      ]) {
        expect(
          () => _read(withPublicManifest(files, edit)),
          _refused('Manifest scope registry reference mismatch'),
        );
      }
      // The muscle file and manifest agree, but not with the registry.
      expect(
        () => _read(
          _edited((f) => f.muscles['scope_registry_ref']['sha256'] = 'a' * 64),
        ),
        _refused('Manifest scope registry reference mismatch'),
      );
      // The manifest and muscle file agree on a revision the registry does
      // not have (its digest still matches).
      expect(
        () => _read(
          _edited(
            (f) =>
                f.muscles['scope_registry_ref']['revision'] = 'other-scopes.2',
          ),
        ),
        _refused('Manifest scope registry reference mismatch'),
      );
    });

    test('browse binds the catalog bytes and the source catalog', () {
      expect(
        () => _read(
          _edited(
            (f) => f.browse['projection_sha256'] = 'a' * 64,
            repin: false,
          ),
        ),
        _refused('Browse catalog binding mismatch'),
      );
      expect(
        () => _read(_edited((f) => f.browse['catalog_revision'] = 'other.2')),
        _refused('Browse catalog binding mismatch'),
      );
      expect(
        () => _read(
          withPublicManifest(
            files,
            (m) => m['source_artifacts']['catalog_sha256'] = 'a' * 64,
          ),
        ),
        _refused('Browse source binding mismatch'),
      );
    });

    test('every count and editorial total equals the files', () {
      final manifest = _json(files['manifest.json']!);
      for (final key in (manifest['counts'] as Map).keys) {
        expect(
          () => _read(withPublicManifest(files, (m) => m['counts'][key] += 1)),
          _refused('Manifest count mismatch: $key'),
        );
      }
      for (final key in publicBundleEditorialKeys) {
        expect(
          () => _read(
            withPublicManifest(
              files,
              (m) => m['editorial_status'][key]['unreviewed'] += 1,
            ),
          ),
          _refused('Manifest editorial status mismatch: $key'),
        );
      }
    });

    test('the browse file is checked against its closed schema', () {
      expect(
        () => _read(
          _edited(
            (f) =>
                (f.browse['groups'] as List).first['names']['en'] = 'x' * 201,
          ),
        ),
        _refused('Browse violates its schema'),
      );
    });

    test('a browse file that does not load fails the bundle', () {
      expect(
        () =>
            _read(_edited((f) => (f.browse['variants'] as List).removeLast())),
        _refused('Bundle browse did not load'),
      );
    });

    test('a catalog that is not the public format is refused', () {
      expect(
        () => _read(
          _edited((f) => f.catalog['format'] = 'alkion-exercise-catalog'),
        ),
        _refused('Bundle catalog is not public'),
      );
    });
  });

  group('reachable rows and vocabulary', () {
    test('refuses a claim that no relationship cites', () {
      expect(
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
        _refused('Claims not referenced by any relationship'),
      );
    });

    test('refuses a source that no claim cites', () {
      expect(
        () => _read(
          _edited(
            (f) => (f.muscles['sources'] as List).add(
              _copyRow(f.muscles['sources'], 'source-anatomy', 'source-orphan'),
            ),
          ),
        ),
        _refused('Sources not referenced by any claim'),
      );
    });

    test('refuses a scope revision that no profile uses', () {
      for (final copy in <Map<String, dynamic> Function(PublicCatalogFixture)>[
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
      ]) {
        expect(
          () => _read(
            _edited((f) {
              (f.scopes['scopes'] as List).add(copy(f));
              f.rebind();
            }),
          ),
          _refused('Scopes not referenced by any profile'),
        );
      }
    });

    test('refuses vocabulary that nothing uses or names', () {
      for (final (edit, message)
          in <(void Function(PublicCatalogFixture), String)>[
            (
              (f) => (f.catalog['equipment_kinds'] as List).add('kettlebell'),
              'Unused equipment kind: kettlebell',
            ),
            (
              (f) => (f.catalog['facet_vocabulary']['grip'] as List).add(
                'pronated',
              ),
              'Unused facet value: grip=pronated',
            ),
            (
              (f) => f.catalog['facet_vocabulary']['stance'] = ['sumo'],
              'Unused facet value: stance=sumo',
            ),
          ]) {
        expect(() => _read(_edited(edit)), _refused(message));
      }
    });

    test('vocabulary that only a selector names is used', () {
      const collectionId = '0c0c0c0c-0c0c-4c0c-8c0c-0c0c0c0c0c0c';
      final bundle = _read(
        _edited((f) {
          (f.catalog['equipment_kinds'] as List).add('kettlebell');
          (f.catalog['facet_vocabulary']['grip'] as List).add('pronated');
          (f.catalog['collections'] as List).add({
            'id': collectionId,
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
      ).bundle;
      expect(bundle.collections, contains(collectionId));
      expect(bundle.equipmentKinds, contains('kettlebell'));
      expect(bundle.facetVocabulary['grip'], contains('pronated'));
    });

    // Each selector group and each label table counts as use on its own.
    Map<String, dynamic> label(Map<String, dynamic> f, String id, Map sel) => {
      'id': id,
      'locale': 'en',
      'text': id,
      'target': {'kind': 'family', 'id': (f['families'] as List).first['id']},
      'selector': sel,
    };

    test('a facet value named only by a positive selector group is used', () {
      const collectionId = '0d0d0d0d-0d0d-4d0d-8d0d-0d0d0d0d0d0d';
      final bundle = _read(
        _edited((f) {
          (f.catalog['facet_vocabulary']['grip'] as List).add('pronated');
          (f.catalog['collections'] as List).add({
            'id': collectionId,
            'key': 'synthetic_positive_facets',
            'names': {'en': 'Synthetic facets', 'it': 'Facette sintetiche'},
            'selector': {
              'facets': {
                'grip': ['neutral', 'pronated'],
              },
            },
          });
        }),
      ).bundle;
      expect(bundle.facetVocabulary['grip'], contains('pronated'));
    });

    test('vocabulary named only by a scoped term is used', () {
      final bundle = _read(
        _edited((f) {
          (f.catalog['equipment_kinds'] as List).add('kettlebell');
          (f.catalog['scoped_terms'] as List).add(
            label(f.catalog, 'synthetic-scoped-vocabulary', {
              'equipment_kinds': ['dumbbell', 'kettlebell'],
            }),
          );
        }),
      ).bundle;
      expect(bundle.equipmentKinds, contains('kettlebell'));
    });

    test('vocabulary named only by an abbreviation is used', () {
      final bundle = _read(
        _edited((f) {
          (f.catalog['equipment_kinds'] as List).add('kettlebell');
          (f.catalog['abbreviations'] as List).add(
            label(f.catalog, 'synthetic-abbreviation-vocabulary', {
              'equipment_kinds': ['dumbbell', 'kettlebell'],
            }),
          );
        }),
      ).bundle;
      expect(bundle.equipmentKinds, contains('kettlebell'));
    });
  });
}
