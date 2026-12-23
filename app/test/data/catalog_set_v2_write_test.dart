import 'dart:convert';
import 'dart:io';

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/catalog_ui/catalog_scope.dart';
import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/exercise_repository.dart'
    show ExerciseRepository, PreparedDomainAction, prepareDomain;
import 'package:alkion/data/finished_session_store.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/data/progress_sets.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/data/workflow_state_quarantine.dart'
    show classifyFinishedPayload;
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/domain/evidence.dart' show localBytes;
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/main.dart' show AlkionRuntime;
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/session/resume.dart' show restoreFinishedDraft;
import 'package:alkion/shell/session_launcher.dart';
import 'package:alkion/store/local_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

import '../alkion/domains/prepared_intent_retry_test.dart' show FaultDatabase;
import '../catalog/catalog_fixture.dart';
import '../support/storage_schema8.dart';

// Storage footprint S4, S5, S7 and S10: how set evidence version 2 and its
// selection pins are written. Each case starts from the frozen schema-8
// fixture (test/fixtures/storage_schema8): `base` holds the catalog exercise,
// its two setups and no selection pin; `full` holds four workouts as set
// evidence version 1 and no selection pin either. The resumed refinish case
// instead drives a workout through the runtime over a synthetic catalog, so
// its finishes carry a real recovery snapshot.

final _plan = storageSchema8Plan();
final _finishes = [
  for (final step in (_plan['steps'] as List).cast<Map<String, dynamic>>())
    if (step['kind'] == 'finish') step,
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('alkion-set-v2-write-');
  });
  tearDown(() => root.delete(recursive: true));

  Future<LocalStore> restore(String name, String as) =>
      restoreStorageSchema8(root, name, as: as);

  /// The first workout of the plan, prepared by this build's writer.
  Future<PreparedDomainAction> firstFinish(
    LocalStore db, {
    int workout = 1,
  }) async => prepareStorageSchema8Finish(
    db,
    _finishes[workout - 1],
    await storageSchema8Selections(db, _plan),
  );

  group('S4: integrity', () {
    test(
      'a finish that does not carry a selection its sets name aborts, with nothing stored',
      () async {
        final db = await restore('base', 'missing');
        try {
          final intent = await firstFinish(db);
          final digests = (intent.input['selections'] as Map).keys.toList();
          expect(digests, hasLength(2));
          final before = await db.inventory();
          for (final change in <void Function(Map<String, dynamic>)>[
            (input) => input.remove('selections'),
            (input) => input['selections'] = <String, Object?>{},
            (input) => (input['selections'] as Map).remove(digests.first),
          ]) {
            await expectLater(
              WorkoutRepository.local(
                db,
              ).commitPrepared(_tampered(db, intent, change)),
              _refused('catalog_pin_missing'),
            );
            expect(await db.inventory(), before);
          }
          // The intent as prepared writes both pins.
          await WorkoutRepository.local(db).commitPrepared(intent);
          expect(await _selectionPins(db), digests.toSet());
        } finally {
          await db.close();
        }
      },
    );

    test(
      'a carried selection that is not the one its digest names aborts, with nothing stored',
      () async {
        final db = await restore('base', 'swapped');
        try {
          final intent = await firstFinish(db);
          final before = await db.inventory();
          await expectLater(
            WorkoutRepository.local(db).commitPrepared(
              _tampered(db, intent, (input) {
                final selections = input['selections'] as Map;
                final [a, b] = selections.keys.toList();
                final first = selections[a];
                selections[a] = selections[b];
                selections[b] = first;
              }),
            ),
            _refused('catalog_pin_mismatch'),
          );
          expect(await db.inventory(), before);
        } finally {
          await db.close();
        }
      },
    );

    test(
      'a stored pin whose bytes are not its digest\'s selection is never reused: the write aborts',
      () async {
        final db = await restore('base', 'tampered-pin');
        try {
          final intent = await firstFinish(db);
          final selections = intent.input['selections'] as Map;
          final [a, b] = selections.keys.toList();
          // A pin row under a's digest holding b's canonical selection.
          await db.writeTransaction(
            (tx) =>
                tx.execute('INSERT INTO catalog_pins VALUES(?,?,?,?,?,?,?,?)', [
                  tx.profileId,
                  catalogSelectionPinNamespace,
                  a,
                  a,
                  'alkion-catalog-selection/1',
                  localBytes(selections[b]),
                  localBytes(const <String, Object?>{}),
                  '2026-11-20T18:00:00Z',
                ]),
          );
          final before = await db.inventory();
          await expectLater(
            WorkoutRepository.local(db).commitPrepared(intent),
            _refused('catalog_pin_mismatch'),
          );
          expect(await db.inventory(), before);
        } finally {
          await db.close();
        }
      },
    );

    test(
      'a History edit that does not carry its selection aborts, with nothing stored',
      () async {
        final db = await restore('full', 'edit-missing');
        try {
          final (history, intent) = await _setEdit(db);
          final before = await db.inventory();
          await expectLater(
            history.commitPrepared(
              _tampered(db, intent, (input) => input.remove('selections')),
            ),
            _refused('catalog_pin_missing'),
          );
          expect(await db.inventory(), before);
          await history.commitPrepared(intent);
          expect(await _selectionPins(db), hasLength(1));
        } finally {
          await db.close();
        }
      },
    );

    test(
      'set evidence submitted as version 1 or as a number array is refused, with nothing stored',
      () async {
        final db = await restore('base', 'not-v2');
        try {
          final intent = await firstFinish(db);
          final before = await db.inventory();
          final first = (await storageSchema8Selections(db, _plan))['default']!;
          final v1 = storageSchema8Evidence(
            first,
            ((_finishes.first['blocks'] as List).first['sets'] as List).first
                as Map<String, dynamic>,
          );
          for (final evidence in <Object>[
            v1.toJson(),
            v1.storedBytes.toList(),
          ]) {
            await expectLater(
              WorkoutRepository.local(db).commitPrepared(
                _tampered(db, intent, (input) {
                  ((input['sets'] as List).first as Map)['catalog_set_bytes'] =
                      evidence;
                }),
              ),
              _refused('malformed_catalog_set'),
            );
            expect(await db.inventory(), before);
          }
          for (final evidence in <Object>[
            v1.toJson(),
            v1.storedBytes.toList(),
          ]) {
            final (history, edit) = await _setEdit(
              await _committed(db, intent),
            );
            final committed = await db.inventory();
            await expectLater(
              history.commitPrepared(
                _tampered(db, edit, (input) {
                  (input['set'] as Map)['catalog'] = evidence;
                }),
              ),
              _refused('malformed_catalog_set'),
            );
            expect(await db.inventory(), committed);
          }
        } finally {
          await db.close();
        }
      },
    );

    test(
      'wrong-typed carried data aborts as malformed, never as a type error: '
      'a selection field or a metric state, in a finish and a History edit',
      () async {
        final db = await restore('base', 'wrong-typed');
        final edited = await restore('full', 'wrong-typed-edit');
        try {
          final intent = await firstFinish(db);
          final (history, edit) = await _setEdit(edited);
          Map<String, dynamic> firstSelection(Map<String, dynamic> input) =>
              (input['selections'] as Map).values.first as Map<String, dynamic>;
          Map<String, dynamic> firstMetric(Object? evidence) =>
              ((evidence as Map)['metrics'] as Map).values.first
                  as Map<String, dynamic>;
          final before = await db.inventory();
          for (final change in <void Function(Map<String, dynamic>)>[
            (input) => firstSelection(input)['contextRevision'] = 'x',
            (input) => firstMetric(
              ((input['sets'] as List).firstWhere(
                    (set) => (set as Map)['catalog_set_bytes'] != null,
                  )
                  as Map)['catalog_set_bytes'],
            )['state'] = 5,
          ]) {
            await expectLater(
              WorkoutRepository.local(
                db,
              ).commitPrepared(_tampered(db, intent, change)),
              _refused('malformed_catalog_set'),
            );
            expect(await db.inventory(), before);
          }
          final committed = await edited.inventory();
          for (final change in <void Function(Map<String, dynamic>)>[
            (input) => firstSelection(input)['contextRevision'] = 'x',
            (input) =>
                firstMetric((input['set'] as Map)['catalog'])['state'] = 5,
          ]) {
            await expectLater(
              history.commitPrepared(_tampered(edited, edit, change)),
              _refused('malformed_catalog_set'),
            );
            expect(await edited.inventory(), committed);
          }
        } finally {
          await db.close();
          await edited.close();
        }
      },
    );

    test('a carried selection that no set names, or that is not an object, '
        'aborts, with nothing stored', () async {
      final db = await restore('base', 'carried-shape');
      try {
        final intent = await firstFinish(db);
        final selections = intent.input['selections'] as Map;
        final digest = selections.keys.first as String;
        final carried = Map<String, dynamic>.from(selections[digest] as Map);
        // Another canonical selection, under its own digest.
        final extra = CatalogSelectionEvidence.fromJson({
          ...carried,
          'displayLabel': 'Not named by any set',
        });
        final before = await db.inventory();
        for (final change in <void Function(Map<String, dynamic>)>[
          (input) =>
              (input['selections'] as Map)[extra.digest] = extra.toJson(),
          (input) => (input['selections'] as Map)[digest] = 'selection',
          (input) => (input['selections'] as Map)[digest] = localBytes(
            carried,
          ).toList(),
        ]) {
          await expectLater(
            WorkoutRepository.local(
              db,
            ).commitPrepared(_tampered(db, intent, change)),
            _refused('malformed_catalog_set'),
          );
          expect(await db.inventory(), before);
        }
      } finally {
        await db.close();
      }
    });

    test(
      'a carried selection that decodes but is not its canonical encoding is '
      'never pinned',
      () async {
        final db = await restore('base', 'not-canonical');
        try {
          // A selection whose canonical form spells out its absent binding.
          final selection = CatalogSelectionEvidence(
            exerciseId: 'synthetic-exercise',
            contextId: 'synthetic-context',
            contextRevision: 1,
            profile: CatalogMeasurementProfileEvidence.forKey('load_reps'),
            displayLabel: 'Synthetic',
          );
          final canonical = selection.toJson();
          expect(canonical, containsPair('bindingId', null));
          final omitted = {...canonical}..remove('bindingId');
          expect(
            CatalogSelectionEvidence.fromJson(omitted).digest,
            selection.digest,
          );
          final before = await db.inventory();
          await expectLater(
            db.writeTransaction(
              (tx) => writeCatalogSelectionPins(
                tx,
                {selection.digest: omitted},
                {selection.digest},
                createdAt: '2026-11-20T18:00:00Z',
              ),
            ),
            _refused('malformed_catalog_set'),
          );
          expect(await db.inventory(), before);
          // Its canonical encoding is pinned.
          await db.writeTransaction(
            (tx) => writeCatalogSelectionPins(
              tx,
              {selection.digest: canonical},
              {selection.digest},
              createdAt: '2026-11-20T18:00:00Z',
            ),
          );
          expect(await _selectionPins(db), {selection.digest});
        } finally {
          await db.close();
        }
      },
    );

    test(
      'a stored reference that cannot be resolved reads as unreadable evidence, never skipped or zero',
      () async {
        var db = await restore('base', 'unresolved');
        final path = db.path;
        try {
          await WorkoutRepository.local(
            db,
          ).commitPrepared(await firstFinish(db));
        } finally {
          await db.close();
        }
        // Damage outside the store: the selection pins are gone, every other
        // byte, the schema included, is as written.
        final native = sqlite.sqlite3.open(path);
        try {
          final trigger =
              native
                      .select(
                        "SELECT sql FROM sqlite_master WHERE name='catalog_pins_delete_immutable'",
                      )
                      .single['sql']
                  as String;
          native
            ..execute('DROP TRIGGER catalog_pins_delete_immutable')
            ..execute('DELETE FROM catalog_pins WHERE namespace=?', [
              catalogSelectionPinNamespace,
            ])
            ..execute(trigger);
        } finally {
          native.close();
        }
        db = await openStorageSchema8(root, 'unresolved');
        try {
          final session = _finishes.first['session_id'] as String;
          final sets = await db.getAll(
            'SELECT catalog_set_bytes FROM sets WHERE session_id=?',
            [session],
          );
          expect(sets, hasLength(5));
          // History: the session's sets are unreadable, not an empty list.
          await expectLater(
            SessionRepository.local(db).setsForSession(session),
            throwsA(isA<UnresolvedCatalogSelection>()),
          );
          // Progress: no set is counted; none is dropped either.
          final snapshot = await ProgressSetsRepository.local(
            db,
          ).load(ProgressWindow.ending(DateTime(2026, 11, 20), weeks: 4));
          expect(snapshot.rows, isEmpty);
          expect(snapshot.excluded, hasLength(5));
          // The warm-up is a warm-up by its row; each working set's
          // evidence is unreadable.
          expect(
            snapshot.excluded.map((set) => set.reason),
            unorderedEquals([
              ProgressExclusion.warmup,
              for (var i = 0; i < 4; i++) ProgressExclusion.unreadableEvidence,
            ]),
          );
          // Each stored value fails through the resolver, as any unreadable
          // evidence does.
          final catalog = catalogSetResolverFor(db);
          await catalog.resolve(sets.map((row) => row['catalog_set_bytes']));
          for (final row in sets) {
            expect(
              () => catalog.decode(row['catalog_set_bytes'] as Object),
              throwsA(isA<UnresolvedCatalogSelection>()),
            );
            expect(
              () => LoggedSet.fromRow(row, catalog: catalog),
              throwsA(isA<UnresolvedCatalogSelection>()),
            );
          }
        } finally {
          await db.close();
        }
      },
    );
  });

  group('S5: atomic replay', () {
    for (final after in [false, true]) {
      test(
        'a first-use finish commits its pins with its rows and outbox entry; '
        '${after ? 'a lost COMMIT result replays it exactly' : 'a failed COMMIT leaves no pin'}',
        () async {
          final db = await restore('base', 'finish-$after');
          try {
            final intent = await firstFinish(db);
            final digests = (intent.input['selections'] as Map).keys.toSet();
            final fault = FaultDatabase(
              db,
              beforeCommit: !after,
              afterCommit: after,
            );
            await expectLater(
              WorkoutRepository.local(fault).commitPrepared(intent),
              throwsA(anything),
            );
            final first = await _written(db);
            if (after) {
              expect(first.pins, digests);
              expect(first.sets, 5);
              expect(first.operations, [base64Encode(intent.action.bytes)]);
            } else {
              expect(first.pins, isEmpty);
              expect(first.sets, 0);
              expect(first.operations, isEmpty);
            }
            final before = await db.inventory();
            final result = await WorkoutRepository.local(
              fault,
            ).commitPrepared(intent);
            expect(result.replayed, after);
            if (after) expect(await db.inventory(), before);
            final written = await _written(db);
            expect(written.pins, digests);
            expect(written.sets, 5);
            expect(written.operations, [base64Encode(intent.action.bytes)]);
            // Repeating it again changes nothing.
            final done = await db.inventory();
            expect(
              (await WorkoutRepository.local(
                db,
              ).commitPrepared(intent)).replayed,
              isTrue,
            );
            expect(await db.inventory(), done);
          } finally {
            await db.close();
          }
        },
      );

      test(
        'a first-use History edit commits its pin with the edit; '
        '${after ? 'a lost COMMIT result replays it exactly' : 'a failed COMMIT leaves no pin'}',
        () async {
          final db = await restore('full', 'edit-$after');
          try {
            final (_, intent) = await _setEdit(db);
            final digest = (intent.input['selections'] as Map).keys.single;
            final fault = FaultDatabase(
              db,
              beforeCommit: !after,
              afterCommit: after,
            );
            await expectLater(
              SessionRepository.local(fault).commitPrepared(intent),
              throwsA(anything),
            );
            expect(await _selectionPins(db), after ? {digest} : isEmpty);
            final before = await db.inventory();
            final result = await SessionRepository.local(
              fault,
            ).commitPrepared(intent);
            expect(result.replayed, after);
            if (after) expect(await db.inventory(), before);
            expect(await _selectionPins(db), {digest});
            expect(
              await db.getAll(
                "SELECT input_bytes FROM operations WHERE action='catalogWorkoutEdit'",
              ),
              [
                {'input_bytes': intent.action.bytes},
              ],
            );
          } finally {
            await db.close();
          }
        },
      );
    }

    test(
      'a second workout reuses the pins the first wrote, carrying them again',
      () async {
        final db = await restore('base', 'reuse');
        try {
          await WorkoutRepository.local(
            db,
          ).commitPrepared(await firstFinish(db));
          final pins = await db.getAll('SELECT * FROM catalog_pins');
          final second = await firstFinish(db, workout: 2);
          expect(second.input['selections'], hasLength(2));
          await WorkoutRepository.local(db).commitPrepared(second);
          expect(await db.getAll('SELECT * FROM catalog_pins'), pins);
        } finally {
          await db.close();
        }
      },
    );
  });

  test(
    'S7: no finish, History add or edit input, and no workoutSet revision, nests set evidence as a number array',
    () async {
      final db = await restore('base', 'no-arrays');
      final fixture = await restore('full', 'fixture-arrays');
      try {
        await replayStorageSchema8(db, _plan);
        final (history, edit) = await _setEdit(db);
        await history.commitPrepared(edit);
        final session = (await history.sessionById(
          _finishes.last['session_id'] as String,
        ))!;
        final origin = (await history.setsForSession(session.id)).last;
        await history.commitPrepared(
          history.prepareCatalogSetAdd(
            sessionId: session.id,
            workoutRevision: session.localRevision!,
            evidence: origin.catalog!,
            blockId: origin.blockId!,
            originSlotId: origin.originSlotId,
            originSlotRevision: origin.originSlotRevision,
            rir: 1,
            dependencies: await CatalogExecutionRepository.local(
              db,
            ).dependenciesForSelection(origin.catalog!.selection),
          ),
        );

        final written = await _evidenceShapes(db);
        expect(written.actions, {'catalogWorkoutFinish', 'catalogWorkoutEdit'});
        // The four finishes' 17 sets, the edit and the add.
        expect(written.inputs, 17 + 2);
        expect(written.revisions, 17 + 2);
        expect(written.arrays, isEmpty);
        // The same scan finds the arrays the schema-8 writers left.
        expect((await _evidenceShapes(fixture)).arrays, isNotEmpty);
      } finally {
        await db.close();
        await fixture.close();
      }
    },
  );

  test("S7: a resumed set's refinish carries its recovery snapshot as version 2 "
      "evidence over the finish's selections, and each reader rebuilds the same "
      'session', () async {
    final supportRoot = Directory(
      '${root.path}/runtime/dev.animusstudio.alkion.dev',
    );
    final bundle = CatalogBundle.fromJsonString(jsonEncode(syntheticCatalog()));
    var runtime = await AlkionRuntime.open(supportRoot, catalogBundle: bundle);
    try {
      final store = runtime.store, state = runtime.catalog!;
      final sessions = SessionRepository.local(store);
      final exercises = ExerciseRepository.local(store);
      final controller = ActiveSessionController(
        draftStore: runtime.sessions.draftStore,
      )..seedEmpty(name: 'Refinish', focus: '');
      runtime.sessions.register(controller);
      for (final variant in state.bundle.variants.values.take(3)) {
        final choice = CatalogChoice.variant(variant.id);
        await controller.addCatalogBlock(
          await state.materialize(choice, exercises, locale: 'en'),
          state.selectionFor(choice)!,
          sessionRepo: sessions,
          allowRepeat: true,
        );
      }
      void log(ActiveSessionController c, SetState set) {
        for (final metric in set.catalog!.selection.profile.metrics) {
          c.updateCatalogMetric(
            set,
            metric,
            _metricValue(metric),
            unit: CatalogMetricEvidence.defaultUnit(metric),
          );
        }
        c.focusSet(set);
        c.logLivePart(showRir: false);
      }

      // Two logged sets; one logged and one planned; a planned block that
      // only the recovery snapshot names.
      final [first, second, planned] = controller.draft.blocks;
      controller.addSet(first);
      for (final set in first.workingSets) {
        log(controller, set);
      }
      log(controller, second.workingSets.single);
      controller.addSet(second);
      await controller.flushPersistence();
      final id = await finishWorkout(
        controller,
        runtime.sessions,
        repository: WorkoutRepository.local(store),
      );
      // Pinned by the finish that carries it, though no set row names it.
      expect(
        await _selectionPins(store),
        contains(planned.catalogSelection!.digest),
      );

      final resumed = (await prepareResume(
        runtime.sessions,
        id,
        sessionRepo: sessions,
        exerciseRepo: exercises,
        draftStore: runtime.sessions.draftStore!,
      ))!;
      final resumedSet = resumed.draft.blocks.first.workingSets.first;
      // A resumed set holds its stored row, `catalog_set_bytes` included.
      expect(resumedSet.rawFields['catalog_set_bytes'], isA<List<int>>());
      resumed.updateCatalogMetric(
        resumedSet,
        'repetitions',
        '9',
        unit: CatalogMetricEvidence.defaultUnit('repetitions'),
      );
      await resumed.flushPersistence();
      final finishing = resumed.snapshot();
      // The self-contained snapshot the previous build prepared: the same
      // scan finds the stored row's bytes it copied, and that form still
      // reads, stored unchanged.
      final selfContained = FinishedSession(
        sessionId: id,
        sessionDate: finishing.sessionDate!,
        finishedAt: DateTime(2026, 12, 5),
        elapsedSeconds: 60,
        draft: finishing,
      ).toJson();
      expect(
        _recoveryShapes({'recovery': selfContained}, 'v1').arrays,
        isNotEmpty,
      );
      expect(finishRecoveryReferences(selfContained), isEmpty);
      expect(
        identical(finishedRecoveryPayload(selfContained, null), selfContained),
        isTrue,
      );
      final oldRead = classifyFinishedPayload(localBytes(selfContained));
      expect(oldRead.value!.draft.toRecoveryJson(), finishing.toRecoveryJson());

      await finishWorkout(
        resumed,
        runtime.sessions,
        repository: WorkoutRepository.local(store),
      );
      final written = await _evidenceShapes(store);
      expect(written.actions, {
        'catalogWorkoutFinish',
        'catalogWorkoutReplace',
      });
      // Each finish's five sets: three logged, two planned.
      expect(written.recoverySets, 5 + 5);
      expect(written.arrays, isEmpty);

      // The refinish input carries each selection once; the stored
      // snapshot holds the ones its draft names, and the adopted snapshot
      // is the one it stores.
      final refinish =
          _json(
                (await store.get(
                  "SELECT input_bytes FROM operations WHERE action='catalogWorkoutReplace'",
                ))['input_bytes'],
              )['input']
              as Map;
      final digests = {
        for (final block in finishing.blocks) block.catalogSelection!.digest,
      };
      expect((refinish['selections'] as Map).keys.toSet(), digests);
      final stored = await store.readTransaction(
        (tx) => tx.localState(LocalStateKind.finishedRecovery, 'last'),
      );
      final storedJson = _json(stored!['payload_bytes']);
      expect(
        ((storedJson['draft'] as Map)['selections'] as Map).keys.toSet(),
        digests,
      );
      final adopted = runtime.sessions.lastFinished!;
      expect(
        classifyFinishedPayload(stored['payload_bytes']).value!.toJson(),
        adopted.toJson(),
      );
      expect(adopted.draft.toRecoveryJson(), finishing.toRecoveryJson());
      expect(
        [
          for (final block in adopted.draft.blocks)
            for (final set in block.allSets) set.catalog!.toJson(),
        ],
        [
          for (final block in finishing.blocks)
            for (final set in block.allSets) set.catalog!.toJson(),
        ],
      );
      final rows = await sessions.setsForSession(id);
      final now = DateTime.now();
      Future<Map<String, dynamic>> rebuilt(FinishedSession f) async =>
          (await restoreFinishedDraft(
            f,
            rows,
            durationMin: 1,
            exerciseRepo: exercises,
            sessionRepo: sessions,
            now: now,
          )).toJson();
      final fromMemory = await rebuilt(adopted);

      // A later launch reads the stored snapshot: the same session.
      await runtime.close();
      runtime = await AlkionRuntime.open(supportRoot, catalogBundle: bundle);
      final loaded = runtime.sessions.lastFinished!;
      expect(loaded.toJson(), adopted.toJson());
      final reopened = SessionRepository.local(runtime.store);
      expect(
        await restoreFinishedDraft(
          loaded,
          await reopened.setsForSession(id),
          durationMin: 1,
          exerciseRepo: ExerciseRepository.local(runtime.store),
          sessionRepo: reopened,
          now: now,
        ).then((draft) => draft.toJson()),
        fromMemory,
      );
      final again = (await prepareResume(
        runtime.sessions,
        id,
        sessionRepo: reopened,
        exerciseRepo: ExerciseRepository.local(runtime.store),
        draftStore: runtime.sessions.draftStore!,
      ))!;
      expect(
        [
          for (final block in again.draft.blocks)
            for (final set in block.allSets) set.catalog!.toJson(),
        ],
        [
          for (final block in finishing.blocks)
            for (final set in block.allSets) set.catalog!.toJson(),
        ],
      );
    } finally {
      await runtime.close();
    }
  });

  group('S10: isolation', () {
    test('a pin held only in another profile\'s store never satisfies a '
        'reference', () async {
      final owner = await restore('base', 'owner');
      final copy = await restore('base', 'copy');
      final profile = await AlkionProfile.open(
        supportRoot: Directory(
          '${root.path}/other/dev.animusstudio.alkion.dev',
        ),
      );
      final other = await LocalStore.open(
        profile: profile,
        expectedProfileId: profile.profileId,
      );
      try {
        final intent = await firstFinish(owner);
        await WorkoutRepository.local(owner).commitPrepared(intent);
        final stored = (await owner.getAll(
          'SELECT catalog_set_bytes FROM sets',
        )).map((row) => row['catalog_set_bytes'] as Object).toList();
        final digests = (intent.input['selections'] as Map).keys
            .cast<String>()
            .toSet();
        expect(await _selectionPins(owner), digests);

        // Another profile's store, and another store of the same restored
        // profile, hold no such pin: the evidence reads as unreadable there.
        for (final db in [other, copy]) {
          expect(
            await db.readTransaction(
              (tx) => loadCatalogSelectionPins(tx, digests),
            ),
            isEmpty,
          );
          final catalog = catalogSetResolverFor(db);
          await catalog.resolve(stored);
          for (final bytes in stored) {
            expect(
              () => catalog.decode(bytes),
              throwsA(isA<UnresolvedCatalogSelection>()),
            );
          }
        }
        // A write there must carry its selections itself.
        final again = await firstFinish(copy);
        await expectLater(
          WorkoutRepository.local(copy).commitPrepared(
            _tampered(copy, again, (input) => input.remove('selections')),
          ),
          _refused('catalog_pin_missing'),
        );
        expect(await _selectionPins(copy), isEmpty);
      } finally {
        await owner.close();
        await copy.close();
        await other.close();
      }
    });

    test('a fenced or replaced generation never supplies a pin, to a read or '
        'a write', () async {
      final db = await restore('base', 'fenced');
      try {
        final intent = await firstFinish(db);
        await WorkoutRepository.local(db).commitPrepared(intent);
        final stored = (await db.getAll(
          'SELECT catalog_set_bytes FROM sets',
        )).map((row) => row['catalog_set_bytes'] as Object).toList();
        final token = db.token;
        final bound = catalogSetResolverFor(db);
        final second = await firstFinish(db, workout: 2);

        await db.fenceForReplacement();
        for (final catalog in [
          bound,
          catalogSetResolverFor(db, expected: token),
        ]) {
          await expectLater(
            catalog.resolve(stored),
            _refused('stale_generation'),
          );
          expect(
            () => catalog.decode(stored.first),
            throwsA(isA<UnresolvedCatalogSelection>()),
          );
        }
        await expectLater(
          catalogSetResolverFor(
            db,
            expected: StoreToken('another-profile', token.generation),
          ).resolve(stored),
          _refused('foreign_profile'),
        );
        await expectLater(
          WorkoutRepository.local(db).commitPrepared(second),
          _refused('stale_generation'),
        );
      } finally {
        await db.close();
      }
    });
  });
}

Matcher _refused(String category) => throwsA(
  isA<StoreException>().having((e) => e.category, 'category', category),
);

/// [intent] prepared again with its input changed by [change]: the same
/// action kind, target, base, dependencies and eligibility, a new operation.
PreparedDomainAction _tampered(
  LocalStore db,
  PreparedDomainAction intent,
  void Function(Map<String, dynamic> input) change,
) {
  final input = intent.input;
  change(input);
  final action = intent.action;
  return prepareDomain(
    db,
    action.target.kind,
    action.action,
    action.target.id,
    action.baseLocalRevision,
    input,
    dependencies: action.dependencies,
    eligibility: action.eligibility,
  );
}

/// [db] after [intent] committed, for a test that goes on from it.
Future<LocalStore> _committed(
  LocalStore db,
  PreparedDomainAction intent,
) async {
  if (await db.getOptional(
        'SELECT 1 AS present FROM operations WHERE operation_id=?',
        [intent.action.operationId],
      ) ==
      null) {
    await WorkoutRepository.local(db).commitPrepared(intent);
  }
  return db;
}

/// A History edit of the first set of the plan's first workout, its values
/// unchanged, prepared by a repository that has read the workout.
Future<(SessionRepository, PreparedDomainAction)> _setEdit(
  LocalStore db,
) async {
  final history = SessionRepository.local(db);
  final sessionId = _finishes.first['session_id'] as String;
  final session = (await history.sessionById(sessionId))!;
  final set = (await history.setsForSession(sessionId)).first;
  return (
    history,
    history.prepareCatalogSetEdit(
      sessionId: sessionId,
      workoutRevision: session.localRevision!,
      setId: set.id,
      setRevision: set.localRevision!,
      evidence: set.catalog!,
      dependencies: await CatalogExecutionRepository.local(
        db,
      ).dependenciesForSelection(set.catalog!.selection),
    ),
  );
}

Future<Set<Object?>> _selectionPins(LocalStore db) async => {
  for (final row in await db.getAll(
    'SELECT pin_id FROM catalog_pins WHERE namespace=?',
    [catalogSelectionPinNamespace],
  ))
    row['pin_id'],
};

/// The selection pins, set rows and finish operations [db] holds.
Future<({Set<Object?> pins, int sets, List<String> operations})> _written(
  LocalStore db,
) async => (
  pins: await _selectionPins(db),
  sets: (await db.getAll('SELECT id FROM sets')).length,
  operations: [
    for (final row in await db.getAll(
      "SELECT input_bytes FROM operations WHERE action='catalogWorkoutFinish'",
    ))
      base64Encode((row['input_bytes'] as List).cast<int>()),
  ],
);

/// Where [db]'s catalog workout inputs and `workoutSet` revisions hold set
/// evidence or a selection other than as a JSON object: as a JSON number
/// array, as the schema-8 writers nested bytes. A finish's `recovery`
/// snapshot is scanned too ([_recoveryShapes]).
Future<
  ({
    Set<String> actions,
    int inputs,
    int revisions,
    int recoverySets,
    List<String> arrays,
  })
>
_evidenceShapes(LocalStore db) async {
  final arrays = <String>[];
  final actions = <String>{};
  var inputs = 0, revisions = 0, recoverySets = 0;
  for (final row in await db.getAll(
    "SELECT operation_id,action,input_bytes FROM operations WHERE action LIKE 'catalogWorkout%'",
  )) {
    actions.add(row['action'] as String);
    final input = _json(row['input_bytes'])['input'] as Map;
    final where = 'operation ${row['operation_id']}';
    final recovery = _recoveryShapes(input, where);
    recoverySets += recovery.sets;
    arrays.addAll(recovery.arrays);
    for (final selection in ((input['selections'] as Map?) ?? {}).values) {
      if (selection is! Map) arrays.add('$where selections');
    }
    for (final set in [
      ...((input['sets'] as List?) ?? const []),
      ?input['set'],
    ].cast<Map>()) {
      for (final key in ['catalog_set_bytes', 'catalog']) {
        if (!set.containsKey(key)) continue;
        inputs++;
        if (set[key] is! Map) arrays.add('$where $key');
      }
    }
  }
  for (final row in await db.getAll(
    "SELECT record_id,revision,payload_bytes FROM record_revisions WHERE kind='workoutSet'",
  )) {
    final evidence = _json(row['payload_bytes'])['catalog_set_bytes'];
    if (evidence == null) continue;
    revisions++;
    if (evidence is! Map) {
      arrays.add('workoutSet ${row['record_id']}/${row['revision']}');
    }
  }
  return (
    actions: actions,
    inputs: inputs,
    revisions: revisions,
    recoverySets: recoverySets,
    arrays: arrays,
  );
}

/// Where the `recovery` snapshot of a finish [input] holds a JSON number
/// array (such as a copied `*_bytes` column), or names a selection, or holds
/// set evidence, other than by digest over the input's own `selections`.
/// Counts the snapshot's sets with evidence.
({int sets, List<String> arrays}) _recoveryShapes(Map input, String where) {
  final arrays = <String>[];
  final selections = (input['selections'] as Map?) ?? const {};
  void scan(Object? value, String path) {
    if (value is List) {
      if (value.isNotEmpty && value.every((item) => item is int)) {
        arrays.add('$where recovery$path');
        return;
      }
      for (final (index, item) in value.indexed) {
        scan(item, '$path[$index]');
      }
    } else if (value is Map) {
      for (final MapEntry(:key, :value) in value.entries) {
        scan(value, '$path.$key');
      }
    }
  }

  final recovery = input['recovery'];
  scan(recovery, '');
  final draft = recovery is Map ? recovery['draft'] : null;
  var sets = 0;
  for (final block
      in ((draft is Map ? draft['blocks'] : null) as List?) ?? const []) {
    final selection = (block as Map)['catalogSelection'];
    if (selection != null && !selections.containsKey(selection)) {
      arrays.add('$where recovery selection');
    }
    for (final set in [
      ...block['warmupSets'] as List,
      ...block['workingSets'] as List,
    ].cast<Map>()) {
      final evidence = set['catalog'];
      if (evidence == null) continue;
      sets++;
      if (evidence is! Map ||
          evidence['version'] != 2 ||
          !selections.containsKey(evidence['selectionDigest'])) {
        arrays.add('$where recovery set evidence');
      }
    }
  }
  return (sets: sets, arrays: arrays);
}

String _metricValue(String metric) => switch (metric) {
  'reported_load' => '40.000000000000000001',
  'repetitions' => '7',
  'duration' => '60',
  'distance' => '100',
  _ => throw StateError(metric),
};

Map<String, dynamic> _json(Object? bytes) =>
    jsonDecode(utf8.decode((bytes as List).cast<int>()))
        as Map<String, dynamic>;
