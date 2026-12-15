import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../domain/catalog_execution.dart' show sameCatalogCompatibilityKey;
import '../domain/evidence.dart';
import '../theme/app_theme.dart';
import '../theme/alkion_icon.dart';
import '../theme/motion.dart';
import '../theme/tokens.dart';
import '../theme/typography.dart';
import '../units/unit_service.dart';
import '../util/prescription_format.dart';
import '../widgets/pr_badge.dart';
import '../widgets/pending_input.dart';
import '../widgets/fit_label.dart';
import '../widgets/w_dialog.dart';
import '../widgets/w_action_sheet.dart';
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

/// A collapsible accordion card for one exercise in the active session.
///
/// Renders the workout's live set as a [LiveSetCard] and every other set as
/// a [SetLine]. The header's `⋯` button opens the exercise's menu (add set /
/// warm-up, reorder, remove) via [onMenu].
///
/// Visual spec: `docs/design_handoff_workout_tracker/design/app/screen-log.jsx`
/// `ExerciseBlock`.
class ExerciseBlock extends StatefulWidget {
  const ExerciseBlock({
    super.key,
    required this.block,
    required this.unit,
    required this.now,
    required this.liveSetId,
    required this.rirPromptSetId,
    this.liveCardKey,
    this.onLongPressHeader,
    required this.onFocusSet,
    required this.onSetChanged,
    required this.onRir,
    required this.onMarkNotDone,
    this.onRemoveSet,
    required this.onMenu,
    this.valuesEditorBuilder,
    this.referenceBuilder,
    this.selectionLabel,
    this.onSetMenu,
    this.showRir = true,
    this.showRepRange = false,
  });

  final bool showRir, showRepRange;
  final BlockState block;
  final UnitService unit;

  /// The current time, which the live card's last-session reference counts
  /// days from.
  final DateTime now;

  /// The workout's live set id; when it belongs to this block that set renders
  /// as the [LiveSetCard] and the block renders expanded.
  final String? liveSetId;

  /// The logged set whose RIR strip is open, if it is in this block.
  final String? rirPromptSetId;

  /// Put on the live card (when it is in this block) so the screen can scroll
  /// it into view.
  final GlobalKey? liveCardKey;

  /// A long press on the header (the screen opens exercise reordering).
  final VoidCallback? onLongPressHeader;

  final void Function(BlockState, SetState) onFocusSet;
  final void Function(BlockState, SetState) onSetChanged;

  /// A RIR chip tap on a set line's strip; null when the selected chip is
  /// tapped again to clear it.
  final void Function(BlockState, SetState, int?) onRir;
  final void Function(BlockState, SetState) onMarkNotDone;

  /// Explicit deletion of a set. Logged sets are confirmed first.
  final void Function(BlockState, SetState)? onRemoveSet;

  /// The header's ⋯ button (add set / warm-up, reorder, remove exercise).
  final void Function(BlockState) onMenu;
  final Widget Function(SetState)? valuesEditorBuilder;

  /// A typed set's last-session reference; null (or an empty `SizedBox`)
  /// when there is none, so the card keeps no gap for it.
  final Widget? Function(SetState)? referenceBuilder;

  /// A typed set's variant or setup, empty when it matches the block header.
  /// Shown on the live card and, dim, on the set's line.
  final String Function(SetState)? selectionLabel;
  final void Function(SetState)? onSetMenu;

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
    final unit = widget.unit;

    final working = block.workingSets;
    final doneWorking = working.where((s) => s.done).length;
    final allDone = working.isNotEmpty && doneWorking == working.length;
    final top = liveTopOf(block);
    final containsLive =
        widget.liveSetId != null &&
        block.allSets.any((s) => s.id == widget.liveSetId);
    final showSets = block.expanded || containsLive;
    _setEntrances.build([
      for (final s in block.allSets) s.id,
    ], entering: showSets);
    final typed = block.allSets.any((set) => set.catalog != null);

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

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(AppRadius.control),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // ── Header ─────────────────────────────────────────────────────
          Semantics(
            expanded: showSets,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: containsLive
                  ? null
                  : () {
                      commitPendingInput();
                      setState(() => block.expanded = !block.expanded);
                    },
              onLongPress: widget.onLongPressHeader,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 4, 12),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final stacked =
                        constraints.maxWidth - 128 <
                        MediaQuery.textScalerOf(context).scale(16) * 8;
                    final badge = Container(
                      key: ValueKey('block-badge-${ex.id}'),
                      constraints: const BoxConstraints(
                        minWidth: 40,
                        minHeight: 40,
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      decoration: BoxDecoration(
                        color: allDone ? tokens.accent : tokens.surface2,
                        borderRadius: BorderRadius.circular(AppRadius.control),
                      ),
                      alignment: Alignment.center,
                      // The all-done badge is one of the live page's four
                      // accent marks, filled like a logged set's ring; the
                      // count stays neutral.
                      child: allDone
                          ? AlkionIcon(
                              AlkionGlyph.check,
                              size: 18,
                              color: tokens.accentInk,
                            )
                          : Text(
                              '$doneWorking/${working.length}',
                              maxLines: 1,
                              softWrap: false,
                              style: WorkoutType.mono(
                                size: 13,
                                weight: FontWeight.w500,
                                color: tokens.dim,
                              ),
                            ),
                    );
                    final labels = Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        FitLabel(
                          key: ValueKey('block-title-${ex.id}'),
                          typed
                              ? (block.catalogSelection ??
                                        block.allSets
                                            .firstWhere(
                                              (s) => s.catalog != null,
                                            )
                                            .catalog!
                                            .selection)
                                    .displayLabel
                              : ex.name,
                          maxLines: stacked ? 5 : 2,
                          style: WorkoutType.body(
                            size: 16,
                            weight: FontWeight.w500,
                            color: tokens.text,
                          ),
                        ),
                        const SizedBox(height: 4),
                        FitLabel(
                          typed
                              ? (block.catalogSelection ??
                                        block.allSets
                                            .firstWhere(
                                              (s) => s.catalog != null,
                                            )
                                            .catalog!
                                            .selection)
                                    .contextLabel
                              : subLabel,
                          maxLines: 3,
                          style: WorkoutType.body(size: 12, color: tokens.dim),
                        ),
                        if (!typed && top.topKg > 0) ...[
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Flexible(
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: Text.rich(
                                    TextSpan(
                                      children: [
                                        TextSpan(
                                          text: unit.fmtWt(top.topKg),
                                          style: WorkoutType.mono(
                                            size: 14,
                                            weight: FontWeight.w500,
                                            color: tokens.text,
                                          ),
                                        ),
                                        TextSpan(
                                          text: unit.uLabel,
                                          style: WorkoutType.mono(
                                            size: 12,
                                            color: tokens.dim,
                                          ),
                                        ),
                                      ],
                                    ),
                                    maxLines: 1,
                                    softWrap: false,
                                  ),
                                ),
                              ),
                              if (top.isPr) ...[
                                const SizedBox(width: 8),
                                const PRBadge(small: true),
                              ],
                            ],
                          ),
                        ],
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
                          Row(children: [badge, const Spacer(), controls]),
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
                        badge,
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
          Fold(
            open: showSets,
            maintainState: true,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final s in block.allSets)
                    _setWidget(
                      block,
                      s,
                      top,
                      topSetIdOf(block, top.topKg),
                      tokens,
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _setWidget(
    BlockState block,
    SetState s,
    ({double topKg, bool isPr}) top,
    String? topSetId,
    WorkoutTokens tokens,
  ) {
    final targetRange = block.targetRepRange;
    final workIdx = s.isWarmup ? -1 : block.workingSets.indexOf(s) + 1;
    final Widget child;
    if (s.id == widget.liveSetId) {
      final card = LiveSetCard(
        key: ValueKey('live-${s.id}'),
        set: s,
        exercise: block.exercise,
        workIndex: workIdx,
        lastTop: block.lastTop,
        lastTopUnavailable: block.lastTopUnavailable,
        now: widget.now,
        unit: widget.unit,
        showRir: widget.showRir,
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
        onChanged: () => widget.onSetChanged(block, s),
        onMarkNotDone: () => widget.onMarkNotDone(block, s),
        valuesEditor: s.catalog == null
            ? null
            : widget.valuesEditorBuilder?.call(s),
        reference: s.catalog == null
            ? null
            : _presentReference(widget.referenceBuilder?.call(s)),
        selectionLabel: s.catalog == null
            ? null
            : widget.selectionLabel?.call(s),
        onMenu: _canOpenSetMenu ? () => _openSetMenu(block, s) : null,
      );
      child = widget.liveCardKey == null
          ? card
          : KeyedSubtree(key: widget.liveCardKey, child: card);
    } else {
      final catalogTop = catalogTopForSet(block, s);
      final isLiveTop = s.catalog == null
          ? s.id == topSetId
          : s.id == catalogTop.id;
      final isLivePr = s.catalog == null
          ? isLiveTop && top.isPr
          : catalogTop.isPr;
      final showRirPrompt = widget.showRir && s.id == widget.rirPromptSetId;
      final variantLabel = s.catalog == null
          ? null
          : widget.selectionLabel?.call(s);
      final canOpenMenu = _canOpenSetMenu;
      // The line is kept while everything it shows is unchanged, so a block
      // rebuilt for one set leaves its other lines alone. Its callbacks read
      // the current widget's.
      child = KeepBuilt(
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
          canOpenMenu,
        ],
        builder: (context) => SetLine(
          set: s,
          workIndex: workIdx,
          unit: widget.unit,
          isLiveTop: isLiveTop,
          isLivePr: isLivePr,
          showRir: widget.showRir,
          showRirPrompt: showRirPrompt,
          onTap: () {
            commitPendingInput();
            widget.onFocusSet(block, s);
          },
          onMenu: canOpenMenu ? () => _openSetMenu(block, s) : null,
          onRir: (v) => widget.onRir(block, s, v),
          variantLabel: variantLabel,
        ),
      );
    }
    return LiveEntrance(
      key: ValueKey(s.id),
      claim: () => _setEntrances.claim(s.id),
      child: child,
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

  bool get _canOpenSetMenu =>
      widget.onSetMenu != null || widget.onRemoveSet != null;

  Future<void> _openSetMenu(BlockState block, SetState set) async {
    commitPendingInput();
    if (widget.onSetMenu != null) {
      widget.onSetMenu!(set);
      return;
    }
    final l = AppLocalizations.of(context);
    final remove = await showWActionSheet<bool>(
      context,
      title: set.isWarmup
          ? l.sessionLiveWarmup
          : l.sessionLiveSet(block.workingSets.indexOf(set) + 1),
      actions: [
        WSheetAction(
          label: l.commonDelete,
          value: true,
          icon: AlkionGlyph.delete,
          destructive: true,
        ),
      ],
    );
    if (remove != true || !mounted) return;
    if (await confirmRemoveSessionSet(context, set) && mounted) {
      widget.onRemoveSet?.call(block, set);
    }
  }
}

/// The one set the live block marks as its top set: among done working sets
/// at [topKg], the most reps wins, then the earliest set. Null when nothing is
/// logged. Display only: finishing the workout does not flag a top set by
/// this rule.
@visibleForTesting
String? topSetIdOf(BlockState block, double topKg) {
  if (topKg <= 0) return null;
  SetState? best;
  for (final s in block.workingSets) {
    if (!s.done || s.weightKg != topKg) continue;
    if (best == null || s.reps > best.reps) best = s;
  }
  return best?.id;
}
