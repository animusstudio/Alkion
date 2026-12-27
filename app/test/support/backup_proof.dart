import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show setEquals;
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as sqlite;

import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/domain/evidence.dart';
import 'package:alkion/domain/local_action.dart';
import 'package:alkion/identity/alkion_identity.dart';
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/recovery/backup.dart';
import 'package:alkion/recovery/restore.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/store/schema.dart';

// Synthetic backup/restore proof helpers shared by the recovery tests: a
// profile under a disposable case root, synthetic stored workout records and
// native bodyweight actions, and the restored-generation specification check.

final _at = OperationInstant('2026-10-15T09:00:00Z');

Directory supportRootOf(Directory caseRoot) =>
    Directory(p.join(caseRoot.path, AlkionIdentity.applicationId));

Future<LocalStore> openStore(
  Directory caseRoot, {
  SchemaRegistry? schema,
}) async {
  final profile = await AlkionProfile.open(
    supportRoot: supportRootOf(caseRoot),
  );
  return LocalStore.open(
    profile: profile,
    expectedProfileId: profile.profileId,
    schema: schema ?? remoteRecoverySchemaRegistry(),
  );
}

Future<CoveredState> coveredOf(LocalStore store) =>
    store.readTransaction((tx) => readCoveredState((sql) => tx.getAll(sql)));

/// [row] without the columns migration 11 adds where they hold nothing: the
/// row as a store before that migration holds it.
Map<String, Object?> withoutUnusedColumns(Map<String, Object?> row) => {
  for (final MapEntry(:key, :value) in row.entries)
    if (value != null || !supersetsColumns.contains(key)) key: value,
};

/// [state] with each row as [withoutUnusedColumns] gives it, to compare a
/// migrated profile with what it was.
CoveredState beforeSupersets(CoveredState state) => CoveredState({
  for (final MapEntry(key: table, value: rows) in state.tables.entries)
    table: [for (final row in rows) withoutUnusedColumns(row)],
}, state.keys);

Uint8List _bytes(String text) => Uint8List.fromList(utf8.encode(text));

/// One stored record written the way a selected source projection is: a
/// revision and its projection, without a domain action.
Future<void> storedRecord(
  LocalStore store,
  RecordKind kind,
  String id,
  Map<String, Object?> fields, {
  bool deleted = false,
}) => store.writeTransaction((tx) async {
  final ref = LocalRef(tx.profileId, kind, id);
  final revision = await tx.writeRevision(
    ref,
    localBytes({...fields, 'deleted': deleted}),
    deleted: deleted,
    layer: 'sourceSelection',
  );
  await tx.putRecord(ref, revision, fields, deleted: deleted);
});

final _selection = CatalogSelectionEvidence(
  exerciseId: 'proof-e1',
  contextId: 'proof-c1',
  contextRevision: 1,
  profile: CatalogMeasurementProfileEvidence.forKey('load_reps'),
  displayLabel: 'Synthetic press',
);

/// A catalog set: its exact load and reps live in its catalog set bytes, so
/// the profile stays catalog-only (spec D1). The inert legacy columns keep
/// the same exact evidence.
Map<String, Object?> _set(int number, String weight) => {
  'session_id': 'proof-s1',
  'exercise_id': 'proof-e1',
  'set_number': number,
  'weight_kg': weight,
  'reps': 8,
  'rir': 2,
  'is_warmup': 0,
  'is_top_set': number == 1 ? 1 : 0,
  'is_pr': 0,
  'tracking_context_id': _selection.contextId,
  'block_id': 'proof-block',
  'catalog_set_bytes': localBytes(
    CatalogSetEvidence(
      selection: _selection,
      metrics: {
        'reported_load': CatalogMetricEvidence.fromInput(
          weight,
          metric: 'reported_load',
          unit: 'kg',
        ),
        'repetitions': CatalogMetricEvidence.fromInput(
          '8',
          metric: 'repetitions',
          unit: 'count',
        ),
      },
    ).toJson(),
  ),
};

/// Synthetic stored workout: one catalog definition, one session and three
/// catalog sets.
Future<void> seedWorkout(LocalStore store) async {
  await storedRecord(store, RecordKind.exercise, 'proof-e1', {
    'name': 'Synthetic press',
    'is_template': 0,
    'execution_definition_bytes': localBytes(
      CatalogExecutionDefinition(
        profile: _selection.profile,
        displayLabel: 'Synthetic press',
      ).toJson(),
    ),
  });
  await storedRecord(store, RecordKind.workout, 'proof-s1', {
    'date': '2026-10-14',
    'split_label': 'Synthetic',
  });
  for (final (number, weight) in [(1, '82.5000'), (2, '80.125'), (3, '60')]) {
    await storedRecord(
      store,
      RecordKind.workoutSet,
      'proof-set$number',
      _set(number, weight),
    );
  }
}

/// Real bodyweight action through the production atomic operation store.
Future<void> bodyweight(
  LocalStore store,
  String operation,
  String id,
  LocalActionKind kind,
  int base,
  String weight, {
  bool deleted = false,
}) async {
  final ref = LocalRef(store.profileId, RecordKind.bodyweight, id);
  await store.apply(
    LocalAction(
      operationId: operation,
      target: ref,
      action: kind,
      baseLocalRevision: base,
      createdAt: _at,
      input: {'weight_kg': weight, 'deleted': deleted},
    ),
    (tx) async {
      final fields = {'date': '2026-10-14', 'weight_kg': weight};
      final revision = await tx.writeRevision(
        ref,
        localBytes({...fields, 'deleted': deleted}),
        deleted: deleted,
      );
      await tx.putRecord(ref, revision, fields, deleted: deleted);
      return {'revision': revision};
    },
  );
}

Future<void> attempt(
  LocalStore store,
  String operation,
  String id,
) => store.writeTransaction(
  (tx) =>
      tx.execute('INSERT INTO operation_attempts VALUES(?,?,?,?,?,?,?,?,?,?)', [
        tx.profileId,
        'bodyweight',
        operation,
        id,
        'synthetic-translation/1',
        _bytes('{"synthetic_attempt":"$id"}'),
        'synthetic-hash-$id',
        _bytes('{}'),
        null,
        '2026-10-15T09:01:00Z',
      ]),
);

Future<void> outcome(
  LocalStore store,
  String operation,
  String attemptId,
  String kind,
) => store.writeTransaction(
  (tx) => tx.execute('INSERT INTO attempt_outcomes VALUES(?,?,?,?,?,?,?,?)', [
    tx.profileId,
    'bodyweight',
    operation,
    attemptId,
    'outcome-$kind',
    _bytes('{"synthetic_outcome":"$kind"}'),
    null,
    '2026-10-15T09:02:00Z',
  ]),
);

Future<void> draft(LocalStore store, int base, String note) =>
    store.writeTransaction((tx) async {
      await tx.putLocalState(
        LocalStateKind.draft,
        'active',
        localBytes({'draftId': 'proof-draft', 'note': note}),
        expectedRevision: base,
      );
      await tx.putLocalState(
        LocalStateKind.timer,
        'active',
        localBytes({'draftId': 'proof-draft', 'restTotal': 90 + base}),
        expectedRevision: base,
      );
    });

/// Synthetic state before the backup: stored workout records, native
/// actions with revisions, a draft/timer and two pending attempts.
Future<void> seedBeforeBackup(LocalStore store) async {
  await seedWorkout(store);
  await bodyweight(
    store,
    'op-bw-1',
    'bw-1',
    LocalActionKind.bodyweightRecord,
    0,
    '70.10',
  );
  await bodyweight(
    store,
    'op-bw-2',
    'bw-2',
    LocalActionKind.bodyweightRecord,
    0,
    '69.900000000000000001',
  );
  await attempt(store, 'op-bw-1', 'attempt-1');
  await attempt(store, 'op-bw-1', 'attempt-2');
  await draft(store, 0, 'before-backup');
}

/// Work after the backup boundary: edit, delete (tombstone), draft change,
/// pending attempt, rejected and acknowledged outcomes, and a later stored
/// workout state with one changed set and one deleted set.
Future<void> postBackupWork(LocalStore store) async {
  await bodyweight(
    store,
    'op-bw-1-edit',
    'bw-1',
    LocalActionKind.bodyweightEdit,
    1,
    '71.25',
  );
  await bodyweight(
    store,
    'op-bw-2-delete',
    'bw-2',
    LocalActionKind.bodyweightDelete,
    1,
    '69.900000000000000001',
    deleted: true,
  );
  await draft(store, 1, 'after-backup');
  await attempt(store, 'op-bw-1-edit', 'attempt-3');
  await outcome(store, 'op-bw-1', 'attempt-1', 'rejected');
  await outcome(store, 'op-bw-1', 'attempt-2', 'acknowledged');
  await storedRecord(
    store,
    RecordKind.workoutSet,
    'proof-set1',
    _set(1, '83.0'),
  );
  await storedRecord(
    store,
    RecordKind.workoutSet,
    'proof-set3',
    _set(3, '60'),
    deleted: true,
  );
}

Map<String, Object?> stateJson(CoveredState state) => {
  'tables': state.tables,
  'keys': state.keys,
};

String _canon(Object? value) => utf8.decode(localBytes(value));

Map<String, String> _rows(CoveredState state, String table) => {
  for (final row in state.tables[table] ?? const <Map<String, Object?>>[])
    state.rowKey(table, row): _canon(row),
};

bool _connectionRecord(String table, Map<String, Object?> row) =>
    table == 'local_state' &&
    row['state_kind'] == 'semanticSetting' &&
    row['state_key'] == 'alkion.sync.connection/1';

bool _lineageReview(Map<String, Object?> row) =>
    (row['category'] as String).startsWith('restore_');

Map<String, Object?> _evidence(Map<String, Object?> review) =>
    Map<String, Object?>.from(
      jsonDecode(
            utf8.decode(
              base64.decode(
                (review['evidence_bytes'] as Map)['blob_base64'] as String,
              ),
            ),
          )
          as Map,
    );

const _questions = {'notifications_explained', 'exact_alarms_offered'};
bool _settingsRow(Map<String, Object?> row) =>
    row['state_kind'] == 'semanticSetting' && row['state_key'] == 'settings';
Map<String, Object?> _settings(Map<String, Object?> row) => Map.of(
  jsonDecode(
        utf8.decode(
          base64.decode((row['payload_bytes'] as Map)['blob_base64'] as String),
        ),
      )
      as Map<String, Object?>,
);
Map<String, Object?> _payload(Map<String, Object?> settings) => {
  'blob_base64': base64.encode(localBytes(settings)),
};
String _withoutQuestions(Map<String, Object?> row) =>
    _canon(_settings(row)..removeWhere((k, _) => _questions.contains(k)));
Set<String> _questionsAsked(CoveredState state) => {
  for (final row in state.tables['local_state']!)
    if (_settingsRow(row))
      for (final key in _questions)
        if (_settings(row)[key] == true) key,
};

/// Specification check of a restored generation against the verified backup
/// and the previous generation. Every table equals the backup except the
/// documented selection changes and the one-time questions, which stay this
/// installation's own; every previous row the backup lacks or holds differently
/// is retained by exactly one exact-byte review. Returns the
/// violations; empty means the restored generation qualifies.
List<String> restoreViolations({
  required CoveredState backup,
  required CoveredState? previous,
  required CoveredState restored,
  required Map<String, Object?> intent,
}) {
  final violations = <String>[];
  final restoreId = intent['restore_id'] as String;
  final generation = (intent['staged'] as Map)['generation'] as int;
  const special = {
    'profile_state',
    'local_state',
    'reviews',
    'review_decisions',
    'restore_journal',
  };
  for (final table in preservedTables.where((t) => !special.contains(t))) {
    // Sync engine E11: a restored generation starts unconnected.
    if (syncStateTables.contains(table)) {
      if (_rows(restored, table).isNotEmpty) {
        violations.add('$table kept sync state');
      }
      continue;
    }
    if (_canon(_rows(restored, table)) != _canon(_rows(backup, table))) {
      violations.add('$table differs from backup');
    }
  }
  final profile = {
    ...backup.tables['profile_state']!.single,
    'installation_id': intent['installation_id'],
    'generation': generation,
    'write_state': 'writable',
  };
  if (_canon(restored.tables['profile_state']) != _canon([profile])) {
    violations.add('profile_state is not the selected generation');
  }
  // The answers to the one-time questions belong to one installation.
  final asked = {
    if (backup.tables['profile_state']!.single['installation_id'] ==
        intent['installation_id'])
      ..._questionsAsked(backup),
    if (previous != null) ..._questionsAsked(previous),
  };
  final local = [
    for (final row in backup.tables['local_state']!)
      if (!_connectionRecord('local_state', row))
        {
          ...row,
          'generation': generation,
          if (_settingsRow(row) && !setEquals(asked, _questionsAsked(backup)))
            'payload_bytes': _payload({
              ..._settings(row)..removeWhere((k, _) => _questions.contains(k)),
              for (final key in asked) key: true,
            }),
        },
  ];
  if (_canon(restored.tables['local_state']) != _canon(local)) {
    violations.add('local_state differs beyond generation adoption');
  }
  // Independent restore-lineage and newer-work expectations.
  final carriedReviews = <String>{}, expectedNewer = <String>[];
  final carried = <String, Map<String, String>>{
    'reviews': {},
    'review_decisions': {},
    'restore_journal': {},
  };
  if (previous != null) {
    final lineageIds = {
      for (final row in previous.tables['reviews']!)
        if (_lineageReview(row)) row['review_id'],
    };
    for (final table in {...backup.tables.keys, ...previous.tables.keys}) {
      if (table == 'profile_state' || table == 'schema_migrations') continue;
      if (syncStateTables.contains(table)) continue;
      // What migration 10 derives again when a backup from before it opens:
      // not a finish time a server record brought, which names no operation.
      final derived = !backup.tables.containsKey(table);
      bool notWork(Map<String, Object?> row) =>
          _connectionRecord(table, row) ||
          derived &&
              (table == 'sync_finish_times' && row['operation_id'] != null ||
                  table == 'sync_setting_revisions' &&
                      row['origin'] == 'migration');
      final before = {
        for (final row in backup.tables[table] ?? const [])
          if (!notWork(row)) backup.rowKey(table, row): row,
      };
      final after = {
        for (final row in previous.tables[table] ?? const [])
          if (!notWork(row)) previous.rowKey(table, row): row,
      };
      String strip(Map<String, Object?> row) => _canon(
        withoutUnusedColumns(
          table == 'local_state' ? ({...row}..remove('generation')) : row,
        ),
      );
      for (final e in after.entries) {
        final isLineage = switch (table) {
          'restore_journal' => true,
          'reviews' => _lineageReview(e.value),
          'review_decisions' => lineageIds.contains(e.value['review_id']),
          _ => false,
        };
        final backed = before[e.key];
        if (backed == null && isLineage) {
          carried[table]![e.key] = _canon(e.value);
          if (table == 'reviews') carriedReviews.add(e.key);
        } else if (backed == null) {
          expectedNewer.add(
            _canon([table, 'newer_than_backup', e.value, null]),
          );
        } else if (table == 'local_state' &&
            _settingsRow(backed) &&
            _withoutQuestions(backed) == _withoutQuestions(e.value)) {
          // Only what the restore keeps by itself differs.
        } else if (strip(backed) != strip(e.value)) {
          expectedNewer.add(
            _canon([table, 'changed_since_backup', e.value, backed]),
          );
        }
      }
      for (final e in before.entries) {
        if (!after.containsKey(e.key)) {
          expectedNewer.add(
            _canon([table, 'absent_from_previous', null, e.value]),
          );
        }
      }
    }
  }
  for (final table in ['review_decisions', 'restore_journal']) {
    final expected = {..._rows(backup, table), ...carried[table]!};
    final actual = Map.of(_rows(restored, table));
    if (table == 'restore_journal') {
      final added = restored.tables[table]!.where(
        (r) =>
            r['restore_id'] == restoreId &&
            r['entry_id'] == 'selection' &&
            r['to_generation'] == generation,
      );
      if (added.length != 1) {
        violations.add('restore_journal lacks one selection entry');
      } else {
        actual.remove(restored.rowKey(table, added.single));
      }
    }
    if (_canon(actual) != _canon(expected)) {
      violations.add('$table differs beyond carried restore lineage');
    }
  }
  final backupReviews = _rows(backup, 'reviews');
  final actualNewer = <String>[];
  var summaries = 0;
  for (final row in restored.tables['reviews']!) {
    final key = restored.rowKey('reviews', row);
    if (backupReviews.containsKey(key)) {
      if (backupReviews[key] != _canon(row)) {
        violations.add('backup review changed');
      }
      continue;
    }
    if (carriedReviews.contains(key)) {
      if (carried['reviews']![key] != _canon(row)) {
        violations.add('carried review changed');
      }
      continue;
    }
    final evidence = _evidence(row);
    if (evidence['restore_id'] != restoreId) {
      violations.add('review from another restore appeared');
    } else if (row['category'] == reconciliationCategory) {
      summaries++;
    } else if (row['category'] == newerWorkCategory) {
      actualNewer.add(
        _canon([
          evidence['table'],
          evidence['disposition'],
          evidence['previous_row'],
          evidence['backup_row'],
        ]),
      );
    } else {
      violations.add('unexpected review ${row['category']}');
    }
  }
  if (summaries != 1) violations.add('reconciliation summary missing');
  if ((intent['previous'] as Map?)?['state'] == 'unreadable') {
    // An unreadable previous generation is one undecided unknown boundary.
    expectedNewer.add(_canon([null, unknownNewerWork, null, null]));
  }
  expectedNewer.sort();
  actualNewer.sort();
  if (_canon(expectedNewer) != _canon(actualNewer)) {
    violations.add(
      'newer work not retained exactly (${expectedNewer.length} expected, ${actualNewer.length} reviews)',
    );
  }
  return violations;
}

Future<Directory> _inspectionCopy(String path, Directory scratch) async {
  final directory = await scratch.createTemp('inspect-');
  for (final suffix in ['', '-wal']) {
    if (File('$path$suffix').existsSync()) {
      await File(
        '$path$suffix',
      ).copy(p.join(directory.path, 'copy.sqlite$suffix'));
    }
  }
  return directory;
}

/// Raw READONLY view of a closed generation file through a private copy, so
/// preserved directories gain no sidecars.
Future<(CoveredState, Map<String, Object?>)> rawGeneration(
  String path,
  Directory scratch,
) async {
  final directory = await _inspectionCopy(path, scratch);
  final db = sqlite.sqlite3.open(
    p.join(directory.path, 'copy.sqlite'),
    mode: sqlite.OpenMode.readOnly,
  );
  try {
    return (
      await readCoveredState(rawSelect(db)),
      Map<String, Object?>.from(
        db.select('SELECT * FROM profile_state').single,
      ),
    );
  } finally {
    db.close();
    await directory.delete(recursive: true);
  }
}

Future<void> copyTree(Directory from, Directory to) async {
  await to.create(recursive: true);
  for (final entry in from.listSync(followLinks: false)) {
    final target = p.join(to.path, p.basename(entry.path));
    final type = FileSystemEntity.typeSync(entry.path, followLinks: false);
    if (type == FileSystemEntityType.directory) {
      await copyTree(Directory(entry.path), Directory(target));
    } else if (type == FileSystemEntityType.file) {
      await File(entry.path).copy(target);
    } else {
      throw StateError('unexpected entry ${entry.path}');
    }
  }
}

Future<String> profileDirectoryOf(Directory caseRoot) async {
  final profile = await AlkionProfile.existing(
    supportRoot: supportRootOf(caseRoot),
  );
  return profile!.profileDirectory(expectedProfileId: profile.profileId);
}
