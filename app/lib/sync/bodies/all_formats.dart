import '../../store/local_store.dart';
import '../engine/body_format.dart';

/// Every body format the app syncs, one per collection (sync engine plan
/// C4, C5). A collection without a format here stays local.
List<SyncBodyFormat<LocalTransaction>> syncBodyFormats() => const [];
