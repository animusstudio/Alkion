// A build with a newer catalog bundle opens what an earlier build saved: the
// exercise, its setups, the plan slot, the draft and the sets keep their bytes
// and their name, and stay the same catalog exercise under its new name.
import 'dart:io';

import 'package:alkion/catalog_ui/catalog_runtime_state.dart';
import 'package:alkion/catalog_ui/catalog_scope.dart';
import 'package:alkion/data/active_session_draft.dart';
import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/day_template_repository.dart';
import 'package:alkion/data/exercise_repository.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/main.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/shell/session_launcher.dart';
import 'package:flutter_test/flutter_test.dart';

import '../catalog/public_catalog_fixture.dart';

const _savedName = 'Neutral dumbbell curl';
const _newName = 'Hammer curl';

/// The synthetic bundle an earlier build shipped.
PublicCatalogFixture _earlier() => PublicCatalogFixture();

/// The next bundle: [_savedName] has a shorter name and stays as an alias.
PublicCatalogFixture _next() {
  final next = PublicCatalogFixture();
  final variant = (next.catalog['variants'] as List).singleWhere(
    (v) => v['key'] == 'neutral_curl',
  );
  variant['names'] = {'en': _newName, 'it': 'Curl a martello'};
  for (final (locale, text) in [
    ('en', _savedName),
    ('it', 'Curl con manubri a presa neutra'),
  ]) {
    (next.catalog['aliases'] as List).add({
      'id': 'earlier-name-$locale',
      'text': text,
      'locale': locale,
      'target': {'kind': 'variant', 'id': variant['id']},
    });
  }
  next.catalog['catalog_revision'] = 'synthetic-public-catalog.2';
  next.catalog['search_revision'] = 'synthetic-public-search.2';
  next.muscles['revision'] = 'synthetic-public-muscle.2';
  next.rebind();
  return next;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temporary, root;
  AlkionRuntime? runtime;

  setUp(() async {
    runtime = null;
    temporary = await Directory.systemTemp.createTemp('alkion-next-bundle-');
    root = Directory('${temporary.path}/dev.animusstudio.alkion.dev');
  });
  tearDown(() async {
    await runtime?.close();
    await temporary.delete(recursive: true);
  });

  Future<CatalogRuntimeState> open(PublicCatalogFixture fixture) async {
    runtime = await AlkionRuntime.open(root, catalogBundle: fixture.load());
    return runtime!.catalog!;
  }

  Future<void> close() async {
    await runtime!.flushPersistence();
    await runtime!.close();
    runtime = null;
  }

  Future<Map<String, Object?>> rows() async => {
    for (final table in [
      'exercises',
      'exercise_tracking_contexts',
      'day_templates',
      'day_template_items',
      'sessions',
      'sets',
      'catalog_pins',
    ])
      table: await runtime!.store.getAll('SELECT * FROM $table ORDER BY 1,2,3'),
  };

  test('data saved with an earlier bundle stays its exercise', () async {
    var state = await open(_earlier());
    final variantId = _earlier().variantId('neutral_curl');
    final choice = CatalogChoice.variant(variantId);
    final exercise = await state.materialize(
      choice,
      ExerciseRepository.local(runtime!.store),
      locale: 'en',
    );
    final saved = state.selectionFor(choice)!;
    expect(saved.executionSha256, isNotNull);
    final setup = state.newSetup(choice, 'Synthetic setup');
    await state.materialize(
      setup,
      ExerciseRepository.local(runtime!.store),
      locale: 'en',
    );
    final savedSetup = state.selectionFor(setup)!;
    await DayTemplateRepository.local(runtime!.store).saveDay(
      draft: DayDraft(
        name: 'Synthetic day',
        slots: [
          SlotDraft(
            exerciseId: exercise.id,
            workSets: 1,
            warmupSets: 0,
            catalog: saved,
          ),
        ],
      ),
    );
    Future<ActiveSessionController> startWorkout() async {
      final controller = ActiveSessionController(
        draftStore: runtime!.sessions.draftStore,
      )..seedEmpty(name: 'Synthetic workout', focus: '');
      runtime!.sessions.register(controller);
      await controller.addCatalogBlock(
        exercise,
        saved,
        sessionRepo: SessionRepository.local(runtime!.store),
      );
      final set = controller.draft.blocks.single.workingSets.single;
      controller.updateCatalogMetric(set, 'reported_load', '22.5');
      controller.updateCatalogMetric(set, 'repetitions', '9');
      return controller;
    }

    final finished = await startWorkout();
    finished.focusSet(finished.draft.blocks.single.workingSets.single);
    finished.logLiveSet();
    final sessionId = await finishWorkout(
      finished,
      runtime!.sessions,
      repository: WorkoutRepository.local(runtime!.store),
    );
    // A second workout is left open: its draft crosses the update.
    final unfinished = await startWorkout();
    await unfinished.flushPersistence();
    final muscles = (await state.repository.resolveMuscles([
      saved,
    ])).values.single.profile!.toJson();
    final before = await rows();
    await close();

    state = await open(_next());
    expect(await rows(), before, reason: 'opening writes nothing');
    expect(state.bundle.digest, isNot(saved.bundleDigest));

    // The exercise and its setup are the catalog exercise, not a custom one.
    expect(state.exercises[exercise.id]!.key, choice.key);
    expect(state.setups[variantId]!.single.key, setup.key);
    expect(state.choices.values.where((c) => c.variantId == null), isEmpty);

    // Plan slot, draft and set: the saved selection under the saved name.
    final slot = (await DayTemplateRepository.local(
      runtime!.store,
    ).allDays()).single.slots.single;
    final draft = (await DraftStore.local(runtime!.store).load())!;
    final draftBlock = draft.blocks.single;
    final set = (await SessionRepository.local(
      runtime!.store,
    ).setsForSession(sessionId)).single;
    for (final selection in <CatalogSelectionEvidence>[
      slot.catalog!,
      draftBlock.catalogSelection!,
      draftBlock.workingSets.single.catalog!.selection,
      set.catalog!.selection,
    ]) {
      expect(selection.toJson(), saved.toJson());
      expect(state.choiceForSelection(selection).key, choice.key);
      for (final locale in ['en', 'it']) {
        expect(state.selectionLabel(selection, locale), _savedName);
      }
    }
    expect(set.catalog!.metrics['reported_load']!.raw, '22.5');
    expect(state.ownedExercises.single.name, _savedName);

    // Both names find it, in every interface language.
    for (final locale in ['en', 'it']) {
      for (final query in [_savedName, _newName, 'Curl a martello']) {
        expect(
          state.index(locale).search(query).variantIds,
          contains(variantId),
          reason: '$locale $query',
        );
      }
    }
    expect(state.label(choice, 'en'), _newName);

    // The recorded muscles are the ones it was saved with.
    expect(
      (await state.repository.resolveMuscles([
        saved,
      ])).values.single.profile!.toJson(),
      muscles,
    );

    // New use takes the new bundle, for the exercise and for its setup.
    for (final (used, old) in [(choice, saved), (setup, savedSetup)]) {
      final again = await state.materialize(
        used,
        ExerciseRepository.local(runtime!.store),
        locale: 'en',
      );
      expect(again.id, exercise.id);
      expect(again.name, _savedName);
      final current = state.selectionFor(used)!;
      expect(current.bundleDigest, state.bundle.digest);
      expect(current.contextId, old.contextId);
      expect(current.displayLabel, _savedName);
      await runtime!.store.readTransaction(
        (tx) => validateCatalogSelection(tx, old),
      );
    }
    expect((await rows())['sets'], before['sets']);
    expect((await rows())['day_template_items'], before['day_template_items']);
    await close();
  });

  test(
    'an exercise the new bundle describes otherwise is not taken over',
    () async {
      var state = await open(_earlier());
      final choice = CatalogChoice.variant(
        _earlier().variantId('neutral_curl'),
      );
      await state.materialize(
        choice,
        ExerciseRepository.local(runtime!.store),
        locale: 'en',
      );
      final saved = state.selectionFor(choice)!;
      await close();
      state = await open(_next());
      final other = CatalogSelectionEvidence.fromJson({
        ...saved.toJson(),
        'executionSha256': 'e' * 64,
      });
      expect(state.choiceForSelection(saved).variantId, saved.variantId);
      expect(state.choiceForSelection(other).variantId, isNull);
      expect(state.choiceForSelection(other).customName, _savedName);
    },
  );
}
