import 'package:alkion/theme/motion.dart';
import 'package:alkion/widgets/swap_fade.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _frame = Duration(microseconds: 8333);

/// A child that counts its own taps, so a test can see whether it kept its
/// state.
class _Counter extends StatefulWidget {
  const _Counter(this.name);
  final String name;
  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  int taps = 0;
  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: () => setState(() => taps++),
    child: SizedBox.square(dimension: 40, child: Text('${widget.name}$taps')),
  );
}

Widget _child(String name) =>
    KeyedSubtree(key: ValueKey(name), child: _Counter(name));

Widget _swap(String name, {Duration? duration, Duration? reverse}) =>
    Directionality(
      textDirection: TextDirection.ltr,
      child: SwapFade(
        duration: duration ?? Motion.base,
        reverseDuration: reverse ?? Motion.fast,
        child: _child(name),
      ),
    );

/// The shown opacity of the child [name], or 0 when it is not built.
double _shown(WidgetTester tester, String name) {
  final child = find.byKey(ValueKey(name));
  if (child.evaluate().isEmpty) return 0;
  return tester
      .widget<FadeTransition>(
        find.ancestor(of: child, matching: find.byType(FadeTransition)).first,
      )
      .opacity
      .value;
}

/// Pumps [frames] frames, checking in each one that the two children are
/// never both above half, and returns the worst frame's lower opacity.
Future<double> _trace(WidgetTester tester, int frames, String label) async {
  var worst = 0.0;
  for (var i = 0; i < frames; i++) {
    final a = _shown(tester, 'a'), b = _shown(tester, 'b');
    expect(a > .5 && b > .5, isFalse, reason: '$label, frame $i: a $a, b $b');
    final lower = a < b ? a : b;
    if (lower > worst) worst = lower;
    await tester.pump(_frame);
  }
  return worst;
}

void main() {
  testWidgets('an uninterrupted swap keeps the cross-fade timing', (
    tester,
  ) async {
    // The same swap through the framework's switcher, for reference.
    Widget reference(String name) => Directionality(
      textDirection: TextDirection.ltr,
      child: AnimatedSwitcher(
        duration: Motion.base,
        reverseDuration: Motion.fast,
        switchInCurve: Motion.curve,
        switchOutCurve: Motion.exitCurve,
        child: _child(name),
      ),
    );
    Future<List<(double, double)>> run(Widget Function(String) build) async {
      await tester.pumpWidget(build('a'));
      await tester.pumpWidget(build('b'));
      final frames = <(double, double)>[];
      for (var i = 0; i < 30; i++) {
        frames.add((_shown(tester, 'a'), _shown(tester, 'b')));
        await tester.pump(_frame);
      }
      await tester.pumpWidget(const SizedBox());
      return frames;
    }

    final expected = await run(reference);
    final actual = await run(_swap);
    for (var i = 0; i < expected.length; i++) {
      expect(actual[i].$1, closeTo(expected[i].$1, 1e-9), reason: 'out $i');
      expect(actual[i].$2, closeTo(expected[i].$2, 1e-9), reason: 'in $i');
    }
    // The old child leaves at once and is gone within fast; the new one
    // takes base.
    expect(actual[0].$1, 1);
    expect(actual[1].$1, lessThan(.8));
    expect(actual[15].$1, 0);
    expect(actual[15].$2, lessThan(1));
    expect(actual[25].$2, 1);
  });

  testWidgets('a swap reversed at any frame never shows both above half', (
    tester,
  ) async {
    // Every frame of the entrance and a little past it.
    for (var k = 1; k <= 30; k++) {
      await tester.pumpWidget(_swap('a'));
      await tester.pumpWidget(_swap('b'));
      await _trace(tester, k, 'reversed at $k, before');
      await tester.pumpWidget(_swap('a'));
      await _trace(tester, 40, 'reversed at $k, after');
      expect(_shown(tester, 'a'), 1, reason: 'reversed at $k');
      expect(find.byKey(const ValueKey('b')), findsNothing);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('repeated reversals never show both above half', (tester) async {
    await tester.pumpWidget(_swap('a'));
    for (final (k, name) in [
      (3, 'b'),
      (5, 'a'),
      (2, 'b'),
      (9, 'a'),
      (14, 'b'),
      (1, 'a'),
      (1, 'b'),
    ]) {
      await tester.pumpWidget(_swap(name));
      await _trace(tester, k, 'to $name for $k');
    }
    await _trace(tester, 40, 'settling');
    expect(_shown(tester, 'b'), 1);
    expect(find.byKey(const ValueKey('a')), findsNothing);
  });

  testWidgets('a child brought back while leaving keeps its state', (
    tester,
  ) async {
    await tester.pumpWidget(_swap('a'));
    await tester.tap(find.text('a0'));
    await tester.pump();
    expect(find.text('a1'), findsOneWidget);
    await tester.pumpWidget(_swap('b'));
    await tester.pump(_frame * 4);
    await tester.pumpWidget(_swap('a'));
    await tester.pump(Motion.slow);
    expect(find.text('a1'), findsOneWidget);
    expect(_shown(tester, 'a'), 1);
  });

  testWidgets('the current child keeps its state when the old one goes', (
    tester,
  ) async {
    await tester.pumpWidget(_swap('a'));
    await tester.pumpWidget(_swap('b'));
    await tester.pump(_frame);
    await tester.tap(find.text('b0'), warnIfMissed: false);
    await tester.pump(Motion.slow);
    expect(find.byKey(const ValueKey('a')), findsNothing);
    expect(find.text('b1'), findsOneWidget);
  });

  testWidgets('with zero durations it swaps in one frame and runs nothing', (
    tester,
  ) async {
    await tester.pumpWidget(
      _swap('a', duration: Duration.zero, reverse: Duration.zero),
    );
    await tester.pumpWidget(
      _swap('b', duration: Duration.zero, reverse: Duration.zero),
    );
    expect(find.byKey(const ValueKey('a')), findsNothing);
    expect(_shown(tester, 'b'), 1);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });
}
