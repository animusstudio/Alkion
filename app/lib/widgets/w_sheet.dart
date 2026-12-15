import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/tokens.dart';

/// The one modal bottom sheet: one shape, one barrier and one timing.
///
/// A compact sheet takes [Motion.base] in and [Motion.fast] out; a [tall]
/// one (about half the screen or more) takes [Motion.slow] in and
/// [Motion.base] out. Both enter on [Motion.surfaceCurve] and leave on
/// [Motion.exitCurve]. Under reduced motion it opens and closes in one frame.
///
/// The sheet never resizes while it slides: [builder] has to lay out at its
/// final height from its first frame, or show a placeholder of fixed size.
Future<T?> showWSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool tall = false,
  bool useSafeArea = true,
  bool isDismissible = true,
  bool enableDrag = true,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: useSafeArea,
    isDismissible: isDismissible,
    enableDrag: enableDrag,
    backgroundColor: context.tokens.surface,
    barrierColor: context.tokens.overlay,
    elevation: 0,
    clipBehavior: Clip.antiAlias,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(AppRadius.sheet),
      ),
    ),
    sheetAnimationStyle: Motion.sheetStyle(context, tall: tall),
    builder: (context) => RepaintBoundary(child: builder(context)),
  );
}
