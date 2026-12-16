import 'package:alkion/shell/app_shell.dart';
import 'package:alkion/shell/w_tab_bar.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/session/session_manager.dart';
import 'package:alkion/theme/motion.dart';
import 'package:alkion/ui/history_screen.dart';
import 'package:alkion/widgets/settle.dart';
import 'package:alkion/widgets/split_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/screen_harness.dart';
import '../support/settle_trace.dart';

// A tab change over the real shell, frame by frame at 120 Hz: the content
// cuts to the new tab and settles 12 dp from the side it came from (the
// side of the tab bar the new tab is on), transform only; the marker in the
// tab bar travels from the old tab to the new one on the same clock; the
// tabs that are not shown are neither rebuilt nor laid out while it runs.
// Under the workout route and under reduced motion a change shows at once.

final _content = find.byType(IndexedStack).first;
final _shell = find.byType(AppShell);

Future<void> _tap(WidgetTester tester, int index) => tester.tap(
  find.descendant(
    of: find.byType(WTabBar),
    matching: find.byKey(ValueKey('destination-$index')),
  ),
);

SettleClock _clock(WidgetTester tester) =>
    tester.widget<WTabBar>(find.byType(WTabBar)).position! as SettleClock;

/// Pumps 120 Hz frames until the change has long finished.
Future<void> _rest(WidgetTester tester) async {
  for (var i = 0; i < 30; i++) {
    await tester.pump(settleFrame);
  }
}

/// Goes to [index] and waits for it to settle.
Future<void> _go(WidgetTester tester, int index) async {
  await _tap(tester, index);
  await _rest(tester);
}

Future<void> _open(WidgetTester tester, ScreenHarness harness) async {
  await harness.open(tester);
  setPhone(tester, width: 412);
  addTearDown(() => harness.manager.active?.dispose());
  await tester.pumpWidget(harness.wrap(const AppShell()));
  await settleReal(tester, ticks: 10);
  // Every tab once, so its first visit is behind it.
  for (final index in [2, 1, 3, 4, 0]) {
    await _tap(tester, index);
    await settleReal(tester, ticks: 8);
  }
}

void main() {
  final harness = ScreenHarness();
  tearDown(harness.close);

  testWidgets('every tab change cuts and settles from its own side, and '
      'the tabs not shown are not touched', (tester) async {
    await _open(tester, harness);
    final marker = _clock(tester);
    // The tabs read the same clock, for the body's hold while it moves.
    expect(
      tester
          .widget<SettleScope>(
            find.ancestor(of: _content, matching: find.byType(SettleScope)),
          )
          .clock,
      same(marker),
    );
    var traced = 0;
    for (final from in WTabBar.order) {
      for (final to in WTabBar.order) {
        if (from == to) continue;
        await _go(tester, from);
        final hidden = HiddenWatch(tester, _content);
        final samples = await traceSettle(
          tester,
          content: _content,
          root: _shell,
          marker: marker,
          rest: 0,
          hidden: hidden,
          change: () => _tap(tester, to),
        );
        final a = WTabBar.slotOf(from), b = WTabBar.slotOf(to);
        expectSettle(
          samples,
          side: b > a ? 1 : -1,
          distance: Motion.settleDistance,
          from: a.toDouble(),
          to: b.toDouble(),
          reason: 'tab $from to $to',
        );
        expect(hidden.builds, 0, reason: 'tab $from to $to: hidden builds');
        expect(
          hidden.layoutFrames,
          0,
          reason: 'tab $from to $to: hidden layout',
        );
        traced++;
      }
    }
    expect(traced, 20);
    expect(tester.takeException(), isNull);
    await harness.unmount(tester);
  });

  testWidgets('a second change mid-settle takes the marker on from where it '
      'is, and a tap on the tab already shown does nothing', (tester) async {
    await _open(tester, harness);
    final marker = _clock(tester);

    Future<List<SettleSample>> twice(int first, int second) async {
      final samples = await traceSettle(
        tester,
        content: _content,
        root: _shell,
        marker: marker,
        rest: 0,
        frames: 40,
        change: () => _tap(tester, first),
        atFrame: {3: () => _tap(tester, second)},
      );
      return samples;
    }

    // Later, then later again: Today (slot 2) to Plan (3), then Profile (4).
    await _go(tester, 0);
    var samples = await twice(3, 4);
    expect(samples[4].marker, samples[3].marker, reason: 'no jump');
    expect(samples[3].marker, inExclusiveRange(2, 3));
    expect(samples[4].offset, closeTo(Motion.settleDistance, .01));
    for (var i = 1; i < samples.length; i++) {
      expect(samples[i].marker, greaterThanOrEqualTo(samples[i - 1].marker));
      expect(samples[i].opacity, 1);
    }
    expect(samples.last.marker, 4);
    expect(samples.last.offset, 0);
    expect(marker.moving, isFalse);

    // Then back before it arrived: Profile (4) to Plan (3), turned round
    // towards Progress (0).
    samples = await twice(3, 1);
    expect(samples[4].marker, samples[3].marker, reason: 'no jump');
    expect(samples[3].marker, inExclusiveRange(3, 4));
    expect(samples[4].offset, closeTo(-Motion.settleDistance, .01));
    for (var i = 4; i < samples.length; i++) {
      if (i > 4) {
        expect(samples[i].marker, lessThanOrEqualTo(samples[i - 1].marker));
      }
    }
    expect(samples.last.marker, 0);
    expect(samples.last.offset, 0);
    expect(marker.moving, isFalse);

    // The tab already shown: nothing starts.
    final still = await traceSettle(
      tester,
      content: _content,
      root: _shell,
      marker: marker,
      rest: 0,
      frames: 10,
      change: () => _tap(tester, 1),
    );
    for (final (i, s) in still.indexed) {
      expect(s.offset, 0, reason: 'frame $i');
      expect(s.marker, 0, reason: 'frame $i');
    }
    expect(marker.moving, isFalse);
    expect(tester.takeException(), isNull);
    await harness.unmount(tester);
  });

  for (final reduced in [false, true]) {
    final motion = reduced ? 'reduced motion' : 'motion';
    testWidgets('a tab changed under the workout route shows at once and '
        'is not moving when the route leaves ($motion)', (tester) async {
      if (reduced) {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            FakeAccessibilityFeatures.allOn;
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
      }
      await _open(tester, harness);
      final marker = _clock(tester);
      final manager = harness.manager;
      // Start from Plan: the shell returns to Today under the screen.
      await _go(tester, 3);
      final card = tester.widget<SplitCard>(
        find.byType(SplitCard, skipOffstage: false),
      );
      card.onStart(card.days.first.day);

      ({int tab, double offset, double marker, bool moving}) frame() => (
        tab: tester
            .renderObject<RenderIndexedStack>(
              find.byType(IndexedStack, skipOffstage: false).first,
            )
            .index!,
        offset: marker.offset,
        marker: marker.value,
        moving: marker.moving,
      );
      final frames = <({int tab, double offset, double marker, bool moving})>[];
      var changed = -1;
      for (
        var i = 0;
        i < 600 && manager.routeState.value != WorkoutRouteState.open;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump(settleFrame);
        frames.add(frame());
        if (changed < 0 && frames.last.tab == 0) changed = i;
      }
      expect(manager.routeState.value, WorkoutRouteState.open);
      for (var i = 0; i < 30; i++) {
        await tester.pump(settleFrame);
        frames.add(frame());
        if (changed < 0 && frames.last.tab == 0) changed = frames.length - 1;
      }
      expect(changed, greaterThanOrEqualTo(0), reason: 'Today was shown');
      for (final (i, f) in frames.indexed) {
        expect(f.offset, 0, reason: 'frame $i settles nothing');
        expect(f.moving, isFalse, reason: 'frame $i');
        expect(
          f.marker,
          i < changed ? WTabBar.slotOf(3) : WTabBar.slotOf(0),
          reason: 'frame $i: the marker cuts with the tab',
        );
      }

      // The route leaves over Today: nothing moves.
      await tester.tap(find.byKey(const Key('session-minimize')));
      for (var i = 0; i < 40; i++) {
        await tester.pump(settleFrame);
        final f = frame();
        expect(f.tab, 0, reason: 'frame $i');
        expect(f.offset, 0, reason: 'frame $i');
        expect(f.moving, isFalse, reason: 'frame $i');
        expect(f.marker, WTabBar.slotOf(0), reason: 'frame $i');
      }
      expect(manager.routeState.value, WorkoutRouteState.closed);
      expect(tester.takeException(), isNull);
      await tester.runAsync(() => manager.active!.discard());
      await settleReal(tester, ticks: 10);
      await harness.unmount(tester);
    });
  }

  testWidgets('under reduced motion a tab change is final in one frame and '
      'leaves nothing running', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        FakeAccessibilityFeatures.allOn;
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await _open(tester, harness);
    final marker = _clock(tester);
    for (final (from, to) in [(0, 4), (4, 1), (1, 3), (3, 2), (2, 0)]) {
      await _go(tester, from);
      final samples = await traceSettle(
        tester,
        content: _content,
        root: _shell,
        marker: marker,
        rest: 0,
        frames: 3,
        change: () => _tap(tester, to),
      );
      for (final (i, s) in samples.indexed) {
        expect(s.offset, 0, reason: '$from to $to, frame $i');
        expect(s.opacity, 1, reason: '$from to $to, frame $i');
        expect(
          s.marker,
          WTabBar.slotOf(to),
          reason: '$from to $to, frame $i: the marker is there at once',
        );
      }
      expect(marker.moving, isFalse);
    }
    expect(tester.takeException(), isNull);
    await harness.unmount(tester);
  });

  testWidgets('the content\'s semantics rectangles match what is drawn once '
      'it has settled, on both sides', (tester) async {
    final handle = tester.ensureSemantics();
    await _open(tester, harness);
    // Progress is earlier than Today in the bar: its title enters from the
    // left and its node is the title's own box.
    await _go(tester, 0);
    await _tap(tester, 1);
    await _rest(tester);
    final title = find.byKey(const Key('progress-title'));
    expectSameRect(
      semanticsRect(tester, title),
      tester.getRect(title),
      reason: 'tab 0 to 1',
    );
    // History is later than Progress: it enters from the right, and its
    // heading is one node over the whole width of the content.
    await _tap(tester, 2);
    await _rest(tester);
    final heading = find.descendant(
      of: find.byType(HistoryScreen),
      matching: find.text(
        lookupAppLocalizations(const Locale('en')).historyTitle,
      ),
    );
    final node = semanticsRect(tester, heading);
    final content = tester.getRect(_content);
    expect(node.left, closeTo(content.left, .01), reason: 'tab 1 to 2');
    expect(node.right, closeTo(content.right, .01), reason: 'tab 1 to 2');
    expect(node.top, closeTo(tester.getRect(heading).top, .01));
    expectFullWidthNodesOn(tester, _content, reason: 'History at rest');
    for (final to in [3, 4, 0, 1]) {
      await _go(tester, to);
      expectFullWidthNodesOn(tester, _content, reason: 'tab $to at rest');
    }
    handle.dispose();
    await harness.unmount(tester);
  });
}
