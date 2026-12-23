import 'dart:convert';
import 'dart:typed_data';
import '../store/local_store.dart';
import '../domain/evidence.dart';
import '../domain/local_action.dart';
import '../domain/catalog_execution.dart';
import '../domain/supersets.dart';
import 'catalog_execution_repository.dart';
import 'catalog_load_history.dart';
import 'exercise_repository.dart';

// ── SqlExecutor abstraction ───────────────────────────────────────────────────

/// Retained SQL executor seam. Application writes use prepared repository
/// actions below.
abstract class SqlExecutor {
  Future<void> execute(String sql, [List<Object?> params = const []]);
}

// ── Finish recovery snapshot ──────────────────────────────────────────────────

/// The selection digests the draft of a finish's [recovery] snapshot names
/// (`SessionDraft.toRecoveryJson`): each block's selection digest and each
/// set's version 2 evidence, whatever the static type of the maps holding
/// them. A snapshot in the self-contained form, or one that is not a snapshot
/// at all, names none. Never throws.
Set<String> finishRecoveryReferences(Object? recovery) {
  final draft = recovery is Map ? recovery['draft'] : null;
  final blocks = draft is Map ? draft['blocks'] : null;
  if (blocks is! List) return const {};
  final digests = <String>{};
  for (final block in blocks) {
    if (block is! Map) continue;
    if (block['catalogSelection'] case final String digest) {
      digests.add(digest);
    }
    for (final sets in [block['warmupSets'], block['workingSets']]) {
      if (sets is! List) continue;
      for (final set in sets) {
        if (set is! Map) continue;
        // Any map, not only a decoded `Map<String, dynamic>`: a reference
        // skipped here would leave its selection out of the finish. A map
        // with a key that is not a string is no evidence document.
        if (set['catalog'] case final Map catalog
            when catalog.keys.every((key) => key is String)) {
          digests.addAll(
            catalogSetReferences(Map<String, dynamic>.from(catalog)),
          );
        }
      }
    }
  }
  return digests;
}

/// What a finish stores as `finishedRecovery/last` from its [recovery]
/// snapshot: unchanged when it names no selection, and otherwise with each
/// selection it names, taken from the finish's own [selections], under its
/// draft's `selections`. The stored snapshot is then read without a store,
/// as `SessionDraft.fromJson` reads it. Its executor has already checked
/// that [selections] holds each of them.
Object? finishedRecoveryPayload(Object? recovery, Object? selections) {
  final references = finishRecoveryReferences(recovery);
  if (references.isEmpty) return recovery;
  final snapshot = recovery as Map;
  final carried = selections as Map;
  return {
    ...snapshot,
    'draft': {
      ...snapshot['draft'] as Map,
      'selections': {for (final digest in references) digest: carried[digest]},
    },
  };
}

// ── Data transfer objects ─────────────────────────────────────────────────────

/// Describes one set to be persisted at session finish.
class SetWrite {
  final String id;
  final String exerciseId;
  final int setNumber;

  /// Weight stored as TEXT (e.g. `'60.00'`) — consistent with the schema rule
  /// that NUMERIC columns are TEXT on the client.
  final Object? weightKg;

  final int reps;

  /// Untouched imported null/invalid/empty values remain evidence. The numeric
  /// fields above are explicitly the retained compatibility display fallback.
  final Map<String, Object?> rawUntouched;

  /// RIR is null for warm-up sets.
  final int? rir;

  final bool isWarmup;

  final bool isTopSet;

  final bool isPr;
  final CatalogSetEvidence? catalog;
  final String? blockId, originSlotId;
  final int? originSlotRevision;

  /// The `superset_id` of the set's exercise. [WorkoutRepository.prepareFinish]
  /// writes it only when it forms a superset.
  final String? supersetId;

  const SetWrite({
    required this.id,
    required this.exerciseId,
    required this.setNumber,
    required this.weightKg,
    required this.reps,
    this.rawUntouched = const {},
    required this.rir,
    required this.isWarmup,
    this.isTopSet = false,
    this.isPr = false,
    this.catalog,
    this.blockId,
    this.originSlotId,
    this.originSlotRevision,
    this.supersetId,
  });
}

/// Describes one session to be persisted at session finish.
class SessionWrite {
  final String id;
  final String dateIso;
  final String? dayTemplateId;
  final String? splitLabel;
  final int? durationMin;
  final List<SetWrite> sets;

  const SessionWrite({
    required this.id,
    required this.dateIso,
    this.dayTemplateId,
    this.splitLabel,
    this.durationMin,
    required this.sets,
  });
}

/// SQLite workflow state and authored workout aggregate. This boundary is pure
/// Dart so process recovery exercises exactly the implementation used by Flutter.
class WorkoutRepository {
  const WorkoutRepository.local(this.db);
  final LocalDatabase db;
  static const activeKey = 'active';
  static const finishedKey = 'last';

  PreparedDomainAction prepareFinish({
    required SessionWrite write,
    required int baseRevision,
    required Map<String, int> setBases,
    required Map<String, Object?> recovery,
    required int draftRevision,
    required String draftId,
    String? operationId,
    List<OperationDependency> dependencies = const [],
    Map<String, Object?>? finishTimeEvidence,
    Iterable<CatalogSelectionEvidence> recoverySelections = const [],
  }) {
    final catalog = [
      for (final set in write.sets)
        if (set.catalog != null) set.catalog!,
    ];
    // Each selection the sets name, and each one the recovery snapshot names
    // by digest (`SessionDraft.toRecoveryJson`), once (storage footprint D4).
    final selections = catalogIntentSelections(catalog);
    final available = {
      for (final selection in recoverySelections) selection.digest: selection,
    };
    for (final digest in finishRecoveryReferences(recovery)) {
      if (selections.containsKey(digest)) continue;
      final selection = available[digest];
      if (selection == null) throw const StoreException('catalog_pin_missing');
      selections[digest] = selection.toJson();
    }
    // An ID that forms no superset is not written.
    String block(SetWrite set) => set.blockId ?? set.exerciseId;
    final supersets = readSupersets(
      write.sets,
      block: block,
      supersetId: (set) => set.supersetId,
    ).byBlock;
    return prepareDomain(
      db,
      RecordKind.workout,
      catalog.isNotEmpty
          ? (baseRevision == 0
                ? LocalActionKind.catalogWorkoutFinish
                : LocalActionKind.catalogWorkoutReplace)
          : (baseRevision == 0
                ? LocalActionKind.workoutFinish
                : LocalActionKind.workoutReplace),
      write.id,
      baseRevision,
      {
        if (catalog.isNotEmpty) 'catalog_contract': 1,
        if (selections.isNotEmpty) 'selections': selections,
        'session': {
          'date': write.dateIso,
          'original_day_id': write.dayTemplateId,
          'split_label': write.splitLabel,
          'duration_min': write.durationMin,
        },
        'sets': [
          for (final set in write.sets)
            {
              'id': set.id,
              'exercise_id': set.exerciseId,
              'set_number': set.setNumber,
              'weight_kg': set.catalog != null ? null : set.weightKg,
              'reps': set.catalog != null
                  ? null
                  : set.rawUntouched.containsKey('reps')
                  ? set.rawUntouched['reps']
                  : set.reps,
              'rir': set.rawUntouched.containsKey('rir')
                  ? set.rawUntouched['rir']
                  : set.rir,
              'is_warmup': set.rawUntouched.containsKey('is_warmup')
                  ? set.rawUntouched['is_warmup']
                  : set.isWarmup
                  ? 1
                  : 0,
              if (set.catalog != null) ...{
                // The evidence as its canonical object, never as a JSON number
                // array (D3); the column keeps its canonical bytes.
                'catalog_set_bytes': set.catalog!.toStoredJson(),
                'tracking_context_id': set.catalog!.selection.contextId,
              },
              if (set.blockId != null) 'block_id': set.blockId,
              if (set.originSlotId != null) 'origin_slot_id': set.originSlotId,
              if (set.originSlotRevision != null)
                'origin_slot_revision': set.originSlotRevision,
              if (supersets[block(set)] case final superset?)
                'superset_id': superset.id,
            },
        ],
        'set_bases': setBases,
        'recovery': recovery,
        'draft_revision': draftRevision,
        'draft_id': draftId,
        if (finishTimeEvidence != null)
          'finish_time_evidence': finishTimeEvidence,
      },
      operationId: operationId,
      dependencies: dependencies,
      eligibility: catalog.isNotEmpty
          ? SyncEligibility.unsupportedMapping
          : SyncEligibility.awaitingAttachment,
    );
  }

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
    tx.requireRef(a.target, kind: RecordKind.workout);
    final input = intent.input;
    final old = a.baseLocalRevision == 0
        ? null
        : await observedRecord(tx, a.target, a.baseLocalRevision);
    final state = await tx.localState(LocalStateKind.draft, activeKey);
    if (state == null ||
        state['status'] != 'active' ||
        state['revision'] != input['draft_revision']) {
      throw const StoreException('stale_local_state');
    }
    final draft =
        jsonDecode(utf8.decode((state['payload_bytes'] as List).cast<int>()))
            as Map;
    if (draft['draftId'] != input['draft_id']) {
      throw const StoreException('stale_local_state');
    }
    final session = <String, Object?>{
      if (old != null) ...projectionFields(old),
      ...Map<String, Object?>.from(input['session'] as Map),
    };
    final originalDay = old?['original_day_id'] ?? session['original_day_id'];
    session['original_day_id'] = originalDay;
    if (old != null) {
      session['date'] = old['date'];
    }
    final day = originalDay == null
        ? null
        : await tx.record(
            LocalRef(
              tx.profileId,
              RecordKind.trainingDay,
              originalDay as String,
            ),
          );
    session['day_template_id'] = day == null || day['deleted'] == 1
        ? null
        : originalDay;
    session['created_at'] = old?['created_at'] ?? intent.createdAt;
    session['finished_at'] = intent.createdAt;
    if (old != null) {
      session['notes'] = old['notes'];
    }
    final existing = await tx.getAll(
      'SELECT * FROM sets WHERE profile_id=? AND session_id=?',
      [tx.profileId, a.target.id],
    );
    final bases = Map<String, dynamic>.from(input['set_bases'] as Map);
    for (final row in existing) {
      if (bases[row['id']] != row['revision']) {
        throw const StoreException('revision_conflict');
      }
    }
    final sets = (input['sets'] as List)
        .map((x) => Map<String, dynamic>.from(x as Map))
        .toList();
    final ids = sets.map((x) => x['id']).toSet();
    if (ids.length != sets.length) {
      throw const StoreException('duplicate_identity');
    }
    // Submitted evidence is a version 2 object (D3): its canonical bytes are
    // what the set row keeps. The selections it and the recovery snapshot
    // name are pinned first, in this transaction (D1, D4).
    final submitted = <Uint8List?>[];
    final referenced = finishRecoveryReferences(input['recovery']).toSet();
    for (final set in sets) {
      final document = set['catalog_set_bytes'];
      if (document == null) {
        submitted.add(null);
        continue;
      }
      if (input['catalog_contract'] != 1) {
        throw const StoreException('catalog_contract_required');
      }
      if (document is! Map) throw const StoreException('malformed_catalog_set');
      final json = catalogEvidenceObject(document);
      referenced.addAll(catalogSetReferences(json));
      submitted.add(localBytes(json));
    }
    await writeCatalogSelectionPins(
      tx,
      input['selections'],
      referenced,
      createdAt: intent.createdAt,
    );
    // One batch for the stored and the submitted set evidence.
    final catalog = catalogSetResolver(tx);
    await catalog.resolve([
      for (final row in existing) row['catalog_set_bytes'],
      ...submitted,
    ]);
    // What this workout's sets already name, and what each plan slot named
    // when the workout started from it.
    final held = storedSetSelections(
      catalog,
      existing.where((row) => row['deleted'] == 0),
    );
    final slots = <(Object?, Object?), CatalogSelectionEvidence?>{};
    Future<CatalogSelectionEvidence?> slotSelection(
      Object? id,
      Object? revision,
    ) async => id == null || revision == null
        ? null
        : slots.containsKey((id, revision))
        ? slots[(id, revision)]
        : slots[(id, revision)] = await _slotSelectionIn(tx, id, revision);
    final revision = await putDomain(
      tx,
      a.target,
      session,
      sourceRevisionId: old?['source_revision_id'] as String?,
    );
    for (final row in existing.where(
      (r) => !ids.contains(r['id']) && r['deleted'] == 0,
    )) {
      await putWorkoutSet(
        tx,
        LocalRef(tx.profileId, RecordKind.workoutSet, row['id'] as String),
        projectionFields(row),
        deleted: true,
        sourceRevisionId: row['source_revision_id'] as String?,
      );
    }
    for (var index = 0; index < sets.length; index++) {
      final values = sets[index];
      final id = values.remove('id') as String;
      final ref = LocalRef(tx.profileId, RecordKind.workoutSet, id);
      final previous = await tx.record(ref);
      if (previous != null &&
          (previous['session_id'] != a.target.id ||
              previous['deleted'] == 1 ||
              bases[id] != previous['revision'])) {
        throw const StoreException('revision_conflict');
      }
      final exercise = await tx.record(
        LocalRef(
          tx.profileId,
          RecordKind.exercise,
          values['exercise_id'] as String,
        ),
      );
      if (exercise == null || (exercise['deleted'] == 1 && previous == null)) {
        throw const StoreException('missing_reference');
      }
      final bytes = submitted[index];
      if (bytes != null) {
        final evidence = decodeSubmittedCatalogSet(catalog, bytes);
        if (evidence.selection.exerciseId != values['exercise_id'] ||
            evidence.selection.contextId != values['tracking_context_id'] ||
            !catalogLoggingChangeAllowed(
              evidence,
              previous: previous?['catalog_set_bytes'] == null
                  ? null
                  : catalog.decode(previous!['catalog_set_bytes']!),
            ) ||
            values['block_id'] == null) {
          throw const StoreException('malformed_catalog_set');
        }
        await validateSavedCatalogSelection(
          tx,
          evidence.selection,
          stored: [
            ...held,
            await slotSelection(
              values['origin_slot_id'],
              values['origin_slot_revision'],
            ),
          ],
        );
        values['catalog_set_bytes'] = bytes;
        values['weight_kg'] = null;
        values['reps'] = null;
      } else if (previous?['catalog_set_bytes'] != null) {
        throw const StoreException('catalog_evidence_required');
      }
      // Finishing again without the superset ends it.
      if (previous?['superset_id'] != null) {
        values.putIfAbsent('superset_id', () => null);
      }
      values.addAll({
        'session_id': a.target.id,
        'set_number': index + 1,
        'is_top_set': previous == null ? 0 : previous['is_top_set'],
        'is_pr': previous == null ? 0 : previous['is_pr'],
        'created_at': previous?['created_at'] ?? intent.createdAt,
        'updated_at': intent.createdAt,
      });
      await putWorkoutSet(tx, ref, {
        if (previous != null) ...projectionFields(previous),
        ...values,
      }, sourceRevisionId: previous?['source_revision_id'] as String?);
    }
    if (sets.any((set) => set['catalog_set_bytes'] != null)) {
      await writeCatalogDerivations(tx, a.target.id, revision);
    }
    await tx.putLocalState(
      LocalStateKind.draft,
      activeKey,
      localBytes({'draftId': input['draft_id']}),
      expectedRevision: state['revision'] as int,
      status: 'completed',
    );
    final previousRecovery = await tx.localState(
      LocalStateKind.finishedRecovery,
      finishedKey,
    );
    await tx.putLocalState(
      LocalStateKind.finishedRecovery,
      finishedKey,
      localBytes(
        finishedRecoveryPayload(input['recovery'], input['selections']),
      ),
      expectedRevision: previousRecovery?['revision'] as int? ?? 0,
    );
    final timer = await tx.localState(LocalStateKind.timer, activeKey);
    await tx.putLocalState(
      LocalStateKind.timer,
      activeKey,
      localBytes({
        'draftId': input['draft_id'],
        'restStart': null,
        'restTotal': 0,
      }),
      expectedRevision: timer?['revision'] as int? ?? 0,
      status: 'completed',
    );
    return {'id': a.target.id, 'revision': revision};
  }
}

/// The selections the live sets [rows] already name, one of each, decoded by
/// [catalog], which has resolved them. A row that cannot be read here names
/// none.
List<CatalogSelectionEvidence> storedSetSelections(
  CatalogSetResolver catalog,
  Iterable<Map<String, dynamic>> rows,
) {
  final selections = <CatalogSelectionEvidence>{};
  for (final row in rows) {
    final bytes = row['catalog_set_bytes'];
    if (bytes == null) continue;
    try {
      selections.add(catalog.decode(bytes).selection);
    } on Object {
      continue;
    }
  }
  return selections.toList();
}

/// The selection the plan slot [id] named at [revision], or null.
Future<CatalogSelectionEvidence?> _slotSelectionIn(
  LocalRead tx,
  Object id,
  Object revision,
) async {
  final row = await tx.getOptional(
    'SELECT payload_bytes FROM record_revisions '
    'WHERE profile_id=? AND kind=? AND record_id=? AND revision=?',
    [tx.profileId, RecordKind.trainingSlot.name, id, revision],
  );
  if (row == null) return null;
  try {
    final bytes = decodeCatalogBytes(
      row['payload_bytes']!,
    )['catalog_selection_bytes'];
    return bytes == null
        ? null
        : CatalogSelectionEvidence.fromJson(decodeCatalogBytes(bytes));
  } on Object {
    return null;
  }
}

/// Writes one `workoutSet` revision and its projection row, as [putDomain]
/// does, except for its catalog set evidence (storage footprint D3): the
/// revision payload carries `catalog_set_bytes` as the evidence's canonical
/// JSON object, never as a JSON number array, while the `sets` column keeps
/// its canonical bytes. A set without evidence goes to [putDomain], which
/// refuses it ([requireCatalogBytes]). A revision of stored evidence that is
/// not a JSON object (never written by a catalog build) is refused, not
/// re-encoded.
Future<int> putWorkoutSet(
  LocalTransaction tx,
  LocalRef ref,
  Map<String, Object?> fields, {
  bool deleted = false,
  String? sourceRevisionId,
}) async {
  tx.requireRef(ref, kind: RecordKind.workoutSet);
  final stored = fields['catalog_set_bytes'];
  if (stored == null) {
    return putDomain(
      tx,
      ref,
      fields,
      deleted: deleted,
      sourceRevisionId: sourceRevisionId,
    );
  }
  // Passes here, as the branch needs the evidence: one check, every write.
  requireCatalogBytes(tx, ref.kind, fields);
  final projection = Map<String, Object?>.from(fields);
  for (final key
      in projection.keys.where((key) => key.endsWith('_bytes')).toList()) {
    final value = projection[key];
    if (value is List && value is! Uint8List) {
      projection[key] = Uint8List.fromList(value.cast<int>());
    }
  }
  final Map<String, dynamic> evidence;
  try {
    evidence = decodeCatalogBytes(stored);
  } on Object {
    throw const StoreException('malformed_catalog_set');
  }
  final revision = await tx.writeRevision(
    ref,
    localBytes({...projection, 'catalog_set_bytes': evidence}),
    deleted: deleted,
    sourceRevisionId: sourceRevisionId,
  );
  await tx.putRecord(
    ref,
    revision,
    projection,
    deleted: deleted,
    sourceRevisionId: sourceRevisionId,
  );
  return revision;
}

/// An immutable local-state request; drafts/timers never become public actions.
final class PreparedWorkflowState {
  PreparedWorkflowState(
    LocalDatabase db,
    Map<String, Object?> draft,
    Map<String, Object?> timer,
    this.expectedRevision, {
    this.status = 'active',
  }) : token = db.token,
       bytes = List.unmodifiable(localBytes(draft)),
       timerBytes = List.unmodifiable(localBytes(timer));
  final StoreToken token;
  final int expectedRevision;
  final String status;
  final List<int> bytes, timerBytes;
}

Future<int> commitWorkflowState(
  LocalDatabase db,
  PreparedWorkflowState intent,
) => db.writeTransaction(
  (tx) => executeWorkflowStateInTransaction(tx, intent),
  expected: intent.token,
);
Future<int> executeWorkflowStateInTransaction(
  LocalTransaction tx,
  PreparedWorkflowState intent,
) async {
  if (tx.profileId != intent.token.profileId) {
    throw const StoreException('foreign_profile');
  }
  if (tx.token.generation != intent.token.generation) {
    throw const StoreException('stale_generation');
  }
  final previous = await tx.localState(
    LocalStateKind.draft,
    WorkoutRepository.activeKey,
  );
  final bytes = localBytes(jsonDecode(utf8.decode(intent.bytes)));
  final timerBytes = localBytes(jsonDecode(utf8.decode(intent.timerBytes)));
  // A failed forwarding COMMIT can be reconciled by exact frozen bytes.
  if (previous != null &&
      previous['revision'] == intent.expectedRevision + 1 &&
      previous['status'] == intent.status &&
      base64Encode((previous['payload_bytes'] as List).cast<int>()) ==
          base64Encode(bytes)) {
    final timer = await tx.localState(
      LocalStateKind.timer,
      WorkoutRepository.activeKey,
    );
    if (timer == null ||
        base64Encode((timer['payload_bytes'] as List).cast<int>()) !=
            base64Encode(timerBytes)) {
      throw const StoreException('workflow_state_mismatch');
    }
    return previous['revision'] as int;
  }
  final revision = await tx.putLocalState(
    LocalStateKind.draft,
    WorkoutRepository.activeKey,
    bytes,
    expectedRevision: intent.expectedRevision,
    status: intent.status,
  );
  final timer = await tx.localState(
    LocalStateKind.timer,
    WorkoutRepository.activeKey,
  );
  await tx.putLocalState(
    LocalStateKind.timer,
    WorkoutRepository.activeKey,
    timerBytes,
    expectedRevision: timer?['revision'] as int? ?? 0,
    status: intent.status,
  );
  return revision;
}

class UnsavedEditors {
  UnsavedEditors._();

  static final instance = UnsavedEditors._();

  final _open = <Object, ({String kind, bool Function() unsaved})>{};
  final _owed = <String, ({String kind, Future<void> Function() write})>{};

  /// Records that [write] (the latest value for [key]) has not landed yet.
  /// Replaces an older owed write for the same key.
  void owe(String key, String kind, Future<void> Function() write) =>
      _owed[key] = (kind: kind, write: write);

  /// [write] landed: [key] is no longer owed, unless a newer write for it
  /// was owed meanwhile.
  void paid(String key, Future<void> Function() write) {
    if (identical(_owed[key]?.write, write)) {
      _owed.remove(key);
    }
  }

  /// Whether a write for [key] is still owed.
  bool isOwed(String key) => _owed.containsKey(key);

  /// Retries every owed write once; one that fails again stays owed. A
  /// write superseded while an earlier retry was awaited (a newer edit of
  /// the same key landed or was owed meanwhile) is skipped, never replayed
  /// over the newer value. Returns each failure by key.
  Future<Map<String, Object>> retryOwed() async {
    final failures = <String, Object>{};
    for (final MapEntry(:key, :value) in _owed.entries.toList()) {
      if (!identical(_owed[key]?.write, value.write)) {
        continue;
      }
      try {
        await value.write();
        paid(key, value.write);
      } catch (error) {
        // Still owed; the next flush retries it and fails until it is paid.
        failures[key] = error;
      }
    }
    return failures;
  }

  /// The kind [key] is owed as, or null when it is not owed.
  String? kindOf(String key) => _owed[key]?.kind;

  /// Every owed key with its kind.
  List<({String key, String kind})> owed() => [
    for (final MapEntry(:key, :value) in _owed.entries)
      (key: key, kind: value.kind),
  ];

  /// Drops the owed write for [key] after the user explicitly discarded it
  /// (a History edit that can never land). Nothing else removes owed work.
  void discard(String key) => _owed.remove(key);

  void resetForTesting() {
    _open.clear();
    _owed.clear();
  }

  /// Retries every owed write once, then throws `unsaved_editor_input` while
  /// a write is still owed or, with [includeOpenForms], while an open form
  /// holds unsaved input. Backup, export and close keep the strict default.
  /// The lifecycle flush passes false: a form that is merely open owes
  /// nothing yet, so only a write that failed to land makes it fail.
  Future<void> drainOrThrow({bool includeOpenForms = true}) async {
    await retryOwed();
    if (includeOpenForms ? unsaved().isNotEmpty : _owed.isNotEmpty) {
      throw const StoreException('unsaved_editor_input');
    }
  }

  /// Registers an open form of [kind]; pass the returned handle to
  /// [unregister] when it closes.
  Object register(String kind, bool Function() hasUnsavedInput) {
    final handle = Object();
    _open[handle] = (kind: kind, unsaved: hasUnsavedInput);
    return handle;
  }

  void unregister(Object handle) => _open.remove(handle);

  /// Kinds of the open forms holding unsaved input and of owed writes,
  /// sorted.
  List<String> unsaved() => ({
    for (final f in _open.values)
      if (f.unsaved()) f.kind,
    for (final o in _owed.values) o.kind,
  }).toList()..sort();
}
