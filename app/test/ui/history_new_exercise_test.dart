import 'package:alkion/catalog_ui/catalog_picker.dart';
import 'package:alkion/catalog_ui/catalog_scope.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/ui/catalog_history_editor.dart';
import 'package:alkion/ui/history_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/memory_catalog_state.dart';
import '../support/pump_until.dart';
import '../support/screen_harness.dart';

final _l = lookupAppLocalizations(const Locale('en'));

void main() {
  late ScreenHarness harness;
  setUp(() => harness = ScreenHarness());
  tearDown(() => harness.close());
  final bundle = syntheticCatalogBundle();

  Future<void> mountHistory(WidgetTester tester, {Widget? scope}) async {
    setPhone(tester, width: 412, height: 1400);
    await tester.pumpWidget(
      harness.wrap(scope ?? const Scaffold(body: HistoryScreen())),
    );
    await settleUntilFound(
      tester,
      find.byType(SessionCard),
      where: 'History with the seeded workout',
    );
  }

  Future<void> openAddExercise(WidgetTester tester) async {
    final expand = find.byKey(const ValueKey('history-expand-w'));
    await tapWhenReady(tester, expand);
    await settleReal(tester);
    final add = find.byKey(const ValueKey('history-add-exercise'));
    await scrollIntoView(tester, find.byType(HistoryScreen), add);
    await tapWhenReady(tester, add);
    await pumpUntil(
      tester,
      () => find.byType(CatalogPicker).evaluate().isNotEmpty,
      reason: 'the catalog picker to open',
    );
  }

  Future<void> tapInPicker(WidgetTester tester, Finder row) async {
    // A search first paints its input, then commits and lazily builds rows.
    await tester.pump();
    await tester.pump();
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
    await tapWhenReady(tester, row);
  }

  Future<List<Map<String, dynamic>>> sets(WidgetTester tester) async =>
      (await tester.runAsync(
        () => harness.database.getAll(
          "SELECT id, exercise_id FROM sets WHERE session_id='w' AND deleted=0",
        ),
      ))!;

  testWidgets(
    'an exercise created after History mounted shows its real name, not "Deleted exercise"',
    (tester) async {
      await harness.open(tester, catalog: bundle);
      setPhone(tester, width: 412, height: 1400);
      // The shell's IndexedStack mounts History at startup, before the user
      // creates a new exercise and finishes a workout with it.
      await tester.pumpWidget(
        harness.wrap(const Scaffold(body: HistoryScreen())),
      );
      await settleUntilFound(
        tester,
        find.byType(SessionCard),
        where: 'History before the new exercise',
      );
      await tester.runAsync(() async {
        final created = await seedCustomExercise(
          harness.database,
          bundle,
          'Freshly Created Row',
        );
        await seedSession(
          harness.database,
          'fresh-session',
          date: DateTime.now(),
          label: 'Fresh workout',
          sets: [(created.exercise.id, 40, 8, 2, false)],
        );
      });
      final expand = find.byKey(const ValueKey('history-expand-fresh-session'));
      await settleUntilFound(tester, expand, where: 'History after the send');
      await tapWhenReady(tester, expand);
      await pumpUntil(
        tester,
        () => find.text('Freshly Created Row').evaluate().isNotEmpty,
        reason: 'the new exercise name in the expanded workout',
      );
      expect(find.text('Freshly Created Row'), findsOneWidget);
      expect(find.text('Deleted exercise'), findsNothing);
      await harness.unmount(tester);
    },
  );

  testWidgets(
    'Add exercise opens the catalog picker with a stored custom exercise as '
    'its own choice, and logs a typed set for it',
    (tester) async {
      late String custom, logged;
      await harness.open(
        tester,
        catalog: bundle,
        seed: (d) async {
          custom = await seedExercise(
            d,
            'synthetic-custom',
            'Synthetic custom row',
            catalog: bundle,
          );
          logged = await seedExercise(
            d,
            'synthetic-bench',
            'Synthetic bench',
            catalog: bundle,
            variant: SyntheticVariant.standingPress,
          );
          await seedSession(
            d,
            'w',
            date: DateTime(2026, 11, 2, 9),
            label: 'Push',
            sets: [(logged, 40, 8, 2, false)],
          );
        },
      );
      await mountHistory(tester);
      await openAddExercise(tester);

      // The catalog picker, not a flat list grouped by muscle.
      expect(find.byType(CatalogPicker), findsOneWidget);
      expect(find.text(_l.catalogNotIncludedTitle), findsNothing);
      expect(find.byType(CatalogHistoryEditor), findsNothing);
      for (final group in ['CHEST', 'BACK', 'Chest', 'Back']) {
        expect(find.text(group), findsNothing, reason: group);
      }
      expect(find.text('Legacy exercise'), findsNothing);

      await tester.enterText(
        find.byKey(const Key('catalog-search')),
        'Synthetic custom row',
      );
      final choice = harness.catalog.exercises[custom]!;
      final row = find.byKey(ValueKey(choice.key));
      await tester.pump();
      await tester.pump();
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
      expect(
        find.descendant(
          of: row,
          matching: find.textContaining(_l.catalogCustomExercise),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Legacy exercise'), findsNothing);
      await tapInPicker(tester, row);
      await pumpUntil(
        tester,
        () =>
            find.byType(CatalogPicker).evaluate().isEmpty &&
            find.byType(CatalogHistoryEditor).evaluate().isNotEmpty,
        reason: 'the picker to close and the History editor to open',
      );

      // The typed History editor opens for the chosen custom exercise.
      expect(find.byType(CatalogPicker), findsNothing);
      expect(find.byType(CatalogHistoryEditor), findsOneWidget);
      // An empty metric shows its ruler; a tap types the value.
      Future<void> typeMetric(String metric, String text) async {
        final typed = find.byKey(ValueKey('catalog-type-$metric'));
        final control = typed.evaluate().isNotEmpty
            ? typed
            : find.byKey(ValueKey('catalog-ruler-$metric'));
        await scrollIntoView(
          tester,
          find.byType(CatalogHistoryEditor),
          control,
        );
        await tapWhenReady(tester, control);
        final field = find.byKey(const Key('number-entry-field'));
        await pumpUntil(
          tester,
          () => field.evaluate().isNotEmpty,
          reason: 'the number entry field to open',
        );
        await tester.enterText(field, text);
        await tapWhenReady(tester, find.byKey(const Key('number-entry-done')));
        await pumpUntilGone(tester, field);
      }

      await typeMetric('reported_load', '22.5');
      await typeMetric('repetitions', '7');
      await tapWhenReady(tester, find.text('Save'));
      await pumpUntilGone(
        tester,
        find.byType(CatalogHistoryEditor),
        reason: 'the History editor to close after Save',
      );

      final stored = await sets(tester);
      expect(stored.map((s) => s['exercise_id']), [logged, custom]);
      final added = (await tester.runAsync(
        () => SessionRepository.local(harness.database).setsForSession('w'),
      ))!.singleWhere((s) => s.exerciseId == custom);
      expect(added.catalog!.metrics['repetitions']!.raw, '7');
      expect(added.catalog!.metrics['reported_load']!.raw, '22.5');
      expect(tester.takeException(), isNull);
      await harness.unmount(tester);
    },
  );

  testWidgets(
    'Add exercise for a choice with no setup to log shows a message and '
    'writes nothing',
    (tester) async {
      await harness.open(
        tester,
        catalog: bundle,
        seed: (d) async {
          final stored = await seedExercise(
            d,
            'stored',
            'Stored',
            catalog: bundle,
          );
          await seedSession(
            d,
            'w',
            date: DateTime(2026, 11, 2, 9),
            label: 'Push',
            sets: [(stored, 40, 8, 2, false)],
          );
        },
      );
      // A memory catalog, nearer than the harness's, creates the exercise
      // (with its execution definition, which this store requires) but
      // records no setup for it.
      final catalog = MemoryCatalogState.synthetic(definitions: true);
      addTearDown(catalog.dispose);
      await mountHistory(
        tester,
        scope: CatalogScope(
          state: catalog,
          child: const Scaffold(body: HistoryScreen()),
        ),
      );
      final before = await sets(tester);
      await openAddExercise(tester);
      final variant = bundle.variantByKey(SyntheticVariant.curl).id;
      await tester.enterText(
        find.byKey(const Key('catalog-search')),
        catalog.index('en').variantLabel(variant),
      );
      await tapInPicker(
        tester,
        find.byKey(ValueKey('variant:$variant@default')),
      );
      await pumpUntil(
        tester,
        () => find.text(_l.historyNoSetupToLog).evaluate().isNotEmpty,
        reason: 'the no-setup message',
      );
      expect(find.text(_l.historyNoSetupToLog), findsOneWidget);
      expect(find.byType(CatalogHistoryEditor), findsNothing);
      expect(await sets(tester), before);
      expect(tester.takeException(), isNull);
      await harness.unmount(tester);
    },
  );
}
