import 'dart:convert';

import 'package:alkion/catalog_ui/catalog_picker.dart';
import 'package:alkion/data/day_template_repository.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/theme/alkion_icon.dart';
import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/motion.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/ui/day_editor.dart';
import 'package:alkion/ui/day_slot_row.dart';
import 'package:alkion/ui/editor_guard.dart';
import 'package:alkion/ui/slot_summary.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_fonts.dart';
import '../support/screen_harness.dart';

// Supersets in the day editor over a real store (supersets and drop sets S11,
// S13; A13, A15, A16): `A+B C` is a superset of A and B, then C.

final en = lookupAppLocalizations(const Locale('en'));

const _names = {'Alpha': 'A', 'Beta': 'B', 'Gamma': 'C', 'Delta': 'D'};

/// Long, and no word of it wider than a narrow phone at large text.
const _long = 'Bankdrücken mit engem Griff und langer Pause unten';

/// A day of four exercises; [supersets] gives items (by place) their IDs.
Future<void> _seed(
  FixtureDatabase d, {
  Map<int, String> supersets = const {},
  Iterable<String>? names,
}) async {
  final ids = <String>[];
  for (final (i, name) in (names ?? _names.keys).indexed) {
    ids.add(await seedExercise(d, 'ex$i', name, muscle: 'chest'));
  }
  await seedDay(d, 'd1', 'Synthetic day', position: 0, exerciseIds: ids);
  for (final MapEntry(key: place, value: id) in supersets.entries) {
    await d.execute('UPDATE day_template_items SET superset_id=? WHERE id=?', [
      id,
      'd1-i$place',
    ]);
  }
}

void main() {
  setUpAll(preloadAppFonts);

  final harness = ScreenHarness();
  tearDown(harness.close);

  late EditorGuard guard;
  late int closed;

  Future<void> mount(
    WidgetTester tester, {
    Locale locale = const Locale('en'),
    Brightness brightness = Brightness.dark,
  }) async {
    guard = EditorGuard();
    closed = 0;
    await tester.pumpWidget(
      harness.wrap(
        Theme(
          data: buildTheme(brightness, defaultWorkoutAccent),
          child: Scaffold(
            body: DayEditor(id: 'd1', onBack: () => closed++, guard: guard),
          ),
        ),
        locale: locale,
      ),
    );
    await settleUntilFound(
      tester,
      find.byType(DaySlotRow),
      where: 'day editor',
    );
    // The dissolve over the loaded editor takes no pointer.
    await settleReal(tester, ticks: 10);
    await tester.pump(const Duration(seconds: 1));
  }

  /// Opens the editor of [_seed] on a phone tall enough for the whole day.
  Future<void> open(
    WidgetTester tester, {
    Map<int, String> supersets = const {},
    Brightness brightness = Brightness.dark,
  }) async {
    await harness.open(tester, seed: (d) => _seed(d, supersets: supersets));
    setPhone(tester, width: 412);
    tester.view.physicalSize = Size(
      tester.view.physicalSize.width,
      2600 * tester.view.devicePixelRatio,
    );
    await mount(tester, brightness: brightness);
    expect(guard.isDirty(), isFalse);
  }

  Future<void> settle(WidgetTester tester) async {
    await settleReal(tester, ticks: 6);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(Motion.springSettle);
  }

  /// The day on screen, top to bottom.
  String shown(WidgetTester tester) {
    final cards = find.byType(DaySlotRow).evaluate().map((element) {
      final card = element.widget as DaySlotRow;
      return (
        letter: _names[card.displayName ?? card.exercise.name] ?? '?',
        top: tester.getTopLeft(find.byWidget(card)).dy,
        joined: card.superset && !card.first,
      );
    }).toList()..sort((a, b) => a.top.compareTo(b.top));
    final text = StringBuffer();
    for (final (i, card) in cards.indexed) {
      if (i > 0) text.write(card.joined ? '+' : ' ');
      text.write(card.letter);
    }
    return text.toString();
  }

  DaySlotRow cardOf(WidgetTester tester, String name) => tester
      .widgetList<DaySlotRow>(find.byType(DaySlotRow))
      .singleWhere((card) => (card.displayName ?? card.exercise.name) == name);

  Rect rectOf(WidgetTester tester, String name) =>
      tester.getRect(find.byWidget(cardOf(tester, name)));

  Finder keyOf(WidgetTester tester, String name, String part) => find.byKey(
    ValueKey('day-slot-$part-${cardOf(tester, name).instanceKey}'),
  );

  /// Opens the card of [name] unless it is, and then its superset sheet.
  Future<void> openSheet(WidgetTester tester, String name) async {
    if (!cardOf(tester, name).expanded) {
      await tester.tap(keyOf(tester, name, 'expand'));
      await settle(tester);
    }
    await tester.tap(keyOf(tester, name, 'superset'));
    await settle(tester);
  }

  Future<void> tapInSheet(WidgetTester tester, Finder row) async {
    await tester.tap(row);
    await settle(tester);
  }

  Finder rowOf(String name) => find.descendant(
    of: find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('superset-exercise-'),
    ),
    matching: find.text(name),
  );

  Future<void> drag(WidgetTester tester, Finder handle, double by) async {
    final gesture = await tester.startGesture(tester.getCenter(handle));
    await tester.pump(const Duration(milliseconds: 20));
    const steps = 20;
    for (var i = 0; i < steps; i++) {
      await gesture.moveBy(Offset(0, by / steps));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pump(const Duration(milliseconds: 400));
    await gesture.up();
    await settle(tester);
  }

  final addExercise = find.widgetWithText(TextButton, en.dayEditorAddExercise);

  /// Every painted box of the exercise list and of Add exercise.
  Iterable<({Rect rect, Decoration decoration})> boxes(WidgetTester tester) =>
      tester
          .renderObjectList<RenderDecoratedBox>(
            find.descendant(
              of: find.byType(DayEditor),
              matching: find.byType(DecoratedBox),
            ),
          )
          .map(
            (box) => (
              rect: box.localToGlobal(Offset.zero) & box.size,
              decoration: box.decoration,
            ),
          );

  /// The section hairlines on the page, top to bottom, as (left, y, right).
  List<(double, double, double)> hairlines(
    WidgetTester tester,
    WorkoutTokens tokens,
  ) => [
    for (final (:rect, :decoration) in boxes(tester))
      if (decoration case BoxDecoration(:final Border border)) ...[
        if (border.top.color == tokens.lineSection &&
            border.top.style == BorderStyle.solid)
          (rect.left, rect.top, rect.right),
        if (border.bottom.color == tokens.lineSection &&
            border.bottom.style == BorderStyle.solid)
          (rect.left, rect.bottom, rect.right),
      ],
  ]..sort((a, b) => a.$2.compareTo(b.$2));

  /// Nothing as wide as the page's content has a surface: no fill, no
  /// rounding, no side line.
  void expectNoSurface(WidgetTester tester, String where) {
    final page = tester.getRect(find.byType(DayEditor));
    final rows = [find.byType(ReorderableListView), addExercise];
    bool wide(double width) => width >= page.width - 32;
    for (final row in rows) {
      final area = tester.getRect(row);
      for (final (:rect, :decoration) in boxes(tester)) {
        if (!wide(rect.width) || !area.contains(rect.center)) continue;
        final box = decoration as BoxDecoration;
        expect(box.color, isNull, reason: where);
        expect(box.borderRadius, isNull, reason: where);
        if (box.border case final Border border) {
          expect(border.left, BorderSide.none, reason: where);
          expect(border.right, BorderSide.none, reason: where);
        }
      }
      for (final element
          in find
              .descendant(
                of: row,
                matching: find.byType(Material),
                matchRoot: true,
              )
              .evaluate()) {
        if (!wide((element.renderObject! as RenderBox).size.width)) continue;
        final material = element.widget as Material;
        final fill = material.type == MaterialType.transparency
            ? 0.0
            : material.color?.a ?? 0;
        expect(fill, 0, reason: where);
        final shape = material.shape;
        expect(
          shape == null || shape == const RoundedRectangleBorder(),
          isTrue,
          reason: '$where: $shape',
        );
      }
      expect(
        find.descendant(of: row, matching: find.byType(ColoredBox)),
        findsNothing,
        reason: where,
      );
    }
  }

  Future<List<Slot>> save(WidgetTester tester) async {
    await tester.tap(find.text(en.dayEditorSaveChanges));
    await settleReal(tester, ticks: 20);
    expect(closed, 1);
    final day = await tester.runAsync(
      () => DayTemplateRepository.local(harness.database).byId('d1'),
    );
    return day!.slots;
  }

  testWidgets('a superset is made, grows, shrinks and is split in the sheet', (
    tester,
  ) async {
    await open(tester);
    expect(shown(tester), 'A B C D');
    expect(find.byType(DaySupersetHeading), findsNothing);

    await openSheet(tester, 'Alpha');
    expect(find.text(en.supersetSheetIntro('Alpha')), findsOneWidget);
    await tapInSheet(tester, rowOf('Gamma'));
    expect(shown(tester), 'A+C B D', reason: 'it moves to its partner');
    expect(find.byType(DaySupersetHeading), findsOneWidget);
    // Each of the two draws its half of the bracket.
    expect(find.byKey(const Key('superset-bracket')), findsNWidgets(2));
    // The card stays open and names its partner.
    expect(cardOf(tester, 'Alpha').expanded, isTrue);
    expect(cardOf(tester, 'Alpha').partners, ['Gamma']);
    expect(guard.isDirty(), isTrue);

    await openSheet(tester, 'Alpha');
    await tapInSheet(tester, rowOf('Delta'));
    expect(shown(tester), 'A+C+D B');

    await openSheet(tester, 'Alpha');
    await tapInSheet(tester, rowOf('Gamma'));
    expect(shown(tester), 'A+D C B', reason: 'a tap on a member takes it out');

    await openSheet(tester, 'Beta');
    expect(find.textContaining(en.supersetInAnother), findsNWidgets(2));
    await tapInSheet(tester, rowOf('Alpha'));
    expect(shown(tester), 'D C B+A', reason: 'a superset of one ends');

    await openSheet(tester, 'Beta');
    await tapInSheet(tester, find.byKey(const Key('superset-split')));
    expect(shown(tester), 'D C B A');
    expect(find.byType(DaySupersetHeading), findsNothing);
    expect(cardOf(tester, 'Beta').partners, isEmpty);
    await harness.unmount(tester);
  });

  testWidgets('this exercise leaves a superset of three', (tester) async {
    await open(tester, supersets: {0: 'x', 1: 'x', 2: 'x'});
    expect(shown(tester), 'A+B+C D');
    await openSheet(tester, 'Alpha');
    await tapInSheet(tester, find.byKey(const Key('superset-take-out')));
    expect(shown(tester), 'B+C A D');
    expect(cardOf(tester, 'Alpha').expanded, isTrue);
    await harness.unmount(tester);
  });

  testWidgets('making and undoing a superset leaves no unsaved change', (
    tester,
  ) async {
    await open(tester);
    await openSheet(tester, 'Alpha');
    await tapInSheet(tester, rowOf('Beta'));
    expect(guard.isDirty(), isTrue);
    await openSheet(tester, 'Alpha');
    await tapInSheet(tester, find.byKey(const Key('superset-split')));
    expect(guard.isDirty(), isFalse);
    await harness.unmount(tester);
  });

  testWidgets('regrouping replays no entrance; only an added exercise enters', (
    tester,
  ) async {
    final bundle = syntheticCatalogBundle();
    await harness.open(tester, seed: _seed, catalog: bundle);
    setPhone(tester, width: 412);
    tester.view.physicalSize = Size(
      tester.view.physicalSize.width,
      2600 * tester.view.devicePixelRatio,
    );
    await mount(tester);

    /// The opacity each card is drawn at, by its letter.
    Map<String, double> drawn() => {
      for (final element in find.byType(DaySlotRow).evaluate())
        _names[(element.widget as DaySlotRow).displayName ??
                (element.widget as DaySlotRow).exercise.name] ??
            '?': tester
            .widgetList<FadeTransition>(
              find.ancestor(
                of: find.byWidget(element.widget),
                matching: find.byType(FadeTransition),
              ),
            )
            .fold(1, (opacity, fade) => opacity * fade.opacity.value),
    };
    const all = {'A': 1.0, 'B': 1.0, 'C': 1.0, 'D': 1.0};

    /// Taps [row] and stops at the first frame that shows [day].
    Future<void> toFirstFrame(Finder row, String day) async {
      await tester.tap(row);
      for (var i = 0; i < 5 && shown(tester) != day; i++) {
        await tester.pump();
      }
      expect(shown(tester), day);
    }

    await openSheet(tester, 'Alpha');
    await toFirstFrame(rowOf('Gamma'), 'A+C B D');
    expect(drawn(), all, reason: 'made');
    await settle(tester);
    await openSheet(tester, 'Alpha');
    await toFirstFrame(rowOf('Delta'), 'A+C+D B');
    expect(drawn(), all, reason: 'grown');
    await settle(tester);
    await openSheet(tester, 'Alpha');
    await toFirstFrame(rowOf('Gamma'), 'A+D C B');
    expect(drawn(), all, reason: 'taken out');
    await settle(tester);
    await openSheet(tester, 'Alpha');
    await toFirstFrame(find.byKey(const Key('superset-split')), 'A D C B');
    expect(drawn(), all, reason: 'split');
    await settle(tester);

    await openSheet(tester, 'Alpha');
    await tapInSheet(tester, rowOf('Beta'));
    await toFirstFrame(keyOf(tester, 'Beta', 'remove'), 'A D C');
    expect(drawn(), {...all}..remove('B'), reason: 'removed');
    await settle(tester);

    await openSheet(tester, 'Alpha');
    await tapInSheet(
      tester,
      find.byKey(const Key('superset-another-exercise')),
    );
    final id = bundle.variantByKey(SyntheticVariant.curl).id;
    await tester.enterText(
      find.byKey(const Key('catalog-search')),
      harness.catalog.index('en').variantLabel(id),
    );
    await tester.pump();
    await tester.pump();
    await tester.tap(find.byKey(ValueKey('variant:$id@default')));
    for (var i = 0; i < 40 && shown(tester) != 'A+? D C'; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump();
    }
    expect(drawn(), {'A': 1.0, '?': 0.0, 'D': 1.0, 'C': 1.0});
    await settle(tester);
    expect(drawn().values, everyElement(1.0));
    await harness.unmount(tester);
  });

  testWidgets('removing one of a pair leaves an ordinary exercise', (
    tester,
  ) async {
    await open(tester, supersets: {0: 'x', 1: 'x'});
    await tester.tap(keyOf(tester, 'Alpha', 'remove'));
    await settle(tester);
    expect(shown(tester), 'B C D');
    expect(cardOf(tester, 'Beta').draft.supersetId, isNull);
    await harness.unmount(tester);
  });

  testWidgets('saving only a new grouping changes nothing else of a slot', (
    tester,
  ) async {
    await open(tester);
    Map<String, Object?> values(Slot s) => {
      'exercise': s.exerciseId,
      'sets': (s.workSets, s.warmupSets),
      'reps': (s.repLow, s.repHigh),
      'rir': (s.rirLow, s.rirHigh, s.rirPolicy),
      'catalog': jsonEncode(s.catalog?.toJson()),
      'targets': jsonEncode({
        for (final target in s.catalogTargets.entries)
          target.key: target.value.toJson(),
      }),
      'drops': s.targetDrops,
    };
    final before = (await tester.runAsync(
      () => DayTemplateRepository.local(harness.database).byId('d1'),
    ))!.slots;
    expect(before.map((s) => s.catalog), everyElement(isNotNull));
    await openSheet(tester, 'Alpha');
    await tapInSheet(tester, rowOf('Beta'));
    final after = await save(tester);
    expect(slotSupersets(after).single.blocks, [after[0], after[1]]);
    expect(after.map((s) => s.id), before.map((s) => s.id));
    expect(after.map(values), before.map(values));
    await harness.unmount(tester);
  });

  testWidgets('a day with a superset and drops saves and reopens', (
    tester,
  ) async {
    await open(tester);
    await openSheet(tester, 'Beta');
    await tapInSheet(tester, rowOf('Delta'));
    await tester.tap(keyOf(tester, 'Beta', 'more'));
    await settle(tester);
    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('day-slot-drops')),
        matching: find.byKey(const Key('stepper-inc')),
      ),
    );
    await settle(tester);
    final slots = await save(tester);
    expect(slots.map((s) => s.exerciseId), ['ex0', 'ex1', 'ex3', 'ex2']);
    expect([for (final s in slotSupersets(slots)) s.blocks.length], [2]);
    expect(slotSupersets(slots).single.blocks, [slots[1], slots[2]]);
    expect(slots.map((s) => s.plannedDrops), [null, 1, null, null]);

    await tester.pumpWidget(const SizedBox());
    await mount(tester);
    expect(shown(tester), 'A B+D C');
    expect(find.text('1 drop'), findsOneWidget);
    expect(guard.isDirty(), isFalse);
    // Only the drops change.
    await tester.tap(keyOf(tester, 'Beta', 'expand'));
    await settle(tester);
    await tester.tap(keyOf(tester, 'Beta', 'more'));
    await settle(tester);
    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('day-slot-drops')),
        matching: find.byKey(const Key('stepper-inc')),
      ),
    );
    await settle(tester);
    expect(guard.isDirty(), isTrue);
    await harness.unmount(tester);
  });

  testWidgets('another exercise from the catalog joins the superset', (
    tester,
  ) async {
    final bundle = syntheticCatalogBundle();
    await harness.open(tester, seed: _seed, catalog: bundle);
    setPhone(tester, width: 412);
    tester.view.physicalSize = Size(
      tester.view.physicalSize.width,
      2600 * tester.view.devicePixelRatio,
    );
    await mount(tester);
    await openSheet(tester, 'Alpha');
    await tapInSheet(
      tester,
      find.byKey(const Key('superset-another-exercise')),
    );
    expect(find.byType(CatalogPicker), findsOneWidget);
    final id = bundle.variantByKey(SyntheticVariant.curl).id;
    await tester.enterText(
      find.byKey(const Key('catalog-search')),
      harness.catalog.index('en').variantLabel(id),
    );
    await tester.pump();
    await tester.pump();
    await tester.tap(find.byKey(ValueKey('variant:$id@default')));
    await settleReal(tester, ticks: 10);
    await settle(tester);
    expect(find.byType(CatalogPicker), findsNothing);
    expect(shown(tester), 'A+? B C D');
    expect(cardOf(tester, 'Alpha').expanded, isFalse);
    await harness.unmount(tester);
  });

  for (final brightness in Brightness.values) {
    testWidgets('exercises are rows on the page parted by one hairline, '
        'closed or open, in ${brightness.name}', (tester) async {
      await open(tester, supersets: {1: 'x', 2: 'x'}, brightness: brightness);
      expect(shown(tester), 'A B+C D');
      final tokens = buildTheme(
        brightness,
        defaultWorkoutAccent,
      ).extension<WorkoutTokens>()!;

      void check(String where) {
        expectNoSurface(tester, where);
        final add = tester.getRect(addExercise);
        // None above the first exercise and none inside the superset.
        expect(hairlines(tester, tokens), [
          (0.0, tester.getTopLeft(find.byType(DaySupersetHeading)).dy, 412.0),
          (0.0, rectOf(tester, 'Delta').top, 412.0),
          (0.0, add.top, 412.0),
          (0.0, add.bottom, 412.0),
        ], reason: where);
        // No gap: the rows follow each other, Add exercise last.
        expect(rectOf(tester, 'Beta').bottom, rectOf(tester, 'Gamma').top);
        expect(rectOf(tester, 'Gamma').bottom, rectOf(tester, 'Delta').top);
        expect(rectOf(tester, 'Delta').bottom, add.top);
      }

      check('closed');
      for (final name in _names.keys) {
        await tester.tap(keyOf(tester, name, 'expand'));
        await settle(tester);
        expect(cardOf(tester, name).expanded, isTrue);
        check('$name open');
      }
      await harness.unmount(tester);
    });
  }

  testWidgets('all artwork stands in one line 16 dp in, the bracket beside it, '
      'and a press reaches the edge', (tester) async {
    await open(tester, supersets: {1: 'x', 2: 'x'});
    for (final name in _names.keys) {
      final row = find.byWidget(cardOf(tester, name));
      final artwork = find.descendant(
        of: row,
        matching: find.byType(SlotThumbnail),
      );
      expect(tester.getTopLeft(artwork).dx, 16, reason: name);
      expect(rectOf(tester, name).left, 0);
      expect(rectOf(tester, name).right, 412);
      expect(tester.getTopLeft(keyOf(tester, name, 'expand')).dx, 0);
    }
    for (final bracket
        in find.byKey(const Key('superset-bracket')).evaluate()) {
      final box = bracket.renderObject! as RenderBox;
      final left = box.localToGlobal(Offset.zero).dx;
      expect(left, greaterThan(0));
      expect(left + box.size.width, lessThan(16));
    }
    // The rest keeps the page margin.
    for (final rest in [
      find.byType(TextField).first,
      find.widgetWithText(FilledButton, en.dayEditorSaveChanges),
    ]) {
      expect(tester.getRect(rest).left, 16);
      expect(tester.getRect(rest).right, 412 - 16);
    }
    await harness.unmount(tester);
  });

  testWidgets('Add exercise is a row with a plus', (tester) async {
    await open(tester);
    final plus = find.descendant(
      of: addExercise,
      matching: find.byType(AlkionIcon),
    );
    expect(tester.widget<AlkionIcon>(plus).glyph, AlkionGlyph.add);
    expect(tester.getTopLeft(plus).dx, 16);
    expect(tester.getSize(addExercise).height, greaterThanOrEqualTo(48));
    await harness.unmount(tester);
  });

  testWidgets('editing the open exercise resizes no other row', (tester) async {
    const names = ['Row', 'Dip', 'Fly', 'Curl', 'Incline triceps extension'];
    await harness.open(
      tester,
      seed: (d) async {
        await _seed(d, names: names);
        await d.execute(
          'UPDATE day_template_items SET target_warmup_sets=0, '
          'target_rir_low=NULL, target_rir_high=NULL '
          "WHERE id<>'d1-i4'",
        );
      },
    );
    setPhone(tester, width: 360);
    tester.view.physicalSize = Size(
      tester.view.physicalSize.width,
      2600 * tester.view.devicePixelRatio,
    );
    await mount(tester, locale: const Locale('de'));
    List<double> others() => [
      for (final name in names.take(4)) rectOf(tester, name).height,
    ];
    final closed = others();
    final last = names.last;
    final before = rectOf(tester, last).height;
    await tester.tap(keyOf(tester, last, 'expand'));
    await settle(tester);
    await tester.tap(keyOf(tester, last, 'more'));
    await settle(tester);
    expect(others(), closed);
    final top = rectOf(tester, last).top;
    for (final stepper in ['drops', 'warmups']) {
      await tester.tap(
        find.descendant(
          of: find.byKey(Key('day-slot-$stepper')),
          matching: find.byKey(const Key('stepper-inc')),
        ),
      );
      await settle(tester);
      expect(others(), closed, reason: stepper);
      expect(rectOf(tester, last).top, top, reason: stepper);
    }

    // Closed, the rows follow the one that grew.
    await tester.tap(keyOf(tester, last, 'expand'));
    await settle(tester);
    final tallest = rectOf(tester, last).height;
    expect(tallest, greaterThan(before));
    expect(tallest * 2 / 3, greaterThan(closed.first));
    expect(others(), everyElement(moreOrLessEquals(tallest * 2 / 3)));
    await harness.unmount(tester);
  });

  group('dragging', () {
    Finder handle(WidgetTester tester, String name) =>
        keyOf(tester, name, 'reorder');
    const group = Key('day-superset-reorder');

    testWidgets('a superset moves as one, down past one and to the end', (
      tester,
    ) async {
      await open(tester, supersets: {0: 'x', 1: 'x'});
      // Down, the heading has to clear its own rows, then half of the next.
      final past =
          rectOf(tester, 'Gamma').center.dy -
          tester.getBottomLeft(find.byType(DaySupersetHeading)).dy;
      await drag(tester, find.byKey(group), past + 8);
      expect(shown(tester), 'C A+B D');
      await drag(tester, find.byKey(group), 400);
      expect(shown(tester), 'C D A+B');
      await drag(tester, find.byKey(group), -500);
      expect(shown(tester), 'A+B C D');
      await harness.unmount(tester);
    });

    testWidgets('a superset goes up past one exercise and back down', (
      tester,
    ) async {
      await open(tester, supersets: {1: 'x', 2: 'x'});
      for (final by in [60.0, 90.0, 120.0, 160.0, 200.0, 260.0]) {
        await drag(tester, find.byKey(group), -by);
        expect(shown(tester), 'B+C A D', reason: 'up by $by');
        // Down, the heading first has to clear the exercise right below it.
        final down = by < 160 ? 160.0 : by;
        await drag(tester, find.byKey(group), down);
        expect(shown(tester), 'A B+C D', reason: 'down by $down');
      }
      await harness.unmount(tester);
    });

    testWidgets('a superset goes past another superset, never into it', (
      tester,
    ) async {
      await open(tester, supersets: {0: 'x', 1: 'x', 2: 'y', 3: 'y'});
      expect(shown(tester), 'A+B C+D');
      for (final by in [100.0, 200.0, 300.0]) {
        await drag(tester, find.byKey(group).last, -by);
        expect(shown(tester), 'C+D A+B', reason: 'up by $by');
        await drag(tester, find.byKey(group).first, by);
        expect(shown(tester), 'A+B C+D', reason: 'down by $by');
      }
      await harness.unmount(tester);
    });

    testWidgets('the dragged superset names its exercises; no entrance '
        'replays after the drop', (tester) async {
      await open(tester, supersets: {1: 'x', 2: 'x'});
      final height = tester.getSize(find.byType(DaySupersetHeading)).height;
      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(group)),
      );
      await tester.pump(const Duration(milliseconds: 20));
      for (var i = 0; i < 10; i++) {
        await gesture.moveBy(const Offset(0, -10));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(find.text('Beta, Gamma'), findsOneWidget);
      expect(tester.getSize(find.byType(DaySupersetHeading)).height, height);
      await gesture.up();
      for (var i = 0; i < 60 && shown(tester) != 'B+C A D'; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(shown(tester), 'B+C A D');
      for (final fade in tester.widgetList<FadeTransition>(
        find.ancestor(
          of: find.byType(DaySlotRow),
          matching: find.byType(FadeTransition),
        ),
      )) {
        expect(fade.opacity.value, 1);
      }
      await settle(tester);
      expect(find.text('Beta, Gamma'), findsNothing);
      await harness.unmount(tester);
    });

    testWidgets('one exercise moves past a superset, never into it', (
      tester,
    ) async {
      await open(tester, supersets: {1: 'x', 2: 'x'});
      expect(shown(tester), 'A B+C D');
      final height =
          tester.getBottomLeft(find.byWidget(cardOf(tester, 'Gamma'))).dy -
          tester.getTopLeft(find.byType(DaySupersetHeading)).dy;
      // Dropped at every depth of the superset, it stands above or below.
      for (final part in [.25, .5, .75, 1.0]) {
        await drag(tester, handle(tester, 'Alpha'), height * part);
        expect(shown(tester), anyOf('A B+C D', 'B+C A D'), reason: '$part');
        if (shown(tester) != 'A B+C D') {
          await drag(tester, handle(tester, 'Alpha'), -height - 40);
          expect(shown(tester), 'A B+C D', reason: 'back from $part');
        }
      }
      // To the upper half of the heading.
      await drag(tester, handle(tester, 'Delta'), -height + 8);
      expect(shown(tester), 'A D B+C');
      await harness.unmount(tester);
    });

    for (final heading in [false, true]) {
      testWidgets('the dragged ${heading ? 'superset' : 'exercise'} is opaque '
          'over the rows below it', (tester) async {
        await open(tester, supersets: {1: 'x', 2: 'x'});
        final gesture = await tester.startGesture(
          tester.getCenter(
            heading ? find.byKey(group) : handle(tester, 'Alpha'),
          ),
        );
        await tester.pump(const Duration(milliseconds: 20));
        for (var i = 0; i < 5; i++) {
          await gesture.moveBy(const Offset(0, 10));
          await tester.pump(const Duration(milliseconds: 16));
        }
        await tester.pump(const Duration(milliseconds: 400));
        final floating = tester.widget<Material>(
          find
              .ancestor(
                of: heading
                    ? find.text('Beta, Gamma')
                    : find.byWidget(cardOf(tester, 'Alpha')),
                matching: find.byWidgetPredicate(
                  (w) => w is Material && w.elevation > 0,
                ),
              )
              .first,
        );
        expect(floating.color!.a, 1);
        // Its chips and artwork stay visible on it.
        final tokens = tester.element(find.byType(ReorderableListView)).tokens;
        expect(floating.color, isNot(tokens.surface2));
        expect(floating.shadowColor, Colors.black);
        await gesture.up();
        await settle(tester);
        await harness.unmount(tester);
      });
    }

    testWidgets('a long name goes up past a short one and past a superset at '
        '320dp 2.0x', (tester) async {
      // Four lines beside the artwork.
      const long = 'Incline dumbbell triceps extension';
      await harness.open(
        tester,
        seed: (d) async {
          await _seed(
            d,
            names: ['Row', 'Dip', 'Fly', 'Curl', long],
            supersets: {1: 'x', 2: 'x'},
          );
          // The short ones show one value, the long one several.
          await d.execute(
            'UPDATE day_template_items SET target_warmup_sets=0, '
            'target_rir_low=NULL, target_rir_high=NULL '
            "WHERE id<>'d1-i4'",
          );
          await d.execute(
            "UPDATE day_template_items SET target_drops=2 WHERE id='d1-i4'",
          );
        },
      );
      setPhone(tester, width: 320, textScale: 2);
      tester.view.physicalSize = Size(
        tester.view.physicalSize.width,
        4200 * tester.view.devicePixelRatio,
      );
      await mount(tester);
      List<String> order() =>
          (tester.widgetList<DaySlotRow>(find.byType(DaySlotRow)).toList()
                ..sort(
                  (a, b) => tester
                      .getTopLeft(find.byWidget(a))
                      .dy
                      .compareTo(tester.getTopLeft(find.byWidget(b)).dy),
                ))
              .map((card) => card.displayName ?? card.exercise.name)
              .toList();
      Future<void> up(double Function() to) async =>
          drag(tester, handle(tester, long), to() - rectOf(tester, long).top);
      // Near the top of the row above; lower down, the list wavers between
      // both places for a row this much taller.
      for (final part in [.02, .05, .1, .15, .2]) {
        double within() =>
            rectOf(tester, 'Curl').top + rectOf(tester, 'Curl').height * part;
        await up(within);
        expect(order(), ['Row', 'Dip', 'Fly', long, 'Curl'], reason: '$part');
        await drag(
          tester,
          handle(tester, long),
          rectOf(tester, 'Curl').height - 8,
        );
        expect(order(), ['Row', 'Dip', 'Fly', 'Curl', long], reason: '$part');
      }
      await up(() => tester.getTopLeft(find.byType(DaySupersetHeading)).dy + 8);
      expect(order(), ['Row', long, 'Dip', 'Fly', 'Curl']);
      await up(
        () => rectOf(tester, 'Row').top + rectOf(tester, 'Row').height / 4,
      );
      expect(order(), [long, 'Row', 'Dip', 'Fly', 'Curl']);
      await harness.unmount(tester);
    });

    testWidgets('an exercise of a superset moves only inside it', (
      tester,
    ) async {
      await open(tester, supersets: {0: 'x', 1: 'x', 2: 'x'});
      await drag(
        tester,
        handle(tester, 'Alpha'),
        rectOf(tester, 'Beta').height,
      );
      expect(shown(tester), 'B+A+C D');
      await drag(tester, handle(tester, 'Beta'), 900);
      expect(shown(tester), 'A+C+B D');
      await drag(tester, handle(tester, 'Beta'), -900);
      expect(shown(tester), 'B+A+C D');
      final slots = await save(tester);
      expect(slotSupersets(slots).single.blocks, hasLength(3));
      expect(slots.map((s) => s.exerciseId), ['ex1', 'ex0', 'ex2', 'ex3']);
      await harness.unmount(tester);
    });
  });

  testWidgets('a screen reader hears the superset, its handles and the row', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await open(tester, supersets: {0: 'x', 1: 'x'});
    expect(find.bySemanticsLabel('Superset: Alpha, Beta'), findsOneWidget);
    expect(
      find.bySemanticsLabel(en.a11yReorderExercise('Alpha, Beta')),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(en.a11yReorderExercise('Beta')),
      findsOneWidget,
    );
    await tester.tap(keyOf(tester, 'Alpha', 'expand'));
    await settle(tester);
    expect(
      tester.getSemantics(keyOf(tester, 'Alpha', 'superset')),
      isSemantics(
        label: 'Superset, Beta',
        isButton: true,
        hasTapAction: true,
        isEnabled: true,
        hasEnabledState: true,
      ),
    );
    await tester.tap(keyOf(tester, 'Gamma', 'expand'));
    await settle(tester);
    expect(
      tester.getSemantics(keyOf(tester, 'Gamma', 'superset')),
      isSemantics(label: 'Superset, None'),
    );
    semantics.dispose();
    await harness.unmount(tester);
  });

  for (final code in ['en', 'de', 'es', 'it']) {
    for (final width in [320.0, 412.0]) {
      for (final textScale in [1.0, 2.0]) {
        final where = '${width.round()}dp ${textScale}x $code';
        testWidgets('a day with a superset holds at $where', (tester) async {
          final semantics = tester.ensureSemantics();
          await harness.open(
            tester,
            seed: (d) => _seed(
              d,
              names: [longExercise, _long, 'Bench Press', 'Row'],
              supersets: {0: 'x', 1: 'x', 2: 'x'},
            ),
          );
          setPhone(tester, width: width, textScale: textScale);
          await mount(tester, locale: Locale(code));
          final editor = find.byType(DayEditor);
          await expectLayoutHoldsWhileScrolling(tester, editor, where);
          for (final key in [
            find.byKey(const Key('day-superset-reorder')),
            keyOf(tester, 'Bench Press', 'reorder'),
          ]) {
            expect(tester.getSize(key).shortestSide, greaterThanOrEqualTo(48));
          }

          final toggle = keyOf(tester, 'Bench Press', 'expand');
          await scrollIntoView(tester, editor, toggle);
          await tester.tap(toggle);
          await settle(tester);
          final more = keyOf(tester, 'Bench Press', 'more');
          await scrollIntoView(tester, editor, more);
          await tester.tap(more);
          await settle(tester);
          expect(find.byKey(const Key('day-slot-drops')), findsOneWidget);
          await expectLayoutHoldsWhileScrolling(tester, editor, '$where, open');
          final row = keyOf(tester, 'Bench Press', 'superset');
          await scrollIntoView(tester, editor, row);
          expect(tester.getSize(row).height, greaterThanOrEqualTo(48));
          for (final text in tester.renderObjectList<RenderParagraph>(
            find.descendant(of: row, matching: find.byType(RichText)),
          )) {
            expect(text.didExceedMaxLines, isFalse, reason: where);
          }
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          semantics.dispose();
          await harness.unmount(tester);
        });
      }
    }
  }
}
