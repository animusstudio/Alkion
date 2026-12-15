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
///
/// [isScrollControlled] false caps the sheet at 9/16 of the screen, for a
/// short menu whose rows scroll beyond that.
///
/// A sheet that moves itself inside the route (one that drags itself so it
/// can ask before closing) passes [ownSurface] and wraps its content in
/// [WSheetSurface], the same shape, so the surface moves with it.
Future<T?> showWSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool tall = false,
  bool useSafeArea = true,
  bool isDismissible = true,
  bool enableDrag = true,
  bool isScrollControlled = true,
  bool ownSurface = false,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: isScrollControlled,
    useSafeArea: useSafeArea,
    isDismissible: isDismissible,
    enableDrag: enableDrag,
    backgroundColor: ownSurface ? Colors.transparent : context.tokens.surface,
    barrierColor: context.tokens.overlay,
    elevation: 0,
    clipBehavior: Clip.antiAlias,
    shape: _shape,
    sheetAnimationStyle: Motion.sheetStyle(context, tall: tall),
    builder: (context) => RepaintBoundary(child: builder(context)),
  );
}

const _shape = RoundedRectangleBorder(
  borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.sheet)),
);

/// The sheet's surface and shape, for a [showWSheet] with `ownSurface`.
class WSheetSurface extends StatelessWidget {
  const WSheetSurface({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: ShapeDecoration(color: context.tokens.surface, shape: _shape),
    child: child,
  );
}
