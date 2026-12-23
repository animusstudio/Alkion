import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/catalog/catalog_loader.dart';
import 'package:alkion/catalog_ui/catalog_picker.dart';
import 'package:alkion/catalog_ui/catalog_scope.dart';
import 'package:alkion/data/active_session_draft.dart';
import 'package:alkion/data/day_template_repository.dart';
import 'package:alkion/data/exercise_repository.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/main.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/session/session_summary_screen.dart';
import 'package:alkion/session/catalog_set_values_editor.dart';
import 'package:alkion/shell/session_launcher.dart';
import 'package:alkion/ui/catalog_history_editor.dart';
import 'package:alkion/ui/history_screen.dart';
import 'package:alkion/ui/day_editor.dart';
import 'package:alkion/widgets/stepper.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import '../catalog/catalog_fixture.dart';
import '../support/app_fonts.dart';
import '../support/pump_until.dart';
import '../support/screen_harness.dart'
    show RealZoneDatabase, setPhone, settleReal;
import '../alkion/domains/prepared_intent_retry_test.dart' show FaultDatabase;

void main() {
  setUpAll(preloadAppFonts);
  for (final width in [412.0, 320.0]) {
    testWidgets(
      'normal app picker to typed finish and History correction at ${width}dp',
      (tester) async {
        setPhone(tester, width: width, textScale: width == 320 ? 2 : 1);
        late Directory temporary;
        late AlkionRuntime runtime;
        late RealZoneDatabase database;
        late ActiveSessionController controller;
        await tester.runAsync(() async {
          await initializeDateFormatting();
          temporary = await Directory.systemTemp.createTemp(
            'alkion-normal-ui-',
          );
          runtime = await AlkionRuntime.open(
            Directory('${temporary.path}/dev.animusstudio.alkion.dev'),
            catalogBundle: CatalogBundle.fromJsonString(
              jsonEncode(syntheticCatalog()),
            ),
          );
          database = RealZoneDatabase(runtime.store, Zone.current);
          final drafts = DraftStore.local(database);
          await drafts.load();
          controller = ActiveSessionController(draftStore: drafts)
            ..seedEmpty(name: 'Native catalog journey', focus: '');
          runtime.sessions.register(controller);
        });
        addTearDown(() async {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.runAsync(() async {
            await runtime.close();
            await temporary.delete(recursive: true);
          });
        });
        bool found(Finder finder) => finder.evaluate().isNotEmpty;
        bool gone(Finder finder) => finder.evaluate().isEmpty;

        // Taps [finder] once it takes a tap, then waits until [done] holds:
        // the state the tap leads to. The runtime here is the test's own, so
        // the settle ticks cannot see its store work; the condition does.
        Future<void> tap(
          Finder finder,
          bool Function() done, {
          required String reason,
        }) async {
          if (find.byType(CatalogPicker).evaluate().isEmpty) {
            await pumpUntil(
              tester,
              () => found(finder),
              reason: 'to find $finder before tapping it',
            );
          }
          if (find.byType(CatalogPicker).evaluate().isNotEmpty) {
            // A search first paints its input, then commits and lazily builds rows.
            await tester.pump();
            await tester.pump();
            await tester.scrollUntilVisible(
              finder,
              100,
              scrollable: find
                  .descendant(
                    of: find.byType(CatalogPicker),
                    matching: find.byType(Scrollable),
                  )
                  .first,
            );
          }
          await tester.ensureVisible(finder);
          await Scrollable.ensureVisible(tester.element(finder), alignment: .2);
          await tester.pump();
          final ready = finder.hitTestable();
          await pumpUntil(
            tester,
            () => found(ready),
            reason: 'to take a tap: $finder',
          );
          await tester.runAsync(() => tester.tap(ready));
          await tester.pump();
          await pumpUntil(tester, done, reason: reason);
        }

        Future<void> typeMetric(String metric, String text) async {
          final missing = find.byKey(ValueKey('catalog-type-$metric'));
          final field = find.byKey(const Key('number-entry-field'));
          await tap(
            missing.evaluate().isNotEmpty
                ? missing
                : find.byKey(ValueKey('catalog-ruler-$metric')),
            () => found(field),
            reason: 'the number entry for $metric to open',
          );
          expect(field, findsOneWidget);
          await tester.enterText(field, text);
          await tap(
            find.byKey(const Key('number-entry-done')),
            () => gone(field),
            reason: 'the number entry for $metric to close',
          );
        }

        await tester.pumpWidget(
          AlkionApp(runtime: runtime, databaseOverride: database),
        );
        await settleReal(tester, ticks: 5);
        unawaited(
          openActiveSession(appNavigatorKey.currentContext!, runtime.sessions),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tap(
          find.text('Add exercise'),
          () => found(find.byType(CatalogPicker)),
          reason: 'the catalog picker to open',
        );
        expect(find.byType(CatalogPicker), findsOneWidget);
        final variant = runtime.catalog!.bundle.variants.values.firstWhere(
          (v) => v.measurementProfileKey == 'duration_distance_optional',
        );
        await tester.enterText(
          find.byKey(const Key('catalog-search')),
          runtime.catalog!.index('en').variantLabel(variant.id),
        );
        await tester.pump();
        await tap(
          find.byKey(ValueKey('variant:${variant.id}@default')),
          () =>
              controller.draft.blocks.isNotEmpty &&
              gone(find.byType(CatalogPicker)),
          reason: 'the picked exercise in the draft and the picker closed',
        );
        expect(
          controller.draft.blocks.single.workingSets.single.catalog,
          isNotNull,
        );
        expect(find.byType(TextField), findsNothing);
        await typeMetric(
          'duration',
          width == 320 ? '65,000000000000000001' : '65.000000000000000001',
        );
        await tester.pump();
        await tap(
          find.byKey(const Key('log-set-bar')),
          () => controller.canFinish,
          reason: 'the logged set to make the workout finishable',
        );
        expect(controller.canFinish, isTrue);
        await tap(
          find.text('Finish workout'),
          () =>
              found(find.byType(SessionSummaryScreen)) &&
              found(find.textContaining('65.000000000000000001')),
          reason: 'the summary with the typed duration',
        );
        expect(find.byType(SessionSummaryScreen), findsOneWidget);
        expect(find.textContaining('65.000000000000000001'), findsWidgets);
        final id = runtime.sessions.lastFinished!.sessionId;
        expect(tester.takeException(), isNull);
        if (width == 412) {
          late SessionRepository failing;
          late FaultDatabase fault;
          late ExerciseBlockData block;
          await tester.runAsync(() async {
            fault = FaultDatabase(runtime.store, afterCommit: true);
            failing = SessionRepository.local(
              RealZoneDatabase(fault, database.zone),
            );
            block = failing
                .groupIntoBlocks(await failing.setsForSession(id))
                .single;
          });
          unawaited(
            showModalBottomSheet<void>(
              context: appNavigatorKey.currentContext!,
              isScrollControlled: true,
              isDismissible: false,
              enableDrag: false,
              builder: (_) => CatalogHistoryEditor(
                sessionId: id,
                block: block,
                repository: failing,
              ),
            ),
          );
          await tester.pump();
          await pumpUntil(
            tester,
            () => found(find.byType(CatalogHistoryEditor)),
            reason: 'the History editor to open',
          );
          await typeMetric('duration', '75.000000000000000003');
          await tester.pump();
          await tap(
            find.text('Save'),
            () => found(find.text("Couldn't save")),
            reason: 'the save failure dialog',
          );
          // The failure says "Couldn't save" with the mapped message, and
          // the editor says the owed write is not saved yet.
          expect(find.text("Couldn't save"), findsOneWidget);
          expect(find.text('Something went wrong. Try again.'), findsOneWidget);
          await tap(
            find.text('OK'),
            () =>
                gone(find.text("Couldn't save")) &&
                found(find.text('Not saved yet')),
            reason: 'the dialog to close and the editor to say Not saved yet',
          );
          expect(find.text('Not saved yet'), findsOneWidget);
          // A later edit is queued, not dropped: the editor stays editable.
          expect(
            tester
                .widget<CatalogSetValuesEditor>(
                  find.byType(CatalogSetValuesEditor),
                )
                .enabled,
            isTrue,
          );
          await typeMetric('duration', '80.000000000000000007');
          await tester.pump();
          await tap(
            find.text('Save'),
            () => gone(find.byType(CatalogHistoryEditor)),
            reason: 'the editor to close after the retried save',
          );
          expect(find.byType(CatalogHistoryEditor), findsNothing);
          // The owed write was retried with its own frozen bytes (the
          // uncertain COMMIT reconciled), then the newer edit was prepared.
          expect(fault.actions, hasLength(3));
          expect(
            base64Encode(fault.actions[1].bytes),
            base64Encode(fault.actions[0].bytes),
          );
          expect(
            fault.actions[2].operationId,
            isNot(fault.actions[0].operationId),
          );
          await tester.runAsync(() async {
            final rows = await SessionRepository.local(
              database,
            ).setsForSession(id);
            expect(
              rows.single.catalog!.metrics['duration']!.raw,
              '80.000000000000000007',
            );
            final operations = await runtime.store.getAll(
              'SELECT operation_id FROM operations WHERE operation_id IN (?,?)',
              [fault.actions[0].operationId, fault.actions[2].operationId],
            );
            expect(operations, hasLength(2), reason: 'each write once');
          });
        }
        await tester.scrollUntilVisible(
          find.text('Done'),
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tap(
          find.text('Done'),
          () => gone(find.byType(SessionSummaryScreen)),
          reason: 'the summary to close',
        );
        await tap(
          find.byKey(const ValueKey('destination-2')),
          () => found(find.byType(SessionCard)),
          reason: 'History to list the finished workout',
        );
        final card = find.byType(SessionCard);
        if (card.evaluate().isEmpty) {
          await tester.scrollUntilVisible(
            card,
            250,
            scrollable: find.byType(Scrollable).first,
          );
        }
        final name = runtime.catalog!.index('en').variantLabel(variant.id);
        await tap(
          find.text('Native catalog journey').last,
          () => found(find.text(name)),
          reason: 'the workout to open',
        );
        await tap(
          find.text(name).last,
          () => found(find.byType(CatalogHistoryEditor)),
          reason: 'the History editor to open',
        );
        expect(find.byType(CatalogHistoryEditor), findsOneWidget);
        await typeMetric('duration', '70.000000000000000009');
        await tester.pump();
        await tap(
          find.text('Save'),
          () => gone(find.byType(CatalogHistoryEditor)),
          reason: 'the editor to close after Save',
        );
        await tester.runAsync(() async {
          final rows = await SessionRepository.local(
            database,
          ).setsForSession(id);
          expect(
            rows.single.catalog!.metrics['duration']!.raw,
            '70.000000000000000009',
          );
          expect(rows.single.catalog!.metrics.containsKey('distance'), isFalse);
          final raw = await runtime.store.get(
            'SELECT weight_kg,reps FROM sets WHERE id=?',
            [rows.single.id],
          );
          expect(raw['weight_kg'], isNull);
          expect(raw['reps'], isNull);
        });
        expect(tester.takeException(), isNull);
        if (width == 412) {
          late String dayId;
          await tester.runAsync(() async {
            final choice = CatalogChoice.variant(variant.id),
                catalog = runtime.catalog!;
            final selection = catalog.selectionFor(choice)!;
            final days = DayTemplateRepository.local(database);
            final intent = days.prepareDay(
              DayDraft(
                name: 'Typed count plan',
                slots: [
                  SlotDraft(
                    exerciseId: selection.exerciseId,
                    workSets: 1,
                    warmupSets: 0,
                    catalog: selection,
                  ),
                ],
              ),
              dependencies: catalog.dependenciesFor(choice),
            );
            await days.commitPrepared(intent);
            dayId = intent.action.target.id;
          });
          unawaited(
            appNavigatorKey.currentState!.push(
              MaterialPageRoute<void>(
                builder: (routeContext) => Scaffold(
                  body: DayEditor(
                    id: dayId,
                    onBack: () => Navigator.pop(routeContext),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          final expand = find.byWidgetPredicate(
            (widget) =>
                widget.key is ValueKey<String> &&
                (widget.key! as ValueKey<String>).value.startsWith(
                  'day-slot-expand-',
                ),
          );
          await pumpUntil(
            tester,
            () => found(expand),
            reason: 'the day editor to load its slot',
          );
          // A loaded day starts collapsed: open the slot's card first.
          expect(find.byKey(const Key('metric-duration')), findsNothing);
          await tap(
            expand,
            () => found(find.byKey(const Key('metric-duration'))),
            reason: 'the slot card to open',
          );
          await tester.pump(const Duration(seconds: 1));
          final working = find.byWidgetPredicate(
            (widget) => widget is WStepper && widget.semanticLabel == 'Sets',
          );
          final warmups = find.byWidgetPredicate(
            (widget) =>
                widget is WStepper && widget.semanticLabel == 'Warm-ups',
          );
          double value(Finder stepper) =>
              tester.widget<WStepper>(stepper).value;
          final sets = value(working);
          for (var i = 1; i <= 2; i++) {
            await tap(
              find.descendant(
                of: working,
                matching: find.byKey(const Key('stepper-inc')),
              ),
              () => value(working) == sets + i,
              reason: 'the Sets stepper to reach ${sets + i}',
            );
          }
          // Warm-ups sit behind the card's More row.
          await tap(
            find.byWidgetPredicate(
              (widget) =>
                  widget.key is ValueKey<String> &&
                  (widget.key! as ValueKey<String>).value.startsWith(
                    'day-slot-more-',
                  ),
            ),
            () => found(warmups),
            reason: 'the Warm-ups stepper to show',
          );
          final warm = value(warmups);
          await tap(
            find.descendant(
              of: warmups,
              matching: find.byKey(const Key('stepper-inc')),
            ),
            () => value(warmups) == warm + 1,
            reason: 'the Warm-ups stepper to reach ${warm + 1}',
          );
          await tester.enterText(
            find.byKey(const Key('metric-duration')),
            '25.000000000000000001',
          );
          await tester.pump();
          await tap(
            find.text('Save changes'),
            () => gone(find.byType(DayEditor)),
            reason: 'the day editor to close after Save changes',
          );
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.runAsync(() async {
            final support = runtime.supportRoot;
            await runtime.close();
            runtime = await AlkionRuntime.open(
              support,
              catalogLoader: () async => const CatalogInput(),
            );
            final day = (await DayTemplateRepository.local(
              runtime.store,
            ).byId(dayId))!;
            expect(day.slots.single.workSets, 3);
            expect(day.slots.single.warmupSets, 1);
            expect(
              day.slots.single.catalogTargets['duration']!.raw,
              '25.000000000000000001',
            );
            final cold = ActiveSessionController();
            await cold.buildFromTemplate(
              day,
              exerciseRepo: ExerciseRepository.local(runtime.store),
              sessionRepo: SessionRepository.local(runtime.store),
            );
            expect(cold.draft.blocks.single.workingSets, hasLength(3));
            expect(cold.draft.blocks.single.warmupSets, hasLength(1));
            expect(cold.draft.blocks.single.originSlotId, day.slots.single.id);
            cold.dispose();
          });
        }
      },
    );
  }
}
