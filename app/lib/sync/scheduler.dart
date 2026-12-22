// Flutter-free: dart: libraries and the engine's types only (sync engine
// plan E1, task C3).

import 'dart:async';
import 'dart:math';

import 'engine/sync_engine.dart';

/// What one cycle ended with, as the scheduler needs it. [result] is the
/// engine's own result; null when the runner failed without one.
final class SyncRunReport {
  const SyncRunReport(
    this.outcome, {
    this.pause,
    this.message,
    this.retryAfter,
    this.result,
    this.more = false,
  });

  SyncRunReport.of(SyncCycleResult this.result)
    : outcome = result.outcome,
      pause = result.pause,
      message = result.message,
      retryAfter = result.retryAfter,
      more = result.more;

  final SyncCycleOutcome outcome;
  final SyncPauseReason? pause;
  final String? message;
  final Duration? retryAfter;
  final SyncCycleResult? result;

  /// The cycle left pages of the feed or of a listing unread.
  final bool more;
}

/// The one engine of the open profile, as the scheduler drives it.
abstract interface class SyncCycleRunner {
  /// One whole cycle (`SyncEngine.runCycle`). Never throws.
  Future<SyncRunReport> runCycle({bool fullCheck = false});

  /// What each committed step wrote from the server (plan E-A9).
  Stream<List<SyncAppliedRecord>> get applied;

  /// Fails the request in flight, if any; the running cycle then ends.
  Future<void> abort();

  /// Called once, after the last cycle ended.
  Future<void> close();
}

enum SyncSchedulerPhase {
  /// No cycle runs; the next regular one is at [SyncSchedulerState.nextAt]
  /// while the app is in front.
  idle,
  running,

  /// The last cycle failed; the next try is at [SyncSchedulerState.nextAt].
  waitingToRetry,

  /// Nothing runs on its own until the user acts:
  /// [SyncSchedulerState.pause] says why. Every waiting change is kept.
  paused,
}

/// What the screens show of sync (plan C6 reads it).
final class SyncSchedulerState {
  const SyncSchedulerState({
    required this.phase,
    this.nextAt,
    this.pause,
    this.message,
    this.last,
    this.lastSuccessAt,
  });

  final SyncSchedulerPhase phase;

  /// When the next cycle starts on its own; null when none is planned (in
  /// the background, paused or running).
  final DateTime? nextAt;
  final SyncPauseReason? pause;

  /// The server's own text with the last failure or pause, if it sent one.
  final String? message;

  /// The last cycle's report; null before the first one ended.
  final SyncRunReport? last;
  final DateTime? lastSuccessAt;
}

/// Why a cycle was asked for (plan E-A4).
enum SyncTrigger {
  /// The app started, or a connection was made while it runs.
  start,

  /// The app came back to the front.
  resume,

  /// A workout was finished.
  finish,

  /// A local edit, [SyncScheduler.editDelay] after the last one.
  edit,

  /// Every [SyncScheduler.interval] while the app is in front.
  periodic,

  /// The retry delay after a failure ran out.
  retry,

  /// The user tapped Sync now: also lists every collection.
  syncNow,

  /// Signed in again after "Sign in again".
  signedIn,
}

/// Runs the cycles of one engine (sync engine plan C3, protocol 15): one at
/// a time, on the triggers of E-A4, with the retry delay of E-A5. It makes
/// no request by itself: only its runner does, and only inside a cycle.
/// Nothing runs while the app is in the background.
final class SyncScheduler {
  SyncScheduler({
    required this.runner,
    Timer Function(Duration delay, void Function() callback)? timer,
    DateTime Function()? now,
    this.editDelay = const Duration(seconds: 5),
    this.interval = const Duration(minutes: 5),
    this.retryBase = const Duration(seconds: 30),
    this.retryMax = const Duration(minutes: 15),
  }) : _timer = timer ?? Timer.new,
       _now = now ?? DateTime.now;

  final SyncCycleRunner runner;
  final Duration editDelay;
  final Duration interval;
  final Duration retryBase;

  /// The longest wait after a failure, also when the server asks for more
  /// (protocol 12).
  final Duration retryMax;

  final Timer Function(Duration, void Function()) _timer;
  final DateTime Function() _now;

  SyncSchedulerState _state = const SyncSchedulerState(
    phase: SyncSchedulerPhase.idle,
  );
  final _states = StreamController<SyncSchedulerState>.broadcast();

  Timer? _next, _edit;
  bool _foreground = true;
  bool _disposed = false;

  /// The running cycle; null between cycles.
  Future<void>? _cycle;

  /// Asked for while a cycle ran: exactly one more cycle follows.
  bool _again = false, _againFull = false, _againExplicit = false;
  int _failures = 0;
  bool _lastEpochChanged = false;

  /// Cycles in a row that followed one that left pages unread.
  int _readingOn = 0;

  /// How many cycles in a row may follow at once to read on. A server that
  /// never ends its pages then waits for the ordinary triggers.
  static const maxReadingOn = 10;

  /// Callers of [syncNow] waiting for the cycle that serves them.
  final _waiting = <Completer<SyncSchedulerState>>[];
  final _served = <Completer<SyncSchedulerState>>[];

  /// The triggers that started a cycle, in order (for tests and
  /// diagnostics; never holds data).
  final started = <SyncTrigger>[];
  SyncTrigger? _pendingTrigger;

  SyncSchedulerState get state => _state;
  Stream<SyncSchedulerState> get states => _states.stream;
  Stream<List<SyncAppliedRecord>> get applied => runner.applied;
  bool get running => _cycle != null;

  // ------------------------------------------------------------ triggers

  /// App start, or a connection made while the app runs (plan E12).
  void start() {
    _foreground = true;
    _request(SyncTrigger.start, explicit: true);
  }

  /// The app came back to the front: a cycle now, then the regular ones.
  /// A pause stays until the user acts.
  void foreground() {
    if (_disposed || _foreground) return;
    _foreground = true;
    _request(SyncTrigger.resume, explicit: true);
  }

  /// The app went to the background: no timer runs until [foreground]. A
  /// running cycle ends on its own.
  void background() {
    if (_disposed || !_foreground) return;
    _foreground = false;
    _cancelTimers();
    _publish(_with(nextAt: null));
  }

  /// A workout was finished: a cycle now, also while a retry waits.
  void workoutFinished() => _request(SyncTrigger.finish, explicit: true);

  /// A local edit: a cycle [editDelay] after the last one. While a retry
  /// waits, the retry carries it.
  void localEdit() {
    if (_disposed || _paused) return;
    if (_cycle != null) {
      _again = true;
      return;
    }
    if (_state.phase == SyncSchedulerPhase.waitingToRetry || !_foreground) {
      return;
    }
    _edit?.cancel();
    _edit = _timer(editDelay, () {
      _edit = null;
      _request(SyncTrigger.edit);
    });
  }

  /// Sync now: ends a pause, runs a cycle that also lists every collection
  /// (protocol 10.1) and completes once that cycle ended.
  Future<SyncSchedulerState> syncNow() {
    if (_disposed) return Future.value(_state);
    final done = Completer<SyncSchedulerState>();
    _waiting.add(done);
    _unpause();
    _request(SyncTrigger.syncNow, explicit: true, fullCheck: true);
    return done.future;
  }

  /// Signed in again: ends a pause and runs a cycle.
  void signedInAgain() {
    if (_disposed) return;
    _unpause();
    _request(SyncTrigger.signedIn, explicit: true);
  }

  /// Pauses from outside, as when the connection itself found the sign-in
  /// gone. Waiting changes are kept.
  void pause(SyncPauseReason reason) {
    if (_disposed ||
        (_state.phase == SyncSchedulerPhase.paused && _state.pause == reason)) {
      return;
    }
    _cancelTimers();
    _again = false;
    _publish(
      SyncSchedulerState(
        phase: _cycle != null
            ? SyncSchedulerPhase.running
            : SyncSchedulerPhase.paused,
        pause: reason,
        last: _state.last,
        lastSuccessAt: _state.lastSuccessAt,
      ),
    );
    _externalPause = reason;
  }

  SyncPauseReason? _externalPause;

  bool get _paused =>
      _state.phase == SyncSchedulerPhase.paused || _externalPause != null;

  void _unpause() {
    _externalPause = null;
    if (_state.phase == SyncSchedulerPhase.paused) {
      _publish(
        SyncSchedulerState(
          phase: SyncSchedulerPhase.idle,
          last: _state.last,
          lastSuccessAt: _state.lastSuccessAt,
        ),
      );
    }
  }

  // ------------------------------------------------------------ the loop

  void _request(
    SyncTrigger trigger, {
    bool explicit = false,
    bool fullCheck = false,
  }) {
    if (_disposed) return;
    if (_paused) return;
    if (_cycle != null) {
      _again = true;
      _againFull |= fullCheck;
      _againExplicit |= explicit;
      _pendingTrigger ??= trigger;
      return;
    }
    _cycle = _run(trigger, fullCheck);
  }

  Future<void> _run(SyncTrigger trigger, bool fullCheck) async {
    _cancelTimers();
    started.add(trigger);
    // The callers of Sync now asked before this cycle started: it serves
    // them.
    _served.addAll(_waiting);
    _waiting.clear();
    _publish(
      SyncSchedulerState(
        phase: SyncSchedulerPhase.running,
        pause: _state.pause,
        last: _state.last,
        lastSuccessAt: _state.lastSuccessAt,
      ),
    );
    SyncRunReport report;
    try {
      report = await runner.runCycle(fullCheck: fullCheck);
    } catch (_) {
      report = const SyncRunReport(SyncCycleOutcome.failed);
    }
    _cycle = null;
    if (_disposed) return;
    _settle(report);
    for (final done in _served) {
      done.complete(_state);
    }
    _served.clear();
    final again = _again, full = _againFull, explicit = _againExplicit;
    final next = _pendingTrigger ?? SyncTrigger.edit;
    _again = _againFull = _againExplicit = false;
    _pendingTrigger = null;
    if (!again && _waiting.isEmpty) return;
    // A Sync now asked during the cycle always runs; other triggers follow
    // a success, and only explicit ones follow a failure. A pause stops
    // all but Sync now.
    final syncNowWaits = _waiting.isNotEmpty;
    final phase = _state.phase;
    if (syncNowWaits ||
        (phase == SyncSchedulerPhase.idle && !_paused) ||
        (phase == SyncSchedulerPhase.waitingToRetry && explicit)) {
      _cycle = _run(
        syncNowWaits ? SyncTrigger.syncNow : next,
        full || syncNowWaits,
      );
    }
  }

  void _settle(SyncRunReport report) {
    final now = _now();
    final last = report;
    switch (report.outcome) {
      case SyncCycleOutcome.completed:
        _failures = 0;
        _lastEpochChanged = false;
        _publish(
          SyncSchedulerState(
            phase: _externalPause != null
                ? SyncSchedulerPhase.paused
                : SyncSchedulerPhase.idle,
            pause: _externalPause,
            last: last,
            // A cycle that left pages unread has not synced yet: the time
            // of the last success stays as it was.
            lastSuccessAt: report.more ? _state.lastSuccessAt : now,
          ),
        );
        if (_externalPause == null) _plan(interval, SyncTrigger.periodic);
        // Pages left unread: the next cycle reads on at once, a bounded
        // number of times in a row.
        if (report.more &&
            _externalPause == null &&
            _readingOn < maxReadingOn) {
          _readingOn++;
          _again = true;
          _pendingTrigger ??= SyncTrigger.retry;
        } else {
          _readingOn = 0;
        }
      case SyncCycleOutcome.paused:
        _failures = 0;
        _again = false;
        _publish(
          SyncSchedulerState(
            phase: SyncSchedulerPhase.paused,
            pause: report.pause ?? _externalPause,
            message: report.message,
            last: last,
            lastSuccessAt: _state.lastSuccessAt,
          ),
        );
      case SyncCycleOutcome.epochChanged when !_lastEpochChanged:
        // The next cycle is a first connection (protocol 11): at once,
        // once in a row.
        _lastEpochChanged = true;
        _publish(
          SyncSchedulerState(
            phase: SyncSchedulerPhase.idle,
            last: last,
            lastSuccessAt: _state.lastSuccessAt,
          ),
        );
        if (_externalPause == null) {
          _again = true;
          _againExplicit = true;
          _pendingTrigger ??= SyncTrigger.retry;
        }
      case SyncCycleOutcome.busy:
        // Another caller ran the engine: try again a little later.
        _wait(retryBase, last);
      case SyncCycleOutcome.epochChanged ||
          SyncCycleOutcome.retryLater ||
          SyncCycleOutcome.unreachable ||
          SyncCycleOutcome.failed:
        _failures++;
        var delay = retryBase * pow(2, min(_failures - 1, 16)).toInt();
        final asked = report.retryAfter;
        if (asked != null && asked > delay) delay = asked;
        if (delay > retryMax) delay = retryMax;
        _wait(delay, last);
    }
  }

  void _wait(Duration delay, SyncRunReport last) {
    if (_externalPause != null) {
      _publish(
        SyncSchedulerState(
          phase: SyncSchedulerPhase.paused,
          pause: _externalPause,
          last: last,
          lastSuccessAt: _state.lastSuccessAt,
        ),
      );
      return;
    }
    _publish(
      SyncSchedulerState(
        phase: SyncSchedulerPhase.waitingToRetry,
        message: last.message,
        last: last,
        lastSuccessAt: _state.lastSuccessAt,
        nextAt: _foreground ? _now().add(delay) : null,
      ),
    );
    if (_foreground) _plan(delay, SyncTrigger.retry, publish: false);
  }

  /// The next cycle on its own, after [delay], while in front.
  void _plan(Duration delay, SyncTrigger trigger, {bool publish = true}) {
    if (!_foreground || _disposed) return;
    _next?.cancel();
    _next = _timer(delay, () {
      _next = null;
      _request(trigger);
    });
    if (publish) _publish(_with(nextAt: _now().add(delay)));
  }

  /// The current retry delay's step count, for tests.
  int get failures => _failures;

  SyncSchedulerState _with({required DateTime? nextAt}) => SyncSchedulerState(
    phase: _state.phase,
    nextAt: nextAt,
    pause: _state.pause,
    message: _state.message,
    last: _state.last,
    lastSuccessAt: _state.lastSuccessAt,
  );

  void _cancelTimers() {
    _next?.cancel();
    _next = null;
    _edit?.cancel();
    _edit = null;
  }

  void _publish(SyncSchedulerState state) {
    if (_disposed) return;
    _state = state;
    _states.add(state);
  }

  /// Stops every timer, fails the request in flight, waits for the running
  /// cycle to end and closes the runner. Nothing is deleted: waiting
  /// changes stay for the next engine.
  Future<void> dispose() async {
    if (_disposed) return;
    _cancelTimers();
    final running = _cycle;
    _publish(
      SyncSchedulerState(
        phase: SyncSchedulerPhase.idle,
        last: _state.last,
        lastSuccessAt: _state.lastSuccessAt,
      ),
    );
    _disposed = true;
    if (running != null) {
      await runner.abort().catchError((Object _) {});
      await running;
    }
    await runner.close().catchError((Object _) {});
    for (final done in [..._served, ..._waiting]) {
      if (!done.isCompleted) done.complete(_state);
    }
    _served.clear();
    _waiting.clear();
    await _states.close();
  }
}
