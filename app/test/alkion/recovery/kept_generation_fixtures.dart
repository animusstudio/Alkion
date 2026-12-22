import 'dart:io';

import 'package:alkion/domain/evidence.dart';
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/identity/identity_service.dart';
import 'package:alkion/recovery/backup.dart';
import 'package:alkion/recovery/restore.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/settings/settings_service.dart';
import 'package:alkion/store/generation_selection.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/store/schema.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as sqlite;

import '../../support/backup_proof.dart' as proof;
import '../../support/legacy_store_fixtures.dart' show schemaRegistryAt;

// Kept-generation adoption fixtures (store follow-ups spec D1, F1–F9):
// synthetic profiles in disposable case roots whose replace restore was
// fenced, and exact raw reads of every table.

/// A readable in-progress workout whose rest is running: it started now
/// (whole seconds, so the stored text round-trips exactly) and lasts an hour.
SessionDraft runningDraft() => SessionDraft(
  templateId: null,
  name: 'Synthetic kept workout',
  focus: '',
  startedAt: DateTime(2026, 12, 5, 9),
  blocks: const [],
  identity: 'kept-generation-draft',
  restStart: DateTime.now().copyWith(millisecond: 0, microsecond: 0),
  restTotal: 3600,
);

/// The draft and its active timer, as the autosave stores them.
Future<void> seedReadableDraft(LocalDatabase store, SessionDraft draft) =>
    store.writeTransaction((tx) async {
      await tx.putLocalState(
        LocalStateKind.draft,
        'active',
        localBytes(draft.toJson()),
        expectedRevision: 0,
      );
      await tx.putLocalState(
        LocalStateKind.timer,
        'active',
        localBytes(draft.timerJson),
        expectedRevision: 0,
      );
    });

/// Settings, units and a completed onboarding, through their own writers.
Future<void> seedSettingsAndOnboarding(LocalStore store) async {
  final settings = SettingsService.local(store);
  await settings.load();
  await settings.setProfileName('Synthetic Athlete');
  final units = UnitService.local(store);
  await units.load();
  await units.setUnit(Unit.lb);
  final identity = IdentityService.local(store);
  await identity.load();
  await identity.completeOnboarding();
}

/// A profile whose replace restore was interrupted right after it fenced
/// the previous generation: that generation is at its generation + 1 and
/// fenced, the restore pending.
final class FencedProfile {
  FencedProfile(this.caseRoot, this.restoreId, this.directory);
  final Directory caseRoot;
  final String restoreId;

  /// The profile directory.
  final String directory;
  Directory get root => proof.supportRootOf(caseRoot);
  String get database => p.join(directory, generationDatabaseName);
  File get abandonedMarker => File(
    p.join(generationDirectory(directory, restoreId), restoreAbandonedName),
  );

  /// Keep current, explicitly.
  Future<void> keepCurrent() => RestoreService(root).abandon(restoreId);

  /// Exact rows of every table, read from a private copy of the closed
  /// generation, so the profile gains no sidecars.
  Future<ExactTables> exact() async {
    final scratch = await caseRoot.createTemp('inspect-');
    try {
      for (final suffix in ['', '-wal']) {
        final file = File('$database$suffix');
        if (file.existsSync()) {
          await file.copy(p.join(scratch.path, 'copy.sqlite$suffix'));
        }
      }
      final db = sqlite.sqlite3.open(
        p.join(scratch.path, 'copy.sqlite'),
        mode: sqlite.OpenMode.readOnly,
      );
      try {
        return await exactTables(rawSelect(db));
      } finally {
        db.close();
      }
    } finally {
      await scratch.delete(recursive: true);
    }
  }

  /// Raw SQL on the closed generation, for synthetic negative cases only.
  void sql(String statement) {
    final db = sqlite.sqlite3.open(database);
    try {
      db.execute(statement);
    } finally {
      db.close();
    }
  }
}

/// [seed] writes the workflow state after the backup, so the restore's
/// staging never holds it. An [olderBuild] profile is at version 7 and
/// restores a version-7 backup, as a build before 8 did: this build then
/// abandons it at launch. Otherwise it is a current-build restore, which
/// only an explicit Keep current abandons.
Future<FencedProfile> fencedProfile(
  Directory caseRoot, {
  required bool olderBuild,
  required Future<void> Function(LocalStore store) seed,
}) async {
  final root = proof.supportRootOf(caseRoot);
  final profile = await AlkionProfile.open(supportRoot: root);
  final schema = olderBuild
      ? schemaRegistryAt(7)
      : remoteRecoverySchemaRegistry();
  final store = await LocalStore.open(
    profile: profile,
    expectedProfileId: profile.profileId,
    schema: schema,
  );
  late final BackupReceipt receipt;
  try {
    await proof.seedWorkout(store);
    receipt = await createBackup(
      store,
      await Directory(p.join(caseRoot.path, 'backups')).create(),
    );
    await seed(store);
  } finally {
    await store.close();
  }
  await expectLater(
    RestoreService(
      root,
      schema: schema,
      workDirectory: caseRoot,
      checkpoint: (phase) async {
        if (phase == 'restore-fenced') throw StateError('interrupted');
      },
    ).restore(File(receipt.path)),
    throwsStateError,
  );
  final directory = await proof.profileDirectoryOf(caseRoot);
  return FencedProfile(
    caseRoot,
    pendingRestoreIds(directory).single,
    directory,
  );
}

/// Every table by name; each row maps every column to its exact SQL literal
/// (`quote`) and `typeof(column)` to its storage class. Rows are sorted by
/// their canonical form.
typedef ExactTables = Map<String, List<Map<String, String>>>;

Future<ExactTables> exactTables(SqlSelect select) async {
  final tables = [
    for (final row in await select(
      "SELECT name FROM sqlite_master WHERE type='table' ORDER BY name",
    ))
      row['name'] as String,
  ];
  final exact = <String, List<Map<String, String>>>{};
  for (final table in tables) {
    final columns = [
      for (final column in await select('PRAGMA table_info("$table")'))
        column['name'] as String,
    ];
    final rows = [
      for (final row in await select(
        'SELECT ${[for (final c in columns) 'quote("$c") AS "$c",typeof("$c") AS "typeof($c)"'].join(',')} FROM "$table"',
      ))
        {for (final entry in row.entries) entry.key: entry.value as String},
    ];
    rows.sort((a, b) => '$a'.compareTo('$b'));
    exact[table] = rows;
  }
  return exact;
}

/// A quoted TEXT literal's value (`'a''b'` is `a'b`).
String _text(String literal) =>
    literal.substring(1, literal.length - 1).replaceAll("''", "'");

String _localKey(Map<String, String> row) =>
    '${_text(row['state_kind']!)}|${_text(row['state_key']!)}';

/// `local_state` rows keyed by kind and key.
Map<String, Map<String, String>> localStateRows(ExactTables tables) => {
  for (final row in tables['local_state']!) _localKey(row): row,
};

/// Asserts that [after] differs from [before] only in the `generation` of
/// the `local_state` rows stamped below [to], which now carry [to]: every
/// other column (`typeof(payload_bytes)` included), every other row and
/// every table not in [ignoring] is exact. [after] may hold the [added]
/// tables a migration created, which are not compared.
void expectOnlyAdopted(
  ExactTables before,
  ExactTables after, {
  required int to,
  Set<String> ignoring = const {},
  Set<String> added = const {},
}) {
  expect(after.keys.toSet(), {...before.keys, ...added});
  for (final table in before.keys) {
    if (table == 'local_state' || ignoring.contains(table)) continue;
    expect(
      [for (final row in after[table]!) _withoutUnusedColumns(row)],
      [for (final row in before[table]!) _withoutUnusedColumns(row)],
      reason: table,
    );
  }
  final was = localStateRows(before), now = localStateRows(after);
  expect(now.keys, unorderedEquals(was.keys));
  for (final MapEntry(:key, value: row) in was.entries) {
    final stamped = int.parse(row['generation']!) < to
        ? {...row, 'generation': '$to'}
        : row;
    expect(now[key], stamped, reason: key);
  }
}

/// An exact [row] without the columns migration 11 adds where they hold
/// nothing (as `proof.withoutUnusedColumns`).
Map<String, String> _withoutUnusedColumns(Map<String, String> row) => {
  for (final MapEntry(:key, :value) in row.entries)
    if (!supersetsColumns.any(
      (column) =>
          (key == column || key == 'typeof($column)') && row[column] == 'NULL',
    ))
      key: value,
};

/// The `local_state` generations, by kind and key.
Map<String, int> stamps(ExactTables tables) => {
  for (final MapEntry(:key, value: row) in localStateRows(tables).entries)
    key: int.parse(row['generation']!),
};
