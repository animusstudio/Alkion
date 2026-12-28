import 'dart:convert';

import 'package:alkion/domain/local_action.dart';
import 'package:alkion/sync/engine/body_format.dart';
import 'package:alkion/sync/engine/sync_engine.dart';
import 'package:alkion/sync/engine/sync_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../tool/sync_reference/reference_server.dart';
import '../engine/engine_support.dart' hide SettingFormat;
import 'measure_support.dart';

// Sync engine plan C5: the weigh-in, goal and setting formats under the
// engine, against the in-process reference server, over real stores in
// temporary directories. Test names carry the plan's acceptance IDs.

void main() {
  final phones = <Phone>[];
  final servers = <ReferenceServer>[];

  Future<ReferenceServer> serve({SyncPolicy policy = SyncPolicy.merge}) async {
    final server = await ReferenceServer.start(policy: policy);
    servers.add(server);
    return server;
  }

  Future<Phone> phone(ReferenceServer server) async {
    final phone = await Phone.open(server, formats: measure);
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

  Future<String> weighIdOn(Phone phone, String date) async =>
      (await weighRows(phone.store, date)).first['id'] as String;
  Future<String> goalIdOf(Phone phone, String muscle) async =>
      (await goalRows(phone.store, muscle)).first['id'] as String;

  Future<void> agree(Phone a, Phone b) async {
    expect(await localBodies(a), await localBodies(b));
    for (final p in [a, b]) {
      expect(await p.drift(), isEmpty);
      expect(await missingOnServer(p), isEmpty);
    }
  }

  group('round trip', () {
    test(
      'E-A32 E-A3 profile A to profile B and an edit back: the bodies '
      'are byte-equal and a device-only key never leaves the phone',
      () async {
        final server = await serve();
        final a = await phone(server);
        await weigh(a.store, '2026-01-01', '72.4');
        final gone = await weigh(a.store, '2026-01-02', '72.40');
        await weigh(
          a.store,
          '2026-01-03',
          '0072.123456789012345678901234567890',
        );
        await unweigh(a.store, gone);
        await goal(a.store, 'chest', 10);
        final back = await goal(a.store, 'back', 8);
        await dropGoal(a.store, back);
        await goal(a.store, 'Upper Back ', 40);
        await save(a.store, 'profile_name', 'Ana Ünïcode 日本');
        await save(a.store, 'unit', 'lb');
        await save(a.store, 'mode', 'light');
        await save(a.store, 'accent', 0xFFFF8A65);
        await save(a.store, 'locale', null);
        await save(a.store, 'rest_compound_seconds', 0);
        await save(a.store, 'training_muscle_targets', true);
        await save(a.store, 'body_style', 'female');
        await save(a.store, 'bodyweight_goal', 'cut');
        await save(a.store, 'notifications_explained', true);
        await save(a.store, 'exact_alarms_offered', true);
        await save(a.store, 'haptics', 'strong');

        final sent = await a.synced();
        expect(sent.firstConnection, isTrue);
        expect([sent.sent, sent.applied, sent.waiting], [15, 15, 0]);
        final wire = jsonEncode(a.api.pushes);
        for (final never in [
          'notifications_explained',
          'exact_alarms_offered',
          'haptics',
          'strong',
        ]) {
          expect(wire, isNot(contains(never)));
        }
        final held = await a.serverRecords();
        expect(held.keys.where((k) => k.startsWith('settings/')), hasLength(9));
        expect(held['bodyweight/2026-01-02']!.deleted, isTrue);
        expect(held['bodyweight/2026-01-02']!.body['weight_kg'], '72.40');
        expect(held['goals/${derivedAbd('back')}']!.deleted, isTrue);
        expect(held['goals/${derivedAbd('back')}']!.body['target_sets'], 0);
        expect(await a.drift(), isEmpty);

        final b = await phone(server);
        final got = await b.synced();
        expect([got.downloaded, got.sent, got.keptAside], [15, 0, 0]);
        expect(b.api.pushes, isEmpty);
        // The stored text of B is A's, and the canonical bodies are equal.
        expect(
          (await weighRows(b.store, '2026-01-03')).single['weight_kg'],
          '0072.123456789012345678901234567890',
        );
        expect(await stored(b.store, 'unit'), 'lb');
        expect(await stored(b.store, 'accent'), 0xFFFF8A65);
        expect(await stored(b.store, 'locale'), isNull);
        expect(await stored(b.store, 'notifications_explained'), isNull);
        expect(await stored(b.store, 'exact_alarms_offered'), isNull);
        await agree(a, b);
        // A record the server brought is no local action.
        expect(await b.rows('operations'), isEmpty);
        expect(await b.rows('sync_changes'), isEmpty);

        // An edit on B travels back, deletes and restores included.
        await later();
        await reweigh(b.store, await weighIdOn(b, '2026-01-01'), '71.9');
        await editGoal(b.store, await goalIdOf(b, 'chest'), 12);
        await save(b.store, 'mode', 'dark');
        await save(b.store, 'locale', 'it');
        final edited = await b.synced();
        expect([edited.sent, edited.applied], [4, 4]);
        final back2 = await a.synced();
        expect(back2.downloaded, 4);
        expect(
          (await weighRows(a.store, '2026-01-01')).single['weight_kg'],
          '71.9',
        );
        expect(await stored(a.store, 'mode'), 'dark');
        expect(await stored(a.store, 'locale'), 'it');
        expect((await goalRows(a.store, 'chest')).single['target_sets'], 12);
        await agree(a, b);
        // Nothing comes back as a new change.
        expect((await a.synced()).sent, 0);
        expect((await b.synced()).sent, 0);
      },
    );
  });

  group('the same thing made on two profiles', () {
    for (final policy in SyncPolicy.values) {
      test('E-A28 a muscle\'s goal made on two profiles is one record and '
          'stays editable on both (${policy.name})', () async {
        final server = await serve(policy: policy);
        final a = await phone(server);
        final b = await phone(server);
        final mine = await goal(a.store, 'chest', 10);
        final theirs = await goal(b.store, 'chest', 12);
        await goal(b.store, 'back', 8);
        await goal(a.store, 'back', 8);
        await a.synced();
        await later();
        await b.synced();
        await a.synced();
        await b.synced();
        for (final p in [a, b]) {
          expect(await p.rows('muscle_targets'), hasLength(2));
          expect((await goalRows(p.store, 'chest')).single['deleted'], 0);
        }
        expect([
          for (final k in (await a.serverRecords()).keys) k,
        ], hasLength(2));
        await agree(a, b);

        await later();
        await editGoal(b.store, theirs, 20);
        await b.synced();
        await a.synced();
        expect((await goalRow(a.store, mine))['target_sets'], 20);
        await later();
        await editGoal(a.store, mine, 21);
        await a.synced();
        await b.synced();
        expect((await goalRow(b.store, theirs))['target_sets'], 21);
        await agree(a, b);
      });

      test('E-A28 a day\'s weigh-in made on two profiles is one record and '
          'stays editable on both (${policy.name})', () async {
        final server = await serve(policy: policy);
        final a = await phone(server);
        final b = await phone(server);
        final mine = await weigh(a.store, '2026-06-01', '80.0');
        final theirs = await weigh(b.store, '2026-06-01', '80.5');
        await a.synced();
        await later();
        await b.synced();
        await a.synced();
        await b.synced();
        for (final p in [a, b]) {
          expect(await p.rows('bodyweight_logs'), hasLength(1));
        }
        expect((await a.serverRecords()).keys, ['bodyweight/2026-06-01']);
        await agree(a, b);

        await later();
        await reweigh(b.store, theirs, '81.25');
        await b.synced();
        await a.synced();
        expect((await weighRow(a.store, mine))['weight_kg'], '81.25');
        await later();
        await unweigh(a.store, mine);
        await a.synced();
        await b.synced();
        expect((await weighRow(b.store, theirs))['deleted'], 1);
        await agree(a, b);
        // Logged again on the same day on B: the deleted day is restored on
        // the server, and one row stays live on each side.
        await later();
        final again = await weigh(b.store, '2026-06-01', '79');
        await b.synced();
        await a.synced();
        for (final p in [a, b]) {
          final rows = await weighRows(p.store, '2026-06-01');
          expect(rows.where((r) => r['deleted'] == 0), hasLength(1));
        }
        expect(
          (await a.serverRecords())['bodyweight/2026-06-01']!.deleted,
          isFalse,
        );
        expect(
          (await a.serverRecords())['bodyweight/2026-06-01']!.body['weight_kg'],
          '79',
        );
        expect(again, isNotEmpty);
        expect(await a.drift(), isEmpty);
        expect(await b.drift(), isEmpty);
      });
    }

    test(
      'E-A28 several local rows for one day send one change, never two',
      () async {
        final a = await phone(await serve());
        final first = await weigh(a.store, '2026-07-01', '80');
        await later();
        final second = newId();
        await localWrite(a.store, RecordKind.bodyweight, second, {
          'date': '2026-07-01',
          'weight_kg': '81',
        });
        final deleted = newId();
        await localWrite(a.store, RecordKind.bodyweight, deleted, {
          'date': '2026-07-01',
          'weight_kg': '82',
        }, deleted: true);
        final result = await a.synced();
        expect([result.sent, result.applied], [1, 1]);
        expect(a.api.pushes.expand((p) => p), hasLength(1));
        expect(
          (await a.serverRecords())['bodyweight/2026-07-01']!.body['weight_kg'],
          '81',
        );
        expect(first, isNotEmpty);
      },
    );
  });

  group('settings', () {
    test('E-A9 a setting changed on one profile shows on the other without '
        'a restart and is not sent back', () async {
      final server = await serve();
      final a = await phone(server);
      final b = await phone(server);
      await save(a.store, 'mode', 'light');
      await save(a.store, 'unit', 'lb');
      await a.synced();
      final got = await b.synced();
      expect([got.downloaded, got.sent], [2, 0]);
      expect(await stored(b.store, 'mode'), 'light');
      expect(await stored(b.store, 'unit'), 'lb');
      await later();
      expect(
        {for (final r in b.applied) '${r.local.kind.name}/${r.local.id}'},
        {'setting/mode', 'setting/unit'},
      );
      final history = await b.rows('sync_setting_revisions');
      expect(history.map((r) => r['origin']), ['server', 'server']);
      expect(history.map((r) => r['server_version']), everyElement(isNotNull));
      // Not sent back as a new change.
      expect((await b.synced()).sent, 0);
      expect(b.api.pushes, isEmpty);
      expect(await b.changes(), isEmpty);

      await later();
      await save(a.store, 'mode', 'dark');
      await a.synced();
      b.applied.clear();
      final next = await b.synced();
      expect([next.downloaded, next.sent], [1, 0]);
      expect(await stored(b.store, 'mode'), 'dark');
      expect(b.api.pushes, isEmpty);

      await later();
      await save(b.store, 'mode', 'light');
      expect((await b.synced()).sent, 1);
      await a.synced();
      expect(await stored(a.store, 'mode'), 'light');
      expect((await a.synced()).sent, 0);
      await agree(a, b);
    });

    test('E-A3 a phone with only device-only settings sends nothing', () async {
      final a = await phone(await serve());
      await save(a.store, 'notifications_explained', true);
      await save(a.store, 'haptics', 'strong');
      final result = await a.synced();
      expect([result.sent, result.applied], [0, 0]);
      expect(a.api.pushes, isEmpty);
      expect(await a.serverRecords(), isEmpty);
    });

    test('a setting of a newer app is kept and marked, never applied or sent '
        'back; the others go on', () async {
      final server = await serve();
      final a = await phone(server);
      await save(a.store, 'mode', 'light');
      await a.synced();
      final b = await phone(server);
      await b.serverPut(SyncCollection.settings, 'future_setting_example', {
        'format': 'alkion-setting',
        'version': 1,
        'key': 'future_setting_example',
        'value': {'any': 'shape'},
      });
      final result = await b.synced();
      expect([result.downloaded, result.keptAside], [1, 1]);
      expect(await stored(b.store, 'mode'), 'light');
      expect(await b.rows('sync_setting_revisions'), hasLength(1));
      expect(await marks(b), [
        'keptAside settings/future_setting_example unknownBody',
      ]);
      await later();
      await save(b.store, 'mode', 'dark');
      expect((await b.synced()).sent, 1);
      expect(
        (await b.serverRecords())['settings/future_setting_example']!
            .body['value'],
        {'any': 'shape'},
      );
    });

    test('E-A18 A4 Use mine writes this phone\'s setting back as a '
        'new local edit', () async {
      final server = await serve();
      final a = await phone(server);
      final b = await phone(server);
      await save(a.store, 'rest_compound_seconds', 180);
      await a.synced();
      await b.synced();
      await later();
      await save(a.store, 'rest_compound_seconds', 100);
      await later();
      await save(b.store, 'rest_compound_seconds', 200);
      await b.synced();
      final lost = await a.synced();
      expect([lost.superseded, lost.downloaded], [1, 1]);
      expect(await stored(a.store, 'rest_compound_seconds'), 200);

      await later();
      expect(
        await a.useMine(SyncCollection.settings, 'rest_compound_seconds'),
        SyncRecordActionOutcome.done,
      );
      expect(await stored(a.store, 'rest_compound_seconds'), 100);
      expect((await a.rows('sync_setting_revisions')).last['origin'], 'local');
      expect((await a.synced()).sent, 1);
      await b.synced();
      expect(await stored(b.store, 'rest_compound_seconds'), 100);
      await agree(a, b);
    });
  });

  group('downloads that cannot be applied', () {
    Map<String, Object?> weight(Map<String, Object?> more) => {
      'format': 'alkion-bodyweight',
      'version': 1,
      'date': '2026-08-01',
      'weight_kg': '70',
      ...more,
    };

    test('a body with an unknown member is kept aside and the record is not '
        'sent while it stays', () async {
      final server = await serve();
      final b = await phone(server);
      await b.serverPut(
        SyncCollection.bodyweight,
        '2026-08-01',
        weight({'mood': 'good'}),
      );
      await b.serverPut(SyncCollection.goals, derivedAbd('chest'), {
        'format': 'alkion-goal',
        'version': 1,
        'muscle': 'chest',
        'target_sets': 10,
        'tempo': '3-1-1',
      });
      await b.serverPut(SyncCollection.bodyweight, '2026-08-02', {
        ...weight({}),
        'date': '2026-08-02',
      });
      final result = await b.synced();
      expect([result.downloaded, result.keptAside], [1, 2]);
      expect(await b.rows('muscle_targets'), isEmpty);
      expect((await b.rows('bodyweight_logs')).map((r) => r['date']), [
        '2026-08-02',
      ]);
      expect(await marks(b), [
        'keptAside bodyweight/2026-08-01 unknownBody',
        'keptAside goals/${derivedAbd('chest')} unknownBody',
      ]);
      // A local weigh-in of that day is not sent over the kept record.
      await weigh(b.store, '2026-08-01', '69');
      final again = await b.synced();
      expect(again.sent, 0);
      expect(
        (await b.serverRecords())['bodyweight/2026-08-01']!.body['mood'],
        'good',
      );
    });

    test('a malformed body is refused without a partial write', () async {
      final server = await serve();
      final b = await phone(server);
      await b.serverPut(
        SyncCollection.bodyweight,
        '2026-08-01',
        weight({'weight_kg': 70}),
      );
      await b.serverPut(SyncCollection.goals, derivedAbd('chest'), {
        'format': 'alkion-goal',
        'version': 1,
        'muscle': 'chest',
        'target_sets': 99,
      });
      await b.serverPut(SyncCollection.settings, 'mode', {
        'format': 'alkion-setting',
        'version': 1,
        'key': 'mode',
        'value': 'sepia',
      });
      await b.serverPut(SyncCollection.settings, 'unit', {
        'format': 'alkion-setting',
        'version': 1,
        'key': 'unit',
        'value': 'lb',
      });
      final result = await b.synced();
      expect([result.downloaded, result.keptAside], [1, 3]);
      expect(await b.rows('bodyweight_logs'), isEmpty);
      expect(await b.rows('muscle_targets'), isEmpty);
      expect(await b.rows('record_revisions'), isEmpty);
      expect(await b.rows('sync_revision_origins'), isEmpty);
      expect(await stored(b.store, 'mode'), isNull);
      expect(await stored(b.store, 'unit'), 'lb');
      expect(await marks(b), [
        'keptAside bodyweight/2026-08-01 malformedBody',
        'keptAside goals/${derivedAbd('chest')} malformedBody',
        'keptAside settings/mode malformedBody',
      ]);
      // A body of a newer version is kept like an unknown one.
      await b.serverPut(SyncCollection.bodyweight, '2026-08-03', {
        ...weight({'version': 2}),
        'date': '2026-08-03',
      });
      expect((await b.synced()).keptAside, 1);
      expect(await b.rows('bodyweight_logs'), isEmpty);
    });
  });

  group('Use mine', () {
    test(
      'E-A18 A4 a weigh-in and a goal come back as a new local edit',
      () async {
        final server = await serve();
        final a = await phone(server);
        final b = await phone(server);
        final day = await weigh(a.store, '2026-09-01', '80');
        final target = await goal(a.store, 'chest', 10);
        await a.synced();
        await b.synced();
        await later();
        await reweigh(a.store, day, '81');
        await editGoal(a.store, target, 12);
        await later();
        await reweigh(b.store, await weighIdOn(b, '2026-09-01'), '90');
        await editGoal(b.store, await goalIdOf(b, 'chest'), 14);
        await b.synced();
        final lost = await a.synced();
        expect([lost.superseded, lost.downloaded], [2, 2]);
        expect((await weighRow(a.store, day))['weight_kg'], '90');
        expect((await goalRow(a.store, target))['target_sets'], 14);

        await later();
        expect(
          await a.useMine(SyncCollection.bodyweight, '2026-09-01'),
          SyncRecordActionOutcome.done,
        );
        expect(
          await a.useMine(SyncCollection.goals, derivedAbd('chest')),
          SyncRecordActionOutcome.done,
        );
        expect((await weighRow(a.store, day))['weight_kg'], '81');
        expect((await goalRow(a.store, target))['target_sets'], 12);
        // Through the action path: a journal row for each restore.
        expect(
          (await a.rows('operations')).map((r) => r['action']),
          containsAll(['bodyweightEdit', 'targetSet']),
        );
        expect((await a.synced()).sent, 2);
        await b.synced();
        expect(
          (await weighRows(b.store, '2026-09-01')).single['weight_kg'],
          '81',
        );
        expect((await goalRows(b.store, 'chest')).single['target_sets'], 12);
        expect(
          await a.useMine(SyncCollection.bodyweight, '2026-09-01'),
          SyncRecordActionOutcome.nothingToUse,
        );
        await agree(a, b);
      },
    );

    test('A4 a weigh-in, a goal and a setting list the one value both phones '
        'changed, with both sides', () async {
      final server = await serve();
      final a = await phone(server);
      final day = await weigh(a.store, '2026-09-01', '80');
      final target = await goal(a.store, 'chest', 10);
      await save(a.store, 'rest_compound_seconds', 180);
      await a.synced();
      final b = await phone(server);
      await b.synced();
      await later();
      await reweigh(a.store, day, '81');
      await editGoal(a.store, target, 12);
      await save(a.store, 'rest_compound_seconds', 100);
      await later();
      await reweigh(b.store, await weighIdOn(b, '2026-09-01'), '90');
      await editGoal(b.store, await goalIdOf(b, 'chest'), 14);
      await save(b.store, 'rest_compound_seconds', 200);
      await b.synced();
      await a.synced();
      expect(
        [
          for (final record in await a.engine.clashes())
            for (final row in record.rows)
              [
                record.collection.name,
                row.row.kind,
                for (final field in row.changed)
                  '$field ${row.now.fields[field]} / ${row.yours.fields[field]}',
              ],
        ],
        unorderedEquals([
          ['bodyweight', 'bodyweight', 'weight_kg 90 / 81'],
          ['goals', 'muscleTarget', 'target_sets 14 / 12'],
          ['settings', 'setting', 'value 200 / 100'],
        ]),
      );
      expect(await b.engine.clashes(), isEmpty);
    });

    test('A3 the same weight written another way on each phone lists '
        'nothing', () async {
      final server = await serve();
      final a = await phone(server);
      final day = await weigh(a.store, '2026-09-01', '80');
      await a.synced();
      final b = await phone(server);
      await b.synced();
      await later();
      await reweigh(a.store, day, '81');
      await later();
      await reweigh(b.store, await weighIdOn(b, '2026-09-01'), '81.0');
      await b.synced();
      expect((await a.synced()).superseded, 1);
      expect((await weighRow(a.store, day))['weight_kg'], '81.0');
      expect(await a.engine.clashes(), isEmpty);
    });

    test('A5 A8 a weigh-in and a goal removed elsewhere come back, unless '
        'another live one took their place: then nothing is written and the '
        'answer says so', () async {
      final server = await serve();
      final a = await phone(server);
      final day = await weigh(a.store, '2026-09-01', '80');
      final target = await goal(a.store, 'chest', 10);
      await a.synced();
      final b = await phone(server);
      await b.synced();
      await later();
      await unweigh(b.store, await weighIdOn(b, '2026-09-01'));
      await dropGoal(b.store, await goalIdOf(b, 'chest'));
      await later();
      await reweigh(a.store, day, '81');
      await editGoal(a.store, target, 12);
      await b.synced();
      expect((await a.synced()).superseded, 2);
      final weight = (await a.clashesOf(
        SyncCollection.bodyweight,
        '2026-09-01',
      ))!;
      final sets = (await a.clashesOf(
        SyncCollection.goals,
        derivedAbd('chest'),
      ))!;
      expect(
        [weight.rows.single.now.deleted, sets.rows.single.now.deleted],
        [true, true],
      );

      final newer = await weigh(a.store, '2026-09-01', '85');
      final writes = (await a.rows('record_revisions')).length;
      expect(
        await a.engine.useMine(SyncCollection.bodyweight, '2026-09-01', weight),
        SyncRecordActionOutcome.placeTaken,
      );
      expect(await a.rows('record_revisions'), hasLength(writes));
      await unweigh(a.store, newer);
      for (final (collection, id, shown) in [
        (SyncCollection.bodyweight, '2026-09-01', weight),
        (SyncCollection.goals, derivedAbd('chest'), sets),
      ]) {
        expect(
          await a.engine.useMine(collection, id, shown),
          SyncRecordActionOutcome.done,
        );
      }
      final row = await weighRow(a.store, day);
      expect([row['deleted'], row['weight_kg']], [0, '81']);
      final back = await goalRow(a.store, target);
      expect([back['deleted'], back['target_sets']], [0, 12]);
      await a.synced();
      await b.synced();
      expect((await weighRows(b.store, '2026-09-01')).first['weight_kg'], '81');
      await agree(a, b);
    });

    test('A8 a goal whose muscle another live goal took says so', () async {
      final server = await serve();
      final a = await phone(server);
      final target = await goal(a.store, 'chest', 10);
      await a.synced();
      final b = await phone(server);
      await b.synced();
      await later();
      await dropGoal(b.store, await goalIdOf(b, 'chest'));
      await later();
      await editGoal(a.store, target, 12);
      await b.synced();
      await a.synced();
      final shown = await a.clashesOf(
        SyncCollection.goals,
        derivedAbd('chest'),
      );
      await goal(a.store, 'chest', 15);
      expect(
        await a.engine.useMine(
          SyncCollection.goals,
          derivedAbd('chest'),
          shown,
        ),
        SyncRecordActionOutcome.placeTaken,
      );
      expect((await goalRow(a.store, target))['deleted'], 1);
    });

    test('A3 A7 a setting: a later value from elsewhere is no loss, Keep '
        'ends a clash also after a restart, and a stale answer writes '
        'nothing', () async {
      final server = await serve();
      final a = await phone(server);
      const key = 'rest_compound_seconds';
      const settings = SyncCollection.settings;
      await save(a.store, key, 180);
      await a.synced();
      final b = await phone(server);
      await b.synced();
      await later();
      await save(b.store, key, 200);
      await b.synced();
      await a.synced();
      expect(await a.engine.clashes(), isEmpty);

      await later();
      await save(a.store, key, 100);
      await later();
      await save(b.store, key, 210);
      await b.synced();
      await a.synced();
      final shown = (await a.clashesOf(settings, key))!;
      final history = (await a.rows('sync_setting_revisions')).length;
      expect(
        await a.engine.keepCurrent(settings, key, shown),
        SyncRecordActionOutcome.done,
      );
      a.restart();
      expect((await a.synced(fullCheck: true)).sent, 0);
      expect(await a.engine.clashes(), isEmpty);
      expect(await a.rows('sync_setting_revisions'), hasLength(history));
      expect(
        await a.engine.useMine(settings, key, shown),
        SyncRecordActionOutcome.changedSinceShown,
      );
      expect(await stored(a.store, key), 210);

      // Another key of the same stored row changed meanwhile: only the
      // setting shown goes back.
      await later();
      await save(a.store, key, 110);
      await later();
      await save(b.store, key, 220);
      await b.synced();
      await a.synced();
      final again = await a.clashesOf(settings, key);
      await save(a.store, 'profile_name', 'Synthetic Name');
      expect(
        await a.engine.useMine(settings, key, again),
        SyncRecordActionOutcome.done,
      );
      expect(
        [await stored(a.store, key), await stored(a.store, 'profile_name')],
        [110, 'Synthetic Name'],
      );
    });
  });
}

/// The wire ID of the goal for [muscle].
String derivedAbd(String muscle) => derivedSyncWireId('goal:$muscle');
