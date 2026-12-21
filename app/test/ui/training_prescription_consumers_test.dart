import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:alkion/data/active_session_draft.dart';
import 'package:alkion/data/day_template_repository.dart';
import 'package:alkion/data/exercise_repository.dart';
import 'package:alkion/data/finished_session_store.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/domain/evidence.dart';
import 'package:alkion/domain/local_action.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/session/catalog_set_defaults.dart'
    show CatalogValueOrigin;
import 'package:alkion/session/active_session_screen.dart';
import 'package:alkion/session/set_line.dart';
import 'package:alkion/session/session_manager.dart';
import 'package:alkion/settings/settings_service.dart';
import 'package:alkion/shell/session_launcher.dart';
import 'package:alkion/shell/app_shell.dart';
import 'package:alkion/ui/plan_screen.dart';
import 'package:alkion/ui/today_screen.dart';
import 'package:alkion/widgets/split_card.dart';
import 'package:alkion/widgets/week_strip.dart';
import 'package:alkion/widgets/rir_picker.dart';
import '../alkion/domains/local_screen_harness.dart';
import '../support/catalog_rows.dart';
import '../support/layout_expect.dart';
import 'training_prescriptions_test.dart' show pickCatalogChoice;
import '../support/screen_harness.dart' as real;

Future<FinishedSession> finished(
  ScreenHarness h,
  DayTemplate day, {
  int? rir = 9,
}) async {
  final store = DraftStore.local(h.database);
  await store.load();
  final c = ActiveSessionController(draftStore: store);
  try {
    await c.buildFromTemplate(
      day,
      exerciseRepo: ExerciseRepository.local(h.database),
      sessionRepo: SessionRepository.local(h.database),
    );
    final block = c.draft.blocks.first;
    final set = block.workingSets.first;
    // The seeded slots are catalog ones: the set carries typed values.
    c
      ..updateCatalogMetric(set, 'reported_load', '60')
      ..updateCatalogMetric(set, 'repetitions', '8')
      ..toggleDone(block, set);
    c.setRirFromPrompt(set, rir);
    await c.flushPersistence();
    await c.commitFinish(WorkoutRepository.local(h.database));
    return c.lastFinished!;
  } finally {
    c.dispose();
  }
}

final _en = lookupAppLocalizations(const Locale('en'));

void main() {
  testWidgets(
    'Today rotates after an inactive last-trained anchor and filters planned choices/weekday previews',
    (tester) async {
      final h = ScreenHarness();
      addTearDown(h.close);
      await h.open(tester);
      setPhone(tester, width: 412);
      late String historyId;
      await tester.runAsync(() async {
        await seedDay(
          h.database,
          'd3',
          'Third',
          position: 3,
          exerciseIds: ['ex3'],
          weekday: 4,
        );
        final r = DayTemplateRepository.local(h.database),
            b = (await r.byId('d2'))!;
        historyId = (await finished(h, b)).sessionId;
        await r.commitPrepared(
          r.prepareSetActive(b.id, b.localRevision!, false),
        );
      });
      var plan = false;
      await tester.pumpWidget(
        h.wrap(
          Scaffold(
            body: TodayScreen(
              onStart: (_) {},
              onOpenExercise: (_) {},
              onOpenProfile: () {},
              onResume: () {},
              onOpenPlan: () => plan = true,
            ),
          ),
        ),
      );
      await settleReal(tester);
      final card = tester.widget<SplitCard>(find.byType(SplitCard));
      expect(card.days.map((d) => d.day.id), ['d1', 'd3']);
      expect(
        card.days[card.nextIndex].day.id,
        'd3',
        reason:
            'full saved order after last-trained B must pick C, not active-list A',
      );
      expect(card.workload!.coverage!.eligibleSets, 3);
      await scrollIntoView(
        tester,
        find.byType(TodayScreen),
        find.byType(WeekStrip),
      );
      final week = tester.widget<WeekStrip>(find.byType(WeekStrip));
      expect(week.days.map((d) => d.name), [longDay, 'Third']);
      expect(week.days.any((d) => d.name == 'Pull'), isFalse);
      final rows = (await tester.runAsync(
        () => SessionRepository.local(h.database).setsForSession(historyId),
      ))!;
      expect(rows.single.rir, 9, reason: 'inactive history remains present');
      await tester.runAsync(() async {
        final r = DayTemplateRepository.local(h.database);
        for (final d in await r.allDays()) {
          if (d.isActive) {
            await r.commitPrepared(
              r.prepareSetActive(d.id, d.localRevision!, false),
            );
          }
        }
      });
      await settleReal(tester);
      await scrollIntoView(
        tester,
        find.byType(TodayScreen),
        find.byType(SplitCard),
      );
      expect(tester.widget<SplitCard>(find.byType(SplitCard)).days, isEmpty);
      await scrollIntoView(
        tester,
        find.byType(TodayScreen),
        find.text(_en.trainingEnableDayInPlan),
      );
      await tester.tap(find.text(_en.trainingEnableDayInPlan));
      expect(plan, isTrue);
      expect(find.text(_en.trainingNoActiveDays), findsOneWidget);
      await h.unmount(tester);
    },
  );

  testWidgets(
    'empty Today keeps custom creation distinct from saved all-disabled days',
    (tester) async {
      final h = ScreenHarness();
      addTearDown(h.close);
      await h.open(tester, seed: (_) async {});
      setPhone(tester, width: 320, textScale: 2);
      await tester.pumpWidget(
        h.wrap(
          Scaffold(
            body: TodayScreen(
              onStart: (_) {},
              onOpenExercise: (_) {},
              onOpenProfile: () {},
              onResume: () {},
              onOpenPlan: () {},
            ),
          ),
        ),
      );
      await settleReal(tester);
      expect(tester.widget<SplitCard>(find.byType(SplitCard)).days, isEmpty);
      expect(find.text(_en.trainingEnableDayInPlan), findsNothing);
      expect(find.text(_en.trainingNoActiveDays), findsNothing);
      expectNoSplitWords(tester);
      expect(tester.takeException(), isNull);
      await h.unmount(tester);
    },
  );

  testWidgets(
    'open ad-hoc picker keeps preferences presentational and authored defaults unchanged',
    (tester) async {
      final h = real.ScreenHarness();
      addTearDown(h.close);
      final bundle = real.syntheticCatalogBundle();
      late String one, two;
      await h.open(
        tester,
        catalog: bundle,
        seed: (d) async {
          one = await real.seedExercise(
            d,
            'plain-one',
            'Plain one',
            catalog: bundle,
          );
          two = await real.seedExercise(
            d,
            'plain-two',
            'Plain two',
            catalog: bundle,
          );
          // Plain two's authored defaults, as its exercise editor saves them.
          final repo = ExerciseRepository.local(d);
          final stored = (await repo.byId(two))!;
          await repo.updateExercise(
            two,
            ExerciseDraft(
                name: stored.name,
                compound: stored.compound,
                defaultRirLow: 0,
                defaultRirHigh: 0,
                defaultRepLow: 6,
                defaultRepHigh: 10,
                localRevision: stored.localRevision,
                rawFields: stored.rawFields,
                executionDefinition: stored.executionDefinition,
              )
              ..changedFields = {
                'default_rir_low',
                'default_rir_high',
                'default_rep_low',
                'default_rep_high',
              },
          );
        },
      );
      setPhone(tester, width: 412);
      final c = ActiveSessionController()..seedEmpty(name: 'Custom', focus: '');
      addTearDown(c.dispose);
      await tester.pumpWidget(
        h.wrap(
          ChangeNotifierProvider<ActiveSessionController>.value(
            value: c,
            child: const ActiveSessionScreen(),
          ),
        ),
      );
      await settleReal(tester);
      await scrollIntoView(
        tester,
        find.byType(ActiveSessionScreen),
        find.text('Add exercise'),
      );
      await tester.tap(find.text('Add exercise'));
      await settleReal(tester);
      await tester.runAsync(() async {
        await h.settings.setRepEntry(RepEntry.range);
        await h.settings.setRirControls(RirControls.show);
      });
      await pickCatalogChoice(
        tester,
        query: 'Plain one',
        choiceKey: h.catalog.exercises[one]!.key,
        confirm: false,
      );
      final first = c.draft.blocks.first;
      // A catalog block resolves its own slot: the built-in 8–12 with no
      // policy, whatever the preferences say.
      expect(
        (
          first.resolved.repLow,
          first.resolved.repHigh,
          first.resolved.rirPolicy,
        ),
        (8, 12, null),
      );
      expect(first.targetRepRange, isNull);
      // No authored range: the card shows no rep-range tag.
      expect(find.byKey(const Key('live-rep-range')), findsNothing);
      final firstObservations = first.allSets.map((s) => s.toJson()).toList();
      await scrollIntoView(
        tester,
        find.byType(ActiveSessionScreen),
        find.text('Add exercise'),
      );
      await tester.tap(find.text('Add exercise'));
      await settleReal(tester);
      await pickCatalogChoice(
        tester,
        query: 'Plain two',
        choiceKey: h.catalog.exercises[two]!.key,
        confirm: false,
      );
      final second = c.draft.blocks.last;
      expect(
        (
          second.resolved.repLow,
          second.resolved.repHigh,
          second.resolved.rirPolicy,
        ),
        (6, 10, null),
      );
      expect(second.targetRepRange, (low: 6, high: 10));
      // A range is a target, not the set's own value: with nothing else the
      // repetitions open at its low end as the live workout usability D1
      // seed, marked so a log replaces it.
      expect(second.workingSets, isNotEmpty);
      for (final set in second.workingSets) {
        expect(set.catalog!.metrics['repetitions']!.raw, '6');
        expect(set.catalogOrigins['repetitions'], CatalogValueOrigin.seed);
        expect(set.catalogTouched, isFalse);
      }
      expect((second.resolved.rirLow, second.resolved.rirHigh), (0, 0));
      expect(second.workingSets.map((s) => s.rir), everyElement(isNull));
      expect(
        (
          first.resolved.repLow,
          first.resolved.repHigh,
          first.resolved.rirPolicy,
        ),
        (8, 12, null),
      );
      expect(first.allSets.map((s) => s.toJson()).toList(), firstObservations);
      final secondObservations = second.allSets.map((s) => s.toJson()).toList();
      await tester.runAsync(() async {
        await h.settings.setRepEntry(RepEntry.fixed);
        await h.settings.setRirControls(RirControls.off);
      });
      await settleReal(tester);
      expect(find.byType(RirPicker), findsNothing);
      expect(first.targetRepRange, isNull);
      expect(second.targetRepRange, (low: 6, high: 10));
      expect((second.resolved.repLow, second.resolved.repHigh), (6, 10));
      expect((second.resolved.rirLow, second.resolved.rirHigh), (0, 0));
      expect(first.allSets.map((s) => s.toJson()).toList(), firstObservations);
      expect(
        second.allSets.map((s) => s.toJson()).toList(),
        secondObservations,
      );
      expect(find.textContaining('3×8–8'), findsNothing);
      expect(find.textContaining('RIR null'), findsNothing);
      await h.unmount(tester);
    },
  );

  testWidgets(
    'disabled finished workout resumes exact targets/observations and finishes an added null-RIR set',
    (tester) async {
      final h = ScreenHarness();
      addTearDown(h.close);
      await h.open(tester);
      await tester.runAsync(() async {
        final r = DayTemplateRepository.local(h.database);
        final day = (await r.byId('d2'))!;
        final f = await finished(h, day);
        final originalId = f.draft.blocks.first.workingSets.first.id;
        await r.commitPrepared(
          r.prepareSetActive(day.id, day.localRevision!, false),
        );
        await h.settings.setRepEntry(RepEntry.fixed);
        await h.settings.setRirControls(RirControls.off);
        final manager = SessionManager(
          draftStore: DraftStore.local(h.database),
          finishedStore: FinishedSessionStore.local(h.database),
        );
        ActiveSessionController? c;
        try {
          manager.adoptCommitted(f);
          c = await prepareResume(
            manager,
            f.sessionId,
            sessionRepo: SessionRepository.local(h.database),
            exerciseRepo: ExerciseRepository.local(h.database),
            draftStore: manager.draftStore!,
          );
          expect(c, isNotNull);
          final block = c!.draft.blocks.single;
          expect(block.resolved.repLow, 6);
          expect(block.resolved.repHigh, 10);
          expect(block.resolved.rirLow, 1);
          expect(block.resolved.rirHigh, 2);
          expect(block.workingSets.first.id, originalId);
          expect(block.workingSets.first.rir, 9);
          c.addSet(block);
          final added = block.workingSets.last;
          expect(added.rir, isNull);
          // A catalog set: it carries the values typed.
          c
            ..updateCatalogMetric(added, 'reported_load', '60')
            ..updateCatalogMetric(added, 'repetitions', '8')
            ..toggleDone(block, added);
          final id = await finishWorkout(
            c,
            manager,
            repository: WorkoutRepository.local(h.database),
          );
          expect(id, f.sessionId);
          final rows = await SessionRepository.local(
            h.database,
          ).setsForSession(id);
          expect(rows.map((s) => s.id), [originalId, added.id]);
          expect(rows.map((s) => s.rir), [9, null]);
          expect((await r.byId(day.id))!.active, false);
        } finally {
          manager.dispose();
          c?.dispose();
        }
      });
      await h.unmount(tester);
    },
  );

  for (final hasTarget in [false, true]) {
    for (final controls in RirControls.values) {
      testWidgets(
        '${controls.name} RIR logging preserves ${hasTarget ? 'authored' : 'absent'} target and optional actual RIR',
        (tester) async {
          final h = ScreenHarness();
          addTearDown(h.close);
          await h.open(tester);
          await tester.runAsync(() => h.settings.setRirControls(controls));
          setPhone(tester, width: 412);
          final ex = (await tester.runAsync(
            () => ExerciseRepository.local(h.database).byId('ex3'),
          ))!;
          // A catalog block in ex3's synthetic context; its working sets
          // open with the slot's load and fixed reps, so they can be logged.
          final b = buildCatalogBlock(
            resolved: resolveSlot(
              Slot(
                exerciseId: ex.id,
                position: 1,
                workSets: 2,
                warmupSets: 0,
                repLow: 8,
                repHigh: 8,
                rirPolicy: hasTarget ? RirPolicy.inherit : RirPolicy.off,
              ),
              ex,
            ),
            selection: syntheticSelection(ex.id, label: 'Bench Press'),
            targets: {
              'reported_load': CatalogMetricEvidence.fromInput(
                '60',
                metric: 'reported_load',
                unit: 'kg',
              ),
            },
            repRange: (low: 8, high: 8),
          );
          final c = ActiveSessionController()
            ..seedForTest(
              SessionDraft(
                templateId: null,
                name: 'Target',
                focus: '',
                startedAt: DateTime.now(),
                blocks: [b],
              ),
            );
          addTearDown(c.dispose);
          await tester.pumpWidget(
            h.wrap(
              ChangeNotifierProvider<ActiveSessionController>.value(
                value: c,
                child: const ActiveSessionScreen(),
              ),
            ),
          );
          await settleReal(tester);
          final prescription = b.resolved;
          final values = b.workingSets.map((s) => s.catalog!.toJson()).toList();
          expect(b.resolved.hasRirTarget, hasTarget);
          expect((
            b.resolved.rirLow,
            b.resolved.rirHigh,
          ), hasTarget ? (1, 2) : (null, null));
          await tester.tap(find.byKey(const Key('log-set-bar')));
          await settleReal(tester, ticks: 4);
          final first = b.workingSets.first;
          expect(first.rir, isNull);
          expect(first.done, isTrue);
          expect(b.resolved, same(prescription));
          expect(
            b.workingSets.map((s) => s.catalog!.toJson()).toList(),
            values,
          );
          if (controls == RirControls.off) {
            expect(c.rirPromptSetId, isNull);
            expect(find.byType(RirPicker), findsNothing);
            expect(b.workingSets.map((s) => s.rir), everyElement(isNull));
            await h.unmount(tester);
            return;
          }
          expect(c.rirPromptSetId, first.id);
          final prompt = find.descendant(
            of: find.byType(SetLine),
            matching: find.byKey(const Key('rir-0')),
          );
          await scrollIntoView(
            tester,
            find.byType(ActiveSessionScreen),
            prompt,
          );
          await tester.tap(prompt);
          await tester.pump();
          expect(first.rir, 0);
          // Tapping the selected chip again clears it.
          await tester.tap(prompt);
          await tester.pump();
          expect(first.rir, isNull);
          final beforeHide = b.allSets.map((s) => s.toJson()).toList();
          await tester.runAsync(
            () => h.settings.setRirControls(RirControls.off),
          );
          await settleReal(tester);
          expect(find.byType(RirPicker), findsNothing);
          expect(b.allSets.map((s) => s.toJson()).toList(), beforeHide);
          expect(b.resolved, same(prescription));
          expect(b.targetRepRange, (low: 8, high: 8));
          expect((
            b.resolved.rirLow,
            b.resolved.rirHigh,
          ), hasTarget ? (1, 2) : (null, null));
          expect(find.textContaining('2×8–8'), findsNothing);
          expect(
            find.textContaining('2×8 · RIR 1–2'),
            findsNothing,
            reason: 'RIR target presentation is hidden without rewriting it',
          );
          await h.unmount(tester);
        },
      );
    }
  }
  testWidgets(
    'retained weekday9 never rolls into a real weekday in Today previews',
    (tester) async {
      final h = ScreenHarness();
      addTearDown(h.close);
      await h.open(tester);
      setPhone(tester, width: 320, textScale: 2);
      const day = DayTemplate(
        id: 'bad-weekday',
        name: 'Retained day',
        scheduledWeekday: 9,
        position: 1,
        slots: [],
      );
      await tester.pumpWidget(
        h.wrap(
          const Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  WeekStrip(
                    days: [
                      (
                        name: 'Retained day',
                        weekday: 9,
                        isNext: false,
                        done: false,
                      ),
                    ],
                  ),
                  DaySlide(
                    day: day,
                    exerciseCount: 0,
                    lastAgo: '',
                    index: 1,
                    nextIndex: 0,
                    bodyVisible: false,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await settleReal(tester);
      expect(find.text('Wed'), findsNothing);
      expect(find.textContaining('SWITCH TO WED'), findsNothing);
      expect(day.scheduledWeekday, 9);
      expectNoSplitWords(tester);
      expect(tester.takeException(), isNull);
      await h.unmount(tester);
    },
  );

  testWidgets(
    'a stored slot without a catalog selection refuses the start with the '
    'write-failed message and writes nothing',
    (tester) async {
      final h = ScreenHarness();
      addTearDown(h.close);
      await h.open(tester);
      setPhone(tester, width: 412);
      late DayTemplate day;
      late SessionManager manager;
      await tester.runAsync(() async {
        final repo = DayTemplateRepository.local(h.database);
        final seeded = (await repo.byId('d2'))!;
        // The subject: a slot without catalog bytes, planted with a raw
        // revision. The store refuses to write one, and the open-time gate
        // refuses a profile that holds one at its next open.
        await h.database.writeTransaction((tx) async {
          final ref = LocalRef(
            h.database.profileId,
            RecordKind.trainingSlot,
            seeded.slots.single.id!,
          );
          final fields = <String, Object?>{
            'day_template_id': seeded.id,
            'exercise_id': 'ex3',
            'position': 1,
            'target_working_sets': 2,
            'target_warmup_sets': 0,
            'target_rep_low': 8,
            'target_rep_high': 8,
            'rir_policy': RirPolicy.off,
            'tracking_context_id': null,
            'catalog_selection_bytes': null,
            'catalog_targets_bytes': null,
          };
          final rev = await tx.writeRevision(
            ref,
            localBytes(fields),
            layer: 'sourceSelection',
          );
          await tx.putRecord(ref, rev, fields);
        });
        day = (await repo.byId('d2'))!;
        expect(day.slots.single.catalog, isNull);
        manager = SessionManager(draftStore: DraftStore.local(h.localDatabase));
      });
      addTearDown(manager.dispose);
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
          extra: [ChangeNotifierProvider<SessionManager>.value(value: manager)],
        ),
      );
      final before = await tester.runAsync(h.database.inventory);
      await tester.tap(find.text('Start'));
      await settleReal(tester, ticks: 8);
      expect(find.text(_en.editorSaveFailed), findsOneWidget);
      expect(manager.hasActive, isFalse);
      expect(manager.draftStore!.pending, isNull);
      await tester.tap(find.text(_en.commonOk));
      await settleReal(tester);
      // The write-failed dialog holds the launch until it closes.
      expect(manager.launching, isFalse);
      expect(manager.hasActive, isFalse);
      expect(await tester.runAsync(h.database.inventory), before);
      await h.unmount(tester);
    },
  );

  testWidgets('stale day refusal routes the real shell to Plan', (
    tester,
  ) async {
    final h = ScreenHarness();
    addTearDown(h.close);
    await h.open(tester);
    setPhone(tester, width: 412);
    final manager = SessionManager(
      draftStore: DraftStore.local(h.localDatabase),
    );
    addTearDown(manager.dispose);
    await tester.pumpWidget(
      h.wrap(
        const AppShell(),
        extra: [ChangeNotifierProvider<SessionManager>.value(value: manager)],
      ),
    );
    await settleReal(tester);
    final card = tester.widget<SplitCard>(find.byType(SplitCard));
    final day = card.days.first.day;
    await tester.runAsync(() async {
      final r = DayTemplateRepository.local(h.database);
      await r.commitPrepared(
        r.prepareSetActive(day.id, day.localRevision!, false),
      );
    });
    card.onStart(day);
    await settleReal(tester, ticks: 8);
    expect(find.text('Workout unavailable'), findsOneWidget);
    await tester.tap(find.text('Open Plan'));
    await settleReal(tester);
    expect(find.byType(PlanScreen), findsOneWidget);
    expect(find.byType(TodayScreen), findsNothing);
    expect(manager.hasActive, isFalse);
    await h.unmount(tester);
  });
  testWidgets('all-disabled saved days still allow a fresh custom workout', (
    tester,
  ) async {
    final h = ScreenHarness();
    addTearDown(h.close);
    await h.open(tester);
    setPhone(tester, width: 412);
    await tester.runAsync(() async {
      final r = DayTemplateRepository.local(h.database);
      for (final d in await r.allDays()) {
        await r.commitPrepared(
          r.prepareSetActive(d.id, d.localRevision!, false),
        );
      }
    });
    final manager = SessionManager(
      draftStore: DraftStore.local(h.localDatabase),
    );
    ActiveSessionController? active;
    addTearDown(() => active?.dispose());
    addTearDown(manager.dispose);
    await tester.pumpWidget(
      h.wrap(
        const AppShell(),
        extra: [ChangeNotifierProvider<SessionManager>.value(value: manager)],
      ),
    );
    await settleReal(tester);
    final card = tester.widget<SplitCard>(find.byType(SplitCard));
    expect(card.days, isEmpty);
    card.onStart(null);
    await settleReal(tester, ticks: 10);
    active = manager.active;
    expect(find.byType(ActiveSessionScreen), findsOneWidget);
    expect(active, isNotNull);
    expect(active!.draft.templateId, isNull);
    expect(active.draft.blocks, isEmpty);
    final days = (await tester.runAsync(
      () => DayTemplateRepository.local(h.database).allDays(),
    ))!;
    expect(days.map((d) => d.id), ['d1', 'd2']);
    expect(days.every((d) => d.active == false), isTrue);
    await h.unmount(tester);
  });
}
