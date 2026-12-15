import 'dart:convert';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import '../store/local_store.dart';
import '../domain/local_action.dart';
import '../domain/evidence.dart';
import '../domain/catalog_execution.dart';
import 'catalog_execution_repository.dart';
import 'catalog_load_history.dart';
export 'catalog_load_history.dart' show CatalogLastSet, CatalogLoadReference;
import 'exercise_repository.dart';
import 'models.dart';
import 're_listenable.dart';
import 'session_writer.dart' show putWorkoutSet;

// ── Mutation builders (pure) ──────────────────────────────────────────────────
//
// These build the SQL + args for editing logged history. They never touch
// is_top_set / is_pr; derivation is a separate local workflow/evidence concern.

({String sql, List<Object?> args}) updateSetOp(
  String id, {
  required String weightKg,
  required int reps,
  required int? rir,
}) => (
  sql: 'UPDATE sets SET weight_kg = ?, reps = ?, rir = ? WHERE id = ?',
  args: [weightKg, reps, rir, id],
);

({String sql, List<Object?> args}) insertSetOp(
  String id, {
  required String sessionId,
  required String exerciseId,
  required int setNumber,
  required String weightKg,
  required int reps,
  required int? rir,
  required bool isWarmup,
}) => (
  sql:
      'INSERT INTO sets (id, session_id, exercise_id, set_number, weight_kg, reps, rir, is_warmup, is_top_set, is_pr) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
  args: [
    id,
    sessionId,
    exerciseId,
    setNumber,
    weightKg,
    reps,
    isWarmup ? null : rir,
    isWarmup ? 1 : 0,
    0,
    0,
  ],
);

({String sql, List<Object?> args}) deleteSetOp(String id) =>
    (sql: 'DELETE FROM sets WHERE id = ?', args: [id]);

({String sql, List<Object?> args}) deleteSessionOp(String id) =>
    (sql: 'DELETE FROM sessions WHERE id = ?', args: [id]);

/// Groups a flat list of [LoggedSet]s into [ExerciseBlockData] records, one
/// per unique exercise, in the order they first appear. Pure — usable without
/// a repository (History's card body).
List<ExerciseBlockData> groupSetsIntoBlocks(List<LoggedSet> sets) {
  final order = <String>[];
  final byExercise = <String, List<LoggedSet>>{};
  final hasTyped = sets.any(
    (set) => set.catalog != null || set.blockId != null,
  );
  String? previousKey;
  var segment = -1;

  for (final s in sets) {
    final baseKey = s.catalog == null
        ? '${s.blockId ?? s.exerciseId}:${s.exerciseId}'
        : '${s.blockId}:${s.catalog!.selection.compatibilityKey}';
    if (baseKey != previousKey) {
      segment++;
      previousKey = baseKey;
    }
    final key = hasTyped ? 'segment:$segment:$baseKey' : s.exerciseId;
    if (!byExercise.containsKey(key)) {
      order.add(key);
      byExercise[key] = [];
    }
    byExercise[key]!.add(s);
  }

  return order.map((exId) {
    final exSets = byExercise[exId]!;
    final workingSets = exSets.where((s) => !s.isWarmup).toList();

    // Top set: the stored catalog top flag, falling back to
    // the set with the highest weight if none is flagged.
    final topSet = workingSets.firstWhere(
      (s) => s.isTopSet,
      orElse: () => workingSets.isEmpty
          ? exSets.first
          : workingSets.reduce((a, b) => a.weightKg >= b.weightKg ? a : b),
    );

    return ExerciseBlockData(
      exerciseId: exSets.first.exerciseId,
      sets: exSets,
      topWeight: topSet.weightKg,
      topReps: topSet.reps,
      isPr: topSet.isPr,
    );
  }).toList();
}

/// `SELECT` of every set column plus `first_set`, the lowest set_number of
/// the set's exercise within its session — the key that orders a session's
/// exercises in workout order. Callers append their `WHERE` (on alias `s`)
/// and `ORDER BY first_set, s.exercise_id, s.set_number`. `catalog_top` and
/// `catalog_pr` come from the set's stored `catalog-load/1` derived result
/// and are NULL for a set without one; `sets.is_top_set`/`is_pr` are never
/// read here (they stay 0 for catalog sets).
const workoutOrderSelect =
    "SELECT s.*, (SELECT json_extract(CAST(d.result_bytes AS TEXT),'\$.is_top_set') FROM derived_results d WHERE d.profile_id=s.profile_id AND d.result_id='catalog-workout:'||s.session_id||':'||(SELECT revision FROM sessions parent WHERE parent.profile_id=s.profile_id AND parent.id=s.session_id)||':set:'||s.id||':'||s.revision) AS catalog_top, (SELECT json_extract(CAST(d.result_bytes AS TEXT),'\$.is_pr') FROM derived_results d WHERE d.profile_id=s.profile_id AND d.result_id='catalog-workout:'||s.session_id||':'||(SELECT revision FROM sessions parent WHERE parent.profile_id=s.profile_id AND parent.id=s.session_id)||':set:'||s.id||':'||s.revision) AS catalog_pr, (SELECT revision FROM sessions se WHERE se.profile_id=s.profile_id AND se.id=s.session_id) AS workout_revision, (SELECT MIN(f.set_number) FROM sets f "
    'WHERE f.session_id = s.session_id AND f.exercise_id = s.exercise_id AND f.deleted=0) AS first_set '
    'FROM sets s';

/// Repository for sessions and sets — history reads, last/best top-set lookups.
///
/// Queries and JOINs use the profile-scoped local [LocalDatabase].
class SessionRepository {
  final _catalogDependencies = <String, List<OperationDependency>>{};
  Future<void> preloadCatalogDependencies(
    CatalogSelectionEvidence selection,
  ) async {
    _catalogDependencies[selection.compatibilityKey] =
        await CatalogExecutionRepository.local(
          db,
        ).dependenciesForSelection(selection);
  }

  /// The exact-context load reference; [includeLastSets] adds the latest
  /// qualified session's sets (any profile) for workout prefill, in the same
  /// single scan.
  Future<CatalogLoadReference> catalogLoadReference(
    CatalogSelectionEvidence selection, {
    String? excludeSessionId,
    bool includeLastSets = false,
  }) => db.readTransaction(
    (tx) => readCatalogLoadReference(
      tx,
      selection,
      excludeSessionId: excludeSessionId,
      includeLastSets: includeLastSets,
    ),
  );
  final LocalDatabase db;

  SessionRepository.local(this.db);
  final _observedSets = <String, Map<String, dynamic>>{};

  /// The resolver each observed set's evidence was read with, so a
  /// synchronous prepare decodes it as that read did.
  final _observedCatalog = <String, CatalogSetResolver>{};
  final _sessionBases = <String, int>{};
  final _pending = <String, PreparedDomainAction>{};

  // ── Top-set lookups ───────────────────────────────────────────────────────

  /// The last top set of [exerciseId], as a recorded reference.
  ///
  /// A catalog exercise's last load comes from [catalogLoadReference]. Its
  /// sets were never flagged top in the retired pre-catalog rows that
  /// answered here, so this is always an absent reference. The signature
  /// stays for the pre-catalog branches of the session controller and resume.
  Future<LastTopReference> lastTopSetEvidence(
    String exerciseId, {
    String? beforeDate,
    String? excludeSessionId,
  }) async => const LastTopReference(null);

  /// The rows a [scope]'s order is chosen from. Only the training-day
  /// rotation has one; any other scope (the retired pre-catalog last-top
  /// scope) has none.
  Future<List<Map<String, dynamic>>> _orderRows(
    LocalRead tx,
    String scope,
  ) async {
    if (scope != 'rotation') {
      return const [];
    }
    return tx.getAll(
      "SELECT id AS session_id,revision,date,created_at,day_template_id,split_label FROM sessions WHERE profile_id=? AND deleted=0 AND day_template_id IS NOT NULL ORDER BY date DESC,CASE WHEN created_at IS NULL OR created_at='' THEN 0 ELSE 1 END,created_at DESC,id DESC",
      [tx.profileId],
    );
  }

  Future<Map<String, dynamic>?> _chooseOrder(
    LocalRead tx,
    String scope,
    List<Map<String, dynamic>> rows, {
    String? beforeDate,
    String? excludeSessionId,
  }) async {
    if (rows.isEmpty) {
      return null;
    }
    final unavailableDays = rows.any(
      (r) => !hasQualifiedCalendarDay(r['date']?.toString()),
    );
    final latest = unavailableDays
        ? rows
        : rows.where((r) => r['date'] == rows.first['date']).toList();
    final instants = [
      for (final row in latest) TimeEvidence.fromRow(row, 'created_at'),
    ];
    final qualified = instants.every((t) => t.kind == TimeKind.offsetInstant);
    final ordered = [...latest];
    if (qualified) {
      ordered.sort(
        (a, b) => _compareInstants(
          b['created_at'] as String,
          a['created_at'] as String,
        ),
      );
    }
    final tied =
        qualified &&
        [
          for (var i = 1; i < ordered.length; i++)
            _compareInstants(
                  ordered[i - 1]['created_at'] as String,
                  ordered[i]['created_at'] as String,
                ) ==
                0,
        ].any((t) => t);
    final uncertain =
        unavailableDays || latest.length > 1 && (!qualified || tied);
    if (!uncertain) {
      return ordered.first;
    }
    final fingerprint = sha256
        .convert(
          localBytes({
            'scope': scope,
            'beforeDate': beforeDate,
            'excludeSessionId': excludeSessionId,
            'inputs': rows,
          }),
        )
        .toString();
    final preference = await tx.localState(
      LocalStateKind.orderResolution,
      scope,
    );
    if (preference != null) {
      final value =
          jsonDecode(
                utf8.decode((preference['payload_bytes'] as List).cast<int>()),
              )
              as Map;
      if (value['fingerprint'] == fingerprint) {
        for (final row in latest) {
          if (row['session_id'] == value['chosenSessionId']) {
            return row;
          }
        }
      }
    }
    throw HistoryOrderReview(
      scope,
      fingerprint,
      latest,
      beforeDate: beforeDate,
      excludeSessionId: excludeSessionId,
    );
  }

  Future<String?> lastDayForRotation() => db.readTransaction((tx) async {
    final rows = await _orderRows(tx, 'rotation');
    return (await _chooseOrder(tx, 'rotation', rows))?['day_template_id']
        as String?;
  });
  Future<void> resolveOrder(HistoryOrderReview review, String chosenSessionId) {
    final token = db.token;
    final chosen = chosenSessionId;
    if (!review.choices.any((r) => r['session_id'] == chosen)) {
      return Future.error(const StoreException('invalid_order_choice'));
    }
    return db.writeTransaction((tx) async {
      final rows = await _orderRows(tx, review.scope);
      final fingerprint = sha256
          .convert(
            localBytes({
              'scope': review.scope,
              'beforeDate': review.beforeDate,
              'excludeSessionId': review.excludeSessionId,
              'inputs': rows,
            }),
          )
          .toString();
      if (fingerprint != review.fingerprint) {
        throw const StoreException('order_inputs_changed');
      }
      final value = {
        'scope': review.scope,
        'fingerprint': fingerprint,
        'chosenSessionId': chosen,
        'attribution': 'explicit_successor_preference',
        'historical_fact': false,
      };
      final old = await tx.localState(
        LocalStateKind.orderResolution,
        review.scope,
      );
      await tx.putLocalState(
        LocalStateKind.orderResolution,
        review.scope,
        localBytes(value),
        expectedRevision: old?['revision'] as int? ?? 0,
      );
      await tx.addReview(
        id: domainUuid.v4(),
        category: 'order_preference',
        evidence: localBytes({...value, 'inputs': rows}),
      );
    }, expected: token);
  }

  /// The all-time best top-set weight (kg) of [exerciseId], or null.
  ///
  /// A catalog exercise's best comes from [catalogLoadReference]'s `bestKg`;
  /// catalog sets never counted here, so this is always null. The signature
  /// stays for the pre-catalog branches of the session controller and resume.
  Future<double?> bestTopSet(
    String exerciseId, {
    String? excludeSessionId,
  }) async => null;

  // ── User id ───────────────────────────────────────────────────────────────

  /// Returns the user_id from any synced session row, or null if no sessions
  /// exist yet.  Used to seed per-user data (e.g. muscle targets) when an
  /// auth identity is not threaded through the widget tree.
  Future<String?> anyUserId() async =>
      (await db.getOptional(
            'SELECT user_id FROM sessions WHERE deleted=0 LIMIT 1',
          ))?['user_id']
          as String?;

  // ── Session list ──────────────────────────────────────────────────────────

  /// A live stream of all sessions with aggregated stats (exercise count,
  /// PR count, tonnage), ordered newest first.
  ///
  /// Uses a LEFT JOIN so sessions with no sets still appear. `pr_count` counts
  /// distinct PR units ([prUnitSql]: the exercise and the catalog setup)
  /// where any set is a stored catalog PR, read from its existing derived
  /// result ([catalogPrSql]; read only). `tonnage` excludes warm-up sets
  /// and is legacy SQL arithmetic, not for display; History volume comes from
  /// the exact evidence of the same `coverage_sets` rows. A catalog set's
  /// evidence is its stored `catalog_set_bytes`, read beside them and
  /// resolved over the read in the store generation the stream started in;
  /// evidence that cannot be decoded or resolved leaves its set unknown,
  /// never zero.
  Stream<List<HistorySessionRow>> watchSessionStats() => reListenable(() {
    final token = db.token;
    // Every store the app opens has the column; a pre-catalog (schema 4)
    // fixture store has none, and so no catalog sets.
    return Stream.fromFuture(
      db.getOptional(
        "SELECT 1 FROM pragma_table_info('sets') WHERE name='catalog_set_bytes'",
      ),
    ).asyncExpand(
      (column) => db
          .watch(_sessionStatsSql(catalogEvidence: column != null))
          .asyncMap((rs) async {
            final stored = [
              for (final r in rs)
                {
                  for (final MapEntry(:key, :value)
                      in (jsonDecode(r['catalog_set_bytes'] as String) as Map)
                          .entries)
                    key as String: _hexBytes(value as String),
                },
            ];
            final catalog = catalogSetResolverFor(db, expected: token);
            await catalog.resolve(stored.expand((bytes) => bytes.values));
            return [
              for (final (index, r) in rs.indexed)
                _historyRow(r, stored[index], catalog),
            ];
          }),
    );
  });

  /// [watchSessionStats]' query. `catalog_set_bytes` is each session's
  /// stored set evidence as a JSON object of set id to hex bytes, warm-ups
  /// (an integer `is_warmup` other than 0) left out because volume never
  /// counts them; without
  /// [catalogEvidence] (a store without the column) it is empty.
  static String _sessionStatsSql({required bool catalogEvidence}) =>
      '''SELECT se.id, se.revision, se.date, se.split_label, se.duration_min, CASE WHEN se.created_at IS NULL OR se.created_at='' OR EXISTS(SELECT 1 FROM sessions other WHERE other.profile_id=se.profile_id AND other.deleted=0 AND other.id!=se.id AND other.date=se.date AND (other.created_at IS NULL OR other.created_at=se.created_at)) THEN 1 ELSE 0 END AS order_uncertain,
                  json_group_array(json_object('id',s.id,'exercise_id',s.exercise_id,'set_number',s.set_number,'weight_kg',s.weight_kg,'reps',s.reps,'rir',s.rir,'is_warmup',s.is_warmup)) AS coverage_sets,
                  ${catalogEvidence ? "json_group_object(s.id, hex(s.catalog_set_bytes)) FILTER (WHERE s.catalog_set_bytes IS NOT NULL AND NOT (typeof(s.is_warmup) = 'integer' AND s.is_warmup != 0))" : "'{}'"} AS catalog_set_bytes,
                  COUNT(DISTINCT s.exercise_id) AS ex_count,
                  COUNT(DISTINCT CASE WHEN $catalogPrSql = 1 THEN $prUnitSql END) AS pr_count,
                  COALESCE(SUM(CASE WHEN s.is_warmup = 0 THEN CAST(s.weight_kg AS REAL) * s.reps ELSE 0 END), 0) AS tonnage
             FROM sessions se LEFT JOIN sets s ON s.session_id = se.id AND s.deleted=0 AND s.profile_id=se.profile_id
            WHERE se.deleted=0
            GROUP BY se.id, se.date, se.split_label, se.duration_min
            ORDER BY se.date DESC, CASE WHEN se.created_at IS NULL OR se.created_at='' THEN 0 ELSE 1 END, se.created_at DESC,se.id DESC''';

  /// One History row: [r] with the volume evidence of its `coverage_sets`,
  /// each catalog set decoded from [stored] (set id to stored evidence) by
  /// [catalog], resolved over the read.
  static HistorySessionRow _historyRow(
    Map<String, dynamic> r,
    Map<String, Uint8List> stored,
    CatalogSetResolver catalog,
  ) {
    LoggedSet logged(Map<String, dynamic> set) {
      final bytes = stored[set['id']];
      if (bytes == null) return LoggedSet.fromRow(set, catalog: catalog);
      try {
        return LoggedSet.fromRow({
          ...set,
          'catalog_set_bytes': bytes,
        }, catalog: catalog);
      } on Object {
        // Unreadable or unresolved evidence: the set counts as unknown, not
        // by the sets columns a catalog set leaves null.
        return LoggedSet.fromRow({
          ...set,
          'weight_kg': null,
          'reps': null,
        }, catalog: catalog);
      }
    }

    final sets = (jsonDecode(r['coverage_sets'] as String) as List)
        .cast<Map>()
        .where((s) => s['id'] != null)
        .map((s) => logged(Map<String, dynamic>.from(s)))
        .toList();
    // The evidence JSON is read above; the row's raw fields leave it out so
    // a year of History does not keep every set's bytes twice.
    final row = HistorySessionRow.fromRow({...r}..remove('catalog_set_bytes'));
    return HistorySessionRow(
      id: row.id,
      localRevision: row.localRevision,
      orderUncertain: row.orderUncertain,
      date: row.date,
      dateEvidence: row.dateEvidence,
      splitLabel: row.splitLabel,
      durationMin: row.durationMin,
      durationEvidence: row.durationEvidence,
      rawFields: row.rawFields,
      exerciseCount: row.exerciseCount,
      prCount: row.prCount,
      tonnageKg: row.tonnageKg,
      coverage: CompatibilityCoverage.sets(sets),
      volumeEvidence: historyVolumeOf(sets),
    );
  }

  /// The bytes SQLite's `hex()` wrote as [hex].
  static Uint8List _hexBytes(String hex) {
    int nibble(int unit) => (unit & 0xf) + (unit >> 6) * 9;
    final bytes = Uint8List(hex.length ~/ 2);
    for (var i = 0; i < bytes.length; i++) {
      bytes[i] =
          nibble(hex.codeUnitAt(2 * i)) << 4 |
          nibble(hex.codeUnitAt(2 * i + 1));
    }
    return bytes;
  }

  /// A live stream of the most-recent [limit] sessions, newest first.
  Stream<List<SessionSummaryRow>> watchRecentSessions({int limit = 30}) {
    return reListenable(
      () => db
          .watch(
            'SELECT id, date, split_label, day_template_id, original_day_id, duration_min, revision '
            'FROM sessions WHERE deleted=0 ORDER BY date DESC, created_at DESC,id DESC LIMIT ?',
            parameters: [limit],
          )
          .map((rs) => rs.map(SessionSummaryRow.fromRow).toList()),
    );
  }

  static const _sessionByIdSql =
      'SELECT id, date, split_label, day_template_id, original_day_id, duration_min, revision '
      'FROM sessions WHERE deleted=0 AND id = ?';

  /// One session row, or null if it no longer exists.
  Future<SessionSummaryRow?> sessionById(String id) async =>
      _observeSession(id, await db.getOptional(_sessionByIdSql, [id]));

  /// [row], the [_sessionByIdSql] row of session [id], recording its
  /// revision as the base of later edits.
  SessionSummaryRow? _observeSession(String id, Map<String, dynamic>? row) {
    if (row != null && row['revision'] is int) {
      _sessionBases[id] = row['revision'] as int;
    }
    return row == null ? null : SessionSummaryRow.fromRow(row);
  }

  // ── Set reads ─────────────────────────────────────────────────────────────

  /// Returns all sets for a session in workout order: exercises by their
  /// first (lowest) set_number, then each exercise's sets by set_number.
  ///
  /// finish() numbers sets continuously across the workout, so this is the
  /// order the exercises were done in. Sessions from older builds numbered
  /// sets per exercise (every exercise starts at 1); those ties fall back to
  /// exercise_id, the order they always showed in.
  ///
  /// One read transaction reads the rows, the selections their evidence
  /// names, the dependencies of each distinct selection (for later edits)
  /// and the session itself.
  Future<List<LoggedSet>> setsForSession(String sessionId) async {
    final (rows, catalog, dependencies, session) = await db.readTransaction((
      tx,
    ) async {
      final rows = await tx.getAll(
        '$workoutOrderSelect WHERE s.deleted=0 AND s.session_id = ? '
        'ORDER BY first_set, s.exercise_id, s.set_number',
        [sessionId],
      );
      if (rows.any(
        (row) => row['catalog_set_bytes'] != null || row['block_id'] != null,
      )) {
        rows.sort((a, b) {
          final order = (a['set_number'] as int).compareTo(
            b['set_number'] as int,
          );
          return order != 0
              ? order
              : (a['id'] as String).compareTo(b['id'] as String);
        });
      }
      // The pins every row names are loaded once here; decoding a row, in
      // this transaction or after it, then reads only that cache.
      final catalog = catalogSetResolver(tx);
      await catalog.resolve(rows.map((row) => row['catalog_set_bytes']));
      // The dependencies of a key are those of its last row's selection: two
      // rows can share a key across context revisions (a setup renamed
      // between them), and a later edit of either depends on the last.
      final selections = <String, CatalogSelectionEvidence>{};
      for (final row in rows) {
        if (row['catalog_set_bytes'] case final bytes?) {
          final selection = catalog.decode(bytes).selection;
          selections[selection.compatibilityKey] = selection;
        }
      }
      final dependencies = {
        for (final MapEntry(:key, value: selection) in selections.entries)
          key: await catalogSelectionDependencies(tx, selection),
      };
      final session = await tx.getOptional(_sessionByIdSql, [sessionId]);
      return (rows, catalog, dependencies, session);
    });
    for (final row in rows) {
      _observedSets[row['id'] as String] = Map.from(row);
      _observedCatalog[row['id'] as String] = catalog;
    }
    _catalogDependencies.addAll(dependencies);
    if (_observeSession(sessionId, session) == null) {
      throw const StoreException('deleted_target');
    }
    return [for (final row in rows) LoggedSet.fromRow(row, catalog: catalog)];
  }

  /// See [groupSetsIntoBlocks].
  List<ExerciseBlockData> groupIntoBlocks(List<LoggedSet> sets) =>
      groupSetsIntoBlocks(sets);

  // ── Edit / delete (history) ───────────────────────────────────────────────

  PreparedDomainAction prepareHistoryEdit(
    String sessionId,
    int base,
    Map<String, Object?> input, {
    String? operationId,
  }) => _prepareHistoryEdit(sessionId, base, input, operationId: operationId);

  PreparedDomainAction _prepareHistoryEdit(
    String sessionId,
    int base,
    Map<String, Object?> input, {
    String? operationId,
    List<OperationDependency> dependencies = const [],
    CatalogSelectionEvidence? catalogSelection,
  }) {
    final set = input['set'] as Map?;
    final typed =
        input['catalog_contract'] == 1 ||
        _observedSets[set?['id']]?['catalog_set_bytes'] != null;
    final previousCatalog = _observedSets[set?['id']]?['catalog_set_bytes'];
    final selection =
        catalogSelection ??
        (previousCatalog == null
            ? null
            : (_observedCatalog[set?['id']] ?? CatalogSetResolver.preResolved())
                  .decode(previousCatalog)
                  .selection);
    return prepareDomain(
      db,
      RecordKind.workout,
      typed ? LocalActionKind.catalogWorkoutEdit : LocalActionKind.workoutEdit,
      sessionId,
      base,
      {...input, if (typed) 'catalog_contract': 1},
      operationId: operationId,
      dependencies: [
        ...dependencies,
        if (selection != null)
          ...?_catalogDependencies[selection.compatibilityKey],
      ],
      eligibility: typed
          ? SyncEligibility.unsupportedMapping
          : SyncEligibility.awaitingAttachment,
    );
  }

  PreparedDomainAction prepareCatalogSetEdit({
    required String sessionId,
    required int workoutRevision,
    required String setId,
    required int setRevision,
    required CatalogSetEvidence evidence,
    String? operationId,
    List<OperationDependency> dependencies = const [],
  }) => _prepareHistoryEdit(
    sessionId,
    workoutRevision,
    {
      'catalog_contract': 1,
      'mode': 'edit',
      // The evidence as its version 2 object and its selection, once (D3, D4).
      'selections': catalogIntentSelections([evidence]),
      'set': {
        'id': setId,
        'base': setRevision,
        'catalog': evidence.toStoredJson(),
      },
    },
    operationId: operationId,
    dependencies: dependencies,
    catalogSelection: evidence.selection,
  );
  PreparedDomainAction prepareCatalogSetAdd({
    required String sessionId,
    required int workoutRevision,
    String? setId,
    required CatalogSetEvidence evidence,
    required String blockId,
    String? originSlotId,
    int? originSlotRevision,
    bool isWarmup = false,
    int? rir,
    String? operationId,
    List<OperationDependency> dependencies = const [],
  }) => _prepareHistoryEdit(
    sessionId,
    workoutRevision,
    {
      'catalog_contract': 1,
      'mode': 'add',
      'selections': catalogIntentSelections([evidence]),
      'set': {
        'id': setId ?? domainUuid.v4(),
        'base': 0,
        'catalog': evidence.toStoredJson(),
        'block_id': blockId,
        'origin_slot_id': originSlotId,
        'origin_slot_revision': originSlotRevision,
        'is_warmup': isWarmup ? 1 : 0,
        'rir': rir,
      },
    },
    operationId: operationId,
    dependencies: dependencies,
    catalogSelection: evidence.selection,
  );
  PreparedDomainAction prepareDelete(
    String id,
    int revision, {
    bool restore = false,
  }) => prepareDomain(
    db,
    RecordKind.workout,
    restore ? LocalActionKind.workoutRestore : LocalActionKind.workoutDelete,
    id,
    revision,
    {},
  );
  Future<LocalActionResult> commitPrepared(PreparedDomainAction intent) =>
      db.apply(
        intent.action,
        (tx) => executePreparedInTransaction(tx, intent),
        expected: intent.token,
      );
  Future<Object?> executePreparedInTransaction(
    LocalTransaction tx,
    PreparedDomainAction intent,
  ) async {
    final a = intent.action;
    if (tx.action?.hash != a.hash) {
      throw const StoreException('prepared_action_mismatch');
    }
    final old = await observedRecord(
      tx,
      a.target,
      a.baseLocalRevision,
      allowDeleted: a.action == LocalActionKind.workoutRestore,
    );
    final fields = projectionFields(old);
    final rows = await tx.getAll(
      'SELECT * FROM sets WHERE profile_id=? AND session_id=? AND deleted=0',
      [tx.profileId, a.target.id],
    );
    if (a.action == LocalActionKind.workoutDelete ||
        a.action == LocalActionKind.workoutRestore) {
      final deleting = a.action == LocalActionKind.workoutDelete;
      if (!deleting && old['deleted'] != 1) {
        throw const StoreException('not_deleted');
      }
      final revision = await putDomain(
        tx,
        a.target,
        fields,
        deleted: deleting,
        sourceRevisionId: old['source_revision_id'] as String?,
      );
      if (!deleting) {
        await writeCatalogDerivations(tx, a.target.id, revision);
      }
      // Sets retain their identities and evidence; workout tombstone scopes visibility.
      final recovery = await tx.localState(
        LocalStateKind.finishedRecovery,
        'last',
      );
      Object? recovered;
      // A quarantined snapshot is kept evidence: checked before any cast or
      // decode, and never flipped. Every other status behaves as before.
      if (recovery != null && recovery['status'] != 'quarantined') {
        try {
          recovered = jsonDecode(
            utf8.decode((recovery['payload_bytes'] as List).cast<int>()),
          );
        } on FormatException {
          /* Preserve malformed/unrelated recovery bytes. */
        }
      }
      if (deleting &&
          recovery != null &&
          recovered is Map &&
          recovered['sessionId'] == a.target.id) {
        await tx.putLocalState(
          LocalStateKind.finishedRecovery,
          'last',
          Uint8List.fromList((recovery['payload_bytes'] as List).cast<int>()),
          expectedRevision: recovery['revision'] as int,
          status: 'review',
        );
      }
      return {'id': a.target.id, 'revision': revision};
    }
    if (a.action == LocalActionKind.catalogWorkoutEdit) {
      final input = intent.input;
      if (input['catalog_contract'] != 1) {
        throw const StoreException('catalog_contract_required');
      }
      final change = catalogEvidenceObject(input['set']);
      final ref = LocalRef(
        tx.profileId,
        RecordKind.workoutSet,
        change['id'] as String,
      );
      final previous = await tx.record(ref);
      final mode = input['mode'];
      if ((previous?['revision'] ?? 0) != change['base'] ||
          previous != null &&
              (previous['deleted'] == 1 ||
                  previous['session_id'] != a.target.id) ||
          previous == null && mode != 'add') {
        throw const StoreException('revision_conflict');
      }
      final next = previous == null
          ? <String, Object?>{}
          : projectionFields(previous);
      // The submitted evidence is a version 2 object (D3); the selection it
      // names is pinned first, in this transaction (D1, D4).
      final Uint8List? submitted;
      if (mode == 'delete') {
        if (change['catalog'] != null) {
          throw const StoreException('malformed_catalog_set');
        }
        submitted = null;
      } else {
        final document = change['catalog'];
        if (document is! Map) {
          throw const StoreException('malformed_catalog_set');
        }
        submitted = localBytes(catalogEvidenceObject(document));
      }
      await writeCatalogSelectionPins(
        tx,
        input['selections'],
        submitted == null
            ? const {}
            : catalogSetReferences(decodeCatalogBytes(submitted)),
        createdAt: intent.createdAt,
      );
      if (submitted != null) {
        final catalog = catalogSetResolver(tx);
        final stored = previous?['catalog_set_bytes'];
        await catalog.resolve([stored, submitted]);
        final evidence = decodeSubmittedCatalogSet(catalog, submitted);
        if (!catalogLoggingChangeAllowed(
          evidence,
          previous: stored == null ? null : catalog.decode(stored),
        )) {
          throw const StoreException('malformed_catalog_set');
        }
        await validateCatalogSelection(tx, evidence.selection);
        next.addAll({
          'exercise_id': evidence.selection.exerciseId,
          'tracking_context_id': evidence.selection.contextId,
          'catalog_set_bytes': submitted,
          'weight_kg': null,
          'reps': null,
        });
      }
      if (previous == null) {
        if (change['block_id'] is! String) {
          throw const StoreException('catalog_block_required');
        }
        final ordinal = await tx.get(
          'SELECT COALESCE(MAX(set_number),0)+1 AS n FROM sets WHERE profile_id=? AND session_id=?',
          [tx.profileId, a.target.id],
        );
        next.addAll({
          'session_id': a.target.id,
          'set_number': ordinal['n'],
          'block_id': change['block_id'],
          'origin_slot_id': change['origin_slot_id'],
          'origin_slot_revision': change['origin_slot_revision'],
          'is_warmup': change['is_warmup'],
          'rir': change['is_warmup'] == 1 ? null : change['rir'],
          'is_top_set': 0,
          'is_pr': 0,
          'created_at': intent.createdAt,
        });
      }
      next['updated_at'] = intent.createdAt;
      final setRevision = await putWorkoutSet(
        tx,
        ref,
        next,
        deleted: mode == 'delete',
        sourceRevisionId: previous?['source_revision_id'] as String?,
      );
      final revision = await putDomain(
        tx,
        a.target,
        fields,
        sourceRevisionId: old['source_revision_id'] as String?,
      );
      await writeCatalogDerivations(tx, a.target.id, revision);
      return {
        'id': a.target.id,
        'revision': revision,
        'set_id': ref.id,
        'sets': {ref.id: setRevision},
      };
    }
    if (a.action != LocalActionKind.workoutEdit) {
      throw const StoreException('unsupported_action');
    }
    final input = intent.input;
    final change = Map<String, dynamic>.from(input['set'] as Map);
    final id = change['id'] as String;
    final ref = LocalRef(tx.profileId, RecordKind.workoutSet, id);
    final previous = await tx.record(ref);
    final base = change['base'] as int;
    if ((previous?['revision'] ?? 0) != base ||
        previous?['deleted'] == 1 ||
        (previous != null && previous['session_id'] != a.target.id)) {
      throw const StoreException('revision_conflict');
    }
    if (previous == null && input['mode'] != 'add') {
      throw const StoreException('not_found');
    }
    final affectedExercise = previous?['exercise_id'] ?? change['exercise_id'];
    final ordinalRows = previous == null
        ? rows
        : rows.where(
            (r) =>
                r['exercise_id'] == affectedExercise &&
                (input['mode'] != 'delete' || r['id'] != id),
          );
    if (ordinalRows.any((r) => r['set_number'] is! int)) {
      throw const StoreException('set_order_review_required');
    }
    final next = previous == null
        ? <String, Object?>{
            'session_id': a.target.id,
            'exercise_id': change['exercise_id'],
            'set_number':
                rows.fold<int>(
                  0,
                  (n, r) => (r['set_number'] as int? ?? 0) > n
                      ? r['set_number'] as int
                      : n,
                ) +
                1,
            'is_warmup': change['is_warmup'],
            'is_top_set': 0,
            'is_pr': 0,
            'created_at': intent.createdAt,
          }
        : projectionFields(previous);
    final touched = Map<String, Object?>.from(change['fields'] as Map? ?? {});
    if (touched.keys.any((k) => !{'weight_kg', 'reps', 'rir'}.contains(k))) {
      throw const StoreException('invalid_projection_field');
    }
    next.addAll(touched);
    next['updated_at'] = intent.createdAt;
    final deleting = input['mode'] == 'delete';
    final ex = next['exercise_id'];
    if (previous == null) {
      final exercise = await tx.record(
        LocalRef(tx.profileId, RecordKind.exercise, ex as String),
      );
      if (exercise == null || exercise['deleted'] == 1) {
        throw const StoreException('missing_reference');
      }
    }
    // Only the edited set changes; its siblings keep their revisions.
    final setRevision = await putWorkoutSet(
      tx,
      ref,
      next,
      deleted: deleting,
      sourceRevisionId: previous?['source_revision_id'] as String?,
    );
    final revision = await putDomain(
      tx,
      a.target,
      fields,
      sourceRevisionId: old['source_revision_id'] as String?,
    );
    await writeCatalogDerivations(tx, a.target.id, revision);
    return {
      'id': a.target.id,
      'revision': revision,
      'set_id': id,
      'sets': {if (!deleting) id: setRevision},
    };
  }

  Future<LocalActionResult> _commitHistory(
    String key,
    PreparedDomainAction Function() prepare,
  ) async {
    final intent = _pending[key] ??= prepare();
    final outcome = await commitPrepared(intent);
    final result = jsonDecode(utf8.decode(outcome.bytes)) as Map;
    _sessionBases[intent.action.target.id] = result['revision'] as int;
    final changed = Map<String, dynamic>.from(result['sets'] as Map? ?? {});
    for (final entry in changed.entries) {
      _observedSets[entry.key]?['revision'] = entry.value;
    }
    if (identical(_pending[key], intent)) {
      _pending.remove(key);
    }
    return outcome;
  }

  Future<void> updateSet(
    String id, {
    required String weightKg,
    required int reps,
    required int? rir,
  }) {
    final row = _observedSets[id];
    if (row == null) {
      return Future.error(const StoreException('observed_revision_required'));
    }
    final sessionId = row['session_id'] as String,
        base = _sessionBases[row['session_id']];
    if (base == null) {
      return Future.error(const StoreException('observed_revision_required'));
    }
    final fields = <String, Object?>{
      if (double.tryParse(weightKg) !=
          (double.tryParse(row['weight_kg']?.toString() ?? '') ?? 0))
        'weight_kg': weightKg,
      if (reps != (row['reps'] ?? 0)) 'reps': reps,
      if (rir != row['rir']) 'rir': rir,
    };
    // Prepare executes synchronously inside _commitHistory before its first await.
    return _commitHistory(
      'set:$id',
      () => prepareHistoryEdit(sessionId, base, {
        'mode': 'edit',
        'set': {'id': id, 'base': row['revision'], 'fields': fields},
      }),
    ).then((_) {
      row.addAll(fields);
    });
  }

  Future<String> addSet(
    String sessionId,
    String exerciseId, {
    required String weightKg,
    required int reps,
    required int? rir,
    required bool isWarmup,
  }) {
    final base = _sessionBases[sessionId];
    if (base == null) {
      return Future.error(const StoreException('observed_revision_required'));
    }
    final existing = _pending['add:$sessionId'];
    final id = existing?.input['set']['id'] as String? ?? domainUuid.v4();
    return _commitHistory(
      'add:$sessionId',
      () => prepareHistoryEdit(sessionId, base, {
        'mode': 'add',
        'set': {
          'id': id,
          'base': 0,
          'exercise_id': exerciseId,
          'is_warmup': isWarmup ? 1 : 0,
          'fields': {
            'weight_kg': weightKg,
            'reps': reps,
            'rir': isWarmup ? null : rir,
          },
        },
      }),
    ).then((_) {
      _observedSets[id] = {
        'id': id,
        'revision': 1,
        'session_id': sessionId,
        'exercise_id': exerciseId,
        'weight_kg': weightKg,
        'reps': reps,
        'rir': rir,
      };
      return id;
    });
  }

  Future<void> deleteSet(String id) {
    final row = _observedSets[id];
    if (row == null) {
      return Future.error(const StoreException('observed_revision_required'));
    }
    final base = _sessionBases[row['session_id']];
    if (base == null) {
      return Future.error(const StoreException('observed_revision_required'));
    }
    return _commitHistory(
      'set:$id',
      () => prepareHistoryEdit(row['session_id'] as String, base, {
        'mode': 'delete',
        'set': {'id': id, 'base': row['revision']},
      }),
    ).then((_) {
      _observedSets.remove(id);
      _observedCatalog.remove(id);
    });
  }

  Future<Map<String, int>> allSetBases(String sessionId) async => {
    for (final row in await db.getAll(
      'SELECT id,revision FROM sets WHERE session_id=?',
      [sessionId],
    ))
      row['id'] as String: row['revision'] as int,
  };
  Future<void> deleteSession(String id, {int? observedRevision}) async {
    if (observedRevision == null) {
      throw const StoreException('observed_revision_required');
    }
    // A confirmed selected-base deletion retains its identity through unknown
    // consumer outcomes and owed postcommit callbacks, including exact replay.
    final key = 'delete:$id:$observedRevision';
    final intent = _pending[key] ??= prepareDelete(id, observedRevision);
    await commitPrepared(intent);
  }
}

/// Deterministic history remains readable; only an affected Last/rotation
/// action asks for a revision-bound preference, never a reconstructed fact.
class HistoryOrderReview implements Exception {
  HistoryOrderReview(
    this.scope,
    this.fingerprint,
    List<Map<String, dynamic>> rows, {
    this.beforeDate,
    this.excludeSessionId,
  }) : choices = List.unmodifiable(
         rows.map((r) => Map<String, dynamic>.unmodifiable(r)),
       );
  final String scope, fingerprint;
  final String? beforeDate, excludeSessionId;
  final List<Map<String, dynamic>> choices;
  @override
  String toString() => 'History order needs an explicit choice ($scope)';
}

/// Only called after TimeEvidence has strictly qualified calendar/clock/offset.
/// Compare whole UTC seconds plus arbitrary source fractional precision; raw
/// lexical offset order and DateTime microsecond truncation are not chronology.
int _compareInstants(String a, String b) {
  (int, String) key(String text) {
    final fraction = RegExp(r'\.(\d+)(?=Z|[+-]\d{2}:\d{2}$)').firstMatch(text);
    final whole = fraction == null
        ? text
        : text.replaceRange(fraction.start, fraction.end, '');
    return (
      DateTime.parse(whole).microsecondsSinceEpoch ~/ 1000000,
      fraction?.group(1) ?? '',
    );
  }

  final x = key(a), y = key(b);
  final seconds = x.$1.compareTo(y.$1);
  if (seconds != 0) return seconds;
  final width = x.$2.length > y.$2.length ? x.$2.length : y.$2.length;
  return x.$2.padRight(width, '0').compareTo(y.$2.padRight(width, '0'));
}

class LastTopReference {
  const LastTopReference(this.value) : unavailable = false;
  const LastTopReference.unavailable() : value = null, unavailable = true;
  final ({double weight, int reps, String date})? value;
  final bool unavailable;
}
