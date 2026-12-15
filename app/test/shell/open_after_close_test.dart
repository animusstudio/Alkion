import 'package:alkion/session/active_session_screen.dart';
import 'package:alkion/session/session_manager.dart';
import 'package:alkion/shell/app_shell.dart';
import 'package:alkion/shell/session_launcher.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/screen_harness.dart';

// An open of the workout asked for while its route is closing (a notification
// tap, Resume) waits for the route to close and then opens it, once; it is
// dropped when the workout ends meanwhile. While the route is opening or
// open a request still does nothing.

const _frame = Duration(microseconds: 8333);

NavigatorState _navigator(WidgetTester tester) =>
    tester.state<NavigatorState>(find.byType(Navigator).first);

/// Starts the workout from Today and waits until its route is open.
Future<void> _start(WidgetTester tester) async {
  final start = find.byKey(const Key('today-start'));
  await tester.ensureVisible(start);
  await settleReal(tester, ticks: 2);
  await tester.tap(start);
}

Future<void> _until(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 600 && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump(_frame);
  }
  expect(done(), isTrue);
}

void main() {
  final harness = ScreenHarness();
  tearDown(harness.close);

  Future<(SessionManager, List<WorkoutRouteState>)> open(
    WidgetTester tester,
  ) async {
    await harness.open(tester);
    setPhone(tester, width: 412);
    final manager = harness.manager;
    addTearDown(() => manager.active?.dispose());
    await tester.pumpWidget(harness.wrap(const AppShell()));
    await settleReal(tester, ticks: 10);
    await _start(tester);
    await _until(
      tester,
      () => manager.routeState.value == WorkoutRouteState.open,
    );
    final states = <WorkoutRouteState>[];
    void heard() => states.add(manager.routeState.value);
    manager.routeState.addListener(heard);
    addTearDown(() => manager.routeState.removeListener(heard));
    return (manager, states);
  }

  testWidgets('a request while the route closes opens it once it has '
      'closed, and a second one adds nothing', (tester) async {
    final (manager, states) = await open(tester);
    final context = _navigator(tester).context;

    // Open and opening: a request does nothing.
    openActiveSession(context, manager);
    await tester.pump(_frame);
    expect(states, isEmpty);

    _navigator(tester).pop();
    await tester.pump(_frame);
    await tester.pump(_frame);
    expect(manager.routeState.value, WorkoutRouteState.closing);
    var opened = 0;
    openActiveSession(context, manager, onOpened: () => opened++);
    openActiveSession(context, manager, onOpened: () => opened++);
    await tester.pump(_frame);
    expect(
      find.byType(ActiveSessionScreen, skipOffstage: false),
      findsOneWidget,
      reason: 'the closing route is the only one so far',
    );

    await _until(
      tester,
      () => manager.routeState.value == WorkoutRouteState.open,
    );
    await settleReal(tester, ticks: 5);
    expect(states, [
      WorkoutRouteState.closing,
      WorkoutRouteState.closed,
      WorkoutRouteState.opening,
      WorkoutRouteState.open,
    ]);
    expect(
      find.byType(ActiveSessionScreen, skipOffstage: false),
      findsOneWidget,
    );
    // The second request returned at once; the first ran its callback when
    // the screen had opened.
    expect(opened, 2);
    expect(_navigator(tester).canPop(), isTrue);
    _navigator(tester).pop();
    await settleReal(tester, ticks: 8);
    expect(manager.routeState.value, WorkoutRouteState.closed);
    expect(
      find.byType(ActiveSessionScreen, skipOffstage: false),
      findsNothing,
      reason: 'one pop closes the only route',
    );
    expect(tester.takeException(), isNull);
    await tester.runAsync(() => manager.active!.discard());
    await harness.unmount(tester);
  });

  testWidgets('a request is dropped when the workout ends while the route '
      'closes', (tester) async {
    final (manager, states) = await open(tester);
    final context = _navigator(tester).context;
    _navigator(tester).pop();
    await tester.pump(_frame);
    await tester.pump(_frame);
    expect(manager.routeState.value, WorkoutRouteState.closing);
    var opened = 0;
    openActiveSession(context, manager, onOpened: () => opened++);
    await tester.runAsync(() => manager.active!.discard());
    expect(manager.active, isNull);
    await settleReal(tester, ticks: 10);
    expect(states, [WorkoutRouteState.closing, WorkoutRouteState.closed]);
    expect(find.byType(ActiveSessionScreen, skipOffstage: false), findsNothing);
    expect(opened, 1, reason: 'the dropped request still reports');
    expect(tester.takeException(), isNull);
    await harness.unmount(tester);
  });

  testWidgets('a route that reports closed and then opens again within one '
      'frame ends the request once and does not open a second route', (
    tester,
  ) async {
    final (manager, states) = await open(tester);
    final context = _navigator(tester).context;
    _navigator(tester).pop();
    await tester.pump(_frame);
    await tester.pump(_frame);
    expect(manager.routeState.value, WorkoutRouteState.closing);
    var opened = 0;
    openActiveSession(context, manager, onOpened: () => opened++);
    // Two reports before the request wakes.
    manager.setRouteState(WorkoutRouteState.closed);
    manager.setRouteState(WorkoutRouteState.opening);
    await settleReal(tester, ticks: 3);
    expect(tester.takeException(), isNull);
    expect(opened, 1, reason: 'dropped, and reported once');
    expect(states.take(3), [
      WorkoutRouteState.closing,
      WorkoutRouteState.closed,
      WorkoutRouteState.opening,
    ]);
    await settleReal(tester, ticks: 10);
    await tester.runAsync(() async {
      await manager.active?.discard();
    });
    await harness.unmount(tester);
  });
}
