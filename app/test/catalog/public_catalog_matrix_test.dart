// Synthetic bundle matrix (plan "Ship the public catalog in every build",
// A-T3) through the end-to-end entry point `readPublicCatalogBundle`: valid,
// malformed, newer or other versions, digest mismatches, forbidden keys and
// lineage mismatches. Each negative case is sealed so that only the check it
// names can refuse it; public_catalog_bundle_test.dart owns the manifest and
// file-set cases this file does not repeat.
import 'dart:convert';

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/catalog/catalog_public_bundle.dart';
import 'package:alkion/catalog/muscle_schema.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import 'public_catalog_bundle_fixture.dart';
import 'public_catalog_fixture.dart';

typedef _Edit = void Function(PublicCatalogFixture f);

String _sha(List<int> bytes) => sha256.convert(bytes).toString();

Map<String, dynamic> _json(List<int> bytes) =>
    jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;

Matcher _refused(String message) => throwsA(
  isA<CatalogFormatException>().having((e) => e.message, 'message', message),
);

VerifiedPublicCatalog _read(
  Map<String, List<int>> files, {
  PublicCatalogApproval? expected,
}) => readPublicCatalogBundle(files, expectedApproval: expected);

const _dataPaths = [
  'browse.json',
  'catalog.json',
  'muscle-scopes.json',
  'muscles.json',
];

/// The embedded closed schema each data file must satisfy.
final _schemas = {
  'browse.json': publicBrowseSchema,
  'catalog.json': publicCatalogSchema,
  'muscle-scopes.json': publicScopeRegistrySchema,
  'muscles.json': publicMuscleSchema,
};

/// A bundle sealed after [edit]: every derived digest and binding is
/// recomputed ([PublicCatalogFixture.rebind]: profile, assessment and scope
/// references, the muscle file's bindings, the catalog's muscle reference and
/// the browse projection), then the manifest (file digests, export digest,
/// counts) is built from the files. Execution digests are not recomputed.
Map<String, List<int>> _sealed(
  _Edit edit, {
  Map<String, List<int>> extra = const {},
}) {
  final f = PublicCatalogFixture();
  edit(f);
  f.rebind();
  return publicBundleFiles(f, extra: extra);
}

/// A bundle in which [edit] runs after the fixture is bound and only the
/// reference chain is re-pinned: the muscle file's scope registry digest
/// ([registry]), the catalog's muscle reference ([muscle]) and the browse
/// projection ([browse]). Profile, assessment and scope digests keep their
/// bound values, so a lineage edit stays visible.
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

/// Asserts that, of the data files in [files], exactly [path] fails its
/// closed schema: the refusal can only come from that schema.
void _expectOnlySchemaFails(Map<String, List<int>> files, String path) {
  for (final p in _dataPaths) {
    expect(
      _schemas[p]!.accepts(_json(files[p]!)),
      p != path,
      reason: 'schema of $p',
    );
  }
}

/// The variant [key]'s profile, assessment and first relationship.
Map<String, dynamic> _profile(PublicCatalogFixture f, String key) =>
    (f.muscles['profiles'] as List).firstWhere(
          (p) => p['variant_id'] == f.variantId(key),
        )
        as Map<String, dynamic>;

Map<String, dynamic> _assessment(PublicCatalogFixture f, String key) =>
    (f.muscles['assessments'] as List).firstWhere(
          (a) => a['variant_id'] == f.variantId(key),
        )
        as Map<String, dynamic>;

Map<String, dynamic> _relationship(PublicCatalogFixture f) =>
    (_profile(f, 'neutral_curl')['relationships'] as List).first
        as Map<String, dynamic>;

Map<String, dynamic> _claim(PublicCatalogFixture f, String id) =>
    (f.muscles['claims'] as List).firstWhere((c) => c['id'] == id)
        as Map<String, dynamic>;

Map<String, dynamic> _scope(PublicCatalogFixture f, String id) =>
    (f.scopes['scopes'] as List).firstWhere((s) => s['id'] == id)
        as Map<String, dynamic>;

Map<String, dynamic> _variant(PublicCatalogFixture f, String key) =>
    (f.catalog['variants'] as List).firstWhere((v) => v['key'] == key)
        as Map<String, dynamic>;

/// One canonical byte change per data file: a revision value's last digit.
/// The result is still canonical JSON of the same shape.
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

/// [bytes] with one byte of a text file changed: the first `S` becomes `T`
/// (notices) or the first schema `:1"` becomes `:2"` (schema copies), and
/// [_oneByte] for data files.
List<int> _oneByteChange(String path, List<int> bytes) {
  final text = utf8.decode(bytes);
  final (from, to) =
      _oneByte[path] ??
      (path.startsWith('schemas/') ? (':1"', ':2"') : ('S', 'T'));
  expect(text.contains(from), isTrue, reason: '$path has $from');
  final changed = utf8.encode(text.replaceFirst(from, to));
  expect(changed.length, bytes.length, reason: path);
  var differing = 0;
  for (var i = 0; i < bytes.length; i++) {
    if (bytes[i] != changed[i]) differing++;
  }
  expect(differing, 1, reason: path);
  return changed;
}

void main() {
  late Map<String, List<int>> files;
  setUp(() => files = publicBundleFiles(PublicCatalogFixture()));

  group('valid', () {
    for (final (name, extra) in [
      ('data files only', const <String, List<int>>{}),
      (
        'with notices and schema copies',
        {...publicBundleNotices(), ...publicBundleSchemaCopies()},
      ),
    ]) {
      test('the bundle ($name) loads with the manifest counts', () {
        final bundleFiles = publicBundleFiles(
          PublicCatalogFixture(),
          extra: extra,
        );
        final manifest = _json(bundleFiles['manifest.json']!);
        final counts = (manifest['counts'] as Map).cast<String, int>();
        final read = _read(
          bundleFiles,
          expected: publicBundleApproval(bundleFiles),
        );
        final b = read.bundle;
        expect(b.isPublic, isTrue);
        expect(b.catalogRevision, manifest['catalog_revision']);
        expect(b.searchRevision, manifest['search_revision']);
        expect(b.digest, _sha(bundleFiles['catalog.json']!));
        expect(b.families.length, counts['families']);
        expect(b.variants.length, counts['variants']);
        expect(b.collections.length, counts['collections']);
        expect(b.measurementProfiles.length, counts['measurement_profiles']);
        expect(b.browse, isNotNull);
        expect(b.browse!.groups.length, counts['browse_groups']);
        expect(b.browse!.variants.length, counts['variants']);
        expect(b.browse!.classificationRevision, isNotEmpty);
        expect(
          b.browse!.classificationRevision,
          manifest['browse_classification_revision'],
        );
        // Every variant has a muscle profile, bound to it.
        expect(b.muscleProfiles.length, counts['profiles']);
        for (final v in b.variants.values) {
          final p = b.muscleProfileFor(v.id);
          expect(p, isNotNull, reason: v.id);
          expect(p!.profile['variant_id'], v.id);
          expect(p.profile['variant_revision'], v.revision);
        }
        final profiles = b.muscleProfiles.values;
        expect(
          profiles.fold(0, (n, p) => n + p.relationships.length),
          counts['relationships'],
        );
        // Every profile carries the one shared anatomy and semantic map.
        for (final p in profiles) {
          expect(p.anatomy.length, counts['muscle_anatomy_nodes']);
          expect(p.mappings.length, counts['semantic_mappings']);
        }
        expect({
          for (final p in profiles) p.scopeDefinition!['id'],
        }, hasLength(counts['scopes']));
        // Profiles pin only the claims and sources they cite, and the reader
        // refuses unreached rows, so together they pin every counted row.
        final pins = [for (final p in profiles) p.toJson()];
        expect(
          {
            for (final pin in pins)
              for (final c in pin['claims'] as List) c['id'],
          }.length,
          counts['claims'],
        );
        expect(
          {
            for (final pin in pins)
              for (final s in pin['sources'] as List) s['id'],
          }.length,
          counts['sources'],
        );
      });
    }

    test('the sealing helpers keep a neutral edit loadable', () {
      // A scope row edit moves the scope, profile, assessment, registry,
      // muscle and browse digests: all are re-sealed.
      expect(
        _read(
          _sealed(
            (f) => _scope(f, 'synthetic-curl-scope')['declared_on'] =
                '2026-11-24T00:00:00Z',
          ),
        ).bundle.variants,
        isNotEmpty,
      );
      // A source title moves the muscle and browse digests only.
      expect(
        _read(
          _repinned(
            (f) => (f.muscles['sources'] as List).first['title'] =
                'Synthetic retitled reference',
          ),
        ).bundle.variants,
        isNotEmpty,
      );
    });
  });

  group('malformed', () {
    // Each is listed in the manifest with its true digest, so only decoding
    // can refuse it.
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

    test('a data file that is not UTF-8 JSON is refused', () {
      for (final path in _dataPaths) {
        for (final (kind, change) in [
          ('invalid UTF-8', invalidUtf8),
          ('encoded surrogate', surrogateUtf8),
          ('truncated', truncated),
          ('unclosed', unclosed),
        ]) {
          expect(
            () => _read(withPublicFile(files, path, change(files[path]!))),
            _refused('Invalid JSON: $path'),
            reason: '$path: $kind',
          );
        }
      }
    });

    test('a data file whose top level is an array is refused', () {
      for (final path in _dataPaths) {
        expect(
          () => _read(withPublicFile(files, path, array(files[path]!))),
          _refused('Expected JSON object: $path'),
          reason: path,
        );
      }
    });

    test('a non-object row in a data file is refused', () {
      for (final (path, edit, message) in <(String, _Edit, String)>[
        (
          'catalog.json',
          (f) => (f.catalog['variants'] as List)[0] = 'variant',
          'Expected object: variant',
        ),
        (
          'catalog.json',
          (f) => (f.catalog['aliases'] as List)[0] = 1,
          'Invalid public schema: #',
        ),
        (
          'muscles.json',
          (f) => (f.muscles['claims'] as List)[0] = <dynamic>[],
          'Invalid public schema: #',
        ),
        (
          'muscles.json',
          (f) => (f.muscles['anatomy']['nodes'] as List)[0] = null,
          'Invalid public schema: #',
        ),
        (
          'muscle-scopes.json',
          (f) => (f.scopes['scopes'] as List)[0] = 'scope',
          'Invalid public schema: #',
        ),
        (
          'browse.json',
          (f) => (f.browse['groups'] as List)[0] = <dynamic>[],
          'Browse violates its schema',
        ),
        (
          'browse.json',
          (f) => (f.browse['variants'] as List)[0] = true,
          'Browse violates its schema',
        ),
      ]) {
        final bundle = _repinned(edit);
        expect(() => _read(bundle), _refused(message), reason: path);
      }
    });

    test('a manifest that is not a UTF-8 JSON object is refused', () {
      final bytes = files['manifest.json']!;
      for (final (kind, change, message) in [
        ('invalid UTF-8', invalidUtf8, 'Invalid JSON: manifest.json'),
        ('encoded surrogate', surrogateUtf8, 'Invalid JSON: manifest.json'),
        ('truncated', truncated, 'Invalid JSON: manifest.json'),
        ('unclosed', unclosed, 'Invalid JSON: manifest.json'),
        ('array', array, 'Expected JSON object: manifest.json'),
      ]) {
        expect(
          () => _read({...files, 'manifest.json': change(bytes)}),
          _refused(message),
          reason: kind,
        );
      }
    });

    test('a non-object row in the manifest is refused', () {
      for (final edit in <void Function(Map<String, dynamic>)>[
        (m) => (m['files'] as List)[0] = 'browse.json',
        (m) => (m['files'] as List)[0] = <dynamic>[],
        (m) => m['counts'] = <dynamic>[],
        (m) => m['editorial_status']['families'] = 1,
        (m) => m['source_artifacts'] = null,
        (m) => m['muscle_bundle_ref'] = 'muscles.json',
      ]) {
        expect(
          () => _read(withPublicManifest(files, edit)),
          _refused('Manifest violates its schema'),
        );
      }
    });
  });

  group('newer or other version', () {
    test('the manifest refuses more version spellings', () {
      final text = utf8.decode(files['manifest.json']!);
      expect(text, contains('"schema_version":1,'));
      // Raw: the canonical encoder never writes a float.
      for (final version in ['1.0', '2', '0', '-1', 'null', '[1]']) {
        expect(
          () => _read({
            ...files,
            'manifest.json': utf8.encode(
              text.replaceFirst(
                '"schema_version":1,',
                '"schema_version":$version,',
              ),
            ),
          }),
          _refused('Unsupported manifest format/version'),
          reason: version,
        );
      }
      for (final edit in <void Function(Map<String, dynamic>)>[
        (m) => m.remove('format'),
        (m) => m['format'] = null,
        (m) => m['format'] = 'ALKION-PUBLIC-CATALOG-MANIFEST',
        (m) => m['format'] = 'alkion-public-catalog-manifest/2',
        (m) => m
          ..['format'] = 'alkion-public-catalog-manifest-next'
          ..['schema_version'] = 2,
      ]) {
        expect(
          () => _read(withPublicManifest(files, edit)),
          _refused('Unsupported manifest format/version'),
        );
      }
    });

    test('a catalog file of another format or version is refused', () {
      for (final edit in <_Edit>[
        (f) => f.catalog['schema_version'] = 2,
        (f) => f.catalog['schema_version'] = 0,
        (f) => f.catalog['schema_version'] = '1',
        (f) => f.catalog.remove('schema_version'),
        (f) => f.catalog['format'] = 'alkion-exercise-catalog',
        (f) => f.catalog
          ..['format'] = 'alkion-exercise-catalog'
          ..['schema_version'] = 2,
        (f) => f.catalog['format'] = 'alkion-public-exercise-catalog-next',
      ]) {
        expect(
          () => _read(_repinned(edit)),
          _refused('Bundle catalog is not public'),
        );
      }
    });

    test('a muscle file of another format or version is refused', () {
      for (final edit in <_Edit>[
        (f) => f.muscles['schema_version'] = 2,
        (f) => f.muscles['format'] = 'alkion-muscle-assessment-bundle',
        (f) => f.muscles
          ..['format'] = 'alkion-muscle-assessment-bundle'
          ..['schema_version'] = 2,
        (f) => f.muscles['format'] = 'alkion-public-muscle-bundle-next',
      ]) {
        final bundle = _repinned(edit);
        _expectOnlySchemaFails(bundle, 'muscles.json');
        expect(() => _read(bundle), _refused('Invalid public schema: #'));
      }
    });

    test('a scope registry of another format or version is refused', () {
      for (final edit in <_Edit>[
        (f) => f.scopes['format'] = 'alkion-muscle-scope-registry',
        (f) => f.scopes['schema_version'] = 2,
        (f) => f.scopes
          ..['format'] = 'alkion-muscle-scope-registry'
          ..['schema_version'] = 2,
      ]) {
        final bundle = _repinned(edit);
        _expectOnlySchemaFails(bundle, 'muscle-scopes.json');
        expect(() => _read(bundle), _refused('Invalid public schema: #'));
      }
    });

    test('a browse file of another format or version is refused', () {
      for (final edit in <_Edit>[
        (f) => f.browse['schema_version'] = 2,
        (f) => f.browse['schema_version'] = 0,
        (f) => f.browse['format'] = 'alkion-catalog-browse-next',
        (f) => f.browse['format'] = 'alkion-public-catalog-browse',
      ]) {
        final bundle = _repinned(edit);
        _expectOnlySchemaFails(bundle, 'browse.json');
        expect(() => _read(bundle), _refused('Browse violates its schema'));
      }
    });
  });

  group('digest', () {
    late Map<String, List<int>> full;
    setUp(
      () => full = publicBundleFiles(
        PublicCatalogFixture(),
        extra: {...publicBundleNotices(), ...publicBundleSchemaCopies()},
      ),
    );
    List<String> listed() => [
      for (final e in _json(full['manifest.json']!)['files'] as List)
        e['path'] as String,
    ];

    test('one canonical byte changed in any listed file fails its digest', () {
      expect(listed(), hasLength(_dataPaths.length + 8));
      for (final path in listed()) {
        final changed = _oneByteChange(path, full[path]!);
        if (_dataPaths.contains(path)) {
          // Still canonical: only the digest can see the change.
          expect(publicCanonicalBytes(_json(changed)), changed, reason: path);
        }
        expect(
          () => _read({...full, path: changed}),
          _refused('File digest mismatch: $path'),
        );
      }
    });

    test('a raw first or last byte flip in any listed file fails', () {
      for (final path in listed()) {
        for (final at in [0, full[path]!.length - 1]) {
          final changed = [...full[path]!]..[at] ^= 0x20;
          expect(
            () => _read({...full, path: changed}),
            _refused('File digest mismatch: $path'),
            reason: '$path @ $at',
          );
        }
      }
    });

    test('a re-listed file digest without a new export digest fails', () {
      for (final path in listed()) {
        final changed = _oneByteChange(path, full[path]!);
        final bundle = withPublicManifest({...full, path: changed}, (m) {
          for (final e in m['files'] as List) {
            if (e['path'] == path) e['sha256'] = _sha(changed);
          }
        });
        expect(
          () => _read(bundle),
          _refused('Export digest mismatch'),
          reason: path,
        );
      }
    });

    test('a fully re-sealed one-byte change fails the approval pair', () {
      final approval = publicBundleApproval(full);
      for (final path in listed()) {
        final bundle = withPublicFile(
          full,
          path,
          _oneByteChange(path, full[path]!),
        );
        expect(
          () => _read(bundle, expected: approval),
          _refused('Approval pair mismatch'),
          reason: path,
        );
      }
    });
  });

  group('forbidden keys', () {
    // Spec C1 known drops, each at its natural location and fully re-sealed,
    // so only the closed schema of the file can refuse it.
    final cases = <(String, String, _Edit)>[
      // catalog.json
      (
        'catalog.json',
        'legacy_muscle_profiles',
        (f) => f.catalog['legacy_muscle_profiles'] = <dynamic>[],
      ),
      (
        'catalog.json',
        'source_refs',
        (f) => _variant(f, 'neutral_curl')['source_refs'] = <dynamic>[],
      ),
      (
        'catalog.json',
        'source_refs',
        (f) => f.catalog['source_refs'] = <dynamic>[],
      ),
      (
        'catalog.json',
        'evidence',
        (f) => _variant(f, 'neutral_curl')['evidence'] = <dynamic>[],
      ),
      (
        'catalog.json',
        'review_status',
        (f) => _variant(f, 'neutral_curl')['review_status'] = 'reviewed',
      ),
      // muscles.json: top level
      for (final key in [
        'actors',
        'search_log',
        'legacy_evidence',
        'legacy_source_refs',
        'profile_history',
      ])
        ('muscles.json', key, (f) => f.muscles[key] = <dynamic>[]),
      // claim
      for (final (key, value) in [
        ('locator', 'Synthetic section 2'),
        ('establishes', 'Synthetic primary role'),
        ('setup_comparison', 'Synthetic exact setup'),
        ('url', 'https://reference.example/claim'),
      ])
        (
          'muscles.json',
          key,
          (f) => _claim(f, 'claim-neutral-curl-direct-a')[key] = value,
        ),
      // relationship
      for (final (key, value) in <(String, Object)>[
        ('rationale', 'Synthetic rationale.'),
        ('reasoning_chain', <dynamic>[]),
        ('confidence_criteria', <String, dynamic>{}),
        ('phase', 'concentric'),
      ])
        ('muscles.json', key, (f) => _relationship(f)[key] = value),
      // profile
      for (final (key, value) in <(String, Object)>[
        ('coverage_note', 'Synthetic note.'),
        ('human_review', {'status': 'pending'}),
        ('change_rationale', 'Synthetic change.'),
      ])
        ('muscles.json', key, (f) => _profile(f, 'neutral_curl')[key] = value),
      // assessment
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
          (f) => _assessment(f, 'neutral_curl')[key] = value,
        ),
      // anatomy node and semantic mapping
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
      // muscle-scopes.json
      (
        'muscle-scopes.json',
        'declared_by',
        (f) => _scope(f, 'synthetic-curl-scope')['declared_by'] =
            'synthetic-agent',
      ),
    ];

    test('the matrix covers every listed drop', () {
      expect(cases, hasLength(34));
    });

    for (final (i, (path, key, edit)) in cases.indexed) {
      test('$path refuses $key (#$i)', () {
        final bundle = _sealed(edit);
        expect(
          utf8.decode(bundle[path]!),
          contains('"$key":'),
          reason: 'the key is in the sealed file',
        );
        _expectOnlySchemaFails(bundle, path);
        expect(() => _read(bundle), _refused('Invalid public schema: #'));
      });
    }
  });

  group('lineage', () {
    test('catalog revision differs between catalog and muscle binding', () {
      final bundle = _repinned(
        (f) => f.muscles['catalog_binding']['catalog_revision'] =
            'synthetic-public-catalog.2',
      );
      expect(
        () => _read(bundle),
        _refused('Manifest execution digest mismatch'),
      );
    });

    test('an execution digest the catalog does not hash to is refused', () {
      // Muscle file and manifest agree on a digest the catalog does not
      // yield.
      expect(
        () => _read(
          _repinned(
            (f) => f.muscles['catalog_binding']['execution_catalog_sha256'] =
                catalogExecutionCatalogHash({
                  ...f.catalog,
                  'variants': (f.catalog['variants'] as List).sublist(1),
                }),
          ),
        ),
        _refused('Manifest execution digest mismatch'),
      );
      // The catalog's measurement meaning changed after the muscle file was
      // bound to it.
      expect(
        () => _read(
          _repinned(
            (f) => (f.catalog['measurement_profiles'] as List).first['notes'] =
                'Synthetic changed note.',
          ),
        ),
        _refused('Manifest execution digest mismatch'),
      );
    });

    test('a profile bound to another variant revision or execution', () {
      for (final edit in <_Edit>[
        (f) {
          _profile(f, 'neutral_curl')['variant_revision'] = 2;
          _assessment(f, 'neutral_curl')['variant_revision'] = 2;
        },
        (f) {
          _profile(f, 'neutral_curl')['execution_sha256'] = 'f' * 64;
          _assessment(f, 'neutral_curl')['execution_sha256'] = 'f' * 64;
        },
        (f) {
          final other = _profile(f, 'preacher_neutral_curl');
          _profile(f, 'neutral_curl')['execution_sha256'] =
              other['execution_sha256'];
          _assessment(f, 'neutral_curl')['execution_sha256'] =
              other['execution_sha256'];
        },
      ]) {
        final bundle = _sealed(edit);
        _expectOnlySchemaFails(bundle, '');
        expect(() => _read(bundle), _refused('Invalid assessment binding'));
      }
    });

    test('a claim bound to another variant revision or execution', () {
      for (final edit in <_Edit>[
        (f) => _claim(f, 'claim-neutral-curl-direct-a')['variant_revision'] = 2,
        (f) => _claim(f, 'claim-standing-press-mechanics')['execution_sha256'] =
            'f' * 64,
      ]) {
        expect(
          () => _read(_sealed(edit)),
          _refused('Evidence execution mismatch'),
        );
      }
    });

    test('the scope registry digest in the muscle file is stale', () {
      for (final edit in <_Edit>[
        (f) => _scope(f, 'synthetic-curl-scope')['declared_on'] =
            '2026-11-24T00:00:00Z',
        (f) => f.scopes['revision'] = 'synthetic-public-scopes.2',
      ]) {
        expect(
          () => _read(_repinned(edit, registry: false)),
          _refused('Manifest scope registry reference mismatch'),
        );
      }
    });

    test('a profile scope digest the scope row does not hash to', () {
      // The registry reference is re-pinned; the profile and assessment
      // scope references are not.
      expect(
        () => _read(
          _repinned(
            (f) => _scope(f, 'synthetic-curl-scope')['declared_on'] =
                '2026-11-24T00:00:00Z',
          ),
        ),
        _refused('Untrusted profile scope'),
      );
    });

    test('scope execution bindings must cover each profile', () {
      // neutral_curl's binding is dropped from its scope.
      expect(
        () => _read(
          _sealed((f) {
            final id = f.variantId('neutral_curl');
            (_scope(f, 'synthetic-curl-scope')['execution_bindings'] as List)
                .removeWhere((b) => b['variant_id'] == id);
          }),
        ),
        _refused('Untrusted profile scope'),
      );
      // A binding that names its variant but not its execution.
      expect(
        () => _read(
          _sealed((f) {
            final id = f.variantId('neutral_curl');
            for (final b
                in _scope(f, 'synthetic-curl-scope')['execution_bindings']
                    as List) {
              if (b['variant_id'] == id) b['execution_sha256'] = 'f' * 64;
            }
          }),
        ),
        _refused('Invalid trusted scope'),
      );
    });

    test('the catalog muscle reference is stale after a muscle edit', () {
      expect(
        () => _read(
          _repinned(
            (f) => (f.muscles['sources'] as List).first['title'] =
                'Synthetic retitled reference',
            muscle: false,
          ),
        ),
        _refused('Manifest muscle bundle reference mismatch'),
      );
    });

    test('the browse projection is stale after a catalog edit', () {
      expect(
        () => _read(
          _repinned(
            (f) => (f.catalog['families'] as List).first['names']['en'] =
                'Synthetic renamed family',
            browse: false,
          ),
        ),
        _refused('Browse catalog binding mismatch'),
      );
      // A browse row for a variant revision the catalog does not hold.
      expect(
        () => _read(
          _repinned(
            (f) => (f.browse['variants'] as List).first['variant_revision'] = 2,
          ),
        ),
        _refused('Bundle browse did not load'),
      );
    });
  });

  group('muscle pin', () {
    test('a shared part digest that is not lowercase hex is refused', () {
      final f = PublicCatalogFixture();
      final p = f.load().muscleProfileFor(f.variantId('neutral_curl'))!;
      final shared = {
        for (final key in catalogMuscleSharedParts)
          key: jsonDecode(jsonEncode(p.sharedPart(key))),
      };
      for (final digest in ['F' * 64, 'f' * 63, 'f' * 65, 'g' * 64, '']) {
        final pin = jsonDecode(jsonEncode(p.toJson())) as Map<String, dynamic>;
        pin['sharedParts']['anatomy'] = digest;
        // Refused by the pattern check, before any part is hashed.
        expect(
          () => validateCatalogMusclePin(pin),
          _refused('Invalid muscle pin'),
          reason: digest,
        );
        expect(
          () => CatalogMuscleProfile.fromPin(pin, shared),
          _refused('Invalid muscle pin'),
          reason: digest,
        );
      }
    });
  });
}
