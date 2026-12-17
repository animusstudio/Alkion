import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:alkion/data/exercise_repository.dart';
import 'package:alkion/data/day_template_repository.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/domain/catalog_execution.dart';
import '../support/screen_harness.dart';

void main() {
  late Directory root;
  late FixtureDatabase store;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('alkion-offline');
    store = await FixtureDatabase.open(root, catalog: true);
  });
  tearDown(() async {
    await store.close();
    await root.delete(recursive: true);
  });
  test('createExercise is immediately visible and leaves the inert columns '
      'NULL', () async {
    final repo = ExerciseRepository.local(store);
    // A custom exercise: its execution definition is its catalog bytes.
    final id = await repo.createExercise(
      ExerciseDraft(
        name: 'New',
        compound: false,
        executionDefinition: CatalogExecutionDefinition(
          profile: CatalogMeasurementProfileEvidence.forKey('load_reps'),
          displayLabel: 'New',
        ),
      ),
    );
    final exercise = await repo.byId(id);
    expect(exercise, isNotNull);
    expect(exercise!.isTemplate, isFalse);
    final row = await store.get(
      'SELECT muscle_group, base_weight_kg, plate_step_kg FROM exercises '
      'WHERE profile_id=? AND id=?',
      [store.profileId, id],
    );
    expect(row, {
      'muscle_group': null,
      'base_weight_kg': null,
      'plate_step_kg': null,
    });
    expect(await store.getAll('SELECT * FROM operations'), hasLength(1));
  });
  test(
    'saveDay new day plus stable slot is visible and atomic offline',
    () async {
      final owned = await seedCatalogExercise(
        store,
        syntheticCatalogBundle(),
        SyntheticVariant.standingPress,
      );
      final repo = DayTemplateRepository.local(store);
      await repo.saveDay(
        draft: DayDraft(
          name: 'Push',
          slots: [
            SlotDraft(exerciseId: owned.exercise.id, catalog: owned.selection),
          ],
        ),
      );
      final days = await repo.watchDays().first;
      expect(days, hasLength(1));
      expect(days.single.slots.single.id, isNotNull);
      expect(days.single.slots.single.exerciseId, owned.exercise.id);
      expect(
        days.single.slots.single.catalog?.variantId,
        owned.selection.variantId,
      );
      expect(days.single.slots.single.workSets, isNull);
      expect(days.single.isTemplate, isFalse);
    },
  );
}
