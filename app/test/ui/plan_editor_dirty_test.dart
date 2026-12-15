import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:alkion/theme/motion.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/ui/day_editor.dart';
import 'package:alkion/ui/day_slot_card.dart';
import 'package:alkion/ui/editor_guard.dart';
import 'package:alkion/ui/exercise_editor.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:alkion/widgets/plan_form.dart';

import 'package:alkion/catalog_ui/catalog_picker.dart';

import '../alkion/domains/local_screen_harness.dart';
import '../support/screen_harness.dart' as real;

final _l = lookupAppLocalizations(const Locale('en'));

// Field renders its label upper-cased.
Finder _stepperButton(String label, String key) => find.descendant(
  of: find.ancestor(
    of: find.text(label.toUpperCase()),
    matching: find.byType(Field),
  ),
  matching: find.byKey(Key(key)),
);

Future<void> _tapVisible(WidgetTester tester, Finder target) async {
  await scrollIntoView(
    tester,
    find.byType(ExerciseEditor).evaluate().isNotEmpty
        ? find.byType(ExerciseEditor)
        : find.byType(DayEditor),
    target,
  );
  await tester.pump();
  await tester.tap(target);
  await tester.pump();
}

Future<void> _mountDay(
  WidgetTester tester,
  ScreenHarness harness,
  EditorGuard guard, {
  String? id = 'd1',
  VoidCallback? onBack,
}) async {
  await tester.pumpWidget(
    harness.wrap(
      Scaffold(
        body: DayEditor(id: id, onBack: onBack ?? () {}, guard: guard),
      ),
    ),
  );
  // Loading needs real database work, so nothing has loaded yet.
  expect(guard.isDirty(), isFalse, reason: 'before loading');
  await settleUntilFound(
    tester,
    find.descendant(
      of: find.byType(DayEditor),
      matching: find.byType(ListView),
    ),
    where: 'day editor',
  );
}

Future<void> _mountExercise(
  WidgetTester tester,
  ScreenHarness harness,
  EditorGuard guard, {
  required String id,
  VoidCallback? onBack,
}) async {
  await tester.pumpWidget(
    harness.wrap(
      Scaffold(
        body: ExerciseEditor(id: id, onBack: onBack ?? () {}, guard: guard),
      ),
    ),
  );
  expect(guard.isDirty(), isFalse, reason: 'before loading');
  await settleUntilFound(
    tester,
    find.descendant(
      of: find.byType(ExerciseEditor),
      matching: find.byType(ListView),
    ),
    where: 'exercise editor',
  );
  await scrollIntoView(
    tester,
    find.byType(ExerciseEditor),
    find.text('Advanced'),
  );
  await tester.tap(find.text('Advanced'));
  await tester.pump();
  // The Advanced fold opens before its rows can be reached.
  await tester.pump(Motion.springSettle);
}

void main() {
  final harness = ScreenHarness();
  tearDown(harness.close);

  testWidgets('a loaded day is clean, dirty after an edit, clean once undone', (
    tester,
  ) async {
    await harness.open(tester);
    setPhone(tester, width: 412);
    final guard = EditorGuard();
    await _mountDay(tester, harness, guard);
    expect(guard.isDirty(), isFalse);

    await tester.tap(find.text('Bench Press'));
    await settleReal(tester, ticks: 3);
    await _tapVisible(
      tester,
      _stepperButton(_l.dayEditorWorkingSets, 'stepper-inc'),
    );
    expect(guard.isDirty(), isTrue);
    await _tapVisible(
      tester,
      _stepperButton(_l.dayEditorWorkingSets, 'stepper-dec'),
    );
    expect(guard.isDirty(), isFalse);
    await harness.unmount(tester);
  });

  testWidgets('a loaded day starts collapsed and stays clean through '
      'opening cards and a weekday picked then cleared', (tester) async {
    await harness.open(tester);
    setPhone(tester, width: 412);
    final guard = EditorGuard();
    await _mountDay(tester, harness, guard);
    final cards = tester.widgetList<DaySlotCard>(find.byType(DaySlotCard));
    expect(cards, hasLength(4));
    expect(cards.where((c) => c.expanded), isEmpty);

    await _tapVisible(tester, find.text('Bench Press'));
    await settleReal(tester, ticks: 3);
    expect(
      tester
          .widgetList<DaySlotCard>(find.byType(DaySlotCard))
          .where((c) => c.expanded)
          .map((c) => c.displayName ?? c.exercise.name),
      ['Bench Press'],
    );
    expect(guard.isDirty(), isFalse);
    await _tapVisible(tester, find.text('Brand New Movement'));
    await settleReal(tester, ticks: 3);
    // One card open at a time.
    expect(
      tester
          .widgetList<DaySlotCard>(find.byType(DaySlotCard))
          .where((c) => c.expanded)
          .map((c) => c.displayName ?? c.exercise.name),
      ['Brand New Movement'],
    );
    expect(guard.isDirty(), isFalse);

    await _tapVisible(tester, find.text('Thu'));
    expect(guard.isDirty(), isTrue);
    await _tapVisible(tester, find.text('Thu'));
    expect(guard.isDirty(), isFalse);
    // The retired slot hint is gone.
    expect(
      find.text('Tap an exercise to change its sets and reps.'),
      findsNothing,
    );
    await harness.unmount(tester);
  });

  testWidgets('an added exercise opens its card and closes the open one', (
    tester,
  ) async {
    final h = real.ScreenHarness();
    addTearDown(h.close);
    final bundle = real.syntheticCatalogBundle();
    await h.open(tester, seed: (_) async {}, catalog: bundle);
    real.setPhone(tester, width: 412);
    final guard = EditorGuard();
    await tester.pumpWidget(
      h.wrap(
        Scaffold(
          body: DayEditor(id: null, onBack: () {}, guard: guard),
        ),
      ),
    );
    await real.settleUntilFound(
      tester,
      find.text(_l.dayEditorAddExercise),
      where: 'new day',
    );
    Future<void> add(String key) async {
      await real.scrollIntoView(
        tester,
        find.byType(DayEditor),
        find.text(_l.dayEditorAddExercise),
      );
      await tester.tap(find.text(_l.dayEditorAddExercise));
      await real.settleReal(tester, ticks: 5);
      final id = bundle.variantByKey(key).id;
      await tester.enterText(
        find.byKey(const Key('catalog-search')),
        h.catalog.index('en').variantLabel(id),
      );
      await tester.pump();
      await tester.pump();
      final row = find.byKey(ValueKey('variant:$id@default'));
      await tester.scrollUntilVisible(
        row,
        100,
        scrollable: find
            .descendant(
              of: find.byType(CatalogPicker),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.tap(row);
      await tester.pump();
      await tester.tap(find.textContaining('Add selected'));
      await real.settleReal(tester, ticks: 10);
    }

    await add(real.SyntheticVariant.curl);
    await add(real.SyntheticVariant.standingPress);
    final cards = tester
        .widgetList<DaySlotCard>(find.byType(DaySlotCard))
        .toList();
    expect(cards, hasLength(2));
    expect(cards.map((c) => c.draft.catalog), everyElement(isNotNull));
    expect(cards.map((c) => c.expanded), [false, true]);
    expect(guard.isDirty(), isTrue);
    await h.unmount(tester);
  });

  testWidgets('an untouched new day is clean', (tester) async {
    await harness.open(tester);
    setPhone(tester, width: 412);
    final dayGuard = EditorGuard();
    await _mountDay(tester, harness, dayGuard, id: null);
    expect(dayGuard.isDirty(), isFalse);
    await harness.unmount(tester);
  });

  testWidgets('a day being saved reports no unsaved edits', (tester) async {
    await harness.open(tester);
    setPhone(tester, width: 412);
    final guard = EditorGuard();
    var closed = 0;
    await _mountDay(tester, harness, guard, onBack: () => closed++);
    await tester.enterText(
      find
          .descendant(
            of: find.byType(DayEditor),
            matching: find.byType(TextField),
          )
          .first,
      'Renamed day',
    );
    await tester.pump();
    expect(guard.isDirty(), isTrue);

    await _tapVisible(tester, find.text(_l.dayEditorSaveChanges));
    expect(guard.isDirty(), isFalse, reason: 'while the save is in flight');
    await settleReal(tester, ticks: 10);
    expect(closed, 1);
    await harness.unmount(tester);
  });

  testWidgets('a day being deleted reports no unsaved edits', (tester) async {
    await harness.open(tester);
    setPhone(tester, width: 412);
    final guard = EditorGuard();
    var closed = 0;
    await _mountDay(tester, harness, guard, onBack: () => closed++);
    await tester.enterText(
      find
          .descendant(
            of: find.byType(DayEditor),
            matching: find.byType(TextField),
          )
          .first,
      'Renamed day',
    );
    await tester.pump();

    await _tapVisible(tester, find.text(_l.dayEditorDeleteButton));
    await settleReal(tester, ticks: 5);
    expect(guard.isDirty(), isTrue, reason: 'the delete is not confirmed yet');
    await tester.tap(find.text(_l.commonDelete));
    await tester.pump();
    expect(guard.isDirty(), isFalse, reason: 'while the delete is in flight');
    await settleReal(tester, ticks: 10);
    expect(closed, 1);
    await harness.unmount(tester);
  });

  testWidgets('a loaded exercise is clean, dirty after an edit, clean once '
      'undone, and clean while its delete is in flight', (tester) async {
    await harness.open(tester, withWorkoutHistory: true);
    setPhone(tester, width: 412);
    final guard = EditorGuard();
    var closed = 0;
    // Brand New Movement has no logged sets, so it can be deleted.
    await _mountExercise(
      tester,
      harness,
      guard,
      id: 'ex4',
      onBack: () => closed++,
    );
    expect(guard.isDirty(), isFalse);

    await _tapVisible(tester, find.byType(Toggle));
    expect(guard.isDirty(), isTrue);
    await _tapVisible(tester, find.byType(Toggle));
    expect(guard.isDirty(), isFalse);
    await _tapVisible(tester, find.byType(Toggle));
    expect(guard.isDirty(), isTrue);

    await _tapVisible(tester, find.text(_l.exerciseEditorDeleteButton));
    await settleReal(tester, ticks: 5);
    await tester.tap(find.text(_l.commonDelete));
    await tester.pump();
    expect(guard.isDirty(), isFalse, reason: 'while the delete is in flight');
    await settleReal(tester, ticks: 10);
    expect(closed, 1);
    await harness.unmount(tester);
  });

  testWidgets('an exercise being saved reports no unsaved edits', (
    tester,
  ) async {
    await harness.open(tester, withWorkoutHistory: true);
    setPhone(tester, width: 412);
    final guard = EditorGuard();
    var closed = 0;
    await _mountExercise(
      tester,
      harness,
      guard,
      id: 'ex3',
      onBack: () => closed++,
    );
    await _tapVisible(tester, find.byType(Toggle));
    expect(guard.isDirty(), isTrue);

    final save = find.text(_l.exerciseEditorSave);
    await scrollIntoView(tester, find.byType(ExerciseEditor), save);
    await tester.tap(save);
    await tester.pump();
    expect(guard.isDirty(), isFalse, reason: 'while the save is in flight');
    await settleReal(tester, ticks: 10);
    expect(closed, 1);
    await harness.unmount(tester);
  });

  testWidgets('an untouched exercise stays clean when the unit switches', (
    tester,
  ) async {
    await harness.open(tester, withWorkoutHistory: true);
    setPhone(tester, width: 412);
    final guard = EditorGuard();
    await _mountExercise(tester, harness, guard, id: 'ex3');
    expect(guard.isDirty(), isFalse);

    harness.units.setUnit(Unit.lb);
    expect(
      guard.isDirty(),
      isFalse,
      reason: 'before the editor rebuilds in lb',
    );
    await settleReal(tester, ticks: 3);
    expect(guard.isDirty(), isFalse, reason: 'after it rebuilds in lb');
    await harness.unmount(tester);
  });
}
