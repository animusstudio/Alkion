import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/typography.dart';
import '../util/number_input.dart';

/// Friction of the fling projection (the fraction of velocity left after one
/// second): lower stops sooner.
const double kFlingDrag = 0.08;

/// Release speeds up to this many dp/s count as a placement, not a fling:
/// the tape settles on the nearest value instead of travelling on. Faster
/// releases fling with only the excess speed, so a careful release never
/// jumps a value.
const double kFlingDeadZone = 300;

/// The longest glide after a fling.
const Duration kMaxGlide = Duration(milliseconds: 1200);

// The zoom into the fine step (only when a ruler has one). The in and out
// speeds differ so the mode does not flicker at the boundary.

/// A drag slower than this many dp/s, for [kZoomInDwell], zooms in.
const double kZoomInSpeed = 120;
const Duration kZoomInDwell = Duration(milliseconds: 200);

/// A finger held within [kHoldSlop] dp for this long zooms in.
const Duration kHoldDwell = Duration(milliseconds: 450);
const double kHoldSlop = 4;

/// A drag faster than this many dp/s zooms back out of a zoom the tape was
/// resting in. A zoom entered during the current touch holds until it lifts.
const double kZoomOutSpeed = 450;

/// The least on-screen distance between fine values, wide enough that
/// centred labels like "100.25" keep clear of each other.
const double kFineExtent = 74.8;

/// Time constant, in seconds, of the drag-speed smoothing.
const double _speedSmoothing = 0.06;

/// The value grid behind a [RulerPicker]: `base + i * step` for
/// `i in [0, count)`, anchored so [anchor] is always exactly on it. A value
/// off the plain step grid (101 kg on a 2.5 kg plate step, from history or
/// typing) therefore shows as itself instead of being rounded, and the tape
/// moves in steps from there.
class RulerScale {
  RulerScale({
    required double anchor,
    required double step,
    required double min,
    required double max,
  }) : step = step > 0 ? step : 1 {
    // A non-positive step would divide by zero;
    // fall back to 1 rather than render an error.
    final top = math.max(max, anchor);
    final lo = math.min(min, anchor);
    // Walk down from the anchor to the lowest grid value still >= lo.
    final below = ((anchor - lo) / this.step + 1e-9).floor();
    base = clampRound2(
      anchor - below * this.step,
      min: double.negativeInfinity,
    );
    count = ((top - base) / this.step + 1e-9).floor() + 1;
  }

  final double step;
  late final double base;
  late final int count;

  double get first => valueAt(0);
  double get last => valueAt(count - 1);

  double valueAt(int i) => clampRound2(
    base + i.clamp(0, count - 1) * step,
    min: double.negativeInfinity,
  );

  int indexOf(double v) => ((v - base) / step).round().clamp(0, count - 1);

  /// The grid value nearest [v], clamped to the ends of the tape.
  double snap(double v) => valueAt(indexOf(v));
}

/// A horizontal measuring-tape number picker: values sit in a row, a swipe
/// moves the tape (a fling moves many values), and on release it snaps so a
/// value sits under the centre marker. The centre value is the selected one —
/// large and neutral — and size and brightness follow the finger: between two
/// values the leaving one shrinks into a neighbour while the arriving one
/// grows, both half way at the crossing.
///
/// Values are in the caller's space (kg for weight); [format] renders them.
/// [onChanged] fires once per value that crosses the centre, never for a
/// value the parent handed in, so an external change (typed entry, undo)
/// re-centres the tape without echoing back. Tapping the centre value calls
/// [onTapValue] (typed entry).
///
/// With a [fineStep], a slow drag or a still finger zooms the tape into the
/// fine step around the centre value, and a fast drag zooms back out; a
/// release lands on the grid the zoom is heading for.
class RulerPicker extends StatefulWidget {
  const RulerPicker({
    super.key,
    required this.value,
    required this.step,
    required this.format,
    required this.onChanged,
    this.min = 0,
    required this.max,
    this.itemExtent = defaultItemExtent,
    this.fineStep,
    this.onTapValue,
    this.semanticLabel,
    this.unitLabel,
  });

  static const double defaultItemExtent = 61.2;

  static final Set<RulerPickerState> _mounted = {};

  /// Stops every ruler that is still gliding after a fling, exactly on the
  /// value it currently shows. Call before anything acts on the values (the
  /// log bar, switching the live set): otherwise the glide keeps writing
  /// into a set after the tap — one tick after logging it, in practice.
  static void settleAll() {
    for (final r in _mounted) {
      r.settle();
    }
  }

  final double value;

  /// The distance between neighbouring values on the tape.
  final double step;

  /// A finer step the tape zooms into on a slow drag or a hold, and rests
  /// on while the value is off the [step] grid. Its values are the marks
  /// between two steps. Null: no zoom, and whole marks only.
  final double? fineStep;
  final String Function(double) format;
  final ValueChanged<double> onChanged;
  final double min;

  /// Upper end of the tape; it grows to include [value] when that is higher.
  final double max;

  /// The on-screen distance between neighbouring values.
  final double itemExtent;
  final VoidCallback? onTapValue;
  final String? semanticLabel;

  /// Display unit below the centered value; excluded from the numeric formatter.
  final String? unitLabel;

  @override
  State<RulerPicker> createState() => RulerPickerState();
}

@visibleForTesting
class RulerPickerState extends State<RulerPicker>
    with TickerProviderStateMixin {
  /// The coarse grid: absolute multiples of [RulerPicker.step] when the
  /// picker can zoom, else anchored on the handed-in value.
  late RulerScale scale;

  /// The fine grid, when the picker can zoom: absolute multiples of the fine
  /// step, or anchored on a handed-in value that is off them.
  RulerScale? _fine;

  /// The last value this picker reported or was handed; a rebuild carrying
  /// it is not an external change.
  late double _current;

  /// The value under the centre marker, continuous while the tape moves.
  late double _pos;

  /// Drives the glide after a release (and the screen-reader nudges).
  late final AnimationController _glide;

  /// The grid a running glide lands on; it reports on that grid even if
  /// the zoom changes under it.
  RulerScale? _glideGrid;

  /// The zoom, 0 = coarse to 1 = fine.
  late final AnimationController _zoom;

  /// Where the zoom is heading: true once a slow drag or a hold asked for
  /// the fine step, or the tape rests on a value off the coarse grid.
  bool _wantFine = false;

  /// True once this touch zoomed in: the zoom then holds at any speed until
  /// the finger lifts. A zoom the tape was already resting in (a fractional
  /// value) is not locked, so a quick swipe still gets back to whole steps.
  bool _zoomLocked = false;

  /// True from the start of a horizontal drag until its end; cleared early
  /// when [settle] halts the tape under the finger.
  bool _dragging = false;

  // Drag speed, smoothed over the drag's own event timestamps.
  double? _speed;
  Duration? _lastStamp;
  double _unsampledPx = 0;
  Duration? _slowSince;

  // The hold detector: one periodic check per touch, which zooms in once
  // the finger has stayed within [kHoldSlop] of [_holdFrom] for [kHoldDwell].
  Timer? _holdTimer;
  int? _holdPointer;
  Offset _holdFrom = Offset.zero;
  int _stillTicks = 0;
  static const Duration _holdTick = Duration(milliseconds: 50);

  /// The direction the tape was last moved in by a drag or glide: +1 up,
  /// -1 down.
  int _glideDir = 0;

  final _labels = _LabelCache();
  final _paints = _TapePaints();
  final List<RulerLabel> _drawn = [];

  /// Where the last paint drew the unit; null without one.
  @visibleForTesting
  Rect? unitBounds;

  /// The value labels the last paint drew.
  @visibleForTesting
  List<RulerLabel> get drawnLabels => List.unmodifiable(_drawn);

  /// The labels the last paint drew within half a slot of the centre.
  @visibleForTesting
  List<String> get centreLabels => [
    for (final label in _drawn)
      if (label.distance < 0.5) label.text,
  ];

  /// Final scaled label bounds from the last paint, in ruler coordinates.
  @visibleForTesting
  List<Rect> get labelBounds => [for (final label in _drawn) label.bounds];

  static const double _height = 68;

  /// The value under the centre marker.
  @visibleForTesting
  double get position => _pos;

  /// The zoom, 0 = coarse to 1 = fine.
  @visibleForTesting
  double get zoom => _zoom.value;

  /// The fine step, when it is usable: positive and finer than the step.
  double? get _fineStep {
    final f = widget.fineStep;
    return f != null && f > 0 && f < scale.step ? f : null;
  }

  double get _fineExtent => math.max(widget.itemExtent, kFineExtent);

  double get _pxPerValue {
    final coarse = widget.itemExtent / scale.step;
    final fine = _fine;
    if (fine == null) return coarse;
    return coarse + (_fineExtent / fine.step - coarse) * _zoom.value;
  }

  /// The grid of the current mode: the one the zoom is heading for, so a
  /// fast drag from a zoomed rest steps on whole values from its first
  /// move rather than once the 120 ms zoom-out is half done.
  RulerScale get _modeGrid => _wantFine ? _fine! : scale;

  /// The grid values are reported on: a glide's own, else the mode's.
  RulerScale get _reportGrid => _glideGrid ?? _modeGrid;

  @override
  void initState() {
    super.initState();
    _glide = AnimationController.unbounded(vsync: this)
      ..addListener(_onGlideTick)
      ..addStatusListener((s) {
        if (s == AnimationStatus.completed) _onRest();
      });
    _adopt(widget.value);
    _zoom = AnimationController(vsync: this, value: _wantFine ? 1 : 0)
      ..addListener(_onZoomTick);
    PaintingBinding.instance.systemFonts.addListener(_onFontsChanged);
    RulerPicker._mounted.add(this);
  }

  /// Takes [v] as the value under the centre, with grids fitted around it
  /// and the zoom it rests at (set by the caller).
  void _adopt(double v) {
    _current = v;
    _pos = v;
    final fineStep = widget.fineStep;
    final step = widget.step > 0 ? widget.step : 1.0;
    final zooms = fineStep != null && fineStep > 0 && fineStep < step;
    // A zooming tape keeps its coarse grid on whole steps (an off-grid value
    // rests on the fine grid instead); a plain one anchors on the value.
    scale = _scaleFor(zooms ? _roundTo(v, step) : v);
    _fine = zooms ? _fineFor(v, fineStep) : null;
    _wantFine = zooms && !_onGrid(v, step);
    _pos = _restPos(v);
  }

  RulerScale _scaleFor(double anchor) => RulerScale(
    anchor: anchor,
    step: widget.step,
    min: widget.min,
    max: widget.max,
  );

  RulerScale _fineFor(double v, double fineStep) => RulerScale(
    anchor: _onGrid(v, fineStep) ? _roundTo(v, fineStep) : v,
    step: fineStep,
    min: widget.min,
    max: widget.max,
  );

  static double _roundTo(double v, double step) =>
      clampRound2((v / step).round() * step, min: double.negativeInfinity);

  /// Whether [a] and [b] read the same on screen: a converted 220.46 lb is
  /// "220", but 4.99 kg is not "5".
  bool _showsAs(double a, double b) =>
      (a - b).abs() < 1e-9 || widget.format(a) == widget.format(b);

  /// Whether [v] is on the absolute grid of [step] as far as the display
  /// can tell.
  bool _onGrid(double v, double step) => _showsAs(_roundTo(v, step), v);

  /// Whether [v] is the value the picker already holds (the parent echoing
  /// it back, possibly through a unit round trip).
  bool _same(double v) => _showsAs(v, _current);

  /// The zoom a tape resting on [v] shows: fine when [v] is off the coarse
  /// grid, so the centre always sits on a labelled value.
  bool _restsFine(double v) => _fine != null && !_onGrid(v, scale.step);

  /// Where the tape rests for [v]: on the grid value that reads as [v] (so
  /// 220.46 lb centres the "220" mark exactly), else on [v] itself.
  double _restPos(double v) {
    final grid = _restsFine(v) ? _fine! : scale;
    final snapped = grid.snap(v);
    return _showsAs(snapped, v) ? snapped : v;
  }

  /// Halts a glide and any zoom on the value last reported; see
  /// [RulerPicker.settleAll]. Synchronous. Reports nothing, except the value
  /// a finger still holds on a zoomed tape, which may not be reported yet.
  void settle() {
    if (!mounted) return;
    _cancelHold();
    if (_dragging && _wantFine && !_zoom.isAnimating) {
      _reportRest(_modeGrid.snap(_pos));
    }
    _restOnCurrent();
  }

  /// Stops the tape, jumping to the last reported value at its rest zoom.
  void _restOnCurrent() {
    _stopGlide();
    _dragging = false;
    _refitFine(_current);
    _wantFine = _restsFine(_current);
    _zoom
      ..stop()
      ..value = _wantFine ? 1 : 0;
    setState(() => _pos = _restPos(_current));
  }

  /// Once the tape rests on [v] on the plain fine grid, drops any anchor a
  /// handed-in off-grid value gave the fine grid.
  void _refitFine(double v) {
    final fineStep = _fineStep;
    if (fineStep != null && _onGrid(v, fineStep)) _fine = _fineFor(v, fineStep);
  }

  @override
  void didUpdateWidget(RulerPicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    final stepChanged =
        widget.step != oldWidget.step || widget.fineStep != oldWidget.fineStep;
    if (!stepChanged && _same(widget.value)) return;
    _stopGlide();
    _dragging = false;
    _cancelHold();
    _adopt(widget.value);
    _zoomTo(_wantFine);
  }

  @override
  void dispose() {
    RulerPicker._mounted.remove(this);
    PaintingBinding.instance.systemFonts.removeListener(_onFontsChanged);
    _cancelHold();
    _glide.dispose();
    _zoom.dispose();
    _labels.dispose();
    super.dispose();
  }

  void _onFontsChanged() {
    // Cached labels were laid out with the fonts available then; a font that
    // finished loading since must re-measure them.
    _labels.clear();
    if (mounted) setState(() {});
  }

  /// Reports the grid value under the centre when it differs from the last
  /// one reported — and every value in between, in order, when one frame
  /// carried the tape past several. [dir] is the way the tape is moving
  /// (+1 up, -1 down, 0 unknown): a value behind it, which only a switch to
  /// the other zoom's grid can put under the centre, is not reported until
  /// the tape rests on it ([_reportRest]).
  void _reportCentre(int dir) {
    final grid = _reportGrid;
    // Spring overshoot is visual only. It cannot cross a value beyond the
    // release target or emit reverse values as the spring settles.
    final targetPosition = _glideGrid == null
        ? _pos
        : _pos.clamp(
            math.min(_glideFrom, _glideTarget),
            math.max(_glideFrom, _glideTarget),
          );
    final to = grid.indexOf(targetPosition.toDouble());
    final target = grid.valueAt(to);
    if (_showsAs(target, _current)) return;
    final up = target > _current;
    if (dir != 0 && up != dir > 0) return;
    // Start at the first grid value past the last reported one; that one may
    // sit off this grid (a value from the other zoom, or the parent's).
    bool behind(double v) =>
        (up ? v <= _current : v >= _current) || _showsAs(v, _current);
    var i = grid.indexOf(_current);
    while (i != to && behind(grid.valueAt(i))) {
      i += up ? 1 : -1;
    }
    HapticFeedback.selectionClick();
    for (; ; i += up ? 1 : -1) {
      _current = grid.valueAt(i);
      widget.onChanged(_current);
      if (i == to) break;
    }
  }

  /// Reports [v], the value the tape rests on, when it is not the one last
  /// reported: a zoom may have put a value behind the way the tape moved
  /// under the centre, which [_reportCentre] leaves out while it moves. The
  /// value shown at rest is always the value the parent holds.
  void _reportRest(double v) {
    if (_showsAs(v, _current)) return;
    HapticFeedback.selectionClick();
    setState(() => _current = v);
    widget.onChanged(v);
  }

  void _moveTo(double p, {int? dir}) {
    final grid = _reportGrid;
    final next = p.clamp(grid.first, grid.last);
    final moved = dir ?? (next - _pos).sign.toInt();
    setState(() => _pos = next);
    _reportCentre(moved);
  }

  double _glideFrom = 0, _glideTarget = 0;

  void _onGlideTick() {
    // Let the spring breathe inside the final mark, without visually crossing
    // the midpoint to an uncommitted value after a long fling.
    final overshoot = (_glideGrid ?? _modeGrid).step * .25;
    _moveTo(
      _glide.value
          .clamp(
            math.min(_glideFrom, _glideTarget) - overshoot,
            math.max(_glideFrom, _glideTarget) + overshoot,
          )
          .toDouble(),
      dir: _glideDir,
    );
  }

  void _onZoomTick() => setState(() {});

  void _stopGlide() {
    _glide.stop();
    _glideGrid = null;
  }

  /// The tape came to rest: settle the zoom by the value it rests on.
  void _onRest() {
    final grid = _reportGrid;
    _glideGrid = null;
    _reportRest(grid.snap(_pos));
    _refitFine(_pos);
    _zoomTo(_restsFine(_pos));
  }

  /// Animates the zoom towards fine or coarse.
  void _zoomTo(bool fine) {
    _wantFine = fine && _fine != null;
    final target = _wantFine ? 1.0 : 0.0;
    if (_zoom.value == target) {
      _zoom.stop();
      return;
    }
    final duration = Motion.of(context, Motion.fast);
    if (duration == Duration.zero) {
      _zoom.value = target;
    } else {
      _zoom.animateTo(target, duration: duration, curve: Motion.curve);
    }
  }

  /// A mode change the finger asked for, marked with a light haptic.
  void _switchZoom(bool fine) {
    if (_fine == null || fine == _wantFine) return;
    HapticFeedback.lightImpact();
    _slowSince = null;
    if (fine) _zoomLocked = true;
    _zoomTo(fine);
  }

  /// Moves the tape to [target] on [grid], spring-settling from the release speed
  /// [pxPerSecond] (positive = up the tape) when it is a fling.
  void _glideTo(double target, RulerScale grid, {double pxPerSecond = 0}) {
    _stopGlide();
    final distancePx = (target - _pos) * _pxPerValue;
    var duration = Motion.of(context, Motion.base);
    if (duration == Duration.zero || distancePx.abs() < 0.01) {
      _glideFrom = _pos;
      _glideTarget = target;
      _glideGrid = grid;
      _moveTo(target);
      _onRest();
      return;
    }
    final sameWay = distancePx.sign == pxPerSecond.sign;
    if (sameWay && pxPerSecond.abs() > kFlingDeadZone) {
      // Keep the established travel/speed timing and glide cap; the spring
      // receives the actual release velocity for a continuous hand-off.
      final ms = 3000 * distancePx.abs() / pxPerSecond.abs();
      duration = Duration(
        milliseconds: ms
            .clamp(
              duration.inMilliseconds.toDouble(),
              kMaxGlide.inMilliseconds.toDouble(),
            )
            .round(),
      );
    }
    _glideGrid = grid;
    _glideFrom = _pos;
    _glideTarget = target;
    _glideDir = distancePx.sign.toInt();
    _glide.value = _pos;
    _glide.animateWith(
      SpringSimulation(
        Motion.spring(duration),
        _pos,
        target,
        sameWay ? pxPerSecond / _pxPerValue : 0,
        snapToEnd: true,
      ),
    );
  }

  /// Snaps to the current mode's grid, flinging on at [pxPerSecond].
  void _release({double pxPerSecond = 0}) {
    final grid = _modeGrid;
    var projectedPx = 0.0;
    if (pxPerSecond.abs() > kFlingDeadZone) {
      final excess = pxPerSecond.sign * (pxPerSecond.abs() - kFlingDeadZone);
      projectedPx = FrictionSimulation(kFlingDrag, 0, excess).finalX;
    }
    _glideTo(
      grid.snap(_pos + projectedPx / _pxPerValue),
      grid,
      pxPerSecond: pxPerSecond,
    );
  }

  void _onPointerDown(PointerDownEvent e) {
    _zoomLocked = false;
    // A finger on the tape stops a glide on the value last reported, as
    // settleAll does: a tap that opens typed entry must not snap onward.
    if (_glide.isAnimating) _restOnCurrent();
    if (_fine == null || _holdPointer != null) return;
    _holdPointer = e.pointer;
    _holdFrom = e.position;
    _stillTicks = 0;
    _holdTimer?.cancel();
    _holdTimer = Timer.periodic(_holdTick, _onHoldTick);
  }

  void _onPointerMove(PointerMoveEvent e) {
    if (e.pointer != _holdPointer) return;
    final moved = e.position - _holdFrom;
    if (moved.distance < kHoldSlop) return;
    if (!_dragging && moved.dy.abs() > moved.dx.abs()) {
      // Mostly vertical before any drag: a page scroll, not the tape's.
      _cancelHold();
      return;
    }
    _holdFrom = e.position;
    _stillTicks = 0;
  }

  void _onHoldTick(Timer t) {
    if (++_stillTicks * _holdTick.inMilliseconds < kHoldDwell.inMilliseconds) {
      return;
    }
    _stillTicks = 0;
    _switchZoom(true);
  }

  void _onPointerUp(PointerEvent e) {
    if (e.pointer == _holdPointer) _cancelHold();
    // A touch that never became a drag (a tap, a hold, or a vertical scroll
    // that won the gesture) still leaves the tape on a value.
    if (_dragging || _glide.isAnimating) return;
    final grid = _modeGrid;
    if ((grid.snap(_pos) - _pos).abs() * _pxPerValue < 0.5) {
      // Already on a value: only the zoom may need to settle, after a hold.
      _onRest();
    } else {
      _release();
    }
  }

  void _cancelHold() {
    _holdTimer?.cancel();
    _holdTimer = null;
    _holdPointer = null;
  }

  void _onDragStart(DragStartDetails d) {
    _stopGlide();
    _dragging = true;
    _speed = null;
    _lastStamp = d.sourceTimeStamp;
    _unsampledPx = 0;
    _slowSince = null;
  }

  void _onDragUpdate(DragUpdateDetails d) {
    if (!_dragging) return;
    final dx = d.primaryDelta!;
    // A leftward swipe moves up the tape.
    _moveTo(_pos - dx / _pxPerValue);
    _trackSpeed(dx, d.sourceTimeStamp);
  }

  /// Smooths the drag speed over the events' own timestamps (an exponential
  /// average with a [_speedSmoothing] time constant) and zooms on it: in
  /// after [kZoomInDwell] below [kZoomInSpeed], out above [kZoomOutSpeed].
  void _trackSpeed(double dx, Duration? stamp) {
    if (_fine == null || stamp == null) return;
    _unsampledPx += dx.abs();
    final last = _lastStamp;
    if (last == null || stamp <= last) {
      _lastStamp ??= stamp;
      return; // no time has passed: fold this move into the next sample
    }
    final dt = (stamp - last).inMicroseconds / 1e6;
    final sample = _unsampledPx / dt;
    _unsampledPx = 0;
    _lastStamp = stamp;
    final prev = _speed;
    final speed = _speed = prev == null
        ? sample
        : prev + (sample - prev) * (1 - math.exp(-dt / _speedSmoothing));
    if (_wantFine) {
      if (!_zoomLocked && speed > kZoomOutSpeed) _switchZoom(false);
    } else if (speed < kZoomInSpeed) {
      final since = _slowSince ??= stamp;
      if (stamp - since >= kZoomInDwell) _switchZoom(true);
    } else {
      _slowSince = null;
    }
  }

  void _onDragEnd(DragEndDetails d) {
    if (!_dragging) return;
    _dragging = false;
    _release(pxPerSecond: -(d.primaryVelocity ?? 0));
  }

  void _onDragCancel() {
    if (!_dragging) {
      // Another gesture (a page scroll) won the touch: no hold zoom for it.
      _cancelHold();
      return;
    }
    _dragging = false;
    _release();
  }

  void _nudge(int delta) {
    final grid = _modeGrid;
    _glideTo(grid.valueAt(grid.indexOf(_current) + delta), grid);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final extent = widget.itemExtent;
    _labels.configure(
      text: tokens.text,
      scaler: MediaQuery.textScalerOf(context),
    );
    // Use the font's laid-out metrics: scaled line boxes round independently
    // from fontSize * height, which otherwise clips the top at large text.
    final labelHeight = _labels.get(widget.format(_current), opacity: 1).height;
    final unitHeight = widget.unitLabel == null
        ? 0.0
        : _labels.get(widget.unitLabel!, opacity: _neighbourOpacity).height *
                  _unitSize +
              4;
    final height = math.max(
      _height,
      labelHeight + unitHeight + _majorTick + 12,
    );
    final grid = _modeGrid;
    final i = grid.indexOf(_current);

    // Clipped to the ruler's own box: the painter draws a step past each
    // side so edge values slide in, and the ShaderMask's fade only covers
    // its own bounds.
    final tape = ClipRect(
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _TapePainter(
            position: _pos,
            coarse: scale,
            fine: _fine,
            zoom: _zoom.value,
            pxPerValue: _pxPerValue,
            extent: extent,
            fineExtent: _fineExtent,
            format: widget.format,
            line: tokens.lineStrong,
            labels: _labels,
            paints: _paints,
            drawn: _drawn,
            onUnit: (bounds) => unitBounds = bounds,
            unitLabel: widget.unitLabel,
          ),
        ),
      ),
    );

    return Semantics(
      slider: true,
      label: widget.semanticLabel,
      value: widget.format(_current),
      increasedValue: widget.format(grid.valueAt(i + 1)),
      decreasedValue: widget.format(grid.valueAt(i - 1)),
      onIncrease: () => _nudge(1),
      onDecrease: () => _nudge(-1),
      onTap: widget.onTapValue,
      child: ExcludeSemantics(
        child: Listener(
          onPointerDown: _onPointerDown,
          onPointerMove: _onPointerMove,
          onPointerUp: _onPointerUp,
          onPointerCancel: _onPointerUp,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            // Like a scroll view, the tape starts moving once the finger
            // has travelled the touch slop, not from touch-down.
            dragStartBehavior: DragStartBehavior.start,
            onHorizontalDragStart: _onDragStart,
            onHorizontalDragUpdate: _onDragUpdate,
            onHorizontalDragEnd: _onDragEnd,
            onHorizontalDragCancel: _onDragCancel,
            // No frame of its own: the values sit on the host surface over
            // one ruled edge, so the tape reads as part of the card it lives
            // in.
            child: SizedBox(
              height: height,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  // Fade the tape out at both ends.
                  SizedBox.expand(
                    child: ShaderMask(
                      blendMode: BlendMode.dstIn,
                      // Fully clear for the outer 6% so the ruled edge
                      // dissolves before it meets the host card's border.
                      shaderCallback: (rect) => const LinearGradient(
                        colors: [
                          Colors.transparent,
                          Colors.transparent,
                          Colors.black,
                          Colors.black,
                          Colors.transparent,
                          Colors.transparent,
                        ],
                        stops: [0, 0.06, 0.3, 0.7, 0.94, 1],
                      ).createShader(rect),
                      child: tape,
                    ),
                  ),
                  // Fixed centre marker, rising from the ruled edge under the
                  // selected value.
                  Positioned(
                    bottom: 0,
                    child: IgnorePointer(
                      child: Container(
                        width: 2,
                        height: 20,
                        decoration: BoxDecoration(
                          color: tokens.accentText,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                  ),
                  // A tap on the centre value opens typed entry; translucent
                  // so a drag starting there still reaches the tape.
                  GestureDetector(
                    key: const Key('ruler-centre'),
                    behavior: HitTestBehavior.translucent,
                    onTap: widget.onTapValue,
                    child: SizedBox(
                      width: math.max(48, extent),
                      height: height,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

const double _majorTick = 14;
const double _halfTick = 8;
const double _minorTick = 5;

/// The length of every mark between two steps once the tape is zoomed.
const double _fineTick = 9;

/// The most marks between two steps that still read as marks, not as a tone,
/// while the tape is zoomed out.
const int _maxMarks = 10;

/// Sizes relative to the selected value's 32 dp, which labels are laid out
/// at and scaled down from.
const double _neighbourSize = 13 / 32;
const double _unitSize = 12 / 32;

const double _neighbourOpacity = 0.7;

/// The clear space two values keep. Below it the lesser one fades, and it is
/// gone at [_labelGone], before they could touch. Only then, while it goes on
/// to [_labelOut], does it leave its own place to the value behind it.
const double _labelGap = 8;
const double _labelGone = 2;
const double _labelOut = -6;

/// How free a label with [room] left beside another one is: 1 in full, one
/// half when it is gone, 0 when it has also left its place.
double _freeAt(double room) => room >= _labelGone
    ? math.min(1, (1 + (room - _labelGone) / (_labelGap - _labelGone)) / 2)
    : math.max(0, (room - _labelOut) / (_labelGone - _labelOut) / 2);

// How the labels of the coarse grid hand over to those of the fine one, in
// parts of the zoom. In turn, so no two of them are ever seen on each other:
// the coarse labels take the look they have on the fine grid, then those in
// the way of a fine label leave, then the fine labels come in.
double _toFineLook(double zoom) => (zoom / 0.4).clamp(0, 1);
double _makeWay(double zoom) => ((zoom - 0.4) / 0.2).clamp(0, 1);
double _fineLabelsIn(double zoom) => ((zoom - 0.6) / 0.4).clamp(0, 1);

/// A value label as it was drawn: its scaled bounds in ruler coordinates, its
/// opacity before the fade at the tape's ends, and its distance from the
/// centre in steps of the grid on show.
@visibleForTesting
typedef RulerLabel = ({
  String text,
  Rect bounds,
  double opacity,
  double distance,
});

/// The tape's strokes, kept across frames; the painter sets their colours.
class _TapePaints {
  final baseline = Paint()..strokeWidth = 1;
  final major = Paint()..strokeWidth = 1;
  final minor = Paint()..strokeWidth = 1;
}

/// Laid-out value labels, keyed by text and a quantised opacity, so the tape
/// does not re-shape text on every frame: a size is drawn by scaling the
/// canvas, and a label takes at most [_alphaSteps] layouts. The least
/// recently used labels make way once it is full.
class _LabelCache {
  final Map<(String, int), TextPainter> _painters = {};
  Color? _text;
  TextScaler? _scaler;

  /// Bumped whenever the cache is emptied, so a painter knows to repaint.
  int generation = 0;

  static const int _alphaSteps = 20;
  static const int _limit = 400;

  void configure({required Color text, required TextScaler scaler}) {
    if (text == _text && scaler == _scaler) return;
    clear();
    _text = text;
    _scaler = scaler;
  }

  /// [opacity] in the cache's steps: 0 is not worth drawing.
  static double quantised(double opacity) =>
      (opacity.clamp(0.0, 1.0) * _alphaSteps).round() / _alphaSteps;

  TextPainter get(String label, {required double opacity}) {
    final a = (opacity.clamp(0.0, 1.0) * _alphaSteps).round();
    final key = (label, a);
    final hit = _painters.remove(key);
    if (hit != null) return _painters[key] = hit; // now the most recent
    if (_painters.length >= _limit) {
      _painters.remove(_painters.keys.first)!.dispose();
    }
    return _painters[key] = TextPainter(
      text: TextSpan(
        text: label,
        style: WorkoutType.mono(
          size: 32,
          weight: FontWeight.w400,
          color: _text!.withValues(alpha: a / _alphaSteps),
        ).copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
      ),
      textDirection: TextDirection.ltr,
      textScaler: _scaler ?? TextScaler.noScaling,
      maxLines: 1,
    )..layout();
  }

  /// The laid-out width of [label], from the opacity it rests at.
  double widthOf(String label) => get(label, opacity: _neighbourOpacity).width;

  void clear() {
    for (final p in _painters.values) {
      p.dispose();
    }
    _painters.clear();
    generation++;
  }

  void dispose() => clear();
}

/// How a label looks at its distance from the centre, on one grid: [focus] is
/// 1 under the marker and 0 a step away, [size] a part of the full size.
typedef _Look = ({double distance, double focus, double size});

/// A label to draw, before the labels closer to the centre had their say.
typedef _Candidate = ({
  String text,
  double dx,
  double halfWidth,
  _Look look,

  /// How much of it the zoom shows, and how much it is in the way of others.
  double fade,
  double presence,
});

/// The whole tape in one pass: the ruled edge along the bottom, its marks and
/// the value labels above it. Every mark is a value that can be picked: a
/// major one per step and, where there is a fine step, one per fine value
/// between, growing with the zoom, while the fine labels come in. A label's
/// size and brightness follow its distance from the centre without a jump.
class _TapePainter extends CustomPainter {
  _TapePainter({
    required this.position,
    required this.coarse,
    required this.fine,
    required this.zoom,
    required this.pxPerValue,
    required this.extent,
    required this.fineExtent,
    required this.format,
    required this.line,
    required this.labels,
    required this.paints,
    required this.drawn,
    required this.onUnit,
    required this.unitLabel,
  }) : generation = labels.generation,
       // A new closure arrives with every parent build; what matters is
       // whether it renders differently (a unit switch).
       formatProbe = format(position);

  final double position;
  final RulerScale coarse;
  final RulerScale? fine;
  final double zoom;
  final double pxPerValue;
  final double extent;
  final double fineExtent;
  final String Function(double) format;
  final Color line;
  final String? unitLabel;
  final _LabelCache labels;
  final _TapePaints paints;
  final int generation;
  final String formatProbe;

  /// Filled on each paint with the labels drawn, for tests.
  final List<RulerLabel> drawn;
  final ValueSetter<Rect> onUnit;

  double _x(double v, Size size) =>
      size.width / 2 + (v - position) * pxPerValue;

  /// Whether [v] is exactly a value of [grid] (both are rounded to two
  /// decimals, so only float noise is forgiven: 60.01 is not on a 1 grid).
  static bool _isOn(double v, RulerScale grid) {
    final r = (v - grid.base) / grid.step;
    return (r - r.round()).abs() < 1e-6;
  }

  @override
  void paint(Canvas canvas, Size size) {
    drawn.clear();
    final step = coarse.step;
    final halfSpan = size.width / 2 / pxPerValue + step;
    final lo = math.max(position - halfSpan, coarse.first - step / 2);
    final hi = math.min(position + halfSpan, coarse.last + step / 2);
    _paintMarks(canvas, size, lo, hi);
    _paintLabels(canvas, size, lo, hi);
  }

  /// A coarse value the fine grid does not hold (it was anchored on an odd
  /// handed-in value) gives way, mark and label, as the tape zooms in.
  double _coarseFade(double v) {
    final fine = this.fine;
    return fine == null || _isOn(v, fine) ? 1 : 1 - _toFineLook(zoom);
  }

  void _paintMarks(Canvas canvas, Size size, double lo, double hi) {
    final step = coarse.step;
    final base = size.height - 0.5;
    // The baseline spans the tape, half a slot past each end value.
    canvas.drawLine(
      Offset(math.max(0, _x(coarse.first - step / 2, size)), base),
      Offset(math.min(size.width, _x(coarse.last + step / 2, size)), base),
      paints.baseline..color = line.withValues(alpha: 0.5),
    );
    void mark(double v, double length, Paint paint) {
      final x = _x(v, size);
      canvas.drawLine(Offset(x, base), Offset(x, base - length), paint);
    }

    final i0 = math.max(((lo - coarse.base) / step).ceil(), 0);
    final i1 = math.min(((hi - coarse.base) / step).floor(), coarse.count - 1);
    for (var i = i0; i <= i1; i++) {
      final v = coarse.valueAt(i);
      final fade = _coarseFade(v);
      if (fade <= 0) continue;
      mark(v, _majorTick, paints.major..color = line.withValues(alpha: fade));
    }

    final fine = this.fine;
    if (fine == null) return;
    // Zoomed out, the fine marks show only where they divide the step into a
    // count the eye can take; otherwise they come in with the zoom.
    final ratio = step / fine.step;
    final marks = ratio.round();
    final divides = (ratio - marks).abs() < 1e-6 && marks <= _maxMarks;
    final show = divides ? 1.0 : zoom;
    if (show <= 0) return;
    final minor = paints.minor
      ..color = line.withValues(alpha: (0.6 + 0.2 * zoom) * show);
    final f0 = math.max(((lo - fine.base) / fine.step).ceil(), 0);
    final f1 = math.min(((hi - fine.base) / fine.step).floor(), fine.count - 1);
    for (var i = f0; i <= f1; i++) {
      final v = fine.valueAt(i);
      if (_isOn(v, coarse)) continue;
      // From where it stands in the step, not from its index: a tape anchored
      // off the grid has no mark there.
      final part = ((v - coarse.base) / step) % 1;
      final half = divides && (part - 0.5).abs() < 1e-6;
      final length = half ? _halfTick : _minorTick;
      mark(v, length + (_fineTick - length) * zoom, minor);
    }
  }

  /// The look of the label of value [i] of [grid], [dx] from the centre.
  ///
  /// Size and brightness follow a smoothstep over one step, so the two values
  /// around the centre always share one full size and one neighbour's between
  /// them. Where that is too wide for both at the crossing, both dip to the
  /// size that fits, and are back at their own once one of them is centred.
  _Look _lookOn(RulerScale grid, int i, double dx, double halfWidth) {
    final spacing = grid.step * pxPerValue;
    final distance = dx.abs() / spacing;
    if (distance >= 1) {
      return (distance: distance, focus: 0, size: _neighbourSize);
    }
    final near = 1 - distance;
    final focus = near * near * (3 - 2 * near);
    var size = _neighbourSize + (1 - _neighbourSize) * focus;
    final other = dx > 0 ? i - 1 : i + 1;
    if (distance > 0 && other >= 0 && other < grid.count) {
      const crossing = (1 + _neighbourSize) / 2;
      final fit = math.max(
        0.1,
        (spacing - _labelGap) /
            (halfWidth + labels.widthOf(format(grid.valueAt(other))) / 2),
      );
      if (fit < crossing) {
        final dip = 4 * distance * near;
        size -= (crossing - fit) * dip * dip;
      }
    }
    return (distance: distance, focus: focus, size: size);
  }

  static _Look _blend(_Look a, _Look b, double t) {
    double mix(double from, double to) => from + (to - from) * t;
    return (
      distance: mix(a.distance, b.distance),
      focus: mix(a.focus, b.focus),
      size: mix(a.size, b.size),
    );
  }

  List<_Candidate> _candidates(Size size, double lo, double hi) {
    final fine = this.fine;
    // Labels further out than this are outside the tape, however wide.
    final reach = size.width / 2 + math.max(extent, fineExtent);
    final toFine = fine == null ? 0.0 : _toFineLook(zoom);
    final candidates = <_Candidate>[];

    final i0 = math.max(((lo - coarse.base) / coarse.step).floor(), 0);
    final i1 = math.min(
      ((hi - coarse.base) / coarse.step).ceil(),
      coarse.count - 1,
    );
    for (var i = i0; i <= i1; i++) {
      final v = coarse.valueAt(i);
      final dx = (v - position) * pxPerValue;
      final fade = _coarseFade(v);
      if (dx.abs() > reach || fade <= 0) continue;
      final text = format(v);
      final halfWidth = labels.widthOf(text) / 2;
      var look = _lookOn(coarse, i, dx, halfWidth);
      if (toFine > 0) {
        final onFine = _lookOn(fine!, fine.indexOf(v), dx, halfWidth);
        look = _blend(look, onFine, toFine);
      }
      candidates.add((
        text: text,
        dx: dx,
        halfWidth: halfWidth,
        look: look,
        fade: fade,
        presence: fade,
      ));
    }

    final presence = fine == null ? 0.0 : _makeWay(zoom);
    if (presence > 0) {
      final f0 = math.max(((lo - fine!.base) / fine.step).floor(), 0);
      final f1 = math.min(
        ((hi - fine.base) / fine.step).ceil(),
        fine.count - 1,
      );
      for (var i = f0; i <= f1; i++) {
        final v = fine.valueAt(i);
        final dx = (v - position) * pxPerValue;
        if (dx.abs() > reach || _isOn(v, coarse)) continue;
        final text = format(v);
        final halfWidth = labels.widthOf(text) / 2;
        candidates.add((
          text: text,
          dx: dx,
          halfWidth: halfWidth,
          look: _lookOn(fine, i, dx, halfWidth),
          fade: _fineLabelsIn(zoom),
          presence: presence,
        ));
      }
    }
    // The selected value has priority, then the nearest to it.
    return candidates
      ..sort((a, b) => a.look.distance.compareTo(b.look.distance));
  }

  void _paintLabels(Canvas canvas, Size size, double lo, double hi) {
    final unit = unitLabel == null
        ? null
        : labels.get(unitLabel!, opacity: _neighbourOpacity);
    final unitHeight = unit == null ? 0.0 : unit.height * _unitSize + 4;
    // Every label is centred on one line, so none moves up or down as it
    // becomes the selected value.
    final y = (size.height - _majorTick - 4 - unitHeight) / 2;
    final widest = math.max(1.0, size.width - 16);

    // What is in the way so far: where, how wide, and how firmly.
    final taken = <({double dx, double half, double presence})>[];
    for (final c in _candidates(size, lo, hi)) {
      final scale = math.min(c.look.size, widest / 2 / c.halfWidth);
      final half = c.halfWidth * scale;
      var free = 1.0;
      for (final other in taken) {
        final room = (c.dx - other.dx).abs() - half - other.half;
        free = math.min(free, 1 - other.presence * (1 - _freeAt(room)));
      }
      taken.add((
        dx: c.dx,
        half: half,
        presence: c.presence * math.min(1, 2 * free),
      ));
      if (c.dx.abs() - half > size.width / 2) continue; // past the end
      final opacity = _LabelCache.quantised(
        (_neighbourOpacity + (1 - _neighbourOpacity) * c.look.focus) *
            c.fade *
            math.max(0, 2 * free - 1),
      );
      if (opacity <= 0) continue;
      final tp = labels.get(c.text, opacity: opacity);
      final centre = Offset(size.width / 2 + c.dx, y);
      drawn.add((
        text: c.text,
        bounds: Rect.fromCenter(
          center: centre,
          width: tp.width * scale,
          height: tp.height * scale,
        ),
        opacity: opacity,
        distance: c.look.distance,
      ));
      _paintScaled(
        canvas,
        tp,
        centre - Offset(tp.width, tp.height) * scale / 2,
        scale,
      );
    }
    // The unit belongs to the marker, not to a value: it stays put while the
    // values pass over it.
    // Laid out at the full size too, it knows how far that value reaches.
    if (unit != null) {
      final at = Offset(
        (size.width - unit.width * _unitSize) / 2,
        y + unit.height / 2 + 2,
      );
      onUnit(at & (Size(unit.width, unit.height) * _unitSize));
      _paintScaled(canvas, unit, at, _unitSize);
    }
  }

  static void _paintScaled(
    Canvas canvas,
    TextPainter tp,
    Offset topLeft,
    double scale,
  ) {
    canvas
      ..save()
      ..translate(topLeft.dx, topLeft.dy)
      ..scale(scale);
    tp.paint(canvas, Offset.zero);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_TapePainter old) =>
      old.unitLabel != unitLabel ||
      old.position != position ||
      old.zoom != zoom ||
      old.pxPerValue != pxPerValue ||
      old.coarse != coarse ||
      old.fine != fine ||
      old.line != line ||
      old.formatProbe != formatProbe ||
      old.generation != generation;
}
