import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:alkion/domain/evidence.dart';
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/store/schema.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as sqlite;

import '../../support/backup_proof.dart' as proof;
import '../../support/bulk_store.dart';
import '../../support/legacy_store_fixtures.dart'
    show schemaRegistryAt, storeArtifacts;

// Storage footprint T6b: LocalStore.open's preflight (the copy of the store
// files, the WAL checks, the comparisons of the store with its copy and
// SQLite's integrity check) runs on a worker isolate, and migration 8's per-table row
// digests on the connection's own worker, so the UI isolate keeps
// dispatching input at launch, after a restore and in pool recovery. A
// preflight hook records the isolate each preflight point runs on, so a
// preflight on the test's own isolate fails these tests whatever its
// duration. A periodic timer on the test's own isolate stands in for input
// dispatch, as in the T6 backup and restore tests: it must keep firing at
// least every 100 ms. Refusals thrown in the worker must reach the caller as
// the same StoreException categories, with the store's bytes unchanged.

/// The longest the UI isolate may go without running a queued timer.
const _responsive = Duration(milliseconds: 100);

/// Synthetic bulk added to the profile: a store file of about 19 MB. On this
/// isolate today's preflight work for it takes about 20 to 30 ms on the
/// host, below [_responsive], so where the preflight runs is checked
/// through [_recordIsolate], not by the timer alone.
const _bulkBytes = 16 * 1024 * 1024;

/// Bulk for the negative control: a store file of about 300 MB, for which
/// today's preflight work stalled this isolate 314 to 322 ms on the host
/// (2026-12-15), about three times [_responsive].
const _controlBulkBytes = 256 * 1024 * 1024;

/// Bulk for the migration test. Migration 8 hashes one table at a time, so
/// its stall grows with the largest table: about 140 ms at [_bulkBytes] with
/// the digests on the UI isolate, too close to [_responsive] to tell a
/// regression from noise; about 310 ms at this size.
const _migrationBulkBytes = 40 * 1024 * 1024;

Matcher _category(String category) => throwsA(
  isA<StoreException>().having((e) => e.category, 'category', category),
);

/// A 5 ms periodic timer on this isolate that records the longest gap
/// between its ticks while it runs.
final class _Probe {
  final _clock = Stopwatch();
  Timer? _timer;
  var _last = Duration.zero;
  var longest = Duration.zero;

  void start() {
    _clock.start();
    _last = _clock.elapsed;
    _timer = Timer.periodic(const Duration(milliseconds: 5), (_) => _tick());
  }

  void _tick() {
    final now = _clock.elapsed;
    if (now - _last > longest) longest = now - _last;
    _last = now;
  }

  Duration stop() {
    _timer?.cancel();
    _tick();
    return longest;
  }
}

Future<Duration> _longestStall(Future<void> Function() work) async {
  final probe = _Probe()..start();
  try {
    await work();
  } finally {
    probe.stop();
  }
  return probe.longest;
}

void main() {
  _onTestIsolate = true;
  late Directory temp;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('alkion-open-off-ui-');
  });
  tearDown(() async {
    if (temp.existsSync()) await temp.delete(recursive: true);
  });

  Future<AlkionProfile> profileOf(Directory caseRoot) =>
      AlkionProfile.open(supportRoot: proof.supportRootOf(caseRoot));

  Future<LocalStore> reopen(AlkionProfile profile, {PreflightHook? hook}) =>
      LocalStore.open(
        profile: profile,
        expectedProfileId: profile.profileId,
        schema: remoteRecoverySchemaRegistry(),
        preflightHook: hook,
      );

  /// A closed profile under [name] with [bulk] bytes of synthetic rows.
  Future<(AlkionProfile, String)> closedProfile(
    String name, {
    int bulk = 0,
    Future<void> Function(LocalStore store)? write,
  }) async {
    final caseRoot = Directory(p.join(temp.path, name));
    final store = await proof.openStore(caseRoot);
    try {
      await proof.seedBeforeBackup(store);
      if (bulk > 0) await addSyntheticBulk(store, bulk);
      await write?.call(store);
    } finally {
      await store.close();
    }
    return (await profileOf(caseRoot), store.path);
  }

  group('the UI isolate stays responsive', () {
    test('the probe sees today\'s preflight work done on this isolate for a '
        'large store (negative control)', () async {
      final (_, path) = await closedProfile('control', bulk: _controlBulkBytes);
      expect(File(path).lengthSync(), greaterThan(_controlBulkBytes));
      expect(File('$path-wal').existsSync(), isFalse);
      final copy = p.join(temp.path, 'control-copy.sqlite');
      final stall = await _longestStall(() async {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        // What the preflight does, here on this isolate: copy the store
        // file, compare it with the copy in chunks, inspect the copy
        // read-only and compare the two again.
        File(path).copySync(copy);
        expect(_sameBytes(path, copy), isTrue);
        final reader = sqlite.sqlite3.open(
          copy,
          mode: sqlite.OpenMode.readOnly,
        );
        try {
          expect(
            reader.select('PRAGMA user_version').single.values.single,
            currentSchemaVersion,
          );
          expect(
            reader.select('PRAGMA integrity_check').single.values.single,
            'ok',
          );
          expect(reader.select('PRAGMA foreign_key_check'), isEmpty);
        } finally {
          reader.close();
        }
        expect(_sameBytes(path, copy), isTrue);
      });
      expect(stall, greaterThanOrEqualTo(_responsive));
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('the isolate record tells this isolate from a worker (control)', () {
      final source = p.join(temp.path, 'record-control.sqlite');
      _recordIsolate(source, temp.path, PreflightPoint.captureComplete);
      expect(File(_isolateLog(source)).readAsLinesSync(), [
        'captureComplete test',
      ]);
    });

    test(
      'while LocalStore.open preflights a multi-MB store',
      () async {
        final (profile, path) = await closedProfile('open', bulk: _bulkBytes);
        final before = storeArtifacts(path);
        expect(File(path).lengthSync(), greaterThan(_bulkBytes));
        late LocalStore store;
        final stall = await _longestStall(() async {
          store = await reopen(profile, hook: _recordIsolate);
        });
        try {
          _expectPreflightOnWorker(path);
          expect(store.profileId, profile.profileId);
          expect(store.admission, StoreAdmission.open);
          expect(
            (await store.get('PRAGMA user_version')).values.single,
            currentSchemaVersion,
          );
        } finally {
          await store.close();
        }
        expect(storeArtifacts(path), before, reason: 'the open wrote nothing');
        expect(stall, lessThan(_responsive));
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      'while LocalStore.open checks a multi-MB committed WAL',
      () async {
        final (profile, path) = await closedProfile('wal', bulk: _bulkBytes);
        // A live producer keeps its committed frames in the WAL, so the
        // preflight copies, validates and compares a multi-MB WAL as well.
        final producer = sqlite.sqlite3.open(path);
        try {
          producer
            ..execute('PRAGMA journal_mode=WAL')
            ..execute('PRAGMA wal_autocheckpoint=0');
          final random = Random(11);
          producer.execute('BEGIN');
          for (var i = 0; i < 100; i++) {
            producer
                .execute('INSERT INTO catalog_pins VALUES(?,?,?,?,?,?,?,?)', [
                  profile.profileId,
                  'synthetic-wal',
                  'wal-pin-$i',
                  'wal-digest-$i',
                  'synthetic',
                  syntheticJson(random, 40 * 1024),
                  localBytes({}),
                  '2026-12-05T00:00:00Z',
                ]);
          }
          producer.execute('COMMIT');
          expect(File('$path-wal').lengthSync(), greaterThan(4 * 1024 * 1024));
          late LocalStore store;
          final stall = await _longestStall(() async {
            store = await reopen(profile, hook: _recordIsolate);
          });
          try {
            _expectPreflightOnWorker(path);
            expect(
              (await store.get(
                "SELECT COUNT(*) FROM catalog_pins WHERE namespace='synthetic-wal'",
              )).values.single,
              100,
            );
          } finally {
            await store.close();
          }
          expect(stall, lessThan(_responsive));
        } finally {
          producer.close();
        }
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      'while pool recovery preflights a multi-MB store again',
      () async {
        final (profile, path) = await closedProfile(
          'recovery',
          bulk: _bulkBytes,
        );
        final store = await reopen(profile, hook: _recordIsolate);
        try {
          _expectPreflightOnWorker(path);
          // From here, the record holds pool recovery's preflight only.
          File(_isolateLog(path)).deleteSync();
          final phases = <RecoveryPhase>[];
          final events = store.recoveryEvents.listen(phases.add);
          final stall = await _longestStall(() async {
            // A statement error takes the preserved close/reopen route.
            await expectLater(
              store.writeTransaction(
                (tx) => tx.execute('INSERT INTO synthetic_missing VALUES(1)'),
              ),
              throwsA(isA<sqlite.SqliteException>()),
            );
          });
          await events.cancel();
          expect(phases, [
            RecoveryPhase.admissionClosed,
            RecoveryPhase.watchesCancelled,
            RecoveryPhase.poolClosed,
            RecoveryPhase.validated,
            RecoveryPhase.ready,
          ]);
          expect(store.poolEpoch, 1);
          expect(store.admission, StoreAdmission.open);
          _expectPreflightOnWorker(path);
          expect(stall, lessThan(_responsive));
        } finally {
          await store.close();
        }
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test('while LocalStore.open migrates a multi-MB version-7 store, whose '
        'migration 8 hashes every table twice', () async {
      final caseRoot = Directory(p.join(temp.path, 'migrate'));
      final profile = await profileOf(caseRoot);
      final v7 = await LocalStore.open(
        profile: profile,
        expectedProfileId: profile.profileId,
        schema: schemaRegistryAt(7),
      );
      try {
        await addSyntheticBulk(v7, _migrationBulkBytes);
      } finally {
        await v7.close();
      }
      late LocalStore store;
      final stall = await _longestStall(() async {
        store = await reopen(profile);
      });
      try {
        expect(
          (await store.getAll(
            'SELECT version FROM schema_migrations ORDER BY version',
          )).map((row) => row['version']),
          [for (var v = 1; v <= currentSchemaVersion; v++) v],
        );
      } finally {
        await store.close();
      }
      expect(stall, lessThan(_responsive));
    }, timeout: const Timeout(Duration(minutes: 2)));
  });

  group('refusals in the preflight worker reach the caller', () {
    /// Raw damage outside the store: no triggers or foreign-key enforcement.
    void damage(String path, String sql) {
      final native = sqlite.sqlite3.open(path);
      try {
        native
          ..execute('PRAGMA foreign_keys=OFF')
          ..execute(sql);
      } finally {
        native.close();
      }
    }

    /// Refused twice with the same category: the first refusal released the
    /// profile (no `profile_in_use`) and left every store file unchanged.
    Future<void> expectRefused(
      AlkionProfile profile,
      String path,
      String category,
    ) async {
      final before = storeArtifacts(path);
      for (var attempt = 0; attempt < 2; attempt++) {
        await expectLater(reopen(profile), _category(category));
        expect(storeArtifacts(path), before, reason: 'attempt $attempt');
      }
    }

    for (final (name, category, sql) in <(String, String, String)>[
      (
        'a newer schema',
        'newer_schema_preserved',
        'PRAGMA user_version=${currentSchemaVersion + 1}',
      ),
      (
        'an altered schema shape',
        'unknown_schema_preserved',
        'CREATE TABLE synthetic_extra(id TEXT)',
      ),
      (
        'an unknown migration history',
        'unknown_schema_preserved',
        "INSERT INTO schema_migrations VALUES(99,'synthetic','2026-12-05T00:00:00Z')",
      ),
      (
        'another installation',
        'foreign_profile',
        "UPDATE profile_state SET installation_id='foreign-installation'",
      ),
      (
        'a foreign-key violation',
        'corrupt_schema_preserved',
        "INSERT INTO sets(profile_id,id,kind,revision) SELECT profile_id,'orphan-set','workoutSet',1 FROM profile_state",
      ),
      (
        // Checked on the UI isolate after the worker admits the store.
        'a fenced generation',
        'profile_fenced',
        "UPDATE profile_state SET write_state='fenced'",
      ),
    ]) {
      test('$name is refused as $category', () async {
        final (profile, path) = await closedProfile(category);
        damage(path, sql);
        await expectRefused(profile, path, category);
      });
    }

    test('a legacy draft is refused as legacy_profile_preserved', () async {
      final (profile, path) = await closedProfile(
        'legacy',
        write: (store) => store.writeTransaction(
          (tx) => tx.putLocalState(
            LocalStateKind.draft,
            'synthetic-legacy',
            localBytes({
              'draftId': 'legacy-draft',
              'blocks': [
                {'exerciseId': 'legacy-exercise'},
              ],
            }),
            expectedRevision: 0,
          ),
        ),
      );
      await expectRefused(profile, path, legacyProfilePreserved);
    });

    test('bytes that are not SQLite (a SqliteException in the worker) are '
        'refused as corrupt_schema_preserved', () async {
      final (profile, path) = await closedProfile('not-sqlite');
      File(path).writeAsBytesSync(List.filled(8192, 0x5a), flush: true);
      await expectRefused(profile, path, 'corrupt_schema_preserved');
      File(path).writeAsBytesSync(List.filled(99, 0x5a), flush: true);
      await expectRefused(profile, path, 'corrupt_schema_preserved');
    });

    test('a damaged WAL is refused as corrupt_wal_preserved', () async {
      final (profile, path) = await closedProfile('bad-wal');
      File('$path-wal').writeAsBytesSync(List.filled(64, 0x5a), flush: true);
      await expectRefused(profile, path, 'corrupt_wal_preserved');
    });

    test('inspection input over 512 MiB is refused as '
        'inspection_resource_limit_preserved before it is read', () async {
      final (profile, path) = await closedProfile('oversized');
      final main = sha256.convert(File(path).readAsBytesSync()).toString();
      // A sparse WAL: its length counts, and nothing reads its bytes.
      final wal = File('$path-wal').openSync(mode: FileMode.write);
      try {
        wal.truncateSync(512 * 1024 * 1024 + 1);
      } finally {
        wal.closeSync();
      }
      for (var attempt = 0; attempt < 2; attempt++) {
        await expectLater(
          reopen(profile),
          _category('inspection_resource_limit_preserved'),
        );
        expect(
          sha256.convert(File(path).readAsBytesSync()).toString(),
          main,
          reason: 'attempt $attempt',
        );
        expect(File('$path-wal').lengthSync(), 512 * 1024 * 1024 + 1);
        expect(File('$path-shm').existsSync(), isFalse);
      }
    });

    test('an unreadable store file (a FileSystemException in the worker) is '
        'refused as corrupt_schema_preserved', () async {
      final (profile, path) = await closedProfile('unreadable');
      final before = storeArtifacts(path);
      final file = File(path);
      final mode = file.statSync().mode;
      Process.runSync('chmod', ['000', path]);
      try {
        try {
          file.openSync().closeSync();
          markTestSkipped('the test process can read a mode-000 file');
          return;
        } on FileSystemException {
          // Expected: the worker's first read fails the same way.
        }
        for (var attempt = 0; attempt < 2; attempt++) {
          await expectLater(
            reopen(profile),
            _category('corrupt_schema_preserved'),
          );
        }
      } finally {
        Process.runSync('chmod', [(mode & 0x1ff).toRadixString(8), path]);
      }
      expect(storeArtifacts(path), before);
    });

    test('no alkion-schema-inspection-* directory remains after a refusal '
        'that reached the inspection copy', () async {
      final (newer, newerPath) = await closedProfile('left-newer');
      damage(newerPath, 'PRAGMA user_version=${currentSchemaVersion + 1}');
      final (notSqlite, notSqlitePath) = await closedProfile('left-bytes');
      File(notSqlitePath).writeAsBytesSync(List.filled(8192, 0x5a));
      final (unknown, unknownPath) = await closedProfile('left-shape');
      damage(unknownPath, 'CREATE TABLE synthetic_extra(id TEXT)');
      final before = _inspectionDirectories();
      // Each is refused after the preflight created and filled its
      // inspection directory, so each refusal had one to remove.
      await expectLater(reopen(newer), _category('newer_schema_preserved'));
      await expectLater(
        reopen(notSqlite),
        _category('corrupt_schema_preserved'),
      );
      await expectLater(reopen(unknown), _category('unknown_schema_preserved'));
      expect(await _remainingInspectionDirectories(before), isEmpty);
      // Control: the check does see a directory that stays.
      final kept = Directory.systemTemp.createTempSync(
        'alkion-schema-inspection-',
      );
      try {
        expect(
          await _remainingInspectionDirectories(
            before,
            grace: const Duration(milliseconds: 200),
          ),
          contains(kept.path),
        );
      } finally {
        kept.deleteSync(recursive: true);
      }
    });
  });

  group('ownership around the preflight worker', () {
    test('of two concurrent opens of one path, one succeeds and the other is '
        'refused profile_in_use while the first is in its preflight', () async {
      final (profile, path) = await closedProfile(
        'concurrent',
        bulk: _bulkBytes,
      );
      final before = storeArtifacts(path);
      var firstDone = false;
      // The first open is held in its preflight until the second is refused.
      final first = LocalStore.open(
        profile: profile,
        expectedProfileId: profile.profileId,
        schema: remoteRecoverySchemaRegistry(),
        preflightHook: _holdAtCapture,
      ).whenComplete(() => firstDone = true);
      final clock = Stopwatch()..start();
      while (!File('$path.held').existsSync()) {
        expect(clock.elapsed, lessThan(const Duration(seconds: 30)));
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      await expectLater(reopen(profile), _category('profile_in_use'));
      expect(firstDone, isFalse, reason: 'the first open was still running');
      File('$path.release').writeAsStringSync('');
      final store = await first;
      expect(store.admission, StoreAdmission.open);
      await store.close();
      expect(storeArtifacts(path), before);

      // Started in the same turn: exactly one wins, whichever it is.
      final outcomes = await Future.wait([
        for (var i = 0; i < 2; i++)
          reopen(profile).then<Object>((s) => s, onError: (Object e) => e),
      ]);
      final opened = outcomes.whereType<LocalStore>().single;
      expect(
        outcomes.whereType<StoreException>().single.category,
        'profile_in_use',
      );
      await opened.close();
      // The refused opens released nothing they did not hold: the profile
      // opens again once the winner closes.
      await (await reopen(profile)).close();
    }, timeout: const Timeout(Duration(minutes: 2)));
  });
}

/// Preflight hook: at capture complete, marks the open as held beside the
/// store and waits on the worker isolate until the test releases it.
void _holdAtCapture(String source, String inspection, PreflightPoint point) {
  if (point != PreflightPoint.captureComplete) {
    return;
  }
  File('$source.held').writeAsStringSync('', flush: true);
  final clock = Stopwatch()..start();
  while (!File('$source.release').existsSync()) {
    if (clock.elapsed > const Duration(seconds: 30)) {
      throw StateError('the test never released the preflight');
    }
    sleep(const Duration(milliseconds: 2));
  }
}

/// True on the test's own isolate, where `main` sets it. Each isolate has
/// its own top-level variables and a worker never runs `main`, so a worker
/// reads false.
var _onTestIsolate = false;

/// The file beside the store where [_recordIsolate] writes.
String _isolateLog(String source) => '$source.isolates';

/// Preflight hook: appends the point reached and the isolate it runs on,
/// `test` or `worker`, to [_isolateLog].
void _recordIsolate(String source, String inspection, PreflightPoint point) {
  File(_isolateLog(source)).writeAsStringSync(
    '${point.name} ${_onTestIsolate ? 'test' : 'worker'}\n',
    mode: FileMode.append,
    flush: true,
  );
}

/// One preflight of the store at [path] reached every point, each on a
/// worker isolate.
void _expectPreflightOnWorker(String path) {
  expect(
    File(_isolateLog(path)).readAsLinesSync(),
    [for (final point in PreflightPoint.values) '${point.name} worker'],
    reason: 'the preflight ran on a worker isolate',
  );
}

/// Whether [a] and [b] hold the same bytes, compared as the preflight does:
/// [preflightComparisonChunk] bytes at a time, as 8-byte words and then the
/// bytes after the last whole word.
bool _sameBytes(String a, String b) {
  final first = File(a).openSync(), second = File(b).openSync();
  try {
    final ours = Uint8List(preflightComparisonChunk);
    final theirs = Uint8List(preflightComparisonChunk);
    final ourWords = ours.buffer.asUint64List();
    final theirWords = theirs.buffer.asUint64List();
    while (true) {
      final read = first.readIntoSync(ours),
          copied = second.readIntoSync(theirs);
      if (read != copied) {
        return false;
      }
      if (read == 0) {
        return true;
      }
      final words = read >> 3;
      for (var i = 0; i < words; i++) {
        if (ourWords[i] != theirWords[i]) {
          return false;
        }
      }
      for (var i = words << 3; i < read; i++) {
        if (ours[i] != theirs[i]) {
          return false;
        }
      }
    }
  } finally {
    first.closeSync();
    second.closeSync();
  }
}

/// The preflight's inspection directories currently in the system temp.
Set<String> _inspectionDirectories() => {
  for (final entry in Directory.systemTemp.listSync(followLinks: false))
    if (p.basename(entry.path).startsWith('alkion-schema-inspection-'))
      entry.path,
};

/// Inspection directories created since [before] that still exist after
/// [grace]. Another test process may be inside its own preflight, so a new
/// directory counts only if it outlives the grace period; one this process
/// left behind never goes away.
Future<Set<String>> _remainingInspectionDirectories(
  Set<String> before, {
  Duration grace = const Duration(seconds: 20),
}) async {
  final suspects = _inspectionDirectories().difference(before);
  final clock = Stopwatch()..start();
  bool present(String path) => Directory(path).existsSync();
  while (suspects.any(present) && clock.elapsed < grace) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  return suspects.where(present).toSet();
}
