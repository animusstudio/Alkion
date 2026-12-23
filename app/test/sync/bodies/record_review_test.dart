import 'dart:convert';

import 'package:alkion/data/progress_repository.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/domain/local_action.dart';
import 'package:alkion/sync/bodies/all_formats.dart';
import 'package:alkion/sync/bodies/record_body_support.dart'
    show catalogExerciseWireId;
import 'package:alkion/sync/engine/body_format.dart';
import 'package:alkion/sync/engine/sync_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../tool/sync_reference/reference_server.dart';
import '../../support/sync_engine_fixtures.dart';
import '../../support/synthetic_catalog.dart';
import '../engine/engine_support.dart';
import 'measure_support.dart' show weigh, weighRow;
import 'record_support.dart';

// Sync engine plan C4, C5, after the stage review: the weekday mapping,
// template flags, IDs that belong to another record, a sequence that
// disagrees with the stored order, a received set whose evidence this phone
// cannot read, and the weigh-in values a body cannot carry. Two real
// profiles through the engine and the in-process reference server.
// Synthetic data only.

void main() {
  final phones = <Phone>[];
  final servers = <ReferenceServer>[];
  final bundle = syntheticCatalogBundle();

  Future<ReferenceServer> serve() async {
    final server = await ReferenceServer.start(policy: SyncPolicy.merge);
    servers.add(server);
    return server;
  }

  Future<Phone> phone(ReferenceServer server) async {
    final phone = await Phone.open(server, formats: syncBodyFormats);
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

  Future<Map<String, Object?>> serverBody(Phone p, String key) async =>
      (await p.serverRecords())[key]!.body;

  /// Every row of the tables a record format writes, verbatim.
  Future<Map<String, List<Map<String, dynamic>>>> tables(Phone p) async => {
    for (final table in const [
      'exercises',
      'exercise_tracking_contexts',
      'day_templates',
      'day_template_items',
      'sessions',
      'sets',
      'record_revisions',
    ])
      table: await p.store.getAll('SELECT * FROM $table ORDER BY rowid'),
  };

  test('restoring a version from before a superset takes the item out of it, '
      'also when that revision names no such column', () async {
    final a = await phone(await serve());
    final curl = await seedCatalogExercise(
      a.store,
      bundle,
      SyntheticVariant.curl,
    );
    final day = await catalogDay(a.store, 'Synthetic day', curl);
    final item =
        (await a.store.getAll('SELECT id FROM day_template_items')).single['id']
            as String;
    final dayRef = LocalRef(a.store.profileId, RecordKind.trainingDay, day);
    final itemRef = LocalRef(a.store.profileId, RecordKind.trainingSlot, item);
    await rawEdit(a.store, dayRef, LocalActionKind.planEdit, [
      (itemRef, {'superset_id': 'x', 'target_drops': 2}, false),
    ]);
    final changed = (await a.row('day_template_items', item))!;
    expect((changed['superset_id'], changed['target_drops']), ('x', 2));
    Future<Map<String, dynamic>> restoreFirst() async {
      final now = (await a.row('day_template_items', item))!;
      final restored = await a.formats
          .firstWhere((f) => f.localKind == SyncLocalKind.trainingDay)
          .returnRows(day, [
            SyncRowReturn(
              LocalRevision('trainingSlot', item, now['revision'] as int),
              1,
            ),
          ]);
      expect(restored, SyncReturnOutcome.done);
      return (await a.row('day_template_items', item))!;
    }

    final back = await restoreFirst();
    expect((back['superset_id'], back['target_drops']), (null, null));

    // A row that holds neither is restored without naming them.
    await rawEdit(a.store, dayRef, LocalActionKind.planEdit, [
      (itemRef, {'target_working_sets': 9}, false),
    ]);
    final again = await restoreFirst();
    expect(again['target_working_sets'], isNot(9));
    final payload = utf8.decode(
      (await a.store.getAll(
            "SELECT payload_bytes FROM record_revisions "
            "WHERE kind='trainingSlot' AND record_id=? AND revision=?",
            [item, again['revision']],
          )).single['payload_bytes']
          as List<int>,
    );
    expect(payload, isNot(contains('superset_id')));
    expect(payload, isNot(contains('target_drops')));
  });

  group('weekday', () {
    test('a stored Monday to Sunday travels as ISO 1 to 7 and comes back as '
        'stored; no weekday travels as null; a stored value outside 0..6 '
        'stays on the phone', () async {
      final server = await serve();
      final a = await phone(server);
      final curl = await seedCatalogExercise(
        a.store,
        bundle,
        SyntheticVariant.curl,
      );
      final monday = await catalogDay(a.store, 'Monday', curl, weekday: 0);
      final sunday = await catalogDay(a.store, 'Sunday', curl, weekday: 6);
      final none = await catalogDay(a.store, 'Any day', curl, weekday: null);
      final odd = await catalogDay(a.store, 'Odd day', curl, weekday: 3);
      await rawEdit(
        a.store,
        LocalRef(a.store.profileId, RecordKind.trainingDay, odd),
        LocalActionKind.planEdit,
        [
          (
            LocalRef(a.store.profileId, RecordKind.trainingDay, odd),
            {'scheduled_weekday': 7},
            false,
          ),
        ],
      );

      final sent = await a.synced();
      expect(sent.unsendable, 1);
      expect((await serverBody(a, 'splits/$monday'))['weekday'], 1);
      expect((await serverBody(a, 'splits/$sunday'))['weekday'], 7);
      expect((await serverBody(a, 'splits/$none'))['weekday'], isNull);
      expect((await a.serverRecords())['splits/$odd'], isNull);

      final b = await phone(server);
      expect((await b.synced()).keptAside, 0);
      Future<Object?> weekdayOn(Phone p, String id) async =>
          (await p.row('day_templates', id))!['scheduled_weekday'];
      expect(await weekdayOn(b, monday), 0);
      expect(await weekdayOn(b, sunday), 6);
      expect(await weekdayOn(b, none), isNull);
      expect(await b.row('day_templates', odd), isNull);
      for (final day in [monday, sunday, none]) {
        expect(
          (await b.built(SyncLocalKind.trainingDay, day))!.body,
          (await a.built(SyncLocalKind.trainingDay, day))!.body,
        );
      }
      expect(await b.drift(), isEmpty);
    });

    test('a body naming a weekday outside 1..7 is kept aside', () async {
      final server = await serve();
      final a = await phone(server);
      final curl = await seedCatalogExercise(
        a.store,
        bundle,
        SyntheticVariant.curl,
      );
      final day = await catalogDay(a.store, 'Synthetic day', curl);
      await a.synced();
      final body = await serverBody(a, 'splits/$day');
      final b = await phone(server);
      await b.synced();
      final before = await tables(b);
      await b.serverPut(SyncCollection.splits, day, {...body, 'weekday': 0});
      expect((await b.synced()).keptAside, 1);
      expect(await marks(b), ['keptAside splits/$day malformedBody']);
      expect(await tables(b), before);
    });
  });

  group('template flag', () {
    test('a body whose legacy sets is_template is kept aside and nothing is '
        'written; a stored flag other than 0 or 1 does not travel', () async {
      final server = await serve();
      final a = await phone(server);
      final curl = await seedCatalogExercise(
        a.store,
        bundle,
        SyntheticVariant.curl,
      );
      final day = await catalogDay(a.store, 'Synthetic day', curl);
      await a.synced();
      final exerciseWire = (await a.built(
        SyncLocalKind.exercise,
        curl.exercise.id,
      ))!.wireId;
      final exercise = await serverBody(a, 'exercises/$exerciseWire');
      final split = await serverBody(a, 'splits/$day');

      final b = await phone(server);
      await b.synced();
      final before = await tables(b);
      await b.serverPut(SyncCollection.exercises, exerciseWire, {
        ...exercise,
        'legacy': {'is_template': 1},
      });
      final item = (split['items']! as List).single as Map<String, Object?>;
      await b.serverPut(SyncCollection.splits, day, {
        ...split,
        'items': [
          {
            ...item,
            'legacy': {'is_template': 1},
          },
        ],
      });
      expect((await b.synced()).keptAside, 2);
      expect(await marks(b), [
        'keptAside exercises/$exerciseWire malformedBody',
        'keptAside splits/$day malformedBody',
      ]);
      expect(await tables(b), before);

      // A flag no template holds, on a row that still syncs: unsendable.
      await rawEdit(
        a.store,
        LocalRef(a.store.profileId, RecordKind.trainingDay, day),
        LocalActionKind.planEdit,
        [
          (
            LocalRef(a.store.profileId, RecordKind.trainingDay, day),
            {'is_template': 2},
            false,
          ),
        ],
      );
      expect((await a.synced()).unsendable, 1);
    });
  });

  group('IDs of another record', () {
    test('a set, an item or a context selection that belongs to another '
        'record is refused and nothing is written', () async {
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
      final first = newId(), second = newId();
      await finishWorkout(a.store, first, '2026-05-01', curl.selection);
      await finishWorkout(a.store, second, '2026-05-02', curl.selection);
      final dayOne = await catalogDay(a.store, 'Day one', curl);
      final dayTwo = await catalogDay(a.store, 'Day two', curl);
      await a.synced();
      final firstSet =
          ((await serverBody(a, 'workouts/$first'))['sets']! as List).single
              as Map<String, Object?>;
      final secondWorkout = await serverBody(a, 'workouts/$second');
      final secondSet =
          (secondWorkout['sets']! as List).single as Map<String, Object?>;
      final firstItem =
          ((await serverBody(a, 'splits/$dayOne'))['items']! as List).single
              as Map<String, Object?>;
      final dayTwoBody = await serverBody(a, 'splits/$dayTwo');
      final secondItem =
          (dayTwoBody['items']! as List).single as Map<String, Object?>;
      String wireOf(String id) => catalogExerciseWireId('alkion-exercises', id);
      final pressWire = wireOf(press.selection.variantId!);
      final curlBody = await serverBody(
        a,
        'exercises/${wireOf(curl.selection.variantId!)}',
      );
      final pressBody = await serverBody(a, 'exercises/$pressWire');

      final b = await phone(server);
      await b.synced();
      final before = await tables(b);
      await b.serverPut(SyncCollection.workouts, second, {
        ...secondWorkout,
        'sets': [
          {...secondSet, 'id': firstSet['id']},
        ],
      });
      await b.serverPut(SyncCollection.splits, dayTwo, {
        ...dayTwoBody,
        'items': [
          {...secondItem, 'id': firstItem['id']},
        ],
      });
      // The press's setup carries the curl's selection.
      final curlContext =
          (curlBody['contexts']! as List).single as Map<String, Object?>;
      final pressContext =
          (pressBody['contexts']! as List).single as Map<String, Object?>;
      final selection = {
        ...curlContext['selection']! as Map<String, Object?>,
        'contextId': pressContext['id'],
      };
      await b.serverPut(SyncCollection.exercises, pressWire, {
        ...pressBody,
        'contexts': [
          {...pressContext, 'selection': selection},
        ],
      });
      expect((await b.synced()).keptAside, 3);
      expect(await marks(b), [
        'keptAside exercises/$pressWire malformedBody',
        'keptAside splits/$dayTwo malformedBody',
        'keptAside workouts/$second malformedBody',
      ]);
      expect(await tables(b), before);
    });
  });

  group('sequence and stored order', () {
    test('a body whose sequence disagrees with the positions and set numbers '
        'applies, shows by them, and reads back in that order', () async {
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
      final day = await catalogDay(a.store, 'Synthetic day', curl);
      final id = newId();
      await finishWorkout(a.store, id, '2026-05-03', curl.selection);
      await a.synced();
      final split = await serverBody(a, 'splits/$day');
      final item = (split['items']! as List).single as Map<String, Object?>;
      final workout = await serverBody(a, 'workouts/$id');
      final set = (workout['sets']! as List).single as Map<String, Object?>;
      final pressDay = (await a.built(
        SyncLocalKind.trainingDay,
        await catalogDay(a.store, 'Press day', press),
      ))!.body;
      final pressItem = {
        ...(pressDay['items']! as List).single as Map<String, Object?>,
        'id': newId(),
        'position': (item['position']! as int) + 1,
      };
      final secondSet = {...set, 'id': newId(), 'set_number': 2};

      final b = await phone(server);
      await b.synced();
      // Listed second first: the sequence disagrees with the stored order.
      await b.serverPut(SyncCollection.splits, day, {
        ...split,
        'items': [pressItem, item],
      });
      await b.serverPut(SyncCollection.workouts, id, {
        ...workout,
        'sets': [secondSet, set],
      });
      final got = await b.synced();
      expect(got.keptAside, 0);
      expect(
        [
          for (final row in await b.store.getAll(
            'SELECT id FROM day_template_items WHERE day_template_id=? '
            'AND deleted=0 ORDER BY position,id',
            [day],
          ))
            row['id'],
        ],
        [item['id'], pressItem['id']],
      );
      expect(
        [
          for (final s in await SessionRepository.local(
            b.store,
          ).setsForSession(id))
            s.id,
        ],
        [set['id'], secondSet['id']],
      );
      final splitOnB = (await b.built(SyncLocalKind.trainingDay, day))!.body;
      expect(
        [for (final i in splitOnB['items']! as List) (i as Map)['id']],
        [item['id'], pressItem['id']],
      );
      final workoutOnB = (await b.built(SyncLocalKind.workout, id))!.body;
      expect(
        [for (final s in workoutOnB['sets']! as List) (s as Map)['id']],
        [set['id'], secondSet['id']],
      );
    });
  });

  group('a received set this phone cannot read', () {
    test('E-A30 phone B starts and finishes a workout with the exercise, '
        'Progress opens, and its readable history still gives the load '
        'reference', () async {
      final server = await serve();
      final a = await phone(server);
      final curl = await seedCatalogExercise(
        a.store,
        bundle,
        SyntheticVariant.curl,
      );
      final id = newId();
      await finishWorkout(a.store, id, '2026-05-03', curl.selection);
      await unresolveSet(a.store, id);
      await a.synced();

      final b = await phone(server);
      expect((await b.synced()).keptAside, 0);
      final mine = await seedCatalogExercise(
        b.store,
        bundle,
        SyntheticVariant.curl,
      );
      final sets = await b.store.getAll(
        'SELECT tracking_context_id,catalog_set_bytes FROM sets WHERE session_id=?',
        [id],
      );
      expect(sets.single['tracking_context_id'], mine.selection.contextId);
      final history = SessionRepository.local(b.store);

      // Starting reads the load reference and the last sets: the row that
      // cannot be read is passed over.
      final empty = await history.catalogLoadReference(
        mine.selection,
        includeLastSets: true,
      );
      expect(empty.last, isNull);
      expect(empty.lastSets, isEmpty);
      final progress = ProgressRepository.local(b.store);
      expect(
        await progress.watchCatalogSeriesFor(mine.selection).first,
        isEmpty,
      );

      // Finishing writes the derivations, which read the same history.
      final own = newId();
      await finishWorkout(b.store, own, '2026-05-04', mine.selection);
      final reference = await history.catalogLoadReference(
        mine.selection,
        includeLastSets: true,
      );
      expect(reference.last?.weightKg, 60);
      expect(reference.last?.date, '2026-05-04');
      expect(reference.lastSets, hasLength(1));
      final points = await progress.watchCatalogSeriesFor(mine.selection).first;
      expect(points.map((p) => p.date), ['2026-05-04']);
      expect(
        await b.store.getAll(
          "SELECT result_id FROM derived_results WHERE result_id LIKE 'catalog-workout:$own:%'",
        ),
        hasLength(1),
      );

      // The unreadable row is untouched and still travels byte-equal.
      expect(
        await b.store.getAll(
          'SELECT tracking_context_id,catalog_set_bytes FROM sets WHERE session_id=?',
          [id],
        ),
        sets,
      );
      await b.synced();
      await a.synced();
      expect(await recordBodies(a), await recordBodies(b));
      expect(await a.drift(), isEmpty);
      expect(await b.drift(), isEmpty);
    });
  });

  group('weigh-ins', () {
    test('a weight that is not a decimal and a created_at too long to carry '
        'make the weigh-in unsendable', () async {
      final server = await serve();
      final a = await phone(server);
      final bad = await weigh(a.store, '2026-09-01', '80');
      final long = await weigh(a.store, '2026-09-02', '81');
      Future<void> edit(String id, Map<String, Object?> fields) => rawEdit(
        a.store,
        LocalRef(a.store.profileId, RecordKind.bodyweight, id),
        LocalActionKind.bodyweightEdit,
        [
          (
            LocalRef(a.store.profileId, RecordKind.bodyweight, id),
            fields,
            false,
          ),
        ],
      );
      await edit(bad, {'weight_kg': 'eighty'});
      await edit(long, {'created_at': '2026-09-02T00:00:00Z${'0' * 60}'});
      final result = await a.synced();
      expect(result.unsendable, 2);
      expect(await a.serverRecords(), isEmpty);
    });

    test('an explicit null created_at from the server is the same as none: '
        'no new revision', () async {
      final server = await serve();
      final a = await phone(server);
      final id = await weigh(a.store, '2026-09-03', '82');
      await rawEdit(
        a.store,
        LocalRef(a.store.profileId, RecordKind.bodyweight, id),
        LocalActionKind.bodyweightEdit,
        [
          (
            LocalRef(a.store.profileId, RecordKind.bodyweight, id),
            {'created_at': null},
            false,
          ),
        ],
      );
      await a.synced();
      final body = await serverBody(a, 'bodyweight/2026-09-03');
      expect(body.containsKey('created_at'), isFalse);
      final revision = (await weighRow(a.store, id))['revision'];

      await later();
      await a.serverPut(SyncCollection.bodyweight, '2026-09-03', {
        ...body,
        'created_at': null,
      });
      expect((await a.synced()).keptAside, 0);
      expect((await weighRow(a.store, id))['revision'], revision);
    });
  });
}
