import 'dart:async';
import 'dart:io';

import 'package:alkion/data/body_workload.dart';
import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/progress_sets.dart';
import 'package:alkion/data/progress_weeks.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/store/schema.dart';
import 'package:flutter_test/flutter_test.dart';

import '../catalog/muscle_fixture.dart';
import 'catalog_body_workload_test.dart' show GatedReadDatabase, configure;

/// Real disposable SQLite store with a synthetic muscle catalog only.
void main() {
  late Directory root;
  late LocalStore db;
  late SyntheticMuscleCatalog fixture;
  late CatalogSelectionEvidence selection;
  // Monday 2026-11-23: the newest week is 2026-11-23..29.
  final window = ProgressWindow.ending(DateTime(2026, 11, 23), weeks: 4);

  setUp(() async {
    root = await Directory.systemTemp.createTemp('alkion-progress-synthetic-');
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
    fixture = SyntheticMuscleCatalog();
    configure(fixture, const [
      (
        node: 'press',
        kind: 'strength',
        role: 'primary',
        regions: ['chest', 'triceps'],
        parent: null,
      ),
      (
        node: 'assist',
        kind: 'strength',
        role: 'secondary',
        regions: ['shoulders'],
        parent: null,
      ),
    ]);
    final repo = CatalogExecutionRepository.local(db);
    selection = (await repo.commitPrepared(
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

  /// Finishes one synthetic workout on [date] with [sets] (id, warm-up).
  Future<void> finish(
    String id,
    String date,
    List<({String id, bool warmup})> sets,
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
    final evidence = CatalogSetEvidence(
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
    final repo = WorkoutRepository.local(db);
    await repo.commitPrepared(
      repo.prepareFinish(
        write: SessionWrite(
          id: id,
          dateIso: date,
          sets: [
            for (final (i, set) in sets.indexed)
              SetWrite(
                id: set.id,
                exerciseId: selection.exerciseId,
                setNumber: i + 1,
                weightKg: null,
                reps: 0,
                rir: null,
                isWarmup: set.warmup,
                catalog: evidence,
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

  Future<void> seed() async {
    // Sunday and Monday sit in adjacent weeks.
    await finish('sunday', '2026-11-22', [
      (id: 'sun-warm', warmup: true),
      (id: 'sun-1', warmup: false),
      (id: 'sun-2', warmup: false),
    ]);
    await finish('monday', '2026-11-23', [
      (id: 'mon-1', warmup: false),
      (id: 'mon-deleted', warmup: false),
    ]);
    await finish('gone', '2026-11-24', [(id: 'gone-1', warmup: false)]);
    await finish('rollover', '2026-02-31', [(id: 'roll-1', warmup: false)]);
    await finish('before', '2026-10-01', [(id: 'before-1', warmup: false)]);
    final sessions = SessionRepository.local(db);
    await sessions.commitPrepared(
      sessions.prepareHistoryEdit(
        'monday',
        await revisionOf('sessions', 'monday'),
        {
          'catalog_contract': 1,
          'mode': 'delete',
          'set': {
            'id': 'mon-deleted',
            'base': await revisionOf('sets', 'mon-deleted'),
          },
        },
      ),
    );
    await sessions.deleteSession(
      'gone',
      observedRevision: await revisionOf('sessions', 'gone'),
    );
  }

  test('one bounded read excludes warm-ups, deleted sets and sessions, '
      'out-of-window and unqualified days; counts what it excluded', () async {
    await seed();
    final snapshot = await ProgressSetsRepository.local(
      db,
    ).load(window, currentBundle: fixture.load());
    expect(snapshot.isReady, isTrue);
    expect(snapshot.rows.map((r) => r.setId), ['sun-1', 'sun-2', 'mon-1']);
    expect(snapshot.rows.first.day, '2026-11-22');
    expect(snapshot.rows.first.selection.toJson(), selection.toJson());
    expect(snapshot.rows.first.variantId, SyntheticMuscleCatalog.variantId);
    expect(snapshot.rows.first.familyId, SyntheticMuscleCatalog.familyId);
    expect(snapshot.excluded.single.setId, 'sun-warm');
    expect(snapshot.excluded.single.reason, ProgressExclusion.warmup);
    expect(snapshot.unqualifiedSessions, 1);

    final weekly = progressWeeklySummary(snapshot, weeks: 4);
    expect(weekly.weeks.map((w) => w.sessions), [0, 0, 1, 1]);
    expect(weekly.weeks.map((w) => w.workingSets), [0, 0, 2, 1]);
    expect(weekly.weeks[2].warmupSets, 1);
    expect(weekly.unqualifiedSessions, 1);

    final muscles = progressMuscleSummary(snapshot, weeks: 4);
    expect(muscles.weeklyCounts(WorkloadMuscle.chest), [0, 0, 2, 1]);
    expect(muscles.weeklyCounts(WorkloadMuscle.triceps), [0, 0, 2, 1]);
    expect(muscles.weeklyCounts(WorkloadMuscle.shoulders), [0, 0, 0, 0]);
    expect(
      muscles.weeklyCounts(
        WorkloadMuscle.shoulders,
        role: ProgressRoleFilter.any,
      ),
      [0, 0, 2, 1],
    );
    expect(muscles.periodCounts()![WorkloadMuscle.chest]!.count, 3);
    expect(muscles.counters!.eligibleSets, 3);
    expect(muscles.counters!.attributedSets, 3);

    // Current assessment of the same execution agrees here.
    final current = progressMuscleSummary(
      snapshot,
      weeks: 4,
      source: ProgressMuscleSource.current,
    );
    expect(current.periodCounts()![WorkloadMuscle.chest]!.count, 3);
  });

  test('without a current bundle, recorded counts stay and current is '
      'unattributed', () async {
    await seed();
    final snapshot = await ProgressSetsRepository.local(db).load(window);
    expect(
      progressMuscleSummary(
        snapshot,
        weeks: 4,
      ).periodCounts()![WorkloadMuscle.chest]!.count,
      3,
    );
    final current = progressMuscleSummary(
      snapshot,
      weeks: 4,
      source: ProgressMuscleSource.current,
    );
    expect(current.periodCounts()![WorkloadMuscle.chest]!.count, 0);
    expect(current.counters!.unattributedSets, 3);
  });

  test('the SQL window keeps its first Monday and its last day, and drops '
      'the day before and endExclusive', () async {
    expect(window.firstWeek, '2026-11-02');
    expect(window.endExclusive, '2026-11-30');
    await finish('before-first', '2026-11-01', [(id: 'b-1', warmup: false)]);
    await finish('first-monday', '2026-11-02', [(id: 'f-1', warmup: false)]);
    await finish('last-day', '2026-11-29', [(id: 'l-1', warmup: false)]);
    await finish('end-exclusive', '2026-11-30', [(id: 'e-1', warmup: false)]);
    final snapshot = await ProgressSetsRepository.local(db).load(window);
    expect(snapshot.rows.map((r) => r.setId), ['f-1', 'l-1']);
    expect(snapshot.rows.map((r) => r.day), ['2026-11-02', '2026-11-29']);
    final weekly = progressWeeklySummary(snapshot, weeks: 4);
    expect(weekly.weeks.map((w) => w.workingSets), [1, 0, 0, 1]);
  });

  test('the default read is 26 weeks; a widened read reaches 52 weeks '
      'back and ends in the same week', () async {
    final read = ProgressWindow.ending(DateTime(2026, 11, 23));
    final wide = read.widened(progressMaxWeeks);
    expect(read.firstWeek, '2026-06-01');
    expect(wide.firstWeek, '2025-12-01');
    await finish('year-first', '2025-12-01', [(id: 'y-1', warmup: false)]);
    await finish('before-year', '2025-11-30', [(id: 'y-0', warmup: false)]);
    await finish('half-year', '2026-06-01', [(id: 'h-1', warmup: false)]);
    final repo = ProgressSetsRepository.local(db);
    expect((await repo.load(read)).rows.map((r) => r.setId), ['h-1']);
    expect((await repo.load(wide)).rows.map((r) => r.setId), ['y-1', 'h-1']);
  });

  test('a non-token watch error emits unavailable and closes', () async {
    final failing = _FailingWatchDatabase(db);
    final emitted = await ProgressSetsRepository.local(
      failing,
    ).watch(window).toList().timeout(const Duration(seconds: 5));
    expect(emitted, hasLength(1));
    expect(emitted.single.availability, WorkloadAvailability.unavailable);
    expect(emitted.single.rows, isEmpty);
  });

  test('a fresh profile reads as ready and empty', () async {
    final snapshot = await ProgressSetsRepository.local(db).load(window);
    expect(snapshot.isReady, isTrue);
    expect(snapshot.rows, isEmpty);
    expect(snapshot.unqualifiedSessions, 0);
    expect(progressWeeklySummary(snapshot, weeks: 4).hasSessions, isFalse);
  });

  test(
    'watch re-emits after a new workout and can be listened to twice',
    () async {
      await finish('first', '2026-11-23', [(id: 'first-1', warmup: false)]);
      final stream = ProgressSetsRepository.local(
        db,
      ).watch(window, currentBundle: fixture.load());
      expect((await stream.first).rows, hasLength(1));
      final emissions = StreamIterator(stream);
      addTearDown(emissions.cancel);
      expect(await emissions.moveNext(), isTrue);
      expect(emissions.current.rows, hasLength(1));
      await finish('second', '2026-11-24', [(id: 'second-1', warmup: false)]);
      do {
        expect(
          await emissions.moveNext().timeout(const Duration(seconds: 5)),
          isTrue,
        );
      } while (emissions.current.rows.length == 1);
      expect(emissions.current.rows.map((r) => r.setId), [
        'first-1',
        'second-1',
      ]);
      expect(
        progressMuscleSummary(
          emissions.current,
          weeks: 4,
        ).periodCounts()![WorkloadMuscle.chest]!.count,
        2,
      );
    },
  );

  test(
    'a store token change makes the read unavailable, never empty',
    () async {
      await finish('first', '2026-11-23', [(id: 'first-1', warmup: false)]);
      final gate = Completer<void>();
      final slow = GatedReadDatabase(db, gate);
      final pending = ProgressSetsRepository.local(slow).load(window);
      slow.token = StoreToken(slow.token.profileId, slow.token.generation + 1);
      gate.complete();
      await expectLater(pending, throwsA(isA<StoreException>()));

      final stale = _TokenDatabase(db);
      final stream = ProgressSetsRepository.local(stale).watch(window);
      stale.token = StoreToken(
        stale.token.profileId,
        stale.token.generation + 1,
      );
      final emitted = await stream.toList();
      expect(emitted.single.availability, WorkloadAvailability.unavailable);
      expect(emitted.single.rows, isEmpty);
      expect(progressWeeklySummary(emitted.single, weeks: 4).isReady, isFalse);
    },
  );
}

/// Delegates reads and watches to a real store with a replaceable token.
class _TokenDatabase implements LocalDatabase {
  _TokenDatabase(this.delegate) : token = delegate.token;
  final LocalDatabase delegate;
  @override
  StoreToken token;
  @override
  String get profileId => token.profileId;
  @override
  Stream<List<Map<String, dynamic>>> watch(
    String sql, {
    List<Object?> parameters = const [],
  }) => delegate.watch(sql, parameters: parameters);
  @override
  Future<List<Map<String, dynamic>>> getAll(
    String sql, [
    List<Object?> parameters = const [],
  ]) => delegate.getAll(sql, parameters);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A real store whose watches fail with an ordinary (non-token) error.
class _FailingWatchDatabase extends _TokenDatabase {
  _FailingWatchDatabase(super.delegate);
  @override
  Stream<List<Map<String, dynamic>>> watch(
    String sql, {
    List<Object?> parameters = const [],
  }) => Stream.error(StateError('synthetic watch failure'));
}
