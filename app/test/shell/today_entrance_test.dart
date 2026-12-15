import 'package:alkion/shell/app_shell.dart';
import 'package:alkion/shell/w_tab_bar.dart';
import 'package:alkion/theme/motion.dart';
import 'package:alkion/ui/today_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/screen_harness.dart';

// Today's sections enter once when Today is mounted and shown, in the app
// shell: not again when Today is returned to from another tab, and again
// after the shell is unmounted and mounted anew. (A section mounted while
// Today's tickers are off does not enter; a first mount does.)

final _entrances = find.descendant(
  of: find.byType(TodayScreen),
  matching: find.byType(StaggeredEntrance),
  skipOffstage: false,
);

/// The opacity of every section's entrance, in list order.
List<double> _opacities(WidgetTester tester) => [
  for (final e in _entrances.evaluate())
    tester
        .widget<FadeTransition>(
          find
              .descendant(
                of: find.byWidget(e.widget),
                matching: find.byType(FadeTransition),
                skipOffstage: false,
              )
              .first,
        )
        .opacity
        .value,
];

Future<void> _tab(WidgetTester tester, int index) => tester.tap(
  find.descendant(
    of: find.byType(WTabBar),
    matching: find.byKey(ValueKey('destination-$index')),
  ),
);

/// Pumps until the sections exist and returns their opacities in the frame
/// they first show.
Future<List<double>> _firstFrame(WidgetTester tester) async {
  for (var i = 0; i < 600 && _entrances.evaluate().isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump(const Duration(microseconds: 8333));
  }
  expect(_entrances, findsWidgets, reason: 'Today showed its sections');
  return _opacities(tester);
}

void main() {
  final harness = ScreenHarness();
  tearDown(harness.close);

  testWidgets('Today\'s sections enter on a first mount, not again on a '
      'return, and again after a remount', (tester) async {
    await harness.open(tester);
    setPhone(tester, width: 412);

    Future<void> mountAndExpectEntrance(String what) async {
      await tester.pumpWidget(harness.wrap(const AppShell()));
      final first = await _firstFrame(tester);
      expect(first, isNotEmpty, reason: what);
      expect(first.any((o) => o < 1), isTrue, reason: '$what: they enter');
      // Every section is in by the time the staggered entrance is over.
      await settleReal(tester, ticks: 10);
      expect(_opacities(tester).every((o) => o == 1), isTrue, reason: what);
    }

    await mountAndExpectEntrance('first mount');
    final mounted = _entrances.evaluate().map((e) => e.widget).toList();

    // Away and back: the same sections, none entering again.
    for (final index in [2, 3, 0]) {
      await _tab(tester, index);
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(microseconds: 8333));
      }
    }
    expect(
      _entrances.evaluate().map((e) => e.widget).toList(),
      mounted,
      reason: 'the sections are the ones mounted before',
    );
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(microseconds: 8333));
      expect(_opacities(tester).every((o) => o == 1), isTrue, reason: '$i');
    }

    // Unmounted and mounted anew: they enter again.
    await harness.unmount(tester);
    await mountAndExpectEntrance('remount');
    expect(tester.takeException(), isNull);
    await harness.unmount(tester);
  });
}
