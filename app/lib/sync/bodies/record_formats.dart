// Pure Dart: no Flutter import (sync engine plan E1, task C4).

import '../../store/local_store.dart';
import '../engine/body_format.dart';
import 'exercise_body_format.dart';
import 'split_body_format.dart';
import 'workout_body_format.dart';

export 'exercise_body_format.dart' show ExerciseBodyFormat;
export 'split_body_format.dart' show SplitBodyFormat;
export 'workout_body_format.dart' show WorkoutBodyFormat;

/// The formats of the record collections, `exercises`, `splits` and
/// `workouts`, over [store]: what the engine composition adds to the
/// measure collections' formats.
List<SyncBodyFormat<LocalTransaction>> recordFormats(LocalDatabase store) => [
  ExerciseBodyFormat(store),
  SplitBodyFormat(store),
  WorkoutBodyFormat(store),
];
