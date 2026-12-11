import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/data/body_workload.dart';
import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/progress_sets.dart';
import 'package:alkion/data/progress_weeks.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/domain/evidence.dart';
import 'package:flutter_test/flutter_test.dart';

import '../catalog/muscle_fixture.dart';
import 'catalog_body_workload_test.dart' show configure;

/// Synthetic profile: a primary relationship drawn on two regions and a
/// secondary one on a third. Independent of any exercise corpus.
CatalogMuscleProfile _pressProfile() {
  final f = SyntheticMuscleCatalog();
  configure(f, const [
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
  return f.load().muscleProfileFor(SyntheticMuscleCatalog.variantId)!;
}

CatalogSelectionEvidence selection(String context) => CatalogSelectionEvidence(
  exerciseId: 'synthetic-exercise',
  contextId: context,
  contextRevision: 1,
  profile: CatalogMeasurementProfileEvidence.forKey('load_reps'),
  displayLabel: 'Synthetic press',
);

ProgressSetRow row(
  String id,
  String day, {
  String session = 's1',
  String context = 'press-context',
}) => ProgressSetRow(
  day: day,
  sessionId: session,
  setId: id,
  exerciseId: 'synthetic-exercise',
  selection: selection(context),
);

Map<String, dynamic> raw(
  String id,
  String date, {
  Object? warmup = 0,
  Object? bytes,
  bool catalog = true,
}) => {
  'id': id,
  'session_id': 'session-$date',
  'exercise_id': 'synthetic-exercise',
  'is_warmup': warmup,
  'date': date,
  'catalog_set_bytes': catalog
      ? bytes ??
            localBytes(
              CatalogSetEvidence(
                selection: selection('press-context'),
                metrics: const {},
              ).toJson(),
            )
      : null,
};

void main() {
  // Monday 2026-11-23; the window's newest week is 2026-11-23..29.
  final today = DateTime(2026, 11, 23);

  group('weeks', () {
    test('Sunday closes a week and Monday opens the next', () {
      expect(progressWeekStart('2026-11-22'), '2026-11-16');
      expect(progressWeekStart('2026-11-23'), '2026-11-23');
      expect(progressWeekStart('2026-11-29'), '2026-11-23');
      // Across a DST change (Europe: 2026-10-25) the arithmetic stays calendar.
      expect(progressWeekStart('2026-10-26'), '2026-10-26');
      expect(progressWeekStart('2026-10-25'), '2026-10-19');
      expect(() => progressWeekStart('2026-02-31'), throwsFormatException);
    });

    test('a window ends with the week containing today', () {
      final fromSunday = ProgressWindow.ending(
        DateTime(2026, 11, 29),
        weeks: 4,
      );
      final fromMonday = ProgressWindow.ending(today, weeks: 4);
      expect(fromSunday, fromMonday);
      expect(fromMonday.firstWeek, '2026-11-02');
      expect(fromMonday.lastWeek, '2026-11-23');
      expect(fromMonday.endExclusive, '2026-11-30');
      expect(fromMonday.weekStarts, [
        '2026-11-02',
        '2026-11-09',
        '2026-11-16',
        '2026-11-23',
      ]);
      expect(fromMonday.lastWeeks(2), ['2026-11-16', '2026-11-23']);
      expect(() => fromMonday.lastWeeks(5), throwsRangeError);
      expect(fromMonday.contains('2026-11-29'), isTrue);
      expect(fromMonday.contains('2026-11-30'), isFalse);
      expect(fromMonday.contains('2026-11-01'), isFalse);
    });
  });

  group('parse', () {
    test('warm-ups, unknown kinds and unreadable evidence are excluded and '
        'counted; non-catalog and unqualified rows are never rows', () {
      final parsed = parseProgressSetRows([
        raw('work', '2026-11-23'),
        raw('warm', '2026-11-23', warmup: 1),
        raw('kind', '2026-11-23', warmup: null),
        raw('bad', '2026-11-23', bytes: [1, 2, 3]),
        raw('legacy', '2026-11-23', catalog: false),
        raw('rollover', '2026-02-31'),
      ]);
      expect(parsed.rows.map((r) => r.setId), ['work']);
      final work = parsed.rows.single;
      expect(work.day, '2026-11-23');
      expect(work.weekStart, '2026-11-23');
      expect(work.sessionId, 'session-2026-11-23');
      expect(work.exerciseId, 'synthetic-exercise');
      expect(work.contextId, 'press-context');
      expect(work.measurementProfile, 'load_reps');
      expect(work.setupKey, selection('press-context').compatibilityKey);
      expect(work.muscleKey, selection('press-context').muscleResolutionKey);
      expect(
        {for (final e in parsed.excluded) e.setId: e.reason},
        {
          'warm': ProgressExclusion.warmup,
          'kind': ProgressExclusion.unknownKind,
          'bad': ProgressExclusion.unreadableEvidence,
        },
      );
    });

    test('unqualified session dates are confirmed by the Dart rule', () {
      expect(
        countUnqualifiedSessions([
          '2026-02-31',
          '0000-01-01',
          'not-a-day',
          null,
          20261101,
          '2026-11-01',
        ]),
        5,
      );
    });
  });

  group('weekly summary', () {
    test('every requested week is present; empty weeks are zero sessions', () {
      final snapshot = ProgressSetsSnapshot.ready(
        window: ProgressWindow.ending(today, weeks: 26),
        rows: [
          row('a', '2026-11-22', session: 'sun'),
          row('b', '2026-11-22', session: 'sun'),
          row('c', '2026-11-23', session: 'mon'),
          row('old', '2026-06-01', session: 'old'),
        ],
        excluded: [
          ProgressExcludedSet(
            day: '2026-11-24',
            sessionId: 'warm-only',
            setId: 'w',
            reason: ProgressExclusion.warmup,
          ),
        ],
        unqualifiedSessions: 2,
      );
      final summary = progressWeeklySummary(snapshot, weeks: 4);
      expect(summary.isReady, isTrue);
      expect(summary.unqualifiedSessions, 2);
      expect(summary.weeks.map((w) => w.weekStart), [
        '2026-11-02',
        '2026-11-09',
        '2026-11-16',
        '2026-11-23',
      ]);
      expect(summary.weeks.map((w) => w.sessions), [0, 0, 1, 2]);
      expect(summary.weeks.map((w) => w.workingSets), [0, 0, 2, 1]);
      expect(summary.weeks.last.warmupSets, 1);
      expect(summary.weeks.first.hasSessions, isFalse);
      expect(progressWeeklySummary(snapshot).weeks, hasLength(12));
      expect(progressWeeklySummary(snapshot, weeks: 26).weeks, hasLength(26));
      expect(
        progressWeeklySummary(
          snapshot,
          weeks: 26,
        ).weeks.firstWhere((w) => w.weekStart == '2026-06-01').workingSets,
        1,
      );
    });

    test('loading and unavailable are not zero', () {
      final window = ProgressWindow.ending(today);
      for (final snapshot in [
        ProgressSetsSnapshot.loading(window),
        ProgressSetsSnapshot.unavailable(window),
      ]) {
        final weekly = progressWeeklySummary(snapshot);
        expect(weekly.isReady, isFalse);
        expect(weekly.availability, snapshot.availability);
        expect(weekly.weeks, isEmpty);
        final muscles = progressMuscleSummary(snapshot);
        expect(muscles.isReady, isFalse);
        expect(muscles.period.availability, snapshot.availability);
        expect(muscles.periodCounts(), isNull);
        expect(muscles.counters, isNull);
        expect(muscles.weeklyCounts(WorkloadMuscle.chest), isEmpty);
      }
    });

    test('a fresh profile is ready with explicit empty weeks', () {
      final summary = progressWeeklySummary(
        ProgressSetsSnapshot.ready(
          window: ProgressWindow.ending(today),
          rows: const [],
        ),
      );
      expect(summary.isReady, isTrue);
      expect(summary.hasSessions, isFalse);
      expect(summary.weeks, hasLength(12));
    });
  });

  group('muscles', () {
    final profile = _pressProfile();
    final key = selection('press-context').muscleResolutionKey;
    final unknownKey = selection('unknown-context').muscleResolutionKey;
    final resolutions = {
      key: CatalogMuscleResolution(profile: profile),
      unknownKey: const CatalogMuscleResolution(reason: 'missing_pin'),
    };

    ProgressSetsSnapshot snapshot(List<ProgressSetRow> rows) =>
        ProgressSetsSnapshot.ready(
          window: ProgressWindow.ending(today, weeks: 26),
          rows: rows,
          current: const {},
          recorded: resolutions,
        );

    test('one set touching two regions counts in both; roles filter', () {
      final summary = progressMuscleSummary(
        snapshot([
          row('a', '2026-11-22'),
          row('b', '2026-11-23'),
          row('c', '2026-11-24'),
        ]),
        weeks: 4,
      );
      expect(summary.weeklyCounts(WorkloadMuscle.chest), [0, 0, 1, 2]);
      expect(summary.weeklyCounts(WorkloadMuscle.triceps), [0, 0, 1, 2]);
      // Secondary only counts with the "any role" toggle.
      expect(summary.weeklyCounts(WorkloadMuscle.shoulders), [0, 0, 0, 0]);
      expect(
        summary.weeklyCounts(
          WorkloadMuscle.shoulders,
          role: ProgressRoleFilter.any,
        ),
        [0, 0, 1, 2],
      );
      final primary = summary.periodCounts()!;
      expect(primary[WorkloadMuscle.chest]!.count, 3);
      expect(primary[WorkloadMuscle.triceps]!.count, 3);
      expect(primary[WorkloadMuscle.shoulders]!.count, 0);
      final any = summary.periodCounts(role: ProgressRoleFilter.any)!;
      expect(any[WorkloadMuscle.shoulders]!.count, 3);
      expect(any[WorkloadMuscle.chest]!.count, 3);
      // Shared sets are counted per region; three sets, not six.
      expect(summary.counters!.eligibleSets, 3);
      expect(summary.counters!.attributedSets, 3);
      expect(summary.counters!.hasAttributedSets, isTrue);
    });

    test('the period counts each set once; weeks outside it are left out', () {
      final summary = progressMuscleSummary(
        snapshot([row('a', '2026-11-23'), row('old', '2026-06-01')]),
        weeks: 4,
      );
      expect(summary.periodCounts()![WorkloadMuscle.chest]!.count, 1);
      expect(summary.counters!.eligibleSets, 1);
      final wide = progressMuscleSummary(
        snapshot([row('a', '2026-11-23'), row('old', '2026-06-01')]),
        weeks: 26,
      );
      expect(wide.weeks, hasLength(26));
      expect(wide.periodCounts()![WorkloadMuscle.chest]!.count, 2);
    });

    test('unknown profiles are unattributed and counted, never zeroed', () {
      final summary = progressMuscleSummary(
        snapshot([
          row('known', '2026-11-23'),
          row('unknown', '2026-11-23', context: 'unknown-context'),
        ]),
        weeks: 4,
      );
      final counters = summary.counters!;
      expect(counters.eligibleSets, 2);
      expect(counters.attributedSets, 1);
      expect(counters.unattributedSets, 1);
      expect(counters.unknownProfileSets, 1);
      expect(counters.coveragePartial, isTrue);
      expect(summary.weeks.last.counters.unknownProfileSets, 1);
      expect(summary.periodCounts()![WorkloadMuscle.chest]!.count, 1);
    });

    test('a period without attributed sets says so', () {
      final summary = progressMuscleSummary(
        snapshot([row('unknown', '2026-11-23', context: 'unknown-context')]),
        weeks: 4,
      );
      expect(summary.counters!.hasAttributedSets, isFalse);
      expect(summary.counters!.status, WorkloadCoverageStatus.unmapped);
      final empty = progressMuscleSummary(snapshot(const []), weeks: 4);
      expect(empty.counters!.status, WorkloadCoverageStatus.empty);
      expect(empty.counters!.hasAttributedSets, isFalse);
    });

    test('source picks recorded or current resolutions', () {
      final data = snapshot([row('a', '2026-11-23')]);
      final current = progressMuscleSummary(
        data,
        weeks: 4,
        source: ProgressMuscleSource.current,
      );
      expect(current.periodCounts()![WorkloadMuscle.chest]!.count, 0);
      expect(current.counters!.unknownProfileSets, 1);
      final recorded = progressMuscleSummary(data, weeks: 4);
      expect(recorded.periodCounts()![WorkloadMuscle.chest]!.count, 1);
    });
  });
}
