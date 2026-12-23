import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../theme/alkion_icon.dart';
import '../theme/tokens.dart';
import '../theme/typography.dart';
import 'fit_label.dart';
import 'w_sheet.dart';

/// One row in a [showWActionSheet].
class WSheetAction<T> {
  const WSheetAction({
    required this.label,
    required this.value,
    this.icon,
    this.destructive = false,
    this.enabled = true,
    this.selected = false,
    this.labelLocale,
  });

  final String label;
  final T value;

  /// The leading icon; a row without one is text only.
  final AlkionGlyph? icon;
  final bool destructive;
  final bool enabled;

  /// The current choice: a trailing check, and a selected semantics state.
  final bool selected;

  /// The language [label] is written in, when it isn't the UI's (a language
  /// named in its own language), so a screen reader voices it in that one.
  final Locale? labelLocale;
}

/// Tokens-styled bottom action sheet: a small caps [title] over rows of at
/// least 56dp. Returns the tapped action's value, or null on dismiss.
/// Disabled rows render faint and ignore taps. The title stays put and the
/// rows scroll when they outgrow the sheet (a six-row menu on a short phone
/// at large text). Opt into [scrollableTitle] when contextual text itself may
/// exceed the sheet height; its full text then scrolls with the actions.
/// Optional [content] precedes the actions in that same scroll area, with safe
/// insets and the full available sheet height for richer exercise details.
/// With [pinActions] only the content scrolls: the rows stay in reach below
/// it, whatever its length. Pass [tall] for content of about half the screen.
Future<T?> showWActionSheet<T>(
  BuildContext context, {
  required String title,
  required List<WSheetAction<T>> actions,
  bool scrollableTitle = false,
  Widget? content,
  bool pinActions = false,
  bool tall = false,
}) {
  return showWSheet<T>(
    context,
    tall: tall,
    isScrollControlled: content != null,
    useSafeArea: content != null,
    builder: (_) => _WActionSheetBody<T>(
      title: title,
      actions: actions,
      scrollableTitle: scrollableTitle,
      content: content,
      pinActions: pinActions,
    ),
  );
}

class _WActionSheetBody<T> extends StatefulWidget {
  const _WActionSheetBody({
    required this.title,
    required this.actions,
    required this.scrollableTitle,
    required this.content,
    required this.pinActions,
  });

  final String title;
  final List<WSheetAction<T>> actions;
  final bool scrollableTitle;
  final Widget? content;
  final bool pinActions;

  @override
  State<_WActionSheetBody<T>> createState() => _WActionSheetBodyState<T>();
}

class _WActionSheetBodyState<T> extends State<_WActionSheetBody<T>> {
  // The first selected row, scrolled into view once the sheet has laid out:
  // when the rows scroll, the current choice can start below the fold. A
  // sheet with no selected row opens at its top, as before.
  final _selectedKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    // Rich details open at their heading/artwork even when an action (for
    // example Favorite) is already selected further down the sheet.
    if (widget.content != null || !widget.actions.any((a) => a.selected)) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final row = _selectedKey.currentContext;
      if (!mounted || row == null) return;
      // Zero duration: a jump, so reduced motion needs nothing extra.
      Scrollable.ensureVisible(
        row,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final actions = widget.actions;
    final selected = actions.indexWhere((a) => a.selected);
    final heading = Padding(
      padding: const EdgeInsets.fromLTRB(18, 8, 18, 6),
      child: Text(
        widget.title,
        style: WorkoutType.body(
          size: 12,
          color: tokens.faint,
          letterSpacing: 0.06 * 12,
        ),
      ),
    );
    final rows = [
      for (var i = 0; i < actions.length; i++)
        _row(
          context,
          tokens,
          i,
          actions[i],
          key: i == selected ? _selectedKey : null,
        ),
    ];
    if (widget.pinActions) {
      return SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(0, 8, 0, 12),
          // The rows take at most three fifths of a low screen and scroll
          // then, so the content always keeps some room.
          child: LayoutBuilder(
            builder: (context, constraints) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [heading, ?widget.content],
                    ),
                  ),
                ),
                Divider(height: 1, thickness: 1, color: tokens.line),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: constraints.maxHeight * .6,
                  ),
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: rows,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(0, 8, 0, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!widget.scrollableTitle) heading,
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (widget.scrollableTitle) heading,
                    if (widget.content != null) widget.content!,
                    ...rows,
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(
    BuildContext context,
    WorkoutTokens tokens,
    int i,
    WSheetAction<T> a, {
    Key? key,
  }) {
    final color = !a.enabled
        ? tokens.dim
        : a.destructive
        ? tokens.danger
        : tokens.text;
    final icon = a.icon;
    final row = Semantics(
      button: true,
      enabled: a.enabled,
      selected: a.selected ? true : null,
      child: GestureDetector(
        key: ValueKey('sheet-action-$i'),
        behavior: HitTestBehavior.opaque,
        onTap: a.enabled ? () => Navigator.of(context).pop(a.value) : null,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          // The vertical inset only shows on a two-line label: one line stays
          // under the 56dp floor up to 2.0x text.
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
            child: Row(
              children: [
                if (icon != null) ...[
                  AlkionIcon(icon, size: 20, color: color),
                  const SizedBox(width: 14),
                ],
                Expanded(
                  child: FitLabel(
                    a.label,
                    maxLines: 2,
                    style: WorkoutType.body(
                      size: 15,
                      weight: FontWeight.w500,
                      color: color,
                    ),
                  ),
                ),
                if (a.selected) ...[
                  const SizedBox(width: 14),
                  AlkionIcon(
                    AlkionGlyph.check,
                    size: 20,
                    color: tokens.accentText,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    // A separate outer node only sets the language: on the row's own
    // Semantics it would split the tap off the button.
    final locale = a.labelLocale;
    final labelled = locale == null
        ? row
        : Semantics(localeForSubtree: locale, child: row);
    return key == null ? labelled : KeyedSubtree(key: key, child: labelled);
  }
}
