import 'dart:async';

import 'package:alkion/data/models.dart';
import 'package:alkion/ui/history_screen.dart';
import 'package:alkion/util/dates.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/screen_harness.dart';

// History reads the clock when it builds and, each time the shell shows it
// again, rebuilds only if what it read is out of date: the recent window's
// day, or whether the last finished workout may still be resumed.

HistorySessionRow _row(String id, DateTime day) => HistorySessionRow(
  id: id,
  localRevision: 1,
  date: isoDate(day),
  splitLabel: 'Upper A',
  durationMin: 40,
  exerciseCount: 1,
  prCount: 0,
  tonnageKg: 500,
);

String _workouts(WidgetTester tester) {
  final cell = find.byKey(const ValueKey('history-summary-0'));
  final texts = find.descendant(of: cell, matching: find.byType(Text));
  return [
    for (final element in texts.evaluate()) (element.widget as Text).data ?? '',
  ].join(' ');
}

void main() {
  final harness = ScreenHarness();
  tearDown(harness.close);

  testWidgets('the recent window moves with the day when History is shown '
      'again', (tester) async {
    await harness.open(tester);
    setPhone(tester, width: 412);
    var now = DateTime(2026, 12, 14, 9);
    final visible = ValueNotifier<bool>(true);
    addTearDown(visible.dispose);
    final sessions = StreamController<List<HistorySessionRow>>.broadcast();
    addTearDown(sessions.close);
    await tester.pumpWidget(
      harness.wrap(
        Scaffold(
          body: HistoryScreen(
            sessions: sessions.stream,
            visibility: visible,
            clock: () => now,
          ),
        ),
      ),
    );
    // One workout on the window's first day, one inside it.
    sessions.add([
      _row('inside', DateTime(2026, 12, 4)),
      _row('edge', DateTime(2026, 11, 16)),
    ]);
    await settleReal(tester, ticks: 30);
    expect(_workouts(tester), contains('2'));

    // Hidden over midnight: nothing rebuilds it meanwhile.
    visible.value = false;
    now = DateTime(2026, 12, 15, 9);
    await settleReal(tester, ticks: 30);
    expect(_workouts(tester), contains('2'));

    // Shown again: the edge workout has left the window.
    visible.value = true;
    await settleReal(tester, ticks: 30);
    expect(_workouts(tester), contains('1'));
    expect(_workouts(tester), isNot(contains('2')));
    await harness.unmount(tester);
  });

  testWidgets('shown again on the same day, History does not rebuild', (
    tester,
  ) async {
    await harness.open(tester);
    setPhone(tester, width: 412);
    var now = DateTime(2026, 12, 14, 9);
    final visible = ValueNotifier<bool>(true);
    addTearDown(visible.dispose);
    final sessions = StreamController<List<HistorySessionRow>>.broadcast();
    addTearDown(sessions.close);
    var builds = 0;
    await tester.pumpWidget(
      harness.wrap(
        Scaffold(
          body: HistoryScreen(
            sessions: sessions.stream,
            visibility: visible,
            clock: () {
              builds++;
              return now;
            },
          ),
        ),
      ),
    );
    sessions.add([_row('inside', DateTime(2026, 12, 4))]);
    await settleReal(tester, ticks: 30);
    visible.value = false;
    now = DateTime(2026, 12, 14, 18);
    await settleReal(tester, ticks: 10);
    final before = builds;
    visible.value = true;
    await settleReal(tester, ticks: 10);
    // The return reads the clock once to compare, and builds nothing.
    expect(builds, before + 1);
    await harness.unmount(tester);
  });
}
