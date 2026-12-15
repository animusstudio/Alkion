import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/motion.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/widgets/w_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _frame = Duration(microseconds: 8333);
const _content = Key('sheet-content');
const _screenHeight = 800.0;

Future<void> _open(
  WidgetTester tester, {
  required double height,
  required bool tall,
}) async {
  tester.view.physicalSize = const Size(400, _screenHeight);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildTheme(Brightness.dark, accents[0]),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showWSheet<void>(
              context,
              tall: tall,
              useSafeArea: false,
              builder: (_) => SizedBox(
                key: _content,
                height: height,
                width: double.infinity,
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  // The route's first frame: the animation is still at zero.
  await tester.pump();
}

double _top(WidgetTester tester) => tester.getTopLeft(find.byKey(_content)).dy;

/// How far the sheet has come in, 0 off screen and 1 at rest.
double _progress(WidgetTester tester, double height) =>
    1 - (_top(tester) - (_screenHeight - height)) / height;

void _close(WidgetTester tester) =>
    Navigator.of(tester.element(find.byKey(_content))).pop();

void main() {
  for (final tall in [false, true]) {
    final name = tall ? 'tall' : 'compact';
    final height = tall ? 500.0 : 200.0;
    final enter = tall ? Motion.slow : Motion.base;
    final exit = tall ? Motion.base : Motion.fast;

    group('$name sheet', () {
      testWidgets('travels at most 11 % in its first frame', (tester) async {
        await _open(tester, height: height, tall: tall);
        expect(_progress(tester, height), closeTo(0, 1e-6));
        await tester.pump(_frame);
        expect(_progress(tester, height), inInclusiveRange(0.0, 0.11));
        await tester.pumpAndSettle();
      });

      testWidgets('enters on the surface curve over its duration', (
        tester,
      ) async {
        await _open(tester, height: height, tall: tall);
        final trace = <double>[];
        var elapsed = Duration.zero;
        while (elapsed < enter) {
          await tester.pump(_frame);
          elapsed += _frame;
          trace.add(_progress(tester, height));
        }
        // Moves forward every frame and has not stopped before the end.
        for (var i = 1; i < trace.length; i++) {
          expect(trace[i], greaterThanOrEqualTo(trace[i - 1]));
        }
        await tester.pumpAndSettle();
        expect(_progress(tester, height), closeTo(1, 1e-6));

        // Half way through the duration it is where the curve says.
        await tester.pumpWidget(const SizedBox());
        await _open(tester, height: height, tall: tall);
        await tester.pump(enter ~/ 2);
        expect(
          _progress(tester, height),
          closeTo(Motion.surfaceCurve.transform(.5), .01),
        );
        await tester.pump(enter ~/ 2);
        expect(_progress(tester, height), closeTo(1, 1e-6));
        await tester.pump(_frame);
        expect(tester.hasRunningAnimations, isFalse);
      });

      testWidgets('leaves on the exit curve over its duration', (tester) async {
        await _open(tester, height: height, tall: tall);
        await tester.pumpAndSettle();
        _close(tester);
        await tester.pump();
        // It has moved by the second frame of its exit.
        await tester.pump(_frame);
        final second = _progress(tester, height);
        expect(second, lessThan(1));
        await tester.pump(exit ~/ 2 - _frame);
        expect(
          _progress(tester, height),
          closeTo(1 - Motion.curve.transform(.5), .01),
        );
        await tester.pump(exit ~/ 2 + _frame);
        expect(find.byKey(_content), findsNothing);
      });
    });
  }

  testWidgets('has one shape and one barrier', (tester) async {
    await _open(tester, height: 200, tall: false);
    await tester.pumpAndSettle();
    final material = tester.widget<Material>(
      find.ancestor(of: find.byKey(_content), matching: find.byType(Material)),
    );
    final tokens = Theme.of(
      tester.element(find.byKey(_content)),
    ).extension<WorkoutTokens>()!;
    expect(material.color, tokens.surface);
    expect(
      material.shape,
      const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(AppRadius.sheet),
        ),
      ),
    );
    final barrier = tester.widget<ModalBarrier>(find.byType(ModalBarrier).last);
    expect(barrier.color, tokens.overlay);
  });

  testWidgets('a sheet with its own surface paints the same shape', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.dark, accents[0]),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showWSheet<void>(
                context,
                ownSurface: true,
                builder: (_) => const WSheetSurface(
                  child: SizedBox(key: _content, height: 200),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    final tokens = Theme.of(
      tester.element(find.byKey(_content)),
    ).extension<WorkoutTokens>()!;
    expect(
      tester.widget<BottomSheet>(find.byType(BottomSheet)).backgroundColor,
      Colors.transparent,
    );
    final surface = tester.widget<DecoratedBox>(
      find.descendant(
        of: find.byType(WSheetSurface),
        matching: find.byType(DecoratedBox),
      ),
    );
    expect(
      surface.decoration,
      ShapeDecoration(
        color: tokens.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppRadius.sheet),
          ),
        ),
      ),
    );
    final barrier = tester.widget<ModalBarrier>(find.byType(ModalBarrier).last);
    expect(barrier.color, tokens.overlay);
  });

  group('under reduced motion', () {
    testWidgets('opens and closes in one frame with no ticker left', (
      tester,
    ) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures.allOn;
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      await _open(tester, height: 500, tall: true);
      await tester.pump(_frame);
      expect(_progress(tester, 500), closeTo(1, 1e-6));
      expect(tester.hasRunningAnimations, isFalse);

      _close(tester);
      await tester.pump();
      await tester.pump(_frame);
      expect(find.byKey(_content), findsNothing);
      expect(tester.hasRunningAnimations, isFalse);
      expect(tester.takeException(), isNull);
    });
  });
}
