import 'package:alkion/theme/motion.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';

/// One 120 Hz frame.
const frame = Duration(microseconds: 8333);

const _body = Key('fold-body');
const _below = Key('fold-below');

/// A fold over a body [height] dp tall, with a row below it.
Widget host({
  required bool open,
  double height = 386,
  bool maintainState = false,
  bool reduced = false,
  bool given = true,
  Widget? body,
}) => Directionality(
  textDirection: TextDirection.ltr,
  child: MediaQuery(
    data: MediaQueryData(
      size: const Size(412, 915),
      disableAnimations: reduced,
    ),
    child: Align(
      alignment: Alignment.topCenter,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 40),
          Fold(
            open: open,
            maintainState: maintainState,
            child: given ? body ?? SizedBox(key: _body, height: height) : null,
          ),
          const SizedBox(key: _below, height: 20),
        ],
      ),
    ),
  ),
);

double foldHeight(WidgetTester tester) =>
    tester.getSize(find.byType(Fold)).height;

double belowTop(WidgetTester tester) =>
    tester.getTopLeft(find.byKey(_below)).dy;

/// One frame of a trace: the fold's height and the top of the row below.
typedef Sample = ({double height, double below});

/// Pumps 120 Hz frames for [length], sampling each one.
Future<List<Sample>> trace(
  WidgetTester tester, {
  Duration length = const Duration(milliseconds: 600),
  void Function(int frame)? onFrame,
}) async {
  final samples = <Sample>[];
  final frames = length.inMicroseconds ~/ frame.inMicroseconds;
  for (var i = 0; i < frames; i++) {
    onFrame?.call(i);
    await tester.pump(frame);
    samples.add((height: foldHeight(tester), below: belowTop(tester)));
  }
  return samples;
}

List<double> steps(List<double> values) => [
  for (var i = 1; i < values.length; i++) values[i] - values[i - 1],
];

/// The row below moves by exactly the fold's own step in every frame.
void expectNeighbourFollows(List<Sample> samples, {double first = 0}) {
  var previous = (height: first, below: 40 + first);
  for (final s in samples) {
    expect(
      s.below - previous.below,
      closeTo(s.height - previous.height, 1e-6),
      reason: 'the row below moved apart from the fold',
    );
    previous = s;
  }
}

/// Whether nothing is left to animate: no ticker and no frame waiting.
bool idle(WidgetTester tester) =>
    tester.binding.transientCallbackCount == 0 &&
    !tester.binding.hasScheduledFrame;

void main() {
  testWidgets('opens on the spring from the tap frame: every frame moves, '
      'no step is large, the row below follows, and the ticker stops', (
    tester,
  ) async {
    await tester.pumpWidget(host(open: false));
    expect(find.byKey(_body), findsNothing);
    expect(foldHeight(tester), 0);

    await tester.pumpWidget(host(open: true));
    expect(foldHeight(tester), 0, reason: 'the tap frame lays the body out');
    expect(find.byKey(_body), findsOneWidget);
    final samples = await trace(tester);
    final heights = [0.0, ...samples.map((s) => s.height)];
    final moves = steps(heights);
    final settled = heights.indexWhere((h) => h == 386);
    expect(settled, greaterThan(0));
    // Each frame up to the end moves, by at most 6 % of the travel.
    for (final m in moves.take(settled)) {
      expect(m, greaterThan(0));
      expect(m, lessThanOrEqualTo(386 * .06));
    }
    expect(moves.first, lessThan(386 * .02), reason: 'a soft first frame');
    expect(heights.skip(settled), everyElement(386));
    expect(settled * frame.inMicroseconds / 1000, lessThan(400));
    expectNeighbourFollows(samples);
    expect(idle(tester), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a collapse is the expansion reversed, with the body still '
      'mounted until it is closed', (tester) async {
    await tester.pumpWidget(host(open: true));
    await tester.pumpWidget(host(open: false));
    expect(foldHeight(tester), 386);
    final samples = <Sample>[];
    for (var i = 0; i < 12; i++) {
      await tester.pump(frame);
      samples.add((height: foldHeight(tester), below: belowTop(tester)));
    }
    final mid = foldHeight(tester);
    expect(mid, inExclusiveRange(0, 386));
    expect(find.byKey(_body), findsOneWidget, reason: 'mounted mid-collapse');
    samples.addAll(await trace(tester));
    final heights = [386.0, ...samples.map((s) => s.height)];
    for (final m in steps(heights)) {
      expect(m, lessThanOrEqualTo(0));
      expect(m, greaterThanOrEqualTo(-386 * .06));
    }
    expect(heights.last, 0);
    expectNeighbourFollows(samples, first: 386);
    expect(find.byKey(_body), findsNothing, reason: 'dropped once closed');
    expect(idle(tester), isTrue);
  });

  testWidgets('a reversal mid-way continues from the current height', (
    tester,
  ) async {
    await tester.pumpWidget(host(open: false));
    await tester.pumpWidget(host(open: true));
    final opening = await trace(tester, length: frame * 12);
    final before = opening.last.height;
    expect(before, inExclusiveRange(40, 346));
    final step = before - opening[opening.length - 2].height;
    await tester.pumpWidget(host(open: false));
    expect(foldHeight(tester), closeTo(before, 1e-6));
    final samples = await trace(tester);
    final heights = [before, ...samples.map((s) => s.height)];
    final moves = steps(heights);
    // The first frame after the turn moves no more than a frame did before.
    expect(moves.first.abs(), lessThanOrEqualTo(step.abs() + 1e-6));
    // The spring may carry on opening briefly; once it turns it never grows.
    final turn = moves.indexWhere((m) => m < 0);
    expect(turn, greaterThanOrEqualTo(0));
    expect(moves.skip(turn), everyElement(lessThanOrEqualTo(0)));
    expect(heights.reduce((a, b) => a > b ? a : b), lessThan(386));
    expect(heights.last, 0);
    expectNeighbourFollows(samples, first: before);
    expect(find.byKey(_body), findsNothing);
  });

  for (final late in [0, 3, 12]) {
    testWidgets('a body that grows $late frames into the expansion retargets '
        'without a stall or a jump', (tester) async {
      final height = ValueNotifier<double>(108);
      addTearDown(height.dispose);
      final body = ValueListenableBuilder<double>(
        valueListenable: height,
        builder: (_, h, _) => SizedBox(key: _body, height: h),
      );
      await tester.pumpWidget(host(open: false, body: body));
      await tester.pumpWidget(host(open: true, body: body));
      if (late == 0) height.value = 386;
      final samples = await trace(
        tester,
        onFrame: (i) {
          if (i + 1 == late) height.value = 386;
        },
      );
      final heights = [0.0, ...samples.map((s) => s.height)];
      final moves = steps(heights);
      final settled = heights.indexWhere((h) => h == 386);
      expect(settled, greaterThan(late));
      for (final m in moves.take(settled)) {
        expect(m, greaterThan(0), reason: 'no stalled frame: $heights');
        expect(m, lessThanOrEqualTo(386 * .06), reason: 'no jump: $heights');
      }
      expect(heights.skip(settled), everyElement(386));
      expectNeighbourFollows(samples);
      expect(idle(tester), isTrue);
    });
  }

  testWidgets('under reduced motion every change takes one frame, with no '
      'framework error and no ticker left running', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        FakeAccessibilityFeatures.allOn;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    Widget reduced(bool open, double height) =>
        host(open: open, height: height, reduced: true);
    await tester.pumpWidget(reduced(false, 108));
    await tester.pumpWidget(reduced(true, 108));
    expect(foldHeight(tester), 108);
    expect(idle(tester), isTrue);
    await tester.pumpWidget(reduced(true, 386));
    expect(foldHeight(tester), 386);
    expect(idle(tester), isTrue);
    await tester.pumpWidget(reduced(false, 386));
    expect(foldHeight(tester), 0);
    expect(find.byKey(_body), findsNothing);
    await tester.pump();
    expect(idle(tester), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reduced motion switched on mid-way ends the motion at once', (
    tester,
  ) async {
    await tester.pumpWidget(host(open: false));
    await tester.pumpWidget(host(open: true));
    await trace(tester, length: frame * 6);
    await tester.pumpWidget(host(open: true, reduced: true));
    expect(foldHeight(tester), 386);
    await tester.pump();
    expect(idle(tester), isTrue);
  });

  testWidgets('maintainState keeps a closed body mounted offstage', (
    tester,
  ) async {
    final body = _Counter(key: _body);
    await tester.pumpWidget(host(open: true, maintainState: true, body: body));
    await tester.tap(find.byKey(_body));
    await tester.pumpWidget(host(open: false, maintainState: true, body: body));
    await tester.pumpAndSettle();
    expect(foldHeight(tester), 0);
    expect(find.byKey(_body), findsNothing);
    expect(find.byKey(_body, skipOffstage: false), findsOneWidget);
    await tester.pumpWidget(host(open: true, maintainState: true, body: body));
    await tester.pumpAndSettle();
    expect(find.text('1'), findsOneWidget, reason: 'its state was kept');
  });

  testWidgets('a fold closed with no child keeps the last one until it has '
      'closed', (tester) async {
    await tester.pumpWidget(host(open: true));
    await tester.pumpWidget(host(open: false, given: false));
    await tester.pump(frame * 12);
    expect(find.byKey(_body), findsOneWidget);
    expect(foldHeight(tester), inExclusiveRange(0, 386));
    await tester.pumpAndSettle();
    expect(find.byKey(_body), findsNothing);
    expect(foldHeight(tester), 0);
  });

  testWidgets('a resting fold follows a fold inside it frame for frame', (
    tester,
  ) async {
    Widget nested(bool inner) => host(
      open: true,
      body: Column(
        key: _body,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 50),
          Fold(open: inner, child: const SizedBox(height: 200)),
        ],
      ),
    );
    double inner() => tester.getSize(find.byType(Fold).last).height;
    double outer() => tester.getSize(find.byType(Fold).first).height;
    await tester.pumpWidget(nested(true));
    expect(outer(), 250);
    for (final open in [false, true]) {
      await tester.pumpWidget(nested(open));
      for (var i = 0; i < 60; i++) {
        await tester.pump(frame);
        expect(outer(), 50 + inner());
      }
      expect(inner(), open ? 200 : 0);
    }
    expect(idle(tester), isTrue);
  });

  testWidgets('a closing body takes no taps', (tester) async {
    var taps = 0;
    final body = GestureDetector(
      key: _body,
      behavior: HitTestBehavior.opaque,
      onTap: () => taps++,
      child: const SizedBox(height: 386),
    );
    await tester.pumpWidget(host(open: true, body: body));
    await tester.pumpWidget(host(open: false, body: body));
    await tester.pump(frame * 6);
    await tester.tapAt(const Offset(200, 60));
    expect(taps, 0);
    await tester.pumpAndSettle();
  });

  // A hardware keyboard: Tab must not reach a control in a closed fold, and
  // focus held in a fold leaves it when the fold closes.
  for (final maintainState in [false, true]) {
    testWidgets('a closing fold gives up focus and its body cannot take it '
        '${maintainState ? 'while kept offstage' : 'until it is open again'}', (
      tester,
    ) async {
      final node = FocusNode();
      addTearDown(node.dispose);
      final body = Focus(
        key: _body,
        focusNode: node,
        child: const SizedBox(height: 386),
      );
      Widget at({required bool open}) =>
          host(open: open, maintainState: maintainState, body: body);
      await tester.pumpWidget(at(open: true));
      expect(node.canRequestFocus, isTrue);
      node.requestFocus();
      await tester.pump();
      expect(node.hasFocus, isTrue);

      await tester.pumpWidget(at(open: false));
      await tester.pump(frame * 6);
      expect(find.byKey(_body), findsOneWidget, reason: 'still closing');
      expect(node.hasFocus, isFalse);
      expect(node.canRequestFocus, isFalse);
      node.requestFocus();
      await tester.pump();
      expect(node.hasFocus, isFalse);
      await tester.pumpAndSettle();
      if (maintainState) {
        expect(find.byKey(_body, skipOffstage: false), findsOneWidget);
        expect(node.canRequestFocus, isFalse);
        node.requestFocus();
        await tester.pump();
        expect(node.hasFocus, isFalse);
      }

      await tester.pumpWidget(at(open: true));
      await tester.pump();
      expect(node.canRequestFocus, isTrue);
      node.requestFocus();
      await tester.pump();
      expect(node.hasFocus, isTrue);
      await tester.pumpAndSettle();
    });
  }

  testWidgets('the chevron turns with the fold, frame for frame', (
    tester,
  ) async {
    Widget pair(bool open) => Directionality(
      textDirection: TextDirection.ltr,
      child: Column(
        children: [
          FoldChevron(open: open, child: const SizedBox(width: 16, height: 16)),
          Fold(open: open, child: const SizedBox(height: 386)),
        ],
      ),
    );
    double turns() => tester
        .widget<RotationTransition>(find.byType(RotationTransition))
        .turns
        .value;
    await tester.pumpWidget(pair(false));
    await tester.pumpWidget(pair(true));
    for (var i = 0; i < 60; i++) {
      await tester.pump(frame);
      expect(turns() / .25, closeTo(foldHeight(tester) / 386, .01));
    }
    await tester.pumpWidget(pair(false));
    for (var i = 0; i < 60; i++) {
      await tester.pump(frame);
      expect(turns() / .25, closeTo(foldHeight(tester) / 386, .01));
    }
    expect(turns(), 0);
    await tester.pumpAndSettle();
  });

  testWidgets('a fold moved to another parent mid-way keeps opening', (
    tester,
  ) async {
    final key = GlobalKey();
    Widget moved({required bool open, required bool wrapped}) {
      final fold = Fold(
        key: key,
        open: open,
        child: const SizedBox(height: 300),
      );
      return Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topCenter,
          child: wrapped
              ? Padding(padding: EdgeInsets.zero, child: fold)
              : fold,
        ),
      );
    }

    await tester.pumpWidget(moved(open: false, wrapped: false));
    await tester.pumpWidget(moved(open: true, wrapped: false));
    for (var i = 0; i < 8; i++) {
      await tester.pump(frame);
    }
    final before = foldHeight(tester);
    expect(before, inExclusiveRange(0, 300));
    await tester.pumpWidget(moved(open: true, wrapped: true));
    var last = foldHeight(tester);
    for (var i = 0; i < 60; i++) {
      await tester.pump(frame);
      final height = foldHeight(tester);
      expect(height, greaterThanOrEqualTo(last));
      expect(height - last, lessThanOrEqualTo(300 * .06));
      last = height;
    }
    expect(last, 300, reason: 'the reparented fold finished opening');
    expect(idle(tester), isTrue);
  });

  testWidgets('a fold whose ticker mode turns off mid-way settles at once '
      'and runs no ticker', (tester) async {
    Widget muted(bool open, {required bool enabled}) => TickerMode(
      enabled: enabled,
      child: host(open: open),
    );
    await tester.pumpWidget(muted(false, enabled: true));
    await tester.pumpWidget(muted(true, enabled: true));
    for (var i = 0; i < 6; i++) {
      await tester.pump(frame);
    }
    expect(foldHeight(tester), inExclusiveRange(0, 386));
    await tester.pumpWidget(muted(true, enabled: false));
    expect(foldHeight(tester), 386);
    // The frame already asked for by the last tick runs empty.
    await tester.pump(frame);
    expect(idle(tester), isTrue);
    // Closed while off: the body goes in the same frame.
    await tester.pumpWidget(muted(false, enabled: false));
    expect(foldHeight(tester), 0);
    expect(find.byKey(_body), findsNothing);
    expect(idle(tester), isTrue);
    // Back on, it animates again.
    await tester.pumpWidget(muted(false, enabled: true));
    await tester.pumpWidget(muted(true, enabled: true));
    await tester.pump(frame);
    expect(foldHeight(tester), inExclusiveRange(0, 386));
    await tester.pumpAndSettle();
  });

  testWidgets('a chevron settles with its fold while its ticker mode is off', (
    tester,
  ) async {
    Widget pair(bool open, {required bool enabled}) => TickerMode(
      enabled: enabled,
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Column(
          children: [
            FoldChevron(
              open: open,
              child: const SizedBox(width: 16, height: 16),
            ),
            Fold(open: open, child: const SizedBox(height: 386)),
          ],
        ),
      ),
    );
    double turns() => tester
        .widget<RotationTransition>(find.byType(RotationTransition))
        .turns
        .value;
    await tester.pumpWidget(pair(false, enabled: true));
    await tester.pumpWidget(pair(true, enabled: true));
    for (var i = 0; i < 6; i++) {
      await tester.pump(frame);
    }
    expect(turns(), inExclusiveRange(0, .25));
    await tester.pumpWidget(pair(true, enabled: false));
    expect(foldHeight(tester), 386);
    expect(turns(), .25, reason: 'at its final angle with its fold');
    await tester.pumpWidget(pair(false, enabled: false));
    expect(foldHeight(tester), 0);
    expect(turns(), 0);
    // Shown again, nothing turns late.
    await tester.pumpWidget(pair(false, enabled: true));
    for (var i = 0; i < 3; i++) {
      await tester.pump(frame);
      expect(turns(), 0);
    }
  });

  testWidgets('a fold out of the tree does not follow its old ticker mode', (
    tester,
  ) async {
    var shown = true;
    late StateSetter rebuild;
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: StatefulBuilder(
          builder: (context, setState) {
            rebuild = setState;
            return TickerMode(
              enabled: true,
              child: Column(
                children: [
                  if (shown)
                    Fold(open: true, child: const SizedBox(height: 40)),
                  // Builds during layout, after the fold above has left the
                  // tree but before the frame unmounts it: the ticker mode
                  // changes while the fold is inactive.
                  LayoutBuilder(
                    builder: (context, _) {
                      if (!shown) {
                        final notifier = TickerMode.getValuesNotifier(context);
                        (notifier as ValueNotifier<TickerModeData>).value =
                            const TickerModeData(
                              enabled: false,
                              forceFrames: false,
                            );
                      }
                      return const SizedBox(height: 10);
                    },
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
    rebuild(() => shown = false);
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.byType(Fold), findsNothing);
  });

  testWidgets('heightAt tells, before a frame lays out, the height the fold '
      'takes in it', (tester) async {
    await tester.pumpWidget(host(open: false));
    final fold = tester.renderObject<RenderFold>(
      find.descendant(
        of: find.byType(Fold),
        matching: find.byWidgetPredicate(
          (w) => w.runtimeType.toString() == '_FoldBox',
        ),
      ),
    );
    await tester.pumpWidget(host(open: true));
    final predicted = <double?>[];
    final laidOut = <double>[];
    for (var i = 0; i < 60; i++) {
      // A frame callback runs before the frame's layout, as a follower's
      // ticker does.
      SchedulerBinding.instance.scheduleFrameCallback(
        (_) => predicted.add(
          fold.heightAt(SchedulerBinding.instance.currentFrameTimeStamp),
        ),
      );
      await tester.pump(frame);
      laidOut.add(foldHeight(tester));
    }
    final moving = predicted.whereType<double>().length;
    expect(moving, greaterThan(20));
    expect(predicted.take(moving), laidOut.take(moving));
    expect(predicted.last, isNull, reason: 'at rest');
  });

  test('the fold spring settles at its target', () {
    final spring = foldSimulation(0, 386, 0);
    expect(spring.isDone(.5), isTrue);
    expect(spring.x(.5), 386);
  });
}

class _Counter extends StatefulWidget {
  const _Counter({super.key});
  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  int _n = 0;
  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: () => setState(() => _n++),
    child: SizedBox(height: 100, child: Text('$_n')),
  );
}
