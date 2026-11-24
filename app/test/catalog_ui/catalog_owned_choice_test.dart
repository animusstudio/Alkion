import 'dart:io';

import 'package:alkion/catalog_ui/catalog_runtime_state.dart';
import 'package:alkion/data/catalog_personal_state.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/screen_harness.dart';

Map<String, Object?> _choice({
  String? variantId,
  String? ownedExerciseId,
  bool recent = true,
}) => {
  'version': 1,
  'recent': recent,
  'variantId': variantId,
  'customId': null,
  'customName': ownedExerciseId == null ? null : 'Older owned exercise',
  'customProfile': null,
  'ownedExerciseId': ownedExerciseId,
  'setupId': 'default',
  'nickname': null,
  'personalGroups': <String>[],
};

void main() {
  test(
    "an older build's persisted owned choice is dropped silently at startup",
    () async {
      final root = await Directory.systemTemp.createTemp('alkion-owned-');
      final database = await FixtureDatabase.open(root, catalog: true);
      final bundle = syntheticCatalogBundle();
      final variant = bundle.variantByKey(SyntheticVariant.standingPress).id;
      CatalogRuntimeState? state;
      try {
        final personal = CatalogPersonalStateStore.local(database);
        await personal.commitPrepared(
          personal.prepare(
            bundleDigest: bundle.digest,
            expectedRevision: 0,
            favorites: {
              'owned:older-exercise@default',
              'variant:$variant@default',
            },
            recents: [
              _choice(ownedExerciseId: 'older-exercise'),
              _choice(variantId: variant),
            ],
          ),
        );
        state = CatalogRuntimeState(bundle, database);
        await state.initialize();
        state.index('en');
        expect(state.recents.map((c) => c.key), ['variant:$variant@default']);
        expect(state.favorites, {'variant:$variant@default'});
        expect(state.choices.keys, ['variant:$variant@default']);
      } finally {
        state?.dispose();
        await database.close();
        await root.delete(recursive: true);
      }
    },
  );
}
