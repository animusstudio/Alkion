import 'package:flutter/material.dart';

import '../data/models.dart';
import '../domain/supersets.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import '../widgets/section_label.dart';
import '../widgets/superset_bracket.dart';

/// Neighbouring sections of a finished workout: one on its own, or those of
/// one superset.
typedef WorkoutSectionGroup = ({
  bool isSuperset,
  List<ExerciseBlockData> sections,
});

/// The [sections] of a finished workout in their order, with those of a
/// superset ([setSupersets]) together where at least two of its exercises have
/// their first section. A later section of an exercise joins them only directly
/// beside them; away from them, such as a set added later at the end, it is on
/// its own, also next to another such section.
List<WorkoutSectionGroup> workoutSectionGroups(
  List<ExerciseBlockData> sections,
) {
  String exerciseOf(ExerciseBlockData section) =>
      section.sets.first.blockId ?? section.exerciseId;
  final supersets = setSupersets(
    sections.expand((section) => section.sets),
  ).byBlock;
  final groups = <WorkoutSectionGroup>[];
  final seen = <String>{};
  for (var i = 0; i < sections.length;) {
    final superset = supersets[exerciseOf(sections[i])];
    var end = i + 1;
    while (superset != null &&
        end < sections.length &&
        supersets[exerciseOf(sections[end])] == superset) {
      end++;
    }
    final run = sections.sublist(i, end);
    if (run.map(exerciseOf).where(seen.add).length > 1) {
      groups.add((isSuperset: true, sections: run));
    } else {
      for (final section in run) {
        groups.add((isSuperset: false, sections: [section]));
      }
    }
    i = end;
  }
  return groups;
}

/// The exercises of a finished workout, one [row] per section. The sections
/// of a superset stand under its label with a bracket (supersets and drop
/// sets S14), and a line closes them where another exercise follows.
class WorkoutSections extends StatelessWidget {
  const WorkoutSections({
    super.key,
    required this.sections,
    required this.row,
    required this.nameOf,
    required this.bracketInset,
  });

  final List<ExerciseBlockData> sections;
  final Widget Function(ExerciseBlockData section) row;

  /// The exercise name a section shows, for the spoken label.
  final String Function(ExerciseBlockData section) nameOf;

  /// Where the bracket starts below the top of the first row, and ends above
  /// the bottom of the last.
  final double bracketInset;

  @override
  Widget build(BuildContext context) {
    final groups = workoutSectionGroups(sections);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final group in groups)
          if (!group.isSuperset)
            row(group.sections.single)
          else ...[
            _label(context, group.sections),
            // In the margin beside the rows, whose content is 16 in.
            SupersetBracket(
              start: 6,
              inset: bracketInset,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [for (final section in group.sections) row(section)],
              ),
            ),
            if (group != groups.last)
              Container(
                height: 1,
                margin: const EdgeInsets.symmetric(horizontal: 16),
                color: context.tokens.line,
              ),
          ],
      ],
    );
  }

  Widget _label(BuildContext context, List<ExerciseBlockData> sections) {
    final l = AppLocalizations.of(context);
    final names = {for (final section in sections) nameOf(section)};
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Semantics(
        container: true,
        label: '${l.superset}: ${names.join(', ')}',
        excludeSemantics: true,
        child: SectionLabel(label: l.superset),
      ),
    );
  }
}
