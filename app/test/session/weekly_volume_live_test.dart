import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/session/active_session_screen.dart';
import 'package:alkion/session/weekly_volume_sheet.dart';
import 'package:alkion/ui/today_screen.dart';
import 'package:alkion/widgets/volume_bars.dart';
import '../support/screen_harness.dart';

/// The synthetic catalog: the neutral curl targets biceps only (its forearms
/// are secondary and never count).
final _bundle = syntheticCatalogBundle(
  targetGroups: syntheticTargetGroups,
  secondaryGroups: syntheticSecondaryGroups,
);

/// The catalog's name for the curl's one target group.
const _biceps = 'Biceps (en)';

/// Fills [set]'s required measurements and marks it done.
void _logDone(
  ActiveSessionController controller,
  BlockState block,
  SetState set,
) {
  for (final metric in set.catalog!.selection.profile.requiredMetrics) {
    controller.updateCatalogMetric(
      set,
      metric,
      metric == 'reported_load' ? '20' : '8',
    );
  }
  controller.toggleDone(block, set);
}

/// A fresh workout: the catalog curl with one set done and two to go.
Future<(ActiveSessionController, BlockState)> _workout(
  WidgetTester tester,
  ScreenHarness harness,
  CatalogOwnedSelection curl,
) async {
  final controller = ActiveSessionController()
    ..seedEmpty(name: 'Synthetic live', focus: '');
  await tester.runAsync(
    () => controller.addCatalogBlock(
      curl.exercise,
      curl.selection,
      sessionRepo: SessionRepository.local(harness.database),
    ),
  );
  final block = controller.draft.blocks.single;
  while (block.workingSets.length < 3) {
    controller.addSet(block);
  }
  _logDone(controller, block, block.workingSets.first);
  return (controller, block);
}

String _count(WidgetTester tester) => tester
    .widget<Text>(find.byKey(const Key('volume-count')).first)
    .textSpan!
    .toPlainText();

void main() {
  final harness = ScreenHarness();
  tearDown(harness.close);
  late CatalogOwnedSelection curl;
  Future<void> open(WidgetTester tester) => harness.open(
    tester,
    catalog: _bundle,
    seed: (db) async {
      curl = await seedCatalogExercise(db, _bundle, SyntheticVariant.curl);
      await seedSession(
        db,
        'saved',
        date: DateTime.now(),
        label: 'Synthetic saved',
        sets: [
          (curl.exercise.id, 20, 8, 1, false),
          (curl.exercise.id, 20, 8, 1, false),
          (curl.exercise.id, 20, 8, null, true),
        ],
      );
    },
  );

  testWidgets('Today shows live segments only while a workout runs', (
    tester,
  ) async {
    await open(tester);
    await tester.pumpWidget(
      harness.wrap(
        Scaffold(
          body: TodayScreen(
            onStart: (_) {},
            onOpenExercise: (_) {},
            onOpenProfile: () {},
            onResume: () {},
          ),
        ),
      ),
    );
    await settleReal(tester, ticks: 8);
    await scrollIntoView(
      tester,
      find.byType(TodayScreen),
      find.byType(VolumeBars),
    );
    await settleReal(tester, ticks: 4);
    VolumeBars bars() => tester.widget<VolumeBars>(find.byType(VolumeBars));
    expect(bars().live, isNull);
    expect(bars().rows, [(muscle: _biceps, sets: 2, target: 2)]);
    expect(find.byKey(const Key('volume-live-segments')), findsNothing);
    expect(_count(tester), '2/2');

    final (controller, block) = await _workout(tester, harness, curl);
    addTearDown(controller.dispose);
    harness.manager.register(controller);
    await settleReal(tester, ticks: 4);
    // No target: the planned total (2 done + 1 live + 2 pending) is it.
    expect(bars().rows, [(muscle: _biceps, sets: 2, target: 5)]);
    expect(bars().live, [(live: 1, pending: 2)]);
    expect(find.byKey(const Key('volume-live-segments')), findsOneWidget);
    expect(_count(tester), '2+1/5 → 5');

    _logDone(controller, block, block.workingSets[1]);
    await settleReal(tester, ticks: 4);
    expect(bars().live, [(live: 2, pending: 1)]);
    expect(_count(tester), '2+2/5 → 5');

    harness.manager.clear();
    await settleReal(tester, ticks: 4);
    // The hero swaps back to the split card, so the list may need a scroll.
    await scrollIntoView(
      tester,
      find.byType(TodayScreen),
      find.byType(VolumeBars),
    );
    expect(bars().live, isNull);
    expect(find.byKey(const Key('volume-live-segments')), findsNothing);
    expect(_count(tester), '2/2');
    await harness.unmount(tester);
  });

  testWidgets('the workout menu opens a live weekly volume sheet', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await open(tester);
    final (controller, block) = await _workout(tester, harness, curl);
    addTearDown(controller.dispose);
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
    await settleReal(tester, ticks: 4);
    final l = AppLocalizations.of(
      tester.element(find.byType(ActiveSessionScreen)),
    );
    await tester.tap(find.byKey(const Key('session-menu')));
    await settleReal(tester, ticks: 4);
    expect(find.text(l.bodyWorkload), findsOneWidget);
    await tester.tap(find.text(l.todayWeeklyVolume));
    await settleReal(tester, ticks: 8);
    expect(find.byType(WeeklyVolumeSheet), findsOneWidget);
    final bars = find.descendant(
      of: find.byType(WeeklyVolumeSheet),
      matching: find.byType(VolumeBars),
    );
    expect(bars, findsOneWidget);
    expect(tester.widget<VolumeBars>(bars).live, [(live: 1, pending: 2)]);
    expect(_count(tester), '2+1/5 → 5');

    // Live while open: a set marked done and one removed.
    _logDone(controller, block, block.workingSets[1]);
    await settleReal(tester, ticks: 2);
    expect(_count(tester), '2+2/5 → 5');
    controller.removeSet(block, block.workingSets.last);
    await settleReal(tester, ticks: 2);
    expect(_count(tester), '2+2/4');

    await tester.tap(find.byTooltip(l.commonDone));
    await settleReal(tester, ticks: 8);
    expect(find.byType(WeeklyVolumeSheet), findsNothing);
    await harness.unmount(tester);
  });

  testWidgets('the Based on caption counts finished and done workout sets '
      'once each', (tester) async {
    await harness.open(
      tester,
      catalog: _bundle,
      seed: (db) async {
        curl = await seedCatalogExercise(db, _bundle, SyntheticVariant.curl);
        // No catalog link: its finished set has no muscle group.
        final plain = await seedExercise(db, 'plain', 'Synthetic plain');
        await seedSession(
          db,
          'saved',
          date: DateTime.now(),
          label: 'Synthetic saved',
          sets: [
            (curl.exercise.id, 20, 8, 1, false),
            (curl.exercise.id, 20, 8, 1, false),
            (plain, 20, 8, 1, false),
          ],
        );
      },
    );
    await tester.pumpWidget(
      harness.wrap(
        Scaffold(
          body: TodayScreen(
            onStart: (_) {},
            onOpenExercise: (_) {},
            onOpenProfile: () {},
            onResume: () {},
          ),
        ),
      ),
    );
    await settleReal(tester, ticks: 8);
    final l = AppLocalizations.of(tester.element(find.byType(TodayScreen)));
    await scrollIntoView(
      tester,
      find.byType(TodayScreen),
      find.byType(VolumeBars),
    );
    await settleReal(tester, ticks: 4);
    // Two curl sets have a group, the plain set does not.
    expect(find.text(l.plainTodayBasedOnSets(2, 3)), findsOneWidget);

    // A workout with one curl set done adds one known set to both counts.
    final (controller, _) = await _workout(tester, harness, curl);
    addTearDown(controller.dispose);
    harness.manager.register(controller);
    await settleReal(tester, ticks: 4);
    expect(find.text(l.plainTodayBasedOnSets(3, 4)), findsOneWidget);
    expect(find.text(l.plainTodayBasedOnSets(2, 3)), findsNothing);

    harness.manager.clear();
    await settleReal(tester, ticks: 4);
    await scrollIntoView(
      tester,
      find.byType(TodayScreen),
      find.byType(VolumeBars),
    );
    expect(find.text(l.plainTodayBasedOnSets(2, 3)), findsOneWidget);
    await harness.unmount(tester);
  });
}
