import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:alkion/theme/typography.dart';

import '../support/app_fonts.dart';

/// The styles the helpers produced when each call built a full style through
/// the font package. [WorkoutType] must equal these field by field.
abstract final class _Reference {
  static TextStyle display({
    double size = 28,
    FontWeight weight = FontWeight.w500,
    Color? color,
    double? letterSpacing,
  }) => GoogleFonts.spaceGrotesk(
    fontSize: size,
    fontWeight: weight.value <= FontWeight.w400.value
        ? FontWeight.w400
        : FontWeight.w500,
    color: color,
    letterSpacing: letterSpacing ?? (size * -0.02),
    height: size >= 36 ? 1.1 : 1.25,
  );

  static TextStyle body({
    double size = 15,
    FontWeight weight = FontWeight.w400,
    Color? color,
    double? letterSpacing,
  }) => GoogleFonts.spaceGrotesk(
    fontSize: size,
    fontWeight: weight.value <= FontWeight.w400.value
        ? FontWeight.w400
        : FontWeight.w500,
    color: color,
    letterSpacing: letterSpacing,
    height: 1.4,
  );

  static TextStyle mono({
    double size = 12,
    FontWeight weight = FontWeight.w400,
    Color? color,
    double? letterSpacing,
  }) => GoogleFonts.spaceMono(
    fontFeatures: const [FontFeature.tabularFigures()],
    fontSize: size,
    fontWeight: FontWeight.w400,
    color: color,
    letterSpacing: letterSpacing,
    height: 1.4,
  );
}

typedef _Helper =
    TextStyle Function({
      double size,
      FontWeight weight,
      Color? color,
      double? letterSpacing,
    });

/// Every field a `TextStyle` carries, by name.
Map<String, Object?> _fields(TextStyle s) => {
  'inherit': s.inherit,
  'color': s.color,
  'backgroundColor': s.backgroundColor,
  'fontSize': s.fontSize,
  'fontWeight': s.fontWeight,
  'fontStyle': s.fontStyle,
  'letterSpacing': s.letterSpacing,
  'wordSpacing': s.wordSpacing,
  'textBaseline': s.textBaseline,
  'height': s.height,
  'leadingDistribution': s.leadingDistribution,
  'locale': s.locale,
  'foreground': s.foreground,
  'background': s.background,
  'shadows': s.shadows,
  'fontFeatures': s.fontFeatures,
  'fontVariations': s.fontVariations,
  'decoration': s.decoration,
  'decorationColor': s.decorationColor,
  'decorationStyle': s.decorationStyle,
  'decorationThickness': s.decorationThickness,
  'fontFamily': s.fontFamily,
  'fontFamilyFallback': s.fontFamilyFallback,
  'overflow': s.overflow,
};

const _sizes = <double>[
  8,
  11,
  12,
  13,
  14,
  15,
  16,
  18,
  20,
  22,
  24,
  28,
  32,
  35.9,
  36,
  40,
  48,
];
const _colors = <Color?>[null, Color(0xFFE8E8E8), Color(0x80FF5A1F)];
const _spacings = <double?>[null, 0, 1.5, -0.5];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(preloadAppFonts);

  var compared = 0;

  void expectSame(TextStyle actual, TextStyle expected, String label) {
    compared++;
    final actualFields = _fields(actual);
    final expectedFields = _fields(expected);
    for (final name in expectedFields.keys) {
      expect(actualFields[name], expectedFields[name], reason: '$label $name');
    }
    expect(actual, expected, reason: label);
  }

  void compareHelper(String name, _Helper actual, _Helper expected) {
    expectSame(actual(), expected(), '$name()');
    for (final size in _sizes) {
      for (final weight in FontWeight.values) {
        for (final color in _colors) {
          for (final spacing in _spacings) {
            expectSame(
              actual(
                size: size,
                weight: weight,
                color: color,
                letterSpacing: spacing,
              ),
              expected(
                size: size,
                weight: weight,
                color: color,
                letterSpacing: spacing,
              ),
              '$name size $size weight ${weight.value} color $color '
              'spacing $spacing',
            );
          }
        }
      }
    }
  }

  test('display equals the full style for every argument combination', () {
    compareHelper('display', WorkoutType.display, _Reference.display);
  });

  test('body equals the full style for every argument combination', () {
    compareHelper('body', WorkoutType.body, _Reference.body);
  });

  test('mono equals the full style for every argument combination', () {
    compareHelper('mono', WorkoutType.mono, _Reference.mono);
  });

  test('a single argument keeps the other defaults', () {
    expectSame(
      WorkoutType.display(size: 36),
      _Reference.display(size: 36),
      'd',
    );
    expectSame(WorkoutType.body(size: 13), _Reference.body(size: 13), 'b');
    expectSame(WorkoutType.mono(size: 10), _Reference.mono(size: 10), 'm');
    expectSame(
      WorkoutType.body(weight: FontWeight.w700),
      _Reference.body(weight: FontWeight.w700),
      'b700',
    );
  });

  test('every style comes from three base styles', () {
    final bases = <List<String>?>{};
    final styles = <TextStyle>[
      for (final size in _sizes)
        for (final weight in FontWeight.values) ...[
          WorkoutType.display(size: size, weight: weight),
          WorkoutType.body(size: size, weight: weight),
          WorkoutType.mono(size: size, weight: weight),
        ],
    ];
    for (final style in styles) {
      bases.add(style.fontFamilyFallback);
    }
    // The family list is created when a base style is built and passed
    // through every copy; a style built afresh would carry a new list.
    expect(
      bases.where((b) => b != null).toSet().length,
      3,
      reason: 'Space Grotesk 400, Space Grotesk 500 and Space Mono 400',
    );
  });

  tearDownAll(() {
    // ignore: avoid_print
    print('typography combinations compared: $compared');
  });
}
