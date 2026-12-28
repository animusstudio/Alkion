import 'package:flutter/material.dart';
import '../util/reduced_motion.dart';
import 'motion.dart';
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

/// One page transition on every platform.
final _pageTransitions = PageTransitionsTheme(
  builders: {
    for (final platform in TargetPlatform.values)
      platform: const SurfacePageTransitionsBuilder(),
  },
);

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
    pageTransitionsTheme: _pageTransitions,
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

/// The one transition of a pushed page: it fades in and rises from 6 % of
/// its height over [Motion.slow] on [Motion.surfaceCurve], and leaves over
/// [Motion.base] on [Motion.exitCurve]. The page underneath stays still.
///
/// A route reads the durations without a context, so reduced motion is read
/// from the platform: the page then appears and leaves in one frame, with
/// no animation left running. The page keeps the same wrapper in both
/// settings, at rest under reduced motion, so a change of the setting while
/// it is open keeps its state.
class SurfacePageTransitionsBuilder extends PageTransitionsBuilder {
  const SurfacePageTransitionsBuilder();

  static bool get _reduced => reducesMotion(
    WidgetsBinding.instance.platformDispatcher.accessibilityFeatures,
  );

  @override
  Duration get transitionDuration => _reduced ? Duration.zero : Motion.slow;

  @override
  Duration get reverseTransitionDuration =>
      _reduced ? Duration.zero : Motion.base;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return _SurfaceRise(
      animation: animation,
      still: MediaQuery.disableAnimationsOf(context),
      child: child,
    );
  }
}

class _SurfaceRise extends StatefulWidget {
  const _SurfaceRise({
    required this.animation,
    required this.still,
    required this.child,
  });

  final Animation<double> animation;

  /// Reduced motion: the page shows at rest whatever [animation] does.
  final bool still;
  final Widget child;

  @override
  State<_SurfaceRise> createState() => _SurfaceRiseState();
}

class _SurfaceRiseState extends State<_SurfaceRise> {
  static final _rise = Tween(begin: const Offset(0, .06), end: Offset.zero);
  static const _atRest = AlwaysStoppedAnimation(Offset.zero);

  late CurvedAnimation _curved = _curve(widget.animation);
  late Animation<Offset> _position = _rise.animate(_curved);

  static CurvedAnimation _curve(Animation<double> parent) => CurvedAnimation(
    parent: parent,
    curve: Motion.surfaceCurve,
    reverseCurve: Motion.exitCurve,
  );

  @override
  void didUpdateWidget(_SurfaceRise oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animation != widget.animation) {
      _curved.dispose();
      _curved = _curve(widget.animation);
      _position = _rise.animate(_curved);
    }
  }

  @override
  void dispose() {
    _curved.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: widget.still ? kAlwaysCompleteAnimation : _curved,
    child: SlideTransition(
      position: widget.still ? _atRest : _position,
      child: widget.child,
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
