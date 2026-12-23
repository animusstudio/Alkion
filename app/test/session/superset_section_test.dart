import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/session/active_session_screen.dart';
import 'package:alkion/session/exercise_block.dart';
import 'package:alkion/session/live_set_card.dart';
import 'package:alkion/session/log_set_bar.dart';
import 'package:alkion/session/session_header.dart';
import 'package:alkion/session/set_line.dart';
import 'package:alkion/session/superset_section.dart';
import 'package:alkion/settings/settings_service.dart';
import 'package:alkion/theme/alkion_icon.dart';
import 'package:alkion/widgets/rir_picker.dart';
import 'package:alkion/widgets/ruler_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../support/app_fonts.dart';
import '../support/screen_harness.dart';
import '../support/sheet_rows.dart';
import '../support/superset_workout.dart';

// Supersets and drop sets on the live screen (S6 to S12; A7, A10, A12 to A15).
// What the controller decides is in workout_order_test.dart.

void main() {
  setUpAll(preloadAppFonts);

  final harness = ScreenHarness();
  tearDown(harness.close);

  Future<void> wait(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> show(
    WidgetTester tester,
    ActiveSessionController controller, {
    double height = 915,
    bool rir = false,
  }) async {
    addTearDown(controller.dispose);
    await harness.open(tester);
    if (rir) {
      await tester.runAsync(
        () => harness.settings.setRirControls(RirControls.show),
      );
    }
    setPhone(tester, width: 412, height: height);
    await tester.pumpWidget(
      harness.wrap(
        const ActiveSessionScreen(),
        extra: [
          ChangeNotifierProvider<ActiveSessionController>.value(
            value: controller,
          ),
        ],
      ),
    );
    await settleReal(tester, ticks: 8);
  }

  AppLocalizations strings(WidgetTester tester) =>
      AppLocalizations.of(tester.element(find.byType(ActiveSessionScreen)));

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await wait(tester);
    await tester.tap(target);
    await wait(tester);
  }

  Future<void> log(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('log-set-bar')));
    await wait(tester);
  }

  Future<void> menu(WidgetTester tester, String name, String row) async {
    await tap(tester, find.byKey(ValueKey('block-menu-$name')));
    await tester.tap(find.text(row));
    await wait(tester);
  }

  String bar(WidgetTester tester) => tester
      .widgetList<Text>(
        find.descendant(
          of: find.byKey(const Key('log-set-bar')),
          matching: find.byType(Text),
        ),
      )
      .map((text) => text.data)
      .join();

  Finder next(String text) => find.text('Next · $text');

  /// What a screen reader hears for the rows and the open part, from the top.
  List<String> spoken(WidgetTester tester) {
    final rows = find
        .byWidgetPredicate(
          (w) =>
              w is SetLine ||
              w is SupersetSetLine ||
              w is DropLine ||
              w is LiveSetTitle,
          skipOffstage: false,
        )
        .evaluate()
        .toList();
    double top(Element e) =>
        (e.renderObject! as RenderBox).localToGlobal(Offset.zero).dy;
    rows.sort((a, b) => top(a).compareTo(top(b)));
    return [
      for (final row in rows)
        tester
            .getSemantics(find.byElementPredicate((e) => identical(e, row)))
            .label,
    ];
  }

  testWidgets('S12: one section names the superset and its exercises and shows '
      'the sets by round, each with its exercise and values', (tester) async {
    final c = liveWorkout(
      [
        liveExercise('Bench', sets: 2),
        liveExercise('Row', sets: 2, load: '50'),
        liveExercise('Curl', expanded: false),
      ],
      together: [0, 1],
    );
    c.logLivePart();
    c.draft.blocks.first.workingSets.first.rir = 1;
    await show(tester, c, rir: true, height: 1800);

    final section = find.byType(SupersetSection);
    expect(section, findsOneWidget);
    Finder inside(Finder finder) =>
        find.descendant(of: section, matching: finder);
    expect(inside(find.text('SUPERSET')), findsOneWidget);
    expect(inside(find.text('Rest after each round')), findsOneWidget);
    for (final name in ['Bench', 'Row']) {
      expect(inside(find.byKey(ValueKey('block-title-$name'))), findsOneWidget);
      expect(inside(find.byKey(ValueKey('block-menu-$name'))), findsOneWidget);
    }
    expect(inside(find.text('1/2')), findsOneWidget);
    expect(inside(find.text('0/2')), findsOneWidget);
    // An exercise alone stays the section it was.
    expect(find.byType(ExerciseBlock), findsOneWidget);

    double y(Finder finder) => tester.getTopLeft(finder).dy;
    final round1 = y(find.text('ROUND 1')), round2 = y(find.text('ROUND 2'));
    final first = find.byType(SupersetSetLine).first;
    expect(y(first), inExclusiveRange(round1, round2));
    // The open part stands in round 1 under the row of its round.
    expect(y(find.byType(LiveSetTitle)), inExclusiveRange(y(first), round2));
    // RIR and the mark of a top set are small text under the name.
    expect(
      find.descendant(of: first, matching: find.text('RIR 1 · Top set')),
      findsOneWidget,
    );
    await harness.unmount(tester);
  });

  testWidgets('S8, A7, A10: after the first exercise the rest row says No rest '
      'and names the other one; after the last the rest runs', (tester) async {
    final c = liveWorkout(
      [
        liveExercise('Bench', sets: 2, rest: 60),
        liveExercise('Row', sets: 2, rest: 120, load: '50'),
      ],
      together: [0, 1],
    );
    await show(tester, c);
    expect(bar(tester), 'Log set 1');

    await log(tester);
    expect(find.text('No rest'), findsOneWidget);
    expect(find.byKey(const Key('rest-now')), findsOneWidget);
    expect(find.byKey(const Key('rest-skip')), findsNothing);
    expect(next('Row · Set 1 · 50 kg × 8'), findsOneWidget);
    expect(bar(tester), 'Log set 1');
    expect(find.text('Bench · Set 1 logged'), findsOneWidget);
    final header = tester.getSize(find.byType(SessionHeader));

    await log(tester);
    expect(find.text('No rest'), findsNothing);
    expect(c.restTotal, 120);
    expect(find.byKey(const Key('rest-skip')), findsOneWidget);
    // Inside a superset the line always names the exercise.
    expect(next('Bench · Set 2 · 60 kg × 8'), findsOneWidget);
    expect(find.text('Row · Set 1 logged'), findsOneWidget);
    // The list below stays where it is when the wait turns into a rest.
    expect(tester.getSize(find.byType(SessionHeader)), header);
    await harness.unmount(tester);
  });

  testWidgets('A7: Rest now starts the rest of a round that waits; Undo brings '
      'No rest back', (tester) async {
    final c = liveWorkout(
      [
        liveExercise('Bench', sets: 2, rest: 60),
        liveExercise('Row', sets: 2, rest: 120),
        liveExercise('Curl', sets: 2),
      ],
      together: [0, 1, 2],
    );
    await show(tester, c);
    await log(tester);
    expect(find.text('No rest'), findsOneWidget);
    await tester.tap(find.byKey(const Key('rest-now')));
    await wait(tester);
    expect(find.text('No rest'), findsNothing);
    expect(c.resting, isTrue);
    expect(c.restTotal, 120);

    await log(tester);
    expect(find.text('No rest'), findsOneWidget);
    await log(tester);
    expect(c.resting, isTrue);
    await tester.tap(find.text('Undo'));
    await wait(tester);
    expect(find.text('No rest'), findsOneWidget);
    await harness.unmount(tester);
  });

  testWidgets('S12: the exercises open and close together, and the section '
      'closes when all of it is logged', (tester) async {
    final c = liveWorkout(
      [
        liveExercise('Bench', sets: 1),
        liveExercise('Row', sets: 1, drops: 1),
        liveExercise('Curl', expanded: false),
      ],
      together: [0, 1],
    );
    await show(tester, c);
    expect(find.text('ROUND 1').hitTestable(), findsOneWidget);
    await tester.tap(find.byKey(const Key('superset-header')));
    await wait(tester);
    expect(find.text('ROUND 1').hitTestable(), findsNothing);
    // Its exercises stay named, and a tap on one opens both again.
    await tester.tap(find.byKey(const ValueKey('block-title-Row')));
    await wait(tester);
    expect(find.text('ROUND 1').hitTestable(), findsOneWidget);

    await log(tester);
    await log(tester);
    // Row's drop is still open.
    expect(c.draft.blocks[1].expanded, isTrue);
    await log(tester);
    expect(c.draft.blocks.map((b) => b.expanded), [false, false, true]);
    expect(find.text('ROUND 1').hitTestable(), findsNothing);
    await harness.unmount(tester);
  });

  testWidgets('S9: a planned drop is a row under its set, opens like a set '
      'and is logged by the bar; the RIR strip of the set stays', (
    tester,
  ) async {
    final c = liveWorkout([liveExercise('Bench', sets: 1, drops: 2)]);
    await show(tester, c, rir: true);
    expect(find.byType(DropLine), findsNWidgets(2));
    expect(bar(tester), 'Log set 1');

    await log(tester);
    expect(find.text('DROP 1'), findsOneWidget);
    expect(find.byType(DropLine), findsOneWidget);
    expect(bar(tester), 'Log drop 1');
    expect(next('Drop 1 · 47.5 kg × 8'), findsOneWidget);
    expect(find.text('No rest'), findsOneWidget);
    // One strip: the logged set's. The drop has none.
    final strip = find.byType(RirPicker);
    expect(strip, findsOneWidget);
    await tap(tester, find.byKey(const Key('rir-2')));
    expect(c.draft.blocks.single.workingSets.single.rir, 2);

    await log(tester);
    expect(find.text('Drop 1 logged'), findsOneWidget);
    expect(bar(tester), 'Log drop 2');
    expect(strip, findsOneWidget);
    await log(tester);
    expect(c.resting, isTrue);
    expect(c.draft.blocks.single.workingSets.single.complete, isTrue);

    // A tap on a logged drop opens it for a correction.
    await tap(tester, find.byType(DropLine).first);
    expect(find.text('DROP 1 · LOGGED'), findsOneWidget);
    expect(bar(tester), 'Update drop 1');
    await harness.unmount(tester);
  });

  testWidgets('A11: the ruler of an open drop changes that drop alone, and the '
      'rows after an open set follow it', (tester) async {
    final c = liveWorkout([liveExercise('Bench', sets: 1, drops: 1)]);
    await show(tester, c);
    final set = c.draft.blocks.single.workingSets.single;
    Future<void> load(double value) async {
      tester
          .widget<RulerPicker>(
            find.byKey(const ValueKey('catalog-ruler-reported_load')),
          )
          .onChanged(value);
      await wait(tester);
    }

    await load(80);
    expect(
      find.descendant(
        of: find.byType(DropLine),
        matching: find.textContaining('65', findRichText: true),
      ),
      findsOneWidget,
    );
    await log(tester);
    await load(50);
    expect(set.catalog!.metrics['reported_load']!.raw, '80');
    expect(set.drops.single.metrics['reported_load']!.raw, '50');
    await harness.unmount(tester);
  });

  testWidgets('S9, A12: Add drop adds a row to an open set, and on a logged '
      'one opens the new drop and ends its rest', (tester) async {
    final c = liveWorkout([liveExercise('Bench', sets: 2, warm: 1)]);
    await show(tester, c);
    final add = find.byKey(const Key('live-add-drop'));
    // A warm-up offers none.
    expect(find.byKey(const Key('live-delete-set')), findsOneWidget);
    expect(add, findsNothing);
    await log(tester);
    expect(tester.getSize(add).height, greaterThanOrEqualTo(48));
    await tap(tester, add);
    expect(find.byType(DropLine), findsOneWidget);
    expect(bar(tester), 'Log set 1');

    await log(tester);
    await log(tester);
    expect(c.resting, isTrue);
    await tap(tester, find.byType(DropLine));
    await tap(tester, add);
    expect(bar(tester), 'Log drop 2');
    expect(find.text('DROP 2'), findsOneWidget);
    expect(find.text('No rest'), findsOneWidget);
    await harness.unmount(tester);
  });

  testWidgets('A12: no Add drop at 20 drops', (tester) async {
    final c = liveWorkout([liveExercise('Bench', sets: 1, drops: 20)]);
    await show(tester, c);
    expect(find.byKey(const Key('live-delete-set')), findsOneWidget);
    expect(find.byKey(const Key('live-add-drop')), findsNothing);
    await harness.unmount(tester);
  });

  testWidgets('S9: an open drop is deleted at once, a logged one after the '
      'same question as a set; Undo and Mark as not done bring it back', (
    tester,
  ) async {
    final c = liveWorkout([liveExercise('Bench', sets: 1, drops: 2)]);
    await show(tester, c);
    final set = c.draft.blocks.single.workingSets.single;
    final delete = find.byKey(const Key('live-delete-set'));
    await log(tester);
    expect(
      find.descendant(of: delete, matching: find.text('Delete drop')),
      findsOneWidget,
    );
    await tap(tester, delete);
    expect(set.drops, hasLength(1));
    expect(find.text('Drop removed'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await wait(tester);
    expect(set.drops, hasLength(2));

    await log(tester);
    await tap(tester, find.byType(DropLine).first);
    await tap(tester, delete);
    expect(find.text('Remove drop?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await wait(tester);
    expect(set.drops, hasLength(2));

    await tap(tester, find.byKey(const Key('live-mark-not-done')));
    expect(set.done, isTrue);
    expect(set.drops.first.done, isFalse);
    expect(bar(tester), 'Log drop 1');
    await harness.unmount(tester);
  });

  testWidgets('a set with a logged drop is deleted only after the question, '
      'also when the set itself is not done', (tester) async {
    final c = liveWorkout([liveExercise('Bench', sets: 2, drops: 1)]);
    final set = c.draft.blocks.single.workingSets.last;
    set.drops.single.done = true;
    c.focusSet(set);
    await show(tester, c);
    await tap(tester, find.byKey(const Key('live-delete-set')));
    expect(find.text('Remove set?'), findsOneWidget);
    await harness.unmount(tester);
  });

  testWidgets('S11: the menu makes a superset with another exercise, adds a '
      'round to all of it and undoes it', (tester) async {
    final c = liveWorkout([
      liveExercise('Bench', sets: 2),
      liveExercise('Row', sets: 1, expanded: false),
    ]);
    await show(tester, c);
    final l = strings(tester);
    await tap(tester, find.byKey(const ValueKey('block-menu-Bench')));
    expect(
      sheetRows(tester).map((row) => (row.label, row.icon)),
      containsAllInOrder([
        (l.sessionAddSet, AlkionGlyph.add),
        ('Superset with…', AlkionGlyph.link),
        (l.sessionReorderExercises, AlkionGlyph.reorder),
      ]),
    );
    await tester.tap(find.text('Superset with…'));
    await wait(tester);
    await tester.tap(find.byKey(const ValueKey('superset-exercise-0')));
    await wait(tester);
    expect(find.byType(SupersetSection), findsOneWidget);
    expect(c.livePart!.id, 'Bench-1');

    await menu(tester, 'Row', 'Add round');
    expect(c.draft.blocks.map((b) => b.workingSets.length), [3, 2]);
    expect(find.text('ROUND 3', skipOffstage: false), findsOneWidget);

    await menu(tester, 'Bench', 'Edit superset');
    await tester.tap(find.byKey(const Key('superset-split')));
    await wait(tester);
    expect(find.byType(SupersetSection), findsNothing);
    expect(find.byType(ExerciseBlock), findsNWidgets(2));
    expect(c.livePart!.id, 'Bench-1');
    await harness.unmount(tester);
  });

  testWidgets('S11: with three the sheet takes a member or this exercise out, '
      'and says who is in another superset', (tester) async {
    final c = liveWorkout(
      [
        for (final name in ['A', 'B', 'C', 'D', 'E'])
          liveExercise(name, sets: 1, expanded: false),
      ],
      together: [0, 1, 2],
    );
    c.joinSuperset(c.draft.blocks[3], c.draft.blocks[4]);
    await show(tester, c);
    await menu(tester, 'A', 'Edit superset');
    expect(find.text('0/1 sets · in another superset'), findsNWidgets(2));
    await tester.tap(find.byKey(const Key('superset-take-out')));
    await wait(tester);
    expect(c.draft.blocks.map((b) => b.exercise.id), ['B', 'C', 'A', 'D', 'E']);
    await menu(tester, 'B', 'Edit superset');
    // A member is taken out by its own row.
    await tester.tap(find.byKey(const ValueKey('superset-exercise-0')));
    await wait(tester);
    expect(find.byType(SupersetSection), findsOneWidget);
    expect(c.groups.map((g) => g.length), [1, 1, 1, 2]);
    await harness.unmount(tester);
  });

  // The open exercise above gives its room away when it joins.
  for (final (what, height) in [('tall', 915.0), ('short', 640.0)]) {
    testWidgets('S11, A13: the list stays on the superset just made and the '
        'live part stays live ($what screen)', (tester) async {
      final c = liveWorkout([
        liveExercise('Bench', sets: 5),
        for (final name in ['A', 'B', 'C', 'Curl', 'D', 'E', 'F', 'G', 'H'])
          liveExercise(name, expanded: false),
      ]);
      await show(tester, c, height: height);
      final curl = find.byKey(const ValueKey('block-menu-Curl'));
      await scrollIntoView(tester, find.byType(ActiveSessionScreen), curl);
      await wait(tester);
      final before = tester.getCenter(curl).dy;
      await tester.tap(curl);
      await wait(tester);
      await tester.tap(find.text('Superset with…'));
      await wait(tester);
      await tester.tap(find.byKey(const ValueKey('superset-exercise-0')));
      await wait(tester);
      expect(c.groups[3].map((b) => b.exercise.id), ['Curl', 'Bench']);
      expect(c.livePart!.id, 'Bench-1');
      final header = find.byKey(const Key('superset-header'));
      expect(header.hitTestable(), findsOneWidget);
      expect(
        find.byKey(const ValueKey('block-title-Bench')).hitTestable(),
        findsOneWidget,
      );
      expect(tester.getTopLeft(header).dy, lessThanOrEqualTo(before));
      await harness.unmount(tester);
    });
  }

  testWidgets('A14: the reorder sheet moves a superset as one, and its '
      'exercises only inside it', (tester) async {
    final c = liveWorkout(
      [
        for (final name in ['A', 'B', 'C', 'D'])
          liveExercise(name, sets: 1, expanded: false),
      ],
      together: [1, 2],
    );
    await show(tester, c);
    await tester.longPress(find.byKey(const ValueKey('block-title-A')));
    await wait(tester);
    Future<void> drag(Finder handle, double by) async {
      expect(tester.getSize(handle).shortestSide, greaterThanOrEqualTo(48));
      final gesture = await tester.startGesture(tester.getCenter(handle));
      for (var i = 0; i < 10; i++) {
        await gesture.moveBy(Offset(0, by / 10));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up();
      await wait(tester);
    }

    List<String> order() => [for (final b in c.draft.blocks) b.exercise.id];
    final superset = find.byKey(const Key('reorder-handle-superset'));
    // Past the end of the superset an exercise stays in it.
    await drag(find.byKey(const ValueKey('reorder-handle-B')), 200);
    expect(order(), ['A', 'C', 'B', 'D']);
    await drag(find.byKey(const ValueKey('reorder-handle-B')), -200);
    expect(order(), ['A', 'B', 'C', 'D']);
    await drag(superset, -70);
    expect(order(), ['B', 'C', 'A', 'D']);
    await drag(superset, 60);
    expect(order(), ['A', 'B', 'C', 'D']);
    await drag(superset, 240);
    expect(order(), ['A', 'D', 'B', 'C']);
    // An exercise dropped among those of a superset goes past all of it.
    await drag(find.byKey(const ValueKey('reorder-handle-D')), 70);
    expect(order(), ['A', 'B', 'C', 'D']);
    await drag(find.byKey(const ValueKey('reorder-handle-D')), -60);
    expect(order(), ['A', 'D', 'B', 'C']);
    expect(c.groups.map((g) => g.length), [1, 1, 2]);
    await harness.unmount(tester);
  });

  testWidgets('an exercise that joins an open superset does not enter again, '
      'and one new to the workout does', (tester) async {
    final c = liveWorkout(
      [
        for (final name in ['A', 'B', 'C']) liveExercise(name, sets: 1),
      ],
      together: [0, 1],
    );
    await show(tester, c, height: 2000);
    double opacityOf(BlockState block) => tester
        .widgetList<FadeTransition>(
          find.descendant(
            of: find.byKey(ValueKey(block.workingSets.single.id)),
            matching: find.byType(FadeTransition),
          ),
        )
        .first
        .opacity
        .value;
    c.joinSuperset(c.draft.blocks[0], c.draft.blocks[2]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(find.byType(SupersetSection), findsOneWidget);
    for (final block in c.draft.blocks) {
      expect(opacityOf(block), 1);
    }

    final added = liveExercise('D', sets: 1);
    c.draft.blocks.add(added);
    c.joinSuperset(c.draft.blocks[0], added);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(opacityOf(added), lessThan(1));
    expect(opacityOf(c.draft.blocks[2]), 1);
    await wait(tester);
    expect(opacityOf(added), 1);
    await harness.unmount(tester);
  });

  testWidgets('Add drop on a late drop brings the new row into view', (
    tester,
  ) async {
    final c = liveWorkout([
      liveExercise('Bench', sets: 1, drops: 8),
      // Leaves the list room to scroll too far.
      liveExercise('Row', sets: 12),
    ]);
    await show(tester, c, height: 700);
    for (var i = 0; i < 7; i++) {
      await log(tester);
    }
    final set = c.draft.blocks.first.workingSets.single;
    expect(c.livePart?.drop, set.drops[6]);
    await tap(tester, find.byKey(const Key('live-add-drop')));
    expect(set.drops, hasLength(9));
    final row = tester.getRect(find.byKey(ValueKey(set.drops.last.id)));
    final list = tester.getRect(find.byType(ListView));
    expect(row.top, greaterThanOrEqualTo(list.top));
    expect(row.bottom, lessThanOrEqualTo(list.bottom));
    await harness.unmount(tester);
  });

  testWidgets('A15: a screen reader hears round, exercise, set or drop, values '
      'and state, in the order they are logged', (tester) async {
    final semantics = tester.ensureSemantics();
    final c = liveWorkout(
      [
        liveExercise('Bench', sets: 2, warm: 1),
        liveExercise('Row', sets: 2, drops: 1, load: '50'),
      ],
      together: [0, 1],
    );
    c.focusSet(c.draft.blocks[0].workingSets[0]);
    c.logLivePart();
    c.focusSet(c.draft.blocks[0].workingSets[1]);
    // Tall, so every row is laid out.
    await show(tester, c, height: 2400);
    expect(spoken(tester), [
      'Bench, Warm-up, 20 kg × 8, not done',
      'Round 1, Bench, Set 1, 60 kg × 8, Top set, done',
      'Round 1, Row, Set 1, 50 kg × 8, not done',
      'Round 2, Bench, Set 2, not done',
      'Round 2, Row, Set 2, 50 kg × 8, not done',
      'Round 2, Row, Set 2, Drop 1, 40 kg × 8, not done',
    ]);
    c.focusSet(
      c.draft.blocks[1].workingSets[1],
      drop: c.draft.blocks[1].workingSets[1].drops.single,
    );
    await wait(tester);
    expect(spoken(tester).last, 'Round 2, Row, Set 2, Drop 1, not done');
    semantics.dispose();
    await harness.unmount(tester);
  });

  testWidgets('A15: reduced motion shows a log and a new superset at rest', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        FakeAccessibilityFeatures.allOn;
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final c = liveWorkout([
      liveExercise('Bench', sets: 2),
      liveExercise('Row', sets: 2),
    ]);
    await show(tester, c);
    c.joinSuperset(c.draft.blocks[0], c.draft.blocks[1]);
    c.logLivePart();
    c.addDrop(c.draft.blocks[0], c.draft.blocks[0].workingSets[1]);
    await tester.pump();
    await tester.pump();
    final rects = [
      for (final row in find.byType(LivePartRow).evaluate())
        tester.getRect(find.byElementPredicate((e) => identical(e, row))),
    ];
    await wait(tester);
    expect([
      for (final row in find.byType(LivePartRow).evaluate())
        tester.getRect(find.byElementPredicate((e) => identical(e, row))),
    ], rects);
    await harness.unmount(tester);
  });

  testWidgets('a value on the open part rebuilds no exercise, also with drops '
      'that follow it', (tester) async {
    final c = liveWorkout(
      [liveExercise('Bench', sets: 1, drops: 2), liveExercise('Row', sets: 1)],
      together: [0, 1],
    );
    await show(tester, c);
    final section = tester.widget(find.byType(SupersetSection));
    c.updateCatalogMetric(
      c.draft.blocks.first.workingSets.first,
      'reported_load',
      '100',
      asValueChange: true,
    );
    await tester.pump();
    expect(tester.widget(find.byType(SupersetSection)), same(section));
    expect(
      find.descendant(
        of: find.byType(DropLine).first,
        matching: find.textContaining('80', findRichText: true),
      ),
      findsOneWidget,
    );
    expect(find.byType(LogSetBar), findsOneWidget);
    await harness.unmount(tester);
  });
}
