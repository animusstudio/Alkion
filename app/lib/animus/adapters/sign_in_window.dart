// Flutter-free: dart:io, dart:convert, package:http and package:meta only.

final Stopwatch _processClock = Stopwatch()..start();

/// Process-relative monotonic time, shared by every sign-in window.
Duration animusMonotonicNow() => _processClock.elapsed;

/// One sign-in window, read by two clocks: the monotonic clock and Dart timers
/// pause while a device is suspended, so the wall clock is the second witness.
/// The earlier end wins.
final class AnimusSignInWindow {
  AnimusSignInWindow.start({
    required this.length,
    DateTime Function()? wallClock,
    Duration Function()? monotonicClock,
  }) : assert(length > Duration.zero),
       _wallClock = wallClock ?? DateTime.now,
       _monotonicClock = monotonicClock ?? animusMonotonicNow {
    _wall = _wallClock();
    _monotonic = _monotonicClock();
  }

  /// Matches the provider's 300 s ceremony age bound: a password plus a TOTP
  /// fetched from another app must fit, and a longer wait could never succeed.
  static const maxLength = Duration(seconds: 300);

  final Duration length;
  final DateTime Function() _wallClock;
  final Duration Function() _monotonicClock;
  late final DateTime _wall;
  late final Duration _monotonic;

  /// Set when a timer bound to this window fired, whatever the clocks say.
  bool timerFired = false;

  /// Time left by the earlier of the two clocks; zero or negative once over.
  Duration get left {
    final byMonotonic = length - (_monotonicClock() - _monotonic);
    final byWall = length - _wallClock().difference(_wall);
    return byMonotonic < byWall ? byMonotonic : byWall;
  }

  bool get elapsed => timerFired || left <= Duration.zero;

  /// The wall-clock time at which the window ends, for a countdown.
  DateTime get endsAt => _wallClock().add(left);
}
