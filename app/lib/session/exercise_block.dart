import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../domain/catalog_execution.dart';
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
        candidateSelection.setupKey != selection.setupKey) {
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

/// Logged work always asks for confirmation before explicit deletion: a
/// logged set, a set with a logged drop, or with [drop] that drop alone.
Future<bool> confirmRemoveSessionSet(
  BuildContext context,
  SetState set, {
  DropState? drop,
}) async {
  if (!(drop?.done ?? hasLoggedPart(set))) return true;
  final l = AppLocalizations.of(context);
  return await showWConfirm(
        context,
        title: drop == null
            ? l.sessionRemoveSetTitle
            : l.sessionRemoveDropTitle,
        message: drop == null
            ? l.sessionRemoveSetMessage
            : l.sessionRemoveDropMessage,
        confirmLabel: l.commonRemove,
        destructive: true,
      ) ==
      true;
}

/// Whether [set] itself or one of its drops is logged.
bool hasLoggedPart(SetState set) => set.done || set.drops.any((d) => d.done);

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

  /// Records the items of one build, in order. An item seen first in a later
  /// build is to enter, or with [isNew] one it is true for.
  void build(
    Iterable<T> items, {
    bool entering = true,
    bool Function(T)? isNew,
  }) {
    final current = items.toSet();
    _seen.retainAll(current);
    _toEnter.retainAll(current);
    for (final item in current) {
      if (_seen.add(item) && entering && (isNew?.call(item) ?? _built)) {
        _toEnter.add(item);
      }
    }
    _built = true;
  }

  /// Whether [item] still has its entrance to play; true once at most.
  bool claim(T item) => _toEnter.remove(item);
}

/// What the live workout does with the drops of a set (supersets and drop
/// sets S9): the calls of [ExerciseBlock] for a set, for one of its drops.
class LiveDrops {
  const LiveDrops({
    required this.changes,
    required this.canAdd,
    required this.onAdd,
    required this.onFocus,
    required this.onMarkNotDone,
    required this.onRemove,
    required this.valuesEditorBuilder,
  });

  /// Fires when a drop's values may have changed. An open drop that nobody
  /// touched follows the part before it, so its row listens itself and a
  /// ruler that moves rebuilds no exercise.
  final Listenable changes;

  /// Whether the open part of this set offers "Add drop".
  final bool Function(SetState) canAdd;
  final void Function(BlockState, SetState) onAdd;
  final void Function(BlockState, SetState, DropState) onFocus;
  final void Function(BlockState, SetState, DropState) onMarkNotDone;

  /// "Delete drop", after a logged drop was confirmed.
  final void Function(BlockState, SetState, DropState) onRemove;
  final Widget Function(SetState, DropState) valuesEditorBuilder;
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
/// beside a fold (plan 2026-12-18 D8, D10, D11). A set's drops are rows
/// under it that open and close in the same way.
///
/// A superset takes one of these per exercise and arranges their headers and
/// sets by round itself (`SupersetSection`).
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
    this.drops,
  });

  final bool showRir, showRepRange;
  final BlockState block;
  final UnitService unit;

  /// The current time, which the live card's last-session reference counts
  /// days from.
  final DateTime now;

  /// The id of the part the log bar acts on: a set, or a drop. When it
  /// belongs to this block that part carries the rail and, while
  /// [liveSetOpen], shows its editor.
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

  /// What the drops of its sets do; null shows none.
  final LiveDrops? drops;

  /// Whether the exercise is named by its catalog selection.
  bool get typed => block.allSets.any((set) => set.catalog != null);

  /// The selection the header names and shows the artwork of.
  CatalogSelectionEvidence? get selection =>
      block.catalogSelection ??
      block.allSets
          .where((s) => s.catalog != null)
          .firstOrNull
          ?.catalog!
          .selection;

  String get name => typed ? selection!.displayLabel : block.exercise.name;

  /// Opens or closes the sets: a tap on a header.
  void toggle() {
    commitPendingInput();
    onSetExpanded?.call(block, !block.expanded);
  }

  /// The rows of [set]: its own and one per drop.
  List<Widget> rowsOf(
    SetState set,
    LiveEntrances<String> entrances, {
    int? round,
    bool inSuperset = false,
  }) {
    final workIndex = set.isWarmup ? -1 : block.workingSets.indexOf(set) + 1;
    return [
      for (final drop in [null, if (drops != null) ...set.drops])
        LiveEntrance(
          key: ValueKey(drop?.id ?? set.id),
          claim: () => entrances.claim(drop?.id ?? set.id),
          child: LivePartRow(
            exercise: this,
            set: set,
            drop: drop,
            workIndex: workIndex,
            round: round,
            inSuperset: inSuperset,
          ),
        ),
    ];
  }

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
    final block = widget.block;
    // Any exercise can be closed, the one holding the live set included
    // (plan 2026-12-18 D7): the controller opens the exercise the workout
    // moves on to.
    final showSets = block.expanded;
    _setEntrances.build([
      for (final s in block.allSets) ...[s.id, for (final d in s.drops) d.id],
    ], entering: showSets);

    // A section on the page, not a card: the header row, its sets and a
    // hairline that closes it, with no fill, so the page's background shows
    // through. The rows bleed to the screen edges; their content keeps the
    // 16dp inset.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // ── Header ─────────────────────────────────────────────────────
        ExerciseHeader(
          exercise: widget,
          expanded: showSets,
          onTap: () {
            widget.toggle();
            if (widget.onSetExpanded == null) {
              setState(() => block.expanded = !block.expanded);
            }
          },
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
              children: [
                for (final s in block.allSets)
                  ...widget.rowsOf(s, _setEntrances),
              ],
            ),
          ),
        ),
        // ── Rule ───────────────────────────────────────────────────────
        Padding(
          key: ValueKey('block-rule-${block.exercise.id}'),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: ColoredBox(
            color: tokens.lineSection,
            child: const SizedBox(height: 1),
          ),
        ),
      ],
    );
  }
}

/// The header row of [exercise]: its artwork, name, count and context, and
/// its menu.
class ExerciseHeader extends StatefulWidget {
  const ExerciseHeader({
    super.key,
    required this.exercise,
    required this.onTap,
    this.expanded,
  });

  final ExerciseBlock exercise;

  /// Whether the exercise's sets show. Null for an exercise of a superset,
  /// whose own header has the chevron and says so: the row then opens and
  /// closes the superset on a tap, and is text to a screen reader.
  final bool? expanded;
  final VoidCallback onTap;

  @override
  State<ExerciseHeader> createState() => _ExerciseHeaderState();
}

class _ExerciseHeaderState extends State<ExerciseHeader> {
  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final l = AppLocalizations.of(context);
    final exercise = widget.exercise;
    final block = exercise.block;
    final ex = block.exercise;
    final resolved = block.resolved;
    final expanded = widget.expanded;
    final working = block.workingSets;
    final doneWorking = working.where((s) => s.done).length;
    final allDone = working.isNotEmpty && working.every((s) => s.complete);
    final typed = exercise.typed;
    final selection = exercise.selection;

    final prescription = formatPrescription(
      workSets: resolved.workSets,
      reps: qualifiedRepPair(resolved.repLow, resolved.repHigh),
      rirLow: exercise.showRir && resolved.hasRirTarget
          ? resolved.rirLow
          : null,
      rirHigh: exercise.showRir && resolved.hasRirTarget
          ? resolved.rirHigh
          : null,
      unavailable: l.trainingUnavailable,
    );
    final subLabel =
        '$prescription${resolved.rirUnavailable ? ' · ${l.trainingRirUnavailable}' : ''}';

    // One node: the name, the context, the count (or all done) and
    // whether the sets show. The artwork is decorative and part of the
    // tap and the long press.
    return Semantics(
      container: expanded == null,
      expanded: expanded,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: expanded == null,
        onTap: widget.onTap,
        onLongPress: exercise.onLongPressHeader,
        child: Padding(
          padding: expanded == null
              ? const EdgeInsets.fromLTRB(16, 4, 4, 4)
              : const EdgeInsets.fromLTRB(16, 12, 4, 12),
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
              final nameKey = ValueKey('block-title-${ex.id}');
              final nameStyle = WorkoutType.body(
                size: 16,
                weight: FontWeight.w500,
                color: tokens.text,
              );
              final contextText = typed ? selection!.contextLabel : subLabel;
              final labels = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (expanded == null)
                    WholeName(
                      key: nameKey,
                      exercise.name,
                      maxLines: 5,
                      style: nameStyle,
                    )
                  else
                    FitLabel(
                      key: nameKey,
                      exercise.name,
                      maxLines: stacked ? 5 : 2,
                      style: nameStyle,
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
                  if (expanded != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: 14,
                        horizontal: 4,
                      ),
                      // Down when closed, turning up with the sets.
                      child: FoldChevron(
                        open: expanded,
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
                      onTap: () =>
                          widget.exercise.onMenu(widget.exercise.block),
                      child: IconButton(
                        key: ValueKey('block-menu-${ex.id}'),
                        onPressed: () =>
                            widget.exercise.onMenu(widget.exercise.block),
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
    );
  }
}

/// One part of the live workout: a set of [exercise], or a [drop] of it. It
/// is a row (or, while it is the open part, its title row) over the fold that
/// holds the open part's editor. The shape is the same for every part and
/// every state, so one that opens or closes keeps its fold and moves on it.
class LivePartRow extends StatefulWidget {
  const LivePartRow({
    super.key,
    required this.exercise,
    required this.set,
    required this.drop,
    required this.workIndex,
    required this.round,
    required this.inSuperset,
  });

  /// The exercise, with what its sets do and show.
  final ExerciseBlock exercise;
  final SetState set;
  final DropState? drop;

  /// 1-based working-set index; -1 for warm-ups.
  final int workIndex;

  /// The round as the superset numbers it; null for a warm-up.
  final int? round;

  /// In a superset the part names its exercise.
  final bool inSuperset;

  @override
  State<LivePartRow> createState() => _LivePartRowState();
}

class _LivePartRowState extends State<LivePartRow> {
  String get _id => widget.drop?.id ?? widget.set.id;

  @override
  Widget build(BuildContext context) {
    final exercise = widget.exercise;
    final live = _id == exercise.liveSetId;
    final open = live && exercise.liveSetOpen;
    return Stack(
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            open ? _title(context) : _line(context, live: live),
            // Closed, the fold keeps the editor it last held until it
            // has folded, then drops it: no ruler stays mounted in a
            // closed set.
            Fold(open: open, child: open ? _editor() : null),
          ],
        ),
        if (live)
          Positioned.fill(
            child: exercise.liveCardKey == null
                ? const LiveSetRail()
                : KeyedSubtree(
                    key: exercise.liveCardKey,
                    child: const LiveSetRail(),
                  ),
          ),
      ],
    );
  }

  /// What a screen reader hears before the set in a superset.
  List<String> _place(BuildContext context) => [
    if (widget.round case final round?)
      AppLocalizations.of(context).sessionRound(round),
    if (widget.inSuperset) widget.exercise.name,
  ];

  Widget _artwork(CatalogSelectionEvidence? selection) => KeepBuilt(
    inputs: [selection],
    builder: (_) => SlotThumbnail(
      selection: selection,
      width: partLeadWidth,
      height: partLeadWidth + 2,
    ),
  );

  CatalogSelectionEvidence? get _selection =>
      widget.set.catalog?.selection ?? widget.exercise.selection;

  Widget _title(BuildContext context) {
    final exercise = widget.exercise;
    final block = exercise.block, s = widget.set, drop = widget.drop;
    final targetRange = block.targetRepRange;
    return LiveSetTitle(
      set: s,
      drop: drop,
      workIndex: widget.workIndex,
      name: widget.inSuperset ? exercise.name : null,
      artwork: widget.inSuperset ? _artwork(_selection) : null,
      place: _place(context),
      repRange:
          exercise.showRepRange &&
              drop == null &&
              !s.isWarmup &&
              targetRange != null &&
              (s.catalog == null ||
                  s.catalog!.selection.profile.metrics.contains('repetitions'))
          ? (low: targetRange.low, high: targetRange.high)
          : null,
      onClose: exercise.onCloseSet == null
          ? null
          : () {
              // The rulers leave with the editor: settle them first.
              commitPendingInput();
              exercise.onCloseSet!(block, s);
            },
    );
  }

  Widget _editor() {
    final exercise = widget.exercise;
    final block = exercise.block, s = widget.set, drop = widget.drop;
    final drops = exercise.drops;
    final selection = s.catalog?.selection;
    return LiveSetCard(
      key: ValueKey('live-$_id'),
      set: s,
      drop: drop,
      exercise: block.exercise,
      lastTop: block.lastTop,
      lastTopUnavailable: block.lastTopUnavailable,
      now: exercise.now,
      unit: exercise.unit,
      showRir: exercise.showRir,
      onChanged: () => exercise.onSetChanged(block, s),
      onAddDrop: drops == null || !drops.canAdd(s)
          ? null
          : () {
              commitPendingInput();
              drops.onAdd(block, s);
            },
      onMarkNotDone: () {
        commitPendingInput();
        drop == null
            ? exercise.onMarkNotDone(block, s)
            : drops!.onMarkNotDone(block, s, drop);
      },
      onDelete: drop == null && exercise.onRemoveSet == null ? null : _delete,
      valuesEditor: drop == null
          ? exercise.valuesEditorBuilder(s)
          : drops!.valuesEditorBuilder(s, drop),
      reference: drop != null || s.catalog == null
          ? null
          : _presentReference(exercise.referenceBuilder?.call(s)),
      // No earlier session in this set's setup (plan 2026-12-18 D3).
      firstTime:
          selection != null &&
          !block.catalogLastMetrics.containsKey(selection.compatibilityKey),
      selectionLabel: _variantLabel,
    );
  }

  String? get _variantLabel => widget.set.catalog == null
      ? null
      : widget.exercise.selectionLabel?.call(widget.set);

  /// The closed part. The line is kept while everything it shows is
  /// unchanged, so a block rebuilt for one set leaves its other lines alone.
  /// Its callbacks read the current widget's.
  Widget _line(BuildContext context, {required bool live}) {
    final drop = widget.drop;
    if (drop != null) return _dropLine(context, drop, live: live);
    final exercise = widget.exercise;
    final block = exercise.block, s = widget.set;
    final catalogTop = catalogTopForSet(block, s);
    final isLiveTop = s.id == catalogTop.id;
    final isLivePr = catalogTop.isPr;
    final showRirPrompt = exercise.showRir && s.id == exercise.rirPromptSetId;
    final variantLabel = _variantLabel;
    return KeepBuilt(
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
        widget.workIndex,
        widget.round,
        widget.inSuperset ? exercise.name : null,
        exercise.unit,
        exercise.unit.unit,
        isLiveTop,
        isLivePr,
        exercise.showRir,
        showRirPrompt,
        variantLabel,
        live,
      ],
      builder: (context) => widget.inSuperset
          ? SupersetSetLine(
              set: s,
              workIndex: widget.workIndex,
              round: widget.round,
              name: exercise.name,
              artwork: _artwork(_selection),
              isLiveTop: isLiveTop,
              isLivePr: isLivePr,
              showRir: exercise.showRir,
              showRirPrompt: showRirPrompt,
              next: live,
              onTap: _focus,
              onRir: _setRir,
              variantLabel: variantLabel,
            )
          : SetLine(
              set: s,
              workIndex: widget.workIndex,
              isLiveTop: isLiveTop,
              isLivePr: isLivePr,
              showRir: exercise.showRir,
              showRirPrompt: showRirPrompt,
              next: live,
              onTap: _focus,
              onRir: _setRir,
              variantLabel: variantLabel,
            ),
    );
  }

  Widget _dropLine(
    BuildContext context,
    DropState drop, {
    required bool live,
  }) => ListenableBuilder(
    listenable: widget.exercise.drops!.changes,
    builder: (context, _) => KeepBuilt(
      inputs: [
        drop,
        drop.metrics,
        drop.done,
        widget.set.drops.indexOf(drop),
        widget.set.catalog?.selection,
        widget.workIndex,
        ..._place(context),
        live,
      ],
      builder: (context) => DropLine(
        set: widget.set,
        drop: drop,
        workIndex: widget.workIndex,
        place: _place(context),
        next: live,
        onTap: _focus,
      ),
    ),
  );

  void _focus() {
    commitPendingInput();
    final exercise = widget.exercise;
    final drop = widget.drop;
    drop == null
        ? exercise.onFocusSet(exercise.block, widget.set)
        : exercise.drops!.onFocus(exercise.block, widget.set, drop);
  }

  void _setRir(int? value) =>
      widget.exercise.onRir(widget.exercise.block, widget.set, value);

  /// A builder's "nothing" (an empty `SizedBox`) counts as no reference, so
  /// the card does not keep a gap for it.
  static Widget? _presentReference(Widget? reference) =>
      reference is SizedBox &&
          reference.child == null &&
          (reference.width ?? 0) == 0 &&
          (reference.height ?? 0) == 0
      ? null
      : reference;

  /// "Delete set" and "Delete drop": a logged one is confirmed first; the
  /// owner removes it and offers Undo.
  Future<void> _delete() async {
    commitPendingInput();
    final drop = widget.drop;
    if (!await confirmRemoveSessionSet(context, widget.set, drop: drop) ||
        !mounted) {
      return;
    }
    final exercise = widget.exercise;
    drop == null
        ? exercise.onRemoveSet?.call(exercise.block, widget.set)
        : exercise.drops!.onRemove(exercise.block, widget.set, drop);
  }
}
