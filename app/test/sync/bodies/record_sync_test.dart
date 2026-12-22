import 'dart:convert';

import 'package:alkion/data/day_template_repository.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/domain/local_action.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/sync/bodies/record_body_support.dart';
import 'package:alkion/sync/engine/sync_engine.dart';
import 'package:alkion/sync/engine/sync_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../tool/sync_reference/reference_server.dart';
import '../../support/sync_engine_fixtures.dart';
import '../../support/synthetic_catalog.dart';
import '../engine/engine_support.dart';
import 'record_support.dart';

// Sync engine plan C4: the exercise, split and workout formats under the
// engine, against the in-process reference server, over real stores in
// temporary directories. Test names carry the plan's acceptance IDs.

void main() {
  final phones = <Phone>[];
  final servers = <ReferenceServer>[];
  final bundle = syntheticCatalogBundle();

  Future<ReferenceServer> serve({SyncPolicy policy = SyncPolicy.merge}) async {
    final server = await ReferenceServer.start(policy: policy);
    servers.add(server);
    return server;
  }

  Future<Phone> phone(ReferenceServer server) async {
    final phone = await Phone.open(server, formats: records);
    phones.add(phone);
    return phone;
  }

  tearDown(() async {
    for (final phone in phones) {
      await phone.close();
    }
    for (final server in servers) {
      await server.close();
    }
    phones.clear();
    servers.clear();
  });

  Future<List<String>> marks(Phone phone) async => [
    for (final mark in (await phone.engine.status()).marks)
      '${mark.kind.name} ${mark.collection.name}/${mark.wireId} ${mark.reason}',
  ];

  Future<void> agree(Phone a, Phone b) async {
    expect(await recordBodies(a), await recordBodies(b));
    for (final p in [a, b]) {
      expect(await p.drift(), isEmpty);
    }
  }

  String wireOf(CatalogSelectionEvidence selection) =>
      catalogExerciseWireId(selection.catalogNamespace, selection.variantId!);

  /// A workout in progress on [store], resuming [session] when given.
  Future<void> startDraft(
    LocalStore store,
    String draftId, {
    String? session,
  }) async {
    await commitWorkflowState(
      store,
      PreparedWorkflowState(
        store,
        {'draftId': draftId, 'sessionId': ?session, 'blocks': const []},
        {'draftId': draftId, 'restStart': null, 'restTotal': 0},
        0,
      ),
    );
  }

  group('round trip', () {
    test('E-A32 profile A to profile B and an edit back: every body is '
        'byte-equal', () async {
      final server = await serve();
      final a = await phone(server);
      final curl = await seedCatalogExercise(
        a.store,
        bundle,
        SyntheticVariant.curl,
      );
      final press = await seedCatalogExercise(
        a.store,
        bundle,
        SyntheticVariant.standingPress,
      );
      final custom = await seedCustomExercise(a.store, bundle, 'Synthetic row');
      final gone = await seedCustomExercise(a.store, bundle, 'Synthetic gone');
      final day = await catalogDay(a.store, 'Synthetic pull day', curl);
      final item =
          (await a.store.getAll(
                'SELECT id FROM day_template_items WHERE day_template_id=?',
                [day],
              )).single['id']
              as String;
      await catalogDay(
        a.store,
        'Synthetic copy',
        curl,
        cloneId: day,
        cloneRevision: 1,
        itemId: item,
      );
      final timed = newId();
      await finishWorkout(
        a.store,
        timed,
        '2026-03-14',
        curl.selection,
        evidence: finishTimeEvidence('2026-03-14T19:42:10.120+01:00', 60),
        load: '62.50',
      );
      await finishWorkout(a.store, newId(), '2026-03-15', custom.selection);
      await finishWorkout(a.store, newId(), '2026-03-16', press.selection);
      final unresolved = newId();
      await finishWorkout(a.store, unresolved, '2026-03-17', press.selection);
      await unresolveSet(a.store, unresolved);
      await rawEdit(
        a.store,
        LocalRef(a.store.profileId, RecordKind.exercise, gone.exercise.id),
        LocalActionKind.definitionDelete,
        [
          (
            LocalRef(a.store.profileId, RecordKind.exercise, gone.exercise.id),
            const {},
            true,
          ),
        ],
      );

      final sent = await a.synced();
      expect([sent.sent, sent.applied, sent.waiting], [10, 10, 0]);
      expect(await marks(a), isEmpty);
      expect(await a.drift(), isEmpty);
      final held = await a.serverRecords();
      expect(held['exercises/${wireOf(curl.selection)}'], isNotNull);
      expect(held['exercises/${gone.exercise.id}']!.deleted, isTrue);

      final b = await phone(server);
      final got = await b.synced();
      expect([got.downloaded, got.sent, got.keptAside], [10, 0, 0]);
      expect(b.api.pushes, isEmpty);
      await agree(a, b);
      // B keeps the catalog repository's own ids for the catalog records.
      final names = CatalogLocalIds(b.store.profileId);
      final local = names.exercise(
        curl.selection.catalogNamespace,
        curl.selection.variantId!,
      );
      expect(await b.row('exercises', local), isNotNull);
      expect(
        await b.row('exercise_tracking_contexts', names.defaultContext(local)),
        isNotNull,
      );
      // The finish evidence and the derived top set came along.
      expect((await b.rows('sync_finish_times')).map((r) => r['workout_id']), [
        timed,
      ]);
      expect(
        await b.store.getAll(
          'SELECT 1 FROM derived_results WHERE result_id LIKE ?',
          ['catalog-workout:$timed:%'],
        ),
        hasLength(1),
      );
      // Nothing downloaded is sent back.
      expect((await b.synced()).sent, 0);

      await later();
      final days = DayTemplateRepository.local(b.store);
      final stored = (await b.row('day_templates', day))!;
      await days.commitPrepared(
        days.prepareSetActive(day, stored['revision'] as int, false),
      );
      await SessionRepository.local(b.store).deleteSession(
        timed,
        observedRevision: (await b.row('sessions', timed))!['revision'] as int,
      );
      expect((await b.synced()).sent, 2);
      final back = await a.synced();
      expect([back.downloaded, back.sent], [2, 0]);
      expect((await a.row('day_templates', day))!['is_active'], 0);
      expect((await a.row('sessions', timed))!['deleted'], 1);
      await agree(a, b);
    });
  });

  group('the protocol examples', () {
    for (final workout in ['body-workouts.valid', 'body-workouts.valid.2']) {
      test('the examples of an exercise, a split and $workout apply on an '
          'empty profile and read back as sent', () async {
        final b = await phone(await serve());
        const exercise = '46f25335-af1a-5d47-abdb-f65fc4c4e821';
        const split = '00000000-0000-4000-8000-0000000000d1';
        final id = newId();
        await b.serverPut(
          SyncCollection.exercises,
          exercise,
          example('body-exercises.valid'),
        );
        await b.serverPut(
          SyncCollection.splits,
          split,
          example('body-splits.valid'),
        );
        await b.serverPut(SyncCollection.workouts, id, example(workout));
        final result = await b.synced();
        expect([result.downloaded, result.keptAside], [3, 0]);
        final local = (await b.rows('exercises')).single['id'] as String;
        expect(
          (await b.built(SyncLocalKind.exercise, local))!.body,
          example('body-exercises.valid'),
        );
        expect(
          (await b.built(SyncLocalKind.trainingDay, split))!.body,
          example('body-splits.valid'),
        );
        // This app names a selection by its digest and writes every
        // optional set member; the examples use a short ID and leave some
        // out. Nothing else differs.
        final sent = example(workout);
        final read = (await b.built(SyncLocalKind.workout, id))!.body;
        final selection = (sent['selections']! as List).single as Map;
        final digest = wireSelectionId(
          selection['selection']! as Map<String, Object?>,
        );
        expect(((read['selections']! as List).single as Map)['id'], digest);
        expect(read, {
          ...sent,
          'selections': [
            {...selection, 'id': digest},
          ],
          'sets': [
            for (final set in sent['sets']! as List)
              {
                'origin_split_item_id': null,
                'origin_split_item_revision': null,
                'created_at': null,
                'updated_at': null,
                ...set as Map<String, Object?>,
                if (set['selection_id'] != null) 'selection_id': digest,
              },
          ],
        });
        // The selection ID only names the entry inside the body (protocol
        // 7.3), so it is no difference; a set member the example leaves
        // out and this app writes is one.
        final complete = (sent['sets']! as List).every(
          (set) => const [
            'origin_split_item_id',
            'origin_split_item_revision',
            'created_at',
            'updated_at',
          ].every((set as Map).containsKey),
        );
        expect(await b.drift(), hasLength(complete ? 0 : 1));
      });
    }
  });

  group('the same exercise on two profiles', () {
    test(
      'E-A27 a catalog exercise chosen on two profiles is one record and '
      'one exercise on each; each workout shows on the other with it',
      () async {
        final server = await serve();
        final a = await phone(server);
        final b = await phone(server);
        final onA = await seedCatalogExercise(
          a.store,
          bundle,
          SyntheticVariant.curl,
        );
        final onB = await seedCatalogExercise(
          b.store,
          bundle,
          SyntheticVariant.curl,
        );
        final fromA = newId();
        final fromB = newId();
        await finishWorkout(a.store, fromA, '2026-04-01', onA.selection);
        await finishWorkout(b.store, fromB, '2026-04-02', onB.selection);
        await a.synced();
        await later();
        await b.synced();
        await a.synced();
        await b.synced();
        final wire = wireOf(onA.selection);
        expect(
          (await a.serverRecords()).keys.where(
            (k) => k.startsWith('exercises/'),
          ),
          ['exercises/$wire'],
        );
        for (final (p, own) in [(a, onA), (b, onB)]) {
          expect(await p.rows('exercises'), hasLength(1));
          expect(await p.rows('exercise_catalog_bindings'), hasLength(1));
          for (final id in [fromA, fromB]) {
            final sets = await p.store.getAll(
              'SELECT exercise_id FROM sets WHERE session_id=? AND deleted=0',
              [id],
            );
            expect(sets.single['exercise_id'], own.exercise.id);
          }
        }
        expect(await marks(a), isEmpty);
        expect(await marks(b), isEmpty);
        await agree(a, b);
      },
    );
  });

  group('dependencies', () {
    test('E-A29 a workout that uses an exercise deleted before the first '
        'connection reaches the server and the other profile', () async {
      final server = await serve();
      final a = await phone(server);
      final gone = await seedCustomExercise(a.store, bundle, 'Synthetic gone');
      final id = newId();
      await finishWorkout(a.store, id, '2026-05-01', gone.selection);
      // The app refuses to delete an exercise a set uses; an older build
      // did not.
      await rawEdit(
        a.store,
        LocalRef(a.store.profileId, RecordKind.exercise, gone.exercise.id),
        LocalActionKind.definitionDelete,
        [
          (
            LocalRef(a.store.profileId, RecordKind.exercise, gone.exercise.id),
            const {},
            true,
          ),
        ],
      );
      final sent = await a.synced();
      expect([sent.sent, sent.applied], [2, 2]);
      final held = await a.serverRecords();
      final exercise = held['exercises/${gone.exercise.id}']!;
      expect(exercise.deleted, isTrue);
      expect(exercise.body['name'], 'Synthetic gone');
      expect(held['workouts/$id']!.deleted, isFalse);

      final b = await phone(server);
      expect((await b.synced()).keptAside, 0);
      expect((await b.row('exercises', gone.exercise.id))!['deleted'], 1);
      expect((await b.row('sessions', id))!['deleted'], 0);
      await agree(a, b);
    });

    test('E-A14 a workout that arrives before its exercise applies once the '
        'exercise arrives', () async {
      final a = await phone(await serve());
      final row = await seedCustomExercise(a.store, bundle, 'Synthetic row');
      final curl = await seedCatalogExercise(
        a.store,
        bundle,
        SyntheticVariant.curl,
      );
      final id = newId();
      await finishWorkout(a.store, id, '2026-05-02', row.selection);
      final day = await catalogDay(a.store, 'Synthetic day', curl);
      final workout = (await a.built(SyncLocalKind.workout, id))!.body;
      final exercise = (await a.built(
        SyncLocalKind.exercise,
        row.exercise.id,
      ))!.body;
      final split = (await a.built(SyncLocalKind.trainingDay, day))!.body;
      final curlBody = (await a.built(
        SyncLocalKind.exercise,
        curl.exercise.id,
      ))!.body;

      final b = await phone(await serve());
      await b.serverPut(SyncCollection.workouts, id, workout);
      await b.serverPut(SyncCollection.splits, day, split);
      final first = await b.synced();
      expect([first.downloaded, first.keptAside], [0, 2]);
      expect(await marks(b), [
        'keptAside splits/$day missingDependency',
        'keptAside workouts/$id missingDependency',
      ]);
      expect(await b.rows('record_revisions'), isEmpty);

      await b.serverPut(SyncCollection.exercises, row.exercise.id, exercise);
      await b.serverPut(
        SyncCollection.exercises,
        wireOf(curl.selection),
        curlBody,
      );
      final second = await b.synced();
      expect([second.downloaded, second.keptAside], [4, 0]);
      expect(await marks(b), isEmpty);
      expect((await b.built(SyncLocalKind.workout, id))!.body, workout);
      expect((await b.built(SyncLocalKind.trainingDay, day))!.body, split);
      expect(await b.drift(), isEmpty);
    });

    test(
      'E-A30 a set whose selection cannot be resolved reaches the server '
      'and is rebuilt on a second profile with its stored evidence',
      () async {
        final server = await serve();
        final a = await phone(server);
        final curl = await seedCatalogExercise(
          a.store,
          bundle,
          SyntheticVariant.curl,
        );
        final id = newId();
        await finishWorkout(a.store, id, '2026-05-03', curl.selection);
        final evidence = await unresolveSet(a.store, id);
        await a.synced();
        final set =
            ((await a.serverRecords())['workouts/$id']!.body['sets']! as List)
                    .single
                as Map;
        expect(set['selection_id'], isNull);
        expect(set['stored_evidence'], evidence);

        final b = await phone(server);
        expect((await b.synced()).keptAside, 0);
        final stored = (await b.store.getAll(
          'SELECT catalog_set_bytes FROM sets WHERE session_id=?',
          [id],
        )).single['catalog_set_bytes'];
        expect(jsonDecode(utf8.decode((stored as List).cast<int>())), evidence);
        await agree(a, b);
      },
    );
  });

  group('local work', () {
    test('E-A3 a workout in progress and a built-in template never appear in '
        'a request', () async {
      final a = await phone(await serve());
      final curl = await seedCatalogExercise(
        a.store,
        bundle,
        SyntheticVariant.curl,
      );
      final draft = newId();
      await startDraft(a.store, draft);
      final template = newId();
      await rawEdit(
        a.store,
        LocalRef(a.store.profileId, RecordKind.trainingDay, template),
        LocalActionKind.planCreate,
        [
          (
            LocalRef(a.store.profileId, RecordKind.trainingDay, template),
            {'name': 'Synthetic template', 'is_template': 1, 'is_active': 1},
            false,
          ),
        ],
      );
      final result = await a.synced();
      expect([result.sent, result.applied], [1, 1]);
      final wire = jsonEncode(a.api.pushes);
      expect(wire, contains(wireOf(curl.selection)));
      expect(wire, isNot(contains(draft)));
      expect(wire, isNot(contains(template)));
      expect(await a.drift(), isEmpty);
    });

    test('E-A11 a workout resumed on this phone is not changed by a download '
        'until it ends', () async {
      final server = await serve();
      final a = await phone(server);
      final b = await phone(server);
      final row = await seedCustomExercise(a.store, bundle, 'Synthetic row');
      final id = newId();
      await finishWorkout(a.store, id, '2026-05-04', row.selection);
      await a.synced();
      await b.synced();
      await startDraft(b.store, newId(), session: id);
      await later();
      await SessionRepository.local(a.store).deleteSession(
        id,
        observedRevision: (await a.row('sessions', id))!['revision'] as int,
      );
      await a.synced();
      final result = await b.synced();
      expect(result.keptAside, 1);
      expect(await marks(b), ['keptAside workouts/$id localWork']);
      expect((await b.row('sessions', id))!['deleted'], 0);
    });
  });

  group('downloads that cannot be applied', () {
    test('a body with a member this app does not know or cannot keep is kept '
        'aside and the record is not sent while it stays', () async {
      final a = await phone(await serve());
      final row = await seedCustomExercise(a.store, bundle, 'Synthetic row');
      final id = newId();
      await finishWorkout(a.store, id, '2026-05-05', row.selection);
      final exercise = (await a.built(
        SyncLocalKind.exercise,
        row.exercise.id,
      ))!.body;
      final workout = (await a.built(SyncLocalKind.workout, id))!.body;
      final sets = [
        for (final set in workout['sets']! as List)
          {
            ...set as Map<String, Object?>,
            'legacy': {'mood': 'good'},
          },
      ];

      final b = await phone(await serve());
      await b.serverPut(SyncCollection.exercises, row.exercise.id, {
        ...exercise,
        'tempo': '3-1-1',
      });
      await b.serverPut(SyncCollection.workouts, id, {
        ...workout,
        'sets': sets,
      });
      final result = await b.synced();
      expect([result.downloaded, result.keptAside], [0, 2]);
      expect(await marks(b), [
        'keptAside exercises/${row.exercise.id} unknownBody',
        'keptAside workouts/$id unknownBody',
      ]);
      expect(await b.rows('record_revisions'), isEmpty);
      expect(
        (await b.serverRecords())['exercises/${row.exercise.id}']!
            .body['tempo'],
        '3-1-1',
      );
    });

    test('a malformed body is refused without a partial write', () async {
      final a = await phone(await serve());
      final curl = await seedCatalogExercise(
        a.store,
        bundle,
        SyntheticVariant.curl,
      );
      final id = newId();
      await finishWorkout(a.store, id, '2026-05-06', curl.selection);
      final exercise = (await a.built(
        SyncLocalKind.exercise,
        curl.exercise.id,
      ))!.body;
      final workout = (await a.built(SyncLocalKind.workout, id))!.body;
      final set = (workout['sets']! as List).single as Map<String, Object?>;

      final b = await phone(await serve());
      // The binding names another variant than the record's derived ID.
      final elsewhere = newId();
      await b.serverPut(SyncCollection.exercises, elsewhere, exercise);
      // The second set of a workout is not a set.
      final broken = newId();
      await b.serverPut(SyncCollection.workouts, broken, {
        ...workout,
        'sets': [
          set,
          {...set, 'id': newId(), 'set_number': 0},
        ],
      });
      final result = await b.synced();
      expect([result.downloaded, result.keptAside], [0, 2]);
      expect(await marks(b), [
        'keptAside exercises/$elsewhere malformedBody',
        'keptAside workouts/$broken malformedBody',
      ]);
      expect(await b.rows('record_revisions'), isEmpty);
      expect(await b.rows('sync_revision_origins'), isEmpty);
      expect(await b.rows('catalog_pins'), isEmpty);
    });
  });

  group('local provenance', () {
    test('rows that hold a source revision, ancestry and evidence are sent '
        'without them, apply on another profile, and keep theirs through a '
        'download onto them', () async {
      final server = await serve();
      final a = await phone(server);
      final pid = a.store.profileId;
      final curl = await seedCatalogExercise(
        a.store,
        bundle,
        SyntheticVariant.curl,
      );
      final custom = await seedCustomExercise(a.store, bundle, 'Synthetic row');
      final day = await catalogDay(a.store, 'Synthetic pull day', curl);
      final id = newId();
      await finishWorkout(a.store, id, '2026-05-08', custom.selection);

      Future<List<LocalRef>> refs(
        RecordKind kind,
        String table,
        String column,
        String value,
      ) async => [
        for (final row in await a.store.getAll(
          'SELECT id FROM $table WHERE $column=? ORDER BY id',
          [value],
        ))
          LocalRef(pid, kind, row['id'] as String),
      ];
      for (final exercise in [curl.exercise.id, custom.exercise.id]) {
        final owner = LocalRef(pid, RecordKind.exercise, exercise);
        await markProvenance(a.store, owner, LocalActionKind.definitionEdit, [
          owner,
          ...await refs(
            RecordKind.catalogBinding,
            'exercise_catalog_bindings',
            'exercise_id',
            exercise,
          ),
          ...await refs(
            RecordKind.trackingContext,
            'exercise_tracking_contexts',
            'exercise_id',
            exercise,
          ),
        ]);
      }
      final dayRef = LocalRef(pid, RecordKind.trainingDay, day);
      await markProvenance(a.store, dayRef, LocalActionKind.planEdit, [
        dayRef,
        ...await refs(
          RecordKind.trainingSlot,
          'day_template_items',
          'day_template_id',
          day,
        ),
      ]);
      final workout = LocalRef(pid, RecordKind.workout, id);
      final marked = await markProvenance(
        a.store,
        workout,
        LocalActionKind.workoutEdit,
        [
          workout,
          ...await refs(RecordKind.workoutSet, 'sets', 'session_id', id),
        ],
      );

      const tables = [
        'exercises',
        'exercise_catalog_bindings',
        'exercise_tracking_contexts',
        'day_templates',
        'day_template_items',
        'sessions',
        'sets',
      ];
      Future<Map<String, List<Object?>>> provenance(Phone p) async => {
        for (final table in tables)
          for (final row in await p.store.getAll(
            'SELECT id,source_revision_id,ancestry_bytes,evidence_bytes FROM $table ORDER BY id',
          ))
            '$table/${row['id']}': [
              row['source_revision_id'],
              row['ancestry_bytes'],
              row['evidence_bytes'],
            ],
      };
      final before = await provenance(a);
      expect(before.values.every((v) => v.every((c) => c != null)), isTrue);
      expect(before, hasLength(greaterThanOrEqualTo(tables.length)));

      final sent = await a.synced();
      expect([sent.sent, sent.applied, sent.waiting], [4, 4, 0]);
      expect(await marks(a), isEmpty);
      expect(await a.drift(), isEmpty);
      expect(await provenance(a), before);
      final wire = jsonEncode(a.api.pushes);
      for (final text in [
        marked['source_revision_id']! as String,
        'imported_from',
        'synthetic_evidence',
      ]) {
        expect(wire, isNot(contains(text)));
      }

      final b = await phone(server);
      final got = await b.synced();
      expect([got.downloaded, got.keptAside], [4, 0]);
      expect(
        (await provenance(b)).values.every((v) => v.every((c) => c == null)),
        isTrue,
      );
      await agree(a, b);

      // B edits each record; A applies the edits over its own rows.
      await later();
      final days = DayTemplateRepository.local(b.store);
      await days.commitPrepared(
        days.prepareSetActive(
          day,
          (await b.row('day_templates', day))!['revision'] as int,
          false,
        ),
      );
      final bid = b.store.profileId;
      final exercise = LocalRef(bid, RecordKind.exercise, custom.exercise.id);
      await rawEdit(b.store, exercise, LocalActionKind.definitionEdit, [
        (exercise, {'name': 'Synthetic row renamed'}, false),
      ]);
      final session = LocalRef(bid, RecordKind.workout, id);
      await rawEdit(b.store, session, LocalActionKind.workoutEdit, [
        (session, {'notes': 'Synthetic note'}, false),
      ]);
      expect((await b.synced()).sent, 3);
      final back = await a.synced();
      expect([back.downloaded, back.keptAside, back.sent], [3, 0, 0]);
      expect((await a.row('day_templates', day))!['is_active'], 0);
      expect(
        (await a.row('exercises', custom.exercise.id))!['name'],
        'Synthetic row renamed',
      );
      expect((await a.row('sessions', id))!['notes'], 'Synthetic note');
      expect(await provenance(a), before);
      await agree(a, b);
    });
  });

  group('Restore my version', () {
    test(
      'an exercise deleted elsewhere comes back as a new local edit',
      () async {
        final server = await serve();
        final a = await phone(server);
        final b = await phone(server);
        final row = await seedCustomExercise(a.store, bundle, 'Synthetic row');
        final id = row.exercise.id;
        await a.synced();
        await b.synced();
        await later();
        final onB = LocalRef(b.store.profileId, RecordKind.exercise, id);
        await rawEdit(b.store, onB, LocalActionKind.definitionDelete, [
          (onB, const {}, true),
        ]);
        await later();
        final onA = LocalRef(a.store.profileId, RecordKind.exercise, id);
        await rawEdit(a.store, onA, LocalActionKind.definitionEdit, [
          (onA, {'name': 'Synthetic row renamed'}, false),
        ]);
        final mine = (await a.built(SyncLocalKind.exercise, id))!.body;
        await b.synced();
        final lost = await a.synced();
        expect(lost.superseded, 1);
        expect((await a.row('exercises', id))!['deleted'], 1);

        await later();
        expect(
          await a.engine.restoreMyVersion(SyncCollection.exercises, id),
          SyncRecordActionOutcome.done,
        );
        expect((await a.row('exercises', id))!['deleted'], 0);
        expect((await a.built(SyncLocalKind.exercise, id))!.body, mine);
        expect(mine['name'], 'Synthetic row renamed');
        expect((await a.synced()).sent, 1);
        await b.synced();
        expect((await b.row('exercises', id))!['deleted'], 0);
        await agree(a, b);
      },
    );

    test('a split changed elsewhere comes back with its items as a new local '
        'edit', () async {
      final server = await serve();
      final a = await phone(server);
      final b = await phone(server);
      final curl = await seedCatalogExercise(
        a.store,
        bundle,
        SyntheticVariant.curl,
      );
      final day = await catalogDay(a.store, 'Synthetic pull day', curl);
      await a.synced();
      await b.synced();
      // An earlier edit here loses to a later one elsewhere.
      await later();
      final onA = LocalRef(a.store.profileId, RecordKind.trainingDay, day);
      await rawEdit(a.store, onA, LocalActionKind.planEdit, [
        (onA, {'name': 'Synthetic day renamed'}, false),
      ]);
      final mine = (await a.built(SyncLocalKind.trainingDay, day))!.body;
      await later();
      final onB = LocalRef(b.store.profileId, RecordKind.trainingDay, day);
      await rawEdit(b.store, onB, LocalActionKind.planEdit, [
        (onB, {'name': 'Synthetic day elsewhere', 'is_active': 0}, false),
      ]);
      await b.synced();
      final lost = await a.synced();
      expect(lost.superseded, 1);
      expect((await a.row('day_templates', day))!['is_active'], 0);

      await later();
      expect(
        await a.engine.restoreMyVersion(SyncCollection.splits, day),
        SyncRecordActionOutcome.done,
      );
      final restored = (await a.row('day_templates', day))!;
      expect(
        [restored['name'], restored['is_active']],
        ['Synthetic day renamed', 1],
      );
      expect((await a.built(SyncLocalKind.trainingDay, day))!.body, mine);
      expect((mine['items']! as List), hasLength(1));
      expect((await a.synced()).sent, 1);
      await b.synced();
      expect(
        (await b.row('day_templates', day))!['name'],
        'Synthetic day renamed',
      );
      await agree(a, b);
    });

    test(
      'E-A18 a workout comes back with its sets as a new local edit',
      () async {
        final server = await serve();
        final a = await phone(server);
        final b = await phone(server);
        final row = await seedCustomExercise(a.store, bundle, 'Synthetic row');
        final id = newId();
        await finishWorkout(a.store, id, '2026-05-07', row.selection);
        await a.synced();
        await b.synced();
        final mine = (await a.built(SyncLocalKind.workout, id))!.body;
        await later();
        await SessionRepository.local(b.store).deleteSession(
          id,
          observedRevision: (await b.row('sessions', id))!['revision'] as int,
        );
        await later();
        await rawEdit(
          a.store,
          LocalRef(a.store.profileId, RecordKind.workout, id),
          LocalActionKind.workoutEdit,
          [
            (
              LocalRef(a.store.profileId, RecordKind.workout, id),
              {'notes': 'Synthetic note'},
              false,
            ),
          ],
        );
        await b.synced();
        final lost = await a.synced();
        expect(lost.superseded, 1);
        expect((await a.row('sessions', id))!['deleted'], 1);

        await later();
        expect(
          await a.engine.restoreMyVersion(SyncCollection.workouts, id),
          SyncRecordActionOutcome.done,
        );
        expect((await a.row('sessions', id))!['deleted'], 0);
        expect((await a.row('sessions', id))!['notes'], 'Synthetic note');
        expect((await a.built(SyncLocalKind.workout, id))!.body, {
          ...mine,
          'notes': 'Synthetic note',
        });
        expect((await a.synced()).sent, 1);
        await b.synced();
        await agree(a, b);
      },
    );
  });
}
