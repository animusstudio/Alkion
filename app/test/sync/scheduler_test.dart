import 'dart:async';

import 'package:alkion/sync/engine/sync_engine.dart';
import 'package:alkion/sync/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';

// Sync engine plan C3: the scheduler's timing over a fake engine and a fake
// clock. Test names carry the plan's acceptance IDs.

/// A clock and one-shot timers that run only when the test moves time.
final class FakeTime {
  DateTime now = DateTime.utc(2026, 12, 21, 10);
  final _timers = <FakeTimer>[];

  Timer timer(Duration delay, void Function() callback) {
    final timer = FakeTimer(now.add(delay), callback);
    _timers.add(timer);
    return timer;
  }

  Iterable<FakeTimer> get active => _timers.where((t) => t.isActive);

  /// The delay of the earliest timer still waiting, or null.
  Duration? get nextDelay {
    final waiting = active.toList()..sort((a, b) => a.at.compareTo(b.at));
    return waiting.isEmpty ? null : waiting.first.at.difference(now);
  }

  /// Moves the clock by [delay], firing every timer that falls due in
  /// order, and lets the cycles they start run.
  Future<void> elapse(Duration delay) async {
    final end = now.add(delay);
    while (true) {
      final due = active.where((t) => !t.at.isAfter(end)).toList()
        ..sort((a, b) => a.at.compareTo(b.at));
      if (due.isEmpty) break;
      now = due.first.at;
      due.first.fire();
      await settle();
    }
    now = end;
    await settle();
  }
}

final class FakeTimer implements Timer {
  FakeTimer(this.at, this._callback);
  final DateTime at;
  final void Function() _callback;
  bool _active = true;

  void fire() {
    if (!_active) return;
    _active = false;
    _callback();
  }

  @override
  void cancel() => _active = false;

  @override
  bool get isActive => _active;

  @override
  int get tick => 0;
}

Future<void> settle() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

const completed = SyncRunReport(SyncCycleOutcome.completed);
const unreachable = SyncRunReport(SyncCycleOutcome.unreachable);

/// An engine stand-in: records each cycle, and either answers at once from
/// [script] (completed when empty) or, with [hold], waits for the test.
final class FakeRunner implements SyncCycleRunner {
  final cycles = <bool>[];
  final script = <SyncRunReport>[];
  bool hold = false;
  final pending = <Completer<SyncRunReport>>[];
  int running = 0, mostAtOnce = 0;
  bool aborted = false, closed = false;
  final _applied = StreamController<List<SyncAppliedRecord>>.broadcast();

  @override
  Future<SyncRunReport> runCycle({bool fullCheck = false}) async {
    cycles.add(fullCheck);
    running++;
    if (running > mostAtOnce) mostAtOnce = running;
    try {
      if (hold) {
        final gate = Completer<SyncRunReport>();
        pending.add(gate);
        return await gate.future;
      }
      await Future<void>.delayed(Duration.zero);
      return script.isEmpty ? completed : script.removeAt(0);
    } finally {
      running--;
    }
  }

  /// Ends the oldest held cycle with [report].
  Future<void> finish([SyncRunReport report = completed]) async {
    pending.removeAt(0).complete(report);
    await settle();
  }

  @override
  Stream<List<SyncAppliedRecord>> get applied => _applied.stream;

  @override
  Future<void> abort() async {
    aborted = true;
    for (final gate in pending) {
      gate.complete(unreachable);
    }
    pending.clear();
  }

  @override
  Future<void> close() async {
    closed = true;
    await _applied.close();
  }
}

void main() {
  late FakeTime time;
  late FakeRunner runner;
  late SyncScheduler scheduler;

  setUp(() {
    time = FakeTime();
    runner = FakeRunner();
    scheduler = SyncScheduler(
      runner: runner,
      timer: time.timer,
      now: () => time.now,
    );
  });
  tearDown(() => scheduler.dispose());

  group('E-A4 each trigger starts a cycle', () {
    test('app start runs one at once, then one every five minutes', () async {
      scheduler.start();
      await settle();
      expect(scheduler.started, [SyncTrigger.start]);
      expect(scheduler.state.phase, SyncSchedulerPhase.idle);
      expect(scheduler.state.lastSuccessAt, time.now);
      expect(scheduler.state.nextAt, time.now.add(const Duration(minutes: 5)));
      await time.elapse(const Duration(minutes: 4, seconds: 59));
      expect(runner.cycles, hasLength(1));
      await time.elapse(const Duration(seconds: 1));
      expect(scheduler.started, [SyncTrigger.start, SyncTrigger.periodic]);
      await time.elapse(const Duration(minutes: 10));
      expect(scheduler.started.skip(1), [
        SyncTrigger.periodic,
        SyncTrigger.periodic,
        SyncTrigger.periodic,
      ]);
    });

    test('a finished workout and Sync now run at once; Sync now lists '
        'everything and completes after its cycle', () async {
      scheduler.start();
      await settle();
      scheduler.workoutFinished();
      await settle();
      final state = await scheduler.syncNow();
      expect(scheduler.started, [
        SyncTrigger.start,
        SyncTrigger.finish,
        SyncTrigger.syncNow,
      ]);
      expect(runner.cycles, [false, false, true]);
      expect(state.phase, SyncSchedulerPhase.idle);
      expect(state.last!.outcome, SyncCycleOutcome.completed);
    });

    test(
      'a local edit runs a cycle a few seconds after the last one',
      () async {
        scheduler.start();
        await settle();
        scheduler.localEdit();
        await time.elapse(const Duration(seconds: 3));
        scheduler.localEdit();
        await time.elapse(const Duration(seconds: 4));
        expect(runner.cycles, hasLength(1));
        await time.elapse(const Duration(seconds: 1));
        expect(scheduler.started, [SyncTrigger.start, SyncTrigger.edit]);
        // The edit's cycle moved the regular one five minutes on.
        expect(time.nextDelay, const Duration(minutes: 5));
      },
    );

    test('resume runs a cycle; in the background no timer runs', () async {
      scheduler.start();
      await settle();
      scheduler.background();
      expect(time.active, isEmpty);
      expect(scheduler.state.nextAt, isNull);
      scheduler.localEdit();
      await time.elapse(const Duration(hours: 1));
      expect(runner.cycles, hasLength(1));
      // Only coming back from the background counts as a resume.
      scheduler.foreground();
      scheduler.foreground();
      await settle();
      expect(scheduler.started, [SyncTrigger.start, SyncTrigger.resume]);
      expect(time.nextDelay, const Duration(minutes: 5));
    });

    test('triggers during a cycle cause exactly one more cycle, never a '
        'parallel one', () async {
      runner.hold = true;
      scheduler.start();
      await settle();
      expect(scheduler.state.phase, SyncSchedulerPhase.running);
      scheduler.workoutFinished();
      scheduler.localEdit();
      scheduler.workoutFinished();
      scheduler.foreground();
      await settle();
      expect(runner.cycles, hasLength(1));
      await runner.finish();
      expect(runner.cycles, hasLength(2));
      expect(scheduler.started, [SyncTrigger.start, SyncTrigger.finish]);
      await runner.finish();
      expect(runner.cycles, hasLength(2));
      expect(runner.mostAtOnce, 1);
      expect(scheduler.state.phase, SyncSchedulerPhase.idle);
    });

    test('Sync now during a cycle runs once more, with the full check, and '
        'completes after that cycle', () async {
      runner.hold = true;
      scheduler.start();
      await settle();
      var done = false;
      final asked = scheduler.syncNow().then((_) => done = true);
      await runner.finish();
      expect(done, isFalse);
      expect(runner.cycles, [false, true]);
      await runner.finish();
      await asked;
      expect(done, isTrue);
      expect(runner.mostAtOnce, 1);
    });
  });

  group('E-A5 retry', () {
    test('the delay grows after each failure, never exceeds fifteen '
        'minutes, and returns to normal after a success', () async {
      runner.script.addAll(List.filled(8, unreachable));
      scheduler.start();
      await settle();
      final delays = <Duration?>[];
      for (var i = 0; i < 8; i++) {
        expect(scheduler.state.phase, SyncSchedulerPhase.waitingToRetry);
        delays.add(time.nextDelay);
        expect(
          scheduler.state.nextAt,
          time.now.add(time.nextDelay!),
          reason: 'the screens show when the next try is',
        );
        await time.elapse(time.nextDelay!);
      }
      expect(delays, const [
        Duration(seconds: 30),
        Duration(minutes: 1),
        Duration(minutes: 2),
        Duration(minutes: 4),
        Duration(minutes: 8),
        Duration(minutes: 15),
        Duration(minutes: 15),
        Duration(minutes: 15),
      ]);
      expect(scheduler.started.skip(1), everyElement(SyncTrigger.retry));
      // The ninth cycle succeeded: back to every five minutes.
      expect(runner.cycles, hasLength(9));
      expect(scheduler.state.phase, SyncSchedulerPhase.idle);
      expect(scheduler.failures, 0);
      expect(time.nextDelay, const Duration(minutes: 5));
      runner.script.add(unreachable);
      await time.elapse(const Duration(minutes: 5));
      expect(time.nextDelay, const Duration(seconds: 30));
    });

    test('a retry after the server asked is honoured, within fifteen '
        'minutes', () async {
      runner.script.addAll(const [
        SyncRunReport(
          SyncCycleOutcome.retryLater,
          retryAfter: Duration(minutes: 7),
          message: 'Busy',
        ),
        SyncRunReport(
          SyncCycleOutcome.retryLater,
          retryAfter: Duration(hours: 2),
        ),
        SyncRunReport(SyncCycleOutcome.failed),
      ]);
      scheduler.start();
      await settle();
      expect(time.nextDelay, const Duration(minutes: 7));
      expect(scheduler.state.message, 'Busy');
      await time.elapse(const Duration(minutes: 7));
      expect(time.nextDelay, const Duration(minutes: 15));
      await time.elapse(const Duration(minutes: 15));
      // A failed cycle keeps growing the delay.
      expect(time.nextDelay, const Duration(minutes: 2));
    });

    test('while a retry waits, an edit waits for it; a finish, a resume '
        'and Sync now run at once', () async {
      runner.script.addAll([unreachable, unreachable, unreachable]);
      scheduler.start();
      await settle();
      scheduler.localEdit();
      await time.elapse(const Duration(seconds: 29));
      expect(runner.cycles, hasLength(1));
      scheduler.workoutFinished();
      await settle();
      expect(runner.cycles, hasLength(2));
      // Two failures in a row: the delay grew.
      expect(time.nextDelay, const Duration(minutes: 1));
      await scheduler.syncNow();
      expect(runner.cycles, hasLength(3));
      expect(time.nextDelay, const Duration(minutes: 2));
      await scheduler.syncNow();
      expect(scheduler.state.phase, SyncSchedulerPhase.idle);
    });

    test(
      'an epoch change runs the next cycle at once, once in a row',
      () async {
        runner.script.addAll(const [
          SyncRunReport(SyncCycleOutcome.epochChanged),
          SyncRunReport(SyncCycleOutcome.epochChanged),
          SyncRunReport(SyncCycleOutcome.epochChanged),
        ]);
        scheduler.start();
        await settle();
        expect(scheduler.started, [SyncTrigger.start, SyncTrigger.retry]);
        expect(scheduler.state.phase, SyncSchedulerPhase.waitingToRetry);
        expect(time.nextDelay, const Duration(seconds: 30));
      },
    );

    test('a cycle that left pages unread is followed at once, a bounded '
        'number of times in a row', () async {
      const unread = SyncRunReport(SyncCycleOutcome.completed, more: true);
      runner.script.addAll(const [unread, unread]);
      scheduler.start();
      await settle();
      // Two cycles read on, the third ended the pages.
      expect(scheduler.started, [
        SyncTrigger.start,
        SyncTrigger.retry,
        SyncTrigger.retry,
      ]);
      expect(scheduler.state.phase, SyncSchedulerPhase.idle);

      // A server that never ends its pages: the scheduler stops reading on
      // and waits for its ordinary triggers.
      runner.script.addAll(List.filled(SyncScheduler.maxReadingOn + 5, unread));
      await scheduler.syncNow();
      await settle();
      expect(runner.cycles, hasLength(3 + 1 + SyncScheduler.maxReadingOn));
      expect(scheduler.state.phase, SyncSchedulerPhase.idle);
    });

    test('a cycle that left pages unread is not a success time', () async {
      runner.script.addAll(
        List.filled(
          SyncScheduler.maxReadingOn + 1,
          const SyncRunReport(SyncCycleOutcome.completed, more: true),
        ),
      );
      scheduler.start();
      await settle();
      expect(scheduler.state.phase, SyncSchedulerPhase.idle);
      expect(scheduler.state.lastSuccessAt, isNull);
      await scheduler.syncNow();
      expect(scheduler.state.lastSuccessAt, isNotNull);
    });
  });

  group('E-A5 pause', () {
    test('Sign in again stops every automatic cycle; signing in again '
        'resumes', () async {
      runner.script.add(
        const SyncRunReport(
          SyncCycleOutcome.paused,
          pause: SyncPauseReason.signInAgain,
        ),
      );
      scheduler.start();
      await settle();
      expect(scheduler.state.phase, SyncSchedulerPhase.paused);
      expect(scheduler.state.pause, SyncPauseReason.signInAgain);
      expect(time.active, isEmpty);
      scheduler.localEdit();
      scheduler.workoutFinished();
      scheduler.background();
      scheduler.foreground();
      await time.elapse(const Duration(hours: 1));
      expect(runner.cycles, hasLength(1));
      scheduler.signedInAgain();
      await settle();
      expect(scheduler.started, [SyncTrigger.start, SyncTrigger.signedIn]);
      expect(scheduler.state.phase, SyncSchedulerPhase.idle);
      expect(scheduler.state.pause, isNull);
    });

    test('a pause from the connection also waits for the running cycle, '
        'and Sync now ends it', () async {
      runner.hold = true;
      scheduler.start();
      await settle();
      scheduler.localEdit();
      scheduler.pause(SyncPauseReason.signInAgain);
      await runner.finish();
      expect(runner.cycles, hasLength(1));
      expect(scheduler.state.phase, SyncSchedulerPhase.paused);
      expect(time.active, isEmpty);
      final asked = scheduler.syncNow();
      await runner.finish();
      await asked;
      expect(scheduler.started, [SyncTrigger.start, SyncTrigger.syncNow]);
      expect(scheduler.state.phase, SyncSchedulerPhase.idle);
    });
  });

  test('dispose fails the request in flight, waits for the cycle, closes '
      'the engine and leaves no timer', () async {
    runner.hold = true;
    scheduler.start();
    await settle();
    scheduler.localEdit();
    await scheduler.dispose();
    expect(runner.aborted, isTrue);
    expect(runner.closed, isTrue);
    expect(time.active, isEmpty);
    scheduler.workoutFinished();
    scheduler.start();
    await time.elapse(const Duration(hours: 1));
    expect(runner.cycles, hasLength(1));
  });
}
