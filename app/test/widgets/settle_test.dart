import 'package:alkion/theme/motion.dart';
import 'package:alkion/widgets/settle.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/settle_trace.dart';

// The settle clock and the transform that follows it: cut, settle from the
// side the change came from, a marker that retargets from where it is, a
// transform that neither rebuilds nor lays out its child, and a distance of
// zero that leaves the plain cut with the moving marker.

/// Counts how often it is laid out.
class _Probe extends SingleChildRenderObjectWidget {
  const _Probe({required this.layouts, super.child});
  final List<int> layouts;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderProbe(layouts);
}

class _RenderProbe extends RenderProxyBox {
  _RenderProbe(this.layouts);
  final List<int> layouts;

  @override
  void performLayout() {
    layouts.add(1);
    super.performLayout();
  }
}

class _Host extends StatefulWidget {
  const _Host({
    this.distance = Motion.settleDistance,
    this.textDirection = TextDirection.ltr,
    this.builds,
    this.layouts,
    this.onTap,
  });

  final double distance;
  final TextDirection textDirection;
  final List<int>? builds;
  final List<int>? layouts;
  final VoidCallback? onTap;

  @override
  State<_Host> createState() => HostState();
}

class HostState extends State<_Host> with SingleTickerProviderStateMixin {
  late final clock = SettleClock(
    vsync: this,
    slot: 1,
    distance: widget.distance,
  );
  final notified = <double>[];

  @override
  void initState() {
    super.initState();
    clock.addListener(() => notified.add(clock.value));
  }

  @override
  void dispose() {
    clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: widget.textDirection,
    child: Align(
      alignment: Alignment.topLeft,
      child: SizedBox(
        width: 200,
        height: 100,
        child: SettleTransform(
          clock: clock,
          child: _Probe(
            layouts: widget.layouts ?? [],
            child: Builder(
              builder: (context) {
                widget.builds?.add(1);
                return GestureDetector(
                  key: const Key('content'),
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.onTap,
                  child: const SizedBox.expand(),
                );
              },
            ),
          ),
        ),
      ),
    ),
  );
}

Finder get _content => find.byKey(const Key('content'));

Future<HostState> _mount(WidgetTester tester, _Host host) async {
  await tester.pumpWidget(host);
  return tester.state<HostState>(find.byType(_Host));
}

void main() {
  testWidgets('a change cuts at once and settles from the side it came from '
      'over 120 ms on the shared curve', (tester) async {
    final state = await _mount(tester, const _Host());
    final clock = state.clock;
    expect(clock.value, 1);
    expect(clock.offset, 0);
    expect(clock.moving, isFalse);

    // To a later slot: in from the later side.
    clock.moveTo(2, duration: Motion.fast);
    await tester.pump(settleFrame);
    expect(clock.offset, Motion.settleDistance);
    expect(clock.value, 1);
    expect(tester.getTopLeft(_content).dx, Motion.settleDistance);
    await tester.pump(Motion.fast ~/ 2);
    final half = Motion.curve.transform(.5);
    expect(clock.offset, closeTo(Motion.settleDistance * (1 - half), .2));
    expect(clock.value, closeTo(1 + half, .01));
    await tester.pump(Motion.fast);
    expect(clock.offset, 0);
    expect(clock.value, 2);
    expect(tester.getTopLeft(_content).dx, 0);
    expect(clock.moving, isFalse);
    expect(tester.binding.transientCallbackCount, 0);

    // To an earlier slot: in from the earlier side.
    clock.moveTo(0, duration: Motion.fast);
    await tester.pump(settleFrame);
    expect(clock.offset, -Motion.settleDistance);
    expect(tester.getTopLeft(_content).dx, -Motion.settleDistance);
    await tester.pump(Motion.fast * 2);
    expect(clock.value, 0);
    expect(clock.offset, 0);
  });

  testWidgets('the transform neither rebuilds nor lays out its child, and '
      'holds one ticker only while it moves', (tester) async {
    final builds = <int>[], layouts = <int>[];
    final state = await _mount(tester, _Host(builds: builds, layouts: layouts));
    final clock = state.clock;
    expect(builds, hasLength(1));
    expect(layouts, hasLength(1));
    expect(tester.binding.transientCallbackCount, 0);

    clock.moveTo(3, duration: Motion.fast);
    await tester.pump(settleFrame);
    expect(tester.binding.transientCallbackCount, 1);
    for (var i = 0; i < 20; i++) {
      await tester.pump(settleFrame);
    }
    expect(clock.value, 3);
    expect(builds, hasLength(1));
    expect(layouts, hasLength(1));
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('hit tests follow the shifted content', (tester) async {
    var taps = 0;
    final state = await _mount(tester, _Host(onTap: () => taps++));
    state.clock.moveTo(2, duration: Motion.fast);
    await tester.pump(settleFrame);
    // Shifted 12 dp to the right: the strip it left is empty, and the
    // strip it moved into belongs to it.
    await tester.tapAt(const Offset(6, 50));
    expect(taps, 0);
    await tester.tapAt(const Offset(100, 50));
    expect(taps, 1);
    await tester.pump(Motion.fast * 2);
    await tester.tapAt(const Offset(6, 50));
    expect(taps, 2);
  });

  testWidgets('a right-to-left row settles from the mirrored side', (
    tester,
  ) async {
    final state = await _mount(
      tester,
      const _Host(textDirection: TextDirection.rtl),
    );
    // Slot 2 is further along the row: on the left in a right-to-left row.
    state.clock.moveTo(2, duration: Motion.fast);
    await tester.pump(settleFrame);
    expect(tester.getTopLeft(_content).dx, -Motion.settleDistance);
    await tester.pump(Motion.fast * 2);
    expect(tester.getTopLeft(_content).dx, 0);
  });

  testWidgets('a distance of zero leaves the plain cut and the moving '
      'marker', (tester) async {
    final state = await _mount(tester, const _Host(distance: 0));
    final clock = state.clock;
    clock.moveTo(3, duration: Motion.fast);
    var last = 1.0;
    for (var i = 0; i < 20; i++) {
      await tester.pump(settleFrame);
      expect(clock.offset, 0, reason: 'frame $i');
      expect(tester.getTopLeft(_content).dx, 0, reason: 'frame $i');
      expect(clock.value, greaterThanOrEqualTo(last), reason: 'frame $i');
      last = clock.value;
    }
    expect(clock.value, 3);
    expect(Motion.settleDistance, greaterThan(0), reason: 'the shipped value');
  });

  testWidgets('a second change retargets the marker from where it is', (
    tester,
  ) async {
    final state = await _mount(tester, const _Host());
    final clock = state.clock;
    clock.moveTo(3, duration: Motion.fast);
    for (var i = 0; i < 5; i++) {
      await tester.pump(settleFrame);
    }
    final at = clock.value;
    expect(at, inExclusiveRange(1, 3));
    clock.moveTo(0, duration: Motion.fast);
    expect(clock.value, at, reason: 'no jump');
    await tester.pump(settleFrame);
    expect(clock.value, at);
    expect(clock.offset, -Motion.settleDistance);
    var previous = at;
    for (var i = 0; i < 20; i++) {
      await tester.pump(settleFrame);
      expect(clock.value, lessThanOrEqualTo(previous));
      previous = clock.value;
    }
    expect(clock.value, 0);
    // The slot already shown: nothing starts.
    state.notified.clear();
    clock.moveTo(0, duration: Motion.fast);
    await tester.pump(settleFrame);
    expect(state.notified, isEmpty);
    expect(clock.moving, isFalse);
  });

  testWidgets('a zero duration (reduced motion) is final at once and runs no '
      'ticker', (tester) async {
    final state = await _mount(tester, const _Host());
    final clock = state.clock;
    clock.moveTo(4);
    expect(clock.value, 4);
    expect(clock.offset, 0);
    expect(clock.moving, isFalse);
    await tester.pump();
    expect(tester.getTopLeft(_content).dx, 0);
    expect(tester.binding.transientCallbackCount, 0);

    // A change cut in the middle of a settle ends it.
    clock.moveTo(1, duration: Motion.fast);
    await tester.pump(settleFrame);
    await tester.pump(settleFrame);
    clock.moveTo(2);
    expect(clock.value, 2);
    expect(clock.offset, 0);
    expect(clock.moving, isFalse);
    await tester.pump();
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('a hidden subtree keeps its own tickers off and the clock adds '
      'none to it', (tester) async {
    var ticks = 0;
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Column(
          children: [
            const Expanded(child: _Host()),
            // A ticker under a disabled TickerMode, as a hidden tab has.
            TickerMode(
              enabled: false,
              child: _TickerProbe(onTick: () => ticks++),
            ),
          ],
        ),
      ),
    );
    final clock = tester.state<HostState>(find.byType(_Host)).clock;
    clock.moveTo(2, duration: Motion.fast);
    await tester.pump(settleFrame);
    expect(tester.binding.transientCallbackCount, 1, reason: 'the clock alone');
    for (var i = 0; i < 20; i++) {
      await tester.pump(settleFrame);
    }
    expect(ticks, 0);
    expect(clock.value, 2);
    expect(tester.binding.transientCallbackCount, 0);
  });
}

class _TickerProbe extends StatefulWidget {
  const _TickerProbe({required this.onTick});
  final VoidCallback onTick;

  @override
  State<_TickerProbe> createState() => _TickerProbeState();
}

class _TickerProbeState extends State<_TickerProbe>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((_) => widget.onTick())..start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox();
}
