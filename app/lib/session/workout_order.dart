import 'dart:math';

import '../domain/catalog_execution.dart';
import '../domain/supersets.dart';
import 'active_session_controller.dart';

/// The one order of a live workout, and the rounds it runs by (supersets and
/// drop sets S6, S7). The screen, the live part, the Next line, the
/// notification and the rest read it; Finish does not: it numbers sets
/// exercise by exercise.
///
/// The functions that change rounds change only `BlockState.supersetId`,
/// `SetState.round`, the place of a block and, in [tidySupersets], whether it
/// is expanded. They never touch a value or a log.

/// What one tap on the log bar logs: a warm-up, a working set's own values,
/// or one drop.
final class WorkoutPart {
  const WorkoutPart._({
    required this.group,
    required this.block,
    required this.set,
    required this.setNumber,
    this.round,
    this.drop,
    this.dropNumber,
  });

  /// The exercises done in turns with [block], in order: a superset, or
  /// [block] alone.
  final List<BlockState> group;
  final BlockState block;

  /// The set logged, or the set [drop] belongs to.
  final SetState set;

  /// The place of [set] among its exercise's working sets, or among its
  /// warm-ups, from 1.
  final int setNumber;

  /// The round of [group], counted from 1 over the rounds that exist; null
  /// for a warm-up. Outside a superset each working set is a round.
  final int? round;

  /// The drop logged, and its place in its set from 1; both null otherwise.
  final DropState? drop;
  final int? dropNumber;

  /// The ID that a tap, the draft, the rest and Undo know the part by.
  String get id => drop?.id ?? set.id;
  bool get done => drop?.done ?? set.done;
  bool get isWarmup => set.isWarmup;
  bool get inSuperset => group.length > 1;

  /// The part's own values as the evidence of a set without drops, for its
  /// text and its editor; null for a set without catalog data.
  CatalogSetEvidence? get evidence =>
      drop == null ? set.catalog : set.catalog?.withMetrics(drop!.metrics);

  /// Whether the part can be logged as it stands.
  bool get loggable => evidence?.validForLogging ?? true;

  /// Whether both parts are in one round of one group.
  bool sameRound(WorkoutPart other) =>
      round != null &&
      round == other.round &&
      identical(group.first, other.group.first);
}

/// [blocks] as the workout shows them: each superset as one group, every
/// other exercise alone.
List<List<BlockState>> exerciseGroups(List<BlockState> blocks) {
  if (blocks.every((block) => block.supersetId == null)) {
    return [
      for (final block in blocks) [block],
    ];
  }
  final supersets = readSupersets(
    blocks,
    block: (BlockState block) => block,
    supersetId: (block) => block.supersetId,
  ).byBlock;
  return [
    for (final block in blocks)
      if (supersets[block]?.blocks case final group?) ...[
        if (identical(group.first, block)) group,
      ] else
        [block],
  ];
}

/// The group of [blocks] that holds [block], or [block] alone.
List<BlockState> exerciseGroupOf(List<BlockState> blocks, BlockState block) =>
    exerciseGroups(
      blocks,
    ).where((group) => group.contains(block)).firstOrNull ??
    [block];

/// Every part of the workout in the order it is done: group by group, first
/// the warm-ups of each exercise, then round by round every exercise's set,
/// each followed by its drops. Without supersets and drops this is exercise
/// by exercise, warm-ups before working sets.
Iterable<WorkoutPart> workoutOrder(List<BlockState> blocks) sync* {
  for (final group in exerciseGroups(blocks)) {
    for (final block in group) {
      for (final (i, set) in block.warmupSets.indexed) {
        yield WorkoutPart._(
          group: group,
          block: block,
          set: set,
          setNumber: i + 1,
        );
      }
    }
    if (group.length == 1) {
      for (final (i, set) in group.single.workingSets.indexed) {
        yield* _setParts(group, group.single, set, i + 1, i + 1);
      }
      continue;
    }
    for (final (number, round) in _roundsOf(group).indexed) {
      for (final block in group) {
        for (final (i, set) in block.workingSets.indexed) {
          if (set.round != round) continue;
          yield* _setParts(group, block, set, i + 1, number + 1);
        }
      }
    }
  }
}

Iterable<WorkoutPart> _setParts(
  List<BlockState> group,
  BlockState block,
  SetState set,
  int setNumber,
  int round,
) sync* {
  yield WorkoutPart._(
    group: group,
    block: block,
    set: set,
    setNumber: setNumber,
    round: round,
  );
  for (final (i, drop) in set.drops.indexed) {
    yield WorkoutPart._(
      group: group,
      block: block,
      set: set,
      setNumber: setNumber,
      round: round,
      drop: drop,
      dropNumber: i + 1,
    );
  }
}

/// The round numbers [group]'s working sets hold, ascending. They may have
/// gaps where a round was deleted.
List<int> _roundsOf(List<BlockState> group) => {
  for (final block in group)
    for (final set in block.workingSets)
      if (set.round case final round?) round,
}.toList()..sort();

/// The first round of [group] that has a set with something open.
int? _currentRound(List<BlockState> group) => {
  for (final block in group)
    for (final set in block.workingSets)
      if (!set.complete) set.round!,
}.fold<int?>(null, (first, round) => first == null ? round : min(first, round));

/// A round after every round of [group].
int newRound(List<BlockState> group) => (_roundsOf(group).lastOrNull ?? -1) + 1;

/// The round of a set added to [block] alone: the first one after the
/// exercise's last set, else a new one. Without a set of its own the exercise
/// joins the current round.
int roundForAddedSet(List<BlockState> group, BlockState block) {
  final last = block.workingSets.lastOrNull?.round;
  if (last == null) return _currentRound(group) ?? newRound(group);
  return _roundsOf(group).where((round) => round > last).firstOrNull ??
      newRound(group);
}

/// A working set deleted from [block], and its place there.
typedef RemovedSet = ({BlockState block, SetState set, int index});

/// Where a deleted set of [block] comes back among its working sets: into its
/// round, or into a new last round when the exercise has a set there by then.
int placeRestoredSet(
  List<BlockState> group,
  BlockState block,
  SetState restored,
) {
  final round = restored.round;
  if (round == null || block.workingSets.any((set) => set.round == round)) {
    restored.round = newRound(group);
    return block.workingSets.length;
  }
  final next = block.workingSets.indexWhere((set) => set.round! > round);
  return next < 0 ? block.workingSets.length : next;
}

/// Brings [blocks] to what the order relies on: an ID that forms no superset
/// is cleared, only the sets of a superset hold a round, one per exercise and
/// ascending (else its sets take their positions), and the exercises of a
/// superset are open or closed together. A workout that is so already, and
/// every workout without a superset, stays as it is.
void tidySupersets(List<BlockState> blocks) {
  for (final group in exerciseGroups(blocks)) {
    if (group.length == 1) {
      group.single.supersetId = null;
      for (final set in group.single.workingSets) {
        set.round = null;
      }
      continue;
    }
    final expanded = group.any((block) => block.expanded);
    for (final block in group) {
      block.expanded = expanded;
      var last = -1;
      final ordered = block.workingSets.every((set) {
        final round = set.round ?? -1;
        final after = round > last;
        last = round;
        return after;
      });
      if (!ordered) _numberByPosition(block);
    }
  }
}

void _numberByPosition(BlockState block) {
  for (final (i, set) in block.workingSets.indexed) {
    set.round = i;
  }
}

/// Adds [added] at the end of [anchor]'s superset, or makes one of the two
/// under [newId]. It leaves its own superset first.
///
/// Its next open set goes into the current round, or a new one when nothing
/// is open. The sets after it follow round by round and its earlier ones go
/// into the rounds before; when those are too few, the superset's own rounds
/// move later. [removed], a working set deleted from one of the exercises that
/// Undo may still bring back, moves with them; when its round no longer exists
/// it gets one of its own at its place, which stays empty without the Undo.
void addToSuperset(
  List<BlockState> blocks,
  BlockState anchor,
  BlockState added, {
  required String newId,
  RemovedSet? removed,
}) {
  takeOutOfSuperset(blocks, added);
  final group = exerciseGroupOf(blocks, anchor);
  if (group.length == 1) {
    anchor.supersetId = newId;
    _numberByPosition(anchor);
    if (identical(removed?.block, anchor)) removed!.set.round = null;
  }
  if (identical(removed?.block, added)) removed!.set.round = null;
  final sets = [
    for (final block in group) ...block.workingSets,
    if (removed != null) removed.set,
  ];
  // Without gaps, so the joining sets meet the rounds that exist.
  final rounds = _roundsOf(group);
  for (final set in sets) {
    final round = rounds.indexOf(set.round ?? -1);
    set.round = round < 0 ? null : round;
  }
  final current = _currentRound(group) ?? rounds.length;
  final open = added.workingSets.indexWhere((set) => !set.complete);
  final before = open < 0 ? added.workingSets.length : open;
  for (final set in sets) {
    if (set.round case final round?) {
      set.round = round + max(0, before - current);
    }
  }
  for (final (i, set) in added.workingSets.indexed) {
    set.round = i + max(0, current - before);
  }
  blocks.remove(added);
  added.supersetId = anchor.supersetId;
  blocks.insert(blocks.indexOf(group.last) + 1, added);
  tidySupersets(blocks);
  if (removed != null && removed.set.round == null) {
    _keepPlace(exerciseGroupOf(blocks, anchor), removed);
  }
}

/// Gives [removed] a round between its neighbours, moving the later rounds of
/// [group] by one; after the last set of its exercise, the next round there is.
void _keepPlace(List<BlockState> group, RemovedSet removed) {
  final (:block, :set, :index) = removed;
  if (index >= block.workingSets.length) {
    set.round = roundForAddedSet(group, block);
    return;
  }
  final round = block.workingSets[index].round!;
  for (final member in group) {
    for (final other in member.workingSets) {
      if (other.round! >= round) other.round = other.round! + 1;
    }
  }
  set.round = round;
}

/// Takes [block] out of its superset, to just below it. A superset of two
/// ends instead, with both exercises in their places.
void takeOutOfSuperset(List<BlockState> blocks, BlockState block) {
  final group = exerciseGroupOf(blocks, block);
  if (group.length == 1) return;
  block.supersetId = null;
  if (group.length > 2) {
    blocks.remove(block);
    final last = group.lastWhere((member) => !identical(member, block));
    blocks.insert(blocks.indexOf(last) + 1, block);
  }
  tidySupersets(blocks);
}

/// Ends the superset of [block]: its exercises stay in their places.
void endSuperset(List<BlockState> blocks, BlockState block) {
  for (final member in exerciseGroupOf(blocks, block)) {
    member.supersetId = null;
  }
  tidySupersets(blocks);
}
