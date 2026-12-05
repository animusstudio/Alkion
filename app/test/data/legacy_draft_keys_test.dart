import 'dart:io';

import 'package:alkion/data/active_session_draft.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/screen_harness.dart';

/// S15 and E4: a stored draft that still carries the pre-catalog exercise
/// keys (`exerciseMuscleGroup`, the start-weight model) and the retired
/// top-set baseline keys loads from real SQLite. The keys stay in the strict
/// draft allow-list, so wave 2 drafts load; new drafts no longer write the
/// three exercise keys and a loaded draft does not carry them forward.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late FixtureDatabase db;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('alkion-legacy-draft-');
    db = await FixtureDatabase.open(dir, catalog: true);
  });
  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  test(
    'a stored catalog draft with legacy exercise keys still loads',
    () async {
      final owned = await seedCatalogExercise(
        db,
        syntheticCatalogBundle(),
        SyntheticVariant.curl,
      );
      final drafts = DraftStore.local(db);
      await drafts.load();
      final c = ActiveSessionController(draftStore: drafts)
        ..seedEmpty(name: 'Synthetic', focus: '');
      await c.addCatalogBlock(
        owned.exercise,
        owned.selection,
        sessionRepo: SessionRepository.local(db),
      );
      await c.flushPersistence();
      final stored = c.draft.toJson(), timer = c.draft.timerJson;
      c.dispose();

      final block = (stored['blocks'] as List).single as Map<String, dynamic>;
      // New drafts omit the inert exercise keys (E4).
      for (final key in const [
        'exerciseMuscleGroup',
        'exerciseBaseWeightKg',
        'exercisePlateStepKg',
      ]) {
        expect(block, isNot(contains(key)));
      }
      block.addAll({
        'exerciseMuscleGroup': 'chest',
        'exerciseBaseWeightKg': 60.0,
        'exercisePlateStepKg': 1.25,
        'bestKg': 100.0,
        'lastTopWeight': 95.0,
        'lastTopReps': 5,
        'lastTopDate': '2026-11-01',
        'lastTopUnavailable': false,
      });
      await commitWorkflowState(
        db,
        PreparedWorkflowState(db, stored, timer, drafts.persistedRevision),
      );

      final loaded = (await DraftStore.local(db).load())!;
      final restored = loaded.blocks.single;
      expect(restored.catalogSelection?.toJson(), owned.selection.toJson());
      expect(restored.exercise.id, owned.exercise.id);
      // Accepted so the draft loads, then ignored: not written back.
      final rewritten = restored.toJson();
      expect(rewritten, isNot(contains('exerciseMuscleGroup')));
      expect(rewritten, isNot(contains('exerciseBaseWeightKg')));
      expect(rewritten, isNot(contains('exercisePlateStepKg')));
      expect(restored.bestKg, 100.0);
      expect(restored.lastTop, (weight: 95.0, reps: 5, date: '2026-11-01'));
    },
  );
}
