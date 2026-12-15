import 'dart:async';
import 'dart:ui' show FramePhase, FrameTiming, PlatformDispatcher;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Opt-in timing output for the private dev test APKs. Compiled in only with
/// `--dart-define=ALKION_TIMING=true` in the dev flavor; otherwise every hook
/// below is a no-op and the compiler drops it.
const timingLogEnabled =
    bool.fromEnvironment('ALKION_TIMING') &&
    String.fromEnvironment('FLUTTER_APP_FLAVOR', defaultValue: 'dev') == 'dev';

/// The one prefix every timing line starts with, for `adb logcat | grep`.
const timingLogPrefix = 'alkion-timing';

/// Where timing lines go: `print`, which Android logs under the `flutter` tag.
typedef TimingSink = void Function(String line);

// ignore: avoid_print
void _print(String line) => print(line);

/// Milliseconds with one decimal from microseconds.
String _ms(int micros) => '${(micros / 1000).toStringAsFixed(1)}ms';

/// Time since [markTimingMain], called at the start of `main` right after the
/// release error surface is installed.
final _sinceMain = Stopwatch();
bool _openLogged = false, _shellLogged = false;
int? _openFinishedMicros;

/// Starts the clock the startup lines are measured from.
void markTimingMain() {
  if (!timingLogEnabled) return;
  _sinceMain.start();
}

/// The measured phases of the runtime open, in log order. `catalog` is the
/// open's wait for the bundled catalog: the first open's load starts at
/// process start and runs while the store opens, so it counts only what is
/// still left when the open asks. The load's own duration has its own line,
/// [startedCatalogLoadLine].
enum OpenPhase {
  store('store'),
  catalog('catalog'),
  catalogState('catalog-state');

  const OpenPhase(this.label);
  final String label;
}

/// Durations of the runtime open's phases. Whatever is not one of
/// [OpenPhase] counts as `rest`, so the phases add up to `total`.
final class OpenPhases {
  /// [nowMicros] is a monotonic clock in microseconds; [sink] receives the
  /// line from [finish].
  OpenPhases({int Function()? nowMicros, TimingSink? sink})
    : _now = nowMicros ?? _stopwatchClock(),
      _sink = sink ?? _print {
    _start = _now();
  }

  /// Phases for the first open of this process when timing is on; null
  /// otherwise, so every call site is `timing?.…`.
  static OpenPhases? startIfEnabled() =>
      timingLogEnabled && !_openLogged ? OpenPhases() : null;

  static int Function() _stopwatchClock() {
    final clock = Stopwatch()..start();
    return () => clock.elapsedMicroseconds;
  }

  final int Function() _now;
  final TimingSink _sink;
  late final int _start;
  int? _phaseStart;
  final _micros = <OpenPhase, int>{};

  /// Starts timing a phase.
  void begin() => _phaseStart = _now();

  /// Ends the phase started by [begin] and adds its time to [phase].
  void end(OpenPhase phase) {
    final started = _phaseStart;
    if (started == null) return;
    _micros[phase] = (_micros[phase] ?? 0) + _now() - started;
    _phaseStart = null;
  }

  /// Logs the phases once and returns the line.
  String finish() {
    final total = _now() - _start;
    final measured = _micros.values.fold(0, (a, b) => a + b);
    final line = [
      '$timingLogPrefix open total=${_ms(total)}',
      for (final phase in OpenPhase.values)
        '${phase.label}=${_ms(_micros[phase] ?? 0)}',
      'rest=${_ms(total - measured)}',
    ].join(' ');
    _openLogged = true;
    _openFinishedMicros = _sinceMain.isRunning
        ? _sinceMain.elapsedMicroseconds
        : null;
    _sink(line);
    return line;
  }
}

bool _startedCatalogTimed = false;

/// The line of the catalog load started in `main`: its own duration, from
/// its start to its end. The `open` line's `catalog` phase is only the part
/// of it the open still waited for.
String startedCatalogLoadLine(int micros) =>
    '$timingLogPrefix started-catalog-load duration=${_ms(micros)}';

/// [load] as a loader that logs [startedCatalogLoadLine] when the load ends,
/// whether it returns or throws. Its result, error and stack trace pass
/// through unchanged, and nothing of them is logged. [nowMicros] is a
/// monotonic clock in microseconds; [sink] receives the line.
Future<T> Function() timedStartedCatalogLoad<T>(
  Future<T> Function() load, {
  int Function()? nowMicros,
  TimingSink? sink,
}) => () async {
  final now = nowMicros ?? OpenPhases._stopwatchClock();
  final start = now();
  try {
    return await load();
  } finally {
    (sink ?? _print)(startedCatalogLoadLine(now() - start));
  }
};

/// [load] timed by [timedStartedCatalogLoad] for the first call of this
/// process when timing is on; [load] itself otherwise.
Future<T> Function() timeStartedCatalogLoadIfEnabled<T>(
  Future<T> Function() load,
) {
  if (!timingLogEnabled || _startedCatalogTimed) return load;
  _startedCatalogTimed = true;
  return timedStartedCatalogLoad(load);
}

/// The shell's first-frame line: time since `main` and since the runtime
/// open finished (null when that clock did not run).
String shellFirstFrameLine({
  required int sinceMainMicros,
  int? afterOpenMicros,
}) =>
    '$timingLogPrefix shell-first-frame since-main=${_ms(sinceMainMicros)}'
    '${afterOpenMicros == null ? '' : ' after-open=${_ms(afterOpenMicros)}'}';

/// Logs the end of the next frame once, after the shell is presented.
void logShellFirstFrame() {
  if (!timingLogEnabled || _shellLogged) return;
  _shellLogged = true;
  WidgetsBinding.instance.addPostFrameCallback((_) {
    final now = _sinceMain.elapsedMicroseconds;
    final opened = _openFinishedMicros;
    _print(
      shellFirstFrameLine(
        sinceMainMicros: now,
        afterOpenMicros: opened == null ? null : now - opened,
      ),
    );
  });
}

/// One second of frames: the count, the worst and 90th percentile build and
/// raster times, and the frames whose build or raster took over 8.3 ms
/// (a missed 120 Hz frame) or over 16.6 ms (a missed 60 Hz frame).
final class FrameWindow {
  FrameWindow._(this.buildMicros, this.rasterMicros);

  /// Summarises [frames]; empty when there are none.
  factory FrameWindow.of(Iterable<FrameTiming> frames) => FrameWindow._(
    [for (final f in frames) f.buildDuration.inMicroseconds],
    [for (final f in frames) f.rasterDuration.inMicroseconds],
  );

  final List<int> buildMicros, rasterMicros;

  int get count => buildMicros.length;
  int get buildWorst => _worst(buildMicros);
  int get rasterWorst => _worst(rasterMicros);
  int get buildP90 => percentile90(buildMicros);
  int get rasterP90 => percentile90(rasterMicros);
  int get over8 => _over(8300);
  int get over16 => _over(16600);

  int _over(int limit) => [
    for (var i = 0; i < count; i++)
      if (buildMicros[i] > limit || rasterMicros[i] > limit) i,
  ].length;

  static int _worst(List<int> values) =>
      values.fold(0, (a, b) => a > b ? a : b);

  /// The nearest-rank 90th percentile: the smallest value at least 90 % of
  /// [values] do not exceed. Zero for none.
  static int percentile90(List<int> values) {
    if (values.isEmpty) return 0;
    final sorted = [...values]..sort();
    return sorted[(sorted.length * 9 + 9) ~/ 10 - 1];
  }

  String get line =>
      '$timingLogPrefix frames n=$count'
      ' build-worst=${_ms(buildWorst)} build-p90=${_ms(buildP90)}'
      ' raster-worst=${_ms(rasterWorst)} raster-p90=${_ms(rasterP90)}'
      ' over-8.3ms=$over8 over-16.6ms=$over16';
}

/// Groups frames into one-second windows by vsync start. A window opens at
/// the first frame after the previous one closed, so a second with no frames
/// yields nothing.
final class FrameWindows {
  FrameWindows(this.onWindow, {this.window = const Duration(seconds: 1)});

  final void Function(FrameWindow window) onWindow;
  final Duration window;
  final _frames = <FrameTiming>[];
  int? _windowStart;

  void add(Iterable<FrameTiming> timings) {
    for (final timing in timings) {
      final vsync = timing.timestampInMicroseconds(FramePhase.vsyncStart);
      final start = _windowStart;
      if (start != null && vsync - start >= window.inMicroseconds) flush();
      _windowStart ??= vsync;
      _frames.add(timing);
    }
  }

  /// Reports the open window, if it has frames.
  void flush() {
    if (_frames.isNotEmpty) onWindow(FrameWindow.of(_frames));
    _frames.clear();
    _windowStart = null;
  }
}

/// One line per frame after a marked navigation (a tab change, a section
/// change, a pushed page, the workout route): the destination, the frame's
/// index since the mark, its build and raster time and the gap between its
/// vsync start and the previous frame's, so dropped frames and the frame
/// interval (8.3 ms at 120 Hz, 16.7 ms at 60 Hz) can be read off.
///
/// A frame belongs to the latest mark made before the frame began: a mark
/// remembers the number of the frame last begun ([currentFrame]) and takes
/// the frames numbered after it. The frames of [window] from the vsync
/// start of the first such frame are logged; a newer mark ends an older one.
final class NavigationFrames {
  NavigationFrames(
    this._sink, {
    int Function()? currentFrame,
    this.window = const Duration(milliseconds: 500),
  }) : _currentFrame =
           currentFrame ??
           (() => PlatformDispatcher.instance.frameData.frameNumber);

  final TimingSink _sink;
  final int Function() _currentFrame;
  final Duration window;
  final _marks = <_NavigationMark>[];
  int? _lastVsync;

  /// Starts logging the frames after this one under [destination].
  void mark(String destination) =>
      _marks.add(_NavigationMark(_currentFrame(), destination));

  /// Logs the frames of [timings] that belong to a mark.
  void add(Iterable<FrameTiming> timings) {
    for (final timing in timings) {
      final vsync = timing.timestampInMicroseconds(FramePhase.vsyncStart);
      final previous = _lastVsync;
      _lastVsync = vsync;
      final number = timing.frameNumber;
      // The latest mark made before this frame began; older marks are over.
      var owner = -1;
      for (var i = 0; i < _marks.length; i++) {
        if (_marks[i].after < number) owner = i;
      }
      if (owner < 0) continue;
      _marks.removeRange(0, owner);
      final mark = _marks.first;
      final first = mark.firstVsync ??= vsync;
      if (vsync - first >= window.inMicroseconds) {
        _marks.removeAt(0);
        continue;
      }
      _sink(
        navigationFrameLine(
          destination: mark.destination,
          index: mark.count++,
          buildMicros: timing.buildDuration.inMicroseconds,
          rasterMicros: timing.rasterDuration.inMicroseconds,
          vsyncGapMicros: previous == null ? null : vsync - previous,
        ),
      );
    }
  }
}

final class _NavigationMark {
  _NavigationMark(this.after, this.destination);

  /// The number of the frame last begun when the mark was made.
  final int after;
  final String destination;
  int? firstVsync;
  int count = 0;
}

/// The line of one frame after a navigation mark. The vsync gap is `-` for
/// the first frame the log sees.
String navigationFrameLine({
  required String destination,
  required int index,
  required int buildMicros,
  required int rasterMicros,
  int? vsyncGapMicros,
}) =>
    '$timingLogPrefix frame to=$destination i=$index'
    ' build=${_ms(buildMicros)} raster=${_ms(rasterMicros)}'
    ' vsync-gap=${vsyncGapMicros == null ? '-' : _ms(vsyncGapMicros)}';

/// The per-frame navigation log of the installed frame timing log.
NavigationFrames? _navigationFrames;

/// Marks a navigation to [destination] (a short fixed label, never user
/// data) when [enabled] (the timing flag by default): the frames of the next
/// half second are logged one line each. Call sites guard it with
/// `if (timingLogEnabled)`, so without the flag it is not compiled in.
void markTimingNavigation(
  String destination, {
  bool enabled = timingLogEnabled,
}) {
  if (!enabled) return;
  _navigationFrames?.mark(destination);
}

/// Registers the per-second frame summary and the per-frame navigation log
/// ([markTimingNavigation]) when [enabled] (the timing flag by default).
/// Returns whether a callback was registered. The last window is reported
/// [idle] after the last batch, because the engine sends nothing while no
/// frames are drawn. [currentFrame] gives the number of the frame last
/// begun, for tests.
bool installFrameTimingLog({
  bool enabled = timingLogEnabled,
  void Function(TimingsCallback callback)? register,
  TimingSink? sink,
  Duration idle = const Duration(seconds: 2),
  int Function()? currentFrame,
}) {
  if (!enabled) return false;
  final out = sink ?? _print;
  final windows = FrameWindows((window) => out(window.line));
  final navigation = _navigationFrames = NavigationFrames(
    out,
    currentFrame: currentFrame,
  );
  Timer? quiet;
  (register ?? SchedulerBinding.instance.addTimingsCallback)((timings) {
    navigation.add(timings);
    windows.add(timings);
    quiet?.cancel();
    quiet = Timer(idle, windows.flush);
  });
  return true;
}
