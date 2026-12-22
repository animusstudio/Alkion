// Pure Dart: no Flutter import (sync engine plan E1, task C4).

import '../../store/local_store.dart';
import '../engine/body_format.dart';
import 'exercise_body_format.dart';
import 'record_body_support.dart' show SyncCatalog;
import 'split_body_format.dart';
import 'workout_body_format.dart';

export 'exercise_body_format.dart' show ExerciseBodyFormat;
export 'split_body_format.dart' show SplitBodyFormat;
export 'workout_body_format.dart' show WorkoutBodyFormat;
export 'record_body_support.dart' show SyncCatalog;

/// The formats of the record collections, `exercises`, `splits` and
/// `workouts`, over [store]: what the engine composition adds to the
/// measure collections' formats. [catalog] gives the bundled catalog, from
/// which they rebuild the muscle pins a downloaded selection needs; without
/// it such a selection stays unusable for new work (`catalog_missing_pin`)
/// until its setup moves to the bundled catalog.
List<SyncBodyFormat<LocalTransaction>> recordFormats(
  LocalDatabase store, {
  SyncCatalog? catalog,
}) => [
  ExerciseBodyFormat(store, catalog: catalog),
  SplitBodyFormat(store, catalog: catalog),
  WorkoutBodyFormat(store, catalog: catalog),
];
