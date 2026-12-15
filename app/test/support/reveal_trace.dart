import 'package:alkion/widgets/glyph_loading.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// One 120 Hz frame.
const revealFrame = Duration(microseconds: 8333);

/// One frame of a [GlyphReveal].
typedef RevealSample = ({
  /// A skeleton is painted (a held, unpainted one does not count).
  bool skeleton,

  /// Something covers the content: the cover, the skeleton on it or the
  /// dissolving front.
  bool overlay,

  /// The front is moving: the cover is clipped.
  bool dissolving,

  /// The dissolve's progress, null while nothing dissolves.
  double? progress,

  /// Where the front is, in cells, null while nothing dissolves.
  double? front,

  /// The dissolve's shape, null while nothing dissolves.
  GlyphRevealShape? shape,
});

Finder _in(Finder? of, Finder matching) =>
    of == null ? matching : find.descendant(of: of, matching: matching);

/// The clipper of the dissolve under [of], if one is moving.
GlyphRevealClipper? revealClipper(WidgetTester tester, {Finder? of}) {
  final clips = _in(
    of,
    find.byWidgetPredicate(
      (w) => w is ClipPath && w.clipper is GlyphRevealClipper,
    ),
  ).evaluate();
  if (clips.isEmpty) return null;
  return (clips.first.widget as ClipPath).clipper! as GlyphRevealClipper;
}

/// The size of the dissolve's clip under [of].
Size revealClipSize(WidgetTester tester, {Finder? of}) => tester.getSize(
  _in(
    of,
    find.byWidgetPredicate(
      (w) => w is ClipPath && w.clipper is GlyphRevealClipper,
    ),
  ).first,
);

/// The reveal under [of] (or the only one) at this frame.
RevealSample sampleReveal(WidgetTester tester, {Finder? of}) {
  final clipper = revealClipper(tester, of: of);
  return (
    skeleton: _in(of, find.byType(GlyphSkeleton)).evaluate().isNotEmpty,
    overlay: _in(of, find.byKey(GlyphReveal.overlayKey)).evaluate().isNotEmpty,
    dissolving: clipper != null,
    progress: clipper?.progress,
    front: clipper?.frontAt(revealClipSize(tester, of: of)),
    shape: clipper?.shape,
  );
}

/// Pumps [frames] 120 Hz frames, sampling the reveal under [of] after each;
/// [atFrame] runs before the frame of that index is pumped; [onFrame] after
/// each frame is sampled.
Future<List<RevealSample>> traceReveal(
  WidgetTester tester, {
  int frames = 90,
  Finder? of,
  Map<int, Future<void> Function()> atFrame = const {},
  void Function()? onFrame,
}) async {
  final samples = <RevealSample>[];
  for (var i = 0; i < frames; i++) {
    await atFrame[i]?.call();
    await tester.pump(revealFrame);
    samples.add(sampleReveal(tester, of: of));
    onFrame?.call();
  }
  return samples;
}

/// The frame indices at which [values] changes.
List<int> changes<T>(List<T> values) => [
  for (var i = 1; i < values.length; i++)
    if (values[i] != values[i - 1]) i,
];

/// After its first value, [values] changes only on whole ticks: every gap
/// between two changes is a multiple of four 120 Hz frames, and no value is
/// held for fewer than four frames.
void expectOnTicks<T>(List<T> values, {String reason = ''}) {
  final at = changes(values);
  expect(at, isNotEmpty, reason: 'nothing stepped $reason');
  for (var i = 1; i < at.length; i++) {
    final gap = at[i] - at[i - 1];
    expect(gap % 4, 0, reason: 'a step after $gap frames at ${at[i]} $reason');
  }
}
