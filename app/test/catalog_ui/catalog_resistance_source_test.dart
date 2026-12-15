import 'dart:convert';
import 'dart:io';

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/catalog_ui/catalog_runtime_state.dart';
import 'package:alkion/catalog_ui/catalog_scope.dart';
import 'package:alkion/data/exercise_repository.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/main.dart';
import 'package:flutter_test/flutter_test.dart';

import '../catalog/catalog_fixture.dart';
import '../support/synthetic_catalog.dart';

/// Plate-loaded bars and the sled (catalog volume plan D5, A8).
const _loadedBars = [
  'ez_bar',
  'trap_bar',
  'safety_bar',
  'axle',
  'neutral_grip_bar',
  'landmine',
];
const _newExternal = [..._loadedBars, 'sled'];

CatalogVariant _variant(
  String equipment, {
  Map<String, String> facets = const {},
  String profile = 'load_reps',
}) => CatalogVariant(
  id: 'synthetic-$equipment',
  key: 'synthetic_$equipment',
  names: const {'en': 'Synthetic'},
  familyId: 'synthetic-family',
  revision: 1,
  equipmentKind: equipment,
  facets: facets,
  measurementProfileKey: profile,
  muscleCoverage: 'unknown',
  muscleRelationships: const [],
);

/// The selection a new default setup of [variant] gets: the resistance
/// derivation and the load convention `CatalogRuntimeState.materialize`
/// passes.
CatalogSelectionEvidence _newSelection(CatalogVariant variant) {
  final source = catalogResistanceSource(variant);
  return CatalogSelectionEvidence(
    exerciseId: 'synthetic-exercise',
    contextId: 'synthetic-context',
    contextRevision: 1,
    profile: CatalogMeasurementProfileEvidence.forKey(
      variant.measurementProfileKey,
    ),
    displayLabel: 'Synthetic',
    resistanceSource: source,
    loadConvention: source == 'external' ? 'reported_mass' : 'unknown',
  );
}

/// The synthetic catalog plus one `load_reps` variant per new external kind
/// and a sled measured by distance, duration and load.
CatalogBundle _loadedBundle() {
  final source = syntheticCatalog();
  source['equipment_kinds'] = {
    ...(source['equipment_kinds'] as List).cast<String>(),
    ..._newExternal,
  }.toList();
  void add(int n, String key, String equipment, String profile) {
    final id = syntheticCatalogId(n);
    (source['variants'] as List).add({
      'id': id,
      'key': key,
      'family_id': syntheticCatalogId(1),
      'revision': 1,
      'names': {'en': 'Synthetic $key'},
      'equipment_kind': equipment,
      'facets': <String, String>{},
      'measurement_profile': profile,
    });
    (source['muscle_profiles'] as List).add({
      'id': 'muscle-$key',
      'variant_id': id,
      'variant_revision': 1,
      'coverage': 'unknown',
      'relationships': <Map<String, String>>[],
    });
  }

  for (var i = 0; i < _newExternal.length; i++) {
    add(3000 + i, 'loaded_${_newExternal[i]}', _newExternal[i], 'load_reps');
  }
  add(3100, 'loaded_sled_push', 'sled', 'distance_duration_load');
  return CatalogBundle.fromBytes(utf8.encode(jsonEncode(source)));
}

void main() {
  group('catalogResistanceSource', () {
    test('plate-loaded bars and the sled derive external', () {
      for (final kind in _newExternal) {
        expect(
          catalogResistanceSource(_variant(kind)),
          'external',
          reason: kind,
        );
      }
    });

    test('the earlier weighted kinds still derive external', () {
      for (final kind in const [
        'barbell',
        'dumbbell',
        'kettlebell',
        'machine',
        'cable',
        'plate',
        'weight_stack',
        'smith_machine',
        'free_weight',
      ]) {
        expect(
          catalogResistanceSource(_variant(kind)),
          'external',
          reason: kind,
        );
      }
    });

    test('other implements, bodyweight and no variant are unchanged', () {
      for (final kind in const [
        'sandbag',
        'medicine_ball',
        'atlas_stone',
        'yoke',
        'tire',
      ]) {
        expect(
          catalogResistanceSource(_variant(kind)),
          'unknown',
          reason: kind,
        );
      }
      expect(catalogResistanceSource(_variant('bodyweight')), 'bodyweight');
      expect(catalogResistanceSource(null), 'unknown');
    });

    test('an explicit resistance_source facet wins over the equipment', () {
      for (final kind in _newExternal) {
        for (final explicit in const [
          'bodyweight',
          'assistance',
          'band',
          'unknown',
        ]) {
          expect(
            catalogResistanceSource(
              _variant(kind, facets: {'resistance_source': explicit}),
            ),
            explicit,
            reason: '$kind with $explicit',
          );
        }
      }
      // A value outside the vocabulary is not a facet decision.
      expect(
        catalogResistanceSource(
          _variant('ez_bar', facets: {'resistance_source': 'plates'}),
        ),
        'external',
      );
    });

    test('band and assistance vocabulary win over the equipment', () {
      for (final kind in _newExternal) {
        for (final band in const ['band', 'elastic_band', 'resistance_band']) {
          expect(
            catalogResistanceSource(
              _variant(kind, facets: {'load_mode': band}),
            ),
            'band',
            reason: '$kind with $band',
          );
        }
        for (final assist in const [
          'assistance',
          'assisted',
          'counterweight',
        ]) {
          expect(
            catalogResistanceSource(
              _variant(kind, facets: {'load_mode': assist}),
            ),
            'assistance',
            reason: '$kind with $assist',
          );
        }
        // Band is checked before assistance, as before.
        expect(
          catalogResistanceSource(
            _variant(kind, facets: {'a': 'assisted', 'b': 'band'}),
          ),
          'band',
          reason: kind,
        );
      }
    });

    test('a new loaded-bar or load_reps sled setup supports load progression; '
        'a sled with another profile does not', () {
      for (final kind in _newExternal) {
        final selection = _newSelection(_variant(kind));
        expect(
          (selection.resistanceSource, selection.loadConvention),
          ('external', 'reported_mass'),
          reason: kind,
        );
        expect(selection.supportsLoadProgression, isTrue, reason: kind);
      }
      for (final profile in const [
        'distance_duration_load',
        'reps_duration_optional_load',
        'duration_load_optional',
      ]) {
        final selection = _newSelection(_variant('sled', profile: profile));
        expect(selection.resistanceSource, 'external', reason: profile);
        expect(selection.loadConvention, 'reported_mass', reason: profile);
        expect(selection.supportsLoadProgression, isFalse, reason: profile);
      }
    });
  });

  group('materialized setups (real SQLite)', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    late Directory temporary;
    final runtimes = <AlkionRuntime>[];
    setUp(() async {
      temporary = await Directory.systemTemp.createTemp(
        'alkion-catalog-resistance-',
      );
    });
    tearDown(() async {
      for (final runtime in runtimes) {
        await runtime.close();
      }
      runtimes.clear();
      await temporary.delete(recursive: true);
    });
    Future<AlkionRuntime> open(CatalogBundle bundle) async {
      final runtime = await AlkionRuntime.open(
        Directory('${temporary.path}/dev.animusstudio.alkion.dev'),
        catalogBundle: bundle,
      );
      runtimes.add(runtime);
      return runtime;
    }

    test('a new setup stores external/reported_mass; a distance sled has no '
        'load progression', () async {
      final bundle = _loadedBundle();
      final runtime = await open(bundle);
      final state = runtime.catalog!;
      final exercises = ExerciseRepository.local(runtime.store);
      for (final kind in _newExternal) {
        final choice = CatalogChoice.variant(
          bundle.variantByKey('loaded_$kind').id,
        );
        await state.materialize(choice, exercises, locale: 'en');
        final stored = (await runtime.store.readTransaction(
          (tx) => state.repository.selectionsForExerciseIn(
            tx,
            state.selectionFor(choice)!.exerciseId,
          ),
        )).single;
        expect(
          (stored.resistanceSource, stored.loadConvention),
          ('external', 'reported_mass'),
          reason: kind,
        );
        expect(stored.supportsLoadProgression, isTrue, reason: kind);
      }
      final sled = CatalogChoice.variant(
        bundle.variantByKey('loaded_sled_push').id,
      );
      await state.materialize(sled, exercises, locale: 'en');
      final stored = state.selectionFor(sled)!;
      expect(stored.profile.key, 'distance_duration_load');
      expect(stored.resistanceSource, 'external');
      expect(stored.supportsLoadProgression, isFalse);
    });

    test('a setup stored as unknown keeps it when chosen again or given a '
        'new setup', () async {
      final bundle = _loadedBundle();
      final ezBar = bundle.variantByKey('loaded_ez_bar');
      // What an earlier build stored for an EZ-bar default setup.
      var runtime = await open(bundle);
      final repository = runtime.catalog!.repository;
      await repository.commitPrepared(
        await repository.prepareSelection(
          bundle: bundle,
          variantId: ezBar.id,
          displayLabel: 'Synthetic EZ bar',
          labelPolicy: CatalogIndex.labelPolicy,
          profile: CatalogMeasurementProfileEvidence.fromCatalog(
            bundle.measurementFor(ezBar),
          ),
        ),
      );
      await runtime.close();
      runtimes.remove(runtime);

      runtime = await open(bundle);
      final state = runtime.catalog!;
      final exercises = ExerciseRepository.local(runtime.store);
      final choice = CatalogChoice.variant(ezBar.id);
      await state.materialize(choice, exercises, locale: 'en');
      final again = state.selectionFor(choice)!;
      expect(again.resistanceSource, 'unknown');
      expect(again.supportsLoadProgression, isFalse);

      // The repository returns the stored selection even when asked for
      // external: the stored setup decides.
      final prepared = await state.repository.prepareSelection(
        bundle: bundle,
        variantId: ezBar.id,
        displayLabel: 'Synthetic EZ bar',
        labelPolicy: CatalogIndex.labelPolicy,
        resistanceSource: 'external',
        loadConvention: 'reported_mass',
      );
      expect(prepared.intent, isNull);
      expect(prepared.selection.resistanceSource, 'unknown');

      // A new setup copies the exercise's stored selection.
      final second = state.newSetup(choice, 'Second bar');
      await state.materialize(second, exercises, locale: 'en');
      expect(state.selectionFor(second)!.resistanceSource, 'unknown');
    });
  });
}
