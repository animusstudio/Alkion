import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/motion.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _frame = Duration(microseconds: 8333);
const _page = Key('pushed-page');
const _height = 800.0;

Future<void> _push(WidgetTester tester) async {
  tester.view.physicalSize = const Size(400, _height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildTheme(Brightness.dark, accents[0]),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const Scaffold(
                  body: SizedBox.expand(
                    key: _page,
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: TextField(),
                    ),
                  ),
                ),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pump();
}

double _opacity(WidgetTester tester) => tester
    .widget<FadeTransition>(
      find
          .ancestor(
            of: find.byKey(_page, skipOffstage: false),
            matching: find.byType(FadeTransition, skipOffstage: false),
          )
          .first,
    )
    .opacity
    .value;

double _rise(WidgetTester tester) =>
    tester.getTopLeft(find.byKey(_page, skipOffstage: false)).dy;

void _pop(WidgetTester tester) =>
    Navigator.of(tester.element(find.byKey(_page, skipOffstage: false))).pop();

void main() {
  test('every platform pushes pages with the one builder', () {
    for (final brightness in Brightness.values) {
      final theme = buildTheme(brightness, accents[0]);
      for (final platform in TargetPlatform.values) {
        expect(
          theme.pageTransitionsTheme.builders[platform],
          isA<SurfacePageTransitionsBuilder>(),
        );
      }
      // Built once and cached: the same theme comes back.
      expect(buildTheme(brightness, accents[0]), same(theme));
    }
  });

  testWidgets('a page enters on the surface curve over slow', (tester) async {
    await _push(tester);
    final under = tester.getTopLeft(find.text('open'));
    expect(_opacity(tester), 0);
    await tester.pump(_frame);
    // At most 11 % of the way in on its first frame.
    final first = _opacity(tester);
    expect(first, inInclusiveRange(0.0, 0.11));
    expect(_rise(tester), closeTo(.06 * _height * (1 - first), .5));
    await tester.pump(Motion.slow ~/ 2 - _frame);
    final half = Motion.surfaceCurve.transform(.5);
    expect(_opacity(tester), closeTo(half, .01));
    expect(_rise(tester), closeTo(.06 * _height * (1 - half), .5));
    // The page underneath stays where it is.
    expect(tester.getTopLeft(find.text('open')), under);
    await tester.pump(Motion.slow ~/ 2);
    expect(_opacity(tester), 1);
    expect(_rise(tester), 0);
    await tester.pump(_frame);
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('a page leaves at once on the exit curve over base', (
    tester,
  ) async {
    await _push(tester);
    await tester.pumpAndSettle();
    _pop(tester);
    await tester.pump();
    final first = _opacity(tester);
    await tester.pump(_frame);
    final second = _opacity(tester);
    expect(first, 1);
    expect(second, lessThan(.9));
    expect(_rise(tester), greaterThan(1));
    await tester.pump(Motion.base ~/ 2 - _frame);
    expect(_opacity(tester), closeTo(1 - Motion.curve.transform(.5), .01));
    await tester.pump(Motion.base ~/ 2 + _frame);
    expect(find.byKey(_page, skipOffstage: false), findsNothing);
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('under reduced motion a page comes and goes in one frame', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        FakeAccessibilityFeatures.allOn;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await _push(tester);
    expect(_rise(tester), 0);
    expect(_opacity(tester), 1);
    expect(tester.hasRunningAnimations, isFalse);
    _pop(tester);
    await tester.pump();
    expect(find.byKey(_page, skipOffstage: false), findsNothing);
    expect(tester.hasRunningAnimations, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a page keeps its state when reduced motion changes', (
    tester,
  ) async {
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await _push(tester);
    await tester.pump(Motion.slow);
    final field = find.byType(TextField, skipOffstage: false);
    await tester.enterText(field, 'kept');
    final state = tester.state(field);
    for (final features in [
      FakeAccessibilityFeatures.allOn,
      const FakeAccessibilityFeatures(),
    ]) {
      tester.platformDispatcher.accessibilityFeaturesTestValue = features;
      await tester.pump();
      expect(tester.state(field), same(state));
      expect(find.text('kept'), findsOneWidget);
      expect(_opacity(tester), 1);
      expect(_rise(tester), 0);
    }
  });
}
