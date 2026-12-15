import 'package:flutter/material.dart';
import 'press_feedback.dart';
import 'tokens.dart';
import 'typography.dart';

/// Themes already built, by brightness and accent, oldest first.
final _themes = <(Brightness, Color), ThemeData>{};

/// How many themes [buildTheme] keeps: one per brightness and offered accent.
/// A colour outside [accents] (a test, an older stored value) evicts the
/// oldest theme instead of growing the cache.
@visibleForTesting
final themeCacheLimit = Brightness.values.length * accents.length;

/// Empties the theme cache, so a test starts from no built themes.
@visibleForTesting
void clearThemeCache() => _themes.clear();

/// The [ThemeData] for [brightness] and [accent], with [WorkoutTokens] wired
/// as a [ThemeExtension]. Material's text theme is
/// [WorkoutType.spaceTextTheme].
///
/// Equal arguments return the identical instance. Two separately built
/// themes are never equal (component themes hold closures), and
/// `MaterialApp` animates between unequal themes, so a new instance for the
/// same inputs would replay the theme change.
ThemeData buildTheme(Brightness brightness, Color accent) {
  final key = (brightness, accent);
  final cached = _themes[key];
  if (cached != null) return cached;
  final theme = _themes[key] = _createTheme(brightness, accent);
  if (_themes.length > themeCacheLimit) _themes.remove(_themes.keys.first);
  return theme;
}

ThemeData _createTheme(Brightness brightness, Color accent) {
  final tokens = brightness == Brightness.dark
      ? WorkoutTokens.dark(accent)
      : WorkoutTokens.light(accent);

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    scaffoldBackgroundColor: tokens.bg,
    extensions: [tokens],
    textTheme: WorkoutType.spaceTextTheme,
    // One press state (see press_feedback.dart): no ripple, a neutral
    // highlight while pressed or hovered, the accent for keyboard focus.
    splashFactory: NoSplash.splashFactory,
    splashColor: Colors.transparent,
    highlightColor: pressHighlight(tokens),
    hoverColor: pressHighlight(tokens),
    focusColor: focusHighlight(tokens),
    colorScheme: ColorScheme(
      brightness: brightness,
      primary: tokens.action,
      onPrimary: tokens.onAction,
      secondary: tokens.accentText,
      onSecondary: brightness == Brightness.dark ? tokens.bg : tokens.surface,
      tertiary: tokens.info,
      onTertiary: brightness == Brightness.dark ? tokens.bg : tokens.surface,
      surfaceContainerLowest: tokens.sunken,
      surfaceContainerLow: tokens.surface,
      surfaceContainer: tokens.surface,
      surfaceContainerHigh: tokens.surface2,
      surfaceContainerHighest: tokens.surface3,
      onSurfaceVariant: tokens.dim,
      outline: tokens.lineStrong,
      outlineVariant: tokens.line,
      shadow: Colors.black,
      scrim: tokens.overlay,
      error: tokens.danger,
      onError: brightness == Brightness.dark ? tokens.bg : tokens.surface,
      surface: tokens.surface,
      onSurface: tokens.text,
    ),
    chipTheme: ChipThemeData(
      color: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.disabled)) return tokens.surface;
        if (states.contains(WidgetState.selected)) return tokens.text;
        return tokens.surface;
      }),
      labelStyle: WorkoutType.body(
        size: 13,
        color: WidgetStateColor.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? tokens.dim
              : states.contains(WidgetState.selected)
              ? tokens.bg
              : tokens.dim,
        ),
      ),
      checkmarkColor: tokens.bg,
      side: WidgetStateBorderSide.resolveWith(
        (states) => BorderSide(
          color: states.contains(WidgetState.focused)
              ? tokens.focus
              : states.contains(WidgetState.selected)
              ? tokens.text
              : tokens.line,
          width: states.contains(WidgetState.focused) ? 2 : 1,
        ),
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.control),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 48),
        textStyle: WorkoutType.body(weight: FontWeight.w500),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.control),
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: tokens.text,
        minimumSize: const Size(48, 48),
        textStyle: WorkoutType.body(weight: FontWeight.w500),
        side: BorderSide(color: tokens.lineStrong),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.control),
        ),
      ).copyWith(overlayColor: pressOverlay(tokens)),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: tokens.text,
        minimumSize: const Size(48, 48),
        textStyle: WorkoutType.body(weight: FontWeight.w500),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.control),
        ),
      ).copyWith(overlayColor: pressOverlay(tokens)),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(overlayColor: pressOverlay(tokens)),
    ),
    // Every SnackBar floats as a flat card like the app's other cards: a
    // `surface2` fill with a 1dp `line` border. It is dismissed sideways,
    // never down, which would collide with Android's one-handed mode.
    // `showWToast` adds the glyph, tap to hide, the danger border for errors
    // and the tab-bar clearance.
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: tokens.surface2,
      contentTextStyle: WorkoutType.body(size: 14, color: tokens.text),
      actionTextColor: tokens.accentText,
      disabledActionTextColor: tokens.dim,
      closeIconColor: tokens.text,
      elevation: 0,
      insetPadding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      dismissDirection: DismissDirection.horizontal,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.panel),
        side: BorderSide(color: tokens.line),
      ),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: tokens.text),
    inputDecorationTheme: InputDecorationTheme(
      floatingLabelStyle: WidgetStateTextStyle.resolveWith(
        (states) => TextStyle(
          color:
              states.contains(WidgetState.focused) &&
                  !states.contains(WidgetState.error)
              ? tokens.focus
              : null,
        ),
      ),
      // A state-resolved `border` (not `focusedBorder`) so a site that sets
      // its own `border:` replaces it entirely and stays borderless.
      border: WidgetStateInputBorder.resolveWith(
        (states) => OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.control),
          borderSide:
              states.contains(WidgetState.focused) &&
                  !states.contains(WidgetState.error)
              ? BorderSide(color: tokens.focus, width: 2)
              : BorderSide(color: tokens.lineStrong),
        ),
      ),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: tokens.focus,
      selectionHandleColor: tokens.focus,
      selectionColor: tokens.focus.withValues(alpha: 0.35),
    ),
  );
}

/// Convenience extension so any widget can write `context.tokens`.
///
/// Falls back to [WorkoutTokens.dark] with the default health coral accent when the
/// theme extension is not present (e.g. in widget tests that use plain
/// [MaterialApp] without [buildTheme]).
extension ThemeTokens on BuildContext {
  WorkoutTokens get tokens =>
      Theme.of(this).extension<WorkoutTokens>() ??
      WorkoutTokens.dark(defaultWorkoutAccent);
}
