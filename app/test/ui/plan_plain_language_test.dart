import 'package:alkion/data/day_template_repository.dart';
import 'package:alkion/data/exercise_repository.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/theme/alkion_icon.dart';
import 'package:alkion/ui/day_editor.dart';
import 'package:alkion/ui/exercise_editor.dart';
import 'package:alkion/ui/split_tab.dart';
import 'package:alkion/widgets/plan_form.dart';
import 'package:alkion/widgets/rir_picker.dart';
import 'package:alkion/widgets/stepper.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../alkion/domains/local_screen_harness.dart';
import '../alkion/domains/prepared_intent_retry_test.dart' show FaultDatabase;
import '../support/icon_finders.dart';

// Plain language in the Plan tab (workout-flow plan, T2): the day slot's
// More row (A4), one short failed-save message with one retry (A5) and the
// Split tab's On/Off choice, in English and Italian.

const _locales = [Locale('en'), Locale('it')];

/// Every slot field a save writes, for an exact round-trip comparison.
Object? _fields(Slot s) => (
  s.id,
  s.exerciseId,
  s.workSets,
  s.warmupSets,
  s.repLow,
  s.repHigh,
  s.rirLow,
  s.rirHigh,
  s.rirPolicy,
  // The stored row as written, without the record's own revision.
  {
    for (final e in s.rawFields.entries)
      if (e.key != 'revision') e.key: e.value,
  }.toString(),
  // The selection by value: its digest names its canonical bytes.
  s.catalog?.digest,
  s.catalogTargets.toString(),
);

Future<Slot> _storedSlot(WidgetTester tester, ScreenHarness h) async =>
    (await tester.runAsync(
      () => DayTemplateRepository.local(h.database).byId('d2'),
    ))!.slots.single;

Future<void> _tapText(WidgetTester tester, Finder host, String text) async {
  await scrollIntoView(tester, host, find.text(text));
  await tester.ensureVisible(find.text(text));
  await settleReal(tester, ticks: 2);
  await tester.tap(find.text(text));
  // Long enough for what the tap opens or closes to finish folding.
  await settleReal(tester, ticks: 10);
}

/// Pumps real time until [done] holds, up to [maxTicks] ticks, so a real
/// SQLite write in the worker isolate can finish on a slow machine.
Future<void> _settleUntil(
  WidgetTester tester,
  bool Function() done, {
  int maxTicks = 100,
}) async {
  for (var i = 0; i < maxTicks && !done(); i++) {
    await settleReal(tester, ticks: 1);
  }
}

Future<void> _tapKey(WidgetTester tester, Finder host, Key key) async {
  await scrollIntoView(tester, host, find.byKey(key));
  await tester.ensureVisible(find.byKey(key));
  await settleReal(tester, ticks: 2);
  await tester.tap(find.byKey(key));
  await settleReal(tester, ticks: 4);
}

Finder _within(Key key, String text) =>
    find.descendant(of: find.byKey(key), matching: find.text(text));

void main() {
  for (final locale in _locales) {
    final l = lookupAppLocalizations(locale);
    final code = locale.languageCode;
    final editor = find.byType(DayEditor);

    testWidgets('$code: a slot keeps advanced controls behind More and '
        'saved values round-trip unchanged', (tester) async {
      final h = ScreenHarness();
      addTearDown(h.close);
      await h.open(tester);
      setPhone(tester, width: 412);
      final before = await _storedSlot(tester, h);
      // The seeded slot has non-default advanced values.
      expect((before.warmupSets, before.rirLow, before.rirHigh), (1, 1, 2));

      await tester.pumpWidget(
        h.wrap(
          Scaffold(
            body: DayEditor(id: 'd2', onBack: () {}),
          ),
          locale: locale,
        ),
      );
      await settleReal(tester);
      await _tapText(tester, editor, 'Bench Press');

      // Collapsed More: sets and reps show, the rest is closed, and the
      // header chips still show the warm-up and RIR values.
      expect(find.byKey(const Key('day-slot-working-sets')), findsOneWidget);
      expect(find.text(l.trainingRepEntry.toUpperCase()), findsOneWidget);
      expect(find.text(l.plainWorkoutMore), findsOneWidget);
      expect(find.text(l.plainWorkoutLess), findsNothing);
      expect(find.byKey(const Key('day-slot-warmups')), findsNothing);
      expect(find.byType(RirPicker), findsNothing);
      expect(find.text(l.plainWorkoutWarmupCount(1)), findsOneWidget);
      expect(find.text('RIR 1–2'), findsOneWidget);

      // Expanded More: warm-ups and RIR, as stored.
      await _tapText(tester, editor, l.plainWorkoutMore);
      expect(find.text(l.plainWorkoutLess), findsOneWidget);
      expect(
        tester
            .widget<WStepper>(find.byKey(const Key('day-slot-warmups')))
            .value,
        1,
      );
      expect(_within(const Key('day-slot-rir-note'), 'RIR 1–2'), findsOne);
      expect(tester.widget<RirPicker>(find.byType(RirPicker)).value, isNull);

      // Closing More folds them away again and changes nothing.
      await _tapText(tester, editor, l.plainWorkoutLess);
      expect(find.byKey(const Key('day-slot-warmups')), findsNothing);
      await _tapText(tester, editor, l.dayEditorSaveChanges);
      expect(_fields(await _storedSlot(tester, h)), _fields(before));
      await h.unmount(tester);

      // An edit made behind More saves, and reopens behind More.
      await tester.pumpWidget(
        h.wrap(
          Scaffold(
            body: DayEditor(id: 'd2', onBack: () {}),
          ),
          locale: locale,
        ),
      );
      await settleReal(tester);
      await _tapText(tester, editor, 'Bench Press');
      await _tapText(tester, editor, l.plainWorkoutMore);
      await _tapKey(tester, editor, const Key('rir-3'));
      await scrollIntoView(
        tester,
        editor,
        find.byKey(const Key('day-slot-warmups')),
      );
      await tester.tap(
        find.descendant(
          of: find.byKey(const Key('day-slot-warmups')),
          matching: find.byKey(const Key('stepper-inc')),
        ),
      );
      await settleReal(tester, ticks: 4);
      await _tapText(tester, editor, l.dayEditorSaveChanges);
      final edited = await _storedSlot(tester, h);
      expect(
        (edited.warmupSets, edited.rirLow, edited.rirHigh, edited.rirPolicy),
        (2, 3, 3, RirPolicy.target),
      );
      expect(
        (edited.workSets, edited.repLow, edited.repHigh),
        (before.workSets, before.repLow, before.repHigh),
      );
      await h.unmount(tester);

      await tester.pumpWidget(
        h.wrap(
          Scaffold(
            body: DayEditor(id: 'd2', onBack: () {}),
          ),
          locale: locale,
        ),
      );
      await settleReal(tester);
      await _tapText(tester, editor, 'Bench Press');
      expect(find.byKey(const Key('day-slot-warmups')), findsNothing);
      await _tapText(tester, editor, l.plainWorkoutMore);
      expect(
        tester
            .widget<WStepper>(find.byKey(const Key('day-slot-warmups')))
            .value,
        2,
      );
      expect(tester.widget<RirPicker>(find.byType(RirPicker)).value, 3);
      await h.unmount(tester);
    });

    testWidgets('$code: a failed day save shows one short message and one '
        'retry', (tester) async {
      final h = ScreenHarness();
      addTearDown(h.close);
      await h.open(tester);
      setPhone(tester, width: 412);
      final fault = FaultDatabase(h.database, beforeCommit: true);
      h.overrideDatabase = fault;
      var closed = 0;
      await tester.pumpWidget(
        h.wrap(
          Scaffold(
            body: DayEditor(id: 'd2', onBack: () => closed++),
          ),
          locale: locale,
        ),
      );
      await settleReal(tester);
      final name = find.descendant(
        of: find.ancestor(
          of: find.text(l.dayEditorName.toUpperCase()),
          matching: find.byType(Field),
        ),
        matching: find.byType(TextField),
      );
      await tester.enterText(name, 'Pull renamed');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settleReal(tester, ticks: 3);
      await _tapText(tester, editor, l.dayEditorSaveChanges);
      await tester.tap(find.text(l.commonOk));
      await settleReal(tester);

      expect(find.text(l.plainWorkoutSaveFailed), findsOneWidget);
      expect(find.text(l.plainWorkoutTryAgain), findsOneWidget);
      expect(find.text(l.dayEditorSaveChanges), findsNothing);
      expect(
        find.textContaining(RegExp('lock|blocc', caseSensitive: false)),
        findsNothing,
      );
      expect(closed, 0);

      await _tapText(tester, editor, l.plainWorkoutTryAgain);
      await _settleUntil(tester, () => closed == 1);
      expect(closed, 1);
      expect(fault.actions, hasLength(2));
      expect(fault.actions[1].operationId, fault.actions[0].operationId);
      await h.unmount(tester);
    });

    testWidgets('$code: a failed exercise save shows one short message and '
        'one retry', (tester) async {
      final h = ScreenHarness();
      addTearDown(h.close);
      await h.open(tester);
      setPhone(tester, width: 412);
      final fault = FaultDatabase(h.database, beforeCommit: true);
      h.overrideDatabase = fault;
      var closed = 0;
      final host = find.byType(ExerciseEditor);
      await tester.pumpWidget(
        h.wrap(
          Scaffold(
            body: ExerciseEditor(id: 'ex3', onBack: () => closed++),
          ),
          locale: locale,
        ),
      );
      await settleReal(tester);
      final name = find.descendant(
        of: find.ancestor(
          of: find.text(l.exerciseEditorName.toUpperCase()),
          matching: find.byType(Field),
        ),
        matching: find.byType(TextField),
      );
      await tester.enterText(name, 'Bench renamed');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settleReal(tester, ticks: 3);
      await _tapText(tester, host, l.exerciseEditorSave);
      await tester.tap(find.text(l.commonOk));
      await settleReal(tester);

      expect(find.text(l.plainWorkoutSaveFailed), findsOneWidget);
      expect(find.text(l.plainWorkoutTryAgain), findsOneWidget);
      expect(find.text(l.exerciseEditorSave), findsNothing);
      expect(
        find.textContaining(RegExp('lock|blocc', caseSensitive: false)),
        findsNothing,
      );

      await _tapText(tester, host, l.plainWorkoutTryAgain);
      await _settleUntil(tester, () => closed == 1);
      expect(closed, 1);
      final saved = (await tester.runAsync(
        () => ExerciseRepository.local(h.database).byId('ex3'),
      ))!;
      expect(saved.name, 'Bench renamed');
      await h.unmount(tester);
    });

    testWidgets('$code: the Split day menu offers On and Off, and a failed '
        'change offers Try again', (tester) async {
      final semantics = tester.ensureSemantics();
      final h = ScreenHarness();
      addTearDown(h.close);
      await h.open(tester);
      setPhone(tester, width: 412);
      final fault = FaultDatabase(h.database, beforeCommit: true);
      h.overrideDatabase = fault;
      await tester.pumpWidget(
        h.wrap(
          Scaffold(
            body: SplitTab(onOpenDay: (_) {}, onEditDay: (_) {}),
          ),
          locale: locale,
        ),
      );
      await settleReal(tester);
      Future<void> openMenu() async {
        await tester.tap(findGlyph(AlkionGlyph.more).first);
        await settleReal(tester);
      }

      await openMenu();
      expect(
        tester.getSemantics(find.text(l.plainWorkoutOn)),
        isSemantics(isSelected: true, isButton: true),
      );
      expect(
        tester.getSemantics(find.text(l.plainWorkoutOff)),
        isSemantics(isSelected: false, isButton: true),
      );
      // The current choice changes nothing.
      await tester.tap(find.text(l.plainWorkoutOn));
      await settleReal(tester);
      expect(fault.actions, isEmpty);

      await openMenu();
      await tester.tap(find.text(l.plainWorkoutOff));
      await settleReal(tester, ticks: 12);
      expect(fault.actions, hasLength(1));
      await tester.tap(find.text(l.commonOk));
      await settleReal(tester);
      expect(find.text(l.plainWorkoutSaveFailed), findsOneWidget);

      await openMenu();
      expect(find.text(l.plainWorkoutTryAgain), findsOneWidget);
      expect(find.text(l.plainWorkoutOn), findsNothing);
      expect(find.text(l.plainWorkoutOff), findsNothing);
      await tester.tap(find.text(l.plainWorkoutTryAgain));
      await settleReal(tester, ticks: 12);
      await _settleUntil(
        tester,
        () => find.text(l.plainWorkoutSaveFailed).evaluate().isEmpty,
      );
      expect(fault.actions, hasLength(2));
      expect(fault.actions[1].operationId, fault.actions[0].operationId);
      expect(find.text(l.plainWorkoutSaveFailed), findsNothing);
      final day = (await tester.runAsync(
        () => DayTemplateRepository.local(h.database).byId('d1'),
      ))!;
      expect(day.active, false);

      await h.unmount(tester);
      semantics.dispose();
    });
  }
}
