import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:alkion/catalog_ui/catalog_picker.dart';
import 'package:alkion/data/active_session_draft.dart';
import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/day_template_repository.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/session/active_session_screen.dart';
import 'package:alkion/session/session_manager.dart';
import 'package:alkion/shell/app_shell.dart';
import 'package:alkion/shell/session_launcher.dart';
import 'package:alkion/ui/day_editor.dart';
import 'package:alkion/widgets/stepper.dart';
import 'package:alkion/widgets/split_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../domains/best_load_consumers_test.dart' show ConsumerHarness;
import '../domains/local_screen_harness.dart';
import '../../support/screen_harness.dart' as screen;
import '../../support/stored_rows.dart';
import '../../support/synthetic_catalog.dart';
import 'compatibility_history_test.dart' show checkpoint;
import 'fresh_start_limits_test.dart' show freshPlanBytes;

Uint8List variant(String kind) {
  final document = jsonDecode(utf8.decode(freshPlanBytes())) as Map;
  final data = document['data'] as Map;
  final item = (data['day_template_items'] as List).single as Map;
  if (kind == 'warmup') {
    item['target_working_sets'] = 1;
    item['target_warmup_sets'] = 100;
  } else if (kind == 'slots' || kind == 'total') {
    item['target_working_sets'] = kind == 'slots' ? 1 : 5;
    item['target_warmup_sets'] = kind == 'slots' ? 0 : 5;
    data['day_template_items'] = [
      for (var i = 0; i < (kind == 'slots' ? 101 : 100); i++)
        {
          ...item,
          'id': 'slot-$i',
          'position': i + 1,
          if (kind == 'total' && i == 99) 'target_warmup_sets': 6,
        },
    ];
  }
  return Uint8List.fromList(utf8.encode(jsonEncode(document)));
}

Widget mounted(
  ConsumerHarness h,
  SessionManager manager,
  String locale,
  Widget home,
) => h.wrap(
  ChangeNotifierProvider<SessionManager>.value(
    value: manager,
    child: Builder(
      builder: (context) => Localizations.override(
        context: context,
        locale: Locale(locale),
        child: home,
      ),
    ),
  ),
);

void main() {
  testWidgets(
    'live Add of a catalog choice with 100 default working sets shows the '
    'limit dialog and leaves the draft and inventory unchanged',
    (tester) async {
      final bundle = screen.syntheticCatalogBundle();
      final h = screen.ScreenHarness();
      addTearDown(h.close);
      late String id;
      await h.open(
        tester,
        catalog: bundle,
        seed: (d) async {
          id = await screen.seedExercise(
            d,
            'synthetic-hundred',
            'Synthetic hundred',
            catalog: bundle,
          );
          await d.execute(
            'UPDATE exercises SET default_working_sets=100 WHERE id=?',
            [id],
          );
        },
      );
      final controller = ActiveSessionController()
        ..seedForTest(
          SessionDraft(
            templateId: null,
            name: 'Synthetic workout',
            focus: '',
            startedAt: DateTime.now(),
            blocks: [],
          ),
        );
      addTearDown(controller.dispose);
      screen.setPhone(tester, width: 412);
      await tester.pumpWidget(
        h.wrap(
          const ActiveSessionScreen(),
          extra: [
            ChangeNotifierProvider<ActiveSessionController>.value(
              value: controller,
            ),
          ],
        ),
      );
      await screen.settleReal(tester, ticks: 5);
      final l = AppLocalizations.of(
        tester.element(find.byType(ActiveSessionScreen)),
      );
      final draft = jsonEncode(controller.snapshot().toJson());
      final before = await tester.runAsync(h.database.store.inventory);
      final add = find.text(l.sessionAddExercise);
      await tester.scrollUntilVisible(
        add,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(add);
      await screen.settleReal(tester, ticks: 8);
      expect(find.byType(CatalogPicker), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('catalog-search')),
        'Synthetic hundred',
      );
      await tester.pump();
      await tester.pump();
      final row = find.byKey(ValueKey(h.catalog.exercises[id]!.key));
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
      await screen.settleUntilFound(
        tester,
        find.text(l.alkionFreshLimitTitle),
        where: 'live Add refusal',
      );
      expect(
        find.text(
          '${l.alkionFreshWorkingLimit('Synthetic hundred', 100)}'
          '\n\n${l.alkionFreshLimitCorrection}',
        ),
        findsOneWidget,
      );
      expect(jsonEncode(controller.snapshot().toJson()), draft);
      // Nothing is stored for the refused exercise: it already existed, so
      // no definition, slot, workout, set or operation changes. The picker
      // only records the choice in its recents (catalog discovery state).
      final after = (await tester.runAsync(h.database.store.inventory))!;
      for (final table in after.keys.where((t) => t != 'local_state')) {
        expect(after[table], before![table], reason: table);
      }
      final added = [
        for (final row in after['local_state'] as List)
          if (!(before!['local_state'] as List).any(
            (old) => jsonEncode(old) == jsonEncode(row),
          ))
            row as Map,
      ];
      expect(added.map((r) => r['state_kind']), ['catalogSelection']);
      expect(
        added.single['state_key'] as String,
        startsWith('exercise-discovery:'),
      );
      await tester.tap(find.text(l.commonOk));
      await screen.settleReal(tester, ticks: 4);
      expect(find.text(l.alkionFreshLimitTitle), findsNothing);
      expect(controller.draft.blocks, isEmpty);
      expect(tester.takeException(), isNull);
      await h.unmount(tester);
    },
  );

  // A catalog plan slot asking for 100 working sets (or warm-ups) is refused
  // with the dialog naming its exercise, like the classic slot below; it once
  // threw an unnamed limit that the dialog could not show.
  for (final (kind, working, warmups) in [
    ('working sets', 100, 0),
    ('warm-ups', 1, 100),
  ]) {
    testWidgets('starting a catalog plan slot with 100 $kind shows the limit '
        'dialog naming the exercise and starts nothing', (tester) async {
      final bundle = syntheticCatalogBundle();
      final h = screen.ScreenHarness();
      addTearDown(h.close);
      late CatalogOwnedSelection owned;
      await h.open(
        tester,
        catalog: bundle,
        seed: (d) async {
          owned = await seedCatalogExercise(
            d,
            bundle,
            SyntheticVariant.standingPress,
          );
          await DayTemplateRepository.local(d).saveDay(
            draft: DayDraft(
              name: 'Synthetic day',
              slots: [
                SlotDraft(
                  exerciseId: owned.exercise.id,
                  workSets: working,
                  warmupSets: warmups,
                  catalog: owned.selection,
                ),
              ],
            ),
          );
        },
      );
      final day = (await tester.runAsync(
        () async => (await DayTemplateRepository.local(
          h.database,
        ).watchDays().first).single,
      ))!;
      expect(day.slots.single.catalog, isNotNull);
      expect(day.slots.single.workSets, working);
      expect(day.slots.single.warmupSets, warmups);
      final before = await tester.runAsync(h.database.store.inventory);
      await tester.pumpWidget(
        h.wrap(
          Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () =>
                    unawaited(startSession(context, template: day)),
                child: const Text('Start'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Start'));
      final l = AppLocalizations.of(tester.element(find.text('Start')));
      await screen.settleUntilFound(
        tester,
        find.text(l.alkionFreshLimitTitle),
        where: 'catalog plan slot refusal',
      );
      final name = owned.exercise.name;
      final message = working > 99
          ? l.alkionFreshWorkingLimit(name, working)
          : l.alkionFreshWarmupLimit(name, warmups);
      expect(
        find.text('$message\n\n${l.alkionFreshLimitCorrection}'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      expect(h.manager.hasActive, isFalse);
      expect(h.manager.launching, isFalse);
      expect(find.byType(ActiveSessionScreen), findsNothing);
      await tester.tap(find.text(l.commonOk));
      await screen.settleReal(tester, ticks: 4);
      expect(find.text(l.alkionFreshLimitTitle), findsNothing);
      expect(await tester.runAsync(h.database.store.inventory), before);
      await h.unmount(tester);
    });
  }

  for (final locale in ['en', 'de', 'es', 'it']) {
    for (final kind in ['working', 'warmup', 'slots', 'total']) {
      testWidgets(
        'stored $kind refusal and two reopens in $locale; no draft/operation mutation',
        (tester) async {
          final h = ConsumerHarness();
          await h.open(
            tester,
            seed: (db) => seedStoredRows(db, dataOf(variant(kind))),
          );
          SessionManager? manager;
          try {
            setPhone(tester, width: 412);
            manager = SessionManager(
              draftStore: DraftStore.local(h.localDatabase),
            );
            final before = await tester.runAsync(h.database.inventory);
            await tester.runAsync(() async {
              await checkpoint(h.database, h.root, 'before-start');
            });
            await tester.pumpWidget(
              mounted(h, manager, locale, const AppShell()),
            );
            await settleUntilFound(
              tester,
              find.byType(SplitCard),
              where: 'real Today Start',
            );
            final l = AppLocalizations.of(
              tester.element(find.byType(AppShell)),
            );
            await tester.tap(find.text(l.splitStartWorkout));
            await settleUntilFound(
              tester,
              find.text(l.alkionFreshLimitTitle),
              where: 'visible refusal',
            );
            final message = switch (kind) {
              'working' => l.alkionFreshWorkingLimit('Synthetic lift', 100),
              'warmup' => l.alkionFreshWarmupLimit('Synthetic lift', 100),
              'slots' => l.alkionFreshSlotLimit(101),
              _ => l.alkionFreshTotalLimit('Synthetic lift'),
            };
            expect(
              find.text('$message\n\n${l.alkionFreshLimitCorrection}'),
              findsOneWidget,
            );
            expect(manager.hasActive, isFalse);
            expect(
              manager.launching,
              isFalse,
              reason: 'released while refusal is visible',
            );
            expectLayoutHolds(tester, '$kind refusal $locale');
            await tester.runAsync(() async {
              expect(await h.database.inventory(), before);
              expect(await DraftStore.local(h.database).load(), isNull);
              await checkpoint(h.database, h.root, 'refused');
            });
            await tester.tap(find.text(l.commonOk));
            await settleReal(tester, ticks: 4);

            if (locale == 'en' && kind == 'working') {
              // The actual Today carousel's custom workout can start immediately.
              // The swipe starts beside the body figure, which owns its drags.
              final pager = tester.getRect(
                find.descendant(
                  of: find.byType(SplitCard),
                  matching: find.byType(PageView),
                ),
              );
              await tester.dragFrom(
                Offset(pager.left + 40, pager.center.dy),
                const Offset(-380, 0),
              );
              await settleReal(tester, ticks: 10);
              await tester.tap(find.text(l.splitStartEmpty));
              await settleUntilFound(
                tester,
                find.byType(ActiveSessionScreen),
                where: 'unrelated custom Start',
              );
              expect(manager.active!.draft.templateId, isNull);
              final active = manager.active!;
              await tester.runAsync(manager.flushPersistence);
              final customInventory = await tester.runAsync(
                h.database.inventory,
              );
              final customDraft = jsonEncode(active.snapshot().toJson());
              // Without the exercise catalog, Add exercise shows the
              // not-included state and adds nothing.
              await tester.tap(find.text(l.sessionAddExercise));
              await settleUntilFound(
                tester,
                find.text(l.catalogNotIncludedTitle),
                where: 'not-included Add exercise',
              );
              expect(find.text(l.catalogNotIncluded), findsOneWidget);
              await tester.tap(find.text(l.commonOk));
              await settleReal(tester, ticks: 4);
              expect(find.text(l.catalogNotIncludedTitle), findsNothing);
              expect(jsonEncode(active.snapshot().toJson()), customDraft);
              expect(identical(manager.active, active), isTrue);
              await tester.runAsync(() async {
                expect(await h.database.inventory(), customInventory);
                await checkpoint(h.database, h.root, 'add-not-included');
              });
              expect(tester.takeException(), isNull);
              await tester.runAsync(active.discard);
              active.dispose();
              tester.state<NavigatorState>(find.byType(Navigator).first).pop();
              await settleReal(tester, ticks: 5);
              expect(manager.hasActive, isFalse);
              expect(manager.launching, isFalse);
            }
            manager.dispose();
            manager = null;
            await h.reopen(tester, 0);
            await h.reopen(tester, 1);
            await tester.runAsync(() async {
              expect(await DraftStore.local(h.database).load(), isNull);
              if (locale != 'en' || kind != 'working') {
                expect(await h.database.inventory(), before);
              }
            });

            if (locale == 'en' && kind == 'working') {
              // Correct the offending count through the production editor and
              // typed stepper, then reopen before the next production Start.
              const dayId = 'plan';
              manager = SessionManager(
                draftStore: DraftStore.local(h.localDatabase),
              );
              await tester.pumpWidget(
                mounted(
                  h,
                  manager,
                  locale,
                  Scaffold(
                    body: DayEditor(id: dayId, onBack: () {}),
                  ),
                ),
              );
              await settleUntilFound(
                tester,
                find.text('Synthetic lift'),
                where: 'real plan editor',
              );
              await tester.tap(find.text('Synthetic lift'));
              await settleReal(tester, ticks: 5);
              final working = find.byWidgetPredicate(
                (w) =>
                    w is WStepper && w.semanticLabel == l.dayEditorWorkingSets,
              );
              await tester.ensureVisible(working);
              await tester.tap(
                find.descendant(of: working, matching: find.text('100')),
              );
              await tester.pump();
              await tester.enterText(
                find.descendant(of: working, matching: find.byType(TextField)),
                '2',
              );
              await tester.testTextInput.receiveAction(TextInputAction.done);
              await tester.pump();
              await tester.ensureVisible(find.text(l.dayEditorSaveChanges));
              await tester.tap(find.text(l.dayEditorSaveChanges));
              await settleReal(tester, ticks: 15);
              await tester.runAsync(() async {
                final corrected = (await DayTemplateRepository.local(
                  h.database,
                ).byId(dayId))!;
                expect(corrected.slots.single.workSets, 2);
                expect(corrected.slots.single.warmupSets, 0);
              });
              manager.dispose();
              manager = null;
              await h.reopen(tester, 2);
              await h.reopen(tester, 3);
              manager = SessionManager(
                draftStore: DraftStore.local(h.localDatabase),
              );
              await tester.pumpWidget(
                mounted(h, manager, locale, const AppShell()),
              );
              await settleUntilFound(
                tester,
                find.text(l.splitStartWorkout),
                where: 'corrected Start',
              );
              await tester.tap(find.text(l.splitStartWorkout));
              await settleUntilFound(
                tester,
                find.byType(ActiveSessionScreen),
                where: 'corrected workout after reopen',
              );
              expect(
                manager.active!.draft.blocks.single.workingSets,
                hasLength(2),
              );
              await tester.runAsync(manager.flushPersistence);
              expectLayoutHolds(tester, 'corrected active workout');
              final active = manager.active!;
              await h.unmount(tester);
              manager.dispose();
              manager = null;
              active.dispose();
              await h.reopen(tester, 4);
              await h.reopen(tester, 5);
              await tester.runAsync(() async {
                expect(
                  (await DraftStore.local(
                    h.database,
                  ).load())!.blocks.single.workingSets,
                  hasLength(2),
                );
              });
            }
          } finally {
            await h.unmount(tester);
            manager?.active?.dispose();
            manager?.dispose();
            h.manager.dispose();
            await h.close(tester);
          }
        },
      );
    }
  }
}
