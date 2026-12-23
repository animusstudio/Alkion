import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// The height [text] takes in [style] on up to [lines] lines in [space], as
/// the ambient text style, direction and text size draw it. A [FitLabel] with
/// the same style and lines may fit smaller, but never needs more height.
double labelHeight(
  BuildContext context,
  String text,
  TextStyle style, {
  int lines = 1,
  required double space,
}) => spanHeight(
  context,
  TextSpan(text: text),
  style,
  lines: lines,
  space: space,
);

/// [labelHeight] of a label of several styled runs over [style].
double spanHeight(
  BuildContext context,
  InlineSpan span,
  TextStyle style, {
  int lines = 1,
  required double space,
}) {
  final painter = TextPainter(
    text: TextSpan(
      style: DefaultTextStyle.of(context).style.merge(style),
      children: [span],
    ),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: lines,
  )..layout(maxWidth: math.max(1, space));
  final height = painter.height;
  painter.dispose();
  return height;
}

/// A label that shrinks a little, then ellipsizes — and never splits a word
/// across lines.
///
/// It lays out at the full [style]. If the text needs more than [maxLines]
/// lines, or any single word (split on whitespace) is wider than the space
/// available, it retries at smaller sizes in 0.05 steps down to [minScale].
/// If it still doesn't fit, it renders at [minScale] on one line with an
/// ellipsis: "BODYWEIGHT" becomes smaller, then "BODYWEI…", never
/// "BODYWEI/GHT".
///
/// The shrink multiplies the ambient [TextScaler], so the user's text size is
/// respected, never replaced. A real [Text] stays in the tree, so finders,
/// semantics (the full text) and selection behave as for any label.
///
/// Unlike a `LayoutBuilder` it answers intrinsic-size queries, so it works
/// under `IntrinsicHeight` (the Today stat row and the week strip).
class FitLabel extends StatelessWidget {
  const FitLabel(
    String this.text, {
    super.key,
    required TextStyle this.style,
    this.maxLines = 1,
    this.minScale = 0.8,
    this.ellipsisLines = 1,
    this.breakHyphens = false,
    this.textAlign,
  }) : span = null,
       assert(maxLines >= 1),
       assert(minScale > 0 && minScale <= 1);

  /// A label of several styled runs (e.g. a name and a dimmer focus).
  const FitLabel.rich(
    InlineSpan this.span, {
    super.key,
    this.style,
    this.maxLines = 1,
    this.minScale = 0.8,
    this.ellipsisLines = 1,
    this.breakHyphens = false,
    this.textAlign,
  }) : text = null,
       assert(maxLines >= 1),
       assert(minScale > 0 && minScale <= 1);

  final String? text;
  final InlineSpan? span;
  final TextStyle? style;
  final int maxLines;
  final double minScale;

  /// The lines an ellipsized label may take, while every word fits its line;
  /// one otherwise, so no word is split.
  final int ellipsisLines;

  /// Whether a word may continue on the next line after a hyphen in it, so
  /// "Kurzhantel-Schrägbankdrücken" wraps there before it shrinks.
  final bool breakHyphens;
  final TextAlign? textAlign;

  /// Whether a label of [text] shows whole within [maxWidth], shrunk to
  /// [minScale] at the most. For a layout that stacks what does not fit.
  static bool fits(
    BuildContext context,
    String text, {
    required TextStyle style,
    int maxLines = 1,
    double minScale = 0.8,
    required double maxWidth,
  }) => _fitsWithin(
    ({maxLines}) => TextPainter(
      text: TextSpan(
        text: text,
        style: DefaultTextStyle.of(context).style.merge(style),
      ),
      textDirection: Directionality.of(context),
      textScaler: _MultipliedTextScaler(
        MediaQuery.textScalerOf(context),
        minScale,
      ),
      maxLines: maxLines,
      locale: Localizations.maybeLocaleOf(context),
    ),
    text,
    _word,
    maxLines,
    maxWidth,
  );

  /// The size a label of [text] takes in [maxWidth], shrunk and cut as it is
  /// shown. [style] is the resolved one: the surrounding text style merged with
  /// the label's own.
  static Size measure(
    BuildContext context,
    String text, {
    required TextStyle style,
    int maxLines = 1,
    required double maxWidth,
  }) {
    final paragraph = RenderParagraph(
      TextSpan(
        text: text,
        style: MediaQuery.boldTextOf(context)
            ? style.merge(const TextStyle(fontWeight: FontWeight.bold))
            : style,
      ),
      textDirection: Directionality.of(context),
      locale: Localizations.maybeLocaleOf(context),
    );
    final label = RenderFitLabel(
      ambient: MediaQuery.textScalerOf(context),
      maxLines: maxLines,
      minScale: 0.8,
    )..child = paragraph;
    final size = label.getDryLayout(BoxConstraints(maxWidth: maxWidth));
    label.dispose();
    paragraph.dispose();
    return size;
  }

  @override
  Widget build(BuildContext context) {
    final ambient = MediaQuery.textScalerOf(context);
    final label = span == null
        ? Text(
            text!,
            style: style,
            textAlign: textAlign,
            maxLines: maxLines,
            overflow: TextOverflow.ellipsis,
            textScaler: ambient,
          )
        : Text.rich(
            span!,
            style: style,
            textAlign: textAlign,
            maxLines: maxLines,
            overflow: TextOverflow.ellipsis,
            textScaler: ambient,
          );
    return _FitScope(
      ambient: ambient,
      maxLines: maxLines,
      minScale: minScale,
      ellipsisLines: ellipsisLines,
      breakHyphens: breakHyphens,
      child: label,
    );
  }
}

class _FitScope extends SingleChildRenderObjectWidget {
  const _FitScope({
    required this.ambient,
    required this.maxLines,
    required this.minScale,
    required this.ellipsisLines,
    required this.breakHyphens,
    required Widget super.child,
  });

  final TextScaler ambient;
  final int maxLines;
  final double minScale;
  final int ellipsisLines;
  final bool breakHyphens;

  @override
  RenderFitLabel createRenderObject(BuildContext context) => RenderFitLabel(
    ambient: ambient,
    maxLines: maxLines,
    minScale: minScale,
    ellipsisLines: ellipsisLines,
    breakHyphens: breakHyphens,
  );

  @override
  void updateRenderObject(BuildContext context, RenderFitLabel renderObject) {
    renderObject
      ..ambient = ambient
      ..maxLines = maxLines
      ..minScale = minScale
      ..ellipsisLines = ellipsisLines
      ..breakHyphens = breakHyphens;
  }
}

typedef _Fit = ({TextScaler scaler, double scale, bool ellipsized, int lines});

/// A run the line breaker cannot break: no whitespace, except no-break
/// spaces.
final _word = RegExp(r'(?:\S|[\u00a0\u2007\u202f])+');

/// [_word], ending after a hyphen before a letter, where a line may break.
final _hyphenWord = RegExp(
  r'(?:\S|[\u00a0\u2007\u202f])'
  r'(?:(?!(?<=-)\p{L})(?:\S|[\u00a0\u2007\u202f]))*',
  unicode: true,
);

/// Whether the text of [painter] needs at most [maxLines] lines of [maxWidth]
/// and none of its words ([word] in [plain]) is wider than that.
bool _fitsWithin(
  TextPainter Function({int? maxLines}) painter,
  String plain,
  RegExp word,
  int maxLines,
  double maxWidth,
) {
  final wrapped = painter(maxLines: maxLines)..layout(maxWidth: maxWidth);
  final exceeded = wrapped.didExceedMaxLines;
  wrapped.dispose();
  return !exceeded && _wordsFit(painter(), plain, word, maxWidth);
}

/// Whether the widest word fits whole, or the line breaker splits it. A
/// no-break space joins its neighbours into one word ("4 workouts"). Disposes
/// [line].
bool _wordsFit(TextPainter line, String plain, RegExp word, double maxWidth) {
  line.layout();
  try {
    for (final match in word.allMatches(plain)) {
      final boxes = line.getBoxesForSelection(
        TextSelection(baseOffset: match.start, extentOffset: match.end),
      );
      if (boxes.isEmpty) continue;
      final left = boxes.map((b) => b.left).reduce(math.min);
      final right = boxes.map((b) => b.right).reduce(math.max);
      if (right - left > maxWidth) return false;
    }
    return true;
  } finally {
    line.dispose();
  }
}

/// Lays its [Text] child out at the largest scale, from 1.0 down to
/// [minScale] in 0.05 steps, at which the text needs at most [maxLines]
/// lines and no word is wider than the line; failing that, at [minScale] on
/// one ellipsized line, or up to [ellipsisLines] while the words fit them.
class RenderFitLabel extends RenderProxyBox {
  RenderFitLabel({
    required TextScaler ambient,
    required int maxLines,
    required double minScale,
    int ellipsisLines = 1,
    bool breakHyphens = false,
  }) : _ambient = ambient,
       _maxLines = maxLines,
       _minScale = minScale,
       _ellipsisLines = ellipsisLines,
       _breakHyphens = breakHyphens;

  static const double _step = 0.05;
  static const String _ellipsis = '…';

  TextScaler get ambient => _ambient;
  TextScaler _ambient;
  set ambient(TextScaler value) {
    if (value == _ambient) return;
    _ambient = value;
    markNeedsLayout();
  }

  int get maxLines => _maxLines;
  int _maxLines;
  set maxLines(int value) {
    if (value == _maxLines) return;
    _maxLines = value;
    markNeedsLayout();
  }

  double get minScale => _minScale;
  double _minScale;
  set minScale(double value) {
    if (value == _minScale) return;
    _minScale = value;
    markNeedsLayout();
  }

  int get ellipsisLines => _ellipsisLines;
  int _ellipsisLines;
  set ellipsisLines(int value) {
    if (value == _ellipsisLines) return;
    _ellipsisLines = value;
    markNeedsLayout();
  }

  bool get breakHyphens => _breakHyphens;
  bool _breakHyphens;
  set breakHyphens(bool value) {
    if (value == _breakHyphens) return;
    _breakHyphens = value;
    markNeedsLayout();
  }

  /// The scale the last layout applied (1.0 = the full style).
  double get appliedScale => _appliedScale;
  double _appliedScale = 1.0;

  /// Whether the last layout cut the label short with an ellipsis.
  bool get ellipsized => _ellipsized;
  bool _ellipsized = false;

  /// The label's paragraph: the child itself, or under single-child
  /// wrappers `Text` may add (e.g. a `MouseRegion` inside a `SelectionArea`).
  RenderParagraph? get _paragraph {
    RenderObject? node = child;
    while (node != null && node is! RenderParagraph) {
      node = node is RenderObjectWithChildMixin<RenderObject>
          ? node.child
          : null;
    }
    return node is RenderParagraph ? node : null;
  }

  TextScaler _scalerFor(double scale) =>
      scale == 1.0 ? _ambient : _MultipliedTextScaler(_ambient, scale);

  TextPainter _painter(
    RenderParagraph p,
    TextScaler scaler, {
    int? maxLines,
    bool ellipsis = false,
  }) {
    return TextPainter(
      text: p.text,
      textAlign: p.textAlign,
      textDirection: p.textDirection,
      textScaler: scaler,
      maxLines: maxLines,
      ellipsis: ellipsis ? _ellipsis : null,
      locale: p.locale,
      strutStyle: p.strutStyle,
      textWidthBasis: p.textWidthBasis,
      textHeightBehavior: p.textHeightBehavior,
    );
  }

  bool _fits(RenderParagraph p, TextScaler scaler, double maxWidth) =>
      _fitsWithin(
        ({maxLines}) => _painter(p, scaler, maxLines: maxLines),
        p.text.toPlainText(includeSemanticsLabels: false),
        _breakHyphens ? _hyphenWord : _word,
        _maxLines,
        maxWidth,
      );

  _Fit _resolve(RenderParagraph p, double maxWidth) {
    if (!maxWidth.isFinite) {
      return (
        scaler: _ambient,
        scale: 1.0,
        ellipsized: false,
        lines: _maxLines,
      );
    }
    var scale = 1.0;
    while (true) {
      final scaler = _scalerFor(scale);
      if (_fits(p, scaler, maxWidth)) {
        return (
          scaler: scaler,
          scale: scale,
          ellipsized: false,
          lines: _maxLines,
        );
      }
      if (scale <= _minScale) {
        final several =
            _ellipsisLines > 1 &&
            _wordsFit(
              _painter(p, scaler),
              p.text.toPlainText(includeSemanticsLabels: false),
              _breakHyphens ? _hyphenWord : _word,
              maxWidth,
            );
        return (
          scaler: scaler,
          scale: scale,
          ellipsized: true,
          lines: several ? _ellipsisLines : 1,
        );
      }
      scale = math.max(_minScale, ((scale - _step) * 100).round() / 100);
    }
  }

  T _withFittedPainter<T>(
    RenderParagraph p,
    BoxConstraints constraints,
    T Function(TextPainter painter) read,
  ) {
    final fit = _resolve(p, constraints.maxWidth);
    final painter = _painter(p, fit.scaler, maxLines: fit.lines, ellipsis: true)
      ..layout(minWidth: constraints.minWidth, maxWidth: constraints.maxWidth);
    try {
      return read(painter);
    } finally {
      painter.dispose();
    }
  }

  @override
  double computeMinIntrinsicWidth(double height) {
    final p = _paragraph;
    if (p == null) return super.computeMinIntrinsicWidth(height);
    final painter = _painter(p, _scalerFor(_minScale))..layout();
    final width = painter.minIntrinsicWidth;
    painter.dispose();
    return width;
  }

  @override
  double computeMaxIntrinsicWidth(double height) {
    final p = _paragraph;
    if (p == null) return super.computeMaxIntrinsicWidth(height);
    final painter = _painter(p, _ambient)..layout();
    final width = painter.maxIntrinsicWidth;
    painter.dispose();
    return width;
  }

  @override
  double computeMinIntrinsicHeight(double width) {
    final p = _paragraph;
    if (p == null) return super.computeMinIntrinsicHeight(width);
    return _withFittedPainter(
      p,
      BoxConstraints(maxWidth: width),
      (painter) => painter.height,
    );
  }

  @override
  double computeMaxIntrinsicHeight(double width) {
    final p = _paragraph;
    if (p == null) return super.computeMaxIntrinsicHeight(width);
    return _withFittedPainter(
      p,
      BoxConstraints(maxWidth: width),
      (painter) => painter.height,
    );
  }

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) {
    final p = _paragraph;
    if (p == null) return super.computeDryLayout(constraints);
    return _withFittedPainter(
      p,
      constraints,
      (painter) => constraints.constrain(painter.size),
    );
  }

  @override
  double? computeDryBaseline(
    covariant BoxConstraints constraints,
    TextBaseline baseline,
  ) {
    final p = _paragraph;
    if (p == null) return super.computeDryBaseline(constraints, baseline);
    return _withFittedPainter(
      p,
      constraints,
      (painter) => painter.computeDistanceToActualBaseline(baseline),
    );
  }

  @override
  void performLayout() {
    final p = _paragraph;
    if (p != null) {
      final fit = _resolve(p, constraints.maxWidth);
      _appliedScale = fit.scale;
      _ellipsized = fit.ellipsized;
      // Mutating the child during our layout is only allowed inside a layout
      // callback — the same mechanism LayoutBuilder uses to build children.
      invokeLayoutCallback<BoxConstraints>((_) {
        p
          ..textScaler = fit.scaler
          ..maxLines = fit.lines;
      });
    }
    final child = this.child;
    if (child == null) {
      size = computeSizeForNoChild(constraints);
      return;
    }
    // Never hand the child tight constraints: a tightly constrained paragraph
    // is its own relayout boundary, so a rebuild (which resets its scaler and
    // maxLines to the widget's values) would re-lay out only the paragraph, at
    // full size, without refitting here. With an unbounded height every
    // change to the child bubbles up to this layout. The width stays as given,
    // so textAlign still has the full line to align in.
    child.layout(
      constraints.copyWith(minHeight: 0, maxHeight: double.infinity),
      parentUsesSize: true,
    );
    size = constraints.constrain(child.size);
  }

  final LayerHandle<ClipRectLayer> _clipLayer = LayerHandle<ClipRectLayer>();

  @override
  void paint(PaintingContext context, Offset offset) {
    final child = this.child;
    if (child == null) return;
    // A tight parent shorter than the text leaves the child taller than this
    // box. Clip it, so the overspill can't hide from the layout checks.
    if (child.size.height > size.height) {
      _clipLayer.layer = context.pushClipRect(
        needsCompositing,
        offset,
        Offset.zero & size,
        super.paint,
        oldLayer: _clipLayer.layer,
      );
    } else {
      _clipLayer.layer = null;
      super.paint(context, offset);
    }
  }

  @override
  void dispose() {
    _clipLayer.layer = null;
    super.dispose();
  }
}

/// The ambient [TextScaler] times a shrink factor: a fitted label still
/// follows the user's text size, including a non-linear system scaler.
class _MultipliedTextScaler extends TextScaler {
  const _MultipliedTextScaler(this.base, this.factor);

  final TextScaler base;
  final double factor;

  @override
  double scale(double fontSize) => base.scale(fontSize) * factor;

  @override
  double get textScaleFactor => scale(14) / 14;

  @override
  bool operator ==(Object other) =>
      other is _MultipliedTextScaler &&
      other.base == base &&
      other.factor == factor;

  @override
  int get hashCode => Object.hash(base, factor);
}
