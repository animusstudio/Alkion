import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:alkion/theme/tokens.dart';
import 'package:alkion/theme/typography.dart';
import 'package:alkion/theme/workout_canvas.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/pixel_capture.dart';

// The canvas draws the same pixels as it did with one rectangle per grid
// square (the painters as they were at 75e47f41, copied below), for the dot
// grid and the glyph field, at two sizes, two pixel ratios and both themes;
// a change of any input repaints it; a covered canvas is not painted.

const _subject = Key('subject');
const _reference = Key('reference');

WorkoutTokens _tokens(Brightness brightness) => brightness == Brightness.dark
    ? WorkoutTokens.dark(accents[0])
    : WorkoutTokens.light(accents[0]);

/// The canvas under test above the reference at the same size, each in its
/// own repaint boundary, so one tree holds both and the canvas keeps its
/// state across input changes.
Widget _pair({
  required Size size,
  required Brightness brightness,
  required bool ambient,
  required _Pictures ascii,
  TextDirection direction = TextDirection.ltr,
  ValueListenable<bool>? covered,
}) {
  final tokens = _tokens(brightness);
  return MediaQuery(
    data: const MediaQueryData(),
    child: Theme(
      data: ThemeData(extensions: [tokens]),
      child: Directionality(
        textDirection: direction,
        child: Align(
          alignment: Alignment.topLeft,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              RepaintBoundary(
                key: _subject,
                child: SizedBox.fromSize(
                  size: size,
                  child: WorkoutCanvas(
                    ambient: ambient,
                    covered: covered,
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
              RepaintBoundary(
                key: _reference,
                child: SizedBox.fromSize(
                  size: size,
                  child: ColoredBox(
                    color: tokens.bg,
                    child: Stack(
                      fit: StackFit.passthrough,
                      children: [
                        Positioned.fill(
                          child: FadeTransition(
                            opacity: AlwaysStoppedAnimation(
                              ambient ? .018 : .25,
                            ),
                            child: RepaintBoundary(
                              child: CustomPaint(
                                painter: ambient
                                    ? _ReferenceAscii(tokens.text, ascii)
                                    : _ReferenceDots(tokens.grid),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox.expand(),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

void _view(WidgetTester tester, Size size, double pixelRatio) {
  tester.view.devicePixelRatio = pixelRatio;
  tester.view.physicalSize = Size(size.width, size.height * 2) * pixelRatio;
  addTearDown(tester.view.reset);
}

Future<void> _expectEqual(
  WidgetTester tester,
  double pixelRatio,
  String reason,
) async {
  final actual = await boundaryBytes(tester, find.byKey(_subject), pixelRatio);
  final expected = await boundaryBytes(
    tester,
    find.byKey(_reference),
    pixelRatio,
  );
  expectSameBytes(actual, expected, reason: reason);
}

void main() {
  const sizes = [Size(412, 915), Size(320, 568)];
  const ratios = [1.0, 2.625];

  for (final ambient in [false, true]) {
    final variant = ambient ? 'glyph field' : 'dot grid';
    for (final size in sizes) {
      for (final ratio in ratios) {
        for (final brightness in Brightness.values) {
          testWidgets('$variant ${size.width.round()}x${size.height.round()} '
              '@$ratio ${brightness.name}: pixels equal the reference', (
            tester,
          ) async {
            final ascii = _Pictures();
            addTearDown(ascii.dispose);
            _view(tester, size, ratio);
            await tester.pumpWidget(
              _pair(
                size: size,
                brightness: brightness,
                ambient: ambient,
                ascii: ascii,
              ),
            );
            await _expectEqual(tester, ratio, '$variant $size $ratio');
            await tester.pumpWidget(const SizedBox());
          });
        }
      }
    }
  }

  testWidgets('every input change repaints the canvas', (tester) async {
    final ascii = _Pictures();
    addTearDown(ascii.dispose);
    var size = sizes[0];
    var ratio = 2.625;
    var brightness = Brightness.dark;
    var ambient = false;
    var direction = TextDirection.ltr;
    State? state;
    Future<void> step(String reason) async {
      _view(tester, size, ratio);
      await tester.pumpWidget(
        _pair(
          size: size,
          brightness: brightness,
          ambient: ambient,
          ascii: ascii,
          direction: direction,
        ),
      );
      final current = tester.state(find.byType(WorkoutCanvas));
      expect(current, same(state ?? current), reason: '$reason: same canvas');
      state = current;
      await _expectEqual(tester, ratio, reason);
    }

    await step('start');
    size = sizes[1];
    await step('size');
    ratio = 1;
    await step('pixel ratio');
    brightness = Brightness.light;
    await step('theme');
    direction = TextDirection.rtl;
    await step('text direction');
    ambient = true;
    await step('ambient on');
    brightness = Brightness.dark;
    await step('ambient theme');
    size = sizes[0];
    await step('ambient size');
    ratio = 2.625;
    await step('ambient pixel ratio');
    ambient = false;
    await step('ambient off');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a covered canvas is not painted and shows again unchanged', (
    tester,
  ) async {
    final ascii = _Pictures();
    addTearDown(ascii.dispose);
    final covered = ValueNotifier(false);
    addTearDown(covered.dispose);
    const size = Size(320, 568);
    const ratio = 2.0;
    _view(tester, size, ratio);
    await tester.pumpWidget(
      _pair(
        size: size,
        brightness: Brightness.dark,
        ambient: false,
        ascii: ascii,
        covered: covered,
      ),
    );
    final material = find.descendant(
      of: find.byType(WorkoutCanvas),
      matching: find.byType(RepaintBoundary),
    );
    final layer = tester.renderObject<RenderRepaintBoundary>(material);
    final offstage = tester.renderObject<RenderOffstage>(
      find.descendant(
        of: find.byType(WorkoutCanvas),
        matching: find.byType(Offstage),
      ),
    );
    expect(offstage.offstage, isFalse);
    expect(layer.debugLayer!.attached, isTrue);
    await _expectEqual(tester, ratio, 'shown');

    // The recorded grid, to tell a reused layer from a repainted one.
    ui.Picture? picture() =>
        (layer.debugLayer!.firstChild! as PictureLayer).picture;
    final recorded = picture();
    expect(recorded, isNotNull);

    covered.value = true;
    await tester.pump();
    expect(offstage.offstage, isTrue);
    expect(layer.debugLayer!.attached, isFalse, reason: 'not composited');
    final bg = _tokens(Brightness.dark).bg;
    final bytes = await boundaryBytes(tester, find.byKey(_subject), ratio);
    for (var i = 0; i < bytes.length; i += 4) {
      if (bytes[i] != (bg.r * 255).round() ||
          bytes[i + 1] != (bg.g * 255).round() ||
          bytes[i + 2] != (bg.b * 255).round()) {
        fail('pixel ${i ~/ 4} is not the background');
      }
    }

    covered.value = false;
    await tester.pump();
    expect(offstage.offstage, isFalse);
    expect(layer.debugLayer!.attached, isTrue);
    expect(
      picture(),
      same(recorded),
      reason: 'the kept layer is shown again, not repainted',
    );
    await _expectEqual(tester, ratio, 'shown again');
    await tester.pumpWidget(const SizedBox());
  });
}

// ── The painters as they were at 75e47f41 ───────────────────────────────────

class _ReferenceDots extends CustomPainter {
  const _ReferenceDots(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    for (double y = 0; y < size.height; y += 24) {
      for (double x = 0; x < size.width; x += 24) {
        canvas.drawRect(Rect.fromLTWH(x, y, 1.5, 1.5), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_ReferenceDots oldDelegate) => oldDelegate.color != color;
}

/// The reference glyph field's recordings, disposed when a test ends.
class _Pictures {
  final _all = <ui.Picture>[];

  void dispose() {
    for (final picture in _all) {
      picture.dispose();
    }
  }
}

/// The glyph field, recorded on every paint (the canvas holds the same
/// recording per size, colour and font generation).
class _ReferenceAscii extends CustomPainter {
  _ReferenceAscii(this.color, this._pictures);

  final Color color;
  final _Pictures _pictures;

  @override
  void paint(Canvas canvas, Size size) {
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
    final picture = recorder.endRecording();
    _pictures._all.add(picture);
    canvas.drawPicture(picture);
  }

  @override
  bool shouldRepaint(_ReferenceAscii oldDelegate) => oldDelegate.color != color;
}
