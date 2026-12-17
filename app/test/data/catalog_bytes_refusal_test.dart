import 'dart:convert';
import 'dart:io';

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/catalog_ui/catalog_scope.dart';
import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/day_template_repository.dart';
import 'package:alkion/data/exercise_repository.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/domain/evidence.dart';
import 'package:alkion/domain/local_action.dart';
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/main.dart' show AlkionRuntime, openAlkionStore;
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/settings/settings_service.dart'
    show RepEntry, RirControls;
import 'package:alkion/shell/session_launcher.dart'
    show finishWorkout, prepareResume;
import 'package:alkion/store/local_store.dart';
import 'package:alkion/store/schema.dart'
    show
        catalogExecutionVersion,
        currentSchemaVersion,
        prescriptionSchemaRegistry,
        remoteRecoverySchemaRegistry;
import 'package:alkion/ui/day_editor.dart' show daySlotStateFromSlot;
import 'package:alkion/ui/slot_modes.dart' show newSlotDefaults;
import 'package:flutter_test/flutter_test.dart';

import '../catalog/catalog_fixture.dart';
import '../support/legacy_store_fixtures.dart'
    show coveredTableDigests, schemaRegistryAt;

// The data layer refuses a write whose resulting exercise, plan slot or set
// row would hold no catalog bytes (`catalog_bytes_required`), with nothing
// written. Such a row makes the profile a preserved legacy profile at its next
// open (legacy store removal spec D1); normal use never writes one. It applies
// from schema 5, where those columns exist and the gate judges them.

final _refused = throwsA(
  isA<StoreException>().having(
    (e) => e.category,
    'category',
    catalogBytesRequired,
  ),
);

/// Writes [fields] as the row [kind]/[id] directly, as a stored row (the way
/// the legacy gate's own fixtures plant pre-catalog data): no repository and
/// no domain action. Here it stands for the row a refused write would leave.
Future<void> _plant(
  LocalDatabase db,
  RecordKind kind,
  String id,
  Map<String, Object?> fields, {
  bool deleted = false,
}) => db.writeTransaction((tx) async {
  final ref = LocalRef(tx.profileId, kind, id);
  final revision = await tx.writeRevision(
    ref,
    localBytes(fields),
    deleted: deleted,
    layer: 'sourceSelection',
  );
  await tx.putRecord(ref, revision, fields, deleted: deleted);
});

CatalogSetEvidence _evidence(
  CatalogSelectionEvidence selection,
  String load,
  String reps,
) => CatalogSetEvidence(
  selection: selection,
  metrics: {
    'reported_load': CatalogMetricEvidence.fromInput(
      load,
      metric: 'reported_load',
      unit: 'kg',
    ),
    'repetitions': CatalogMetricEvidence.fromInput(
      reps,
      metric: 'repetitions',
      unit: 'count',
    ),
  },
);

/// The draft the exercise editor saves for [exercise] with [name]: every
/// field as loaded, the changed ones named (`ExerciseEditor._currentDraft`).
ExerciseDraft _editorDraft(Exercise exercise, {required String name}) {
  ExerciseDraft draft(String name) => ExerciseDraft(
    name: name,
    equip: exercise.equip,
    compound: exercise.compound,
    defaultRepLow: exercise.defaultRepLow,
    defaultRepHigh: exercise.defaultRepHigh,
    defaultWarmupSets: exercise.defaultWarmupSets,
    defaultWorkingSets: exercise.defaultWorkingSets,
    defaultRirLow: exercise.defaultRirLow,
    defaultRirHigh: exercise.defaultRirHigh,
    defaultRestSeconds: exercise.defaultRestSeconds,
    localRevision: exercise.localRevision,
    rawFields: exercise.rawFields,
    executionDefinition: exercise.executionDefinition,
  );
  final loaded = exerciseDraftFields(draft(exercise.name));
  final current = draft(name);
  final fields = exerciseDraftFields(current);
  return current
    ..changedFields = {
      for (final key in fields.keys)
        if (fields[key] != loaded[key]) key,
    };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('alkion-catalog-bytes-');
  });
  tearDown(() => root.delete(recursive: true));

  group('a fresh profile', () {
    test('never becomes a preserved legacy profile through normal use: '
        'catalog and custom exercises, a planned and edited day, a workout '
        'finished, resumed and finished again, an empty finish, History '
        'edits and exercise edits all reopen as a normal profile', () async {
      final supportRoot = Directory(
        '${root.path}/runtime/dev.animusstudio.alkion.dev',
      );
      final bundle = CatalogBundle.fromJsonString(
        jsonEncode(syntheticCatalog()),
      );
      var runtime = await AlkionRuntime.open(
        supportRoot,
        catalogBundle: bundle,
      );
      try {
        final store = runtime.store, catalog = runtime.catalog!;
        final exercises = ExerciseRepository.local(store);
        final days = DayTemplateRepository.local(store);
        final sessions = SessionRepository.local(store);
        final executions = CatalogExecutionRepository.local(store);
        final workouts = WorkoutRepository.local(store);

        // The picker: a catalog exercise and two custom ones.
        final variant = catalog.bundle.variants.values.firstWhere(
          (v) => v.measurementProfileKey == 'load_reps',
        );
        final pressChoice = CatalogChoice.variant(variant.id);
        final rowChoice = CatalogChoice.custom(
          'Synthetic row',
          'load_reps',
          personalGroups: {'Synthetic group'},
        );
        final spareChoice = CatalogChoice.custom(
          'Synthetic spare',
          'load_reps',
        );
        final press = await catalog.materialize(
          pressChoice,
          exercises,
          locale: 'en',
        );
        final row = await catalog.materialize(
          rowChoice,
          exercises,
          locale: 'en',
        );
        final spare = await catalog.materialize(
          spareChoice,
          exercises,
          locale: 'en',
        );

        // The day editor: a new day with the three, then an edit.
        Future<List<OperationDependency>> dependencies(
          List<SlotDraft> slots,
        ) async => {
          for (final slot in slots)
            for (final dependency in await executions.dependenciesForSelection(
              slot.catalog!,
            ))
              dependency.operationId: dependency,
        }.values.toList();
        final planned = [
          for (final (exercise, choice) in [
            (press, pressChoice),
            (row, rowChoice),
            (spare, spareChoice),
          ])
            newSlotDefaults(
              exercise: exercise,
              repEntry: RepEntry.fixed,
              rirControls: RirControls.show,
              selection: catalog.selectionFor(choice),
            ),
        ];
        await days.commitPrepared(
          days.prepareDay(
            DayDraft(name: 'Synthetic day', slots: planned),
            dependencies: await dependencies(planned),
          ),
        );
        var day = (await days.allDays()).single;
        final edited = [
          for (final slot in day.slots) daySlotStateFromSlot(slot).draft,
        ];
        edited.first
          ..workSets = 2
          ..changedFields!.add('target_working_sets');
        await days.commitPrepared(
          days.prepareDay(
            DayDraft(
              name: 'Synthetic day A',
              focus: day.focus,
              weekday: day.scheduledWeekday,
              slots: edited,
              localRevision: day.localRevision,
              notes: day.notes,
              rawFields: day.rawFields,
              changedFields: {'name'},
            ),
            id: day.id,
            dependencies: await dependencies(edited),
          ),
        );

        // The exercise editor deletes the spare exercise and its slot.
        await exercises.deleteExercise(
          spare.id,
          removeFromDays: true,
          observedRevision: (await exercises.byId(spare.id))!.localRevision,
          relatedBases: await exercises.deletionBases(spare.id),
        );

        // A workout from the plan, with an exercise added from the picker.
        // Built, saved, then registered, as the launcher starts it.
        day = (await days.allDays()).single;
        final drafts = runtime.sessions.draftStore!;
        await drafts.load();
        final live = ActiveSessionController(draftStore: drafts);
        await live.buildFromTemplate(
          day,
          exerciseRepo: exercises,
          sessionRepo: sessions,
          currentBundle: catalog.bundle,
        );
        await live.flushPersistence();
        runtime.sessions.register(live);
        await live.addCatalogBlock(
          row,
          catalog.selectionFor(rowChoice)!,
          sessionRepo: sessions,
          allowRepeat: true,
        );
        void log(ActiveSessionController c, BlockState block, SetState set) {
          c.updateCatalogMetric(set, 'reported_load', '60', unit: 'kg');
          c.updateCatalogMetric(set, 'repetitions', '8', unit: 'count');
          c.toggleDone(block, set);
        }

        for (final block in live.draft.blocks) {
          for (final set in block.workingSets) {
            log(live, block, set);
          }
        }
        await live.flushPersistence();
        final workout = await finishWorkout(
          live,
          runtime.sessions,
          repository: workouts,
        );

        // Resumed from History and finished again.
        final resumed = (await prepareResume(
          runtime.sessions,
          workout,
          sessionRepo: sessions,
          exerciseRepo: exercises,
          draftStore: runtime.sessions.draftStore!,
        ))!;
        final again = resumed.draft.blocks.first;
        resumed.addSet(again);
        log(resumed, again, again.workingSets.last);
        await resumed.flushPersistence();
        await finishWorkout(resumed, runtime.sessions, repository: workouts);

        // A workout finished with nothing logged.
        await drafts.load();
        final empty = ActiveSessionController(draftStore: drafts)
          ..seedEmpty(name: 'Synthetic empty', focus: '');
        await empty.flushPersistence();
        runtime.sessions.register(empty);
        final emptyId = await finishWorkout(
          empty,
          runtime.sessions,
          repository: workouts,
        );
        expect(await sessions.setsForSession(emptyId), isEmpty);

        // History: edit a set, add one to its block, add an exercise, delete
        // a set, delete the empty workout.
        Future<int> revision(String id) async =>
            (await store.get('SELECT revision FROM sessions WHERE id=?', [
                  id,
                ]))['revision']
                as int;
        var logged = await sessions.setsForSession(workout);
        final first = logged.first;
        await sessions.commitPrepared(
          sessions.prepareCatalogSetEdit(
            sessionId: workout,
            workoutRevision: await revision(workout),
            setId: first.id,
            setRevision: first.localRevision!,
            evidence: _evidence(first.catalog!.selection, '62.5', '7'),
          ),
        );
        await sessions.commitPrepared(
          sessions.prepareCatalogSetAdd(
            sessionId: workout,
            workoutRevision: await revision(workout),
            evidence: _evidence(first.catalog!.selection, '62.5', '6'),
            blockId: first.blockId!,
            originSlotId: first.originSlotId,
            originSlotRevision: first.originSlotRevision,
            rir: 2,
          ),
        );
        final rowSelection = catalog.selectionFor(rowChoice)!;
        await sessions.preloadCatalogDependencies(rowSelection);
        await sessions.commitPrepared(
          sessions.prepareCatalogSetAdd(
            sessionId: workout,
            workoutRevision: await revision(workout),
            evidence: _evidence(rowSelection, '40', '10'),
            blockId: domainUuid.v4(),
          ),
        );
        logged = await sessions.setsForSession(workout);
        final last = logged.last;
        await sessions.commitPrepared(
          sessions.prepareHistoryEdit(workout, await revision(workout), {
            'catalog_contract': 1,
            'mode': 'delete',
            'set': {'id': last.id, 'base': last.localRevision},
          }),
        );
        await sessions.deleteSession(
          emptyId,
          observedRevision: await revision(emptyId),
        );

        // The exercise editor renames the catalog and the custom exercise.
        for (final (id, name) in [
          (press.id, 'Synthetic press renamed'),
          (row.id, 'Synthetic row renamed'),
        ]) {
          await exercises.commitPrepared(
            exercises.prepareExercise(
              _editorDraft((await exercises.byId(id))!, name: name),
              id: id,
            ),
          );
        }

        // Each flow wrote through its action, and no row lacks catalog bytes.
        final actions = {
          for (final r in await store.getAll('SELECT action FROM operations'))
            r['action'] as String,
        };
        expect(
          actions,
          containsAll([
            'catalogDefinitionCreate',
            'catalogPlanCreate',
            'catalogPlanEdit',
            'definitionDelete',
            'catalogWorkoutFinish',
            'catalogWorkoutReplace',
            'workoutFinish',
            'catalogWorkoutEdit',
            'workoutDelete',
            'definitionEdit',
          ]),
        );
        for (final (table, column) in [
          ('exercises', 'execution_definition_bytes'),
          ('day_template_items', 'catalog_selection_bytes'),
          ('sets', 'catalog_set_bytes'),
        ]) {
          expect(
            await store.getAll('SELECT id FROM $table WHERE $column IS NULL'),
            isEmpty,
            reason: table,
          );
          expect(await store.getAll('SELECT id FROM $table'), isNotEmpty);
        }
      } finally {
        await runtime.close();
      }

      // The next launch opens the profile; it is not preserved as legacy.
      runtime = await AlkionRuntime.open(supportRoot, catalogBundle: bundle);
      try {
        expect(
          (await SessionRepository.local(
            runtime.store,
          ).watchSessionStats().first).map((s) => s.splitLabel),
          ['Synthetic day A'],
        );
      } finally {
        await runtime.close();
      }
    });
  });

  group('writes without catalog bytes', () {
    late AlkionProfile profile;
    late LocalStore store;
    late CatalogOwnedSelection custom;
    var closed = false;

    Future<LocalStore> open() =>
        LocalStore.open(profile: profile, expectedProfileId: profile.profileId);

    /// The next open of the closed store refuses it as a legacy profile.
    Future<void> expectLegacyOnOpen() async {
      await store.close();
      closed = true;
      await expectLater(
        open(),
        throwsA(
          isA<StoreException>().having(
            (e) => e.category,
            'category',
            legacyProfilePreserved,
          ),
        ),
      );
    }

    setUp(() async {
      closed = false;
      profile = await AlkionProfile.open(
        supportRoot: Directory(
          '${root.path}/store/dev.animusstudio.alkion.dev',
        ),
      );
      store = await open();
      final executions = CatalogExecutionRepository.local(store);
      custom = await executions.commitPrepared(
        await executions.prepareSelection(
          displayLabel: 'Synthetic custom',
          customId: 'synthetic-custom',
          profile: CatalogMeasurementProfileEvidence.forKey('load_reps'),
        ),
      );
    });
    tearDown(() async {
      if (!closed) await store.close();
    });

    /// [write] is refused as `catalog_bytes_required` and leaves every
    /// covered table, the outbox included, as it was.
    Future<void> expectRefused(Future<Object?> Function() write) async {
      final before = await coveredTableDigests(store);
      await expectLater(Future.sync(write), _refused);
      expect(await coveredTableDigests(store), before);
    }

    /// The profile, after the test's accepted writes, still reopens; with
    /// [row] planted, the row a refused write would have left, the next open
    /// refuses it as a legacy profile. So the refusal closes that door.
    Future<void> expectRowMakesLegacy(
      RecordKind kind,
      Map<String, Object?> row,
    ) async {
      await store.close();
      store = await open();
      await _plant(store, kind, 'would-be-written', row);
      await expectLegacyOnOpen();
    }

    test('an exercise without an execution definition is refused through '
        'prepare, create, edit and the batch path; a definition edit keeps '
        'its definition and is accepted', () async {
      final exercises = ExerciseRepository.local(store);
      final native = ExerciseDraft(name: 'Synthetic native', compound: false);
      await expectRefused(
        () => exercises.commitPrepared(exercises.prepareExercise(native)),
      );
      await expectRefused(() => exercises.createExercise(native));

      // Called directly, with hand-made actions.
      Future<LocalActionResult> direct(
        LocalActionKind action,
        String id,
        int base,
        Map<String, Object?> input,
      ) => exercises.commitPrepared(
        prepareDomain(store, RecordKind.exercise, action, id, base, input),
      );
      await expectRefused(
        () => direct(LocalActionKind.definitionCreate, 'native', 0, {
          'fields': exerciseDraftFields(native),
        }),
      );
      await expectRefused(
        () => direct(
          LocalActionKind.definitionEdit,
          custom.exercise.id,
          custom.exercise.localRevision!,
          {
            'fields': {'execution_definition_bytes': null},
          },
        ),
      );
      await expectRefused(
        () => direct(LocalActionKind.definitionCreate, 'batch', 0, {
          'batch': [
            {
              'id': 'batch-custom',
              'fields': {
                'name': 'Synthetic batch custom',
                'execution_definition_bytes':
                    custom.exercise.rawFields['execution_definition_bytes'],
              },
            },
            {'id': 'batch-native', 'fields': exerciseDraftFields(native)},
          ],
        }),
      );

      // The resulting row is what counts: an edit that keeps the stored
      // definition is accepted.
      await exercises.commitPrepared(
        exercises.prepareExercise(
          _editorDraft(custom.exercise, name: 'Synthetic renamed'),
          id: custom.exercise.id,
        ),
      );
      expect(
        (await exercises.byId(custom.exercise.id))!.executionDefinition,
        isNotNull,
      );

      await expectRowMakesLegacy(RecordKind.exercise, {
        ...exerciseDraftFields(native),
        'slug': uniqueSlug(native.name, 'would-be-written'),
        'is_template': 0,
      });
    });

    test('a plan slot without a catalog selection is refused through prepare '
        'and when called directly; an edit that keeps the selection is '
        'accepted', () async {
      final days = DayTemplateRepository.local(store);
      final native = SlotDraft(
        exerciseId: custom.exercise.id,
        workSets: 3,
        warmupSets: 0,
      );
      await expectRefused(
        () => days.commitPrepared(
          days.prepareDay(DayDraft(name: 'Synthetic day', slots: [native])),
        ),
      );
      await expectRefused(
        () => days.commitPrepared(
          prepareDomain(
            store,
            RecordKind.trainingDay,
            LocalActionKind.planCreate,
            'native-day',
            0,
            {
              'fields': {'name': 'Synthetic day'},
              'slots': [
                {
                  'id': 'native-slot',
                  'base': 0,
                  'position': 1,
                  'fields': slotDraftFields(native),
                },
              ],
            },
          ),
        ),
      );

      // A catalog day, then a direct edit that would drop its selection.
      await days.saveDay(
        draft: DayDraft(
          name: 'Synthetic day',
          slots: [
            SlotDraft(
              exerciseId: custom.exercise.id,
              workSets: 3,
              catalog: custom.selection,
            ),
          ],
        ),
      );
      final day = (await days.allDays()).single;
      final slot = day.slots.single;
      await expectRefused(
        () => days.commitPrepared(
          prepareDomain(
            store,
            RecordKind.trainingDay,
            LocalActionKind.catalogPlanEdit,
            day.id,
            day.localRevision!,
            {
              'catalog_contract': 1,
              'fields': <String, Object?>{},
              'slots': [
                {
                  'id': slot.id,
                  'base': slot.localRevision,
                  'position': 1,
                  'fields': {'catalog_selection_bytes': null},
                },
              ],
            },
          ),
        ),
      );
      // The editor's edit of the same slot keeps its selection.
      final kept = daySlotStateFromSlot(slot).draft
        ..workSets = 4
        ..changedFields!.add('target_working_sets');
      await days.commitPrepared(
        days.prepareDay(
          DayDraft(
            name: day.name,
            slots: [kept],
            localRevision: day.localRevision,
            rawFields: day.rawFields,
            changedFields: {},
          ),
          id: day.id,
        ),
      );
      expect((await days.allDays()).single.slots.single.workSets, 4);

      await expectRowMakesLegacy(RecordKind.trainingSlot, {
        ...slotDraftFields(native),
        'day_template_id': day.id,
        'position': 2,
        'is_template': 0,
      });
    });

    test('a finished set without catalog evidence is refused through prepare '
        'and when called directly; an empty finish is accepted', () async {
      final workouts = WorkoutRepository.local(store);
      Future<int> draft(String id) async {
        final stored = await store.readTransaction(
          (tx) =>
              tx.localState(LocalStateKind.draft, WorkoutRepository.activeKey),
        );
        return commitWorkflowState(
          store,
          PreparedWorkflowState(
            store,
            {'draftId': id},
            {'draftId': id, 'restStart': null, 'restTotal': 0},
            stored?['revision'] as int? ?? 0,
          ),
        );
      }

      final native = SetWrite(
        id: 'native-set',
        exerciseId: custom.exercise.id,
        setNumber: 1,
        weightKg: '60.00',
        reps: 8,
        rir: 2,
        isWarmup: false,
      );
      final revision = await draft('native-workout');
      PreparedDomainAction finish(List<SetWrite> sets) =>
          workouts.prepareFinish(
            write: SessionWrite(
              id: 'native-workout',
              dateIso: '2026-12-16',
              splitLabel: 'Synthetic',
              durationMin: 30,
              sets: sets,
            ),
            baseRevision: 0,
            setBases: const {},
            recovery: const {'synthetic_fixture': 'catalog-bytes-refusal'},
            draftRevision: revision,
            draftId: 'native-workout',
          );
      final catalogSet = SetWrite(
        id: 'catalog-set',
        exerciseId: custom.exercise.id,
        setNumber: 1,
        weightKg: null,
        reps: 0,
        rir: 2,
        isWarmup: false,
        catalog: _evidence(custom.selection, '60', '8'),
        blockId: 'catalog-block',
      );
      await expectRefused(
        () => workouts.commitPrepared(finish([catalogSet, native])),
      );

      // Called directly: the catalog finish's own input with the native set.
      final prepared = finish([catalogSet]);
      final input = prepared.input;
      await expectRefused(
        () => workouts.commitPrepared(
          prepareDomain(
            store,
            RecordKind.workout,
            LocalActionKind.catalogWorkoutFinish,
            'native-workout',
            0,
            {
              ...input,
              'sets': [
                ...input['sets'] as List,
                {
                  'id': 'native-set',
                  'exercise_id': custom.exercise.id,
                  'set_number': 2,
                  'weight_kg': '60.00',
                  'reps': 8,
                  'rir': 2,
                  'is_warmup': 0,
                },
              ],
            },
          ),
        ),
      );

      // A workout with no sets is a plain finish.
      await workouts.commitPrepared(finish(const []));
      expect(
        (await store.get(
          "SELECT action FROM operations WHERE target_id='native-workout'",
        ))['action'],
        'workoutFinish',
      );

      await expectRowMakesLegacy(RecordKind.workoutSet, {
        'session_id': 'native-workout',
        'exercise_id': custom.exercise.id,
        'set_number': 1,
        'weight_kg': '60.00',
        'reps': 8,
        'rir': 2,
        'is_warmup': 0,
        'is_top_set': 0,
        'is_pr': 0,
      });
    });

    test('a History set added without catalog evidence is refused through '
        'prepare and when called directly; an edit that keeps the evidence '
        'is accepted', () async {
      final workouts = WorkoutRepository.local(store);
      final sessions = SessionRepository.local(store);
      final drafted = await commitWorkflowState(
        store,
        PreparedWorkflowState(
          store,
          {'draftId': 'catalog-workout'},
          {'draftId': 'catalog-workout', 'restStart': null, 'restTotal': 0},
          0,
        ),
      );
      await workouts.commitPrepared(
        workouts.prepareFinish(
          write: SessionWrite(
            id: 'catalog-workout',
            dateIso: '2026-12-16',
            splitLabel: 'Synthetic',
            durationMin: 30,
            sets: [
              SetWrite(
                id: 'catalog-set',
                exerciseId: custom.exercise.id,
                setNumber: 1,
                weightKg: null,
                reps: 0,
                rir: 2,
                isWarmup: false,
                catalog: _evidence(custom.selection, '60', '8'),
                blockId: 'catalog-block',
              ),
            ],
          ),
          baseRevision: 0,
          setBases: const {},
          recovery: const {'synthetic_fixture': 'catalog-bytes-refusal'},
          draftRevision: drafted,
          draftId: 'catalog-workout',
        ),
      );
      final logged = (await sessions.setsForSession('catalog-workout')).single;
      final native = <String, Object?>{
        'id': 'native-set',
        'base': 0,
        'exercise_id': custom.exercise.id,
        'is_warmup': 0,
        'fields': {'weight_kg': '60.00', 'reps': 8, 'rir': null},
      };
      await expectRefused(
        () => sessions.addSet(
          'catalog-workout',
          custom.exercise.id,
          weightKg: '60.00',
          reps: 8,
          rir: null,
          isWarmup: false,
        ),
      );
      await expectRefused(
        () => sessions.commitPrepared(
          sessions.prepareHistoryEdit('catalog-workout', 1, {
            'mode': 'add',
            'set': native,
          }),
        ),
      );
      // Called directly, with a hand-made action.
      await expectRefused(
        () => sessions.commitPrepared(
          prepareDomain(
            store,
            RecordKind.workout,
            LocalActionKind.workoutEdit,
            'catalog-workout',
            1,
            {'mode': 'add', 'set': native},
          ),
        ),
      );

      // The resulting row is what counts: the same non-catalog edit action
      // on a set that keeps its evidence is accepted.
      await sessions.commitPrepared(
        prepareDomain(
          store,
          RecordKind.workout,
          LocalActionKind.workoutEdit,
          'catalog-workout',
          1,
          {
            'mode': 'edit',
            'set': {
              'id': logged.id,
              'base': logged.localRevision,
              'fields': {'rir': 3},
            },
          },
        ),
      );
      final edited = await store.get(
        "SELECT rir,catalog_set_bytes FROM sets WHERE id='catalog-set'",
      );
      expect(edited['rir'], 3);
      expect(edited['catalog_set_bytes'], isNotNull);

      await expectRowMakesLegacy(RecordKind.workoutSet, {
        'session_id': 'catalog-workout',
        'exercise_id': custom.exercise.id,
        'set_number': 2,
        'weight_kg': '60.00',
        'reps': 8,
        'rir': null,
        'is_warmup': 0,
        'is_top_set': 0,
        'is_pr': 0,
      });
    });

    test('a stored row without catalog bytes is never rewritten: its edit, '
        'delete and restore are refused, and the profile was already '
        'preserved as legacy before them', () async {
      await _plant(store, RecordKind.exercise, 'stored-native', {
        'name': 'Synthetic stored native',
        'is_template': 0,
      });
      final exercises = ExerciseRepository.local(store);
      await expectRefused(
        () => exercises.updateExercise(
          'stored-native',
          ExerciseDraft(
            name: 'Synthetic renamed',
            compound: false,
            localRevision: 1,
          ),
        ),
      );
      await expectRefused(
        () => exercises.deleteExercise(
          'stored-native',
          removeFromDays: false,
          observedRevision: 1,
        ),
      );
      await _plant(store, RecordKind.exercise, 'stored-native-deleted', {
        'name': 'Synthetic stored native',
        'is_template': 0,
      }, deleted: true);
      await expectRefused(
        () => exercises.commitPrepared(
          exercises.prepareRestore('stored-native-deleted', 1),
        ),
      );
      await expectLegacyOnOpen();
    });
  });

  group('the schema boundary', () {
    test('the refusal applies from schema 5, where the legacy gate judges '
        'the catalog bytes columns; the test-only schema-4 fixture store, '
        'which has no such columns, still accepts the same write', () async {
      final native = ExerciseDraft(name: 'Synthetic native', compound: false);
      for (final (version, registry) in [
        (4, prescriptionSchemaRegistry()),
        (catalogExecutionVersion, schemaRegistryAt(catalogExecutionVersion)),
        (currentSchemaVersion, remoteRecoverySchemaRegistry()),
      ]) {
        final profile = await AlkionProfile.open(
          supportRoot: Directory(
            '${root.path}/schema-$version/dev.animusstudio.alkion.dev',
          ),
        );
        final store = await LocalStore.open(
          profile: profile,
          expectedProfileId: profile.profileId,
          schema: registry,
        );
        try {
          expect(
            await store.writeTransaction((tx) async => tx.schemaVersion),
            version,
          );
          final exercises = ExerciseRepository.local(store);
          if (version < catalogExecutionVersion) {
            // The test-only fixture schema: a production open never stays
            // below the latest version.
            final id = await exercises.createExercise(native);
            expect((await exercises.byId(id))!.name, native.name);
          } else {
            final before = await coveredTableDigests(store);
            await expectLater(exercises.createExercise(native), _refused);
            expect(
              await coveredTableDigests(store),
              before,
              reason: '$version',
            );
          }
        } finally {
          await store.close();
        }
      }
    });

    test('every production open reaches a schema where the refusal '
        'applies', () async {
      // The launch and sign-in opens and restore all use this registry.
      expect(
        remoteRecoverySchemaRegistry().latestVersion,
        currentSchemaVersion,
      );
      expect(
        currentSchemaVersion,
        greaterThanOrEqualTo(catalogExecutionVersion),
      );
      final profile = await AlkionProfile.open(
        supportRoot: Directory(
          '${root.path}/production/dev.animusstudio.alkion.dev',
        ),
      );
      final store = await openAlkionStore(profile);
      try {
        expect(
          await store.writeTransaction((tx) async => tx.schemaVersion),
          currentSchemaVersion,
        );
        await expectLater(
          ExerciseRepository.local(store).createExercise(
            ExerciseDraft(name: 'Synthetic native', compound: false),
          ),
          _refused,
        );
      } finally {
        await store.close();
      }
    });
  });
}
