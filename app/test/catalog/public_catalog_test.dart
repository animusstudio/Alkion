import 'dart:convert';

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/catalog/muscle_schema.dart';
import 'package:alkion/domain/evidence.dart' show localBytes;
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import 'public_catalog_fixture.dart';

String _pinDigest(CatalogMuscleProfile p) =>
    sha256.convert(localBytes(p.toJson())).toString();

CatalogJsonSchema _schema(Map<String, dynamic> schema) =>
    CatalogJsonSchema.parse(jsonEncode(schema));

void main() {
  test('the embedded public schemas parse and name their contracts', () {
    expect(
      publicCatalogSchema.id,
      'urn:alkion:public-exercise-catalog:schema:1',
    );
    expect(publicMuscleSchema.id, 'urn:alkion:public-muscle-bundle:schema:1');
    expect(
      publicScopeRegistrySchema.id,
      'urn:alkion:public-muscle-scope-registry:schema:1',
    );
    expect(publicBrowseSchema.id, 'urn:alkion:public-catalog-browse:schema:1');
    expect(
      publicManifestSchema.id,
      'urn:alkion:public-catalog-manifest:schema:1',
    );
  });

  test('the validator fails closed on anything it does not implement', () {
    for (final schema in <Map<String, dynamic>>[
      {'maxProperties': 1},
      {'patternProperties': <String, dynamic>{}},
      {
        'oneOf': <dynamic>[true],
      },
      {'format': 'email'},
      {'type': 'decimal'},
      {r'$ref': 'https://json-schema.org/draft/2020-12/schema'},
      {r'$ref': '#/missing'},
      {
        'properties': {
          'a': {'unevaluatedProperties': false},
        },
      },
      {
        r'$defs': {
          'a': {'dependentRequired': <String, dynamic>{}},
        },
      },
    ]) {
      expect(
        () => _schema(schema),
        throwsA(isA<CatalogFormatException>()),
        reason: jsonEncode(schema),
      );
    }
    final annotated = _schema({
      r'$schema': 'https://json-schema.org/draft/2020-12/schema',
      r'$id': 'urn:synthetic',
      'title': 'Synthetic',
      'description': 'Annotations only.',
      'type': 'object',
      'additionalProperties': false,
      'minProperties': 1,
      'properties': {
        'a': {'type': 'string', 'format': 'date'},
      },
    });
    expect(annotated.accepts(<String, dynamic>{}), isFalse);
    expect(annotated.accepts({'a': '2026-02-28'}), isTrue);
    expect(annotated.accepts({'a': '2026-02-30'}), isFalse);
    expect(annotated.accepts({'b': '2026-02-28'}), isFalse);
    expect(annotated.accepts({'a': 1}), isFalse);
    // The catalog selector schema requires at least one selector field.
    final f = PublicCatalogFixture();
    (f.catalog['collections'] as List).first['selector'] = <String, dynamic>{};
    f.rebind();
    expect(f.load, throwsA(isA<CatalogFormatException>()));
  });

  test('the public fixture is canonical, schema-valid and loads', () {
    final f = PublicCatalogFixture();
    for (final MapEntry(:key, :value) in f.files.entries) {
      final decoded = jsonDecode(utf8.decode(value));
      expect(publicCatalogFileBytes(decoded), value, reason: key);
    }
    publicCatalogSchema.validate(f.catalog);
    publicMuscleSchema.validate(f.muscles);
    publicScopeRegistrySchema.validate(f.scopes);
    publicBrowseSchema.validate(f.browse);
    final b = f.load();
    expect(b.isPublic, isTrue);
    expect(b.catalogRevision, PublicCatalogFixture.catalogRevision);
    expect(b.browse, isNotNull);
    expect(b.variants.length, (f.catalog['variants'] as List).length);
    for (final id in b.variants.keys) {
      expect(b.muscleProfileFor(id), isNotNull, reason: id);
    }
    // Deterministic: a second build yields the same bytes.
    final again = PublicCatalogFixture();
    for (final MapEntry(:key, :value) in f.files.entries) {
      expect(again.files[key], value, reason: key);
    }
    // The public catalog never loads without its muscle files.
    expect(
      () => CatalogBundle.fromBytes(f.catalogBytes),
      throwsA(isA<CatalogFormatException>()),
    );
  });

  test('the v3 pin has exactly the frozen key set and digest rule', () {
    final f = PublicCatalogFixture();
    final p = f.load().muscleProfileFor(f.variantId('neutral_curl'))!;
    final pin = p.toJson();
    expect(pin.keys.toSet(), catalogMusclePinKeys);
    expect(catalogMusclePinKeys, {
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
    });
    expect(pin['format'], 'alkion-muscle-pin');
    expect(catalogMusclePinSchema, 'alkion-muscle-pin/3');
    expect(catalogMusclePinNamespace, 'alkion.exercise-catalog:muscle');
    expect(
      catalogMuscleSharedNamespace,
      'alkion.exercise-catalog:muscle-shared',
    );
    expect(catalogMuscleSharedSchema, 'alkion-muscle-shared/1');
    expect(pin['version'], 3);
    expect((pin['assessment'] as Map).keys.toSet(), {
      'id',
      'assessment_status',
    });
    expect(pin['sourceBundleSha256'], sha256.convert(f.muscleBytes).toString());
    expect(pin['scopeRegistryRef'], f.muscles['scope_registry_ref']);
    final claimIds = [for (final c in pin['claims'] as List) c['id']];
    expect(claimIds, [...claimIds]..sort());
    final sourceIds = [for (final s in pin['sources'] as List) s['id']];
    expect(sourceIds, [...sourceIds]..sort());
    expect(claimIds, hasLength(2));
    final parts = pin['sharedParts'] as Map;
    expect(parts.keys.toSet(), catalogMuscleSharedParts);
    for (final key in catalogMuscleSharedParts) {
      expect(
        parts[key],
        sha256.convert(localBytes(p.sharedPart(key)!)).toString(),
        reason: key,
      );
    }
    expect(p.measurementDefinition!['key'], 'load_reps');
    expect(p.scopeDefinition!['id'], 'synthetic-curl-scope');
    expect(_pinDigest(p), PublicCatalogFixture.neutralCurlPinDigest);
    // The pin alone round-trips with its shared parts.
    final shared = {
      for (final key in catalogMuscleSharedParts) key: p.sharedPart(key)!,
    };
    final copy = CatalogMuscleProfile.fromPin(
      jsonDecode(jsonEncode(pin)) as Map<String, dynamic>,
      jsonDecode(jsonEncode(shared)) as Map<String, dynamic>,
    );
    expect(_pinDigest(copy), _pinDigest(p));
    expect(copy.relationships.single.role, CatalogMuscleRole.primary);
  });

  test('executions in one scope share every stored part', () {
    final f = PublicCatalogFixture();
    final b = f.load();
    Map<String, dynamic> parts(String key) =>
        b.muscleProfileFor(f.variantId(key))!.sharedPartDigests!;
    expect(parts('preacher_neutral_curl'), parts('neutral_curl'));
    final press = parts('standing_press'), curl = parts('neutral_curl');
    for (final key in catalogMuscleSharedParts) {
      expect(press[key] == curl[key], key != 'scopeDefinition', reason: key);
    }
  });

  test('a pin refuses shared parts it does not name or that drift', () {
    final f = PublicCatalogFixture();
    final p = f.load().muscleProfileFor(f.variantId('neutral_curl'))!;
    final other = f.load().muscleProfileFor(f.variantId('standing_press'))!;
    Map<String, dynamic> shared([String? swap]) => {
      for (final key in catalogMuscleSharedParts)
        key: jsonDecode(jsonEncode((key == swap ? other : p).sharedPart(key))),
    };
    Map<String, dynamic> pin() =>
        jsonDecode(jsonEncode(p.toJson())) as Map<String, dynamic>;
    expect(
      () => CatalogMuscleProfile.fromPin(pin(), shared('scopeDefinition')),
      throwsA(isA<CatalogFormatException>()),
    );
    expect(
      () =>
          CatalogMuscleProfile.fromPin(pin(), shared()..remove('semanticMap')),
      throwsA(isA<CatalogFormatException>()),
    );
    for (final change in <void Function(Map<String, dynamic>)>[
      (pin) => pin['version'] = 2,
      (pin) => pin['format'] = 'alkion-muscle-pin/2',
      (pin) => pin['extra'] = true,
      (pin) => pin.remove('sources'),
      (pin) => (pin['claims'] as List).first['locator'] = 'Synthetic',
      (pin) => pin['claims'] = (pin['claims'] as List).reversed.toList(),
      (pin) => pin['sources'] = <dynamic>[],
      (pin) => pin['assessment']['dispositions'] = <dynamic>[],
      (pin) => pin['profile']['human_review'] = <String, dynamic>{},
    ]) {
      final changed = pin();
      change(changed);
      expect(
        () => CatalogMuscleProfile.fromPin(changed, shared()),
        throwsA(isA<CatalogFormatException>()),
      );
    }
    // Drift: a well-formed digest the part does not hash to, and parts that
    // stay schema-valid and bound but no longer hash to the pin's digests.
    final drifted = throwsA(
      isA<CatalogFormatException>().having(
        (e) => e.message,
        'message',
        'Muscle pin part digest mismatch',
      ),
    );
    expect(
      () => CatalogMuscleProfile.fromPin(
        pin()..['sharedParts']['anatomy'] = 'f' * 64,
        shared(),
      ),
      drifted,
    );
    for (final (key, change) in <(String, void Function(Map<String, dynamic>))>[
      ('anatomy', (part) => part['nodes'][0]['names']['en'] = 'Drifted'),
      ('semanticMap', (part) => part['regions'][0]['names']['en'] = 'Drifted'),
      (
        'scopeDefinition',
        (part) => part['declared_on'] = '2026-01-02T00:00:00Z',
      ),
      ('measurementDefinition', (part) => part['notes'] = 'Drifted note.'),
    ]) {
      final parts = shared();
      change(parts[key] as Map<String, dynamic>);
      validateCatalogMuscleSharedPart(key, parts[key]);
      expect(
        () => CatalogMuscleProfile.fromPin(pin(), parts),
        drifted,
        reason: key,
      );
    }
    for (final (key, change) in <(String, void Function(Map<String, dynamic>))>[
      ('anatomy', (part) => part['history'] = <dynamic>[]),
      ('semanticMap', (part) => part['mappings'][0]['mapping_status'] = 'x'),
      ('scopeDefinition', (part) => part['declared_by'] = 'agent'),
      ('measurementDefinition', (part) => part['phase'] = 'x'),
    ]) {
      final part =
          jsonDecode(jsonEncode(p.sharedPart(key))) as Map<String, dynamic>;
      change(part);
      expect(
        () => validateCatalogMuscleSharedPart(key, part),
        throwsA(isA<CatalogFormatException>()),
        reason: key,
      );
    }
  });
}
