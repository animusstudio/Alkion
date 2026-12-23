import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

/// How long a wait on a condition lasts before it fails, in wall-clock time.
/// A loaded machine makes a test slower; only a condition that does not come
/// in this time makes it red.
const waitDeadline = Duration(seconds: 20);

/// Store calls in flight through the test store adapters (`RealZoneDatabase`
/// in `screen_harness.dart` and `alkion/domains/local_screen_harness.dart`),
/// and watches that have not delivered their first rows yet.
///
/// A settle tick ([settleTick]) lasts, in real time, until none is left, so
/// the store work a frame asked for has landed before the next frame however
/// slow the machine is. Fake time per tick does not change.
abstract final class StoreCalls {
  /// How long ticks wait for one call, counted from its start. A call still
  /// running after that is taken as held on purpose (a test's gate or a
  /// delayed fault) or stuck: later ticks no longer wait for it, so no tick
  /// hangs, and the test's own check decides. A wait that then times out
  /// names it ([describeHeld]). Under the stress load of the 2026-12-22 test
  /// waits plan no call that landed took longer than 0.5 s; each held call
  /// costs its test this long once.
  @visibleForTesting
  static Duration patience = defaultPatience;
  static const defaultPatience = Duration(seconds: 2);

  static final _open = <int, ({String what, Stopwatch age})>{};
  static var _next = 0;

  /// Calls and first watch rows not landed yet, held ones included.
  static int get inFlight => _open.length;

  /// Runs [call] in [zone] and counts it until its future completes, with a
  /// value or an error. The count is kept from [zone], the real zone, so it
  /// drops while the test waits in real time, not at the next fake frame.
  static Future<T> track<T>(
    Zone zone,
    String what,
    Future<T> Function() call,
  ) => zone.run(() {
    final done = begin(what);
    // whenComplete, not a then with an error handler on the same future: the
    // caller's future must still carry the error, so a failed call nobody
    // awaits stays an uncaught error and fails its test.
    return call().whenComplete(done);
  });

  /// Counts one piece of work, such as a watch's first rows, until the
  /// returned callback runs. Running it again does nothing.
  static void Function() begin(String what) {
    final id = _next++;
    _open[id] = (what: what, age: Stopwatch()..start());
    return () => _open.remove(id);
  }

  /// Waits, in the real zone, until every counted call has landed or is
  /// older than [patience].
  static Future<void> settled() async {
    while (_open.values.any((call) => call.age.elapsed < patience)) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
  }

  /// The calls ticks stopped waiting for, for a failure message; empty when
  /// there are none.
  static String describeHeld() {
    final held = [
      for (final call in _open.values)
        if (call.age.elapsed >= patience)
          '${call.what} (${_seconds(call.age.elapsed)})',
    ];
    return held.isEmpty
        ? ''
        : '; store calls still running past ${_seconds(patience)}: '
              '${held.join(', ')}';
  }

  static String _seconds(Duration d) =>
      '${(d.inMilliseconds / 1000).toStringAsFixed(1)} s';
}

/// One settle tick: at least 30 ms of real time and until the store calls in
/// flight have landed ([StoreCalls.settled]), then one frame 50 ms of fake
/// time later. Timers and motion see the same fake time on any machine.
Future<void> settleTick(WidgetTester tester) async {
  await tester.runAsync(() async {
    await Future<void>.delayed(const Duration(milliseconds: 30));
    await StoreCalls.settled();
  });
  await tester.pump(const Duration(milliseconds: 50));
}

/// Settle ticks ([settleTick]) until [condition] holds; fails at [timeout]
/// (wall clock) with [reason], which names what the test waited for.
/// Returns at once when the condition already holds.
Future<void> pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  required String reason,
  Duration timeout = waitDeadline,
}) async {
  final clock = Stopwatch()..start();
  while (!condition()) {
    if (clock.elapsed >= timeout) {
      throw TestFailure(
        'Timed out after ${timeout.inSeconds} s waiting for $reason'
        '${StoreCalls.describeHeld()}',
      );
    }
    await settleTick(tester);
  }
}

/// [pumpUntil] [finder] matches nothing: something that should leave (an
/// editor after Save, a dialog after OK) has left.
Future<void> pumpUntilGone(
  WidgetTester tester,
  Finder finder, {
  String? reason,
  Duration timeout = waitDeadline,
}) => pumpUntil(
  tester,
  () => finder.evaluate().isEmpty,
  reason: reason ?? 'to be gone: $finder',
  timeout: timeout,
);

/// Taps [finder] once a tap at its centre reaches it. A screen builds its
/// content before it takes input (a reveal keeps it under `IgnorePointer`
/// until its front starts), and a tap before that is lost without a trace.
Future<void> tapWhenReady(
  WidgetTester tester,
  Finder finder, {
  String? reason,
  Duration timeout = waitDeadline,
}) async {
  final ready = finder.hitTestable();
  try {
    await pumpUntil(
      tester,
      () => ready.evaluate().isNotEmpty,
      reason: reason ?? 'to take a tap: $finder',
      timeout: timeout,
    );
  } on TestFailure catch (failure) {
    final built = finder.evaluate().length;
    throw TestFailure(
      '${failure.message}\n'
      '${built == 0 ? 'The finder matched nothing.' : 'The finder matched $built, but none takes a tap at its centre: '
                'off-screen (scroll it into view first), covered, or behind a '
                'pointer gate.'}',
    );
  }
  await tester.tap(ready);
}

/// For plain Dart tests (`test`, not `testWidgets`, whose fake clock would
/// never end the waits): polls [condition] every [step] of real time until it
/// holds; fails at [timeout] (wall clock) with [reason].
Future<void> waitUntil(
  FutureOr<bool> Function() condition, {
  required String reason,
  Duration timeout = waitDeadline,
  Duration step = const Duration(milliseconds: 10),
}) async {
  final clock = Stopwatch()..start();
  while (!await condition()) {
    if (clock.elapsed >= timeout) {
      throw TestFailure(
        'Timed out after ${timeout.inSeconds} s waiting for $reason',
      );
    }
    await Future<void>.delayed(step);
  }
}

/// Pumps until [finder] matches, allowing REAL async work (database IO,
/// isolate spawn) to progress between frames.
///
/// `pumpAndSettle` advances fake time only, so it never waits for a real
/// PowerSync emission. A fixed delay would be a CI flake waiting to happen:
/// this returns as soon as the condition holds and only fails after
/// [timeout], so a loaded machine is slow, not red.
Future<void> pumpUntilFound(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 10),
  Duration step = const Duration(milliseconds: 25),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    if (finder.evaluate().isNotEmpty) return;
    await tester.runAsync(() => Future<void>.delayed(step));
    await tester.pump();
  }
  throw TestFailure(
    'Timed out after ${timeout.inSeconds}s waiting for: $finder',
  );
}
