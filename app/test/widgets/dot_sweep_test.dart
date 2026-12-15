import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/motion.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/widgets/dot_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/reveal_trace.dart';

// Dot charts sweep in once per data set, frame by frame at 120 Hz: columns
// light left to right on the tick, a re-emit of the same data or a new
// selection never replays it, and a hidden tab, reduced motion or an outer
// entrance show the chart whole. Synthetic values only.

final _theme = buildTheme(Brightness.dark, accents[0]);

Widget _app(Widget child) => MaterialApp(
  theme: _theme,
  home: Scaffold(body: Column(children: [child])),
);

Widget _chart(List<num?> values, {int? selected}) =>
    DotColumns(values: values, selected: selected, semanticsLabel: 'Trend');

int _visible(WidgetTester tester) => tester
    .widgetList<CustomPaint>(find.byType(CustomPaint))
    .map((p) => p.painter)
    .whereType<DotColumnsPainter>()
    .single
    .visible;

int _barVisible(WidgetTester tester) =>
    tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((p) => p.painter)
        .whereType<DotBarPainter>()
        .single
        .visible ??
    -1;

Future<List<int>> _trace(
  WidgetTester tester,
  int Function(WidgetTester) read, {
  int frames = 48,
}) async {
  final values = [read(tester)];
  for (var i = 0; i < frames; i++) {
    await tester.pump(revealFrame);
    values.add(read(tester));
  }
  return values;
}

final _twelve = <num?>[for (var i = 1; i <= 12; i++) i];

void main() {
  testWidgets('columns light left to right on the tick, all of them within '
      'nine ticks', (tester) async {
    await tester.pumpWidget(_app(_chart(_twelve)));
    final visible = await _trace(tester, _visible);
    expect(visible.first, inExclusiveRange(0, 12));
    expect(visible.last, 12);
    for (var i = 1; i < visible.length; i++) {
      expect(visible[i], greaterThanOrEqualTo(visible[i - 1]));
    }
    expectOnTicks(visible, reason: 'lit columns');
    final done = visible.indexOf(12);
    expect(done, lessThanOrEqualTo(DotColumns.sweepTicks * 4));
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('a re-emit of the same data or a new selection does not replay; '
      'new data sweeps again', (tester) async {
    await tester.pumpWidget(_app(_chart(_twelve)));
    await tester.pump(Motion.slow);
    expect(_visible(tester), 12);

    // A new list with the same values, as a stream re-emits.
    await tester.pumpWidget(_app(_chart([..._twelve])));
    final same = await _trace(tester, _visible, frames: 12);
    expect(same, everyElement(12));
    expect(tester.binding.transientCallbackCount, 0);

    await tester.pumpWidget(_app(_chart([..._twelve], selected: 3)));
    final selected = await _trace(tester, _visible, frames: 12);
    expect(selected, everyElement(12));

    await tester.pumpWidget(
      _app(_chart([for (var i = 12; i >= 1; i--) i], selected: 3)),
    );
    final fresh = await _trace(tester, _visible);
    expect(fresh.first, lessThan(12));
    expect(fresh.last, 12);
    expectOnTicks(fresh, reason: 'new data');
  });

  testWidgets('hidden, the chart is whole at once and holds no ticker; shown '
      'again it does not replay', (tester) async {
    Widget at(List<num?> values, bool shown) =>
        _app(TickerMode(enabled: shown, child: _chart(values)));
    await tester.pumpWidget(at(_twelve, false));
    expect(_visible(tester), 12);
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pumpWidget(at([for (var i = 0; i < 12; i++) 3], false));
    expect(_visible(tester), 12);
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pumpWidget(at([for (var i = 0; i < 12; i++) 3], true));
    final shown = await _trace(tester, _visible, frames: 12);
    expect(shown, everyElement(12));
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('reduced motion shows the chart whole in one frame', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        FakeAccessibilityFeatures.allOn;
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pumpWidget(_app(_chart(_twelve)));
    expect(_visible(tester), 12);
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pumpWidget(_app(_chart([..._twelve.reversed])));
    expect(_visible(tester), 12);
    expect(tester.takeException(), isNull);
  });

  testWidgets('under an outer entrance the chart mounts whole', (tester) async {
    await tester.pumpWidget(
      _app(EntranceCover(covered: true, child: _chart(_twelve))),
    );
    expect(_visible(tester), 12);
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('a dot bar lights its share left to right within four ticks, '
      'once per value', (tester) async {
    Widget bar(num value) =>
        _app(SizedBox(width: 204, child: DotBar(value: value, max: 142)));
    await tester.pumpWidget(bar(71));
    final lit = await _trace(tester, _barVisible, frames: 24);
    // 17 of 34 columns.
    expect(lit.first, inExclusiveRange(0, 17));
    expect(lit.last, 17);
    expect(lit.indexOf(17), lessThanOrEqualTo(DotBar.sweepTicks * 4));
    expectOnTicks(lit, reason: 'dot bar');
    await tester.pumpWidget(bar(71));
    final same = await _trace(tester, _barVisible, frames: 8);
    expect(same, everyElement(17));
    expect(tester.binding.transientCallbackCount, 0);
  });

  test('the painter keeps the columns past the sweep dark', () {
    final tokens = _theme.extension<WorkoutTokens>()!;
    DotColumnsPainter p(int? visible) => DotColumnsPainter(
      values: const [1, 2],
      max: 2,
      rows: 18,
      selected: null,
      empty: tokens.surface3,
      lit: tokens.dim,
      accent: tokens.accent,
      visible: visible,
    );
    expect(p(null).visible, 2);
    expect(p(1).shouldRepaint(p(2)), isTrue);
    expect(p(2).shouldRepaint(p(null)), isFalse);
  });
}
