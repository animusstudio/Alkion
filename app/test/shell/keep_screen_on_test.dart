import 'package:alkion/session/session_manager.dart';
import 'package:alkion/shell/app_shell.dart';
import 'package:alkion/shell/session_launcher.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/screen_harness.dart';

const _channel = MethodChannel('dev.animusstudio.alkion/keep-screen-on');

NavigatorState _navigator(WidgetTester tester) =>
    tester.state<NavigatorState>(find.byType(Navigator).first);

Future<void> _until(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 600 && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump(const Duration(microseconds: 8333));
  }
  expect(done(), isTrue);
}

void main() {
  final harness = ScreenHarness();
  tearDown(harness.close);

  /// Starts a workout from Today; [calls] holds what reached the host.
  Future<(SessionManager, List<Object?>)> start(WidgetTester tester) async {
    final calls = <Object?>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      calls.add(call.arguments);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
    await harness.open(tester);
    setPhone(tester, width: 412);
    final manager = harness.manager;
    addTearDown(() => manager.active?.dispose());
    await tester.pumpWidget(harness.wrap(const AppShell()));
    await settleReal(tester, ticks: 10);
    expect(calls, isEmpty, reason: 'no workout');
    final button = find.byKey(const Key('today-start'));
    await tester.ensureVisible(button);
    await settleReal(tester, ticks: 2);
    await tester.tap(button);
    await _until(
      tester,
      () => manager.routeState.value == WorkoutRouteState.open,
    );
    await tester.pump();
    return (manager, calls);
  }

  testWidgets('on while the workout screen is open, off while minimized', (
    tester,
  ) async {
    final (manager, calls) = await start(tester);
    expect(calls, [true]);
    _navigator(tester).pop();
    await _until(
      tester,
      () => manager.routeState.value == WorkoutRouteState.closed,
    );
    expect(calls, [true, false]);
    openActiveSession(_navigator(tester).context, manager);
    await _until(
      tester,
      () => manager.routeState.value == WorkoutRouteState.open,
    );
    await tester.pump();
    expect(calls, [true, false, true]);
    await tester.runAsync(() => manager.active!.discard());
    await harness.unmount(tester);
  });

  testWidgets('the setting acts at once on an open workout', (tester) async {
    final (manager, calls) = await start(tester);
    await tester.runAsync(() => harness.settings.setKeepScreenOn(false));
    await tester.pump();
    expect(calls, [true, false]);
    await tester.runAsync(() => harness.settings.setKeepScreenOn(true));
    await tester.pump();
    expect(calls, [true, false, true]);
    await tester.runAsync(() => manager.active!.discard());
    await harness.unmount(tester);
  });

  testWidgets('a discarded workout turns it off', (tester) async {
    final (manager, calls) = await start(tester);
    await tester.runAsync(() => manager.active!.discard());
    await tester.pump();
    expect(calls, [true, false]);
    await harness.unmount(tester);
  });

  testWidgets('an ended workout turns it off', (tester) async {
    // A finish ends at the manager, which drops the workout.
    final (manager, calls) = await start(tester);
    final controller = manager.active!;
    addTearDown(controller.dispose);
    manager.clear();
    await tester.pump();
    expect(calls, [true, false]);
    await harness.unmount(tester);
  });

  testWidgets('a disposed shell turns it off', (tester) async {
    final (manager, calls) = await start(tester);
    await harness.unmount(tester);
    expect(calls, [true, false]);
    await tester.runAsync(() => manager.active!.discard());
  });
}
