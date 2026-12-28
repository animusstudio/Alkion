import 'dart:ui' show AccessibilityFeatures;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Whether the device asks for less motion. Flutter reports iOS' Reduce Motion
/// apart from Android's "remove animations"; Alkion treats them alike.
bool reducesMotion(AccessibilityFeatures features) =>
    features.disableAnimations || features.reduceMotion;

/// The app's binding, the one place where Reduce Motion becomes
/// [MediaQueryData.disableAnimations] for every screen and, through
/// [disableAnimations], for the controllers inside Flutter's own widgets.
final class AlkionBinding extends WidgetsFlutterBinding {
  static bool _made = false;

  /// Makes it unless there is a binding, such as that of a test.
  static void ensureInitialized() {
    var exists = _made;
    assert(() {
      exists = BindingBase.debugBindingType() != null;
      return true;
    }());
    if (exists) return;
    AlkionBinding();
    _made = true;
  }

  @override
  bool get disableAnimations =>
      super.disableAnimations || reducesMotion(accessibilityFeatures);

  @override
  Widget wrapWithDefaultView(Widget rootWidget) =>
      super.wrapWithDefaultView(ReducedMotionQuery(child: rootWidget));
}

/// Gives [child] the [MediaQuery] around it with `disableAnimations` as
/// [reducesMotion] has it, also when the switch changes while the app is open.
class ReducedMotionQuery extends StatefulWidget {
  const ReducedMotionQuery({super.key, required this.child});

  final Widget child;

  @override
  State<ReducedMotionQuery> createState() => _ReducedMotionQueryState();
}

class _ReducedMotionQueryState extends State<ReducedMotionQuery>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  // Reduce Motion is no part of the MediaQuery above, which stays as it is.
  @override
  void didChangeAccessibilityFeatures() => setState(() {});

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MediaQuery(
    data: MediaQuery.of(context).copyWith(
      disableAnimations: reducesMotion(
        View.of(context).platformDispatcher.accessibilityFeatures,
      ),
    ),
    child: widget.child,
  );
}
