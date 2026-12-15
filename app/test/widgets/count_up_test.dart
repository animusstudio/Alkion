import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:alkion/theme/motion.dart';

import '../support/reveal_trace.dart';

int _shown(WidgetTester tester) =>
    int.parse(tester.widget<Text>(find.byType(Text)).data!);

void main() {
  testWidgets('settles on the exact formatted final value', (tester) async {
    await tester.pumpWidget(
      MaterialApp(home: CountUp(value: 42, builder: (v) => Text('$v sets'))),
    );
    await tester.pumpAndSettle();
    expect(find.text('42 sets'), findsOneWidget);
  });

  testWidgets('animates from 0 (mid-flight value below final)', (tester) async {
    await tester.pumpWidget(
      MaterialApp(home: CountUp(value: 100, builder: (v) => Text('$v'))),
    );
    await tester.pump(const Duration(milliseconds: 60));
    expect(_shown(tester), lessThan(100));
    await tester.pumpAndSettle();
    expect(find.text('100'), findsOneWidget);
  });

  testWidgets('the number changes only on the tick, nine steps over slow', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(home: CountUp(value: 1000, builder: (v) => Text('$v'))),
    );
    final values = [_shown(tester)];
    for (var i = 0; i < 48; i++) {
      await tester.pump(revealFrame);
      values.add(_shown(tester));
    }
    expect(values.first, 0);
    expect(values.last, 1000);
    expectOnTicks(values, reason: 'count');
    expect(changes(values).length, lessThanOrEqualTo(CountUp.steps));
    expect(values.indexOf(1000), lessThanOrEqualTo(CountUp.steps * 4 + 2));
    expect(tester.binding.transientCallbackCount, 0);

    // A change counts from the number shown.
    await tester.pumpWidget(
      MaterialApp(home: CountUp(value: 1100, builder: (v) => Text('$v'))),
    );
    await tester.pump(revealFrame);
    expect(_shown(tester), inInclusiveRange(1000, 1100));
    await tester.pumpAndSettle();
    expect(_shown(tester), 1100);
  });

  testWidgets('reduced motion, a hidden tab and an outer entrance show the '
      'value at once', (tester) async {
    Widget count(int value, {bool shown = true, bool covered = false}) =>
        MaterialApp(
          home: TickerMode(
            enabled: shown,
            child: EntranceCover(
              covered: covered,
              child: CountUp(value: value, builder: (v) => Text('$v')),
            ),
          ),
        );
    await tester.pumpWidget(count(50, covered: true));
    expect(_shown(tester), 50);
    expect(tester.binding.transientCallbackCount, 0);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(count(50, shown: false));
    expect(_shown(tester), 50);
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pumpWidget(count(70, shown: false));
    expect(_shown(tester), 70);
    expect(tester.binding.transientCallbackCount, 0);

    await tester.pumpWidget(const SizedBox());
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        FakeAccessibilityFeatures.allOn;
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pumpWidget(count(30));
    expect(_shown(tester), 30);
    expect(tester.binding.transientCallbackCount, 0);
  });
}
