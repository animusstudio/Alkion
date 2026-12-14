import 'package:flutter/material.dart';

import '../theme/alkion_icon.dart';
import '../theme/app_theme.dart';
import '../theme/typography.dart';
import '../widgets/fit_label.dart';
import '../widgets/stat_band.dart';
import '../widgets/text_tabs.dart';

/// Profile's settings pieces, drawn as History and Plan draw their lists: a
/// group is a label over a hairline, then rows that each end in a hairline.
/// Rows reach the screen edges, so their press highlight does; their content
/// and every hairline are inset 16 dp. No panel, fill or clip.

/// Space between a row's content and the screen edge, and a hairline's inset.
const double profileInset = 16;

/// A settings row's minimum height.
const double profileRowMinHeight = 56;

/// A 1 dp `line` rule inset 16 dp.
class ProfileHairline extends StatelessWidget {
  const ProfileHairline({super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: profileInset),
    child: SizedBox(height: 1, child: ColoredBox(color: context.tokens.line)),
  );
}

/// A group's label over a hairline, in the style of History's week labels.
class ProfileGroupLabel extends StatelessWidget {
  const ProfileGroupLabel(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(profileInset, 26, profileInset, 8),
        child: FitLabel(
          label.toUpperCase(),
          maxLines: 2,
          style: StatBand.labelStyle(context.tokens),
        ),
      ),
      const ProfileHairline(),
    ],
  );
}

/// A labelled group of rows.
class ProfileGroup extends StatelessWidget {
  const ProfileGroup({super.key, required this.label, required this.children});

  final String label;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [ProfileGroupLabel(label), ...children],
  );
}

/// How far a row title may shrink before it would ellipsize.
const double profileTitleMinScale = 0.7;

/// A row's title: a History row name.
TextStyle profileRowTitleStyle(BuildContext context, {bool enabled = true}) =>
    WorkoutType.body(
      size: 15.5,
      weight: FontWeight.w500,
      color: enabled ? context.tokens.text : context.tokens.dim,
    );

/// A row's second line: a History row's meta line.
TextStyle profileRowSubStyle(BuildContext context) =>
    WorkoutType.body(size: 12.5, color: context.tokens.dim);

/// A row's current value, at the right or, when it does not fit there,
/// under the title.
TextStyle profileRowValueStyle(BuildContext context) =>
    WorkoutType.body(size: 14, color: context.tokens.dim);

/// One settings row: the title at the left with an optional second line
/// under it, the current [value] at the right in `dim`, and a chevron on a
/// row that opens something.
///
/// With [onTap] or [opens] it is one button whose spoken label carries the
/// title, the value and the second line; a null [onTap] is a disabled one.
/// The value moves under the title when title and value do not fit on one
/// line at their natural widths, so a long value never squeezes the title.
class ProfileRow extends StatelessWidget {
  const ProfileRow({
    super.key,
    required this.title,
    this.value,
    this.sub,
    this.onTap,
    this.opens = false,
    this.trailing,
  });

  final String title;
  final String? value;
  final String? sub;
  final VoidCallback? onTap;

  /// Whether a tap opens something (a sheet, a screen): draws the chevron.
  final bool opens;

  /// Shown at the trailing edge instead of the chevron (a spinner).
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final value = this.value;
    final sub = this.sub;
    final end =
        trailing ??
        (opens
            ? AlkionIcon(
                AlkionGlyph.chevronRight,
                size: 16,
                color: tokens.faint,
              )
            : null);
    final enabled = onTap != null;
    final content = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: profileRowMinHeight),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: profileInset,
          vertical: 12,
        ),
        child: LayoutBuilder(
          builder: (context, box) {
            final titleStyle = profileRowTitleStyle(context, enabled: enabled);
            final valueStyle = profileRowValueStyle(context);
            final endWidth = end == null ? 0.0 : 8 + 16;
            final inline =
                value == null ||
                _naturalWidth(context, title, titleStyle) +
                        12 +
                        _naturalWidth(context, value, valueStyle) +
                        endWidth <=
                    box.maxWidth;
            return Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // A long compound ("Trainingseinstellungen") at the
                      // largest text shrinks further rather than ellipsize.
                      FitLabel(
                        title,
                        maxLines: 2,
                        minScale: profileTitleMinScale,
                        style: titleStyle,
                      ),
                      if (value != null && !inline) ...[
                        const SizedBox(height: 3),
                        FitLabel(value, maxLines: 2, style: valueStyle),
                      ],
                      if (sub != null) ...[
                        const SizedBox(height: 3),
                        FitLabel(
                          sub,
                          maxLines: 3,
                          style: profileRowSubStyle(context),
                        ),
                      ],
                    ],
                  ),
                ),
                if (value != null && inline) ...[
                  const SizedBox(width: 12),
                  FitLabel(value, style: valueStyle),
                ],
                if (end != null) ...[const SizedBox(width: 8), end],
              ],
            );
          },
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        TextButton(
          style: TextButton.styleFrom(
            minimumSize: const Size(48, 48),
            padding: EdgeInsets.zero,
            alignment: Alignment.centerLeft,
            // Square: the press highlight runs edge to edge like the row.
            shape: const RoundedRectangleBorder(),
          ),
          onPressed: onTap,
          // One node: the button carries title, value and second line.
          child: Semantics(
            label: [title, ?value, ?sub].join('\n'),
            excludeSemantics: true,
            child: content,
          ),
        ),
        const ProfileHairline(),
      ],
    );
  }
}

/// A row whose choice is made in place: the title at the left and [tabs] at
/// the right, or under the title on a narrow screen or with large text. The
/// tabs carry the title as their group's spoken name.
class ProfileTabsRow<T> extends StatelessWidget {
  const ProfileTabsRow({super.key, required this.title, required this.tabs});

  final String title;
  final TextTabs<T> tabs;

  @override
  Widget build(BuildContext context) {
    final titleText = ExcludeSemantics(
      child: FitLabel(title, maxLines: 2, style: profileRowTitleStyle(context)),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        LayoutBuilder(
          builder: (context, box) {
            final stack =
                box.maxWidth - 2 * profileInset < 320 ||
                MediaQuery.textScalerOf(context).scale(14) > 20;
            if (stack) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(
                  profileInset,
                  12,
                  profileInset,
                  4,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [titleText, tabs],
                ),
              );
            }
            return ConstrainedBox(
              constraints: const BoxConstraints(minHeight: profileRowMinHeight),
              child: Padding(
                // The last option's target reaches past its label by the
                // tabs' bleed, so the label ends on the content inset.
                padding: const EdgeInsetsDirectional.only(
                  start: profileInset,
                  end: profileInset - TextTabs.bleed,
                ),
                child: Row(
                  children: [
                    Expanded(child: titleText),
                    const SizedBox(width: 12),
                    tabs,
                  ],
                ),
              ),
            );
          },
        ),
        const ProfileHairline(),
      ],
    );
  }
}

/// [text]'s width on one line in [style] at the ambient text size.
double _naturalWidth(BuildContext context, String text, TextStyle style) {
  var resolved = DefaultTextStyle.of(context).style.merge(style);
  if (MediaQuery.boldTextOf(context)) {
    resolved = resolved.merge(const TextStyle(fontWeight: FontWeight.bold));
  }
  final painter = TextPainter(
    text: TextSpan(text: text, style: resolved),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    locale: Localizations.maybeLocaleOf(context),
    maxLines: 1,
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}
