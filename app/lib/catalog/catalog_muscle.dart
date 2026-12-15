import 'dart:collection';

import 'catalog_bundle.dart';
import 'muscle_schema.dart';

dynamic catalogFrozen(dynamic value) => _CatalogSnapshotFreezer().freeze(value);

/// Retained only while building one bundle, so shared immutable input subtrees
/// are copied once without retaining caller-owned data or sharing across loads.
final class _CatalogSnapshotFreezer {
  final _copies = HashMap<Object, dynamic>.identity();

  dynamic freeze(dynamic value) {
    if (value is Map) {
      return _copies[value] ??= Map<String, dynamic>.unmodifiable({
        for (final e in value.entries) e.key as String: freeze(e.value),
      });
    }
    if (value is List) {
      return _copies[value] ??= List<dynamic>.unmodifiable(value.map(freeze));
    }
    return value;
  }
}

/// `catalog_pins` namespace of the muscle pin a catalog selection records.
const catalogMusclePinNamespace = 'alkion.exercise-catalog:muscle';

/// Row `schema_version` of the reduced pin written for new selections.
/// Version 2 rows stay readable; no version 2 row is written.
const catalogMusclePinSchema = 'alkion-muscle-pin/3';

/// Shared pin parts are stored once per store profile under this namespace,
/// keyed by their digest.
const catalogMuscleSharedNamespace = 'alkion.exercise-catalog:muscle-shared';
const catalogMuscleSharedSchema = 'alkion-muscle-shared/1';

/// The `sharedParts` keys of a version 3 pin. Each value is the SHA-256 of the
/// part's canonical local bytes.
const catalogMuscleSharedParts = {
  'anatomy',
  'measurementDefinition',
  'scopeDefinition',
  'semanticMap',
};

/// The exact key set of a version 3 pin (`alkion-muscle-pin` 3).
const catalogMusclePinKeys = {
  'format',
  'version',
  'catalogNamespace',
  'catalogRevision',
  'sourceCatalogSha256',
  'sourceNamespace',
  'sourceRevision',
  'sourceBundleSha256',
  'scopeRegistryRef',
  'execution',
  'executionSha256',
  'profile',
  'assessment',
  'claims',
  'sources',
  'sharedParts',
};

final _sha256Hex = RegExp(r'^[0-9a-f]{64}$');

bool _exactKeys(dynamic value, Set<String> keys) =>
    value is Map<String, dynamic> &&
    value.length == keys.length &&
    keys.containsAll(value.keys);

/// Checks one shared pin part against its public schema definition.
void validateCatalogMuscleSharedPart(String key, dynamic part) {
  switch (key) {
    case 'anatomy':
      publicMuscleSchema.validate(
        part,
        pointer: r'#/$defs/bundle/properties/anatomy',
      );
    case 'semanticMap':
      publicMuscleSchema.validate(
        part,
        pointer: r'#/$defs/bundle/properties/semantic_map',
      );
    case 'scopeDefinition':
      publicScopeRegistrySchema.validate(part, pointer: r'#/$defs/scope');
    case 'measurementDefinition':
      publicCatalogSchema.validate(
        part,
        pointer: r'#/$defs/measurement_profile',
      );
    default:
      throw const CatalogFormatException('Unknown shared muscle part');
  }
}

/// Checks the closed shape of a stored version 3 pin: its exact key set and
/// constants, the public schema of `profile`, `claims` and `sources`, the
/// reduced assessment and that the cited claims and sources are exactly the
/// ones the relationships reach. Selection bindings and shared parts are
/// checked by the caller.
void validateCatalogMusclePin(Map<String, dynamic> pin) {
  final shared = pin['sharedParts'], assessment = pin['assessment'];
  if (!_exactKeys(pin, catalogMusclePinKeys) ||
      pin['format'] != 'alkion-muscle-pin' ||
      pin['version'] is! int ||
      pin['version'] != 3 ||
      pin['catalogNamespace'] != 'alkion-exercises' ||
      pin['sourceNamespace'] != 'alkion.exercise-catalog' ||
      ![
        pin['sourceCatalogSha256'],
        pin['sourceBundleSha256'],
        pin['executionSha256'],
      ].every((v) => v is String && _sha256Hex.hasMatch(v)) ||
      !_exactKeys(shared, catalogMuscleSharedParts) ||
      !(shared as Map).values.every(
        (v) => v is String && _sha256Hex.hasMatch(v),
      ) ||
      !_exactKeys(assessment, const {'id', 'assessment_status'}) ||
      pin['execution'] is! Map<String, dynamic> ||
      pin['claims'] is! List ||
      pin['sources'] is! List) {
    throw const CatalogFormatException('Invalid muscle pin');
  }
  publicCatalogSchema.validate(
    pin['catalogRevision'],
    pointer: r'#/$defs/revision',
  );
  publicMuscleSchema
    ..validate(pin['sourceRevision'], pointer: r'#/$defs/id')
    ..validate(
      pin['scopeRegistryRef'],
      pointer: r'#/$defs/bundle/properties/scope_registry_ref',
    )
    ..validate(pin['profile'], pointer: r'#/$defs/profile')
    ..validate(
      assessment['assessment_status'],
      pointer: r'#/$defs/assessment/properties/assessment_status',
    );
  final claims = <String, Map<String, dynamic>>{},
      sources = <String, Map<String, dynamic>>{};
  for (final (rows, index, pointer) in [
    (pin['claims'] as List, claims, r'#/$defs/claim'),
    (pin['sources'] as List, sources, r'#/$defs/source'),
  ]) {
    String? previous;
    for (final row in rows) {
      publicMuscleSchema.validate(row, pointer: pointer);
      final id = (row as Map<String, dynamic>)['id'] as String;
      if (previous != null && previous.compareTo(id) >= 0) {
        throw const CatalogFormatException('Unsorted muscle pin evidence');
      }
      previous = id;
      index[id] = row;
    }
  }
  final profile = pin['profile'] as Map<String, dynamic>;
  final cited = {
    for (final r in profile['relationships'] as List) ...r['claim_ids'] as List,
  };
  if (assessment['id'] != profile['assessment_id'] ||
      cited.length != claims.length ||
      !claims.keys.every(cited.contains) ||
      !_sameIds(sources.keys, {
        for (final c in claims.values) c['source_id'],
      })) {
    throw const CatalogFormatException('Incomplete muscle pin evidence');
  }
}

bool _sameIds(Iterable<dynamic> a, Iterable<dynamic> b) {
  final first = a.toSet(), second = b.toSet();
  return first.length == second.length && first.containsAll(second);
}

/// Whether [row]'s `kind` and `role` agree: strength rows name a role, every
/// other kind names none.
bool catalogMuscleRoleValid(Map<String, dynamic> row) =>
    row['kind'] == 'strength'
    ? ['primary', 'secondary', 'stabilizer'].contains(row['role'])
    : [
            'stretch_target',
            'mobility_target',
            'conditioning_participation',
          ].contains(row['kind']) &&
          row['role'] == null;

/// Frozen copies of shared parts with their digests, keyed by the caller's
/// part object: one read resolves many pins that name the same parts, and
/// each is hashed once. The copy is hashed, so later caller mutation cannot
/// change what was checked.
final _checkedParts = Expando<(Map<String, dynamic>, String)>();

Map<String, dynamic> _checkedPart(dynamic part, String digest) {
  if (part is! Map<String, dynamic>) {
    throw const CatalogFormatException('Muscle pin part mismatch');
  }
  final (frozen, hash) = _checkedParts[part] ??= () {
    final copy = catalogFrozen(part) as Map<String, dynamic>;
    return (copy, catalogHash(catalogCanonicalJson(copy)));
  }();
  if (hash != digest) {
    throw const CatalogFormatException('Muscle pin part digest mismatch');
  }
  return frozen;
}

/// A deeply frozen copy of a decoded shared [part], registered as its own
/// checked copy, so [CatalogMuscleProfile.fromPin] neither copies nor hashes
/// it again. `fromPin` still compares the recorded hash with the digest its
/// pin names on every use.
Map<String, dynamic> catalogFrozenSharedPart(Map<String, dynamic> part) {
  final frozen = catalogFrozen(part) as Map<String, dynamic>;
  _checkedParts[frozen] = (frozen, catalogHash(catalogCanonicalJson(frozen)));
  return frozen;
}

/// Strength roles never apply to stretch, mobility or conditioning participation.
enum CatalogMuscleKind {
  strength,
  stretchTarget,
  mobilityTarget,
  conditioningParticipation,
}

enum CatalogMuscleRole { primary, secondary, stabilizer }

enum CatalogMuscleCoverage { unknown, partial, complete }

enum CatalogMuscleConfidence { unassessed, low, moderate, high }

enum CatalogMuscleEvidenceBasis {
  direct,
  biomechanicalInference,
  legacyUnavailable,
}

final class CatalogAssessedRelationship {
  CatalogAssessedRelationship.fromJson(Map<String, dynamic> json)
    : raw = Map.unmodifiable(json),
      anatomyNodeId = json['anatomy_node_id'] as String,
      kind = switch (json['kind']) {
        'strength' => CatalogMuscleKind.strength,
        'stretch_target' => CatalogMuscleKind.stretchTarget,
        'mobility_target' => CatalogMuscleKind.mobilityTarget,
        'conditioning_participation' =>
          CatalogMuscleKind.conditioningParticipation,
        _ => throw const CatalogFormatException('Unknown relationship kind'),
      },
      role = json['role'] == null
          ? null
          : CatalogMuscleRole.values.byName(json['role'] as String);
  final Map<String, dynamic> raw;
  final String anatomyNodeId;
  final CatalogMuscleKind kind;
  final CatalogMuscleRole? role;
  String? get confidence => raw['confidence'] as String?;
  CatalogMuscleConfidence? get confidenceLevel => confidence == null
      ? null
      : CatalogMuscleConfidence.values.byName(confidence!);
  CatalogMuscleEvidenceBasis get basis => switch (evidenceBasis) {
    'direct' => CatalogMuscleEvidenceBasis.direct,
    'biomechanical_inference' =>
      CatalogMuscleEvidenceBasis.biomechanicalInference,
    _ => CatalogMuscleEvidenceBasis.legacyUnavailable,
  };
  String? get evidenceBasis => raw['evidence_basis'] as String?;
  List<String> get claimIds =>
      List<String>.from(raw['claim_ids'] as List? ?? const []);
}

final class CatalogAnatomyNode {
  CatalogAnatomyNode.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      parentId = json['parent_id'] as String?,
      names = Map.unmodifiable(Map<String, String>.from(json['names'] as Map));
  final String id;
  final String? parentId;
  final Map<String, String> names;
}

final class CatalogSemanticMapping {
  CatalogSemanticMapping.fromJson(Map<String, dynamic> json)
    : anatomyNodeId = json['anatomy_node_id'] as String,
      regionIds = List.unmodifiable(
        (json['render_region_ids'] as List).cast<String>(),
      );
  final String anatomyNodeId;
  final List<String> regionIds;
}

/// Immutable consumer snapshot of one variant's muscle profile.
///
/// A version 3 pin ([CatalogMuscleProfile.fromPin]) keeps its shared parts
/// (`anatomy`, `semanticMap`, `scopeDefinition`, `measurementDefinition`)
/// outside the pin, referenced by digest; [toJson] is exactly the pin, which
/// the selection's `musclePinDigest` hashes. Stored version 2 pins, legacy
/// profiles and synthetic test profiles carry the same parts inline
/// ([CatalogMuscleProfile.fromSnapshot]).
final class CatalogMuscleProfile {
  factory CatalogMuscleProfile.fromSnapshot(Map<String, dynamic> snapshot) {
    final frozen = catalogFrozen(snapshot) as Map<String, dynamic>;
    return CatalogMuscleProfile._(frozen, frozen);
  }

  /// A stored version 3 [pin] with its resolved [shared] parts, keyed as in
  /// the pin's `sharedParts`. The pin is checked here
  /// ([validateCatalogMusclePin]), each part must hash to the digest the pin
  /// names, and the scope and measurement parts are bound to the pin. The
  /// caller checks each part's schema ([validateCatalogMuscleSharedPart]).
  factory CatalogMuscleProfile.fromPin(
    Map<String, dynamic> pin,
    Map<String, dynamic> shared,
  ) {
    validateCatalogMusclePin(pin);
    final digests = pin['sharedParts'] as Map<String, dynamic>;
    if (!_exactKeys(shared, catalogMuscleSharedParts)) {
      throw const CatalogFormatException('Muscle pin part mismatch');
    }
    final parts = Map<String, dynamic>.unmodifiable({
      for (final key in catalogMuscleSharedParts)
        key: _checkedPart(shared[key], digests[key] as String),
    });
    final frozen = catalogFrozen(pin) as Map<String, dynamic>;
    final scopeRef = catalogObject(
      catalogObject(frozen['profile'], 'profile')['scope_ref'],
      'scope_ref',
    );
    final scope = catalogObject(parts['scopeDefinition'], 'scope');
    final measurement = catalogObject(
      parts['measurementDefinition'],
      'measurement',
    );
    if (digests['scopeDefinition'] != scopeRef['sha256'] ||
        scope['id'] != scopeRef['id'] ||
        scope['revision'] != scopeRef['revision'] ||
        measurement['key'] !=
            catalogObject(
              frozen['execution'],
              'execution',
            )['measurement_profile']) {
      throw const CatalogFormatException('Muscle pin part mismatch');
    }
    return CatalogMuscleProfile._(frozen, parts);
  }

  CatalogMuscleProfile._(Map<String, dynamic> snapshot, this._parts)
    : snapshot = Map.unmodifiable(snapshot),
      profile = Map.unmodifiable(catalogObject(snapshot['profile'], 'profile')),
      assessment = Map.unmodifiable(
        catalogObject(snapshot['assessment'], 'assessment'),
      ),
      anatomy = Map.unmodifiable({
        for (final row in catalogList(
          catalogObject(_parts['anatomy'], 'anatomy')['nodes'],
          'nodes',
        ))
          (row as Map<String, dynamic>)['id'] as String:
              CatalogAnatomyNode.fromJson(row),
      }),
      mappings = List.unmodifiable([
        for (final row in catalogList(
          catalogObject(_parts['semanticMap'], 'map')['mappings'],
          'mappings',
        ))
          CatalogSemanticMapping.fromJson(catalogObject(row, 'mapping')),
      ]),
      relationships = List.unmodifiable([
        for (final row in catalogList(
          catalogObject(snapshot['profile'], 'profile')['relationships'],
          'relationships',
        ))
          CatalogAssessedRelationship.fromJson(
            catalogObject(row, 'relationship'),
          ),
      ]);

  /// The stored pin (version 3) or the inline snapshot (version 2, legacy).
  final Map<String, dynamic> snapshot, profile, assessment;
  final Map<String, dynamic> _parts;
  final Map<String, CatalogAnatomyNode> anatomy;
  final List<CatalogSemanticMapping> mappings;
  final List<CatalogAssessedRelationship> relationships;
  int? get version => snapshot['version'] as int?;
  String? get id => profile['id'] as String?;
  int? get revision => profile['revision'] as int?;
  String get coverage => profile['coverage'] as String;
  CatalogMuscleCoverage get coverageStatus =>
      CatalogMuscleCoverage.values.byName(coverage);
  String get assessmentStatus => assessment['assessment_status'] as String;
  Map<String, dynamic>? get scope =>
      profile['scope_ref'] as Map<String, dynamic>?;
  Map<String, dynamic>? get scopeDefinition =>
      _parts['scopeDefinition'] as Map<String, dynamic>?;

  /// The catalog measurement profile row the execution was assessed with.
  /// Null for legacy profiles, which never carried it.
  Map<String, dynamic>? get measurementDefinition =>
      _parts['measurementDefinition'] as Map<String, dynamic>?;
  Map<String, dynamic>? get scopeRegistryRef =>
      snapshot['scopeRegistryRef'] as Map<String, dynamic>?;

  /// Digests of the shared parts, keyed as [catalogMuscleSharedParts]. Only a
  /// version 3 pin has them.
  Map<String, String>? get sharedPartDigests {
    final digests = snapshot['sharedParts'] as Map<String, dynamic>?;
    return digests == null ? null : Map.unmodifiable(digests.cast());
  }

  /// One shared part by its [catalogMuscleSharedParts] key.
  Map<String, dynamic>? sharedPart(String key) =>
      _parts[key] as Map<String, dynamic>?;
  String get anatomyRevision =>
      catalogObject(_parts['anatomy'], 'anatomy')['revision'] as String;
  String? get semanticMapRevision =>
      catalogObject(_parts['semanticMap'], 'map')['revision'] as String?;
  List<Map<String, dynamic>> get regions => [
    for (final r
        in catalogObject(_parts['semanticMap'], 'map')['regions'] as List)
      catalogObject(r, 'region'),
  ];
  List<Map<String, dynamic>> get claims => [
    for (final r in snapshot['claims'] as List) catalogObject(r, 'claim'),
  ];
  List<Map<String, dynamic>> get sources => [
    for (final r in snapshot['sources'] as List) catalogObject(r, 'source'),
  ];
  bool get isLegacy => snapshot['legacy'] == true;
  String get sourceBundleDigest => snapshot['sourceBundleSha256'] as String;
  String get sourceNamespace => snapshot['sourceNamespace'] as String;
  String get sourceRevision => snapshot['sourceRevision'] as String;
  String get executionSha256 => snapshot['executionSha256'] as String;
  Map<String, dynamic> get execution =>
      catalogObject(snapshot['execution'], 'execution');
  Map<String, dynamic> toJson() => Map.from(snapshot);
}

Map<String, dynamic> catalogExecutionSnapshot(Map<String, dynamic> row) => {
  for (final key in [
    'family_id',
    'equipment_kind',
    'facets',
    'measurement_profile',
  ])
    key: row[key],
  'variant_id': row['id'],
  'variant_revision': row['revision'],
};

/// The catalog hash excludes labels and the muscle pointer; measurement meaning
/// includes complete definitions, as the public catalog ships them.
String catalogExecutionCatalogHash(Map<String, dynamic> catalog) {
  countCatalogExecutionHash();
  final executions =
      [
        for (final row in catalog['variants'] as List)
          catalogExecutionSnapshot(catalogObject(row, 'variant')),
      ]..sort(
        (a, b) =>
            (a['variant_id'] as String).compareTo(b['variant_id'] as String),
      );
  final measurements = [
    for (final row in catalog['measurement_profiles'] as List)
      catalogObject(row, 'measurement'),
  ]..sort((a, b) => (a['key'] as String).compareTo(b['key'] as String));
  return catalogHash(
    catalogCanonicalJson({
      'namespace': 'alkion-exercises',
      'executions': executions,
      'measurement_definitions': measurements,
    }),
  );
}

/// The public muscle bundle (`muscles.json`, `alkion-public-muscle-bundle` 1)
/// read against its public catalog and trusted scope registry
/// (`muscle-scopes.json`, `alkion-public-muscle-scope-registry` 1).
final class CatalogMuscleBundle {
  CatalogMuscleBundle._(this.raw, this.digest, this.profiles);
  final Map<String, dynamic> raw;
  final String digest;
  final Map<String, CatalogMuscleProfile> profiles;

  /// [catalog] is the decoded public catalog, already checked against its
  /// schema; [catalogDigest] is the SHA-256 of its file bytes.
  factory CatalogMuscleBundle.fromBytes(
    List<int> bytes,
    Map<String, dynamic> catalog,
    List<int> trustedScopeRegistryBytes,
    String catalogDigest,
  ) {
    final digest = catalogFileSha256(bytes);
    final ref = _reference(catalog, digest);
    final root = catalogObject(catalogFileJson(bytes), 'muscle bundle');
    final registry = catalogObject(
      catalogFileJson(trustedScopeRegistryBytes),
      'trusted scope registry',
    );
    return CatalogMuscleBundle._verify(
      root,
      digest,
      ref,
      catalog,
      registry,
      catalogDigest,
      null,
    );
  }

  /// The bundle [CatalogMuscleBundle.fromBytes] reads, from the muscle file
  /// [root] and [trustedScopeRegistry] already decoded once and [digest],
  /// the SHA-256 of the muscle file's bytes. Every check runs in the same
  /// order, and the decoded values are only read. [executionCatalogSha256]
  /// is [catalogExecutionCatalogHash] of [catalog] when the caller has
  /// computed it in this load; otherwise it is computed here.
  factory CatalogMuscleBundle.fromDecoded(
    Map<String, dynamic> root, {
    required String digest,
    required Map<String, dynamic> catalog,
    required Map<String, dynamic> trustedScopeRegistry,
    required String catalogDigest,
    String? executionCatalogSha256,
  }) {
    final ref = _reference(catalog, digest);
    return CatalogMuscleBundle._verify(
      root,
      digest,
      ref,
      catalog,
      trustedScopeRegistry,
      catalogDigest,
      executionCatalogSha256,
    );
  }

  /// The catalog's muscle reference, which must name this namespace and the
  /// muscle file's [digest].
  static Map<String, dynamic> _reference(
    Map<String, dynamic> catalog,
    String digest,
  ) {
    final ref = catalogObject(
      catalog['muscle_bundle_ref'],
      'muscle_bundle_ref',
    );
    if (ref['namespace'] != 'alkion.exercise-catalog' ||
        ref['sha256'] != digest) {
      throw const CatalogFormatException('Muscle bundle reference mismatch');
    }
    return ref;
  }

  static CatalogMuscleBundle _verify(
    Map<String, dynamic> root,
    String digest,
    Map<String, dynamic> ref,
    Map<String, dynamic> catalog,
    Map<String, dynamic> registry,
    String catalogDigest,
    String? executionCatalogSha256,
  ) {
    publicScopeRegistrySchema.validate(registry);
    publicMuscleSchema.validate(root);
    if (root['revision'] != ref['revision'] ||
        root['namespace'] != ref['namespace']) {
      throw const CatalogFormatException('Muscle bundle revision mismatch');
    }
    final binding = catalogObject(root['catalog_binding'], 'catalog_binding');
    final executionHash =
        executionCatalogSha256 ?? catalogExecutionCatalogHash(catalog);
    if (binding['catalog_revision'] != catalog['catalog_revision'] ||
        binding['execution_catalog_sha256'] != executionHash) {
      throw const CatalogFormatException('Muscle execution catalog mismatch');
    }
    Map<String, Map<String, dynamic>> index(
      dynamic rows,
      String at, [
      String key = 'id',
    ]) {
      final result = <String, Map<String, dynamic>>{};
      for (final value in catalogList(rows, at)) {
        final row = catalogObject(value, at),
            id = catalogString((value as Map)[key], at);
        if (result.containsKey(id)) {
          throw CatalogFormatException('Duplicate $at identity');
        }
        result[id] = row;
      }
      return result;
    }

    final registryRef = catalogObject(
      root['scope_registry_ref'],
      'scope registry ref',
    );
    if (registryRef['revision'] != registry['revision'] ||
        registryRef['sha256'] != catalogHash(catalogCanonicalJson(registry))) {
      throw const CatalogFormatException('Trusted scope registry mismatch');
    }
    final scopes = <String, Map<String, dynamic>>{};
    for (final value in registry['scopes'] as List) {
      final row = catalogObject(value, 'scope');
      final key = '${row['id']}:${row['revision']}';
      if (scopes.containsKey(key)) {
        throw const CatalogFormatException('Duplicate scope revision');
      }
      scopes[key] = row;
    }
    final anatomy = catalogObject(root['anatomy'], 'anatomy');
    final nodes = index(anatomy['nodes'], 'nodes');
    for (final node in nodes.values) {
      var parent = node['parent_id'];
      final seen = <String>{node['id']};
      while (parent != null) {
        if (!nodes.containsKey(parent) || !seen.add(parent as String)) {
          throw const CatalogFormatException('Invalid anatomy parent');
        }
        parent = nodes[parent]!['parent_id'];
      }
    }
    final map = catalogObject(root['semantic_map'], 'semantic map');
    final regions = index(map['regions'], 'regions');
    final mapped = <String>{};
    for (final value in map['mappings'] as List) {
      final row = catalogObject(value, 'mapping');
      if (!nodes.containsKey(row['anatomy_node_id']) ||
          !mapped.add(row['anatomy_node_id']) ||
          !(row['render_region_ids'] as List).every(regions.containsKey)) {
        throw const CatalogFormatException('Invalid semantic mapping');
      }
    }
    final sources = index(root['sources'], 'sources'),
        claims = index(root['claims'], 'claims'),
        assessments = index(root['assessments'], 'assessments'),
        variants = index(catalog['variants'], 'variants');
    final executions = <String, (Map<String, dynamic>, String)>{
      for (final v in variants.values)
        v['id'] as String: (() {
          final execution = catalogExecutionSnapshot(v);
          return (execution, catalogHash(catalogCanonicalJson(execution)));
        })(),
    };
    bool boundTo(Map<String, dynamic> row, String variantId) =>
        executions[variantId] != null &&
        row['variant_id'] == variantId &&
        row['variant_revision'] == variants[variantId]!['revision'] &&
        row['execution_sha256'] == executions[variantId]!.$2;
    for (final claim in claims.values) {
      final node = claim['anatomy_node_id'];
      if (!sources.containsKey(claim['source_id']) ||
          (node != null && !nodes.containsKey(node))) {
        throw const CatalogFormatException('Invalid evidence reference');
      }
      if (node != null && claim['granularity'] != nodes[node]!['kind']) {
        throw const CatalogFormatException('Unsupported claim granularity');
      }
      if (claim['claim_kind'] == 'anatomy_action') {
        if (claim['variant_id'] != null ||
            claim['variant_revision'] != null ||
            claim['execution_sha256'] != null ||
            node == null ||
            claim['kind'] != null ||
            claim['role'] != null) {
          throw const CatalogFormatException(
            'General anatomy claim asserts execution role',
          );
        }
      } else {
        if (claim['variant_id'] is! String ||
            !boundTo(claim, claim['variant_id'] as String)) {
          throw const CatalogFormatException('Evidence execution mismatch');
        }
        if (claim['claim_kind'] == 'execution_mechanics') {
          if (node != null ||
              claim['kind'] != null ||
              claim['role'] != null ||
              claim['granularity'] != 'movement_only') {
            throw const CatalogFormatException(
              'Mechanics claim asserts anatomical role',
            );
          }
        } else if (node == null || !catalogMuscleRoleValid(claim)) {
          throw const CatalogFormatException(
            'Invalid relationship claim kind or role',
          );
        }
      }
    }
    // Every scope a profile uses is checked once: its anatomy revision, cells
    // and execution bindings, and its canonical digest.
    final scopeHashes = HashMap<Object, String>.identity();
    final scopeCells =
        HashMap<Object, Map<String, Map<String, dynamic>>>.identity();
    Map<String, Map<String, dynamic>> checkedScope(Map<String, dynamic> scope) {
      final known = scopeCells[scope];
      if (known != null) return known;
      final cells = index(scope['cells'], 'scope cells');
      final actions = (scope['applicable_actions'] as List).toSet();
      final bound = <String>{};
      if (scope['anatomy_revision'] != anatomy['revision'] ||
          !cells.values.every(
            (c) =>
                nodes.containsKey(c['anatomy_node_id']) &&
                catalogMuscleRoleValid(c) &&
                actions.contains(c['action']),
          ) ||
          !(scope['execution_bindings'] as List).every(
            (b) =>
                bound.add('${b['variant_id']}:${b['variant_revision']}') &&
                boundTo(b as Map<String, dynamic>, b['variant_id'] as String),
          )) {
        throw const CatalogFormatException('Invalid trusted scope');
      }
      scopeHashes[scope] = catalogHash(catalogCanonicalJson(scope));
      return scopeCells[scope] = cells;
    }

    final measurements = {
      for (final row in catalog['measurement_profiles'] as List)
        (row as Map<String, dynamic>)['key'] as String: row,
    };
    final freezer = _CatalogSnapshotFreezer();
    final partHashes = HashMap<Object, String>.identity();
    String partHash(Object part) =>
        partHashes[part] ??= catalogHash(catalogCanonicalJson(part));
    final profiles = <String, CatalogMuscleProfile>{};
    final profileIds = <String>{};
    for (final value in root['profiles'] as List) {
      final p = catalogObject(value, 'profile');
      final variantId = p['variant_id'] as String;
      final variant = variants[variantId];
      final a = assessments[p['assessment_id']];
      if (variant == null ||
          profiles.containsKey(variantId) ||
          !profileIds.add(p['id']) ||
          !boundTo(p, variantId) ||
          a == null ||
          !boundTo(a, variantId) ||
          a['profile_id'] != p['id'] ||
          a['profile_revision'] != p['revision'] ||
          a['profile_sha256'] != catalogHash(catalogCanonicalJson(p)) ||
          a['catalog_revision'] != catalog['catalog_revision'] ||
          a['execution_catalog_sha256'] != executionHash ||
          a['anatomy_revision'] != anatomy['revision'] ||
          catalogCanonicalJson(a['scope_ref']) !=
              catalogCanonicalJson(p['scope_ref']) ||
          (a['assessment_status'] == 'pending' && p['coverage'] != 'unknown')) {
        throw const CatalogFormatException('Invalid assessment binding');
      }
      final (execution, hash) = executions[variantId]!;
      final scopeRef = catalogObject(p['scope_ref'], 'scope ref'),
          scope = scopes['${scopeRef['id']}:${scopeRef['revision']}'];
      if (scope == null) {
        throw const CatalogFormatException('Untrusted profile scope');
      }
      final cells = checkedScope(scope);
      if (scopeHashes[scope] != scopeRef['sha256'] ||
          !(scope['execution_bindings'] as List).any(
            (b) => boundTo(b as Map<String, dynamic>, variantId),
          )) {
        throw const CatalogFormatException('Untrusted profile scope');
      }
      final facets = catalogObject(variant['facets'], 'execution facets');
      final laterality = facets['side'] ?? facets['laterality'];
      final expectedSide = ['bilateral', 'left', 'right'].contains(laterality)
          ? laterality
          : 'unspecified';
      if (p['side_scope'] != expectedSide) {
        throw const CatalogFormatException(
          'Muscle side scope exceeds execution',
        );
      }
      final relationships = p['relationships'] as List;
      if (relationships.isEmpty != (p['coverage'] == 'unknown')) {
        throw const CatalogFormatException(
          'Coverage does not match admitted relationships',
        );
      }
      final relationshipIds = <String>{},
          relationshipCells = <String>{},
          usedClaims = <String>{};
      for (final value in relationships) {
        final r = catalogObject(value, 'relationship');
        final cell = cells[r['cell_id']];
        if (cell == null ||
            cell['anatomy_node_id'] != r['anatomy_node_id'] ||
            cell['kind'] != r['kind'] ||
            cell['role'] != r['role'] ||
            !relationshipIds.add(r['id']) ||
            !relationshipCells.add(r['cell_id']) ||
            !nodes.containsKey(r['anatomy_node_id']) ||
            !catalogMuscleRoleValid(r)) {
          throw const CatalogFormatException('Invalid relationship');
        }
        final evidence = <Map<String, dynamic>>[];
        for (final id in r['claim_ids'] as List) {
          final c = claims[id];
          if (c == null ||
              c['support_status'] != 'supports' ||
              c['access_result'] != 'accessible' ||
              sources[c['source_id']]!['publication_status'] != 'current') {
            throw const CatalogFormatException('Invalid supporting claim');
          }
          if (c['claim_kind'] != 'anatomy_action' && !boundTo(c, variantId)) {
            throw const CatalogFormatException('Evidence execution mismatch');
          }
          usedClaims.add(id as String);
          evidence.add(c);
        }
        if (r['evidence_basis'] == 'direct' &&
            !evidence.any(
              (c) =>
                  c['claim_kind'] == 'execution_relationship' &&
                  c['anatomy_node_id'] == r['anatomy_node_id'] &&
                  c['kind'] == r['kind'] &&
                  c['role'] == r['role'] &&
                  c['action'] == cell['action'] &&
                  c['exact_setup_match'] == true,
            )) {
          throw const CatalogFormatException(
            'Missing direct relationship claim',
          );
        }
        if (r['evidence_basis'] == 'biomechanical_inference' &&
            (!evidence.any(
                  (c) =>
                      c['claim_kind'] == 'execution_mechanics' &&
                      c['action'] == cell['action'],
                ) ||
                !evidence.any(
                  (c) =>
                      c['claim_kind'] == 'anatomy_action' &&
                      c['anatomy_node_id'] == r['anatomy_node_id'] &&
                      c['action'] == cell['action'],
                ))) {
          throw const CatalogFormatException('Missing inference evidence');
        }
        if (r['confidence'] == 'high' &&
            {
                  for (final c in evidence)
                    sources[c['source_id']]!['publisher_id'],
                }.length <
                2) {
          throw const CatalogFormatException('Unsupported high confidence');
        }
      }
      final measurement = measurements[execution['measurement_profile']];
      if (measurement == null) {
        throw const CatalogFormatException('Unknown measurement profile');
      }
      final selectedClaims = [for (final id in usedClaims) claims[id]!]
        ..sort((x, y) => (x['id'] as String).compareTo(y['id'] as String));
      final sourceIds = {for (final c in selectedClaims) c['source_id']};
      final selectedSources = [for (final id in sourceIds) sources[id]!]
        ..sort((x, y) => (x['id'] as String).compareTo(y['id'] as String));
      final shared = {
        'anatomy': anatomy,
        'measurementDefinition': measurement,
        'scopeDefinition': scope,
        'semanticMap': map,
      };
      profiles[variantId] = CatalogMuscleProfile._(
        freezer.freeze({
              'format': 'alkion-muscle-pin',
              'version': 3,
              'catalogNamespace': 'alkion-exercises',
              'catalogRevision': catalog['catalog_revision'],
              'sourceCatalogSha256': catalogDigest,
              'sourceNamespace': root['namespace'],
              'sourceRevision': root['revision'],
              'sourceBundleSha256': digest,
              'scopeRegistryRef': registryRef,
              'execution': execution,
              'executionSha256': hash,
              'profile': p,
              'assessment': {
                'id': a['id'],
                'assessment_status': a['assessment_status'],
              },
              'claims': selectedClaims,
              'sources': selectedSources,
              'sharedParts': {
                for (final e in shared.entries) e.key: partHash(e.value),
              },
            })
            as Map<String, dynamic>,
        freezer.freeze(shared) as Map<String, dynamic>,
      );
    }
    if (profiles.length != variants.length ||
        assessments.length != profiles.length) {
      throw const CatalogFormatException('Incomplete muscle assessments');
    }
    return CatalogMuscleBundle._(
      Map.unmodifiable(root),
      digest,
      Map.unmodifiable(profiles),
    );
  }
}
