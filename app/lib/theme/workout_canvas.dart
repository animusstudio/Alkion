import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../util/power_save.dart';
import 'app_theme.dart';
import 'motion.dart';

/// Build-time switches for the measurement on the phone
/// (docs/plans/2026-12-22-live-today-waves.md, D7 and D8). They go, or
/// become plain values, once it is done.
abstract final class WaveSwitches {
  /// Steps a second; 0 keeps the field still.
  static const int stepsPerSecond = int.fromEnvironment(
    'ALKION_WAVE_STEPS',
    defaultValue: 10,
  );

  /// False: the waves show behind the body figure. True: they fade out
  /// towards it.
  static const bool fadeAtFigure = bool.fromEnvironment('ALKION_FIGURE_FADE');
}

/// How strong the waves are on a screen: the opacity of the brightest dot,
/// and what is left of it further down.
enum WaveLevel {
  /// Today and Plan.
  home(peak: .11, length: .88 / 1.5, floor: .12),

  /// Every other screen.
  page(peak: .06, length: .88 / 1.5, floor: .12),

  /// The live workout: strongest behind its header, easing to 2 % behind the
  /// exercises.
  live(peak: .06, start: .1, length: .36, floor: .4, eased: true);

  const WaveLevel({
    required this.peak,
    required this.length,
    required this.floor,
    this.start = 0,
    this.eased = false,
  });

  /// The brightest dot's opacity in the dark theme.
  final double peak;

  /// Where the strength starts to fall and over how much of the height.
  final double start, length;

  /// The share of [peak] left below that.
  final double floor;
  final bool eased;

  /// No place goes over this in the light theme, where dots cost text more
  /// contrast.
  static const double lightCeiling = .07;

  /// The brightest dot's opacity on [background].
  double peakOn(Color background) =>
      background.computeLuminance() > .5 ? math.min(peak, lightCeiling) : peak;

  /// The share of [peak] at [height], 0 at the top and 1 at the bottom; the
  /// shader computes the same.
  double strengthAt(double height) {
    var k = ((height - start) / length).clamp(0.0, 1.0);
    if (eased) k = k * k * (3 - 2 * k);
    return 1 + (floor - 1) * k;
  }
}

/// The field every canvas draws from: one shader and one position, so a
/// screen that opens over another goes on where the other stopped. Until
/// [install] has loaded the shader, or if it cannot, a canvas is the plain
/// page colour.
abstract final class WaveField {
  static const _asset = 'shaders/waves.frag';

  /// How far the field moves in a second: its shapes drift about 7 dp.
  static const double _speed = .048;

  /// The start is a stretch of the field with enough of the pattern in the
  /// upper part of a phone's screen.
  static double _position = 50;
  static ui.FragmentProgram? _program;
  static Future<void>? _loading;
  static final _ready = ValueNotifier<bool>(false);

  /// The position in the field.
  @visibleForTesting
  static double get position => _position;

  @visibleForTesting
  static set position(double value) => _position = value;

  /// Images made so far.
  @visibleForTesting
  static int debugImages = 0;

  /// Loads the shader. Widget tests do not call it, so no canvas moves in
  /// them unless the test is about the canvas.
  static Future<void> install() => _loading ??= _load();

  static Future<void> _load() async {
    try {
      _program = await ui.FragmentProgram.fromAsset(_asset);
      _ready.value = true;
    } on Object catch (error) {
      debugPrint('The background shader is unavailable: $error');
    }
  }

  @visibleForTesting
  static void debugUninstall() {
    _loading = null;
    _program = null;
    _ready.value = false;
  }

  static void _advance(Duration by) =>
      _position += _speed * by.inMicroseconds / Duration.microsecondsPerSecond;
}

/// The app's one background: slow dithered waves on the page colour. The
/// field is an image with one pixel per dot, made again on each step and
/// drawn scaled up, so a frame between two steps draws that image and
/// nothing else, and [child] is never repainted for it.
///
/// The steps come from a timer, not a ticker. It stops while the canvas is
/// [covered], its route is not the current one, its tab is hidden, the app
/// is not resumed, battery saver is on or motion is reduced; the field then
/// stays as it is. It skips its steps while a page scrolls, a route moves or
/// [moving] says so.
class WorkoutCanvas extends StatefulWidget {
  const WorkoutCanvas({
    super.key,
    required this.child,
    this.level = WaveLevel.page,
    this.covered,
    this.moving,
  });

  final Widget child;
  final WaveLevel level;

  /// True while [child] covers the whole canvas with an opaque fill: the
  /// waves are then not painted at all. Only the canvas's own layer listens
  /// to it, so a change rebuilds nothing else. Null: never covered.
  final ValueListenable<bool>? covered;

  /// Whether something the canvas cannot see itself, a tab change, moves
  /// now. Asked once a step.
  final bool Function()? moving;

  @override
  State<WorkoutCanvas> createState() => _WorkoutCanvasState();
}

class _WorkoutCanvasState extends State<WorkoutCanvas>
    with WidgetsBindingObserver {
  static final Duration? _step = WaveSwitches.stepsPerSecond > 0
      ? Motion.waveStep(WaveSwitches.stepsPerSecond)
      : null;

  final _waves = _Waves();
  late final Listenable _conditions = Listenable.merge([
    WaveField._ready,
    PowerSave.on,
  ]);
  Timer? _timer;
  ModalRoute<Object?>? _route;
  bool _reduced = false;
  bool _ticking = true;
  bool _resumed = true;

  /// Whether the route was the current one when last asked.
  bool _current = true;

  /// Steps left out: a sheet or a page that closes over the canvas still
  /// moves when the canvas's route is current again, and says so to nobody.
  int _wait = 0;

  /// Whether a page moved since the last step.
  bool _scrolled = false;

  @override
  void initState() {
    super.initState();
    _resumed = _isResumed(WidgetsBinding.instance.lifecycleState);
    WidgetsBinding.instance.addObserver(this);
    _conditions.addListener(_updatePlayback);
    widget.covered?.addListener(_updatePlayback);
  }

  static bool _isResumed(AppLifecycleState? state) =>
      state == null || state == AppLifecycleState.resumed;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
    _ticking = TickerMode.valuesOf(context).enabled;
    _reduced = Motion.of(context, Motion.base) == Duration.zero;
    _updatePlayback();
  }

  @override
  void didUpdateWidget(WorkoutCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.covered, widget.covered)) return;
    oldWidget.covered?.removeListener(_updatePlayback);
    widget.covered?.addListener(_updatePlayback);
    _updatePlayback();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _resumed = _isResumed(state);
    if (_resumed) _waves.renew();
    _updatePlayback();
  }

  void _updatePlayback() {
    final step = _step;
    final current = _route?.isCurrent ?? true;
    if (current && !_current && step != null) {
      _wait = (Motion.slow.inMicroseconds / step.inMicroseconds).ceil();
      // The canvas above moved the field on: take its place now, under the
      // moving page, not as a jump on the next step.
      _waves.step();
    }
    _current = current;
    if (step != null &&
        WaveField._ready.value &&
        !PowerSave.on.value &&
        !_reduced &&
        _resumed &&
        _ticking &&
        current &&
        !(widget.covered?.value ?? false)) {
      _timer ??= Timer.periodic(step, _advance);
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  void _advance(Timer _) {
    final route = _route;
    final scrolled = _scrolled;
    _scrolled = false;
    if (_wait > 0) {
      _wait--;
      return;
    }
    if (scrolled ||
        (widget.moving?.call() ?? false) ||
        (route?.animation?.isAnimating ?? false) ||
        (route?.secondaryAnimation?.isAnimating ?? false)) {
      return;
    }
    WaveField._advance(_step!);
    _waves.step();
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification is ScrollUpdateNotification) _scrolled = true;
    return false;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _conditions.removeListener(_updatePlayback);
    widget.covered?.removeListener(_updatePlayback);
    _timer?.cancel();
    _waves.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    Widget material = RepaintBoundary(
      child: CustomPaint(
        painter: _WavesPainter(_waves, (
          level: widget.level,
          ink: tokens.text,
          page: tokens.bg,
          dpr: MediaQuery.maybeDevicePixelRatioOf(context) ?? 1,
        )),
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
      color: tokens.bg,
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          Positioned.fill(
            child: IgnorePointer(child: ExcludeSemantics(child: material)),
          ),
          NotificationListener<ScrollNotification>(
            onNotification: _onScroll,
            child: widget.child,
          ),
        ],
      ),
    );
  }
}

/// What the waves look like on one canvas, besides their position.
typedef _Look = ({WaveLevel level, Color ink, Color page, double dpr});

/// One canvas's image of the field and the lines that part its dots.
class _Waves extends ChangeNotifier {
  _Waves() {
    WaveField._ready.addListener(notifyListeners);
  }

  /// A dot every 3 dp, 2 dp wide, in whole device pixels so that every dot
  /// is the same size.
  static const double _pitch = 3, _dot = 2;

  /// The size of the shapes: this many dp are one unit of the noise.
  static const double _scale = 230;

  ui.FragmentProgram? _program;
  ui.FragmentShader? _shader;
  ui.Image? _image;
  Object? _imageOf;
  ui.Vertices? _gaps;
  Object? _gapsOf;

  /// The field has moved: the canvas draws it in the next frame.
  void step() => notifyListeners();

  /// The image may have lost its contents while the app was away: the canvas
  /// makes it again.
  void renew() {
    _image?.dispose();
    _image = null;
    _imageOf = null;
    notifyListeners();
  }

  void paint(Canvas canvas, Size size, _Look look) {
    final program = WaveField._program;
    if (program == null || size.isEmpty || !size.isFinite) return;
    if (!identical(program, _program)) {
      _shader?.dispose();
      _shader = program.fragmentShader();
      _program = program;
    }
    final dpr = look.dpr;
    final pitch = math.max(2, (_pitch * dpr).round());
    final dot = (_dot * dpr).round().clamp(1, pitch - 1);
    final columns = (size.width * dpr / pitch).ceil();
    final rows = (size.height * dpr / pitch).ceil();
    final image = _field(columns, rows, pitch / dpr, look);
    final area = Rect.fromLTWH(
      0,
      0,
      (columns * pitch).toDouble(),
      (rows * pitch).toDouble(),
    );
    canvas
      ..save()
      ..clipRect(Offset.zero & size, doAntiAlias: false)
      ..scale(1 / dpr)
      ..drawImageRect(
        image,
        Rect.fromLTWH(0, 0, columns.toDouble(), rows.toDouble()),
        area,
        Paint()
          ..filterQuality = FilterQuality.none
          ..isAntiAlias = false,
      )
      // The page behind is one flat colour, so its lines part the dots.
      ..drawVertices(
        _lines(columns, rows, pitch, dot),
        BlendMode.src,
        Paint()
          ..color = look.page
          ..isAntiAlias = false,
      )
      ..restore();
  }

  ui.Image _field(int columns, int rows, double cell, _Look look) {
    final of = (columns, rows, look, WaveField._position);
    final held = _image;
    if (held != null && of == _imageOf) return held;
    final level = look.level, ink = look.ink;
    final shader = _shader!
      ..setFloat(0, ink.r)
      ..setFloat(1, ink.g)
      ..setFloat(2, ink.b)
      ..setFloat(3, level.peakOn(look.page))
      ..setFloat(4, level.start)
      ..setFloat(5, level.length)
      ..setFloat(6, level.floor)
      ..setFloat(7, level.eased ? 1 : 0)
      ..setFloat(8, WaveField._position)
      ..setFloat(9, cell / _scale)
      ..setFloat(10, rows.toDouble());
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawRect(
      Rect.fromLTWH(0, 0, columns.toDouble(), rows.toDouble()),
      Paint()
        ..shader = shader
        ..blendMode = BlendMode.src
        ..isAntiAlias = false,
    );
    final picture = recorder.endRecording();
    // Drawn by the raster thread with the frame; nothing is read back.
    final image = picture.toImageSync(columns, rows);
    picture.dispose();
    held?.dispose();
    WaveField.debugImages++;
    _imageOf = of;
    return _image = image;
  }

  ui.Vertices _lines(int columns, int rows, int pitch, int dot) {
    final of = (columns, rows, pitch, dot);
    final held = _gaps;
    if (held != null && of == _gapsOf) return held;
    final width = (columns * pitch).toDouble();
    final height = (rows * pitch).toDouble();
    final positions = Float32List((columns + rows) * 12);
    var at = 0;
    void add(double left, double top, double right, double bottom) {
      for (final value in [
        ...[left, top, right, top, left, bottom],
        ...[right, top, right, bottom, left, bottom],
      ]) {
        positions[at++] = value;
      }
    }

    for (var x = 0; x < columns; x++) {
      add((x * pitch + dot).toDouble(), 0, (x + 1.0) * pitch, height);
    }
    for (var y = 0; y < rows; y++) {
      add(0, (y * pitch + dot).toDouble(), width, (y + 1.0) * pitch);
    }
    held?.dispose();
    _gapsOf = of;
    return _gaps = ui.Vertices.raw(ui.VertexMode.triangles, positions);
  }

  @override
  void dispose() {
    WaveField._ready.removeListener(notifyListeners);
    _image?.dispose();
    _gaps?.dispose();
    _shader?.dispose();
    super.dispose();
  }
}

class _WavesPainter extends CustomPainter {
  const _WavesPainter(this.waves, this.look) : super(repaint: waves);

  final _Waves waves;
  final _Look look;

  @override
  void paint(Canvas canvas, Size size) => waves.paint(canvas, size, look);

  @override
  bool shouldRepaint(_WavesPainter oldDelegate) => oldDelegate.look != look;
}
