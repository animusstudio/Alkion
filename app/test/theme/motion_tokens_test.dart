import 'package:alkion/theme/motion.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<AnimationStyle> _style(
  WidgetTester tester,
  AnimationStyle Function(BuildContext) read, {
  bool reduced = false,
}) async {
  late AnimationStyle style;
  await tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData(disableAnimations: reduced),
      child: Builder(
        builder: (context) {
          style = read(context);
          return const SizedBox();
        },
      ),
    ),
  );
  return style;
}

void main() {
  test('the pace is unchanged', () {
    expect(Motion.fast, const Duration(milliseconds: 120));
    expect(Motion.base, const Duration(milliseconds: 200));
    expect(Motion.slow, const Duration(milliseconds: 300));
    expect(Motion.curve, const Cubic(0.23, 1, 0.32, 1));
  });

  test('the new tokens carry the planned values', () {
    expect(Motion.surfaceCurve, const Cubic(0.32, 0.72, 0, 1));
    expect(Motion.tick.inMicroseconds, 33333);
    expect(Motion.stagger, const Duration(milliseconds: 30));
    expect(Motion.grace, const Duration(milliseconds: 100));
  });

  test('a tick is four frames at 120 Hz and the grace about three ticks', () {
    expect(Motion.tick.inMicroseconds, closeTo(4 * 1e6 / 120, 1));
    expect(
      Motion.grace.inMicroseconds / Motion.tick.inMicroseconds,
      closeTo(3, .01),
    );
  });

  test('the exit curve is the shared curve flipped', () {
    for (final t in [0.0, .1, .25, .5, .75, .9, 1.0]) {
      expect(
        Motion.exitCurve.transform(t),
        closeTo(1 - Motion.curve.transform(1 - t), 1e-9),
      );
    }
    // It leaves at once: no dead start.
    expect(Motion.exitCurve.transform(.05), lessThan(.95));
  });

  test('the surface curve starts gentler than the shared curve', () {
    const frame = 1 / 24; // the first 120 Hz frame of a 200 ms entrance
    expect(
      Motion.surfaceCurve.transform(frame),
      lessThan(Motion.curve.transform(frame)),
    );
  });

  testWidgets('a compact sheet takes 200 ms in and 120 ms out', (tester) async {
    final style = await _style(tester, Motion.sheetStyle);
    expect(style.duration, Motion.base);
    expect(style.reverseDuration, Motion.fast);
    expect(style.curve, Motion.surfaceCurve);
    expect(style.reverseCurve, Motion.exitCurve);
  });

  testWidgets('a tall sheet takes 300 ms in and 200 ms out', (tester) async {
    final style = await _style(tester, (c) => Motion.sheetStyle(c, tall: true));
    expect(style.duration, Motion.slow);
    expect(style.reverseDuration, Motion.base);
    expect(style.curve, Motion.surfaceCurve);
    expect(style.reverseCurve, Motion.exitCurve);
  });

  testWidgets('a sheet has no animation under reduced motion', (tester) async {
    for (final tall in [false, true]) {
      final style = await _style(
        tester,
        (c) => Motion.sheetStyle(c, tall: tall),
        reduced: true,
      );
      expect(style, AnimationStyle.noAnimation);
    }
  });

  testWidgets('the toast keeps today\'s timing', (tester) async {
    final style = await _style(tester, Motion.toast);
    expect(style.duration, Motion.base);
    expect(style.reverseDuration, Motion.base);
    expect(style.curve, isNull);
    expect(style.reverseCurve, isNull);
    final same = await _style(tester, Motion.sheet);
    expect(same.duration, style.duration);
    expect(same.reverseDuration, style.reverseDuration);
  });

  testWidgets('the toast has zero duration under reduced motion', (
    tester,
  ) async {
    final style = await _style(tester, Motion.toast, reduced: true);
    expect(style.duration, Duration.zero);
    expect(style.reverseDuration, Duration.zero);
  });
}
