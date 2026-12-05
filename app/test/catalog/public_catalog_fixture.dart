// Synthetic public catalog bundle (contract C1), built from the independently
// authored synthetic catalog in catalog_fixture.dart. It is never a corpus or
// export excerpt, and never the coordination repository's example bundle.
//
// Deterministic: the same code always yields the same file bytes, so the
// digests below (and the muscle pins a selection records from them) are
// stable. Other fixtures, including server-side ones, may build on
// [PublicCatalogFixture] and on the pins it yields;
// [PublicCatalogFixture.neutralCurlPinDigest] is the golden pin digest.
//
// Adjustments from `syntheticCatalog()` that the public enums and allowlist
// require:
// - `format` is `alkion-public-exercise-catalog` (schema 1) with public
//   revisions and an `anatomy_revision`.
// - The `test_mode` facet (not a public facet) is dropped; the test variants
//   stay distinct by measurement profile.
// - Measurement profiles carry the public policy fields and a note.
// - Catalog anatomy nodes carry `parent_id` and `kind`.
// - `muscle_profiles` and `equipment_models` are gone; muscle data lives in
//   `muscles.json` with its scope registry `muscle-scopes.json`.
import 'dart:convert';

import 'package:alkion/catalog/catalog.dart';
import 'package:crypto/crypto.dart';

import 'catalog_fixture.dart';

/// Canonical public file bytes: sorted keys, no spaces, UTF-8 and one
/// trailing newline.
List<int> publicCatalogFileBytes(Object value) =>
    utf8.encode('${catalogCanonicalJson(value)}\n');

String _sha(List<int> bytes) => sha256.convert(bytes).toString();

Map<String, dynamic> _clone(Object value) =>
    jsonDecode(jsonEncode(value)) as Map<String, dynamic>;

/// The public measurement profile row for [key], as in `syntheticCatalog()`
/// plus the fixed public policy fields and a synthetic note.
Map<String, dynamic> publicMeasurementProfile(
  String key,
  List<String> required,
  List<String> optional,
) => {
  'key': key,
  'load_policy': 'as_entered',
  'repetition_policy': 'as_entered',
  'convention_policy': 'optional_explicit_or_unknown',
  'bar_plate_accounting_required': false,
  'required_metrics': required,
  'optional_metrics': optional,
  'progression_policy': key == 'load_reps' ? 'load_reps_only' : 'unsupported',
  'notes': 'Synthetic measurement note for $key.',
};

/// The execution digest a profile, assessment, claim or scope binding names.
String publicExecutionSha256(Map<String, dynamic> variant) =>
    catalogHash(catalogCanonicalJson(catalogExecutionSnapshot(variant)));

/// Recomputes every digest and binding derived from the files' content after
/// a fixture change: profile and assessment scope references, profile digests,
/// assessment catalog bindings, the muscle file's catalog binding and scope
/// registry reference, the catalog's `muscle_bundle_ref` and, when given, the
/// browse file's catalog binding. Execution digests are not recomputed.
void rebindPublicCatalog({
  required Map<String, dynamic> catalog,
  required Map<String, dynamic> muscles,
  required Map<String, dynamic> scopes,
  Map<String, dynamic>? browse,
}) {
  final scopeRows = {
    for (final s in scopes['scopes'] as List) '${s['id']}:${s['revision']}': s,
  };
  final assessments = {
    for (final a in muscles['assessments'] as List) a['id']: a,
  };
  final executionCatalog = catalogExecutionCatalogHash(catalog);
  for (final p in muscles['profiles'] as List) {
    final ref = p['scope_ref'] as Map<String, dynamic>;
    final scope = scopeRows['${ref['id']}:${ref['revision']}'];
    if (scope != null) ref['sha256'] = catalogHash(catalogCanonicalJson(scope));
    final a = assessments[p['assessment_id']];
    if (a == null) continue;
    a['scope_ref'] = {...ref};
    a['profile_id'] = p['id'];
    a['profile_revision'] = p['revision'];
    a['profile_sha256'] = catalogHash(catalogCanonicalJson(p));
    a['catalog_revision'] = catalog['catalog_revision'];
    a['execution_catalog_sha256'] = executionCatalog;
    a['anatomy_revision'] = muscles['anatomy']['revision'];
  }
  muscles['catalog_binding'] = {
    'catalog_namespace': 'alkion-exercises',
    'catalog_revision': catalog['catalog_revision'],
    'execution_catalog_sha256': executionCatalog,
  };
  muscles['scope_registry_ref'] = {
    'revision': scopes['revision'],
    'sha256': catalogHash(catalogCanonicalJson(scopes)),
  };
  catalog['muscle_bundle_ref'] = {
    'namespace': muscles['namespace'],
    'revision': muscles['revision'],
    'sha256': _sha(publicCatalogFileBytes(muscles)),
  };
  if (browse != null) {
    browse['catalog_revision'] = catalog['catalog_revision'];
    browse['projection_sha256'] = _sha(publicCatalogFileBytes(catalog));
  }
}

/// The four public data files for the synthetic catalog.
///
/// Muscle content (13 variants, all bound to `load_reps` or one other
/// measurement profile):
/// - `neutral_curl`: partial, elbow flexors primary, `direct`, high
///   confidence from two exact-setup claims of two publishers.
/// - `preacher_neutral_curl`: partial, elbow flexors primary,
///   `biomechanical_inference` (mechanics plus anatomy action), low.
/// - `standing_press`: partial, front deltoid primary (inference, moderate)
///   and trunk stabilizers stabilizer (direct, moderate).
/// - every other variant: unknown coverage, pending assessment.
/// The curls share the `synthetic-curl-scope` scope; every other variant is
/// bound by `synthetic-general-scope`.
final class PublicCatalogFixture {
  PublicCatalogFixture() {
    final base = syntheticCatalog();
    final variants = [
      for (final v in base['variants'] as List)
        {
          ...v as Map<String, dynamic>,
          'facets': {...v['facets'] as Map}..remove('test_mode'),
        },
    ];
    final vocabulary = {...base['facet_vocabulary'] as Map}
      ..remove('test_mode');
    catalog = _clone({
      'format': 'alkion-public-exercise-catalog',
      'schema_version': 1,
      'catalog_revision': catalogRevision,
      'search_revision': 'synthetic-public-search.1',
      'anatomy_revision': 'synthetic-anatomy.1',
      'equipment_kinds': base['equipment_kinds'],
      'facet_vocabulary': vocabulary,
      'measurement_profiles': [
        for (final m in base['measurement_profiles'] as List)
          publicMeasurementProfile(
            m['key'] as String,
            (m['required_metrics'] as List).cast(),
            (m['optional_metrics'] as List).cast(),
          ),
      ],
      'families': base['families'],
      'variants': variants,
      'collections': base['collections'],
      'aliases': base['aliases'],
      'scoped_terms': base['scoped_terms'],
      'abbreviations': base['abbreviations'],
      'anatomy_nodes': [
        {
          'id': 'elbow_flexors',
          'parent_id': null,
          'kind': 'muscle',
          'names': {'en': 'Elbow flexors', 'it': 'Flessori del gomito'},
        },
      ],
    });
    final byKey = {
      for (final v in catalog['variants'] as List) v['key'] as String: v,
    };
    Map<String, dynamic> bindingOf(String key) => {
      'variant_id': byKey[key]!['id'],
      'variant_revision': byKey[key]!['revision'],
      'execution_sha256': publicExecutionSha256(byKey[key]!),
    };
    const curls = {
      'neutral_curl',
      'preacher_neutral_curl',
      'preacher_cable_curl',
      'unknown_machine_curl',
    };
    Map<String, dynamic> cell(
      String id,
      String node,
      String? role,
      String action,
    ) => {
      'id': id,
      'anatomy_node_id': node,
      'kind': 'strength',
      'role': role,
      'action': action,
    };
    final curlScope = {
      'id': 'synthetic-curl-scope',
      'revision': 1,
      'anatomy_revision': 'synthetic-muscle-anatomy.1',
      'declared_on': '2026-11-23T00:00:00Z',
      'applicable_actions': ['elbow flexion'],
      'cells': [
        cell('cell-elbow-flexors', 'elbow_flexors', 'primary', 'elbow flexion'),
      ],
      'execution_bindings': [for (final key in curls) bindingOf(key)],
    };
    final generalScope = {
      'id': 'synthetic-general-scope',
      'revision': 1,
      'anatomy_revision': 'synthetic-muscle-anatomy.1',
      'declared_on': '2026-11-23T00:00:00Z',
      'applicable_actions': ['shoulder flexion', 'trunk stabilization'],
      'cells': [
        cell(
          'cell-front-deltoid',
          'front_deltoid',
          'primary',
          'shoulder flexion',
        ),
        cell(
          'cell-trunk-stabilizers',
          'trunk_stabilizers',
          'stabilizer',
          'trunk stabilization',
        ),
      ],
      'execution_bindings': [
        for (final key in byKey.keys)
          if (!curls.contains(key)) bindingOf(key),
      ],
    };
    scopes = _clone({
      'format': 'alkion-public-muscle-scope-registry',
      'schema_version': 1,
      'revision': 'synthetic-public-scopes.1',
      'scopes': [curlScope, generalScope],
    });
    Map<String, dynamic> names(String en, String it) => {'en': en, 'it': it};
    Map<String, dynamic> node(
      String id,
      String? parent,
      String kind,
      String en,
      String it,
    ) => {'id': id, 'parent_id': parent, 'kind': kind, 'names': names(en, it)};
    Map<String, dynamic> source(
      String id,
      String publisher,
      String kind,
      String title, {
      String? doi,
      int? year,
    }) => {
      'id': id,
      'url': 'https://reference.example/$id',
      'title': title,
      'publisher_id': publisher,
      'publication_status': 'current',
      'source_kind': kind,
      if (doi != null) 'doi': doi,
      if (year != null) 'year': year,
    };
    Map<String, dynamic> claim(
      String id,
      String source,
      String kind, {
      String? variant,
      String? node,
      String? role,
      required String action,
    }) => {
      'id': id,
      'source_id': source,
      'claim_kind': kind,
      ...variant == null
          ? {
              'variant_id': null,
              'variant_revision': null,
              'execution_sha256': null,
            }
          : bindingOf(variant),
      'anatomy_node_id': node,
      'kind': kind == 'execution_relationship' ? 'strength' : null,
      'role': role,
      'action': action,
      'granularity': node == null ? 'movement_only' : 'muscle',
      'exact_setup_match': kind == 'execution_relationship',
      'support_status': 'supports',
      'access_result': 'accessible',
    };
    Map<String, dynamic> relationship(
      String id,
      String cellId,
      String node,
      String role,
      String confidence,
      String basis,
      List<String> claims,
    ) => {
      'id': id,
      'cell_id': cellId,
      'anatomy_node_id': node,
      'kind': 'strength',
      'role': role,
      'confidence': confidence,
      'evidence_basis': basis,
      'claim_ids': claims,
    };
    final assessed = <String, (String, List<Map<String, dynamic>>)>{
      'neutral_curl': (
        'synthetic-curl-scope',
        [
          relationship(
            'rel-neutral-curl-elbow-flexors',
            'cell-elbow-flexors',
            'elbow_flexors',
            'primary',
            'high',
            'direct',
            ['claim-neutral-curl-direct-a', 'claim-neutral-curl-direct-b'],
          ),
        ],
      ),
      'preacher_neutral_curl': (
        'synthetic-curl-scope',
        [
          relationship(
            'rel-preacher-curl-elbow-flexors',
            'cell-elbow-flexors',
            'elbow_flexors',
            'primary',
            'low',
            'biomechanical_inference',
            ['claim-elbow-flexion-anatomy', 'claim-preacher-curl-mechanics'],
          ),
        ],
      ),
      'standing_press': (
        'synthetic-general-scope',
        [
          relationship(
            'rel-standing-press-front-deltoid',
            'cell-front-deltoid',
            'front_deltoid',
            'primary',
            'moderate',
            'biomechanical_inference',
            [
              'claim-shoulder-flexion-anatomy',
              'claim-standing-press-mechanics',
            ],
          ),
          relationship(
            'rel-standing-press-trunk',
            'cell-trunk-stabilizers',
            'trunk_stabilizers',
            'stabilizer',
            'moderate',
            'direct',
            ['claim-standing-press-trunk'],
          ),
        ],
      ),
    };
    final profiles = <Map<String, dynamic>>[];
    final assessments = <Map<String, dynamic>>[];
    for (final key in byKey.keys) {
      final (scopeId, relationships) =
          assessed[key] ??
          (
            curls.contains(key)
                ? 'synthetic-curl-scope'
                : 'synthetic-general-scope',
            <Map<String, dynamic>>[],
          );
      final binding = bindingOf(key);
      final ref = {'id': scopeId, 'revision': 1, 'sha256': '0' * 64};
      profiles.add({
        'id': 'profile-$key',
        'revision': 1,
        ...binding,
        'scope_ref': ref,
        'assessment_id': 'assessment-$key',
        'coverage': relationships.isEmpty ? 'unknown' : 'partial',
        'side_scope': 'unspecified',
        'relationships': relationships,
      });
      assessments.add({
        'id': 'assessment-$key',
        ...binding,
        'profile_id': 'profile-$key',
        'profile_revision': 1,
        'profile_sha256': '0' * 64,
        'catalog_revision': catalogRevision,
        'execution_catalog_sha256': '0' * 64,
        'anatomy_revision': 'synthetic-muscle-anatomy.1',
        'scope_ref': {...ref},
        'assessment_status': relationships.isEmpty ? 'pending' : 'assessed',
      });
    }
    muscles = _clone({
      'format': 'alkion-public-muscle-bundle',
      'schema_version': 1,
      'namespace': 'alkion.exercise-catalog',
      'revision': 'synthetic-public-muscle.1',
      'catalog_binding': <String, dynamic>{},
      'scope_registry_ref': <String, dynamic>{},
      'anatomy': {
        'revision': 'synthetic-muscle-anatomy.1',
        'nodes': [
          node(
            'arm_group',
            null,
            'group',
            'Synthetic arm',
            'Braccio sintetico',
          ),
          node(
            'elbow_flexors',
            'arm_group',
            'muscle',
            'Synthetic elbow flexors',
            'Flessori sintetici del gomito',
          ),
          node(
            'shoulder_group',
            null,
            'group',
            'Synthetic shoulder',
            'Spalla sintetica',
          ),
          node(
            'front_deltoid',
            'shoulder_group',
            'muscle',
            'Synthetic front deltoid',
            'Deltoide anteriore sintetico',
          ),
          node(
            'trunk_stabilizers',
            null,
            'muscle',
            'Synthetic trunk stabilizers',
            'Stabilizzatori sintetici del tronco',
          ),
        ],
      },
      'semantic_map': {
        'revision': 'synthetic-public-map.1',
        'regions': [
          for (final (id, view) in [
            ('biceps', 'front'),
            ('shoulders', 'front'),
            ('core', 'front'),
          ])
            {
              'id': id,
              'names': names('Synthetic $id', 'Sintetico $id'),
              'view': view,
              'side_scope': 'combined',
            },
        ],
        'mappings': [
          for (final (node, region) in [
            ('elbow_flexors', 'biceps'),
            ('front_deltoid', 'shoulders'),
            ('trunk_stabilizers', 'core'),
          ])
            {
              'anatomy_node_id': node,
              'render_region_ids': [region],
            },
        ],
      },
      'sources': [
        source(
          'source-anatomy',
          'synthetic-publisher-a',
          'anatomy_reference',
          'Synthetic anatomy reference',
        ),
        source(
          'source-mechanics',
          'synthetic-publisher-b',
          'official_reference',
          'Synthetic mechanics reference',
        ),
        source(
          'source-study',
          'synthetic-publisher-c',
          'research_publication',
          'Synthetic exact-setup study',
          doi: '10.5555/synthetic.1',
          year: 2020,
        ),
      ],
      'claims': [
        claim(
          'claim-elbow-flexion-anatomy',
          'source-anatomy',
          'anatomy_action',
          node: 'elbow_flexors',
          action: 'elbow flexion',
        ),
        claim(
          'claim-neutral-curl-direct-a',
          'source-study',
          'execution_relationship',
          variant: 'neutral_curl',
          node: 'elbow_flexors',
          role: 'primary',
          action: 'elbow flexion',
        ),
        claim(
          'claim-neutral-curl-direct-b',
          'source-mechanics',
          'execution_relationship',
          variant: 'neutral_curl',
          node: 'elbow_flexors',
          role: 'primary',
          action: 'elbow flexion',
        ),
        claim(
          'claim-preacher-curl-mechanics',
          'source-mechanics',
          'execution_mechanics',
          variant: 'preacher_neutral_curl',
          action: 'elbow flexion',
        ),
        claim(
          'claim-shoulder-flexion-anatomy',
          'source-anatomy',
          'anatomy_action',
          node: 'front_deltoid',
          action: 'shoulder flexion',
        ),
        claim(
          'claim-standing-press-mechanics',
          'source-mechanics',
          'execution_mechanics',
          variant: 'standing_press',
          action: 'shoulder flexion',
        ),
        claim(
          'claim-standing-press-trunk',
          'source-study',
          'execution_relationship',
          variant: 'standing_press',
          node: 'trunk_stabilizers',
          role: 'stabilizer',
          action: 'trunk stabilization',
        ),
      ],
      'profiles': profiles,
      'assessments': assessments,
    });
    final groups = {
      'biceps': 'muscle',
      'forearms': 'muscle',
      'shoulders': 'muscle',
      'conditioning': 'activity',
    };
    browse = _clone({
      'format': 'alkion-catalog-browse',
      'schema_version': 1,
      'classification_revision': browseRevision,
      'source_sha256': browseSourceSha256,
      'catalog_revision': catalogRevision,
      'projection_sha256': '0' * 64,
      'groups': [
        for (final MapEntry(:key, :value) in groups.entries)
          {
            'key': key,
            'kind': value,
            'names': {
              for (final locale in ['en', 'it', 'de', 'es'])
                locale: 'Synthetic $key ($locale)',
            },
            'synonyms': {
              for (final locale in ['en', 'it', 'de', 'es'])
                locale: locale == 'en' ? ['synth $key'] : <String>[],
            },
          },
      ],
      'variants': [
        for (final v in catalog['variants'] as List)
          (() {
            final key = v['key'] as String;
            final target = switch (key) {
              _ when curls.contains(key) && key != 'unknown_machine_curl' => [
                'biceps',
              ],
              'standing_press' || 'seated_press' => ['shoulders'],
              _ => <String>[],
            };
            final activity = key.startsWith('test_distance')
                ? ['conditioning']
                : <String>[];
            return {
              'variant_id': v['id'],
              'variant_revision': v['revision'],
              'status': target.isEmpty && activity.isEmpty
                  ? 'unresolved'
                  : 'reviewed',
              'target_groups': target,
              'secondary_groups': key == 'neutral_curl'
                  ? ['forearms']
                  : <String>[],
              'activity_groups': activity,
            };
          })(),
      ],
    });
    rebind();
  }

  static const catalogRevision = 'synthetic-public-catalog.1';

  /// Golden `musclePinDigest` of `neutral_curl`: the sha256 of the canonical
  /// `alkion-muscle-pin/3` a selection records. Any change to the fixture
  /// that touches this pin changes it; public_catalog_test.dart and the
  /// repository test assert it.
  static const neutralCurlPinDigest =
      '8aeff84992da0c6fc77058473dcde83396ebab3b2056d14531017eab5445570a';
  static const browseRevision = 'synthetic-public-browse.1';

  /// Stands in for the source catalog digest the browse file and manifest
  /// name; a synthetic value, not a digest of any real artifact.
  static const browseSourceSha256 =
      '5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a';

  late Map<String, dynamic> catalog, muscles, scopes, browse;

  List<int> get catalogBytes => publicCatalogFileBytes(catalog);
  List<int> get muscleBytes => publicCatalogFileBytes(muscles);
  List<int> get scopeBytes => publicCatalogFileBytes(scopes);
  List<int> get browseBytes => publicCatalogFileBytes(browse);

  /// The files by their bundle path.
  Map<String, List<int>> get files => {
    'browse.json': browseBytes,
    'catalog.json': catalogBytes,
    'muscle-scopes.json': scopeBytes,
    'muscles.json': muscleBytes,
  };

  /// The variant id of the synthetic catalog variant [key].
  String variantId(String key) =>
      (catalog['variants'] as List).firstWhere((v) => v['key'] == key)['id']
          as String;

  /// Recomputes every derived digest after a change; see
  /// [rebindPublicCatalog].
  void rebind() => rebindPublicCatalog(
    catalog: catalog,
    muscles: muscles,
    scopes: scopes,
    browse: browse,
  );

  CatalogBundle load({bool withBrowse = true}) => CatalogBundle.fromBytes(
    catalogBytes,
    muscleBundleBytes: muscleBytes,
    trustedScopeRegistryBytes: scopeBytes,
    browseBytes: withBrowse ? browseBytes : null,
    browseSha256: _sha(browseBytes),
    browseRevision: browseRevision,
    sourceSha256: browseSourceSha256,
  );
}
