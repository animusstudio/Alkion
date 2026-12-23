import 'package:flutter/material.dart';

import '../catalog_ui/catalog_set_format.dart';

import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import '../theme/alkion_icon.dart';
import '../theme/motion.dart';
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
                  SetStatusGlyph(done: done),
                ],
              ),
            ),
            _RirStrip(open: strip, value: set.rir, onRir: onRir),
          ],
        ),
      ),
    );
  }
}

/// The RIR correction strip under a just-logged set: it folds open and stays
/// while the set's drops are logged.
class _RirStrip extends StatelessWidget {
  const _RirStrip({
    required this.open,
    required this.value,
    required this.onRir,
  });

  final bool open;
  final int? value;
  final ValueChanged<int?> onRir;

  @override
  Widget build(BuildContext context) => Fold(
    open: open,
    child: open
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
                      color: context.tokens.dim,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    // Tapping the selected chip clears the RIR.
                    child: RirPicker(
                      value: value,
                      onChanged: onRir,
                      onClear: () => onRir(null),
                    ),
                  ),
                ],
              ),
            ),
          )
        : null,
  );
}

/// One set of a superset as a row (supersets and drop sets S12). The rows of
/// a round belong to different exercises, so each shows its [artwork] and
/// [name] in place of an index, with its values beside them, or under them
/// where the two do not fit. RIR, a setup that differs and the mark of a top
/// set or record are one line of small text under the name. Taps, the RIR
/// strip and [next] are as in [SetLine].
class SupersetSetLine extends StatelessWidget {
  const SupersetSetLine({
    super.key,
    required this.set,
    required this.workIndex,
    required this.round,
    required this.name,
    required this.artwork,
    required this.isLiveTop,
    required this.isLivePr,
    required this.showRirPrompt,
    required this.onTap,
    required this.onRir,
    this.next = false,
    this.showRir = true,
    this.variantLabel,
  });

  final SetState set;

  /// 1-based working-set index in its exercise; -1 for warm-ups.
  final int workIndex;

  /// The round as the section numbers it; null for a warm-up.
  final int? round;
  final String name;
  final Widget artwork;
  final bool isLiveTop, isLivePr, showRirPrompt, next, showRir;
  final VoidCallback onTap;
  final ValueChanged<int?> onRir;
  final String? variantLabel;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final l = AppLocalizations.of(context);
    final done = set.done;
    final working = done && !set.isWarmup;
    final rir = showRir && working ? set.rir : null;
    final variant = variantLabel ?? '';
    final mark = isLivePr
        ? l.historySetPr
        : isLiveTop
        ? l.plainWorkoutTopSet
        : null;
    final details = [
      if (variant.isNotEmpty) variant,
      if (rir != null) l.sessionRir(rir),
      ?mark,
    ].join(' · ');
    final evidence = set.catalog;
    final values =
        evidence != null && (done || catalogSetRuns(evidence, l).isNotEmpty)
        ? CatalogSetText(evidence, color: done ? null : tokens.dim)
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
        place: [if (round case final round?) l.sessionRound(round), name],
        mark: mark,
      ),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ExcludeSemantics(
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final scaler = MediaQuery.textScalerOf(context);
                    final room =
                        constraints.maxWidth -
                        partLeadWidth -
                        SetStatusGlyph.size -
                        28;
                    // Eight characters of the name beside a usual value.
                    final stacked =
                        room < scaler.scale(14) * 8 + scaler.scale(15) * 7;
                    return Row(
                      children: [
                        SizedBox(width: partLeadWidth, child: artwork),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                WholeName(
                                  name,
                                  style: WorkoutType.body(
                                    size: 14,
                                    color: done ? tokens.text : tokens.dim,
                                  ),
                                ),
                                if (stacked) ?values,
                                if (details.isNotEmpty)
                                  FitLabel(
                                    details,
                                    maxLines: stacked ? 4 : 2,
                                    style: WorkoutType.body(
                                      size: 12,
                                      color: tokens.dim,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        if (values != null && !stacked) ...[
                          const SizedBox(width: 10),
                          ConstrainedBox(
                            constraints: BoxConstraints(maxWidth: room * .6),
                            child: values,
                          ),
                        ],
                        const SizedBox(width: 10),
                        SetStatusGlyph(done: done),
                      ],
                    );
                  },
                ),
              ),
            ),
            _RirStrip(
              open: showRir && showRirPrompt && working,
              value: set.rir,
              onRir: onRir,
            ),
          ],
        ),
      ),
    );
  }
}

/// An exercise's name shown whole, on as many lines as it needs. At a large
/// text size it shrinks for a word longer than its line, or past [maxLines].
class WholeName extends StatelessWidget {
  const WholeName(
    this.name, {
    super.key,
    required this.style,
    this.maxLines = 4,
  });

  final String name;
  final TextStyle style;
  final int maxLines;

  @override
  Widget build(BuildContext context) => FitLabel(
    name,
    style: style,
    maxLines: maxLines,
    minScale: .55,
    breakHyphens: true,
  );
}

/// The width of what leads a superset's rows and every drop's row.
const double partLeadWidth = 26;

/// One drop of a set as a row under it: a line from the set down to
/// `↓ 47.5 kg × 8` and its state. As [SetLine] it is one 48dp target that
/// opens the drop; a drop has no RIR and no mark (supersets and drop sets
/// S9).
class DropLine extends StatelessWidget {
  const DropLine({
    super.key,
    required this.set,
    required this.drop,
    required this.workIndex,
    required this.onTap,
    this.place = const [],
    this.next = false,
  });

  /// The set [drop] belongs to.
  final SetState set;
  final DropState drop;

  /// 1-based working-set index of [set].
  final int workIndex;
  final VoidCallback onTap;

  /// The round and the exercise in a superset, for the screen reader.
  final List<String> place;
  final bool next;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final l = AppLocalizations.of(context);
    final evidence = set.catalog?.withMetrics(drop.metrics);
    final color = drop.done ? null : tokens.dim;
    final line = BorderSide(color: tokens.lineStrong);
    return Semantics(
      container: true,
      button: true,
      selected: next ? true : null,
      label: setLineSemanticsLabel(l, set, workIndex, drop: drop, place: place),
      onTap: onTap,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Stack(
          children: [
            PositionedDirectional(
              start: partLeadWidth / 2,
              top: 0,
              height: 24,
              width: 9,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: BorderDirectional(start: line, bottom: line),
                ),
              ),
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                children: [
                  const SizedBox(width: partLeadWidth + 8),
                  Text(
                    '↓',
                    style: WorkoutType.mono(size: 15, color: tokens.dim),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: evidence == null
                        ? const SizedBox.shrink()
                        : CatalogSetText(evidence, color: color),
                  ),
                  const SizedBox(width: 10),
                  SetStatusGlyph(done: drop.done),
                ],
              ),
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
///
/// In a superset [place] comes first ("Round 2, Cable row"), and [mark] (top
/// set, record) follows the values. With [drop] it is that drop of the set:
/// "Set 2, Drop 1, 14 kg × 12, not done".
String setLineSemanticsLabel(
  AppLocalizations l,
  SetState set,
  int workIndex, {
  bool showRir = true,
  String variantLabel = '',
  List<String> place = const [],
  String? mark,
  DropState? drop,
}) {
  final done = drop?.done ?? set.done;
  final evidence = drop == null
      ? set.catalog
      : set.catalog?.withMetrics(drop.metrics);
  final compact = evidence == null ? '' : catalogSetCompact(evidence, l);
  final values = compact.isNotEmpty
      ? compact
      : done && evidence != null
      ? l.sessionSetNoValue
      : null;
  final rir = showRir && drop == null && set.done && !set.isWarmup
      ? set.rir
      : null;
  return [
    ...place,
    ...partSpoken(l, set, workIndex, drop: drop),
    if (variantLabel.isNotEmpty) variantLabel,
    ?values,
    if (rir != null) l.sessionRir(rir),
    ?mark,
    done ? l.sessionSetStateDone : l.sessionSetStateNotDone,
  ].join(', ');
}

/// How a screen reader names a set, or one [drop] of it: "Set 2", "Warm-up",
/// "Set 2", "Drop 1".
List<String> partSpoken(
  AppLocalizations l,
  SetState set,
  int workIndex, {
  DropState? drop,
}) => [
  set.isWarmup ? l.sessionWarmupSpoken : l.sessionSetSpoken(workIndex),
  if (drop != null) l.sessionDrop(set.drops.indexOf(drop) + 1),
];

/// Filled accent check when logged, an empty ring when pending. Decorative:
/// the whole line is the tap target.
class SetStatusGlyph extends StatelessWidget {
  const SetStatusGlyph({super.key, required this.done});

  final bool done;

  static const double size = 22;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Container(
      width: size,
      height: size,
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
