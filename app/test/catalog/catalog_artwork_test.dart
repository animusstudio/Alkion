import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:alkion/catalog/catalog_artwork.dart';
import 'package:alkion/catalog/catalog_bundle.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

CatalogVariant variant({
  String key = 'barbell_bench_press',
  String equipment = 'barbell',
  Map<String, String> facets = const {'angle': 'flat', 'support': 'flat_bench'},
  int revision = 1,
  String name = 'Synthetic exercise',
}) => CatalogVariant(
  id: 'synthetic-id',
  key: key,
  names: {'en': name},
  familyId: 'synthetic-family',
  revision: revision,
  equipmentKind: equipment,
  facets: facets,
  measurementProfileKey: 'load_reps',
  muscleCoverage: 'unknown',
  muscleRelationships: const [],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final manifest =
      jsonDecode(File('assets/exercise_media/manifest.json').readAsStringSync())
          as Map<String, dynamic>;
  final entries = (manifest['entries'] as List).cast<Map<String, dynamic>>();

  test('group previews are explicit and separate from exact matches', () {
    expect(
      catalogArtworkForNavigation('family', 'biceps_curl')?.key,
      'standing_dumbbell_curl',
    );
    expect(
      catalogArtworkForNavigation('collection', 'hammer_curl')?.key,
      'alternating_dumbbell_hammer_curl',
    );
    expect(catalogArtworkForNavigation('family', 'future_family'), isNull);
    expect(catalogArtworkForNavigation('variant', 'biceps_curl'), isNull);
    expect(catalogArtworkForVariant(variant(key: 'biceps_curl')), isNull);
  });

  test('only the exact identity resolves, to its files and person', () {
    expect(entries, isNotEmpty);
    expect(catalogArtworkForVariant(null), isNull);
    expect(
      catalogArtworkForVariant(variant(key: 'custom_barbell_bench_press')),
      isNull,
    );
    for (final entry in entries) {
      final key = entry['variant_key'] as String;
      final revision = entry['variant_revision'] as int;
      final equipment = entry['equipment_kind'] as String;
      final facets = Map<String, String>.from(entry['facets'] as Map);
      final artwork = catalogArtworkForVariant(
        variant(
          key: key,
          revision: revision,
          equipment: equipment,
          facets: facets,
          name: 'Unrelated display name',
        ),
      )!;
      expect(artwork.still, 'assets/exercise_media/stills/$key.webp');
      expect(artwork.film, 'assets/exercise_media/films/$key.mp4');
      expect(
        [
          artwork.personLeft,
          artwork.personTop,
          artwork.personRight,
          artwork.personBottom,
        ],
        entry['person'],
        reason: key,
      );
      for (final other in [
        variant(
          key: key,
          revision: revision + 1,
          equipment: equipment,
          facets: facets,
        ),
        variant(
          key: key,
          revision: revision,
          equipment: 'synthetic_other',
          facets: facets,
        ),
        for (final changed in [
          {...facets, 'synthetic_unknown': 'unknown'},
          for (final facet in facets.keys) ...[
            {...facets}..remove(facet),
            {...facets, facet: 'synthetic_changed'},
          ],
        ])
          variant(
            key: key,
            revision: revision,
            equipment: equipment,
            facets: changed,
          ),
      ]) {
        expect(catalogArtworkForVariant(other), isNull, reason: key);
      }
    }
  });

  test('every bundled still decodes at thumbnail width', () async {
    final bundle = await AssetManifest.loadFromAssetBundle(rootBundle);
    final stills = bundle
        .listAssets()
        .where((asset) => asset.startsWith('assets/exercise_media/stills/'))
        .toList();
    expect(stills, hasLength(entries.length));
    for (final asset in stills) {
      final bytes = (await rootBundle.load(asset)).buffer.asUint8List();
      final codec = await ui.instantiateImageCodec(bytes, targetWidth: 52);
      final frame = await codec.getNextFrame();
      expect(frame.image.width, 52, reason: asset);
      expect(frame.image.height, 52, reason: asset);
      frame.image.dispose();
      codec.dispose();
    }
  });
}
