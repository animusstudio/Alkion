import 'dart:math' as math;

import 'package:alkion/theme/workout_canvas.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/pixel_capture.dart';
import '../support/wave_canvas.dart';

// What the canvas draws, dot by dot, against the field written out in Dart:
// the shape, the threshold, the three levels of a dot, the strength over the
// height, and the page colour between the dots.

const _subject = Key('subject');

double _mod(double v, double by) => v - (v / by).floorToDouble() * by;
double _permute(double v) => _mod((34 * v + 10) * v, 289);

double _corner(double i, double j, double x, double y) {
  final h = _permute(_permute(_mod(i, 289)) + _mod(j, 289)).round();
  return (h & 1 == 1 ? x : -x) + (h & 2 == 2 ? y : -y);
}

double _noise(double x, double y) {
  final i = x.floorToDouble(), j = y.floorToDouble();
  final a = x - i, b = y - j;
  double fade(double t) => t * t * t * (t * (t * 6 - 15) + 10);
  double mix(double p, double q, double t) => p + (q - p) * t;
  return mix(
    mix(_corner(i, j, a, b), _corner(i + 1, j, a - 1, b), fade(a)),
    mix(
      _corner(i, j + 1, a, b - 1),
      _corner(i + 1, j + 1, a - 1, b - 1),
      fade(a),
    ),
    fade(b),
  );
}

double _waves(double x, double y) =>
    _noise(x, y).abs() +
    .5 * _noise(x * 2.1, y * 2.1).abs() +
    .25 * _noise(x * 4.3, y * 4.3).abs();

const _order = [
  [0, 32, 8, 40, 2, 34, 10, 42],
  [48, 16, 56, 24, 50, 18, 58, 26],
  [12, 44, 4, 36, 14, 46, 6, 38],
  [60, 28, 52, 20, 62, 30, 54, 22],
  [3, 35, 11, 43, 1, 33, 9, 41],
  [51, 19, 59, 27, 49, 17, 57, 25],
  [15, 47, 7, 39, 13, 45, 5, 37],
  [63, 31, 55, 23, 61, 29, 53, 21],
];

/// The share of the ink in the dot at ([column], [row]).
double _dot(int column, int row, int rows, double cell, WaveLevel level) {
  final t = WaveField.position;
  final strength = level.strengthAt(row / rows);
  final x = column * cell / 230, y = row * cell / 230;
  final warp = 1.1 * _waves(x + .6 * t, y - .35 * t);
  final wave =
      (1.25 * _waves(x + warp - .2 * t, y + warp) - .22) *
      (.35 + .65 * strength);
  if (wave <= (_order[row % 8][column % 8] + .5) / 64) return 0;
  return strength *
      (wave > .55
          ? 1
          : wave > .3
          ? .75
          : .5);
}

void main() {
  const size = Size(207, 303);
  for (final (level, brightness, dpr, before) in [
    (WaveLevel.home, Brightness.dark, 1.0, null),
    (WaveLevel.home, Brightness.light, 2.625, null),
    (WaveLevel.live, Brightness.dark, 2.625, null),
    (WaveLevel.page, Brightness.dark, 3.0, null),
    // From a pixel ratio with as many dots, as far apart, but smaller.
    (WaveLevel.home, Brightness.dark, 1.25, 1.249),
  ]) {
    testWidgets('${level.name} ${brightness.name} @$dpr draws the field', (
      tester,
    ) async {
      await installWaves(tester);
      final tokens = tokensOf(brightness);
      Widget subject(double dpr) => MediaQuery(
        data: MediaQueryData(devicePixelRatio: dpr),
        child: Theme(
          data: ThemeData(extensions: [tokens]),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Align(
              alignment: Alignment.topLeft,
              child: RepaintBoundary(
                key: _subject,
                child: SizedBox.fromSize(
                  size: size,
                  child: WorkoutCanvas(
                    level: level,
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      if (before != null) await tester.pumpWidget(subject(before));
      await tester.pumpWidget(subject(dpr));
      final bytes = await boundaryBytes(tester, find.byKey(_subject), dpr);
      final stride = (size.width * dpr).ceil();
      Color at(int x, int y) {
        final i = (y * stride + x) * 4;
        return Color.fromARGB(255, bytes[i], bytes[i + 1], bytes[i + 2]);
      }

      final pitch = (3 * dpr).round(), dot = (2 * dpr).round();
      final columns = (size.width * dpr / pitch).ceil();
      final rows = (size.height * dpr / pitch).ceil();
      final peak = brightness == Brightness.dark
          ? level.peak
          : math.min(level.peak, .09);
      var dots = 0, wrong = 0, lit = 0;
      for (var row = 0; row < rows - 1; row++) {
        for (var column = 0; column < columns - 1; column++) {
          final share = _dot(column, row, rows, pitch / dpr, level);
          final color = Color.alphaBlend(
            tokens.text.withValues(alpha: share * peak),
            tokens.bg,
          );
          bool matches(Color shown) =>
              (shown.r - color.r).abs() < .012 &&
              (shown.g - color.g).abs() < .012 &&
              (shown.b - color.b).abs() < .012;
          final x = column * pitch, y = row * pitch;
          dots++;
          if (share > 0) lit++;
          // The dot's first and last pixels.
          if (!matches(at(x, y)) || !matches(at(x + dot - 1, y + dot - 1))) {
            wrong++;
          }
          // The page between the dots.
          expect(at(x + dot, y), tokens.bg);
          expect(at(x, y + pitch - 1), tokens.bg);
        }
      }
      expect(lit, greaterThan(dots ~/ 20));
      // A value on a threshold may fall either way in the shader's floats.
      expect(wrong, lessThan(dots ~/ 200));
      await tester.pumpWidget(const SizedBox());
    });
  }
}
