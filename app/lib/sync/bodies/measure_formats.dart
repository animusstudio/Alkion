// Flutter-free: no Flutter import (sync engine plan C5).

import '../../store/local_store.dart';
import '../engine/body_format.dart';
import 'bodyweight_format.dart';
import 'goal_format.dart';
import 'setting_format.dart';

export 'bodyweight_format.dart' show BodyweightFormat;
export 'goal_format.dart' show GoalFormat;
export 'setting_format.dart' show SettingFormat, SettingRestorer;

/// The formats of the measure collections, `bodyweight`, `goals` and
/// `settings`, over [store]: what the engine composition adds to the other
/// collections' formats. [restorer] writes a restored setting
/// ([SettingFormat]).
List<SyncBodyFormat<LocalTransaction>> measureFormats(
  LocalDatabase store, {
  SettingRestorer? restorer,
}) => [
  BodyweightFormat(store),
  GoalFormat(store),
  SettingFormat(store, restorer: restorer),
];
