import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../theme/alkion_icon.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/typography.dart';
import '../widgets/fit_label.dart';
import 'active_session_controller.dart';
import 'exercise_block.dart';
import 'workout_order.dart';

/// The exercises of a superset as one section of the live workout, by round
/// (supersets and drop sets S12): the line "Superset · Rest after each
/// round", a row per exercise with its artwork, count and own menu, then the
/// warm-ups and the rounds under small labels, in the order they are done
/// ([workoutOrder]). It is flat on the page and closed by a hairline, like
/// an [ExerciseBlock].
///
/// Its exercises open and close together; a tap on the header or on an
/// exercise's row does it.
class SupersetSection extends StatefulWidget {
  const SupersetSection({
    super.key,
    required this.exercises,
    required this.claimNew,
    this.headKey,
  });

  /// Each exercise as it would be shown alone, in order.
  final List<ExerciseBlock> exercises;

  /// Whether an exercise was just added to the workout; true once at most.
  /// One that was on the page before it joined does not enter again.
  final bool Function(BlockState) claimNew;

  /// Put on the header and the exercises' rows, the part that says what the
  /// superset is, so the screen can keep it in view.
  final GlobalKey? headKey;

  @override
  State<SupersetSection> createState() => _SupersetSectionState();
}

class _SupersetSectionState extends State<SupersetSection>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  /// Parts added while the superset is open enter, those of an exercise that
  /// only changed its place do not.
  final _entrances = LiveEntrances<String>();
  var _blocks = <BlockState>{};

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final tokens = context.tokens;
    final l = AppLocalizations.of(context);
    final exercises = widget.exercises;
    final open = exercises.first.block.expanded;
    final parts = workoutOrder([for (final e in exercises) e.block]).toList();
    final entering = {
      for (final e in exercises)
        if (_blocks.contains(e.block) || widget.claimNew(e.block)) e.block,
    };
    _blocks = {for (final e in exercises) e.block};
    final blockOf = {for (final part in parts) part.id: part.block};
    _entrances.build(
      blockOf.keys,
      entering: open,
      isNew: (id) => entering.contains(blockOf[id]),
    );
    final live = parts
        .where((part) => part.id == exercises.first.liveSetId)
        .firstOrNull;

    final rows = <Widget>[];
    int? round;
    for (final part in parts) {
      if (part.drop != null) continue;
      if (rows.isEmpty || part.round != round) {
        round = part.round;
        rows.add(
          _RoundLabel(
            key: ValueKey('superset-round-${round ?? 'warmup'}'),
            label: round == null ? l.sessionLiveWarmup : l.sessionRound(round),
            current: live != null && live.round == round,
          ),
        );
      }
      rows.addAll(
        exercises
            .firstWhere((e) => identical(e.block, part.block))
            .rowsOf(part.set, _entrances, round: part.round, inSuperset: true),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Column(
          key: widget.headKey,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _header(context, open: open),
            for (final exercise in exercises)
              ExerciseHeader(
                key: ObjectKey(exercise.block),
                exercise: exercise,
                onTap: exercise.toggle,
              ),
            const SizedBox(height: 12),
          ],
        ),
        Fold(
          open: open,
          maintainState: true,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: rows,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: ColoredBox(
            color: tokens.lineSection,
            child: const SizedBox(height: 1),
          ),
        ),
      ],
    );
  }

  Widget _header(BuildContext context, {required bool open}) {
    final tokens = context.tokens;
    final l = AppLocalizations.of(context);
    final first = widget.exercises.first;
    return Semantics(
      container: true,
      expanded: open,
      child: GestureDetector(
        key: const Key('superset-header'),
        behavior: HitTestBehavior.opaque,
        onTap: first.toggle,
        onLongPress: first.onLongPressHeader,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 4, 4),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _SmallLabel(l.superset),
                    const SizedBox(height: 2),
                    FitLabel(
                      l.sessionSupersetRest,
                      maxLines: 3,
                      style: WorkoutType.body(size: 13, color: tokens.dim),
                    ),
                  ],
                ),
              ),
              // Over the exercises' menus.
              SizedBox.square(
                dimension: 48,
                child: Center(
                  child: FoldChevron(
                    open: open,
                    turns: .5,
                    child: AlkionIcon(
                      AlkionGlyph.chevronDown,
                      size: 20,
                      color: tokens.dim,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A section label (`SectionLabel`'s look) that takes only its own width.
class _SmallLabel extends StatelessWidget {
  const _SmallLabel(this.label, {this.strong = false});

  final String label;
  final bool strong;

  @override
  Widget build(BuildContext context) => FitLabel(
    label.toUpperCase(),
    maxLines: 2,
    style: WorkoutType.body(
      size: 12,
      weight: FontWeight.w500,
      color: strong ? context.tokens.text : context.tokens.dim,
      letterSpacing: 0.06 * 12,
    ),
  );
}

/// "Round 2" and a hairline over the round's rows. The round of the live
/// part is [current]. A screen reader hears the round in every row instead.
class _RoundLabel extends StatelessWidget {
  const _RoundLabel({super.key, required this.label, required this.current});

  final String label;
  final bool current;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 4),
      child: Row(
        children: [
          _SmallLabel(label, strong: current),
          const SizedBox(width: 12),
          Expanded(
            child: ColoredBox(
              color: context.tokens.line,
              child: const SizedBox(height: 1),
            ),
          ),
        ],
      ),
    ),
  );
}
