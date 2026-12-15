import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import '../theme/alkion_icon.dart';
import '../theme/typography.dart';
import '../widgets/fit_label.dart';
import '../theme/tokens.dart';

/// Five equal destinations, in the accepted visual order. The emitted indices
/// retain the shell's existing home and editor identities: Today=0,
/// Progress=1, History=2, Plan=3, Profile=4.
///
/// A new [currentIndex] alone rebuilds only what shows the selection (each
/// destination's icon and label colour); the rest of the bar is kept. The
/// marker behind the selected icon is painted at [position], in slots from
/// the left, so it can travel from one destination to the next without
/// rebuilding anything; without a [position] it sits on [currentIndex].
class WTabBar extends StatefulWidget {
  const WTabBar({
    super.key,
    required this.currentIndex,
    required this.onTab,
    this.position,
  });

  final int currentIndex;
  final ValueChanged<int> onTab;
  final ValueListenable<double>? position;

  /// The shell's destinations, left to right.
  static const order = [1, 2, 0, 3, 4];

  /// Where the destination [index] sits, counted from the left.
  static int slotOf(int index) => order.indexOf(index);

  @override
  State<WTabBar> createState() => _WTabBarState();
}

class _WTabBarState extends State<WTabBar> {
  late final _selected = ValueNotifier<int>(widget.currentIndex);

  /// Where the marker sits when the parent gives no [position].
  late final _resting = ValueNotifier<double>(
    WTabBar.slotOf(widget.currentIndex).toDouble(),
  );

  /// Per destination index: whether it is the selected one, notifying only
  /// when that changes.
  late final _isSelected = {
    for (var i = 0; i < 5; i++) i: _IndexSelected(_selected, i),
  };

  /// The bar last built and the inputs it was built from.
  (Object?, Widget)? _bar;

  @override
  void didUpdateWidget(WTabBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    _selected.value = widget.currentIndex;
    _resting.value = WTabBar.slotOf(widget.currentIndex).toDouble();
  }

  @override
  void dispose() {
    for (final selected in _isSelected.values) {
      selected.dispose();
    }
    _selected.dispose();
    _resting.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final currentIndex = widget.currentIndex;
    final t = context.tokens;
    final l = AppLocalizations.of(context);
    final destinations = [
      (index: 1, glyph: AlkionGlyph.progress, label: l.navProgress),
      (index: 2, glyph: AlkionGlyph.history, label: l.navHistory),
      (index: 0, glyph: AlkionGlyph.home, label: l.navToday),
      (index: 3, glyph: AlkionGlyph.plan, label: l.navPlan),
      (index: 4, glyph: AlkionGlyph.profile, label: l.profileTitle),
    ];
    assert(
      [for (final d in destinations) d.index].join() == WTabBar.order.join(),
    );
    final textDirection = Directionality.of(context);
    final textScaler = MediaQuery.textScalerOf(context);
    var labelHeight = 0.0;
    for (final destination in destinations) {
      final painter = TextPainter(
        text: TextSpan(
          text: destination.label,
          style: WorkoutType.body(
            size: 12,
            weight: currentIndex == destination.index
                ? FontWeight.w500
                : FontWeight.w400,
          ),
        ),
        textDirection: textDirection,
        textScaler: textScaler,
        maxLines: 1,
      )..layout();
      labelHeight = math.max(labelHeight, painter.height);
      painter.dispose();
    }
    // Use the bundled face's actual rounded metrics. A font-size multiplier
    // misses fractional line rounding at large text; keep 4dp breathing room
    // above and below the 40dp icon and 4dp label gap.
    final height = math.max(68.0, labelHeight.ceilToDouble() + 52);
    // The icon's circle sits at the same height in every destination: the
    // icon, its gap and one line of label, centred in the destination.
    final markerTop = (height - _markerSize - 4 - labelHeight) / 2;
    final bottom = MediaQuery.viewPaddingOf(context).bottom;
    final position = widget.position ?? _resting;
    final inputs = (
      t,
      [for (final d in destinations) d.label].join('\u0000'),
      height,
      bottom,
      widget.onTab,
      position,
      textDirection,
      markerTop,
    );
    final held = _bar;
    if (held != null && held.$1 == inputs) return held.$2;
    final bar = Container(
      decoration: BoxDecoration(
        color: t.bg,
        border: Border(top: BorderSide(color: t.line)),
      ),
      padding: EdgeInsets.only(top: 4, bottom: 9 + bottom),
      child: Stack(
        children: [
          Positioned.fill(
            child: CustomPaint(
              painter: _MarkerPainter(
                position: position,
                color: t.surface2,
                top: markerTop,
                textDirection: textDirection,
              ),
            ),
          ),
          Row(
            children: [
              for (final destination in destinations)
                Expanded(
                  child: ValueListenableBuilder<bool>(
                    valueListenable: _isSelected[destination.index]!,
                    builder: (context, selected, child) => Semantics(
                      button: true,
                      selected: selected,
                      child: child,
                    ),
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        key: ValueKey('destination-${destination.index}'),
                        onTap: () => widget.onTab(destination.index),
                        focusColor: t.focus.withValues(alpha: .25),
                        borderRadius: BorderRadius.circular(AppRadius.control),
                        child: SizedBox(
                          height: height,
                          child: Column(
                            children: [
                              SizedBox(height: markerTop),
                              SizedBox(
                                width: _markerSize,
                                height: _markerSize,
                                child: Center(
                                  child: ValueListenableBuilder<bool>(
                                    valueListenable:
                                        _isSelected[destination.index]!,
                                    builder: (context, selected, _) =>
                                        AlkionIcon(
                                          destination.glyph,
                                          color: selected ? t.text : t.dim,
                                        ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 4),
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 2,
                                ),
                                child: ValueListenableBuilder<bool>(
                                  valueListenable:
                                      _isSelected[destination.index]!,
                                  builder: (context, selected, _) => FitLabel(
                                    destination.label,
                                    textAlign: TextAlign.center,
                                    style: WorkoutType.body(
                                      size: 12,
                                      weight: selected
                                          ? FontWeight.w500
                                          : FontWeight.w400,
                                      color: selected ? t.text : t.dim,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
    _bar = (inputs, bar);
    return bar;
  }
}

const _markerSize = 40.0;

/// The selected destination's circle, painted at the slot [position] (in
/// slots from the left, fractional while it travels) and repainted on its
/// own as [position] changes.
class _MarkerPainter extends CustomPainter {
  _MarkerPainter({
    required this.position,
    required this.color,
    required this.top,
    required this.textDirection,
  }) : super(repaint: position);

  final ValueListenable<double> position;
  final Color color;
  final double top;
  final TextDirection textDirection;

  @override
  void paint(Canvas canvas, Size size) {
    final slots = WTabBar.order.length;
    final slot = textDirection == TextDirection.rtl
        ? slots - 1 - position.value
        : position.value;
    final x = (slot + .5) * size.width / slots;
    canvas.drawCircle(
      Offset(x, top + _markerSize / 2),
      _markerSize / 2,
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_MarkerPainter old) =>
      old.position != position ||
      old.color != color ||
      old.top != top ||
      old.textDirection != textDirection;
}

/// Whether one index is the selected one: notifies only when that changes.
class _IndexSelected extends ChangeNotifier implements ValueListenable<bool> {
  _IndexSelected(this._selected, this._index)
    : _value = _selected.value == _index {
    _selected.addListener(_changed);
  }

  final ValueListenable<int> _selected;
  final int _index;
  bool _value;

  @override
  bool get value => _value;

  void _changed() {
    final value = _selected.value == _index;
    if (value == _value) return;
    _value = value;
    notifyListeners();
  }

  @override
  void dispose() {
    _selected.removeListener(_changed);
    super.dispose();
  }
}
