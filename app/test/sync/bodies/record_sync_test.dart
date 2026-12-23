import 'dart:convert';

import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/day_template_repository.dart';
import 'package:alkion/data/exercise_repository.dart' show projectionFields;
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/domain/local_action.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/sync/bodies/record_body_support.dart';
import 'package:alkion/sync/engine/clashes.dart';
import 'package:alkion/sync/engine/sync_api.dart';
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
    final earlier = await store.readTransaction(
      (tx) => tx.localState(LocalStateKind.draft, WorkoutRepository.activeKey),
    );
    await commitWorkflowState(
      store,
      PreparedWorkflowState(
        store,
        {'draftId': draftId, 'sessionId': ?session, 'blocks': const []},
        {'draftId': draftId, 'restStart': null, 'restTotal': 0},
        earlier?['revision'] as int? ?? 0,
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

  group('Use mine for a whole record', () {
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
          await a.useMine(SyncCollection.exercises, id),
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
        await a.useMine(SyncCollection.splits, day),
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
          await a.useMine(SyncCollection.workouts, id),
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

  group('Use mine and Keep', () {
    /// The rows a record's clashes list: `kind id` with both sides, a load
    /// for a set, `Removed` for a side that has none.
    Future<List<String>> listed(
      Phone p,
      SyncCollection collection,
      String id,
    ) async {
      String side(SyncRowContent c) => c.deleted
          ? 'Removed'
          : c.fields['catalog_set_bytes'] == null
          ? '${c.fields['name'] ?? c.fields['label'] ?? c.fields['target_working_sets']}'
          : loadIn(c.fields['catalog_set_bytes']);
      return [
        for (final clash
            in (await p.clashesOf(collection, id))?.rows ?? const <SyncClash>[])
          '${clash.row.kind} ${clash.row.id}: ${side(clash.now)} / '
              '${side(clash.yours)}',
      ];
    }

    /// Two phones on one server with a workout of six sets logged on the
    /// first and received by the second.
    /// [reversed] numbers their row IDs against their order.
    Future<(Phone, Phone, String)> workout({
      SyncPolicy policy = SyncPolicy.merge,
      bool reversed = false,
    }) async {
      final server = await serve(policy: policy);
      final a = await phone(server);
      final row = await seedCustomExercise(a.store, bundle, 'Synthetic row');
      final id = newId();
      await finishWorkout(
        a.store,
        id,
        '2026-05-07',
        row.selection,
        loads: ['60', '61', '62', '63', '64', '65'],
        setIds: reversed ? [for (var i = 5; i >= 0; i--) '$id-set-$i'] : null,
      );
      await a.synced();
      final b = await phone(server);
      await b.synced();
      await later();
      return (a, b, id);
    }

    const wo = SyncCollection.workouts;

    test('A1 of a workout received by sync only the set both phones changed '
        'is listed and written back; every other set stays, none is '
        'deleted', () async {
      final (a, b, id) = await workout();
      await relift(b.store, id, 1, '81');
      await later();
      await relift(a.store, id, 1, '91');
      await relift(a.store, id, 3, '93');
      await a.synced();
      expect((await b.synced()).superseded, 1);

      expect(await setLoads(b.store, id), ['60', '91', '62', '93', '64', '65']);
      expect(await listed(b, wo, id), ['workoutSet $id-set-1: 91 / 81']);
      final clash = (await b.clashesOf(wo, id))!.rows.single;
      expect(clash.place.number, 2);
      expect(clash.place.exercises.values, ['Synthetic row']);
      expect(clash.changed, {'catalog_set_bytes'});
      // The evidence reads without the store.
      final evidence = CatalogSetEvidence.fromJson(
        Map<String, dynamic>.from(
          clash.yours.fields['catalog_set_bytes']! as Map,
        ),
      );
      expect(evidence.metrics['reported_load']!.raw, '81');

      final before = {
        for (final row in await b.rows('sets')) row['id']: row['revision'],
      };
      await later();
      expect(await b.useMine(wo, id), SyncRecordActionOutcome.done);
      expect(await setLoads(b.store, id), ['60', '81', '62', '93', '64', '65']);
      expect(
        {for (final row in await b.rows('sets')) row['id']: row['revision']},
        {...before, '$id-set-1': (before['$id-set-1'] as int) + 1},
        reason: 'only the clashing set is written',
      );
      expect(await listed(b, wo, id), isEmpty);
      expect((await b.synced()).applied, 1);
      await a.synced();
      expect(await setLoads(a.store, id), ['60', '81', '62', '93', '64', '65']);
      expect(await listed(a, wo, id), isEmpty);
      await agree(a, b);
    });

    test('A2 a set of a workout logged here that the other phone corrected '
        'earlier keeps the correction', () async {
      final (a, b, id) = await workout();
      await relift(b.store, id, 5, '75');
      await b.synced();
      await a.synced();
      await later();
      await relift(a.store, id, 1, '81');
      await later();
      await relift(b.store, id, 1, '91');
      await relift(b.store, id, 3, '93');
      await b.synced();
      expect((await a.synced()).superseded, 1);
      expect(await listed(a, wo, id), ['workoutSet $id-set-1: 91 / 81']);

      await later();
      expect(await a.useMine(wo, id), SyncRecordActionOutcome.done);
      expect(await setLoads(a.store, id), ['60', '81', '62', '93', '64', '75']);
      await a.synced();
      await b.synced();
      expect(await setLoads(b.store, id), ['60', '81', '62', '93', '64', '75']);
      await agree(a, b);
    });

    test('A3 different sets changed on each phone and merged: nothing is '
        'listed, also after the other phone corrects the set changed '
        'here', () async {
      final (a, b, id) = await workout();
      await relift(a.store, id, 1, '81');
      await relift(b.store, id, 3, '93');
      await b.synced();
      expect((await a.synced()).merged, 1);
      expect(await setLoads(a.store, id), ['60', '81', '62', '93', '64', '65']);
      expect(await listed(a, wo, id), isEmpty);
      expect(
        await a.engine.useMine(wo, id, null),
        SyncRecordActionOutcome.nothingToUse,
      );
      expect(
        await a.engine.keepCurrent(wo, id, null),
        SyncRecordActionOutcome.nothingToUse,
      );

      await b.synced();
      await later();
      await relift(b.store, id, 1, '91');
      await b.synced();
      expect((await a.synced()).downloaded, 1);
      expect(await setLoads(a.store, id), ['60', '91', '62', '93', '64', '65']);
      expect(await listed(a, wo, id), isEmpty);
      expect(await listed(b, wo, id), isEmpty);
    });

    test('A3 a set changed here and the notes changed elsewhere: the '
        'workout\'s own row, which a set edit writes again unchanged, lost '
        'nothing', () async {
      final (a, b, id) = await workout();
      await relift(a.store, id, 1, '81');
      final onB = LocalRef(b.store.profileId, RecordKind.workout, id);
      await rawEdit(b.store, onB, LocalActionKind.workoutEdit, [
        (onB, {'notes': 'Synthetic note'}, false),
      ]);
      await b.synced();
      expect((await a.synced()).merged, 1);
      expect((await a.row('sessions', id))!['notes'], 'Synthetic note');
      expect(await listed(a, wo, id), isEmpty);
    });

    /// [a] changed set 1 to 81 and the other phone set 3 to 93; what the
    /// server answers to [a] holds both.
    Future<(Phone, Phone, String)> bothChanged() async {
      final (a, b, id) = await workout();
      await relift(a.store, id, 1, '81');
      await relift(b.store, id, 3, '93');
      await b.synced();
      return (a, b, id);
    }

    /// The other phone takes [a]'s 81 and corrects it to 91.
    Future<void> corrects(Phone b, String id) async {
      await b.synced();
      expect((await setLoads(b.store, id))[1], '81');
      await later();
      await relift(b.store, id, 1, '91');
      await b.synced();
    }

    test('A3 a set the server held is not lost when the other phone corrects '
        'it, although the answer was lost and another set was changed '
        'meanwhile', () async {
      final (a, b, id) = await bothChanged();
      a.api.after = (call) async {
        if (call == 'push') {
          throw const SyncApiFailure(SyncApiFailureKind.unreachable);
        }
      };
      expect((await a.sync()).outcome, SyncCycleOutcome.unreachable);
      a.api.after = null;
      await relift(a.store, id, 5, '85');
      await corrects(b, id);
      await a.synced();
      await a.synced();
      expect(await setLoads(a.store, id), ['60', '91', '62', '93', '64', '85']);
      expect(await listed(a, wo, id), isEmpty);
    });

    test('A3 nor when the same value was saved again before the answer '
        'arrived', () async {
      final (a, b, id) = await bothChanged();
      a.api.after = (call) async {
        if (call == 'push') {
          throw const SyncApiFailure(SyncApiFailureKind.unreachable);
        }
      };
      expect((await a.sync()).outcome, SyncCycleOutcome.unreachable);
      a.api.after = null;
      final sent = (await a.row('sets', '$id-set-1'))!['revision'] as int;
      await relift(a.store, id, 5, '85');
      await refinish(a.store, id);
      expect((await a.row('sets', '$id-set-1'))!['revision'], sent + 1);
      await corrects(b, id);
      await a.synced();
      await a.synced();
      expect((await setLoads(a.store, id))[1], '91');
      expect(await listed(a, wo, id), isEmpty);
    });

    test('A3 a really different value saved before the answer arrived is '
        'still listed', () async {
      final (a, b, id) = await bothChanged();
      a.api.after = (call) async {
        if (call == 'push') {
          throw const SyncApiFailure(SyncApiFailureKind.unreachable);
        }
      };
      expect((await a.sync()).outcome, SyncCycleOutcome.unreachable);
      a.api.after = null;
      await relift(a.store, id, 1, '83');
      await refinish(a.store, id);
      await corrects(b, id);
      await a.synced();
      await a.synced();
      expect(await listed(a, wo, id), ['workoutSet $id-set-1: 91 / 83']);
    });

    test('A3 nor when the workout was open in an editor as the answer '
        'arrived', () async {
      final (a, b, id) = await bothChanged();
      a.busy = (_) => true;
      expect((await a.synced()).keptAside, 1);
      expect(await setLoads(a.store, id), ['60', '81', '62', '63', '64', '65']);
      await corrects(b, id);
      await a.synced();
      a.busy = null;
      await a.synced();
      expect(await setLoads(a.store, id), ['60', '91', '62', '93', '64', '65']);
      expect(await listed(a, wo, id), isEmpty);
    });

    test('A3 nor when it was resumed as a workout in progress', () async {
      final (a, b, id) = await bothChanged();
      final draft = newId();
      await startDraft(a.store, draft, session: id);
      expect((await a.synced()).keptAside, 1);
      await corrects(b, id);
      // Still in progress as the correction arrives.
      await a.synced();
      await a.store.writeTransaction((tx) async {
        final row = (await tx.getOptional(
          "SELECT state_key,revision FROM local_state WHERE state_kind='draft' AND status='active'",
        ))!;
        await tx.retireLocalState(
          LocalStateKind.draft,
          row['state_key'] as String,
          expectedRevision: row['revision'] as int,
        );
      });
      await a.synced();
      expect(await setLoads(a.store, id), ['60', '91', '62', '93', '64', '65']);
      expect(await listed(a, wo, id), isEmpty);
    });

    test('A3 a set the waiting answer did replace is still listed, whether '
        'the workout was open or changed meanwhile', () async {
      for (final open in [true, false]) {
        final (a, b, id) = await workout();
        await relift(a.store, id, 1, '81');
        await relift(a.store, id, 4, '84');
        await later();
        await relift(b.store, id, 4, '94');
        await b.synced();
        if (open) {
          a.busy = (_) => true;
          await a.synced();
          a.busy = null;
          await corrects(b, id);
        } else {
          a.afterCall = (call) async {
            if (call != 'push') return;
            a.afterCall = null;
            await relift(a.store, id, 5, '85');
            await corrects(b, id);
            await relift(b.store, id, 4, '95');
            await b.synced();
          };
          await a.synced();
        }
        await a.synced();
        expect((await setLoads(a.store, id)).take(5), [
          '60',
          '91',
          '62',
          '63',
          open ? '94' : '95',
        ]);
        expect(await listed(a, wo, id), [
          'workoutSet $id-set-4: ${open ? 94 : 95} / 84',
        ]);
      }
    });

    test('A3 an item the server held is not lost when the answer had to wait '
        'for an exercise this phone did not have yet', () async {
      final server = await serve();
      final a = await phone(server);
      final curl = await seedCatalogExercise(
        a.store,
        bundle,
        SyntheticVariant.curl,
      );
      final day = await catalogDay(a.store, 'Synthetic pull day', curl);
      final item = (await a.rows('day_template_items')).single['id'] as String;
      Future<void> plan(Phone p, int sets) => saveDay(
        p.store,
        day,
        items: {
          item: {'target_working_sets': sets},
        },
      );
      await a.synced();
      final b = await phone(server);
      await b.synced();
      await later();
      final press = await seedCatalogExercise(
        b.store,
        bundle,
        SyntheticVariant.standingPress,
      );
      final other = (await b.rows(
        'day_template_items',
      )).singleWhere((row) => row['id'] == item);
      final from = await catalogDay(b.store, 'Synthetic press day', press);
      final pressed = (await b.rows(
        'day_template_items',
      )).singleWhere((row) => row['day_template_id'] == from);
      await saveDay(
        b.store,
        day,
        items: {
          newId(): {
            ...projectionFields(pressed),
            'day_template_id': other['day_template_id'],
            'position': 2,
          },
        },
      );
      await b.synced();
      await plan(a, 5);
      a.api.before = (call) async {
        if (call == 'feed') {
          throw const SyncApiFailure(SyncApiFailureKind.unreachable);
        }
      };
      expect((await a.sync()).outcome, SyncCycleOutcome.unreachable);
      expect(await marks(a), ['keptAside splits/$day missingDependency']);
      await b.synced();
      await later();
      await plan(b, 6);
      await b.synced();
      a.api.before = null;
      await a.synced();
      expect(
        (await a.row('day_template_items', item))!['target_working_sets'],
        6,
      );
      expect(await listed(a, SyncCollection.splits, day), isEmpty);
    });

    test('A3 the same number written another way is no difference; a text '
        'is', () async {
      final (a, b, id) = await workout();
      await relift(a.store, id, 1, '81');
      await relift(a.store, id, 2, '82');
      await later();
      await relift(b.store, id, 1, '81.0');
      await relift(b.store, id, 2, '82.00');
      await b.synced();
      expect((await a.synced()).superseded, 1);
      expect(await setLoads(a.store, id), [
        '60',
        '81.0',
        '82.00',
        '63',
        '64',
        '65',
      ]);
      expect(await listed(a, wo, id), isEmpty);

      Future<void> note(Phone p, String text) => rawEdit(
        p.store,
        LocalRef(p.store.profileId, RecordKind.workout, id),
        LocalActionKind.workoutEdit,
        [
          (
            LocalRef(p.store.profileId, RecordKind.workout, id),
            {'notes': text},
            false,
          ),
        ],
      );
      await b.synced();
      await later();
      await note(a, '81');
      await later();
      await note(b, '81.0');
      await b.synced();
      await a.synced();
      expect((await a.clashesOf(wo, id))!.rows.single.changed, {'notes'});
    });

    test('A3 the same correction made on both phones lists nothing', () async {
      final (a, b, id) = await workout();
      await relift(a.store, id, 1, '81');
      await later();
      await relift(b.store, id, 1, '81');
      await relift(b.store, id, 2, '92');
      await b.synced();
      expect((await a.synced()).superseded, 1);
      expect(await setLoads(a.store, id), ['60', '81', '92', '63', '64', '65']);
      expect(await listed(a, wo, id), isEmpty);
    });

    test('A3 a value changed and changed back before the sync lost '
        'nothing', () async {
      final (a, b, id) = await workout();
      await relift(a.store, id, 1, '81');
      await relift(a.store, id, 1, '61');
      await relift(a.store, id, 2, '82');
      await later();
      await relift(b.store, id, 1, '91');
      await b.synced();
      expect((await a.synced()).merged, 1);
      expect(await setLoads(a.store, id), ['60', '91', '82', '63', '64', '65']);
      expect(await listed(a, wo, id), isEmpty);
    });

    test('A4 a day: the item both changed and the weekday come back, the '
        'item added elsewhere stays, and an item a save only wrote again is '
        'not listed', () async {
      final server = await serve();
      final a = await phone(server);
      final curl = await seedCatalogExercise(
        a.store,
        bundle,
        SyntheticVariant.curl,
      );
      final day = await catalogDay(a.store, 'Synthetic pull day', curl);
      final first = (await a.rows('day_template_items')).single;
      final second = newId();
      await saveDay(
        a.store,
        day,
        items: {
          second: {...projectionFields(first), 'position': 2},
        },
      );
      await a.synced();
      final b = await phone(server);
      await b.synced();
      await later();
      final changed = first['id'] as String;
      // Saving the day here writes every item again.
      await saveDay(
        a.store,
        day,
        day: {'scheduled_weekday': 3},
        items: {
          changed: {'target_working_sets': 5},
        },
      );
      await later();
      final added = newId();
      await saveDay(
        b.store,
        day,
        day: {'scheduled_weekday': 4},
        items: {
          changed: {'target_working_sets': 6},
          second: {'target_working_sets': 7},
          added: {
            ...projectionFields((await b.rows('day_template_items')).first),
            'position': 3,
          },
        },
      );
      await b.synced();
      expect((await a.synced()).superseded, 1);
      const splits = SyncCollection.splits;
      final clashes = (await a.clashesOf(splits, day))!.rows;
      expect(
        [
          for (final c in clashes)
            '${c.row.kind} ${c.row.id} ${c.changed.join(',')}',
        ],
        [
          'trainingDay $day scheduled_weekday',
          'trainingSlot $changed target_working_sets',
        ],
      );
      expect(clashes.last.place.exercises.keys, [curl.exercise.id]);

      await later();
      expect(await a.useMine(splits, day), SyncRecordActionOutcome.done);
      final items = {
        for (final row in await a.rows('day_template_items'))
          row['id']: [row['deleted'], row['target_working_sets']],
      };
      expect(items, {
        changed: [0, 5],
        second: [0, 7],
        added: [0, first['target_working_sets']],
      });
      expect((await a.row('day_templates', day))!['scheduled_weekday'], 3);
      await a.synced();
      await b.synced();
      await agree(a, b);
      expect(await listed(a, splits, day), isEmpty);
      expect(await listed(b, splits, day), isEmpty);
    });

    test('A3 a catalog exercise each phone took on its own before the first '
        'sync, and a setup each wrote again, lists nothing: names the store '
        'gives its rows and revisions are no value of the user\'s', () async {
      final server = await serve();
      final a = await phone(server);
      final b = await phone(server);
      for (final p in [a, b]) {
        await seedCatalogExercise(p.store, bundle, SyntheticVariant.curl);
        await later();
      }
      // One phone has renamed the setup and back: its revisions carry other
      // numbers.
      final repo = CatalogExecutionRepository.local(b.store);
      for (final label in ['Other', '']) {
        final live = await seedCatalogExercise(
          b.store,
          bundle,
          SyntheticVariant.curl,
        );
        await repo.commitContextPrepared(
          repo.prepareRenameContext(live.selection, label),
        );
      }
      await b.synced();
      final met = await a.synced();
      expect([met.superseded, met.downloaded], [1, 1]);
      expect(await a.engine.clashes(), isEmpty);
      expect(await b.engine.clashes(), isEmpty);
    });

    test('A4 a custom exercise: the setup both renamed comes back, the setup '
        'that only came by sync stays', () async {
      final server = await serve();
      final a = await phone(server);
      final row = await seedCustomExercise(a.store, bundle, 'Synthetic row');
      final id = row.exercise.id;
      await a.synced();
      final b = await phone(server);
      await b.synced();
      await later();
      Future<String> setupOf(Phone p) async =>
          (await p.rows('exercise_tracking_contexts')).single['id'] as String;
      final setup = await setupOf(b);
      Future<void> rename(Phone p, String label, {String? name}) async {
        final owner = LocalRef(p.store.profileId, RecordKind.exercise, id);
        await rawEdit(p.store, owner, LocalActionKind.definitionEdit, [
          (
            LocalRef(
              p.store.profileId,
              RecordKind.trackingContext,
              await setupOf(p),
            ),
            {'label': label},
            false,
          ),
          (owner, {'name': ?name}, false),
        ]);
      }

      await rename(b, 'Setup here');
      await later();
      await rename(a, 'Setup elsewhere', name: 'Synthetic row renamed');
      await a.synced();
      expect((await b.synced()).superseded, 1);
      const ex = SyncCollection.exercises;
      expect(await listed(b, ex, id), [
        'trackingContext $setup: Setup elsewhere / Setup here',
      ]);
      await later();
      expect(await b.useMine(ex, id), SyncRecordActionOutcome.done);
      expect(
        (await b.row('exercise_tracking_contexts', setup))!['label'],
        'Setup here',
      );
      expect(
        [
          for (final key in ['name', 'deleted'])
            (await b.row('exercises', id))![key],
        ],
        ['Synthetic row renamed', 0],
      );
      await b.synced();
      await a.synced();
      await agree(a, b);
    });

    test('A5 a set removed elsewhere that was changed here is listed as '
        'removed now, and comes back', () async {
      final (a, b, id) = await workout();
      await dropSet(b.store, id, 1);
      await later();
      await relift(a.store, id, 1, '81');
      await b.synced();
      expect((await a.synced()).sent, 1);
      expect(await setLoads(a.store, id), ['60', '-', '62', '63', '64', '65']);
      expect(await listed(a, wo, id), ['workoutSet $id-set-1: Removed / 81']);
      expect((await a.clashesOf(wo, id))!.rows.single.place.number, 2);
      await later();
      expect(await a.useMine(wo, id), SyncRecordActionOutcome.done);
      expect(await setLoads(a.store, id), ['60', '81', '62', '63', '64', '65']);
      await a.synced();
      await b.synced();
      expect(await setLoads(b.store, id), ['60', '81', '62', '63', '64', '65']);
      await agree(a, b);
    });

    test('A5 A10 a set removed here that was changed elsewhere, after Use the '
        'server\'s version over a refused change, is listed as removed on '
        'this side, and is removed again', () async {
      final (a, b, id) = await workout();
      await relift(b.store, id, 1, '91');
      await b.synced();
      await later();
      await dropSet(a.store, id, 1);
      a.api.reject[id] = {'reason': 'not_allowed'};
      expect((await a.synced()).rejected, 1);
      expect(await listed(a, wo, id), isEmpty);
      expect(
        await a.engine.useServerVersion(wo, id),
        SyncRecordActionOutcome.done,
      );
      expect(await listed(a, wo, id), ['workoutSet $id-set-1: 91 / Removed']);
      a.api.reject.clear();
      await later();
      expect(await a.useMine(wo, id), SyncRecordActionOutcome.done);
      expect(await setLoads(a.store, id), ['60', '-', '62', '63', '64', '65']);
      await a.synced();
      await b.synced();
      expect(await setLoads(b.store, id), ['60', '-', '62', '63', '64', '65']);
      await agree(a, b);
    });

    test('A10 after the server went back to an older state only the set both '
        'phones changed is listed at the first connection, and comes '
        'back', () async {
      final (a, b, id) = await workout();
      a.server.reset();
      await relift(b.store, id, 1, '81');
      await later();
      await relift(a.store, id, 1, '91');
      await relift(a.store, id, 3, '93');
      await a.synced();
      final met = await b.synced();
      expect([met.firstConnection, met.superseded], [true, 1]);
      expect(await setLoads(b.store, id), ['60', '91', '62', '93', '64', '65']);
      expect(await listed(b, wo, id), ['workoutSet $id-set-1: 91 / 81']);
      expect(await listed(a, wo, id), isEmpty);
      await later();
      expect(await b.useMine(wo, id), SyncRecordActionOutcome.done);
      await b.synced();
      await a.synced();
      expect(await setLoads(a.store, id), ['60', '81', '62', '93', '64', '65']);
      await agree(a, b);
    });

    test('A5 sets removed elsewhere that were changed here each keep the '
        'number they had, and a live one has the number on the '
        'screen', () async {
      final (a, b, id) = await workout();
      await dropSet(b.store, id, 1);
      await dropSet(b.store, id, 2);
      await dropSet(b.store, id, 4);
      await relift(b.store, id, 0, '70');
      await later();
      for (final (index, load) in [(1, '81'), (2, '82'), (4, '84')]) {
        await relift(a.store, id, index, load);
      }
      await b.synced();
      await later();
      await relift(b.store, id, 0, '71');
      await relift(b.store, id, 5, '75');
      await later();
      await b.synced();
      await a.synced();
      expect(
        {
          for (final row in (await a.clashesOf(wo, id))!.rows)
            row.row.id: row.place.number,
        },
        {'$id-set-1': 2, '$id-set-2': 3, '$id-set-4': 5},
      );
    });

    test(
      'A5 sets the other phone removed by resuming and finishing again, '
      'which numbers the others anew, keep the number they had here',
      () async {
        for (final reversed in [false, true]) {
          for (final gone in [
            [1],
            [0, 1],
            [1, 3],
          ]) {
            final (a, b, id) = await workout(reversed: reversed);
            String set(int place) => '$id-set-${reversed ? 5 - place : place}';
            await refinish(
              b.store,
              id,
              dropped: {for (final i in gone) set(i)},
            );
            expect(
              (await b.row('sets', set(2)))!['set_number'],
              3 - gone.where((i) => i < 2).length,
            );
            await b.synced();
            await later();
            for (final i in gone) {
              await relift(a.store, id, reversed ? 5 - i : i, '7$i');
            }
            await a.synced();
            final clashes = (await a.clashesOf(wo, id))!.rows;
            expect(
              {for (final row in clashes) row.row.id: row.place.number},
              {for (final i in gone) set(i): i + 1},
              reason: 'reversed $reversed, removed $gone',
            );
          }
        }
      },
    );

    test('A10 after both phones met with the same content, a value this phone '
        'had before and set again is listed when it is replaced', () async {
      final (a, b, id) = await workout();
      await relift(b.store, id, 1, '91');
      await b.synced();
      await a.synced();
      a.server.reset();
      await b.synced();
      final met = await a.synced();
      expect([met.firstConnection, met.downloaded], [true, 0]);
      expect(await listed(a, wo, id), isEmpty);
      await later();
      await relift(a.store, id, 1, '61');
      await later();
      await relift(b.store, id, 1, '71');
      await b.synced();
      await a.synced();
      expect((await setLoads(a.store, id))[1], '71');
      expect(await listed(a, wo, id), ['workoutSet $id-set-1: 71 / 61']);
    });

    test('A8 a set changed here in the moment of the answer: nothing is '
        'written and the answer says so', () async {
      final (a, b, id) = await workout();
      await relift(a.store, id, 1, '81');
      await relift(a.store, id, 2, '82');
      await later();
      await relift(b.store, id, 1, '91');
      await relift(b.store, id, 2, '92');
      await b.synced();
      a.faults = FaultPlan();
      a.restart();
      await a.synced();
      final shown = await a.clashesOf(wo, id);
      expect(shown!.rows, hasLength(2));
      a.faults!.afterRead = () => relift(a.store, id, 1, '99');
      expect(
        await a.engine.useMine(wo, id, shown),
        SyncRecordActionOutcome.changedSinceShown,
      );
      expect(await setLoads(a.store, id), ['60', '99', '92', '63', '64', '65']);
    });

    test('A6 a workout deleted elsewhere while a set was changed here comes '
        'back whole, with what sync had brought', () async {
      final (a, b, id) = await workout();
      await relift(a.store, id, 3, '93');
      await a.synced();
      await b.synced();
      await later();
      await SessionRepository.local(a.store).deleteSession(
        id,
        observedRevision: (await a.row('sessions', id))!['revision'] as int,
      );
      await later();
      await relift(b.store, id, 1, '81');
      await a.synced();
      expect((await b.synced()).superseded, 1);
      expect((await b.row('sessions', id))!['deleted'], 1);
      final shown = (await b.clashesOf(wo, id))!;
      expect(shown.recordRemoved, isTrue);

      await later();
      expect(await b.useMine(wo, id), SyncRecordActionOutcome.done);
      expect((await b.row('sessions', id))!['deleted'], 0);
      expect(await setLoads(b.store, id), ['60', '81', '62', '93', '64', '65']);
      expect((await b.synced()).applied, 1);
      expect(b.api.pushes.last.single['kind'], 'restore');
      await a.synced();
      expect(await setLoads(a.store, id), ['60', '81', '62', '93', '64', '65']);
      await agree(a, b);
    });

    test('A6 a workout deleted elsewhere and not changed here is no '
        'loss', () async {
      final (a, b, id) = await workout();
      await SessionRepository.local(b.store).deleteSession(
        id,
        observedRevision: (await b.row('sessions', id))!['revision'] as int,
      );
      await b.synced();
      expect((await a.synced()).downloaded, 1);
      expect((await a.row('sessions', id))!['deleted'], 1);
      expect(await listed(a, wo, id), isEmpty);
    });

    test('A7 Keep ends the matter without writing or sending; a later clash '
        'is listed again', () async {
      final (a, b, id) = await workout();
      await relift(a.store, id, 1, '81');
      await later();
      await relift(b.store, id, 1, '91');
      await b.synced();
      await a.synced();
      final writes = (await a.rows('record_revisions')).length;
      expect(await a.keepCurrent(wo, id), SyncRecordActionOutcome.done);
      expect(await listed(a, wo, id), isEmpty);
      a.restart();
      expect(await listed(a, wo, id), isEmpty);
      final full = await a.synced(fullCheck: true);
      expect([full.sent, full.fullCheck, a.api.pushes], [0, true, isEmpty]);
      expect(await a.rows('record_revisions'), hasLength(writes));
      expect(await listed(a, wo, id), isEmpty);
      // Another set changed here: the answer to that keeps the choice.
      await later();
      await relift(a.store, id, 2, '82');
      expect((await a.synced()).applied, 1);
      expect(await listed(a, wo, id), isEmpty);
      await b.synced();

      await later();
      await relift(a.store, id, 1, '84');
      await later();
      await relift(b.store, id, 1, '94');
      await b.synced();
      await a.synced();
      expect(await listed(a, wo, id), ['workoutSet $id-set-1: 94 / 84']);
    });

    test('A9 an interrupted Use mine leaves the workout as it was', () async {
      final (a, b, id) = await workout();
      await relift(a.store, id, 1, '81');
      await relift(a.store, id, 2, '82');
      await later();
      await relift(b.store, id, 1, '91');
      await relift(b.store, id, 2, '92');
      await b.synced();
      await a.synced();
      final shown = (await a.clashesOf(wo, id))!;
      expect(shown.rows, hasLength(2));
      final writes = (await a.rows('record_revisions')).length;
      // The write of the second set fails, after the first was written.
      await a.store.writeTransaction(
        (tx) => tx.execute(
          'CREATE TEMP TRIGGER synthetic_fault BEFORE INSERT ON main.record_revisions '
          "WHEN NEW.record_id='$id-set-2' "
          "BEGIN SELECT RAISE(ABORT,'synthetic_fault'); END",
        ),
      );
      expect(
        await a.engine.useMine(wo, id, shown),
        SyncRecordActionOutcome.failed,
      );
      expect(await setLoads(a.store, id), ['60', '91', '92', '63', '64', '65']);
      expect(await a.rows('record_revisions'), hasLength(writes));
      // The store has reopened, without the fault.
      expect(
        await a.engine.useMine(wo, id, shown),
        SyncRecordActionOutcome.done,
      );
      expect(await setLoads(a.store, id), ['60', '81', '82', '63', '64', '65']);
    });

    test('A9 with a server that stores whatever arrives last the phones '
        'agree after Use mine', () async {
      final (a, b, id) = await workout(policy: SyncPolicy.lastArrival);
      await relift(a.store, id, 1, '81');
      await relift(b.store, id, 1, '91');
      await b.synced();
      a.api.reject[id] = {'reason': 'not_allowed'};
      await a.synced();
      a.api.reject.clear();
      await a.engine.useServerVersion(wo, id);
      expect(await listed(a, wo, id), ['workoutSet $id-set-1: 91 / 81']);
      expect(await a.useMine(wo, id), SyncRecordActionOutcome.done);
      await a.synced();
      await b.synced();
      expect(await setLoads(b.store, id), ['60', '81', '62', '63', '64', '65']);
      expect(await listed(b, wo, id), isEmpty);
      await agree(a, b);
    });

    test('D3 a record deleted on both phones lists nothing', () async {
      final (a, b, id) = await workout();
      await relift(a.store, id, 1, '81');
      for (final p in [a, b]) {
        if (p == b) await relift(b.store, id, 1, '91');
        await SessionRepository.local(p.store).deleteSession(
          id,
          observedRevision: (await p.row('sessions', id))!['revision'] as int,
        );
        await later();
      }
      await b.synced();
      await a.synced();
      expect((await a.row('sessions', id))!['deleted'], 1);
      expect(await listed(a, wo, id), isEmpty);
    });
  });
}
