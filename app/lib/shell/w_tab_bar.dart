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
/// destination's selected state, circle, icon and label); the rest of the
/// bar is kept.
class WTabBar extends StatefulWidget {
  const WTabBar({super.key, required this.currentIndex, required this.onTab});

  final int currentIndex;
  final ValueChanged<int> onTab;

  @override
  State<WTabBar> createState() => _WTabBarState();
}

class _WTabBarState extends State<WTabBar> {
  late final _selected = ValueNotifier<int>(widget.currentIndex);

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
  }

  @override
  void dispose() {
    for (final selected in _isSelected.values) {
      selected.dispose();
    }
    _selected.dispose();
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
    final bottom = MediaQuery.viewPaddingOf(context).bottom;
    final inputs = (
      t,
      [for (final d in destinations) d.label].join('\u0000'),
      height,
      bottom,
      widget.onTab,
    );
    final held = _bar;
    if (held != null && held.$1 == inputs) return held.$2;
    final bar = Container(
      decoration: BoxDecoration(
        color: t.bg,
        border: Border(top: BorderSide(color: t.line)),
      ),
      padding: EdgeInsets.only(top: 4, bottom: 9 + bottom),
      child: Row(
        children: [
          for (final destination in destinations)
            Expanded(
              child: ValueListenableBuilder<bool>(
                valueListenable: _isSelected[destination.index]!,
                builder: (context, selected, child) =>
                    Semantics(button: true, selected: selected, child: child),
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
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          ValueListenableBuilder<bool>(
                            valueListenable: _isSelected[destination.index]!,
                            builder: (context, selected, _) => Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: selected
                                    ? t.surface2
                                    : Colors.transparent,
                              ),
                              alignment: Alignment.center,
                              child: AlkionIcon(
                                destination.glyph,
                                color: selected ? t.text : t.dim,
                              ),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 2),
                            child: ValueListenableBuilder<bool>(
                              valueListenable: _isSelected[destination.index]!,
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
    );
    _bar = (inputs, bar);
    return bar;
  }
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
