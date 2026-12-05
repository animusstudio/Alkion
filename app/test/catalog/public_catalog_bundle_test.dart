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
}
