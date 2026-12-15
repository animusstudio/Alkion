import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../theme/motion.dart';

/// Builds one child of a [SwapFade] from its shown opacity, 0 to 1.
typedef SwapFadeBuilder =
    Widget Function(Widget child, Animation<double> shown);

/// Swaps [child] when its key changes, so that no two children are above
/// half opacity in any frame, however often the swap reverses.
///
/// The new child fades in over [duration] on [Motion.curve]; the old one
/// fades out over [reverseDuration] on the same curve flipped, from the
/// opacity it had when it was replaced. The new child is held at or below
/// one minus the opacity of the brightest leaving child, which an
/// uninterrupted swap never reaches, because the old child leaves faster
/// than the new one arrives. A child brought back while it is still leaving
/// keeps its state and rises again from where it is.
///
/// With zero durations (reduced motion) the swap takes one frame and runs
/// no ticker.
class SwapFade extends StatefulWidget {
  const SwapFade({
    super.key,
    required this.child,
    required this.duration,
    required this.reverseDuration,
    this.alignment = Alignment.center,
    this.builder = fade,
  });

  final Widget child;
  final Duration duration;
  final Duration reverseDuration;

  /// Where the children sit in the stack they share while they cross.
  final AlignmentGeometry alignment;
  final SwapFadeBuilder builder;

  /// The default [builder]: a plain fade.
  static Widget fade(Widget child, Animation<double> shown) =>
      FadeTransition(opacity: shown, child: child);

  @override
  State<SwapFade> createState() => _SwapFadeState();
}

class _Entry {
  _Entry(this.child, this.shown);

  Widget child;

  /// The shown opacity; set each frame, never animated on its own.
  final AnimationController shown;

  /// When the current phase started, on the ticker's clock.
  Duration start = Duration.zero;

  /// Entering: the curve position it started from. Leaving: unused.
  double from = 0;

  /// Leaving: the opacity it had when it was replaced.
  double leaveFrom = 0;
}

class _SwapFadeState extends State<SwapFade> with TickerProviderStateMixin {
  late final Ticker _ticker;
  late _Entry _current;
  final _leaving = <_Entry>[];
  Duration _now = Duration.zero;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick);
    _current = _entry(widget.child)..shown.value = 1;
  }

  _Entry _entry(Widget child) =>
      _Entry(child, AnimationController(vsync: this, value: 0));

  static bool _same(Widget a, Widget b) =>
      a.runtimeType == b.runtimeType && a.key == b.key;

  @override
  void didUpdateWidget(SwapFade oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = widget.child;
    if (_same(_current.child, next)) {
      _current.child = next;
      return;
    }
    final instant =
        widget.duration == Duration.zero ||
        widget.reverseDuration == Duration.zero;
    final old = _current;
    final back = _leaving.where((e) => _same(e.child, next)).firstOrNull;
    if (back != null) _leaving.remove(back);
    _current = (back ?? _entry(next))..child = next;
    if (instant) {
      _stop();
      for (final entry in [..._leaving, old]) {
        entry.shown.dispose();
      }
      _leaving.clear();
      _current.shown.value = 1;
      return;
    }
    if (!_ticker.isActive) {
      _now = Duration.zero;
      _ticker.start();
    }
    old
      ..leaveFrom = old.shown.value
      ..start = _now;
    _leaving.add(old);
    _current
      ..from = _inverse(_current.shown.value)
      ..start = _now;
  }

  /// The position on [Motion.curve] where it reaches [value].
  static double _inverse(double value) {
    var low = 0.0, high = 1.0;
    for (var i = 0; i < 24; i++) {
      final mid = (low + high) / 2;
      if (Motion.curve.transform(mid) < value) {
        low = mid;
      } else {
        high = mid;
      }
    }
    return high;
  }

  double _fraction(Duration elapsed, Duration length) => length == Duration.zero
      ? 1
      : (elapsed.inMicroseconds / length.inMicroseconds).clamp(0.0, 1.0);

  void _tick(Duration elapsed) {
    _now = elapsed;
    var brightest = 0.0;
    for (final entry in [..._leaving]) {
      final s = _fraction(elapsed - entry.start, widget.reverseDuration);
      if (s >= 1) {
        _leaving.remove(entry);
        entry.shown.dispose();
        setState(() {});
        continue;
      }
      final value = entry.leaveFrom * (1 - Motion.curve.transform(s));
      entry.shown.value = value;
      if (value > brightest) brightest = value;
    }
    final t =
        _current.from +
        (1 - _current.from) *
            _fraction(
              elapsed - _current.start,
              widget.duration * (1 - _current.from),
            );
    final rising = Motion.curve.transform(t.clamp(0.0, 1.0));
    _current.shown.value = rising < 1 - brightest ? rising : 1 - brightest;
    if (_leaving.isEmpty && t >= 1) _stop();
  }

  void _stop() {
    if (_ticker.isActive) _ticker.stop();
  }

  @override
  void dispose() {
    _ticker.dispose();
    for (final entry in [..._leaving, _current]) {
      entry.shown.dispose();
    }
    super.dispose();
  }

  Widget _build(_Entry entry) => KeyedSubtree(
    key: ObjectKey(entry),
    child: widget.builder(entry.child, entry.shown),
  );

  // Always a stack, so the current child keeps its place when the last
  // leaving one goes.
  @override
  Widget build(BuildContext context) {
    return Stack(
      alignment: widget.alignment,
      children: [for (final entry in _leaving) _build(entry), _build(_current)],
    );
  }
}
