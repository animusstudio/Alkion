import 'package:alkion/store/local_store.dart';
import 'package:alkion/data/active_session_draft.dart';
import '../support/screen_harness.dart';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/exercise_repository.dart';
import 'package:alkion/data/finished_session_store.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/domain/local_action.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/session/exercise_block.dart' show catalogTopForSet;
import 'package:alkion/session/resume.dart';
import 'package:alkion/session/session_manager.dart';
import 'package:alkion/shell/session_launcher.dart';
import 'package:alkion/util/dates.dart';

import '../support/catalog_rows.dart';
import '../support/finished_catalog_workout.dart' show loadAndReps;

/// Resume contracts against the real standalone SQLite store: stable workout
/// identity, immutable authored revisions/outbox, and baselines that exclude
/// the resumed workout's own rows. Every exercise, set and block is a
/// synthetic catalog one (`catalog_rows.dart`).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late FixtureDatabase db;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    dir = await Directory.systemTemp.createTemp('alkion-resume');
    db = await FixtureDatabase.open(dir);
    await db.initialize();
  });

  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  Future<void> seedDay(String id) => db.execute(
    'INSERT INTO day_templates (id, name, position, is_template) VALUES (?, ?, 0, 0)',
    [id, 'Upper A'],
  );

  Future<void> seedSession(String id, String date, {String? day}) => db.execute(
    'INSERT INTO sessions (id, date, day_template_id, split_label, duration_min) '
    'VALUES (?, ?, ?, ?, ?)',
    [id, date, day, 'Upper A', 40],
  );

  String name(String exerciseId) =>
      '${exerciseId[0].toUpperCase()}${exerciseId.substring(1)}';

  /// The selection [seed] pins for [exerciseId].
  CatalogSelectionEvidence selectionOf(String exerciseId) => syntheticSelection(
    exerciseId,
    label: name(exerciseId),
    externalLoad: true,
  );

  /// A stored custom row for [exerciseId] with its pinned context.
  Future<void> seed(String exerciseId) =>
      seedExercise(db, exerciseId, name(exerciseId));

  /// A finished set of [load] kg × 5 in [exerciseId]'s context.
  SetWrite catalogSet(
    String id,
    String exerciseId,
    int n,
    String load, {
    String? blockId,
  }) => SetWrite(
    id: id,
    exerciseId: exerciseId,
    setNumber: n,
    weightKg: null,
    reps: 0,
    rir: 1,
    isWarmup: false,
    blockId: blockId ?? 'block-$exerciseId',
    catalog: syntheticSetEvidence(
      exerciseId,
      load,
      '5',
      selection: selectionOf(exerciseId),
    ),
  );

  Future<void> saveWrite(SessionWrite w, {bool replace = false}) async {
    final old = await db.getOptional('SELECT * FROM sessions WHERE id=?', [
      w.id,
    ]);
    final dependencies = <String, OperationDependency>{};
    for (final set in w.sets) {
      if (await db.getOptional('SELECT id FROM exercises WHERE id=?', [
            set.exerciseId,
          ]) ==
          null) {
        await seed(set.exerciseId);
      }
      for (final dependency in await CatalogExecutionRepository.local(
        db,
      ).dependenciesForSelection(set.catalog!.selection)) {
        dependencies[dependency.operationId] = dependency;
      }
    }
    final state = await db.readTransaction(
      (tx) => tx.localState(LocalStateKind.draft, 'active'),
    );
    final revision = await commitWorkflowState(
      db,
      PreparedWorkflowState(
        db,
        {'draftId': 'fixture-draft'},
        {'draftId': 'fixture-draft', 'restStart': null, 'restTotal': 0},
        state?['revision'] as int? ?? 0,
      ),
    );
    final rows = await db.getAll(
      'SELECT id,revision FROM sets WHERE session_id=?',
      [w.id],
    );
    final repo = WorkoutRepository.local(db);
    await repo.commitPrepared(
      repo.prepareFinish(
        write: w,
        baseRevision: replace ? (old?['revision'] as int? ?? 1) : 0,
        setBases: {
          for (final r in rows) r['id'] as String: r['revision'] as int,
        },
        recovery: {'fixture': 'finished'},
        draftRevision: revision,
        draftId: 'fixture-draft',
        dependencies: dependencies.values.toList(),
      ),
    );
  }

  SessionWrite write(
    String id, {
    String? day,
    String date = '2026-09-23',
    int durationMin = 55,
    List<SetWrite>? sets,
  }) => SessionWrite(
    id: id,
    dateIso: date,
    dayTemplateId: day,
    splitLabel: 'Upper A',
    durationMin: durationMin,
    sets:
        sets ??
        [
          catalogSet('a', 'bench', 1, '102.50'),
          catalogSet('b', 'bench', 2, '100.00'),
        ],
  );

  group('writer (real DB)', () {
    test(
      'persistSession stores NULL for a training day that no longer exists',
      () async {
        await saveWrite(write('S', day: 'gone'));
        final row = await db.get(
          'SELECT day_template_id FROM sessions WHERE id = ?',
          ['S'],
        );
        expect(row['day_template_id'], isNull);
      },
    );

    test('persistSession keeps an existing training day', () async {
      await seedDay('d1');
      await saveWrite(write('S', day: 'd1'));
      final row = await db.get(
        'SELECT day_template_id FROM sessions WHERE id = ?',
        ['S'],
      );
      expect(row['day_template_id'], 'd1');
    });

    test(
      'replaceSession keeps the row and set IDs with one immutable replacement action and recoverable removed sets',
      () async {
        await seedDay('d1');
        await saveWrite(
          write(
            'S',
            day: 'd1',
            durationMin: 40,
            sets: [
              catalogSet('a', 'bench', 1, '100.00'),
              catalogSet('old', 'bench', 2, '95.00'),
            ],
          ),
        );

        final priorRevisions = await db.getAll(
          'SELECT * FROM record_revisions ORDER BY rowid',
        );
        await saveWrite(write('S', day: 'd1'), replace: true);
        expect(
          (await db.getAll(
            'SELECT * FROM record_revisions ORDER BY rowid',
          )).take(priorRevisions.length),
          priorRevisions,
        );

        final operation = await db.get(
          'SELECT * FROM operations WHERE target_id=? ORDER BY rowid DESC LIMIT 1',
          ['S'],
        );
        expect(operation['action'], 'catalogWorkoutReplace');
        expect(operation['target_id'], 'S');
        expect(operation['base_local_revision'], 1);
        expect(operation['input_bytes'], isNotEmpty);
        expect(operation['input_hash'], isNotEmpty);
        final revisions = await db.getAll(
          'SELECT * FROM record_revisions WHERE operation_id=?',
          [operation['operation_id']],
        );
        expect(
          revisions.map((r) => r['record_id']),
          containsAll(['S', 'a', 'b', 'old']),
        );
        expect(
          revisions.singleWhere((r) => r['record_id'] == 'old')['deleted'],
          1,
        );
        expect(
          (await db.get('SELECT * FROM sessions WHERE id=?', [
            'S',
          ]))['duration_min'],
          55,
        );
        expect(
          (await db.get('SELECT * FROM sets WHERE id=?', ['old']))['deleted'],
          1,
        );
        final sessions = await db.getAll('SELECT id, date FROM sessions');
        expect(sessions.single['id'], 'S');
        expect(sessions.single['date'], '2026-09-23');
        final sets = await db.getAll(
          'SELECT id, catalog_set_bytes FROM sets WHERE deleted=0 ORDER BY id',
        );
        expect(sets.map((r) => r['id']), ['a', 'b']);
        final a = await storedCatalogSet(db, sets.first['catalog_set_bytes']!);
        expect(a.metrics['reported_load']!.raw, '102.50');
      },
    );

    test(
      'replaceSession survives a training day deleted since the first finish',
      () async {
        await seedDay('d1');
        await saveWrite(
          write('S', day: 'd1', sets: [catalogSet('a', 'bench', 1, '100.00')]),
        );
        await db.execute('DELETE FROM day_templates WHERE id = ?', ['d1']);

        await saveWrite(write('S', day: 'd1'), replace: true);

        final operation = await db.get(
          'SELECT * FROM operations WHERE target_id=? ORDER BY rowid DESC LIMIT 1',
          ['S'],
        );
        expect(operation['action'], 'catalogWorkoutReplace');
        expect(
          (await db.get('SELECT * FROM sessions WHERE id=?', [
            'S',
          ]))['original_day_id'],
          'd1',
        );
        expect((await db.getAll('SELECT id FROM sessions')).single['id'], 'S');
      },
    );

    test(
      'replaceSession refuses an absent recovered identity rather than inventing history',
      () async {
        await expectLater(
          saveWrite(write('S', day: 'gone'), replace: true),
          throwsA(isA<StoreException>()),
        );
        expect(await db.getAll('SELECT * FROM sessions'), isEmpty);
        expect(await db.getAll('SELECT * FROM sets'), isEmpty);
        expect(await db.getAll('SELECT * FROM operations'), isEmpty);
      },
    );
  });

  group('repository (real DB)', () {
    test('sessionById returns the row, or null once it is gone', () async {
      await seedSession('S', '2026-09-23', day: 'd1');
      final repo = SessionRepository.local(db);
      final row = (await repo.sessionById('S'))!;
      expect(row.date, '2026-09-23');
      expect(row.durationMin, 40);
      expect(await repo.sessionById('nope'), isNull);
    });
  });

  group('addBlock baseline (real DB)', () {
    Future<ActiveSessionController> controllerWithBench() async {
      await saveWrite(
        write(
          'Y',
          date: '2026-09-22',
          sets: [catalogSet('y1', 'bench', 1, '90.00')],
        ),
      );
      await saveWrite(
        write('S', sets: [catalogSet('s1', 'bench', 1, '100.00')]),
      );
      final c = ActiveSessionController()
        ..seedForTest(
          SessionDraft(
            templateId: null,
            name: 'Upper A',
            focus: '',
            startedAt: DateTime(2026, 9, 23, 9),
            blocks: [],
          ),
        );
      addTearDown(c.dispose);
      final bench = (await ExerciseRepository.local(db).byId('bench'))!;
      await c.addBlock(
        bench,
        sessionRepo: SessionRepository.local(db),
        catalogSelection: selectionOf('bench'),
      );
      return c;
    }

    // Blocks are keyed by exercise id on screen: a second block for the same
    // exercise duplicates the key and the live workout glitches.
    test('an exercise already in the workout is not added again', () async {
      final c = await controllerWithBench();
      final bench = (await ExerciseRepository.local(db).byId('bench'))!;
      await c.addBlock(
        bench,
        sessionRepo: SessionRepository.local(db),
        catalogSelection: selectionOf('bench'),
      );
      expect(c.draft.blocks, hasLength(1));
    });

    test('two adds of the same exercise in flight add it once', () async {
      await seed('row');
      final c = await controllerWithBench();
      final row = (await ExerciseRepository.local(db).byId('row'))!;
      final repo = SessionRepository.local(db);
      await Future.wait([
        c.addBlock(
          row,
          sessionRepo: repo,
          catalogSelection: selectionOf('row'),
        ),
        c.addBlock(
          row,
          sessionRepo: repo,
          catalogSelection: selectionOf('row'),
        ),
      ]);
      expect(c.draft.blocks.map((b) => b.exercise.id), ['bench', 'row']);
    });
  });

  group('restoreFinishedDraft (real DB)', () {
    Exercise bench() => const Exercise(
      id: 'bench',
      name: 'Bench',
      slug: 'bench',
      compound: true,
      isTemplate: false,
    );

    BlockState benchBlock() => BlockState(
      blockId: 'block-bench',
      catalogSelection: selectionOf('bench'),
      exercise: bench(),
      resolved: ResolvedSlot(
        exercise: bench(),
        workSets: 3,
        warmupSets: 0,
        repLow: 5,
        repHigh: 8,
        rirLow: 1,
        rirHigh: 2,
      ),
      warmupSets: [],
      workingSets: [
        syntheticLiveSet(
          's1',
          selectionOf('bench'),
          load: '100',
          rir: 1,
          done: true,
        ),
        syntheticLiveSet('s3', selectionOf('bench'), load: '95', rir: 1),
      ],
      expanded: true,
      bestKg: 90,
    );

    FinishedSession finished(List<BlockState> blocks) => FinishedSession(
      sessionId: 'S',
      sessionDate: '2026-09-23',
      finishedAt: DateTime(2026, 9, 23, 10, 0),
      elapsedSeconds: 2400,
      draft: SessionDraft(
        templateId: null,
        name: 'Upper A',
        focus: '',
        startedAt: DateTime(2026, 9, 23, 9, 20),
        blocks: blocks,
      ),
    );

    test(
      'restores the snapshot, keeps a History-added exercise, continues the clock',
      () async {
        await saveWrite(
          write(
            'S',
            sets: [
              catalogSet('s1', 'bench', 1, '100.00'),
              catalogSet('x1', 'curl', 2, '22.50'), // added in History
            ],
          ),
        );
        final repo = SessionRepository.local(db);
        final now = DateTime(2026, 9, 23, 10, 10);

        final d = await restoreFinishedDraft(
          finished([benchBlock()]),
          await repo.setsForSession('S'),
          durationMin: 39,
          exerciseRepo: ExerciseRepository.local(db),
          sessionRepo: repo,
          now: now,
        );

        expect(d.sessionId, 'S');
        expect(d.sessionDate, '2026-09-23');
        expect(d.startedAt, now.subtract(const Duration(seconds: 2400)));
        expect(d.blocks.map((b) => b.exercise.id), ['bench', 'curl']);
        expect(d.blocks[0].workingSets.map((s) => s.id), ['s1', 's3']);
        expect(d.blocks[0].bestKg, 90); // the snapshot's pre-workout baseline
        final curl = d.blocks[1];
        expect(curl.exercise.name, 'Curl');
        expect(curl.workingSets.single.id, 'x1');
        expect(curl.workingSets.single.done, isTrue);
      },
    );

    test('a History-added exercise with an earlier session gets that '
        "session's references, not this workout's", () async {
      // An earlier workout of the curl: its best and last top are 25 kg.
      await saveWrite(
        write(
          'E',
          date: '2026-09-10',
          sets: [
            catalogSet('e1', 'curl', 1, '20.00'),
            catalogSet('e2', 'curl', 2, '25.00'),
          ],
        ),
      );
      // This workout's curl, added in History, is heavier still: it must not
      // become its own baseline.
      await saveWrite(
        write(
          'S',
          sets: [
            catalogSet('s1', 'bench', 1, '100.00'),
            catalogSet('x1', 'curl', 2, '27.50'),
          ],
        ),
      );
      final repo = SessionRepository.local(db);

      final d = await restoreFinishedDraft(
        finished([benchBlock()]),
        await repo.setsForSession('S'),
        durationMin: 39,
        exerciseRepo: ExerciseRepository.local(db),
        sessionRepo: repo,
        now: DateTime(2026, 9, 23, 10, 10),
      );

      final curl = d.blocks.singleWhere((b) => b.exercise.id == 'curl');
      expect(curl.workingSets.single.id, 'x1');
      expect(curl.bestKg, 25);
      expect(curl.lastTop, (weight: 25.0, reps: 5, date: '2026-09-10'));
      final key = selectionOf('curl').compatibilityKey;
      expect(curl.catalogBaselines.keys, [key]);
      expect(curl.catalogBaselines[key]!.raw, '25.00');
      expect(
        curl.catalogLastSets[key]!.map(
          (set) => set.metrics['reported_load']!.raw,
        ),
        ['20.00', '25.00'],
      );
      // The PR rule reads that baseline: 27.5 kg over 25 kg is a PR.
      expect(catalogTopForSet(curl, curl.workingSets.single), (
        id: 'x1',
        isPr: true,
      ));
    });

    test(
      'drops a planned-only block whose exercise was deleted; keeps logged sets of a deleted exercise',
      () async {
        await saveWrite(
          write(
            'S',
            sets: [
              catalogSet('s1', 'bench', 1, '100.00'),
              catalogSet('z1', 'gone2', 2, '30.00'),
            ],
          ),
        );
        // The app refuses to delete an exercise with logged sets; the row is
        // tombstoned directly, as the placeholder's fallback expects.
        await db.execute("UPDATE exercises SET deleted=1 WHERE id='gone2'");
        final ghost = Exercise(
          id: 'gone1',
          name: 'Ghost',
          slug: 'ghost',
          compound: false,
          isTemplate: false,
        );
        final planned = BlockState(
          catalogSelection: selectionOf('gone1'),
          exercise: ghost,
          resolved: ResolvedSlot(
            exercise: ghost,
            workSets: 1,
            warmupSets: 0,
            repLow: 8,
            repHigh: 12,
            rirLow: 1,
            rirHigh: 2,
          ),
          warmupSets: [],
          workingSets: [
            syntheticLiveSet(
              'g1',
              selectionOf('gone1'),
              load: '10',
              reps: '10',
              rir: 1,
            ),
          ],
          expanded: true,
        );
        final repo = SessionRepository.local(db);
        final d = await restoreFinishedDraft(
          finished([benchBlock(), planned]),
          await repo.setsForSession('S'),
          durationMin: 40,
          exerciseRepo: ExerciseRepository.local(db),
          sessionRepo: repo,
          now: DateTime(2026, 9, 23, 10, 10),
        );
        expect(d.blocks.map((b) => b.exercise.id), ['bench', 'gone2']);
        expect(d.blocks[1].exercise.name, 'gone2'); // placeholder, rows kept
        expect(d.blocks[1].workingSets.single.id, 'z1');
      },
    );

    test('a stale snapshot cannot roll the clock back', () async {
      await saveWrite(
        write('S', sets: [catalogSet('s1', 'bench', 1, '100.00')]),
      );
      final repo = SessionRepository.local(db);
      final now = DateTime(2026, 9, 23, 10, 10);
      final d = await restoreFinishedDraft(
        finished([benchBlock()]),
        await repo.setsForSession('S'),
        durationMin: 55,
        exerciseRepo: ExerciseRepository.local(db),
        sessionRepo: repo,
        now: now,
      );
      expect(d.startedAt, now.subtract(const Duration(minutes: 55)));
    });
  });

  group('resume end to end (real DB)', () {
    // Computed per test in setUp, not when the group is defined, so a run
    // that crosses midnight stays consistent.
    late String yesterday;

    Exercise exercise(String id, String name) => Exercise(
      id: id,
      name: name,
      slug: '$name-$id',
      compound: true,
      isTemplate: false,
    );

    BlockState block(
      Exercise e,
      List<SetState> warm,
      List<SetState> work,
      double best,
    ) => BlockState(
      catalogSelection: selectionOf(e.id),
      exercise: e,
      resolved: ResolvedSlot(
        exercise: e,
        workSets: work.length,
        warmupSets: warm.length,
        repLow: 5,
        repHigh: 8,
        rirLow: 1,
        rirHigh: 2,
      ),
      warmupSets: warm,
      workingSets: work,
      expanded: true,
      bestKg: best,
      lastTop: (weight: best, reps: 5, date: yesterday),
    );

    SetState mkSet(
      String exerciseId,
      String id,
      double w, {
      bool done = true,
      bool warmup = false,
    }) => syntheticLiveSet(
      id,
      selectionOf(exerciseId),
      load: syntheticLoadText(w),
      reps: warmup ? '8' : '5',
      rir: warmup ? null : 1,
      warmup: warmup,
      done: done,
    );

    /// Row block FIRST — 'row' sorts after 'bench', so a restore that took its
    /// order from the DB (exercise_id order) would put bench first.
    SessionDraft freshDraft() => SessionDraft(
      templateId: 'd1',
      name: 'Upper A',
      focus: 'Push',
      startedAt: DateTime.now().subtract(const Duration(minutes: 40)),
      blocks: [
        block(exercise('row', 'Row'), [], [
          mkSet('row', 't1', 52.5),
          mkSet('row', 't2', 52.5, done: false),
        ], 50),
        block(
          exercise('bench', 'Bench'),
          [mkSet('bench', 'w1', 40, warmup: true)],
          [
            mkSet('bench', 's1', 100),
            mkSet('bench', 's2', 95),
            mkSet('bench', 's3', 95, done: false),
          ],
          90,
        ),
      ],
    );

    late SessionManager m;
    late DraftStore drafts;

    setUp(() async {
      yesterday = isoDate(DateTime.now().subtract(const Duration(days: 1)));
      await seedDay('d1');
      await saveWrite(
        write(
          'Y',
          day: 'd1',
          date: yesterday,
          sets: [
            catalogSet('y1', 'bench', 1, '90.00'),
            catalogSet('y2', 'row', 2, '50.00'),
          ],
        ),
      );
      drafts = DraftStore.local(db);
      m = SessionManager(
        finishedStore: FinishedSessionStore.local(db),
        draftStore: drafts,
      );
    });

    tearDown(() => m.dispose());

    /// The production finish path: one real write transaction, then the
    /// snapshot handed to the manager once it has committed.
    Future<FinishedSession> finish(ActiveSessionController c) async {
      final id = await finishWorkout(
        c,
        m,
        repository: WorkoutRepository.local(db),
      );
      final f = m.lastFinished!;
      expect(f.sessionId, id);
      expect(f, same(c.lastFinished));
      return f;
    }

    Future<FinishedSession> finishFresh() async {
      await drafts.load();
      final c = ActiveSessionController(draftStore: drafts)
        ..seedForTest(freshDraft());
      addTearDown(c.dispose);
      await c.flushPersistence();
      m.register(c);
      return finish(c);
    }

    Future<ActiveSessionController?> resume(
      FinishedSession f, {
      DateTime? now,
    }) => prepareResume(
      m,
      f.sessionId,
      sessionRepo: SessionRepository.local(db),
      exerciseRepo: ExerciseRepository.local(db),
      draftStore: drafts,
      now: now ?? f.finishedAt.add(const Duration(minutes: 5)),
    );

    test(
      'finish → resume → finish again leaves one session with the original id and date',
      () async {
        final f = await finishFresh();
        final c = (await resume(f))!;

        expect(m.active, same(c));
        final d = c.draft;
        expect(d.sessionId, f.sessionId);
        expect(d.blocks.map((b) => b.exercise.id), ['row', 'bench']);
        expect(
          (await drafts.load())?.sessionId,
          f.sessionId,
        ); // persisted before register
        // The clock continues from the finish: resumed 5 minutes later, the
        // workout time is still the elapsed time at finish.
        expect(
          d.startedAt,
          f.finishedAt
              .add(const Duration(minutes: 5))
              .subtract(Duration(seconds: f.elapsedSeconds)),
        );
        final s3 = d.blocks[1].workingSets.last;
        expect(s3.id, 's3');
        expect(s3.done, isFalse);

        c.toggleDone(d.blocks[1], s3);
        await finish(c);

        final sessions = await db.getAll(
          'SELECT id, date FROM sessions WHERE id != ?',
          ['Y'],
        );
        expect(sessions.single['id'], f.sessionId);
        expect(
          sessions.single['date'],
          f.sessionDate,
        ); // the first finish's date
        final sets = await db.getAll(
          'SELECT id FROM sets WHERE deleted=0 AND session_id = ? ORDER BY id',
          [f.sessionId],
        );
        expect(sets.map((r) => r['id']), ['s1', 's2', 's3', 't1', 'w1']);
        expect(m.hasActive, isFalse);
        expect(m.lastFinished!.sessionId, f.sessionId);
      },
    );

    test(
      'the re-finish records one workoutReplace and preserves the workout identity',
      () async {
        final f = await finishFresh();
        final originalOperation = await db.get(
          'SELECT * FROM operations WHERE target_id=?',
          [f.sessionId],
        );
        final c = (await resume(f))!;
        await finish(c);

        final operations = await db.getAll(
          'SELECT * FROM operations WHERE target_id=? ORDER BY rowid',
          [f.sessionId],
        );
        expect(operations.map((r) => r['action']), [
          'catalogWorkoutFinish',
          'catalogWorkoutReplace',
        ]);
        expect(operations.first, originalOperation);
        expect(operations.last['base_local_revision'], 1);
        expect(
          operations.last['operation_id'],
          isNot(originalOperation['operation_id']),
        );
        expect(operations.last['input_bytes'], isNotEmpty);
        expect(operations.last['input_hash'], isNotEmpty);
        expect(
          (await db.get('SELECT * FROM sessions WHERE id=?', [
            f.sessionId,
          ]))['revision'],
          2,
        );
      },
    );

    test(
      'a training day deleted before the re-finish does not cost the session',
      () async {
        final f = await finishFresh();
        await db.execute('DELETE FROM day_templates WHERE id = ?', ['d1']);
        final c = (await resume(f))!;
        await finish(c);

        expect(
          (await db.get('SELECT * FROM sessions WHERE id=?', [
            f.sessionId,
          ]))['original_day_id'],
          'd1',
        );
        expect(
          (await db.get('SELECT * FROM sessions WHERE id=?', [
            f.sessionId,
          ]))['day_template_id'],
          isNull,
        );
        expect(
          (await db.getAll('SELECT id FROM sessions WHERE id = ?', [
            f.sessionId,
          ])).length,
          1,
        );
      },
    );

    test(
      'a workout tombstone during resume requires explicit restore and never recreates history',
      () async {
        final f = await finishFresh();
        final c = (await resume(f))!;
        await SessionRepository.local(
          db,
        ).deleteSession(f.sessionId, observedRevision: 1);
        final before = await db.store.inventory();
        await expectLater(finish(c), throwsA(isA<StoreException>()));
        expect(await db.store.inventory(), before);
        expect(c.hasSession, isTrue);
        expect(c.pendingFinish, isNotNull);
        expect(
          (await db.get('SELECT * FROM sessions WHERE id=?', [
            f.sessionId,
          ]))['deleted'],
          1,
        );
      },
    );

    // Supersets and drop sets A9 and A17: row and bench in a superset, finished
    // by mistake in round 2 in the middle of a drop set.
    group('a superset with drops', () {
      Future<ActiveSessionController> startSuperset() async {
        await drafts.load();
        final draft = freshDraft();
        for (final b in draft.blocks) {
          b.supersetId = 'ss';
        }
        final c = ActiveSessionController(draftStore: drafts)
          ..seedForTest(draft);
        addTearDown(c.dispose);
        await c.flushPersistence();
        m.register(c);
        // s2 gets three drops: one logged, one open and untouched, one typed.
        final bench = draft.blocks[1];
        final s2 = bench.workingSets[1];
        for (var i = 0; i < 3; i++) {
          c.addDrop(bench, s2);
        }
        c.updateCatalogMetric(s2, 'reported_load', '50.0', drop: s2.drops.last);
        c.focusSet(s2, drop: s2.drops.first);
        c.logLivePart();
        return c;
      }

      List<String> order(ActiveSessionController c) => [
        for (final part in c.parts)
          '${part.set.id}'
              '${part.dropNumber == null ? '' : '.${part.dropNumber}'}'
              '${part.round == null ? '' : ' r${part.round}'}'
              '${part.done ? ' done' : ''}'
              ' ${part.evidence!.metrics['reported_load']!.raw}',
      ];
      const atFinish = [
        'w1 done 40',
        't1 r1 done 52.5',
        's1 r1 done 100',
        't2 r2 52.5',
        's2 r2 done 95',
        's2.1 r2 done 75',
        's2.2 r2 60',
        's2.3 r2 50.0',
        's3 r3 95',
      ];
      Future<List<Map<String, Object?>>> stored(String id) => db.getAll(
        'SELECT id,set_number,block_id,superset_id FROM sets '
        'WHERE deleted=0 AND session_id=? ORDER BY set_number',
        [id],
      );
      Future<Map<String, LoggedSet>> logged(String id) async => {
        for (final s in await SessionRepository.local(db).setsForSession(id))
          s.id: s,
      };
      Future<int> revision(String id) async =>
          (await SessionRepository.local(db).sessionById(id))!.localRevision!;

      test('finished by mistake and resumed: the same order, rounds and open '
          'drops; stored exercise by exercise, and finished again as it '
          'was', () async {
        final c = await startSuperset();
        expect(order(c), atFinish);
        expect(c.livePart!.set.id, 't2');
        expect(c.unloggedWorkingSets, 3);
        final f = await finish(c);
        final rows = await stored(f.sessionId);
        expect(rows.map((r) => r['id']), ['t1', 'w1', 's1', 's2']);
        expect(rows.map((r) => r['set_number']), [1, 2, 3, 4]);
        expect(rows.map((r) => r['superset_id']), everyElement('ss'));
        expect(
          [
            for (final drop in (await logged(
              f.sessionId,
            ))['s2']!.catalog!.drops)
              drop['reported_load']!.raw,
          ],
          ['75'],
          reason: 'the open drops are left out',
        );

        final again = (await resume(f))!;
        expect(order(again), atFinish);
        expect(again.livePart!.set.id, 't2');
        final bytes = await db.getAll(
          'SELECT id,catalog_set_bytes FROM sets WHERE deleted=0 '
          'AND session_id=? ORDER BY id',
          [f.sessionId],
        );
        await finish(again);
        expect(await stored(f.sessionId), rows);
        expect(
          await db.getAll(
            'SELECT id,catalog_set_bytes FROM sets WHERE deleted=0 '
            'AND session_id=? ORDER BY id',
            [f.sessionId],
          ),
          bytes,
        );
      });

      test('a logged drop deleted and its set changed in History: the open '
          'drops stay and the untouched one follows', () async {
        final f = await finish(await startSuperset());
        final repo = SessionRepository.local(db);
        final s2 = (await logged(f.sessionId))['s2']!;
        await repo.commitPrepared(
          repo.prepareCatalogSetEdit(
            sessionId: f.sessionId,
            workoutRevision: await revision(f.sessionId),
            setId: s2.id,
            setRevision: s2.localRevision!,
            evidence: s2.catalog!
                .withMetrics(loadAndReps('60', '7'))
                .withDrops(const []),
          ),
        );
        final c = (await resume(f))!;
        expect(order(c), [
          ...atFinish.take(4),
          's2 r2 done 60',
          's2.1 r2 47.5',
          's2.2 r2 50.0',
          's3 r3 95',
        ]);
      });

      test('A11 a logged drop marked as not done after Resume keeps the value '
          'the person logged', () async {
        final c = (await resume(await finish(await startSuperset())))!;
        final bench = c.draft.blocks[1];
        final s2 = bench.workingSets[1];
        final drop = s2.drops.first;
        expect(c.undoLog(s2, drop: drop), isTrue);
        c.addDrop(bench, s2);
        c.updateCatalogMetric(s2, 'reported_load', '50');
        expect(drop.metrics['reported_load']!.raw, '75');
      });

      test('a set added in History comes back apart; its section or the '
          'superset moved, the superset stays one', () async {
        final f = await finish(await startSuperset());
        final repo = SessionRepository.local(db);
        final block = (await logged(f.sessionId))['s1']!.blockId!;
        await repo.preloadCatalogDependencies(selectionOf('bench'));
        await repo.commitPrepared(
          repo.prepareCatalogSetAdd(
            sessionId: f.sessionId,
            workoutRevision: await revision(f.sessionId),
            setId: 'added',
            evidence: syntheticSetEvidence(
              'bench',
              '80',
              '10',
              selection: selectionOf('bench'),
            ),
            blockId: block,
          ),
        );
        List<int> groups(ActiveSessionController c) => [
          for (final group in c.groups) group.length,
        ];
        final c = (await resume(f))!;
        expect(groups(c), [2, 1]);
        final section = c.draft.blocks.last;
        expect(section.workingSets.single.id, 'added');
        expect(section.blockId, block);
        c.moveGroupTo(0, 1);
        expect(groups(c), [1, 2]);
        final again = await finish(c);
        final rows = await stored(f.sessionId);
        expect(rows.map((r) => r['id']), ['added', 't1', 'w1', 's1', 's2']);
        expect(rows.map((r) => r['superset_id']), [
          null,
          'ss',
          'ss',
          'ss',
          'ss',
        ]);
        expect(rows.first['block_id'], block);
        expect({for (final r in rows.skip(2)) r['block_id']}, hasLength(1));
        expect(rows.last['block_id'], isNot(block));
        expect(setSupersets((await logged(f.sessionId)).values).single.blocks, [
          rows[1]['block_id'],
          rows[2]['block_id'],
        ]);
        // The snapshot has the new ID too: nothing changes once more.
        await finish((await resume(again))!);
        expect(await stored(f.sessionId), rows);
      });

      test('with one exercise logged nothing is stored as a superset, and '
          'Resume still has it', () async {
        final c = await startSuperset();
        c.toggleDone(c.draft.blocks[0], c.draft.blocks[0].workingSets[0]);
        final f = await finish(c);
        final rows = await stored(f.sessionId);
        expect(rows.map((r) => r['superset_id']), everyElement(isNull));
        final again = (await resume(f))!;
        expect(again.groups.first, hasLength(2));
      });
    });

    test('History edits between finish and resume survive', () async {
      final f = await finishFresh();
      final repo = SessionRepository.local(db);
      final logged = {
        for (final s in await repo.setsForSession(f.sessionId)) s.id: s,
      };
      Future<int> workoutRevision() async =>
          (await repo.sessionById(f.sessionId))!.localRevision!;
      final benchSelection = selectionOf('bench');
      await repo.preloadCatalogDependencies(benchSelection);
      await repo.commitPrepared(
        repo.prepareCatalogSetEdit(
          sessionId: f.sessionId,
          workoutRevision: await workoutRevision(),
          setId: 's2',
          setRevision: logged['s2']!.localRevision!,
          // With a drop, which the resume brings back (supersets A2).
          evidence: syntheticSetEvidence(
            'bench',
            '97.5',
            '6',
            selection: benchSelection,
          ).withDrops([loadAndReps('77.50', '5')]),
        ),
      );
      final t1 = (await repo.setsForSession(
        f.sessionId,
      )).singleWhere((s) => s.id == 't1');
      // The History editor's delete of a catalog set.
      await repo.commitPrepared(
        repo.prepareHistoryEdit(
          f.sessionId,
          (await repo.sessionById(f.sessionId))!.localRevision!,
          {
            'catalog_contract': 1,
            'mode': 'delete',
            'set': {'id': t1.id, 'base': t1.localRevision},
          },
        ),
      );
      const added = 'history-added';
      await repo.commitPrepared(
        repo.prepareCatalogSetAdd(
          sessionId: f.sessionId,
          workoutRevision: await workoutRevision(),
          setId: added,
          evidence: syntheticSetEvidence(
            'bench',
            '80',
            '10',
            selection: benchSelection,
          ),
          blockId: logged['s1']!.blockId!,
        ),
      );

      final d = (await resume(f))!.draft;
      final bench = d.blocks.firstWhere((b) => b.exercise.id == 'bench');
      expect(bench.workingSets.map((s) => s.id), ['s1', 's2', 's3']);
      expect(syntheticLoadOf(bench.workingSets[1]), '97.5');
      expect(bench.workingSets[1].catalog!.metrics['repetitions']!.raw, '6');
      expect(
        bench.workingSets[1].loggedCatalog!.drops.single['reported_load']!.raw,
        '77.50',
      );
      // In a catalog workout a set added in History comes back done, as a
      // run of its own after the workout's blocks, in its set's context.
      final history = d.blocks.last;
      expect(history.exercise.id, 'bench');
      expect(history.workingSets.map((s) => s.id), [added]);
      expect(history.workingSets.single.done, isTrue);
      expect(
        history.catalogSelection!.compatibilityKey,
        benchSelection.compatibilityKey,
      );
      final row = d.blocks.firstWhere((b) => b.exercise.id == 'row');
      expect(row.workingSets.map((s) => s.id), [
        't2',
      ]); // t1 deleted, t2 planned
    });

    test(
      'discarding a resumed workout leaves the finished rows untouched and resumable',
      () async {
        final f = await finishFresh();
        Future<List<Map<String, Object?>>> rows() async => [
          for (final r in await db.getAll('SELECT * FROM sessions ORDER BY id'))
            Map.of(r),
          for (final r in await db.getAll('SELECT * FROM sets ORDER BY id'))
            Map.of(r),
        ];
        final before = await rows();

        final c = (await resume(f))!;
        final bench = c.draft.blocks[1];
        c.toggleDone(bench, bench.workingSets.last);
        await c.discard();

        expect(await rows(), before);
        expect(m.hasActive, isFalse);
        expect(m.lastFinished, same(f));
        expect(await resume(f), isNotNull);
      },
    );

    test(
      'two overlapping resume calls register exactly one controller',
      () async {
        final f = await finishFresh();
        final results = await Future.wait([resume(f), resume(f)]);
        final controllers = results
            .whereType<ActiveSessionController>()
            .toList();
        expect(controllers.length, 1);
        expect(m.active, same(controllers.single));
        expect(m.launching, isFalse);
      },
    );

    test('a snapshot block without a selection fails the resume as '
        'catalog_bytes_required and changes nothing', () async {
      final f = await finishFresh();
      // Handed to the manager in memory only: a stored snapshot with such a
      // block makes the next open refuse the profile, and the finish refuses
      // to prepare one (catalog send follow-ups D3).
      final bench = f.draft.blocks[1];
      final native = FinishedSession(
        sessionId: f.sessionId,
        sessionDate: f.sessionDate,
        finishedAt: f.finishedAt,
        elapsedSeconds: f.elapsedSeconds,
        draft: f.draft.deepCopy()
          ..blocks.add(
            BlockState(
              exercise: bench.exercise,
              resolved: bench.resolved,
              warmupSets: [],
              workingSets: [
                SetState(
                  id: 'native-set',
                  weightKg: 60,
                  reps: 5,
                  rir: null,
                  isWarmup: false,
                  done: false,
                ),
              ],
              expanded: true,
            ),
          ),
      );
      m.adoptCommitted(native);
      final before = await db.store.inventory();

      await expectLater(
        resume(native),
        throwsA(
          isA<StoreException>().having(
            (e) => e.category,
            'category',
            catalogBytesRequired,
          ),
        ),
      );
      expect(await db.store.inventory(), before);
      expect(m.hasActive, isFalse);
      expect(m.launching, isFalse);

      // Control: the snapshot the finish committed resumes.
      m.adoptCommitted(f);
      expect(await resume(f), isNotNull);
      expect(await db.store.inventory(), isNot(before));
    });

    test(
      'an expired snapshot, a running workout or a vanished session is not resumed',
      () async {
        final f = await finishFresh();
        expect(
          await resume(f, now: f.finishedAt.add(const Duration(days: 2))),
          isNull,
        );

        final other = ActiveSessionController(draftStore: drafts)
          ..seedEmpty(name: 'Custom', focus: '');
        addTearDown(other.dispose);
        m.register(other);
        expect(await resume(f), isNull);
        await other.discard();

        await SessionRepository.local(
          db,
        ).deleteSession(f.sessionId, observedRevision: 1);
        await expectLater(resume(f), throwsA(isA<StoreException>()));
        expect(m.lastFinished, same(f)); // retained for explicit review/restore
      },
    );
  });
}
