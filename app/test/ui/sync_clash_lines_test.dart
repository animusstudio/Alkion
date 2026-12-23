import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/sync/bodies/all_formats.dart';
import 'package:alkion/sync/engine/clashes.dart';
import 'package:alkion/sync/engine/sync_storage.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/ui/sync/sync_clash_lines.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import '../../tool/sync_reference/reference_server.dart';
import '../support/sync_engine_fixtures.dart';
import '../support/synthetic_catalog.dart';
import '../sync/bodies/measure_support.dart' show save;
import '../sync/bodies/record_support.dart';
import '../sync/engine/engine_support.dart';
import 'sync_ui_support.dart';

// Use my values plan, A4, A5, A11 and D6: what the sheet says for each kind
// of record. A line reads `title: now | yours`, with `: +` when "Other
// details" stands below.

final l = lookupAppLocalizations(const Locale('en'));

void main() {
  setUpAll(initializeDateFormatting);

  List<String> lines(List<SyncClash> rows, {UnitService? units}) => [
    for (final line in syncClashLines(
      clashesOf(SyncLocalKind.workout, rows),
      l: l,
      units: units ?? UnitService(),
      muscle: (key) => 'muscle $key',
    ))
      '$line'.replaceAll('\u00a0', ' '),
  ];

  SyncClash set(
    SyncRowContent now,
    SyncRowContent yours, {
    int number = 1,
    Set<String>? changed,
  }) => clashOf(
    'workoutSet',
    now,
    yours,
    changed: changed,
    place: benchPlace(number),
  );

  SyncRowContent item({
    int? sets = 3,
    int? low = 8,
    int? high = 12,
    int? warmups,
    int? rir,
    String? policy,
    String? load,
    String? reps,
    String label = '',
    int position = 0,
    int? drops,
    String? superset,
  }) => side({
    'target_drops': drops,
    'superset_id': superset,
    'exercise_id': 'bench',
    'position': position,
    'target_working_sets': sets,
    'target_warmup_sets': warmups,
    'target_rep_low': low,
    'target_rep_high': high,
    'target_rir_low': rir,
    'target_rir_high': rir,
    'rir_policy': policy,
    'catalog_selection_bytes': selectionOf('bench', label: label),
    'catalog_targets_bytes': {
      'format': 'alkion-catalog-targets',
      'version': 1,
      'metrics': {
        if (load != null) 'reported_load': metric(load, 'kg'),
        if (reps != null) 'repetitions': metric(reps, 'count'),
      },
    },
  });

  SyncClash slot(SyncRowContent now, SyncRowContent yours) =>
      clashOf('trainingSlot', now, yours, place: benchPlace(1));
  SyncClash setting(String key, Object? now, Object? yours) => clashOf(
    'setting',
    side({'value': now}),
    side({'value': yours}),
    id: key,
    changed: {'value'},
  );
  SyncRowContent unreadable(int number) => side({
    'exercise_id': 'bench',
    'set_number': 1,
    'catalog_set_bytes': {'format': 'alkion-catalog-set', 'version': number},
  });
  SyncRowContent setup(String label, {String name = 'Row'}) => side({
    'label': label,
    'execution_bytes': {
      ...selectionOf('Row', label: label),
      'displayLabel': name,
    },
  });

  for (final (name, rows, expected) in <(String, List<SyncClash>, List<String>)>[
    // Sets.
    (
      'a set',
      [set(setSide('71', '8'), setSide('61', '8'))],
      ['Bench press, set 1: 71 kg × 8 | 61 kg × 8'],
    ),
    (
      'a warm-up set',
      [set(setSide('40', '8', warmup: true), setSide('30', '8', warmup: true))],
      ['Bench press, set 1 (warm-up): 40 kg × 8 | 30 kg × 8'],
    ),
    (
      'RIR and warm-up stand only where they differ',
      [
        set(setSide('71', '8', rir: 2), setSide('61', '8', rir: 2)),
        set(
          setSide('71', '8', rir: 2, number: 2),
          setSide('71', '8', rir: 1, number: 2),
          number: 2,
        ),
        set(
          setSide('71', '8', number: 3),
          setSide('71', '8', warmup: true, number: 3),
          number: 3,
        ),
      ],
      [
        'Bench press, set 1: 71 kg × 8 | 61 kg × 8',
        'Bench press, set 2: 71 kg × 8 · RIR 2 | 71 kg × 8 · RIR 1',
        'Bench press, set 3: 71 kg × 8 | 71 kg × 8 · Warm-up',
      ],
    ),
    (
      'a set one side removed, on either side',
      [
        set(removedSide, setSide('61', '8')),
        set(setSide('71', '8', number: 2), removedSide, number: 2),
      ],
      [
        'Bench press, set 1: Removed | 61 kg × 8',
        'Bench press, set 2: 71 kg × 8 | Removed',
      ],
    ),
    (
      'sets in the order of the workout',
      [
        set(setSide('72', '8', number: 2), setSide('62', '8'), number: 2),
        set(setSide('71', '8'), setSide('61', '8')),
      ],
      [
        'Bench press, set 1: 71 kg × 8 | 61 kg × 8',
        'Bench press, set 2: 72 kg × 8 | 62 kg × 8',
        'Order',
      ],
    ),
    (
      'a set only the place of which differs',
      [set(setSide('71', '8', number: 2), setSide('71', '8'))],
      ['Order'],
    ),
    (
      'a set whose setup differs, not its values',
      [set(setSide('71', '8', label: 'Left rack'), setSide('71', '8'))],
      ['Bench press, set 1: +'],
    ),
    (
      'a set whose values and setup differ',
      [set(setSide('71', '8', label: 'Left rack'), setSide('61', '8'))],
      ['Bench press, set 1: 71 kg × 8 | 61 kg × 8: +'],
    ),
    (
      'a field no line knows',
      [
        set(
          setSide('71', '8'),
          setSide('61', '8'),
          changed: {'catalog_set_bytes', 'is_pr'},
        ),
      ],
      ['Bench press, set 1: 71 kg × 8 | 61 kg × 8: +'],
    ),
    (
      'values that cannot be read are never zero',
      [
        set(setSide('71', '8'), unreadable(9), changed: {'catalog_set_bytes'}),
        set(unreadable(8), unreadable(9)),
        set(removedSide, unreadable(9)),
      ],
      [
        'Bench press, set 1: 71 kg × 8 | Values unavailable',
        'Bench press, set 1: +',
        'Bench press, set 1: Removed | Values unavailable',
      ],
    ),
    // Drops, as History writes them.
    (
      'drops that differ stand after the set, alike ones do not',
      [
        set(
          withDrops(setSide('60', '8'), ['47.5', '37.5']),
          withDrops(setSide('60', '8'), ['47.5']),
        ),
        set(
          withDrops(setSide('71', '8', number: 2), ['47.5']),
          withDrops(setSide('61', '8', number: 2), ['47.5']),
          number: 2,
        ),
        set(
          setSide('60', '8', number: 3),
          withDrops(setSide('60', '8', number: 3), ['105'], unit: 'lb'),
          number: 3,
        ),
        set(
          removedSide,
          withDrops(setSide('60', '8', number: 4), ['47.5']),
          number: 4,
        ),
      ],
      [
        'Bench press, set 1: 60 kg × 8 ↓47.5×7 ↓37.5×7 | 60 kg × 8 ↓47.5×7',
        'Bench press, set 2: 71 kg × 8 | 61 kg × 8',
        'Bench press, set 3: 60 kg × 8 | 60 kg × 8 ↓105 lb × 7',
        'Bench press, set 4: Removed | 60 kg × 8 ↓47.5×7',
      ],
    ),
    (
      'drops that differ and read the same',
      [
        set(
          withDrops(setSide('60', '8'), ['a'], state: 'invalid'),
          withDrops(setSide('60', '8'), ['b'], state: 'invalid'),
        ),
      ],
      ['Bench press, set 1: +'],
    ),
    // A workout's own fields.
    (
      'a workout',
      [
        clashOf(
          'workout',
          side({
            'split_label': 'Push',
            'date': '2026-05-07',
            'duration_min': 50,
            'notes': null,
            'day_template_id': 'a',
          }),
          side({
            'split_label': 'Push day',
            'date': '2026-05-08',
            'duration_min': 45,
            'notes': 'Felt easy',
            'day_template_id': 'b',
          }),
        ),
      ],
      [
        'Workout name: Push | Push day',
        'Date: 7 May 2026 | 8 May 2026',
        'Duration: 50 min | 45 min',
        'Notes: Not set | Felt easy',
        'Other details',
      ],
    ),
    // A training day and its items.
    (
      'a day and its items; the places of all are one line',
      [
        slot(item(position: 1), item(sets: 4, position: 2)),
        slot(item(position: 2), item(position: 1)),
        clashOf(
          'trainingDay',
          side({
            'name': 'Upper',
            'focus': 'Push',
            'scheduled_weekday': 4,
            'is_active': 1,
            'position': 1,
          }),
          side({
            'name': 'Upper A',
            'focus': null,
            'scheduled_weekday': 0,
            'is_active': 0,
            'position': 2,
          }),
        ),
      ],
      [
        'Day name: Upper | Upper A',
        'Focus: Push | Not set',
        'Weekday: Friday | Monday',
        'Training day: On | Off',
        'Bench press: 3×8–12 | 4×8–12',
        'Order',
      ],
    ),
    (
      'an item\'s warm-ups, RIR and load',
      [
        slot(item(warmups: 2), item(warmups: 1)),
        slot(item(rir: 2), item(rir: 1)),
        slot(item(rir: 2), item(policy: 'off')),
        slot(item(load: '80'), item()),
        slot(item(reps: '5'), item()),
        slot(item(warmups: 2, rir: 2), item()),
        slot(item(rir: 2), item(policy: 'of_a_newer_app')),
      ],
      [
        'Bench press: 3×8–12 · 2 warm-ups | 3×8–12 · 1 warm-up',
        'Bench press: 3×8–12 · RIR 2 | 3×8–12 · RIR 1',
        'Bench press: 3×8–12 · RIR 2 | 3×8–12 · RIR: Off',
        'Bench press: 3×8–12 · 80kg | 3×8–12 · Load: Not set',
        'Bench press: 3×5 | 3×8–12',
        'Bench press: 3×8–12 · 2 warm-ups · RIR 2 | '
            '3×8–12 · Warm-ups: Not set · RIR: Not set',
        'Bench press: 3×8–12 · RIR 2 | 3×8–12 · RIR target unavailable',
      ],
    ),
    (
      'an item with nothing of its own, one with half a pair, one whose RIR '
          'follows the exercise either way',
      [
        slot(
          item(sets: null, low: null, high: null),
          item(sets: 3, low: null, high: null),
        ),
        slot(item(), item(high: null)),
        slot(item(), item(policy: 'inherit')),
      ],
      [
        'Bench press: Not set | 3 sets',
        'Bench press: 3×8–12 | Sets and reps unavailable',
        'Bench press: +',
      ],
    ),
    (
      'an item removed, one with another setup, one with another exercise',
      [
        slot(removedSide, item(rir: 1)),
        slot(item(), item(label: 'Left rack')),
        clashOf(
          'trainingSlot',
          item(),
          side({...item().fields, 'exercise_id': 'row'}),
          place: const SyncRowPlace(
            exercises: {'bench': 'Bench press', 'row': 'Row'},
          ),
        ),
      ],
      [
        'Bench press: Removed | 3×8–12',
        'Bench press: +',
        'Exercise: Bench press · 3×8–12 | Row · 3×8–12',
      ],
    ),
    (
      'an item\'s planned drops; a number that plans none is other details',
      [
        slot(item(drops: 2), item(drops: 1)),
        slot(item(), item(drops: 3)),
        slot(item(), item(drops: 9)),
      ],
      [
        'Bench press: 3×8–12 · 2 drops | 3×8–12 · 1 drop',
        'Bench press: 3×8–12 · Drops after the last set: Not set | '
            '3×8–12 · 3 drops',
        'Bench press: +',
      ],
    ),
    (
      'a superset ID the record has no line for',
      [slot(item(), item(superset: 'x'))],
      ['Bench press: +'],
    ),
    // A custom exercise and its setups.
    (
      'an exercise',
      [
        clashOf(
          'exercise',
          side({
            'name': 'Row',
            'equip': 'Cable',
            'compound': 1,
            'default_rep_low': 8,
            'default_rep_high': 8,
            'default_working_sets': 3,
            'default_warmup_sets': 0,
            'default_rir_low': 1,
            'default_rir_high': 2,
            'default_rest_seconds': 90,
            'muscle_group': 'back',
            'execution_definition_bytes': {
              'displayLabel': 'Row',
              'personalGroups': ['back', 'biceps'],
            },
          }),
          side({
            'name': 'Wide row',
            'equip': null,
            'compound': 0,
            'default_rep_low': 8,
            'default_rep_high': 12,
            'default_working_sets': 4,
            'default_warmup_sets': 1,
            'default_rir_low': null,
            'default_rir_high': null,
            'default_rest_seconds': 120,
            'muscle_group': 'back',
            'execution_definition_bytes': {
              'displayLabel': 'Wide row',
              'personalGroups': <String>[],
            },
          }),
        ),
        clashOf(
          'trackingContext',
          setup('There'),
          setup('Here', name: 'Wide row'),
        ),
      ],
      [
        'Muscle group: muscle back, muscle biceps | Not set',
        'Exercise name: Row | Wide row',
        'Equipment / machine: Cable | Not set',
        'Compound lift: On | Off',
        'Reps: 8 | 8–12',
        'Sets: 3 | 4',
        'Warm-ups: 0 | 1',
        'Rest: 90s | 120s',
        'RIR target: 1–2 | Not set',
        'Variation or equipment: There | Here',
      ],
    ),
    (
      'an exercise\'s muscle group; a setup removed; a binding',
      [
        clashOf(
          'exercise',
          side({'name': 'Row', 'muscle_group': 'back'}),
          side({'name': 'Row', 'muscle_group': 'chest'}),
        ),
        clashOf('trackingContext', removedSide, setup('')),
        clashOf('catalogBinding', side({'a': 1}), side({'a': 2})),
      ],
      ['Variation or equipment: Removed | Row', 'Other details'],
    ),
    // Weigh-ins and goals.
    (
      'a weigh-in',
      [
        clashOf(
          'bodyweight',
          side({'date': '2026-09-01', 'weight_kg': '80.5'}),
          side({'date': '2026-09-01', 'weight_kg': '81'}),
        ),
        clashOf(
          'bodyweight',
          side({'date': '2026-09-02', 'weight_kg': 'x'}),
          side({'date': '2026-09-02', 'weight_kg': '81'}),
        ),
        clashOf(
          'bodyweight',
          side({'date': '2026-09-03', 'weight_kg': '81.01'}),
          side({'date': '2026-09-03', 'weight_kg': '81.02'}),
        ),
      ],
      [
        'Weigh-in, 1 Sep 2026: 80.5 kg | 81 kg',
        'Weigh-in, 2 Sep 2026: Values unavailable | 81 kg',
        'Weigh-in, 3 Sep 2026: +',
      ],
    ),
    (
      'a goal',
      [
        clashOf(
          'muscleTarget',
          side({'muscle': 'chest', 'target_sets': 14}),
          side({'muscle': 'chest', 'target_sets': 12}),
        ),
        clashOf(
          'muscleTarget',
          removedSide,
          side({'muscle': 'back', 'target_sets': 9}),
        ),
      ],
      [
        'muscle chest: 14 sets / wk | 12 sets / wk',
        'muscle back: Removed | 9 sets / wk',
      ],
    ),
    // Settings, by their names in Profile.
    (
      'settings',
      [
        setting('profile_name', 'Sam', ''),
        setting('unit', 'kg', 'lb'),
        setting('mode', 'dark', 'light'),
        setting('accent', accents[2].toARGB32(), accents[0].toARGB32()),
        setting('locale', 'de', null),
        setting('locale', null, 'fr'),
        setting('unit', 'stone', 'kg'),
        setting('body_style', 'male', 'female'),
        setting('rest_compound_seconds', 180, 90),
        setting('rest_isolation_seconds', 60, 75),
        setting('training_rep_entry', 'fixed', 'range'),
        setting('training_rir_controls', 'off', 'show'),
        setting('training_muscle_targets', true, false),
        setting('bodyweight_goal', 'cut', 'bulk'),
        setting('accent', 1, 2),
        setting('mode', 'dim', 'light'),
        setting('of_a_newer_app', 1, 2),
      ],
      [
        'Your name: Sam | Not set',
        'Weight unit: kg | lb',
        'Theme: Dark | Light',
        'Accent: Accent colour 3 | Accent colour 1',
        'Language: Deutsch | System default',
        'Language: System default | Values unavailable',
        'Weight unit: Values unavailable | kg',
        'Artwork style: Male artwork | Female artwork',
        'Compound rest: 180s | 90s',
        'Isolation rest: 60s | 75s',
        'Rep entry: Fixed reps | Rep range',
        'RIR controls: Off | Show',
        'Muscle targets: On | Off',
        'Goal: Cut | Bulk',
        'Accent: +',
        'Theme: Values unavailable | Light',
        'Other details',
      ],
    ),
  ]) {
    test('A4 A5 $name', () => expect(lines(rows), expected));
  }

  test('A11 a screen reader hears each drop in words', () {
    final line = syncClashLines(
      clashesOf(SyncLocalKind.workout, [
        set(
          setSide('60', '8'),
          withDrops(setSide('60', '8'), ['47.5', '47.5', '4']),
        ),
      ]),
      l: l,
      units: UnitService(),
      muscle: (key) => key,
    ).single;
    expect(line.yours, '60 kg × 8 ↓47.5×7 ↓47.5×7 ↓4×7');
    expect(
      line.spoken(line.yours!),
      '60 kg × 8, drop 47.5 kg × 7, drop 47.5 kg × 7, drop 4 kg × 7',
    );
    expect(line.spoken(line.now!), '60 kg × 8');
  });

  test('A11 every superset of each side stands on one line', () {
    String said(SyncSupersets supersets) =>
        '${syncClashLines(
          SyncRecordClashes(
            collection: SyncCollection.splits,
            wireId: 'day',
            local: const SyncLocalRecord(SyncLocalKind.trainingDay, 'day'),
            rows: [slot(item(superset: 'a'), item(superset: 'b'))],
            returns: const {},
            recordRemoved: false,
            supersets: supersets,
          ),
          l: l,
          units: UnitService(),
          muscle: (key) => key,
        ).single}';
    expect(
      said((
        now: [
          ['Row', 'Curl'],
          ['Fly', null],
        ],
        yours: [],
      )),
      'Superset: Row, Curl · Fly, Exercise unavailable | None',
    );
    expect(
      said((
        now: [
          ['Row', 'Row'],
        ],
        yours: [
          ['Row', 'Row'],
        ],
      )),
      'Superset: +',
    );
  });

  test('A11 weights are as the screen behind the sheet shows them: a set as '
      'it is stored, a weigh-in and an item in the user\'s unit', () async {
    final pounds = UnitService();
    pounds.setUnit(Unit.lb).ignore();
    expect(
      lines([
        set(setSide('100', '8'), setSide('135', '8', unit: 'lb')),
        set(setSide('100', '8'), setSide('100.01', '8')),
        slot(item(load: '80'), item(load: '60')),
        slot(item(load: '80'), item(load: '80.01')),
        clashOf(
          'bodyweight',
          side({'date': '2026-09-01', 'weight_kg': '80'}),
          side({'date': '2026-09-01', 'weight_kg': '81'}),
        ),
      ], units: pounds),
      [
        'Weigh-in, 1 Sep 2026: 176.4 lb | 178.6 lb',
        'Bench press: 3×8–12 · 176lb | 3×8–12 · 132lb',
        'Bench press: +',
        'Bench press, set 1: 100 kg × 8 | 135 lb × 8',
        'Bench press, set 1: 100 kg × 8 | 100.01 kg × 8',
      ],
    );
  });

  test('A4 A5 the words for what two real phones clash on: a workout with a '
      'set changed and one removed, an item of a day, a setting', () async {
    final server = await ReferenceServer.start(policy: SyncPolicy.merge);
    addTearDown(server.close);
    Future<Phone> phone() async {
      final phone = await Phone.open(server, formats: syncBodyFormats);
      addTearDown(phone.close);
      return phone;
    }

    final bundle = syntheticCatalogBundle();
    final a = await phone();
    final row = await seedCustomExercise(a.store, bundle, 'Synthetic row');
    final workout = newId();
    await finishWorkout(
      a.store,
      workout,
      '2026-05-07',
      row.selection,
      loads: ['60', '61', '62'],
    );
    final day = await catalogDay(a.store, 'Synthetic pull day', row);
    final item = (await a.rows('day_template_items')).single['id'] as String;
    await save(a.store, 'rest_compound_seconds', 180);
    await a.synced();
    final b = await phone();
    await b.synced();
    await later();

    await relift(a.store, workout, 0, '70');
    await relift(a.store, workout, 1, '71');
    await saveDay(
      a.store,
      day,
      items: {
        item: {'target_working_sets': 5, 'target_warmup_sets': null},
      },
    );
    await save(a.store, 'rest_compound_seconds', 90);
    await later();
    await relift(b.store, workout, 0, '80');
    await dropSet(b.store, workout, 1);
    await saveDay(
      b.store,
      day,
      items: {
        item: {'target_working_sets': 4},
      },
    );
    await save(b.store, 'rest_compound_seconds', 120);
    await b.synced();
    await a.synced();

    expect(
      {
        for (final record in await a.engine.clashes())
          record.collection: [
            for (final line in syncClashLines(
              record,
              l: l,
              units: UnitService(),
              muscle: (key) => key,
            ))
              '$line'.replaceAll('\u00a0', ' '),
          ],
      },
      {
        SyncCollection.workouts: [
          'Synthetic row, set 1: 80 kg × 8 | 70 kg × 8',
          'Synthetic row, set 2: Removed | 71 kg × 8',
        ],
        SyncCollection.splits: [
          'Synthetic row: 4×8 · 1 warm-up | 5×8 · Warm-ups: Not set',
        ],
        SyncCollection.settings: ['Compound rest: 120s | 90s'],
      },
    );
  });
}
