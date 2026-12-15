import 'dart:async';

import 'package:alkion/data/models.dart';
import 'package:alkion/theme/motion.dart';
import 'package:alkion/ui/history_screen.dart';
import 'package:alkion/util/dates.dart';
import 'package:alkion/widgets/glyph_loading.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/reveal_trace.dart';
import '../support/screen_harness.dart';

// History's first visit goes through the shared reveal, frame by frame at
// 120 Hz: workouts that arrive within the grace show at once with no
// skeleton; a slower read shows the screen's skeleton for at least six
// ticks, then the centre-out wave of a screen's first load. Synthetic rows
// and a disposable store only.

HistorySessionRow _row(String id, DateTime day) => HistorySessionRow(
  id: id,
  localRevision: 1,
  date: isoDate(day),
  splitLabel: 'Upper A',
  durationMin: 40,
  exerciseCount: 1,
  prCount: 0,
  tonnageKg: 500,
);

final _now = DateTime(2026, 12, 14, 9);
final _rows = [
  _row('inside', DateTime(2026, 12, 4)),
  _row('earlier', DateTime(2026, 11, 30)),
];

final _history = find.byType(HistoryScreen);
final _workout = find.byKey(const ValueKey('history-expand-inside'));
final _title = find.text('History');

/// The title is laid out, at full opacity, and above everything the reveal
/// lays over the screen.
void _expectTitle(WidgetTester tester, String when) {
  expect(_title, findsOneWidget, reason: when);
  var opacity = 1.0;
  for (final e
      in find
          .ancestor(of: _title, matching: find.byWidgetPredicate((_) => true))
          .evaluate()) {
    final w = e.widget;
    if (w is Opacity) opacity *= w.opacity;
    if (w is FadeTransition) opacity *= w.opacity.value;
    if (w is Visibility && !w.visible) opacity = 0;
  }
  expect(opacity, 1.0, reason: when);
  final layer = find.descendant(
    of: find.byKey(GlyphReveal.overlayKey),
    matching: find.byType(IgnorePointer),
  );
  if (layer.evaluate().isNotEmpty) {
    expect(
      tester.getTopLeft(layer.first).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(_title).dy),
      reason: '$when: the cover reaches over the title',
    );
  }
}

void main() {
  final harness = ScreenHarness();
  tearDown(harness.close);

  Future<StreamController<List<HistorySessionRow>>> mount(
    WidgetTester tester, {
    ValueNotifier<bool>? visible,
  }) async {
    await harness.open(tester);
    setPhone(tester, width: 412, height: 1400);
    final sessions = StreamController<List<HistorySessionRow>>.broadcast();
    addTearDown(sessions.close);
    final shown = visible ?? ValueNotifier<bool>(true);
    await tester.pumpWidget(
      harness.wrap(
        Scaffold(
          body: ValueListenableBuilder<bool>(
            valueListenable: shown,
            builder: (context, on, child) =>
                TickerMode(enabled: on, child: child!),
            child: HistoryScreen(
              sessions: sessions.stream,
              visibility: shown,
              clock: () => _now,
            ),
          ),
        ),
      ),
    );
    return sessions;
  }

  testWidgets('workouts read within the grace show at once, with no skeleton '
      'and no dissolve; the title shows in every frame', (tester) async {
    final sessions = await mount(tester);
    _expectTitle(tester, 'first frame');
    var frame = 0;
    final samples = await traceReveal(
      tester,
      of: _history,
      frames: 40,
      onFrame: () => _expectTitle(tester, 'frame ${++frame}'),
      atFrame: {
        6: () async {
          sessions.add(_rows);
          await tester.pump();
          // The broadcast stream delivers in a microtask after this frame.
          await tester.pump(revealFrame);
          expect(_workout, findsOneWidget);
          expect(sampleReveal(tester, of: _history).overlay, isFalse);
        },
      },
    );
    expect(samples.where((s) => s.skeleton), isEmpty);
    expect(samples.where((s) => s.dissolving), isEmpty);
    expect(samples.skip(6).where((s) => s.overlay), isEmpty);
    await harness.unmount(tester);
  });

  testWidgets('a slower first read shows the skeleton below the title for '
      'six full ticks, then the wave uncovers the list; the title shows in '
      'every frame', (tester) async {
    final sessions = await mount(tester);
    _expectTitle(tester, 'first frame');
    var frame = 0;
    final samples = await traceReveal(
      tester,
      of: _history,
      frames: 130,
      onFrame: () => _expectTitle(tester, 'frame ${++frame}'),
      atFrame: {
        // Just past the grace: the skeleton is up.
        14: () async => sessions.add(_rows),
      },
    );
    final shown = samples.indexWhere((s) => s.skeleton);
    final uncovered = samples.indexWhere((s) => s.dissolving);
    expect(shown, greaterThan(0));
    expect(uncovered, greaterThan(shown));
    // On screen from the frame that paints it, the skeleton stays six full
    // ticks.
    expect(
      revealFrame * (uncovered - shown),
      greaterThanOrEqualTo(Motion.skeletonMinimum),
    );
    expect(samples.sublist(shown, uncovered).every((s) => s.skeleton), isTrue);
    final fronts = [
      for (final s in samples)
        if (s.dissolving) s.front,
    ];
    expectOnTicks(fronts, reason: 'History wave');
    expect(samples.where((s) => s.dissolving).map((s) => s.shape).toSet(), {
      GlyphRevealShape.wave,
    });
    expect(samples.last.overlay, isFalse);
    expect(_workout, findsOneWidget);
    expect(tester.binding.transientCallbackCount, 0);
    await harness.unmount(tester);
  });

  testWidgets('while the read is covered the title is announced and the '
      'loading label is the one other node; the summary is announced once '
      'shown', (tester) async {
    final semantics = tester.ensureSemantics();
    final sessions = await mount(tester);
    await tester.pump(Motion.grace + revealFrame);
    expect(sampleReveal(tester, of: _history).skeleton, isTrue);
    expect(find.bySemanticsLabel('History'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Loading')), findsOneWidget);
    sessions.add(_rows);
    await tester.pump();
    await traceReveal(tester, of: _history, frames: 100);
    expect(find.byKey(GlyphReveal.overlayKey), findsNothing);
    expect(find.bySemanticsLabel(RegExp('Loading')), findsNothing);
    expect(
      find.bySemanticsLabel(RegExp('workout', caseSensitive: false)),
      findsWidgets,
    );
    semantics.dispose();
    await harness.unmount(tester);
  });

  testWidgets('kept hidden, History holds no skeleton timer; shown, the '
      'grace starts then', (tester) async {
    final visible = ValueNotifier<bool>(false);
    addTearDown(visible.dispose);
    final sessions = await mount(tester, visible: visible);
    await tester.pump(const Duration(milliseconds: 400));
    expect(sampleReveal(tester, of: _history).skeleton, isFalse);
    expect(tester.binding.transientCallbackCount, 0);
    visible.value = true;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    sessions.add(_rows);
    await tester.pump();
    await tester.pump(revealFrame);
    expect(_workout, findsOneWidget);
    final samples = await traceReveal(tester, of: _history, frames: 30);
    expect(samples.where((s) => s.overlay || s.skeleton), isEmpty);
    expect(find.byType(GlyphReveal), findsOneWidget);
    await harness.unmount(tester);
  });
}
