import '../store/local_store.dart';

import 'models.dart';
import '../domain/evidence.dart';
import '../domain/catalog_execution.dart';
import 'catalog_execution_repository.dart' show catalogSetResolverFor;
import 'catalog_load_history.dart';
import 're_listenable.dart';

/// Repository for per-setup progress series — one [ProgressPoint] per
/// session, aggregated from the catalog top set and all working sets.
class ProgressRepository {
  final LocalDatabase db;

  const ProgressRepository.local(this.db);

  Stream<List<ProgressPoint>> watchCatalogSeriesFor(
    CatalogSelectionEvidence selection,
  ) => reListenable(() {
    final token = db.token;
    return db
        .watch(
          'SELECT s.*,se.date,se.created_at AS session_created_at FROM sets s JOIN sessions se ON se.id=s.session_id AND se.profile_id=s.profile_id WHERE s.profile_id=? AND s.tracking_context_id=? AND s.deleted=0 AND se.deleted=0 ORDER BY se.date,se.created_at,se.id,s.set_number,s.id',
          parameters: [db.profileId, selection.contextId],
        )
        .asyncMap((rows) async {
          if (!selection.supportsLoadProgression) return <ProgressPoint>[];
          final catalog = catalogSetResolverFor(db, expected: token);
          await catalog.resolve(rows.map((row) => row['catalog_set_bytes']));
          final groups = <String, List<Map<String, dynamic>>>{};
          for (final row in rows) {
            if (!hasQualifiedCalendarDay(
              row['date'] is String ? row['date'] as String : null,
            )) {
              continue;
            }
            (groups[row['session_id'] as String] ??= []).add(row);
          }
          // A working set that cannot be read may hold the real best: then
          // no point is a PR, as a finish stores none (catalogLoadReference).
          var unreadable = false;
          for (final rows in groups.values) {
            catalogLoadObservations(
              rows,
              selection,
              catalog: catalog,
              onUnreadable: () => unreadable = true,
            );
          }
          final points = <ProgressPoint>[];
          ExactDecimal? previousBest;
          for (final rows in groups.values) {
            final values = catalogLoadObservations(
              rows,
              selection,
              catalog: catalog,
            );
            if (values.isEmpty) continue;
            final top = values.reduce(
              (a, b) => compareCatalogLoad(a, b) >= 0 ? a : b,
            );
            final display = top.load.displayDouble;
            final known = values
                .where((value) => value.load.displayDouble?.isFinite == true)
                .toList();
            final volume = known.fold<double>(
              0,
              (sum, value) => sum + value.load.displayDouble! * value.reps,
            );
            final isPr =
                !unreadable &&
                previousBest != null &&
                top.load.compareTo(previousBest) > 0;
            if (previousBest == null || top.load.compareTo(previousBest) > 0) {
              previousBest = top.load;
            }
            points.add(
              ProgressPoint(
                date: top.row['date']?.toString() ?? '',
                dateEvidence: FieldEvidence.fromRow(top.row, 'date'),
                topWeightKg: display?.isFinite == true ? display! : 0,
                topReps: top.reps,
                isPr: isPr,
                volumeKg: volume,
                topAvailable: display?.isFinite == true,
                coverage: CompatibilityCoverage(
                  total: rows.where((row) => row['is_warmup'] == 0).length,
                  known: known.length,
                  knownSubtotal: volume,
                ),
              ),
            );
          }
          return points;
        });
  });
}
