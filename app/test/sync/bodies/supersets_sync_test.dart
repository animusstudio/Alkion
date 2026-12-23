import 'dart:convert';

import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/day_template_repository.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/domain/evidence.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/domain/local_action.dart';
import 'package:alkion/sync/bodies/all_formats.dart';
import 'package:alkion/sync/bodies/record_body_support.dart';
import 'package:alkion/sync/engine/body_format.dart';
import 'package:alkion/sync/engine/canonical_json.dart';
import 'package:alkion/sync/engine/clashes.dart';
import 'package:alkion/sync/engine/sync_engine.dart';
import 'package:alkion/sync/engine/sync_storage.dart';
import 'package:alkion/ui/sync/sync_clash_lines.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';

import '../../../tool/sync_reference/reference_server.dart';
import '../../support/finished_catalog_workout.dart';
import '../../support/synthetic_catalog.dart';
import '../engine/engine_support.dart';
import 'record_support.dart';

// Supersets and drop sets T6 (S16, S17; A1, A18, A20): the optional members
// of a split item and a workout set, between two real profiles through the
// engine and the in-process reference server. Synthetic data only.

typedef _Json = Map<String, Object?>;

void main() {
  final phones = <Phone>[];
  final servers = <ReferenceServer>[];
  final bundle = syntheticCatalogBundle();
  var workouts = 0;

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

  Future<void> agree(Phone a, Phone b) async {
    expect(await recordBodies(a), await recordBodies(b));
    for (final p in [a, b]) {
      expect(await p.drift(), isEmpty);
    }
  }

  /// Curl, preacher curl and standing press, as [p] picks them.
  Future<List<CatalogOwnedSelection>> pick(Phone p) async => [
    for (final variant in [
      SyntheticVariant.curl,
      SyntheticVariant.preacherCurl,
      SyntheticVariant.standingPress,
    ])
      await seedCatalogExercise(p.store, bundle, variant),
  ];

  /// A day of the three exercises, the first two as superset `x`, the second
  /// with two planned drops; its ID.
  Future<String> supersetDay(
    Phone p,
    List<CatalogOwnedSelection> chosen, {
    bool plain = false,
  }) async {
    final days = DayTemplateRepository.local(p.store);
    await days.saveDay(
      draft: DayDraft(
        name: 'Synthetic day',
        slots: [
          for (final (index, of) in chosen.indexed)
            SlotDraft(
              exerciseId: of.exercise.id,
              workSets: 3,
              catalog: of.selection,
              supersetId: !plain && index < 2 ? 'x' : null,
              targetDrops: !plain && index == 1 ? 2 : null,
            ),
        ],
      ),
    );
    return (await days.allDays()).single.id;
  }

  /// A finished workout of six sets: two per exercise, the first two
  /// exercises as superset `x`, the fourth set with two drops; its ID, short
  /// because the fixture makes the block IDs of it.
  Future<String> supersetWorkout(
    Phone p,
    List<CatalogOwnedSelection> chosen, {
    bool plain = false,
  }) async {
    final id = 'w${++workouts}';
    await finishCatalogWorkout(
      p.store,
      id,
      DateTime(2026, 12, 7),
      [
        for (final of in chosen)
          for (final reps in ['8', '7']) (of, '60', reps, false),
      ],
      drops: plain
          ? const {}
          : const {
              3: [('47.50', '8'), ('37.5', '7')],
            },
      supersets: plain
          ? const {}
          : {for (final of in chosen.take(2)) of.selection.exerciseId: 'x'},
    );
    return id;
  }

  Future<List<LoggedSet>> setsOf(Phone p, String id) =>
      SessionRepository.local(p.store).setsForSession(id);

  List<String> parts(LoggedSet set) => [
    for (final part in [set.catalog!.metrics, ...set.catalog!.drops])
      '${part['reported_load']!.raw} ${part['reported_load']!.unit} '
          '× ${part['repetitions']!.raw}',
  ];

  /// Changes set number [number] of workout [id] in a History editor of [p].
  Future<void> editSet(
    Phone p,
    String id,
    int number,
    CatalogSetEvidence Function(CatalogSetEvidence evidence) change,
  ) async {
    final sessions = SessionRepository.local(p.store);
    final set = (await sessions.setsForSession(
      id,
    )).singleWhere((s) => s.setNumber == number);
    await sessions.commitPrepared(
      sessions.prepareCatalogSetEdit(
        sessionId: id,
        workoutRevision: (await sessions.sessionById(id))!.localRevision!,
        setId: set.id,
        setRevision: set.localRevision!,
        evidence: change(set.catalog!),
      ),
    );
  }

  /// Saves the day [id] with [change] applied to its slots, as the day
  /// editor does; [change] names what it changed.
  Future<void> editDay(
    Phone p,
    String id,
    void Function(List<SlotDraft> slots) change,
  ) async {
    final days = DayTemplateRepository.local(p.store);
    final day = (await days.byId(id))!;
    final slots = [
      for (final s in day.slots)
        SlotDraft(
          itemId: s.id,
          exerciseId: s.exerciseId,
          workSets: s.workSets,
          localRevision: s.localRevision,
          rawFields: s.rawFields,
          changedFields: {},
          catalog: s.catalog,
          supersetId: s.supersetId,
          targetDrops: s.targetDrops,
        ),
    ];
    change(slots);
    await days.saveDay(
      id: id,
      draft: DayDraft(
        name: day.name,
        slots: slots,
        localRevision: day.localRevision,
        rawFields: day.rawFields,
        changedFields: {},
      ),
    );
  }

  Future<List<Slot>> slotsOf(Phone p, String id) async =>
      (await DayTemplateRepository.local(p.store).byId(id))!.slots;

  List<_Json> entries(_Json body, String list) =>
      (body[list]! as List).cast<_Json>();

  group('the bodies', () {
    test('A1 a plain day and workout name no new member; the others name '
        'them only where they hold something', () async {
      final a = await phone(await serve());
      final chosen = await pick(a);
      final plainDay = await catalogDay(a.store, 'Plain', chosen.first);
      final item = entries(
        await readBody(a, SyncLocalKind.trainingDay, plainDay),
        'items',
      ).single;
      expect(item.keys, [
        'id',
        'exercise_id',
        'tracking_context_id',
        'position',
        'targets',
        'rir_policy',
        'selection',
        'metric_targets',
        'created_at',
      ]);
      expect((item['targets']! as Map).keys, [
        'warmup_sets',
        'working_sets',
        'rep_low',
        'rep_high',
        'rir_low',
        'rir_high',
      ]);
      const setMembers = [
        'id',
        'exercise_id',
        'tracking_context_id',
        'block_id',
        'set_number',
        'is_warmup',
        'rir',
        'selection_id',
        'measurements',
        'origin_split_item_id',
        'origin_split_item_revision',
        'created_at',
        'updated_at',
      ];
      final plain = await supersetWorkout(a, chosen, plain: true);
      final plainBody = await readBody(a, SyncLocalKind.workout, plain);
      expect(plainBody['version'], 1);
      for (final set in entries(plainBody, 'sets')) {
        expect(set.keys, setMembers);
      }

      final used = await supersetWorkout(a, chosen);
      final body = await readBody(a, SyncLocalKind.workout, used);
      expect(body['version'], 1);
      final sets = entries(body, 'sets');
      expect(sets.map((s) => s['superset_id']), [
        'x',
        'x',
        'x',
        'x',
        null,
        null,
      ]);
      expect(sets.last.keys, setMembers);
      expect(
        [for (final set in sets) set.containsKey('drops')],
        [false, false, false, true, false, false],
      );
      _Json part(String load, String reps) => {
        'measurements': {
          'reported_load': {'state': 'valid', 'raw': load, 'unit': 'kg'},
          'repetitions': {'state': 'valid', 'raw': reps, 'unit': 'count'},
        },
      };
      expect(sets[3]['drops'], [part('47.50', '8'), part('37.5', '7')]);
      expect(sets[3]['measurements'], part('60', '7')['measurements']);
    });

    test('S4 an ID that forms no superset and a number of drops the app '
        'reads as none travel as stored', () async {
      final server = await serve();
      final a = await phone(server);
      final day = await catalogDay(
        a.store,
        'Synthetic day',
        (await pick(a)).first,
      );
      final item = (await a.rows('day_template_items')).single['id'] as String;
      await rawEdit(
        a.store,
        LocalRef(a.store.profileId, RecordKind.trainingDay, day),
        LocalActionKind.planEdit,
        [
          (
            LocalRef(a.store.profileId, RecordKind.trainingSlot, item),
            {'superset_id': 'alone', 'target_drops': 9},
            false,
          ),
        ],
      );
      await a.synced();
      final b = await phone(server);
      await b.synced();
      final got = (await b.row('day_template_items', item))!;
      expect((got['superset_id'], got['target_drops']), ('alone', 9));
      expect((await slotsOf(b, day)).single.plannedDrops, isNull);
      await agree(a, b);
    });

    test('S16 a set whose drops cannot be expressed travels whole as stored '
        'evidence', () async {
      final server = await serve();
      final a = await phone(server);
      final id = await supersetWorkout(a, await pick(a));
      // No screen writes such a value; evidence may hold it.
      final row = (await a.rows(
        'sets',
      )).singleWhere((r) => r['set_number'] == 4);
      final stored = decodeStoredJson(row['catalog_set_bytes'])! as _Json;
      final drops = [
        ...(stored['drops']! as List).take(1),
        {
          'metrics': {
            'reported_load': {'state': 'invalid', 'raw': 5, 'unit': 'kg'},
          },
        },
      ];
      final evidence = {...stored, 'drops': drops};
      await rawEdit(
        a.store,
        LocalRef(a.store.profileId, RecordKind.workout, id),
        LocalActionKind.workoutEdit,
        [
          (
            LocalRef(
              a.store.profileId,
              RecordKind.workoutSet,
              row['id'] as String,
            ),
            {'catalog_set_bytes': localBytes(evidence)},
            false,
          ),
        ],
      );
      expect((await setsOf(a, id))[3].catalog!.drops, hasLength(2));
      final set = entries(
        await readBody(a, SyncLocalKind.workout, id),
        'sets',
      )[3];
      expect(set['selection_id'], isNull);
      expect(set.keys, isNot(contains('measurements')));
      expect(set.keys, isNot(contains('drops')));
      expect(set['superset_id'], 'x');
      expect(set['stored_evidence'], evidence);
      await a.synced();
      final b = await phone(server);
      await b.synced();
      final got = (await b.row('sets', row['id'] as String))!;
      expect(got['superset_id'], 'x');
      expect(
        canonicalJson(decodeStoredJson(got['catalog_set_bytes'])),
        canonicalJson(evidence),
      );
    });

    test('the examples of a superset with drops apply on an empty profile, '
        'open and read back as sent', () async {
      final b = await phone(await serve());
      final exercises = {
        for (final name in ['body-exercises.valid', 'body-exercises.valid.3'])
          ((entries(example(name), 'contexts').single['selection']!
                  as Map)['exerciseId']
              as String): example(
            name,
          ),
      };
      for (final MapEntry(key: id, value: body) in exercises.entries) {
        await b.serverPut(SyncCollection.exercises, id, body);
      }
      final split = example('body-splits.valid.2');
      const day = '00000000-0000-4000-8000-0000000000d1';
      await b.serverPut(SyncCollection.splits, day, split);
      final workout = example('body-workouts.valid.3');
      final id = newId();
      await b.serverPut(SyncCollection.workouts, id, workout);
      final result = await b.synced();
      expect([result.downloaded, result.keptAside], [4, 0]);
      expect((await b.built(SyncLocalKind.trainingDay, day))!.body, split);
      final format = b.formats.firstWhere(
        (f) => f.collection == SyncCollection.workouts,
      );
      // Only the IDs of the selections are this app's own (protocol 7.3).
      expect(
        canonicalJson(
          comparableBody(
            format,
            (await b.built(SyncLocalKind.workout, id))!.body,
          ),
        ),
        canonicalJson(comparableBody(format, workout)),
      );
      final sets = await setsOf(b, id);
      expect(parts(sets.last), ['60 kg × 8', '47.5 kg × 8', '37.5 kg × 7']);
      expect(setSupersets(sets).single.blocks, hasLength(2));
      final slots = await slotsOf(b, day);
      expect(slotSupersets(slots).single.blocks, slots);
      expect(slots.last.plannedDrops, 2);
      expect(await b.drift(), isEmpty);
    });
  });

  group('members that hold nothing', () {
    /// [body] with the new members named and holding nothing.
    _Json named(_Json body, {bool empty = false}) => {
      ...body,
      if (body.containsKey('items'))
        'items': [
          for (final item in entries(body, 'items'))
            {
              ...item,
              'superset_id': empty ? '' : null,
              'targets': {...item['targets']! as Map, 'drops': null},
            },
        ],
      if (body.containsKey('sets'))
        'sets': [
          for (final set in entries(body, 'sets'))
            {
              ...set,
              'superset_id': empty ? '' : null,
              'drops': empty ? const <Object?>[] : null,
            },
        ],
    };

    for (final empty in [false, true]) {
      test('${empty ? 'empty' : 'null'} is the same record as missing on a '
          'first connection, and applies as none', () async {
        final a = await phone(await serve());
        final chosen = await pick(a);
        final day = await catalogDay(a.store, 'Plain', chosen.first);
        final id = await supersetWorkout(a, chosen, plain: true);
        final bodies = {
          (SyncCollection.splits, day): (await a.built(
            SyncLocalKind.trainingDay,
            day,
          ))!.body,
          (SyncCollection.workouts, id): (await a.built(
            SyncLocalKind.workout,
            id,
          ))!.body,
        };
        // The day needs no other record here; the workout has no day.
        final other = await serve();
        final b = await phone(other);
        for (final p in [a, b]) {
          if (p == a) p.restart(to: other);
        }
        for (final exercise in chosen) {
          final built = (await a.built(
            SyncLocalKind.exercise,
            exercise.exercise.id,
          ))!;
          await b.serverPut(SyncCollection.exercises, built.wireId, built.body);
        }
        for (final MapEntry(key: (collection, wire), value: body)
            in bodies.entries) {
          await b.serverPut(collection, wire, named(body, empty: empty));
        }

        // A holds the same records already: nothing is written or sent.
        final revisions = await a.rows('record_revisions');
        final met = await a.synced();
        expect([met.sent, met.downloaded, met.keptAside], [0, 0, 0]);
        expect(await a.rows('record_revisions'), revisions);
        // B takes them, and names none of the columns it leaves empty.
        final got = await b.synced();
        expect([got.downloaded, got.keptAside], [5, 0]);
        for (final row in await b.store.getAll(
          "SELECT payload_bytes FROM record_revisions "
          "WHERE kind IN ('workoutSet','trainingSlot')",
        )) {
          final payload = utf8.decode(row['payload_bytes'] as List<int>);
          for (final name in ['superset_id', 'target_drops', '"drops"']) {
            expect(payload, isNot(contains(name)));
          }
        }
        for (final set in await setsOf(b, id)) {
          expect([set.supersetId, ...set.catalog!.drops], [null]);
        }
        await agree(a, b);
      });
    }

    for (final empty in [false, true]) {
      final what = empty ? 'empty' : 'null';

      test('S16 a merging server keeps edits of different sets when another '
          'client wrote $what members', () async {
        final server = await serve();
        final a = await phone(server);
        final id = await supersetWorkout(a, await pick(a), plain: true);
        await a.synced();
        final held = (await a.serverRecords())['workouts/$id']!;
        await a.serverPut(
          SyncCollection.workouts,
          id,
          named(held.body, empty: empty),
          baseVersion: held.version,
        );
        await a.synced();
        final b = await phone(server);
        await b.synced();
        await later();
        await editSet(
          a,
          id,
          1,
          (set) => set.withMetrics(loadAndReps('61', '9')),
        );
        await later();
        await editSet(
          b,
          id,
          5,
          (set) => set.withMetrics(loadAndReps('65', '5')),
        );
        await a.synced();
        await b.synced();
        await a.synced();
        for (final p in [a, b]) {
          expect((await setsOf(p, id)).map(parts), [
            ['61 kg × 9'],
            ['60 kg × 7'],
            ['60 kg × 8'],
            ['60 kg × 7'],
            ['65 kg × 5'],
            ['60 kg × 7'],
          ]);
        }
        await agree(a, b);
      });

      test('S16 a merging server keeps edits of different items when another '
          'client wrote $what members', () async {
        final server = await serve();
        final a = await phone(server);
        final day = await supersetDay(a, await pick(a), plain: true);
        await a.synced();
        final held = (await a.serverRecords())['splits/$day']!;
        await a.serverPut(
          SyncCollection.splits,
          day,
          named(held.body, empty: empty),
          baseVersion: held.version,
        );
        await a.synced();
        final b = await phone(server);
        await b.synced();
        for (final (p, index) in [(a, 0), (b, 2)]) {
          await later();
          await editDay(p, day, (slots) {
            slots[index].changedFields!.add('target_drops');
            slots[index].targetDrops = index + 1;
          });
        }
        await a.synced();
        await b.synced();
        await a.synced();
        for (final p in [a, b]) {
          expect((await slotsOf(p, day)).map((s) => s.targetDrops), [
            1,
            null,
            3,
          ]);
        }
        await agree(a, b);
      });
    }

    test('a body that lacks the members clears what the phone held', () async {
      final server = await serve();
      final a = await phone(server);
      final chosen = await pick(a);
      final day = await supersetDay(a, chosen);
      final id = await supersetWorkout(a, chosen);
      await a.synced();
      final b = await phone(server);
      await b.synced();
      expect((await slotsOf(b, day)).map((s) => s.targetDrops), [
        null,
        2,
        null,
      ]);

      await later();
      await editDay(a, day, (slots) {
        for (final slot in slots.take(2)) {
          slot.changedFields!.addAll(['superset_id', 'target_drops']);
          slot
            ..supersetId = null
            ..targetDrops = null;
        }
      });
      await editSet(a, id, 4, (set) => set.withDrops(const []));
      await rawEdit(
        a.store,
        LocalRef(a.store.profileId, RecordKind.workout, id),
        LocalActionKind.workoutEdit,
        [
          for (final set in await setsOf(a, id))
            (
              LocalRef(a.store.profileId, RecordKind.workoutSet, set.id),
              {'superset_id': null},
              false,
            ),
        ],
      );
      expect((await a.synced()).sent, 2);
      final got = await b.synced();
      expect([got.downloaded, got.keptAside], [2, 0]);
      for (final row in await b.rows('day_template_items')) {
        expect((row['superset_id'], row['target_drops']), (null, null));
      }
      for (final set in await setsOf(b, id)) {
        expect([set.supersetId, ...set.catalog!.drops], [null]);
      }
      await agree(a, b);
    });
  });

  group('A20 malformed members', () {
    final split = example('body-splits.valid.2');
    final workout = example('body-workouts.valid.3');

    /// [body] with [change] applied to its last item or set.
    _Json broken(_Json body, String list, _Json Function(_Json last) change) {
      final all = entries(body, list);
      return {
        ...body,
        list: [...all.take(all.length - 1), change(all.last)],
      };
    }

    final drop = (entries(workout, 'sets').last['drops']! as List).first;
    final metrics = (drop as Map)['measurements'] as Map;
    final cases = <(String, SyncCollection, _Json, KeptAsideReason)>[
      for (final value in <Object>[1, true, <Object?>[], <String, Object?>{}])
        for (final (collection, body, list) in [
          (SyncCollection.splits, split, 'items'),
          (SyncCollection.workouts, workout, 'sets'),
        ])
          (
            'superset_id $value in ${collection.name}',
            collection,
            broken(body, list, (e) => {...e, 'superset_id': value}),
            KeptAsideReason.malformedBody,
          ),
      for (final value in <Object>[1.5, 2.0, '2', true, <Object?>[]])
        (
          'targets.drops $value (${value.runtimeType})',
          SyncCollection.splits,
          broken(
            split,
            'items',
            (e) => {
              ...e,
              'targets': {...e['targets']! as Map, 'drops': value},
            },
          ),
          KeptAsideReason.malformedBody,
        ),
      for (final (name, value, reason) in <(String, Object, KeptAsideReason)>[
        ('a number', 2, KeptAsideReason.malformedBody),
        ('an object', drop, KeptAsideReason.malformedBody),
        ('numbers', [47.5], KeptAsideReason.malformedBody),
        ('null entries', [null], KeptAsideReason.malformedBody),
        (
          'no measurements',
          [<String, Object?>{}],
          KeptAsideReason.malformedBody,
        ),
        ('over 20', List.filled(21, drop), KeptAsideReason.malformedBody),
        (
          'a metric the exercise does not measure',
          [
            {
              'measurements': {
                'duration': {'state': 'valid', 'raw': '30', 'unit': 's'},
              },
            },
          ],
          KeptAsideReason.malformedBody,
        ),
        (
          'a load as a number',
          [
            {
              'measurements': {
                ...metrics,
                'reported_load': {'state': 'valid', 'raw': 47.5, 'unit': 'kg'},
              },
            },
          ],
          KeptAsideReason.malformedBody,
        ),
        (
          'a member this app does not know',
          [
            {...drop, 'rir': 1},
          ],
          KeptAsideReason.unknownBody,
        ),
      ])
        (
          'drops: $name',
          SyncCollection.workouts,
          broken(workout, 'sets', (e) => {...e, 'drops': value}),
          reason,
        ),
      (
        'drops beside stored evidence',
        SyncCollection.workouts,
        broken(
          example('body-workouts.valid.2'),
          'sets',
          (e) => {
            ...e,
            'drops': [drop],
          },
        ),
        KeptAsideReason.malformedBody,
      ),
    ];

    bool hasFraction(Object? value) => switch (value) {
      double() => true,
      Map() => value.values.any(hasFraction),
      List() => value.any(hasFraction),
      _ => false,
    };

    test('each refuses the whole body and changes nothing', () async {
      final server = await serve();
      final b = await phone(server);
      for (final name in ['body-exercises.valid', 'body-exercises.valid.3']) {
        final body = example(name);
        await b.serverPut(
          SyncCollection.exercises,
          (entries(body, 'contexts').single['selection']! as Map)['exerciseId']
              as String,
          body,
        );
      }
      const day = '00000000-0000-4000-8000-0000000000d1';
      final id = newId();
      final versions = {
        SyncCollection.splits: (await b.serverPut(
          SyncCollection.splits,
          day,
          split,
        )).record!.version,
        SyncCollection.workouts: (await b.serverPut(
          SyncCollection.workouts,
          id,
          workout,
        )).record!.version,
      };
      await b.synced();
      Future<List<Object?>> stored() async => [
        for (final table in [
          'day_templates',
          'day_template_items',
          'sessions',
          'sets',
          'record_revisions',
          'catalog_pins',
          'derived_results',
        ])
          await b.store.getAll('SELECT * FROM $table ORDER BY rowid'),
      ];
      final before = await stored();
      for (final (name, collection, body, reason) in cases) {
        final wire = collection == SyncCollection.splits ? day : id;
        final format = b.formats.firstWhere((f) => f.collection == collection);
        expect(format.check(body)?.reason, reason, reason: name);
        // JSON Schema takes 2.0 for a whole number and knows no exercise.
        if (reason == KeptAsideReason.malformedBody && !name.contains('2.0')) {
          expect(
            schemaProblems(collection.name, body),
            name.contains('does not measure') ? isEmpty : isNotEmpty,
            reason: name,
          );
        }
        // The test client sends canonical JSON, which has no fractions.
        if (hasFraction(body)) continue;
        versions[collection] = (await b.serverPut(
          collection,
          wire,
          body,
          baseVersion: versions[collection],
        )).record!.version;
        final result = await b.synced();
        expect([result.downloaded, result.keptAside], [0, 1], reason: name);
        expect(await marks(b), [
          'keptAside ${collection.name}/$wire $reason'.replaceAll(
            'KeptAsideReason.',
            '',
          ),
        ], reason: name);
        // Back to the good body before the next one.
        versions[collection] = (await b.serverPut(
          collection,
          wire,
          collection == SyncCollection.splits ? split : workout,
          baseVersion: versions[collection],
        )).record!.version;
        await b.synced();
        expect(await marks(b), isEmpty, reason: name);
        expect(await stored(), before, reason: name);
      }
    });
  });

  group('A18 two devices', () {
    test('a day and a workout with supersets and drops open on the second '
        'device with their values, and come back edited', () async {
      final server = await serve();
      final a = await phone(server);
      final chosen = await pick(a);
      final day = await supersetDay(a, chosen);
      final id = await supersetWorkout(a, chosen);
      final sent = await a.synced();
      expect([sent.sent, sent.applied], [5, 5]);
      final b = await phone(server);
      final got = await b.synced();
      expect([got.downloaded, got.keptAside], [5, 0]);
      expect(await marks(b), isEmpty);

      final slots = await slotsOf(b, day);
      expect(slotSupersets(slots).single.blocks, slots.take(2));
      expect(slots.map((s) => s.plannedDrops), [null, 2, null]);
      final sets = await setsOf(b, id);
      expect(sets.map(parts), [
        ['60 kg × 8'],
        ['60 kg × 7'],
        ['60 kg × 8'],
        ['60 kg × 7', '47.50 kg × 8', '37.5 kg × 7'],
        ['60 kg × 8'],
        ['60 kg × 7'],
      ]);
      expect(setSupersets(sets).single.blocks, [
        sets[0].blockId,
        sets[2].blockId,
      ]);
      expect(
        jsonEncode((await setsOf(a, id)).map(parts).toList()),
        jsonEncode(sets.map(parts).toList()),
      );
      await agree(a, b);

      // B changes what it received; A takes it.
      await later();
      await editSet(b, id, 4, (set) => set.withDrops([set.drops.last]));
      await editDay(b, day, (slots) {
        slots[1].changedFields!.add('target_drops');
        slots[1].targetDrops = 1;
      });
      expect((await b.synced()).sent, 2);
      final back = await a.synced();
      expect([back.downloaded, back.keptAside, back.sent], [2, 0, 0]);
      expect(parts((await setsOf(a, id))[3]), ['60 kg × 7', '37.5 kg × 7']);
      expect((await slotsOf(a, day))[1].plannedDrops, 1);
      expect(slotSupersets(await slotsOf(a, day)), hasLength(1));
      await agree(a, b);
    });

    test('S17 edits of different sets are both kept; in one set the later '
        'edit wins whole and no other set changes; Use mine brings back '
        'that set alone, with its drops', () async {
      final server = await serve();
      final a = await phone(server);
      final chosen = await pick(a);
      final id = await supersetWorkout(a, chosen);
      await a.synced();
      final b = await phone(server);
      await b.synced();

      // A drop on one, a value on the other.
      await later();
      await editSet(
        a,
        id,
        1,
        (set) => set.withDrops([loadAndReps('45', '6', unit: 'lb')]),
      );
      await later();
      await editSet(b, id, 5, (set) => set.withMetrics(loadAndReps('65', '5')));
      await a.synced();
      await b.synced();
      await a.synced();
      for (final p in [a, b]) {
        expect((await setsOf(p, id)).map(parts), [
          ['60 kg × 8', '45 lb × 6'],
          ['60 kg × 7'],
          ['60 kg × 8'],
          ['60 kg × 7', '47.50 kg × 8', '37.5 kg × 7'],
          ['65 kg × 5'],
          ['60 kg × 7'],
        ]);
      }
      await agree(a, b);

      // Both change set 4, A first; A also changes set 2.
      await later();
      await editSet(
        a,
        id,
        4,
        (set) => set.withDrops([...set.drops, loadAndReps('30', '6')]),
      );
      await editSet(a, id, 2, (set) => set.withDrops([loadAndReps('50', '5')]));
      final mine = (await a.built(SyncLocalKind.workout, id))!.body;
      await later();
      await editSet(b, id, 4, (set) => set.withMetrics(loadAndReps('55', '9')));
      await b.synced();
      await a.synced();
      await b.synced();
      for (final p in [a, b]) {
        expect((await setsOf(p, id)).map(parts), [
          ['60 kg × 8', '45 lb × 6'],
          ['60 kg × 7', '50 kg × 5'],
          ['60 kg × 8'],
          ['55 kg × 9', '47.50 kg × 8', '37.5 kg × 7'],
          ['65 kg × 5'],
          ['60 kg × 7'],
        ]);
        expect(setSupersets(await setsOf(p, id)), hasLength(1));
      }
      await agree(a, b);

      await later();
      final lost = (await a.clashesOf(SyncCollection.workouts, id))!.rows;
      expect(lost.single.place.number, 2);
      expect(lost.single.changed, {'catalog_set_bytes'});
      expect(
        await a.useMine(SyncCollection.workouts, id),
        SyncRecordActionOutcome.done,
      );
      // B's set 5, which A never changed, stays.
      const back = [
        ['60 kg × 8', '45 lb × 6'],
        ['60 kg × 7', '50 kg × 5'],
        ['60 kg × 8'],
        ['60 kg × 7', '47.50 kg × 8', '37.5 kg × 7', '30 kg × 6'],
        ['65 kg × 5'],
        ['60 kg × 7'],
      ];
      expect((await setsOf(a, id)).map(parts), back);
      expect(setSupersets(await setsOf(a, id)), hasLength(1));
      final restored = (await a.built(SyncLocalKind.workout, id))!.body;
      expect(entries(restored, 'sets')[3], entries(mine, 'sets')[3]);
      await a.synced();
      await b.synced();
      expect((await setsOf(b, id)).map(parts), back);
      await agree(a, b);
    });

    test('S17 in one item the later edit wins whole, the other items keep '
        'theirs, and a superset left with one exercise ends; Use mine '
        'brings back that item', () async {
      final server = await serve();
      final a = await phone(server);
      final day = await supersetDay(a, await pick(a));
      await a.synced();
      final b = await phone(server);
      await b.synced();

      // A plans more drops in item 2 and some in item 3; later B takes item 2
      // out of the superset.
      await later();
      await editDay(a, day, (slots) {
        for (final (index, drops) in [(1, 4), (2, 3)]) {
          slots[index].changedFields!.add('target_drops');
          slots[index].targetDrops = drops;
        }
      });
      final mine = (await a.built(SyncLocalKind.trainingDay, day))!.body;
      final itemOf2 = (await slotsOf(b, day))[1].id!;
      await later();
      await rawEdit(
        b.store,
        LocalRef(b.store.profileId, RecordKind.trainingDay, day),
        LocalActionKind.planEdit,
        [
          (
            LocalRef(b.store.profileId, RecordKind.trainingSlot, itemOf2),
            {'superset_id': null},
            false,
          ),
        ],
      );
      await b.synced();
      await a.synced();
      await b.synced();
      for (final p in [a, b]) {
        final slots = await slotsOf(p, day);
        expect(slots.map((s) => s.supersetId), ['x', null, null]);
        expect(slots.map((s) => s.targetDrops), [null, 2, 3]);
        expect(slotSupersets(slots), isEmpty);
        expect(slots, hasLength(3));
      }
      await agree(a, b);

      final lost = (await a.clashesOf(SyncCollection.splits, day))!.rows;
      expect(lost.single.row.id, itemOf2);
      expect(lost.single.changed, {'superset_id', 'target_drops'});
      await later();
      expect(
        await a.useMine(SyncCollection.splits, day),
        SyncRecordActionOutcome.done,
      );
      expect((await a.built(SyncLocalKind.trainingDay, day))!.body, mine);
      final slots = await slotsOf(a, day);
      expect(slots.map((s) => s.targetDrops), [null, 4, 3]);
      expect(slotSupersets(slots), hasLength(1));
      await a.synced();
      await b.synced();
      await agree(a, b);
    });
  });

  group('a clash of the same set or item', () {
    /// What the sheet lists for the record, `title: now | yours`.
    Future<List<String>> said(
      Phone p,
      SyncCollection collection,
      String id,
    ) async {
      final clashes = await p.clashesOf(collection, id);
      return [
        if (clashes != null)
          for (final line in syncClashLines(
            clashes,
            l: lookupAppLocalizations(const Locale('en')),
            units: UnitService(),
            muscle: (key) => key,
          ))
            '$line'.replaceAll('\u00a0', ' '),
      ];
    }

    /// Two phones with the same day and workout.
    Future<(Phone, Phone, {String day, String workout})> both({
      bool plain = false,
    }) async {
      final server = await serve();
      final a = await phone(server);
      final chosen = await pick(a);
      final day = await supersetDay(a, chosen, plain: plain);
      final workout = await supersetWorkout(a, chosen, plain: plain);
      await a.synced();
      final b = await phone(server);
      await b.synced();
      await later();
      return (a, b, day: day, workout: workout);
    }

    /// Joins the items [at] of the day as [superset], as the day editor
    /// saves it.
    Future<void> join(Phone p, String day, List<int> at, String? superset) =>
        editDay(p, day, (slots) {
          for (final index in at) {
            slots[index].changedFields!.add('superset_id');
            slots[index].supersetId = superset;
          }
        });

    Future<void> plan(Phone p, String day, int at, {int? sets, int? drops}) =>
        editDay(p, day, (slots) {
          if (sets != null) {
            slots[at].changedFields!.add('target_working_sets');
            slots[at].workSets = sets;
          }
          if (drops != null) {
            slots[at].changedFields!.add('target_drops');
            slots[at].targetDrops = drops;
          }
        });

    Future<void> meet(Phone a, Phone b) async {
      await b.synced();
      await a.synced();
    }

    Future<void> useMine(
      Phone a,
      Phone b,
      SyncCollection collection,
      String id,
    ) async {
      await later();
      expect(await a.useMine(collection, id), SyncRecordActionOutcome.done);
      expect(await said(a, collection, id), isEmpty);
      await a.synced();
      await b.synced();
      await agree(a, b);
    }

    const splits = SyncCollection.splits, logs = SyncCollection.workouts;

    test('S17 drops changed on both phones are shown on both sides, and Use '
        'mine brings back those of that set alone', () async {
      final (a, b, workout: id, day: _) = await both();
      await editSet(a, id, 4, (set) => set.withDrops([loadAndReps('50', '6')]));
      await later();
      await editSet(b, id, 4, (set) => set.withDrops(const []));
      await editSet(b, id, 3, (set) => set.withDrops([loadAndReps('40', '9')]));
      await meet(a, b);
      expect(await said(a, logs, id), [
        'Preacher neutral dumbbell curl, set 2: 60 kg × 7 | 60 kg × 7 ↓50×6',
      ]);
      await useMine(a, b, logs, id);
      for (final p in [a, b]) {
        final sets = await setsOf(p, id);
        expect(sets.skip(2).take(2).map(parts), [
          ['60 kg × 8', '40 kg × 9'],
          ['60 kg × 7', '50 kg × 6'],
        ]);
        expect(setSupersets(sets).single.blocks, hasLength(2));
      }
    });

    test('S17 the same drops written another way are no clash', () async {
      final (a, b, workout: id, day: _) = await both();
      await editSet(a, id, 4, (set) => set.withDrops([loadAndReps('50', '6')]));
      await later();
      await editSet(
        b,
        id,
        4,
        (set) => set.withDrops([loadAndReps('50.0', '6')]),
      );
      await meet(a, b);
      expect(parts((await setsOf(a, id))[3]).last, '50.0 kg × 6');
      expect(await said(a, logs, id), isEmpty);
    });

    test('S17 a set with drops that the other phone removed comes back with '
        'its drops and in its superset', () async {
      final (a, b, workout: id, day: _) = await both();
      final set = (await setsOf(b, id))[3].id;
      await rawEdit(
        b.store,
        LocalRef(b.store.profileId, RecordKind.workout, id),
        LocalActionKind.workoutEdit,
        [
          (
            LocalRef(b.store.profileId, RecordKind.workoutSet, set),
            const {},
            true,
          ),
        ],
      );
      await later();
      await editSet(a, id, 4, (set) => set.withDrops([set.drops.last]));
      await meet(a, b);
      expect(await setsOf(a, id), hasLength(5));
      expect(await said(a, logs, id), [
        'Preacher neutral dumbbell curl, set 2: Removed | 60 kg × 7 ↓37.5×7',
      ]);
      await useMine(a, b, logs, id);
      for (final p in [a, b]) {
        final sets = await setsOf(p, id);
        expect(parts(sets[3]), ['60 kg × 7', '37.5 kg × 7']);
        expect(sets[3].supersetId, 'x');
        expect(setSupersets(sets).single.blocks, hasLength(2));
      }
    });

    test('S17 a superset joined here and another one with the same exercise '
        'joined elsewhere: both are named, and mine comes back', () async {
      final (a, b, :day, workout: _) = await both(plain: true);
      await join(a, day, [0, 1], 'mine');
      await later();
      await join(b, day, [1, 2], 'theirs');
      await meet(a, b);
      expect(slotSupersets(await slotsOf(a, day)).single.id, 'theirs');
      expect(await said(a, splits, day), [
        'Superset: Preacher neutral dumbbell curl, Standing barbell shoulder press | '
            'Neutral dumbbell curl, Preacher neutral dumbbell curl',
      ]);
      await useMine(a, b, splits, day);
      for (final p in [a, b]) {
        final slots = await slotsOf(p, day);
        expect(slotSupersets(slots).single.blocks, slots.take(2));
      }
    });

    test('S17 the same superset joined on both phones is no clash, and does '
        'not come apart when another value of one exercise comes '
        'back', () async {
      final (a, b, :day, workout: _) = await both(plain: true);
      await join(a, day, [0, 1], 'mine');
      await later();
      await join(b, day, [0, 1], 'theirs');
      await meet(a, b);
      expect((await slotsOf(a, day)).first.supersetId, 'theirs');
      expect(await said(a, splits, day), isEmpty);
      expect(
        await a.useMine(splits, day),
        SyncRecordActionOutcome.nothingToUse,
      );

      for (final keep in [true, false]) {
        await b.synced();
        await later();
        await join(a, day, [0, 1], keep ? 'mine 2' : 'mine 3');
        await plan(a, day, 0, sets: keep ? 4 : 5);
        await later();
        await join(b, day, [0, 1], keep ? 'theirs 2' : 'theirs 3');
        await plan(b, day, 0, sets: keep ? 6 : 7);
        await meet(a, b);
        expect(await said(a, splits, day), [
          keep
              ? 'Neutral dumbbell curl: 6 sets | 4 sets'
              : 'Neutral dumbbell curl: 7 sets | 5 sets',
        ]);
        if (keep) {
          expect(
            await a.engine.keepCurrent(
              splits,
              day,
              await a.clashesOf(splits, day),
            ),
            SyncRecordActionOutcome.done,
          );
          expect(await said(a, splits, day), isEmpty);
        } else {
          await useMine(a, b, splits, day);
          for (final p in [a, b]) {
            final slots = await slotsOf(p, day);
            expect(slots.first.workSets, 5);
            expect(slotSupersets(slots).single.blocks, slots.take(2));
          }
        }
      }
    });

    test('S17 a superset and planned drops that only the other phone gave an '
        'item changed here are named and taken out again, though this '
        'phone\'s revision names neither', () async {
      final (a, b, :day, workout: _) = await both(plain: true);
      await plan(a, day, 0, sets: 5);
      final item = (await slotsOf(a, day)).first.id!;
      final revision = (await a.store.getAll(
        "SELECT payload_bytes FROM record_revisions WHERE kind='trainingSlot' "
        'AND record_id=? ORDER BY revision DESC LIMIT 1',
        [item],
      )).single;
      expect(
        utf8.decode(revision['payload_bytes'] as List<int>),
        isNot(contains('superset_id')),
      );
      await later();
      await join(b, day, [0, 1], 'theirs');
      await plan(b, day, 0, drops: 2);
      await meet(a, b);
      expect(await said(a, splits, day), [
        'Neutral dumbbell curl: 3 sets · 2 drops | '
            '5 sets · Drops after the last set: Not set',
        'Superset: Neutral dumbbell curl, Preacher neutral dumbbell curl | None',
      ]);
      await useMine(a, b, splits, day);
      for (final p in [a, b]) {
        final slots = await slotsOf(p, day);
        expect(slots.map((s) => s.targetDrops), [null, null, null]);
        expect(slots.first.workSets, 5);
        expect(slots.first.supersetId, isNull);
        expect(slotSupersets(slots), isEmpty);
      }
    });

    test('S17 planned drops that only the other phone gave an item are a '
        'clash when they are all that differs', () async {
      final (a, b, :day, workout: _) = await both(plain: true);
      await plan(a, day, 0, sets: 5);
      await later();
      await plan(b, day, 0, sets: 5, drops: 2);
      await meet(a, b);
      final clash = (await a.clashesOf(splits, day))!.rows.single;
      expect(clash.changed, {'target_drops'});
      expect(await said(a, splits, day), hasLength(1));
      await useMine(a, b, splits, day);
      for (final p in [a, b]) {
        final item = (await slotsOf(p, day)).first;
        expect((item.workSets, item.targetDrops), (5, null));
      }
    });

    test('S17 a set that names no drops, one that names none and an empty '
        'list say the same', () {
      SyncRowContent content(Map<String, Object?> drops) => SyncRowContent(
        revision: 1,
        deleted: false,
        fields: {
          'catalog_set_bytes': {'reps': 8, ...drops},
        },
      );
      final without = content(const {});
      for (final none in [
        content(const {'drops': null}),
        content(const {'drops': <Object?>[]}),
      ]) {
        expect(sameContent(without, none), isTrue);
        expect(sameContent(none, without), isTrue);
      }
      expect(
        sameContent(
          without,
          content(const {
            'drops': [
              {'reps': 6},
            ],
          }),
        ),
        isFalse,
      );
    });

    test('S17 a workout whose supersets both phones changed says so in one '
        'line, not once per set', () async {
      final (a, b, workout: id, day: _) = await both();
      Future<void> joinSets(Phone p, Map<int, String?> ids) async => rawEdit(
        p.store,
        LocalRef(p.store.profileId, RecordKind.workout, id),
        LocalActionKind.workoutEdit,
        [
          for (final (index, set) in (await setsOf(p, id)).indexed)
            if (ids.containsKey(index))
              (
                LocalRef(p.store.profileId, RecordKind.workoutSet, set.id),
                {'superset_id': ids[index]},
                false,
              ),
        ],
      );
      await joinSets(a, {for (var i = 0; i < 6; i++) i: 'mine'});
      await later();
      await joinSets(b, {
        for (var i = 0; i < 6; i++) i: i < 2 ? null : 'theirs',
      });
      await meet(a, b);
      expect(await said(a, logs, id), [
        'Superset: Preacher neutral dumbbell curl, Standing barbell '
            'shoulder press | Neutral dumbbell curl, Preacher neutral '
            'dumbbell curl, Standing barbell shoulder press',
      ]);
      await useMine(a, b, logs, id);
      for (final p in [a, b]) {
        expect(setSupersets(await setsOf(p, id)).single.blocks, hasLength(3));
      }
    });
  });
}
