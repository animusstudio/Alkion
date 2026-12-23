import 'dart:math';

import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/day_template_repository.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/data/exercise_repository.dart';
import 'package:alkion/domain/local_action.dart';
import 'package:alkion/domain/supersets.dart';
import 'package:alkion/sync/bodies/all_formats.dart';
import 'package:alkion/sync/engine/clashes.dart';
import 'package:alkion/sync/engine/sync_engine.dart';
import 'package:alkion/sync/engine/sync_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../tool/sync_reference/reference_server.dart';
import '../../support/finished_catalog_workout.dart';
import '../../support/synthetic_catalog.dart';
import '../engine/engine_support.dart';
import 'record_support.dart';

// What Use mine does to the supersets of a day or workout (supersets S3 and
// S17, use my values plan D6), on two phones. The exercises are A to E: an
// item each, or two sets each. Synthetic data only.

void main() {
  late ReferenceServer server;
  late Phone a, b;
  final bundle = syntheticCatalogBundle();
  const letters = 'ABCDE';
  late List<CatalogOwnedSelection> exercises;

  /// The exercises by letter, as the clash names them.
  late Map<String, String> names;
  var records = 0;

  setUp(() async {
    server = await ReferenceServer.start(policy: SyncPolicy.merge);
    a = await Phone.open(server, formats: syncBodyFormats);
    exercises = [
      for (final variant in [
        SyntheticVariant.curl,
        SyntheticVariant.preacherCurl,
        SyntheticVariant.cableCurl,
        SyntheticVariant.standingPress,
        SyntheticVariant.seatedPress,
      ])
        await seedCatalogExercise(a.store, bundle, variant),
    ];
    names = {
      for (final row in await a.store.getAll('SELECT id,name FROM exercises'))
        for (final (index, of) in exercises.indexed)
          if (of.selection.exerciseId == row['id'])
            row['name'] as String: letters[index],
    };
    expect(names, hasLength(5));
    await a.synced();
    b = await Phone.open(server, formats: syncBodyFormats);
    await b.synced();
  });
  tearDown(() async {
    await a.close();
    await b.close();
    await server.close();
  });

  /// The letters by the exercise IDs of [p], which each phone makes.
  Future<Map<Object?, String>> lettersOf(Phone p) async => {
    for (final row in await p.store.getAll('SELECT id,name FROM exercises'))
      row['id']: ?names[row['name']],
  };

  /// The live exercises of [record] on [p] in their order, with their rows.
  Future<Map<String, List<Map<String, dynamic>>>> stored(
    Phone p,
    _Record record,
  ) async {
    final rows = await p.store.getAll(
      'SELECT * FROM ${record.table} WHERE ${record.owner}=? AND deleted=0 '
      'ORDER BY ${record.place},id',
      [record.id],
    );
    final of = await lettersOf(p);
    final found = <String, List<Map<String, dynamic>>>{};
    for (final row in rows) {
      (found[of[row['exercise_id']]!] ??= []).add(row);
    }
    return found;
  }

  /// The supersets as the app reads them, `['AB', 'CD']`.
  Future<List<String>> supersets(Phone p, _Record record) async {
    final of = await lettersOf(p);
    if (record.workout) {
      final sets = await SessionRepository.local(
        p.store,
      ).setsForSession(record.id);
      return [
        for (final superset in setSupersets(sets))
          [
            for (final block in superset.blocks)
              of[sets.firstWhere((s) => s.blockId == block).exerciseId],
          ].join(),
      ];
    }
    final day = (await DayTemplateRepository.local(p.store).byId(record.id))!;
    return [
      for (final superset in slotSupersets(day.slots))
        [for (final slot in superset.blocks) of[slot.exerciseId]].join(),
    ];
  }

  /// Saves [record] as an editor does: its exercises in [order] (one left
  /// out is removed), the IDs of [join] on them and none that forms nothing,
  /// and the value of those in [value].
  Future<void> save(
    Phone p,
    _Record record, {
    String? order,
    Map<String, String?> join = const {},
    Map<String, int> value = const {},
  }) async {
    final held = await stored(p, record);
    final kept = order?.split('') ?? held.keys.toList();
    final ids = {
      for (final letter in kept)
        letter: join.containsKey(letter)
            ? join[letter]
            : held[letter]!.first['superset_id'] as String?,
    };
    final formed = readSupersets(
      kept,
      block: (letter) => letter,
      supersetId: (letter) => ids[letter],
    ).byBlock;
    LocalRef ref(Map<String, dynamic> row) =>
        LocalRef(p.store.profileId, record.kind, row['id'] as String);
    var place = 0;
    await rawEdit(
      p.store,
      LocalRef(p.store.profileId, record.ownerKind, record.id),
      record.action,
      [
        for (final letter in kept)
          for (final (index, row) in held[letter]!.indexed)
            (
              ref(row),
              {
                record.place: ++place,
                'superset_id': formed[letter]?.id,
                if (index == 0 && value[letter] != null)
                  record.value: value[letter],
              },
              false,
            ),
        for (final MapEntry(key: letter, value: rows) in held.entries)
          if (!kept.contains(letter))
            for (final row in rows) (ref(row), const {}, true),
      ],
    );
  }

  /// A new day or workout of the first exercises on both phones, one for
  /// each of [ids], the start of its row IDs, which decide a tie of places.
  Future<_Record> start(
    List<String> ids, {
    required bool workout,
    Map<String, String?> join = const {},
  }) async {
    final chosen = exercises.take(ids.length).toList();
    final _Record record;
    if (workout) {
      record = _Record('w${++records}', workout: true);
      await finishCatalogWorkout(a.store, record.id, DateTime(2026, 12, 7), [
        for (final of in chosen)
          for (final reps in ['8', '7']) (of, '60', reps, false),
      ]);
    } else {
      final days = DayTemplateRepository.local(a.store);
      final known = {for (final day in await days.allDays()) day.id};
      await days.saveDay(
        draft: DayDraft(
          name: 'Synthetic day ${++records}',
          slots: [
            for (final of in chosen)
              SlotDraft(
                exerciseId: of.exercise.id,
                workSets: 3,
                catalog: of.selection,
              ),
          ],
        ),
      );
      record = _Record(
        (await days.allDays()).singleWhere((d) => !known.contains(d.id)).id,
        workout: false,
      );
    }
    final held = await stored(a, record);
    await rawEdit(
      a.store,
      LocalRef(a.store.profileId, record.ownerKind, record.id),
      record.action,
      [
        for (final (index, rows) in held.values.indexed)
          for (final (number, row) in rows.indexed) ...[
            (
              LocalRef(
                a.store.profileId,
                record.kind,
                '${ids[index]}$number-${record.id}',
              ),
              projectionFields(row),
              false,
            ),
            (
              LocalRef(a.store.profileId, record.kind, row['id'] as String),
              const {},
              true,
            ),
          ],
      ],
    );
    if (join.isNotEmpty) await save(a, record, join: join);
    await a.synced();
    await b.synced();
    await later();
    return record;
  }

  Future<void> meet() async {
    await b.synced();
    await a.synced();
    await b.synced();
    await later();
  }

  Future<int?> valueOf(Phone p, _Record record, String letter) async =>
      (await stored(p, record))[letter]?.first[record.value] as int?;

  Future<SyncRecordClashes?> clashes(Phone p, _Record record) =>
      p.clashesOf(record.collection, record.id);

  /// Use mine on [p] keeps what was shown: every superset that changes is
  /// named and no other, no ID joins nothing, and both phones then agree.
  /// What the Superset line says, `now | yours`, or null for none.
  Future<String?> useMine(Phone p, _Record record, {String? reason}) async {
    final before = await supersets(p, record);
    final shown = await clashes(p, record);
    expect(shown, isNotNull, reason: reason);
    expect(
      await p.useMine(record.collection, record.id),
      SyncRecordActionOutcome.done,
      reason: reason,
    );
    final after = await supersets(p, record);
    String told(List<List<String?>> supersets) =>
        [for (final s in supersets) s.map((n) => names[n]).join()].join(' ');
    final line = switch (shown!.supersets) {
      final s? => '${told(s.now)} | ${told(s.yours)}',
      null => null,
    };
    expect(
      line,
      '$before' == '$after'
          ? isNull
          : '${before.join(' ')} | ${after.join(' ')}',
      reason: reason,
    );
    final joined = after.join();
    for (final MapEntry(key: letter, value: rows) in (await stored(
      p,
      record,
    )).entries) {
      expect(
        {for (final row in rows) row['superset_id'] != null},
        {joined.contains(letter)},
        reason: '$reason: $letter in $after',
      );
    }
    expect(await clashes(p, record), isNull, reason: reason);
    await p.synced();
    await a.synced();
    await b.synced();
    expect(await supersets(a, record), after, reason: reason);
    expect(await supersets(b, record), after, reason: reason);
    expect(await recordBodies(a), await recordBodies(b), reason: reason);
    return line;
  }

  for (final workout in [false, true]) {
    final what = workout ? 'workout' : 'day';

    test('S17 a $what whose superset both phones have under another ID keeps '
        'it, and no line is about it', () async {
      final record = await start(
        ['1', '2', '3'],
        workout: workout,
        join: {'A': 'x', 'B': 'x'},
      );
      await save(a, record, value: {'A': 5});
      await later();
      await save(b, record, join: {'A': null, 'B': null});
      await save(b, record, join: {'A': 'y', 'B': 'y'});
      await meet();
      expect((await clashes(a, record))!.rows.single.changed, {record.value});
      expect(await useMine(a, record), isNull);
      expect(await valueOf(b, record, 'A'), 5);
      expect(await supersets(b, record), ['AB']);
    });

    for (final (ids, order) in [
      (['1', '2', '3'], 'ABC'),
      (['1', '3', '2'], 'ACB'),
    ]) {
      test('S17 a removed exercise that comes back to a $what ends the '
          'superset it lands in and says so: $order', () async {
        final record = await start(ids, workout: workout);
        await save(a, record, value: {'B': 5});
        await later();
        await save(b, record, order: 'AC', join: {'A': 'y', 'C': 'y'});
        await meet();
        expect(await supersets(a, record), ['AC']);
        final line = await useMine(a, record);
        final rows = await stored(a, record);
        expect(rows.keys.join(), order);
        expect(await valueOf(b, record, 'B'), 5);
        // Beside it, the other phone's superset is left alone.
        expect(line, order == 'ABC' ? 'AC | ' : null);
      });

      test('S17 a removed exercise that comes back to a $what goes back to '
          'its superset: $order', () async {
        final record = await start(
          ids,
          workout: workout,
          join: {'A': 'x', 'B': 'x', 'C': 'x'},
        );
        await save(a, record, value: {'B': 5});
        await later();
        await save(b, record, order: 'AC', join: {'A': 'y', 'C': 'y'});
        await meet();
        expect(await useMine(a, record), 'AC | $order');
      });

      test('S17 the user\'s own superset in a $what comes back whole, also an '
          'exercise the other phone alone had taken out: $order', () async {
        final record = await start(
          ids,
          workout: workout,
          join: {'A': 'x', 'B': 'x'},
        );
        await save(a, record, join: {'C': 'x'}, value: {'A': 5});
        await later();
        await save(b, record, join: {'A': null, 'B': null}, value: {'A': 4});
        await meet();
        expect(await supersets(a, record), isEmpty);
        expect(await useMine(a, record), ' | ABC');
      });
    }

    test('S17 a changed value in a $what leaves the other phone\'s superset '
        'alone', () async {
      final record = await start(
        ['1', '2', '3', '4'],
        workout: workout,
        join: {'B': 'x', 'C': 'x'},
      );
      await save(a, record, value: {'B': 5});
      await later();
      await save(b, record, join: {'A': 'y', 'B': 'y', 'C': null});
      await meet();
      expect((await clashes(a, record))!.rows.single.changed, {record.value});
      expect(await useMine(a, record), isNull);
      expect(await supersets(a, record), ['AB']);
      expect(await valueOf(b, record, 'B'), 5);
    });

    test('S17 a superset the user made in a $what comes back over the other '
        'phone\'s, whose exercises are then in none', () async {
      final record = await start(['1', '2', '3', '4'], workout: workout);
      await save(a, record, join: {'A': 'x', 'B': 'x'});
      await later();
      await save(b, record, join: {'B': 'y', 'C': 'y'});
      await meet();
      // The server kept A's ID, which joins nothing now.
      expect((await stored(a, record))['A']!.first['superset_id'], 'x');
      expect(await useMine(a, record), 'BC | AB');
    });

    test('S17 a superset that comes back to a $what where another one has '
        'its ID gets one of its own', () async {
      final record = await start(
        ['1', '2', '3', '4', '5'],
        workout: workout,
        join: {'D': 'x', 'E': 'x'},
      );
      await save(a, record, join: {'A': 'x', 'B': 'x'});
      await later();
      await save(b, record, join: {'A': 'y', 'B': 'y', 'C': 'y'});
      await meet();
      expect(await useMine(a, record), 'ABC DE | AB DE');
      final ids = {
        for (final MapEntry(key: letter, value: rows) in (await stored(
          b,
          record,
        )).entries)
          letter: rows.first['superset_id'],
      };
      expect(ids['A'], isNot('x'));
      expect(ids['D'], 'x');
    });
  }

  test('S17 Keep settles the rows whose ID alone differs too', () async {
    final record = await start(
      ['1', '2', '3'],
      workout: false,
      join: {'A': 'x', 'B': 'x'},
    );
    await save(a, record, value: {'A': 5}, join: {'A': 'z', 'B': 'z'});
    await later();
    await save(b, record, join: {'A': 'y', 'B': 'y'});
    await meet();
    final shown = (await clashes(a, record))!;
    expect(shown.rows.single.changed, {'target_working_sets'});
    expect(shown.returns, hasLength(2));
    expect(
      await a.keepCurrent(record.collection, record.id),
      SyncRecordActionOutcome.done,
    );
    expect(await clashes(a, record), isNull);
    expect(await supersets(a, record), ['AB']);
  });

  for (final seed in [1, 2]) {
    test('S17 whatever two phones do to the supersets of a day or workout, '
        'Use mine names every one it changes: seed $seed', () async {
      final random = Random(seed);
      var used = 0, named = 0, next = 0;
      for (var round = 0; round < 10; round++) {
        final log = <String>['seed $seed round $round'];
        final count = 3 + random.nextInt(3);
        final ids = [for (var i = 0; i < count; i++) '$i']..shuffle(random);
        Map<String, String?> pairs(List<String> order) {
          final from = random.nextInt(order.length - 1);
          final to = from + 2 + random.nextInt(order.length - from - 1);
          final id = random.nextInt(4) == 0 ? null : 's${next++}';
          return {for (final letter in order.sublist(from, to)) letter: id};
        }

        final first = letters.substring(0, count).split('');
        final join = {...pairs(first), ...pairs(first)};
        final record = await start(ids, workout: round.isOdd, join: join);
        log.add('$ids $join');
        // The phones that changed more than values.
        final rebuilt = <Phone>{};
        Future<void> edit(String who, Phone p) async {
          for (var i = 0; i < 2; i++) {
            var order = (await stored(p, record)).keys.toList();
            var join = <String, String?>{};
            final value = <String, int>{};
            final kind = random.nextInt(6);
            if (kind < 4) rebuilt.add(p);
            switch (kind) {
              case 0 || 1:
                join = pairs(order);
              case 2 when order.length > 2:
                order.removeAt(random.nextInt(order.length));
              case 3:
                final moved = order.removeAt(random.nextInt(order.length));
                order.insert(random.nextInt(order.length + 1), moved);
              default:
                break;
            }
            if (i == 0) {
              value[order[random.nextInt(order.length)]] = random.nextInt(6);
            }
            log.add('$who ${order.join()} $join $value');
            await save(
              p,
              record,
              order: order.join(),
              join: join,
              value: value,
            );
          }
          await later();
        }

        await edit('a', a);
        await edit('b', b);
        await meet();
        for (final (who, p) in [('a', a), ('b', b)]) {
          final shown = await clashes(p, record);
          if (shown == null) continue;
          final before = await supersets(p, record);
          used++;
          final line = await useMine(p, record, reason: [...log, who].join());
          if (line != null) named++;
          // A row that comes back takes its place again, maybe between two.
          if (rebuilt.contains(p) ||
              shown.rows.any(
                (r) => r.now.deleted || r.changed.contains(record.place),
              )) {
            continue;
          }
          // Values alone end no superset of the other phone.
          final after = await supersets(p, record);
          for (final superset in before) {
            expect(
              after.any((s) => superset.split('').every(s.contains)),
              isTrue,
              reason: '$log $who: $before, then $after',
            );
          }
        }
      }
      expect(used, greaterThan(4));
      expect(named, greaterThan(2));
    });
  }
}

/// A day with its items, or a workout with its sets.
final class _Record {
  const _Record(this.id, {required this.workout});
  final String id;
  final bool workout;
  String get table => workout ? 'sets' : 'day_template_items';
  String get owner => workout ? 'session_id' : 'day_template_id';
  String get place => workout ? 'set_number' : 'position';
  String get value => workout ? 'rir' : 'target_working_sets';
  RecordKind get kind =>
      workout ? RecordKind.workoutSet : RecordKind.trainingSlot;
  RecordKind get ownerKind =>
      workout ? RecordKind.workout : RecordKind.trainingDay;
  LocalActionKind get action =>
      workout ? LocalActionKind.workoutEdit : LocalActionKind.planEdit;
  SyncCollection get collection =>
      workout ? SyncCollection.workouts : SyncCollection.splits;
}
