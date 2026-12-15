import 'dart:math' as math;

import 'package:flutter/material.dart';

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
/// the theme's press state, and every target lies inside the widget's bounds.
/// The leading edge carries text, not padding: a caption sits flush with it,
/// and without a caption the first option's label does (its target still
/// reaches 48 dp, inward). Trailing text ends flush with the trailing edge.
/// So a caller places the tabs in the page's content column, with no negative
/// margin, and the labels line up with the page. Options that do not fit
/// wrap onto another line; a label is never split inside a word.
class TextTabs<T> extends StatelessWidget {
  const TextTabs({
    super.key,
    required this.options,
    required this.selected,
    required this.onSelected,
    this.onReselected,
    this.style = TextTabStyle.number,
    this.caption,
    this.trailing,
    this.semanticsLabel,
  });

  final List<TextTab<T>> options;
  final T selected;

  /// Called with an option's value when a different option is chosen.
  final ValueChanged<T> onSelected;

  /// Called with the selected option's value when it is tapped again (for
  /// example to retry what it shows); null ignores that tap.
  final ValueChanged<T>? onReselected;
  final TextTabStyle style;

  /// A leading caption such as "WEEKS" (shown uppercase).
  final String? caption;

  /// Trailing text, set at the end of the row (for example a date range).
  final String? trailing;

  /// The group's spoken name; defaults to [caption].
  final String? semanticsLabel;

  /// Horizontal space each side of a label inside its target (none on the
  /// leading side of a first option without a caption).
  static const double bleed = 10;

  /// Space between the last option and inline trailing text.
  static const double trailingGap = 12;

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
            padding: const EdgeInsetsDirectional.only(end: captionGap),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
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
      for (final (i, option) in options.indexed)
        _TextTabOption<T>(
          key: option.key,
          option: option,
          text: _label(option.label),
          style: style,
          flushStart: i == 0 && caption == null,
          isSelected: option.value == selected,
          onTap: () {
            if (option.value != selected) {
              onSelected(option.value);
            } else {
              onReselected?.call(option.value);
            }
          },
        ),
    ];
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: semanticsLabel ?? caption,
      child: LayoutBuilder(
        builder: (context, box) {
          final width = box.maxWidth;
          final row = Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: tabs,
          );
          if (trailing == null) return row;
          final trailingText = FitLabel(
            trailing,
            maxLines: 2,
            style: WorkoutType.mono(size: 12, color: t.dim),
          );
          final inline =
              _tabsWidth(context, t) +
                  trailingGap +
                  _textWidth(context, trailing, WorkoutType.mono(size: 12)) <=
              width;
          if (inline) {
            return Row(
              children: [
                row,
                // Unbounded width (a horizontal scroller) has no end to push to.
                if (width.isFinite)
                  const Spacer()
                else
                  const SizedBox(width: trailingGap),
                trailingText,
              ],
            );
          }
          return Column(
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
          captionGap +
          _textWidth(context, caption.toUpperCase(), captionStyle(t.dim));
    }
    for (final (i, option) in options.indexed) {
      final padding = i == 0 && caption == null ? bleed : 2 * bleed;
      sum += math.max(
        minTarget,
        padding +
            _textWidth(context, _label(option.label), labelStyle(style, t.dim)),
      );
    }
    return sum;
  }
}

class _TextTabOption<T> extends StatelessWidget {
  const _TextTabOption({
    super.key,
    required this.option,
    required this.text,
    required this.style,
    required this.flushStart,
    required this.isSelected,
    required this.onTap,
  });

  final TextTab<T> option;
  final String text;
  final TextTabStyle style;

  /// The label sits on the target's leading edge (the row's first option
  /// without a caption), so it lines up with the page.
  final bool flushStart;
  final bool isSelected;
  final VoidCallback onTap;

  /// Space between the label and its underline.
  static const double underlineGap = 4;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final semanticsLabel = option.semanticsLabel;
    // With a spoken label only the visible text leaves the semantics tree;
    // the InkWell's tap and focus stay on the option's node.
    final label = ExcludeSemantics(
      excluding: semanticsLabel != null,
      child: FitLabel(
        text,
        maxLines: 2,
        textAlign: flushStart ? TextAlign.start : TextAlign.center,
        style: TextTabs.labelStyle(style, isSelected ? t.text : t.dim),
      ),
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
      label: semanticsLabel,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minWidth: TextTabs.minTarget,
            minHeight: TextTabs.minTarget,
          ),
          child: Padding(
            padding: EdgeInsetsDirectional.fromSTEB(
              flushStart ? 0 : TextTabs.bleed,
              6 + underlineGap + 1,
              TextTabs.bleed,
              6,
            ),
            child: Align(
              alignment: flushStart
                  ? AlignmentDirectional.centerStart
                  : Alignment.center,
              widthFactor: 1,
              heightFactor: 1,
              child: underlined,
            ),
          ),
        ),
      ),
    );
  }
}
