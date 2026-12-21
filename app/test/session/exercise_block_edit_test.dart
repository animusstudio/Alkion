import 'dart:ui' show SemanticsAction, Tristate;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/session/catalog_set_values_editor.dart';
import 'package:alkion/session/exercise_block.dart';
import 'package:alkion/session/live_set_card.dart';
import 'package:alkion/session/set_line.dart';
import 'package:alkion/theme/alkion_icon.dart';
import 'package:alkion/theme/motion.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:alkion/widgets/pr_badge.dart';
import 'package:alkion/widgets/ruler_picker.dart';

import '../support/app_fonts.dart';
import '../support/catalog_rows.dart';
import '../support/fold_trace.dart';
import '../support/icon_finders.dart';
import '../support/l10n_harness.dart';
import '../support/layout_expect.dart';

/// The bench block's selection: an external load, so its sets can be the
/// top set and a PR.
final _bench = syntheticSelection(
  'e1',
  label: 'Bench Press',
  externalLoad: true,
);

/// A catalog block of two 60 kg × 8 sets, as the live workout holds it.
BlockState _block({bool firstDone = false, bool expanded = true}) {
  const exercise = Exercise(
    id: 'e1',
    name: 'Bench Press',
    slug: 'bench',
    compound: true,
    isTemplate: false,
  );
  return BlockState(
    exercise: exercise,
    resolved: const ResolvedSlot(
      exercise: exercise,
      workSets: 2,
      warmupSets: 0,
      repLow: 8,
      repHigh: 10,
      rirLow: 1,
      rirHigh: 2,
    ),
    catalogSelection: _bench,
    warmupSets: [],
    workingSets: [
      syntheticLiveSet('s1', _bench, load: '60', reps: '8', rir: 1)
        ..done = firstDone,
      syntheticLiveSet('s2', _bench, load: '60', reps: '8', rir: 1),
    ],
    expanded: expanded,
  );
}

/// [block]'s best load in the bench context: the baseline a PR beats.
void _baseline(BlockState block, String kg) =>
    block.catalogBaselines[_bench.compatibilityKey] =
        CatalogMetricEvidence.fromInput(
          kg,
          metric: 'reported_load',
          unit: 'kg',
        );

/// The live set's values editor, applying each metric change to the set's
/// evidence as the controller does (`updateCatalogMetric`).
Widget _editor(SetState set) => CatalogSetValuesEditor(
  evidence: set.catalog!,
  unit: UnitService(),
  onMetricChanged: (metric, text, unit) => set.catalog = CatalogSetEvidence(
    selection: set.catalog!.selection,
    metrics: {
      ...set.catalog!.metrics,
      metric: CatalogMetricEvidence.fromInput(text, metric: metric, unit: unit),
    },
  ),
);

CatalogSetEvidence _typed(String context, {bool logged = false}) =>
    CatalogSetEvidence(
      selection: CatalogSelectionEvidence(
        exerciseId: 'synthetic-exercise',
        contextId: 'synthetic-$context',
        contextRevision: 1,
        displayLabel: 'Synthetic press',
        contextLabel: context,
        profile: CatalogMeasurementProfileEvidence.forKey('load_reps'),
      ),
      metrics: logged
          ? {
              'reported_load': CatalogMetricEvidence.fromInput(
                '18',
                metric: 'reported_load',
                unit: 'kg',
              ),
              'repetitions': CatalogMetricEvidence.fromInput(
                '12',
                metric: 'repetitions',
                unit: 'count',
              ),
            }
          : const {},
    );

/// A typed block: s1 logged on the header's Machine A, s2 logged on Machine B,
/// s3 live on Machine A; authored rep range 8–12.
BlockState _typedBlock() {
  final b = _block();
  final typed = BlockState(
    exercise: b.exercise,
    resolved: b.resolved,
    catalogSelection: _typed('Machine A').selection,
    targetRepRange: (low: 8, high: 12),
    warmupSets: [],
    workingSets: [
      for (final (id, context, done) in [
        ('s1', 'Machine A', true),
        ('s2', 'Machine B', true),
        ('s3', 'Machine A', false),
      ])
        SetState(
          id: id,
          weightKg: 0,
          reps: 0,
          rir: 2,
          isWarmup: false,
          done: done,
        )..catalog = _typed(context, logged: done),
    ],
    expanded: true,
  );
  return typed;
}

void main() {
  setUpAll(preloadAppFonts);

  late List<String> removed;
  late List<String> focused;
  late List<String> closed;
  late List<String> unlogged;
  late int menus;

  setUp(() {
    removed = [];
    focused = [];
    closed = [];
    unlogged = [];
    menus = 0;
  });

  Widget host(
    BlockState b, {
    String? live = 's2',
    bool open = true,
    String? prompt,
  }) => wrapL10n(
    SingleChildScrollView(
      child: ExerciseBlock(
        key: const ValueKey('e1'),
        block: b,
        unit: UnitService(),
        now: DateTime.now(),
        liveSetId: live,
        liveSetOpen: open,
        rirPromptSetId: prompt,
        onFocusSet: (_, s) => focused.add(s.id),
        onSetChanged: (_, __) {},
        onRir: (_, __, ___) {},
        onMarkNotDone: (_, s) => unlogged.add(s.id),
        onCloseSet: (_, s) => closed.add(s.id),
        onRemoveSet: (_, s) => removed.add(s.id),
        onMenu: (_) => menus++,
        valuesEditorBuilder: _editor,
      ),
    ),
  );

  /// The block as the live screen drives it: a row tap makes that set the
  /// live one and opens it, a title tap closes it.
  Widget liveHost(BlockState b, {String? live = 's2', bool open = true}) {
    return wrapL10n(
      SingleChildScrollView(
        child: StatefulBuilder(
          builder: (context, setState) => ExerciseBlock(
            key: const ValueKey('e1'),
            block: b,
            unit: UnitService(),
            now: DateTime.now(),
            liveSetId: live,
            liveSetOpen: open,
            rirPromptSetId: null,
            onFocusSet: (_, s) => setState(() {
              focused.add(s.id);
              live = s.id;
              open = true;
            }),
            onSetChanged: (_, __) {},
            onRir: (_, __, ___) {},
            onMarkNotDone: (_, s) => unlogged.add(s.id),
            onCloseSet: (_, s) => setState(() {
              closed.add(s.id);
              open = false;
            }),
            onRemoveSet: (_, s) => removed.add(s.id),
            onMenu: (_) => menus++,
            valuesEditorBuilder: _editor,
          ),
        ),
      ),
    );
  }

  final title = find.byKey(const Key('live-set-title'));
  final rail = find.byKey(const Key('live-set-rail'));
  final delete = find.byKey(const Key('live-delete-set'));
  final notDone = find.byKey(const Key('live-mark-not-done'));
  final rule = find.byKey(const ValueKey('block-rule-e1'));

  /// The folds of set [id]: its row's RIR strip and its editor.
  Finder foldsOf(String id) => foldsIn(find.byKey(ValueKey(id)));

  /// The row of set [id].
  Finder lineOf(String id) => find.descendant(
    of: find.byKey(ValueKey(id)),
    matching: find.byType(SetLine),
  );

  testWidgets('the live set renders as the card, the others as lines', (
    tester,
  ) async {
    await tester.pumpWidget(host(_block(firstDone: true)));
    await tester.pumpAndSettle();
    expect(find.byType(LiveSetCard), findsOneWidget);
    expect(find.byType(LiveSetTitle), findsOneWidget);
    expect(find.byType(SetLine), findsOneWidget);
    expect(lineOf('s1'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('s2')),
        matching: find.byType(LiveSetCard),
      ),
      findsOneWidget,
    );
  });

  testWidgets('tied top sets: only the first one is marked TOP', (
    tester,
  ) async {
    final b = _block(firstDone: true);
    _baseline(b, '100'); // no PR: plain TOP tags
    b.workingSets[1].done = true; // both done at 60kg
    await tester.pumpWidget(host(b, live: null));
    await tester.pumpAndSettle();
    expect(find.text('TOP SET'), findsOneWidget);
    final firstLine = find.ancestor(
      of: find.text('TOP SET'),
      matching: find.byType(SetLine),
    );
    expect(tester.widget<SetLine>(firstLine).set.id, 's1');
  });

  testWidgets('tied top sets: only the first one carries the PR badge', (
    tester,
  ) async {
    // A previous best below the tie makes the top set a PR.
    final b = _block(firstDone: true);
    _baseline(b, '50');
    b.workingSets[1].done = true;
    await tester.pumpWidget(host(b, live: null));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: find.byType(SetLine), matching: find.byType(PRBadge)),
      findsOneWidget,
    );
  });

  testWidgets('a long press on the header reports it', (tester) async {
    var longPresses = 0;
    await tester.pumpWidget(
      wrapL10n(
        SingleChildScrollView(
          child: ExerciseBlock(
            block: _block(),
            unit: UnitService(),
            now: DateTime.now(),
            liveSetId: null,
            rirPromptSetId: null,
            onFocusSet: (_, __) {},
            onSetChanged: (_, __) {},
            onRir: (_, __, ___) {},
            onMarkNotDone: (_, __) {},
            onMenu: (_) {},
            valuesEditorBuilder: _editor,
            onLongPressHeader: () => longPresses++,
          ),
        ),
      ),
    );
    await tester.longPress(find.text('Bench Press'));
    expect(longPresses, 1);
  });

  testWidgets('tapping a line focuses that set', (tester) async {
    await tester.pumpWidget(host(_block(firstDone: true)));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(SetLine));
    expect(focused, ['s1']);
  });

  // Plan 2026-12-18 D7, A9: the exercise holding the live set closes and
  // opens like any other; closed, its live card stays mounted offstage.
  testWidgets('the header closes and opens the block holding the live set', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    try {
      final b = _block(expanded: false);
      await tester.pumpWidget(host(b));
      await tester.pumpAndSettle();
      final header = find.byKey(const ValueKey('block-title-e1'));
      expect(find.byType(LiveSetCard), findsNothing);
      expect(
        find.byType(LiveSetCard, skipOffstage: false),
        findsOneWidget,
        reason: 'a closed block keeps its live card mounted',
      );
      expect(
        tester.getSemantics(header).flagsCollection.isExpanded,
        Tristate.isFalse,
      );
      await tester.tap(header);
      await tester.pumpAndSettle();
      expect(b.expanded, isTrue);
      expect(find.byType(LiveSetCard), findsOneWidget);
      expect(
        tester.getSemantics(header).flagsCollection.isExpanded,
        Tristate.isTrue,
      );
      await tester.tap(header);
      await tester.pumpAndSettle();
      expect(b.expanded, isFalse);
      expect(find.byType(LiveSetCard), findsNothing);
      expect(find.byType(SetLine), findsNothing);
      expect(tester.takeException(), isNull);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('a collapsed block without the live set shows no sets', (
    tester,
  ) async {
    await tester.pumpWidget(host(_block(expanded: false), live: null));
    await tester.pumpAndSettle();
    expect(find.byType(SetLine), findsNothing);
  });

  testWidgets('the header ⋯ is a labelled 48dp button that opens the menu', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    try {
      await tester.pumpWidget(host(_block()));
      await tester.pumpAndSettle();
      final more = find.bySemanticsLabel('Exercise options');
      expect(more, findsOneWidget);
      final node = tester.getSemantics(more);
      expect(node.getSemanticsData().label, 'Exercise options');
      expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
      node.owner!.performAction(node.id, SemanticsAction.tap);
      expect(menus, 1, reason: 'accessibility tap opens the exercise menu');
      expect(
        tester.getSize(find.byKey(const ValueKey('block-menu-e1'))).height,
        greaterThanOrEqualTo(48),
      );
      await tester.tap(more);
      expect(menus, 2, reason: 'the pointer gesture still opens the same menu');
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('the old footer is gone', (tester) async {
    await tester.pumpWidget(host(_block()));
    await tester.pumpAndSettle();
    expect(find.text('Add set'), findsNothing);
    expect(find.text('Remove exercise'), findsNothing);
  });

  testWidgets('horizontal drags cannot delete active or collapsed sets', (
    tester,
  ) async {
    await tester.pumpWidget(host(_block(firstDone: true)));
    await tester.pumpAndSettle();
    expect(find.byType(Dismissible), findsNothing);
    await tester.drag(find.byType(SetLine), const Offset(-600, 0));
    await tester.pumpAndSettle();
    await tester.drag(
      find.byKey(const Key('catalog-ruler-reported_load')),
      const Offset(-100, 0),
    );
    await tester.pumpAndSettle();
    expect(removed, isEmpty);
    expect(find.text('Remove set?'), findsNothing);
  });

  // Plan 2026-12-18 D6, A8: no set has a menu. Delete set and Mark as not
  // done are at the foot of the open set.
  testWidgets('no set row and no open set has a menu button', (tester) async {
    await tester.pumpWidget(host(_block(firstDone: true)));
    await tester.pumpAndSettle();
    for (final id in ['s1', 's2']) {
      expect(find.byKey(ValueKey('set-menu-$id')), findsNothing);
    }
    // The one ⋯ is the exercise menu's.
    expect(findGlyph(AlkionGlyph.more), findsOneWidget);
    expect(find.byType(IconButton), findsOneWidget);
    expect(find.byKey(const ValueKey('block-menu-e1')), findsOneWidget);
    await tester.pumpWidget(host(_block(firstDone: true), open: false));
    await tester.pumpAndSettle();
    expect(findGlyph(AlkionGlyph.more), findsOneWidget);
  });

  testWidgets('a pending open set deletes from its foot without asking', (
    tester,
  ) async {
    await tester.pumpWidget(host(_block()));
    await tester.pumpAndSettle();
    expect(notDone, findsNothing);
    await tester.tap(delete);
    await tester.pumpAndSettle();
    expect(removed, ['s2']);
    expect(find.text('Remove set?'), findsNothing);
  });

  testWidgets('a logged open set asks before it is deleted; cancelling '
      'keeps exact values', (tester) async {
    final block = _block(firstDone: true);
    final before = block.workingSets.first.toJson();
    await tester.pumpWidget(host(block, live: 's1'));
    await tester.pumpAndSettle();
    await tester.tap(delete);
    await tester.pumpAndSettle();
    expect(find.text('Remove set?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(removed, isEmpty);
    expect(block.workingSets.first.toJson(), before);
    expect(delete, findsOneWidget);
    await tester.tap(delete);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(removed, ['s1']);
  });

  testWidgets('Mark as not done at the foot of a logged open set reports '
      'that set', (tester) async {
    await tester.pumpWidget(host(_block(firstDone: true), live: 's1'));
    await tester.pumpAndSettle();
    await tester.tap(notDone);
    expect(unlogged, ['s1']);
    expect(removed, isEmpty);
  });

  // Anything that acts on live-set values settles a gliding ruler first.
  for (final (action, target) in [
    ('Delete set', 'live-delete-set'),
    ('Mark as not done', 'live-mark-not-done'),
    ('closing the set', 'live-set-title'),
  ]) {
    testWidgets('$action commits and stops a moving ruler', (tester) async {
      final logged = target == 'live-mark-not-done';
      final block = _block();
      final set = block.workingSets.last..done = logged;
      await tester.pumpWidget(liveHost(block));
      await tester.pumpAndSettle();
      final before = set.toJson().toString();
      await tester.fling(
        find.byKey(const Key('catalog-ruler-reported_load')),
        const Offset(-120, 0),
        3000,
      );
      await tester.pump(const Duration(milliseconds: 32));
      await tester.tap(find.byKey(Key(target)));
      final committed = set.toJson().toString();
      expect(committed, isNot(before), reason: 'the fling moved the value');
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(set.toJson().toString(), committed);
      expect(tester.takeException(), isNull);
    });
  }

  // The exercise's own header closes it over the live set: the ruler is
  // settled first, so no tick lands in the hidden editor.
  testWidgets('the exercise header commits and stops a moving ruler before '
      'it closes the exercise', (tester) async {
    final block = _block();
    final set = block.workingSets.last;
    await tester.pumpWidget(liveHost(block));
    await tester.pumpAndSettle();
    final before = set.toJson().toString();
    await tester.fling(
      find.byKey(const Key('catalog-ruler-reported_load')),
      const Offset(-120, 0),
      3000,
    );
    await tester.pump(const Duration(milliseconds: 32));
    await tester.tap(find.byKey(const ValueKey('block-title-e1')));
    final committed = set.toJson().toString();
    expect(committed, isNot(before), reason: 'the fling moved the value');
    await tester.pump();
    expect(block.expanded, isFalse);
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(set.toJson().toString(), committed, reason: 'frame $i');
    }
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(set.toJson().toString(), committed);
    expect(
      find.byType(LiveSetCard, skipOffstage: false),
      findsOneWidget,
      reason: 'the closed exercise keeps the open set mounted offstage',
    );
    expect(find.byType(LiveSetCard), findsNothing);
    expect(tester.takeException(), isNull);
  });

  // Plan 2026-12-18 D8, D10, A10, A15: the open set can be closed; closed,
  // it is a row like the others, still marked by the rail.
  testWidgets('a closed live set is a row marked by the rail and read as '
      'selected; no editor stays mounted', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(host(_block(), open: false));
    await tester.pumpAndSettle();
    expect(find.byType(LiveSetCard, skipOffstage: false), findsNothing);
    expect(find.byType(LiveSetTitle), findsNothing);
    expect(find.byType(RulerPicker, skipOffstage: false), findsNothing);
    expect(find.byType(SetLine), findsNWidgets(2));
    expect(tester.widget<SetLine>(lineOf('s1')).next, isFalse);
    expect(tester.widget<SetLine>(lineOf('s2')).next, isTrue);
    expect(
      tester.getSemantics(lineOf('s2')).flagsCollection.isSelected,
      Tristate.isTrue,
    );
    expect(
      tester.getSemantics(lineOf('s1')).flagsCollection.isSelected,
      Tristate.none,
    );
    // The rail spans exactly that row, at its leading edge.
    expect(rail, findsOneWidget);
    final row = tester.getRect(lineOf('s2'));
    final mark = tester.getRect(rail);
    expect((mark.left, mark.top, mark.bottom), (row.left, row.top, row.bottom));
    expect(mark.width, LiveSetRail.width);
    // Both rows are the same height and show their values.
    expect(tester.getSize(lineOf('s1')), tester.getSize(lineOf('s2')));
    expect(find.text('60 kg × 8'), findsNWidgets(2));
    semantics.dispose();
  });

  testWidgets('open, the rail spans the title row and the editor; no set '
      'without the bar has one', (tester) async {
    await tester.pumpWidget(host(_block()));
    await tester.pumpAndSettle();
    expect(rail, findsOneWidget);
    final mark = tester.getRect(rail);
    expect(mark.top, tester.getRect(title).top);
    expect(mark.bottom, tester.getRect(find.byType(LiveSetCard)).bottom);
    expect(mark.left, tester.getRect(lineOf('s1')).left);
    await tester.pumpWidget(host(_block(), live: null));
    await tester.pumpAndSettle();
    expect(rail, findsNothing);
  });

  testWidgets('a tap on the title row closes the set, a tap on its row '
      'opens it again, and a tap on another row opens that one: at most '
      'one is open', (tester) async {
    await tester.pumpWidget(liveHost(_block()));
    await tester.pumpAndSettle();
    expect(find.byType(LiveSetCard), findsOneWidget);
    await tester.tap(title);
    await tester.pumpAndSettle();
    expect(closed, ['s2']);
    expect(focused, isEmpty, reason: 'closing does not change the set');
    expect(find.byType(LiveSetCard, skipOffstage: false), findsNothing);
    expect(tester.widget<SetLine>(lineOf('s2')).next, isTrue);
    // Its row opens it again.
    await tester.tap(lineOf('s2'));
    await tester.pumpAndSettle();
    expect(focused, ['s2']);
    expect(find.byType(LiveSetCard), findsOneWidget);
    expect(lineOf('s2'), findsNothing);
    // Another row: that set opens and this one closes.
    await tester.tap(lineOf('s1'));
    await tester.pumpAndSettle();
    expect(focused, ['s2', 's1']);
    expect(find.byType(LiveSetCard, skipOffstage: false), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('s1')),
        matching: find.byType(LiveSetCard),
      ),
      findsOneWidget,
    );
    expect(lineOf('s2'), findsOneWidget);
    expect(tester.widget<SetLine>(lineOf('s2')).next, isFalse);
    expect(rail, findsOneWidget);
  });

  // Plan 2026-12-18 D11, A14: a set opens and closes on its Fold.
  testWidgets('the set folds open and closed, the row below moving only '
      'with it, its editor still mounted mid-collapse and dropped at the '
      'end', (tester) async {
    final b = _block()
      ..workingSets.add(
        syntheticLiveSet('s3', _bench, load: '60', reps: '8', rir: 1),
      );
    await tester.pumpWidget(liveHost(b, open: false));
    await tester.pumpAndSettle();
    final below = lineOf('s3');
    expectFoldsAlone(
      await traceFolds(
        tester,
        folds: foldsOf('s2'),
        neighbour: below,
        change: () => tester.tap(lineOf('s2')),
      ),
      reason: 'opening',
    );
    expect(find.byType(LiveSetCard), findsOneWidget);
    var midway = false;
    var midwayRulers = 0;
    expectFoldsAlone(
      await traceFolds(
        tester,
        folds: foldsOf('s2'),
        neighbour: below,
        change: () => tester.tap(title),
        atFrame: {
          10: () {
            midway = find
                .byType(LiveSetCard, skipOffstage: false)
                .evaluate()
                .isNotEmpty;
            midwayRulers = find
                .byType(RulerPicker, skipOffstage: false)
                .evaluate()
                .length;
          },
        },
      ),
      reason: 'closing',
    );
    expect(midway, isTrue, reason: 'the editor stays mounted while it folds');
    expect(midwayRulers, 2);
    expect(find.byType(LiveSetCard, skipOffstage: false), findsNothing);
    expect(find.byType(RulerPicker, skipOffstage: false), findsNothing);
    expect(find.byType(AnimatedSize), findsNothing);
  });

  testWidgets('a tap on another row folds the open set closed and that '
      'one open in the same frames; the rows under them never jump', (
    tester,
  ) async {
    final b = _block()
      ..workingSets.add(
        syntheticLiveSet('s3', _bench, load: '60', reps: '8', rir: 1),
      );
    await tester.pumpWidget(liveHost(b, live: 's1'));
    await tester.pumpAndSettle();
    double height(String id) => [
      for (final e in foldsOf(id).evaluate())
        (e.renderObject! as RenderBox).size.height,
    ].fold(0.0, (a, c) => a + c);
    final full = height('s1');
    expect(full, greaterThan(100));
    expect(height('s2'), 0);
    final restTop = tester.getTopLeft(rule).dy;
    await tester.tap(lineOf('s2'));
    var last = (closing: full, opening: 0.0);
    var moved = 0;
    for (var i = 0; i < 80; i++) {
      await tester.pump(foldFrame);
      final now = (closing: height('s1'), opening: height('s2'));
      expect(now.closing, lessThanOrEqualTo(last.closing + 1e-6));
      expect(now.opening, greaterThanOrEqualTo(last.opening - 1e-6));
      for (final step in [
        last.closing - now.closing,
        now.opening - last.opening,
      ]) {
        expect(step, lessThanOrEqualTo(full * .06 + 1e-6), reason: 'frame $i');
      }
      if (now != last) moved++;
      // The two folds are the same editor on the same spring: what one
      // gives the other takes, and the rule under the sets stays put.
      expect(
        tester.getTopLeft(rule).dy,
        moreOrLessEquals(restTop, epsilon: .5),
        reason: 'frame $i',
      );
      last = now;
    }
    expect(moved, greaterThan(10), reason: 'a motion, not a cut');
    expect((height('s1'), height('s2')), (0.0, full));
    expect(find.byType(LiveSetCard, skipOffstage: false), findsOneWidget);
  });

  testWidgets('a closing editor takes no pointer and is not announced', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final b = _block();
    await tester.pumpWidget(liveHost(b));
    await tester.pumpAndSettle();
    final before = b.workingSets.last.toJson().toString();
    expect(find.semantics.byLabel(RegExp('Load')), findsOneWidget);
    expect(find.semantics.byLabel('Delete set'), findsOneWidget);
    await tester.tap(title);
    for (var i = 0; i < 4; i++) {
      await tester.pump(foldFrame);
    }
    final ruler = find.byKey(const Key('catalog-ruler-reported_load'));
    expect(ruler, findsOneWidget, reason: 'still folding');
    expect(
      find.semantics.byLabel(RegExp('Load')),
      findsNothing,
      reason: 'the closing rulers are not announced',
    );
    expect(find.semantics.byLabel('Delete set'), findsNothing);
    await tester.drag(ruler, const Offset(-80, 0), warnIfMissed: false);
    await tester.tap(delete, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(b.workingSets.last.toJson().toString(), before);
    expect(removed, isEmpty);
    semantics.dispose();
  });

  testWidgets('under reduced motion a set opens and closes in one frame, '
      'with no ticker', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        FakeAccessibilityFeatures.allOn;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await tester.pumpWidget(liveHost(_block()));
    await tester.pump();
    final open = tester.getTopLeft(rule).dy;
    await tester.tap(title);
    await tester.pump();
    expect(tester.binding.transientCallbackCount, 0);
    expect(find.byType(LiveSetCard, skipOffstage: false), findsNothing);
    final shut = tester.getTopLeft(rule).dy;
    expect(shut, lessThan(open - 100));
    await tester.tap(lineOf('s2'));
    await tester.pump();
    expect(tester.binding.transientCallbackCount, 0);
    expect(find.byType(LiveSetCard), findsOneWidget);
    expect(tester.getTopLeft(rule).dy, open);
    await tester.tap(lineOf('s1'));
    await tester.pump();
    expect(tester.binding.transientCallbackCount, 0);
    expect(find.byType(LiveSetCard, skipOffstage: false), findsOneWidget);
    expect(tester.getTopLeft(rule).dy, open);
  });

  testWidgets('the title row and the row it folds into are the same '
      'height, so opening cuts nothing in', (tester) async {
    await tester.pumpWidget(host(_block()));
    await tester.pumpAndSettle();
    final open = tester.getSize(title);
    await tester.pumpWidget(host(_block(), open: false));
    await tester.pumpAndSettle();
    expect(tester.getSize(lineOf('s2')), open);
    expect(open.height, greaterThanOrEqualTo(48));
  });

  testWidgets('every set keeps one editor fold whatever its state', (
    tester,
  ) async {
    for (final (live, open) in [('s2', true), ('s2', false), (null, true)]) {
      await tester.pumpWidget(host(_block(), live: live, open: open));
      await tester.pumpAndSettle();
      for (final id in ['s1', 's2']) {
        final folds = tester.widgetList<Fold>(foldsOf(id)).toList();
        expect(
          folds.where((f) => !f.maintainState).length,
          greaterThanOrEqualTo(1),
        );
        expect(folds.last.open, id == live && open, reason: '$id $live $open');
      }
    }
  });

  testWidgets('no overflow on a narrow phone at large text (Italian)', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(
          size: Size(320, 1200),
          textScaler: TextScaler.linear(1.3),
        ),
        child: wrapL10n(
          SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: ExerciseBlock(
                block: _block(firstDone: true),
                unit: UnitService(),
                now: DateTime.now(),
                liveSetId: 's2',
                rirPromptSetId: 's1',
                onFocusSet: (_, __) {},
                onSetChanged: (_, __) {},
                onRir: (_, __, ___) {},
                onMarkNotDone: (_, __) {},
                onRemoveSet: (_, __) {},
                onMenu: (_) {},
                valuesEditorBuilder: _editor,
              ),
            ),
          ),
          locale: const Locale('it'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  // The screen's builder: empty when the set matches the block header.
  String selectionLabel(SetState s) =>
      s.catalog!.selection.contextLabel == 'Machine A'
      ? ''
      : s.catalog!.selection.contextLabel;

  Widget typedHost(
    BlockState b, {
    Widget? Function(SetState)? reference,
    List<int?>? rirs,
    String? prompt,
    bool showRepRange = true,
  }) => SingleChildScrollView(
    child: ExerciseBlock(
      block: b,
      unit: UnitService(),
      now: DateTime.now(),
      liveSetId: 's3',
      rirPromptSetId: prompt,
      showRepRange: showRepRange,
      onFocusSet: (_, __) {},
      onSetChanged: (_, __) {},
      onRir: (_, __, v) => rirs?.add(v),
      onMarkNotDone: (_, __) {},
      onRemoveSet: (_, __) {},
      onMenu: (_) {},
      valuesEditorBuilder: (_) => const SizedBox(height: 40),
      referenceBuilder: reference,
      selectionLabel: selectionLabel,
    ),
  );

  testWidgets('typed lines never repeat the exercise; another setup shows '
      'once', (tester) async {
    await tester.pumpWidget(wrapL10n(typedHost(_typedBlock())));
    await tester.pumpAndSettle();
    // The header names the exercise once; no line repeats it.
    expect(find.text('Synthetic press'), findsOneWidget);
    final lines = tester.widgetList<SetLine>(find.byType(SetLine)).toList();
    expect([for (final l in lines) l.variantLabel], ['', 'Machine B']);
    expect(
      find.descendant(
        of: find.byType(SetLine),
        matching: find.text('Machine B'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(SetLine),
        matching: find.text('18 kg × 12'),
      ),
      findsNWidgets(2),
    );
    expect(find.textContaining('Load (kg)'), findsNothing);
  });

  testWidgets('the open set\'s title shows the authored rep range as a tag', (
    tester,
  ) async {
    await tester.pumpWidget(wrapL10n(typedHost(_typedBlock())));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(LiveSetTitle),
        matching: find.text('8–12'),
      ),
      findsOneWidget,
    );
    await tester.pumpWidget(
      wrapL10n(typedHost(_typedBlock(), showRepRange: false)),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('live-rep-range')), findsNothing);
  });

  testWidgets('an empty reference keeps no gap on the card', (tester) async {
    await tester.pumpWidget(
      wrapL10n(typedHost(_typedBlock(), reference: (_) => null)),
    );
    await tester.pumpAndSettle();
    final none = tester.getSize(find.byType(LiveSetCard)).height;
    expect(
      tester.widget<LiveSetCard>(find.byType(LiveSetCard)).reference,
      isNull,
    );
    await tester.pumpWidget(
      wrapL10n(
        typedHost(_typedBlock(), reference: (_) => const SizedBox.shrink()),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<LiveSetCard>(find.byType(LiveSetCard)).reference,
      isNull,
    );
    expect(tester.getSize(find.byType(LiveSetCard)).height, none);
    await tester.pumpWidget(
      wrapL10n(
        typedHost(
          _typedBlock(),
          reference: (_) => const Text('last 18 kg × 11 · 3d ago'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('last 18 kg × 11 · 3d ago'), findsOneWidget);
  });

  testWidgets('the strip clears the RIR through onRir(null)', (tester) async {
    final rirs = <int?>[];
    await tester.pumpWidget(
      wrapL10n(typedHost(_typedBlock(), rirs: rirs, prompt: 's1')),
    );
    await tester.pumpAndSettle();
    final selected = find.descendant(
      of: find.byType(SetLine).first,
      matching: find.byKey(const Key('rir-2')),
    );
    await tester.ensureVisible(selected);
    await tester.tap(selected);
    expect(rirs, [null]);
    expect(find.text('Clear RIR'), findsNothing);
  });

  for (final code in ['en', 'de', 'it']) {
    testWidgets('a typed block fits 320dp / 2.0x ($code)', (tester) async {
      tester.view.physicalSize = const Size(320, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(
            size: Size(320, 2400),
            textScaler: TextScaler.linear(2.0),
          ),
          child: wrapL10n(
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: typedHost(_typedBlock(), prompt: 's2'),
            ),
            locale: Locale(code),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expectNoSplitWords(tester);
    });
  }
}
