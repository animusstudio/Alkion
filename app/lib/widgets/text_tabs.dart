import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show OverflowBoxFit;

import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import '../theme/typography.dart';
import 'fit_label.dart';

/// One option of [TextTabs].
class TextTab<T> {
  const TextTab({
    required this.value,
    required this.label,
    this.key,
    this.semanticsLabel,
  });

  final T value;
  final String label;

  /// The option's key, for tests and stable identity.
  final Key? key;

  /// Spoken instead of [label] (for example "12 weeks" for "12").
  final String? semanticsLabel;
}

/// How [TextTabs] sets its labels.
enum TextTabStyle {
  /// Mono 13: numbers such as 4, 12, 26, 52.
  number,

  /// Uppercase 12, weight 500, tracked: words such as TOP SET.
  word,
}

/// Light text tabs for a secondary choice inside a page section (period,
/// metric). Page sections themselves keep the boxed segments.
///
/// An optional leading [caption] and trailing [trailing] text frame the
/// options. The selected option is in `text` with a 1 dp underline under its
/// label; the others are `dim`. Every option is at least 48 × 48 dp and uses
/// the theme's press state. The row bleeds [bleed] dp past both edges so the
/// first and last labels line up with the page while their targets stay
/// whole. Options that do not fit wrap onto another line; a label is never
/// split inside a word.
class TextTabs<T> extends StatelessWidget {
  const TextTabs({
    super.key,
    required this.options,
    required this.selected,
    required this.onSelected,
    this.style = TextTabStyle.number,
    this.caption,
    this.trailing,
    this.semanticsLabel,
  });

  final List<TextTab<T>> options;
  final T selected;

  /// Called with an option's value when a different option is chosen.
  final ValueChanged<T> onSelected;
  final TextTabStyle style;

  /// A leading caption such as "WEEKS" (shown uppercase).
  final String? caption;

  /// Trailing text, set at the end of the row (for example a date range).
  final String? trailing;

  /// The group's spoken name; defaults to [caption].
  final String? semanticsLabel;

  /// Horizontal space each side of a label inside its target, and how far the
  /// row reaches past each edge.
  static const double bleed = 10;

  /// Space between the caption's text and the first option's target.
  static const double captionGap = 6;

  static const double minTarget = 48;

  /// The label style for [style] in [color].
  static TextStyle labelStyle(TextTabStyle style, Color color) =>
      switch (style) {
        TextTabStyle.number => WorkoutType.mono(size: 13, color: color),
        TextTabStyle.word => captionStyle(color),
      };

  /// The caption style: uppercase 12, weight 500, tracked.
  static TextStyle captionStyle(Color color) => WorkoutType.body(
    size: 12,
    weight: FontWeight.w500,
    color: color,
    letterSpacing: .72,
  );

  String _label(String text) =>
      style == TextTabStyle.word ? text.toUpperCase() : text;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final caption = this.caption;
    final trailing = this.trailing;
    final tabs = <Widget>[
      if (caption != null)
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: minTarget),
          child: Padding(
            padding: const EdgeInsets.only(left: bleed, right: captionGap),
            child: Align(
              alignment: Alignment.centerLeft,
              widthFactor: 1,
              heightFactor: 1,
              // The group already carries the caption as its name.
              child: ExcludeSemantics(
                child: FitLabel(
                  caption.toUpperCase(),
                  maxLines: 2,
                  style: captionStyle(t.dim),
                ),
              ),
            ),
          ),
        ),
      for (final option in options)
        _TextTabOption<T>(
          key: option.key,
          option: option,
          text: _label(option.label),
          style: style,
          isSelected: option.value == selected,
          onTap: () {
            if (option.value != selected) onSelected(option.value);
          },
        ),
    ];
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: semanticsLabel ?? caption,
      child: LayoutBuilder(
        builder: (context, box) {
          final width = box.maxWidth + 2 * bleed;
          Widget row = Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: tabs,
          );
          if (trailing != null) {
            final trailingText = Padding(
              padding: const EdgeInsets.symmetric(horizontal: bleed),
              child: FitLabel(
                trailing,
                maxLines: 2,
                style: WorkoutType.mono(size: 12, color: t.dim),
              ),
            );
            final inline =
                _tabsWidth(context, t) + _trailingWidth(context, trailing) <=
                width;
            row = inline
                ? Row(children: [row, const Spacer(), trailingText])
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      row,
                      ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 24),
                        child: trailingText,
                      ),
                    ],
                  );
          }
          return OverflowBox(
            minWidth: width,
            maxWidth: width,
            fit: OverflowBoxFit.deferToChild,
            child: row,
          );
        },
      ),
    );
  }

  double _textWidth(BuildContext context, String text, TextStyle style) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  /// The caption and every option on one line at full size.
  double _tabsWidth(BuildContext context, WorkoutTokens t) {
    var sum = 0.0;
    final caption = this.caption;
    if (caption != null) {
      sum +=
          bleed +
          captionGap +
          _textWidth(context, caption.toUpperCase(), captionStyle(t.dim));
    }
    for (final option in options) {
      sum += math.max(
        minTarget,
        2 * bleed +
            _textWidth(context, _label(option.label), labelStyle(style, t.dim)),
      );
    }
    return sum;
  }

  double _trailingWidth(BuildContext context, String trailing) =>
      2 * bleed +
      _textWidth(context, trailing, WorkoutType.mono(size: 12)) +
      // Keep a little air between the last option and the trailing text.
      12;
}

class _TextTabOption<T> extends StatelessWidget {
  const _TextTabOption({
    super.key,
    required this.option,
    required this.text,
    required this.style,
    required this.isSelected,
    required this.onTap,
  });

  final TextTab<T> option;
  final String text;
  final TextTabStyle style;
  final bool isSelected;
  final VoidCallback onTap;

  /// Space between the label and its underline.
  static const double underlineGap = 4;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final label = FitLabel(
      text,
      maxLines: 2,
      textAlign: TextAlign.center,
      style: TextTabs.labelStyle(style, isSelected ? t.text : t.dim),
    );
    // The underline is drawn inside the label box, so every option keeps the
    // same height whether or not it is selected.
    final underlined = isSelected
        ? DecoratedBox(
            key: const Key('text-tabs-underline'),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: t.text)),
            ),
            child: Padding(
              padding: const EdgeInsets.only(bottom: underlineGap),
              child: label,
            ),
          )
        : Padding(
            padding: const EdgeInsets.only(bottom: underlineGap + 1),
            child: label,
          );
    return Semantics(
      container: true,
      button: true,
      selected: isSelected,
      inMutuallyExclusiveGroup: true,
      label: option.semanticsLabel,
      excludeSemantics: option.semanticsLabel != null,
      onTap: option.semanticsLabel != null ? onTap : null,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minWidth: TextTabs.minTarget,
            minHeight: TextTabs.minTarget,
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              TextTabs.bleed,
              6 + underlineGap + 1,
              TextTabs.bleed,
              6,
            ),
            child: Align(widthFactor: 1, heightFactor: 1, child: underlined),
          ),
        ),
      ),
    );
  }
}
