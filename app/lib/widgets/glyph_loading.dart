import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/typography.dart';
import 'state_motion.dart';

/// Light to dense. Index 0 is blank.
const _ramp = ' .:-=+*#%@';
const _rampTop = 9;
const _bandTop = 7;
const _glyphSize = 10.0;
const _glyphLine = 1.2;
// Ink fades to transparent over this many dp from each rectangle edge, or a
// quarter of the rectangle's side on that axis when that is smaller.
const _feather = 14.0;
const _featherShare = .25;
// Half width of the loading band, as a share of the skeleton width.
const _bandHalf = .14;
const _bandLean = .25;

/// One block of a [GlyphSkeleton.blocks] column: [height] dp tall, [gap] dp
/// below the previous block, [width] dp or [widthFactor] of the width wide,
/// aligned by [align] (-1 start, 0 centre, 1 end).
@immutable
class GlyphBlock {
  const GlyphBlock(
    this.height, {
    this.widthFactor = 1,
    this.width,
    this.gap = 0,
    this.align = -1,
  });
  final double height;
  final double widthFactor;
  final double? width;
  final double gap;
  final double align;

  @override
  bool operator ==(Object other) =>
      other is GlyphBlock &&
      other.height == height &&
      other.widthFactor == widthFactor &&
      other.width == width &&
      other.gap == gap &&
      other.align == align;

  @override
  int get hashCode => Object.hash(height, widthFactor, width, gap, align);
}

enum _Shape { box, blocks }

/// A faint, static mono glyph field filling exactly the rectangle its content
/// will occupy. While [active] (a real load is pending) a denser band sweeps
/// across it on the shared [Motion.tick] clock; reduced motion, a muted
/// [TickerMode] or an inactive skeleton draw only the static pattern.
///
/// Every rectangle's ink, band included, fades out towards its edges (see
/// [_edgeFade]), so a skeleton blends into the card it sits on.
///
/// Decorative: it never takes pointers, and announces [semanticLabel] (when
/// given) as one node. Callers that already speak a loading label leave it
/// null so the announcement is not duplicated.
class GlyphSkeleton extends StatefulWidget {
  /// Fills the given size, or the incoming constraints when a side is null.
  const GlyphSkeleton.box({
    super.key,
    this.width,
    this.height,
    this.active = true,
    this.semanticLabel,
    this.ink,
    this.highlight,
  }) : _shape = _Shape.box,
       blocks = const [];

  /// Text lines: one [lineHeight] block per entry of [widths] (width factors).
  GlyphSkeleton.lines({
    super.key,
    List<double> widths = const [1, .72, .48],
    double lineHeight = 12,
    double gap = 8,
    double align = -1,
    this.width,
    this.active = true,
    this.semanticLabel,
    this.ink,
    this.highlight,
  }) : _shape = _Shape.blocks,
       height = null,
       blocks = [
         for (var i = 0; i < widths.length; i++)
           GlyphBlock(
             lineHeight,
             widthFactor: widths[i],
             gap: i == 0 ? 0 : gap,
             align: align,
           ),
       ];

  /// A column of blocks, as tall as the blocks and their gaps.
  const GlyphSkeleton.blocks(
    this.blocks, {
    super.key,
    this.width,
    this.active = true,
    this.semanticLabel,
    this.ink,
    this.highlight,
  }) : _shape = _Shape.blocks,
       height = null;

  final _Shape _shape;
  final List<GlyphBlock> blocks;
  final double? width;
  final double? height;

  /// Whether a real load is pending. The band sweeps only while true.
  final bool active;
  final String? semanticLabel;

  /// Static glyph colour (defaults to `tokens.dim`) and band colour (defaults
  /// to `tokens.text`), for surfaces whose background is not a theme surface.
  final Color? ink;
  final Color? highlight;

  double? get _blocksHeight => _shape == _Shape.blocks
      ? blocks.fold<double>(0, (sum, b) => sum + b.gap + b.height)
      : null;

  /// Whether the shared sweep clock is running (any skeleton is sweeping).
  @visibleForTesting
  static bool get debugSweepRunning => _GlyphClock._timer != null;

  /// Sweep steps taken so far; each one repaints the sweeping skeletons.
  @visibleForTesting
  static int get debugSweepSteps => _GlyphClock.debugSteps;

  /// Skeletons currently holding the shared sweep.
  @visibleForTesting
  static int get debugSweepUsers => _GlyphClock._users;

  @override
  State<GlyphSkeleton> createState() => _GlyphSkeletonState();
}

class _GlyphSkeletonState extends State<GlyphSkeleton> {
  final _field = _GlyphField();
  bool _running = false;

  void _sync() {
    final run =
        widget.active &&
        _GlyphActive.of(context) &&
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.valuesOf(context).enabled;
    if (run == _running) return;
    _running = run;
    run ? _GlyphClock.acquire() : _GlyphClock.release();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(GlyphSkeleton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget._shape != widget._shape ||
        !listEquals(oldWidget.blocks, widget.blocks)) {
      _field.invalidate();
    }
    _sync();
  }

  @override
  void dispose() {
    if (_running) _GlyphClock.release();
    _running = false;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final paint = RepaintBoundary(
      child: CustomPaint(
        size: Size.infinite,
        painter: _SkeletonPainter(
          shape: widget._shape,
          blocks: widget.blocks,
          field: _field,
          running: _running,
          ink: widget.ink ?? tokens.dim,
          highlight: widget.highlight ?? tokens.text,
          dpr: MediaQuery.maybeDevicePixelRatioOf(context) ?? 1,
        ),
      ),
    );
    final sized = SizedBox(
      width:
          widget.width ??
          (widget._shape == _Shape.blocks ? double.infinity : null),
      height: widget.height ?? widget._blocksHeight,
      child: widget._shape == _Shape.blocks || widget.height != null
          ? paint
          : ConstrainedBox(
              constraints: const BoxConstraints.expand(),
              child: paint,
            ),
    );
    final quiet = ExcludeSemantics(child: IgnorePointer(child: sized));
    final label = widget.semanticLabel;
    return label == null
        ? quiet
        : Semantics(container: true, label: label, child: quiet);
  }
}

/// How a [GlyphReveal] uncovers its content once a shown skeleton is
/// replaced.
enum GlyphRevealShape {
  /// Rows clear from the top down, so the first row is readable before the
  /// last: lists, cards and text.
  sweep,

  /// Rings of cells clear from the centre out: figures, images and the first
  /// load of a screen.
  wave,

  /// The content replaces the skeleton in one frame: thumbnails.
  none,
}

/// Shows a load in three stages, all decided here so every reveal behaves
/// alike:
///
/// - A load shorter than [Motion.grace] shows no skeleton and no dissolve:
///   the content simply appears. Until then the reveal holds the
///   [skeleton]'s space without painting it (or, with a [child], keeps the
///   child hidden).
/// - A longer load shows the [skeleton], sweeping, and keeps it at least
///   [Motion.skeletonMinimum] before the content replaces it, so it never
///   flashes.
/// - The skeleton then dissolves into the content by [shape]: a top-down row
///   sweep or a centre-out wave whose front advances in whole glyph cells
///   once per [Motion.tick], cells at the front flaring through the glyph
///   ramp. Its length follows the content's size, at most
///   [Motion.revealSweep] for a sweep and [Motion.reveal] for a wave;
///   [GlyphRevealShape.none] swaps at once.
///
/// Reduced motion shows the content in the frame it is ready, with a static
/// skeleton before it when the load outlasts the grace. A muted
/// [TickerMode] (a hidden tab or section) runs no ticker and no timer, and a
/// load that ends while hidden shows its content at once, so nothing replays
/// when the tab is shown again; hidden routes and reveals scrolled out of
/// view finish at once too. Content that is ready on mount is shown at once
/// unless [revealOnMount] dissolves a load that was displayed elsewhere.
///
/// The default constructor keeps [child] mounted and laid out while it loads
/// (platform views, images that are decoding). Unready content is hidden
/// completely until the front opens it: it is not painted, then clipped to
/// the cells the front has cleared, so what the reveal sits on (the moving
/// background of a page) shows behind the skeleton. A [cover] is painted over
/// it instead where nothing is behind the reveal. [GlyphReveal.builder]
/// builds the content only once loaded. The overlay owns neither pointers nor
/// semantics, and kept content under the cover or the skeleton takes no
/// pointer and is not announced until the front starts; [semanticLabel],
/// when given, is then the one node spoken. Entrances under content that a
/// dissolve uncovers do not play ([EntranceCover]): the dissolve is the one
/// entrance.
class GlyphReveal extends StatefulWidget {
  const GlyphReveal({
    super.key,
    required this.loading,
    required this.skeleton,
    required Widget this.child,
    this.shape = GlyphRevealShape.wave,
    this.cover,
    this.highlight,
    this.semanticLabel,
    this.revealOnMount = false,
    this.fromMark = false,
  }) : builder = null;

  const GlyphReveal.builder({
    super.key,
    required this.loading,
    required this.skeleton,
    required WidgetBuilder this.builder,
    this.shape = GlyphRevealShape.wave,
    this.cover,
    this.highlight,
    this.semanticLabel,
  }) : child = null,
       revealOnMount = false,
       fromMark = false;

  final bool loading;
  final Widget skeleton;
  final Widget? child;
  final WidgetBuilder? builder;
  final GlyphRevealShape shape;

  /// Opaque fill behind the skeleton and over the content. Null paints none:
  /// the content is left out until the front opens it.
  final Color? cover;

  /// Front glyph colour (defaults to `tokens.text`).
  final Color? highlight;

  /// Spoken while loading; null when the surrounding UI already says it.
  final String? semanticLabel;
  final bool revealOnMount;

  /// Whether the cover, the skeleton and the front start at the top of the
  /// [child]'s [GlyphRevealMark] with `top` set instead of at the top of the
  /// child. What sits above that mark (a screen's title) shows from the first
  /// frame and stays interactive; only the marked parts are kept from
  /// pointers and semantics while covered.
  final bool fromMark;

  /// The key of the layer over the content: the cover, the skeleton on it
  /// and the dissolving front. Absent while nothing covers the content.
  static const overlayKey = Key('glyph-reveal-overlay');

  /// The size of one glyph cell at [dpr]: the grid every front moves on.
  @visibleForTesting
  static Size cellSize(double dpr) => _GlyphAtlas.of(dpr).cell;

  /// How many [Motion.tick]s a dissolve of [shape] takes over [size]: the
  /// first shows at once, the last clears the final cells.
  @visibleForTesting
  static int stepsFor(Size size, GlyphRevealShape shape, {double dpr = 1}) =>
      shape == GlyphRevealShape.none
      ? 0
      : _RevealGrid(size, cellSize(dpr), shape).steps;

  @override
  State<GlyphReveal> createState() => _GlyphRevealState();
}

/// Marks part of a [GlyphReveal.fromMark] child as loading content: while
/// the reveal covers it, it takes no pointer and is not announced. The mark
/// with [top] set is where the cover, the skeleton and the front begin; use
/// it once per reveal. Outside such a reveal it does nothing.
class GlyphRevealMark extends StatelessWidget {
  const GlyphRevealMark({super.key, this.top = false, required this.child});

  final bool top;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<_RevealScope>();
    final covered = scope?.covered ?? false;
    final link = top ? scope?.link : null;
    final key = top ? scope?.top : null;
    return IgnorePointer(
      ignoring: covered,
      child: ExcludeSemantics(
        excluding: covered,
        child: link == null
            ? child
            : CompositedTransformTarget(key: key, link: link, child: child),
      ),
    );
  }
}

/// Whether a reveal's content is covered, and, when it starts at a
/// [GlyphRevealMark], the link its layer follows and the key of that mark.
class _RevealScope extends InheritedWidget {
  const _RevealScope({
    required this.covered,
    required this.link,
    required this.top,
    required super.child,
  });

  final bool covered;
  final LayerLink? link;
  final GlobalKey? top;

  @override
  bool updateShouldNotify(_RevealScope old) =>
      covered != old.covered || link != old.link;
}

enum _Phase {
  /// Loading within the grace: the space is held, nothing is painted.
  pending,

  /// The skeleton shows: while loading, and after it for the rest of its
  /// minimum display.
  skeleton,

  /// The front is moving.
  revealing,

  /// The content alone.
  shown,
}

class _GlyphRevealState extends State<GlyphReveal> {
  final _link = LayerLink();
  final _top = GlobalKey();
  final _field = _GlyphField();
  final _grid = _RevealGridCache();

  /// How far the front has opened the content: null before it starts, 1 when
  /// all of it shows.
  final _open = ValueNotifier<double?>(null);
  late _Phase _phase;
  Timer? _grace;
  Timer? _minimum;

  /// Whether the shown skeleton has had its minimum display.
  bool _shownLongEnough = false;
  bool _muted = false;
  bool _reduced = false;
  bool _started = false;
  int _reveals = 0;

  /// Counts the skeletons shown, so a stale hold is dropped.
  int _skeletons = 0;

  @override
  void initState() {
    super.initState();
    _phase = widget.loading
        ? _Phase.pending
        : widget.revealOnMount
        ? _Phase.revealing
        : _Phase.shown;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = MediaQuery.disableAnimationsOf(context);
    final muted = !TickerMode.valuesOf(context).enabled;
    final changed = muted != _muted || !_started;
    _muted = muted;
    if (changed) {
      if (muted) {
        _suspend();
      } else if (_phase == _Phase.pending) {
        _waitGrace();
      }
    }
    if (!_started) {
      _started = true;
      if (_phase == _Phase.revealing) _replaceSkeleton();
    }
  }

  /// A muted ticker mode stops every timer, and a finished load shows its
  /// content at once.
  void _suspend() {
    _grace?.cancel();
    _grace = null;
    _minimum?.cancel();
    _minimum = null;
    _skeletons++;
    _shownLongEnough = true;
    if (!widget.loading && _phase != _Phase.pending) _phase = _Phase.shown;
  }

  bool get _animates => !_muted && !_reduced;

  void _waitGrace() {
    if (_muted || _grace != null) return;
    _grace = Timer(Motion.grace, () {
      _grace = null;
      if (!mounted || !widget.loading || _phase != _Phase.pending) return;
      setState(() => _phase = _Phase.skeleton);
      _shownLongEnough = _reduced;
      if (!_reduced) _holdFromPaint(++_skeletons);
    });
  }

  /// Starts the skeleton's minimum display once the frame that first paints
  /// it is drawn, so it is on screen the whole time. A later skeleton, a
  /// suspension or a new load drops the hold of an earlier one.
  void _holdFromPaint(int skeleton) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || skeleton != _skeletons || _phase != _Phase.skeleton) {
        return;
      }
      _minimum = Timer(Motion.skeletonMinimum, () {
        _minimum = null;
        _shownLongEnough = true;
        if (mounted && !widget.loading && _phase == _Phase.skeleton) {
          setState(_replaceSkeleton);
        }
      });
    });
  }

  /// The load has ended and the shown skeleton has had its minimum display:
  /// the front starts in this frame.
  void _replaceSkeleton() {
    if (!_animates || widget.shape == GlyphRevealShape.none) {
      _phase = _Phase.shown;
      return;
    }
    _phase = _Phase.revealing;
    _reveals++;
  }

  @override
  void didUpdateWidget(GlyphReveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.loading == widget.loading) return;
    _grace?.cancel();
    _grace = null;
    if (widget.loading) {
      _minimum?.cancel();
      _minimum = null;
      _skeletons++;
      _shownLongEnough = false;
      _phase = _Phase.pending;
      _waitGrace();
      return;
    }
    switch (_phase) {
      case _Phase.pending:
        // Within the grace: no skeleton was shown, so nothing dissolves.
        _phase = _Phase.shown;
      case _Phase.skeleton:
        if (_shownLongEnough) _replaceSkeleton();
      case _Phase.revealing || _Phase.shown:
        break;
    }
  }

  @override
  void dispose() {
    _grace?.cancel();
    _minimum?.cancel();
    _open.dispose();
    super.dispose();
  }

  void _finished() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _phase == _Phase.revealing) {
        setState(() => _phase = _Phase.shown);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final phase = _phase;
    final loading = phase == _Phase.pending || phase == _Phase.skeleton;
    final label = widget.semanticLabel;
    Widget speak(Widget child) => !widget.loading || label == null
        ? ExcludeSemantics(child: child)
        : Semantics(
            container: true,
            label: label,
            child: ExcludeSemantics(child: child),
          );
    final skeleton = _GlyphActive(
      active: phase == _Phase.skeleton,
      child: widget.skeleton,
    );
    final built = widget.child ?? (loading ? null : widget.builder!(context));
    final content = built == null
        ? null
        : EntranceCover(
            key: const ValueKey(#glyphRevealContent),
            // Content that a dissolve will uncover takes no entrance of its
            // own.
            covered: phase == _Phase.skeleton || phase == _Phase.revealing,
            // Kept content under the cover or the skeleton cannot be seen, so
            // it takes no pointer and is not announced; the front opens it.
            child: IgnorePointer(
              ignoring: loading && !widget.fromMark,
              child: ExcludeSemantics(
                excluding: loading && !widget.fromMark,
                child: _RevealScope(
                  covered: loading,
                  link: widget.fromMark ? _link : null,
                  top: widget.fromMark ? _top : null,
                  child: RepaintBoundary(child: built),
                ),
              ),
            ),
          );
    if (content == null) {
      return speak(
        IgnorePointer(
          child: _Reserve(hidden: phase == _Phase.pending, child: skeleton),
        ),
      );
    }
    final cover = widget.cover;
    Widget filled(Widget child) =>
        cover == null ? child : ColoredBox(color: cover, child: child);
    Widget overlay(Widget child) {
      final layer = speak(IgnorePointer(child: RepaintBoundary(child: child)));
      return Positioned.fill(
        key: GlyphReveal.overlayKey,
        child: widget.fromMark
            // Moved down to the mark, and gone while the mark is not painted
            // (scrolled away).
            ? CompositedTransformFollower(
                link: _link,
                showWhenUnlinked: false,
                child: layer,
              )
            : layer,
      );
    }

    final Widget? layer = switch (phase) {
      _Phase.shown => null,
      _Phase.pending => overlay(filled(const SizedBox.expand())),
      _Phase.skeleton => overlay(filled(skeleton)),
      _Phase.revealing => overlay(_dissolve(context, filled(skeleton))),
    };
    if (loading) {
      _open.value = null;
    } else if (phase == _Phase.shown) {
      _open.value = 1;
    }
    final stack = Stack(
      fit: StackFit.passthrough,
      children: [
        // Without a cover the content itself is held back: whole while it
        // loads, then outside the cells the front has cleared.
        _HeldBack(
          key: const ValueKey(#glyphRevealHeldBack),
          open: cover == null ? _open : const AlwaysStoppedAnimation(1),
          top: widget.fromMark ? _top : null,
          clipperAt: _clipperAt,
          dpr: MediaQuery.maybeDevicePixelRatioOf(context) ?? 1,
          child: content,
        ),
        if (layer != null) layer,
      ],
    );
    // A layer moved down to the mark reaches past the bottom edge.
    return widget.fromMark ? ClipRect(child: stack) : stack;
  }

  GlyphRevealClipper _clipperAt(double progress, double dpr) =>
      GlyphRevealClipper._(
        progress: progress,
        shape: widget.shape,
        dpr: dpr,
        grid: _grid,
      );

  /// The moving front. It runs on the clock of the shape's longest dissolve
  /// and ends as soon as the cells of the content's own size are clear, so a
  /// small box is done sooner and the length is known from this frame's
  /// layout.
  Widget _dissolve(BuildContext context, Widget covering) {
    final highlight = widget.highlight ?? context.tokens.text;
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1;
    final longest = Motion.ticks(_RevealGrid.longest(widget.shape) - 1);
    return EventProgress(
      event: _reveals,
      onMount: true,
      duration: longest,
      curve: Motion.stepCurve,
      builder: (context, t) => LayoutBuilder(
        builder: (context, box) {
          final size = box.biggest;
          final steps = size.isEmpty
              ? 1
              : _grid.of(size, GlyphReveal.cellSize(dpr), widget.shape).steps;
          final elapsed = longest * t;
          final at = t >= 1
              ? 1.0
              : math.min(Motion.tickAt(elapsed) + 1, steps) / steps;
          // The content is painted after this layout, so it opens by the same
          // step in the same frame.
          _open.value = at;
          if (at >= 1) {
            _finished();
            return const SizedBox.shrink();
          }
          return _front(at, dpr, highlight, covering);
        },
      ),
    );
  }

  Widget _front(double at, double dpr, Color highlight, Widget covering) =>
      Stack(
        fit: StackFit.expand,
        children: [
          ClipPath(clipper: _clipperAt(at, dpr), child: covering),
          CustomPaint(
            painter: _DissolvePainter(
              progress: at,
              shape: widget.shape,
              field: _field,
              grid: _grid,
              highlight: highlight,
              dpr: dpr,
            ),
          ),
        ],
      );
}

/// Leaves the content under a reveal out of the picture: all of it while
/// [open] is null, then what lies outside the cells the front has cleared at
/// that progress. Content above [top], where a [GlyphRevealMark] starts the
/// reveal, always shows.
class _HeldBack extends SingleChildRenderObjectWidget {
  const _HeldBack({
    super.key,
    required this.open,
    required this.top,
    required this.clipperAt,
    required this.dpr,
    required super.child,
  });

  final ValueListenable<double?> open;
  final GlobalKey? top;
  final GlyphRevealClipper Function(double progress, double dpr) clipperAt;
  final double dpr;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderHeldBack(this);

  @override
  void updateRenderObject(BuildContext context, _RenderHeldBack renderObject) {
    renderObject.config = this;
  }
}

class _RenderHeldBack extends RenderProxyBox {
  _RenderHeldBack(this._config);

  _HeldBack _config;
  set config(_HeldBack value) {
    if (attached) {
      _config.open.removeListener(markNeedsPaint);
      value.open.addListener(markNeedsPaint);
    }
    _config = value;
    // The mark may have moved with the rebuild; a content that shows whole
    // is the same picture.
    if (value.open.value != 1) markNeedsPaint();
  }

  final _clip = LayerHandle<ClipPathLayer>();

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _config.open.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _config.open.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final open = _config.open.value;
    if (open == 1) {
      _clip.layer = null;
      super.paint(context, offset);
      return;
    }
    if (open == null && _config.top == null) {
      _clip.layer = null;
      return;
    }
    var from = Offset.zero;
    if (_config.top case final top?) {
      final mark = top.currentContext?.findRenderObject();
      if (mark is! RenderBox || !mark.hasSize) {
        // Scrolled away: the reveal's own layer is gone too.
        _clip.layer = null;
        super.paint(context, offset);
        return;
      }
      from = mark.localToGlobal(Offset.zero, ancestor: this);
    }
    final shown = Path();
    if (open != null) {
      _config.clipperAt(open, _config.dpr)._cleared(size, shown);
    }
    final path = shown.shift(from);
    if (from.dy > 0) path.addRect(Rect.fromLTRB(0, 0, size.width, from.dy));
    _clip.layer = context.pushClipPath(
      needsCompositing,
      offset,
      Offset.zero & size,
      path,
      super.paint,
      oldLayer: _clip.layer,
    );
  }

  @override
  void dispose() {
    _clip.layer = null;
    super.dispose();
  }
}

/// Holds its child's space; while [hidden] it neither paints, takes
/// pointers nor reports semantics, and finders skip it as offstage.
class _Reserve extends SingleChildRenderObjectWidget {
  const _Reserve({required this.hidden, required super.child});
  final bool hidden;

  @override
  SingleChildRenderObjectElement createElement() => _ReserveElement(this);

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderReserve(hidden);

  @override
  void updateRenderObject(BuildContext context, _RenderReserve renderObject) {
    renderObject.hidden = hidden;
  }
}

class _ReserveElement extends SingleChildRenderObjectElement {
  _ReserveElement(_Reserve super.widget);

  @override
  void debugVisitOnstageChildren(ElementVisitor visitor) {
    if (!(widget as _Reserve).hidden) super.debugVisitOnstageChildren(visitor);
  }
}

class _RenderReserve extends RenderProxyBox {
  _RenderReserve(this._hidden);

  bool _hidden;
  set hidden(bool value) {
    if (value == _hidden) return;
    _hidden = value;
    markNeedsPaint();
    markNeedsSemanticsUpdate();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (!_hidden) super.paint(context, offset);
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) =>
      !_hidden && super.hitTest(result, position: position);

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    if (!_hidden) super.visitChildrenForSemantics(visitor);
  }
}

/// The reveal's loading state; a skeleton below it sweeps only while true.
class _GlyphActive extends InheritedWidget {
  const _GlyphActive({required this.active, required super.child});
  final bool active;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_GlyphActive>()?.active ??
      true;

  @override
  bool updateShouldNotify(_GlyphActive oldWidget) => active != oldWidget.active;
}

/// One shared loop for every sweeping skeleton, so bands move in step. A
/// periodic timer advances the phase once per [Motion.tick]; each step
/// repaints the sweeping skeletons, so a sweep asks for 30 frames a second
/// rather than one per vsync, and an idle app schedules none. While frames are
/// disabled (app hidden) the timer stops and resumes on the next frame.
abstract final class _GlyphClock {
  static const _frame = Motion.tick;
  static final phase = ValueNotifier<double>(0);
  static Timer? _timer;
  static int _users = 0;
  static int _step = 0;
  static bool _awaitingFrame = false;
  static final Listenable repaint = Listenable.merge([
    phase,
    PaintingBinding.instance.systemFonts,
  ]);

  static void acquire() {
    if (_users++ > 0) return;
    _step = 0;
    phase.value = 0;
    _start();
  }

  static void release() {
    if (_users == 0 || --_users > 0) return;
    _timer?.cancel();
    _timer = null;
  }

  static void _start() => _timer ??= Timer.periodic(_frame, _tick);

  static void _tick(Timer timer) {
    if (!SchedulerBinding.instance.framesEnabled) {
      timer.cancel();
      _timer = null;
      if (_awaitingFrame) return;
      _awaitingFrame = true;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _awaitingFrame = false;
        if (_users > 0) _start();
      });
      return;
    }
    _step++;
    debugSteps++;
    final cycle = Motion.ticksIn(Motion.glyphSweep);
    phase.value = (_step % cycle) / cycle;
  }

  static int debugSteps = 0;
}

/// Glyph sprites rendered once per pixel ratio in white, tinted per cell.
class _GlyphAtlas {
  _GlyphAtlas._(this.image, this.cell, this.spriteWidth, this.spriteHeight);
  final ui.Image image;

  /// Logical cell pitch; sprites are exactly one cell.
  final Size cell;
  final int spriteWidth;
  final int spriteHeight;

  static final _cache = <double, _GlyphAtlas>{};
  static bool _listening = false;
  static final atlasPaint = Paint()..filterQuality = FilterQuality.low;

  static _GlyphAtlas of(double dpr) {
    if (!_listening) {
      _listening = true;
      PaintingBinding.instance.systemFonts.addListener(_clear);
    }
    return _cache[dpr] ??= _build(dpr);
  }

  // A late-loading bundled font re-renders the sprites in the real face.
  static void _clear() {
    for (final atlas in _cache.values) {
      atlas.image.dispose();
    }
    _cache.clear();
  }

  static _GlyphAtlas _build(double dpr) {
    final style = WorkoutType.mono(
      size: _glyphSize,
      color: const Color(0xFFFFFFFF),
    ).copyWith(height: 1);
    final painters = [
      for (var i = 0; i < _ramp.length; i++)
        TextPainter(
          text: TextSpan(text: _ramp[i], style: style),
          textDirection: TextDirection.ltr,
          textScaler: TextScaler.noScaling,
        )..layout(),
    ];
    final advance = painters.fold<double>(0, (m, p) => math.max(m, p.width));
    final w = math.max(1, (math.max(advance, _glyphSize * .5) * dpr).ceil());
    final h = math.max(1, (_glyphSize * _glyphLine * dpr).ceil());
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(dpr);
    for (var i = 0; i < painters.length; i++) {
      final p = painters[i];
      p.paint(
        canvas,
        Offset(
          (i * w + (w - p.width * dpr) / 2) / dpr,
          (h / dpr - p.height) / 2,
        ),
      );
      p.dispose();
    }
    final picture = recorder.endRecording();
    final image = picture.toImageSync(w * painters.length, h);
    picture.dispose();
    return _GlyphAtlas._(image, Size(w / dpr, h / dpr), w, h);
  }
}

/// Cached cell layout and draw buffers. Rebuilt only when the size, pixel
/// ratio, atlas or shape changes; each frame rewrites sprite rects and
/// colours in place.
class _GlyphField {
  Size? _size;
  _GlyphAtlas? _atlas;
  Object? _shape;
  int count = 0;
  Float32List transforms = Float32List(0);
  Float32List rects = Float32List(0);
  Int32List colors = Int32List(0);
  Uint8List base = Uint8List(0);
  Float32List weight = Float32List(0);

  /// Per-cell edge feather (0 at a rectangle edge, 1 inside), fixed at layout.
  Float32List edge = Float32List(0);

  /// Band position (x / width) for skeletons, wave distance for dissolves.
  Float32List position = Float32List(0);

  void invalidate() => _atlas = null;

  bool needs(Size size, _GlyphAtlas atlas, [Object? shape]) {
    if (size == _size && identical(atlas, _atlas) && shape == _shape) {
      return false;
    }
    _size = size;
    _atlas = atlas;
    _shape = shape;
    return true;
  }

  void fill(
    _GlyphAtlas atlas,
    List<double> xs,
    List<double> ys,
    List<int> glyphs,
    List<double> weights,
    List<double> positions,
    List<double> scales,
    List<double> edges,
  ) {
    count = xs.length;
    transforms = Float32List(count * 4);
    rects = Float32List(count * 4);
    colors = Int32List(count);
    base = Uint8List.fromList(glyphs);
    weight = Float32List.fromList(weights);
    position = Float32List.fromList(positions);
    edge = Float32List.fromList(edges);
    final unit = atlas.cell.width / atlas.spriteWidth;
    for (var i = 0; i < count; i++) {
      transforms[i * 4] = unit * scales[i];
      transforms[i * 4 + 1] = 0;
      transforms[i * 4 + 2] = xs[i];
      transforms[i * 4 + 3] = ys[i];
    }
  }

  void setCell(int i, int glyph, double alpha, Color from, Color to, double s) {
    final r = i * 4;
    rects[r] = (glyph * _atlasWidth).toDouble();
    rects[r + 1] = 0;
    rects[r + 2] = ((glyph + 1) * _atlasWidth).toDouble();
    rects[r + 3] = _atlasHeight.toDouble();
    final a = (alpha * (from.a + (to.a - from.a) * s) * 255).round().clamp(
      0,
      255,
    );
    final r8 = ((from.r + (to.r - from.r) * s) * 255).round().clamp(0, 255);
    final g8 = ((from.g + (to.g - from.g) * s) * 255).round().clamp(0, 255);
    final b8 = ((from.b + (to.b - from.b) * s) * 255).round().clamp(0, 255);
    colors[i] = (a << 24) | (r8 << 16) | (g8 << 8) | b8;
  }

  // Sprite size of the atlas in use for the current frame.
  int _atlasWidth = 1;
  int _atlasHeight = 1;

  void draw(Canvas canvas, Size size, _GlyphAtlas atlas) {
    if (count == 0) return;
    canvas.drawRawAtlas(
      atlas.image,
      transforms,
      rects,
      colors,
      BlendMode.modulate,
      Offset.zero & size,
      _GlyphAtlas.atlasPaint,
    );
  }

  void useAtlas(_GlyphAtlas atlas) {
    _atlasWidth = atlas.spriteWidth;
    _atlasHeight = atlas.spriteHeight;
  }
}

/// Alpha factor for a glyph centred [inset] dp inside the edge of a [side] dp
/// span: a smoothstep from 0 at the edge to 1 at the feather width.
double _edgeFade(double inset, double side) {
  final f = math.min(_feather, side * _featherShare);
  if (f <= 0) return 1;
  final t = (inset / f).clamp(0.0, 1.0);
  return t * t * (3 - 2 * t);
}

/// [_edgeFade] on both axes of [r] for a glyph cell centred at ([x], [y]).
double _rectFade(Rect r, double x, double y) =>
    _edgeFade(math.min(x - r.left, r.right - x), r.width) *
    _edgeFade(math.min(y - r.top, r.bottom - y), r.height);

int _hash(int x, int y) {
  var h = (x * 73856093) ^ (y * 19349663);
  h = (h ^ (h >> 13)) * 1274126177;
  return (h ^ (h >> 16)) & 0x7fffffff;
}

class _SkeletonPainter extends CustomPainter {
  _SkeletonPainter({
    required this.shape,
    required this.blocks,
    required this.field,
    required this.running,
    required this.ink,
    required this.highlight,
    required this.dpr,
  }) : super(
         repaint: running
             ? _GlyphClock.repaint
             : PaintingBinding.instance.systemFonts,
       );

  final _Shape shape;
  final List<GlyphBlock> blocks;
  final _GlyphField field;
  final bool running;
  final Color ink;
  final Color highlight;
  final double dpr;

  void _layout(Size size, _GlyphAtlas atlas) {
    final cw = atlas.cell.width, ch = atlas.cell.height;
    final xs = <double>[], ys = <double>[], weights = <double>[];
    final glyphs = <int>[], positions = <double>[], scales = <double>[];
    final edges = <double>[];
    // The band leans slightly, so it reads as a sweep rather than a column.
    final span = size.width + _bandLean * size.height;

    void dither(Rect r, int seed, {bool centre = false}) {
      if (r.width <= 0 || r.height <= 0) return;
      // A block thinner than a cell (a 10 dp line, or 12 dp at a fractional
      // pixel ratio) still gets one row: its glyphs shrink to fit inside it.
      final scale = math.min(1.0, math.min(r.height / ch, r.width / cw));
      final pw = cw * scale, ph = ch * scale;
      final cols = (r.width / pw + 1e-6).floor();
      final rows = (r.height / ph + 1e-6).floor();
      if (cols <= 0 || rows <= 0) return;
      final x0 = r.left + (centre ? (r.width - cols * pw) / 2 : 0);
      final y0 = r.top + (r.height - rows * ph) / 2;
      for (var row = 0; row < rows; row++) {
        for (var col = 0; col < cols; col++) {
          final h = _hash(col, row + seed * 97);
          final glyph = h % 7 == 0
              ? 0
              : h % 3 == 0
              ? 2
              : 1;
          final x = x0 + col * pw, y = y0 + row * ph;
          xs.add(x);
          ys.add(y);
          glyphs.add(glyph);
          weights.add(glyph == 2 ? .36 : .28);
          scales.add(scale);
          positions.add(span <= 0 ? 0 : (x + cw / 2 + _bandLean * y) / span);
          edges.add(_rectFade(r, x + pw / 2, y + ph / 2));
        }
      }
    }

    switch (shape) {
      case _Shape.box:
        dither(Offset.zero & size, 0, centre: true);
      case _Shape.blocks:
        var y = 0.0;
        for (var i = 0; i < blocks.length; i++) {
          final b = blocks[i];
          y += b.gap;
          final w = math.min(
            size.width,
            b.width ?? size.width * b.widthFactor.clamp(0.0, 1.0),
          );
          final x = (size.width - w) * (b.align.clamp(-1.0, 1.0) + 1) / 2;
          final rect = Rect.fromLTWH(x, y, w, b.height);
          dither(rect.intersect(Offset.zero & size), i);
          y += b.height;
        }
    }
    field.fill(atlas, xs, ys, glyphs, weights, positions, scales, edges);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final atlas = _GlyphAtlas.of(dpr);
    if (field.needs(size, atlas, shape)) _layout(size, atlas);
    field.useAtlas(atlas);
    final phase = running ? _GlyphClock.phase.value : -1.0;
    final centre = -_bandHalf + phase * (1 + 2 * _bandHalf);
    for (var i = 0; i < field.count; i++) {
      var s = 0.0;
      if (phase >= 0) {
        final d = (field.position[i] - centre).abs() / _bandHalf;
        if (d < 1) {
          s = 1 - d;
          s = s * s * (3 - 2 * s);
        }
      }
      final g = field.base[i];
      final glyph = g >= _bandTop ? g : g + ((_bandTop - g) * s).round();
      final w = field.weight[i];
      final alpha = (w + (.85 - w) * s) * field.edge[i];
      field.setCell(i, glyph, alpha, ink, highlight, s);
    }
    field.draw(canvas, size, atlas);
  }

  @override
  bool shouldRepaint(_SkeletonPainter old) =>
      old.running != running ||
      old.ink != ink ||
      old.highlight != highlight ||
      old.dpr != dpr ||
      old.shape != shape ||
      !listEquals(old.blocks, blocks);
}

/// The glyph cells a dissolve moves over, each with its ring: how many cells
/// the front travels before it reaches that cell (its row for a sweep, its
/// distance from the centre in cell heights for a wave).
class _RevealGrid {
  _RevealGrid(this.size, this.cell, this.shape)
    : cols = (size.width / cell.width + 1e-6).floor(),
      rows = (size.height / cell.height + 1e-6).floor() {
    x0 = (size.width - cols * cell.width) / 2;
    y0 = (size.height - rows * cell.height) / 2;
    rings = Int32List(cols * rows);
    final centre = size.center(Offset.zero);
    var top = 0;
    for (var r = 0; r < rows; r++) {
      for (var c = 0; c < cols; c++) {
        final ring = shape == GlyphRevealShape.sweep
            ? r
            : ((Offset(
                                x0 + (c + .5) * cell.width,
                                y0 + (r + .5) * cell.height,
                              ) -
                              centre)
                          .distance /
                      cell.height)
                  .floor();
        rings[r * cols + c] = ring;
        if (ring > top) top = ring;
      }
    }
    reach = top + 1;
    band = shape == GlyphRevealShape.sweep
        ? _sweepBand
        : (reach * _waveBandShare).round().clamp(2, _waveBandMax);
  }

  final Size size;
  final Size cell;
  final GlyphRevealShape shape;
  final int cols;
  final int rows;
  late final double x0;
  late final double y0;
  late final Int32List rings;

  /// Rings in the grid.
  late final int reach;

  /// Rings behind the front whose cells still flare.
  late final int band;

  /// How far the front travels: past the last ring until its flare is gone.
  int get span => reach + band;

  bool get empty => cols == 0 || rows == 0;

  /// [Motion.tick]s of a dissolve: two rings or rows per tick, so a small
  /// card is done sooner than a whole screen, up to the shape's [longest].
  int get steps => ((span + 1) ~/ 2).clamp(2, longest(shape));

  /// The most [Motion.tick]s a dissolve of [shape] takes.
  static int longest(GlyphRevealShape shape) => Motion.ticksIn(
    shape == GlyphRevealShape.sweep ? Motion.revealSweep : Motion.reveal,
  );

  /// The front at [progress] (0 to 1): the rings before it are uncovered.
  /// It lies on a ring boundary.
  double front(double progress) {
    final eased = shape == GlyphRevealShape.wave
        ? Motion.revealCurve.transform(progress.clamp(0.0, 1.0))
        : progress.clamp(0.0, 1.0);
    final f = eased * span;
    return shape == GlyphRevealShape.wave
        ? f.roundToDouble()
        : (f - 1e-9).ceilToDouble().clamp(0, span.toDouble());
  }

  /// The left edge of column [c]; the outer columns reach the box's edges.
  double colEdge(int c) => c <= 0
      ? 0
      : c >= cols
      ? size.width
      : x0 + c * cell.width;

  /// The top edge of row [r]; the outer rows reach the box's edges.
  double rowEdge(int r) => r <= 0
      ? 0
      : r >= rows
      ? size.height
      : y0 + r * cell.height;
}

const _sweepBand = 2;
const _waveBandShare = .3;
const _waveBandMax = 8;

/// The last grid asked for, reused while the size, cell and shape hold.
class _RevealGridCache {
  _RevealGrid? _last;

  _RevealGrid of(Size size, Size cell, GlyphRevealShape shape) {
    final last = _last;
    if (last != null &&
        last.size == size &&
        last.cell == cell &&
        last.shape == shape) {
      return last;
    }
    return _last = _RevealGrid(size, cell, shape);
  }
}

/// Keeps the cover and skeleton outside the cells the front has cleared, in
/// whole cells (one rectangle per cell row). Public so tests can read the
/// front.
class GlyphRevealClipper extends CustomClipper<Path> {
  GlyphRevealClipper._({
    required this.progress,
    required this.shape,
    required this.dpr,
    required _RevealGridCache grid,
  }) : _grid = grid;

  /// The dissolve's progress, 0 to 1, one value per tick.
  final double progress;
  final GlyphRevealShape shape;
  final double dpr;
  final _RevealGridCache _grid;

  /// Where the front is in a box of [size], in rows for a sweep and in
  /// rings of one cell height for a wave.
  double frontAt(Size size) =>
      _grid.of(size, GlyphReveal.cellSize(dpr), shape).front(progress);

  @override
  Path getClip(Size size) => _cleared(
    size,
    Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size),
  );

  /// [path] with the cells the front has cleared in a box of [size] added.
  Path _cleared(Size size, Path path) {
    final grid = _grid.of(size, GlyphReveal.cellSize(dpr), shape);
    final f = grid.front(progress);
    if (f <= 0) return path;
    if (grid.empty) {
      if (f >= 1) path.addRect(Offset.zero & size);
      return path;
    }
    if (shape == GlyphRevealShape.sweep) {
      final cleared = math.min(f.toInt(), grid.rows);
      path.addRect(Rect.fromLTRB(0, 0, size.width, grid.rowEdge(cleared)));
      return path;
    }
    for (var r = 0; r < grid.rows; r++) {
      var first = -1, last = -1;
      for (var c = 0; c < grid.cols; c++) {
        if (grid.rings[r * grid.cols + c] < f) {
          if (first < 0) first = c;
          last = c;
        }
      }
      if (first < 0) continue;
      path.addRect(
        Rect.fromLTRB(
          grid.colEdge(first),
          grid.rowEdge(r),
          grid.colEdge(last + 1),
          grid.rowEdge(r + 1),
        ),
      );
    }
    return path;
  }

  @override
  bool shouldReclip(GlyphRevealClipper oldClipper) =>
      oldClipper.progress != progress ||
      oldClipper.shape != shape ||
      oldClipper.dpr != dpr;
}

/// The front: the cells it has just cleared flare through the ramp, newest
/// brightest, and thin out in a hashed order as they age.
class _DissolvePainter extends CustomPainter {
  _DissolvePainter({
    required this.progress,
    required this.shape,
    required this.field,
    required this.grid,
    required this.highlight,
    required this.dpr,
  }) : super(repaint: PaintingBinding.instance.systemFonts);

  final double progress;
  final GlyphRevealShape shape;
  final _GlyphField field;
  final _RevealGridCache grid;
  final Color highlight;
  final double dpr;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final atlas = _GlyphAtlas.of(dpr);
    final cells = grid.of(size, atlas.cell, shape);
    if (cells.empty) return;
    if (field.needs(size, atlas, cells)) {
      final cw = atlas.cell.width, ch = atlas.cell.height;
      final xs = <double>[], ys = <double>[], edges = <double>[];
      final bounds = Offset.zero & size;
      for (var r = 0; r < cells.rows; r++) {
        for (var c = 0; c < cells.cols; c++) {
          final x = cells.x0 + c * cw, y = cells.y0 + r * ch;
          xs.add(x);
          ys.add(y);
          edges.add(_rectFade(bounds, x + cw / 2, y + ch / 2));
        }
      }
      final count = xs.length;
      field.fill(
        atlas,
        xs,
        ys,
        List.filled(count, 0),
        List.filled(count, 0),
        [for (final ring in cells.rings) ring.toDouble()],
        List.filled(count, 1),
        edges,
      );
    }
    field.useAtlas(atlas);
    final f = cells.front(progress);
    final band = cells.band;
    for (var i = 0; i < field.count; i++) {
      final age = f - 1 - field.position[i];
      if (age < 0 || age >= band) {
        field.setCell(i, 0, 0, highlight, highlight, 0);
        continue;
      }
      if (_hash(i % cells.cols, i ~/ cells.cols) % band < age.floor()) {
        field.setCell(i, 0, 0, highlight, highlight, 0);
        continue;
      }
      final e = 1 - age / band;
      final glyph = (e * _rampTop).round().clamp(1, _rampTop);
      field.setCell(i, glyph, e * .9 * field.edge[i], highlight, highlight, 0);
    }
    field.draw(canvas, size, atlas);
  }

  @override
  bool shouldRepaint(_DissolvePainter old) =>
      old.progress != progress ||
      old.shape != shape ||
      old.highlight != highlight ||
      old.dpr != dpr;
}
