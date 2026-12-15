import 'dart:async';

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/shell/app_shell.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/theme/alkion_icon.dart';
import 'package:alkion/ui/history_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../support/finished_catalog_workout.dart';
import '../support/screen_harness.dart';
import '../support/store_call_counter.dart';

// History's full read (every workout with its sets) starts the first time
// History is visible, not when the shell mounts it at launch, and History
// then shows the same numbers as one that read at once. Synthetic catalog,
// fixed dates and a disposable store only.

/// The fixed time the shell and History read (a Wednesday, midday).
final _now = DateTime(2026, 12, 9, 12);

/// Three workouts over two weeks on two exercises.
Future<void> _seed(FixtureDatabase d, CatalogBundle bundle) async {
  final press = await seedCatalogExercise(
    d,
    bundle,
    SyntheticVariant.standingPress,
  );
  final curl = await seedCatalogExercise(d, bundle, SyntheticVariant.curl);
  Future<void> workout(String id, DateTime day, double top) =>
      finishCatalogWorkout(d, id, day, [
        (press, '20', '10', true),
        (press, '$top', '8', false),
        (curl, '12', '10', false),
        (curl, '${top / 4}', '8', false),
      ]);
  await workout('first', DateTime(2026, 11, 30), 40);
  await workout('second', DateTime(2026, 12, 3), 42.5);
  await workout('third', DateTime(2026, 12, 8), 45);
}

/// Whether [call], a counted store call's SQL, is History's full read or
/// the column probe that starts it.
bool _fullRead(String call) =>
    call.contains('AS coverage_sets') ||
    call.contains("pragma_table_info('sets')");

/// Every text History shows, in tree order.
List<String> _historyTexts(WidgetTester tester) => [
  for (final element
      in find
          .descendant(
            of: find.byType(HistoryScreen),
            matching: find.byType(Text),
          )
          .evaluate())
    switch (element.widget) {
      Text(:final data?) => data,
      Text(:final textSpan?) => textSpan.toPlainText(),
      _ => '',
    },
];

void main() {
  final harness = ScreenHarness();
  tearDown(harness.close);

  /// Pumps until the store has answered everything asked of it so far.
  Future<void> storeIdle(WidgetTester tester) async {
    for (var round = 0; round < 2; round++) {
      await settleReal(tester, ticks: 10);
      var done = false;
      unawaited(
        harness.database
            .readTransaction((_) async {})
            .whenComplete(() => done = true),
      );
      for (var i = 0; i < 400 && !done; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(done, isTrue, reason: 'the store answered');
    }
    await settleReal(tester, ticks: 5);
  }

  testWidgets('the launched shell reads History only once it is visible, '
      'and shows the same numbers then', (tester) async {
    final bundle = syntheticCatalogBundle();
    await harness.open(tester, catalog: bundle, seed: (d) => _seed(d, bundle));
    setPhone(tester, width: 412, height: 1400);
    AppShell.clock = () => _now;
    addTearDown(() => AppShell.clock = null);

    // What History shows when it reads at once.
    await tester.pumpWidget(
      harness.wrap(Scaffold(body: HistoryScreen(clock: () => _now))),
    );
    await storeIdle(tester);
    final expected = _historyTexts(tester);
    expect(expected, contains('3'), reason: 'three workouts: $expected');
    await harness.unmount(tester);

    final counter = StoreCallCounter(harness.database);
    await tester.pumpWidget(
      harness.wrap(
        const AppShell(),
        extra: [Provider<LocalDatabase>.value(value: counter)],
      ),
    );
    await storeIdle(tester);
    expect(
      counter.calls.keys.where(_fullRead),
      isEmpty,
      reason: 'no History read at launch: ${counter.summary(40)}',
    );

    await openTab(tester, AlkionGlyph.history);
    await storeIdle(tester);
    expect(
      counter.calls.keys.where(_fullRead),
      hasLength(2),
      reason: 'the probe and the watch: ${counter.summary(40)}',
    );
    expect(_historyTexts(tester), expected);

    // Leaving and returning neither reads again nor changes what it shows.
    final watches = counter.watches;
    await openTab(tester, AlkionGlyph.home);
    await openTab(tester, AlkionGlyph.history);
    await storeIdle(tester);
    expect(counter.watches, watches);
    expect(_historyTexts(tester), expected);
    await harness.unmount(tester);
  });

  testWidgets('a hidden History subscribes when first shown and keeps its '
      'subscription when hidden again', (tester) async {
    final bundle = syntheticCatalogBundle();
    await harness.open(tester, catalog: bundle, seed: (d) => _seed(d, bundle));
    setPhone(tester, width: 412, height: 1400);
    final visible = ValueNotifier<bool>(false);
    addTearDown(visible.dispose);
    final counter = StoreCallCounter(harness.database);
    await tester.pumpWidget(
      harness.wrap(
        Scaffold(
          body: HistoryScreen(visibility: visible, clock: () => _now),
        ),
        extra: [Provider<LocalDatabase>.value(value: counter)],
      ),
    );
    await storeIdle(tester);
    expect(counter.calls.keys.where(_fullRead), isEmpty);

    visible.value = true;
    await storeIdle(tester);
    expect(counter.calls.keys.where(_fullRead), hasLength(2));
    expect(_historyTexts(tester), contains('3'));

    visible.value = false;
    await storeIdle(tester);
    visible.value = true;
    await storeIdle(tester);
    expect(
      counter.calls.entries.where((e) => _fullRead(e.key)).map((e) => e.value),
      [1, 1],
    );
    await harness.unmount(tester);
  });

  testWidgets('a full read failing once History is visible shows the same '
      'unread state', (tester) async {
    final bundle = syntheticCatalogBundle();
    await harness.open(tester, catalog: bundle, seed: (d) => _seed(d, bundle));
    setPhone(tester, width: 412, height: 1400);
    final visible = ValueNotifier<bool>(false);
    addTearDown(visible.dispose);
    final failing = StreamController<List<HistorySessionRow>>.broadcast();
    addTearDown(failing.close);
    var listened = false;
    failing.onListen = () => listened = true;
    await tester.pumpWidget(
      harness.wrap(
        Scaffold(
          body: HistoryScreen(
            sessions: failing.stream,
            visibility: visible,
            clock: () => _now,
          ),
        ),
      ),
    );
    await settleReal(tester, ticks: 5);
    expect(listened, isFalse);
    visible.value = true;
    await settleReal(tester, ticks: 2);
    expect(listened, isTrue);
    failing.addError(const StoreException(muscleResolutionWorkerFailed));
    await settleReal(tester, ticks: 5);
    final failed = _historyTexts(tester);

    // The same stream failing on a History that read at once.
    await harness.unmount(tester);
    final direct = StreamController<List<HistorySessionRow>>.broadcast();
    addTearDown(direct.close);
    await tester.pumpWidget(
      harness.wrap(
        Scaffold(
          body: HistoryScreen(sessions: direct.stream, clock: () => _now),
        ),
      ),
    );
    await settleReal(tester, ticks: 2);
    direct.addError(const StoreException(muscleResolutionWorkerFailed));
    await settleReal(tester, ticks: 5);
    expect(failed, _historyTexts(tester));
    await harness.unmount(tester);
  });
}
