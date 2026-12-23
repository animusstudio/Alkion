import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/session/exercise_block.dart' show catalogTopForSet;

import '../support/catalog_rows.dart';
import '../support/fake_stores.dart';
import '../support/screen_harness.dart' show syntheticLoadText;

Exercise _ex(String id) =>
    Exercise(id: id, name: id, slug: id, compound: true, isTemplate: false);

/// [exerciseId]'s synthetic selection, its load an external mass.
CatalogSelectionEvidence _selection(String exerciseId) =>
    syntheticSelection(exerciseId, label: exerciseId, externalLoad: true);

/// A set of [w] kg × [reps]; [_b] gives it its block's typed evidence.
SetState _s(
  String id, {
  bool warmup = false,
  bool done = false,
  double w = 100,
  int reps = 5,
}) => SetState(
  id: id,
  weightKg: w,
  reps: reps,
  rir: warmup ? null : 1,
  isWarmup: warmup,
  done: done,
);

/// A catalog block of [id] whose sets carry the evidence of their own
/// weight and reps; [bestKg] is its context's best before this workout.
BlockState _b(
  String id, {
  List<SetState> warm = const [],
  List<SetState> work = const [],
  bool expanded = true,
  double? bestKg,
}) {
  final e = _ex(id);
  final selection = _selection(id);
  for (final set in [...warm, ...work]) {
    set
      ..catalog = syntheticSetEvidence(
        id,
        syntheticLoadText(set.weightKg),
        '${set.reps}',
        selection: selection,
      )
      ..weightKg = 0
      ..reps = 0
      ..weightUnavailable = true;
  }
  return BlockState(
    exercise: e,
    catalogSelection: selection,
    resolved: ResolvedSlot(
      exercise: e,
      workSets: work.length,
      warmupSets: warm.length,
      repLow: 5,
      repHigh: 8,
      rirLow: 1,
      rirHigh: 2,
    ),
    warmupSets: [...warm],
    workingSets: [...work],
    expanded: expanded,
    catalogBaselines: {
      if (bestKg != null)
        selection.compatibilityKey: CatalogMetricEvidence.fromInput(
          syntheticLoadText(bestKg),
          metric: 'reported_load',
          unit: 'kg',
        ),
    },
  );
}

ActiveSessionController _c(List<BlockState> blocks) =>
    ActiveSessionController()..seedForTest(
      SessionDraft(
        templateId: null,
        name: 'W',
        focus: '',
        startedAt: DateTime(2026, 9, 24, 10),
        blocks: blocks,
      ),
    );

void main() {
  group('liveSet', () {
    test('is the first not-done set in on-screen order, warm-ups first', () {
      final a = _b(
        'a',
        warm: [_s('w1', warmup: true, done: true), _s('w2', warmup: true)],
        work: [_s('a1')],
      );
      final c = _c([a]);
      expect(c.liveSet!.set.id, 'w2');
      expect(identical(c.liveSet!.block, a), isTrue);
    });

    test('skips fully done blocks', () {
      final c = _c([
        _b('a', work: [_s('a1', done: true)]),
        _b('b', work: [_s('b1'), _s('b2')]),
      ]);
      expect(c.liveSet!.set.id, 'b1');
    });

    test('is null when every set is done or there are no blocks', () {
      expect(
        _c([
          _b('a', work: [_s('a1', done: true)]),
        ]).liveSet,
        isNull,
      );
      expect(_c([]).liveSet, isNull);
    });

    test('a focused set is live until it is logged, then focus falls back', () {
      final a = _b('a', work: [_s('a1'), _s('a2'), _s('a3')]);
      final c = _c([a]);
      c.focusSet(a.workingSets[2]);
      expect(c.liveSet!.set.id, 'a3');
      c.logLivePart();
      expect(a.workingSets[2].done, isTrue);
      expect(c.liveSet!.set.id, 'a1');
    });
  });

  group('logLivePart', () {
    test('marks the live set done and reports it as newly done', () {
      final a = _b('a', work: [_s('a1'), _s('a2')]);
      final c = _c([a]);
      final heard = <(bool, bool)>[];
      c.addListener(() => heard.add((a.workingSets[0].done, c.resting)));
      final r = c.logLivePart()!;
      expect(r.set.id, 'a1');
      expect(r.newlyDone, isTrue);
      expect(a.workingSets[0].done, isTrue);
      expect(c.liveSet!.set.id, 'a2');
      expect(heard, [(true, false), (true, true)], reason: 'log, then rest');
    });

    test('returns null when there is no live set', () {
      expect(
        _c([
          _b('a', work: [_s('a1', done: true)]),
        ]).logLivePart(),
        isNull,
      );
    });

    test('logging a focused done set keeps it done and clears focus', () {
      final a = _b('a', work: [_s('a1', done: true), _s('a2')]);
      final c = _c([a]);
      c.focusSet(a.workingSets[0]);
      // Corrected in the live card.
      c.updateCatalogMetric(a.workingSets[0], 'reported_load', '102.5');
      final r = c.logLivePart()!;
      expect(r.newlyDone, isFalse);
      expect(a.workingSets[0].done, isTrue);
      expect(syntheticLoadOf(a.workingSets[0]), '102.5');
      expect(c.liveSet!.set.id, 'a2');
      expect(c.rirPromptSetId, isNull);
    });

    test(
      'moving into the next block collapses the finished block and expands the next',
      () {
        final a = _b('a', work: [_s('a1')]);
        final b = _b('b', work: [_s('b1')], expanded: false);
        final c = _c([a, b]);
        c.logLivePart();
        expect(a.expanded, isFalse);
        expect(b.expanded, isTrue);
      },
    );

    test('staying inside the same block keeps its expansion', () {
      final a = _b('a', work: [_s('a1'), _s('a2')]);
      final c = _c([a]);
      c.logLivePart();
      expect(a.expanded, isTrue);
    });

    // Plan 2026-12-18 D7: any exercise can be closed, and an edit that moves
    // the live set into another exercise opens that one, as a log does.
    group('closing an exercise', () {
      test('setExpanded closes the live exercise and saves it once', () {
        final a = _b('a', work: [_s('a1'), _s('a2')]);
        final c = _c([a]);
        var notified = 0;
        c.addListener(() => notified++);
        c.setExpanded(a, false);
        expect(a.expanded, isFalse);
        expect(notified, 1);
        c.setExpanded(a, false);
        expect(notified, 1, reason: 'no change, no save');
        c.logLivePart();
        expect(a.expanded, isFalse, reason: 'the next set is in it');
        expect(c.liveSet!.set.id, 'a2');
      });

      test('Undo into a finished exercise opens it again', () {
        final a = _b('a', work: [_s('a1')]);
        final b = _b('b', work: [_s('b1')], expanded: false);
        final c = _c([a, b]);
        c.logLivePart();
        expect([a.expanded, b.expanded], [false, true]);
        c.undoLog(a.workingSets.single);
        expect(c.liveSet!.set.id, 'a1');
        expect(a.expanded, isTrue);
      });

      test('Undo inside a closed exercise keeps it closed', () {
        final a = _b('a', work: [_s('a1'), _s('a2')]);
        final c = _c([a]);
        c.logLivePart();
        c.setExpanded(a, false);
        c.undoLog(a.workingSets.first);
        expect(c.liveSet!.set.id, 'a1');
        expect(a.expanded, isFalse);
      });

      for (final (name, edit)
          in <(String, void Function(ActiveSessionController, BlockState))>[
            ('removing the exercise', (c, a) => c.removeBlock(a)),
            (
              'removing its last set to do',
              (c, a) => c.removeSet(a, a.workingSets.last),
            ),
            ('reordering it below the next', (c, a) => c.moveBlockTo(0, 1)),
          ]) {
        test('$name opens the exercise the live set moves to', () {
          final a = _b('a', work: [_s('a0', done: true), _s('a1')]);
          final b = _b('b', work: [_s('b1')], expanded: false);
          final c = _c([a, b]);
          edit(c, a);
          expect(c.liveSet!.set.id, 'b1');
          expect(b.expanded, isTrue);
        });
      }
    });

    // A set added to a finished exercise above the live one is the first
    // set still to do: the bar would log a set the user cannot see.
    for (final (name, add)
        in <(String, void Function(ActiveSessionController, BlockState))>[
          ('a set', (c, a) => c.addSet(a)),
          ('a warm-up', (c, a) => c.addWarmupSet(a)),
        ]) {
      test('$name added to a closed, finished exercise above the live one '
          'becomes the live set and opens its exercise', () {
        final a = _b('a', work: [_s('a1', done: true)], expanded: false);
        final b = _b('b', work: [_s('b1')]);
        final c = _c([a, b]);
        expect(c.liveSet!.set.id, 'b1');
        add(c, a);
        expect(c.liveSet!.block, same(a));
        expect(c.liveSet!.set.done, isFalse);
        expect(a.expanded, isTrue);
      });

      test('$name added to the closed live exercise leaves it closed', () {
        final a = _b('a', work: [_s('a1'), _s('a2')]);
        final b = _b('b', work: [_s('b1')], expanded: false);
        final c = _c([a, b]);
        c.setExpanded(a, false);
        add(c, a);
        expect(c.liveSet!.block, same(a));
        expect(a.expanded, isFalse);
        // Added below the live exercise it is not the live set: nothing
        // opens.
        add(c, b);
        expect(c.liveSet!.block, same(a));
        expect([a.expanded, b.expanded], [false, false]);
      });
    }

    test('a removed set restored into a closed exercise above the live one '
        'is the live set again and opens its exercise', () {
      final a = _b('a', work: [_s('a1', done: true), _s('a2')]);
      final b = _b('b', work: [_s('b1')], expanded: false);
      final c = _c([a, b]);
      final set = a.workingSets.last;
      final index = c.removeSet(a, set);
      expect(c.liveSet!.set.id, 'b1');
      c.setExpanded(a, false);
      c.restoreSet(a, set, index);
      expect(c.liveSet!.set.id, 'a2');
      expect(a.expanded, isTrue);
    });

    test('a block with pending sets stays expanded when focus leaves it', () {
      final a = _b('a', work: [_s('a1')], expanded: false);
      final b = _b('b', work: [_s('b1'), _s('b2')]);
      final c = _c([a, b]);
      c.focusSet(b.workingSets[0]);
      c.logLivePart(); // next live is a1, in another block
      expect(b.expanded, isTrue);
      expect(a.expanded, isTrue);
    });
  });

  group('RIR prompt', () {
    test(
      'logging a working set opens the prompt and nothing on a clock closes it',
      () {
        final a = _b('a', work: [_s('a1'), _s('a2')]);
        final c = _c([a]);
        c.logLivePart();
        expect(c.rirPromptSetId, 'a1');
        // Rest starting and ending does not close it.
        c.startRest(90);
        c.stopRest();
        expect(c.rirPromptSetId, 'a1');
      },
    );

    test('picking a value stores it and leaves the prompt open', () {
      final a = _b('a', work: [_s('a1'), _s('a2')]);
      final c = _c([a]);
      c.logLivePart();
      c.setRirFromPrompt(a.workingSets[0], 3);
      expect(a.workingSets[0].rir, 3);
      expect(c.rirPromptSetId, 'a1');
    });

    test('logging the next working set moves the prompt to it', () {
      final a = _b('a', work: [_s('a1'), _s('a2')]);
      final c = _c([a]);
      c.logLivePart();
      c.logLivePart();
      expect(c.rirPromptSetId, 'a2');
    });

    test('logging a warm-up opens no prompt and closes an open one', () {
      final a = _b('a', work: [_s('a1')]);
      final b = _b('b', warm: [_s('bw', warmup: true)], work: [_s('b1')]);
      final c = _c([a, b]);
      c.logLivePart();
      expect(c.rirPromptSetId, 'a1');
      c.logLivePart(); // logs the warm-up bw
      expect(c.rirPromptSetId, isNull);
    });

    test('focusing any set closes the strip, including its own', () {
      final a = _b('a', work: [_s('a1'), _s('a2'), _s('a3')]);
      final c = _c([a]);
      c.logLivePart();
      c.focusSet(a.workingSets[2]);
      expect(c.rirPromptSetId, isNull);

      c.logLivePart(); // logs a3, prompt on a3
      expect(c.rirPromptSetId, 'a3');
      c.focusSet(a.workingSets[2]); // its own set: becomes the live card
      expect(c.rirPromptSetId, isNull);
    });

    test('every change to the set list closes it', () {
      final cases =
          <
            String,
            void Function(ActiveSessionController, BlockState, BlockState)
          >{
            'addSet': (c, a, b) => c.addSet(a),
            'addWarmupSet': (c, a, b) => c.addWarmupSet(a),
            'removeSet (another set)': (c, a, b) =>
                c.removeSet(a, a.workingSets[1]),
            'restoreSet': (c, a, b) {
              final s = b.workingSets[0];
              final i = c.removeSet(b, s);
              c.logLivePart(); // reopen on a2 (a1 already logged)
              c.restoreSet(b, s, i);
            },
            'moveBlockTo': (c, a, b) => c.moveBlockTo(0, 1),
            'removeBlock': (c, a, b) => c.removeBlock(b),
          };
      cases.forEach((name, act) {
        final a = _b('a', work: [_s('a1'), _s('a2')]);
        final b = _b('b', work: [_s('b1')]);
        final c = _c([a, b]);
        c.logLivePart();
        expect(c.rirPromptSetId, isNotNull, reason: name);
        act(c, a, b);
        expect(c.rirPromptSetId, isNull, reason: name);
      });
    });

    test('discard resets it', () async {
      final c = _c([
        _b('a', work: [_s('a1')]),
      ]);
      c.logLivePart();
      await c.discard();
      expect(c.rirPromptSetId, isNull);
    });
  });

  group('markNotDone', () {
    test('un-logging a different set closes an open strip', () {
      final a = _b('a', work: [_s('a1', done: true), _s('a2'), _s('a3')]);
      final c = _c([a]);
      c.logLivePart(); // logs a2, strip on a2
      expect(c.rirPromptSetId, 'a2');
      c.markNotDone(a.workingSets[0]);
      expect(c.rirPromptSetId, isNull);
      expect(c.liveSet!.set.id, 'a1');
    });

    test('un-logs the set, makes it live and closes its prompt', () {
      final a = _b('a', work: [_s('a1'), _s('a2')]);
      final c = _c([a]);
      c.logLivePart();
      c.markNotDone(a.workingSets[0]);
      expect(a.workingSets[0].done, isFalse);
      expect(c.liveSet!.set.id, 'a1');
      expect(c.rirPromptSetId, isNull);
    });
  });

  group('remove and restore', () {
    test('removeSet returns the index and restoreSet puts it back there', () {
      final a = _b('a', work: [_s('a1'), _s('a2'), _s('a3')]);
      final c = _c([a]);
      final s = a.workingSets[1];
      final idx = c.removeSet(a, s);
      expect(idx, 1);
      expect(a.workingSets.map((x) => x.id), ['a1', 'a3']);
      c.restoreSet(a, s, idx);
      expect(a.workingSets.map((x) => x.id), ['a1', 'a2', 'a3']);
    });

    test('restores a warm-up into the warm-up list', () {
      final a = _b('a', warm: [_s('w1', warmup: true)], work: [_s('a1')]);
      final c = _c([a]);
      final w = a.warmupSets.single;
      final idx = c.removeSet(a, w);
      c.restoreSet(a, w, idx);
      expect(a.warmupSets.single.id, 'w1');
      expect(a.workingSets.single.id, 'a1');
    });

    test('removing the focused set clears focus', () {
      final a = _b('a', work: [_s('a1'), _s('a2')]);
      final c = _c([a]);
      c.focusSet(a.workingSets[1]);
      c.removeSet(a, a.workingSets[1]);
      expect(c.liveSet!.set.id, 'a1');
    });

    test('restoreSet on a removed block is a no-op', () {
      final a = _b('a', work: [_s('a1')]);
      final c = _c([a]);
      final s = a.workingSets.single;
      final idx = c.removeSet(a, s);
      c.removeBlock(a);
      c.restoreSet(a, s, idx);
      expect(c.draft.blocks, isEmpty);
      expect(a.workingSets, isEmpty);
    });

    test('restoreSet clamps an index past the end', () {
      final a = _b('a', work: [_s('a1')]);
      final c = _c([a]);
      c.restoreSet(a, _s('x'), 99);
      expect(a.workingSets.map((x) => x.id), ['a1', 'x']);
    });

    test('restoreSet after discard does not throw', () async {
      final a = _b('a', work: [_s('a1'), _s('a2')]);
      final c = _c([a]);
      final s = a.workingSets[1];
      final idx = c.removeSet(a, s);
      await c.discard();
      expect(() => c.restoreSet(a, s, idx), returnsNormally);
    });
  });

  group('moveBlockTo', () {
    test('moves a block to its final index and keeps the live set', () {
      final a = _b('a', work: [_s('a1')]);
      final b = _b('b', work: [_s('b1')]);
      final c3 = _b('c', work: [_s('c1')]);
      final c = _c([a, b, c3]);
      var notifies = 0;
      c.addListener(() => notifies++);
      c.moveBlockTo(0, 2);
      expect(c.draft.blocks.map((x) => x.exercise.id), ['b', 'c', 'a']);
      expect(notifies, 1);
      c.moveBlockTo(2, 0);
      expect(c.draft.blocks.map((x) => x.exercise.id), ['a', 'b', 'c']);
      expect(c.liveSet!.set.id, 'a1');
    });

    test('out-of-range or no-op moves change nothing and do not notify', () {
      final c = _c([
        _b('a', work: [_s('a1')]),
        _b('b', work: [_s('b1')]),
      ]);
      var notifies = 0;
      c.addListener(() => notifies++);
      c.moveBlockTo(1, 1);
      c.moveBlockTo(-1, 0);
      c.moveBlockTo(0, 5);
      expect(c.draft.blocks.map((x) => x.exercise.id), ['a', 'b']);
      expect(notifies, 0);
    });
  });

  group('helpers', () {
    test('the set badge marks the heaviest done working set and its PR '
        'status', () {
      final a = _b(
        'a',
        warm: [_s('w', warmup: true, done: true, w: 200)],
        work: [
          _s('a1', done: true, w: 100),
          _s('a2', done: true, w: 105),
          _s('a3', w: 120),
        ],
        bestKg: 102.5,
      );
      final top = a.workingSets[1];
      expect(catalogTopForSet(a, top), (id: 'a2', isPr: true));
      expect(catalogTopForSet(a, a.workingSets.first), (id: 'a2', isPr: false));
      a.catalogBaselines[_selection(
        'a',
      ).compatibilityKey] = CatalogMetricEvidence.fromInput(
        '110',
        metric: 'reported_load',
        unit: 'kg',
      );
      expect(catalogTopForSet(a, top).isPr, isFalse);
      final b = _b('b', work: [_s('b1')]);
      expect(catalogTopForSet(b, b.workingSets.single), (
        id: null,
        isPr: false,
      ));
      // A PR needs a previous best: a first-ever lift is not one.
      final c = _b('c', work: [_s('c1', done: true)]);
      expect(catalogTopForSet(c, c.workingSets.single).isPr, isFalse);
    });

    test('prCount agrees with the set badge: no previous best, no PR', () {
      final first = _b('a', work: [_s('a1', done: true, w: 100)]);
      final beaten = _b(
        'b',
        work: [_s('b1', done: true, w: 105)],
        bestKg: 102.5,
      );
      final held = _b('c', work: [_s('c1', done: true, w: 100)], bestKg: 100);
      final c = _c([first, beaten, held]);
      expect(
        [
          first,
          beaten,
          held,
        ].map((b) => catalogTopForSet(b, b.workingSets.single).isPr),
        [false, true, false],
      );
      expect(c.prCount, 1);
    });

    test('expandOnlyFirst expands the first block and collapses the rest', () {
      final blocks = [_b('a', expanded: false), _b('b'), _b('c')];
      expandOnlyFirst(blocks);
      expect(blocks.map((b) => b.expanded), [true, false, false]);
      expandOnlyFirst([]); // no throw
    });
  });

  // Plan 2026-12-18 D8: one more bit beside the live set says whether its
  // editor is open. The open set is always the bar's set.
  group('the open set', () {
    test('starts open; closing keeps the bar\'s set and tells listeners '
        'once', () {
      final a = _b('a', work: [_s('a1'), _s('a2')]);
      final c = _c([a]);
      expect(c.liveSetOpen, isTrue);
      expect(c.liveSetShown, isTrue);
      var notified = 0;
      c.addListener(() => notified++);
      c.closeLiveSet();
      expect(c.liveSetOpen, isFalse);
      expect(c.liveSetShown, isFalse);
      expect(c.liveSet!.set.id, 'a1');
      expect(c.nextPendingSet!.set.id, 'a1');
      expect(notified, 1);
      c.closeLiveSet();
      expect(notified, 1, reason: 'already closed');
    });

    test('a tap on a row opens that set: the closed live set again, or '
        'another one, which becomes the bar\'s set', () {
      final a = _b('a', work: [_s('a1'), _s('a2')]);
      final c = _c([a]);
      c.focusSet(a.workingSets.first);
      var notified = 0;
      c.addListener(() => notified++);
      c.focusSet(a.workingSets.first);
      expect(notified, 0, reason: 'open and focused already');
      c.closeLiveSet();
      c.focusSet(a.workingSets.first);
      expect(c.liveSetOpen, isTrue);
      expect(c.liveSet!.set.id, 'a1');
      expect(notified, 2);
      c.closeLiveSet();
      c.focusSet(a.workingSets.last);
      expect(c.liveSetOpen, isTrue);
      expect(c.liveSet!.set.id, 'a2');
    });

    for (final (name, act, live)
        in <
          (String, void Function(ActiveSessionController, BlockState), String)
        >[
          ('a log', (c, a) => c.logLivePart(), 'a2'),
          (
            'an undo',
            (c, a) => c
              ..logLivePart()
              ..undoLog(a.workingSets.first),
            'a1',
          ),
          (
            'Mark as not done',
            (c, a) => c
              ..logLivePart()
              ..markNotDone(a.workingSets.first),
            'a1',
          ),
          ('a removal', (c, a) => c.removeSet(a, a.workingSets.first), 'a2'),
          (
            'a removal and its undo',
            (c, a) {
              final set = a.workingSets.first;
              c.restoreSet(a, set, c.removeSet(a, set));
            },
            'a1',
          ),
          ('an added set', (c, a) => c.addSet(a), 'a1'),
          ('closing the exercise', (c, a) => c.setExpanded(a, false), 'a1'),
        ]) {
      test('$name leaves the set closed when it was closed and open when '
          'it was open', () {
        for (final open in [false, true]) {
          final a = _b('a', work: [_s('a1'), _s('a2'), _s('a3')]);
          final c = _c([a]);
          if (!open) c.closeLiveSet();
          act(c, a);
          expect(c.liveSetOpen, open, reason: '$name, open $open');
          expect(c.liveSet!.set.id, live, reason: name);
        }
      });
    }

    test('the values are on screen only while the set is open in an open '
        'exercise', () {
      final a = _b('a', work: [_s('a1')]);
      final c = _c([a]);
      c.setExpanded(a, false);
      expect(c.liveSetOpen, isTrue);
      expect(c.liveSetShown, isFalse);
      c.setExpanded(a, true);
      expect(c.liveSetShown, isTrue);
      c.closeLiveSet();
      expect(c.liveSetShown, isFalse);
      c.logLivePart();
      expect(c.liveSet, isNull);
      expect(c.liveSetShown, isFalse);
    });

    test('open or closed is not in the draft and owes no save; a resumed '
        'workout opens the bar\'s set', () async {
      final store = FakeDraftStore();
      final a = _b('a', work: [_s('a1', done: true), _s('a2'), _s('a3')]);
      final c = ActiveSessionController(draftStore: store)
        ..seedForTest(
          SessionDraft(
            templateId: null,
            name: 'W',
            focus: '',
            startedAt: DateTime(2026, 9, 24, 10),
            blocks: [a],
          ),
        );
      addTearDown(c.dispose);
      c.focusSet(a.workingSets.last);
      await c.flushPersistence();
      final saves = store.saveCount;
      expect(saves, greaterThan(0));
      final before = jsonEncode(c.snapshot().toJson());
      c.closeLiveSet();
      await c.flushPersistence();
      expect(store.saveCount, saves, reason: 'closing a set is not saved');
      expect(jsonEncode(c.snapshot().toJson()), before);

      final resumed = ActiveSessionController()
        ..seedForTest(
          SessionDraft.fromJson(jsonDecode(before) as Map<String, dynamic>),
        );
      addTearDown(resumed.dispose);
      expect(resumed.liveSetOpen, isTrue);
      expect(resumed.liveSetShown, isTrue);
    });

    test('discard resets it', () async {
      final c = _c([
        _b('a', work: [_s('a1')]),
      ]);
      c.closeLiveSet();
      await c.discard();
      expect(c.liveSetOpen, isTrue);
    });
  });
}
