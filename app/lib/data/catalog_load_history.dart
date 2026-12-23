import '../domain/catalog_execution.dart';
import '../domain/evidence.dart';
import '../store/local_store.dart';
import 'catalog_execution_repository.dart' show catalogSetResolver;
import 'models.dart' show catalogWorkingLoad, hasQualifiedCalendarDay;

/// The stored catalog PR flag of set `s` in its session `se`'s current
/// revision, read from that set's existing `catalog-workout:` derived result
/// (`catalog-load/1`), or NULL for a set with none (a set without catalog
/// bytes, or a set whose revision no longer matches a stored result). Read
/// only: nothing here writes or recomputes a derived result.
const catalogPrSql =
    "(SELECT json_extract(CAST(d.result_bytes AS TEXT),'\$.is_pr') FROM derived_results d WHERE d.profile_id=s.profile_id AND d.result_id='catalog-workout:'||s.session_id||':'||se.revision||':set:'||s.id||':'||s.revision)";

/// The unit a stored PR counts once per session: the exercise, plus for a
/// catalog set the comparable setup (`compatibilityKey`) its derived result
/// was computed for. Legacy sets have none, so they key by exercise alone.
/// Read from the derived result rather than a sets column, so pre-catalog
/// stores need no column they lack. The key is the raw form on derivations
/// written before schema 9 and the hashed form after (D7); a session
/// revision's derivations are written together, so within the session that
/// is counted they are all in one form.
const prUnitSql =
    "s.exercise_id||':'||COALESCE((SELECT json_extract(CAST(d.coverage_bytes AS TEXT),'\$.compatibilityKey') FROM derived_results d WHERE d.profile_id=s.profile_id AND d.result_id='catalog-workout:'||s.session_id||':'||se.revision||':set:'||s.id||':'||s.revision),'')";

/// The one PR rule: a workout's PRs, one per PR unit ([prUnitSql]: the
/// exercise and its machine) with any set that is a stored catalog PR
/// ([catalogPrSql]). An aggregate over one workout's sets `s` in its session
/// `se`; History, Progress and Today all count with it.
const workoutPrCountSql =
    'COUNT(DISTINCT CASE WHEN $catalogPrSql = 1 THEN $prUnitSql END)';

/// One set of the latest qualified session in an exact context, in
/// `set_number` order: its warm-up flag, its stored metrics and those of its
/// drops, verbatim.
final class CatalogLastSet {
  const CatalogLastSet({
    required this.isWarmup,
    required this.metrics,
    this.drops = const [],
  });
  final bool isWarmup;
  final Map<String, CatalogMetricEvidence> metrics;
  final List<Map<String, CatalogMetricEvidence>> drops;
}

final class CatalogLoadReference {
  const CatalogLoadReference({
    this.last,
    this.bestKg,
    this.lastMetrics,
    this.bestMetrics,
    this.lastSets = const [],
  });
  final ({double weightKg, int reps, String date})? last;

  /// The best load; both null while a working set of the context cannot be
  /// read, as it may hold the real best (so a finish stores no PR then).
  final double? bestKg;
  final Map<String, CatalogMetricEvidence>? lastMetrics, bestMetrics;

  /// The latest qualified session's sets for the exact context, for any
  /// measurement profile. Empty unless requested with `includeLastSets`.
  final List<CatalogLastSet> lastSets;
}

/// The sets of the latest session in [rows] (ordered newest session first,
/// then by `set_number`) that has a catalog set in [selection]'s setup
/// (`setupKey`). Rows of other setups and legacy rows are skipped. [catalog]
/// decodes the rows' evidence; resolve it over [rows] first.
List<CatalogLastSet> catalogLastSets(
  List<Map<String, dynamic>> rows,
  CatalogSelectionEvidence selection, {
  CatalogSetResolver? catalog,
}) {
  final reads = catalog ?? CatalogSetResolver.preResolved();
  final sets = <CatalogLastSet>[];
  Object? session;
  for (final row in rows) {
    if (session != null && row['session_id'] != session) break;
    final bytes = row['catalog_set_bytes'];
    if (bytes == null) continue;
    final CatalogSetEvidence evidence;
    try {
      evidence = reads.decode(bytes);
    } catch (_) {
      // Prefill is a convenience: an unreadable history row is skipped,
      // never fatal to starting a workout.
      continue;
    }
    if (evidence.selection.setupKey != selection.setupKey) continue;
    session = row['session_id'];
    sets.add(
      CatalogLastSet(
        isWarmup: row['is_warmup'] != 0,
        metrics: evidence.metrics,
        drops: evidence.drops,
      ),
    );
  }
  return sets;
}

final class CatalogLoadObservation {
  CatalogLoadObservation(this.row, this.evidence, this.load, this.reps);
  final Map<String, dynamic> row;
  final CatalogSetEvidence evidence;
  final ExactDecimal load;
  final int reps;
}

/// The supported load observations of [rows] in [selection]'s setup
/// (`setupKey`): the working sets [catalogWorkingLoad] counts. [catalog] decodes
/// the rows' evidence; resolve it over [rows] first. A row whose evidence
/// cannot be read here (unreadable bytes, or a selection this store does
/// not hold, as in a set another phone's sync brought) is skipped, as
/// [catalogLastSets] skips it: it never fails the rest of its context. The
/// row itself is not touched. [onUnreadable] is told of each working set so
/// skipped, whose load may be higher than any counted.
List<CatalogLoadObservation> catalogLoadObservations(
  List<Map<String, dynamic>> rows,
  CatalogSelectionEvidence selection, {
  CatalogSetResolver? catalog,
  void Function()? onUnreadable,
}) {
  if (!selection.supportsLoadProgression) return [];
  final reads = catalog ?? CatalogSetResolver.preResolved();
  final values = <CatalogLoadObservation>[];
  for (final row in rows) {
    final bytes = row['catalog_set_bytes'];
    if (bytes == null || row['is_warmup'] != 0) continue;
    final CatalogSetEvidence evidence;
    try {
      evidence = reads.decode(bytes);
    } catch (_) {
      onUnreadable?.call();
      continue;
    }
    if (evidence.selection.setupKey != selection.setupKey) continue;
    final counted = catalogWorkingLoad(evidence);
    if (counted != null) {
      values.add(
        CatalogLoadObservation(row, evidence, counted.load, counted.reps),
      );
    }
  }
  return values;
}

int compareCatalogLoad(CatalogLoadObservation a, CatalogLoadObservation b) {
  final weight = a.load.compareTo(b.load);
  if (weight != 0) return weight;
  final reps = a.reps.compareTo(b.reps);
  if (reps != 0) return reps;
  final order = (b.row['set_number'] as int).compareTo(
    a.row['set_number'] as int,
  );
  return order != 0
      ? order
      : (b.row['id'] as String).compareTo(a.row['id'] as String);
}

/// The load reference of [selection]'s setup (`setupKey`), read in [tx] (a read
/// or a write transaction). [catalog], when given, is a resolver of the same
/// transaction, so selections it already holds are not loaded again.
Future<CatalogLoadReference> readCatalogLoadReference(
  LocalRead tx,
  CatalogSelectionEvidence selection, {
  String? excludeSessionId,
  bool includeLastSets = false,
  CatalogSetResolver? catalog,
}) async {
  if (!selection.supportsLoadProgression && !includeLastSets) {
    return const CatalogLoadReference();
  }
  final rows = await tx.getAll(
    'SELECT s.*,se.date,se.created_at AS session_created_at FROM sets s JOIN sessions se ON se.profile_id=s.profile_id AND se.id=s.session_id WHERE s.profile_id=? AND s.tracking_context_id=? AND s.deleted=0 AND se.deleted=0 ${excludeSessionId == null ? '' : 'AND s.session_id!=?'} ORDER BY se.date DESC,se.created_at DESC,se.id DESC,s.set_number,s.id',
    [
      tx.profileId,
      selection.contextId,
      if (excludeSessionId != null) excludeSessionId,
    ],
  );
  final qualified = rows
      .where(
        (row) => hasQualifiedCalendarDay(
          row['date'] is String ? row['date'] as String : null,
        ),
      )
      .toList();
  final reads = catalog ?? catalogSetResolver(tx);
  await reads.resolve(qualified.map((row) => row['catalog_set_bytes']));
  final lastSets = includeLastSets
      ? catalogLastSets(qualified, selection, catalog: reads)
      : const <CatalogLastSet>[];
  // A working set skipped as unreadable may hold the real best: then there
  // is no best, so no finish can store a lower load as a PR.
  var unreadable = false;
  final values = catalogLoadObservations(
    qualified,
    selection,
    catalog: reads,
    onUnreadable: () => unreadable = true,
  );
  if (values.isEmpty) return CatalogLoadReference(lastSets: lastSets);
  final best = values.reduce((a, b) => compareCatalogLoad(a, b) >= 0 ? a : b);
  final lastSession = values.first.row['session_id'];
  final last = values
      .where((v) => v.row['session_id'] == lastSession)
      .reduce((a, b) => compareCatalogLoad(a, b) >= 0 ? a : b);
  final display = last.load.displayDouble;
  return CatalogLoadReference(
    last: display == null || !display.isFinite
        ? null
        : (
            weightKg: display,
            reps: last.reps,
            date: last.row['date']?.toString() ?? '',
          ),
    bestKg: !unreadable && best.load.displayDouble?.isFinite == true
        ? best.load.displayDouble
        : null,
    lastMetrics: last.evidence.metrics,
    bestMetrics: unreadable ? null : best.evidence.metrics,
    lastSets: lastSets,
  );
}

Future<void> writeCatalogDerivations(
  LocalTransaction tx,
  String sessionId,
  int workoutRevision,
) async {
  final rows = await tx.getAll(
    'SELECT * FROM sets WHERE profile_id=? AND session_id=? AND deleted=0 ORDER BY set_number,id',
    [tx.profileId, sessionId],
  );
  final catalog = catalogSetResolver(tx);
  await catalog.resolve(rows.map((row) => row['catalog_set_bytes']));
  // A set whose evidence cannot be read here gets no derived result, as it
  // counts in no load observation; its row is not touched.
  final groups = <String, List<Map<String, dynamic>>>{};
  final selections = <String, CatalogSelectionEvidence>{};
  // Sets are compared by setup; each result names its set's exact context.
  final contexts = <Object?, String>{}, digests = <String, String>{};
  for (final row in rows) {
    final bytes = row['catalog_set_bytes'];
    if (bytes == null) continue;
    final CatalogSetEvidence evidence;
    try {
      evidence = catalog.decode(bytes);
    } catch (_) {
      continue;
    }
    final key = evidence.selection.setupKey;
    final context = evidence.selection.compatibilityKey;
    contexts[row['id']] = digests[context] ??= catalogCompatibilityDigest(
      context,
    );
    (groups[key] ??= []).add(row);
    selections[key] ??= evidence.selection;
  }
  for (final MapEntry(key: key, value: group) in groups.entries) {
    final selection = selections[key]!;
    final supported = catalogLoadObservations(
      group,
      selection,
      catalog: catalog,
    );
    final top = supported.isEmpty
        ? null
        : supported.reduce((a, b) => compareCatalogLoad(a, b) >= 0 ? a : b);
    final reference = await readCatalogLoadReference(
      tx,
      selection,
      excludeSessionId: sessionId,
      catalog: catalog,
    );
    final previous = reference.bestMetrics?['reported_load']?.loadKg;
    final pr =
        top != null && previous != null && top.load.compareTo(previous) > 0;
    for (final row in group) {
      await tx.execute('INSERT INTO derived_results VALUES(?,?,?,?,?,?,?,?)', [
        tx.profileId,
        'catalog-workout:$sessionId:$workoutRevision:set:${row['id']}:${row['revision']}',
        'catalog-load/1',
        'exact-context',
        localBytes({
          'workout': sessionId,
          'workoutRevision': workoutRevision,
          'set': row['id'],
          'revision': row['revision'],
        }),
        localBytes({
          'is_top_set': row['id'] == top?.row['id'] ? 1 : 0,
          'is_pr': pr && row['id'] == top.row['id'] ? 1 : 0,
        }),
        localBytes({
          'supported': selection.supportsLoadProgression,
          // Every derivation written now stores the hashed key (D7). One
          // session revision's derivations are written together here, so a
          // session never mixes the raw and the hashed form.
          'compatibilityKey': contexts[row['id']],
          'known': supported.length,
          'total': group.length,
          'rule': 'exact-kg-load/reps/order/id',
        }),
        OperationInstant.now().text,
      ]);
    }
  }
}
