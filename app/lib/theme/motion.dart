import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

/// Shared motion; live gesture settling and expansion use a restrained spring.
class Motion {
  static const fast = Duration(milliseconds: 120);
  static const base = Duration(milliseconds: 200);
  static const slow = Duration(milliseconds: 300);

  /// Rare first-use character material, followed by the normal base fade.
  static const entryIntro = Duration(milliseconds: 1200);

  /// Owner-requested exception for live rulers and exercise expansion only.
  static const springSettle = Duration(milliseconds: 500);
  static SpringDescription spring([Duration duration = springSettle]) =>
      SpringDescription.withDurationAndBounce(duration: duration, bounce: .2);

  static const curve = Cubic(0.23, 1, 0.32, 1);

  /// Exits: [curve] flipped, so a reversing animation leaves on the same
  /// ease-out it entered on and has no dead start. Use it as `reverseCurve`
  /// or `switchOutCurve`.
  static const exitCurve = FlippedCurve(curve);

  /// Large surfaces that travel, sheets and pushed pages only. It covers
  /// about 7 % of the travel in the first 120 Hz frame of [slow], where
  /// [curve] covers 12 %.
  static const surfaceCurve = Cubic(0.32, 0.72, 0, 1);

  /// One step of anything that changes what a cell shows: glyph fields, text
  /// decode, dot sweeps and counts. Four frames at 120 Hz, three at 90, two
  /// at 60. Every stepped effect takes one value per tick on this one clock.
  static const tick = Duration(microseconds: _tickMicros);
  static const _tickMicros = 33333;

  /// [tick] counting starts this far ahead, so a tick boundary never sits on
  /// a frame boundary, where time-stamp jitter would land a step a frame
  /// early or late.
  static const _tickBias = Duration(milliseconds: 4);

  /// The index of the tick that [elapsed] falls in, from 0.
  static int tickAt(Duration elapsed) =>
      (elapsed + _tickBias).inMicroseconds ~/ _tickMicros;

  /// [count] whole [tick]s.
  static Duration ticks(int count) => tick * count;

  /// How many whole [tick]s fit in [d].
  static int ticksIn(Duration d) => d.inMicroseconds ~/ _tickMicros;

  /// The progress curve of a stepped effect: even, because the step comes
  /// from [tickAt], not from easing.
  static const stepCurve = Curves.linear;

  /// The gap between neighbours that enter in sequence.
  static const stagger = Duration(milliseconds: 30);

  /// The extra duration each later row adds to a growing bar. The bars change
  /// size smoothly, so this is not a whole number of [tick]s.
  static const barStagger = Duration(milliseconds: 20);

  /// A load shorter than this shows no skeleton and plays no dissolve. About
  /// three [tick]s.
  static const grace = Duration(milliseconds: 100);

  /// A skeleton that was shown stays at least this long, six [tick]s, before
  /// its content replaces it, so it never flashes.
  static const skeletonMinimum = Duration(microseconds: 6 * _tickMicros);

  /// How a glyph reveal's front advances: [RevealFront.stepped] in whole
  /// cells once per [tick], or [RevealFront.smooth] at display rate. One
  /// constant, so the two can be compared on a phone.
  static const revealFront = RevealFront.stepped;

  /// How often the ambient canvas phase advances.
  static const ambientStep = Duration(milliseconds: 250);

  /// What moves every [Fold] and [FoldChevron]: the exercise-expansion
  /// spring, or [base] on [curve]. One constant, so the two can be compared
  /// on a phone.
  static const foldDriver = FoldDriver.spring;

  /// How far, in dp, the content of a tab or Progress section change starts
  /// from the side it came from and settles to rest over [fast]. Zero turns
  /// the settle off and leaves the plain cut and the moving marker, so the
  /// two can be compared on a phone.
  static const settleDistance = 12.0;

  /// The fade of the native character view when its state changes.
  static const bodyFadeCurve = Curves.easeOutCubic;

  /// Owner-requested canvas material: eight seconds per smooth half-cycle.
  static const ambientCycle = Duration(seconds: 16);
  static const ambientCurve = Curves.easeInOutSine;

  /// One pass of the glyph skeleton's loading band, 42 [tick]s. It runs only
  /// while a real load is pending.
  static const glyphSweep = Duration(milliseconds: 1400);

  /// The longest centre-out glyph wave, 15 [tick]s: a whole screen or a
  /// large figure. A smaller one is done sooner.
  static const reveal = Duration(milliseconds: 500);

  /// How the centre-out wave spends its [tick]s: it starts at once but keeps
  /// about half of its travel for the second half, so the front visibly
  /// crosses the whole figure or screen. [curve] is unchanged elsewhere.
  static const revealCurve = Cubic(0.3, 0.2, 0.5, 1);

  /// The longest top-down row sweep of a list, card or text, 9 [tick]s. A
  /// smaller one is done sooner.
  static const revealSweep = slow;

  /// The toast's show and hide timing: [base] each way, zero under reduced
  /// motion. It names no curve, so the SnackBar keeps its own.
  static AnimationStyle toast(BuildContext context) => _even(context);

  static AnimationStyle _even(BuildContext context) => AnimationStyle(
    duration: of(context, base),
    reverseDuration: of(context, base),
  );

  /// Sheet timing on [surfaceCurve], leaving on [exitCurve]. A compact sheet
  /// takes [base] in and [fast] out; a [tall] one, about half the screen or
  /// more, takes [slow] in and [base] out. Under reduced motion there is no
  /// animation at all.
  static AnimationStyle sheetStyle(BuildContext context, {bool tall = false}) {
    if (MediaQuery.disableAnimationsOf(context)) {
      return AnimationStyle.noAnimation;
    }
    return AnimationStyle(
      duration: tall ? slow : base,
      reverseDuration: tall ? base : fast,
      curve: surfaceCurve,
      reverseCurve: exitCurve,
    );
  }

  static ChipAnimationStyle chip(BuildContext context) {
    final transition = _even(context);
    return ChipAnimationStyle(
      selectAnimation: transition,
      enableAnimation: transition,
      avatarDrawerAnimation: transition,
      deleteDrawerAnimation: transition,
    );
  }

  /// Honors the platform reduced-motion setting.
  static Duration of(BuildContext context, Duration d) =>
      MediaQuery.of(context).disableAnimations ? Duration.zero : d;
}

/// A stepped integer count: 0→value on mount, from the number shown to the
/// new value on a change. The number changes once per [Motion.tick], nine
/// steps over [Motion.slow] eased by [Motion.curve], and never between
/// ticks. Renders via [builder] so the final formatted output is identical
/// to a static render.
///
/// Reduced motion, a muted [TickerMode] and an [EntranceCover] at mount show
/// the value at once; no ticker runs while it rests.
class CountUp extends StatefulWidget {
  const CountUp({super.key, required this.value, required this.builder});
  final int value;
  final Widget Function(int value) builder;

  /// The steps of one count.
  static final steps = Motion.ticksIn(Motion.slow);

  @override
  State<CountUp> createState() => _CountUpState();
}

class _CountUpState extends State<CountUp> with SingleTickerProviderStateMixin {
  late final AnimationController _c;
  int _from = 0;
  int _shown = 0;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(
      vsync: this,
      duration: Motion.ticks(CountUp.steps),
      value: 1,
    )..addListener(_step);
    _shown = EntranceCover.of(context) ? widget.value : 0;
    _from = _shown;
  }

  bool get _animates =>
      !MediaQuery.disableAnimationsOf(context) &&
      TickerMode.valuesOf(context).enabled;

  void _count() {
    _from = _shown;
    if (_from == widget.value) return;
    if (!_animates) {
      _settle();
      return;
    }
    _c.forward(from: 0);
  }

  void _settle() {
    _c.value = 1;
    _from = _shown = widget.value;
  }

  int _valueAt(double t) {
    final elapsed = Motion.ticks(CountUp.steps) * t;
    final step = math.min(Motion.tickAt(elapsed), CountUp.steps);
    final eased = Motion.curve.transform(step / CountUp.steps);
    return (_from + (widget.value - _from) * eased).round();
  }

  void _step() {
    final next = _c.isCompleted ? widget.value : _valueAt(_c.value);
    if (next != _shown) setState(() => _shown = next);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _count();
    } else if (!_animates && _c.isAnimating) {
      _settle();
    }
  }

  @override
  void didUpdateWidget(CountUp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value) _count();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(_shown);
}

/// Drives a one-shot 0→1 progress on mount (reduced-motion, or mounting
/// under an [EntranceCover], → instantly 1).
///
/// Mount-driven so it never re-plays when a parent stream rebuilds the subtree
/// (as long as the widget keeps its identity / key). [builder] receives the
/// curved progress `t`; at `t == 1` it must render identically to a static draw.
class MountProgress extends StatefulWidget {
  const MountProgress({
    super.key,
    required this.duration,
    required this.builder,
  });
  final Duration duration;
  final Widget Function(BuildContext context, double t) builder;

  @override
  State<MountProgress> createState() => _MountProgressState();
}

class _MountProgressState extends State<MountProgress>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: widget.duration,
  );
  late final CurvedAnimation _a = CurvedAnimation(
    parent: _c,
    curve: Motion.curve,
  );

  @override
  void initState() {
    super.initState();
    // Construct + start while the element is active: under reduced motion
    // build() never touches the late fields, so a lazy first touch in
    // dispose() would create the ticker on a deactivated element and throw.
    EntranceCover.of(context) ? _c.value = 1 : _c.forward();
  }

  @override
  void dispose() {
    _a.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.of(context).disableAnimations) {
      return widget.builder(context, 1.0);
    }
    return AnimatedBuilder(
      animation: _a,
      builder: (ctx, _) => widget.builder(ctx, _a.value),
    );
  }
}

/// One-shot fade + 12px rise on first mount, staggered by [index] (none
/// under an [EntranceCover]). Never
/// re-plays on rebuilds.
class StaggeredEntrance extends StatefulWidget {
  const StaggeredEntrance({
    super.key,
    required this.index,
    required this.child,
  });
  final int index;
  final Widget child;

  @override
  State<StaggeredEntrance> createState() => _StaggeredEntranceState();
}

class _StaggeredEntranceState extends State<StaggeredEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: Motion.base,
  );
  late final CurvedAnimation _a = CurvedAnimation(
    parent: _c,
    curve: Motion.curve,
  );

  @override
  void initState() {
    super.initState();
    // Construct the controller while the element is active (no-op stop):
    // under reduced motion build() never touches the late fields, so a lazy
    // first touch in dispose() would create the ticker on a deactivated
    // element and throw.
    _c.stop();
    if (EntranceCover.of(context)) {
      _c.value = 1;
      return;
    }
    Future.delayed(Motion.stagger * widget.index, () {
      if (mounted) _c.forward();
    });
  }

  @override
  void dispose() {
    _a.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.of(context).disableAnimations) return widget.child;
    return FadeTransition(
      opacity: _a,
      child: AnimatedBuilder(
        animation: _a,
        builder: (_, child) => Transform.translate(
          offset: Offset(0, 12 * (1 - _a.value)),
          child: child,
        ),
        child: widget.child,
      ),
    );
  }
}

/// One-shot fade + 12px rise on first mount (none under an
/// [EntranceCover]) — [StaggeredEntrance] without the
/// stagger. Use on newly added list rows (keyed by the row's stable id) so
/// inserts ease in; never re-plays on rebuilds while the key is stable.
class Reveal extends StatefulWidget {
  const Reveal({super.key, required this.child});
  final Widget child;

  @override
  State<Reveal> createState() => _RevealState();
}

class _RevealState extends State<Reveal> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: Motion.base,
  );
  late final CurvedAnimation _a = CurvedAnimation(
    parent: _c,
    curve: Motion.curve,
  );

  @override
  void initState() {
    super.initState();
    EntranceCover.of(context) ? _c.value = 1 : _c.forward();
  }

  @override
  void dispose() {
    _a.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.of(context).disableAnimations) return widget.child;
    return FadeTransition(
      opacity: _a,
      child: AnimatedBuilder(
        animation: _a,
        builder: (_, child) => Transform.translate(
          offset: Offset(0, 12 * (1 - _a.value)),
          child: child,
        ),
        child: widget.child,
      ),
    );
  }
}

/// Cross-fades [child] when [unitKey] changes (kg ↔ lb re-renders) and swaps
/// in place when only the content changes. Wrap high-visibility weight values.
///
/// The new value fades in over [Motion.fast] on [Motion.curve]; the old one
/// leaves over the same [Motion.fast], the shortest token, on
/// [Motion.exitCurve], so it starts fading on the first frame.
class UnitSwap extends StatelessWidget {
  const UnitSwap({super.key, required this.unitKey, required this.child});
  final Object unitKey;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: Motion.of(context, Motion.fast),
      switchInCurve: Motion.curve,
      switchOutCurve: Motion.exitCurve,
      // Passthrough keeps the parent's constraints: the default Stack loosens
      // them, so a card under Expanded shrank to its content.
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.center,
        fit: StackFit.passthrough,
        children: [...previous, ?current],
      ),
      child: KeyedSubtree(key: ValueKey(unitKey), child: child),
    );
  }
}

/// The two ways a glyph reveal's front can advance (see [Motion.revealFront]).
enum RevealFront {
  /// In whole glyph cells, once per [Motion.tick].
  stepped,

  /// At display rate, its edge a smooth circle or line through the cells.
  smooth,
}

/// Marks content that appears under an outer entrance, a glyph dissolve: an
/// entrance below it ([StaggeredEntrance], [Reveal], [MountProgress],
/// [CountUp], a dot sweep) that mounts while [covered] shows its final state
/// at once, so the outer entrance is the only one.
class EntranceCover extends InheritedWidget {
  const EntranceCover({super.key, required this.covered, required super.child});

  final bool covered;

  /// Whether an outer entrance covers [context] now. It reads without
  /// subscribing: an entrance decides once, as it mounts.
  static bool of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<EntranceCover>()?.covered ?? false;

  @override
  bool updateShouldNotify(EntranceCover oldWidget) => false;
}

/// The two motions a [Fold] can run on (see [Motion.foldDriver]).
enum FoldDriver {
  /// The exercise-expansion spring, [Motion.spring]. A retarget keeps the
  /// current velocity.
  spring,

  /// [Motion.base] on [Motion.curve]. A retarget starts a new curve from the
  /// current height.
  curve,
}

/// A fold's motion from [from] to [to], leaving with [velocity] in units per
/// second, on [driver]. It never passes [to]: a spring's overshoot is cut
/// off and the motion ends where it first reaches [to], as an expansion
/// does when its content is clipped. [unit] is one pixel in the
/// simulation's units, the precision of that end.
Simulation foldSimulation(
  FoldDriver driver,
  double from,
  double to,
  double velocity, {
  double unit = 1,
}) {
  final tolerance = Tolerance(distance: unit / 2, velocity: unit * 30);
  return _Bounded(
    switch (driver) {
      FoldDriver.spring => SpringSimulation(
        Motion.spring(),
        from,
        to,
        velocity,
        snapToEnd: true,
        tolerance: tolerance,
      ),
      FoldDriver.curve => _CurveSimulation(from, to, tolerance),
    },
    from: from,
    to: to,
    unit: unit,
  );
}

/// [inner] stopped at [to]: done from the moment it reaches it.
class _Bounded extends Simulation {
  _Bounded(
    this.inner, {
    required this.from,
    required this.to,
    required this.unit,
  }) : super(tolerance: inner.tolerance);

  final Simulation inner;
  final double from, to, unit;

  bool _reached(double time) {
    final x = inner.x(time);
    return from <= to ? x >= to - unit / 2 : x <= to + unit / 2;
  }

  @override
  double x(double time) => _reached(time) ? to : inner.x(time);

  @override
  double dx(double time) => _reached(time) ? 0 : inner.dx(time);

  @override
  bool isDone(double time) => _reached(time) || inner.isDone(time);
}

/// [Motion.base] on [Motion.curve] from [from] to [to].
class _CurveSimulation extends Simulation {
  _CurveSimulation(this.from, this.to, Tolerance tolerance)
    : super(tolerance: tolerance);

  final double from, to;
  static final _seconds =
      Motion.base.inMicroseconds / Duration.microsecondsPerSecond;

  @override
  double x(double time) =>
      from +
      (to - from) * Motion.curve.transform((time / _seconds).clamp(0, 1));

  @override
  double dx(double time) {
    if (time >= _seconds) return 0;
    const h = 1e-4;
    final a = (time - h).clamp(0.0, _seconds), b = time + h;
    return (x(b) - x(a)) / (b - a);
  }

  @override
  bool isDone(double time) => time >= _seconds;
}

/// The one in-place disclosure: [child] opens under whatever is above it and
/// closes back up, its height moving on [Motion.foldDriver].
///
/// The child stays mounted and clipped while the height moves; a collapse is
/// the expansion reversed, with the content still in it, and a reversal
/// mid-way continues from the current height (and, on the spring, the
/// current velocity). When the child's own height changes while open (a
/// skeleton replaced by content) the fold retargets from where it is. Nothing
/// under the fold animates on its own clock: the height is driven by the
/// render object, so a moving fold relays out but rebuilds nothing.
///
/// Once closed the child is dropped, unless [maintainState] keeps it mounted
/// offstage, where it neither paints nor takes pointers. While closing, it
/// takes no pointers and is left out of the semantics tree. Under reduced
/// motion, and while its [TickerMode] is disabled (a hidden section or page),
/// the fold reaches its final height in the frame it changes and runs no
/// ticker. Pair it with [FoldChevron].
class Fold extends StatefulWidget {
  const Fold({
    super.key,
    required this.open,
    required this.child,
    this.maintainState = false,
  });

  final bool open;

  /// What the fold shows. A closed fold may be given null, for content that
  /// cannot be built once it is hidden: it then keeps the last child it was
  /// given until it has closed.
  final Widget? child;
  final bool maintainState;

  @override
  State<Fold> createState() => _FoldState();
}

class _FoldState extends State<Fold> with SingleTickerProviderStateMixin {
  /// Whether [Fold.child] is mounted and shown: from the first frame of an
  /// expansion until a collapse has finished.
  late bool _shown = widget.open;

  /// The last child given, shown while a fold given null closes.
  Widget? _last;

  /// The ambient ticker mode, followed without rebuilding the fold.
  ValueListenable<TickerModeData>? _tickerMode;

  bool get _ticking => _tickerMode?.value.enabled ?? true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _followTickerMode();
  }

  @override
  void activate() {
    super.activate();
    _followTickerMode();
  }

  /// Not listened to while out of the tree; [activate] listens again.
  @override
  void deactivate() {
    _tickerMode?.removeListener(_tickerModeChanged);
    _tickerMode = null;
    super.deactivate();
  }

  @override
  void dispose() {
    _tickerMode?.removeListener(_tickerModeChanged);
    super.dispose();
  }

  void _followTickerMode() {
    final notifier = TickerMode.getValuesNotifier(context);
    if (identical(notifier, _tickerMode)) return;
    _tickerMode?.removeListener(_tickerModeChanged);
    // The build that follows passes the new mode on.
    _tickerMode = notifier..addListener(_tickerModeChanged);
  }

  void _tickerModeChanged() {
    final box = context.findRenderObject();
    if (box is RenderFold) box.ticking = _ticking;
  }

  @override
  void didUpdateWidget(Fold oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.open) _shown = true;
  }

  void _closed() {
    if (mounted && !widget.open && _shown) setState(() => _shown = false);
  }

  @override
  Widget build(BuildContext context) {
    final animate = !MediaQuery.disableAnimationsOf(context);
    if ((!animate || !_ticking) && !widget.open) _shown = false;
    final given = widget.child ?? _last;
    _last = _shown || widget.maintainState ? given : null;
    Widget? child;
    if (_shown || widget.maintainState) {
      child = ExcludeSemantics(
        excluding: !widget.open,
        child: IgnorePointer(
          ignoring: !widget.open,
          child: given ?? const SizedBox.shrink(),
        ),
      );
    }
    if (widget.maintainState) child = Offstage(offstage: !_shown, child: child);
    return _FoldBox(
      open: widget.open,
      animate: animate,
      ticking: _ticking,
      vsync: this,
      onClosed: _closed,
      child: child,
    );
  }
}

class _FoldBox extends SingleChildRenderObjectWidget {
  const _FoldBox({
    required this.open,
    required this.animate,
    required this.ticking,
    required this.vsync,
    required this.onClosed,
    super.child,
  });

  final bool open, animate, ticking;
  final TickerProvider vsync;
  final VoidCallback onClosed;

  @override
  RenderFold createRenderObject(BuildContext context) => RenderFold(
    open: open,
    animate: animate,
    ticking: ticking,
    vsync: vsync,
    onClosed: onClosed,
  );

  @override
  void updateRenderObject(BuildContext context, RenderFold renderObject) {
    renderObject
      ..open = open
      ..animate = animate
      ..ticking = ticking
      ..vsync = vsync
      ..onClosed = onClosed;
  }
}

/// The render object of a [Fold]. It lays its child out at the child's own
/// height and sizes itself to the fold's current height, clipping the rest.
///
/// The target height is known only during layout (the child's height when
/// open, zero when closed), so a new target is picked up there: the motion
/// restarts from the height and velocity at this frame's time stamp and a
/// ticker is started for the following frames. Layout never notifies a
/// listener, so nothing is marked dirty while this object lays out. Without
/// [animate], or while not [ticking], the height is the target, at once, and
/// no ticker runs.
///
/// A fold nested in an open, resting fold moves it too: while a fold inside
/// is moving, this one follows its child's height frame for frame instead of
/// chasing it on a motion of its own.
class RenderFold extends RenderProxyBox {
  RenderFold({
    required bool open,
    required bool animate,
    bool ticking = true,
    required TickerProvider vsync,
    this.onClosed,
  }) : _open = open,
       _animate = animate,
       _ticking = ticking,
       _vsync = vsync;

  /// Called when a collapse ends, before the frame it ends in builds, or
  /// after a frame in which the fold rests closed with a child.
  VoidCallback? onClosed;

  bool get open => _open;
  bool _open;
  set open(bool value) {
    if (value == _open) return;
    _open = value;
    markNeedsLayout();
  }

  bool get animate => _animate;
  bool _animate;
  set animate(bool value) {
    if (value == _animate) return;
    _animate = value;
    markNeedsLayout();
  }

  /// Whether the fold's ticker mode lets it animate: false while what holds
  /// it is hidden.
  bool get ticking => _ticking;
  bool _ticking;
  set ticking(bool value) {
    if (value == _ticking) return;
    _ticking = value;
    markNeedsLayout();
  }

  TickerProvider _vsync;
  set vsync(TickerProvider value) {
    if (identical(value, _vsync)) return;
    _vsync = value;
    final ticker = _ticker;
    if (ticker == null) return;
    final active = ticker.isActive;
    ticker.dispose();
    _ticker = value.createTicker(_tick);
    if (active) _ticker!.start();
  }

  Ticker? _ticker;

  /// The motion under way, started at [_start], towards [_to].
  Simulation? _simulation;
  Duration _start = Duration.zero;

  /// The height the fold is heading for, or rests at; null before the first
  /// layout.
  double? _to;

  bool _closedQueued = false;

  /// The nearest fold this one is inside, told when this one moves.
  RenderFold? _outer;

  /// Set by a fold inside while it moves during this object's layout.
  bool _innerMoved = false;

  /// Whether the last layout was of an open fold.
  bool _laidOutOpen = false;
  final _clip = LayerHandle<ClipRectLayer>();

  static Duration get _now => SchedulerBinding.instance.currentFrameTimeStamp;

  /// The height this fold lays out at [time], a frame time stamp, if nothing
  /// retargets it first; null while it rests. Read before layout, it says
  /// how far the fold will move in that frame.
  double? heightAt(Duration time) {
    final simulation = _simulation;
    final to = _to;
    if (simulation == null || to == null) return null;
    final t = _seconds(time);
    return simulation.isDone(t) ? to : math.max(0.0, simulation.x(t));
  }

  double _seconds(Duration now) =>
      (now - _start).inMicroseconds / Duration.microsecondsPerSecond;

  void _tick(Duration _) {
    markNeedsLayout();
    final simulation = _simulation;
    if (simulation == null || simulation.isDone(_seconds(_now))) {
      _ticker?.stop();
      // Before this frame builds, so a finished collapse drops its child in
      // the frame it reaches zero.
      if (!_open && _to == 0) onClosed?.call();
    }
  }

  void _stop() {
    _simulation = null;
    _ticker?.stop();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    var ancestor = parent;
    while (ancestor != null && ancestor is! RenderFold) {
      ancestor = ancestor.parent;
    }
    _outer = ancestor as RenderFold?;
    if (_simulation == null) return;
    // A motion cut short by a detach (a reparent mid-fold) resumes here.
    markNeedsLayout();
    final ticker = _ticker;
    if (ticker != null && !ticker.isActive) ticker.start();
  }

  @override
  void detach() {
    _ticker?.stop();
    _outer = null;
    super.detach();
  }

  @override
  void dispose() {
    _clip.layer = null;
    _ticker?.dispose();
    _ticker = null;
    super.dispose();
  }

  BoxConstraints get _childConstraints =>
      constraints.copyWith(minHeight: 0, maxHeight: double.infinity);

  @override
  void performLayout() {
    final child = this.child;
    var width = constraints.minWidth;
    var childHeight = 0.0;
    _innerMoved = false;
    if (child != null) {
      child.layout(_childConstraints, parentUsesSize: true);
      width = child.size.width;
      childHeight = child.size.height;
    }
    final target = _open ? childHeight : 0.0;
    final double height;
    final to = _to;
    final previous = hasSize ? size.height : null;
    final resting = _laidOutOpen && _simulation == null && to == previous;
    if (to == null ||
        !_animate ||
        !_ticking ||
        _innerMoved && _open && resting) {
      _stop();
      _to = target;
      height = target;
    } else {
      final now = _now;
      var current = to;
      var velocity = 0.0;
      final simulation = _simulation;
      if (simulation != null) {
        final t = _seconds(now);
        if (simulation.isDone(t)) {
          _stop();
        } else {
          current = math.max(0, simulation.x(t));
          velocity = simulation.dx(t);
        }
      }
      if (target != to) {
        _simulation = foldSimulation(
          Motion.foldDriver,
          current,
          target,
          velocity,
        );
        _start = now;
        _to = target;
        final ticker = _ticker ??= _vsync.createTicker(_tick);
        if (!ticker.isActive) ticker.start();
      }
      height = current;
    }
    size = constraints.constrain(Size(width, height));
    _laidOutOpen = _open;
    if (previous != null && (_simulation != null || size.height != previous)) {
      _outer?._innerMoved = true;
    }
    if (!_open && _simulation == null && child != null) _queueClosed();
  }

  void _queueClosed() {
    if (_closedQueued) return;
    _closedQueued = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _closedQueued = false;
      if (attached && !_open && _simulation == null) onClosed?.call();
    }, debugLabel: 'Fold.closed');
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final child = this.child;
    if (child == null) return constraints.constrain(Size.zero);
    final size = child.getDryLayout(
      constraints.copyWith(minHeight: 0, maxHeight: double.infinity),
    );
    return constraints.constrain(Size(size.width, _open ? size.height : 0));
  }

  @override
  double computeMinIntrinsicHeight(double width) =>
      _open ? super.computeMinIntrinsicHeight(width) : 0;

  @override
  double computeMaxIntrinsicHeight(double width) =>
      _open ? super.computeMaxIntrinsicHeight(width) : 0;

  bool get _clipped {
    final child = this.child;
    return child != null &&
        (size.height < child.size.height || size.width < child.size.width);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final child = this.child;
    if (child == null || size.isEmpty) {
      _clip.layer = null;
      return;
    }
    if (!_clipped) {
      _clip.layer = null;
      context.paintChild(child, offset);
      return;
    }
    _clip.layer = context.pushClipRect(
      needsCompositing,
      offset,
      Offset.zero & size,
      super.paint,
      oldLayer: _clip.layer,
    );
  }

  @override
  Rect? describeApproximatePaintClip(RenderObject child) =>
      _clipped ? Offset.zero & size : null;
}

/// A disclosure chevron that turns by [turns] as its [Fold] opens, on the
/// same driver and from the same frame, and turns back as it closes. Under
/// reduced motion, and while its [TickerMode] is disabled, it is at its
/// final angle at once, as its fold is at its final height.
class FoldChevron extends StatefulWidget {
  const FoldChevron({
    super.key,
    required this.open,
    required this.child,
    this.turns = .25,
  });

  final bool open;
  final Widget child;
  final double turns;

  @override
  State<FoldChevron> createState() => _FoldChevronState();
}

class _FoldChevronState extends State<FoldChevron>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController.unbounded(
      vsync: this,
      value: widget.open ? 1 : 0,
    );
  }

  /// The ambient ticker mode, followed without rebuilding the chevron.
  ValueListenable<TickerModeData>? _tickerMode;

  /// Whether the chevron must be at its final angle rather than turn.
  bool get _settles =>
      MediaQuery.disableAnimationsOf(context) ||
      !(_tickerMode?.value.enabled ?? true);

  void _settle() {
    _controller.stop();
    _controller.value = widget.open ? 1 : 0;
  }

  void _followTickerMode() {
    final notifier = TickerMode.getValuesNotifier(context);
    if (identical(notifier, _tickerMode)) return;
    _tickerMode?.removeListener(_tickerModeChanged);
    _tickerMode = notifier..addListener(_tickerModeChanged);
  }

  void _tickerModeChanged() {
    if (_settles) _settle();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _followTickerMode();
    if (_settles) _settle();
  }

  @override
  void activate() {
    super.activate();
    _followTickerMode();
    if (_settles) _settle();
  }

  /// Not listened to while out of the tree; [activate] listens again.
  @override
  void deactivate() {
    _tickerMode?.removeListener(_tickerModeChanged);
    _tickerMode = null;
    super.deactivate();
  }

  @override
  void didUpdateWidget(FoldChevron oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.open == widget.open) return;
    final target = widget.open ? 1.0 : 0.0;
    if (_settles) {
      _controller.stop();
      _controller.value = target;
      return;
    }
    _controller.animateWith(
      foldSimulation(
        Motion.foldDriver,
        _controller.value,
        target,
        _controller.velocity,
        unit: 1 / 100,
      ),
    );
  }

  @override
  void dispose() {
    _tickerMode?.removeListener(_tickerModeChanged);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RotationTransition(
    turns: _controller.drive(_Turn(widget.turns)),
    child: widget.child,
  );
}

/// The open fraction, its overshoot cut off, as a number of turns.
class _Turn extends Animatable<double> {
  const _Turn(this.turns);
  final double turns;

  @override
  double transform(double t) => t.clamp(0.0, 1.0) * turns;
}
