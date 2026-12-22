import 'package:alkion/shell/app_shell.dart';
import 'package:alkion/shell/w_tab_bar.dart';
import 'package:alkion/ui/day_slot_card.dart';
import 'package:alkion/ui/day_view.dart';
import 'package:alkion/ui/split_tab.dart';
import 'package:alkion/widgets/settle.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/pixel_capture.dart';
import '../support/screen_harness.dart';
import '../support/settle_trace.dart';

// Every tab shows the canvas behind its content. Under the status bar it
// always shows: a scrolled page, Plan's day view and its editors all end
// below it.

final _content = find
    .descendant(
      of: find.byType(SettleTransform),
      matching: find.byType(RepaintBoundary),
    )
    .first;

Future<void> _tap(WidgetTester tester, int index) => tester.tap(
  find.descendant(
    of: find.byType(WTabBar),
    matching: find.byKey(ValueKey('destination-$index')),
  ),
);

Future<void> _rest(WidgetTester tester) async {
  for (var i = 0; i < 30; i++) {
    await tester.pump(settleFrame);
  }
}

/// Whether every pixel of the tab content's layer is opaque.
Future<bool> _contentOpaque(WidgetTester tester) async {
  final bytes = await boundaryBytes(tester, _content, 1);
  for (var i = 3; i < bytes.length; i += 4) {
    if (bytes[i] != 255) return false;
  }
  return true;
}

void main() {
  final harness = ScreenHarness();
  tearDown(harness.close);

  Future<void> open(WidgetTester tester) async {
    await harness.open(tester);
    setPhone(tester, width: 412);
    addTearDown(() => harness.manager.active?.dispose());
    await tester.pumpWidget(harness.wrap(const AppShell()));
    await settleReal(tester, ticks: 10);
    for (final index in [2, 1, 3, 4, 0]) {
      await _tap(tester, index);
      await settleReal(tester, ticks: 8);
    }
  }

  testWidgets('every tab shows the canvas', (tester) async {
    await open(tester);
    for (final index in [1, 2, 3, 4, 0]) {
      await _tap(tester, index);
      await _rest(tester);
      expect(await _contentOpaque(tester), isFalse, reason: 'tab $index');
    }
    await harness.unmount(tester);
  });

  testWidgets('no page ever shows under the status bar', (tester) async {
    await open(tester);
    // Short enough that every page scrolls.
    setPhone(tester, width: 412, height: 560);
    await _rest(tester);
    final clip = find.byKey(const Key('tab-content-clip'));
    // The clip's own picture: the pages without the canvas behind them.
    Future<List<bool>> painted() async {
      final layer = OffsetLayer();
      final context = PaintingContext(
        layer,
        const Rect.fromLTWH(0, 0, 412, 560),
      );
      context.paintChild(tester.renderObject(clip), Offset.zero);
      // ignore: invalid_use_of_protected_member
      context.stopRecordingIfNeeded();
      final bytes = (await tester.runAsync(() async {
        final image = await layer.toImage(const Rect.fromLTWH(0, 0, 412, 64));
        final bytes = await imageBytes(image);
        image.dispose();
        return bytes;
      }))!;
      bool any(int from, int to) {
        for (var i = from * 412 * 4 + 3; i < to * 412 * 4; i += 4) {
          if (bytes[i] != 0) return true;
        }
        return false;
      }

      return [any(0, 32), any(32, 64)];
    }

    for (final index in [0, 2, 4]) {
      await _tap(tester, index);
      await _rest(tester);
      var below = false;
      for (var i = 0; i < 6; i++) {
        await tester.dragFrom(const Offset(206, 300), const Offset(0, -23));
        await _rest(tester);
        final [bar, under] = await painted();
        expect(bar, isFalse, reason: 'tab $index, drag $i');
        below |= under;
      }
      expect(below, isTrue, reason: 'tab $index scrolls up to the status bar');
    }

    await _tap(tester, 3);
    await _rest(tester);
    final day = find.byWidgetPredicate(
      (widget) => widget is SplitDayCard && widget.name == longDay,
    );
    await scrollIntoView(tester, find.byType(SplitTab), day);
    await tester.tap(day);
    await settleUntilFound(tester, find.byType(DayView), where: 'day view');
    await settleReal(tester, ticks: 10);
    expect(await painted(), [false, true], reason: 'day view');
    tester.widget<DayView>(find.byType(DayView)).onEdit();
    await settleUntilFound(tester, find.byType(DaySlotCard), where: 'editor');
    await settleReal(tester, ticks: 10);
    expect(await painted(), [false, true], reason: 'editor');
    await harness.unmount(tester);
  });
}
