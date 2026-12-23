import 'dart:convert';
import 'dart:io';

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/catalog_ui/catalog_scope.dart';
import 'package:alkion/data/exercise_repository.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/main.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/shell/session_launcher.dart';
import 'package:alkion/store/local_store.dart';
import 'package:flutter_test/flutter_test.dart';

import '../catalog/catalog_fixture.dart';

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
    c.logLivePart(showRir: false);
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
    final added = (await sessions.setsForSession(
      workout,
    )).singleWhere((s) => s.id == 'history-add');
    // The History editor's delete of a catalog set.
    await sessions.commitPrepared(
      sessions.prepareHistoryEdit(
        workout,
        (await sessions.sessionById(workout))!.localRevision!,
        {
          'catalog_contract': 1,
          'mode': 'delete',
          'set': {'id': added.id, 'base': added.localRevision},
        },
      ),
    );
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
  // compat row per set: a finish, and a History edit that re-copied its
  // exercise's sets. Neither writes one now, and an edit no longer bumps the
  // revisions of the sets it did not touch.
  test('History edits of one set of a two-set catalog workout write no '
      'reps-compat/1 row and leave the other set as it was', () async {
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
    final c = ActiveSessionController(draftStore: runtime.sessions.draftStore)
      ..seedEmpty(name: 'Catalog', focus: '');
    runtime.sessions.register(c);
    await c.addCatalogBlock(exercise, selection, sessionRepo: sessions);
    final block = c.draft.blocks.single;
    c.addSet(block);
    for (final set in block.workingSets) {
      c.updateCatalogMetric(set, 'reported_load', '60');
      c.updateCatalogMetric(set, 'repetitions', '5');
      c.focusSet(set);
      c.logLivePart(showRir: false);
    }
    await c.flushPersistence();
    final workout = await finishWorkout(
      c,
      runtime.sessions,
      repository: WorkoutRepository.local(store),
    );
    await none('finish');

    final logged = await sessions.setsForSession(workout);
    expect(logged, hasLength(2));
    expect(logged.last.localRevision, isNotNull);
    await sessions.preloadCatalogDependencies(selection);
    await sessions.commitPrepared(
      sessions.prepareCatalogSetEdit(
        sessionId: workout,
        workoutRevision: (await sessions.sessionById(workout))!.localRevision!,
        setId: logged.first.id,
        setRevision: logged.first.localRevision!,
        evidence: _evidence(selection, '62.5'),
      ),
    );
    await none('History edit');
    final after = {
      for (final s in await sessions.setsForSession(workout))
        s.id: s.localRevision,
    };
    // The edited set moved; the other one did not.
    expect(after[logged.first.id], isNot(logged.first.localRevision));
    expect(after[logged.last.id], logged.last.localRevision);
    await sessions.commitPrepared(
      sessions.prepareCatalogSetAdd(
        sessionId: workout,
        workoutRevision: (await sessions.sessionById(workout))!.localRevision!,
        evidence: _evidence(selection, '65'),
        blockId: logged.first.blockId!,
      ),
    );
    await none('History add');
    final last = (await sessions.setsForSession(
      workout,
    )).singleWhere((s) => s.id == logged.last.id);
    // The History editor's delete of a catalog set.
    await sessions.commitPrepared(
      sessions.prepareHistoryEdit(
        workout,
        (await sessions.sessionById(workout))!.localRevision!,
        {
          'catalog_contract': 1,
          'mode': 'delete',
          'set': {'id': last.id, 'base': last.localRevision},
        },
      ),
    );
    await none('History set delete');
  });
}
