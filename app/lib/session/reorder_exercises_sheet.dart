import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../domain/superset_list.dart';
import '../theme/alkion_icon.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import '../theme/typography.dart';
import '../widgets/fit_label.dart';
import '../widgets/section_label.dart';
import 'active_session_controller.dart';
import 'set_line.dart' show WholeName;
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

class _ReorderExercisesSheet extends StatelessWidget {
  const _ReorderExercisesSheet({required this.controller});

  final ActiveSessionController controller;

  /// Applies a drop of the row at [from] at its final index [to].
  void _move(SupersetList<BlockState> order, int from, int to) {
    final (:entry, :item) = order.rows[from];
    final moved = order.moveRow(from, to).entries;
    if (entry.isSuperset && item != null) {
      final blocks = [for (final entry in moved) ...entry.items];
      controller.moveBlockTo(
        controller.draft.blocks.indexOf(item),
        blocks.indexOf(item),
      );
    } else {
      controller.moveGroupTo(
        order.entries.indexOf(entry),
        moved.indexOf(entry),
      );
    }
  }

  /// The least height of a row in [width]: half of the tallest, because the
  /// list below cannot move a row up past one of less than half its height.
  double _rowHeight(
    BuildContext context,
    List<SupersetRow<BlockState>> rows,
    double width,
  ) {
    final scaler = MediaQuery.textScalerOf(context);
    double tallest = 0;
    for (final (:entry, item: block) in rows) {
      final names = block == null ? _namesOf(entry.items) : block.exercise.name;
      // The mono count is .6 em a character.
      final count = block == null
          ? 0
          : scaler.scale(12) * .6 * _progressOf(block).length + 8;
      final height = labelHeight(
        context,
        names,
        block == null ? _SupersetRow.style(context) : _Row.style(context),
        lines: block == null ? entry.items.length * 3 : 4,
        space: width - _inset(entry.items) - 4 - 48 - count,
      );
      // Two lines are the most of "SUPERSET".
      final heading = block == null ? scaler.scale(12) * 3 : 0;
      tallest = math.max(tallest, height + heading + 12);
    }
    return math.max(56, tallest / 2);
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
            final order = SupersetList(
              controller.draft.blocks,
              supersetId: (block) => block.supersetId,
            );
            final rows = order.rows;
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
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final height = _rowHeight(
                        context,
                        rows,
                        constraints.maxWidth,
                      );
                      return ReorderableListView.builder(
                        shrinkWrap: true,
                        buildDefaultDragHandles: false,
                        itemCount: rows.length,
                        onReorderStart: (_) => HapticFeedback.mediumImpact(),
                        // onReorderItem already reports the final index.
                        onReorderItem: (from, to) => _move(order, from, to),
                        proxyDecorator: (child, index, animation) => Material(
                          color: Colors.transparent,
                          elevation: 6,
                          shadowColor: Colors.black,
                          child: child,
                        ),
                        itemBuilder: (context, i) {
                          final (:entry, item: block) = rows[i];
                          return block == null
                              ? _SupersetRow(
                                  key: ValueKey(ObjectKey(entry.items.first)),
                                  group: entry.items,
                                  index: i,
                                  minHeight: height,
                                )
                              : _Row(
                                  key: ObjectKey(block),
                                  block: block,
                                  group: entry.items,
                                  index: i,
                                  minHeight: height,
                                  tokens: tokens,
                                  l: l,
                                );
                        },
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

String _namesOf(List<BlockState> group) =>
    [for (final block in group) block.exercise.name].join(', ');

String _progressOf(BlockState block) =>
    '${block.workingSets.where((s) => s.done).length}/${block.workingSets.length}';

/// Inside its superset an exercise stands under the heading.
double _inset(List<BlockState> group) => group.length > 1 ? 34 : 18;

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
  const _SupersetRow({
    super.key,
    required this.group,
    required this.index,
    required this.minHeight,
  });

  final List<BlockState> group;
  final int index;
  final double minHeight;

  static TextStyle style(BuildContext context) =>
      WorkoutType.body(size: 12, color: context.tokens.dim);

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final names = _namesOf(group);
    return ReorderableDelayedDragStartListener(
      index: index,
      child: Container(
        constraints: BoxConstraints(minHeight: minHeight),
        color: tokens.surface,
        padding: const EdgeInsets.fromLTRB(18, 6, 4, 6),
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SectionLabel(label: AppLocalizations.of(context).superset),
                  WholeName(
                    names,
                    maxLines: group.length * 3,
                    style: style(context),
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
    required this.minHeight,
    required this.tokens,
    required this.l,
  });

  final BlockState block;

  /// The exercises done in turns with [block], or [block] alone.
  final List<BlockState> group;
  final int index;
  final double minHeight;
  final WorkoutTokens tokens;
  final AppLocalizations l;

  static TextStyle style(BuildContext context) => WorkoutType.body(
    size: 15,
    weight: FontWeight.w500,
    color: context.tokens.text,
  );

  @override
  Widget build(BuildContext context) {
    return ReorderableDelayedDragStartListener(
      index: index,
      child: Container(
        constraints: BoxConstraints(minHeight: minHeight),
        color: tokens.surface,
        padding: EdgeInsets.fromLTRB(_inset(group), 6, 4, 6),
        child: Row(
          children: [
            Expanded(
              child: WholeName(block.exercise.name, style: style(context)),
            ),
            const SizedBox(width: 8),
            Text(
              _progressOf(block),
              style: WorkoutType.mono(
                size: 12,
                weight: FontWeight.w500,
                color:
                    block.workingSets.isNotEmpty &&
                        block.workingSets.every((s) => s.complete)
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
