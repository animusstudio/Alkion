import 'package:alkion/theme/motion.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// One frame at 120 Hz.
const sheetFrame = Duration(microseconds: 8333);

final _sheet = find.byType(BottomSheet, skipOffstage: false);

/// Pumps zero-length frames, with a short real wait between them for
/// openers that read a store first, until a sheet is built. The frame it
/// first appears in is frame 0 of its entrance.
Future<void> pumpUntilSheet(WidgetTester tester, {String? reason}) async {
  for (var i = 0; i < 200 && _sheet.evaluate().isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 2)),
    );
    await tester.pump();
  }
  expect(_sheet, findsOneWidget, reason: reason);
}

double _viewHeight(WidgetTester tester) =>
    tester.view.physicalSize.height / tester.view.devicePixelRatio;

Rect _rect(WidgetTester tester) => tester.getRect(_sheet);

/// The sheet's height to a hundredth of a pixel, so float noise in the
/// slide's layout is not a change.
double _height(WidgetTester tester) =>
    (_rect(tester).height * 100).roundToDouble() / 100;

/// How far the open sheet has come in: 0 off screen, 1 at rest.
double sheetProgress(WidgetTester tester) {
  final rect = _rect(tester);
  return (_viewHeight(tester) - rect.top) / rect.height;
}

/// The sheet's route is the one helper's: its shape, barrier and timing.
void expectHelperSheet(
  WidgetTester tester, {
  required bool tall,
  bool ownSurface = false,
  String? reason,
}) {
  final element = tester.element(_sheet);
  final route = ModalRoute.of(element)! as ModalBottomSheetRoute<Object?>;
  final tokens = Theme.of(element).extension<WorkoutTokens>()!;
  final reduced = MediaQuery.disableAnimationsOf(element);
  final style = route.sheetAnimationStyle!;
  if (reduced) {
    expect(style, AnimationStyle.noAnimation, reason: reason);
  } else {
    expect(style.duration, tall ? Motion.slow : Motion.base, reason: reason);
    expect(
      style.reverseDuration,
      tall ? Motion.base : Motion.fast,
      reason: reason,
    );
    expect(style.curve, Motion.surfaceCurve, reason: reason);
    expect(style.reverseCurve, Motion.exitCurve, reason: reason);
  }
  expect(route.modalBarrierColor, tokens.overlay, reason: reason);
  final sheet = tester.widget<BottomSheet>(_sheet);
  expect(
    sheet.backgroundColor,
    ownSurface ? Colors.transparent : tokens.surface,
    reason: reason,
  );
  expect(sheet.elevation, 0, reason: reason);
  expect(
    sheet.shape,
    const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(AppRadius.sheet),
      ),
    ),
    reason: reason,
  );
  expect(
    find.descendant(
      of: _sheet,
      matching: find.byType(RepaintBoundary, skipOffstage: false),
    ),
    findsWidgets,
    reason: reason,
  );
}

/// What a sheet did over its entrance and exit, frame by frame.
class SheetTrace {
  final enter = <double>[];
  final exit = <double>[];
  final heights = <double>{};
  double? restHeight;

  @override
  String toString() =>
      'enter ${enter.map((p) => p.toStringAsFixed(3)).join(' ')}\n'
      'exit ${exit.map((p) => p.toStringAsFixed(3)).join(' ')}\n'
      'heights $heights, at rest $restHeight';
}

/// After [open], traces the sheet frame by frame in and out and checks the
/// helper's motion: at most 11 % of the travel on its first frame, in by
/// the end of its entrance, moved by the second frame of its exit, gone by
/// the end of it, and one height throughout. [close] defaults to a pop.
Future<SheetTrace> expectSheetMotion(
  WidgetTester tester, {
  required Future<void> Function() open,
  required bool tall,
  required String name,
  bool ownSurface = false,
  Finder? content,
  Future<void> Function()? close,
}) async {
  final trace = SheetTrace();
  await open();
  await pumpUntilSheet(tester, reason: name);
  if (content != null) {
    expect(
      find.descendant(of: _sheet, matching: content, skipOffstage: false),
      findsOneWidget,
      reason: name,
    );
  }
  expectHelperSheet(tester, tall: tall, ownSurface: ownSurface, reason: name);
  final enter = tall ? Motion.slow : Motion.base;
  final exit = tall ? Motion.base : Motion.fast;
  var elapsed = Duration.zero;
  while (elapsed < enter) {
    await tester.pump(sheetFrame);
    elapsed += sheetFrame;
    trace.enter.add(sheetProgress(tester));
    trace.heights.add(_height(tester));
  }
  await tester.pump(sheetFrame);
  trace.restHeight = _height(tester);
  trace.heights.add(trace.restHeight!);
  expect(
    trace.enter.first,
    inInclusiveRange(0.0, 0.11),
    reason: '$name first frame\n$trace',
  );
  expect(sheetProgress(tester), closeTo(1, 1e-3), reason: '$name\n$trace');
  for (var i = 1; i < trace.enter.length; i++) {
    expect(
      trace.enter[i],
      greaterThanOrEqualTo(trace.enter[i - 1] - 1e-6),
      reason: '$name\n$trace',
    );
  }

  if (close != null) {
    await close();
  } else {
    Navigator.of(tester.element(_sheet)).pop();
  }
  await tester.pump();
  trace.exit.add(sheetProgress(tester));
  elapsed = Duration.zero;
  while (_sheet.evaluate().isNotEmpty && elapsed <= exit) {
    await tester.pump(sheetFrame);
    elapsed += sheetFrame;
    if (_sheet.evaluate().isEmpty) break;
    trace.exit.add(sheetProgress(tester));
    trace.heights.add(_height(tester));
  }
  expect(trace.exit.first, closeTo(1, 1e-3), reason: '$name\n$trace');
  expect(trace.exit[1], lessThan(.9), reason: '$name second exit frame');
  await tester.pump(sheetFrame);
  expect(_sheet, findsNothing, reason: '$name\n$trace');
  expect(
    trace.heights.length,
    1,
    reason: '$name changed height while sliding\n$trace',
  );
  return trace;
}

/// Under reduced motion: after [open] the sheet is at rest on the frame
/// after it appears and closes in one frame, with nothing left running.
///
/// A focused text field runs the framework's input decoration for 5 % of
/// its duration under reduced motion, so the check for running animations
/// waits three frames.
Future<void> expectSheetReducedMotion(
  WidgetTester tester, {
  required Future<void> Function() open,
  required bool tall,
  required String name,
  bool ownSurface = false,
}) async {
  await open();
  await pumpUntilSheet(tester, reason: name);
  expectHelperSheet(tester, tall: tall, ownSurface: ownSurface, reason: name);
  await tester.pump(sheetFrame);
  expect(sheetProgress(tester), closeTo(1, 1e-3), reason: name);
  await tester.pump(sheetFrame * 3);
  expect(tester.hasRunningAnimations, isFalse, reason: name);
  Navigator.of(tester.element(_sheet)).pop();
  await tester.pump();
  await tester.pump(sheetFrame);
  expect(_sheet, findsNothing, reason: name);
  expect(tester.hasRunningAnimations, isFalse, reason: name);
  expect(tester.takeException(), isNull, reason: name);
}
