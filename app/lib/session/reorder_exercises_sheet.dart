import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/alkion_icon.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import '../theme/typography.dart';
import '../widgets/fit_label.dart';
import '../widgets/section_label.dart';
import 'active_session_controller.dart';
import '../widgets/w_sheet.dart';

/// Drag-and-drop reordering of the workout's exercises, as a sheet of
/// compact, equal-height rows (name + progress). Each row drags by its handle
/// or by a long press anywhere on it; every drop applies to the live workout
/// at once via [ActiveSessionController.moveGroupTo].
///
/// A superset has a row of its own over its exercises: that handle moves all
/// of it, and its exercises move only inside it
/// ([ActiveSessionController.moveBlockTo]; supersets and drop sets S12). All
/// of them are rows of one list, because the list below cannot move a
/// superset up past one exercise when it is one tall item.
///
/// Reordering happens here rather than on the exercise cards themselves
/// because an expanded card (live set, rulers) can be many times taller than
/// its neighbours, and Flutter's reorderable list cannot reliably move a tall
/// item past short ones.
Future<void> showReorderExercisesSheet(
  BuildContext context, {
  required ActiveSessionController controller,
}) {
  return showWSheet<void>(
    context,
    builder: (_) => _ReorderExercisesSheet(controller: controller),
  );
}

/// A row: an exercise, or with a null [block] the heading of a superset.
typedef _Entry = ({List<BlockState> group, BlockState? block});

class _ReorderExercisesSheet extends StatelessWidget {
  const _ReorderExercisesSheet({required this.controller});

  final ActiveSessionController controller;

  /// Applies a drop of the row at [from] at its final index [to].
  void _move(List<_Entry> entries, int from, int to) {
    final (:group, :block) = entries[from];
    final alone = group.length == 1;
    if (!alone && block != null) {
      // Past either end of its superset it stays the first or the last.
      final place = group.indexOf(block);
      final first = controller.draft.blocks.indexOf(group.first);
      final at = (place + to - from).clamp(0, group.length - 1);
      return controller.moveBlockTo(first + place, first + at);
    }
    final groups = [
      for (final (i, entry) in entries.indexed)
        if (i == 0 || !identical(entry.group, entries[i - 1].group))
          entry.group,
    ];
    final at = groups.indexOf(group);
    // Down over its own exercises is one place down.
    if (!alone && to > from && to - from <= group.length) {
      return controller.moveGroupTo(at, at + 1);
    }
    // Among the exercises of another superset it goes past all of it.
    final above = [...entries]..removeAt(from);
    final below = above.skip(to).map((entry) => entry.group).toSet();
    above.length = to;
    final passed = above.map((entry) => entry.group).toSet();
    controller.moveGroupTo(
      at,
      groups
          .where(
            (other) =>
                !identical(other, group) &&
                (to > from ? passed.contains(other) : !below.contains(other)),
          )
          .length,
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final l = AppLocalizations.of(context);
    final maxHeight = MediaQuery.of(context).size.height * 0.75;

    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(0, 8, 0, 12),
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: ListenableBuilder(
          listenable: controller,
          builder: (context, _) {
            final entries = <_Entry>[
              for (final group in controller.groups) ...[
                if (group.length > 1) (group: group, block: null),
                for (final block in group) (group: group, block: block),
              ],
            ];
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 8, 18, 6),
                  child: FitLabel(
                    l.sessionReorderExercises,
                    maxLines: 2,
                    style: WorkoutType.display(
                      size: 22,
                      weight: FontWeight.w500,
                      color: tokens.text,
                    ),
                  ),
                ),
                Flexible(
                  child: ReorderableListView.builder(
                    shrinkWrap: true,
                    buildDefaultDragHandles: false,
                    itemCount: entries.length,
                    onReorderStart: (_) => HapticFeedback.mediumImpact(),
                    // onReorderItem already reports the final index.
                    onReorderItem: (from, to) => _move(entries, from, to),
                    proxyDecorator: (child, index, animation) => Material(
                      color: Colors.transparent,
                      elevation: 6,
                      shadowColor: Colors.black,
                      child: child,
                    ),
                    itemBuilder: (context, i) {
                      final (:group, :block) = entries[i];
                      return block == null
                          ? _SupersetRow(
                              key: ValueKey(ObjectKey(group.first)),
                              group: group,
                              index: i,
                            )
                          : _Row(
                              key: ObjectKey(block),
                              block: block,
                              group: group,
                              index: i,
                              tokens: tokens,
                              l: l,
                            );
                    },
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// The grip that drags the row [index].
class _Handle extends StatelessWidget {
  const _Handle({super.key, required this.index, required this.name});

  final int index;
  final String name;

  @override
  Widget build(BuildContext context) => Semantics(
    // No tap action: the list supplies the move actions.
    label: '${AppLocalizations.of(context).sessionReorderExercises}: $name',
    excludeSemantics: true,
    child: ReorderableDragStartListener(
      index: index,
      child: SizedBox(
        width: 48,
        height: 48,
        child: AlkionIcon(
          AlkionGlyph.reorder,
          size: 22,
          color: context.tokens.dim,
        ),
      ),
    ),
  );
}

/// The row over the exercises of a superset. It names them, because it is
/// dragged without their rows.
class _SupersetRow extends StatelessWidget {
  const _SupersetRow({super.key, required this.group, required this.index});

  final List<BlockState> group;
  final int index;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final names = [for (final block in group) block.exercise.name].join(', ');
    return ReorderableDelayedDragStartListener(
      index: index,
      child: Container(
        constraints: const BoxConstraints(minHeight: 56),
        color: tokens.surface,
        padding: const EdgeInsets.only(left: 18, right: 4),
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SectionLabel(label: AppLocalizations.of(context).superset),
                  FitLabel(
                    names,
                    maxLines: 1,
                    minScale: 1,
                    style: WorkoutType.body(size: 12, color: tokens.dim),
                  ),
                ],
              ),
            ),
            _Handle(
              key: const Key('reorder-handle-superset'),
              index: index,
              name: names,
            ),
          ],
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    super.key,
    required this.block,
    required this.group,
    required this.index,
    required this.tokens,
    required this.l,
  });

  final BlockState block;

  /// The exercises done in turns with [block], or [block] alone.
  final List<BlockState> group;
  final int index;
  final WorkoutTokens tokens;
  final AppLocalizations l;

  @override
  Widget build(BuildContext context) {
    final done = block.workingSets.where((s) => s.done).length;
    final total = block.workingSets.length;
    return ReorderableDelayedDragStartListener(
      index: index,
      child: Container(
        constraints: const BoxConstraints(minHeight: 56),
        color: tokens.surface,
        // Inside its superset it stands under the heading.
        padding: EdgeInsets.only(left: group.length > 1 ? 34 : 18, right: 4),
        child: Row(
          children: [
            Expanded(
              child: FitLabel(
                block.exercise.name,
                maxLines: 2,
                style: WorkoutType.body(
                  size: 15,
                  weight: FontWeight.w500,
                  color: tokens.text,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '$done/$total',
              style: WorkoutType.mono(
                size: 12,
                weight: FontWeight.w500,
                color: total > 0 && block.workingSets.every((s) => s.complete)
                    ? tokens.accentText
                    : tokens.dim,
              ),
            ),
            _Handle(
              key: ValueKey('reorder-handle-${block.exercise.id}'),
              index: index,
              name: block.exercise.name,
            ),
          ],
        ),
      ),
    );
  }
}
