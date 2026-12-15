import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// One 120 Hz frame.
const settleFrame = Duration(microseconds: 8333);

/// One frame of a tab or section change.
typedef SettleSample = ({
  /// The content's horizontal offset from where it rests, in dp.
  double offset,

  /// The marker's position, in slots.
  double marker,

  /// The lowest opacity of anything that covers the content, or of the
  /// content's ancestors: 1 when nothing dims it.
  double opacity,
});

/// The offset of [content] from [rest], its left edge at rest.
double _offsetOf(WidgetTester tester, Finder content, double rest) =>
    tester.getTopLeft(content).dx - rest;

/// The lowest opacity of the ancestors of [content] up to [root], and of any
/// fade under it that covers most of its box.
double dimming(WidgetTester tester, Finder content, Finder root) {
  final contentElement = content.evaluate().first;
  final rootWidget = root.evaluate().first.widget;
  var ancestors = 1.0;
  contentElement.visitAncestorElements((a) {
    if (identical(a.widget, rootWidget)) return false;
    final w = a.widget;
    if (w is FadeTransition) ancestors *= w.opacity.value;
    if (w is Opacity) ancestors *= w.opacity;
    return true;
  });
  var lowest = ancestors;
  final area = tester.getSize(content);
  final fades = find.descendant(
    of: content,
    matching: find.byWidgetPredicate(
      (w) => w is FadeTransition || w is Opacity,
    ),
  );
  for (final e in fades.evaluate()) {
    final w = e.widget;
    final value = w is FadeTransition
        ? w.opacity.value
        : (w as Opacity).opacity;
    final box = e.renderObject;
    if (box is! RenderBox || !box.hasSize) continue;
    if (box.size.width >= area.width * .9 &&
        box.size.height >= area.height * .5) {
      if (value < lowest) lowest = value;
    }
  }
  return lowest;
}

/// Watches the tabs or sections [stack] does not show while a change
/// settles: builds under them, and layout marked on them, in the frames
/// between [start] and [stop].
final class HiddenWatch {
  HiddenWatch(this.tester, this.stack);

  final WidgetTester tester;
  final Finder stack;

  /// Elements built under a hidden child.
  int builds = 0;

  /// Frames in which a hidden child's render tree was marked for layout.
  int layoutFrames = 0;

  RebuildDirtyWidgetCallback? _previous;
  int? _callback;
  bool _watching = false;

  RenderIndexedStack get _stack =>
      tester.renderObject<RenderIndexedStack>(stack);

  /// Whether [object] lies under a child of the stack that is not shown.
  bool _hidden(RenderObject? object) {
    final root = _stack;
    final shown = _shownChild(root);
    var node = object;
    while (node != null && node.parent != root) {
      node = node.parent;
    }
    return node != null && node.parent == root && !identical(node, shown);
  }

  /// The focus scopes of the tab just hidden rebuild once, a frame after the
  /// change, when the focus manager moves focus off it. That is the change,
  /// not the settle, and is not counted.
  static bool _focus(Element element) {
    final type = element.widget.runtimeType.toString();
    return type == 'Focus' || type == '_FocusInheritedScope';
  }

  RenderObject? _shownChild(RenderIndexedStack root) {
    final index = root.index;
    if (index == null) return null;
    var child = root.firstChild;
    for (var i = 0; i < index && child != null; i++) {
      child = (child.parentData! as StackParentData).nextSibling;
    }
    return child;
  }

  bool _layoutMarked(RenderObject object) {
    var marked = false;
    void visit(RenderObject o) {
      if (o.debugNeedsLayout) marked = true;
      o.visitChildren(visit);
    }

    visit(object);
    return marked;
  }

  /// Checks the hidden children once per frame, after the frame's tickers
  /// have run and before it builds and lays out.
  void _check(Duration _) {
    if (!_watching) return;
    final root = _stack;
    final shown = _shownChild(root);
    var child = root.firstChild;
    var marked = false;
    while (child != null) {
      if (!identical(child, shown) && _layoutMarked(child)) marked = true;
      child = (child.parentData! as StackParentData).nextSibling;
    }
    if (marked) layoutFrames++;
    _callback = SchedulerBinding.instance.scheduleFrameCallback(_check);
  }

  void start() {
    _previous = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      _previous?.call(element, builtOnce);
      if (_watching && !_focus(element) && _hidden(element.renderObject)) {
        builds++;
      }
    };
    _watching = true;
    _callback = SchedulerBinding.instance.scheduleFrameCallback(_check);
  }

  void stop() {
    _watching = false;
    debugOnRebuildDirtyWidget = _previous;
    final id = _callback;
    if (id != null) SchedulerBinding.instance.cancelFrameCallbackWithId(id);
    _callback = null;
  }
}

/// Runs [change] (a tap on a tab or section), pumps [frames] 120 Hz frames
/// and samples the content's offset, the marker and the dimming after each,
/// the first sample being the frame the change shows in. Builds and layout
/// under the children [stack] does not show are counted from the second
/// frame ([hidden]).
Future<List<SettleSample>> traceSettle(
  WidgetTester tester, {
  required Finder content,
  required Finder root,
  required ValueListenable<double> marker,
  required double rest,
  required Future<void> Function() change,
  HiddenWatch? hidden,
  int frames = 24,
  Map<int, Future<void> Function()> atFrame = const {},
}) async {
  final samples = <SettleSample>[];
  await change();
  for (var i = 0; i < frames; i++) {
    await tester.pump(settleFrame);
    samples.add((
      offset: _offsetOf(tester, content, rest),
      marker: marker.value,
      opacity: dimming(tester, content, root),
    ));
    if (i == 0) hidden?.start();
    await atFrame[i]?.call();
  }
  hidden?.stop();
  return samples;
}

/// The content moved in from [side] (1: the later side, -1: the earlier),
/// starting at [distance] dp and monotonic, and was at rest within
/// 120 ms; the marker travelled from [from] to [to] without going back;
/// nothing dimmed it.
void expectSettle(
  List<SettleSample> samples, {
  required int side,
  required double distance,
  required double from,
  required double to,
  String reason = '',
}) {
  expect(
    samples.first.offset,
    closeTo(side * distance, .01),
    reason: 'first frame $reason',
  );
  expect(samples.first.marker, closeTo(from, .001), reason: 'marker $reason');
  for (var i = 0; i < samples.length; i++) {
    final s = samples[i];
    expect(s.opacity, 1, reason: 'frame $i is dimmed $reason');
    expect(s.offset * side, greaterThanOrEqualTo(-1e-6), reason: '$i $reason');
    if (i == 0) continue;
    final p = samples[i - 1];
    expect(
      s.offset.abs(),
      lessThanOrEqualTo(p.offset.abs() + 1e-6),
      reason: 'frame $i moves back $reason',
    );
    expect(
      (s.marker - from) * (to - from),
      greaterThanOrEqualTo((p.marker - from) * (to - from) - 1e-6),
      reason: 'frame $i: the marker moves back $reason',
    );
  }
  // The first frame of a 120 ms settle is frame 0; frame 15 is 125 ms in.
  expect(samples[15].offset, 0, reason: 'at rest by 125 ms $reason');
  expect(samples[15].marker, closeTo(to, 1e-9), reason: 'marker $reason');
  expect(samples.last.offset, 0);
  expect(samples.last.marker, to);
}

/// The rectangle of the semantics node of [finder] in logical pixels of the
/// view.
Rect semanticsRect(WidgetTester tester, Finder finder) {
  final node = tester.getSemantics(finder);
  var rect = node.rect;
  SemanticsNode? at = node;
  while (at != null) {
    final transform = at.transform;
    if (transform != null) rect = MatrixUtils.transformRect(transform, rect);
    at = at.parent;
  }
  final ratio = tester.view.devicePixelRatio;
  return Rect.fromLTRB(
    rect.left / ratio,
    rect.top / ratio,
    rect.right / ratio,
    rect.bottom / ratio,
  );
}

/// [actual] is [expected] to within a hundredth of a dp on every side.
void expectSameRect(Rect actual, Rect expected, {String reason = ''}) {
  expect(actual.left, closeTo(expected.left, .01), reason: 'left $reason');
  expect(actual.top, closeTo(expected.top, .01), reason: 'top $reason');
  expect(actual.right, closeTo(expected.right, .01), reason: 'right $reason');
  expect(
    actual.bottom,
    closeTo(expected.bottom, .01),
    reason: 'bottom $reason',
  );
}

/// Every semantics node as a global rectangle in logical pixels, with its
/// label.
List<({String label, Rect rect})> semanticsRects(WidgetTester tester) {
  final ratio = tester.view.devicePixelRatio;
  final nodes = <({String label, Rect rect})>[];
  void visit(SemanticsNode node, Matrix4 parent) {
    final matrix = parent.clone();
    final transform = node.transform;
    if (transform != null) matrix.multiply(transform);
    final rect = MatrixUtils.transformRect(matrix, node.rect);
    nodes.add((
      label: node.label,
      rect: Rect.fromLTRB(
        rect.left / ratio,
        rect.top / ratio,
        rect.right / ratio,
        rect.bottom / ratio,
      ),
    ));
    node.visitChildren((child) {
      visit(child, matrix);
      return true;
    });
  }

  visit(
    tester.binding.renderViews.first.owner!.semanticsOwner!.rootSemanticsNode!,
    Matrix4.identity(),
  );
  return nodes;
}

/// The nodes as wide as [content] sit exactly on it: a content that came to
/// rest shifted would put them off by the settle's last offset.
void expectFullWidthNodesOn(
  WidgetTester tester,
  Finder content, {
  String reason = '',
}) {
  final box = tester.getRect(content);
  final wide = [
    for (final n in semanticsRects(tester))
      if ((n.rect.width - box.width).abs() < 1 &&
          n.rect.top >= box.top &&
          n.rect.bottom <= box.bottom + 1)
        n,
  ];
  expect(wide, isNotEmpty, reason: 'a node as wide as the content $reason');
  for (final n in wide) {
    expect(n.rect.left, closeTo(box.left, .01), reason: '${n.label} $reason');
  }
}
