import 'dart:convert';

import 'package:alkion/domain/local_action.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/store/sync_tables.dart';
import 'package:alkion/sync/bodies/measure_formats.dart';
import 'package:alkion/sync/engine/body_format.dart';
import 'package:alkion/sync/engine/canonical_json.dart';
import 'package:alkion/sync/engine/sync_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../tool/sync_reference/reference_server.dart';
import '../engine/engine_support.dart' hide SettingFormat;
import 'measure_support.dart';

// Sync engine plan C5: what the weigh-in, goal and setting formats read and
// accept, checked against the protocol's examples, schema rules and
// published vector, over real stores in temporary directories.

void main() {
  late ReferenceServer server;
  final phones = <Phone>[];

  setUp(() async {
    server = await ReferenceServer.start();
  });
  tearDown(() async {
    for (final phone in phones) {
      await phone.close();
    }
    phones.clear();
    await server.close();
  });

  Future<Phone> phone() async {
    final phone = await Phone.open(server, formats: measure);
    phones.add(phone);
    return phone;
  }

  /// Hands [body] to [format] as a server record, inside the store's
  /// server-record scope as the engine does.
  Future<SyncApplyResult> incoming(
    Phone p,
    SyncBodyFormat<LocalTransaction> format,
    String wireId,
    Map<String, Object?> body, {
    String? localId,
    bool deleted = false,
    String version = 'v9',
    String editedAt = '2026-12-21T10:00:00.000Z',
  }) => p.storage.transaction(
    (sync, tx) => sync.asServerRecord(
      p.account,
      format.collection,
      wireId,
      version,
      DateTime.now(),
      () => format.apply(
        tx,
        sync,
        p.engine.ids,
        SyncIncomingRecord(
          wireId: wireId,
          version: version,
          deleted: deleted,
          editedAt: editedAt,
          body: body,
        ),
        localId: localId,
      ),
    ),
  );

  /// What a refusal of [body] by [format] is, through `check`.
  KeptAsideReason? refusal(
    SyncBodyFormat<LocalTransaction> format,
    Map<String, Object?> body,
  ) => format.check(body)?.reason;

  group('protocol examples and vector', () {
    test('E-A28 derived goal IDs equal the published vector, from the muscle '
        'exactly as stored', () async {
      expect(
        derivedSyncWireId('goal:example-muscle'),
        'abd2cecf-f490-5421-94f1-96ea07434ded',
      );
      final p = await phone();
      final id = await goal(p.store, 'example-muscle', 12);
      final format = p.format<GoalFormat>();
      final built = await p.built(SyncLocalKind.muscleTarget, id);
      expect(built!.wireId, 'abd2cecf-f490-5421-94f1-96ea07434ded');
      // No normalisation: case and spacing make another goal.
      final upper = await goal(p.store, 'Example-Muscle', 5);
      final spaced = await goal(p.store, 'example muscle ', 5);
      final ids = {
        for (final local in [id, upper, spaced])
          (await p.built(SyncLocalKind.muscleTarget, local))!.wireId,
      };
      expect(ids, hasLength(3));
      expect(
        (await p.built(SyncLocalKind.muscleTarget, spaced))!.wireId,
        derivedSyncWireId('goal:example muscle '),
      );
      expect(format.collection.name, 'goals');
    });

    test('valid example bodies are accepted and invalid ones are malformed, '
        'as the schemas say', () async {
      final p = await phone();
      final bodyweight = p.format<BodyweightFormat>();
      final goals = p.format<GoalFormat>();
      final settings = p.format<SettingFormat>();
      expect(bodyweight.check(example('body-bodyweight.valid.json')), isNull);
      expect(goals.check(example('body-goals.valid.json')), isNull);
      expect(settings.check(example('body-settings.valid.json')), isNull);
      expect(settings.check(example('body-settings.valid.2.json')), isNull);
      // A key of a newer app is valid, kept and not applied (7.6).
      expect(
        refusal(settings, example('body-settings.valid.3.json')),
        KeptAsideReason.unknownBody,
      );
      expect(
        refusal(bodyweight, example('body-bodyweight.invalid.json')),
        KeptAsideReason.malformedBody,
      );
      expect(
        refusal(goals, example('body-goals.invalid.json')),
        KeptAsideReason.malformedBody,
      );
      expect(
        refusal(settings, example('body-settings.invalid.json')),
        KeptAsideReason.malformedBody,
      );
      expect(
        refusal(settings, example('body-settings.invalid.2.json')),
        KeptAsideReason.malformedBody,
      );
    });

    test('read builds exactly the example bodies', () async {
      final p = await phone();
      final day = await weigh(p.store, '2026-03-15', '72.4');
      final muscle = await goal(p.store, 'example-muscle', 12);
      await save(p.store, 'unit', 'lb');
      await save(p.store, 'locale', null);

      final weight = await p.built(SyncLocalKind.bodyweight, day);
      expect(weight!.wireId, '2026-03-15');
      expect(weight.deleted, isFalse);
      expect(
        canonicalJson(weight.body),
        canonicalJson(example('body-bodyweight.valid.json')),
      );
      final target = await p.built(SyncLocalKind.muscleTarget, muscle);
      expect(
        canonicalJson(target!.body),
        canonicalJson(example('body-goals.valid.json')),
      );
      final unit = await p.built(SyncLocalKind.setting, 'unit');
      expect(unit!.wireId, 'unit');
      expect(
        canonicalJson(unit.body),
        canonicalJson(example('body-settings.valid.json')),
      );
      final locale = await p.built(SyncLocalKind.setting, 'locale');
      expect(
        canonicalJson(locale!.body),
        canonicalJson(example('body-settings.valid.2.json')),
      );
    });

    test('every body read produces satisfies the schema rules, for deleted '
        'records and awkward values too', () async {
      final p = await phone();
      final a = await weigh(p.store, '2026-01-01', '70');
      final b = await weigh(p.store, '2026-01-02', '+0071.250');
      await weigh(p.store, '2026-01-03', '-0.0');
      await unweigh(p.store, a);
      final live = await goal(p.store, 'chest', 40);
      final gone = await goal(p.store, 'back', 8);
      await dropGoal(p.store, gone);
      await save(p.store, 'profile_name', 'Ana Ünïcode 日本');
      await save(p.store, 'accent', 0xFFFF8A65);
      await save(p.store, 'rest_compound_seconds', 0);
      await save(p.store, 'training_muscle_targets', true);
      await save(p.store, 'locale', 'de');
      var checked = 0;
      final all = await localBodies(p);
      for (final entry in all.entries) {
        final collection = entry.key.split('/').first;
        final json = entry.value.substring(entry.value.indexOf(' ') + 1);
        final body = jsonDecode(json) as Map<String, Object?>;
        expect(schemaProblems(collection, body), isEmpty, reason: entry.key);
        checked++;
      }
      expect(checked, 10);
      expect(b, isNotEmpty);
      expect(live, isNotEmpty);
    });
  });

  group('weigh-ins', () {
    test('E-A32 the weight is the stored decimal text, carried verbatim, '
        'with no number or conversion anywhere', () async {
      final p = await phone();
      final texts = [
        '72.4',
        '72.40',
        '0072.4',
        '+72.4',
        '-0.0',
        '0',
        '72.123456789012345678901234567890',
        '123456789012345678901234567890.5',
        '0.1',
        '0.30000000000000004',
      ];
      final b = await phone();
      for (final (i, text) in texts.indexed) {
        final date = '2026-02-${(i + 1).toString().padLeft(2, '0')}';
        final id = await weigh(p.store, date, text);
        final built = (await p.built(SyncLocalKind.bodyweight, id))!;
        expect(built.body['weight_kg'], text);
        // Applied on an empty profile, read back: the same body.
        final result = await incoming(
          b,
          b.format<BodyweightFormat>(),
          date,
          built.body,
        );
        expect(result, isA<SyncApplied>());
        final copy = (await weighRows(b.store, date)).single;
        expect(copy['weight_kg'], text);
        expect(
          canonicalJson(
            (await b.built(
              SyncLocalKind.bodyweight,
              copy['id'] as String,
            ))!.body,
          ),
          canonicalJson(built.body),
        );
      }
    });

    test('a weight the store cannot read as a decimal travels as null and '
        'the stored text stays', () async {
      final p = await phone();
      final day = await weigh(p.store, '2026-03-01', '70');
      final odd = <String, String?>{
        '2026-03-02': '',
        '2026-03-03': 'heavy',
        '2026-03-04': '72,4',
        '2026-03-05': null,
        '2026-03-06': ' 72.4',
      };
      final ids = <String, String>{};
      for (final MapEntry(:key, :value) in odd.entries) {
        final id = newId();
        ids[key] = id;
        await localWrite(p.store, RecordKind.bodyweight, id, {
          'date': key,
          'weight_kg': value,
        });
      }
      for (final MapEntry(:key, :value) in ids.entries) {
        final built = (await p.built(SyncLocalKind.bodyweight, value))!;
        expect(built.body['weight_kg'], isNull, reason: key);
        expect(schemaProblems('bodyweight', built.body), isEmpty);
      }
      // A server body that says the same (null) leaves the stored text.
      final id = ids['2026-03-03']!;
      final before = await weighRow(p.store, id);
      final result =
          await incoming(p, p.format<BodyweightFormat>(), '2026-03-03', {
            'format': 'alkion-bodyweight',
            'version': 1,
            'date': '2026-03-03',
            'weight_kg': null,
          }, localId: id);
      expect((result as SyncApplied).localId, id);
      final after = await weighRow(p.store, id);
      expect(
        [after['weight_kg'], after['revision']],
        ['heavy', before['revision']],
      );
      expect(day, isNotEmpty);
    });

    test('E-A28 one local row speaks for a day: the live one, else the most '
        'recently edited; the others never travel', () async {
      final p = await phone();
      const date = '2026-04-10';
      final first = await weigh(p.store, date, '80');
      await later();
      // The store can hold a second live row of one day (an old import).
      final second = newId();
      await localWrite(p.store, RecordKind.bodyweight, second, {
        'date': date,
        'weight_kg': '81',
      });
      await later();
      final third = newId();
      await localWrite(p.store, RecordKind.bodyweight, third, {
        'date': date,
        'weight_kg': '82',
      }, deleted: true);
      final format = p.format<BodyweightFormat>();
      Future<List<String?>> speakers() async => [
        for (final id in [first, second, third])
          (await p.built(SyncLocalKind.bodyweight, id))?.body['weight_kg']
              as String?,
      ];
      Future<String?> wireOf(String id) =>
          p.storage.transaction((sync, tx) => format.wireIdOf(tx, id));
      Future<String?> localFor() =>
          p.storage.transaction((sync, tx) => format.localIdFor(tx, date));

      // Two live rows: the most recently edited live one.
      expect(await speakers(), [null, '81', null]);
      expect(await localFor(), second);
      expect(
        [
          for (final id in [first, second, third]) await wireOf(id),
        ],
        [date, date, date],
      );
      // An edit of the other live row makes it the speaker.
      await later();
      await reweigh(p.store, first, '80.5');
      expect(await speakers(), ['80.5', null, null]);
      // Only deleted rows left: the most recently edited one.
      await later();
      await unweigh(p.store, second);
      await later();
      await unweigh(p.store, first);
      expect(await speakers(), ['80.5', null, null]);
      expect(await localFor(), first);
      final deleted = (await p.built(SyncLocalKind.bodyweight, first))!;
      expect(deleted.deleted, isTrue);
      // A body of a deleted weigh-in keeps its last weight.
      expect(deleted.body['weight_kg'], '80.5');
    });

    test('a row whose day is not a calendar day stays local', () async {
      final p = await phone();
      for (final date in ['2026-02-30', 'yesterday', '2026-2-3', '']) {
        final id = newId();
        await localWrite(p.store, RecordKind.bodyweight, id, {
          'date': date,
          'weight_kg': '70',
        });
        expect(await p.built(SyncLocalKind.bodyweight, id), isNull);
        expect(
          await p.storage.transaction(
            (sync, tx) => p.format<BodyweightFormat>().wireIdOf(tx, id),
          ),
          isNull,
          reason: date,
        );
      }
      expect(await localBodies(p), isEmpty);
    });

    test('apply is strict and writes nothing when it refuses', () async {
      final p = await phone();
      final format = p.format<BodyweightFormat>();
      Map<String, Object?> body([Map<String, Object?> more = const {}]) => {
        'format': 'alkion-bodyweight',
        'version': 1,
        'date': '2026-05-01',
        'weight_kg': '70.5',
        ...more,
      };
      final refused = <(Map<String, Object?>, KeptAsideReason, String)>[
        (body({'mood': 'ok'}), KeptAsideReason.unknownBody, 'unknown member'),
        (
          body({
            'legacy': {'a': 1},
          }),
          KeptAsideReason.unknownBody,
          'legacy',
        ),
        (body({'version': 2}), KeptAsideReason.unknownBody, 'version 2'),
        (body({'weight_kg': 70.5}), KeptAsideReason.malformedBody, 'float'),
        (body({'weight_kg': '7e1'}), KeptAsideReason.malformedBody, 'exp'),
        (body({'weight_kg': '70.'}), KeptAsideReason.malformedBody, 'dot'),
        (body({'date': '2026-02-30'}), KeptAsideReason.malformedBody, 'day'),
        (body({'date': 20260501}), KeptAsideReason.malformedBody, 'date type'),
        (body({'created_at': 5}), KeptAsideReason.malformedBody, 'created'),
        (
          body({'created_at': 'x' * 65}),
          KeptAsideReason.malformedBody,
          'created long',
        ),
        (body({'format': 'alkion-goal'}), KeptAsideReason.malformedBody, 'fmt'),
        (body({'version': '1'}), KeptAsideReason.malformedBody, 'version type'),
        (
          {'format': 'alkion-bodyweight', 'version': 1, 'date': '2026-05-01'},
          KeptAsideReason.malformedBody,
          'no weight',
        ),
        (body({'date': '2026-05-02'}), KeptAsideReason.malformedBody, 'id'),
      ];
      for (final (candidate, reason, name) in refused) {
        final result = await incoming(p, format, '2026-05-01', candidate);
        expect(result, isA<SyncApplyRefused>(), reason: name);
        expect((result as SyncApplyRefused).reason, reason, reason: name);
      }
      expect(await p.rows('bodyweight_logs'), isEmpty);
      expect(await p.rows('record_revisions'), isEmpty);
      expect(await p.rows('sync_revision_origins'), isEmpty);
      // A null weight, a stored creation time and a deleted record apply.
      final ok = await incoming(
        p,
        format,
        '2026-05-01',
        body({'weight_kg': null, 'created_at': '2026-05-01T07:00:00+02:00'}),
      );
      final id = (ok as SyncApplied).localId;
      final row = await weighRow(p.store, id);
      expect(
        [row['weight_kg'], row['created_at'], row['deleted']],
        [null, '2026-05-01T07:00:00+02:00', 0],
      );
      final gone = await incoming(
        p,
        format,
        '2026-05-01',
        body(),
        localId: id,
        deleted: true,
      );
      expect((gone as SyncApplied).localId, id);
      final after = await weighRow(p.store, id);
      expect(
        [after['weight_kg'], after['deleted'], after['revision']],
        ['70.5', 1, 2],
      );
      expect(await p.rows('sync_revision_origins'), hasLength(2));
      expect(await p.rows('operations'), isEmpty);
    });
  });

  group('goals', () {
    test(
      'a deleted goal holds 0 and a live one 1 to 40; others stay local',
      () async {
        final p = await phone();
        final live = await goal(p.store, 'chest', 40);
        final gone = await goal(p.store, 'back', 8);
        await dropGoal(p.store, gone);
        expect(
          (await p.built(
            SyncLocalKind.muscleTarget,
            live,
          ))!.body['target_sets'],
          40,
        );
        final deleted = (await p.built(SyncLocalKind.muscleTarget, gone))!;
        expect([deleted.deleted, deleted.body['target_sets']], [true, 0]);
        // Rows a goal screen cannot write (an import) are not representable.
        for (final (muscle, sets) in [
          ('legs', 41),
          ('arms', 0),
          ('neck', null),
          ('   ', 5),
          ('m' * 201, 5),
        ]) {
          final id = newId();
          await localWrite(p.store, RecordKind.muscleTarget, id, {
            'muscle': muscle,
            'target_sets': sets,
          });
          expect(
            await p.built(SyncLocalKind.muscleTarget, id),
            isNull,
            reason: '$muscle $sets',
          );
        }
      },
    );

    test('E-A28 one row speaks for a muscle: the live one, else the most '
        'recently edited', () async {
      final p = await phone();
      final first = await goal(p.store, 'chest', 10);
      await later();
      final second = newId();
      await localWrite(p.store, RecordKind.muscleTarget, second, {
        'muscle': 'chest',
        'target_sets': 12,
      });
      Future<List<Object?>> sets() async => [
        for (final id in [first, second])
          (await p.built(SyncLocalKind.muscleTarget, id))?.body['target_sets'],
      ];
      expect(await sets(), [null, 12]);
      await later();
      await localWrite(
        p.store,
        RecordKind.muscleTarget,
        second,
        {},
        deleted: true,
      );
      expect(await sets(), [10, null]);
      await later();
      await localWrite(p.store, RecordKind.muscleTarget, first, {
        'target_sets': 0,
      }, deleted: true);
      expect(await sets(), [0, null]);
      final format = p.format<GoalFormat>();
      expect(
        await p.storage.transaction(
          (sync, tx) => format.localIdFor(tx, derivedSyncWireId('goal:chest')),
        ),
        first,
      );
      expect(
        await p.storage.transaction(
          (sync, tx) => format.localIdFor(tx, derivedSyncWireId('goal:legs')),
        ),
        isNull,
      );
    });

    test('apply is strict and writes nothing when it refuses', () async {
      final p = await phone();
      final format = p.format<GoalFormat>();
      final wire = derivedSyncWireId('goal:chest');
      Map<String, Object?> body([Map<String, Object?> more = const {}]) => {
        'format': 'alkion-goal',
        'version': 1,
        'muscle': 'chest',
        'target_sets': 12,
        ...more,
      };
      final refused = <(Map<String, Object?>, KeptAsideReason, String)>[
        (body({'note': 'x'}), KeptAsideReason.unknownBody, 'unknown member'),
        (
          body({'legacy': <String, Object?>{}}),
          KeptAsideReason.unknownBody,
          'legacy',
        ),
        (body({'version': 3}), KeptAsideReason.unknownBody, 'version'),
        (body({'target_sets': 41}), KeptAsideReason.malformedBody, 'high'),
        (body({'target_sets': -1}), KeptAsideReason.malformedBody, 'negative'),
        (body({'target_sets': 0}), KeptAsideReason.malformedBody, 'live zero'),
        (body({'target_sets': 12.0}), KeptAsideReason.malformedBody, 'double'),
        (body({'target_sets': '12'}), KeptAsideReason.malformedBody, 'text'),
        (body({'muscle': ' '}), KeptAsideReason.malformedBody, 'blank'),
        (body({'muscle': 'back'}), KeptAsideReason.malformedBody, 'other id'),
        (body({'muscle': 7}), KeptAsideReason.malformedBody, 'muscle type'),
      ];
      for (final (candidate, reason, name) in refused) {
        final result = await incoming(p, format, wire, candidate);
        expect((result as SyncApplyRefused).reason, reason, reason: name);
      }
      expect(await p.rows('muscle_targets'), isEmpty);
      expect(await p.rows('record_revisions'), isEmpty);
      // A deleted record holds 0; applied it is a deleted local row.
      final gone = await incoming(
        p,
        format,
        wire,
        body({'target_sets': 0}),
        deleted: true,
      );
      final id = (gone as SyncApplied).localId;
      expect((await goalRow(p.store, id))['deleted'], 1);
      final back = await incoming(p, format, wire, body(), localId: id);
      expect((back as SyncApplied).localId, id);
      final row = await goalRow(p.store, id);
      expect([row['deleted'], row['target_sets'], row['revision']], [0, 12, 2]);
    });
  });

  group('settings', () {
    test('E-A3 exactly the protocol\'s keys are synced, from the stored '
        'rows, and nothing else', () async {
      expect(syncedSettingKeys.keys.toSet(), {
        'profile_name',
        'unit',
        'mode',
        'accent',
        'locale',
        'body_style',
        'rest_compound_seconds',
        'rest_isolation_seconds',
        'training_rep_entry',
        'training_rir_controls',
        'training_muscle_targets',
        'bodyweight_goal',
      });
      final p = await phone();
      await save(p.store, 'notifications_explained', true);
      await save(p.store, 'haptics', 'strong');
      await save(p.store, 'mode', 'light');
      final format = p.format<SettingFormat>();
      expect(await localBodies(p), {
        'settings/mode':
            'false ${canonicalJson({'format': 'alkion-setting', 'version': 1, 'key': 'mode', 'value': 'light'})}',
      });
      for (final key in ['notifications_explained', 'haptics']) {
        expect(await p.built(SyncLocalKind.setting, key), isNull);
        expect(
          await p.storage.transaction((sync, tx) => format.wireIdOf(tx, key)),
          isNull,
        );
        expect(
          await p.storage.transaction((sync, tx) => format.localIdFor(tx, key)),
          isNull,
        );
      }
    });

    test('the body holds the latest history value and its edit time; a '
        'value outside the protocol stays local', () async {
      final p = await phone();
      await save(p.store, 'accent', 0xFFFF8A65);
      await later();
      await save(p.store, 'accent', 4294967295);
      final accent = (await p.built(SyncLocalKind.setting, 'accent'))!;
      expect(accent.body['value'], 4294967295);
      final history = await p.storage.read((s) => s.settingHistory('accent'));
      expect(history, hasLength(2));
      expect(accent.editedAt, history.last.editedAt);
      for (final (key, value) in [
        ('unit', 'stone'),
        ('mode', 'sepia'),
        ('locale', 'pt-BR'),
        ('accent', -1),
        ('rest_isolation_seconds', -5),
        ('training_muscle_targets', 'yes'),
        ('profile_name', 'x' * 201),
        ('bodyweight_goal', 'shred'),
      ]) {
        await save(p.store, key, value);
        expect(await p.built(SyncLocalKind.setting, key), isNull, reason: key);
      }
    });

    test('apply writes the row with the row\'s revision and a server history '
        'revision; refusals write nothing', () async {
      final p = await phone();
      final format = p.format<SettingFormat>();
      Map<String, Object?> body(String key, Object? value) => {
        'format': 'alkion-setting',
        'version': 1,
        'key': key,
        'value': value,
      };
      await save(p.store, 'notifications_explained', true);
      await save(p.store, 'mode', 'dark');
      final before = await p.rows('local_state');

      final refused = <(Map<String, Object?>, KeptAsideReason, String)>[
        (
          {...body('mode', 'light'), 'extra': 1},
          KeptAsideReason.unknownBody,
          'unknown member',
        ),
        (
          {...body('mode', 'light'), 'version': 2},
          KeptAsideReason.unknownBody,
          'version',
        ),
        (body('mode', 'sepia'), KeptAsideReason.malformedBody, 'value'),
        (body('accent', 1.5), KeptAsideReason.malformedBody, 'float'),
        (
          body('notifications_explained', true),
          KeptAsideReason.malformedBody,
          'device',
        ),
        (
          body('future_setting_example', {'any': 'shape'}),
          KeptAsideReason.unknownBody,
          'future',
        ),
        (body('Mode', 'light'), KeptAsideReason.malformedBody, 'key'),
        (
          {'format': 'alkion-setting', 'version': 1, 'key': 'mode'},
          KeptAsideReason.malformedBody,
          'no value',
        ),
      ];
      for (final (candidate, reason, name) in refused) {
        final key = candidate['key'] is String
            ? candidate['key']! as String
            : 'mode';
        final result = await incoming(
          p,
          format,
          key,
          candidate,
          localId: 'mode',
        );
        expect((result as SyncApplyRefused).reason, reason, reason: name);
      }
      expect(await p.rows('local_state'), before);
      expect(await p.rows('sync_setting_revisions'), hasLength(1));

      final applied = await incoming(
        p,
        format,
        'mode',
        body('mode', 'light'),
        localId: 'mode',
        version: 'v7',
        editedAt: '2026-12-20T09:30:00.123Z',
      );
      expect((applied as SyncApplied).localId, 'mode');
      expect(await stored(p.store, 'mode'), 'light');
      // The device-only key and the others of the row stay.
      expect(await stored(p.store, 'notifications_explained'), true);
      final history = await p.rows('sync_setting_revisions');
      expect(history.last['origin'], 'server');
      expect(history.last['server_version'], 'v7');
      expect(history.last['edited_at'], '2026-12-20T09:30:00.123Z');
      expect(history.last['value_json'], '"light"');
      // The same value again writes nothing.
      final revision = (await p.rows(
        'local_state',
      )).firstWhere((r) => r['state_key'] == 'settings')['revision'];
      await incoming(
        p,
        format,
        'mode',
        body('mode', 'light'),
        localId: 'mode',
        version: 'v8',
      );
      expect(await p.rows('sync_setting_revisions'), hasLength(2));
      expect(
        (await p.rows(
          'local_state',
        )).firstWhere((r) => r['state_key'] == 'settings')['revision'],
        revision,
      );
      // The unit lives in its own row.
      await incoming(p, format, 'unit', body('unit', 'lb'), localId: 'unit');
      expect(await stored(p.store, 'unit'), 'lb');
      // A key the phone never saved is written too, with the row created.
      await incoming(
        p,
        format,
        'locale',
        body('locale', null),
        localId: 'locale',
      );
      expect(
        (await p.rows('sync_setting_revisions')).last['value_json'],
        'null',
      );
      expect(await p.rows('operations'), isEmpty);
    });
  });
}
