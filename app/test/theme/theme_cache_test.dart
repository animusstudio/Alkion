import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// MaterialApp animates between unequal themes, and two separately built
// themes are never equal, so equal inputs must give the identical instance.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('equal brightness and accent give the identical theme', () {
    for (final brightness in Brightness.values) {
      for (final accent in accents.take(3)) {
        expect(
          identical(
            buildTheme(brightness, accent),
            buildTheme(brightness, Color(accent.toARGB32())),
          ),
          isTrue,
          reason: '$brightness $accent',
        );
      }
    }
  });

  test('a different brightness or accent gives its own theme', () {
    final dark = buildTheme(Brightness.dark, accents[0]);
    final light = buildTheme(Brightness.light, accents[0]);
    final other = buildTheme(Brightness.dark, accents[1]);
    expect(identical(dark, light), isFalse);
    expect(identical(dark, other), isFalse);
    expect(light.brightness, Brightness.light);
    expect(
      other.extension<WorkoutTokens>()!.accent,
      WorkoutTokens.dark(accents[1]).accent,
    );
  });

  test('every brightness and offered accent stays cached; one more colour '
      'evicts only the oldest theme', () {
    clearThemeCache();
    final keys = [
      for (final brightness in Brightness.values)
        for (final accent in accents) (brightness, accent),
    ];
    expect(keys, hasLength(themeCacheLimit));
    final built = {for (final (b, a) in keys) (b, a): buildTheme(b, a)};
    for (final (b, a) in keys) {
      expect(identical(buildTheme(b, a), built[(b, a)]), isTrue);
    }

    buildTheme(Brightness.dark, const Color(0xFF3D7BFF));
    final (oldestBrightness, oldestAccent) = keys.first;
    for (final (b, a) in keys.skip(1)) {
      expect(identical(buildTheme(b, a), built[(b, a)]), isTrue);
    }
    expect(
      identical(buildTheme(oldestBrightness, oldestAccent), built[keys.first]),
      isFalse,
    );
  });
}
