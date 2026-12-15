// A deep, field-by-field, order-preserving form of a loaded catalog, so two
// loads can be compared exactly and a load can be compared with one recorded
// earlier. Map, list and set order is kept, because the catalog screens list
// rows in that order.
import 'dart:collection';
import 'dart:convert';

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/catalog/catalog_public_bundle.dart';
import 'package:crypto/crypto.dart';

/// Every field of [bundle] as plain JSON values, in iteration order. Shared
/// muscle parts appear as the SHA-256 of their order-preserving JSON plus
/// the number of the distinct part object, so a load that stops sharing one
/// part between profiles also differs.
Object? catalogBundleFields(CatalogBundle bundle) {
  final partIds = HashMap<Object, int>.identity();
  final partHashes = HashMap<Object, String>.identity();
  Object? part(Object? value) => value == null
      ? null
      : [
          partIds.putIfAbsent(value, () => partIds.length),
          partHashes.putIfAbsent(
            value,
            () => sha256.convert(utf8.encode(jsonEncode(value))).toString(),
          ),
        ];
  List<Object?> pairs(Map<String, Object?> map) => [
    for (final MapEntry(:key, :value) in map.entries) [key, value],
  ];
  List<Object?> entity(CatalogEntity e) => [e.id, e.key, pairs(e.names)];
  return {
    'format': bundle.format,
    'schemaVersion': bundle.schemaVersion,
    'digest': bundle.digest,
    'catalogRevision': bundle.catalogRevision,
    'searchRevision': bundle.searchRevision,
    'isPublic': bundle.isPublic,
    'browseUnavailableReason': bundle.browseUnavailableReason,
    'families': [
      for (final MapEntry(:key, :value) in bundle.families.entries)
        [key, entity(value)],
    ],
    'equipmentModels': [
      for (final MapEntry(:key, :value) in bundle.equipmentModels.entries)
        [key, entity(value)],
    ],
    'variants': [
      for (final MapEntry(:key, value: v) in bundle.variants.entries)
        [
          key,
          entity(v),
          v.familyId,
          v.revision,
          v.equipmentKind,
          pairs(v.facets),
          v.measurementProfileKey,
          v.muscleCoverage,
          [
            for (final r in v.muscleRelationships) [r.anatomyNodeId, r.role],
          ],
        ],
    ],
    'collections': [
      for (final MapEntry(:key, value: c) in bundle.collections.entries)
        [key, entity(c), c.selector.toJson()],
    ],
    'measurementProfiles': [
      for (final MapEntry(:key, value: m) in bundle.measurementProfiles.entries)
        [key, m.key, m.requiredMetrics, m.optionalMetrics, m.progressionPolicy],
    ],
    'terms': [
      for (final t in bundle.terms)
        [
          t.id,
          t.text,
          t.locale,
          t.kind,
          t.targetId,
          t.source,
          t.selector.toJson(),
          t.qualifier,
          t.hasSelector,
          t.displayLocales,
        ],
    ],
    'equipmentKinds': [...bundle.equipmentKinds],
    'facetVocabulary': [
      for (final MapEntry(:key, :value) in bundle.facetVocabulary.entries)
        [key, ...value],
    ],
    'muscleProfiles': [
      for (final MapEntry(:key, value: p) in bundle.muscleProfiles.entries)
        [
          key,
          p.toJson(),
          p.profile,
          p.assessment,
          [
            for (final name in catalogMuscleSharedParts)
              part(p.sharedPart(name)),
          ],
          [
            for (final MapEntry(key: id, value: n) in p.anatomy.entries)
              [id, n.id, n.parentId, pairs(n.names)],
          ],
          [
            for (final m in p.mappings) [m.anatomyNodeId, m.regionIds],
          ],
          [
            for (final r in p.relationships)
              [r.raw, r.anatomyNodeId, r.kind.name, r.role?.name],
          ],
          p.sharedPartDigests,
          p.isLegacy,
        ],
    ],
    'browse': switch (bundle.browse) {
      null => null,
      final b => {
        'digest': b.digest,
        'classificationRevision': b.classificationRevision,
        'groups': [
          for (final MapEntry(:key, value: g) in b.groups.entries)
            [key, g.key, g.kind, pairs(g.names), pairs(g.synonyms)],
        ],
        'variants': [
          for (final MapEntry(:key, value: m) in b.variants.entries)
            [
              key,
              m.variantId,
              m.variantRevision,
              m.status,
              [...m.targetGroups],
              [...m.secondaryGroups],
              [...m.activityGroups],
            ],
        ],
      },
    },
  };
}

/// The SHA-256 of [catalogBundleFields], with the approval pair when given.
String catalogFingerprint(
  CatalogBundle bundle, {
  PublicCatalogApproval? approval,
}) => sha256
    .convert(
      utf8.encode(
        jsonEncode({
          'bundle': catalogBundleFields(bundle),
          'approval': approval == null
              ? null
              : [approval.exportDigest, approval.manifestSha256],
        }),
      ),
    )
    .toString();
