import 'dart:convert';
import 'dart:io';

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/catalog_ui/catalog_scope.dart';
import 'package:alkion/data/exercise_repository.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/domain/evidence.dart';
import 'package:alkion/domain/local_action.dart';
import 'package:alkion/main.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/shell/session_launcher.dart';
import 'package:alkion/store/local_store.dart';
import 'package:flutter_test/flutter_test.dart';

import '../catalog/catalog_fixture.dart';
import '../support/screen_harness.dart' show FixtureDatabase;

CatalogBundle _bundle() =>
    CatalogBundle.fromJsonString(jsonEncode(syntheticCatalog()));

/// Every derived row of the retired pre-catalog model, by either key.
Future<List<Map<String, dynamic>>> _compatRows(LocalDatabase store) =>
    store.getAll(
      'SELECT result_id FROM derived_results '
      "WHERE profile_version='reps-compat/1' OR view='legacy-local'",
    );

CatalogSetEvidence _evidence(CatalogSelectionEvidence selection, String kg) =>
    CatalogSetEvidence(
      selection: selection,
      metrics: {
        'reported_load': CatalogMetricEvidence.fromInput(
          kg,
          metric: 'reported_load',
          unit: 'kg',
        ),
        'repetitions': CatalogMetricEvidence.fromInput(
          '8',
          metric: 'repetitions',
          unit: 'count',
        ),
      },
    );

/// S7: no draft, finish, resume-finish, History edit or visibility path
/// writes a `reps-compat/1` derived result. Real SQLite under the runtime.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temporary;
  AlkionRuntime? runtime;
  setUp(() async {
    runtime = null;
    temporary = await Directory.systemTemp.createTemp('alkion-no-compat-');
  });
  tearDown(() async {
    await runtime?.close();
    await temporary.delete(recursive: true);
  });

  Future<AlkionRuntime> open() async => runtime = await AlkionRuntime.open(
    Directory('${temporary.path}/dev.animusstudio.alkion.dev'),
    catalogBundle: _bundle(),
  );

  test('catalog draft, finish, resume, History edits and visibility write '
      'no reps-compat/1 row', () async {
    final runtime = await open();
    final store = runtime.store;
    final sessions = SessionRepository.local(store);
    final exercises = ExerciseRepository.local(store);
    Future<void> none(String step) async =>
        expect(await _compatRows(store), isEmpty, reason: step);

    final state = runtime.catalog!;
    final choice = CatalogChoice.variant(state.bundle.variants.values.first.id);
    final exercise = await state.materialize(choice, exercises, locale: 'en');
    final selection = state.selectionFor(choice)!;

    // Draft: every change below commits the draft through local state.
    final c = ActiveSessionController(draftStore: runtime.sessions.draftStore)
      ..seedEmpty(name: 'Catalog', focus: '');
    runtime.sessions.register(c);
    await c.addCatalogBlock(exercise, selection, sessionRepo: sessions);
    final set = c.draft.blocks.single.workingSets.single;
    c.updateCatalogMetric(set, 'reported_load', '40');
    c.updateCatalogMetric(set, 'repetitions', '8');
    c.focusSet(set);
    c.logLiveSet(showRir: false);
    await c.flushPersistence();
    await none('draft');

    final workout = await finishWorkout(
      c,
      runtime.sessions,
      repository: WorkoutRepository.local(store),
    );
    await none('finish');
    // The catalog path does derive: only its own catalog-load/1 rows.
    expect(
      (await store.getAll(
        'SELECT DISTINCT profile_version FROM derived_results',
      )).map((r) => r['profile_version']),
      ['catalog-load/1'],
    );

    final resumed = (await prepareResume(
      runtime.sessions,
      workout,
      sessionRepo: sessions,
      exerciseRepo: exercises,
      draftStore: runtime.sessions.draftStore!,
    ))!;
    await none('resume');
    await finishWorkout(
      resumed,
      runtime.sessions,
      repository: WorkoutRepository.local(store),
    );
    await none('resume finish');

    final logged = (await sessions.setsForSession(workout)).single;
    await sessions.preloadCatalogDependencies(selection);
    await sessions.commitPrepared(
      sessions.prepareCatalogSetEdit(
        sessionId: workout,
        workoutRevision: (await sessions.sessionById(workout))!.localRevision!,
        setId: logged.id,
        setRevision: logged.localRevision!,
        evidence: _evidence(selection, '45'),
      ),
    );
    await none('History edit');
    await sessions.commitPrepared(
      sessions.prepareCatalogSetAdd(
        sessionId: workout,
        workoutRevision: (await sessions.sessionById(workout))!.localRevision!,
        setId: 'history-add',
        evidence: _evidence(selection, '42.5'),
        blockId: logged.blockId!,
      ),
    );
    await none('History add');
    await sessions.setsForSession(workout);
    await sessions.deleteSet('history-add');
    await none('History set delete');

    final revision = (await sessions.sessionById(workout))!.localRevision!;
    await sessions.deleteSession(workout, observedRevision: revision);
    await none('workout delete');
    await sessions.commitPrepared(
      sessions.prepareDelete(workout, revision + 1, restore: true),
    );
    await none('workout restore');
  });

  // Before the legacy store removal these were the paths that wrote one
  // compat row per set: a finish of a set without catalog bytes, and a
  // History edit that re-copied its exercise's sets. Neither writes one now,
  // and an edit no longer bumps the revisions of the sets it did not touch.
  // The live workout no longer builds or finishes a block without a
  // selection (catalog send follow-ups plan, T2), so the finished workout is
  // planted as stored rows with their revisions; the History edits of its
  // sets are T3's subject. On the current schema the data layer refuses
  // those writes (a row without catalog bytes;
  // `catalog_bytes_refusal_test.dart`), so they run on the explicit
  // pre-catalog schema-4 fixture store, which has no catalog bytes columns
  // and is below that refusal.
  test('History edits of a set without catalog bytes write no '
      'reps-compat/1 row', () async {
    final press = ExerciseDraft(
      name: 'Synthetic press',
      compound: true,
      defaultWarmupSets: 0,
      defaultWorkingSets: 2,
      defaultRepLow: 5,
      defaultRepHigh: 5,
    );
    final store = await FixtureDatabase.openPreCatalogSchema4(
      Directory('${temporary.path}/fixture'),
    );
    addTearDown(store.close);
    final sessions = SessionRepository.local(store);
    final exercises = ExerciseRepository.local(store);
    Future<void> none(String step) async =>
        expect(await _compatRows(store), isEmpty, reason: step);

    final created = exercises.prepareExercise(press);
    await exercises.commitPrepared(created);
    final native = (await exercises.byId(created.action.target.id))!;
    Future<void> plant(
      RecordKind kind,
      String id,
      Map<String, Object?> fields,
    ) => store.writeTransaction((tx) async {
      final ref = LocalRef(tx.profileId, kind, id);
      final revision = await tx.writeRevision(
        ref,
        localBytes(fields),
        layer: 'sourceSelection',
      );
      await tx.putRecord(ref, revision, fields);
    });
    const workout = 'native-workout';
    await plant(RecordKind.workout, workout, {
      'date': '2026-11-02',
      'split_label': 'Plain',
      'duration_min': 40,
    });
    for (final n in [1, 2]) {
      await plant(RecordKind.workoutSet, 'native-set-$n', {
        'session_id': workout,
        'exercise_id': native.id,
        'set_number': n,
        'weight_kg': '60.00',
        'reps': 5,
        'rir': null,
        'is_warmup': 0,
        'is_top_set': 0,
        'is_pr': 0,
      });
    }
    await none('planted workout');

    final logged = await sessions.setsForSession(workout);
    expect(logged, hasLength(2));
    expect(logged.last.localRevision, isNotNull);
    await sessions.updateSet(
      logged.first.id,
      weightKg: '62.5',
      reps: 5,
      rir: 1,
    );
    await none('History edit');
    final after = {
      for (final s in await sessions.setsForSession(workout))
        s.id: s.localRevision,
    };
    expect(after[logged.last.id], logged.last.localRevision);
    await sessions.addSet(
      workout,
      native.id,
      weightKg: '65',
      reps: 3,
      rir: 0,
      isWarmup: false,
    );
    await none('History add');
    await sessions.deleteSet(logged.last.id);
    await none('History set delete');
  });
}
