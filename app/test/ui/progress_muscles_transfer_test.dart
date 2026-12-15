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

  testWidgets('a drag during the transfer stops the following at once and '
      'is never fought', (tester) async {
    await phone(tester);
    late TestGesture drag;
    final pixels = <double>[];
    final samples = await _transfer(
      tester,
      open: WorkloadMuscle.calves,
      tap: WorkloadMuscle.biceps,
      place: _Place.middle,
      atFrame: {
        5: () async {
          drag = await tester.startGesture(const Offset(200, 300));
          pixels.add(_position(tester).pixels);
        },
        for (final i in [8, 10, 12, 14, 16])
          i: () async {
            pixels.add(_position(tester).pixels);
            await drag.moveBy(const Offset(0, -12));
          },
      },
    );
    final position = _position(tester);
    // Down at frame 5, held still until frame 8: the offset did not move,
    // though the trend above kept closing.
    expect(pixels[1], pixels[0]);
    expect(samples[8].folds, isNot(samples[6].folds));
    // Each move scrolls by the finger only, towards it; nothing pulls back
    // between moves.
    for (var i = 2; i < pixels.length; i++) {
      expect(pixels[i], greaterThanOrEqualTo(pixels[i - 1]));
      expect(pixels[i] - pixels[i - 1], lessThanOrEqualTo(12 + 1e-6));
    }
    final held = position.pixels;
    for (var i = 0; i < 30; i++) {
      await tester.pump(foldFrame);
    }
    expect(position.pixels, held, reason: 'no compensation after the drag');
    await drag.up();
    await tester.pumpAndSettle();
    expect(tester.binding.transientCallbackCount, 0);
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

  testWidgets('a section hidden mid-transfer settles its folds at once and '
      'holds no ticker; shown again, nothing replays', (tester) async {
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
    final order = shownOrder(tester);
    final closing = order.indexOf(WorkloadMuscle.chest);
    final opening = order.indexOf(WorkloadMuscle.triceps);
    final trend = _folds(tester)[closing];
    await tester.tap(_row(WorkloadMuscle.triceps));
    for (var i = 0; i < 4; i++) {
      await tester.pump(foldFrame);
    }
    expect(_folds(tester)[closing], inExclusiveRange(0, trend));
    expect(tester.binding.transientCallbackCount, greaterThan(0));

    shown.value = false;
    await tester.pump(foldFrame);
    expect(_folds(tester)[closing], 0);
    expect(_folds(tester)[opening], greaterThan(100));
    // One more frame drops the closed trend; then nothing is scheduled.
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(tester.binding.transientCallbackCount, 0);

    shown.value = true;
    final rest = _folds(tester);
    await tester.pump(foldFrame);
    expect(_folds(tester), rest);
    expect(tester.binding.transientCallbackCount, 0);
    expect(find.byType(Fold), findsWidgets);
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
