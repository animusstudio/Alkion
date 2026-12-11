import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/domain/evidence.dart';
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/store/local_store.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../catalog/catalog_fixture.dart';
import '../catalog/muscle_fixture.dart';

// Startup muscle resolve A2: moving recorded muscle resolution onto the
// store's connection worker, and caching its successes per generation, keeps
// every CatalogMuscleResolution value and reason. `_reference` below is the
// implementation as it was before that change, copied verbatim and kept only
// here; each case compares it with the production call, first and repeated
// (cached) calls, alone and together, recorded and with current assessment.
// Synthetic catalogs and stores only.

// ---------------------------------------------------------------------------
// Reference: CatalogExecutionRepository.resolveMuscles before T1, verbatim,
// as public catalog part A left it (version 3 pins read their shared parts,
// each verified by digest; the isolate-wide verified-part cache, a pure
// optimisation, is left out).
// ---------------------------------------------------------------------------

CatalogMuscleProfile _refLegacyMusclePin(
  Map<String, dynamic> pin,
  CatalogSelectionEvidence selection,
) {
  final execution = <String, dynamic>{
    'variant_id': pin['variantId'],
    'variant_revision': pin['variantRevision'],
    'family_id': pin['familyId'],
    'equipment_kind': pin['equipmentKind'],
    'facets': pin['facets'],
    'measurement_profile': (pin['measurementProfile'] as Map)['key'],
  };
  return CatalogMuscleProfile.fromSnapshot({
    'format': 'alkion-muscle-pin',
    'version': 2,
    'legacy': true,
    'sourceNamespace': selection.catalogNamespace,
    'sourceRevision': 'legacy-unavailable',
    'sourceBundleSha256': pin['bundleDigest'],
    'catalogNamespace': selection.catalogNamespace,
    'execution': execution,
    'executionSha256': catalogHash(catalogCanonicalJson(execution)),
    'profile': {
      'coverage': pin['muscleCoverage'],
      'relationships': [
        for (final r in pin['muscleRelationships'] as List)
          {
            'anatomy_node_id': r['anatomyNodeId'],
            'kind': 'strength',
            'role': r['role'],
          },
      ],
    },
    'assessment': {'assessment_status': 'legacy_unavailable'},
    'anatomy': {'revision': 'legacy-unavailable', 'nodes': <dynamic>[]},
    'semanticMap': {
      'revision': null,
      'regions': <dynamic>[],
      'mappings': <dynamic>[],
    },
    'claims': <dynamic>[],
    'sources': <dynamic>[],
  });
}

final class _RefDecodedPin {
  _RefDecodedPin(this.hash, this.fields);
  final String hash;
  final Map<String, dynamic> fields;
  CatalogMuscleProfile? profile;
}

final class _RefPinRead {
  _RefPinRead(List<Map<String, dynamic>> rows) {
    _add(rows);
  }
  final _namespaces = <Object?, List<Map<String, dynamic>>>{};
  final _ids = <(Object?, Object?), List<Map<String, dynamic>>>{};
  final _decoded = HashMap<Map<String, dynamic>, _RefDecodedPin?>.identity();
  final _shared = <(String, String), Map<String, dynamic>?>{};

  void _add(List<Map<String, dynamic>> rows) {
    for (final row in rows) {
      (_namespaces[row['namespace']] ??= []).add(row);
      (_ids[(row['namespace'], row['pin_id'])] ??= []).add(row);
    }
  }

  Future<void> loadShared(LocalRead tx) async {
    final digests = <String>{};
    for (final row in _namespaces[catalogMusclePinNamespace] ?? const []) {
      if (row['schema_version'] != catalogMusclePinSchema) continue;
      final parts = decode(row)?.fields['sharedParts'];
      if (parts is Map) digests.addAll(parts.values.whereType<String>());
    }
    digests.removeWhere(
      (digest) => _ids.containsKey((catalogMuscleSharedNamespace, digest)),
    );
    final missing = digests.toList();
    for (var offset = 0; offset < missing.length; offset += 250) {
      final chunk = missing.skip(offset).take(250).toList();
      _add(
        await tx.getAll(
          'SELECT * FROM catalog_pins WHERE profile_id=? AND namespace=? AND '
          'pin_id IN (${List.filled(chunk.length, '?').join(',')})',
          [tx.profileId, catalogMuscleSharedNamespace, ...chunk],
        ),
      );
    }
  }

  Map<String, dynamic>? shared(String key, String digest) =>
      _shared.putIfAbsent((key, digest), () {
        final rows = _ids[(catalogMuscleSharedNamespace, digest)];
        if (rows == null || rows.length != 1) return null;
        final row = rows.single, bytes = row['raw_bytes'];
        if (row['pin_id'] != digest ||
            row['digest'] != digest ||
            row['schema_version'] != catalogMuscleSharedSchema ||
            bytes is! List<int> ||
            sha256.convert(bytes).toString() != digest) {
          return null;
        }
        try {
          final fields = decodeCatalogBytes(bytes);
          validateCatalogMuscleSharedPart(key, fields);
          return catalogFrozenSharedPart(fields);
        } on Object {
          return null;
        }
      });

  List<Map<String, dynamic>> matching(CatalogSelectionEvidence selection) =>
      selection.musclePinDigest == null
      ? _namespaces['${selection.catalogNamespace}:execution'] ?? const []
      : _ids[(selection.musclePinNamespace, selection.musclePinDigest)] ??
            const [];

  _RefDecodedPin? decode(Map<String, dynamic> row) {
    if (_decoded.containsKey(row)) return _decoded[row];
    try {
      final bytes = (row['raw_bytes'] as List).cast<int>();
      return _decoded[row] = _RefDecodedPin(
        sha256.convert(bytes).toString(),
        decodeCatalogBytes(bytes),
      );
    } on Object {
      _decoded[row] = null;
      return null;
    }
  }
}

/// Public catalog part A's check of a stored version 2 profile, which
/// replaced the full muscle schema check on this path.
void _refCheckStoredV2Profile(Map<String, dynamic> pin) {
  final profile = pin['profile'];
  bool text(dynamic v) => v is String && v.isNotEmpty;
  final relationships = profile is Map ? profile['relationships'] : null;
  if (profile is! Map<String, dynamic> ||
      !text(profile['id']) ||
      profile['revision'] is! int ||
      !const {'unknown', 'partial', 'complete'}.contains(profile['coverage']) ||
      !const {
        'unspecified',
        'bilateral',
        'left',
        'right',
      }.contains(profile['side_scope']) ||
      relationships is! List ||
      relationships.isEmpty != (profile['coverage'] == 'unknown') ||
      !relationships.every(
        (r) =>
            r is Map<String, dynamic> &&
            text(r['anatomy_node_id']) &&
            catalogMuscleRoleValid(r) &&
            const {
              'unassessed',
              'low',
              'moderate',
              'high',
            }.contains(r['confidence']) &&
            const {
              'direct',
              'biomechanical_inference',
            }.contains(r['evidence_basis']),
      )) {
    throw const FormatException('Invalid stored muscle profile');
  }
}

CatalogMuscleResolution _refResolveRecorded(
  CatalogSelectionEvidence selection,
  _RefPinRead pins,
) {
  if (selection.variantId == null) {
    return const CatalogMuscleResolution(reason: 'unbound');
  }
  final explicit = selection.musclePinDigest != null;
  if (explicit &&
      (selection.musclePinNamespace != catalogMusclePinNamespace ||
          selection.catalogNamespace != 'alkion-exercises')) {
    return const CatalogMuscleResolution(reason: 'namespace_mismatch');
  }
  final candidates = <String, CatalogMuscleProfile>{};
  var corrupt = false;
  for (final row in pins.matching(selection)) {
    if (row['namespace'] !=
        (explicit
            ? selection.musclePinNamespace
            : '${selection.catalogNamespace}:execution')) {
      continue;
    }
    if (explicit && row['pin_id'] != selection.musclePinDigest) continue;
    try {
      final decoded = pins.decode(row);
      if (decoded == null) {
        corrupt = true;
        continue;
      }
      final hash = decoded.hash;
      final pin = decoded.fields;
      if (explicit) {
        final v3 = row['schema_version'] == catalogMusclePinSchema;
        if ((!v3 && row['schema_version'] != 'alkion-muscle-pin/2') ||
            hash != row['digest'] ||
            hash != row['pin_id'] ||
            hash != selection.musclePinDigest ||
            pin['format'] != 'alkion-muscle-pin' ||
            pin['version'] != (v3 ? 3 : 2) ||
            pin['catalogNamespace'] != selection.catalogNamespace ||
            pin['sourceCatalogSha256'] != selection.bundleDigest ||
            pin['sourceNamespace'] != 'alkion.exercise-catalog' ||
            pin['executionSha256'] != selection.executionSha256 ||
            (pin['execution'] as Map)['variant_id'] != selection.variantId ||
            (pin['execution'] as Map)['variant_revision'] !=
                selection.variantRevision ||
            catalogHash(catalogCanonicalJson(pin['execution'])) !=
                pin['executionSha256']) {
          corrupt = true;
          continue;
        }
        if (decoded.profile == null) {
          if (v3) {
            final digests = pin['sharedParts'];
            final shared = <String, dynamic>{
              if (digests is Map)
                for (final e in digests.entries)
                  if (e.key is String && e.value is String)
                    e.key as String: pins.shared(
                      e.key as String,
                      e.value as String,
                    ),
            };
            if (shared.values.any((part) => part == null)) {
              corrupt = true;
              continue;
            }
            decoded.profile = CatalogMuscleProfile.fromPin(pin, shared);
          } else {
            _refCheckStoredV2Profile(pin);
            decoded.profile = CatalogMuscleProfile.fromSnapshot(pin);
          }
        }
        if ((pin['profile'] as Map)['variant_id'] != selection.variantId ||
            (pin['profile'] as Map)['variant_revision'] !=
                selection.variantRevision ||
            (pin['profile'] as Map)['execution_sha256'] !=
                selection.executionSha256 ||
            (pin['execution'] as Map)['family_id'] != selection.familyId) {
          corrupt = true;
          continue;
        }
        candidates[hash] = decoded.profile!;
      } else {
        if (pin['variantId'] != selection.variantId ||
            pin['variantRevision'] != selection.variantRevision ||
            pin['bundleDigest'] != selection.bundleDigest) {
          continue;
        }
        if (row['schema_version'] != 'alkion-execution-pin/1' ||
            hash != row['digest'] ||
            hash != row['pin_id'] ||
            pin['familyId'] != selection.familyId ||
            catalogCanonicalJson(pin['measurementProfile']) !=
                catalogCanonicalJson(selection.profile.toJson()) ||
            pin['equipmentKind'] is! String ||
            pin['facets'] is! Map) {
          corrupt = true;
          continue;
        }
        candidates[hash] = decoded.profile ??= _refLegacyMusclePin(
          pin,
          selection,
        );
      }
    } on Object {
      corrupt = true;
    }
  }
  if (corrupt) return const CatalogMuscleResolution(reason: 'corrupt_pin');
  if (candidates.isEmpty) {
    return const CatalogMuscleResolution(reason: 'missing_pin');
  }
  if (candidates.length != 1) {
    return const CatalogMuscleResolution(reason: 'conflicting_pins');
  }
  return CatalogMuscleResolution(profile: candidates.values.single);
}

String? _refHistoryFailure(
  CatalogSelectionEvidence selection,
  Map<String, dynamic>? context,
  Map<String, dynamic>? binding,
) {
  if (context == null || context['deleted'] == 1) {
    return 'catalog_context_unavailable';
  }
  if (selection.bindingId != null &&
      (binding == null || binding['deleted'] == 1)) {
    return 'catalog_binding_unavailable';
  }
  try {
    final fields = decodeCatalogBytes(context['payload_bytes']!);
    final pinned = CatalogSelectionEvidence.fromJson(
      decodeCatalogBytes(fields['execution_bytes']!),
    );
    if (catalogCanonicalJson(pinned.toJson()) !=
        catalogCanonicalJson(selection.toJson())) {
      return 'catalog_context_mismatch';
    }
  } on Object {
    return 'catalog_context_corrupt';
  }
  if (selection.bindingId != null) {
    try {
      final fields = decodeCatalogBytes(binding!['payload_bytes']!);
      if (fields['exercise_id'] != selection.exerciseId ||
          fields['variant_id'] != selection.variantId ||
          fields['variant_revision'] != selection.variantRevision ||
          fields['bundle_digest'] != selection.bundleDigest ||
          fields['family_id'] != selection.familyId ||
          fields['catalog_namespace'] != selection.catalogNamespace ||
          fields['label_policy'] != selection.labelPolicy ||
          base64Encode(localBytes(selection.profile.toJson())) !=
              base64Encode(
                (fields['measurement_profile_bytes'] as List).cast<int>(),
              )) {
        return 'catalog_binding_mismatch';
      }
    } on Object {
      return 'catalog_binding_corrupt';
    }
  }
  return null;
}

Future<Map<String, CatalogMuscleResolution>> _reference(
  LocalDatabase db,
  List<CatalogSelectionEvidence> selections, {
  CatalogBundle? currentBundle,
  bool currentAssessment = false,
}) {
  String id(String key) => const Uuid().v5(
    Namespace.url.value,
    'alkion-catalog:${db.profileId}:$key',
  );
  return db.readTransaction((tx) async {
    final unique = {
      for (final selection in selections)
        selection.muscleResolutionKey: selection,
    };
    if (unique.isEmpty) return {};
    final rows = <Map<String, dynamic>>[];
    final explicitPins = {
      for (final selection in unique.values)
        if (selection.musclePinDigest != null)
          (selection.musclePinNamespace, selection.musclePinDigest),
    }.toList();
    for (var offset = 0; offset < explicitPins.length; offset += 250) {
      final chunk = explicitPins.skip(offset).take(250).toList();
      rows.addAll(
        await tx.getAll(
          'SELECT * FROM catalog_pins WHERE profile_id=? AND '
          '(${List.filled(chunk.length, '(namespace=? AND pin_id=?)').join(' OR ')})',
          [
            tx.profileId,
            for (final ref in chunk) ...[ref.$1, ref.$2],
          ],
        ),
      );
    }
    final legacyNamespaces = {
      for (final selection in unique.values)
        if (selection.musclePinDigest == null && selection.variantId != null)
          '${selection.catalogNamespace}:execution',
    };
    for (final namespace in legacyNamespaces) {
      rows.addAll(
        await tx.getAll(
          'SELECT * FROM catalog_pins WHERE profile_id=? AND namespace=?',
          [tx.profileId, namespace],
        ),
      );
    }
    final references = <(String, String, int)>{
      for (final selection in unique.values) ...[
        ('trackingContext', selection.contextId, selection.contextRevision),
        if (selection.bindingId != null)
          ('catalogBinding', selection.bindingId!, selection.bindingRevision!),
      ],
    }.toList();
    final history = <(String, String, int), Map<String, dynamic>>{};
    for (var offset = 0; offset < references.length; offset += 250) {
      final chunk = references.skip(offset).take(250).toList();
      for (final row in await tx.getAll(
        'SELECT kind,record_id,revision,payload_bytes,deleted FROM record_revisions '
        'WHERE profile_id=? AND (${List.filled(chunk.length, '(kind=? AND record_id=? AND revision=?)').join(' OR ')})',
        [
          tx.profileId,
          for (final ref in chunk) ...[ref.$1, ref.$2, ref.$3],
        ],
      )) {
        history[(
              row['kind'] as String,
              row['record_id'] as String,
              row['revision'] as int,
            )] =
            row;
      }
    }
    final pins = _RefPinRead(rows);
    await pins.loadShared(tx);
    return {
      for (final entry in unique.entries)
        entry.key: (() {
          final selection = entry.value;
          if (selection.variantId != null &&
              selection.exerciseId !=
                  id(
                    'exercise:${selection.catalogNamespace}:${selection.variantId}',
                  )) {
            return const CatalogMuscleResolution(
              reason: 'foreign_profile_or_namespace',
            );
          }
          final failure = _refHistoryFailure(
            selection,
            history[(
              'trackingContext',
              selection.contextId,
              selection.contextRevision,
            )],
            history[(
              'catalogBinding',
              selection.bindingId,
              selection.bindingRevision,
            )],
          );
          if (failure != null) {
            return CatalogMuscleResolution(
              reason: failure,
              currentAssessment: currentAssessment,
            );
          }
          final recorded = _refResolveRecorded(selection, pins);
          if (!currentAssessment) return recorded;
          final current = currentBundle?.muscleProfileFor(
            selection.variantId ?? '',
          );
          if (recorded.profile == null) {
            return CatalogMuscleResolution(
              reason: recorded.reason,
              currentAssessment: true,
            );
          }
          if (current == null) {
            return CatalogMuscleResolution(
              recordedProfile: recorded.profile,
              reason: 'current_unavailable',
              currentAssessment: true,
            );
          }
          if (selection.catalogNamespace != 'alkion-exercises' ||
              current.executionSha256 != recorded.profile!.executionSha256 ||
              (!current.isLegacy &&
                  !recorded.profile!.isLegacy &&
                  catalogCanonicalJson(current.measurementDefinition) !=
                      catalogCanonicalJson(
                        recorded.profile!.measurementDefinition,
                      ))) {
            return CatalogMuscleResolution(
              recordedProfile: recorded.profile,
              reason: 'incompatible_current_execution',
              currentAssessment: true,
            );
          }
          return CatalogMuscleResolution(
            profile: current,
            recordedProfile: recorded.profile,
            currentAssessment: true,
          );
        })(),
    };
  });
}

// ---------------------------------------------------------------------------

/// Every observable field of [resolution], profiles by canonical snapshot
/// and shared parts.
Map<String, Object?> describe(CatalogMuscleResolution resolution) => {
  'available': resolution.available,
  'reason': resolution.reason,
  'currentAssessment': resolution.currentAssessment,
  'profile': _describeProfile(resolution.profile),
  'recordedProfile': _describeProfile(resolution.recordedProfile),
};

String? _describeProfile(CatalogMuscleProfile? profile) => profile == null
    ? null
    : catalogCanonicalJson({
        'snapshot': profile.snapshot,
        for (final key in catalogMuscleSharedParts)
          key: profile.sharedPart(key),
      });

Map<String, Map<String, Object?>> describeAll(
  Map<String, CatalogMuscleResolution> results,
) => {
  for (final MapEntry(:key, :value) in results.entries) key: describe(value),
};

void main() {
  late Directory root;
  late LocalStore store;
  late CatalogExecutionRepository repo;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('alkion-muscle-equivalence-');
    store = await openStore(root, 'main');
    repo = CatalogExecutionRepository.local(store);
  });
  tearDown(() async {
    await store.close();
    await root.delete(recursive: true);
  });

  /// Inserts a raw `catalog_pins` row, as an import could.
  Future<void> insertPin(
    String namespace,
    String pinId,
    String digest,
    String schemaVersion,
    List<int> bytes,
  ) => store.writeTransaction(
    (tx) => tx.execute('INSERT INTO catalog_pins VALUES(?,?,?,?,?,?,?,?)', [
      store.profileId,
      namespace,
      pinId,
      digest,
      schemaVersion,
      Uint8List.fromList(bytes),
      utf8.encode('{}'),
      '2026-12-05T00:00:00Z',
    ]),
  );

  Future<Map<String, dynamic>> revision(
    String kind,
    String id,
    int rev,
  ) async => (await store.getOptional(
    'SELECT * FROM record_revisions WHERE kind=? AND record_id=? AND revision=?',
    [kind, id, rev],
  ))!;

  /// Records [changes] to [base] as new immutable context (and binding)
  /// revisions at [offset] past its own, as history would hold a different
  /// selection. The context payload names the changed selection; the binding
  /// payload is [binding] (default: the base binding with matching fields).
  /// [contextPayload] and [deleted] replace what is written.
  Future<CatalogSelectionEvidence> substitute(
    CatalogSelectionEvidence base,
    int offset, {
    Map<String, Object?> changes = const {},
    List<int>? contextPayload,
    List<int>? bindingPayload,
    bool deleteContext = false,
    bool deleteBinding = false,
  }) async {
    final selection = CatalogSelectionEvidence.fromJson({
      ...base.toJson(),
      ...changes,
      'contextRevision': base.contextRevision + offset,
      if (base.bindingId != null)
        'bindingRevision': base.bindingRevision! + offset,
    });
    final context = await revision(
      'trackingContext',
      base.contextId,
      base.contextRevision,
    );
    final binding = base.bindingId == null
        ? null
        : await revision(
            'catalogBinding',
            base.bindingId!,
            base.bindingRevision!,
          );
    await store.writeTransaction((tx) async {
      Future<void> write(
        Map<String, dynamic> row,
        int rev,
        List<int> payload,
        bool deleted,
      ) => tx.execute(
        'INSERT INTO record_revisions VALUES(?,?,?,?,?,?,?,?,?,?,?)',
        [
          store.profileId,
          row['kind'],
          row['record_id'],
          rev,
          deleted ? 1 : 0,
          row['layer'],
          Uint8List.fromList(payload),
          row['family'],
          row['operation_id'],
          row['source_revision_id'],
          row['created_at'],
        ],
      );
      await write(
        context,
        selection.contextRevision,
        contextPayload ??
            localBytes({
              ...decodeCatalogBytes(context['payload_bytes']!),
              'execution_bytes': localBytes(selection.toJson()).toList(),
            }),
        deleteContext,
      );
      if (binding != null) {
        await write(
          binding,
          selection.bindingRevision!,
          bindingPayload ??
              localBytes({
                ...decodeCatalogBytes(binding['payload_bytes']!),
                'bundle_digest': selection.bundleDigest,
                'catalog_namespace': selection.catalogNamespace,
              }),
          deleteBinding,
        );
      }
    });
    return selection;
  }

  /// Compares production and reference over [selections] with every bundle
  /// policy, each selection alone and all together, each call twice.
  Future<void> expectEquivalent(
    List<CatalogSelectionEvidence> selections,
    Map<String, CatalogBundle?> bundles, {
    String phase = '',
  }) async {
    for (final repeat in [1, 2]) {
      for (final group in [
        selections,
        for (final selection in selections) [selection],
        selections.reversed.toList(),
      ]) {
        final expected = describeAll(await _reference(store, group));
        expect(
          describeAll(await repo.resolveMuscles(group)),
          expected,
          reason: '$phase recorded, call $repeat',
        );
        for (final MapEntry(key: name, value: bundle) in bundles.entries) {
          final current = describeAll(
            await _reference(
              store,
              group,
              currentBundle: bundle,
              currentAssessment: true,
            ),
          );
          expect(
            describeAll(
              await repo.resolveMuscles(
                group,
                currentBundle: bundle,
                currentAssessment: true,
              ),
            ),
            current,
            reason: '$phase current $name, call $repeat',
          );
          // A bundle without current assessment is ignored, as before.
          expect(
            describeAll(
              await repo.resolveMuscles(group, currentBundle: bundle),
            ),
            expected,
            reason: '$phase recorded beside $name, call $repeat',
          );
        }
      }
    }
  }

  test('every recorded, current and refusal resolution is unchanged', () async {
    final fixture = SyntheticMuscleCatalog();
    final second = SyntheticMuscleCatalog(previous: fixture, role: 'secondary');
    final changed = syntheticCatalog();
    (changed['variants'] as List).first['facets'] = {'grip': 'supinated'};
    // The changed plain catalog moves the plain v1 execution, so its
    // recorded profile is no longer the current one.
    final bundles = <String, CatalogBundle?>{
      'none': null,
      'v1': fixture.loadV1(),
      'v2': fixture.load(),
      'v2-next': second.load(),
      'incompatible-v1': CatalogBundle.fromJsonString(jsonEncode(changed)),
    };

    // v1: the legacy execution namespace, then v2 explicit muscle pins.
    final legacy = (await repo.commitPrepared(
      await repo.prepareSelection(
        bundle: fixture.loadV1(),
        variantId: SyntheticMuscleCatalog.variantId,
        displayLabel: 'Synthetic legacy',
      ),
    )).selection;
    final v2 = (await repo.commitPrepared(
      await repo.prepareSelection(
        bundle: fixture.load(),
        variantId: SyntheticMuscleCatalog.variantId,
        displayLabel: 'Synthetic',
      ),
    )).selection;
    final v2Next = (await repo.commitPrepared(
      await repo.prepareSelection(
        bundle: second.load(),
        variantId: SyntheticMuscleCatalog.variantId,
        displayLabel: 'Synthetic next',
        setupId: 'synthetic-next-context',
      ),
    )).selection;
    final plainV1 = (await repo.commitPrepared(
      await repo.prepareSelection(
        bundle: CatalogBundle.fromJsonString(jsonEncode(syntheticCatalog())),
        variantId: CatalogBundle.fromJsonString(
          jsonEncode(syntheticCatalog()),
        ).variants.values.first.id,
        displayLabel: 'Synthetic curl',
        resistanceSource: 'external',
        loadConvention: 'reported_mass',
      ),
    )).selection;
    final custom = (await repo.commitPrepared(
      await repo.prepareSelection(
        displayLabel: 'Synthetic custom',
        customId: 'synthetic-custom',
        profile: CatalogMeasurementProfileEvidence.forKey('load_reps'),
      ),
    )).selection;

    // Another profile's selection is foreign here.
    final other = await openStore(root, 'other');
    late CatalogSelectionEvidence foreignProfile;
    try {
      final otherRepo = CatalogExecutionRepository.local(other);
      foreignProfile = (await otherRepo.commitPrepared(
        await otherRepo.prepareSelection(
          bundle: fixture.load(),
          variantId: SyntheticMuscleCatalog.variantId,
          displayLabel: 'Other profile',
        ),
      )).selection;
    } finally {
      await other.close();
    }
    final otherDigest = sha256
        .convert(utf8.encode('synthetic-other'))
        .toString();

    // Refusals: each reaches its own reason through recorded history.
    final cases = <String, CatalogSelectionEvidence>{
      'v1 legacy': legacy,
      'v1 plain': plainV1,
      'v2': v2,
      'v2 next revision': v2Next,
      'unbound': custom,
      'foreign profile': foreignProfile,
      'foreign namespace': CatalogSelectionEvidence.fromJson({
        ...v2.toJson(),
        'catalogNamespace': 'another-catalog',
      }),
      'context unavailable': CatalogSelectionEvidence.fromJson({
        ...v2.toJson(),
        'contextRevision': v2.contextRevision + 900,
      }),
      'binding unavailable': CatalogSelectionEvidence.fromJson({
        ...legacy.toJson(),
        'bindingRevision': legacy.bindingRevision! + 900,
      }),
      'context mismatch': CatalogSelectionEvidence.fromJson({
        ...v2.toJson(),
        'bundleDigest': 'f' * 64,
      }),
      'context deleted': await substitute(v2, 100, deleteContext: true),
      'binding deleted': await substitute(v2, 110, deleteBinding: true),
      'context corrupt': await substitute(v2, 120, contextPayload: [255]),
      'binding corrupt': await substitute(v2, 130, bindingPayload: [255]),
      'binding mismatch': await substitute(
        v2,
        140,
        bindingPayload: localBytes({
          ...decodeCatalogBytes(
            (await revision(
              'catalogBinding',
              v2.bindingId!,
              v2.bindingRevision!,
            ))['payload_bytes']!,
          ),
          'family_id': 'synthetic-other-family',
        }),
      ),
      'namespace mismatch': await substitute(
        v2,
        150,
        changes: {'musclePinNamespace': 'another-catalog:muscle'},
      ),
      'v2 missing pin': await substitute(
        v2,
        160,
        changes: {'musclePinDigest': otherDigest},
      ),
      'v2 corrupt pin': await substitute(
        v2,
        170,
        changes: {'musclePinDigest': 'b' * 64},
      ),
      'v2 wrong execution': await substitute(
        v2,
        180,
        changes: {'executionSha256': 'c' * 64},
      ),
      'v1 missing pin': await substitute(
        legacy,
        190,
        changes: {'bundleDigest': 'e' * 64},
      ),
    };
    // The explicit pin 'b'*64 exists, but its bytes hash to something else.
    final muscle = (await store.getAll(
      "SELECT * FROM catalog_pins WHERE namespace='alkion.exercise-catalog:muscle' AND pin_id=?",
      [v2.musclePinDigest],
    )).single;
    await insertPin(
      'alkion.exercise-catalog:muscle',
      'b' * 64,
      'b' * 64,
      'alkion-muscle-pin/2',
      muscle['raw_bytes'] as List<int>,
    );

    final reasons = {
      for (final MapEntry(:key, :value) in cases.entries)
        key: (await _reference(store, [value])).values.single.reason,
    };
    expect(reasons, {
      'v1 legacy': null,
      'v1 plain': null,
      'v2': null,
      'v2 next revision': null,
      'unbound': 'unbound',
      'foreign profile': 'foreign_profile_or_namespace',
      'foreign namespace': 'foreign_profile_or_namespace',
      'context unavailable': 'catalog_context_unavailable',
      'binding unavailable': 'catalog_binding_unavailable',
      'context mismatch': 'catalog_context_mismatch',
      'context deleted': 'catalog_context_unavailable',
      'binding deleted': 'catalog_binding_unavailable',
      'context corrupt': 'catalog_context_corrupt',
      'binding corrupt': 'catalog_binding_corrupt',
      'binding mismatch': 'catalog_binding_mismatch',
      'namespace mismatch': 'namespace_mismatch',
      'v2 missing pin': 'missing_pin',
      'v2 corrupt pin': 'corrupt_pin',
      'v2 wrong execution': 'corrupt_pin',
      'v1 missing pin': 'missing_pin',
    }, reason: 'the reference reaches every refusal');
    final current = {
      for (final MapEntry(:key, :value) in bundles.entries)
        key: [
          for (final selection in [legacy, plainV1, v2, v2Next])
            (await _reference(
              store,
              [selection],
              currentBundle: value,
              currentAssessment: true,
            )).values.single.reason,
        ],
    };
    expect(
      current.values.expand((r) => r).toSet(),
      {null, 'current_unavailable', 'incompatible_current_execution'},
      reason: 'the reference reaches every current assessment',
    );

    final all = cases.values.toList();
    await expectEquivalent(all, bundles, phase: 'intact');

    // A conflicting then a corrupt legacy pin, inserted after the v1
    // selections resolved (and were cached), change their results.
    final original = (await store.getAll(
      'SELECT * FROM catalog_pins WHERE namespace=? AND pin_id IN '
      '(SELECT pin_id FROM catalog_pins WHERE namespace=?)',
      ['alkion-exercises:execution', 'alkion-exercises:execution'],
    ));
    final legacyPin = original.firstWhere(
      (row) =>
          decodeCatalogBytes(row['raw_bytes']!)['bundleDigest'] ==
          legacy.bundleDigest,
    );
    final conflicting = localBytes({
      ...decodeCatalogBytes(legacyPin['raw_bytes']!),
      'muscleRelationships': [
        {'anatomyNodeId': 'synthetic-other', 'role': 'primary'},
      ],
    });
    final hash = sha256.convert(conflicting).toString();
    await insertPin(
      'alkion-exercises:execution',
      hash,
      hash,
      'alkion-execution-pin/1',
      conflicting,
    );
    expect(
      (await _reference(store, [legacy])).values.single.reason,
      'conflicting_pins',
    );
    await expectEquivalent(all, bundles, phase: 'conflicting');
    await insertPin(
      'alkion-exercises:execution',
      'synthetic-corrupt-pin',
      '0' * 64,
      'alkion-execution-pin/1',
      legacyPin['raw_bytes'] as List<int>,
    );
    expect(
      (await _reference(store, [legacy])).values.single.reason,
      'corrupt_pin',
    );
    await expectEquivalent(all, bundles, phase: 'corrupt');
  });

  test('a selection hashes its resolution key once, to the same value', () {
    final selection = CatalogSelectionEvidence(
      exerciseId: 'synthetic-exercise',
      contextId: 'synthetic-context',
      contextRevision: 1,
      profile: CatalogMeasurementProfileEvidence.forKey('load_reps'),
      displayLabel: 'Synthetic',
    );
    final key = selection.muscleResolutionKey;
    expect(key, catalogHash(catalogCanonicalJson(selection.toJson())));
    expect(identical(selection.muscleResolutionKey, key), isTrue);
    expect(
      CatalogSelectionEvidence.fromJson(selection.toJson()).muscleResolutionKey,
      key,
    );
  });

  test('an empty request and repeated selections resolve as before', () async {
    final fixture = SyntheticMuscleCatalog();
    final v2 = (await repo.commitPrepared(
      await repo.prepareSelection(
        bundle: fixture.load(),
        variantId: SyntheticMuscleCatalog.variantId,
        displayLabel: 'Synthetic',
      ),
    )).selection;
    expect(await repo.resolveMuscles(const []), isEmpty);
    final copy = CatalogSelectionEvidence.fromJson(v2.toJson());
    for (final group in [
      [v2, v2],
      [v2, copy, v2],
    ]) {
      expect(
        describeAll(await repo.resolveMuscles(group)),
        describeAll(await _reference(store, group)),
      );
    }
  });
}

Future<LocalStore> openStore(Directory root, String name) async {
  final profile = await AlkionProfile.open(
    supportRoot: Directory(
      p.join(root.path, name, 'dev.animusstudio.alkion.dev'),
    ),
  );
  return LocalStore.open(
    profile: profile,
    expectedProfileId: profile.profileId,
  );
}
