import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:alkion/data/catalog_load_history.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/session/catalog_set_defaults.dart';
import 'package:alkion/session/session_manager.dart' show notificationNextName;
import 'package:alkion/session/workout_order.dart';

import '../support/catalog_rows.dart';

// Supersets and drop sets: the order (A6), the rest and what waits (A7), the
// drops (A11, A12), changing a superset (A13) and moving one (A14), all through
// the controller the live screen uses.

CatalogMetricEvidence _v(String metric, String text, [String? unit]) =>
    CatalogMetricEvidence.fromInput(
      text,
      metric: metric,
      unit: unit ?? CatalogMetricEvidence.defaultUnit(metric),
    );

/// An exercise with [sets] working sets of 60 kg × 8, the first [done] logged.
BlockState _ex(
  String name,
  int sets, {
  int done = 0,
  int warm = 0,
  int rest = 90,
  int drops = 0,
  String? superset,
  bool expanded = true,
}) {
  final exercise = Exercise(
    id: name,
    name: name,
    slug: name,
    compound: true,
    defaultRestSeconds: rest,
    isTemplate: false,
  );
  final selection = syntheticSelection(name, label: name, externalLoad: true);
  final block = BlockState(
    exercise: exercise,
    catalogSelection: selection,
    supersetId: superset,
    resolved: ResolvedSlot(
      exercise: exercise,
      workSets: sets,
      warmupSets: warm,
      repLow: 8,
      repHigh: 12,
      rirLow: null,
      rirHigh: null,
    ),
    warmupSets: [
      for (var i = 1; i <= warm; i++)
        syntheticLiveSet(
          '$name-w$i',
          selection,
          load: '20',
          reps: '8',
          warmup: true,
        ),
    ],
    workingSets: [
      for (var i = 1; i <= sets; i++)
        syntheticLiveSet(
          '$name-$i',
          selection,
          load: '60',
          reps: '8',
          done: i <= done,
        ),
    ],
    expanded: expanded,
  );
  for (var i = 1; i <= drops; i++) {
    block.workingSets.last.drops.add(DropState(id: '$name-$sets.$i'));
  }
  refillDrops(block, block.workingSets.last, 'kg');
  return block;
}

/// One workout under test. Exercises are named by their place in [blocks] when
/// it starts, however they move later.
class _Workout {
  _Workout(this.blocks) {
    c = ActiveSessionController()
      ..seedForTest(
        SessionDraft(
          templateId: null,
          name: 'W',
          focus: '',
          startedAt: DateTime(2026, 12, 23, 10),
          blocks: List.of(blocks),
        ),
      );
    addTearDown(c.dispose);
  }

  /// Press and row in a superset with their first round logged, raise with two
  /// planned drops after its last set, curl.
  factory _Workout.superset() => _Workout([
    _ex('press', 3, done: 1, rest: 120, superset: 'ss'),
    _ex('row', 3, done: 1, superset: 'ss'),
    _ex('raise', 3, rest: 60, drops: 2),
    _ex('curl', 1),
  ]);

  /// The same exercises, nothing grouped and no drops.
  factory _Workout.plain({int press = 1, int row = 0, int raise = 0}) =>
      _Workout([
        _ex('press', 3, done: press, rest: 120),
        _ex('row', 3, done: row),
        _ex('raise', 3, done: raise, rest: 60),
        _ex('curl', 1),
      ]);

  /// Raise alone is left, with two planned drops after its last set.
  factory _Workout.drops() => _Workout([
    _ex('press', 3, done: 3, rest: 120),
    _ex('raise', 3, done: 2, rest: 60, drops: 2),
    _ex('curl', 1),
  ]);

  final List<BlockState> blocks;
  late final ActiveSessionController c;
  void Function()? _undo;

  SetState set(int exercise, int number) =>
      blocks[exercise].workingSets[number - 1];
  void join(int anchor, int added) =>
      c.joinSuperset(blocks[anchor], blocks[added]);

  static String name(WorkoutPart part) => [
    part.block.exercise.name,
    if (part.isWarmup) '-w',
    part.setNumber,
    if (part.dropNumber case final drop?) '.$drop',
  ].join();

  String get live => c.livePart == null ? '-' : name(c.livePart!);

  /// What the Next line and the notification named before each log.
  final nextNamed = <String>[], notified = <String?>[];

  void log() {
    nextNamed.add(name(c.nextPart!));
    notified.add(notificationNextName(c));
    final r = c.logLivePart()!;
    _undo = () => c.undoLog(r.set, drop: r.drop);
  }

  void delete([WorkoutPart? part]) {
    final p = part ?? c.livePart!;
    if (p.drop case final drop?) {
      final at = c.removeDrop(p.block, p.set, drop);
      _undo = () => c.restoreDrop(p.block, p.set, drop, at);
    } else {
      final at = c.removeSet(p.block, p.set);
      _undo = () => c.restoreSet(p.block, p.set, at);
    }
  }

  void undo() => _undo!();

  /// What the rest row says.
  String get row => c.resting
      ? 'rest ${c.restTotal}'
      : c.roundWaiting
      ? 'waits'
      : '-';

  /// Logs everything that is left; ` |` marks a rest that starts.
  String logAll() {
    final out = <String>[];
    while (c.nextPart != null) {
      final part = c.livePart!;
      final before = c.restStart;
      log();
      final starts = c.restStart != null && c.restStart != before;
      if (starts) {
        // The rest of a round lasts the longest among its exercises.
        final longest = c.parts
            .where(part.sameRound)
            .map((p) => c.restSecondsOf(p.block))
            .reduce((a, b) => a > b ? a : b);
        expect(c.restTotal, longest);
      }
      out.add('${name(part)}${starts ? ' |' : ''}');
    }
    return out.join(' ');
  }
}

void main() {
  group('A6, A7 the order, and a rest after the last part of a round', () {
    final cases =
        <(String, _Workout Function(), void Function(_Workout)?, String)>[
          (
            'a superset with equal sets, then a drop set',
            _Workout.superset,
            null,
            'press2 row2 | press3 row3 | raise1 | raise2 | '
                'raise3 raise3.1 raise3.2 | curl1 |',
          ),
          (
            'a drop set only',
            _Workout.drops,
            null,
            'raise3 raise3.1 raise3.2 | curl1 |',
          ),
          (
            'neither: exercise by exercise',
            _Workout.plain,
            null,
            'press2 | press3 | row1 | row2 | row3 | raise1 | raise2 | raise3 | '
                'curl1 |',
          ),
          (
            'unequal sets',
            () => _Workout([
              _ex('press', 3, done: 1, superset: 'ss'),
              _ex('row', 2, done: 1, superset: 'ss'),
              _ex('curl', 1),
            ]),
            null,
            'press2 row2 | press3 | curl1 |',
          ),
          (
            'drops in a superset',
            _Workout.superset,
            (w) => w.c.addDrop(w.blocks[0], w.set(0, 2)),
            'press2 press2.1 row2 | press3 row3 | raise1 | raise2 | '
                'raise3 raise3.1 raise3.2 | curl1 |',
          ),
          (
            'warm-ups in a superset come first and start no rest',
            () => _Workout([
              _ex('press', 2, warm: 2, superset: 'ss'),
              _ex('row', 2, warm: 1, superset: 'ss'),
            ]),
            null,
            'press-w1 press-w2 row-w1 press1 row1 | press2 row2 |',
          ),
          (
            'a superset made after one logged set',
            _Workout.plain,
            (w) => w.join(0, 1),
            'press2 row1 | press3 row2 | row3 | raise1 | raise2 | raise3 | '
                'curl1 |',
          ),
          (
            'a third exercise joins in round 2',
            _Workout.superset,
            (w) => w.join(0, 2),
            'press2 row2 raise1 | press3 row3 raise2 | '
                'raise3 raise3.1 raise3.2 | curl1 |',
          ),
          (
            'a partner that is two sets ahead',
            () => _Workout.plain(raise: 2),
            (w) => w.join(1, 2),
            'press2 | press3 | row1 raise3 | row2 | row3 | curl1 |',
          ),
          (
            'a partner with nothing left joins the rounds before',
            () => _Workout.plain(press: 3),
            (w) => w.join(1, 0),
            'row1 | row2 | row3 | raise1 | raise2 | raise3 | curl1 |',
          ),
          (
            'an exercise joins a superset with nothing open: a new round',
            () => _Workout([
              _ex('press', 2, done: 2, superset: 'ss'),
              _ex('row', 2, done: 2, superset: 'ss'),
              _ex('curl', 2),
            ]),
            (w) => w.join(0, 2),
            'curl1 | curl2 |',
          ),
          (
            'a joining exercise meets the rounds that exist, not a deleted one',
            _Workout.superset,
            (w) {
              w.delete(w.c.partOf(w.set(0, 2)));
              w.delete(w.c.partOf(w.set(1, 2)));
              w.c.addRound(w.blocks[0]);
              w.join(0, 2);
            },
            'press2 row2 raise1 | press3 row3 raise2 | '
                'raise3 raise3.1 raise3.2 | curl1 |',
          ),
          (
            'a deleted set leaves its round to the others',
            _Workout.superset,
            (w) => w.delete(),
            'row2 | press2 row3 | raise1 | raise2 | raise3 raise3.1 raise3.2 | '
                'curl1 |',
          ),
          (
            'a deleted set comes back where it was',
            _Workout.superset,
            (w) => w
              ..delete()
              ..undo(),
            'press2 row2 | press3 row3 | raise1 | raise2 | '
                'raise3 raise3.1 raise3.2 | curl1 |',
          ),
          (
            'its round taken by then, it comes back last in a new round',
            _Workout.superset,
            (w) {
              w.delete(w.c.partOf(w.set(0, 3)));
              w.c
                ..addSet(w.blocks[0])
                ..updateCatalogMetric(w.set(0, 3), 'reported_load', '70');
              w.undo();
              expect(w.set(0, 4).id, 'press-3');
              expect(w.set(0, 3).catalog!.metrics['reported_load']!.raw, '70');
            },
            'press2 row2 | press3 row3 | press4 | raise1 | raise2 | '
                'raise3 raise3.1 raise3.2 | curl1 |',
          ),
          (
            'a new round after unequal sets',
            _Workout.superset,
            (w) {
              w.delete(w.c.partOf(w.set(1, 3)));
              w.c.addRound(w.blocks[1]);
            },
            'press2 row2 | press3 | press4 row3 | raise1 | raise2 | '
                'raise3 raise3.1 raise3.2 | curl1 |',
          ),
          (
            'a set for one exercise alone, into the next round or a new one',
            () => _Workout([
              _ex('press', 3, superset: 'ss'),
              _ex('row', 1, superset: 'ss'),
            ]),
            (w) {
              for (var i = 0; i < 3; i++) {
                w.c.appendCatalogSet(
                  w.blocks[1],
                  w.blocks[1].catalogSelection!,
                );
              }
            },
            'press1 row1 | press2 row2 | press3 row3 | row4 |',
          ),
          (
            'the last set of an exercise deleted, it joins the current round',
            () => _Workout([
              _ex('press', 3, done: 1, superset: 'ss'),
              _ex('row', 1, done: 1, superset: 'ss'),
            ]),
            (w) {
              w.delete(w.c.partOf(w.set(1, 1)));
              w.c.addSet(w.blocks[1]);
            },
            'press2 row1 | press3 |',
          ),
          (
            'the tapped part goes first, then the order again',
            _Workout.superset,
            (w) => w.c.focusSet(w.set(1, 3)),
            'row3 press2 row2 | press3 | raise1 | raise2 | '
                'raise3 raise3.1 raise3.2 | curl1 |',
          ),
        ];
    for (final (name, build, change, want) in cases) {
      test(name, () {
        final w = build();
        change?.call(w);
        expect(w.logAll(), want);
        // A10: the Next line names the part the bar logs, and the
        // notification that part's exercise.
        final parts = want.split(' ').where((word) => word != '|').toList();
        expect(w.nextNamed, parts);
        expect(w.notified, [
          for (final part in parts) RegExp('^[a-z]+').stringMatch(part),
        ]);
        // S7: at most one set in a round, in the order of the rounds.
        for (final group in w.c.groups.where((g) => g.length > 1)) {
          for (final block in group) {
            final rounds = [for (final s in block.workingSets) s.round!];
            expect(rounds, rounds.toSet().toList()..sort());
          }
        }
      });
    }

    test('the screen counts the rounds that exist', () {
      final w = _Workout.superset();
      w.delete(w.c.partOf(w.set(0, 2)));
      w.delete(w.c.partOf(w.set(1, 2)));
      expect(
        [
          for (final part in w.c.parts.where((p) => p.inSuperset))
            '${_Workout.name(part)}:${part.round}',
        ].join(' '),
        'press1:1 row1:1 press2:2 row2:2',
      );
    });

    test('a set deleted just before a superset is made comes back at its '
        'place, in the first exercise and in the one that joins', () {
      for (final (anchor, added, want) in [
        (0, 1, 'press2 | press3 row1 | row2 | row3 |'),
        (1, 0, 'press2 | row1 press3 | row2 | row3 |'),
      ]) {
        for (final undone in [true, false]) {
          final w = _Workout.plain();
          final deleted = w.set(0, 2);
          w.delete(w.c.partOf(deleted));
          w.join(anchor, added);
          if (undone) {
            w.undo();
            expect(w.set(0, 2), same(deleted));
          }
          // The set after the deleted one stayed live; log in the order.
          w.c.focusSet(w.c.parts.firstWhere((part) => !part.done).set);
          expect(
            w.logAll(),
            startsWith(
              undone
                  ? want
                  // Without Undo no exercise is left alone in a round.
                  : anchor == 0
                  ? 'press2 row1 | row2 | row3 |'
                  : 'row1 press2 | row2 | row3 |',
            ),
          );
        }
      }
      // The last set comes back into the round after the one before it.
      final w = _Workout.plain();
      w.delete(w.c.partOf(w.set(0, 3)));
      w
        ..join(0, 1)
        ..undo();
      expect(w.logAll(), startsWith('press2 row1 | press3 row2 | row3 |'));
    });

    test('a set deleted before a join moves its round with the others', () {
      final w = _Workout.superset();
      w.c.toggleDone(w.blocks[2], w.set(2, 1));
      w.c.toggleDone(w.blocks[2], w.set(2, 2));
      w.delete(w.c.partOf(w.set(0, 3)));
      w.join(0, 2);
      w.undo();
      expect(
        w.logAll(),
        startsWith('press2 row2 raise3 raise3.1 raise3.2 | press3 row3 |'),
      );
    });
  });

  group('A7 what the rest row says after each step', () {
    void log(_Workout w) => w.log();
    void undo(_Workout w) => w.undo();
    void delete(_Workout w) => w.delete();
    void restNow(_Workout w) => w.c.restNow();
    // Press, row and raise in one superset, press logged in round 2.
    void three(_Workout w) => w
      ..join(0, 2)
      ..log();
    void Function(_Workout) notDone(int exercise) =>
        (w) => w.c.undoLog(w.set(exercise, 2));

    final cases =
        <
          (
            String,
            _Workout Function(),
            List<void Function(_Workout)>,
            List<String>,
          )
        >[
          (
            'neither: every working set rests',
            _Workout.plain,
            [log, log, log],
            ['rest 120', 'rest 120', 'rest 90'],
          ),
          (
            'a round of two, the longest rest',
            _Workout.superset,
            [log, log],
            ['waits', 'rest 120'],
          ),
          (
            'undo inside a round',
            _Workout.superset,
            [log, undo],
            ['waits', '-'],
          ),
          (
            'undo of the log that ended the round',
            _Workout.superset,
            [log, log, undo, log],
            ['waits', 'rest 120', 'waits', 'rest 120'],
          ),
          (
            'the last open part deleted, and back',
            _Workout.superset,
            [log, delete, undo],
            ['waits', 'rest 120', 'waits'],
          ),
          (
            'two planned drops skipped, and the last one back',
            _Workout.drops,
            [log, delete, delete, undo],
            ['waits', 'waits', 'rest 60', 'waits'],
          ),
          (
            'Rest now, then a delete starts nothing',
            _Workout.superset,
            [log, restNow, delete],
            ['waits', 'rest 120', 'rest 120'],
          ),
          (
            'the partner removed while the round waits',
            _Workout.superset,
            [log, (w) => w.c.removeBlock(w.blocks[1])],
            ['waits', 'rest 120'],
          ),
          (
            'a split while the round waits',
            _Workout.superset,
            [log, (w) => w.c.splitSuperset(w.blocks[1])],
            ['waits', 'rest 120'],
          ),
          (
            'a split during a rest changes nothing',
            _Workout.superset,
            [log, log, (w) => w.c.splitSuperset(w.blocks[1])],
            ['waits', 'rest 120', 'rest 120'],
          ),
          (
            'an old open part deleted during a rest',
            _Workout.superset,
            [
              (w) => w
                ..c.markNotDone(w.set(1, 1))
                ..c.focusSet(w.set(0, 2))
                ..log()
                ..c.focusSet(w.set(1, 2))
                ..log(),
              (w) => w.delete(w.c.partOf(w.set(1, 1))),
            ],
            ['rest 120', 'rest 120'],
          ),
          (
            'a drop added to the set just logged',
            _Workout.plain,
            [log, (w) => w.c.addDrop(w.blocks[0], w.set(0, 2)), log],
            ['rest 120', 'waits', 'rest 120'],
          ),
          (
            'a drop added to a set of a round that is long over',
            _Workout.plain,
            [log, (w) => w.c.addDrop(w.blocks[0], w.set(0, 1))],
            ['rest 120', 'rest 120'],
          ),
          (
            'a part of another round logged',
            _Workout.superset,
            [
              log,
              (w) => w
                ..c.focusSet(w.set(2, 1))
                ..log(),
              undo,
            ],
            ['waits', 'rest 60', 'waits'],
          ),
          (
            'a warm-up changes neither a rest nor a wait',
            () => _Workout([
              _ex('press', 2, warm: 2, rest: 120, superset: 'ss'),
              _ex('row', 2, superset: 'ss'),
            ]),
            [
              (w) => w
                ..c.focusSet(w.set(0, 1))
                ..log(),
              log,
              (w) => w
                ..c.focusSet(w.set(1, 1))
                ..log(),
              log,
            ],
            ['waits', 'waits', 'rest 120', 'rest 120'],
          ),
          (
            'three: undo the second log, then skip what is left',
            _Workout.superset,
            [three, log, undo, delete, delete],
            ['waits', 'waits', 'waits', 'waits', 'rest 120'],
          ),
          (
            'three: the only exercise logged is removed',
            _Workout.superset,
            [three, (w) => w.c.removeBlock(w.blocks[0]), delete, delete],
            ['waits', '-', '-', '-'],
          ),
          (
            'three: the only exercise logged is taken out',
            _Workout.superset,
            [three, (w) => w.c.leaveSuperset(w.blocks[0])],
            ['waits', 'rest 120'],
          ),
          (
            'three: one of two logged is taken out',
            _Workout.superset,
            [three, log, (w) => w.c.leaveSuperset(w.blocks[1]), delete],
            ['waits', 'waits', 'waits', 'rest 120'],
          ),
          (
            'three: one of two logged is removed',
            _Workout.superset,
            [three, log, (w) => w.c.removeBlock(w.blocks[1]), delete],
            ['waits', 'waits', 'waits', 'rest 120'],
          ),
          (
            'three: both logged ones marked as not done',
            _Workout.superset,
            [three, log, notDone(0), notDone(1)],
            ['waits', 'waits', 'waits', '-'],
          ),
          (
            'the logged set of a waiting round deleted, and back',
            _Workout.superset,
            [log, (w) => w.delete(w.c.partOf(w.set(0, 2))), undo],
            ['waits', '-', 'waits'],
          ),
          (
            'an open part deleted while nothing waits',
            _Workout.superset,
            [delete, undo],
            ['-', '-'],
          ),
          (
            'skip and +30 s',
            _Workout.superset,
            [log, log, (w) => w.c.addRestTime(30), (w) => w.c.stopRest(), undo],
            ['waits', 'rest 120', 'rest 150', '-', '-'],
          ),
        ];
    for (final (name, build, steps, want) in cases) {
      test(name, () {
        final w = build();
        expect([
          for (final step in steps)
            () {
              step(w);
              return w.row;
            }(),
        ], want);
      });
    }

    test('undo brings back the rested mark, but no rest that had run', () {
      final w = _Workout.superset();
      final rested = DateTime(2026, 12, 23, 9, 58);
      w.c.restEndedAt = rested;
      w.log();
      expect(w.c.restEndedAt, rested);
      w.log();
      expect(w.c.restEndedAt, isNull);
      w.undo();
      expect(w.row, 'waits');
      expect(w.c.restEndedAt, rested);
      w.c.startRest(60);
      w
        ..log()
        ..undo();
      expect(w.row, '-');
      expect(w.c.restEndedAt, isNull);
    });

    test('a change of the rest since a delete is kept by its Undo', () {
      final w = _Workout.superset()
        ..log()
        ..delete();
      expect(w.row, 'rest 120');
      w.c.startRest(45);
      w.undo();
      expect(w.row, 'rest 45');
    });

    test('Rest now without a round that waits does nothing', () {
      final w = _Workout.superset();
      var heard = 0;
      w.c
        ..addListener(() => heard++)
        ..restNow();
      expect((heard, w.row), (0, '-'));
    });
  });

  group('A11 what a drop opens with', () {
    Map<String, CatalogMetricEvidence> part(String load, [String? unit]) => {
      'reported_load': _v('reported_load', load, unit),
      'repetitions': _v('repetitions', '8'),
    };
    String open(
      Map<String, CatalogMetricEvidence> before, {
      String unit = 'kg',
      Map<String, CatalogMetricEvidence>? last,
      bool external = true,
    }) {
      final drop = catalogDropOpening(
        selection: syntheticSelection('raise', externalLoad: external),
        before: before,
        loadUnit: unit,
        last: last,
      );
      final load = drop['reported_load'];
      return '${load?.raw} ${load?.unit} × ${drop['repetitions']?.raw}';
    }

    test('20 % less in the displayed unit, rounded, always lighter', () {
      const kg = {
        '60': '47.5',
        '47.5': '37.5',
        '45': '35',
        '25': '20',
        '24': '19',
        '22.5': '18',
        '20': '16',
        '2.5': '2',
        '2': '1',
        '1': '0',
        '0.5': '0',
        '0': '0',
      };
      for (final MapEntry(:key, :value) in kg.entries) {
        expect(open(part(key)), '$value kg × 8', reason: key);
      }
      const lb = {
        '135': '110',
        '50': '40',
        '45': '36',
        '5': '4',
        '3': '2',
        '1': '0',
      };
      for (final MapEntry(:key, :value) in lb.entries) {
        expect(open(part(key, 'lb'), unit: 'lb'), '$value lb × 8', reason: key);
      }
      expect(open(part('60'), unit: 'lb'), '105 lb × 8');
      expect(open(part('100', 'lb')), '37.5 kg × 8');
      for (final unit in ['kg', 'lb']) {
        for (var quarter = 1; quarter < 1200; quarter++) {
          final before = part((quarter / 4).toString(), unit);
          for (final shown in ['kg', 'lb']) {
            final load = catalogDropOpening(
              selection: syntheticSelection('raise', externalLoad: true),
              before: before,
              loadUnit: shown,
            )['reported_load']!;
            expect(
              load.loadKg!.compareTo(before['reported_load']!.loadKg!),
              lessThan(0),
              reason: '${quarter / 4} $unit in $shown',
            );
            expect(load.loadKg!.coefficient.isNegative, isFalse);
          }
        }
      }
    });

    test('the same drop of last time first, whole or not at all', () {
      final last = {
        'reported_load': _v('reported_load', '40'),
        'repetitions': _v('repetitions', '11'),
      };
      expect(open(part('60'), last: last), '40 kg × 11');
      expect(open(part('40'), last: last), '32.5 kg × 8');
      expect(
        open(part('60'), last: {'reported_load': last['reported_load']!}),
        '47.5 kg × 8',
      );
      expect(
        open(part('60'), last: {'repetitions': last['repetitions']!}),
        '47.5 kg × 8',
      );
      // A load that is no external mass is neither compared nor lowered.
      expect(open(part('40'), external: false), '40 kg × 8');
      expect(open(part('40'), last: last, external: false), '40 kg × 11');
    });

    test('it follows the part before it until it is touched or logged', () {
      final w = _Workout.drops();
      final set = w.set(1, 3);
      final [first, second] = set.drops;
      String loads() => [
        for (final d in set.drops) d.metrics['reported_load']!.raw,
      ].join(' ');
      expect(loads(), '47.5 37.5');
      w.c.updateCatalogMetric(set, 'reported_load', '50');
      expect(loads(), '40 32.5');
      w.c.updateCatalogMetric(set, 'reported_load', '30', drop: first);
      expect(
        (loads(), first.touched, set.catalogTouched),
        ('30 25', true, true),
      );
      w.c.updateCatalogMetric(set, 'reported_load', '60');
      expect(loads(), '30 25');
      w.log();
      w.log();
      w.log();
      expect(loads(), '30 25');
      w.c.updateCatalogMetric(set, 'reported_load', '20', drop: first);
      expect(loads(), '20 25', reason: 'a logged drop keeps its value');
      expect(second.touched, isFalse);
    });

    test('a drop goes, comes back and changes unit: the open ones follow', () {
      final w = _Workout.drops();
      final set = w.set(1, 3);
      final first = set.drops.first;
      String loads() => [
        for (final d in set.drops)
          '${d.metrics['reported_load']!.raw}'
              '${d.metrics['reported_load']!.unit}',
      ].join(' ');
      final at = w.c.removeDrop(w.blocks[1], set, first);
      expect(loads(), '47.5kg');
      w.c.restoreDrop(w.blocks[1], set, first, at);
      expect(loads(), '47.5kg 37.5kg');
      w.c.loadUnit = 'lb';
      expect(loads(), '105lb 85lb');
    });

    test('a log carries to later sets and their drops, a drop to none', () {
      final block = buildCatalogBlock(
        resolved: _ex('raise', 2).resolved,
        selection: syntheticSelection(
          'raise',
          label: 'raise',
          externalLoad: true,
        ),
        plannedDrops: 1,
        reference: CatalogLoadReference(
          lastSets: [
            CatalogLastSet(isWarmup: false, metrics: const {}),
            CatalogLastSet(
              isWarmup: false,
              metrics: const {},
              drops: [part('30')..['repetitions'] = _v('repetitions', '13')],
            ),
          ],
        ),
      );
      final w = _Workout([block]);
      final [one, two] = block.workingSets;
      expect(two.drops.single.metrics['reported_load']!.raw, '0');
      w.c.updateCatalogMetric(one, 'reported_load', '50');
      w.log();
      expect(two.catalog!.metrics['reported_load']!.raw, '50');
      expect(two.drops.single.metrics['reported_load']!.raw, '30');
      expect(two.drops.single.metrics['repetitions']!.raw, '13');
      final drop = w.c.addDrop(block, one)!;
      final before = jsonEncode(two.toJson());
      w.c.updateCatalogMetric(one, 'reported_load', '10', drop: drop);
      w.log();
      expect(drop.done, isTrue);
      expect(jsonEncode(two.toJson()), before);
    });
  });

  group('A12 drops while training', () {
    test('Add drop: not on a warm-up, without a load, or at 20 drops', () {
      final w = _Workout([_ex('press', 1, warm: 1)]);
      final block = w.blocks.single;
      expect(w.c.canAddDrop(block.warmupSets.single), isFalse);
      expect(w.c.addDrop(block, block.warmupSets.single), isNull);
      final timed = SetState(
        id: 'plank',
        weightKg: 0,
        reps: 0,
        rir: null,
        isWarmup: false,
        done: false,
        catalog: CatalogSetEvidence(
          selection: syntheticSelection(
            'plank',
            profile: 'duration_load_optional',
          ),
          metrics: const {},
        ),
      );
      expect(w.c.canAddDrop(timed), isFalse);
      for (var i = 0; i < maxCatalogDrops; i++) {
        expect(w.c.addDrop(block, w.set(0, 1)), isNotNull);
      }
      expect(w.c.canAddDrop(w.set(0, 1)), isFalse);
      expect(w.c.addDrop(block, w.set(0, 1)), isNull);
    });

    test('on an open set it adds a row, on a logged one it opens the drop', () {
      final w = _Workout.plain();
      w.c.addDrop(w.blocks[0], w.set(0, 2));
      expect(w.live, 'press2');
      w.c.closeLiveSet();
      final drop = w.c.addDrop(w.blocks[0], w.set(0, 1));
      expect((w.live, w.c.liveSetOpen), ('press1.1', true));
      // A second one, with the first still open, waits its turn.
      w.c.addDrop(w.blocks[0], w.set(0, 1));
      expect(w.c.livePart!.drop, same(drop));
    });

    test('the RIR strip stays while the drops of its set are logged', () {
      final w = _Workout.drops();
      final set = w.set(1, 3);
      w.c.logLivePart(showRir: true);
      expect(w.c.rirPromptSetId, set.id);
      w.log();
      expect(w.c.rirPromptSetId, set.id);
      w.c.focusSet(set, drop: set.drops.last);
      expect(w.c.rirPromptSetId, set.id);
      w.log();
      expect(w.c.rirPromptSetId, set.id);
      w.c.logLivePart(showRir: false);
      expect(w.c.rirPromptSetId, isNull);
    });

    test('a set with an open drop counts as one that is not logged', () {
      final w = _Workout.drops();
      expect(w.c.unloggedWorkingSets, 2);
      w.log();
      expect((w.c.unloggedWorkingSets, w.c.doneWork), (2, 6));
      w
        ..log()
        ..log();
      expect(w.c.unloggedWorkingSets, 1);
    });

    test('an invalid drop is not logged, nor stored after a correction', () {
      final w = _Workout.drops()..log();
      final set = w.set(1, 3);
      final drop = set.drops.first;
      w.c.updateCatalogMetric(set, 'repetitions', '', drop: drop);
      expect(w.c.livePart!.loggable, isFalse);
      expect(w.c.logLivePart, throwsA(anything));
      expect(w.c.canFinish, isTrue);
      w.c.updateCatalogMetric(set, 'repetitions', '6', drop: drop);
      w.log();
      w.c.updateCatalogMetric(set, 'repetitions', '', drop: drop);
      expect(w.c.canFinish, isFalse);
    });

    test('deleting a set takes its live drop along', () {
      final w = _Workout.drops()..log();
      final set = w.set(1, 3);
      w.c.focusSet(set, drop: set.drops.last);
      final at = w.c.removeSet(w.blocks[1], set);
      expect(w.live, 'curl1');
      w.c.restoreSet(w.blocks[1], set, at);
      expect(w.live, 'raise3.1');
      expect(w.row, 'waits');
    });
  });

  group('A13 changing a superset', () {
    /// Everything but the grouping: ids, values, logs, plan and rest.
    String content(_Workout w) => jsonEncode([
      for (final block in w.blocks)
        {
          ...block.toJson()
            ..remove('supersetId')
            ..remove('expanded'),
          'workingSets': [
            for (final set in block.workingSets) set.toJson()..remove('round'),
          ],
        },
      w.c.restStart?.toIso8601String(),
      w.c.restTotal,
    ]);
    String shape(_Workout w) => [
      for (final group in w.c.groups)
        [for (final block in group) block.exercise.name].join('+'),
    ].join(' ');

    test('the live part, the values and a running rest stay', () {
      final w = _Workout.superset()
        ..log()
        ..log();
      final live = w.live, before = content(w);
      final steps = <(void Function(), String)>[
        (() => w.join(0, 3), 'press+row+curl raise'),
        (() => w.c.leaveSuperset(w.blocks[1]), 'press+curl row raise'),
        (() => w.join(2, 1), 'press+curl raise+row'),
        (() => w.join(0, 1), 'press+curl+row raise'),
        (() => w.c.leaveSuperset(w.blocks[1]), 'press+curl row raise'),
        (() => w.c.leaveSuperset(w.blocks[0]), 'press curl row raise'),
        (() => w.join(1, 0), 'curl row+press raise'),
        (() => w.c.splitSuperset(w.blocks[0]), 'curl row press raise'),
      ];
      for (final (step, want) in steps) {
        step();
        expect((shape(w), w.live, content(w)), (want, live, before));
      }
      expect(w.blocks.every((b) => b.supersetId == null), isTrue);
      expect(
        w.blocks.every((b) => b.workingSets.every((s) => s.round == null)),
        isTrue,
      );
    });

    test('an exercise already in it, or gone, changes nothing', () {
      final w = _Workout.superset();
      var heard = 0;
      w.c.addListener(() => heard++);
      w.join(0, 1);
      expect(heard, 0);
      w.c.removeBlock(w.blocks[3]);
      w.join(0, 3);
      expect((heard, shape(w)), (1, 'press+row raise'));
    });
  });

  group('A14 moving, removing, opening and closing', () {
    test('a superset moves as one and nothing lands inside it', () {
      String shape(_Workout w) =>
          [for (final block in w.c.draft.blocks) block.exercise.name].join(' ');
      final w = _Workout.superset();
      w.c.moveGroupTo(0, 2);
      expect(shape(w), 'raise curl press row');
      w.c.moveGroupTo(2, 1);
      expect(shape(w), 'raise press row curl');
      // By the list of exercises, as the reorder sheet moves them.
      w.c.moveBlockTo(1, 2);
      expect(shape(w), 'raise row press curl');
      w.c.moveBlockTo(0, 1);
      expect(shape(w), 'row press raise curl');
      w.c.moveBlockTo(1, 3);
      expect(shape(w), 'raise curl row press');
      expect(w.c.groups.map((g) => g.length), [1, 1, 2]);
    });

    test('removing one of a pair leaves an ordinary exercise', () {
      final w = _Workout.superset();
      final sets = [...w.blocks[1].workingSets];
      w.c.removeBlock(w.blocks[0]);
      expect(w.blocks[1].supersetId, isNull);
      expect(w.blocks[1].workingSets, sets);
      expect(
        w.logAll(),
        'row2 | row3 | raise1 | raise2 | '
        'raise3 raise3.1 raise3.2 | curl1 |',
      );
    });

    test('its exercises are open or closed together', () {
      final w = _Workout.superset();
      List<bool> open() => [for (final b in w.blocks) b.expanded];
      expandOnlyFirst(w.blocks);
      expect(open(), [true, true, false, false]);
      w.c.setExpanded(w.blocks[1], false);
      expect(open(), [false, false, false, false]);
      w.log();
      expect(open(), [false, false, false, false], reason: 'the user shut it');
      w.c.setExpanded(w.blocks[0], true);
      w
        ..log()
        ..log()
        ..log();
      expect(open(), [false, false, true, false]);
      w.undo();
      expect(open(), [true, true, true, false]);
      w.join(0, 3);
      expect(open(), [true, true, true, true]);
    });
  });

  group('A9 the draft', () {
    SessionDraft reread(ActiveSessionController c) => SessionDraft.fromJson(
      jsonDecode(jsonEncode(c.snapshot().toJson())) as Map<String, dynamic>,
    );

    test('killed in the middle of a round, everything comes back', () {
      final w = _Workout.superset()..join(0, 2);
      w.log();
      final drop = w.c.addDrop(w.blocks[0], w.set(0, 2))!;
      w.c.updateCatalogMetric(w.set(0, 2), 'reported_load', '33', drop: drop);
      final before = jsonEncode(w.c.snapshot().toJson());
      final resumed = ActiveSessionController.fromDraft(reread(w.c));
      addTearDown(resumed.dispose);
      expect(resumed.livePart!.id, drop.id);
      expect(jsonEncode(resumed.snapshot().toJson()), before);
      expect(resumed.roundWaiting, isFalse, reason: 'in memory only');
      expect(
        [for (final part in resumed.parts) _Workout.name(part)],
        [for (final part in w.c.parts) _Workout.name(part)],
      );
      // Its exercises are open together however the draft held them.
      final uneven = reread(w.c)..blocks[1].expanded = false;
      final c = ActiveSessionController.fromDraft(uneven);
      addTearDown(c.dispose);
      expect(c.draft.blocks.take(3).every((b) => b.expanded), isTrue);
    });

    test('A8 a plain workout writes none of the new keys, also after a '
        'superset and a drop are undone', () {
      final plain = _Workout.plain();
      final json = jsonEncode(plain.c.snapshot().toJson());
      for (final key in ['supersetId', 'round', 'drops']) {
        expect(json, isNot(contains('"$key"')));
      }
      final keys = plain.set(0, 1).toJson().keys.toList();
      plain.join(0, 1);
      expect(
        jsonEncode(plain.c.snapshot().toJson()),
        allOf(contains('"supersetId"'), contains('"round"')),
      );
      plain.c.splitSuperset(plain.blocks[0]);
      final drop = plain.c.addDrop(plain.blocks[0], plain.set(0, 2))!;
      expect(plain.set(0, 2).toJson().keys, contains('drops'));
      plain.c.removeDrop(plain.blocks[0], plain.set(0, 2), drop);
      expect(plain.set(0, 2).toJson().keys, keys);
      expect(plain.blocks[0].toJson().containsKey('supersetId'), isFalse);
    });

    test('malformed drops are refused', () {
      final w = _Workout.drops();
      Map<String, dynamic> json() =>
          jsonDecode(jsonEncode(w.set(1, 3).toJson())) as Map<String, dynamic>;
      expect(SetState.fromJson(json()).drops.length, 2);
      final metric = json()['drops'][0]['metrics']['repetitions'];
      for (final spoil in <void Function(Map<String, dynamic>)>[
        (j) => j['drops'] = 2,
        (j) => j['drops'][0]['rir'] = 1,
        (j) => j['drops'][0]['metrics'] = {'duration': metric},
        (j) => j['drops'] = List.filled(21, j['drops'][0]),
        (j) => j['drops'] = [null],
      ]) {
        final broken = json();
        spoil(broken);
        expect(() => SetState.fromJson(broken), throwsA(anything));
      }
    });
  });
}
