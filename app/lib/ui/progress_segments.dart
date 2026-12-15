import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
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
/// neutral colours, the selected one raised, 48 dp targets.
///
/// All options sit on one row while the longest word of every label fits a
/// cell at the label's smallest fit size; otherwise they wrap into two rows
/// of equal cells (and one column when even half a row is too narrow), so a
/// label is never cut mid-word at large text.
///
/// A new selection alone rebuilds only what shows it (the two segments'
/// fill, border, selected state and label colour); the layout is kept.
class ProgressSegments extends StatefulWidget {
  const ProgressSegments({
    super.key,
    required this.label,
    required this.options,
  });

  /// The group's spoken name.
  final String label;
  final List<ProgressSegmentOption> options;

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
      _built = null;
      return;
    }
    for (var i = 0; i < _selected.length; i++) {
      _selected[i].value = widget.options[i].selected;
    }
  }

  void _dispose() {
    for (final selected in _selected) {
      selected.dispose();
    }
  }

  @override
  void dispose() {
    _dispose();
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
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: rows,
          );
        },
      ),
    );
    _built = (inputs, built);
    return built;
  }
}

class _Segment extends StatelessWidget {
  const _Segment({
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
            color: selected ? t.surface2 : t.sunken,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadius.control),
              side: BorderSide(color: selected ? t.lineStrong : t.line),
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
