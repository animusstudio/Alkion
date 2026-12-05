import 'dart:convert';
import 'dart:io';

import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/exercise_repository.dart'
    show PreparedDomainAction, prepareDomain;
import 'package:alkion/data/models.dart';
import 'package:alkion/data/progress_sets.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/domain/evidence.dart' show localBytes;
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/store/local_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

import '../alkion/domains/prepared_intent_retry_test.dart' show FaultDatabase;
import '../support/storage_schema8.dart';

// Storage footprint S4, S5, S7 and S10: how set evidence version 2 and its
// selection pins are written. Each case starts from the frozen schema-8
// fixture (test/fixtures/storage_schema8): `base` holds the catalog exercise,
// its two setups and no selection pin; `full` holds four workouts as set
// evidence version 1 and no selection pin either.

final _plan = storageSchema8Plan();
final _finishes = [
  for (final step in (_plan['steps'] as List).cast<Map<String, dynamic>>())
    if (step['kind'] == 'finish') step,
];

void main() {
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
/// array, as the schema-8 writers nested bytes.
Future<({Set<String> actions, int inputs, int revisions, List<String> arrays})>
_evidenceShapes(LocalStore db) async {
  final arrays = <String>[];
  final actions = <String>{};
  var inputs = 0, revisions = 0;
  for (final row in await db.getAll(
    "SELECT operation_id,action,input_bytes FROM operations WHERE action LIKE 'catalogWorkout%'",
  )) {
    actions.add(row['action'] as String);
    final input = _json(row['input_bytes'])['input'] as Map;
    final where = 'operation ${row['operation_id']}';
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
    arrays: arrays,
  );
}

Map<String, dynamic> _json(Object? bytes) =>
    jsonDecode(utf8.decode((bytes as List).cast<int>()))
        as Map<String, dynamic>;
