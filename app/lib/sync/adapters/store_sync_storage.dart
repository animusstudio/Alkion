import 'dart:convert';
import 'dart:typed_data';

import 'package:sqlite3/common.dart' show SqliteException;

import '../../data/catalog_execution_repository.dart' show catalogSetResolver;
import '../../domain/evidence.dart' show localBytes;
import '../../domain/supersets.dart';
import '../../store/local_store.dart';
import '../../store/schema.dart' show supersetsColumns;
import '../../store/sync_tables.dart';
import '../engine/sync_storage.dart';

/// [SyncStorage] over the profile store's migration-10 tables. Reads run in
/// one read transaction and writes in one write transaction of the store's
/// serialized writer, so a write here waits for, and never interleaves
/// with, any other write of the profile. Reads are serialized too: a body
/// must not await another store transaction or store read (it would wait
/// for itself); profile writes go through the transaction it is given.
final class StoreSyncStorage implements SyncStorage<LocalTransaction> {
  /// The statements that look for replaced rows, for a test of their query
  /// plans: they run after every cycle, over the whole history.
  static String get replacedRowsSql => _Reader._replacedRows;
  static String writtenRowsSql(SyncLocalKind kind) =>
      _Reader._writtenRows(kind);

  StoreSyncStorage(this.database);
  final LocalDatabase database;

  @override
  Future<T> read<T>(Future<T> Function(SyncStorageReader sync) body) =>
      database.readTransaction((tx) => body(_Reader(tx)));

  @override
  Future<T> transaction<T>(
    Future<T> Function(SyncStorageWriter sync, LocalTransaction records) body,
  ) => database.writeTransaction((tx) => body(_Writer(tx), tx));

  /// A statement SQLite could not run, or the store saying that it cannot
  /// be used now. Every other [StoreException] is a refusal of one write,
  /// which is the record's. So is a constraint or trigger that refused a
  /// statement (`SQLITE_CONSTRAINT`): the transaction has rolled back, the
  /// store has reopened its pool, and the same values would be refused the
  /// same way in every cycle.
  @override
  bool isStoreFailure(Object error) =>
      (error is SqliteException && error.resultCode != _sqliteConstraint) ||
      (error is StoreException &&
          const {
            'foreign_profile',
            'stale_generation',
            'recovery_required',
            'expired_transaction_context',
          }.contains(error.category));
}

/// The primary result code of a refused constraint, check or trigger.
const _sqliteConstraint = 19;

String _time(DateTime time) => utcMillis(time);
DateTime? _parse(Object? text) =>
    text == null ? null : DateTime.parse(text as String);
Uint8List? _bytes(Object? value) =>
    value == null ? null : Uint8List.fromList((value as List).cast<int>());

Uint8List _encodeRevisions(List<LocalRevision> revisions) => Uint8List.fromList(
  utf8.encode(
    jsonEncode([
      for (final r in revisions) [r.kind, r.id, r.revision],
    ]),
  ),
);

List<LocalRevision> _decodeRevisions(Object? bytes) => [
  for (final entry
      in jsonDecode(utf8.decode((bytes as List).cast<int>())) as List)
    LocalRevision(
      (entry as List)[0] as String,
      entry[1] as String,
      entry[2] as int,
    ),
];

const _keptReasons = {
  KeptAsideReason.localWork: 'local_work',
  KeptAsideReason.missingDependency: 'missing_dependency',
  KeptAsideReason.unknownBody: 'unknown_body',
  KeptAsideReason.malformedBody: 'malformed_body',
};

class _Reader implements SyncStorageReader {
  _Reader(this.tx);
  final LocalRead tx;
  String get profileId => tx.profileId;

  Future<int?> _ref(SyncAccountKey key) async =>
      (await tx.getOptional(
            'SELECT account_ref FROM sync_accounts WHERE profile_id=? AND server_address=? AND server_id=? AND account_id=?',
            [profileId, key.serverAddress, key.serverId, key.accountId],
          ))?['account_ref']
          as int?;

  @override
  Future<SyncAccountState?> account(SyncAccountKey key) async {
    final row = await tx.getOptional(
      'SELECT * FROM sync_accounts WHERE profile_id=? AND server_address=? AND server_id=? AND account_id=?',
      [profileId, key.serverAddress, key.serverId, key.accountId],
    );
    return row == null ? null : _accountOf(row);
  }

  @override
  Future<List<SyncAccountState>> accounts() async => [
    for (final row in await tx.getAll(
      'SELECT * FROM sync_accounts WHERE profile_id=? ORDER BY account_ref',
      [profileId],
    ))
      _accountOf(row),
  ];

  SyncAccountState _accountOf(Map<String, dynamic> row) {
    final collections = row['collections'] as String?;
    return SyncAccountState(
      key: SyncAccountKey(
        serverAddress: row['server_address'] as String,
        serverId: row['server_id'] as String,
        accountId: row['account_id'] as String,
      ),
      epoch: row['epoch'] as String?,
      feedCursor: row['feed_cursor'] as String?,
      lastSuccessAt: _parse(row['last_success_at']),
      lastFullCheckAt: _parse(row['last_full_check_at']),
      firstConnectionDone: row['first_connection_done'] == 1,
      position: RevisionPosition(
        row['record_position'] as int,
        row['setting_position'] as int,
      ),
      mergeAnswer: row['merge_answer'] == null
          ? null
          : SyncMergeAnswer.values.byName(row['merge_answer'] as String),
      mergeAnsweredAt: _parse(row['merge_answered_at']),
      collections: collections == null
          ? null
          : {
              for (final entry in (jsonDecode(collections) as Map).entries)
                SyncCollection.values.byName(entry.key as String):
                    entry.value as bool,
            },
    );
  }

  SyncRecordState _recordOf(Map<String, dynamic> row) => SyncRecordState(
    collection: SyncCollection.values.byName(row['collection'] as String),
    wireId: row['wire_id'] as String,
    local: row['local_kind'] == null
        ? null
        : SyncLocalRecord(
            SyncLocalKind.values.byName(row['local_kind'] as String),
            row['local_id'] as String,
          ),
    serverVersion: row['server_version'] as String?,
    serverDeleted: row['server_deleted'] == null
        ? null
        : row['server_deleted'] == 1,
    settled: row['settled_revisions'] == null
        ? null
        : _decodeRevisions(row['settled_revisions']),
    settledAt: _parse(row['settled_at']),
    matched: row['matched_revisions'] == null
        ? null
        : _decodeRevisions(row['matched_revisions']),
    rejection: row['rejected_reason'] == null
        ? null
        : SyncRejection(
            changeId: row['rejected_change_id'] as String,
            reason: row['rejected_reason'] as String,
            detail: _bytes(row['rejected_detail']),
            at: _parse(row['rejected_at'])!,
          ),
    missingSince: _parse(row['missing_since']),
  );

  @override
  Future<SyncRecordState?> record(
    SyncAccountKey key,
    SyncCollection collection,
    String wireId,
  ) async {
    final ref = await _ref(key);
    if (ref == null) return null;
    final row = await tx.getOptional(
      'SELECT * FROM sync_records WHERE profile_id=? AND account_ref=? AND collection=? AND wire_id=?',
      [profileId, ref, collection.name, wireId],
    );
    return row == null ? null : _recordOf(row);
  }

  @override
  Future<SyncRecordState?> recordFor(
    SyncAccountKey key,
    SyncLocalRecord local,
  ) async {
    final ref = await _ref(key);
    if (ref == null) return null;
    final rows = await tx.getAll(
      'SELECT * FROM sync_records WHERE profile_id=? AND account_ref=? AND local_kind=? AND local_id=? ORDER BY collection,wire_id',
      [profileId, ref, local.kind.name, local.id],
    );
    return rows.isEmpty ? null : _recordOf(rows.first);
  }

  @override
  Future<List<SyncRecordState>> records(SyncAccountKey key) async {
    final ref = await _ref(key);
    if (ref == null) return const [];
    return [
      for (final row in await tx.getAll(
        'SELECT * FROM sync_records WHERE profile_id=? AND account_ref=? ORDER BY collection,wire_id',
        [profileId, ref],
      ))
        _recordOf(row),
    ];
  }

  /// Records whose current server version wrote a row directly over a
  /// revision no server wrote. The revisions the servers wrote are walked
  /// once; one that is a row's first (a record only ever received) ends
  /// there.
  static const _replacedRows =
      'SELECT * FROM sync_records WHERE profile_id=?1 AND account_ref=?2 AND server_version IS NOT NULL '
      "AND (collection='settings' OR (collection,wire_id,server_version) IN ("
      'SELECT o.collection,o.wire_id,o.server_version FROM sync_revision_origins o '
      'WHERE o.profile_id=?1 AND o.revision>1 AND o.server_address=?3 AND o.server_id=?4 AND o.account_id=?5 AND o.epoch=?6 '
      'AND NOT EXISTS (SELECT 1 FROM sync_revision_origins q WHERE q.profile_id=o.profile_id AND q.kind=o.kind '
      'AND q.record_id=o.record_id AND q.revision=o.revision-1))) ORDER BY collection,wire_id';

  @override
  Future<List<SyncRecordState>> recordsWithReplacedRows(
    SyncAccountKey key,
    String epoch,
  ) async {
    final ref = await _ref(key);
    if (ref == null) return const [];
    return [
      for (final row in await tx.getAll(_replacedRows, [
        profileId,
        ref,
        key.serverAddress,
        key.serverId,
        key.accountId,
        epoch,
      ]))
        _recordOf(row),
    ];
  }

  static const _changeSelect =
      'SELECT c.*,s.state,s.sent_at,a.answer_bytes,a.answered_at FROM sync_changes c '
      'JOIN sync_change_states s ON s.profile_id=c.profile_id AND s.change_id=c.change_id '
      'LEFT JOIN sync_change_answers a ON a.profile_id=c.profile_id AND a.change_id=c.change_id';

  FrozenChange _changeOf(Map<String, dynamic> row) => FrozenChange(
    changeId: row['change_id'] as String,
    collection: SyncCollection.values.byName(row['collection'] as String),
    wireId: row['wire_id'] as String,
    baseVersion: row['base_version'] as String?,
    baseDeleted: row['base_deleted'] == null ? null : row['base_deleted'] == 1,
    bytes: _bytes(row['change_bytes'])!,
    localRevisions: _decodeRevisions(row['local_revisions']),
    frozenAt: _parse(row['frozen_at'])!,
    state: SyncChangeState.values.byName(row['state'] as String),
    sentAt: _parse(row['sent_at']),
    answer: _bytes(row['answer_bytes']),
    answeredAt: _parse(row['answered_at']),
  );

  @override
  Future<FrozenChange?> change(String changeId) async {
    final row = await tx.getOptional(
      '$_changeSelect WHERE c.profile_id=? AND c.change_id=?',
      [profileId, changeId],
    );
    return row == null ? null : _changeOf(row);
  }

  @override
  Future<List<FrozenChange>> changes(
    SyncAccountKey key, {
    Set<SyncChangeState>? states,
  }) async {
    final ref = await _ref(key);
    if (ref == null || (states != null && states.isEmpty)) return const [];
    // The states are filtered in the query (index
    // `sync_change_states_state`): the answered changes stay in the history
    // and are not read with their bytes in every cycle.
    final wanted = states == null
        ? ''
        : ' AND s.state IN (${List.filled(states.length, '?').join(',')})';
    return [
      for (final row in await tx.getAll(
        '$_changeSelect WHERE c.profile_id=? AND c.account_ref=?$wanted '
        'ORDER BY c.rowid',
        [profileId, ref, ...?states?.map((state) => state.name)],
      ))
        _changeOf(row),
    ];
  }

  @override
  Future<FrozenChange?> openChange(
    SyncAccountKey key,
    SyncCollection collection,
    String wireId,
  ) async {
    final ref = await _ref(key);
    if (ref == null) return null;
    final row = await tx.getOptional(
      "$_changeSelect WHERE c.profile_id=? AND c.account_ref=? AND c.collection=? AND c.wire_id=? AND s.state IN ('waiting','sent') ORDER BY c.rowid LIMIT 1",
      [profileId, ref, collection.name, wireId],
    );
    return row == null ? null : _changeOf(row);
  }

  KeptAsideCopy _keptOf(Map<String, dynamic> row) => KeptAsideCopy(
    collection: SyncCollection.values.byName(row['collection'] as String),
    wireId: row['wire_id'] as String,
    serverVersion: row['server_version'] as String,
    bytes: _bytes(row['record_bytes'])!,
    reason: _keptReasons.entries
        .firstWhere((e) => e.value == row['reason'])
        .key,
    keptAt: _parse(row['kept_at'])!,
  );

  @override
  Future<List<KeptAsideCopy>> keptAside(SyncAccountKey key) async {
    final ref = await _ref(key);
    if (ref == null) return const [];
    return [
      for (final row in await tx.getAll(
        'SELECT * FROM sync_kept_aside WHERE profile_id=? AND account_ref=? ORDER BY collection,wire_id',
        [profileId, ref],
      ))
        _keptOf(row),
    ];
  }

  @override
  Future<KeptAsideCopy?> keptAsideCopy(
    SyncAccountKey key,
    SyncCollection collection,
    String wireId,
  ) async {
    final ref = await _ref(key);
    if (ref == null) return null;
    final row = await tx.getOptional(
      'SELECT * FROM sync_kept_aside WHERE profile_id=? AND account_ref=? AND collection=? AND wire_id=?',
      [profileId, ref, collection.name, wireId],
    );
    return row == null ? null : _keptOf(row);
  }

  @override
  Future<RevisionPosition> latestPosition() async {
    final row = await tx.get(
      'SELECT (SELECT COALESCE(MAX(rowid),0) FROM record_revisions) AS records,'
      '(SELECT COALESCE(MAX(position),0) FROM sync_setting_revisions WHERE profile_id=?) AS settings',
      [profileId],
    );
    return RevisionPosition(row['records'] as int, row['settings'] as int);
  }

  /// `record_revisions` is append-only (its update and delete triggers
  /// refuse), so its rowid grows with every insert and orders the history.
  static const _changedRecords = '''
WITH changed AS (
  SELECT r.rowid AS pos,r.kind,r.record_id FROM record_revisions r
  WHERE r.profile_id=?1 AND r.rowid>?2 AND r.rowid<=?3 AND (?4=1 OR NOT EXISTS (
    SELECT 1 FROM sync_revision_origins o WHERE o.profile_id=r.profile_id
      AND o.kind=r.kind AND o.record_id=r.record_id AND o.revision=r.revision
      AND o.server_address=?5 AND o.server_id=?6 AND o.account_id=?7))
), owners AS (
  SELECT c.pos,
    CASE c.kind WHEN 'catalogBinding' THEN 'exercise' WHEN 'trackingContext' THEN 'exercise'
      WHEN 'trainingSlot' THEN 'trainingDay' WHEN 'workoutSet' THEN 'workout' ELSE c.kind END AS owner_kind,
    CASE c.kind
      WHEN 'catalogBinding' THEN (SELECT b.exercise_id FROM exercise_catalog_bindings b WHERE b.profile_id=?1 AND b.id=c.record_id)
      WHEN 'trackingContext' THEN (SELECT t.exercise_id FROM exercise_tracking_contexts t WHERE t.profile_id=?1 AND t.id=c.record_id)
      WHEN 'trainingSlot' THEN (SELECT i.day_template_id FROM day_template_items i WHERE i.profile_id=?1 AND i.id=c.record_id)
      WHEN 'workoutSet' THEN (SELECT s.session_id FROM sets s WHERE s.profile_id=?1 AND s.id=c.record_id)
      ELSE c.record_id END AS owner_id
  FROM changed c)
SELECT owner_kind,owner_id,MIN(pos) AS first FROM owners o
WHERE o.owner_id IS NOT NULL AND (
  (o.owner_kind='exercise' AND EXISTS (SELECT 1 FROM exercises e WHERE e.profile_id=?1 AND e.id=o.owner_id AND e.is_template IS NOT 1))
  OR (o.owner_kind='trainingDay' AND EXISTS (SELECT 1 FROM day_templates d WHERE d.profile_id=?1 AND d.id=o.owner_id AND d.is_template IS NOT 1))
  OR (o.owner_kind='workout' AND EXISTS (SELECT 1 FROM sessions w WHERE w.profile_id=?1 AND w.id=o.owner_id))
  OR (o.owner_kind='bodyweight' AND EXISTS (SELECT 1 FROM bodyweight_logs b WHERE b.profile_id=?1 AND b.id=o.owner_id))
  OR (o.owner_kind='muscleTarget' AND EXISTS (SELECT 1 FROM muscle_targets m WHERE m.profile_id=?1 AND m.id=o.owner_id)))
GROUP BY owner_kind,owner_id ORDER BY first,owner_kind,owner_id''';

  /// The records with a revision in ([from], [to]]: every one without
  /// [written], else those with a revision that no record of that server
  /// and account wrote.
  Future<List<SyncLocalRecord>> _recordsBetween(
    RevisionPosition from,
    RevisionPosition to, {
    SyncAccountKey? written,
  }) async {
    final found = [
      for (final row in await tx.getAll(_changedRecords, [
        profileId,
        from.records,
        to.records,
        written == null ? 1 : 0,
        written?.serverAddress ?? '',
        written?.serverId ?? '',
        written?.accountId ?? '',
      ]))
        SyncLocalRecord(
          SyncLocalKind.values.byName(row['owner_kind'] as String),
          row['owner_id'] as String,
        ),
    ];
    for (final row in await tx.getAll(
      "SELECT setting_key,MIN(position) AS first,MAX(origin<>'server') AS own FROM sync_setting_revisions WHERE profile_id=?1 AND position>?2 AND position<=?3 GROUP BY setting_key ORDER BY first",
      [profileId, from.settings, to.settings],
    )) {
      final setting = SyncLocalRecord(
        SyncLocalKind.setting,
        row['setting_key'] as String,
      );
      // The history of a setting names no server. Its server-written value
      // is that account's while it is the state settled with it; any other
      // came from elsewhere.
      if (written != null && row['own'] != 1) {
        final settled = (await recordFor(written, setting))?.settled;
        final current = await revisionsOf(setting);
        if (settled != null &&
            settled.length == current.length &&
            settled.toSet().containsAll(current)) {
          continue;
        }
      }
      found.add(setting);
    }
    return found;
  }

  @override
  Future<ChangedRecords> changedSince(
    SyncAccountKey key,
    RevisionPosition from,
  ) async {
    final to = await latestPosition();
    return ChangedRecords(await _recordsBetween(from, to, written: key), to);
  }

  @override
  Future<List<SyncLocalRecord>> everyRecord() async =>
      _recordsBetween(RevisionPosition.start, await latestPosition());

  @override
  Future<ServerWrittenCopy?> serverCopyOf(SyncLocalRecord record) async {
    if (record.kind == SyncLocalKind.setting) {
      final row = await tx.getOptional(
        'SELECT origin,server_version,edited_at FROM sync_setting_revisions WHERE profile_id=? AND setting_key=? ORDER BY position DESC LIMIT 1',
        [profileId, record.id],
      );
      if (row == null || row['origin'] != 'server') return null;
      return ServerWrittenCopy(
        serverVersion: row['server_version'] as String,
        editedAt: _parse(row['edited_at']),
      );
    }
    final rows = await tx.getAll(
      'SELECT r.rowid AS pos,o.* FROM (${_composition[record.kind]}) c '
      'LEFT JOIN record_revisions r ON r.profile_id=?1 AND r.kind=c.kind AND r.record_id=c.id AND r.revision=c.revision '
      'LEFT JOIN sync_revision_origins o ON o.profile_id=?1 AND o.kind=c.kind AND o.record_id=c.id AND o.revision=c.revision '
      'ORDER BY r.rowid DESC',
      [profileId, record.id],
    );
    // A row without history cannot be called the server's.
    if (rows.isEmpty || rows.any((row) => row['pos'] == null)) return null;
    final newest = rows.first;
    if (newest['server_version'] == null) return null;
    return ServerWrittenCopy(
      account: SyncAccountKey(
        serverAddress: newest['server_address'] as String,
        serverId: newest['server_id'] as String,
        accountId: newest['account_id'] as String,
      ),
      collection: SyncCollection.values.byName(newest['collection'] as String),
      wireId: newest['wire_id'] as String,
      serverVersion: newest['server_version'] as String,
      editedAt: _parse(newest['edited_at']),
      epoch: newest['epoch'] as String?,
    );
  }

  static const _composition = {
    SyncLocalKind.exercise:
        "SELECT 'exercise' AS kind,id,revision FROM exercises WHERE profile_id=?1 AND id=?2 "
        "UNION ALL SELECT 'catalogBinding',id,revision FROM exercise_catalog_bindings WHERE profile_id=?1 AND exercise_id=?2 "
        "UNION ALL SELECT 'trackingContext',id,revision FROM exercise_tracking_contexts WHERE profile_id=?1 AND exercise_id=?2",
    SyncLocalKind.trainingDay:
        "SELECT 'trainingDay' AS kind,id,revision FROM day_templates WHERE profile_id=?1 AND id=?2 "
        "UNION ALL SELECT 'trainingSlot',id,revision FROM day_template_items WHERE profile_id=?1 AND day_template_id=?2",
    SyncLocalKind.workout:
        "SELECT 'workout' AS kind,id,revision FROM sessions WHERE profile_id=?1 AND id=?2 "
        "UNION ALL SELECT 'workoutSet',id,revision FROM sets WHERE profile_id=?1 AND session_id=?2",
    SyncLocalKind.bodyweight:
        "SELECT 'bodyweight' AS kind,id,revision FROM bodyweight_logs WHERE profile_id=?1 AND id=?2",
    SyncLocalKind.muscleTarget:
        "SELECT 'muscleTarget' AS kind,id,revision FROM muscle_targets WHERE profile_id=?1 AND id=?2",
    SyncLocalKind.setting:
        "SELECT 'setting' AS kind,setting_key AS id,MAX(position) AS revision FROM sync_setting_revisions WHERE profile_id=?1 AND setting_key=?2 GROUP BY setting_key",
  };

  @override
  Future<List<LocalRevision>> revisionsOf(SyncLocalRecord record) async {
    final rows = await tx.getAll(
      'SELECT * FROM (${_composition[record.kind]}) ORDER BY kind,id',
      [profileId, record.id],
    );
    return [
      for (final row in rows)
        LocalRevision(
          row['kind'] as String,
          row['id'] as String,
          row['revision'] as int,
        ),
    ];
  }

  @override
  Future<RevisionOrigin?> originOf(LocalRevision revision) async {
    final row = await tx.getOptional(
      'SELECT * FROM sync_revision_origins WHERE profile_id=? AND kind=? AND record_id=? AND revision=?',
      [profileId, revision.kind, revision.id, revision.revision],
    );
    if (row == null) return null;
    return RevisionOrigin(
      revision: revision,
      account: SyncAccountKey(
        serverAddress: row['server_address'] as String,
        serverId: row['server_id'] as String,
        accountId: row['account_id'] as String,
      ),
      collection: SyncCollection.values.byName(row['collection'] as String),
      wireId: row['wire_id'] as String,
      serverVersion: row['server_version'] as String,
      appliedAt: _parse(row['applied_at'])!,
      editedAt: _parse(row['edited_at']),
      epoch: row['epoch'] as String?,
    );
  }

  @override
  Future<List<LocalRevision>> ownRevisionsOf(SyncLocalRecord record) async {
    final rows = await tx.getAll(
      record.kind == SyncLocalKind.setting
          ? "SELECT 'setting' AS kind,setting_key AS id,MAX(position) AS own FROM sync_setting_revisions "
                "WHERE profile_id=?1 AND setting_key=?2 AND origin<>'server' GROUP BY setting_key"
          : 'SELECT c.kind,c.id,(SELECT MAX(r.revision) FROM record_revisions r WHERE r.profile_id=?1 AND r.kind=c.kind AND r.record_id=c.id '
                'AND NOT EXISTS (SELECT 1 FROM sync_revision_origins o WHERE o.profile_id=?1 AND o.kind=r.kind AND o.record_id=r.record_id AND o.revision=r.revision)) AS own '
                'FROM (${_composition[record.kind]}) c ORDER BY c.kind,c.id',
      [profileId, record.id],
    );
    return [
      for (final row in rows)
        if (row['own'] != null)
          LocalRevision(
            row['kind'] as String,
            row['id'] as String,
            row['own'] as int,
          ),
    ];
  }

  /// The rows of one record of [kind] that a server version wrote: ?1
  /// profile, ?2 record, ?3 to ?5 the account, ?6 the epoch, ?7 to ?9 the
  /// wire record and its version. `CROSS JOIN` keeps SQLite to this order,
  /// from the record's own rows to the revisions of each by key; left to
  /// itself it may walk every revision a server ever wrote for each record.
  static String _writtenRows(SyncLocalKind kind) {
    String of(String alias) =>
        '$alias.profile_id=?1 AND $alias.kind=c.kind AND $alias.record_id=c.id';
    String byAccount(String alias) =>
        '$alias.server_address=?3 AND $alias.server_id=?4 AND $alias.account_id=?5 AND $alias.epoch=?6';
    return 'SELECT c.kind,c.id,c.revision,p.revision AS previous,n.deleted AS deleted,p.deleted AS was_deleted,'
        'NOT EXISTS (SELECT 1 FROM sync_revision_origins q WHERE ${of('q')} AND q.revision=p.revision) AS over_own,'
        '(SELECT MAX(s.revision) FROM sync_revision_origins s WHERE ${of('s')} AND s.revision<c.revision AND ${byAccount('s')}) AS served '
        'FROM (${_composition[kind]}) c '
        'CROSS JOIN sync_revision_origins o ON ${of('o')} AND o.revision=c.revision '
        'CROSS JOIN record_revisions n ON ${of('n')} AND n.revision=c.revision '
        'CROSS JOIN record_revisions p ON ${of('p')} AND p.revision=c.revision-1 '
        'WHERE ${byAccount('o')} AND o.collection=?7 AND o.wire_id=?8 AND o.server_version=?9 '
        'ORDER BY c.kind,c.id';
  }

  @override
  Future<List<ServerWrittenRow>> rowsWrittenBy(
    SyncAccountKey key,
    SyncLocalRecord record, {
    required SyncCollection collection,
    required String wireId,
    required String serverVersion,
    required String epoch,
  }) async {
    if (record.kind == SyncLocalKind.setting) {
      final last = await tx.getAll(
        "SELECT position,origin,server_version,(SELECT MAX(s.position) FROM sync_setting_revisions s WHERE s.profile_id=r.profile_id "
        "AND s.setting_key=r.setting_key AND s.position<r.position AND s.origin='server') AS served "
        'FROM sync_setting_revisions r WHERE profile_id=? AND setting_key=? ORDER BY position DESC LIMIT 2',
        [profileId, record.id],
      );
      if (last.length < 2 || last.first['server_version'] != serverVersion) {
        return const [];
      }
      return [
        ServerWrittenRow(
          row: LocalRevision(
            'setting',
            record.id,
            last.first['position'] as int,
          ),
          previous: last.last['position'] as int,
          overOwn: last.last['origin'] != 'server',
          removed: false,
          served: last.first['served'] as int?,
        ),
      ];
    }
    return [
      for (final row in await tx.getAll(_writtenRows(record.kind), [
        profileId,
        record.id,
        key.serverAddress,
        key.serverId,
        key.accountId,
        epoch,
        collection.name,
        wireId,
        serverVersion,
      ]))
        ServerWrittenRow(
          row: LocalRevision(
            row['kind'] as String,
            row['id'] as String,
            row['revision'] as int,
          ),
          previous: row['previous'] as int,
          overOwn: row['over_own'] == 1,
          removed: row['deleted'] == 1 && row['was_deleted'] == 0,
          served: row['served'] as int?,
        ),
    ];
  }

  @override
  Future<SyncRowContent?> contentOf(LocalRevision revision) async {
    try {
      if (revision.kind == 'setting') {
        final row = await tx.getOptional(
          'SELECT value_json FROM sync_setting_revisions WHERE profile_id=? AND setting_key=? AND position=?',
          [profileId, revision.id, revision.revision],
        );
        if (row == null) return null;
        return SyncRowContent(
          revision: revision.revision,
          deleted: false,
          fields: {'value': jsonDecode(row['value_json'] as String)},
        );
      }
      final row = await tx.getOptional(
        'SELECT payload_bytes,deleted FROM record_revisions WHERE profile_id=? AND kind=? AND record_id=? AND revision=?',
        [profileId, revision.kind, revision.id, revision.revision],
      );
      if (row == null) return null;
      final payload = jsonDecode(
        utf8.decode((row['payload_bytes'] as List).cast<int>()),
      );
      if (payload is! Map) return null;
      final fields = {
        for (final MapEntry(:key, :value) in payload.entries)
          key as String: key.endsWith('_bytes') ? _jsonOf(value) : value,
      };
      if (fields['catalog_set_bytes'] case final Map evidence) {
        fields['catalog_set_bytes'] = await _selfContained(evidence);
      }
      for (final column in switch (revision.kind) {
        'trainingSlot' => supersetsColumns,
        'workoutSet' => const {'superset_id'},
        _ => const <String>{},
      }) {
        // A revision that names none had none, also one from before the
        // column.
        if (fields[column] case null || '') fields[column] = null;
      }
      return SyncRowContent(
        revision: revision.revision,
        deleted: row['deleted'] == 1,
        fields: fields,
      );
    } on FormatException {
      return null;
    }
  }

  /// The JSON value a `..._bytes` member of a revision holds: the member
  /// itself when it is no byte list, or holds bytes that are no JSON text.
  static Object? _jsonOf(Object? value) {
    if (value is! List || !value.every((e) => e is int)) return value;
    try {
      return jsonDecode(utf8.decode(value.cast<int>()));
    } on FormatException {
      return value;
    }
  }

  /// Set evidence with its selection inside; [evidence] as it is when this
  /// store cannot resolve it.
  Future<Object?> _selfContained(Map<Object?, Object?> evidence) async {
    try {
      final bytes = localBytes(Map<String, Object?>.from(evidence));
      final catalog = catalogSetResolver(tx);
      await catalog.resolve([bytes]);
      return catalog.decode(bytes).toJson();
    } on StoreException {
      rethrow;
    } on Object {
      return evidence;
    }
  }

  @override
  List<List<(String, Object?)>> supersetsOf(
    List<(String, SyncRowContent)> rows,
  ) {
    Object? place(SyncRowContent row) =>
        row.fields['set_number'] ?? row.fields['position'];
    final live = [
      for (final row in rows)
        if (!row.$2.deleted) row,
    ];
    live.sort((a, b) {
      final (x, y) = (place(a.$2), place(b.$2));
      final order = x is num && y is num ? x.compareTo(y) : 0;
      return order != 0 ? order : a.$1.compareTo(b.$1);
    });
    String block((String, SyncRowContent) row) {
      final fields = row.$2.fields;
      // An item is an exercise; a set names its block, an old one none.
      return fields.containsKey('set_number')
          ? '${fields['block_id'] ?? fields['exercise_id']}'
          : row.$1;
    }

    final exercises = {
      for (final row in live) block(row): row.$2.fields['exercise_id'],
    };
    return [
      for (final superset in readSupersets(
        live,
        block: block,
        supersetId: (row) => switch (row.$2.fields['superset_id']) {
          final String id => id,
          _ => null,
        },
      ))
        [for (final block in superset.blocks) (block, exercises[block])],
    ];
  }

  @override
  Future<SyncRowPlace> placeOf(
    LocalRevision revision,
    List<SyncRowContent> contents,
  ) async {
    final exercises = <String, String?>{};
    for (final content in contents) {
      if (content.fields['exercise_id'] case final String id) {
        exercises[id] ??=
            (await tx.getOptional(
                  'SELECT name FROM exercises WHERE profile_id=? AND id=?',
                  [profileId, id],
                ))?['name']
                as String?;
      }
    }
    return SyncRowPlace(
      exercises: exercises,
      number: revision.kind == 'workoutSet'
          ? await _setNumber(revision.id)
          : null,
    );
  }

  /// The number of the set [id] in its block ([SyncRowPlace.number]). For a
  /// removed set the block is taken as it stood before the server version
  /// that removed it: a row that version wrote counts as it was before, for
  /// the version may have numbered the sets it left anew.
  Future<int?> _setNumber(String id) async {
    final rows = await tx.getAll(
      'SELECT s.id,s.deleted,s.set_number,COALESCE(s.block_id,s.exercise_id) AS block,'
      'w.revision AS written,p.deleted AS was_deleted,p.payload_bytes AS was '
      'FROM sets t JOIN sets s ON s.profile_id=t.profile_id AND s.session_id=t.session_id '
      "LEFT JOIN sync_revision_origins o ON t.deleted=1 AND o.profile_id=t.profile_id AND o.kind='workoutSet' "
      'AND o.record_id=t.id AND o.revision=t.revision '
      'LEFT JOIN sync_revision_origins w ON w.profile_id=o.profile_id AND w.kind=o.kind AND w.record_id=s.id '
      'AND w.revision=s.revision AND w.server_address=o.server_address AND w.server_id=o.server_id '
      'AND w.account_id=o.account_id AND w.wire_id=o.wire_id AND w.server_version=o.server_version AND w.epoch IS o.epoch '
      'LEFT JOIN record_revisions p ON p.profile_id=w.profile_id AND p.kind=w.kind AND p.record_id=w.record_id '
      'AND p.revision=w.revision-1 WHERE t.profile_id=? AND t.id=?',
      [profileId, id],
    );
    final sets = <({String id, Object? block, int number})>[];
    for (final row in rows) {
      final own = row['id'] == id;
      var deleted = row['deleted'] == 1;
      var block = row['block'], number = row['set_number'];
      if (row['written'] != null) {
        if (row['was'] == null) continue; // That version added it.
        final was = jsonDecode(utf8.decode((row['was'] as List).cast<int>()));
        if (was is! Map) continue;
        deleted = row['was_deleted'] == 1;
        block = was['block_id'] ?? was['exercise_id'];
        number = was['set_number'];
      }
      if (deleted && !own) continue;
      sets.add((
        id: row['id'] as String,
        block: block,
        number: number is int ? number : 0,
      ));
    }
    final place = sets.where((set) => set.id == id).firstOrNull;
    if (place == null) return null;
    final block = sets.where((set) => set.block == place.block).toList()
      ..sort((a, b) {
        final order = a.number.compareTo(b.number);
        return order != 0 ? order : a.id.compareTo(b.id);
      });
    return block.indexOf(place) + 1;
  }

  @override
  Future<List<SettingRevision>> settingHistory(String key) async => [
    for (final row in await tx.getAll(
      'SELECT * FROM sync_setting_revisions WHERE profile_id=? AND setting_key=? ORDER BY position',
      [profileId, key],
    ))
      SettingRevision(
        position: row['position'] as int,
        key: key,
        valueJson: row['value_json'] as String,
        editedAt: _parse(row['edited_at'])!,
        origin: row['origin'] as String,
        serverVersion: row['server_version'] as String?,
      ),
  ];

  @override
  Future<Map<String, FinishTimeEvidence>> finishTimes(
    Iterable<String> workoutIds,
  ) async {
    final ids = workoutIds.toSet().toList();
    final found = <String, FinishTimeEvidence>{};
    // Bounded parameter lists, well below SQLite's variable limit.
    for (var start = 0; start < ids.length; start += 500) {
      final chunk = ids.sublist(
        start,
        start + 500 > ids.length ? ids.length : start + 500,
      );
      for (final row in await tx.getAll(
        'SELECT workout_id,evidence_json FROM sync_finish_times WHERE profile_id=? AND workout_id IN (${List.filled(chunk.length, '?').join(',')})',
        [profileId, ...chunk],
      )) {
        final id = row['workout_id'] as String;
        found[id] = FinishTimeEvidence(
          id,
          Map<String, Object?>.from(
            jsonDecode(row['evidence_json'] as String) as Map,
          ),
        );
      }
    }
    return found;
  }
}

final class _Writer extends _Reader implements SyncStorageWriter {
  _Writer(LocalTransaction super.tx);
  LocalTransaction get _tx => tx as LocalTransaction;

  Future<int> _requireRef(SyncAccountKey key) async =>
      await _ref(key) ?? (throw const StoreException('sync_account_unknown'));

  @override
  Future<void> putAccount(SyncAccountState state) async {
    final key = state.key;
    final now = _time(DateTime.now());
    final values = [
      state.epoch,
      state.feedCursor,
      state.lastSuccessAt == null ? null : _time(state.lastSuccessAt!),
      state.lastFullCheckAt == null ? null : _time(state.lastFullCheckAt!),
      state.firstConnectionDone ? 1 : 0,
      state.position.records,
      state.position.settings,
      state.mergeAnswer?.name,
      state.mergeAnsweredAt == null ? null : _time(state.mergeAnsweredAt!),
      state.collections == null
          ? null
          : jsonEncode({
              for (final entry in state.collections!.entries)
                entry.key.name: entry.value,
            }),
    ];
    final ref = await _ref(key);
    if (ref != null) {
      await _tx.execute(
        'UPDATE sync_accounts SET epoch=?,feed_cursor=?,last_success_at=?,last_full_check_at=?,'
        'first_connection_done=?,record_position=?,setting_position=?,merge_answer=?,merge_answered_at=?,collections=?,updated_at=? '
        'WHERE profile_id=? AND account_ref=?',
        [...values, now, profileId, ref],
      );
      return;
    }
    await _tx.execute(
      'INSERT INTO sync_accounts SELECT ?,COALESCE(MAX(account_ref),0)+1,?,?,?,?,?,?,?,?,?,?,?,?,?,?,? FROM sync_accounts WHERE profile_id=?',
      [
        profileId,
        key.serverAddress,
        key.serverId,
        key.accountId,
        ...values,
        now,
        now,
        profileId,
      ],
    );
  }

  @override
  Future<void> putRecord(SyncAccountKey key, SyncRecordState state) async {
    final ref = await _requireRef(key);
    final rejection = state.rejection;
    await _tx.execute(
      'INSERT OR REPLACE INTO sync_records VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)',
      [
        profileId,
        ref,
        state.collection.name,
        state.wireId,
        state.local?.kind.name,
        state.local?.id,
        state.serverVersion,
        state.serverDeleted == null ? null : (state.serverDeleted! ? 1 : 0),
        state.settled == null ? null : _encodeRevisions(state.settled!),
        state.settledAt == null ? null : _time(state.settledAt!),
        state.matched == null ? null : _encodeRevisions(state.matched!),
        rejection?.changeId,
        rejection?.reason,
        rejection?.detail,
        rejection == null ? null : _time(rejection.at),
        state.missingSince == null ? null : _time(state.missingSince!),
        _time(DateTime.now()),
      ],
    );
  }

  @override
  Future<void> freeze(SyncAccountKey key, FrozenChange change) async {
    if (change.state != SyncChangeState.waiting || change.answer != null) {
      throw ArgumentError('A new change is waiting and unanswered');
    }
    final ref = await _requireRef(key);
    final at = _time(change.frozenAt);
    final baseDeleted = change.baseVersion == null ? null : change.baseDeleted;
    await _tx.execute('INSERT INTO sync_changes VALUES(?,?,?,?,?,?,?,?,?,?)', [
      profileId,
      change.changeId,
      ref,
      change.collection.name,
      change.wireId,
      change.baseVersion,
      change.bytes,
      _encodeRevisions(change.localRevisions),
      at,
      baseDeleted == null ? null : (baseDeleted ? 1 : 0),
    ]);
    await _tx.execute(
      "INSERT INTO sync_change_states VALUES(?,?,'waiting',NULL,?)",
      [profileId, change.changeId, at],
    );
  }

  Future<void> _setState(
    String changeId,
    SyncChangeState state,
    DateTime at, {
    bool sent = false,
  }) async {
    final known = await tx.getOptional(
      'SELECT 1 FROM sync_change_states WHERE profile_id=? AND change_id=?',
      [profileId, changeId],
    );
    if (known == null) throw const StoreException('sync_change_unknown');
    await _tx.execute(
      'UPDATE sync_change_states SET state=?,sent_at=${sent ? '?' : 'sent_at'},updated_at=? WHERE profile_id=? AND change_id=?',
      [state.name, if (sent) _time(at), _time(at), profileId, changeId],
    );
  }

  @override
  Future<void> markSent(String changeId, DateTime at) =>
      _setState(changeId, SyncChangeState.sent, at, sent: true);

  @override
  Future<void> answer(String changeId, Uint8List answer, DateTime at) async {
    await _tx.execute('INSERT INTO sync_change_answers VALUES(?,?,?,?)', [
      profileId,
      changeId,
      answer,
      _time(at),
    ]);
    await _setState(changeId, SyncChangeState.answered, at);
  }

  @override
  Future<void> retire(String changeId, DateTime at) =>
      _setState(changeId, SyncChangeState.retired, at);

  @override
  Future<void> keepAside(SyncAccountKey key, KeptAsideCopy copy) async {
    final ref = await _requireRef(key);
    await _tx.execute(
      'INSERT OR REPLACE INTO sync_kept_aside VALUES(?,?,?,?,?,?,?,?)',
      [
        profileId,
        ref,
        copy.collection.name,
        copy.wireId,
        copy.serverVersion,
        copy.bytes,
        _keptReasons[copy.reason],
        _time(copy.keptAt),
      ],
    );
  }

  @override
  Future<void> dropKeptAside(
    SyncAccountKey key,
    SyncCollection collection,
    String wireId,
  ) async {
    final ref = await _ref(key);
    if (ref == null) return;
    await _tx.execute(
      'DELETE FROM sync_kept_aside WHERE profile_id=? AND account_ref=? AND collection=? AND wire_id=?',
      [profileId, ref, collection.name, wireId],
    );
  }

  @override
  Future<T> rehearse<T>(Future<T> Function() body) => _tx.rehearse(body);

  @override
  Future<T> asServerRecord<T>(
    SyncAccountKey key,
    SyncCollection collection,
    String wireId,
    String serverVersion,
    DateTime at,
    Future<T> Function() write, {
    DateTime? editedAt,
    String? epoch,
  }) => _tx.asServerRecord(
    ServerRecordSource(
      serverAddress: key.serverAddress,
      serverId: key.serverId,
      accountId: key.accountId,
      collection: collection.name,
      wireId: wireId,
      serverVersion: serverVersion,
      appliedAt: at,
      editedAt: editedAt,
      epoch: epoch,
    ),
    write,
  );

  @override
  Future<void> recordFinishTime(FinishTimeEvidence evidence) async {
    final known = await tx.getOptional(
      'SELECT 1 FROM sync_finish_times WHERE profile_id=? AND workout_id=?',
      [profileId, evidence.workoutId],
    );
    if (known != null) return;
    await _tx.execute('INSERT INTO sync_finish_times VALUES(?,?,NULL,NULL,?)', [
      profileId,
      evidence.workoutId,
      jsonEncode(evidence.evidence),
    ]);
  }
}
