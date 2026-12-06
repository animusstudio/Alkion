import 'dart:io';

import 'package:alkion/data/local_state_adoption.dart';
import 'package:alkion/domain/evidence.dart';
import 'package:alkion/domain/local_action.dart';
import 'package:alkion/store/local_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as sqlite;

import '../alkion/recovery/kept_generation_fixtures.dart';
import '../support/backup_proof.dart' as proof;

// Store follow-ups spec D1–D3: `adoptKeptGenerationLocalState` over real
// SQLite, real fences and real Keep current decisions in disposable roots
// (F4–F7; the launch cases are in
// test/alkion/recovery/kept_generation_adoption_test.dart).

/// Forwards to a real store, counting transactions. With [failCommit], a
/// deferred foreign key added at the end of a write fails its real COMMIT.
final class _CountingDatabase implements LocalDatabase {
  _CountingDatabase(this.store, {this.failCommit = false});
  final LocalStore store;
  final bool failCommit;
  int reads = 0, writes = 0;
  @override
  String get profileId => store.profileId;
  @override
  StoreToken get token => store.token;
  @override
  Future<LocalActionResult> apply(
    LocalAction action,
    Future<Object?> Function(LocalTransaction) mutate, {
    StoreToken? expected,
  }) => store.apply(action, mutate, expected: expected);
  @override
  Future<List<Map<String, dynamic>>> getAll(
    String sql, [
    List<Object?> parameters = const [],
  ]) => store.getAll(sql, parameters);
  @override
  Future<Map<String, dynamic>> get(
    String sql, [
    List<Object?> parameters = const [],
  ]) => store.get(sql, parameters);
  @override
  Future<Map<String, dynamic>?> getOptional(
    String sql, [
    List<Object?> parameters = const [],
  ]) => store.getOptional(sql, parameters);
  @override
  Stream<List<Map<String, dynamic>>> watch(
    String sql, {
    List<Object?> parameters = const [],
  }) => store.watch(sql, parameters: parameters);
  @override
  Future<T> readTransaction<T>(
    Future<T> Function(LocalRead) callback, {
    StoreToken? expected,
  }) {
    reads++;
    return store.readTransaction(callback, expected: expected);
  }

  @override
  Future<T> writeTransaction<T>(
    Future<T> Function(LocalTransaction) callback, {
    StoreToken? expected,
  }) {
    writes++;
    return store.writeTransaction((tx) async {
      final result = await callback(tx);
      if (failCommit) {
        await tx.execute('INSERT INTO operation_dependencies VALUES(?,?,?,?)', [
          profileId,
          'workouts',
          'test-missing-operation',
          'test-missing-dependency',
        ]);
      }
      return result;
    }, expected: expected);
  }
}

/// One row of every kind, with several statuses and revisions, and one
/// TEXT payload, which `putLocalState` cannot write.
Future<void> _everyKind(LocalStore store) => store.writeTransaction((tx) async {
  Future<void> put(
    LocalStateKind kind,
    String key, {
    String status = 'active',
    int base = 0,
  }) => tx
      .putLocalState(
        kind,
        key,
        localBytes({'synthetic': '${kind.name}/$key/$base'}),
        expectedRevision: base,
        status: status,
      )
      .then((_) {});
  await put(LocalStateKind.draft, 'active');
  await put(LocalStateKind.timer, 'active');
  await put(LocalStateKind.semanticSetting, 'settings');
  await put(LocalStateKind.semanticSetting, 'settings', base: 1);
  await put(LocalStateKind.semanticSetting, 'units');
  await put(LocalStateKind.goalInitialization, 'synthetic-goal');
  await put(LocalStateKind.orderResolution, 'synthetic-order');
  await put(
    LocalStateKind.catalogSelection,
    'synthetic-selection',
    status: 'discarded',
  );
  await put(LocalStateKind.onboarding, 'complete', status: 'complete');
  await tx.execute('INSERT INTO local_state VALUES(?,?,?,?,?,?,?,?)', [
    tx.profileId,
    LocalStateKind.finishedRecovery.name,
    'last',
    tx.token.generation,
    1,
    '{"sessionId":',
    'quarantined',
    OperationInstant.now().text,
  ]);
});

Matcher _category(String category) => throwsA(
  isA<StoreException>().having((e) => e.category, 'category', category),
);

Future<ExactTables> _exact(LocalStore store) =>
    exactTables((sql) => store.getAll(sql));

/// Every local-state writer still refuses the rows as stale.
Future<void> _expectStillStale(LocalStore store) async {
  final row = (await store.getOptional(
    "SELECT revision FROM local_state WHERE state_kind='draft' AND state_key='active'",
  ))!;
  await expectLater(
    store.writeTransaction(
      (tx) => tx.retireLocalState(
        LocalStateKind.draft,
        'active',
        expectedRevision: row['revision'] as int,
      ),
    ),
    _category('stale_local_state'),
  );
  await expectLater(
    store.writeTransaction(
      (tx) => tx.putLocalState(
        LocalStateKind.draft,
        'active',
        localBytes({'synthetic': 'next'}),
        expectedRevision: row['revision'] as int,
      ),
    ),
    _category('stale_local_state'),
  );
}

void main() {
  late Directory temp;
  final stores = <LocalStore>[];
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('alkion-adoption-');
  });
  tearDown(() async {
    for (final store in stores) {
      await store.close();
    }
    stores.clear();
    await temp.delete(recursive: true);
  });

  Directory caseRoot(String name) =>
      Directory(p.join(temp.path, name))..createSync();

  /// Opens the store as the opener does, without the runtime's adoption.
  Future<LocalStore> openStore(Directory caseRoot) async {
    final store = await proof.openStore(caseRoot);
    stores.add(store);
    return store;
  }

  Future<void> close(LocalStore store) async {
    await store.close();
    stores.remove(store);
  }

  /// A current-build restore fenced, then explicitly kept: the proof.
  Future<FencedProfile> kept(String name) async {
    final f = await fencedProfile(
      caseRoot(name),
      olderBuild: false,
      seed: _everyKind,
    );
    await f.keepCurrent();
    return f;
  }

  /// Advances the generation as a fence does, then clears the fence
  /// without journaling any decision (synthetic).
  Future<void> advanceWithoutDecision(FencedProfile f) async {
    final store = await openStore(f.caseRoot);
    await store.fenceForReplacement();
    await close(store);
    f.sql("UPDATE profile_state SET write_state='writable'");
  }

  test('a clean store runs one read and writes nothing', () async {
    final store = await openStore(caseRoot('clean'));
    await _everyKind(store);
    final before = await _exact(store);
    final counting = _CountingDatabase(store);
    expect(await adoptKeptGenerationLocalState(counting), 0);
    expect((counting.reads, counting.writes), (1, 0));
    expect(await _exact(store), before);
  });

  test('F4 adoption changes only the generation of the older rows; every '
      'other column, its storage class and every other table stay exact; '
      'a second run writes nothing', () async {
    final f = await kept('f4');
    // Synthetic rows already at the generation and above it: neither is
    // adopted nor counted.
    for (final (key, offset) in [
      ('synthetic-current', 0),
      ('synthetic-ahead', 1),
    ]) {
      f.sql(
        "INSERT INTO local_state SELECT profile_id,'semanticSetting','$key',"
        "generation+$offset,1,x'7b7d','active','2026-12-05T09:00:00Z' "
        'FROM profile_state',
      );
    }
    final before = await f.exact();
    final generation = int.parse(
      before['profile_state']!.single['generation']!,
    );
    final rows = localStateRows(before);
    expect(rows, hasLength(11));
    expect(stamps(before), {
      for (final key in rows.keys)
        key: switch (key) {
          'semanticSetting|synthetic-current' => generation,
          'semanticSetting|synthetic-ahead' => generation + 1,
          _ => generation - 1,
        },
    });
    expect(rows['finishedRecovery|last']!['typeof(payload_bytes)'], 'text');
    expect(rows['draft|active']!['typeof(payload_bytes)'], 'blob');
    expect(
      before['restore_journal']!.where(
        (row) =>
            row['entry_id'] == "'abandoned'" &&
            row['from_generation'] == '$generation' &&
            row['to_generation'] == '$generation',
      ),
      hasLength(1),
    );

    final store = await openStore(f.caseRoot);
    expect(store.token.generation, generation);
    final counting = _CountingDatabase(store);
    expect(await adoptKeptGenerationLocalState(counting), 9);
    expect((counting.reads, counting.writes), (1, 1));
    final after = await _exact(store);
    expectOnlyAdopted(before, after, to: generation);
    final adopted = localStateRows(after);
    expect(
      adopted['semanticSetting|synthetic-current'],
      rows['semanticSetting|synthetic-current'],
    );
    expect(
      adopted['semanticSetting|synthetic-ahead'],
      rows['semanticSetting|synthetic-ahead'],
    );
    expect(stamps(after), {
      for (final key in rows.keys)
        key: key == 'semanticSetting|synthetic-ahead'
            ? generation + 1
            : generation,
    });
    expect(
      localStateRows(after)['finishedRecovery|last']!['typeof(payload_bytes)'],
      'text',
    );

    // Idempotent: one read, no write, nothing changes.
    expect(await adoptKeptGenerationLocalState(counting), 0);
    expect((counting.reads, counting.writes), (2, 1));
    expect(await _exact(store), after);

    // The adopted rows are writable again.
    final settings = await store.writeTransaction(
      (tx) => tx.putLocalState(
        LocalStateKind.semanticSetting,
        'settings',
        localBytes({'synthetic': 'after adoption'}),
        expectedRevision: 2,
      ),
    );
    expect(settings, 3);
    expect(
      await store.writeTransaction(
        (tx) => tx.retireLocalState(
          LocalStateKind.draft,
          'active',
          expectedRevision: 1,
        ),
      ),
      2,
    );
  });

  group('F5 without the proof nothing is adopted', () {
    test('older stamps without any journal entry', () async {
      final c = caseRoot('f5-none');
      final store = await openStore(c);
      await _everyKind(store);
      await close(store);
      final f = FencedProfile(c, '', await proof.profileDirectoryOf(c));
      await advanceWithoutDecision(f);
      final before = await f.exact();
      expect(before['restore_journal'], isEmpty);
      final reopened = await openStore(c);
      final counting = _CountingDatabase(reopened);
      expect(await adoptKeptGenerationLocalState(counting), 0);
      expect(counting.writes, 0);
      expect(await _exact(reopened), before);
      await _expectStillStale(reopened);
      expect(await _exact(reopened), before);
    });

    for (final (name, entry, from, to) in [
      ('a selection entry at the generation', 'selection', 0, 0),
      ('an abandoned entry that advanced', 'abandoned', -1, 0),
      ('an abandoned entry ahead of the generation', 'abandoned', 1, 1),
      ('an abandoned entry from the generation onwards', 'abandoned', 0, 1),
      ('an abandoned entry back to the generation', 'abandoned', 1, 0),
    ]) {
      test(name, () async {
        final c = caseRoot('f5-$entry-$from-$to');
        final store = await openStore(c);
        await _everyKind(store);
        await close(store);
        final f = FencedProfile(c, '', await proof.profileDirectoryOf(c));
        await advanceWithoutDecision(f);
        const generation = 2;
        f.sql(
          "INSERT INTO restore_journal SELECT profile_id,'rs-synthetic','$entry',"
          "${generation + from},${generation + to},x'7b7d','2026-12-05T09:00:00Z' "
          'FROM profile_state',
        );
        final before = await f.exact();
        expect(before['profile_state']!.single['generation'], '$generation');
        final reopened = await openStore(c);
        final counting = _CountingDatabase(reopened);
        expect(await adoptKeptGenerationLocalState(counting), 0);
        expect(counting.writes, 0);
        expect(await _exact(reopened), before);
        await _expectStillStale(reopened);
      });
    }

    test(
      'a profile fenced after the store opened refuses with no write',
      () async {
        final f = await kept('f5-fenced');
        final store = await openStore(f.caseRoot);
        final before = await _exact(store);
        // Another writer fences this generation under the open store.
        f.sql("UPDATE profile_state SET write_state='fenced'");
        final counting = _CountingDatabase(store);
        await expectLater(
          adoptKeptGenerationLocalState(counting),
          _category('stale_generation'),
        );
        expect(counting.writes, 0);
        await close(store);
        final raw = await f.exact();
        expect(raw['profile_state']!.single['write_state'], "'fenced'");
        expect(raw['local_state'], before['local_state']);
        await expectLater(
          proof.openStore(f.caseRoot),
          _category('profile_fenced'),
        );
      },
    );
  });

  test('F6 an abandoned entry for an earlier generation does not authorise '
      'adoption', () async {
    final f = await kept('f6');
    await advanceWithoutDecision(f);
    final before = await f.exact();
    final generation = int.parse(
      before['profile_state']!.single['generation']!,
    );
    final abandoned = before['restore_journal']!.singleWhere(
      (row) => row['entry_id'] == "'abandoned'",
    );
    expect(abandoned['to_generation'], '${generation - 1}');
    expect(stamps(before).values.toSet(), {generation - 2});
    final store = await openStore(f.caseRoot);
    final counting = _CountingDatabase(store);
    expect(await adoptKeptGenerationLocalState(counting), 0);
    expect(counting.writes, 0);
    expect(await _exact(store), before);
    await _expectStillStale(store);
  });

  group('F7 a fault inside the adoption transaction', () {
    test('a throw after the restamp rolls back; the next run adopts', () async {
      final f = await kept('f7-throw');
      final before = await f.exact();
      final generation = int.parse(
        before['profile_state']!.single['generation']!,
      );
      final store = await openStore(f.caseRoot);
      await expectLater(
        adoptKeptGenerationLocalState(
          store,
          checkpoint: (phase) async {
            // After the UPDATE, before COMMIT.
            expect(phase, 'adoption-restamped');
            throw StateError('fault');
          },
        ),
        throwsStateError,
      );
      expect(store.admission, StoreAdmission.open);
      expect(await _exact(store), before);
      await close(store);
      expect(await f.exact(), before);

      final next = await openStore(f.caseRoot);
      expect(await adoptKeptGenerationLocalState(next), 9);
      expectOnlyAdopted(before, await _exact(next), to: generation);
    });

    test('a failed COMMIT keeps every row; the next launch adopts', () async {
      final f = await kept('f7-commit');
      final before = await f.exact();
      final generation = int.parse(
        before['profile_state']!.single['generation']!,
      );
      final store = await openStore(f.caseRoot);
      final failing = _CountingDatabase(store, failCommit: true);
      await expectLater(
        adoptKeptGenerationLocalState(failing),
        throwsA(
          isA<sqlite.SqliteException>().having(
            (e) => '$e',
            'error',
            contains('FOREIGN KEY constraint failed'),
          ),
        ),
      );
      expect(failing.writes, 1);
      await close(store);
      expect(await f.exact(), before);

      final next = await openStore(f.caseRoot);
      expect(await adoptKeptGenerationLocalState(next), 9);
      expectOnlyAdopted(before, await _exact(next), to: generation);
    });
  });
}
