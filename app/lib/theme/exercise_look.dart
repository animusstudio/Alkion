import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// The colours and the fine pattern of the exercise stills and films. The
/// files hold only the light and the share of the worked muscle; one shader
/// draws the rest at the screen's own pixels. Until [install] has begun, or if
/// it fails, a colour matrix gives the same colours without the pattern.
abstract final class ExerciseLook {
  static const _shaderAsset = 'shaders/exercise.frag';
  static const _noiseAsset = 'assets/exercise_media/noise.png';

  /// What the shader draws everything but the worked muscle in, and what a
  /// sign on a picture takes: the same in both themes, as the pictures are
  /// black.
  static const ink = Color(0xFFF0F0F5);

  static ui.FragmentProgram? _program;
  static ui.Image? _noise;
  static Future<void>? _installing;
  static final _loading = ValueNotifier<bool>(false);

  /// Whether the shader is on its way. A picture counts as still decoding
  /// until then, so nobody sees its colours change.
  static ValueListenable<bool> get loading => _loading;

  /// Pictures painted so far.
  @visibleForTesting
  static int debugPaints = 0;

  /// Loads the shader and its noise. Widget tests do not call it unless they
  /// are about the look.
  static Future<void> install() => _installing ??= _load();

  static Future<void> _load() async {
    _loading.value = true;
    try {
      final program = await ui.FragmentProgram.fromAsset(_shaderAsset);
      final bytes = await rootBundle.load(_noiseAsset);
      final codec = await ui.instantiateImageCodec(
        Uint8List.sublistView(bytes),
      );
      _noise = (await codec.getNextFrame()).image;
      codec.dispose();
      _program = program;
    } on Object catch (error) {
      debugPrint('The exercise shader is unavailable: $error');
    }
    _loading.value = false;
  }

  @visibleForTesting
  static void debugUninstall() {
    _installing = null;
    _program = null;
    _noise?.dispose();
    _noise = null;
    _loading.value = false;
  }

  /// Sets all of [shader] but the size and the picture, which a paint sets
  /// itself and the engine sets for a filter. [scale] is the pixels of the
  /// screen per unit of what is drawn: a filter already works in pixels.
  static void _set(
    ui.FragmentShader shader, {
    required ui.Image noise,
    required Rect part,
    required ExerciseTone tone,
    required Color accent,
    required double scale,
    required bool film,
  }) => shader
    ..setFloat(2, part.left)
    ..setFloat(3, part.top)
    ..setFloat(4, part.width)
    ..setFloat(5, part.height)
    ..setFloat(6, accent.r)
    ..setFloat(7, accent.g)
    ..setFloat(8, accent.b)
    ..setFloat(9, tone.pattern)
    ..setFloat(10, tone.lift)
    ..setFloat(11, tone.sharpen)
    ..setFloat(12, scale)
    ..setFloat(13, film ? 1 : 0)
    ..setImageSampler(1, noise);

  /// The look without its pattern: what red has over blue takes [accent],
  /// the rest is the light alone.
  static ColorFilter plain(Color accent) {
    List<double> row(double accent, double ink) {
      final share = 1.9 * (1.35 * accent - ink);
      return [share, 0, 1.42 - share, 0, 0];
    }

    return ColorFilter.matrix([
      ...row(accent.r, .94),
      ...row(accent.g, .94),
      ...row(accent.b, .96),
      ...[0, 0, 0, 1, 0],
    ]);
  }
}

/// How strong the look is: the [pattern], the [lift] of the light (1 is
/// none) and the sharpening.
typedef ExerciseTone = ({double pattern, double lift, double sharpen});

/// Draws [part] of [image], in shares of it, over the whole widget. The
/// part may reach over the picture's edge; nothing but black is there.
class ExercisePicture extends StatefulWidget {
  const ExercisePicture({
    super.key,
    required this.image,
    required this.part,
    required this.tone,
    required this.accent,
  });

  /// Null while it decodes. Whoever made it disposes it.
  final ui.Image? image;
  final Rect part;
  final ExerciseTone tone;

  /// The colour of the worked muscle.
  final Color accent;

  @override
  State<ExercisePicture> createState() => _ExercisePictureState();
}

class _ExercisePictureState extends State<ExercisePicture> {
  ui.FragmentShader? _shader;

  @override
  void dispose() {
    _shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final image = widget.image;
    if (image == null) return const SizedBox.expand();
    return CustomPaint(
      size: Size.infinite,
      painter: _PicturePainter(
        image,
        _shader ??= ExerciseLook._program?.fragmentShader(),
        widget.part,
        widget.tone,
        widget.accent,
        MediaQuery.devicePixelRatioOf(context),
      ),
    );
  }
}

class _PicturePainter extends CustomPainter {
  const _PicturePainter(
    this.image,
    this.shader,
    this.part,
    this.tone,
    this.accent,
    this.dpr,
  );

  final ui.Image image;
  final ui.FragmentShader? shader;
  final Rect part;
  final ExerciseTone tone;
  final Color accent;
  final double dpr;

  @override
  void paint(Canvas canvas, Size size) {
    ExerciseLook.debugPaints++;
    final area = Offset.zero & size;
    final shader = this.shader, noise = ExerciseLook._noise;
    if (shader == null || noise == null) {
      final width = size.width / part.width;
      final height = size.height / part.height;
      canvas
        ..save()
        ..clipRect(area)
        ..drawImageRect(
          image,
          Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
          Rect.fromLTWH(-part.left * width, -part.top * height, width, height),
          Paint()
            ..filterQuality = FilterQuality.medium
            ..colorFilter = ExerciseLook.plain(accent),
        )
        ..restore();
      return;
    }
    ExerciseLook._set(
      shader,
      noise: noise,
      part: part,
      tone: tone,
      accent: accent,
      scale: dpr,
      film: false,
    );
    shader
      ..setFloat(0, size.width * dpr)
      ..setFloat(1, size.height * dpr)
      ..setImageSampler(0, image, filterQuality: FilterQuality.medium);
    canvas.drawRect(area, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(_PicturePainter old) =>
      !identical(image, old.image) ||
      !identical(shader, old.shader) ||
      part != old.part ||
      tone != old.tone ||
      accent != old.accent ||
      dpr != old.dpr;
}

/// Draws a [film] in the look of the still it lies on. The filter takes the
/// plain [still] and the film as one picture: until the film has its first
/// one, the still shows through and never black. Where the shader cannot be a
/// filter, only the film takes the plain colours, and what lies below this
/// widget shows through.
class ExerciseFilmPicture extends StatefulWidget {
  const ExerciseFilmPicture({
    super.key,
    required this.still,
    required this.film,
    required this.tone,
    required this.accent,
  });

  final Widget still;
  final Widget film;
  final ExerciseTone tone;

  /// The colour of the worked muscle.
  final Color accent;

  @override
  State<ExerciseFilmPicture> createState() => _ExerciseFilmPictureState();
}

class _ExerciseFilmPictureState extends State<ExerciseFilmPicture> {
  ui.FragmentShader? _shader;

  @override
  void dispose() {
    _shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final noise = ExerciseLook._noise;
    final shader = ui.ImageFilter.isShaderFilterSupported
        ? _shader ??= ExerciseLook._program?.fragmentShader()
        : null;
    if (shader == null || noise == null) {
      return ColorFiltered(
        colorFilter: ExerciseLook.plain(widget.accent),
        child: widget.film,
      );
    }
    ExerciseLook._set(
      shader,
      noise: noise,
      part: const Rect.fromLTWH(0, 0, 1, 1),
      tone: widget.tone,
      accent: widget.accent,
      scale: 1,
      film: true,
    );
    return ImageFiltered(
      imageFilter: ui.ImageFilter.shader(shader),
      child: Stack(fit: StackFit.expand, children: [widget.still, widget.film]),
    );
  }
}
