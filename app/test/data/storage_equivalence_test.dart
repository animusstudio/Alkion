import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:alkion/data/body_workload.dart';
import 'package:alkion/data/body_workload_projection.dart';
import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/day_template_repository.dart';
import 'package:alkion/data/exercise_repository.dart';
import 'package:alkion/data/finished_session_store.dart';
import 'package:alkion/data/history_numeric_evidence.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/data/planned_workload.dart';
import 'package:alkion/data/progress_exercise_history.dart';
import 'package:alkion/data/progress_repository.dart';
import 'package:alkion/data/progress_sets.dart';
import 'package:alkion/data/progress_weeks.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/data/stats_repository.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/domain/evidence.dart' show localBytes;
import 'package:alkion/domain/local_action.dart' show OperationDependency;
import 'package:alkion/export/alkion_exports.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/session/resume.dart';
import 'package:alkion/store/local_store.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/storage_schema8.dart';

// Storage footprint S2 and S3: the workouts of the frozen schema-8 fixture
// (test/fixtures/storage_schema8, set evidence version 1, written by the
// writers of fb1e5daa) read exactly as the same workouts written by this
// build (set evidence version 2 over selection pins), and a profile restored
// from the fixture keeps its version 1 bytes while new writes are version 2.
//
// Every read the app shows is described as plain data and compared whole.
// Only what differs by construction is left out: the times a write happened
// (`created_at`, `updated_at`, `finished_at`) and the stored encoding of set
// evidence itself (`catalog_set_bytes`), whose decoded evidence is compared.

final _plan = storageSchema8Plan();
final _bundle = storageSchema8Bundle();
final _steps = (_plan['steps'] as List).cast<Map<String, dynamic>>();
final _finishes = [
  for (final step in _steps)
    if (step['kind'] == 'finish') step,
];
String _sessionOf(int workout) =>
    _finishes[workout - 1]['session_id'] as String;

/// The PR workout: setup B's 13 kg, after the rename.
final _prSession = _sessionOf(3);
const _prSet = '5189b255';

/// A fifth workout, written by this build on top of the fixture, with a new
/// best in each setup.
final Map<String, dynamic> _extension = {
  'kind': 'finish',
  'session_id': '0d6e0b7c-5b0e-5c43-9d1e-7f0b6f3a5e05',
  'date': '2026-11-16',
  'day_template_id': _plan['day_template_id'],
  'split_label': 'Synthetic arms · Curl',
  'duration_min': 42,
  'finish_time_evidence': {
    'format': 'alkion-native-finish-time/1',
    'finished_at': '2026-11-16T18:30:00+01:00',
    'offset_minutes': 60,
    'timezone': 'CET',
    'elapsed_seconds': 2520,
  },
  'blocks': [
    {
      'setup': 'default',
      'block_id': '7c1d2e3f-4a5b-5c6d-8e7f-0a1b2c3d4e5f',
      'origin_slot_id': '3df699dd-d5c9-4eb0-a5bd-8f2f4559ce36',
      'origin_slot_revision': 1,
      'sets': [
        {
          'id': '1f2e3d4c-5b6a-5978-8a9b-0c1d2e3f4a5b',
          'warmup': false,
          'load': '21',
          'unit': 'kg',
          'reps': '8',
          'rir': 1,
        },
      ],
    },
    {
      'setup': 'setup_b',
      'block_id': '8d2e3f40-5b6c-5d7e-9f80-1b2c3d4e5f60',
      'origin_slot_id': 'a70dbfc4-2373-4560-a441-9cb2bcbde7cc',
      'origin_slot_revision': 1,
      'sets': [
        {
          'id': '2a3b4c5d-6e7f-5a8b-9c0d-1e2f3a4b5c6d',
          'warmup': false,
          'load': '14',
          'unit': 'kg',
          'reps': '8',
          'rir': 0,
        },
      ],
    },
  ],
};

void main() {
  late Directory root;
  late LocalStore v1, v2;
  late Map<String, Object?> v1Reads, v2Reads;
  late String rename;

  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('alkion-storage-equivalence-');
    v1 = await restoreStorageSchema8(root, 'full', as: 'v1');
    v2 = await restoreStorageSchema8(root, 'base', as: 'v2');
    rename = await storageSchema8RenameOperation(v1);
    await replayStorageSchema8(v2, _plan, renameOperationId: rename);
    v1Reads = await _reads(v1);
    v2Reads = await _reads(v2);
  });

  tearDownAll(() async {
    await v1.close();
    await v2.close();
    await root.delete(recursive: true);
  });

  group('S2: the same workouts read the same as set evidence v1 and v2', () {
    test('the fixture is version 1 throughout, the replay version 2', () async {
      expect(await _evidenceVersions(v1), {1});
      expect(await _evidenceVersions(v2), {2});
      final ids = [
        for (final row in await v1.getAll('SELECT id FROM sets ORDER BY id'))
          row['id'],
      ];
      expect(ids, hasLength(17));
      expect([
        for (final row in await v2.getAll('SELECT id FROM sets ORDER BY id'))
          row['id'],
      ], ids);
    });

    test('the compared reads hold the workouts', () {
      final reads = v2Reads;
      expect(reads['history'], hasLength(4));
      expect((reads['progress sets'] as Map)['rows'], hasLength(15));
      expect(
        (reads['progress series'] as Map).values,
        everyElement(isNotEmpty),
      );
      final resolutions = (reads['muscle resolution'] as Map)['true'] as Map;
      expect(resolutions, hasLength(3));
      // The stored version 2 pins resolve; the public stand-in bundle (see
      // storageSchema8Bundle) assesses a different measurement definition,
      // so each keeps its recorded profile as incompatible with it.
      expect(
        resolutions.values.map((r) => (r as Map)['recordedProfile']),
        everyElement(isNotNull),
      );
      expect(resolutions.values.map((r) => (r as Map)['reason']).toSet(), {
        'incompatible_current_execution',
      });
      final recorded = (reads['muscle resolution'] as Map)['false'] as Map;
      expect(
        recorded.values.map((r) => (r as Map)['profile']),
        everyElement(isNotNull),
      );
      // Planned workload assesses the current bundle, so against the stand-in
      // its sets stay counted but unmapped, each keeping its recorded pin.
      final planned = reads['planned workload'] as Map;
      expect(planned['availability'], 'ready');
      expect(
        (planned['profiles'] as List).map((r) => (r as Map)['recordedProfile']),
        allOf(isNotEmpty, everyElement(isNotNull)),
      );
      for (final step in _finishes) {
        final session = (reads['sessions'] as Map)[step['session_id']] as Map;
        expect(
          ((session['recorded workload'] as Map)['anatomy'] as List),
          isNotEmpty,
        );
        final resumed = (reads['resume'] as Map)[step['session_id']] as Map;
        expect(resumed['blocks'], hasLength(2));
      }
      expect(((reads['export'] as Map)['sessions'] as List), hasLength(4));
    });

    for (final read in [
      'history',
      'sessions',
      'export',
      'progress setups',
      'progress series',
      'progress sets',
      'progress weeks',
      'stats',
      'load history',
      'muscle resolution',
      'planned workload',
      'resume',
    ]) {
      test(read, () {
        expect(v1Reads[read], isNotNull);
        expect(v2Reads[read], v1Reads[read]);
      });
    }

    test('History counts every catalog working set, alike in v1 and v2', () {
      for (final (version, reads) in [('v1', v1Reads), ('v2', v2Reads)]) {
        expect(
          {
            for (final row in reads['history'] as List)
              (row as Map)['id']: row['volumeEvidence'],
          },
          {for (final step in _finishes) step['session_id']: _volumeOf(step)},
          reason: version,
        );
      }
    });

    test('the PR count per session holds across the setup rename', () {
      final counts = {
        for (final row in v2Reads['history'] as List)
          (row as Map)['id']: row['prCount'],
      };
      expect(counts, {
        for (final step in _finishes)
          step['session_id']: step['session_id'] == _prSession ? 1 : 0,
      });
      // The PR is setup B's best after its rename, measured against the
      // sets logged before it, which name the setup's earlier revision.
      final sessions = v2Reads['sessions'] as Map;
      final pr = [
        for (final set in (sessions[_prSession] as Map)['sets'] as List)
          if ((set as Map)['isPr'] == true) set,
      ];
      expect(pr, hasLength(1));
      expect(pr.single['id'], startsWith(_prSet));
      final revisions = {
        for (final step in _finishes)
          for (final set
              in (sessions[step['session_id']] as Map)['sets'] as List)
            if ((set as Map)['catalog']['selection']['contextLabel'] != null)
              (set['catalog']['selection']['contextRevision'] as int),
      };
      expect(revisions, {1, 2});
    });
  });

  group('S3: mixed profiles', () {
    test(
      'a restored v1 profile extended with v2 workouts reads both, and its v1 rows keep their bytes',
      () async {
        final mixed = await restoreStorageSchema8(root, 'full', as: 'mixed');
        final allV2 = await restoreStorageSchema8(root, 'base', as: 'all-v2');
        try {
          final before = await _storedBytes(mixed);
          await replayStorageSchema8(mixed, _plan, steps: [_extension]);
          await replayStorageSchema8(
            allV2,
            _plan,
            steps: [..._steps, _extension],
            renameOperationId: rename,
          );

          // The fixture's rows keep every byte.
          final after = await _storedBytes(mixed);
          for (final MapEntry(:key, :value) in before.entries) {
            expect(after[key], value, reason: key);
          }
          expect(await _evidenceVersions(mixed, _sessionOf(4)), {1});
          expect(await _evidenceVersions(mixed, _extension['session_id']), {2});

          // Both read as the same workouts written as version 2 only, and the
          // new workout's bests are PRs over the version 1 history.
          final reads = await _reads(mixed, extended: true);
          final expected = await _reads(allV2, extended: true);
          for (final key in expected.keys) {
            expect(reads[key], expected[key], reason: key);
          }
          final counts = {
            for (final row in reads['history'] as List)
              (row as Map)['id']: row['prCount'],
          };
          expect(counts[_extension['session_id']], 2);
          expect(counts[_prSession], 1);
        } finally {
          await mixed.close();
          await allV2.close();
        }
      },
    );

    test(
      'finishing a restored v1 workout again writes every set revision as v2, keeps the earlier bytes, and reads the same',
      () async {
        final db = await restoreStorageSchema8(root, 'full', as: 'refinish');
        try {
          final before = await _storedBytes(db);
          final readsBefore = await _reads(db);
          final sets = await db.getAll(
            'SELECT id FROM sets WHERE session_id=? ORDER BY id',
            [_prSession],
          );
          expect(sets, hasLength(5));

          await _refinish(db, _prSession);

          // Every set in the input has a new revision, version 2 in the
          // column and in the revision payload, unchanged sets included.
          for (final row in await db.getAll(
            'SELECT * FROM sets WHERE session_id=?',
            [_prSession],
          )) {
            expect(row['revision'], 2);
            expect(_document(row['catalog_set_bytes'])['version'], 2);
          }
          final revisions = await db.getAll(
            "SELECT record_id,revision,payload_bytes FROM record_revisions WHERE kind='workoutSet' AND record_id IN (${[for (final _ in sets) '?'].join(',')})",
            [for (final row in sets) row['id']],
          );
          expect(revisions, hasLength(10));
          for (final row in revisions) {
            final evidence = _document(
              row['payload_bytes'],
            )['catalog_set_bytes'];
            if (row['revision'] == 2) {
              expect(evidence, isA<Map>());
              expect((evidence as Map)['version'], 2);
            } else {
              // Written at schema 8: the evidence nested as a number array.
              expect(evidence, isA<List>());
            }
          }
          // Every earlier revision, and every other workout, keeps its bytes.
          final after = await _storedBytes(db);
          for (final MapEntry(:key, :value) in before.entries) {
            if (key.startsWith('sets/')) continue;
            expect(after[key], value, reason: key);
          }

          // This revision's derivations hold the hashed key only; the other
          // workouts keep theirs as written.
          expect(await _derivationKeys(db, _prSession, 2), {'hashed'});
          expect(await _derivationKeys(db, _prSession, 1), {'raw'});
          for (final workout in [1, 2, 4]) {
            expect(await _derivationKeys(db, _sessionOf(workout), 1), {'raw'});
          }

          expect(
            _withoutRevisions(await _reads(db)),
            _withoutRevisions(readsBefore),
          );
        } finally {
          await db.close();
        }
      },
    );

    test('finishing a restored v1 workout again without one set tombstones it '
        'with its own stored evidence, as an object, and reads as the v2 '
        'workouts do', () async {
      final db = await restoreStorageSchema8(root, 'full', as: 'drop');
      final allV2 = await restoreStorageSchema8(root, 'base', as: 'drop-v2');
      try {
        await replayStorageSchema8(allV2, _plan, renameOperationId: rename);
        final dropped =
            (await db.get(
                  'SELECT id FROM sets WHERE session_id=? AND is_warmup=0 '
                  'AND id NOT LIKE ? ORDER BY set_number LIMIT 1',
                  [_prSession, '$_prSet%'],
                ))['id']
                as String;
        final stored = (await db.get(
          'SELECT catalog_set_bytes FROM sets WHERE id=?',
          [dropped],
        ))['catalog_set_bytes'];
        expect(_document(stored)['version'], 1);

        await _refinish(db, _prSession, without: dropped);
        await _refinish(allV2, _prSession, without: dropped);

        // A tombstone records the deletion, not new evidence: it keeps the
        // set's own stored form, version 1 here, as a JSON object.
        final tombstone = await db.get(
          "SELECT revision,deleted,payload_bytes FROM record_revisions WHERE kind='workoutSet' AND record_id=? ORDER BY revision DESC LIMIT 1",
          [dropped],
        );
        expect(tombstone['revision'], 2);
        expect(tombstone['deleted'], 1);
        final evidence = _document(
          tombstone['payload_bytes'],
        )['catalog_set_bytes'];
        expect(evidence, isA<Map>());
        expect(evidence, _document(stored));
        expect(
          base64Encode(localBytes(evidence)),
          base64Encode((stored as List).cast<int>()),
        );
        // The row keeps its bytes; only its tombstone changes.
        final row = await db.get(
          'SELECT deleted,catalog_set_bytes FROM sets WHERE id=?',
          [dropped],
        );
        expect(row['deleted'], 1);
        expect(row['catalog_set_bytes'], stored);

        final reads = _withoutRevisions(await _reads(db));
        expect(reads, _withoutRevisions(await _reads(allV2)));
        final sets =
            ((((reads as Map)['sessions'] as Map)[_prSession] as Map)['sets']
                    as List)
                .map((set) => (set as Map)['id']);
        expect(sets, hasLength(4));
        expect(sets, isNot(contains(dropped)));
        expect(
          {
            for (final row in reads['history'] as List)
              (row as Map)['id']: row['prCount'],
          }[_prSession],
          1,
        );
      } finally {
        await db.close();
        await allV2.close();
      }
    });

    test(
      'a History edit makes a mixed session: the edited set is v2 beside v1 sets, and every read and PR count stays',
      () async {
        final db = await restoreStorageSchema8(root, 'full', as: 'edit');
        try {
          final readsBefore = await _reads(db);
          final before = await _storedBytes(db);
          // The PR workout's PR set: the PR is counted inside the mixed
          // session it now makes.
          final workout = _prSession;
          final history = SessionRepository.local(db);
          final session = (await history.sessionById(workout))!;
          final target = (await history.setsForSession(
            workout,
          )).firstWhere((set) => set.id.startsWith(_prSet));
          expect(target.isPr, isTrue);
          await history.commitPrepared(
            history.prepareCatalogSetEdit(
              sessionId: workout,
              workoutRevision: session.localRevision!,
              setId: target.id,
              setRevision: target.localRevision!,
              evidence: target.catalog!,
              dependencies: await CatalogExecutionRepository.local(
                db,
              ).dependenciesForSelection(target.catalog!.selection),
            ),
          );

          final versions = {
            for (final row in await db.getAll(
              'SELECT id,catalog_set_bytes FROM sets WHERE session_id=?',
              [workout],
            ))
              row['id']: _document(row['catalog_set_bytes'])['version'],
          };
          expect(versions.values.where((v) => v == 2), hasLength(1));
          expect(versions[target.id], 2);
          expect(versions.values.where((v) => v == 1), hasLength(4));
          final after = await _storedBytes(db);
          for (final MapEntry(:key, :value) in before.entries) {
            if (key == 'sets/${target.id}') continue;
            expect(after[key], value, reason: key);
          }
          expect(await _derivationKeys(db, workout, 2), {'hashed'});
          final reads = await _reads(db);
          expect(_withoutRevisions(reads), _withoutRevisions(readsBefore));
          // The v2 set is still the session's one PR, over the v1 sets.
          expect(
            [
              for (final set in await history.setsForSession(workout))
                if (set.isPr) set.id,
            ],
            [target.id],
          );
          expect(
            {
              for (final row in reads['history'] as List)
                (row as Map)['id']: row['prCount'],
            }[workout],
            1,
          );
        } finally {
          await db.close();
        }
      },
    );
  });
}

/// History's volume evidence of fixture workout [step], from its typed
/// values: every working set is known and adds its exact load (in kg) × reps.
List<Object?> _volumeOf(Map<String, dynamic> step) {
  var total = 0;
  var sum = HistoryDecimal.zero;
  for (final block in (step['blocks'] as List).cast<Map>()) {
    for (final set in (block['sets'] as List).cast<Map>()) {
      if (set['warmup'] == true) continue;
      total++;
      final load = CatalogMetricEvidence.fromInput(
        set['load'] as String,
        metric: 'reported_load',
        unit: set['unit'] as String,
      ).loadKg!;
      sum += HistoryDecimal.of(load).times(int.parse(set['reps'] as String));
    }
  }
  return [total, total, '${sum.coefficient}e-${sum.scale}'];
}

// ── Reads ────────────────────────────────────────────────────────────────────

/// Everything the app reads from the fixture's workouts, as plain data.
Future<Map<String, Object?>> _reads(
  LocalStore db, {
  bool extended = false,
}) async {
  final sessions = SessionRepository.local(db);
  final stats = StatsRepository.local(db);
  final executions = CatalogExecutionRepository.local(db);
  final exercises = await ExerciseRepository.local(db).all();
  final exercisesById = {for (final e in exercises) e.id: e};
  final current = await storageSchema8Selections(db, _plan);
  final history = await sessions.watchSessionStats().first;
  final sessionReads = <String, Object?>{};
  final recorded = <String, CatalogSelectionEvidence>{};
  for (final row in history) {
    final summary = await sessions.sessionById(row.id);
    final sets = await sessions.setsForSession(row.id);
    for (final set in sets) {
      final selection = set.catalog?.selection;
      if (selection != null) recorded[selection.digest] = selection;
    }
    final views = await resolveSavedWorkloads(
      database: db,
      sets: sets,
      exercisesById: exercisesById,
      currentBundle: _bundle,
    );
    sessionReads[row.id] = {
      'summary': _summaryRow(summary!),
      'sets': [for (final set in sets) _set(set)],
      'blocks': [for (final b in sessions.groupIntoBlocks(sets)) _block(b)],
      'recorded workload': _workload(views.recorded),
      'current workload': _workload(views.current),
    };
  }

  final resume = <String, Object?>{};
  for (final row in history) {
    final draft = await restoreFinishedDraft(
      FinishedSession(
        sessionId: row.id,
        sessionDate: row.date,
        finishedAt: DateTime(2026, 11, 20, 18),
        elapsedSeconds: 1800,
        draft: SessionDraft(
          templateId: null,
          name: 'Synthetic arms',
          focus: '',
          startedAt: DateTime(2026, 11, 20, 17, 30),
          blocks: const [],
        ),
      ),
      await sessions.setsForSession(row.id),
      durationMin: row.durationMin,
      exerciseRepo: ExerciseRepository.local(db),
      sessionRepo: sessions,
      now: DateTime(2026, 11, 20, 18, 5),
    );
    resume[row.id] = draft.toJson();
  }

  final window = ProgressWindow.ending(DateTime(2026, 11, 20), weeks: 6);
  final snapshot = await ProgressSetsRepository.local(
    db,
  ).load(window, currentBundle: _bundle);
  final weekStarts = [DateTime(2026, 11, 2), DateTime(2026, 11, 9)];
  if (extended) weekStarts.add(DateTime(2026, 11, 16));
  final day = await DayTemplateRepository.local(
    db,
  ).byId(_plan['day_template_id'] as String);
  final plan = await PlanWorkloadInputs.load(db, [day!], _bundle);

  return _plain({
        'history': [for (final row in history) _historyRow(row)],
        'sessions': sessionReads,
        'export': await db.readTransaction(
          (tx) => buildHistoryExport(
            tx,
            from: '2026-01-01',
            to: '2026-12-31',
            exportedAt: '2026-11-20T18:00:00Z',
          ),
        ),
        'progress setups': [
          for (final setup in await ProgressExerciseHistory.local(
            db,
          ).watchSetups().first)
            {
              'selection': setup.selection.toJson(),
              'workoutCount': setup.workoutCount,
              'lastDate': setup.lastDate,
            },
        ],
        'progress series': {
          for (final MapEntry(:key, :value) in current.entries)
            key: [
              for (final point in await ProgressRepository.local(
                db,
              ).watchCatalogSeriesFor(value).first)
                _point(point),
            ],
        },
        'progress sets': _snapshot(snapshot),
        'progress weeks': _weeks(progressWeeklySummary(snapshot, weeks: 6)),
        'stats': {
          'dateCoverage': _record(await stats.watchDateCoverage().first),
          'trainingSummary': _record(await stats.watchTrainingSummary().first),
          'lastTrainedExercise': await stats.lastTrainedExerciseId(),
          'recentPrs': [
            for (final pr in await stats.watchRecentPrs(limit: 10).first)
              [pr.exerciseId, pr.weight, pr.reps, pr.date],
          ],
          for (final week in weekStarts)
            week.toIso8601String(): {
              'sets': await stats.watchSetsThisWeek(weekStart: week).first,
              'setsLastWeek': await stats
                  .watchSetsLastWeek(weekStart: week)
                  .first,
              'prs': await stats.watchPrsThisWeek(weekStart: week).first,
              'volume': _weeklyVolume(
                await stats.watchWeeklyVolumeByMuscle(weekStart: week).first,
              ),
            },
        },
        'load history': {
          for (final MapEntry(:key, :value) in current.entries)
            key: {
              'all': _reference(
                await sessions.catalogLoadReference(
                  value,
                  includeLastSets: true,
                ),
              ),
              for (final step in _finishes)
                'without ${step['session_id']}': _reference(
                  await sessions.catalogLoadReference(
                    value,
                    excludeSessionId: step['session_id'] as String,
                    includeLastSets: true,
                  ),
                ),
            },
        },
        'muscle resolution': {
          for (final currentAssessment in [false, true])
            '$currentAssessment': {
              for (final MapEntry(:key, :value)
                  in (await executions.resolveMuscles(
                    [...recorded.values, ...current.values],
                    currentBundle: _bundle,
                    currentAssessment: currentAssessment,
                  )).entries)
                key: _resolution(value),
            },
        },
        'planned workload': _workload(plan.dayWorkload(day)),
        'resume': resume,
      })
      as Map<String, Object?>;
}

Map<String, Object?> _historyRow(HistorySessionRow row) => {
  'id': row.id,
  'date': row.date,
  'localRevision': row.localRevision,
  'orderUncertain': row.orderUncertain,
  'splitLabel': row.splitLabel,
  'durationMin': row.durationMin,
  'durationEvidence': row.durationEvidence?.toJson(),
  'rawFields': row.rawFields,
  'exerciseCount': row.exerciseCount,
  'prCount': row.prCount,
  'tonnageKg': row.tonnageKg,
  'coverage': switch (row.coverage) {
    null => null,
    final c => [c.total, c.known, c.knownSubtotal],
  },
  'volumeEvidence': switch (row.volumeEvidence) {
    null => null,
    final v => [
      v.total,
      v.known,
      '${v.knownSum.coefficient}e-${v.knownSum.scale}',
    ],
  },
  'dateEvidence': row.dateEvidence?.toJson(),
};

Map<String, Object?> _summaryRow(SessionSummaryRow row) => {
  'id': row.id,
  'localRevision': row.localRevision,
  'date': row.date,
  'splitLabel': row.splitLabel,
  'dayTemplateId': row.dayTemplateId,
  'durationMin': row.durationMin,
  'durationEvidence': row.durationEvidence?.toJson(),
  'rawFields': row.rawFields,
  'dateEvidence': row.dateEvidence?.toJson(),
};

Map<String, Object?> _set(LoggedSet set) => {
  'id': set.id,
  'exerciseId': set.exerciseId,
  'setNumber': set.setNumber,
  'weightKg': set.weightKg,
  'reps': set.reps,
  'rir': set.rir,
  'isWarmup': set.isWarmup,
  'isTopSet': set.isTopSet,
  'isPr': set.isPr,
  'weightEvidence': switch (set.weightEvidence) {
    null => null,
    final w => [w.state.name, w.raw],
  },
  'repsEvidence': set.repsEvidence?.toJson(),
  'setNumberEvidence': set.setNumberEvidence?.toJson(),
  'historyLoadKg': switch (set.historyLoadKg) {
    null => null,
    final d => '${d.coefficient}e-${d.scale}',
  },
  'rawFields': set.rawFields,
  'localRevision': set.localRevision,
  'workoutRevision': set.workoutRevision,
  'catalog': set.catalog?.toJson(),
  'blockId': set.blockId,
  'originSlotId': set.originSlotId,
  'originSlotRevision': set.originSlotRevision,
};

Map<String, Object?> _block(ExerciseBlockData block) => {
  'exerciseId': block.exerciseId,
  'sets': [for (final set in block.sets) set.id],
  'topWeight': block.topWeight,
  'topReps': block.topReps,
  'isPr': block.isPr,
};

Map<String, Object?> _point(ProgressPoint point) => {
  'date': point.date,
  'topWeightKg': point.topWeightKg,
  'topReps': point.topReps,
  'isPr': point.isPr,
  'volumeKg': point.volumeKg,
  'coverage': switch (point.coverage) {
    null => null,
    final c => [c.total, c.known, c.knownSubtotal],
  },
  'topAvailable': point.topAvailable,
  'dateEvidence': point.dateEvidence?.toJson(),
};

Map<String, Object?> _snapshot(ProgressSetsSnapshot snapshot) => {
  'availability': snapshot.availability.name,
  'window': [snapshot.window.firstWeek, snapshot.window.weekCount],
  'rows': [
    for (final row in snapshot.rows)
      {
        'day': row.day,
        'weekStart': row.weekStart,
        'sessionId': row.sessionId,
        'setId': row.setId,
        'exerciseId': row.exerciseId,
        'selection': row.selection.toJson(),
        'muscleKey': row.muscleKey,
      },
  ],
  'excluded': [
    for (final row in snapshot.excluded)
      [row.day, row.weekStart, row.sessionId, row.setId, row.reason.name],
  ],
  'unqualifiedSessions': snapshot.unqualifiedSessions,
};

Map<String, Object?> _weeks(ProgressWeeklySummary summary) => {
  'availability': summary.availability.name,
  'unqualifiedSessions': summary.unqualifiedSessions,
  'weeks': [
    for (final week in summary.weeks)
      [
        week.weekStart,
        week.sessions,
        week.workingSets,
        week.warmupSets,
        week.unknownKindSets,
        week.unreadableSets,
      ],
  ],
};

Map<String, Object?> _weeklyVolume(WeeklyMuscleVolume volume) => {
  'groups': [
    for (final group in volume.groups) [group.muscle, group.sets],
  ],
  'unknownSets': volume.unknownSets,
  'unlabeled': [
    for (final row in volume.unlabeled)
      [row.exerciseId, row.variantId, row.sets],
  ],
};

Map<String, Object?> _reference(CatalogLoadReference reference) => {
  'last': switch (reference.last) {
    null => null,
    final last => [last.weightKg, last.reps, last.date],
  },
  'bestKg': reference.bestKg,
  'lastMetrics': _metrics(reference.lastMetrics),
  'bestMetrics': _metrics(reference.bestMetrics),
  'lastSets': [
    for (final set in reference.lastSets)
      {'isWarmup': set.isWarmup, 'metrics': _metrics(set.metrics)},
  ],
};

Map<String, Object?>? _metrics(Map<String, CatalogMetricEvidence>? metrics) =>
    metrics?.map((key, value) => MapEntry(key, value.toJson()));

Map<String, Object?> _resolution(CatalogMuscleResolution resolution) => {
  'profile': resolution.profile?.toJson(),
  'recordedProfile': resolution.recordedProfile?.toJson(),
  'reason': resolution.reason,
  'currentAssessment': resolution.currentAssessment,
};

Map<String, Object?> _workload(WorkoutWorkload workload) => {
  'mode': workload.mode.name,
  'availability': workload.availability.name,
  'muscles': {
    for (final MapEntry(:key, :value) in workload.muscles.entries)
      key.name: [value.count, value.score],
  },
  'coverage': switch (workload.coverage) {
    null => null,
    final c => [
      c.status.name,
      c.mappedSets,
      c.unmappedSets,
      c.unknownKindSets,
      c.warmupSets,
      c.pendingSets,
      c.deletedSets,
      c.eligibleSets,
      c.catalogSets,
      c.partialProfileSets,
      c.unknownProfileSets,
      c.unmappedAnatomySets,
      c.sideUnspecifiedSets,
    ],
  },
  'anatomy': [
    for (final a in workload.anatomy)
      {
        'id': a.id,
        'names': a.names,
        'kind': a.kind.name,
        'role': a.role?.name,
        'count': a.count,
        'mappedRegions': [for (final r in a.mappedRegions) r.name]..sort(),
        'unmappedReason': a.unmappedReason,
      },
  ],
  'profiles': [for (final p in workload.profiles) _resolution(p)],
};

Map<String, Object?> _record(Object? record) => switch (record) {
  (known: final int known, total: final int total) => {
    'known': known,
    'total': total,
  },
  (firstSessionDate: final String? first, dayCount: final int days) => {
    'firstSessionDate': first,
    'dayCount': days,
  },
  _ => throw ArgumentError.value(record),
};

/// The times of a write, and the stored encoding of set evidence, differ by
/// construction; everything else must match.
const _writeOnly = {'created_at', 'updated_at', 'finished_at'};

/// [value] as plain JSON data: bytes as base64, maps without [_writeOnly]
/// keys or `catalog_set_bytes` (whose decoded evidence is compared instead).
Object? _plain(Object? value) => switch (value) {
  Uint8List() => 'bytes:${base64Encode(value)}',
  Map() => {
    for (final MapEntry(:key, :value) in value.entries)
      if (!_writeOnly.contains(key) && key != 'catalog_set_bytes')
        '$key': _plain(value),
  },
  Iterable() => [for (final item in value) _plain(item)],
  _ => value,
};

/// [reads] without the revision numbers a new revision changes.
Object? _withoutRevisions(Object? reads) => switch (reads) {
  Map() => {
    for (final MapEntry(:key, :value) in reads.entries)
      if (!const {
        'revision',
        'localRevision',
        'workoutRevision',
        'workout_revision',
        'setBases',
      }.contains(key))
        key: _withoutRevisions(value),
  },
  List() => [for (final item in reads) _withoutRevisions(item)],
  _ => reads,
};

// ── Stored bytes ─────────────────────────────────────────────────────────────

Map<String, dynamic> _document(Object? bytes) =>
    jsonDecode(utf8.decode((bytes as List).cast<int>()))
        as Map<String, dynamic>;

/// The set evidence versions stored in `sets` (of [sessionId], or all).
Future<Set<Object?>> _evidenceVersions(
  LocalStore db, [
  Object? sessionId,
]) async => {
  for (final row in await db.getAll(
    'SELECT catalog_set_bytes FROM sets WHERE catalog_set_bytes IS NOT NULL ${sessionId == null ? '' : 'AND session_id=?'}',
    [?sessionId],
  ))
    _document(row['catalog_set_bytes'])['version'],
};

/// Every stored set evidence, revision payload, operation input and
/// derivation, by a stable key.
Future<Map<String, String>> _storedBytes(LocalStore db) async => {
  for (final row in await db.getAll('SELECT id,catalog_set_bytes FROM sets'))
    'sets/${row['id']}': base64Encode(
      (row['catalog_set_bytes'] as List).cast<int>(),
    ),
  for (final row in await db.getAll(
    'SELECT kind,record_id,revision,payload_bytes FROM record_revisions',
  ))
    'revisions/${row['kind']}/${row['record_id']}/${row['revision']}':
        base64Encode((row['payload_bytes'] as List).cast<int>()),
  for (final row in await db.getAll(
    'SELECT operation_id,input_bytes FROM operations',
  ))
    'operations/${row['operation_id']}': base64Encode(
      (row['input_bytes'] as List).cast<int>(),
    ),
  for (final row in await db.getAll(
    'SELECT result_id,result_bytes,coverage_bytes FROM derived_results',
  ))
    'derived/${row['result_id']}':
        '${base64Encode((row['result_bytes'] as List).cast<int>())}/'
        '${base64Encode((row['coverage_bytes'] as List).cast<int>())}',
  for (final row in await db.getAll(
    'SELECT namespace,pin_id,raw_bytes FROM catalog_pins',
  ))
    'pins/${row['namespace']}/${row['pin_id']}': base64Encode(
      (row['raw_bytes'] as List).cast<int>(),
    ),
};

/// The forms of `compatibilityKey` in the exact-context derivations of one
/// revision of a workout: `raw` (the key) or `hashed` (its digest, D7).
Future<Set<String>> _derivationKeys(
  LocalStore db,
  String sessionId,
  int revision,
) async {
  final rows = await db.getAll(
    "SELECT coverage_bytes FROM derived_results WHERE view='exact-context' AND result_id LIKE ?",
    ['catalog-workout:$sessionId:$revision:set:%'],
  );
  expect(rows, isNotEmpty);
  return {
    for (final row in rows)
      RegExp(r'^[0-9a-f]{64}$').hasMatch(
            _document(row['coverage_bytes'])['compatibilityKey'] as String,
          )
          ? 'hashed'
          : 'raw',
  };
}

// ── Writes ───────────────────────────────────────────────────────────────────

/// Resumes [sessionId] and finishes it again, every set unchanged, as the
/// app's resume and finish do: the writer revises every set in the input.
Future<void> _refinish(
  LocalStore db,
  String sessionId, {
  String? without,
}) async {
  final sessions = SessionRepository.local(db);
  final executions = CatalogExecutionRepository.local(db);
  final session = (await sessions.sessionById(sessionId))!;
  final rows = [
    for (final row in await sessions.setsForSession(sessionId))
      if (row.id != without) row,
  ];
  final draftState = await db.readTransaction(
    (tx) => tx.localState(LocalStateKind.draft, WorkoutRepository.activeKey),
  );
  final draftRevision = await commitWorkflowState(
    db,
    PreparedWorkflowState(
      db,
      {'draftId': sessionId},
      {'draftId': sessionId, 'restStart': null, 'restTotal': 0},
      draftState?['revision'] as int? ?? 0,
    ),
  );
  final dependencies = <String, OperationDependency>{};
  for (final row in rows) {
    for (final d in await executions.dependenciesForSelection(
      row.catalog!.selection,
    )) {
      dependencies[d.operationId] = d;
    }
  }
  final writer = WorkoutRepository.local(db);
  await writer.commitPrepared(
    writer.prepareFinish(
      write: SessionWrite(
        id: sessionId,
        dateIso: session.date,
        dayTemplateId: session.dayTemplateId,
        splitLabel: session.splitLabel,
        durationMin: session.durationMin!,
        sets: [
          for (final (index, row) in rows.indexed)
            SetWrite(
              id: row.id,
              exerciseId: row.exerciseId,
              setNumber: index + 1,
              weightKg: null,
              reps: 0,
              rir: row.rir,
              isWarmup: row.isWarmup,
              catalog: row.catalog,
              blockId: row.blockId,
              originSlotId: row.originSlotId,
              originSlotRevision: row.originSlotRevision,
            ),
        ],
      ),
      baseRevision: session.localRevision!,
      setBases: await sessions.allSetBases(sessionId),
      recovery: const {'synthetic_fixture': 'storage-schema8'},
      draftRevision: draftRevision,
      draftId: sessionId,
      dependencies: dependencies.values.toList(),
    ),
  );
}
