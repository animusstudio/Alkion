import 'package:alkion/theme/motion.dart';
import 'package:alkion/ui/progress_screen.dart';
import 'package:alkion/ui/progress_segments.dart';
import 'package:alkion/widgets/settle.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/screen_harness.dart';
import '../support/settle_trace.dart';
import 'progress_exercise_fixture.dart';
import 'progress_muscles_test.dart' show SurfaceProbe;

// A change of Progress's section, frame by frame at 120 Hz: the content cuts
// to the new section and settles 12 dp from the side it came from (the side
// of the section control the new section is on), transform only; the
// control's marker travels on the same clock; the sections not shown are
// neither rebuilt nor laid out while it runs. A section opened for a target
// while the tab is hidden, and any change under reduced motion, show at once.

final _now = DateTime(2026, 11, 23);
final _screen = find.byType(ProgressScreen);
final _content = find.descendant(
  of: _screen,
  matching: find.byType(IndexedStack),
);

Future<void> _tap(WidgetTester tester, ProgressSection section) =>
    tester.tap(find.byKey(ValueKey('progress-section-${section.name}')));

SettleClock _clock(WidgetTester tester) =>
    tester.widget<ProgressSegments>(find.byType(ProgressSegments)).position!
        as SettleClock;

Future<void> _rest(WidgetTester tester) async {
  for (var i = 0; i < 30; i++) {
    await tester.pump(settleFrame);
  }
}

Future<void> _go(WidgetTester tester, ProgressSection section) async {
  await _tap(tester, section);
  await _rest(tester);
}

Future<ProgressCatalogFixture> _open(
  WidgetTester tester, {
  bool visible = true,
}) async {
  final fixture = ProgressCatalogFixture();
  await fixture.open(tester);
  setPhone(tester, width: 412);
  await tester.pumpWidget(
    fixture.wrap(
      ProgressScreen(
        now: _now,
        visible: visible,
        bodySurface: SurfaceProbe().build,
      ),
    ),
  );
  await settleReal(tester, ticks: 15);
  if (visible) {
    // Every section once, so each is built and kept.
    for (final section in [
      ProgressSection.muscles,
      ProgressSection.exercise,
      ProgressSection.bodyweight,
      ProgressSection.overview,
    ]) {
      await _tap(tester, section);
      await settleReal(tester, ticks: 8);
    }
  }
  return fixture;
}

void main() {
  testWidgets('every section change cuts and settles from its own side, and '
      'the sections not shown are not touched', (tester) async {
    final fixture = await _open(tester);
    final marker = _clock(tester);
    var traced = 0;
    for (final from in ProgressSection.values) {
      for (final to in ProgressSection.values) {
        if (from == to) continue;
        await _go(tester, from);
        final hidden = HiddenWatch(tester, _content);
        final samples = await traceSettle(
          tester,
          content: _content,
          root: _screen,
          marker: marker,
          rest: 0,
          hidden: hidden,
          change: () => _tap(tester, to),
        );
        expectSettle(
          samples,
          side: to.index > from.index ? 1 : -1,
          distance: Motion.settleDistance,
          from: from.index.toDouble(),
          to: to.index.toDouble(),
          reason: '${from.name} to ${to.name}',
        );
        expect(hidden.builds, 0, reason: '${from.name} to ${to.name}: builds');
        expect(
          hidden.layoutFrames,
          0,
          reason: '${from.name} to ${to.name}: layout',
        );
        traced++;
      }
    }
    expect(traced, 12);
    expect(tester.takeException(), isNull);
    await fixture.close(tester);
  });

  testWidgets('a second change mid-settle takes the marker on from where it '
      'is', (tester) async {
    final fixture = await _open(tester);
    final marker = _clock(tester);
    await _go(tester, ProgressSection.overview);
    final samples = await traceSettle(
      tester,
      content: _content,
      root: _screen,
      marker: marker,
      rest: 0,
      frames: 40,
      change: () => _tap(tester, ProgressSection.exercise),
      atFrame: {3: () => _tap(tester, ProgressSection.muscles)},
    );
    // Overview (0) towards Exercise (2), turned round at about a third of
    // the way to Muscles (1): no jump, then straight to it.
    expect(samples[3].marker, inExclusiveRange(0, 2));
    expect(samples[4].marker, samples[3].marker);
    expect(samples[4].offset, closeTo(-Motion.settleDistance, .01));
    for (var i = 5; i < samples.length; i++) {
      expect(
        (samples[i].marker - 1).abs(),
        lessThanOrEqualTo((samples[i - 1].marker - 1).abs() + 1e-9),
        reason: 'frame $i moves away from Muscles',
      );
    }
    expect(samples.last.marker, 1);
    expect(samples.last.offset, 0);
    expect(marker.moving, isFalse);
    await fixture.close(tester);
  });

  testWidgets('a section opened while the tab is hidden shows at once', (
    tester,
  ) async {
    final fixture = await _open(tester, visible: false);
    final state = tester.state<ProgressScreenState>(_screen);
    final marker = _clock(tester);
    state.openTarget(bwId);
    await tester.pump();
    expect(marker.value, ProgressSection.bodyweight.index);
    expect(marker.offset, 0);
    expect(marker.moving, isFalse);
    expect(tester.takeException(), isNull);
    await fixture.close(tester);
  });

  testWidgets('under reduced motion a section change is final in one frame '
      'and leaves nothing running', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        FakeAccessibilityFeatures.allOn;
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final fixture = await _open(tester);
    final marker = _clock(tester);
    for (final (from, to) in [
      (ProgressSection.overview, ProgressSection.bodyweight),
      (ProgressSection.bodyweight, ProgressSection.muscles),
      (ProgressSection.muscles, ProgressSection.exercise),
    ]) {
      await _go(tester, from);
      final samples = await traceSettle(
        tester,
        content: _content,
        root: _screen,
        marker: marker,
        rest: 0,
        frames: 3,
        change: () => _tap(tester, to),
      );
      for (final (i, s) in samples.indexed) {
        expect(s.offset, 0, reason: '${from.name} to ${to.name}, frame $i');
        expect(s.opacity, 1, reason: '${from.name} to ${to.name}, frame $i');
        expect(s.marker, to.index, reason: '${from.name} to ${to.name}');
      }
      expect(marker.moving, isFalse);
    }
    expect(tester.takeException(), isNull);
    await fixture.close(tester);
  });

  testWidgets('the content\'s semantics rectangles are on the content once '
      'a section has settled, from either side', (tester) async {
    final handle = tester.ensureSemantics();
    final fixture = await _open(tester);
    for (final section in [
      ProgressSection.exercise,
      ProgressSection.muscles,
      ProgressSection.bodyweight,
      ProgressSection.overview,
    ]) {
      await _go(tester, section);
      expectFullWidthNodesOn(
        tester,
        _content,
        reason: '${section.name} at rest',
      );
    }
    handle.dispose();
    await fixture.close(tester);
  });
}
