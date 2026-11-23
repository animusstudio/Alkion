// Synthetic catalog-backed workload inputs for body figure and top-muscle
// tests: only a catalog muscle profile colors a region.

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/data/body_workload.dart';
import 'package:alkion/data/catalog_execution_repository.dart';

/// A synthetic catalog profile whose one strength relationship maps to the
/// [region] surface. Only catalog profiles color the body.
CatalogMuscleProfile regionProfile(String region) =>
    CatalogMuscleProfile.fromSnapshot({
      'sourceNamespace': 'synthetic',
      'sourceRevision': 'synthetic.1',
      'sourceBundleSha256': '1' * 64,
      'executionSha256': '0' * 64,
      'execution': {'variant_id': 'synthetic-$region'},
      'profile': {
        'id': 'synthetic-$region',
        'revision': 1,
        'coverage': 'complete',
        'side_scope': 'bilateral',
        'human_review': {'status': 'pending'},
        'relationships': [
          {
            'anatomy_node_id': region,
            'kind': 'strength',
            'role': 'primary',
            'confidence': 'moderate',
            'evidence_basis': 'biomechanical_inference',
            'rationale': 'Synthetic mechanics and anatomy rationale.',
          },
        ],
      },
      'assessment': {'assessment_status': 'assessed'},
      'scopeDefinition': {'rationale': 'Synthetic predeclared scope.'},
      'anatomy': {
        'revision': 'synthetic-anatomy.1',
        'nodes': [
          {
            'id': region,
            'names': {
              'en': 'Synthetic $region',
              'it': 'Sintetico $region',
              'de': 'Synthetisch $region',
              'es': 'Sintético $region',
            },
          },
        ],
      },
      'semanticMap': {
        'revision': 'synthetic-map.1',
        'regions': [
          {'id': region},
        ],
        'mappings': [
          {
            'anatomy_node_id': region,
            'render_region_ids': [region],
            'mapping_status': 'editorial_candidate',
          },
        ],
      },
      'claims': <dynamic>[],
      'sources': <dynamic>[],
    });

/// Planned working sets per surface region, each from a catalog-backed
/// exercise whose profile maps to that region.
WorkloadExerciseInput catalogRegionSets(String region, int sets) =>
    WorkloadExerciseInput(
      catalogBacked: true,
      resolution: CatalogMuscleResolution(profile: regionProfile(region)),
      sets: [
        for (var i = 0; i < sets; i++)
          const WorkloadSetInput(completed: false, isWarmup: false),
      ],
    );

/// A planned workload with [sets] working sets per region key, each region
/// from its own catalog-backed exercise.
WorkoutWorkload regionWorkload(Map<String, int> sets) =>
    calculateWorkoutWorkload(
      mode: WorkoutWorkloadMode.planned,
      exercises: [
        for (final entry in sets.entries)
          catalogRegionSets(entry.key, entry.value),
      ],
    );
