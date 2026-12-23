import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:alkion/data/active_session_draft.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/session/active_session_screen.dart';
import 'package:alkion/session/live_set_card.dart';
import 'package:alkion/session/log_set_bar.dart';
import 'package:alkion/session/reorder_exercises_sheet.dart';
import 'package:alkion/session/session_header.dart';
import 'package:alkion/session/set_line.dart';
import 'package:alkion/session/superset_section.dart';
import 'package:alkion/settings/settings_service.dart';
import 'package:alkion/widgets/rir_picker.dart';

import '../support/layout_expect.dart';
import '../support/rir_expect.dart';
import '../support/screen_harness.dart';
import '../support/superset_workout.dart';

void main() {
  final harness = ScreenHarness();
  tearDown(harness.close);

  for (final c in [
    ...layoutConditions,
    (width: 320.0, textScale: 2.0, locale: const Locale('es')),
  ]) {
    final name = describeCondition(c);
    testWidgets('the live workout holds at $name', (tester) async {
      await harness.open(tester);
      setPhone(tester, width: c.width, textScale: c.textScale);
      final controller = ActiveSessionController()..seedForTest(longDraft());
      final rirBefore = [
        for (final block in controller.draft.blocks)
          for (final set in block.allSets) set.rir,
      ];
      expect(harness.settings.rirControls, RirControls.off);
      await tester.pumpWidget(
        harness.wrap(
          const ActiveSessionScreen(),
          locale: c.locale,
          extra: [
            ChangeNotifierProvider<ActiveSessionController>.value(
              value: controller,
            ),
          ],
        ),
      );
      await settleReal(tester, ticks: 10);
      expect(find.byType(RirPicker), findsNothing);
      await expectLayoutHoldsWhileScrolling(
        tester,
        find.byType(ActiveSessionScreen),
        'Live $name',
      );
      // Plan 2026-12-18 A13: each exercise header (artwork, name, count
      // line) and its menu are tap targets of at least 48 dp.
      for (final block in controller.draft.blocks) {
        final id = block.exercise.id;
        final title = find.byKey(ValueKey('block-title-$id'));
        await scrollIntoView(tester, find.byType(ActiveSessionScreen), title);
        final header = find
            .ancestor(of: title, matching: find.byType(GestureDetector))
            .last;
        final menu = find.byKey(ValueKey('block-menu-$id'));
        for (final (what, target) in [('header', header), ('menu', menu)]) {
          final size = tester.getSize(target);
          expect(
            math.min(size.width, size.height),
            greaterThanOrEqualTo(48),
            reason: 'Live $name: $id $what is $size',
          );
        }
        expect(
          find.byKey(ValueKey('block-progress-$id')),
          findsOneWidget,
          reason: 'Live $name: $id count line',
        );
      }
      expect(
        [
          for (final block in controller.draft.blocks)
            for (final set in block.allSets) set.rir,
        ],
        rirBefore,
        reason: 'hiding RIR changes presentation only',
      );
      // Plan 2026-12-18 D6, D8: the open set's title row closes it and its
      // foot holds Delete set; both are tap targets of at least 48 dp.
      for (final key in ['live-set-title', 'live-delete-set']) {
        final target = find.byKey(Key(key));
        await scrollIntoView(tester, find.byType(ActiveSessionScreen), target);
        final size = tester.getSize(target);
        expect(
          math.min(size.width, size.height),
          greaterThanOrEqualTo(48),
          reason: 'Live $name: $key is $size',
        );
      }
      await harness.unmount(tester);
    });

    // Plan 2026-12-18 D8, D9: with the set closed it is a row like the
    // others and the log bar names its values.
    testWidgets('the live workout with its set closed holds at $name', (
      tester,
    ) async {
      await harness.open(tester);
      setPhone(tester, width: c.width, textScale: c.textScale);
      final controller = ActiveSessionController()..seedForTest(longDraft());
      controller.closeLiveSet();
      await tester.pumpWidget(
        harness.wrap(
          const ActiveSessionScreen(),
          locale: c.locale,
          extra: [
            ChangeNotifierProvider<ActiveSessionController>.value(
              value: controller,
            ),
          ],
        ),
      );
      await settleReal(tester, ticks: 10);
      expect(find.byType(LiveSetCard, skipOffstage: false), findsNothing);
      final l = AppLocalizations.of(
        tester.element(find.byType(ActiveSessionScreen)),
      );
      final live = controller.liveSet!;
      final label = LogSetBar.labelFor(
        l,
        harness.units,
        live,
        false,
        valuesShown: false,
      )!;
      expect(label, contains(' · '), reason: 'the bar names the values');
      final shown = find.descendant(
        of: find.byKey(const Key('log-set-bar')),
        matching: find.text(label),
      );
      expect(shown, findsOneWidget, reason: 'Live closed $name');
      expect(
        tester.renderObject<RenderParagraph>(shown).didExceedMaxLines,
        isFalse,
        reason: 'Live closed $name: the bar cuts its label',
      );
      final row = find.byWidgetPredicate((w) => w is SetLine && w.next);
      expect(row, findsOneWidget);
      expect(tester.getSize(row).height, greaterThanOrEqualTo(48));
      await expectLayoutHoldsWhileScrolling(
        tester,
        find.byType(ActiveSessionScreen),
        'Live closed $name',
      );
      await harness.unmount(tester);
    });

    // After a Finish failed and awaits a retry: the not-saved banner under
    // the header, and +30s and Skip drawn unavailable on a running rest row.
    testWidgets('the live workout awaiting a Finish retry holds at $name', (
      tester,
    ) async {
      await harness.open(tester);
      setPhone(tester, width: c.width, textScale: c.textScale);
      final drafts = DraftStore.local(harness.database);
      await tester.runAsync(drafts.load);
      final controller = ActiveSessionController(draftStore: drafts)
        ..seedForTest(longDraft());
      controller.logLivePart();
      controller.startRest(180);
      // Prepared but never committed: the state a failed Finish leaves.
      controller.prepareFinish(WorkoutRepository.local(harness.database));
      expect(controller.callbacksFrozen, isTrue);
      await tester.pumpWidget(
        harness.wrap(
          const ActiveSessionScreen(),
          locale: c.locale,
          extra: [
            ChangeNotifierProvider<ActiveSessionController>.value(
              value: controller,
            ),
          ],
        ),
      );
      await settleUntilFound(
        tester,
        find.byKey(const Key('finish-not-saved-banner')),
        where: 'Live held $name',
      );
      final l = AppLocalizations.of(
        tester.element(find.byType(ActiveSessionScreen)),
      );
      expect(find.text(l.finishNotSavedBanner), findsOneWidget);
      expect(find.text(l.restChangesWaitForSave), findsOneWidget);
      await expectLayoutHoldsWhileScrolling(
        tester,
        find.byType(ActiveSessionScreen),
        'Live held $name',
      );
      await harness.unmount(tester);
    });

    // RIR is enabled explicitly. A just-logged strip can coexist with the
    // next pending live card; correcting a logged live set has one picker.
    // On the flat exercise section both fit one row of six on the wide
    // phone at either text scale, and wrap to two on the narrow one.
    final rows = c.width == 412 ? 1 : 2;
    for (final (state, prepare)
        in <(String, void Function(ActiveSessionController))>[
          ('the RIR strip open', (ctl) => ctl.logLivePart()),
          (
            'a logged set in the live card',
            (ctl) => ctl.focusSet(ctl.draft.blocks.first.workingSets.first),
          ),
        ]) {
      testWidgets('the live workout with $state holds at $name', (
        tester,
      ) async {
        await harness.open(tester);
        await tester.runAsync(
          () => harness.settings.setRirControls(RirControls.show),
        );
        setPhone(tester, width: c.width, textScale: c.textScale);
        final controller = ActiveSessionController()..seedForTest(longDraft());
        prepare(controller);
        await tester.pumpWidget(
          harness.wrap(
            const ActiveSessionScreen(),
            locale: c.locale,
            extra: [
              ChangeNotifierProvider<ActiveSessionController>.value(
                value: controller,
              ),
            ],
          ),
        );
        await settleUntilFound(
          tester,
          find.byType(RirPicker),
          where: 'Live, $state, $name',
        );
        final count = state == 'the RIR strip open' ? 2 : 1;
        expect(find.byType(RirPicker), findsNWidgets(count));
        for (var i = 0; i < count; i++) {
          expect(
            expectRirChipsAtLeast48(
              tester,
              within: find.byType(RirPicker).at(i),
              where: 'Live, $state, picker $i, $name',
            ),
            rows,
          );
        }
        await expectLayoutHoldsWhileScrolling(
          tester,
          find.byType(ActiveSessionScreen),
          'Live, $state, $name',
        );
        // The foot of a logged open set holds both actions, each a tap
        // target of at least 48 dp.
        if (state != 'the RIR strip open') {
          for (final key in ['live-mark-not-done', 'live-delete-set']) {
            final target = find.byKey(Key(key));
            await scrollIntoView(
              tester,
              find.byType(ActiveSessionScreen),
              target,
            );
            final size = tester.getSize(target);
            expect(
              math.min(size.width, size.height),
              greaterThanOrEqualTo(48),
              reason: 'Live, $state, $name: $key is $size',
            );
          }
        }
        await harness.unmount(tester);
      });
    }
  }

  // Supersets and drop sets at the narrowest phone and the largest text, in
  // every language.
  for (final locale in AppLocalizations.supportedLocales) {
    final name = describeCondition((
      width: 320.0,
      textScale: 2.0,
      locale: locale,
    ));
    for (final (state, prepare, targets)
        in <(String, void Function(ActiveSessionController), List<String>)>[
          (
            'a live drop in a superset',
            (ctl) {
              final block = ctl.draft.blocks.first;
              final set = block.workingSets.first;
              ctl
                ..logLivePart()
                ..addDrop(block, set)
                ..logLivePart()
                ..addDrop(block, set);
            },
            [
              'superset-header',
              'live-set-title',
              'live-add-drop',
              'live-delete-set',
            ],
          ),
          (
            'a round that waits',
            (ctl) => ctl.logLivePart(),
            ['rest-now', 'superset-header', 'live-set-title', 'live-add-drop'],
          ),
        ]) {
      testWidgets('the live workout with $state holds at $name', (
        tester,
      ) async {
        await harness.open(tester);
        await tester.runAsync(
          () => harness.settings.setRirControls(RirControls.show),
        );
        setPhone(tester, width: 320, textScale: 2);
        final controller = liveWorkout(
          [liveExercise(longExercise), liveExercise(longExercise2, rest: 120)],
          together: [0, 1],
        );
        prepare(controller);
        await tester.pumpWidget(
          harness.wrap(
            const ActiveSessionScreen(),
            locale: locale,
            extra: [
              ChangeNotifierProvider<ActiveSessionController>.value(
                value: controller,
              ),
            ],
          ),
        );
        await settleReal(tester, ticks: 10);
        expect(controller.livePart?.drop != null, state.contains('drop'));
        expect(controller.roundWaiting, isTrue);
        await expectLayoutHoldsWhileScrolling(
          tester,
          find.byType(ActiveSessionScreen),
          'Live, $state, $name',
        );
        expectNotCut(
          tester,
          [longExercise, longExercise2],
          within: find.byType(SupersetSection),
          where: 'Live, $state, $name',
        );
        expectNotCut(
          tester,
          [controller.livePart!.block.exercise.name],
          within: find.byType(SessionHeader),
          where: 'Next, $state, $name',
        );
        for (final key in targets) {
          final target = find.byKey(Key(key));
          if (key != 'rest-now') {
            await scrollIntoView(
              tester,
              find.byType(ActiveSessionScreen),
              target,
            );
          }
          final size = tester.getSize(target);
          expect(
            math.min(size.width, size.height),
            greaterThanOrEqualTo(48),
            reason: 'Live, $state, $name: $key is $size',
          );
        }
        await harness.unmount(tester);
      });
    }

    // Rows of very different height still move past each other.
    testWidgets('the reorder sheet shows long names whole and moves them at '
        '$name', (tester) async {
      await harness.open(tester);
      setPhone(tester, width: 320, textScale: 2);
      final controller = liveWorkout(
        [
          liveExercise('Row', expanded: false),
          liveExercise(longExercise, expanded: false),
          liveExercise(longExercise2, expanded: false),
        ],
        together: [1, 2],
      );
      await tester.pumpWidget(
        harness.wrap(
          Builder(
            builder: (context) => GestureDetector(
              onTap: () =>
                  showReorderExercisesSheet(context, controller: controller),
              child: const Text('+'),
            ),
          ),
          locale: locale,
        ),
      );
      await settleReal(tester, ticks: 4);
      await tester.tap(find.text('+'));
      await settleReal(tester, ticks: 10);
      final sheet = find.byType(ReorderableListView);
      await expectLayoutHoldsWhileScrolling(tester, sheet, 'Reorder $name');
      expectNotCut(
        tester,
        ['Row', longExercise, longExercise2],
        within: sheet,
        where: 'Reorder $name',
      );

      List<String> order() => [
        for (final block in controller.draft.blocks) block.exercise.id,
      ];
      Future<void> drag(String handle, double by) async {
        final grip = find.byKey(Key(handle));
        await scrollIntoView(tester, sheet, grip);
        final gesture = await tester.startGesture(tester.getCenter(grip));
        for (var i = 0; i < 20; i++) {
          await gesture.moveBy(Offset(0, by / 20));
          await tester.pump(const Duration(milliseconds: 16));
        }
        await gesture.up();
        await settleReal(tester, ticks: 8);
      }

      final row = tester.getSize(
        find.ancestor(
          of: find.byKey(const Key('reorder-handle-Row')),
          matching: find.byType(ReorderableDelayedDragStartListener),
        ),
      );
      // Anywhere past the middle of the row above.
      await drag('reorder-handle-superset', -row.height * .8);
      expect(order(), [longExercise, longExercise2, 'Row']);
      await drag('reorder-handle-Row', -row.height * 6);
      expect(order(), ['Row', longExercise, longExercise2]);
      await drag('reorder-handle-superset', -row.height * 1.3);
      expect(order(), [longExercise, longExercise2, 'Row']);
      await harness.unmount(tester);
    });
  }
}
