import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/catalog/catalog_development.dart';
import 'muscle_fixture.dart';

Map<String, dynamic> _profile(SyntheticMuscleCatalog f) =>
    (f.bundle['profiles'] as List).first as Map<String, dynamic>;
Map<String, dynamic> _relationship(SyntheticMuscleCatalog f) =>
    (_profile(f)['relationships'] as List).first as Map<String, dynamic>;
Map<String, dynamic> _claim(SyntheticMuscleCatalog f, [int i = 0]) =>
    (f.bundle['claims'] as List)[i] as Map<String, dynamic>;

/// A second exact-setup claim from another publisher backs the relationship.
SyntheticMuscleCatalog _highConfidenceFixture() {
  final f = SyntheticMuscleCatalog();
  (f.bundle['sources'] as List).add({
    ...((f.bundle['sources'] as List).single as Map),
    'id': 'synthetic_source_two',
    'publisher_id': 'synthetic_publisher_two',
    'url': 'https://second-publisher.example/execution',
  });
  (f.bundle['claims'] as List).add({
    ..._claim(f),
    'id': 'synthetic_claim_two',
    'source_id': 'synthetic_source_two',
  });
  _relationship(f)
    ..['confidence'] = 'high'
    ..['claim_ids'] = ['synthetic_claim', 'synthetic_claim_two'];
  f.rebind();
  return f;
}

/// Mechanics plus anatomy-action evidence instead of one direct claim.
SyntheticMuscleCatalog _inferredFixture() {
  final f = SyntheticMuscleCatalog();
  _relationship(f)['evidence_basis'] = 'biomechanical_inference';
  final c = _claim(f)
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
  _relationship(f)['claim_ids'] = [
    'synthetic_claim',
    'synthetic_anatomy_claim',
  ];
  f.rebind();
  return f;
}

void _refused(
  List<void Function(SyntheticMuscleCatalog)> changes, {
  SyntheticMuscleCatalog Function() fixture = SyntheticMuscleCatalog.new,
  bool rebind = true,
}) {
  for (final (i, change) in changes.indexed) {
    final f = fixture();
    change(f);
    rebind ? f.rebind() : f.refreshPointer();
    expect(f.load, throwsA(isA<CatalogFormatException>()), reason: '#$i');
  }
}

void main() {
  test('public reader admits new unknown executions as pending', () {
    final f = SyntheticMuscleCatalog();
    final original = f.load();
    f.addUnknownExecution();
    final b = f.load();
    expect(b.isPublic, isTrue);
    expect(b.variants.length, 2);
    expect(
      b.variants[SyntheticMuscleCatalog.variantId]!.id,
      original.variants[SyntheticMuscleCatalog.variantId]!.id,
    );
    final added = b.variants[SyntheticMuscleCatalog.addedVariantId]!;
    expect(added.muscleCoverage, 'unknown');
    expect(added.muscleRelationships, isEmpty);
    final profile = b.muscleProfileFor(added.id)!;
    expect(profile.revision, 1);
    expect(profile.assessmentStatus, 'pending');
    expect(profile.isLegacy, isFalse);
    expect(profile.claims, isEmpty);
    expect(profile.sources, isEmpty);
    // The legacy format needs one muscle row per variant.
    expect(f.loadV1, throwsA(isA<CatalogFormatException>()));
  });

  test('public reader requires the referenced muscle bytes and scopes', () {
    final f = SyntheticMuscleCatalog();
    final b = f.load();
    final p = b.muscleProfileFor(SyntheticMuscleCatalog.variantId)!;
    expect(p.version, 3);
    expect(p.coverage, 'complete');
    expect(
      (p.scopeDefinition!['cells'] as List).single['id'],
      'synthetic_cell',
    );
    expect(p.assessmentStatus, 'assessed');
    expect(p.relationships.single.role, CatalogMuscleRole.primary);
    expect(p.mappings.single.regionIds, ['synthetic_arm_surface']);
    expect(p.anatomy['synthetic_elbow']!.names['en'], 'Synthetic elbow muscle');
    expect(p.measurementDefinition!['key'], 'load_reps');
    expect(p.sourceRevision, 'synthetic-muscles.2');
    expect(
      () => CatalogBundle.fromJsonString(jsonEncode(f.catalog)),
      throwsA(isA<CatalogFormatException>()),
    );
    // Trailing whitespace keeps the same JSON: only the byte digest refuses it.
    expect(
      () => CatalogBundle.fromBytes(
        f.catalogBytes,
        muscleBundleBytes: [...f.bundleBytes, 32],
        trustedScopeRegistryBytes: f.scopeBytes,
      ),
      throwsA(isA<CatalogFormatException>()),
    );
    final next = SyntheticMuscleCatalog(previous: f, role: 'secondary').load();
    expect(
      next.muscleProfileFor(SyntheticMuscleCatalog.variantId)!.revision,
      3,
    );
    expect(
      f.loadV1().muscleProfileFor(SyntheticMuscleCatalog.variantId)!.isLegacy,
      isTrue,
    );
  });

  test('snapshot freezing shares immutable subtrees only within its build', () {
    final shared = <String, dynamic>{
      'rows': [
        <String, dynamic>{'label': 'original'},
      ],
    };
    final input = <String, dynamic>{'scope': shared, 'anatomy': shared};
    final frozen = catalogFrozen(input) as Map<String, dynamic>;
    final other = catalogFrozen(input) as Map<String, dynamic>;
    expect(identical(frozen['scope'], frozen['anatomy']), isTrue);
    expect(identical(frozen['scope'], other['scope']), isFalse);
    (shared['rows'] as List).single['label'] = 'caller mutation';
    expect(frozen['scope']['rows'][0]['label'], 'original');
    expect(
      () => frozen['scope']['rows'][0]['label'] = 'mutation',
      throwsUnsupportedError,
    );
    expect(() => frozen['scope']['rows'].add({}), throwsUnsupportedError);
    final fixture = SyntheticMuscleCatalog()..addUnknownExecution();
    final bundle = fixture.load();
    final first = bundle.muscleProfileFor(SyntheticMuscleCatalog.variantId)!;
    final added = bundle.muscleProfileFor(
      SyntheticMuscleCatalog.addedVariantId,
    )!;
    // One load shares one frozen copy of each shared part.
    expect(
      identical(first.sharedPart('anatomy'), added.sharedPart('anatomy')),
      isTrue,
    );
    final second = fixture.load().muscleProfileFor(
      SyntheticMuscleCatalog.variantId,
    )!;
    final bytes = catalogCanonicalJson(inlineMuscleSnapshot(first));
    expect(identical(first.scopeDefinition, second.scopeDefinition), isFalse);
    expect(
      () => first.scopeDefinition!['cells'][0]['action'] = 'mutation',
      throwsUnsupportedError,
    );
    expect(
      () => first.sharedPart('anatomy')!['nodes'].clear(),
      throwsUnsupportedError,
    );
    expect(() => first.snapshot['claims'].clear(), throwsUnsupportedError);
    (fixture.scopes['scopes'] as List).first['cells'][0]['action'] =
        'caller mutation';
    expect(catalogCanonicalJson(inlineMuscleSnapshot(first)), bytes);
    expect(catalogCanonicalJson(inlineMuscleSnapshot(second)), bytes);
  });

  test('trusted scope revisions are independently addressed', () {
    final f = SyntheticMuscleCatalog();
    final old = (f.scopes['scopes'] as List).single;
    (f.scopes['scopes'] as List).add({...old, 'revision': 2});
    f.rebind();
    expect(
      f
          .load()
          .muscleProfileFor(SyntheticMuscleCatalog.variantId)!
          .scopeDefinition!['revision'],
      1,
    );
  });

  test('inference needs exact mechanics and a matching anatomy action', () {
    final p = _inferredFixture().load().muscleProfileFor(
      SyntheticMuscleCatalog.variantId,
    )!;
    expect(
      p.relationships.single.basis,
      CatalogMuscleEvidenceBasis.biomechanicalInference,
    );
    expect(
      [for (final c in p.claims) c['id']],
      ['synthetic_anatomy_claim', 'synthetic_claim'],
    );
    _refused(fixture: _inferredFixture, [
      (f) => _claim(f, 1)['action'] = 'different action',
      (f) => _claim(f)['action'] = 'different action',
      (f) => _relationship(f)['claim_ids'] = ['synthetic_anatomy_claim'],
      (f) => _claim(f)['claim_kind'] = 'execution_relationship',
    ]);
  });

  test('high confidence needs two publishers among current sources', () {
    expect(
      _highConfidenceFixture()
          .load()
          .muscleProfileFor(SyntheticMuscleCatalog.variantId)!
          .sources
          .length,
      2,
    );
    _refused(fixture: _highConfidenceFixture, [
      (f) => (f.bundle['sources'] as List).last['publisher_id'] =
          'synthetic_publisher',
      (f) => _relationship(f)['claim_ids'] = ['synthetic_claim'],
      (f) => (f.bundle['sources'] as List).last['publication_status'] =
          'retracted',
    ]);
  });

  test('supporting claims must support, be accessible and stay current', () {
    _refused([
      (f) => _claim(f)['support_status'] = 'contradicts',
      (f) => _claim(f)['support_status'] = 'unverified',
      (f) => _claim(f)['access_result'] = 'blocked',
      (f) => (f.bundle['sources'] as List).single['publication_status'] =
          'withdrawn',
      // A direct relationship needs an exact-setup claim for its cell action.
      (f) => _claim(f)['exact_setup_match'] = false,
      (f) => _claim(f)['action'] = 'unrelated action',
      (f) => _claim(f)['role'] = 'secondary',
    ]);
  });

  test('coverage and assessment status must agree', () {
    final partial = SyntheticMuscleCatalog();
    _profile(partial)['coverage'] = 'partial';
    partial.rebind();
    expect(
      partial
          .load()
          .muscleProfileFor(SyntheticMuscleCatalog.variantId)!
          .coverage,
      'partial',
    );
    _refused([
      (f) => (f.bundle['assessments'] as List).single['assessment_status'] =
          'pending',
      (f) => _profile(f)['coverage'] = 'unknown',
      (f) {
        _profile(f)['relationships'] = <dynamic>[];
        f.bundle['claims'] = <dynamic>[];
        f.bundle['sources'] = <dynamic>[];
      },
    ]);
  });

  test(
    'unknown versions, fields, dangling evidence, maps, scope and side fail closed',
    () {
      _refused([
        (f) => f.catalog['schema_version'] = 7,
        (f) => f.catalog['schema_version'] = 2,
        (f) => f.catalog['format'] = 'alkion-exercise-catalog',
        (f) => f.bundle['schema_version'] = 2,
        (f) => f.bundle['format'] = 'alkion-muscle-assessment-bundle',
        (f) => f.scopes['schema_version'] = 2,
        (f) => _profile(f)['side_scope'] = 'bilateral',
        (f) => f.bundle['unrecognized'] = true,
        (f) => _claim(f)['source_id'] = 'missing',
        (f) => _claim(f)['granularity'] = 'group',
        (f) =>
            (f.bundle['semantic_map']['mappings'] as List)
                .single['render_region_ids'] = [
              'missing',
            ],
        (f) => (f.bundle['anatomy']['nodes'] as List).single['parent_id'] =
            'synthetic_elbow',
        (f) => _relationship(f)['cell_id'] = 'missing',
        (f) => _relationship(f)['anatomy_node_id'] = 'missing',
        (f) => _claim(f)['variant_revision'] = 2,
        (f) => (f.scopes['scopes'] as List).single['anatomy_revision'] =
            'synthetic-anatomy.2',
        (f) => (f.scopes['scopes'] as List).single['cells'][0]['action'] =
            'undeclared action',
        (f) => (f.scopes['scopes'] as List).single['execution_bindings'] =
            <dynamic>[],
        (f) => _profile(f)['execution_sha256'] = 'f' * 64,
      ]);
      // Stale digests and bindings: only the catalog pointer is re-pinned.
      _refused(rebind: false, [
        (f) => f.scopes['revision'] = 'different',
        (f) => (f.scopes['scopes'] as List).single['declared_on'] =
            '2026-11-04T00:00:00Z',
        (f) => _profile(f)['revision'] = 9,
        (f) => f.bundle['catalog_binding']['catalog_revision'] = 'other',
        (f) => f.catalog['catalog_revision'] = 'synthetic.9',
        (f) => (f.bundle['assessments'] as List).single['anatomy_revision'] =
            'other',
      ]);
    },
  );

  test('forbidden private keys are refused in every public file', () {
    _refused([
      // muscles.json
      (f) => f.bundle['legacy_evidence'] = <dynamic>[],
      (f) => f.bundle['legacy_source_refs'] = <dynamic>[],
      (f) => f.bundle['actors'] = <dynamic>[],
      (f) => f.bundle['profile_history'] = <dynamic>[],
      (f) =>
          (f.bundle['assessments'] as List).single['search_log'] = <dynamic>[],
      (f) => (f.bundle['assessments'] as List).single['dispositions'] =
          <dynamic>[],
      (f) => (f.bundle['assessments'] as List).single['researcher_id'] = 'a',
      (f) => _claim(f)['locator'] = 'Synthetic section',
      (f) => _claim(f)['establishes'] = 'Synthetic role',
      (f) => _claim(f)['setup_comparison'] = 'Exact synthetic setup',
      (f) => _claim(f)['url'] = 'https://catalog.example/execution',
      (f) => _relationship(f)['rationale'] = 'Synthetic relation.',
      (f) => _relationship(f)['reasoning_chain'] = <dynamic>[],
      (f) => _relationship(f)['confidence_criteria'] = <String, dynamic>{},
      (f) => _profile(f)['human_review'] = {'status': 'pending'},
      (f) => _profile(f)['coverage_note'] = 'Synthetic note.',
      (f) => (f.bundle['anatomy']['nodes'] as List).single['evidence_ids'] =
          <dynamic>[],
      (f) =>
          (f.bundle['semantic_map']['mappings'] as List)
                  .single['mapping_status'] =
              'editorial_candidate',
      // muscle-scopes.json
      (f) => (f.scopes['scopes'] as List).single['declared_by'] = 'agent',
      (f) => f.scopes['source_refs'] = <dynamic>[],
      // catalog.json
      (f) => f.catalog['legacy_muscle_profiles'] = <dynamic>[],
      (f) => f.catalog['muscle_profiles'] = <dynamic>[],
      (f) => f.catalog['equipment_models'] = <dynamic>[],
      (f) =>
          (f.catalog['variants'] as List).single['source_refs'] = <dynamic>[],
      (f) => (f.catalog['variants'] as List).single['evidence'] = <dynamic>[],
      (f) => (f.catalog['families'] as List).single['review_status'] = 'x',
      (f) => (f.catalog['measurement_profiles'] as List).single['phase'] = 'x',
    ]);
  });

  test(
    'a development v4 manifest no longer loads the private catalog',
    () async {
      final f = SyntheticMuscleCatalog(), bundle = f.load();
      final manifest = <String, dynamic>{
        'format': 'alkion-catalog-development-manifest',
        'schema_version': 4,
        'private_development_only': true,
        'redistribution_cleared': false,
        'media_included': false,
        'projection_sha256': bundle.digest,
        'catalog_revision': bundle.catalogRevision,
        'search_revision': bundle.searchRevision,
        'muscle_bundle': {
          'namespace': f.bundle['namespace'],
          'revision': f.bundle['revision'],
          'source_sha256': catalogHash(utf8.decode(f.bundleBytes)),
        },
        'scope_registry': {
          'revision': f.scopes['revision'],
          'source_sha256': catalogHash(utf8.decode(f.scopeBytes)),
          'canonical_sha256': catalogHash(catalogCanonicalJson(f.scopes)),
        },
      };
      Future<CatalogDevelopmentInput> load() => loadDevelopmentCatalog(
        enabled: true,
        isAndroid: true,
        nativeIdentity: () async => {
          'applicationId': 'dev.animusstudio.alkion.dev',
          'flavor': 'dev',
          'displayName': 'Alkion Dev',
          'privateCatalogDev': true,
        },
        loadBytes: (path) async {
          if (path.endsWith('manifest.dev.json')) {
            return utf8.encode(jsonEncode(manifest));
          }
          if (path.endsWith('catalog.dev.json')) return f.catalogBytes;
          if (path.endsWith('muscles.dev.json')) return f.bundleBytes;
          if (path.endsWith('muscle-scopes.dev.json')) return f.scopeBytes;
          throw const FormatException('Synthetic asset absent');
        },
      );
      expect((await load()).unavailable, isTrue);
      // A schema 3 manifest admits only the legacy catalog, never a public one.
      manifest['schema_version'] = 3;
      expect((await load()).unavailable, isTrue);
    },
  );
}
