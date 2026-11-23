import 'package:flutter/material.dart';

import 'bodyweight_view.dart';
import 'progress_exercise.dart';

/// The sentinel value used to represent the Bodyweight target.
const String bwId = '__bodyweight__';

/// Progress tab — the Exercise section, or [BodyweightView] when
/// [initialTarget] is [bwId].
///
/// Any other [initialTarget] is an exercise id the Exercise section opens on
/// (a PR row on Today); with none it opens on the last trained setup.
// The section switcher (Overview, Muscles, Exercise, Bodyweight) replaces this
// interim body.
class ProgressScreen extends StatelessWidget {
  const ProgressScreen({super.key, this.initialTarget});

  final String? initialTarget;

  @override
  Widget build(BuildContext context) => initialTarget == bwId
      ? const BodyweightView()
      : ProgressExerciseSection(initialExerciseId: initialTarget);
}
