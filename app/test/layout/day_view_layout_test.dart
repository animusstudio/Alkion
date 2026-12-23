import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:alkion/ui/day_view.dart';

import '../support/screen_harness.dart';

void main() {
  final harness = ScreenHarness();
  tearDown(harness.close);

  // The long seeded day: four long exercise names, a long name and focus.
  // The first two are a superset, and the second has planned drops.
  Future<void> seed(FixtureDatabase d) async {
    await seedLong(d);
    await d.execute(
      "UPDATE day_template_items SET superset_id='x' "
      "WHERE id IN ('d1-i0','d1-i1')",
    );
    await d.execute(
      "UPDATE day_template_items SET target_drops=2 WHERE id='d1-i1'",
    );
  }

  final loaded = find.byKey(const Key('day-view-working-sets'));

  Future<void> sweep(WidgetTester tester, LayoutCondition c) async {
    final name = 'Day view ${describeCondition(c)}';
    await harness.open(tester, seed: seed);
    setPhone(tester, width: c.width, textScale: c.textScale);
    await tester.pumpWidget(
      harness.wrap(
        Scaffold(
          body: DayView(
            id: 'd1',
            onEdit: () {},
            onClose: () {},
            onStart: (_) {},
          ),
        ),
        locale: c.locale,
      ),
    );
    await settleUntilFound(tester, loaded, where: name);
    await expectLayoutHoldsWhileScrolling(tester, find.byType(DayView), name);
    await scrollIntoView(
      tester,
      find.byType(DayView),
      find.byKey(const Key('superset-bracket')),
    );
    expectLayoutHolds(tester, '$name, superset');
    await harness.unmount(tester);
  }

  for (final c in layoutConditions) {
    testWidgets(
      'Day view holds at ${describeCondition(c)}',
      (tester) => sweep(tester, c),
    );
  }

  // Spanish is outside the sweep's locales and has the longest Start label.
  for (final width in [320.0, 412.0]) {
    for (final textScale in [1.0, 2.0]) {
      testWidgets(
        'Day view holds at ${width.round()}dp ${textScale}x es',
        (tester) => sweep(tester, (
          width: width,
          textScale: textScale,
          locale: const Locale('es'),
        )),
      );
    }
  }
}
