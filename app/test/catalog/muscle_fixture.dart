import 'dart:convert';
import 'package:alkion/catalog/catalog.dart';

import 'public_catalog_fixture.dart';

/// Independently authored synthetic contract, never a corpus excerpt: a
/// one-variant public catalog (`alkion-public-exercise-catalog` 1) with its
/// public muscle file and scope registry. The profile is complete within one
/// predeclared cell, backed by one direct exact-setup claim.
///
/// [previous] makes the next muscle revision of the same catalog (the profile
/// revision and muscle file revision advance); [role] sets the cell, claim and
/// relationship role. [baselineRevision] is the revision of the legacy
/// profile that [loadV1] serves; the public profile starts one above it.
final class SyntheticMuscleCatalog {
  SyntheticMuscleCatalog({
    this.previous,
    String role = 'primary',
    int baselineRevision = 1,
  }) {
    final revision = (previous?.profileRevision ?? baselineRevision) + 1;
    final variant = {
      'id': variantId,
      'key': 'synthetic_curl',
      'family_id': familyId,
      'revision': 1,
      'names': {'en': 'Synthetic curl', 'it': 'Curl sintetico'},
      'equipment_kind': 'dumbbell',
      'facets': {'grip': 'neutral'},
      'measurement_profile': 'load_reps',
    };
    legacyProfile = {
      'id': 'synthetic_profile',
      'variant_id': variantId,
      'variant_revision': 1,
      'revision': revision - 1,
      'coverage': 'unknown',
      'relationships': <dynamic>[],
    };
    final names = {
      'en': 'Synthetic elbow muscle',
      'it': 'Muscolo sintetico del gomito',
    };
    catalog = {
      'format': 'alkion-public-exercise-catalog',
      'schema_version': 1,
      'catalog_revision': 'synthetic.1',
      'search_revision': 'synthetic-search.1',
      'anatomy_revision': 'synthetic-anatomy.1',
      'equipment_kinds': ['dumbbell'],
      'facet_vocabulary': {
        'grip': ['neutral', 'supinated'],
      },
      'families': [
        {
          'id': familyId,
          'key': 'synthetic_curl_family',
          'names': {'en': 'Synthetic curl', 'it': 'Curl sintetico'},
        },
      ],
      'variants': [variant],
      'measurement_profiles': [
        publicMeasurementProfile('load_reps', [
          'reported_load',
          'repetitions',
        ], []),
      ],
      'anatomy_nodes': [
        {
          'id': 'synthetic_elbow',
          'parent_id': null,
          'kind': 'muscle',
          'names': names,
        },
      ],
      'collections': <dynamic>[],
      'aliases': <dynamic>[],
      'scoped_terms': <dynamic>[],
      'abbreviations': <dynamic>[],
    };
    final executionHash = publicExecutionSha256(variant);
    final scope = {
      'id': 'synthetic_scope',
      'revision': 1,
      'anatomy_revision': 'synthetic-anatomy.1',
      'declared_on': '2026-11-03T00:00:00Z',
      'applicable_actions': ['synthetic flexion'],
      'cells': [
        {
          'id': 'synthetic_cell',
          'anatomy_node_id': 'synthetic_elbow',
          'kind': 'strength',
          'role': role,
          'action': 'synthetic flexion',
        },
      ],
      'execution_bindings': [
        {
          'variant_id': variantId,
          'variant_revision': 1,
          'execution_sha256': executionHash,
        },
      ],
    };
    scopes = {
      'format': 'alkion-public-muscle-scope-registry',
      'schema_version': 1,
      'revision': 'synthetic-scopes.1',
      'scopes': [scope],
    };
    final scopeRef = {'id': 'synthetic_scope', 'revision': 1, 'sha256': ''};
    final profile = {
      'id': 'synthetic_profile',
      'revision': revision,
      'variant_id': variantId,
      'variant_revision': 1,
      'execution_sha256': executionHash,
      'scope_ref': scopeRef,
      'assessment_id': 'synthetic_assessment',
      'coverage': 'complete',
      'side_scope': 'unspecified',
      'relationships': [
        {
          'id': 'synthetic_relationship',
          'cell_id': 'synthetic_cell',
          'anatomy_node_id': 'synthetic_elbow',
          'kind': 'strength',
          'role': role,
          'confidence': 'moderate',
          'evidence_basis': 'direct',
          'claim_ids': ['synthetic_claim'],
        },
      ],
    };
    final assessment = {
      'id': 'synthetic_assessment',
      'variant_id': variantId,
      'variant_revision': 1,
      'execution_sha256': executionHash,
      'profile_id': 'synthetic_profile',
      'profile_revision': revision,
      'profile_sha256': '',
      'catalog_revision': catalog['catalog_revision'],
      'execution_catalog_sha256': '',
      'anatomy_revision': 'synthetic-anatomy.1',
      'scope_ref': {...scopeRef},
      'assessment_status': 'assessed',
    };
    bundle = {
      'format': 'alkion-public-muscle-bundle',
      'schema_version': 1,
      'namespace': 'alkion.exercise-catalog',
      'revision': 'synthetic-muscles.$revision',
      'catalog_binding': <String, dynamic>{},
      'scope_registry_ref': <String, dynamic>{},
      'anatomy': {
        'revision': 'synthetic-anatomy.1',
        'nodes': [
          {
            'id': 'synthetic_elbow',
            'parent_id': null,
            'kind': 'muscle',
            'names': names,
          },
        ],
      },
      'semantic_map': {
        'revision': 'synthetic-map.1',
        'regions': [
          {
            'id': 'synthetic_arm_surface',
            'names': {
              'en': 'Synthetic arm surface',
              'it': 'Superficie sintetica del braccio',
            },
            'view': 'front',
            'side_scope': 'combined',
          },
        ],
        'mappings': [
          {
            'anatomy_node_id': 'synthetic_elbow',
            'render_region_ids': ['synthetic_arm_surface'],
          },
        ],
      },
      'sources': [
        {
          'id': 'synthetic_source',
          'url': 'https://catalog.example/execution',
          'title': 'Synthetic exact execution',
          'publisher_id': 'synthetic_publisher',
          'publication_status': 'current',
          'source_kind': 'official_reference',
        },
      ],
      'claims': [
        {
          'id': 'synthetic_claim',
          'source_id': 'synthetic_source',
          'claim_kind': 'execution_relationship',
          'variant_id': variantId,
          'variant_revision': 1,
          'execution_sha256': executionHash,
          'anatomy_node_id': 'synthetic_elbow',
          'kind': 'strength',
          'role': role,
          'action': 'synthetic flexion',
          'granularity': 'muscle',
          'exact_setup_match': true,
          'support_status': 'supports',
          'access_result': 'accessible',
        },
      ],
      'profiles': [profile],
      'assessments': [assessment],
    };
    catalog = jsonDecode(jsonEncode(catalog)) as Map<String, dynamic>;
    bundle = jsonDecode(jsonEncode(bundle)) as Map<String, dynamic>;
    scopes = jsonDecode(jsonEncode(scopes)) as Map<String, dynamic>;
    rebind();
  }
  static const variantId = '10000000-0000-4000-8000-000000000010';
  static const addedVariantId = '10000000-0000-4000-8000-000000000011';
  static const familyId = '10000000-0000-4000-8000-000000000001';
  final SyntheticMuscleCatalog? previous;

  /// The public catalog, muscle file and scope registry.
  late Map<String, dynamic> catalog, bundle, scopes;

  /// The unassessed legacy row [loadV1] serves for the first variant.
  late Map<String, dynamic> legacyProfile;
  int get profileRevision =>
      (bundle['profiles'] as List).first['revision'] as int;
  List<int> get catalogBytes => publicCatalogFileBytes(catalog);
  List<int> get bundleBytes => publicCatalogFileBytes(bundle);
  List<int> get scopeBytes => publicCatalogFileBytes(scopes);

  /// Re-pins only the catalog's `muscle_bundle_ref` to the muscle file bytes.
  void refreshPointer() => catalog['muscle_bundle_ref'] = {
    'namespace': bundle['namespace'],
    'revision': bundle['revision'],
    'sha256': catalogHash(utf8.decode(bundleBytes)),
  };

  /// Recomputes every derived digest and binding; see [rebindPublicCatalog].
  void rebind() =>
      rebindPublicCatalog(catalog: catalog, muscles: bundle, scopes: scopes);

  void addUnknownExecution() {
    Map<String, dynamic> clone(Object value) =>
        jsonDecode(jsonEncode(value)) as Map<String, dynamic>;
    final variant = clone((catalog['variants'] as List).single)
      ..addAll({
        'id': addedVariantId,
        'key': 'synthetic_added_curl',
        'names': {'en': 'Synthetic added curl', 'it': 'Curl sintetico nuovo'},
        'facets': {'grip': 'supinated'},
      });
    (catalog['variants'] as List).add(variant);
    catalog['catalog_revision'] = 'synthetic.2';
    final executionHash = publicExecutionSha256(variant);
    final scope = clone((scopes['scopes'] as List).single)
      ..addAll({
        'id': 'synthetic_added_scope',
        'execution_bindings': [
          {
            'variant_id': addedVariantId,
            'variant_revision': 1,
            'execution_sha256': executionHash,
          },
        ],
      });
    (scopes['scopes'] as List).add(scope);
    final scopeRef = {'id': scope['id'], 'revision': 1, 'sha256': ''};
    final profile = clone((bundle['profiles'] as List).single)
      ..addAll({
        'id': 'synthetic_added_profile',
        'revision': 1,
        'variant_id': addedVariantId,
        'execution_sha256': executionHash,
        'scope_ref': scopeRef,
        'assessment_id': 'synthetic_added_assessment',
        'coverage': 'unknown',
        'relationships': <dynamic>[],
      });
    final assessment = clone((bundle['assessments'] as List).single)
      ..addAll({
        'id': profile['assessment_id'],
        'variant_id': addedVariantId,
        'execution_sha256': executionHash,
        'assessment_status': 'pending',
      });
    (bundle['profiles'] as List).add(profile);
    (bundle['assessments'] as List).add(assessment);
    rebind();
  }

  CatalogBundle load() => CatalogBundle.fromBytes(
    catalogBytes,
    muscleBundleBytes: bundleBytes,
    trustedScopeRegistryBytes: scopeBytes,
  );

  /// The same catalog in the synthetic legacy format (schema 1) with
  /// unassessed muscle rows, as earlier builds staged it.
  CatalogBundle loadV1() {
    final v1 = {
      ...catalog,
      'format': 'alkion-exercise-catalog',
      'schema_version': 1,
      'equipment_models': <dynamic>[],
      'muscle_profiles': [legacyProfile],
    }..remove('muscle_bundle_ref');
    return CatalogBundle.fromJsonString(jsonEncode(v1));
  }
}

/// A profile's pin with its shared parts inlined, the snapshot shape
/// [CatalogMuscleProfile.fromSnapshot] reads; for synthetic edits in tests.
Map<String, dynamic> inlineMuscleSnapshot(CatalogMuscleProfile profile) =>
    jsonDecode(
          jsonEncode({
            ...profile.toJson(),
            for (final key in catalogMuscleSharedParts)
              key: profile.sharedPart(key),
          }),
        )
        as Map<String, dynamic>;
