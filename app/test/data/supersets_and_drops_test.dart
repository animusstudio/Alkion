import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/day_template_repository.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/data/progress_repository.dart';
import 'package:alkion/data/progress_sets.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/domain/evidence.dart';
import 'package:alkion/domain/supersets.dart';
import 'package:alkion/store/local_store.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/backup_proof.dart' as proof;
import '../support/catalog_rows.dart';
import '../support/finished_catalog_workout.dart';
import '../support/synthetic_catalog.dart';

// Supersets and drop sets T1 (S1 to S4; A2 to A4): drops inside a set's
// evidence, what they count for, and the shared superset ID through the
// repositories. Synthetic data only.

/// Each superset as `id: blocks`, read from (block, superset ID) parts.
List<String> _read(List<(String, String?)> parts) => [
  for (final superset in readSupersets(
    parts,
    block: (part) => part.$1,
    supersetId: (part) => part.$2,
  ))
    '${superset.number} ${superset.id}: ${superset.blocks.join()}',
];

void main() {
  group('A4 one reading of superset IDs', () {
    for (final (name, parts, expected)
        in <(String, List<(String, String?)>, List<String>)>[
          ('nothing', [], []),
          ('no IDs', [('A', null), ('B', null)], []),
          ('a pair', [('A', 'x'), ('B', 'x'), ('C', null)], ['1 x: AB']),
          ('three', [('A', 'x'), ('B', 'x'), ('C', 'x')], ['1 x: ABC']),
          (
            'two next to each other',
            [('A', 'x'), ('B', 'x'), ('C', 'y'), ('D', 'y')],
            ['1 x: AB', '2 y: CD'],
          ),
          ('one exercise', [('A', 'x'), ('A', 'x'), ('B', null)], []),
          ('separated', [('A', 'x'), ('B', null), ('C', 'x')], []),
          (
            'some sets of an exercise',
            [('A', 'x'), ('A', null), ('B', 'x'), ('B', 'x')],
            [],
          ),
          ('two IDs in one exercise', [('A', 'x'), ('B', 'x'), ('B', 'y')], []),
          (
            'an exercise stands at its first set',
            [('A', 'x'), ('B', 'x'), ('C', null), ('A', 'x')],
            ['1 x: AB'],
          ),
          (
            'a disagreeing exercise separates its neighbours',
            [('A', 'x'), ('B', 'x'), ('B', null), ('C', 'x')],
            [],
          ),
        ]) {
      test(name, () => expect(_read(parts), expected));
    }
  });

  final external = syntheticSelection('press', externalLoad: true);
  CatalogSetEvidence dropSet({
    CatalogSelectionEvidence? of,
    List<(String, String)> drops = const [('47.5', '8'), ('37.5', '7')],
  }) => CatalogSetEvidence(
    selection: of ?? external,
    metrics: loadAndReps('60', '8'),
    drops: [for (final (load, reps) in drops) loadAndReps(load, reps)],
  );

  group('A2 evidence', () {
    CatalogSetEvidence stored(Map<String, Object?> json) =>
        CatalogSetEvidence.fromStoredJson(
          jsonDecode(jsonEncode(json)) as Map<String, dynamic>,
          (_) => external,
        );

    test('drops come back in both forms as typed; a set without any keeps '
        'its members', () {
      final plain = dropSet(drops: const []);
      expect(plain.toJson().keys, [
        'format',
        'version',
        'selection',
        'metrics',
      ]);
      expect(plain.toStoredJson().keys, [
        'format',
        'version',
        'selectionDigest',
        'metrics',
      ]);
      final typed = CatalogSetEvidence(
        selection: external,
        metrics: loadAndReps('60', '8'),
        drops: [
          loadAndReps('47.50', '8', unit: 'lb'),
          loadAndReps('37,5', '7'),
        ],
      );
      for (final read in [
        CatalogSetEvidence.fromJson(
          jsonDecode(jsonEncode(typed.toJson())) as Map<String, dynamic>,
        ),
        stored(typed.toStoredJson()),
      ]) {
        expect(read.storedBytes, typed.storedBytes);
        expect(
          [
            for (final drop in read.drops)
              '${drop['reported_load']!.raw} ${drop['reported_load']!.unit}',
          ],
          ['47.50 lb', '37,5 kg'],
        );
      }
      expect(typed.toStoredJson()['version'], 2);
    });

    test('new values keep the drops, new drops keep the values', () {
      final set = dropSet();
      final changed = set.withMetrics(loadAndReps('62.5', '6'));
      expect(changed.drops, set.drops);
      expect(changed.metrics['reported_load']!.raw, '62.5');
      expect(changed.withDrops(const []).metrics, changed.metrics);
      expect(changed.withDrops(const []).drops, isEmpty);
    });

    test('malformed drops make the set unreadable', () {
      final json = dropSet().toStoredJson();
      final drop = (json['drops']! as List).first as Map;
      final time = CatalogMetricEvidence.fromInput(
        '30',
        metric: 'duration',
        unit: 's',
      ).toJson();
      for (final (name, drops) in <(String, Object?)>[
        ('null', null),
        ('an object', drop),
        ('over 20', List.filled(maxCatalogDrops + 1, drop)),
        ('not objects', ['47.5']),
        ('no metrics', [<String, Object?>{}]),
        (
          'another member',
          [
            {...drop, 'rir': 1},
          ],
        ),
        (
          'a metric the set does not measure',
          [
            {
              'metrics': {'duration': time},
            },
          ],
        ),
        (
          'a unit the metric does not have',
          [
            {
              'metrics': {
                'repetitions': {'state': 'valid', 'raw': '8', 'unit': 'kg'},
              },
            },
          ],
        ),
      ]) {
        expect(
          () => stored({...json, 'drops': drops}),
          throwsA(anyOf(isA<FormatException>(), isA<TypeError>())),
          reason: name,
        );
      }
      expect(
        stored({...json, 'drops': List.filled(maxCatalogDrops, drop)}).drops,
        hasLength(maxCatalogDrops),
      );
    });

    test('an edit cannot author an invalid drop, but keeps one', () {
      final bad = dropSet(drops: const [('47.5', '8'), ('', '7')]);
      expect(bad.validForLogging, isTrue, reason: 'its own values');
      expect(bad.drops.map(bad.validPart), [true, false]);
      expect(catalogLoggingChangeAllowed(bad), isFalse);
      expect(catalogLoggingChangeAllowed(bad, previous: dropSet()), isFalse);
      expect(
        catalogLoggingChangeAllowed(
          bad.withDrops([bad.drops.last]),
          previous: bad,
        ),
        isTrue,
        reason: 'the drop before it was deleted',
      );
    });
  });

  test('S4 planned drops: 1 to 5 on an exercise with a load and repetitions; '
      'any other number is kept and read as none', () {
    Slot slot(int? drops, {String profile = 'load_reps'}) => Slot(
      exerciseId: 'press',
      position: 1,
      catalog: syntheticSelection('press', profile: profile),
      targetDrops: drops,
    );
    expect(
      [
        for (final n in [null, -1, 0, 1, 5, 6]) slot(n).plannedDrops,
      ],
      [null, null, null, 1, 5, null],
    );
    expect(slot(6).targetDrops, 6);
    expect(slot(2, profile: 'distance_duration').plannedDrops, isNull);
  });

  test('S3 supersets of sets follow the set numbers, not the order given', () {
    LoggedSet set(int number, String exercise, String block, [String? id]) =>
        LoggedSet(
          id: 'set-$number',
          exerciseId: exercise,
          setNumber: number,
          weightKg: 0,
          reps: 0,
          isWarmup: false,
          isTopSet: false,
          isPr: false,
          blockId: block,
          supersetId: id,
        );
    // Curl is done alone first and again, in a second block, with the press.
    final sets = [
      set(1, 'curl', 'b1'),
      set(2, 'row', 'b2'),
      set(3, 'press', 'b3', 'x'),
      set(4, 'curl', 'b4', 'x'),
    ];
    // Grouped by exercise, b4 would come before b2 and b3.
    for (final order in [
      sets,
      [sets[0], sets[3], sets[1], sets[2]],
      sets.reversed,
    ]) {
      expect(setSupersets(order).single.blocks, ['b3', 'b4']);
    }
  });

  group('over a real store', () {
    late Directory root;
    late LocalStore store;
    late SessionRepository sessions;
    late CatalogOwnedSelection curl, cable, press;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('alkion-supersets-');
      store = await proof.openStore(root);
      sessions = SessionRepository.local(store);
      final bundle = syntheticCatalogBundle();
      curl = await seedCatalogExercise(store, bundle, SyntheticVariant.curl);
      cable = await seedCatalogExercise(
        store,
        bundle,
        SyntheticVariant.preacherCurl,
      );
      press = await seedCatalogExercise(
        store,
        bundle,
        SyntheticVariant.standingPress,
      );
    });
    tearDown(() async {
      await store.close();
      await root.delete(recursive: true);
    });

    Future<List<LoggedSet>> sets(String id) => sessions.setsForSession(id);
    Future<int> revision(String id) async =>
        (await sessions.sessionById(id))!.localRevision!;
    Future<List<Object?>> column(String table, String name) async => [
      for (final row in await store.getAll(
        'SELECT $name FROM $table WHERE deleted=0 '
        'ORDER BY ${table == 'sets' ? 'set_number' : 'position'},id',
      ))
        row[name],
    ];

    /// Replaces the stored evidence of set [id], bypassing the writers.
    Future<void> plant(String id, Map<String, Object?> evidence) =>
        store.writeTransaction(
          (tx) => tx.execute(
            'UPDATE sets SET catalog_set_bytes=? WHERE profile_id=? AND id=?',
            [localBytes(evidence), tx.profileId, id],
          ),
        );

    test('A3 60 × 8 with two drops is one set of 1,122.5 kg everywhere, and '
        '60 × 8 as top set, record and last time', () async {
      final day = DateTime(2026, 12, 7);
      // Its drop is heavier than every set: it is no record to beat.
      await finishCatalogWorkout(
        store,
        'first',
        day,
        [(curl, '50', '8', false)],
        drops: const {
          0: [('90', '2')],
        },
      );
      await finishCatalogWorkout(
        store,
        'dropped',
        day.add(const Duration(days: 1)),
        [(curl, '60', '8', false)],
        drops: const {
          0: [('47.5', '8'), ('37.5', '7')],
        },
      );
      // A lighter set whose drop is above the record makes none.
      await finishCatalogWorkout(
        store,
        'heavy-drop',
        day.add(const Duration(days: 2)),
        [(curl, '55', '8', false)],
        drops: const {
          0: [('100', '1')],
        },
      );

      Future<(HistorySessionRow, CompatibilityCoverage, ProgressPoint)> read(
        String id,
        int index,
      ) async => (
        (await sessions.watchSessionStats().first).singleWhere(
          (row) => row.id == id,
        ),
        CompatibilityCoverage.sets(await sets(id)),
        (await ProgressRepository.local(
          store,
        ).watchCatalogSeriesFor(curl.selection).first)[index],
      );
      final (history, summary, progress) = await read('dropped', 1);
      expect(history.volumeEvidence!.knownSum.displayKg(), 1122.5);
      expect(history.coverage!.knownSubtotal, 1122.5);
      expect(summary.knownSubtotal, 1122.5);
      expect(progress.volumeKg, 1122.5);
      for (final (total, known) in [
        (history.volumeEvidence!.total, history.volumeEvidence!.known),
        (summary.total, summary.known),
        (progress.coverage!.total, progress.coverage!.known),
      ]) {
        expect((total, known), (1, 1));
      }
      expect((progress.topWeightKg, progress.topReps), (60, 8));
      expect(est1rm(progress.topWeightKg, progress.topReps), 76);

      final points = await ProgressRepository.local(
        store,
      ).watchCatalogSeriesFor(curl.selection).first;
      expect(points.map((p) => p.isPr), [false, true, false]);
      expect(
        [
          for (final id in ['first', 'dropped', 'heavy-drop'])
            (await sets(id)).single.isPr,
        ],
        [false, true, false],
      );
      final reference = await sessions.catalogLoadReference(
        curl.selection,
        includeLastSets: true,
      );
      expect(reference.bestKg, 60);
      expect(reference.lastSets.single.metrics['reported_load']!.raw, '55');
      final weekly = await ProgressSetsRepository.local(
        store,
      ).load(ProgressWindow.ending(day));
      expect(weekly.rows, hasLength(3));

      // One drop that cannot be counted: the weight of the set is unknown in
      // all three, and it is still a set of 60 × 8.
      await plant(
        'dropped-0',
        CatalogSetEvidence(
          selection: curl.selection,
          metrics: loadAndReps('60', '8'),
          drops: [loadAndReps('47.5', '8'), loadAndReps('37.5', '')],
        ).toStoredJson(),
      );
      final (unknown, unknownSummary, unknownPoint) = await read('dropped', 1);
      expect(
        (unknown.volumeEvidence!.total, unknown.volumeEvidence!.known),
        (1, 0),
      );
      for (final coverage in [
        unknown.coverage!,
        unknownSummary,
        unknownPoint.coverage!,
      ]) {
        expect(
          (coverage.total, coverage.known, coverage.knownSubtotal),
          (1, 0, 0),
        );
      }
      expect((unknownPoint.topWeightKg, unknownPoint.topReps), (60, 8));
    });

    test('A2 drops survive a History edit of the set, and malformed ones '
        'read as unknown without a rewrite', () async {
      await finishCatalogWorkout(
        store,
        'w',
        DateTime(2026, 12, 7),
        [(curl, '60', '8', false), (curl, '50', '8', false)],
        drops: const {
          0: [('47.50', '8'), ('37.5', '7')],
        },
      );
      final before = (await sets('w')).first;
      await sessions.commitPrepared(
        sessions.prepareCatalogSetEdit(
          sessionId: 'w',
          workoutRevision: await revision('w'),
          setId: before.id,
          setRevision: before.localRevision!,
          evidence: before.catalog!.withMetrics(loadAndReps('62.5', '6')),
        ),
      );
      final after = (await sets('w')).first.catalog!;
      expect(after.metrics['reported_load']!.raw, '62.5');
      expect(
        jsonEncode([for (final d in after.drops) d['reported_load']]),
        jsonEncode([for (final d in before.catalog!.drops) d['reported_load']]),
      );

      // An added invalid drop is refused at the write.
      final edited = (await sets('w')).first;
      await expectLater(
        sessions.commitPrepared(
          sessions.prepareCatalogSetEdit(
            sessionId: 'w',
            workoutRevision: await revision('w'),
            setId: edited.id,
            setRevision: edited.localRevision!,
            evidence: after.withDrops([...after.drops, loadAndReps('', '')]),
          ),
        ),
        throwsA(
          isA<StoreException>().having(
            (e) => e.category,
            'category',
            'malformed_catalog_set',
          ),
        ),
      );

      final malformed = {...after.toStoredJson(), 'drops': 'none'};
      await plant(edited.id, malformed);
      final row = (await sessions.watchSessionStats().first).single;
      expect((row.volumeEvidence!.total, row.volumeEvidence!.known), (2, 1));
      await expectLater(sets('w'), throwsFormatException);
      expect(
        (await store.get('SELECT catalog_set_bytes FROM sets WHERE id=?', [
          edited.id,
        ]))['catalog_set_bytes'],
        localBytes(malformed),
      );
    });

    /// Every part of the curl and the cable curl in superset [id], then the
    /// press.
    Future<void> pair(String workout, String id, {String? pressId}) =>
        finishCatalogWorkout(
          store,
          workout,
          DateTime(2026, 12, 7),
          [
            (curl, '20', '10', true),
            (curl, '40', '8', false),
            (cable, '30', '10', false),
            (press, '50', '5', false),
          ],
          supersets: {
            curl.exercise.id: id,
            cable.exercise.id: id,
            press.exercise.id: ?pressId,
          },
        );

    test('A4 a finish writes the ID of a superset and no other; a set added '
        'in History takes the one of its exercise', () async {
      await pair('w', 'x', pressId: 'alone');
      expect(await column('sets', 'superset_id'), ['x', 'x', 'x', null]);
      final logged = await sets('w');
      List<List<String>> blocks(List<LoggedSet> of) => [
        for (final superset in setSupersets(of)) superset.blocks,
      ];
      final expected = [
        ['w-${curl.exercise.id}', 'w-${cable.exercise.id}'],
      ];
      expect(blocks(logged), expected);
      expect(blocks(logged.reversed.toList()), expected);

      for (final (index, block) in [
        logged.first.blockId!,
        logged.last.blockId!,
        'a-new-block',
      ].indexed) {
        await sessions.preloadCatalogDependencies(curl.selection);
        await sessions.commitPrepared(
          sessions.prepareCatalogSetAdd(
            sessionId: 'w',
            workoutRevision: await revision('w'),
            setId: 'added-$index',
            evidence: CatalogSetEvidence(
              selection: curl.selection,
              metrics: loadAndReps('35', '8'),
            ),
            blockId: block,
          ),
        );
      }
      expect(await column('sets', 'superset_id'), [
        'x',
        'x',
        'x',
        null,
        'x',
        null,
        null,
      ]);
      expect(blocks(await sets('w')), expected);

      // Reading writes nothing, also when the stored IDs form no superset.
      await store.writeTransaction(
        (tx) => tx.execute(
          "UPDATE sets SET superset_id=NULL WHERE profile_id=? AND id='w-1'",
          [tx.profileId],
        ),
      );
      final stored = await column('sets', 'superset_id');
      expect(setSupersets(await sets('w')), isEmpty);
      expect(await column('sets', 'superset_id'), stored);
      // An exercise whose sets disagree gives a new set none.
      await sessions.commitPrepared(
        sessions.prepareCatalogSetAdd(
          sessionId: 'w',
          workoutRevision: await revision('w'),
          setId: 'added-late',
          evidence: CatalogSetEvidence(
            selection: curl.selection,
            metrics: loadAndReps('35', '8'),
          ),
          blockId: logged.first.blockId!,
        ),
      );
      expect((await column('sets', 'superset_id')).last, isNull);
    });

    test('A4 finishing a resumed workout again without its superset ends it, '
        'and keeps the drops', () async {
      await pair('w', 'x');
      final logged = await sets('w');
      final draft = await store.readTransaction(
        (tx) =>
            tx.localState(LocalStateKind.draft, WorkoutRepository.activeKey),
      );
      final draftRevision = await commitWorkflowState(
        store,
        PreparedWorkflowState(
          store,
          {'draftId': 'again'},
          {'draftId': 'again', 'restStart': null, 'restTotal': 0},
          draft!['revision'] as int,
        ),
      );
      final writer = WorkoutRepository.local(store);
      await writer.commitPrepared(
        writer.prepareFinish(
          write: SessionWrite(
            id: 'w',
            dateIso: '2026-12-07',
            sets: [
              for (final set in logged)
                SetWrite(
                  id: set.id,
                  exerciseId: set.exerciseId,
                  setNumber: set.setNumber,
                  weightKg: null,
                  reps: 0,
                  rir: set.rir,
                  isWarmup: set.isWarmup,
                  blockId: set.blockId,
                  catalog: set.catalog!.withDrops([loadAndReps('10', '8')]),
                  // Taken out of the superset: the cable curl is alone.
                  supersetId: set.exerciseId == curl.exercise.id
                      ? null
                      : set.supersetId,
                ),
            ],
          ),
          baseRevision: await revision('w'),
          setBases: {for (final set in logged) set.id: set.localRevision!},
          recovery: const {'synthetic': true},
          draftRevision: draftRevision,
          draftId: 'again',
        ),
      );
      expect(await column('sets', 'superset_id'), [null, null, null, null]);
      expect(
        [for (final set in await sets('w')) set.catalog!.drops.length],
        [1, 1, 1, 1],
      );
    });

    test('A4 saving a day keeps both columns, drops an ID that forms no '
        'superset, and copies both', () async {
      final days = DayTemplateRepository.local(store);
      SlotDraft slot(CatalogOwnedSelection of, {String? id, int? drops}) =>
          SlotDraft(
            exerciseId: of.exercise.id,
            workSets: 3,
            catalog: of.selection,
            supersetId: id,
            targetDrops: drops,
          );
      await days.saveDay(
        draft: DayDraft(
          name: 'Synthetic day',
          slots: [
            slot(curl, id: 'x', drops: 2),
            slot(cable, id: 'x', drops: 9),
            slot(press, id: 'alone'),
          ],
        ),
      );
      Future<DayTemplate> day(String name) async =>
          (await days.allDays()).singleWhere((d) => d.name == name);
      final saved = await day('Synthetic day');
      expect(saved.slots.map((s) => s.supersetId), ['x', 'x', null]);
      expect(saved.slots.map((s) => s.targetDrops), [2, 9, null]);
      expect(saved.slots.map((s) => s.plannedDrops), [2, null, null]);
      expect(slotSupersets(saved.slots).single.blocks, [
        saved.slots[0],
        saved.slots[1],
      ]);

      SlotDraft stored(Slot s, {Set<String> changed = const {}}) => SlotDraft(
        itemId: s.id,
        exerciseId: s.exerciseId,
        workSets: s.workSets,
        localRevision: s.localRevision,
        rawFields: s.rawFields,
        changedFields: {...changed},
        catalog: s.catalog,
        supersetId: s.supersetId,
        targetDrops: s.targetDrops,
      );
      await days.commitPrepared(
        days.prepareDay(
          DayDraft(
            name: 'Synthetic copy',
            slots: [
              for (final s in saved.slots)
                stored(s)
                  ..rawFields = const {}
                  ..changedFields = null,
            ],
          ),
          cloneId: saved.id,
          cloneRevision: saved.localRevision,
        ),
      );
      final copy = await day('Synthetic copy');
      expect(copy.slots.map((s) => s.supersetId), ['x', 'x', null]);
      expect(copy.slots.map((s) => s.targetDrops), [2, 9, null]);

      Future<void> save(List<SlotDraft> slots) async {
        final current = await day('Synthetic day');
        await days.saveDay(
          id: current.id,
          draft: DayDraft(
            name: current.name,
            slots: slots,
            localRevision: current.localRevision,
            rawFields: current.rawFields,
            changedFields: {},
          ),
        );
      }

      // An untouched save changes neither; one of the pair moved away ends
      // the superset although no slot names a changed ID.
      await save([for (final s in saved.slots) stored(s)]);
      var now = (await day('Synthetic day')).slots;
      expect(now.map((s) => s.supersetId), ['x', 'x', null]);
      expect(now.map((s) => s.targetDrops), [2, 9, null]);
      await save([stored(now[0]), stored(now[2]), stored(now[1])]);
      now = (await day('Synthetic day')).slots;
      expect(now.map((s) => s.supersetId), [null, null, null]);
      expect(now.map((s) => s.targetDrops), [2, null, 9]);
      // Only the new fields changed, one of them to none.
      await save([
        stored(now[0], changed: {'superset_id', 'target_drops'})
          ..supersetId = 'y'
          ..targetDrops = null,
        stored(now[1], changed: {'superset_id'})..supersetId = 'y',
        stored(now[2]),
      ]);
      now = (await day('Synthetic day')).slots;
      expect(now.map((s) => s.supersetId), ['y', 'y', null]);
      expect(now.map((s) => s.targetDrops), [null, null, 9]);
    });

    test('a slot or set that uses none is written as before the columns '
        'existed', () async {
      await finishCatalogWorkout(store, 'w', DateTime(2026, 12, 7), [
        (curl, '40', '8', false),
      ]);
      final set = (await sets('w')).single;
      await sessions.commitPrepared(
        sessions.prepareCatalogSetEdit(
          sessionId: 'w',
          workoutRevision: await revision('w'),
          setId: set.id,
          setRevision: set.localRevision!,
          evidence: set.catalog!.withMetrics(loadAndReps('42.5', '8')),
        ),
      );
      await DayTemplateRepository.local(store).saveDay(
        draft: DayDraft(
          name: 'Synthetic day',
          slots: [
            SlotDraft(exerciseId: curl.exercise.id, catalog: curl.selection),
          ],
        ),
      );
      final payloads = await store.getAll(
        "SELECT payload_bytes FROM record_revisions "
        "WHERE kind IN ('workoutSet','trainingSlot')",
      );
      expect(payloads, hasLength(3));
      for (final row in payloads) {
        final payload = utf8.decode(row['payload_bytes'] as Uint8List);
        expect(payload, isNot(contains('superset_id')));
        expect(payload, isNot(contains('target_drops')));
        expect(payload, isNot(contains('"drops"')));
      }
    });
  });
}
