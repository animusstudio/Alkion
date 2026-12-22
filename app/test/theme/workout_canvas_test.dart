import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:alkion/theme/motion.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/theme/workout_canvas.dart';
import 'package:alkion/util/power_save.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/wave_canvas.dart';

Widget canvas({
  bool reducedMotion = false,
  bool ticking = true,
  Brightness brightness = Brightness.dark,
  double dpr = 1,
  WaveLevel level = WaveLevel.home,
  ValueListenable<bool>? covered,
  bool Function()? moving,
  Widget child = const SizedBox(width: 90, height: 90),
}) => MediaQuery(
  data: MediaQueryData(disableAnimations: reducedMotion, devicePixelRatio: dpr),
  child: Theme(
    data: ThemeData(extensions: [tokensOf(brightness)]),
    child: TickerMode(
      enabled: ticking,
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: WorkoutCanvas(
            level: level,
            covered: covered,
            moving: moving,
            child: child,
          ),
        ),
      ),
    ),
  ),
);

const _second = Duration(seconds: 1);

/// Lets a second pass without drawing; whether the canvas asked for a frame.
Future<bool> _asksForFrame(WidgetTester tester) async {
  await tester.pump();
  await tester.binding.delayed(_second);
  return tester.binding.hasScheduledFrame;
}

void main() {
  test('text over the brightest dot keeps 4.5:1 in both themes', () {
    for (final brightness in Brightness.values) {
      final tokens = tokensOf(brightness);
      for (final level in WaveLevel.values) {
        final peak = level.peakOn(tokens.bg);
        if (brightness == Brightness.light) {
          expect(peak, lessThanOrEqualTo(.09));
        } else {
          expect(peak, level == WaveLevel.home ? .14 : .08);
        }
        final dot = Color.alphaBlend(
          tokens.text.withValues(alpha: peak),
          tokens.bg,
        );
        for (final (name, color) in [
          ('text', tokens.text),
          ('dim', tokens.dim),
          ('accent', tokens.accentText),
        ]) {
          expect(
            contrastRatio(color, dot),
            greaterThanOrEqualTo(4.5),
            reason: '$name, ${level.name}, ${brightness.name}',
          );
        }
      }
    }
  });

  test('the strength falls to a trace by two thirds of the screen, and in '
      'the live workout eases to 3 % without a step', () {
    for (final level in [WaveLevel.home, WaveLevel.page]) {
      expect(level.strengthAt(0), 1);
      expect(level.strengthAt(.3), closeTo(.55, 1e-9));
      expect(level.strengthAt(2 / 3), closeTo(.12, 1e-9));
    }
    const live = WaveLevel.live;
    expect(live.strengthAt(.1), 1);
    expect(live.peak * live.strengthAt(.5), closeTo(.032, 1e-9));
    for (var y = 0.0; y < 1; y += .01) {
      final fall = live.strengthAt(y) - live.strengthAt(y + .01);
      expect(fall, inInclusiveRange(0, .03));
    }
  });

  testWidgets('without the shader the canvas is the page colour and asks for '
      'nothing', (tester) async {
    await tester.pumpWidget(canvas());
    expect(
      await imagesDuring(() => pumpSteps(tester, _second)),
      0,
      reason: 'no field',
    );
    expect(await _asksForFrame(tester), isFalse);
    final fill = tester.widget<ColoredBox>(
      find.descendant(
        of: find.byType(WorkoutCanvas),
        matching: find.byType(ColoredBox),
      ),
    );
    expect(fill.color, tokensOf(Brightness.dark).bg);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ten steps a second, one image each, and the content is '
      'neither built nor painted for them', (tester) async {
    await installWaves(tester);
    var builds = 0, paints = 0, taps = 0;
    await tester.pumpWidget(
      canvas(
        child: Builder(
          builder: (_) {
            builds++;
            return GestureDetector(
              onTap: () => taps++,
              child: CustomPaint(
                painter: _Counter(() => paints++),
                size: const Size(90, 90),
              ),
            );
          },
        ),
      ),
    );
    final built = builds, painted = paints;
    final from = WaveField.position;
    // Ten frames between two steps draw the image there is.
    expect(
      await imagesDuring(() async {
        for (var i = 0; i < 120; i++) {
          await tester.pump(const Duration(microseconds: 8333));
          tester.binding.scheduleFrame();
        }
      }),
      inInclusiveRange(9, 10),
    );
    // About 7 dp a second at 230 dp to a unit.
    expect(WaveField.position - from, closeTo(.048, .006));
    expect((builds, paints), (built, painted));
    expect(tester.binding.transientCallbackCount, 0, reason: 'no ticker');
    await tester.tap(find.byType(GestureDetector));
    expect(taps, 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('reduced motion shows one still field', (tester) async {
    await installWaves(tester);
    expect(
      await imagesDuring(() async {
        await tester.pumpWidget(canvas(reducedMotion: true));
        await pumpSteps(tester, _second);
      }),
      1,
    );
    expect(await _asksForFrame(tester), isFalse);
    await tester.pumpWidget(canvas());
    expect(await _asksForFrame(tester), isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a new theme, size or pixel ratio draws the field again', (
    tester,
  ) async {
    await installWaves(tester);
    Future<int> drawn({
      Brightness brightness = Brightness.light,
      double size = 120,
      double dpr = 2,
    }) => imagesDuring(
      () => tester.pumpWidget(
        canvas(
          reducedMotion: true,
          brightness: brightness,
          dpr: dpr,
          child: SizedBox.square(dimension: size),
        ),
      ),
    );
    expect(await drawn(brightness: Brightness.dark, size: 90, dpr: 1), 1);
    expect(await drawn(size: 90, dpr: 1), 1, reason: 'theme');
    expect(await drawn(dpr: 1), 1, reason: 'size');
    expect(await drawn(), 1, reason: 'pixel ratio');
    expect(await drawn(), 0, reason: 'nothing new');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('back in front, the app makes the image again even when the '
      'field is still', (tester) async {
    await installWaves(tester);
    addTearDown(() => PowerSave.on.value = false);
    void go(AppLifecycleState state) =>
        tester.binding.handleAppLifecycleStateChanged(state);
    go(AppLifecycleState.resumed);
    for (final reduced in [true, false]) {
      PowerSave.on.value = !reduced;
      await tester.pumpWidget(canvas(reducedMotion: reduced));
      final at = WaveField.position;
      expect(
        await imagesDuring(() async {
          go(AppLifecycleState.inactive);
          go(AppLifecycleState.hidden);
          go(AppLifecycleState.inactive);
          await tester.pump();
        }),
        0,
      );
      expect(
        await imagesDuring(() async {
          go(AppLifecycleState.resumed);
          await tester.pump();
          await pumpSteps(tester, _second);
        }),
        1,
        reason: reduced ? 'reduced motion' : 'battery saver',
      );
      expect(WaveField.position, at);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('no frame while the app, the tab or the canvas is hidden or '
      'battery saver is on; then it goes on from there', (tester) async {
    await installWaves(tester);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    addTearDown(() => PowerSave.on.value = false);
    final covered = ValueNotifier(false);
    addTearDown(covered.dispose);
    await tester.pumpWidget(canvas(covered: covered));
    expect(await _asksForFrame(tester), isTrue);

    Future<void> still(
      String why,
      Future<void> Function() stop,
      Future<void> Function() go,
    ) async {
      await stop();
      final at = WaveField.position;
      expect(await _asksForFrame(tester), isFalse, reason: why);
      expect(WaveField.position, at, reason: why);
      await go();
      expect(await _asksForFrame(tester), isTrue, reason: 'after $why');
      expect(WaveField.position - at, lessThan(.06), reason: why);
    }

    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      // While hidden the binding schedules no frame at all: the position
      // tells whether the timer ran.
      await still(
        state.name,
        () async => tester.binding.handleAppLifecycleStateChanged(state),
        () async => tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        ),
      );
    }
    await still(
      'hidden tab',
      () => tester.pumpWidget(canvas(covered: covered, ticking: false)),
      () => tester.pumpWidget(canvas(covered: covered)),
    );
    await still(
      'covered',
      () async => covered.value = true,
      () async => covered.value = false,
    );
    await still(
      'battery saver',
      () async => PowerSave.on.value = true,
      () async => PowerSave.on.value = false,
    );
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });

  testWidgets('holds still while a page scrolls and while a tab moves', (
    tester,
  ) async {
    await installWaves(tester);
    var moving = false;
    await tester.pumpWidget(
      canvas(
        moving: () => moving,
        child: SizedBox(
          width: 200,
          height: 200,
          child: ListView(children: const [SizedBox(height: 2000)]),
        ),
      ),
    );
    await pumpSteps(tester, _second);
    final drag = await tester.startGesture(
      tester.getCenter(find.byType(ListView)),
    );
    await drag.moveBy(const Offset(0, -30));
    await tester.pump(const Duration(milliseconds: 100));
    var at = WaveField.position;
    for (var i = 0; i < 60; i++) {
      await drag.moveBy(const Offset(0, -3));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(WaveField.position, at);
    await drag.up();
    await pumpSteps(tester, _second);
    expect(WaveField.position, greaterThan(at));

    moving = true;
    at = WaveField.position;
    await pumpSteps(tester, _second);
    expect(WaveField.position, at);
    moving = false;
    await pumpSteps(tester, _second);
    expect(WaveField.position, greaterThan(at));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a route that opens over the canvas goes on where it was, and '
      'neither moves while the route does', (tester) async {
    await installWaves(tester);
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        home: const WorkoutCanvas(
          level: WaveLevel.home,
          child: SizedBox.expand(),
        ),
      ),
    );
    await pumpSteps(tester, _second);
    final at = WaveField.position;
    navigator.currentState!.push(
      PageRouteBuilder<void>(
        transitionDuration: _second,
        reverseTransitionDuration: Motion.slow,
        pageBuilder: (_, _, _) => const WorkoutCanvas(
          level: WaveLevel.live,
          child: SizedBox.expand(),
        ),
      ),
    );
    await tester.pump();
    await pumpSteps(tester, const Duration(milliseconds: 900));
    expect(WaveField.position, at);
    await tester.pump(_second);
    // One canvas steps, not both.
    await pumpSteps(tester, _second);
    final open = WaveField.position;
    expect(open - at, inInclusiveRange(.03, .06));
    navigator.currentState!.pop();
    await tester.pump();
    await pumpSteps(tester, Motion.slow);
    expect(WaveField.position, open);
    await tester.pump(_second);
    await pumpSteps(tester, _second);
    expect(WaveField.position, greaterThan(open));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a canvas shown again draws the position the one above reached, '
      'before its page has moved away', (tester) async {
    await installWaves(tester);
    final navigator = GlobalKey<NavigatorState>();
    const page = WorkoutCanvas(child: SizedBox.expand());
    await tester.pumpWidget(MaterialApp(navigatorKey: navigator, home: page));
    navigator.currentState!.push(
      PageRouteBuilder<void>(
        reverseTransitionDuration: Motion.slow,
        pageBuilder: (_, _, _) => page,
      ),
    );
    await tester.pump();
    final from = WaveField.position;
    await pumpSteps(tester, _second * 5);
    final reached = WaveField.position;
    expect(reached - from, greaterThan(.15));

    navigator.currentState!.pop();
    expect(await imagesDuring(tester.pump), 1, reason: 'the first frame');
    // Then nothing until its first step, which is one step on.
    var frames = 0;
    while (WaveField.position == reached && frames < 20) {
      final made = await imagesDuring(
        () => tester.pump(const Duration(milliseconds: 50)),
      );
      expect(made, WaveField.position == reached ? 0 : 1);
      frames++;
    }
    expect(frames, greaterThan(Motion.slow.inMilliseconds ~/ 50));
    expect(WaveField.position - reached, closeTo(.0048, 1e-9));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('every image is disposed', (tester) async {
    await installWaves(tester);
    var held = 0, most = 0;
    ui.Image.onCreate = (_) => most = math.max(most, ++held);
    ui.Image.onDispose = (_) => held--;
    addTearDown(() {
      ui.Image.onCreate = null;
      ui.Image.onDispose = null;
    });
    await tester.pumpWidget(canvas());
    await pumpSteps(tester, _second * 3);
    await tester.pumpWidget(canvas(level: WaveLevel.live));
    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    expect(held, 0);
    expect(most, lessThanOrEqualTo(2));
    expect(tester.takeException(), isNull);
  });
}

class _Counter extends CustomPainter {
  const _Counter(this.onPaint);
  final VoidCallback onPaint;

  @override
  void paint(Canvas canvas, Size size) => onPaint();

  @override
  bool shouldRepaint(_Counter oldDelegate) => false;
}
