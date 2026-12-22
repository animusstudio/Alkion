// The shipped public catalog itself (plan 2026-11-23-public-catalog-bundle,
// B-T4): what every build loads from `assets/catalog/`, read the way startup
// reads it. Synthetic bundles cover the refusals; these tests cover the real
// counts, references, names, muscle profiles, notices and pictures.
import 'dart:convert';
import 'dart:io';

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/catalog/catalog_artwork.dart';
import 'package:alkion/catalog/catalog_loader.dart';
import 'package:alkion/catalog/catalog_public_bundle.dart';
import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/domain/evidence.dart' show localBytes;
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/store/local_store.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// The committed bundle as read from disk, keyed like the asset read.
Map<String, List<int>> _committedFiles() {
  final root = Directory('assets/catalog');
  return {
    for (final file in root.listSync(recursive: true).whereType<File>())
      file.path.substring(root.path.length + 1).replaceAll(r'\', '/'): file
          .readAsBytesSync(),
  };
}

String _sha256(List<int> bytes) => sha256.convert(bytes).toString();

/// The counts of the approved export (`manifest.json`, 2026-12-22).
const _approvedCounts = {
  'abbreviations': 99,
  'aliases': 1036,
  'anatomy_nodes': 31,
  'browse_groups': 16,
  'claims': 4951,
  'collections': 4,
  'families': 131,
  'measurement_profiles': 8,
  'muscle_anatomy_nodes': 73,
  'profiles': 453,
  'relationships': 1703,
  'scoped_terms': 1102,
  'scopes': 2,
  'semantic_mappings': 37,
  'sources': 317,
  'variants': 453,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Map<String, List<int>> files;
  late Map<String, dynamic> manifest, catalogJson;
  late CatalogBundle bundle;

  setUpAll(() async {
    files = _committedFiles();
    manifest =
        jsonDecode(utf8.decode(files['manifest.json']!))
            as Map<String, dynamic>;
    catalogJson =
        jsonDecode(utf8.decode(files['catalog.json']!)) as Map<String, dynamic>;
    // Exactly the startup path: the asset read, verified off the UI isolate
    // against the approved pair.
    final input = await loadBundledCatalog(approval: approvedPublicCatalog);
    expect(input.unavailable, isFalse);
    bundle = input.bundle!;
  });

  CatalogVariant variant(String key) =>
      bundle.variants.values.singleWhere((v) => v.key == key);

  group('the bundled export', () {
    test('loads with the approved pair and every digest matches', () {
      expect(bundle.isPublic, isTrue);
      final verified = readPublicCatalogBundle(
        files,
        expectedApproval: approvedPublicCatalog,
      );
      expect(verified.approval, approvedPublicCatalog);
      expect(
        _sha256(files['manifest.json']!),
        approvedPublicCatalog.manifestSha256,
      );
      final listed = {
        for (final row in manifest['files'] as List)
          (row as Map)['path'] as String: row['sha256'] as String,
      };
      expect(listed.keys.toSet(), {...files.keys}..remove('manifest.json'));
      for (final MapEntry(key: path, value: digest) in listed.entries) {
        expect(_sha256(files[path]!), digest, reason: path);
      }
      expect(
        publicCatalogExportDigest(listed),
        approvedPublicCatalog.exportDigest,
      );
      expect(manifest['export_digest'], approvedPublicCatalog.exportDigest);
      // The loaded objects are the listed bytes.
      expect(bundle.digest, listed['catalog.json']);
      expect(bundle.browse!.digest, listed['browse.json']);
      expect(
        (manifest['muscle_bundle_ref'] as Map)['sha256'],
        listed['muscles.json'],
      );
      for (final profile in bundle.muscleProfiles.values) {
        expect(profile.sourceBundleDigest, listed['muscles.json']);
        expect(profile.snapshot['sourceCatalogSha256'], listed['catalog.json']);
      }
      expect(bundle.catalogRevision, manifest['catalog_revision']);
      expect(bundle.searchRevision, manifest['search_revision']);
      expect(manifest['licence'], 'CC-BY-SA-4.0');
    });

    test('the loaded catalog has exactly the manifest counts', () {
      final counts = Map<String, int>.from(manifest['counts'] as Map);
      expect(counts, _approvedCounts);
      int terms(String source) =>
          bundle.terms.where((t) => t.source == source).length;
      final profiles = bundle.muscleProfiles.values.toList();
      final shared = profiles.first;
      expect({
        'abbreviations': terms('abbreviations'),
        'aliases': terms('aliases'),
        'anatomy_nodes': (catalogJson['anatomy_nodes'] as List).length,
        'browse_groups': bundle.browse!.groups.length,
        'claims': {
          for (final p in profiles)
            for (final c in p.claims) c['id'],
        }.length,
        'collections': bundle.collections.length,
        'families': bundle.families.length,
        'measurement_profiles': bundle.measurementProfiles.length,
        'muscle_anatomy_nodes': shared.anatomy.length,
        'profiles': profiles.length,
        'relationships': profiles.fold<int>(
          0,
          (n, p) => n + p.relationships.length,
        ),
        'scoped_terms': terms('scoped_terms'),
        'scopes': {for (final p in profiles) jsonEncode(p.scope)}.length,
        'semantic_mappings': shared.mappings.length,
        'sources': {
          for (final p in profiles)
            for (final s in p.sources) s['id'],
        }.length,
        'variants': bundle.variants.length,
      }, counts);
      // Every profile shares the one anatomy and semantic map.
      for (final p in profiles) {
        expect(
          p.sharedPartDigests!['anatomy'],
          shared.sharedPartDigests!['anatomy'],
        );
        expect(
          p.sharedPartDigests!['semanticMap'],
          shared.sharedPartDigests!['semanticMap'],
        );
      }
    });

    test('variant identities are unique and every family has members', () {
      final rows = (catalogJson['variants'] as List).cast<Map>();
      expect(rows, hasLength(_approvedCounts['variants']!));
      expect({for (final r in rows) r['id']}, hasLength(rows.length));
      expect({for (final r in rows) r['key']}, hasLength(rows.length));
      expect(bundle.variants.keys.toSet(), {for (final r in rows) r['id']});
      for (final family in bundle.families.values) {
        expect(
          bundle.variantsForFamily(family.id),
          isNotEmpty,
          reason: family.key,
        );
      }
      for (final v in bundle.variants.values) {
        expect(bundle.families, contains(v.familyId), reason: v.key);
        expect(
          bundle.measurementProfiles,
          contains(v.measurementProfileKey),
          reason: v.key,
        );
      }
    });

    test('every alias, scoped term and abbreviation resolves', () {
      expect(
        bundle.terms,
        hasLength(
          _approvedCounts['aliases']! +
              _approvedCounts['scoped_terms']! +
              _approvedCounts['abbreviations']!,
        ),
      );
      for (final term in bundle.terms) {
        expect(
          bundle.entity(term.kind, term.targetId),
          isNotNull,
          reason: '${term.source} ${term.id}',
        );
        expect(term.kind, isIn(['family', 'variant', 'collection']));
        expect(term.locale, isIn(['en', 'it']), reason: term.id);
        expect(
          bundle.variants.values.any(
            (v) =>
                bundle.targetMatches(term.kind, term.targetId, v) &&
                term.selector.matches(v),
          ),
          isTrue,
          reason: '${term.source} ${term.id}',
        );
      }
    });

    test('every variant, family and collection has an EN and IT name', () {
      final en = CatalogIndex(bundle), it = CatalogIndex(bundle, locale: 'it');
      for (final entity in <CatalogEntity>[
        ...bundle.variants.values,
        ...bundle.families.values,
        ...bundle.collections.values,
      ]) {
        expect(entity.names.keys.toSet(), {'en', 'it'}, reason: entity.key);
        for (final name in entity.names.values) {
          expect(name.trim(), isNotEmpty, reason: entity.key);
        }
      }
      for (final v in bundle.variants.values) {
        expect(en.variantLabel(v.id), v.names['en'], reason: v.key);
        expect(it.variantLabel(v.id), v.names['it'], reason: v.key);
      }
      for (final group in bundle.browse!.groups.values) {
        expect(group.names['en'], isNotEmpty, reason: group.key);
        expect(group.names['it'], isNotEmpty, reason: group.key);
      }
    });

    test(
      'each variant has its muscle profile, known or explicitly unknown',
      () {
        expect(
          bundle.muscleProfiles.keys.toSet(),
          bundle.variants.keys.toSet(),
        );
        final coverage = <String, int>{};
        for (final v in bundle.variants.values) {
          final p = bundle.muscleProfileFor(v.id)!;
          expect(p.version, 3, reason: v.key);
          expect(p.profile['variant_id'], v.id, reason: v.key);
          expect(p.profile['variant_revision'], v.revision, reason: v.key);
          expect(p.coverage, v.muscleCoverage, reason: v.key);
          coverage[p.coverage] = (coverage[p.coverage] ?? 0) + 1;
          switch (p.coverageStatus) {
            case CatalogMuscleCoverage.unknown:
              expect(p.relationships, isEmpty, reason: v.key);
              expect(v.muscleRelationships, isEmpty, reason: v.key);
            case CatalogMuscleCoverage.partial:
              expect(p.relationships, isNotEmpty, reason: v.key);
            default:
              fail('unexpected coverage ${p.coverage}: ${v.key}');
          }
        }
        expect(coverage, {'partial': 434, 'unknown': 19});
      },
    );

    test('every variant has a browse membership', () {
      final browse = bundle.browse!;
      expect(browse.variants.keys.toSet(), bundle.variants.keys.toSet());
      for (final m in browse.variants.values) {
        expect(m.status, isIn(['reviewed', 'unresolved']));
        expect(m.variantRevision, bundle.variants[m.variantId]!.revision);
      }
    });

    test('the licence, notice and provenance ship with the data', () async {
      for (final path in ['LICENSE.txt', 'NOTICE.md', 'PROVENANCE.md']) {
        expect(files, contains(path));
        expect([
          for (final row in manifest['files'] as List) (row as Map)['path'],
        ], contains(path));
      }
      final assets = (await AssetManifest.loadFromAssetBundle(
        rootBundle,
      )).listAssets().where((a) => a.startsWith(publicCatalogAssets)).toSet();
      expect(assets, {
        for (final path in files.keys) '$publicCatalogAssets$path',
      });
      String text(String path) => utf8.decode(files[path]!);
      expect(
        text('LICENSE.txt'),
        startsWith('Attribution-ShareAlike 4.0 International'),
      );
      expect(text('NOTICE.md'), contains('psychonaut0'));
      expect(text('NOTICE.md'), contains('CC BY-SA 4.0'));
      expect(
        text('PROVENANCE.md'),
        contains('${_approvedCounts['variants']} variants'),
      );
    });
  });

  group('pictures', () {
    test('every public variant has its picture in both editions', () {
      for (final edition in CatalogArtworkEdition.values) {
        for (final v in bundle.variants.values) {
          expect(
            catalogArtworkForVariant(v, edition: edition),
            isNotNull,
            reason: '${edition.name} ${v.key}',
          );
        }
      }
    });

    test('every family and collection previews one of its own members', () {
      final groups = <(String, CatalogEntity, bool Function(CatalogVariant))>[
        for (final f in bundle.families.values)
          ('family', f, (v) => v.familyId == f.id),
        for (final c in bundle.collections.values)
          ('collection', c, c.selector.matches),
      ];
      expect(
        groups,
        hasLength(
          _approvedCounts['families']! + _approvedCounts['collections']!,
        ),
      );
      for (final (kind, entity, member) in groups) {
        final name = '$kind:${entity.key}';
        final key = catalogRepresentativeVariantKeys[name];
        expect(key, isNotNull, reason: name);
        final matches = bundle.variants.values.where((v) => v.key == key);
        expect(matches, hasLength(1), reason: '$name -> $key is not public');
        final representative = matches.single;
        expect(
          member(representative),
          isTrue,
          reason: '$name -> $key is not a member',
        );
        for (final edition in CatalogArtworkEdition.values) {
          final preview = catalogArtworkForNavigation(
            kind,
            entity.key,
            edition: edition,
          );
          expect(preview, isNotNull, reason: '${edition.name} $name');
          expect(
            preview!.asset,
            catalogArtworkForVariant(representative, edition: edition)!.asset,
            reason: '${edition.name} $name',
          );
        }
      }
    });
  });

  group('search', () {
    test('English and Italian queries find the expected exercises', () {
      final en = CatalogIndex(bundle), it = CatalogIndex(bundle, locale: 'it');
      Set<String> ids(CatalogIndex index, String query) =>
          index.search(query).variantIds;
      final inclineDumbbell = variant('incline_dumbbell_press').id;
      final barbellRdl = variant('barbell_rdl').id;
      final hammerPreacher = variant('hammer_preacher_curl').id;
      // Canonical names, each in its own language.
      expect(ids(en, 'Incline dumbbell press'), contains(inclineDumbbell));
      expect(ids(it, 'Panca inclinata manubri'), contains(inclineDumbbell));
      expect(ids(it, 'Curl Scott a martello'), contains(hammerPreacher));
      // The names an earlier bundle showed still find their exercise.
      expect(
        ids(en, 'Incline dumbbell bench press'),
        contains(inclineDumbbell),
      );
      expect(
        ids(it, 'Distensioni su panca inclinata con manubri'),
        contains(inclineDumbbell),
      );
      expect(
        ids(it, 'Curl a martello alla panca Scott con manubri'),
        contains(hammerPreacher),
      );
      // Aliases and abbreviations.
      expect(ids(en, 'RDL'), contains(barbellRdl));
      expect(ids(it, 'stacco rumeno'), contains(barbellRdl));
      // An Italian alias of the incline chest press collection: only its
      // members, and every bench-supported one.
      final incline = bundle.collections.values.singleWhere(
        (c) => c.key == 'incline_chest_press',
      );
      final members = {
        for (final v in bundle.variants.values)
          if (incline.selector.matches(v)) v.id,
      };
      final found = ids(it, 'panca inclinata');
      expect(members.containsAll(found), isTrue);
      expect(
        found,
        containsAll([
          variant('incline_barbell_press').id,
          inclineDumbbell,
          variant('smith_incline_press').id,
        ]),
      );
      // A query labels its rows in the index locale.
      expect(it.variantLabel(inclineDumbbell), 'Panca inclinata manubri');
      expect(en.search('qwertyuiop zxcvbnm').variantIds, isEmpty);
    });
  });

  group('muscles', () {
    late Directory root;
    late AlkionProfile profile;
    late LocalStore store;
    Future<LocalStore> open() =>
        LocalStore.open(profile: profile, expectedProfileId: profile.profileId);
    setUp(() async {
      resetCatalogSharedPartCache();
      root = await Directory.systemTemp.createTemp('alkion-real-catalog-');
      profile = await AlkionProfile.open(
        supportRoot: Directory('${root.path}/dev.animusstudio.alkion.dev'),
      );
      store = await open();
    });
    tearDown(() async {
      await store.close();
      await root.delete(recursive: true);
    });

    test(
      'a selection records a version 3 pin that resolves after reopening',
      () async {
        final unknown = bundle.variants.values.firstWhere(
          (v) => v.muscleCoverage == 'unknown',
        );
        final chosen = [variant('incline_barbell_press'), unknown];
        final repo = CatalogExecutionRepository.local(store);
        final selected = [
          for (final v in chosen)
            (await repo.commitPrepared(
              await repo.prepareSelection(
                bundle: bundle,
                variantId: v.id,
                displayLabel: v.names['en']!,
              ),
            )).selection,
        ];
        final pins = await store.getAll(
          'SELECT pin_id, schema_version FROM catalog_pins '
          "WHERE namespace='alkion.exercise-catalog:muscle' ORDER BY pin_id",
        );
        expect(pins.map((r) => r['schema_version']).toSet(), {
          'alkion-muscle-pin/3',
        });
        expect(pins.map((r) => r['pin_id']).toSet(), {
          for (final s in selected) s.musclePinDigest,
        });
        // Both share the catalog-wide parts, stored once.
        final shared = await store.getAll(
          'SELECT pin_id FROM catalog_pins '
          "WHERE namespace='alkion.exercise-catalog:muscle-shared'",
        );
        expect(
          shared.map((r) => r['pin_id']).toSet(),
          containsAll(
            bundle.muscleProfileFor(chosen.first.id)!.sharedPartDigests!.values,
          ),
        );
        await store.close();
        resetCatalogSharedPartCache();
        store = await open();
        final resolved = await CatalogExecutionRepository.local(
          store,
        ).resolveMuscles(selected);
        for (final (i, s) in selected.indexed) {
          final expected = bundle.muscleProfileFor(chosen[i].id)!;
          expect(s.bundleDigest, bundle.digest);
          expect(
            s.musclePinDigest,
            _sha256(localBytes(expected.toJson())),
            reason: chosen[i].key,
          );
          final r = resolved[s.muscleResolutionKey]!;
          expect(r.available, isTrue, reason: chosen[i].key);
          expect(r.profile!.toJson(), expected.toJson(), reason: chosen[i].key);
          expect(r.profile!.coverage, chosen[i].muscleCoverage);
          await store.readTransaction((tx) => validateCatalogSelection(tx, s));
        }
        expect(
          resolved[selected.first.muscleResolutionKey]!.profile!.relationships
              .map((r) => r.anatomyNodeId),
          contains('pectoralis_major'),
        );
      },
    );
  });
}
