import 'package:alkion/theme/motion.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// One 120 Hz frame.
const foldFrame = Duration(microseconds: 8333);

/// One frame of a disclosure: the summed height of the folds and the top of
/// the neighbour below them.
typedef FoldSample = ({double folds, double neighbour});

FoldSample _sample(
  WidgetTester tester,
  Finder folds,
  Finder neighbour,
  Finder? anchor,
) => (
  folds: [
    for (final e in folds.evaluate())
      (e.renderObject! as RenderBox).size.height,
  ].fold(0.0, (a, b) => a + b),
  neighbour:
      tester.getTopLeft(neighbour).dy -
      (anchor == null ? 0 : tester.getTopLeft(anchor).dy),
);

/// Runs [change] (a tap that opens or closes a disclosure) and pumps
/// [frames] 120 Hz frames, sampling the folds found by [folds] and the top
/// of [neighbour] (from the top of [anchor], on a surface that centres its
/// content) before the change and after each frame. [atFrame] runs after the
/// frame of that index has been sampled.
Future<List<FoldSample>> traceFolds(
  WidgetTester tester, {
  required Finder folds,
  required Finder neighbour,
  required Future<void> Function() change,
  Finder? anchor,
  int frames = 60,
  Map<int, void Function()> atFrame = const {},
}) async {
  final samples = [_sample(tester, folds, neighbour, anchor)];
  await change();
  for (var i = 0; i < frames; i++) {
    await tester.pump(foldFrame);
    samples.add(_sample(tester, folds, neighbour, anchor));
    atFrame[i]?.call();
  }
  return samples;
}

/// The neighbour moved by exactly the folds' own step in every frame, by at
/// most 6 % of the whole travel.
void expectFoldsAlone(List<FoldSample> samples, {String reason = ''}) {
  final travel = (samples.last.folds - samples.first.folds).abs();
  expect(travel, greaterThan(0), reason: 'nothing folded $reason');
  for (var i = 1; i < samples.length; i++) {
    final step = samples[i].folds - samples[i - 1].folds;
    expect(
      samples[i].neighbour - samples[i - 1].neighbour,
      closeTo(step, 1e-6),
      reason: 'frame $i: the neighbour moved apart from the fold $reason',
    );
    expect(
      step.abs(),
      lessThanOrEqualTo(travel * .06 + 1e-6),
      reason: 'frame $i: a jump of $step of $travel $reason',
    );
  }
}

/// Every [Fold] under [of].
Finder foldsIn(Finder of) =>
    find.descendant(of: of, matching: find.byType(Fold), skipOffstage: false);
