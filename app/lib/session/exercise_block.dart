import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../domain/catalog_execution.dart' show sameCatalogCompatibilityKey;
import '../domain/evidence.dart';
import '../theme/app_theme.dart';
import '../theme/alkion_icon.dart';
import '../theme/motion.dart';
import '../theme/typography.dart';
import '../ui/slot_summary.dart' show SlotThumbnail;
import '../units/unit_service.dart';
import '../util/prescription_format.dart';
import '../widgets/pending_input.dart';
import '../widgets/fit_label.dart';
import '../widgets/w_dialog.dart';
import 'active_session_controller.dart';
import 'keep_built.dart';
import 'live_set_card.dart';
import 'set_line.dart';

/// A display badge is scoped to the performed set's exact context, even when a
/// block changed setup. It never uses compatibility weight/reps placeholders.
({String? id, bool isPr}) catalogTopForSet(BlockState block, SetState set) {
  final selection = set.catalog?.selection;
  if (set.isWarmup || selection == null || !selection.supportsLoadProgression) {
    return (id: null, isPr: false);
  }
  ExactDecimal? top;
  String? id;
  for (final candidate in block.workingSets) {
    final candidateSelection = candidate.catalog?.selection;
    if (!candidate.done ||
        candidateSelection == null ||
        !sameCatalogCompatibilityKey(
          candidateSelection.compatibilityKey,
          selection.compatibilityKey,
        )) {
      continue;
    }
    final value = candidate.catalog?.metrics['reported_load']?.loadKg;
    if (value != null && (top == null || value.compareTo(top) > 0)) {
      top = value;
      id = candidate.id;
    }
  }
  final best = block.catalogBaselines[selection.compatibilityKey]?.loadKg;
  return (
    id: id,
    isPr:
        id == set.id && top != null && best != null && top.compareTo(best) > 0,
  );
}

/// Logged work always asks for confirmation before explicit deletion.
Future<bool> confirmRemoveSessionSet(BuildContext context, SetState set) async {
  if (!set.done) return true;
  final l = AppLocalizations.of(context);
  return await showWConfirm(
        context,
        title: l.sessionRemoveSetTitle,
        message: l.sessionRemoveSetMessage,
        confirmLabel: l.commonRemove,
        destructive: true,
      ) ==
      true;
}

/// The entrance of something added to the live workout while its screen is
/// open (an exercise, a set in an open exercise): it fades in and rises
/// 12 dp over [Motion.base] on [Motion.curve], once. What the screen opens
/// with has no entrance of its own: the route's is the one entrance.
///
/// [claim] runs once, as the widget mounts: true plays the entrance, false
/// (or reduced motion) shows [child] at rest with no animation running.
class LiveEntrance extends StatefulWidget {
  const LiveEntrance({super.key, required this.claim, required this.child});

  final bool Function() claim;
  final Widget child;

  @override
  State<LiveEntrance> createState() => _LiveEntranceState();
}

class _LiveEntranceState extends State<LiveEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c;
  late final CurvedAnimation _a;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(
      vsync: this,
      duration: Motion.base,
      value: widget.claim() ? 0 : 1,
    );
    _a = CurvedAnimation(parent: _c, curve: Motion.curve);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (_c.isCompleted) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _c.value = 1;
    } else {
      _c.forward();
    }
  }

  @override
  void dispose() {
    _a.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: _a,
    child: AnimatedBuilder(
      animation: _a,
      builder: (_, child) => Transform.translate(
        offset: Offset(0, 12 * (1 - _a.value)),
        child: child,
      ),
      child: widget.child,
    ),
  );
}

/// Tracks which of a list's items enter: none of those it is first built
/// with, then each item that appears later while [entering] allows it. An
/// item that leaves and comes back counts as new.
class LiveEntrances<T> {
  final _seen = <T>{};
  final _toEnter = <T>{};
  bool _built = false;

  /// Records the items of one build, in order.
  void build(Iterable<T> items, {bool entering = true}) {
    final current = items.toSet();
    _seen.retainAll(current);
    _toEnter.retainAll(current);
    for (final item in current) {
      if (_seen.add(item) && _built && entering) _toEnter.add(item);
    }
    _built = true;
  }

  /// Whether [item] still has its entrance to play; true once at most.
  bool claim(T item) => _toEnter.remove(item);
}

/// A collapsible section for one exercise in the active session: a header
/// row, its sets and a closing hairline, flat on the page.
///
/// The header shows the exercise's artwork (or the neutral tile), its name,
/// and under it the set count, or an accent check once every set is done,
/// before the context. A tap on it opens or closes the sets, whichever
/// exercise it is. The header's `⋯` button opens the exercise's menu via
/// [onMenu]; a set has no menu of its own.
///
/// Every set is a row ([SetLine]) over a [Fold]. The workout's live set (the
/// one the log bar acts on) carries the accent rail ([LiveSetRail]); while
/// it is open ([liveSetOpen]) its row is the title row ([LiveSetTitle]) and
/// its fold holds the editor ([LiveSetCard]), flat on the page. A tap on a
/// row opens that set, a tap on the title row closes it, and each opens and
/// closes on the fold, so at most one set is open and nothing is inserted
/// beside a fold (plan 2026-12-18 D8, D10, D11).
class ExerciseBlock extends StatefulWidget {
  const ExerciseBlock({
    super.key,
    required this.block,
    required this.unit,
    required this.now,
    required this.liveSetId,
    this.liveSetOpen = true,
    required this.rirPromptSetId,
    this.liveCardKey,
    this.onLongPressHeader,
    this.onSetExpanded,
    required this.onFocusSet,
    required this.onSetChanged,
    required this.onRir,
    required this.onMarkNotDone,
    this.onCloseSet,
    this.onRemoveSet,
    required this.onMenu,
    required this.valuesEditorBuilder,
    this.referenceBuilder,
    this.selectionLabel,
    this.showRir = true,
    this.showRepRange = false,
  });

  final bool showRir, showRepRange;
  final BlockState block;
  final UnitService unit;

  /// The current time, which the live card's last-session reference counts
  /// days from.
  final DateTime now;

  /// The workout's live set id: the set the log bar acts on. When it belongs
  /// to this block that set carries the rail and, while [liveSetOpen], shows
  /// its editor.
  final String? liveSetId;

  /// Whether the live set's editor is open; closed, the set is a row like
  /// the others, still marked by the rail.
  final bool liveSetOpen;

  /// The logged set whose RIR strip is open, if it is in this block.
  final String? rirPromptSetId;

  /// Put on the live set's rail (when it is in this block), which covers the
  /// set open or closed, so the screen can scroll it into view.
  final GlobalKey? liveCardKey;

  /// A long press on the header (the screen opens exercise reordering).
  final VoidCallback? onLongPressHeader;

  /// A header tap: [expanded] is the state asked for. The owner applies it
  /// and rebuilds the block (the live screen saves it with the draft); when
  /// null the block flips [BlockState.expanded] itself.
  final void Function(BlockState block, bool expanded)? onSetExpanded;

  final void Function(BlockState, SetState) onFocusSet;
  final void Function(BlockState, SetState) onSetChanged;

  /// A RIR chip tap on a set line's strip; null when the selected chip is
  /// tapped again to clear it.
  final void Function(BlockState, SetState, int?) onRir;
  final void Function(BlockState, SetState) onMarkNotDone;

  /// A tap on the open set's title row: the owner closes the set. Null
  /// where a set cannot be closed (the title row is then not a button).
  final void Function(BlockState, SetState)? onCloseSet;

  /// "Delete set" at the foot of the open set, after a logged set was
  /// confirmed. Null hides the action.
  final void Function(BlockState, SetState)? onRemoveSet;

  /// The header's ⋯ button: the exercise menu.
  final void Function(BlockState) onMenu;

  /// The live set's values editor ([LiveSetCard.valuesEditor]).
  final Widget Function(SetState) valuesEditorBuilder;

  /// A typed set's last-session reference; null (or an empty `SizedBox`)
  /// when there is none, so the card keeps no gap for it.
  final Widget? Function(SetState)? referenceBuilder;

  /// A typed set's variant or setup, empty when it matches the block header.
  /// Shown in the open set and, dim, on the set's line.
  final String Function(SetState)? selectionLabel;

  @override
  State<ExerciseBlock> createState() => _ExerciseBlockState();
}

class _ExerciseBlockState extends State<ExerciseBlock>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  /// Sets added while this exercise's sets show enter; the others do not.
  final _setEntrances = LiveEntrances<String>();

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final tokens = context.tokens;
    final l = AppLocalizations.of(context);
    final block = widget.block;
    final ex = block.exercise;
    final resolved = block.resolved;

    final working = block.workingSets;
    final doneWorking = working.where((s) => s.done).length;
    final allDone = working.isNotEmpty && doneWorking == working.length;
    // Any exercise can be closed, the one holding the live set included
    // (plan 2026-12-18 D7): the controller opens the exercise the workout
    // moves on to.
    final showSets = block.expanded;
    _setEntrances.build([
      for (final s in block.allSets) s.id,
    ], entering: showSets);
    final typed = block.allSets.any((set) => set.catalog != null);
    // The selection the header names and shows the artwork of.
    final selection =
        block.catalogSelection ??
        block.allSets
            .where((s) => s.catalog != null)
            .firstOrNull
            ?.catalog!
            .selection;

    final prescription = formatPrescription(
      workSets: resolved.workSets,
      reps: qualifiedRepPair(resolved.repLow, resolved.repHigh),
      rirLow: widget.showRir && resolved.hasRirTarget ? resolved.rirLow : null,
      rirHigh: widget.showRir && resolved.hasRirTarget
          ? resolved.rirHigh
          : null,
      unavailable: l.trainingUnavailable,
    );
    final subLabel =
        '$prescription${resolved.rirUnavailable ? ' · ${l.trainingRirUnavailable}' : ''}';

    // A section on the page, not a card: the header row, its sets and a
    // hairline that closes it, with no fill, so the page's background shows
    // through. The rows bleed to the screen edges; their content keeps the
    // 16dp inset.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // ── Header ─────────────────────────────────────────────────────
        // One node: the name, the context, the count (or all done) and
        // whether the sets show. The artwork is decorative and part of the
        // tap and the long press.
        Semantics(
          expanded: showSets,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              commitPendingInput();
              final open = !block.expanded;
              if (widget.onSetExpanded case final setExpanded?) {
                setExpanded(block, open);
              } else {
                setState(() => block.expanded = open);
              }
            },
            onLongPress: widget.onLongPressHeader,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 4, 12),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final stacked =
                      constraints.maxWidth - 132 <
                      MediaQuery.textScalerOf(context).scale(16) * 8;
                  // Kept between the block's rebuilds: the artwork follows
                  // the catalog and the body style itself.
                  final thumbnail = KeepBuilt(
                    inputs: [selection],
                    builder: (context) => SlotThumbnail(
                      key: ValueKey('block-thumbnail-${ex.id}'),
                      selection: selection,
                      width: 44,
                      height: 48,
                    ),
                  );
                  final progressLabel = l.sessionSetsProgress(
                    doneWorking,
                    working.length,
                  );
                  // The count, or the accent check once every set is done:
                  // one of the live page's accent marks.
                  final progress = KeyedSubtree(
                    key: ValueKey('block-progress-${ex.id}'),
                    child: allDone
                        ? AlkionIcon(
                            AlkionGlyph.check,
                            size: 16,
                            color: tokens.accentText,
                            semanticLabel: progressLabel,
                          )
                        : Text(
                            '$doneWorking/${working.length}',
                            semanticsLabel: progressLabel,
                            maxLines: 1,
                            softWrap: false,
                            style: WorkoutType.mono(
                              size: 13,
                              weight: FontWeight.w500,
                              color: tokens.dim,
                            ),
                          ),
                  );
                  final contextText = typed
                      ? selection!.contextLabel
                      : subLabel;
                  final labels = Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      FitLabel(
                        key: ValueKey('block-title-${ex.id}'),
                        typed ? selection!.displayLabel : ex.name,
                        maxLines: stacked ? 5 : 2,
                        style: WorkoutType.body(
                          size: 16,
                          weight: FontWeight.w500,
                          color: tokens.text,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          progress,
                          if (contextText.isNotEmpty) ...[
                            const SizedBox(width: 8),
                            Expanded(
                              child: FitLabel(
                                contextText,
                                maxLines: 3,
                                style: WorkoutType.body(
                                  size: 12,
                                  color: tokens.dim,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  );
                  final controls = Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: 14,
                          horizontal: 4,
                        ),
                        // Down when closed, turning up with the sets.
                        child: FoldChevron(
                          open: showSets,
                          turns: .5,
                          child: AlkionIcon(
                            AlkionGlyph.chevronDown,
                            size: 20,
                            color: tokens.dim,
                          ),
                        ),
                      ),
                      // Kept between the block's rebuilds; the tap reads the
                      // current widget's callback.
                      KeepBuilt(
                        inputs: [tokens, l, block],
                        builder: (context) => Semantics(
                          container: true,
                          button: true,
                          label: l.sessionExerciseOptions,
                          excludeSemantics: true,
                          onTap: () => widget.onMenu(block),
                          child: IconButton(
                            key: ValueKey('block-menu-${ex.id}'),
                            onPressed: () => widget.onMenu(block),
                            constraints: const BoxConstraints(
                              minWidth: 48,
                              minHeight: 48,
                            ),
                            icon: AlkionIcon(
                              AlkionGlyph.more,
                              size: 20,
                              color: tokens.dim,
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                  if (stacked) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(children: [thumbnail, const Spacer(), controls]),
                        const SizedBox(height: 8),
                        Padding(
                          padding: const EdgeInsetsDirectional.only(end: 12),
                          child: labels,
                        ),
                      ],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      thumbnail,
                      const SizedBox(width: 12),
                      Expanded(child: labels),
                      controls,
                    ],
                  );
                },
              ),
            ),
          ),
        ),

        // ── Sets ───────────────────────────────────────────────────────
        // Collapsed sets stay mounted, offstage, so they keep their state.
        // The rows keep the page's 16dp inset on both sides: their status
        // marks sit under the exercise menu. The last set has more air under
        // it than there is between two sets, so the hairline closes the
        // exercise and not the set.
        Fold(
          open: showSets,
          maintainState: true,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [for (final s in block.allSets) _setWidget(block, s)],
            ),
          ),
        ),
        // ── Rule ───────────────────────────────────────────────────────
        Padding(
          key: ValueKey('block-rule-${ex.id}'),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: ColoredBox(
            color: tokens.lineSection,
            child: const SizedBox(height: 1),
          ),
        ),
      ],
    );
  }

  /// One set: its row (or, while it is the open set, its title row) over
  /// the fold that holds the open set's editor. The shape is the same for
  /// every set and every state, so a set that opens or closes keeps its
  /// fold and moves on it.
  Widget _setWidget(BlockState block, SetState s) {
    final targetRange = block.targetRepRange;
    final workIdx = s.isWarmup ? -1 : block.workingSets.indexOf(s) + 1;
    final live = s.id == widget.liveSetId;
    final open = live && widget.liveSetOpen;
    final variantLabel = s.catalog == null
        ? null
        : widget.selectionLabel?.call(s);
    final Widget row;
    Widget? editor;
    if (open) {
      row = LiveSetTitle(
        set: s,
        workIndex: workIdx,
        repRange:
            widget.showRepRange &&
                !s.isWarmup &&
                targetRange != null &&
                (s.catalog == null ||
                    s.catalog!.selection.profile.metrics.contains(
                      'repetitions',
                    ))
            ? (low: targetRange.low, high: targetRange.high)
            : null,
        onClose: widget.onCloseSet == null
            ? null
            : () {
                // The rulers leave with the editor: settle them first.
                commitPendingInput();
                widget.onCloseSet!(block, s);
              },
      );
      final selection = s.catalog?.selection;
      editor = LiveSetCard(
        key: ValueKey('live-${s.id}'),
        set: s,
        exercise: block.exercise,
        lastTop: block.lastTop,
        lastTopUnavailable: block.lastTopUnavailable,
        now: widget.now,
        unit: widget.unit,
        showRir: widget.showRir,
        onChanged: () => widget.onSetChanged(block, s),
        onMarkNotDone: () {
          commitPendingInput();
          widget.onMarkNotDone(block, s);
        },
        onDelete: widget.onRemoveSet == null
            ? null
            : () => _deleteSet(block, s),
        valuesEditor: widget.valuesEditorBuilder(s),
        reference: s.catalog == null
            ? null
            : _presentReference(widget.referenceBuilder?.call(s)),
        // No earlier session in this set's setup (plan 2026-12-18 D3).
        firstTime:
            selection != null &&
            !block.catalogLastMetrics.containsKey(selection.compatibilityKey),
        selectionLabel: variantLabel,
      );
    } else {
      final catalogTop = catalogTopForSet(block, s);
      final isLiveTop = s.id == catalogTop.id;
      final isLivePr = catalogTop.isPr;
      final showRirPrompt = widget.showRir && s.id == widget.rirPromptSetId;
      // The line is kept while everything it shows is unchanged, so a block
      // rebuilt for one set leaves its other lines alone. Its callbacks read
      // the current widget's.
      row = KeepBuilt(
        inputs: [
          s,
          s.done,
          s.rir,
          s.catalog,
          s.weightKg,
          s.weightTouched,
          s.weightUnavailable,
          s.weightText,
          s.reps,
          s.repsAvailable,
          workIdx,
          widget.unit,
          widget.unit.unit,
          isLiveTop,
          isLivePr,
          widget.showRir,
          showRirPrompt,
          variantLabel,
          live,
        ],
        builder: (context) => SetLine(
          set: s,
          workIndex: workIdx,
          isLiveTop: isLiveTop,
          isLivePr: isLivePr,
          showRir: widget.showRir,
          showRirPrompt: showRirPrompt,
          next: live,
          onTap: () {
            commitPendingInput();
            widget.onFocusSet(block, s);
          },
          onRir: (v) => widget.onRir(block, s, v),
          variantLabel: variantLabel,
        ),
      );
    }
    return LiveEntrance(
      key: ValueKey(s.id),
      claim: () => _setEntrances.claim(s.id),
      child: Stack(
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              row,
              // Closed, the fold keeps the editor it last held until it
              // has folded, then drops it: no ruler stays mounted in a
              // closed set.
              Fold(open: open, child: editor),
            ],
          ),
          if (live)
            Positioned.fill(
              child: widget.liveCardKey == null
                  ? const LiveSetRail()
                  : KeyedSubtree(
                      key: widget.liveCardKey,
                      child: const LiveSetRail(),
                    ),
            ),
        ],
      ),
    );
  }

  /// A builder's "nothing" (an empty `SizedBox`) counts as no reference, so
  /// the card does not keep a gap for it.
  static Widget? _presentReference(Widget? reference) =>
      reference is SizedBox &&
          reference.child == null &&
          (reference.width ?? 0) == 0 &&
          (reference.height ?? 0) == 0
      ? null
      : reference;

  /// "Delete set": a logged set is confirmed first; the owner removes the
  /// set and offers Undo.
  Future<void> _deleteSet(BlockState block, SetState set) async {
    commitPendingInput();
    if (await confirmRemoveSessionSet(context, set) && mounted) {
      widget.onRemoveSet?.call(block, set);
    }
  }
}
