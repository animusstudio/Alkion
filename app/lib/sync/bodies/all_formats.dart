import '../../store/local_store.dart';
import '../engine/body_format.dart';
import 'measure_formats.dart';
import 'record_formats.dart';

/// Every body format the app syncs over [database], one per collection
/// (sync engine plan C4, C5): exercises, splits and workouts, then
/// bodyweight, goals and settings. A collection without a format here
/// stays local.
List<SyncBodyFormat<LocalTransaction>> syncBodyFormats(
  LocalDatabase database,
) => [...recordFormats(database), ...measureFormats(database)];
