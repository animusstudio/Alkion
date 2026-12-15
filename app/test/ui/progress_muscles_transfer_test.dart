import 'dart:async';

import 'package:alkion/data/body_workload.dart';
import 'package:alkion/theme/motion.dart';
import 'package:alkion/ui/progress_muscles.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import '../support/app_fonts.dart';
import '../support/fold_trace.dart';
import 'progress_muscles_test.dart'
    show SurfaceProbe, mixed, musclesApp, pumpMuscles, shownOrder, tapRegion;
import '../data/progress_period_bins_test.dart' show musclesWindow;

// A Muscles region change, frame by frame at 120 Hz: the open trend folds
// while the tapped one unfolds on one clock, and the scroll offset follows
// so the tapped row stays where it is; without room to scroll the rows move
// by the folds' own steps, never in one jump. Synthetic sets only.

Finder _row(WorkloadMuscle region) =>
    find.byKey(ProgressMusclesSection.regionKey(region));

final _scroll = find.byType(Scrollable);

ScrollPosition _position(WidgetTester tester) =>
    tester.state<ScrollableState>(_scroll.first).position;

/// The trend folds in list order, which is the ranked order.
List<double> _folds(WidgetTester tester) => [
  for (final e in foldsIn(
    find.byKey(const Key('progress-muscles-regions')),
  ).evaluate())
    (e.renderObject! as RenderBox).size.height,
];

/// One frame: every row's top on screen, by region, and every fold height.
typedef _Frame = ({Map<WorkloadMuscle, double> rows, List<double> folds});

_Frame _sample(WidgetTester tester) => (
  rows: {
    for (final region in WorkloadMuscle.values)
      region: tester.getTopLeft(_row(region)).dy,
  },
  folds: _folds(tester),
);

enum _Place { top, middle, bottom }

/// Opens [open], scrolls to [place], taps [tap] and samples the tap frame
/// and [frames] frames after it. [atFrame] runs after that frame's sample.
Future<List<_Frame>> _transfer(
  WidgetTester tester, {
  required WorkloadMuscle open,
  required WorkloadMuscle tap,
  required _Place place,
  int frames = 60,
  Map<int, Future<void> Function()> atFrame = const {},
}) async {
  await pumpMuscles(tester, mixed());
  if (shownOrder(tester).first != open) await tapRegion(tester, open);
  final position = _position(tester);
  position.jumpTo(switch (place) {
    _Place.top => 0,
    _Place.middle => position.maxScrollExtent / 2,
    _Place.bottom => position.maxScrollExtent,
  });
  await tester.pump();
  final y = tester.getCenter(_row(tap)).dy;
  expect(y, inExclusiveRange(0, 915), reason: '$tap is on screen');
  final samples = [_sample(tester)];
  await tester.tap(_row(tap));
  for (var i = 0; i < frames; i++) {
    await tester.pump(foldFrame);
    samples.add(_sample(tester));
    await atFrame[i]?.call();
  }
  return samples;
}

/// The largest one-frame step of any fold in each frame, or with [summed]
/// the steps of all of them added up.
List<double> _foldSteps(List<_Frame> samples, {bool summed = false}) => [
  for (var i = 1; i < samples.length; i++)
    [
      for (var f = 0; f < samples[i].folds.length; f++)
        (samples[i].folds[f] - samples[i - 1].folds[f]).abs(),
    ].reduce((a, b) => summed ? a + b : (a > b ? a : b)),
];

/// No row moves by more than the largest fold step of its frame (with
/// [summed], all folds' steps added up: several folds close above a row),
/// and no fold steps by more than 6 % of the trend's height.
void _expectNoJump(List<_Frame> samples, double trend, {bool summed = false}) {
  final largest = _foldSteps(samples);
  final steps = _foldSteps(samples, summed: summed);
  for (var i = 1; i < samples.length; i++) {
    expect(
      largest[i - 1],
      lessThanOrEqualTo(trend * .06),
      reason: 'frame $i: a fold jumped ${largest[i - 1]}',
    );
    for (final region in WorkloadMuscle.values) {
      final move = (samples[i].rows[region]! - samples[i - 1].rows[region]!)
          .abs();
      expect(
        move,
        lessThanOrEqualTo(steps[i - 1] + 1e-6),
        reason: 'frame $i: $region moved $move, the folds ${steps[i - 1]}',
      );
    }
  }
}

/// [region]'s row is where it was before the tap in every frame.
void _expectStill(List<_Frame> samples, WorkloadMuscle region) {
  final before = samples.first.rows[region]!;
  for (var i = 1; i < samples.length; i++) {
    expect(
      samples[i].rows[region]!,
      moreOrLessEquals(before, epsilon: .5),
      reason: 'frame $i: $region drifted',
    );
  }
}

/// The closing and the opening fold move from the same frame and rest in
/// the same frame: one clock.
void _expectOneClock(List<_Frame> samples, int closing, int opening) {
  int first(int f) => [
    for (var i = 1; i < samples.length; i++)
      if (samples[i].folds[f] != samples[i - 1].folds[f]) i,
  ].first;
  int last(int f) => [
    for (var i = 1; i < samples.length; i++)
      if (samples[i].folds[f] != samples[i - 1].folds[f]) i,
  ].last;
  expect(first(closing), first(opening));
  expect(last(closing), last(opening));
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting();
    await preloadAppFonts();
  });

  Future<void> phone(WidgetTester tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  // (open, tapped, place, whether the tapped row can stay still).
  const cases = [
    // At the top a trend closing above the tapped row cannot be scrolled
    // away: the rows move with the folds.
    (WorkloadMuscle.chest, WorkloadMuscle.triceps, _Place.top, false),
    (WorkloadMuscle.back, WorkloadMuscle.triceps, _Place.top, true),
    (WorkloadMuscle.calves, WorkloadMuscle.biceps, _Place.middle, true),
    (WorkloadMuscle.calves, WorkloadMuscle.back, _Place.middle, true),
    (WorkloadMuscle.biceps, WorkloadMuscle.adductors, _Place.bottom, true),
    (WorkloadMuscle.biceps, WorkloadMuscle.quads, _Place.bottom, true),
  ];
  for (final (open, tap, place, still) in cases) {
    final where = shownOrderIndex(tap) > shownOrderIndex(open)
        ? 'below'
        : 'above';
    testWidgets('a change to a row $where the open one at the ${place.name}: '
        'folds on one clock, ${still ? 'the tapped row still' : 'rows move '
                  'by the fold step'}, nothing left running', (tester) async {
      await phone(tester);
      final samples = await _transfer(
        tester,
        open: open,
        tap: tap,
        place: place,
      );
      final order = shownOrder(tester);
      final closing = order.indexOf(open), opening = order.indexOf(tap);
      final trend = samples.first.folds[closing];
      expect(trend, greaterThan(100));
      expect(samples.last.folds[closing], 0);
      expect(samples.last.folds[opening], greaterThan(100));
      _expectNoJump(samples, trend);
      _expectOneClock(samples, closing, opening);
      if (still) {
        _expectStill(samples, tap);
      } else {
        // The tapped row travels up by the closing trend, a fold step at a
        // time.
        final before = samples.first.rows[tap]!;
        expect(samples.last.rows[tap], moreOrLessEquals(before - trend));
      }
      expect(tester.binding.transientCallbackCount, 0);
      expect(tester.takeException(), isNull);
    });
  }

  /// The open calves trend closes above the tapped biceps, mid-list: the
  /// follower scrolls up each frame to keep biceps still.
  Future<List<_Frame>> calvesToBiceps(
    WidgetTester tester, {
    int frames = 60,
    Map<int, Future<void> Function()> atFrame = const {},
  }) => _transfer(
    tester,
    open: WorkloadMuscle.calves,
    tap: WorkloadMuscle.biceps,
    place: _Place.middle,
    frames: frames,
    atFrame: atFrame,
  );

  testWidgets('a row pressed mid-transfer stays under the finger in every '
      'frame of the press, and the tap it becomes keeps it there', (
    tester,
  ) async {
    await phone(tester);
    late TestGesture press;
    late double pressedAt;
    final held = <double>[];
    // Back sits above the closing calves trend: following biceps would
    // scroll it down by the trend's step each frame.
    final samples = await calvesToBiceps(
      tester,
      frames: 90,
      atFrame: {
        4: () async {
          pressedAt = tester.getTopLeft(_row(WorkloadMuscle.back)).dy;
          press = await tester.startGesture(
            tester.getCenter(_row(WorkloadMuscle.back)),
          );
        },
        for (var i = 5; i < 16; i++)
          i: () async =>
              held.add(tester.getTopLeft(_row(WorkloadMuscle.back)).dy),
        16: () async => press.up(),
      },
    );
    expect(held, everyElement(moreOrLessEquals(pressedAt, epsilon: .5)));
    // The tap landed: back opens, and stays where the finger left it.
    expect(
      samples.skip(5),
      everyElement(
        predicate<_Frame>(
          (f) => (f.rows[WorkloadMuscle.back]! - pressedAt).abs() <= .5,
        ),
      ),
    );
    final order = shownOrder(tester);
    expect(
      samples.last.folds[order.indexOf(WorkloadMuscle.back)],
      greaterThan(100),
    );
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('a press that becomes a drag stops the following at once: the '
      'offset then moves with the finger only', (tester) async {
    await phone(tester);
    late TestGesture drag;
    final pixels = <double>[];
    final rows = <double>[];
    final moves = <int>{for (var i = 8; i <= 20; i += 2) i};
    // The press is on biceps, the followed row itself, below the closing
    // trend; its first move passes the drag slop.
    final samples = await calvesToBiceps(
      tester,
      atFrame: {
        5: () async {
          drag = await tester.startGesture(
            tester.getCenter(_row(WorkloadMuscle.biceps)),
          );
        },
        for (var i = 6; i < 40; i++)
          i: () async {
            pixels.add(_position(tester).pixels);
            rows.add(tester.getTopLeft(_row(WorkloadMuscle.biceps)).dy);
            if (moves.contains(i)) await drag.moveBy(const Offset(0, -24));
          },
      },
    );
    // Held before the drag: the pressed row stays under the finger.
    expect(
      rows[0],
      moreOrLessEquals(samples.first.rows[WorkloadMuscle.biceps]!, epsilon: .5),
    );
    expect(rows[1], moreOrLessEquals(rows[0], epsilon: .5));
    // From the first move on, the offset changes only on the frames after a
    // move, by no more than the finger moved, and never back.
    for (var k = 3; k < pixels.length; k++) {
      final step = pixels[k] - pixels[k - 1];
      if (!moves.contains(k + 6 - 1)) {
        expect(step, 0, reason: 'frame ${k + 6}: moved without the finger');
      } else {
        expect(step, inInclusiveRange(0, 24 + 1e-6));
      }
    }
    expect(pixels.last, greaterThan(pixels.first + 24));
    await drag.up();
    await tester.pumpAndSettle();
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('the follower listens to the list only while it follows', (
    tester,
  ) async {
    await phone(tester);
    // ignore: invalid_use_of_protected_member
    bool listened() => _position(tester).isScrollingNotifier.hasListeners;
    var during = false;
    await calvesToBiceps(tester, atFrame: {2: () async => during = listened()});
    expect(during, isTrue, reason: 'following');
    expect(tester.binding.transientCallbackCount, 0, reason: 'followed out');
    expect(listened(), isFalse, reason: 'stopped following');
    // A second change adds one listener, not one on top of a stale one.
    await tester.tap(_row(WorkloadMuscle.back));
    await tester.pump(foldFrame);
    expect(listened(), isTrue);
    await tester.pumpAndSettle();
    expect(listened(), isFalse);
  });

  testWidgets('a change made while the list is already scrolling (not by a '
      'press) is not followed', (tester) async {
    await phone(tester);
    await pumpMuscles(tester, mixed());
    await tapRegion(tester, WorkloadMuscle.calves);
    final position = _position(tester);
    position.jumpTo(position.maxScrollExtent / 2);
    await tester.pump();
    // A scroll animation is under way when a row is chosen without a press
    // (assistive technology, a keyboard): the list keeps its own course.
    unawaited(
      position.animateTo(
        position.maxScrollExtent / 2 - 120,
        duration: const Duration(seconds: 2),
        curve: Curves.linear,
      ),
    );
    await tester.pump();
    await tester.pump(foldFrame);
    expect(position.isScrollingNotifier.value, isTrue);
    (tester.widget(_row(WorkloadMuscle.biceps)) as dynamic).onTap();
    final steps = <double>[];
    var last = position.pixels;
    for (var i = 0; i < 30; i++) {
      await tester.pump(foldFrame);
      steps.add(position.pixels - last);
      last = position.pixels;
    }
    // Only the animation moves the offset: 120 dp over two seconds, a
    // twentieth of a dp or so a frame, never the folds' compensation.
    expect(steps, everyElement(inInclusiveRange(-1, 0)));
    expect(tester.binding.transientCallbackCount, greaterThan(0));
    await tester.pumpAndSettle();
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('a tap that lands on a fling stops it and is followed: the '
      'tapped row stays still', (tester) async {
    await phone(tester);
    await pumpMuscles(tester, mixed());
    await tapRegion(tester, WorkloadMuscle.calves);
    final position = _position(tester);
    position.jumpTo(position.maxScrollExtent / 2);
    await tester.pump();
    await tester.fling(_scroll.first, const Offset(0, 120), 800);
    await tester.pump(foldFrame);
    await tester.pump(foldFrame);
    expect(position.isScrollingNotifier.value, isTrue, reason: 'flinging');
    // A row on screen that is not the open one.
    final tapped = shownOrder(tester).firstWhere(
      (r) =>
          r != WorkloadMuscle.calves &&
          tester.getCenter(_row(r)).dy > 150 &&
          tester.getCenter(_row(r)).dy < 700,
    );
    final at = tester.getTopLeft(_row(tapped)).dy;
    await tester.tap(_row(tapped));
    expect(position.isScrollingNotifier.value, isFalse, reason: 'stopped');
    final settled = tester.getTopLeft(_row(tapped)).dy;
    expect(settled, moreOrLessEquals(at, epsilon: 60));
    for (var i = 0; i < 40; i++) {
      await tester.pump(foldFrame);
      expect(
        tester.getTopLeft(_row(tapped)).dy,
        moreOrLessEquals(settled, epsilon: .5),
        reason: 'frame $i',
      );
    }
    await tester.pumpAndSettle();
  });

  testWidgets('a touch outside the region list mid-transfer leaves the '
      'following on: the tapped row stays still', (tester) async {
    await phone(tester);
    final samples = await calvesToBiceps(
      tester,
      atFrame: {
        5: () async {
          final list = tester.getTopLeft(
            find.byKey(const Key('progress-muscles-regions')),
          );
          final point = Offset(200, list.dy - 40);
          expect(point.dy, greaterThan(0), reason: 'above the list, on screen');
          await tester.tapAt(point);
        },
      },
    );
    _expectStill(samples, WorkloadMuscle.biceps);
  });

  testWidgets('a region change that starts while the last follower winds '
      'down, with no press, is still followed', (tester) async {
    await phone(tester);
    final samples = await _transfer(
      tester,
      open: WorkloadMuscle.biceps,
      tap: WorkloadMuscle.adductors,
      place: _Place.bottom,
      frames: 0,
    );
    // Frames until the folds rest with the follower due to stop on the next.
    bool resting() => foldsIn(find.byKey(const Key('progress-muscles-regions')))
        .evaluate()
        .every(
          (e) =>
              (e.renderObject! as RenderFold).heightAt(Duration.zero) == null,
        );
    for (var i = 0; i < 80; i++) {
      await tester.pump(foldFrame);
      if (i > 0 && resting() && tester.binding.transientCallbackCount > 0) {
        break;
      }
    }
    expect(resting(), isTrue);
    expect(samples, isNotEmpty);
    expect(tester.binding.transientCallbackCount, greaterThan(0));
    // A screen reader or a keyboard activates abductors, under the open
    // adductors trend: no pointer.
    final before = tester.getTopLeft(_row(WorkloadMuscle.abductors)).dy;
    final row = find.descendant(
      of: _row(WorkloadMuscle.abductors),
      matching: find.byType(InkWell),
    );
    tester.widget<InkWell>(row).onTap!();
    for (var i = 0; i < 60; i++) {
      await tester.pump(foldFrame);
      expect(
        tester.getTopLeft(_row(WorkloadMuscle.abductors)).dy,
        moreOrLessEquals(before, epsilon: .5),
        reason: 'frame $i',
      );
    }
  });

  testWidgets('a second region tapped mid-transfer retargets the folds from '
      'their current heights and keeps the new row still', (tester) async {
    await phone(tester);
    // Hamstrings opens above the closing calves; biceps, below both, is
    // tapped while they move, so two folds above it close at once.
    const second = WorkloadMuscle.biceps;
    late List<_Frame> after;
    final samples = await _transfer(
      tester,
      open: WorkloadMuscle.calves,
      tap: WorkloadMuscle.hamstrings,
      place: _Place.middle,
      frames: 8,
    );
    final order = shownOrder(tester);
    final trend = samples.first.folds[order.indexOf(WorkloadMuscle.calves)];
    final mid = samples.last.folds;
    expect(
      mid[order.indexOf(WorkloadMuscle.calves)],
      inExclusiveRange(0, trend),
    );
    expect(
      mid[order.indexOf(WorkloadMuscle.hamstrings)],
      inExclusiveRange(0, trend),
    );
    after = [_sample(tester)];
    await tester.tap(_row(second));
    for (var i = 0; i < 60; i++) {
      await tester.pump(foldFrame);
      after.add(_sample(tester));
    }
    _expectNoJump([samples.last, ...after], trend, summed: true);
    _expectStill(after, second);
    final end = after.last.folds;
    for (var f = 0; f < end.length; f++) {
      expect(end[f], f == order.indexOf(second) ? greaterThan(100) : 0);
    }
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('under reduced motion a region change is final in one frame, '
      'the tapped row still, nothing left running', (tester) async {
    await phone(tester);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        FakeAccessibilityFeatures.allOn;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final samples = await _transfer(
      tester,
      open: WorkloadMuscle.calves,
      tap: WorkloadMuscle.biceps,
      place: _Place.middle,
      frames: 1,
    );
    final order = shownOrder(tester);
    expect(samples.last.folds[order.indexOf(WorkloadMuscle.calves)], 0);
    expect(
      samples.last.folds[order.indexOf(WorkloadMuscle.biceps)],
      greaterThan(100),
    );
    _expectStill(samples, WorkloadMuscle.biceps);
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a section hidden mid-transfer stops following, settles its '
      'folds at once and holds no ticker; shown again, nothing replays', (
    tester,
  ) async {
    await phone(tester);
    final shown = ValueNotifier(true);
    addTearDown(shown.dispose);
    await tester.pumpWidget(
      musclesApp(
        ProgressMusclesSection(
          window: musclesWindow,
          snapshots: Stream.value(mixed()),
          visible: true,
          visibility: shown,
          bodySurface: SurfaceProbe().build,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tapRegion(tester, WorkloadMuscle.calves);
    final position = _position(tester);
    position.jumpTo(position.maxScrollExtent / 2);
    await tester.pump();
    final order = shownOrder(tester);
    final closing = order.indexOf(WorkloadMuscle.calves);
    final opening = order.indexOf(WorkloadMuscle.biceps);
    final trend = _folds(tester)[closing];
    await tester.tap(_row(WorkloadMuscle.biceps));
    for (var i = 0; i < 4; i++) {
      await tester.pump(foldFrame);
    }
    expect(_folds(tester)[closing], inExclusiveRange(0, trend));
    expect(tester.binding.transientCallbackCount, greaterThan(0));

    final pixels = position.pixels;
    shown.value = false;
    await tester.pump(foldFrame);
    expect(_folds(tester)[closing], 0);
    expect(_folds(tester)[opening], greaterThan(100));
    expect(position.pixels, pixels, reason: 'nothing followed while hidden');
    // One more frame drops the closed trend; then nothing is scheduled.
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(tester.binding.transientCallbackCount, 0);

    shown.value = true;
    final rest = _folds(tester);
    await tester.pump(foldFrame);
    expect(_folds(tester), rest);
    expect(position.pixels, pixels);
    expect(tester.binding.transientCallbackCount, 0);
  });
}

/// The rank of [region] in [mixed]'s list, for naming the cases.
int shownOrderIndex(WorkloadMuscle region) => const [
  WorkloadMuscle.chest,
  WorkloadMuscle.triceps,
  WorkloadMuscle.back,
  WorkloadMuscle.shoulders,
  WorkloadMuscle.quads,
  WorkloadMuscle.hamstrings,
  WorkloadMuscle.calves,
  WorkloadMuscle.biceps,
  WorkloadMuscle.glutes,
  WorkloadMuscle.core,
  WorkloadMuscle.forearms,
  WorkloadMuscle.adductors,
  WorkloadMuscle.abductors,
].indexOf(region);
