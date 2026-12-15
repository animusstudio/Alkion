import 'dart:io';

import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/progress_exercise_history.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/store/schema.dart';
import 'package:flutter_test/flutter_test.dart';

import '../catalog/muscle_fixture.dart';
import 'catalog_body_workload_test.dart' show configure;

/// Real disposable SQLite store with a synthetic catalog only.
void main() {
  late Directory root;
  late LocalStore db;
  late CatalogExecutionRepository repo;
  late CatalogSelectionEvidence standard;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('alkion-progress-history-');
    final identity = await AlkionProfile.open(
      supportRoot: Directory(
        '${root.path}/synthetic/dev.animusstudio.alkion.dev',
      ),
    );
    db = await LocalStore.open(
      profile: identity,
      expectedProfileId: identity.profileId,
      schema: catalogExecutionSchemaRegistry(),
    );
    final fixture = SyntheticMuscleCatalog();
    configure(fixture, const [
      (
        node: 'press',
        kind: 'strength',
        role: 'primary',
        regions: ['chest'],
        parent: null,
      ),
    ]);
    repo = CatalogExecutionRepository.local(db);
    standard = (await repo.commitPrepared(
      await repo.prepareSelection(
        bundle: fixture.load(),
        variantId: SyntheticMuscleCatalog.variantId,
        displayLabel: 'Synthetic press',
      ),
    )).selection;
  });

  tearDown(() async {
    await db.close();
    await root.delete(recursive: true);
  });

  Future<CatalogSelectionEvidence> addSetup(String contextId) async =>
      (await repo.commitPrepared(
        repo.prepareNewContext(standard, contextId: contextId),
      )).selection;

  /// Finishes one synthetic workout on [date] with [sets].
  Future<void> finish(
    String id,
    String date,
    List<({String id, CatalogSelectionEvidence selection, bool warmup})> sets,
  ) async {
    final draft = await db.readTransaction(
      (tx) => tx.localState(LocalStateKind.draft, WorkoutRepository.activeKey),
    );
    final revision = await commitWorkflowState(
      db,
      PreparedWorkflowState(
        db,
        {'draftId': id},
        {'draftId': id, 'restStart': null, 'restTotal': 0},
        draft?['revision'] as int? ?? 0,
      ),
    );
    CatalogSetEvidence evidence(CatalogSelectionEvidence selection) =>
        CatalogSetEvidence(
          selection: selection,
          metrics: {
            for (final metric in selection.profile.metrics)
              metric: CatalogMetricEvidence.fromInput(
                '10',
                metric: metric,
                unit: CatalogMetricEvidence.defaultUnit(metric),
              ),
          },
        );
    final workouts = WorkoutRepository.local(db);
    await workouts.commitPrepared(
      workouts.prepareFinish(
        write: SessionWrite(
          id: id,
          dateIso: date,
          sets: [
            for (final (i, set) in sets.indexed)
              SetWrite(
                id: set.id,
                exerciseId: set.selection.exerciseId,
                setNumber: i + 1,
                weightKg: null,
                reps: 0,
                rir: null,
                isWarmup: set.warmup,
                catalog: evidence(set.selection),
                blockId: 'synthetic-block',
              ),
          ],
        ),
        baseRevision: 0,
        setBases: {},
        recovery: const {'synthetic': true},
        draftRevision: revision,
        draftId: id,
      ),
    );
  }

  Future<int> revisionOf(String table, String id) async =>
      (await db.get('SELECT revision FROM $table WHERE id=?', [id]))['revision']
          as int;

  test('logged workouts and the last date skip deleted sessions, sets and '
      'contexts, warm-ups and unqualified dates; added setups are numbered '
      'by creation order', () async {
    // Created first, but sorts last by id.
    final older = await addSetup('ctx-z-older');
    final newer = await addSetup('ctx-a-newer');
    final gone = await addSetup('ctx-m-gone');
    ({String id, CatalogSelectionEvidence selection, bool warmup}) set(
      String id,
      CatalogSelectionEvidence selection, {
      bool warmup = false,
    }) => (id: id, selection: selection, warmup: warmup);

    await finish('s1', '2026-11-02', [
      set('s1-a', standard),
      set('s1-b', standard),
    ]);
    await finish('s2', '2026-11-10', [
      set('s2-w', standard, warmup: true),
      set('s2-a', standard),
      set('s2-gone', gone),
    ]);
    // Only a warm-up for the newer setup: no logged day.
    await finish('s3', '2026-11-12', [set('s3-w', newer, warmup: true)]);
    // The standard set is deleted; the older setup's set stays.
    await finish('s4', '2026-11-18', [
      set('s4-deleted', standard),
      set('s4-a', older),
    ]);
    // A deleted session, later than every kept day.
    await finish('s5', '2026-11-20', [set('s5-a', standard)]);
    // An unqualified calendar day.
    await finish('s6', '2026-02-31', [set('s6-a', standard)]);

    final sessions = SessionRepository.local(db);
    await sessions.commitPrepared(
      sessions.prepareHistoryEdit('s4', await revisionOf('sessions', 's4'), {
        'catalog_contract': 1,
        'mode': 'delete',
        'set': {
          'id': 's4-deleted',
          'base': await revisionOf('sets', 's4-deleted'),
        },
      }),
    );
    await sessions.deleteSession(
      's5',
      observedRevision: await revisionOf('sessions', 's5'),
    );
    // Fixture: retire the context (no app action deletes one yet).
    await db.writeTransaction(
      (tx) => tx.execute(
        'UPDATE exercise_tracking_contexts SET deleted=1 '
        'WHERE profile_id=? AND id=?',
        [tx.profileId, gone.contextId],
      ),
    );

    final setups = await ProgressExerciseHistory.local(
      db,
    ).watchSetups().first.timeout(const Duration(seconds: 5));
    final byId = {for (final s in setups) s.contextId: s};
    expect(byId.keys, {standard.contextId, older.contextId, newer.contextId});

    final std = byId[standard.contextId]!;
    expect(std.workouts, [
      (sessionId: 's1', date: '2026-11-02'),
      (sessionId: 's2', date: '2026-11-10'),
    ]);
    expect(std.workoutCount, 2);
    expect(std.lastDate, '2026-11-10');
    final o = byId[older.contextId]!;
    expect(o.workouts, [(sessionId: 's4', date: '2026-11-18')]);
    expect(o.workoutCount, 1);
    expect(o.lastDate, '2026-11-18');
    final n = byId[newer.contextId]!;
    expect(n.workouts, isEmpty);
    expect(n.workoutCount, 0);
    expect(n.lastDate, isNull);
    expect(n.hasData, isFalse);
    // The exercise's workouts: those of its machines taken together.
    expect(progressLoggedWorkouts(setups), (
      workouts: 3,
      lastDate: '2026-11-18',
    ));
    expect(o.trainedAfter(std), isTrue);
    expect(n.trainedAfter(o), isFalse);

    for (final s in setups) {
      expect(s.createdAt, isNotNull, reason: s.contextId);
    }
    expect(o.createdAt!.compareTo(n.createdAt!), lessThanOrEqualTo(0));
    final numbers = progressSetupNumbers(
      setups,
      isDefaultContext: repo.isDefaultContext,
    );
    expect(numbers, {older.contextId: 2, newer.contextId: 3});
  });

  test(
    'a workout that used two machines counts once for the exercise and '
    'once under each machine; two workouts on one day count as two',
    () async {
      final second = await addSetup('ctx-second');
      ({String id, CatalogSelectionEvidence selection, bool warmup}) set(
        String id,
        CatalogSelectionEvidence selection,
      ) => (id: id, selection: selection, warmup: false);
      await finish('s1', '2026-11-02', [
        set('s1-a', standard),
        set('s1-b', second),
      ]);
      await finish('s2', '2026-11-02', [set('s2-a', standard)]);
      await finish('s3', '2026-11-05', [set('s3-a', second)]);
      await finish('s4', '2026-11-09', [set('s4-a', standard)]);

      final setups = await ProgressExerciseHistory.local(
        db,
      ).watchSetups().first.timeout(const Duration(seconds: 5));
      final byId = {for (final s in setups) s.contextId: s};
      expect(byId[standard.contextId]!.workouts, [
        (sessionId: 's1', date: '2026-11-02'),
        (sessionId: 's2', date: '2026-11-02'),
        (sessionId: 's4', date: '2026-11-09'),
      ]);
      expect(byId[second.contextId]!.workouts, [
        (sessionId: 's1', date: '2026-11-02'),
        (sessionId: 's3', date: '2026-11-05'),
      ]);
      expect(progressLoggedWorkouts(setups), (
        workouts: 4,
        lastDate: '2026-11-09',
      ));
      expect(progressLoggedWorkouts([byId[second.contextId]!]), (
        workouts: 2,
        lastDate: '2026-11-05',
      ));
      expect(progressLoggedWorkouts(const []), (workouts: 0, lastDate: null));
    },
  );

  test('another profile reads none of these rows', () async {
    await finish('s1', '2026-11-02', [
      (id: 's1-a', selection: standard, warmup: false),
    ]);
    final own = await ProgressExerciseHistory.local(
      db,
    ).watchSetups().first.timeout(const Duration(seconds: 5));
    expect(own.single.workoutCount, 1);
    final other = await ProgressExerciseHistory.local(
      _OtherProfile(db),
    ).watchSetups().first.timeout(const Duration(seconds: 5));
    expect(other, isEmpty);
  });

  test('numbering: creation order, then context id; a missing time is '
      'last; the default setup is never numbered', () {
    ProgressSetupHistory setup(String context, String? createdAt) =>
        ProgressSetupHistory(
          selection: CatalogSelectionEvidence.fromJson({
            ...standard.toJson(),
            'contextId': context,
          }),
          createdAt: createdAt,
        );
    final numbers = progressSetupNumbers([
      setup(standard.contextId, '2026-01-01'),
      setup('b', '2026-03-01T00:00:00Z'),
      setup('a', '2026-03-01T00:00:00.000Z'),
      setup('c', null),
      setup('d', '2026-02-01'),
    ], isDefaultContext: repo.isDefaultContext);
    expect(numbers, {'d': 2, 'a': 3, 'b': 4, 'c': 5});
  });
}

/// The same store, read as another profile.
class _OtherProfile implements LocalDatabase {
  _OtherProfile(this.delegate);
  final LocalDatabase delegate;
  @override
  String get profileId => 'synthetic-other-profile';
  @override
  StoreToken get token => delegate.token;
  @override
  Stream<List<Map<String, dynamic>>> watch(
    String sql, {
    List<Object?> parameters = const [],
  }) => delegate.watch(sql, parameters: parameters);
  @override
  Future<Map<String, dynamic>?> getOptional(
    String sql, [
    List<Object?> parameters = const [],
  ]) => delegate.getOptional(sql, parameters);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
