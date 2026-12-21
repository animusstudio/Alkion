import 'package:alkion/data/active_session_draft.dart';
import '../support/catalog_rows.dart';
import '../support/screen_harness.dart';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/session/active_session_controller.dart';

/// A session's exercises read back (History, summary) in the order they were
/// done, not in exercise-id order — against a real production SQLite store.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late FixtureDatabase db;
  late SessionRepository repo;

  Future<void> openStore() async {
    SharedPreferences.setMockInitialValues({});
    dir = await Directory.systemTemp.createTemp('alkion-order');
    db = await FixtureDatabase.open(dir);
    await db.initialize();
    repo = SessionRepository.local(db);
    await db.execute(
      'INSERT INTO sessions (id, date, split_label, duration_min) VALUES (?, ?, ?, ?)',
      ['S', '2026-09-24', 'Upper A', 40],
    );
  }

  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  /// A logged catalog set of [exerciseId]'s synthetic custom context, one
  /// block per exercise.
  Future<void> seedSet(String id, String exerciseId, int n) {
    final catalog = syntheticSetFields(
      exerciseId,
      '50.00',
      '5',
      blockId: 'S-$exerciseId',
    );
    return db.execute(
      'INSERT INTO sets (id, session_id, exercise_id, set_number, weight_kg, reps, rir, '
      'is_warmup, is_top_set, is_pr, tracking_context_id, block_id, '
      'catalog_set_bytes) VALUES (?, ?, ?, ?, ?, 5, 1, 0, 0, 0, ?, ?, ?)',
      [
        id,
        'S',
        exerciseId,
        n,
        '50.00',
        catalog['tracking_context_id'],
        catalog['block_id'],
        catalog['catalog_set_bytes'],
      ],
    );
  }

  /// A logged set as builds before v0.14.1 stored it: numbered per exercise
  /// and, being older than catalog data, without catalog bytes.
  Future<void> seedOlderBuildSet(
    String id,
    String exerciseId,
    int n,
  ) => db.plantWithoutCatalogBytes(
    'per-exercise set numbers predate catalog data (before v0.14.1)',
    'INSERT INTO sets (id, session_id, exercise_id, set_number, weight_kg, reps, rir, '
        'is_warmup, is_top_set, is_pr) VALUES (?, ?, ?, ?, ?, 5, 1, 0, 0, 0)',
    [id, 'S', exerciseId, n, '50.00'],
  );

  Future<List<String>> orderOf(String sessionId) async => repo
      .groupIntoBlocks(await repo.setsForSession(sessionId))
      .map((b) => b.exerciseId)
      .toList();

  Future<List<String>> order() => orderOf('S');

  CatalogSelectionEvidence selectionOf(String id) =>
      syntheticSelection(id, label: id, externalLoad: true);

  Exercise ex(String id) =>
      Exercise(id: id, name: id, slug: id, compound: false, isTemplate: false);

  /// A catalog block of [id] with one logged set [setId] of 40 kg × 8.
  BlockState block(String id, String setId) => BlockState(
    catalogSelection: selectionOf(id),
    exercise: ex(id),
    resolved: ResolvedSlot(
      exercise: ex(id),
      workSets: 1,
      warmupSets: 0,
      repLow: 8,
      repHigh: 10,
      rirLow: 1,
      rirHigh: 2,
    ),
    warmupSets: [],
    workingSets: [
      syntheticLiveSet(
        setId,
        selectionOf(id),
        load: '40',
        reps: '8',
        rir: 1,
        done: true,
      ),
    ],
    expanded: true,
  );

  /// A running workout of [blocks], saved to the draft store.
  Future<ActiveSessionController> running(List<BlockState> blocks) async {
    final draftStore = DraftStore.local(db);
    await draftStore.load();
    final c = ActiveSessionController(draftStore: draftStore)
      ..seedForTest(
        SessionDraft(
          templateId: null,
          name: 'Custom',
          focus: '',
          startedAt: DateTime.now().subtract(const Duration(minutes: 20)),
          blocks: blocks,
        ),
      );
    addTearDown(c.dispose);
    await c.flushPersistence();
    return c;
  }

  group('current schema', () {
    setUp(openStore);

    test('exercises read back in the order of their first set', () async {
      await seedSet('z1', 'zz', 1);
      await seedSet('z2', 'zz', 2);
      await seedSet('a1', 'aa', 3);
      await seedSet('a2', 'aa', 4);
      expect(await order(), ['zz', 'aa']);
      final sets = await repo.setsForSession('S');
      expect(sets.map((s) => s.id), ['z1', 'z2', 'a1', 'a2']);
    });

    test(
      'a session numbered per exercise (older builds) keeps exercise-id order',
      () async {
        await seedOlderBuildSet('z1', 'zz', 1);
        await seedOlderBuildSet('a1', 'aa', 1);
        await seedOlderBuildSet('a2', 'aa', 2);
        expect(await order(), ['aa', 'zz']);
        expect((await repo.setsForSession('S')).map((s) => s.id), [
          'a1',
          'a2',
          'z1',
        ]);
      },
    );

    test(
      'a finished workout reads back in workout order, after a reorder',
      () async {
        final a = block('aa', 'x1');
        final z = block('zz', 'x2');
        for (final id in ['aa', 'zz']) {
          await seedExercise(db, id, id);
        }
        final c = await running([a, z]);
        c.moveBlockTo(1, 0); // do zz first
        await c.flushPersistence();
        final id = await c.commitFinish(WorkoutRepository.local(db));
        expect(await orderOf(id), ['zz', 'aa']);
      },
    );

    test('History adds a set after every set of the workout', () async {
      for (final id in ['aa', 'mm', 'zz']) {
        await seedExercise(db, id, id);
      }
      final c = await running([block('zz', 'z1'), block('aa', 'a1')]);
      final id = await c.commitFinish(WorkoutRepository.local(db));
      final logged = await repo.setsForSession(id);

      // A catalog set added in History, the way its editor adds one.
      Future<String> add(String exerciseId, String blockId) async {
        final intent = repo.prepareCatalogSetAdd(
          sessionId: id,
          workoutRevision: (await repo.sessionById(id))!.localRevision!,
          evidence: syntheticSetEvidence(
            exerciseId,
            '50',
            '5',
            selection: selectionOf(exerciseId),
          ),
          blockId: blockId,
        );
        await repo.commitPrepared(intent);
        return (intent.input['set'] as Map)['id'] as String;
      }

      final toExisting = await add(
        'zz',
        logged.firstWhere((s) => s.exerciseId == 'zz').blockId!,
      );
      final toNew = await add('mm', 'history-block-mm');
      final numbers = {
        for (final s in await repo.setsForSession(id)) s.id: s.setNumber,
      };
      expect(numbers[toExisting], 3);
      expect(numbers[toNew], 4);
      // Catalog sets read back in runs of set order: the set added to zz
      // comes back after aa, and an exercise added in History comes last.
      expect(await orderOf(id), ['zz', 'aa', 'zz', 'mm']);
    });
  });
}
