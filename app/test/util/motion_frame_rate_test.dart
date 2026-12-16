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
