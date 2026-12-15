import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'motion.dart';
import 'typography.dart';

/// Quiet material in app margins; reading surfaces stay solid. ASCII motion is
/// an explicit Today/Plan opt-in. Other hosts retain static square material.
class WorkoutCanvas extends StatefulWidget {
  const WorkoutCanvas({
    super.key,
    required this.child,
    this.ambient = false,
    this.covered,
  });

  final Widget child;
  final bool ambient;

  /// True while [child] covers the whole canvas with an opaque fill: the
  /// material is then not painted at all. Only the canvas's own layer
  /// listens to it, so a change rebuilds nothing else. Null: never covered.
  final ValueListenable<bool>? covered;

  @override
  State<WorkoutCanvas> createState() => _WorkoutCanvasState();
}

class _WorkoutCanvasState extends State<WorkoutCanvas>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  /// How often the ambient phase advances. The breath spans about four 8-bit
  /// alpha levels per half cycle, so a coarse step is visually identical.
  static const _step = Motion.ambientStep;

  static final Animatable<double> _breath = TweenSequence<double>([
    TweenSequenceItem(
      tween: Tween(
        begin: .018,
        end: .032,
      ).chain(CurveTween(curve: Motion.ambientCurve)),
      weight: 1,
    ),
    TweenSequenceItem(
      tween: Tween(
        begin: .032,
        end: .018,
      ).chain(CurveTween(curve: Motion.ambientCurve)),
      weight: 1,
    ),
  ]);

  // Holds the shown phase only; it never ticks. A vsync ticker would draw
  // every frame of the 16 s cycle (and recomposite any platform view on the
  // page) for an opacity change of a few alpha levels.
  late final AnimationController _cycle;
  late final Animation<double> _opacity;
  Timer? _timer;
  double _phase = 0;
  _AsciiPainter? _ascii;
  bool _motionEnabled = false;
  bool _visible = true;
  bool _routeCurrent = true;

  @override
  void initState() {
    super.initState();
    _cycle = AnimationController(vsync: this, duration: Motion.ambientCycle);
    _opacity = _cycle.drive(_breath);
    _visible = _isVisible(WidgetsBinding.instance.lifecycleState);
    WidgetsBinding.instance.addObserver(this);
  }

  static bool _isVisible(AppLifecycleState? state) =>
      state == null || state == AppLifecycleState.resumed;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncMaterial();
  }

  @override
  void didUpdateWidget(WorkoutCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.ambient != widget.ambient) _syncMaterial();
  }

  void _syncMaterial() {
    _motionEnabled =
        widget.ambient &&
        Motion.of(context, Motion.ambientCycle) != Duration.zero;
    _routeCurrent = ModalRoute.isCurrentOf(context) ?? true;
    final color = context.tokens.text;
    if (!widget.ambient || _ascii?.color != color) {
      _ascii?.dispose();
      _ascii = widget.ambient ? _AsciiPainter(color) : null;
    }
    _updatePlayback();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _visible = _isVisible(state);
    _updatePlayback();
  }

  void _updatePlayback() {
    if (_motionEnabled &&
        _visible &&
        _routeCurrent &&
        TickerMode.valuesOf(context).enabled) {
      _timer ??= Timer.periodic(_step, _advance);
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  /// Advances the phase and requests a frame only when the composited alpha
  /// would change: about six frames per cycle (alpha 5 to 8 and back) instead
  /// of one per vsync.
  void _advance(Timer _) {
    _phase =
        (_phase + _step.inMicroseconds / Motion.ambientCycle.inMicroseconds) %
        1;
    if (ui.Color.getAlphaFromOpacity(_breath.transform(_phase)) !=
        ui.Color.getAlphaFromOpacity(_opacity.value)) {
      _cycle.value = _phase;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _ascii?.dispose();
    _cycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Widget material = FadeTransition(
      opacity: _motionEnabled
          ? _opacity
          : AlwaysStoppedAnimation(widget.ambient ? .018 : .25),
      child: RepaintBoundary(
        child: CustomPaint(
          painter: widget.ambient ? _ascii : _DotPainter(context.tokens.grid),
        ),
      ),
    );
    final covered = widget.covered;
    if (covered != null) {
      // Offstage keeps the layer (and its recorded picture) for when the
      // canvas shows again; it only stops painting it.
      material = ValueListenableBuilder<bool>(
        valueListenable: covered,
        builder: (context, covered, child) =>
            Offstage(offstage: covered, child: child),
        child: material,
      );
    }
    return ColoredBox(
      color: context.tokens.bg,
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          Positioned.fill(
            child: IgnorePointer(child: ExcludeSemantics(child: material)),
          ),
          widget.child,
        ],
      ),
    );
  }
}

/// One bounded picture per size/theme/font generation. Only its composited
/// opacity changes during the loop; glyph layout and paint never run per frame.
class _AsciiPainter extends CustomPainter {
  _AsciiPainter(this.color)
    : super(repaint: PaintingBinding.instance.systemFonts) {
    PaintingBinding.instance.systemFonts.addListener(_invalidate);
  }

  final Color color;
  ui.Picture? _picture;
  Size? _size;

  void _invalidate() {
    _picture?.dispose();
    _picture = null;
    _size = null;
  }

  void dispose() {
    PaintingBinding.instance.systemFonts.removeListener(_invalidate);
    _invalidate();
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (_picture == null || _size != size) {
      _invalidate();
      final recorder = ui.PictureRecorder();
      final target = Canvas(recorder);
      final glyphs = [
        for (final glyph in ['.', ':', '+', '/', r'\'])
          TextPainter(
            text: TextSpan(
              text: glyph,
              style: WorkoutType.mono(size: 10, color: color),
            ),
            textDirection: TextDirection.ltr,
          )..layout(),
      ];
      // A sparse wave field leaves large spaces and avoids any visual grid.
      // Cap decorative work even on unusually large development windows.
      final columns = math.min(24, (size.width / 28).ceil());
      final rows = math.min(36, (size.height / 28).ceil());
      for (var y = 0; y < rows; y++) {
        for (var x = 0; x < columns; x++) {
          if ((x * 7 + y * 11) % 5 > 1) continue;
          final wave = math.sin(y * .32) * 10;
          glyphs[(x + y * 3) % glyphs.length].paint(
            target,
            Offset(12 + x * 28 + wave, 10 + y * 28.0),
          );
        }
      }
      for (final glyph in glyphs) {
        glyph.dispose();
      }
      _picture = recorder.endRecording();
      _size = size;
    }
    canvas.drawPicture(_picture!);
  }

  @override
  bool shouldRepaint(_AsciiPainter oldDelegate) => oldDelegate.color != color;
}

/// The static square grid: a [_dot] dp square every [_pitch] dp from the
/// top left, in one draw call. Square-capped points [_dot] wide centred on
/// each square rasterise exactly as one filled rectangle per square would
/// (`test/theme/workout_canvas_pixels_test.dart`). Nothing is held: the
/// points are made when the layer repaints (a new size or colour), not per
/// frame.
class _DotPainter extends CustomPainter {
  const _DotPainter(this.color);
  final Color color;

  static const double _pitch = 24;
  static const double _dot = 1.5;

  @override
  void paint(Canvas canvas, Size size) {
    // The same stepping the grid has always used, so the count never
    // differs from one square per step by a rounding of the division.
    var columns = 0;
    for (double x = 0; x < size.width; x += _pitch) {
      columns++;
    }
    var rows = 0;
    for (double y = 0; y < size.height; y += _pitch) {
      rows++;
    }
    if (columns == 0 || rows == 0) return;
    final points = Float32List(columns * rows * 2);
    var i = 0;
    for (var y = 0; y < rows; y++) {
      for (var x = 0; x < columns; x++) {
        points[i++] = x * _pitch + _dot / 2;
        points[i++] = y * _pitch + _dot / 2;
      }
    }
    canvas.drawRawPoints(
      ui.PointMode.points,
      points,
      Paint()
        ..color = color
        ..strokeWidth = _dot
        ..strokeCap = StrokeCap.square,
    );
  }

  @override
  bool shouldRepaint(_DotPainter oldDelegate) => oldDelegate.color != color;
}
