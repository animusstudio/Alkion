import 'package:alkion/session/session_manager.dart';
import 'package:alkion/shell/app_shell.dart';
import 'package:alkion/shell/w_tab_bar.dart';
import 'package:alkion/theme/workout_canvas.dart';
import 'package:alkion/ui/day_slot_card.dart';
import 'package:alkion/ui/day_view.dart';
import 'package:alkion/ui/split_tab.dart';
import 'package:alkion/widgets/settle.dart';
import 'package:alkion/widgets/split_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/pixel_capture.dart';
import '../support/screen_harness.dart';
import '../support/settle_trace.dart';

// Every tab shows the canvas behind its content. It is not painted, and does
// not step, while Plan's day view or an editor covers it with an opaque
// fill, at rest. It is painted while a change into that page settles (the
// content is shifted and the canvas shows at one edge), from the first frame
// of a change out of it, and while a workout is away (the room above the
// content shows it). The content's own layer is opaque in every pixel
// exactly where the canvas is skipped. A scrolled page ends below the status
// bar, where the canvas always shows.

final _material = find.descendant(
  of: find.byType(WorkoutCanvas),
  matching: find.byWidgetPredicate(
    (w) => w is Offstage && w.child is RepaintBoundary,
  ),
);
final _content = find
    .descendant(
      of: find.byType(SettleTransform),
      matching: find.byType(RepaintBoundary),
    )
    .first;

bool _skipped(WidgetTester tester) =>
    tester.renderObject<RenderOffstage>(_material).offstage;

SettleClock _clock(WidgetTester tester) =>
    tester.widget<WTabBar>(find.byType(WTabBar)).position! as SettleClock;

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
      expect(_skipped(tester), isFalse, reason: 'tab $index');
    }
    await harness.unmount(tester);
  });

  testWidgets('Plan skips the canvas while its day view or an editor covers '
      'it, and never while the content shows it', (tester) async {
    await open(tester);
    await _tap(tester, 3);
    await _rest(tester);
    expect(_skipped(tester), isFalse);

    /// Real-async frames until [marker] shows and for a while after; in
    /// every one of them a skipped canvas is under opaque content.
    Future<void> frames(Finder marker, String where) async {
      var after = 0;
      for (var i = 0; i < 150 && after < 10; i++) {
        await settleReal(tester, ticks: 1);
        if (marker.evaluate().isNotEmpty) after++;
        if (_skipped(tester)) {
          expect(await _contentOpaque(tester), isTrue, reason: '$where $i');
        }
      }
      expect(marker, findsWidgets, reason: where);
    }

    final day = find.byWidgetPredicate(
      (widget) => widget is SplitDayCard && widget.name == longDay,
    );
    await scrollIntoView(tester, find.byType(SplitTab), day);
    await tester.tap(day);
    await frames(find.byType(DayView), 'day view');
    expect(await _contentOpaque(tester), isTrue);
    expect(_skipped(tester), isTrue, reason: 'the day view covers it');

    tester.widget<DayView>(find.byType(DayView)).onEdit();
    await frames(find.byType(DaySlotCard), 'editor');
    expect(await _contentOpaque(tester), isTrue);
    expect(_skipped(tester), isTrue, reason: 'the editor covers it');

    await tester.tap(find.byTooltip('Back'));
    await frames(find.byType(DayView), 'back to the day view');
    expect(_skipped(tester), isTrue);

    await tester.tap(find.byTooltip('Back'));
    await tester.pump();
    expect(_skipped(tester), isFalse, reason: 'the list shows the canvas');
    await settleReal(tester);
    expect(find.byType(DayView), findsNothing);
    expect(await _contentOpaque(tester), isFalse);
    expect(_skipped(tester), isFalse);

    // A change into Plan with the day view open settles before it skips.
    await scrollIntoView(tester, find.byType(SplitTab), day);
    await tester.tap(day);
    await frames(find.byType(DayView), 'day view again');
    await _tap(tester, 0);
    await tester.pump(settleFrame);
    expect(_clock(tester).moving, isTrue);
    expect(_skipped(tester), isFalse, reason: 'from the first frame out');
    await _rest(tester);
    expect(_skipped(tester), isFalse);
    await _tap(tester, 3);
    await tester.pump(settleFrame);
    expect(_clock(tester).moving, isTrue);
    expect(_skipped(tester), isFalse);
    await _rest(tester);
    expect(_skipped(tester), isTrue);
    expect(tester.takeException(), isNull);
    await harness.unmount(tester);
  });

  testWidgets('a scrolled page never shows under the status bar', (
    tester,
  ) async {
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
    await harness.unmount(tester);
  });

  testWidgets('with a workout away the day view leaves room above it and the '
      'canvas is painted', (tester) async {
    await open(tester);
    final manager = harness.manager;
    final card = tester.widget<SplitCard>(
      find.byType(SplitCard, skipOffstage: false),
    );
    card.onStart(card.days.first.day);
    for (
      var i = 0;
      i < 600 && manager.routeState.value != WorkoutRouteState.open;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(settleFrame);
    }
    expect(manager.routeState.value, WorkoutRouteState.open);
    await tester.tap(find.byKey(const Key('session-minimize')));
    for (var i = 0; i < 60; i++) {
      await tester.pump(settleFrame);
    }
    expect(manager.routeState.value, WorkoutRouteState.closed);
    await _tap(tester, 3);
    await _rest(tester);
    final day = find.byWidgetPredicate(
      (widget) => widget is SplitDayCard && widget.name == longDay,
    );
    await scrollIntoView(tester, find.byType(SplitTab), day);
    await tester.tap(day);
    await settleUntilFound(tester, find.byType(DayView), where: 'day view');
    await settleReal(tester, ticks: 10);
    expect(await _contentOpaque(tester), isFalse);
    expect(_skipped(tester), isFalse);

    // The workout ends: the day view covers the canvas again.
    await tester.runAsync(() => manager.active!.discard());
    await settleReal(tester, ticks: 10);
    expect(await _contentOpaque(tester), isTrue);
    expect(_skipped(tester), isTrue);
    expect(tester.takeException(), isNull);
    await harness.unmount(tester);
  });
}
