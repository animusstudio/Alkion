import 'package:flutter/material.dart';
import 'tokens.dart';

/// One press state for the whole app.
///
/// Pressing or hovering any row, tab or button shows a neutral highlight (the
/// text colour at low alpha) and never a spreading ripple or an accent tint.
/// The accent marks keyboard focus only. [buildTheme] applies this to every
/// `InkWell`/`InkResponse` and to the text, outlined and icon button themes;
/// a button that sets its own `foregroundColor` gets a derived overlay from it
/// that beats the theme, so such a site adds
/// `.copyWith(overlayColor: pressOverlay(tokens))` instead of tinting.

/// Alpha of the neutral highlight on press and hover.
const double pressHighlightAlpha = .075;

/// Alpha of the accent focus indication.
const double focusHighlightAlpha = .16;

/// The neutral highlight shown while pressed or hovered.
Color pressHighlight(WorkoutTokens tokens) =>
    tokens.text.withValues(alpha: pressHighlightAlpha);

/// The accent indication of keyboard focus.
Color focusHighlight(WorkoutTokens tokens) =>
    tokens.focus.withValues(alpha: focusHighlightAlpha);

/// Button overlay: pressed and hovered are neutral, focused is the accent
/// focus colour, rest is none. Same precedence as Material's own overlays.
WidgetStateProperty<Color?> pressOverlay(WorkoutTokens tokens) {
  final press = pressHighlight(tokens);
  final focus = focusHighlight(tokens);
  return WidgetStateProperty.resolveWith<Color?>((states) {
    if (states.contains(WidgetState.pressed) ||
        states.contains(WidgetState.hovered)) {
      return press;
    }
    if (states.contains(WidgetState.focused)) return focus;
    return null;
  });
}
