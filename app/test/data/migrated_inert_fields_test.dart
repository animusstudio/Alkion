import 'dart:convert';
import 'dart:io';

import 'package:alkion/data/exercise_repository.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/session/exercise_block.dart';
import 'package:alkion/ui/set_editor_sheet.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:alkion/widgets/fit_label.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/l10n_harness.dart';
import '../support/screen_harness.dart';
import '../ui/set_editor_sheet_test.dart' show FakeSessionRepository;

/// Store follow-ups E6 (with E2 and E3): a catalog row migrated from an older
/// build can still hold a muscle and a start weight. The app no longer reads
/// either: the bytes stay as they are after a read and after an edit, the
/// live sub-label shows no muscle, the History set editor seeds 0 and the
/// sets added to its live block equal those for the v8 values ('' / NULL /
/// NULL).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const inventorySql =
      'SELECT muscle_group, typeof(muscle_group) AS mt, hex(muscle_group) AS mh, '
      'base_weight_kg, typeof(base_weight_kg) AS bt, hex(base_weight_kg) AS bh, '
      'plate_step_kg, typeof(plate_step_kg) AS pt, hex(plate_step_kg) AS ph '
      'FROM exercises WHERE profile_id=? AND id=?';

  /// Seeds a catalog-bound exercise, then gives its row the values an older
  /// build could leave on it, as migration 8 keeps them. Returns the exercise
  /// as read back and its selection.
  Future<({Exercise exercise, CatalogSelectionEvidence selection})>
  seedMigratedRow(FixtureDatabase db) async {
    final owned = await seedCatalogExercise(
      db,
      syntheticCatalogBundle(),
      SyntheticVariant.curl,
    );
    await db.execute(
      "UPDATE exercises SET muscle_group='chest', base_weight_kg='60.00' "
      'WHERE id=?',
      [owned.exercise.id],
    );
    return (
      exercise: (await ExerciseRepository.local(db).byId(owned.exercise.id))!,
      selection: owned.selection,
    );
  }

  ResolvedSlot slot(Exercise exercise) => ResolvedSlot(
    exercise: exercise,
    workSets: 3,
    warmupSets: 2,
    repLow: 8,
    repHigh: 10,
    rirLow: null,
    rirHigh: null,
  );

  group('a migrated catalog row with an old muscle and start weight', () {
    late Directory dir;
    late FixtureDatabase db;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('alkion-migrated-inert-');
      db = await FixtureDatabase.open(dir);
    });
    tearDown(() async {
      await db.close();
      await dir.delete(recursive: true);
    });

    test('keeps its bytes after a read and after edits', () async {
      final exercise = (await seedMigratedRow(db)).exercise;
      final before = await db.get(inventorySql, [db.profileId, exercise.id]);
      expect(before['muscle_group'], 'chest');
      expect(before['base_weight_kg'], '60.00');
      expect(before['plate_step_kg'], isNull);

      // A read changes nothing.
      final repo = ExerciseRepository.local(db);
      await repo.all();
      expect(await db.get(inventorySql, [db.profileId, exercise.id]), before);

      // An edit the way the editor saves it: only the changed field.
      const editsSql =
          'SELECT CAST(input_bytes AS TEXT) AS input FROM operations '
          'WHERE profile_id=? AND target_id=? ORDER BY rowid';
      final operations = (await db.getAll(editsSql, [
        db.profileId,
        exercise.id,
      ])).length;
      await repo.updateExercise(
        exercise.id,
        ExerciseDraft(
          name: 'Renamed curl',
          equip: exercise.equip,
          compound: exercise.compound,
          localRevision: exercise.localRevision,
          rawFields: exercise.rawFields,
          changedFields: {'name'},
          executionDefinition: exercise.executionDefinition,
        ),
      );
      expect(await db.get(inventorySql, [db.profileId, exercise.id]), before);

      // A full-field edit names none of the three columns either.
      final edited = (await repo.byId(exercise.id))!;
      expect(edited.name, 'Renamed curl');
      await repo.updateExercise(
        exercise.id,
        ExerciseDraft(
          name: 'Renamed again',
          equip: edited.equip,
          compound: !edited.compound,
          defaultRepLow: 6,
          defaultRepHigh: 9,
          localRevision: edited.localRevision,
          executionDefinition: edited.executionDefinition,
        ),
      );
      expect(await db.get(inventorySql, [db.profileId, exercise.id]), before);
      expect((await repo.byId(exercise.id))!.name, 'Renamed again');

      // The recorded edit actions carry none of the three fields.
      final actions = (await db.getAll(editsSql, [
        db.profileId,
        exercise.id,
      ])).skip(operations).toList();
      expect(actions, hasLength(2));
      for (final action in actions) {
        final text = action['input'] as String;
        expect(text, contains('Renamed'));
        expect(text, isNot(contains('muscle_group')));
        expect(text, isNot(contains('base_weight_kg')));
        expect(text, isNot(contains('plate_step_kg')));
      }
    });

    test(
      'sets added to its live block equal those for the v8 values',
      () async {
        final (exercise: migrated, :selection) = await seedMigratedRow(db);
        final v8 = Exercise.fromRow({
          ...migrated.rawFields,
          'muscle_group': '',
          'base_weight_kg': null,
          'plate_step_kg': null,
        });

        // Adding to an empty catalog block: warm-ups and a working set in
        // its selection's context. Neither the muscle nor the start weight
        // takes part (catalog send follow-ups T3a: no block without a
        // selection is left to seed from them).
        List<(bool, String)> added(Exercise exercise) {
          final block = BlockState(
            exercise: exercise,
            resolved: slot(exercise),
            catalogSelection: selection,
            warmupSets: [],
            workingSets: [],
            expanded: true,
          );
          final controller = ActiveSessionController()
            ..seedForTest(
              SessionDraft(
                templateId: null,
                name: 'Synthetic',
                focus: '',
                startedAt: DateTime.now(),
                blocks: [block],
              ),
            );
          addTearDown(controller.dispose);
          controller.addWarmupSet(block);
          controller.addSet(block);
          controller.addWarmupSet(block);
          controller.addWarmupSet(block);
          return [
            for (final s in block.allSets)
              (s.isWarmup, jsonEncode(s.catalog!.toStoredJson())),
          ];
        }

        for (final compound in [true, false]) {
          Exercise withCompound(Exercise exercise) => Exercise.fromRow({
            ...exercise.rawFields,
            'compound': compound ? 1 : 0,
          });
          final sets = added(withCompound(migrated));
          expect(sets, hasLength(4));
          expect(sets, added(withCompound(v8)), reason: 'compound: $compound');
        }
      },
    );
  });

  testWidgets('the live sub-label shows no muscle and the History set editor '
      'seeds 0', (tester) async {
    final dir = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('alkion-migrated-inert-ui-'),
    ))!;
    final db = (await tester.runAsync(() => FixtureDatabase.open(dir)))!;
    addTearDown(() async {
      await tester.runAsync(() async {
        await db.close();
        await dir.delete(recursive: true);
      });
    });
    final (:exercise, :selection) = (await tester.runAsync(
      () => seedMigratedRow(db),
    ))!;
    final l = lookupAppLocalizations(const Locale('en'));

    await tester.pumpWidget(
      wrapL10n(
        SingleChildScrollView(
          child: ExerciseBlock(
            block: buildCatalogBlock(
              resolved: slot(exercise),
              selection: selection,
            ),
            unit: UnitService(),
            now: DateTime.now(),
            liveSetId: null,
            rirPromptSetId: null,
            onFocusSet: (_, __) {},
            onSetChanged: (_, __) {},
            onRir: (_, __, ___) {},
            onMarkNotDone: (_, __) {},
            onMenu: (_) {},
            valuesEditorBuilder: (_) => const SizedBox.shrink(),
          ),
        ),
      ),
    );
    final labels = tester
        .widgetList<FitLabel>(find.byType(FitLabel))
        .map((w) => w.text)
        .toList();
    // A live block always carries its selection: the title is its label
    // and the sub-label its context, neither from the row's muscle.
    expect(labels, [selection.displayLabel, selection.contextLabel]);
    for (final label in labels) {
      expect(label, isNot(contains(l.muscleChest)));
      expect(label?.trimLeft().startsWith('·'), isNot(isTrue));
    }
    expect(find.textContaining(l.muscleChest), findsNothing);

    final repo = FakeSessionRepository();
    await tester.pumpWidget(
      wrapL10n(
        SetEditorSheet(
          block: ExerciseBlockData(
            exerciseId: exercise.id,
            sets: const [],
            topWeight: 0,
            topReps: 0,
            isPr: false,
          ),
          exercise: exercise,
          sessionId: 'session-1',
          sessionRepo: repo,
          units: UnitService(),
          workoutRevision: 7,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('add-set')));
    await tester.pumpAndSettle();
    expect(repo.addCalls.single.weightKg, '0.00');
  });
}
