import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/util/reduced_motion.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets("iOS' Reduce Motion stills the app, also while it is open", (
    tester,
  ) async {
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    late bool still;
    await tester.pumpWidget(
      ReducedMotionQuery(
        child: Builder(
          builder: (context) {
            still = MediaQuery.disableAnimationsOf(context);
            return const SizedBox();
          },
        ),
      ),
    );
    expect(still, isFalse);
    const page = SurfacePageTransitionsBuilder();
    expect(page.transitionDuration, isNot(Duration.zero));

    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(reduceMotion: true);
    await tester.pump();
    expect(still, isTrue);
    expect(page.transitionDuration, Duration.zero);

    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures();
    await tester.pump();
    expect(still, isFalse);
  });
}
