import 'dart:typed_data';

import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/motion.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/widgets/glyph_loading.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_fonts.dart';
import '../support/pixel_capture.dart';
import '../support/reveal_trace.dart';

// How a load is shown, frame by frame at 120 Hz: nothing for a load within
// the grace, a skeleton kept at least six ticks for a longer one, then a
// front that steps in whole cells on the tick, shaped and timed by the
// content. Synthetic content only.

// One theme instance: a new ThemeData per pump would animate AnimatedTheme.
final _theme = buildTheme(Brightness.dark, accents[0]);

Widget _app(Widget child) => MaterialApp(
  theme: _theme,
  home: Align(alignment: Alignment.topLeft, child: child),
);

/// Six text rows, 20 dp apart: a list that reveals with a sweep.
Widget _rows() => SizedBox(
  key: const Key('content'),
  width: 300,
  child: Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (var i = 0; i < 6; i++)
        SizedBox(height: 20, child: Text('Row $i', key: Key('row-$i'))),
    ],
  ),
);

Widget _built({
  required bool loading,
  GlyphRevealShape shape = GlyphRevealShape.sweep,
  Widget? content,
  double width = 300,
  double height = 120,
}) => GlyphReveal.builder(
  loading: loading,
  shape: shape,
  skeleton: GlyphSkeleton.box(width: width, height: height),
  builder: (_) => content ?? _rows(),
);

Widget _child({
  required bool loading,
  GlyphRevealShape shape = GlyphRevealShape.wave,
  String? label,
  double width = 160,
  double height = 90,
}) => GlyphReveal(
  loading: loading,
  shape: shape,
  semanticLabel: label,
  skeleton: const GlyphSkeleton.box(),
  child: SizedBox(
    key: const Key('content'),
    width: width,
    height: height,
    child: const Text('Ready'),
  ),
);

/// Loads past the grace, so the skeleton shows; returns at the first frame
/// it is painted.
Future<void> _toSkeleton(WidgetTester tester, Widget Function(bool) at) async {
  await tester.pumpWidget(_app(at(true)));
  for (var i = 0; i < 20; i++) {
    await tester.pump(revealFrame);
    if (sampleReveal(tester).skeleton) return;
  }
  fail('no skeleton after the grace');
}

/// Ends a load whose skeleton has had its minimum display and traces the
/// dissolve until the overlay is gone.
Future<List<RevealSample>> _dissolve(
  WidgetTester tester,
  Widget Function(bool) at, {
  int frames = 90,
}) async {
  await _toSkeleton(tester, at);
  await tester.pump(Motion.skeletonMinimum);
  await tester.pumpWidget(_app(at(false)));
  return traceReveal(tester, frames: frames);
}

void main() {
  setUpAll(preloadAppFonts);

  tearDown(() {
    expect(GlyphSkeleton.debugSweepUsers, 0);
  });

  test('the reveal runs on the tick tokens', () {
    expect(Motion.tick, const Duration(microseconds: 33333));
    expect(Motion.grace, const Duration(milliseconds: 100));
    expect(Motion.skeletonMinimum, Motion.ticks(6));
    expect(Motion.ticksIn(Motion.reveal), 15);
    expect(Motion.ticksIn(Motion.revealSweep), 9);
  });

  test('ticks are counted ahead of frame boundaries', () {
    // Frame i of 120 Hz starts tick i ~/ 4, timestamp jitter included.
    for (var i = 0; i < 64; i++) {
      for (final jitter in [-900, 0, 900]) {
        final at = Duration(microseconds: i * 8333 + jitter);
        expect(Motion.tickAt(at), i ~/ 4, reason: 'frame $i, $jitter µs');
      }
    }
  });

  group('grace', () {
    for (final ms in [0, 50, 99]) {
      for (final (name, at) in <(String, Widget Function(bool))>[
        ('built', (loading) => _built(loading: loading)),
        ('kept', (loading) => _child(loading: loading)),
      ]) {
        testWidgets('$name content ready after $ms ms shows no skeleton and '
            'no dissolve, at once', (tester) async {
          await tester.pumpWidget(_app(at(true)));
          final ready = (ms / 8.333).floor();
          final samples = await traceReveal(
            tester,
            frames: 70,
            atFrame: {
              ready: () async {
                await tester.pumpWidget(_app(at(false)));
                expect(find.byKey(const Key('content')), findsOneWidget);
                // The data frame itself already shows the content.
                expect(sampleReveal(tester).overlay, isFalse);
              },
            },
          );
          expect(samples.where((s) => s.skeleton), isEmpty);
          expect(samples.where((s) => s.dissolving), isEmpty);
          expect(samples.skip(ready).where((s) => s.overlay), isEmpty);
          expect(find.byKey(const Key('content')), findsOneWidget);
          expect(tester.binding.transientCallbackCount, 0);
          await tester.pumpWidget(const SizedBox());
        });
      }
    }

    testWidgets('while loading within the grace the space is held, unpainted '
        'and unannounced as a skeleton', (tester) async {
      await tester.pumpWidget(_app(_built(loading: true, height: 64)));
      expect(find.byType(GlyphSkeleton), findsNothing);
      expect(find.byType(GlyphSkeleton, skipOffstage: false), findsOneWidget);
      expect(tester.getSize(find.byType(GlyphReveal)), const Size(300, 64));
      expect(GlyphSkeleton.debugSweepRunning, isFalse);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a load still running past 100 ms shows the skeleton, which '
        'stays on screen six full ticks from the frame that paints it, however '
        'soon the data follows', (tester) async {
      await tester.pumpWidget(_app(_built(loading: true)));
      await tester.pump(const Duration(milliseconds: 99));
      expect(sampleReveal(tester).skeleton, isFalse);
      // The grace ends at 100 ms; the next frame, at 109 ms, paints it.
      await tester.pump(const Duration(milliseconds: 10));
      expect(sampleReveal(tester).skeleton, isTrue);
      expect(GlyphSkeleton.debugSweepRunning, isTrue);
      // The data arrives in the next frame.
      await tester.pumpWidget(_app(_built(loading: false)));
      final samples = [
        sampleReveal(tester),
        ...await traceReveal(tester, frames: 60),
      ];
      final uncovered = samples.indexWhere((s) => s.dissolving);
      expect(uncovered, greaterThan(0));
      // Painted in the frame at 109 ms, the skeleton stays on screen the
      // full six ticks before the first frame that uncovers any cell.
      expect(
        revealFrame * uncovered,
        greaterThanOrEqualTo(Motion.skeletonMinimum),
      );
      for (final s in samples.take(uncovered)) {
        expect(s.skeleton, isTrue, reason: 'the skeleton flashed away');
      }
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('row-5')), findsOneWidget);
      expect(find.byKey(GlyphReveal.overlayKey), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a load that starts again waits out a new grace', (
      tester,
    ) async {
      await tester.pumpWidget(_app(_built(loading: false)));
      await tester.pumpWidget(_app(_built(loading: true)));
      await tester.pump(const Duration(milliseconds: 60));
      expect(sampleReveal(tester).skeleton, isFalse);
      await tester.pumpWidget(_app(_built(loading: false)));
      expect(find.byKey(const Key('row-0')), findsOneWidget);
      expect(sampleReveal(tester).overlay, isFalse);
      await tester.pump(Motion.grace);
      expect(sampleReveal(tester).skeleton, isFalse);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('sweep', () {
    testWidgets('rows clear top-down: the front takes one value per tick, '
        'lies on cell boundaries, and the first row is readable before the '
        'last', (tester) async {
      final samples = await _dissolve(
        tester,
        (loading) => _built(loading: loading),
      );
      final moving = samples.where((s) => s.dissolving).toList();
      expect(moving.length, greaterThan(8));
      expectOnTicks([for (final s in moving) s.front], reason: 'front');
      expectOnTicks([for (final s in moving) s.progress], reason: 'progress');
      await tester.pumpWidget(const SizedBox());

      // Replay frame by frame, reading the clip itself.
      await _toSkeleton(tester, (loading) => _built(loading: loading));
      await tester.pump(Motion.skeletonMinimum);
      await tester.pumpWidget(_app(_built(loading: false)));
      final dpr = tester.view.devicePixelRatio;
      final cell = GlyphReveal.cellSize(dpr);
      int? firstRow, lastRow;
      for (var i = 0; i < 90; i++) {
        await tester.pump(revealFrame);
        final clipper = revealClipper(tester);
        if (clipper == null) {
          firstRow ??= i;
          lastRow ??= i;
          break;
        }
        final size = revealClipSize(tester);
        final path = clipper.getClip(size);
        // The cover's top edge, scanned down the middle.
        var edge = 0.0;
        while (edge < size.height &&
            !path.contains(Offset(size.width / 2, edge + .01))) {
          edge += .25;
        }
        final rows = (size.height / cell.height + 1e-6).floor();
        final y0 = (size.height - rows * cell.height) / 2;
        final onBoundary =
            edge == 0 ||
            edge >= size.height ||
            ((edge - y0) / cell.height - ((edge - y0) / cell.height).round())
                    .abs() <
                .03;
        expect(onBoundary, isTrue, reason: 'frame $i: the edge at $edge');
        // Every point of a cell row is on one side of the edge.
        for (final x in [1.0, size.width / 3, size.width - 1]) {
          expect(path.contains(Offset(x, edge + .5)), edge < size.height);
        }
        if (edge > 10) firstRow ??= i;
        if (edge >= size.height) lastRow ??= i;
      }
      expect(firstRow, isNotNull);
      expect(lastRow, isNotNull);
      expect(firstRow!, lessThan(lastRow!));
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('wave', () {
    testWidgets('rings of whole cells clear from the centre, one step per '
        'tick', (tester) async {
      Widget at(bool loading) => _built(
        loading: loading,
        shape: GlyphRevealShape.wave,
        width: 320,
        height: 320,
        content: const SizedBox(key: Key('content'), width: 320, height: 320),
      );
      await _toSkeleton(tester, at);
      await tester.pump(Motion.skeletonMinimum);
      await tester.pumpWidget(_app(at(false)));
      final cell = GlyphReveal.cellSize(tester.view.devicePixelRatio);
      final fronts = <double>[];
      var sawHole = false;
      for (var i = 0; i < 90; i++) {
        await tester.pump(revealFrame);
        final clipper = revealClipper(tester);
        if (clipper == null) break;
        final size = revealClipSize(tester);
        fronts.add(clipper.frontAt(size));
        final path = clipper.getClip(size);
        final cols = (size.width / cell.width + 1e-6).floor();
        final rows = (size.height / cell.height + 1e-6).floor();
        final x0 = (size.width - cols * cell.width) / 2;
        final y0 = (size.height - rows * cell.height) / 2;
        // Each cell is covered or open as a whole: its four inner corners
        // agree.
        for (var r = 0; r < rows; r += 3) {
          for (var c = 0; c < cols; c += 3) {
            final cellRect = Rect.fromLTWH(
              x0 + c * cell.width,
              y0 + r * cell.height,
              cell.width,
              cell.height,
            ).deflate(.3);
            final corners = {
              path.contains(cellRect.topLeft),
              path.contains(cellRect.topRight),
              path.contains(cellRect.bottomLeft),
              path.contains(cellRect.bottomRight),
            };
            expect(corners, hasLength(1), reason: 'frame $i cell ($c, $r)');
          }
        }
        if (!path.contains(size.center(Offset.zero))) sawHole = true;
        // The centre opens before the corners.
        if (!path.contains(const Offset(2, 2))) {
          expect(path.contains(size.center(Offset.zero)), isFalse);
        }
      }
      expect(sawHole, isTrue);
      expectOnTicks(fronts, reason: 'wave front');
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('a thumbnail never dissolves: its skeleton gives way in one '
      'frame', (tester) async {
    final samples = await _dissolve(
      tester,
      (loading) => _child(
        loading: loading,
        shape: GlyphRevealShape.none,
        width: 52,
        height: 56,
      ),
      frames: 40,
    );
    expect(samples.where((s) => s.dissolving), isEmpty);
    expect(samples.first.overlay, isFalse);
    expect(find.text('Ready'), findsOneWidget);
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the length follows the size: a small card is done sooner than '
      'a whole screen, each within its cap', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Future<int> framesFor(Widget Function(bool) at) async {
      final samples = await _dissolve(tester, at, frames: 90);
      await tester.pumpWidget(const SizedBox());
      // From the first frame of the front to the first without an overlay.
      final start = samples.indexWhere((s) => s.dissolving);
      final end = samples.indexWhere((s) => !s.overlay, start);
      return end - start;
    }

    final card = await framesFor(
      (loading) => _built(
        loading: loading,
        width: 300,
        height: 48,
        content: const SizedBox(key: Key('content'), width: 300, height: 48),
      ),
    );
    final list = await framesFor(
      (loading) => _built(
        loading: loading,
        width: 412,
        height: 600,
        content: const SizedBox(key: Key('content'), width: 412, height: 600),
      ),
    );
    final screen = await framesFor(
      (loading) => _built(
        loading: loading,
        shape: GlyphRevealShape.wave,
        width: 412,
        height: 915,
        content: const SizedBox(key: Key('content'), width: 412, height: 915),
      ),
    );
    expect(card, lessThan(list));
    expect(list, lessThan(screen));
    // At most the shape's cap of ticks, four frames each, plus the frame
    // that removes the overlay.
    expect(list, lessThanOrEqualTo(9 * 4 + 2));
    expect(screen, lessThanOrEqualTo(15 * 4 + 2));
    expect(
      GlyphReveal.stepsFor(const Size(300, 48), GlyphRevealShape.sweep),
      lessThan(
        GlyphReveal.stepsFor(const Size(412, 600), GlyphRevealShape.sweep),
      ),
    );
    expect(
      GlyphReveal.stepsFor(const Size(412, 600), GlyphRevealShape.sweep),
      9,
    );
    expect(
      GlyphReveal.stepsFor(const Size(412, 915), GlyphRevealShape.wave),
      15,
    );
    expect(GlyphReveal.stepsFor(const Size(52, 56), GlyphRevealShape.none), 0);
  });

  group('hidden', () {
    testWidgets('a load under a muted ticker mode holds no ticker or timer, '
        'and shows its content at once when the tab is shown', (tester) async {
      Widget at(bool loading, bool shown) => TickerMode(
        enabled: shown,
        child: _built(loading: loading),
      );
      await tester.pumpWidget(_app(at(true, false)));
      await tester.pump(const Duration(milliseconds: 500));
      expect(sampleReveal(tester).skeleton, isFalse);
      expect(tester.binding.transientCallbackCount, 0);
      expect(tester.binding.hasScheduledFrame, isFalse);
      await tester.pumpWidget(_app(at(false, false)));
      expect(find.byKey(const Key('row-0')), findsOneWidget);
      expect(sampleReveal(tester).overlay, isFalse);
      await tester.pumpWidget(_app(at(false, true)));
      final samples = await traceReveal(tester, frames: 40);
      expect(samples.where((s) => s.overlay), isEmpty);
      expect(tester.binding.transientCallbackCount, 0);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a tab hidden mid-dissolve finishes it, holds no ticker, and '
        'does not replay it when shown again', (tester) async {
      Widget at(bool loading, [bool shown = true]) => TickerMode(
        enabled: shown,
        child: _built(loading: loading),
      );
      await _toSkeleton(tester, at);
      await tester.pump(Motion.skeletonMinimum);
      await tester.pumpWidget(_app(at(false)));
      await traceReveal(tester, frames: 6);
      expect(sampleReveal(tester).dissolving, isTrue);
      await tester.pumpWidget(_app(at(false, false)));
      await tester.pump(revealFrame);
      expect(sampleReveal(tester).overlay, isFalse);
      expect(tester.binding.transientCallbackCount, 0);
      await tester.pumpWidget(_app(at(false)));
      final samples = await traceReveal(tester, frames: 40);
      expect(samples.where((s) => s.overlay), isEmpty);
      expect(tester.binding.transientCallbackCount, 0);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a skeleton hidden mid-load resumes the grace when shown', (
      tester,
    ) async {
      Widget at(bool shown) =>
          TickerMode(enabled: shown, child: _built(loading: true));
      await tester.pumpWidget(_app(at(false)));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpWidget(_app(at(true)));
      await tester.pump(const Duration(milliseconds: 60));
      expect(sampleReveal(tester).skeleton, isFalse);
      await tester.pump(const Duration(milliseconds: 50));
      expect(sampleReveal(tester).skeleton, isTrue);
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('reduced motion: a static skeleton after the grace, the content '
      'in the frame it is ready, nothing left running', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        FakeAccessibilityFeatures.allOn;
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pumpWidget(_app(_built(loading: true)));
    await tester.pump(const Duration(milliseconds: 120));
    expect(sampleReveal(tester).skeleton, isTrue);
    expect(GlyphSkeleton.debugSweepRunning, isFalse);
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pumpWidget(_app(_built(loading: false)));
    expect(find.byKey(const Key('row-0')), findsOneWidget);
    expect(sampleReveal(tester).overlay, isFalse);
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.binding.hasScheduledFrame, isFalse);

    // Kept content under its cover, too.
    await tester.pumpWidget(_app(_child(loading: true)));
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pumpWidget(_app(_child(loading: false)));
    expect(sampleReveal(tester).overlay, isFalse);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the band sweeps only while the skeleton shows, then stops', (
    tester,
  ) async {
    await _toSkeleton(tester, (loading) => _child(loading: loading));
    final start = GlyphSkeleton.debugSweepSteps;
    await tester.pump(const Duration(milliseconds: 100));
    expect(GlyphSkeleton.debugSweepRunning, isTrue);
    expect(GlyphSkeleton.debugSweepSteps, greaterThan(start));
    await tester.pump(Motion.skeletonMinimum);
    await tester.pumpWidget(_app(_child(loading: false)));
    expect(GlyphSkeleton.debugSweepRunning, isFalse);
    await tester.pumpAndSettle();
    expect(find.byKey(GlyphReveal.overlayKey), findsNothing);
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.binding.hasScheduledFrame, isFalse);
    final stopped = GlyphSkeleton.debugSweepSteps;
    await tester.pump(const Duration(milliseconds: 500));
    expect(GlyphSkeleton.debugSweepSteps, stopped);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('no layout jump: the skeleton and the cover fill the content '
      'rectangle', (tester) async {
    await _toSkeleton(tester, (loading) => _child(loading: loading));
    final content = tester.getRect(find.byKey(const Key('content')));
    expect(content.size, const Size(160, 90));
    expect(tester.getRect(find.byType(GlyphSkeleton)), content);
    expect(tester.getRect(find.byType(GlyphReveal)), content);
    await tester.pump(Motion.skeletonMinimum);
    await tester.pumpWidget(_app(_child(loading: false)));
    await tester.pump(Motion.tick * 3);
    expect(sampleReveal(tester).dissolving, isTrue);
    expect(tester.getRect(find.byKey(const Key('content'))), content);
    expect(tester.getRect(find.byType(GlyphSkeleton)), content);
    // Mid-dissolve the content is laid out and tappable under the front.
    expect(find.text('Ready').hitTestable(), findsOneWidget);
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byType(GlyphReveal)), content);

    // Built-on-load content takes the skeleton's place at the same size.
    Widget built(bool loading) => GlyphReveal.builder(
      loading: loading,
      skeleton: const GlyphSkeleton.box(width: 120, height: 64),
      builder: (_) => const SizedBox(
        key: Key('built'),
        width: 120,
        height: 64,
        child: Text('Built'),
      ),
    );
    await _toSkeleton(tester, built);
    final before = tester.getRect(find.byType(GlyphReveal));
    expect(find.text('Built'), findsNothing);
    await tester.pump(Motion.skeletonMinimum);
    await tester.pumpWidget(_app(built(false)));
    expect(find.text('Built'), findsOneWidget);
    expect(tester.getRect(find.byType(GlyphReveal)), before);
    expect(tester.getRect(find.byKey(const Key('built'))), before);
    await tester.pumpAndSettle();
    expect(find.byType(GlyphSkeleton), findsNothing);
    expect(tester.getRect(find.byType(GlyphReveal)), before);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('one loading label while loading, none after', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(_app(_child(loading: true, label: 'Loading')));
    expect(find.bySemanticsLabel('Loading'), findsOneWidget);
    await tester.pump(Motion.grace + revealFrame);
    expect(find.bySemanticsLabel('Loading'), findsOneWidget);
    await tester.pump(Motion.skeletonMinimum);
    await tester.pumpWidget(_app(_child(loading: false, label: 'Loading')));
    expect(find.bySemanticsLabel('Loading'), findsNothing);
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Loading'), findsNothing);
    semantics.dispose();
    await tester.pumpWidget(const SizedBox());
  });

  group('covered content', () {
    Widget tappable(bool loading, VoidCallback onTap) => GlyphReveal(
      loading: loading,
      semanticLabel: 'Loading',
      skeleton: const GlyphSkeleton.box(),
      child: GestureDetector(
        onTap: onTap,
        child: const SizedBox(
          key: Key('content'),
          width: 160,
          height: 90,
          child: Text('Ready'),
        ),
      ),
    );
    final content = find.byKey(const Key('content'));

    testWidgets('a tap on kept content under the cover or the skeleton does '
        'nothing; once the front starts it reaches the content', (
      tester,
    ) async {
      var taps = 0;
      void onTap() => taps++;
      await tester.pumpWidget(_app(tappable(true, onTap)));
      await tester.tap(content, warnIfMissed: false);
      expect(taps, 0, reason: 'under the plain cover');
      await tester.pump(Motion.grace + revealFrame);
      expect(sampleReveal(tester).skeleton, isTrue);
      await tester.tap(content, warnIfMissed: false);
      expect(taps, 0, reason: 'under the skeleton');
      await tester.pump(Motion.skeletonMinimum);
      await tester.pumpWidget(_app(tappable(false, onTap)));
      await tester.pump(revealFrame);
      expect(sampleReveal(tester).dissolving, isTrue);
      await tester.tap(content);
      expect(taps, 1, reason: 'while the front moves');
      await tester.pumpAndSettle();
      expect(sampleReveal(tester).overlay, isFalse);
      await tester.tap(content);
      expect(taps, 2, reason: 'shown');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('kept content under the cover or the skeleton is not in the '
        'semantics tree; the loading label is the one node, and the content '
        'is announced once shown', (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(_app(tappable(true, () {})));
      expect(find.bySemanticsLabel('Ready'), findsNothing);
      expect(find.bySemanticsLabel('Loading'), findsOneWidget);
      await tester.pump(Motion.grace + revealFrame);
      expect(sampleReveal(tester).skeleton, isTrue);
      expect(find.bySemanticsLabel('Ready'), findsNothing);
      expect(find.bySemanticsLabel('Loading'), findsOneWidget);
      await tester.pump(Motion.skeletonMinimum);
      await tester.pumpWidget(_app(tappable(false, () {})));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Ready'), findsOneWidget);
      expect(find.bySemanticsLabel('Loading'), findsNothing);
      semantics.dispose();
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('cached content mounts without a reveal', (tester) async {
    await tester.pumpWidget(_app(_child(loading: false)));
    expect(find.byType(GlyphSkeleton), findsNothing);
    expect(find.byKey(GlyphReveal.overlayKey), findsNothing);
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pumpWidget(const SizedBox());
  });

  group('one entrance', () {
    Widget at(bool loading) => GlyphReveal.builder(
      loading: loading,
      shape: GlyphRevealShape.sweep,
      skeleton: const GlyphSkeleton.box(width: 200, height: 80),
      builder: (_) => const SizedBox(
        width: 200,
        height: 80,
        child: StaggeredEntrance(index: 0, child: Text('Section')),
      ),
    );

    double opacity(WidgetTester tester) => tester
        .widget<FadeTransition>(
          find
              .ancestor(
                of: find.text('Section'),
                matching: find.byType(FadeTransition),
              )
              .first,
        )
        .opacity
        .value;

    testWidgets('an entrance under a dissolve shows at rest from its first '
        'frame', (tester) async {
      await _toSkeleton(tester, at);
      await tester.pump(Motion.skeletonMinimum);
      await tester.pumpWidget(_app(at(false)));
      expect(opacity(tester), 1);
      await tester.pump(revealFrame);
      expect(opacity(tester), 1);
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('content ready within the grace keeps its own entrance', (
      tester,
    ) async {
      await tester.pumpWidget(_app(at(true)));
      await tester.pump(const Duration(milliseconds: 40));
      await tester.pumpWidget(_app(at(false)));
      await tester.pump(revealFrame);
      await tester.pump(const Duration(milliseconds: 50));
      expect(opacity(tester), inExclusiveRange(0, 1));
      await tester.pumpAndSettle();
      expect(opacity(tester), 1);
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('kept content under its cover keeps that cover through the '
      'grace, and its glyph ink fades into it', (tester) async {
    const outer = Key('outer');
    await tester.pumpWidget(
      _app(RepaintBoundary(key: outer, child: _child(loading: true))),
    );
    expect(find.byKey(GlyphReveal.overlayKey), findsOneWidget);
    expect(sampleReveal(tester).skeleton, isFalse);
    final cover = _theme.extension<WorkoutTokens>()!.bg;
    final box = tester.renderObject<RenderRepaintBoundary>(find.byKey(outer));
    final bytes = await tester.runAsync(() async {
      final image = await box.toImage(pixelRatio: 1);
      final data = await image.toByteData();
      image.dispose();
      return data!;
    });
    // The text under the cover is hidden: one colour throughout.
    final first = bytes!.getUint32(0);
    for (var i = 0; i < bytes.lengthInBytes; i += 4 * 97) {
      expect(bytes.getUint32(i), first);
    }
    expect(cover.a, 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('without a cover what the reveal sits on shows until the front '
      'opens the content; with one it is covered', (tester) async {
    const outer = Key('outer');
    const page = Color(0xFF2040FF), ready = Color(0xFF00FF00);
    const cover = Color(0xFFFF0000);
    Widget app({required bool loading, Color? fill}) => _app(
      RepaintBoundary(
        key: outer,
        child: ColoredBox(
          color: page,
          child: GlyphReveal(
            loading: loading,
            fromMark: true,
            cover: fill,
            // Nothing drawn by the skeleton itself.
            skeleton: const SizedBox.expand(),
            child: const Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 160,
                  height: 20,
                  child: ColoredBox(color: ready),
                ),
                GlyphRevealMark(
                  top: true,
                  child: SizedBox(
                    width: 160,
                    height: 500,
                    child: ColoredBox(color: ready),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    late Uint8List bytes;
    Future<void> draw() async =>
        bytes = await boundaryBytes(tester, find.byKey(outer), 1);
    Color at(int x, int y) {
      final i = (y * 160 + x) * 4;
      return Color.fromARGB(255, bytes[i], bytes[i + 1], bytes[i + 2]);
    }

    for (final fill in [null, cover]) {
      final behind = fill ?? page;
      await tester.pumpWidget(app(loading: true, fill: fill));
      for (final when in ['grace', 'skeleton']) {
        await draw();
        expect(at(80, 10), ready, reason: '$when: above the mark');
        for (final (x, y) in [(0, 20), (80, 270), (159, 519)]) {
          expect(at(x, y), behind, reason: '$when $x $y');
        }
        await tester.pump(Motion.grace * 2);
        await tester.pump(Motion.skeletonMinimum);
      }
      await tester.pumpWidget(app(loading: false, fill: fill));
      await tester.pump(Motion.tick * 2);
      expect(sampleReveal(tester).dissolving, isTrue);
      await draw();
      // The wave opens from the marked part's own centre. The page shows
      // below what is left of the reveal, never the cleared content.
      var opened = 0, held = 0;
      for (var y = 20; y < 520; y++) {
        final color = at(2, y);
        if (color == behind) held++;
        if (at(80, y).g > .5) opened++;
      }
      expect(opened, greaterThan(20));
      expect(held, greaterThan(200));
      await tester.pumpAndSettle();
      await draw();
      for (final (x, y) in [(0, 20), (80, 270), (159, 519)]) {
        expect(at(x, y), ready, reason: 'ready $x $y');
      }
      await tester.pumpWidget(const SizedBox());
    }
  });
}
