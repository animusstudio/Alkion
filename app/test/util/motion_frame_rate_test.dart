import 'package:alkion/theme/motion.dart';
import 'package:alkion/util/motion_frame_rate.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

const _channel = MethodChannel('dev.animusstudio.alkion/frame-rate');

/// Records what reaches the host channel, as `method:argument`.
List<String> _fakeHost(WidgetTester tester) {
  final calls = <String>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(_channel, (call) async {
    calls.add('${call.method}:${call.arguments}');
    return null;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
  return calls;
}

const _on = 'setMoving:true';
const _off = 'setMoving:false';

/// A short limit, so the capped tests stay quick.
const _limit = Duration(seconds: 1);

void main() {
  testWidgets('a ticker turns it on once; a rest of Motion.slow, off once', (
    tester,
  ) async {
    final calls = _fakeHost(tester);
    await tester.pumpWidget(const SizedBox());
    final rate = MotionFrameRate()..start();
    await tester.pump();
    expect(calls, isEmpty, reason: 'nothing moves');

    final ticker = Ticker((_) {})..start();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 8));
    }
    expect(calls, [_on], reason: 'one message, not one per frame');
    expect(rate.moving, isTrue);

    ticker.stop();
    await tester.pump();
    await tester.pump(Motion.slow - const Duration(milliseconds: 1));
    expect(calls, [_on], reason: 'still inside the rest');
    await tester.pump(const Duration(milliseconds: 1));
    expect(calls, [_on, _off]);
    expect(rate.moving, isFalse);

    await tester.pump(Motion.slow * 3);
    expect(calls, [_on, _off], reason: 'no repeat at rest');
    ticker.dispose();
    rate.dispose();
  });

  testWidgets('a second motion inside the rest keeps the rate', (tester) async {
    final calls = _fakeHost(tester);
    await tester.pumpWidget(const SizedBox());
    final rate = MotionFrameRate()..start();
    final ticker = Ticker((_) {})..start();
    await tester.pump();
    ticker.stop();
    await tester.pump();
    await tester.pump(Motion.slow ~/ 2);
    ticker.start();
    await tester.pump();
    await tester.pump(Motion.slow);
    expect(calls, [_on], reason: 'the second motion holds it');
    ticker.stop();
    await tester.pump();
    await tester.pump(Motion.slow);
    expect(calls, [_on, _off]);
    ticker.dispose();
    rate.dispose();
  });

  testWidgets('a pointer down turns it on; its up starts the rest', (
    tester,
  ) async {
    final calls = _fakeHost(tester);
    await tester.pumpWidget(const SizedBox.expand());
    final rate = MotionFrameRate()..start();
    final gesture = await tester.startGesture(const Offset(20, 20));
    await tester.pump();
    expect(calls, [_on], reason: 'on with the press, before any motion');
    await tester.pump(Motion.slow * 4);
    expect(calls, [_on], reason: 'held while the pointer is down');
    await gesture.up();
    await tester.pump();
    await tester.pump(Motion.slow);
    expect(calls, [_on, _off]);

    final cancelled = await tester.startGesture(const Offset(20, 20));
    await tester.pump();
    await cancelled.cancel();
    await tester.pump();
    await tester.pump(Motion.slow);
    expect(calls, [_on, _off, _on, _off], reason: 'a cancel ends it too');
    rate.dispose();
  });

  testWidgets('dispose while moving says rest once and then nothing', (
    tester,
  ) async {
    final calls = _fakeHost(tester);
    await tester.pumpWidget(const SizedBox());
    final rate = MotionFrameRate()..start();
    final ticker = Ticker((_) {})..start();
    await tester.pump();
    rate.dispose();
    await tester.pump();
    await tester.pump(Motion.slow * 2);
    expect(calls, [_on, _off]);
    ticker.dispose();
  });

  testWidgets('ticker motion alone keeps it for Motion.highRateLimit, once', (
    tester,
  ) async {
    final calls = _fakeHost(tester);
    await tester.pumpWidget(const SizedBox());
    final rate = MotionFrameRate()..start();
    final ticker = Ticker((_) {})..start();
    await tester.pump();
    expect(calls, [_on]);
    await tester.pump(Motion.highRateLimit - const Duration(milliseconds: 1));
    expect(calls, [_on], reason: 'still inside the limit');
    await tester.pump(const Duration(milliseconds: 1));
    expect(calls, [_on, _off], reason: 'off at the limit');
    expect(rate.moving, isFalse);
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(calls, [_on, _off], reason: 'nothing more while it runs on');
    ticker.dispose();
    rate.dispose();
  });

  testWidgets('a pointer down while capped turns it on; its up counts anew', (
    tester,
  ) async {
    final calls = _fakeHost(tester);
    await tester.pumpWidget(const SizedBox.expand());
    final rate = MotionFrameRate(limit: _limit)..start();
    final ticker = Ticker((_) {})..start();
    await tester.pump();
    await tester.pump(_limit);
    expect(calls, [_on, _off]);

    final gesture = await tester.startGesture(const Offset(20, 20));
    expect(calls, [_on, _off, _on], reason: 'on with the press, at once');
    await tester.pump(_limit * 3);
    expect(calls, [_on, _off, _on], reason: 'a held pointer has no limit');

    await gesture.up();
    await tester.pump();
    expect(calls, [_on, _off, _on], reason: 'the ticker after the touch');
    await tester.pump(_limit - const Duration(milliseconds: 2));
    expect(calls, [_on, _off, _on], reason: 'a fresh limit from the up');
    await tester.pump(const Duration(milliseconds: 2));
    expect(calls, [_on, _off, _on, _off]);
    await tester.pump(_limit * 2);
    expect(calls, [_on, _off, _on, _off]);
    ticker.dispose();
    rate.dispose();
  });

  testWidgets('tickers that stop forget the cap', (tester) async {
    final calls = _fakeHost(tester);
    await tester.pumpWidget(const SizedBox());
    final rate = MotionFrameRate(limit: _limit)..start();
    final ticker = Ticker((_) {})..start();
    await tester.pump();
    await tester.pump(_limit);
    expect(calls, [_on, _off]);

    ticker.stop();
    await tester.pump();
    await tester.pump(Motion.slow * 2);
    expect(calls, [_on, _off], reason: 'already at rest');

    ticker.start();
    await tester.pump();
    expect(calls, [_on, _off, _on], reason: 'the next motion counts');
    ticker.stop();
    await tester.pump();
    await tester.pump(Motion.slow);
    expect(calls, [_on, _off, _on, _off], reason: 'the usual rest');
    ticker.dispose();
    rate.dispose();
  });

  testWidgets('motion shorter than the limit ends as before', (tester) async {
    final calls = _fakeHost(tester);
    await tester.pumpWidget(const SizedBox());
    final rate = MotionFrameRate()..start();
    final ticker = Ticker((_) {})..start();
    await tester.pump();
    await tester.pump(Motion.highRateLimit - Motion.slow);
    expect(calls, [_on]);
    ticker.stop();
    await tester.pump();
    await tester.pump(Motion.slow - const Duration(milliseconds: 1));
    expect(calls, [_on], reason: 'still inside the rest');
    await tester.pump(const Duration(milliseconds: 1));
    expect(calls, [_on, _off]);
    await tester.pump(Motion.highRateLimit * 2);
    expect(calls, [_on, _off], reason: 'the limit adds nothing');
    ticker.dispose();
    rate.dispose();
  });

  testWidgets('dispose while capped sends nothing more', (tester) async {
    final calls = _fakeHost(tester);
    await tester.pumpWidget(const SizedBox());
    final rate = MotionFrameRate(limit: _limit)..start();
    final ticker = Ticker((_) {})..start();
    await tester.pump();
    await tester.pump(_limit);
    expect(calls, [_on, _off]);
    rate.dispose();
    await tester.pump();
    await tester.pump(_limit * 2);
    expect(calls, [_on, _off]);
    ticker.dispose();
    // A timer still pending here fails the test when it ends.
  });

  testWidgets('dispose inside the limit leaves no timer', (tester) async {
    final calls = _fakeHost(tester);
    await tester.pumpWidget(const SizedBox());
    final rate = MotionFrameRate(limit: _limit)..start();
    final ticker = Ticker((_) {})..start();
    await tester.pump();
    rate.dispose();
    ticker.dispose();
    expect(calls, [_on, _off]);
    // A timer still pending here fails the test when it ends.
  });

  testWidgets('a host without the handler throws nothing', (tester) async {
    await tester.pumpWidget(const SizedBox());
    final rate = MotionFrameRate()..start();
    final ticker = Ticker((_) {})..start();
    await tester.pump();
    expect(rate.moving, isTrue);
    ticker.stop();
    await tester.pump();
    await tester.pump(Motion.slow);
    expect(rate.moving, isFalse);
    expect(tester.takeException(), isNull);
    ticker.dispose();
    rate.dispose();
  });

  testWidgets('it starts only on Android', (tester) async {
    final calls = _fakeHost(tester);
    await tester.pumpWidget(const SizedBox());
    final ticker = Ticker((_) {});
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    try {
      expect(MotionFrameRate.install(), isNull);
      ticker.start();
      await tester.pump();
      ticker.stop();
      await tester.pump(Motion.slow * 2);
      expect(calls, isEmpty, reason: 'not Android');

      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final rate = MotionFrameRate.install();
      expect(rate, isNotNull);
      ticker.start();
      await tester.pump();
      ticker.stop();
      await tester.pump();
      await tester.pump(Motion.slow);
      rate!.dispose();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
    expect(calls, [_on, _off]);
    ticker.dispose();
  });
}
