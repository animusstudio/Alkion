import 'dart:async';
import 'dart:io';

/// The period of the probe's timer, the stand-in for input dispatch.
const _period = Duration(milliseconds: 5);

/// How long this isolate's thread has run on a processor, or null where the
/// figure cannot be read (it comes from Linux `/proc/thread-self/schedstat`).
Duration? threadRunTime() => _readThread()?.run;

/// The thread this code runs on and its run time so far.
({String thread, Duration run})? _readThread() {
  if (!Platform.isLinux) return null;
  try {
    final thread = Link('/proc/thread-self').targetSync();
    final stat = File('/proc/thread-self/schedstat').readAsStringSync();
    final nanoseconds = int.parse(stat.split(' ').first);
    return (thread: thread, run: Duration(microseconds: nanoseconds ~/ 1000));
  } on Object {
    return null;
  }
}

/// Keeps this isolate busy, without yielding, for [work] of its thread's run
/// time: the same amount of work on a quiet or a loaded machine. Where run
/// time cannot be read it is wall-clock time. Ends after 10 s of wall-clock
/// time in any case.
void holdIsolate(Duration work) {
  final wall = Stopwatch()..start();
  final start = threadRunTime();
  while (wall.elapsed < const Duration(seconds: 10)) {
    final now = start == null ? null : threadRunTime();
    final done = now == null ? wall.elapsed : now - start!;
    if (done >= work) return;
  }
}

/// The longest stall a [StallProbe] saw.
final class Stall {
  const Stall({
    required this.held,
    required this.longest,
    required this.window,
    required this.byRunTime,
  });

  /// The stall the work caused: the most run time this isolate's thread used
  /// within one gap between timer ticks. Where run time cannot be read
  /// ([byRunTime] false) it is the longest gap itself.
  final Duration held;

  /// The longest gap between timer ticks in wall-clock time, machine noise
  /// included.
  final Duration longest;

  /// How long the probe ran.
  final Duration window;

  /// Whether [held] counts run time, not wall-clock time.
  final bool byRunTime;

  @override
  String toString() => byRunTime
      ? 'held the isolate ${held.inMilliseconds} ms within one timer gap '
            '(longest gap ${longest.inMilliseconds} ms in wall-clock time, '
            'over ${window.inMilliseconds} ms)'
      : 'longest timer gap ${longest.inMilliseconds} ms in wall-clock time '
            '(over ${window.inMilliseconds} ms; run time not readable here)';
}

/// A 5 ms periodic timer on this isolate that records, for each gap between
/// its ticks, the wall-clock time and the run time of the isolate's thread.
///
/// A gap is judged by the run time in it, not its wall-clock length. Time the
/// thread spends off the processor (other processes, a CPU quota, the
/// scheduler) comes from the machine, not from work on this isolate; a stall
/// the work causes keeps the thread running. Where run time cannot be read,
/// or the isolate moved to another thread within a gap, that gap counts in
/// full.
final class StallProbe {
  final _clock = Stopwatch();
  Timer? _timer;
  var _last = Duration.zero;
  ({String thread, Duration run})? _lastThread;
  var _byRunTime = true;
  var _held = Duration.zero;
  var _longest = Duration.zero;

  bool get started => _timer != null;

  void start() {
    _clock.start();
    _last = _clock.elapsed;
    _lastThread = _readThread();
    _byRunTime = _lastThread != null;
    _timer = Timer.periodic(_period, (_) => _tick());
  }

  void _tick() {
    final now = _clock.elapsed;
    final thread = _readThread();
    final gap = now - _last;
    final before = _lastThread;
    final held = before != null && thread?.thread == before.thread
        ? thread!.run - before.run
        : gap;
    if (thread == null) _byRunTime = false;
    if (gap > _longest) _longest = gap;
    if (held > _held) _held = held;
    _last = now;
    _lastThread = thread;
  }

  Stall stop() {
    _timer?.cancel();
    _tick();
    _clock.stop();
    return Stall(
      held: _held,
      longest: _longest,
      window: _clock.elapsed,
      byRunTime: _byRunTime,
    );
  }
}

/// The longest stall of this isolate while [work] runs, and its result.
Future<(Stall, T)> measureStall<T>(Future<T> Function() work) async {
  final probe = StallProbe()..start();
  final T result;
  final Stall stall;
  try {
    result = await work();
  } finally {
    stall = probe.stop();
  }
  return (stall, result);
}
