import 'package:alkion/ui/today_screen.dart';
import 'package:alkion/util/dates.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/rebuild_counter.dart';
import '../support/screen_harness.dart';

// Today reads the clock when it builds and, each time the shell shows it
// again, rebuilds only if the calendar day it shows is out of date. The
// header shows that day in capitals.

Widget _today(ValueNotifier<bool> visible, DateTime Function() clock) =>
    Scaffold(
      body: TodayScreen(
        onStart: (_) {},
        onOpenExercise: (_) {},
        onOpenProfile: () {},
        onResume: () {},
        auth: Object(),
        visibility: visible,
        clock: clock,
      ),
    );

Finder _headerDate(DateTime day) => find.textContaining(
  fmtDate(isoDate(day), 'en', weekday: true).toUpperCase(),
  findRichText: true,
);

void main() {
  final harness = ScreenHarness();
  tearDown(harness.close);

  testWidgets('shown again on a new day, Today shows that day', (tester) async {
    await harness.open(tester);
    setPhone(tester, width: 412);
    var now = DateTime(2026, 12, 9, 23, 30);
    final visible = ValueNotifier<bool>(true);
    addTearDown(visible.dispose);
    await tester.pumpWidget(harness.wrap(_today(visible, () => now)));
    await settleReal(tester, ticks: 30);
    expect(_headerDate(now), findsOneWidget);

    // Hidden over midnight: nothing rebuilds it meanwhile.
    visible.value = false;
    now = DateTime(2026, 12, 10, 7);
    await settleReal(tester, ticks: 30);
    expect(_headerDate(DateTime(2026, 12, 9)), findsOneWidget);

    // Shown again: the header moves to the new day.
    visible.value = true;
    await settleReal(tester, ticks: 30);
    expect(_headerDate(now), findsOneWidget);
    expect(_headerDate(DateTime(2026, 12, 9)), findsNothing);
    await harness.unmount(tester);
  });

  testWidgets('shown again on the same day, Today does not rebuild', (
    tester,
  ) async {
    await harness.open(tester);
    setPhone(tester, width: 412);
    var now = DateTime(2026, 12, 9, 9);
    final visible = ValueNotifier<bool>(true);
    addTearDown(visible.dispose);
    final rebuilds = RebuildCounter()..install();
    addTearDown(rebuilds.uninstall);
    await tester.pumpWidget(harness.wrap(_today(visible, () => now)));
    await settleReal(tester, ticks: 30);
    visible.value = false;
    now = DateTime(2026, 12, 9, 18);
    await settleReal(tester, ticks: 10);

    rebuilds.reset();
    visible.value = true;
    await settleReal(tester, ticks: 10);
    expect(
      rebuilds.rebuildsByType['TodayScreen'],
      isNull,
      reason: rebuilds.top(),
    );
    expect(_headerDate(now), findsOneWidget);
    await harness.unmount(tester);
  });
}
