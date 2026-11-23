import 'dart:convert';

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/catalog_ui/catalog_runtime_state.dart';
import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/store/local_store.dart';
import 'package:uuid/uuid.dart';

import '../catalog/catalog_fixture.dart';

// Shared synthetic catalog fixtures: one small, independently authored bundle
// (`test/catalog/catalog_fixture.dart`), an optional reviewed browse
// classification for catalog target groups, and seeds that create catalog-bound
// and custom exercises through the production catalog repository. Never a
// corpus excerpt or owner data.

/// The synthetic catalog's id for record number [n].
String syntheticCatalogId(int n) =>
    '10000000-0000-4000-8000-${n.toString().padLeft(12, '0')}';

/// Variant keys of the synthetic catalog. Every variant uses `load_reps`
/// except the `test_<profile>` ones, one per other measurement profile.
abstract final class SyntheticVariant {
  static const curl = 'neutral_curl';
  static const preacherCurl = 'preacher_neutral_curl';
  static const cableCurl = 'preacher_cable_curl';
  static const machineCurl = 'unknown_machine_curl';
  static const standingPress = 'standing_press';
  static const seatedPress = 'seated_press';

  /// Present only with `artwork: true`: its key has reviewed owner artwork.
  static const artworkBench = 'barbell_bench_press';

  /// The variant that measures [profile] other than `load_reps`.
  static String forProfile(String profile) => 'test_$profile';
}

/// Id of [SyntheticVariant.artworkBench].
final syntheticArtworkVariantId = syntheticCatalogId(501);

/// A reviewed classification for the target-group math: three curls on
/// biceps (the neutral one with forearms secondary), the standing press on
/// shoulders and triceps, the seated press on shoulders. Every other variant
/// stays unresolved, so it has no target group.
const syntheticTargetGroups = <String, Set<String>>{
  SyntheticVariant.curl: {'biceps'},
  SyntheticVariant.preacherCurl: {'biceps'},
  SyntheticVariant.cableCurl: {'biceps'},
  SyntheticVariant.standingPress: {'shoulders', 'triceps'},
  SyntheticVariant.seatedPress: {'shoulders'},
};
const syntheticSecondaryGroups = <String, Set<String>>{
  SyntheticVariant.curl: {'forearms'},
};

const _browseSource =
    'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc';

/// The synthetic catalog JSON. [artwork] adds [SyntheticVariant.artworkBench].
Map<String, dynamic> syntheticCatalogSource({bool artwork = false}) {
  final source = syntheticCatalog();
  if (!artwork) return source;
  (source['facet_vocabulary']['support'] as List).add('flat_bench');
  (source['families'] as List).add({
    'id': syntheticCatalogId(500),
    'key': 'synthetic_media_family',
    'names': {'en': 'Synthetic media family'},
  });
  (source['variants'] as List).add({
    'id': syntheticArtworkVariantId,
    'key': SyntheticVariant.artworkBench,
    'family_id': syntheticCatalogId(500),
    'revision': 1,
    'names': {'en': 'Synthetic bench'},
    'equipment_kind': 'barbell',
    'facets': {'angle': 'flat', 'support': 'flat_bench'},
    'measurement_profile': 'load_reps',
  });
  (source['muscle_profiles'] as List).add({
    'id': 'synthetic-media-profile',
    'variant_id': syntheticArtworkVariantId,
    'variant_revision': 1,
    'coverage': 'unknown',
    'relationships': <Map<String, String>>[],
  });
  return source;
}

String _title(String key) =>
    key.split('_').map((w) => w[0].toUpperCase() + w.substring(1)).join(' ');

/// The synthetic catalog as a [CatalogBundle].
///
/// Without [targetGroups] the bundle has no browse classification
/// (`bundle.browse == null`), as the picker tests expect. With it, the bundle
/// carries a reviewed classification over every muscle and activity group:
/// each variant key in [targetGroups] or [activityGroups] is reviewed with
/// those groups (and its [secondaryGroups]); every other variant is
/// unresolved. Pass [syntheticTargetGroups] for the default classification.
/// Group names read `'<Group> (<locale>)'`.
CatalogBundle syntheticCatalogBundle({
  bool artwork = false,
  Map<String, Set<String>>? targetGroups,
  Map<String, Set<String>> secondaryGroups = const {},
  Map<String, Set<String>> activityGroups = const {},
  String classificationRevision = 'synthetic.browse',
}) {
  final bytes = utf8.encode(
    jsonEncode(syntheticCatalogSource(artwork: artwork)),
  );
  final plain = CatalogBundle.fromBytes(bytes);
  if (targetGroups == null) {
    if (secondaryGroups.isNotEmpty || activityGroups.isNotEmpty) {
      throw ArgumentError('Browse groups need targetGroups');
    }
    return plain;
  }
  final byKey = {for (final v in plain.variants.values) v.key: v};
  for (final key in {
    ...targetGroups.keys,
    ...secondaryGroups.keys,
    ...activityGroups.keys,
  }) {
    if (!byKey.containsKey(key)) {
      throw ArgumentError.value(key, 'variant key', 'Not in the bundle');
    }
  }
  Map<String, Object> group(String key, String kind) => {
    'key': key,
    'kind': kind,
    'names': {
      for (final locale in CatalogBrowse.locales)
        locale: '${_title(key)} ($locale)',
    },
    'synonyms': {
      for (final locale in CatalogBrowse.locales) locale: <String>[],
    },
  };
  final browse = jsonEncode({
    'format': 'alkion-catalog-browse',
    'schema_version': 1,
    'classification_revision': classificationRevision,
    'source_sha256': _browseSource,
    'catalog_revision': plain.catalogRevision,
    'projection_sha256': plain.digest,
    'groups': [
      for (final key in CatalogBrowse.muscleKeys) group(key, 'muscle'),
      for (final key in CatalogBrowse.activityKeys) group(key, 'activity'),
    ],
    'variants': [
      for (final v in plain.variants.values)
        () {
          final reviewed =
              targetGroups.containsKey(v.key) ||
              activityGroups.containsKey(v.key);
          return {
            'variant_id': v.id,
            'variant_revision': v.revision,
            'status': reviewed ? 'reviewed' : 'unresolved',
            'target_groups': [...?targetGroups[v.key]],
            'secondary_groups': [...?secondaryGroups[v.key]],
            'activity_groups': [...?activityGroups[v.key]],
          };
        }(),
    ],
  });
  final bundle = CatalogBundle.fromBytes(
    bytes,
    browseBytes: utf8.encode(browse),
    browseSha256: catalogHash(browse),
    browseRevision: classificationRevision,
    sourceSha256: _browseSource,
  );
  if (bundle.browse == null) {
    throw StateError(
      'Invalid synthetic browse: ${bundle.browseUnavailableReason}',
    );
  }
  return bundle;
}

extension SyntheticCatalogLookup on CatalogBundle {
  /// The variant with [key]; throws if the bundle has none.
  CatalogVariant variantByKey(String key) =>
      variants.values.singleWhere((v) => v.key == key);
}

/// Seeds a catalog-bound exercise for variant [variantKey] through the
/// production [CatalogExecutionRepository], with the arguments the runtime's
/// `CatalogRuntimeState.materialize` passes for a default-setup choice. The
/// [db] needs the catalog execution schema (a `ScreenHarness` opened with a
/// `catalog`, or `FixtureDatabase.open(..., catalog: true)`).
///
/// Unlike materialize, it records no recent choice. The stored exercise id
/// and name come from the repository and the catalog label; use the result.
Future<CatalogOwnedSelection> seedCatalogExercise(
  LocalDatabase db,
  CatalogBundle bundle,
  String variantKey, {
  String locale = 'en',
}) async {
  final variant = bundle.variantByKey(variantKey);
  final source = catalogResistanceSource(variant);
  final repo = CatalogExecutionRepository.local(db);
  return repo.commitPrepared(
    await repo.prepareSelection(
      bundle: bundle,
      variantId: variant.id,
      displayLabel: CatalogIndex(
        bundle,
        locale: locale,
        profileId: db.profileId,
      ).identifyingVariantLabel(variant.id),
      labelPolicy: CatalogIndex.labelPolicy,
      profile: CatalogMeasurementProfileEvidence.fromCatalog(
        bundle.measurementFor(variant),
      ),
      resistanceSource: source,
      loadConvention: source == 'external' ? 'reported_mass' : 'unknown',
    ),
  );
}

/// Seeds a custom exercise named [name], measured by the bundle's [profile],
/// through the production [CatalogExecutionRepository], as the catalog
/// picker's custom-exercise path does. [customId] names the custom definition
/// (random by default); the stored exercise id is derived from it by the
/// repository, so use the result.
Future<CatalogOwnedSelection> seedCustomExercise(
  LocalDatabase db,
  CatalogBundle bundle,
  String name, {
  String profile = 'load_reps',
  String? customId,
  Set<String> personalGroups = const {},
}) async {
  final measurement = bundle.measurementProfiles[profile];
  if (measurement == null) {
    throw ArgumentError.value(profile, 'profile', 'Not in the bundle');
  }
  final repo = CatalogExecutionRepository.local(db);
  return repo.commitPrepared(
    await repo.prepareSelection(
      displayLabel: name,
      customId: customId ?? const Uuid().v4(),
      profile: CatalogMeasurementProfileEvidence.fromCatalog(measurement),
      personalGroups: personalGroups,
    ),
  );
}
