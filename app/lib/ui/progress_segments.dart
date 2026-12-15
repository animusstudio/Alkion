import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable, listEquals;
import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import '../theme/typography.dart';
import '../widgets/text_motion.dart';

/// One choice of [ProgressSegments].
typedef ProgressSegmentOption = ({
  Key key,
  String label,
  bool selected,
  VoidCallback onTap,
});

/// Equal-width single-choice segments, styled as Progress's metric tabs:
/// neutral colours, the selected one raised, 48 dp targets. The raised
/// surface is one marker painted behind the labels at [position] (a
/// fractional option index while it travels), so it can move from one option
/// to the next without rebuilding anything; without a [position] it sits on
/// the selected option.
///
/// All options sit on one row while the longest word of every label fits a
/// cell at the label's smallest fit size; otherwise they wrap into two rows
/// of equal cells (and one column when even half a row is too narrow), so a
/// label is never cut mid-word at large text.
///
/// A new selection alone rebuilds only what shows it (the two segments'
/// selected state and label colour); the layout is kept.
class ProgressSegments extends StatefulWidget {
  const ProgressSegments({
    super.key,
    required this.label,
    required this.options,
    this.position,
  });

  /// The group's spoken name.
  final String label;
  final List<ProgressSegmentOption> options;

  /// Where the marker is, in options from the first.
  final ValueListenable<double>? position;

  static const double _gap = 8;
  static const double _padding = 8;
  static const double _minScale = .8;

  static TextStyle _style(Color color) =>
      WorkoutType.body(size: 14, weight: FontWeight.w500, color: color);

  @override
  State<ProgressSegments> createState() => _ProgressSegmentsState();
}

class _ProgressSegmentsState extends State<ProgressSegments> {
  late List<ValueNotifier<bool>> _selected = _notifiers();

  /// Where the marker sits when the parent gives no [position].
  late final _resting = ValueNotifier<double>(_selectedIndex());

  /// The group and its segments, so the marker finds their boxes when it
  /// paints.
  final _groupKey = GlobalKey();
  late List<GlobalKey> _cellKeys = _keys();

  List<GlobalKey> _keys() => [for (final _ in widget.options) GlobalKey()];

  double _selectedIndex() =>
      math.max(0, widget.options.indexWhere((o) => o.selected)).toDouble();

  /// The segments last built and the inputs they were built from.
  (Object?, Widget)? _built;

  List<ValueNotifier<bool>> _notifiers() => [
    for (final option in widget.options) ValueNotifier(option.selected),
  ];

  @override
  void didUpdateWidget(ProgressSegments oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.options.length != _selected.length) {
      _dispose();
      _selected = _notifiers();
      _cellKeys = _keys();
      _built = null;
      _resting.value = _selectedIndex();
      return;
    }
    for (var i = 0; i < _selected.length; i++) {
      _selected[i].value = widget.options[i].selected;
    }
    _resting.value = _selectedIndex();
  }

  void _dispose() {
    for (final selected in _selected) {
      selected.dispose();
    }
  }

  @override
  void dispose() {
    _dispose();
    _resting.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final options = widget.options;
    final t = context.tokens;
    final scaler = MediaQuery.textScalerOf(context);
    final base = DefaultTextStyle.of(
      context,
    ).style.merge(ProgressSegments._style(t.text));
    final textDirection = Directionality.of(context);
    var widest = 0.0;
    for (final option in options) {
      for (final word in option.label.split(RegExp(r'\s+'))) {
        if (word.isEmpty) continue;
        final painter = TextPainter(
          text: TextSpan(text: word, style: base),
          textDirection: textDirection,
          textScaler: scaler,
          maxLines: 1,
        )..layout();
        widest = math.max(widest, painter.width * ProgressSegments._minScale);
        painter.dispose();
      }
    }
    final inputs = (
      t,
      widget.label,
      widest,
      [for (final o in options) '${o.key}\u0000${o.label}'].join('\u0001'),
      widget.position ?? _resting,
    );
    final held = _built;
    if (held != null && held.$1 == inputs) return held.$2;
    final built = Semantics(
      container: true,
      label: widget.label,
      child: LayoutBuilder(
        builder: (context, box) {
          const gap = ProgressSegments._gap;
          bool fits(int perRow) {
            final cell = (box.maxWidth - gap * (perRow - 1)) / perRow;
            return widest <= cell - 2 * ProgressSegments._padding;
          }

          var perRow = options.length;
          if (!fits(perRow)) {
            perRow = fits((options.length / 2).ceil())
                ? (options.length / 2).ceil()
                : 1;
          }
          final rows = <Widget>[];
          for (var from = 0; from < options.length; from += perRow) {
            final to = math.min(from + perRow, options.length);
            if (rows.isNotEmpty) rows.add(const SizedBox(height: gap));
            rows.add(
              // Equal heights when one label wraps to two lines.
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = from; i < from + perRow; i++) ...[
                      if (i > from) const SizedBox(width: gap),
                      Expanded(
                        child: i < to
                            ? _Segment(
                                key: _cellKeys[i],
                                option: options[i],
                                selected: _selected[i],
                                // The current option's action, read at tap
                                // time: the segment outlives one build.
                                onTap: () => widget.options[i].onTap(),
                              )
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ],
                ),
              ),
            );
          }
          return Stack(
            key: _groupKey,
            children: [
              Positioned.fill(
                child: CustomPaint(
                  painter: _SegmentsPainter(
                    position: inputs.$5,
                    group: _groupKey,
                    cells: _cellKeys,
                    tokens: t,
                  ),
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: rows,
              ),
            ],
          );
        },
      ),
    );
    _built = (inputs, built);
    return built;
  }
}

/// Every segment's surface, and the marker over them at the position it
/// shows, painted under the labels. The segments' boxes are read when it
/// paints, so a layout that wraps the options into rows is followed.
class _SegmentsPainter extends CustomPainter {
  _SegmentsPainter({
    required this.position,
    required this.group,
    required this.cells,
    required this.tokens,
  }) : super(repaint: position);

  final ValueListenable<double> position;
  final GlobalKey group;
  final List<GlobalKey> cells;
  final WorkoutTokens tokens;

  @override
  void paint(Canvas canvas, Size size) {
    final root = group.currentContext?.findRenderObject();
    if (root is! RenderBox || !root.attached) return;
    final rects = <Rect>[];
    for (final key in cells) {
      final box = key.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.hasSize || !box.attached) return;
      rects.add(box.localToGlobal(Offset.zero, ancestor: root) & box.size);
    }
    if (rects.isEmpty) return;
    void surface(Rect rect, Color fill, Color line) {
      final shape = RRect.fromRectAndRadius(
        rect,
        const Radius.circular(AppRadius.control),
      );
      canvas.drawRRect(shape, Paint()..color = fill);
      canvas.drawRRect(
        shape.deflate(.5),
        Paint()
          ..style = PaintingStyle.stroke
          ..color = line,
      );
    }

    for (final rect in rects) {
      surface(rect, tokens.sunken, tokens.line);
    }
    final at = position.value.clamp(0.0, rects.length - 1.0);
    final from = at.floor();
    final to = math.min(from + 1, rects.length - 1);
    surface(
      Rect.lerp(rects[from], rects[to], at - from)!,
      tokens.surface2,
      tokens.lineStrong,
    );
  }

  @override
  bool shouldRepaint(_SegmentsPainter old) =>
      old.position != position ||
      old.group != group ||
      !listEquals(old.cells, cells) ||
      old.tokens != tokens;
}

class _Segment extends StatelessWidget {
  const _Segment({
    super.key,
    required this.option,
    required this.selected,
    required this.onTap,
  });
  final ProgressSegmentOption option;
  final ValueListenable<bool> selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return ValueListenableBuilder<bool>(
      valueListenable: selected,
      builder: (context, selected, child) => GlitchTap(
        enabled: !selected,
        child: Semantics(
          selected: selected,
          button: true,
          child: Material(
            key: option.key,
            color: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadius.control),
            ),
            clipBehavior: Clip.antiAlias,
            child: child,
          ),
        ),
      ),
      child: InkWell(
        onTap: onTap,
        focusColor: t.focus.withValues(alpha: .16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.all(ProgressSegments._padding),
            child: Center(
              child: ValueListenableBuilder<bool>(
                valueListenable: selected,
                builder: (context, selected, _) => GlitchLabel(
                  option.label,
                  fit: true,
                  maxLines: 2,
                  minScale: ProgressSegments._minScale,
                  textAlign: TextAlign.center,
                  style: ProgressSegments._style(selected ? t.text : t.dim),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
