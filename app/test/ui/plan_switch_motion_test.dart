import 'package:alkion/theme/motion.dart';
import 'package:alkion/ui/day_view.dart';
import 'package:alkion/ui/plan_screen.dart';
import 'package:alkion/ui/split_tab.dart';
import 'package:alkion/ui/split_volume_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../alkion/domains/local_screen_harness.dart';
import '../support/app_fonts.dart';

const _frame = Duration(microseconds: 8333);

/// The opacity of the switcher child that holds [child]: the nearest fade
/// above it.
double _opacity(WidgetTester tester, Finder child) => tester
    .widget<FadeTransition>(
      find.ancestor(of: child, matching: find.byType(FadeTransition)).first,
    )
    .opacity
    .value;

final _list = find.byKey(const ValueKey('list-split'));
final _dayLoading = find.byKey(const ValueKey('day-view-loading'));
final _dayContent = find.byKey(const ValueKey('day-view-content'));

/// Pumps zero-length frames between real-async waits until [marker] is
/// built, so the frame it first appears in is frame 0 of its entrance.
Future<void> _untilBuilt(WidgetTester tester, Finder marker) async {
  for (var i = 0; i < 200 && marker.evaluate().isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump();
  }
  expect(marker, findsOneWidget);
}

void main() {
  setUpAll(preloadAppFonts);
  final harness = ScreenHarness();
  tearDown(harness.close);

  Future<void> openList(WidgetTester tester) async {
    await harness.open(tester);
    setPhone(tester, width: 412);
    await tester.pumpWidget(harness.wrap(const Scaffold(body: PlanScreen())));
    await settleUntilFound(
      tester,
      find.byType(SplitVolumeCard),
      where: 'Plan split',
    );
  }

  Future<void> tapDay(WidgetTester tester) async {
    final card = find.byWidgetPredicate(
      (w) => w is SplitDayCard && w.name == longDay,
    );
    await scrollIntoView(tester, find.byType(SplitTab), card);
    await tester.tap(card);
  }

  testWidgets('the Plan switcher never shows both children above half', (
    tester,
  ) async {
    await openList(tester);
    await tapDay(tester);
    await tester.pump();
    expect(find.byType(DayView), findsOneWidget);
    final dayView = find.byType(DayView);
    final outgoing = <double>[], incoming = <double>[];
    while (_list.evaluate().isNotEmpty) {
      outgoing.add(_opacity(tester, _list));
      incoming.add(_opacity(tester, dayView));
      await tester.pump(_frame);
    }
    expect(outgoing.first, 1);
    // The list has visibly left by the second frame of its exit.
    expect(outgoing[1], lessThan(.8));
    for (var i = 0; i < outgoing.length; i++) {
      expect(
        outgoing[i] > .5 && incoming[i] > .5,
        isFalse,
        reason: 'frame $i: out ${outgoing[i]}, in ${incoming[i]}',
      );
    }
    // The list is gone within fast; the view is still arriving.
    expect(outgoing.length, lessThanOrEqualTo(16));
    expect(_opacity(tester, dayView), lessThan(1));
    await settleReal(tester, ticks: 6);
    expect(_opacity(tester, dayView), 1);
    await harness.unmount(tester);
  });

  testWidgets('the day view loading cover leaves at once', (tester) async {
    await harness.open(tester);
    setPhone(tester, width: 412);
    await tester.pumpWidget(
      harness.wrap(
        Scaffold(
          body: DayView(id: 'd1', onEdit: () {}, onClose: () {}),
        ),
      ),
    );
    expect(_dayLoading, findsOneWidget);
    await _untilBuilt(tester, _dayContent);
    final first = _opacity(tester, _dayLoading);
    await tester.pump(_frame);
    final second = _opacity(tester, _dayLoading);
    expect(first, 1);
    expect(second, lessThan(.8));
    await tester.pump(Motion.fast);
    expect(_dayLoading, findsNothing);
    await harness.unmount(tester);
  });

  testWidgets('under reduced motion both switch in one frame', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        FakeAccessibilityFeatures.allOn;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await openList(tester);
    await tapDay(tester);
    await tester.pump();
    expect(_list, findsNothing);
    expect(_opacity(tester, find.byType(DayView)), 1);
    await _untilBuilt(tester, _dayContent);
    expect(_dayLoading, findsNothing);
    expect(tester.takeException(), isNull);
    await harness.unmount(tester);
  });
}
