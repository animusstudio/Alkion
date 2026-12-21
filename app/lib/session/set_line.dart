import 'package:flutter/material.dart';

import '../catalog_ui/catalog_set_format.dart';

import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import '../theme/alkion_icon.dart';
import '../theme/motion.dart';
import '../theme/tokens.dart';
import '../theme/typography.dart';
import '../widgets/fit_label.dart';
import '../widgets/pr_badge.dart';
import '../widgets/rir_picker.dart';
import '../widgets/tag.dart';
import 'active_session_controller.dart';

/// One set of an exercise block as a row: a read-only line that is a 48dp
/// tap target as a whole (a tap opens the set and makes it the log bar's
/// set). Every set that is not open is this row, the bar's own set included
/// while it is closed ([next]). A just-logged working set additionally shows
/// the RIR correction strip under it while [showRirPrompt] is true.
///
/// Logged: `1  18 kg × 12  [RIR 1] [TOP SET|PR]  ●✓` (the set's catalog
/// evidence in its compact form)
/// Pending: `3  18 kg × 12  ○` (the values it opens with, dimmed; plan
/// 2026-12-18 D2, which replaced "blank until logged")
/// Warm-up: `   [WARM-UP] 10 kg × 12  ●✓`, pending the same, dimmed, `○`
///
/// Every set carries catalog evidence: no profile the app opens holds one
/// without it (catalog send follow-ups D3). A pending set with no valid
/// value shows none.
///
/// The exercise is named by the block header; a set in another variant or
/// setup shows that once, dim, as [variantLabel].
class SetLine extends StatelessWidget {
  const SetLine({
    super.key,
    required this.set,
    required this.workIndex,
    required this.isLiveTop,
    required this.isLivePr,
    required this.showRirPrompt,
    required this.onTap,
    required this.onRir,
    this.next = false,
    this.showRir = true,
    this.variantLabel,
  });

  final bool showRir;
  final SetState set;

  /// 1-based working-set index; -1 for warm-ups.
  final int workIndex;
  final bool isLiveTop;
  final bool isLivePr;
  final bool showRirPrompt;
  final VoidCallback onTap;

  /// A chip tap sets RIR; tapping the selected chip clears it (null).
  final ValueChanged<int?> onRir;

  /// Whether this closed row is the set the log bar acts on: a screen reader
  /// hears it as selected. Its accent rail is drawn by the exercise block.
  final bool next;

  /// The set's variant or setup when it differs from the block header;
  /// null or empty otherwise.
  final String? variantLabel;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final l = AppLocalizations.of(context);
    final done = set.done;
    final strip = showRir && showRirPrompt && done && !set.isWarmup;
    // A logged working set with no RIR (resumed, or added in History) shows
    // none, as History's line does.
    final rir = showRir && done && !set.isWarmup ? set.rir : null;
    final variant = variantLabel ?? '';
    // A pending set shows the values it opens with, dimmed; none when it
    // holds no valid value.
    final evidence = set.catalog;
    final showValues =
        evidence != null && (done || catalogSetRuns(evidence, l).isNotEmpty);
    // The top-set tag or PR badge joins the values and RIR tag, so on a
    // narrow row it wraps under them instead of squeezing them.
    final Widget? badge = isLivePr
        ? const PRBadge(small: true)
        : isLiveTop
        ? Tag(label: l.plainWorkoutTopSet, tone: TagTone.solid)
        : null;

    return Semantics(
      container: true,
      button: true,
      selected: next ? true : null,
      label: setLineSemanticsLabel(
        l,
        set,
        workIndex,
        showRir: showRir,
        variantLabel: variant,
      ),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                children: [
                  // The row's own label says all this to a screen reader. A
                  // warm-up has no index: its tag says what it is.
                  SizedBox(
                    width: 26,
                    child: ExcludeSemantics(
                      child: Text(
                        set.isWarmup ? '' : '$workIndex',
                        textAlign: TextAlign.center,
                        style: WorkoutType.mono(
                          size: 13,
                          weight: FontWeight.w500,
                          color: done ? tokens.accentText : tokens.faint,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (variant.isNotEmpty)
                            ExcludeSemantics(
                              child: FitLabel(
                                variant,
                                maxLines: 2,
                                style: WorkoutType.body(
                                  size: 12,
                                  color: tokens.dim,
                                ),
                              ),
                            ),
                          if (showValues || set.isWarmup || badge != null)
                            // The weight and reps are numbers: they never
                            // ellipsize. The group scales down as a whole
                            // only when the row is too narrow for it; the
                            // tags wrap under it rather than squeeze it.
                            Wrap(
                              spacing: 10,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                if (set.isWarmup)
                                  ExcludeSemantics(
                                    child: _FitTag(
                                      Tag(
                                        key: const Key('set-line-warmup'),
                                        label: l.plainWorkoutWarmupTag,
                                      ),
                                    ),
                                  ),
                                if (showValues)
                                  ExcludeSemantics(
                                    child: CatalogSetText(
                                      evidence,
                                      color: done ? null : tokens.dim,
                                    ),
                                  ),
                                if (rir != null)
                                  ExcludeSemantics(
                                    child: _FitTag(
                                      Tag(
                                        key: const Key('set-line-rir'),
                                        label: l.sessionRir(rir),
                                      ),
                                    ),
                                  ),
                                if (badge != null) _FitTag(badge),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  _StatusGlyph(done: done, tokens: tokens),
                ],
              ),
            ),
            Fold(
              open: strip,
              child: strip
                  // The whole strip absorbs taps, so one beside or below the
                  // chips (blank in two rows) never focuses the set. Kept out
                  // of the semantics tree: it must not add a tap node.
                  ? GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      excludeFromSemantics: true,
                      onTap: () {},
                      child: Padding(
                        padding: const EdgeInsets.only(left: 22, bottom: 8),
                        // When the chips wrap to two rows, the caption stays
                        // level with the first.
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            RirCaption(
                              style: WorkoutType.body(
                                size: 12,
                                color: tokens.dim,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              // Tapping the selected chip clears the RIR.
                              child: RirPicker(
                                value: set.rir,
                                onChanged: onRir,
                                onClear: () => onRir(null),
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  : null,
            ),
          ],
        ),
      ),
    );
  }
}

/// A tag at its natural size, scaled down as a whole only when it alone is
/// wider than the row (a long word at large text on a narrow phone), so its
/// label never breaks inside a word. Beside other tags it wraps first.
class _FitTag extends StatelessWidget {
  const _FitTag(this.child);

  final Widget child;

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    alignment: AlignmentDirectional.centerStart,
    child: child,
  );
}

/// What a screen reader says for [set]'s line: its catalog evidence in the
/// compact form, "Set 2, 18 kg × 12, RIR 1, done" (warm-up: "Warm-up, …").
/// A pending set reads the values it opens with, "Set 3, 18 kg × 12, not
/// done", and none when it holds no valid value. A set in a different
/// variant or setup ([variantLabel]) reads it after the name.
/// The visual digits and marks are excluded so nothing repeats.
String setLineSemanticsLabel(
  AppLocalizations l,
  SetState set,
  int workIndex, {
  bool showRir = true,
  String variantLabel = '',
}) {
  final name = set.isWarmup
      ? l.sessionWarmupSpoken
      : l.sessionSetSpoken(workIndex);
  final String? values;
  if (set.catalog case final evidence?) {
    final compact = catalogSetCompact(evidence, l);
    values = compact.isNotEmpty
        ? compact
        : set.done
        ? l.sessionSetNoValue
        : null;
  } else {
    values = null;
  }
  final rir = showRir && set.done && !set.isWarmup ? set.rir : null;
  return [
    name,
    if (variantLabel.isNotEmpty) variantLabel,
    ?values,
    if (rir != null) l.sessionRir(rir),
    set.done ? l.sessionSetStateDone : l.sessionSetStateNotDone,
  ].join(', ');
}

/// Filled accent check when logged, an empty ring when pending. Decorative:
/// the whole line is the tap target.
class _StatusGlyph extends StatelessWidget {
  const _StatusGlyph({required this.done, required this.tokens});

  final bool done;
  final WorkoutTokens tokens;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: done ? tokens.accent : null,
        border: done ? null : Border.all(color: tokens.lineStrong, width: 1.5),
      ),
      alignment: Alignment.center,
      child: done
          ? AlkionIcon(AlkionGlyph.check, size: 16, color: tokens.accentInk)
          : null,
    );
  }
}
