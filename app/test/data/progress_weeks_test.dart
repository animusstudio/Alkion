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
      expect(work.setupKey, selection('press-context').setupKey);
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

  group('periods and windows', () {
    test('four periods up to 52 weeks; the default read is 26 weeks', () {
      expect(progressPeriods, [4, 12, 26, 52]);
      expect(progressDefaultWeeks, 12);
      expect(progressMaxWeeks, 52);
      expect(ProgressWindow.ending(today).weekCount, progressReadWeeks);
      expect(progressReadWeeks, 26);
    });

    test('a widened window ends in the same week', () {
      final read = ProgressWindow.ending(today);
      final wide = read.widened(progressMaxWeeks);
      expect(wide.weekCount, 52);
      expect(wide.lastWeek, read.lastWeek);
      expect(wide.firstWeek, '2025-12-01');
      expect(wide, ProgressWindow.ending(today, weeks: 52));
      expect(() => read.widened(0), throwsArgumentError);
    });

    test('a 52-week summary covers the whole wide window', () {
      final wide = ProgressWindow.ending(today, weeks: 52);
      final summary = progressWeeklySummary(
        ProgressSetsSnapshot.ready(
          window: wide,
          rows: [row('a', '2025-12-01'), row('b', '2026-11-29')],
        ),
        weeks: 52,
      );
      expect(summary.weeks, hasLength(52));
      expect(summary.weeks.first.workingSets, 1);
      expect(summary.weeks.last.workingSets, 1);
      expect(
        () => progressWeeklySummary(
          ProgressSetsSnapshot.ready(
            window: ProgressWindow.ending(today),
            rows: const [],
          ),
          weeks: 52,
        ),
        throwsRangeError,
      );
    });
  });

  group('overview figures', () {
    CatalogSelectionEvidence variantOf(String exercise, String family) =>
        CatalogSelectionEvidence(
          exerciseId: exercise,
          contextId: '$exercise-context',
          contextRevision: 1,
          profile: CatalogMeasurementProfileEvidence.forKey('load_reps'),
          displayLabel: 'Synthetic $exercise',
          bindingId: 'binding-$exercise',
          bindingRevision: 1,
          familyId: family,
          variantId: 'variant-$exercise',
          variantRevision: 1,
          bundleDigest: 'synthetic-digest',
        );
    ProgressSetRow of(
      String id,
      String day,
      String session,
      CatalogSelectionEvidence s,
    ) => ProgressSetRow(
      day: day,
      sessionId: session,
      setId: id,
      exerciseId: s.exerciseId,
      selection: s,
    );
    final window = ProgressWindow.ending(today);
    final press = variantOf('press', 'family-a');
    final incline = variantOf('incline', 'family-a');
    final row = variantOf('row', 'family-b');
    final sled = selection('sled-context'); // A custom exercise.

    test('counts, ratios, active weeks, exercises by family and the '
        'busiest week', () {
      final snapshot = ProgressSetsSnapshot.ready(
        window: window,
        rows: [
          of('a1', '2026-11-23', 'a', press),
          of('a2', '2026-11-24', 'b', incline),
          for (var i = 0; i < 3; i++) of('s$i', '2026-11-10', 'c', sled),
          for (var i = 0; i < 3; i++) of('t$i', '2026-11-03', 'd', press),
          // Outside the 4 weeks: neither counted nor an exercise.
          of('o1', '2026-10-05', 'e', row),
        ],
      );
      final summary = progressWeeklySummary(snapshot, weeks: 4);
      expect(summary.exercises, 2, reason: 'family a and the custom sled');
      final figures = progressOverviewFigures(
        summary,
        prs: ProgressPrWeeks(
          window: window,
          counts: {'2026-11-23': 2, '2026-11-09': 1, '2026-10-05': 9},
        ),
      );
      expect(figures.weeks, 4);
      expect(figures.workouts, 4);
      expect(figures.workingSets, 8);
      expect(figures.activeWeeks, 3);
      expect(figures.exercises, 2);
      expect(figures.prs, 3);
      expect(figures.workoutsPerWeek, '1.0');
      expect(figures.setsPerWorkout, 2);
      // A tie goes to the newer week.
      expect(figures.busiest!.weekStart, '2026-11-09');
      expect(figures.busiest!.workingSets, 3);
      // With all 12 weeks the October workout counts, family b with it.
      final twelve = progressWeeklySummary(snapshot);
      expect(twelve.exercises, 3);
      expect(progressOverviewFigures(twelve).workoutsPerWeek, '0.4');
    });

    test('ratios round half up from integers', () {
      ProgressOverviewFigures withSets(int workouts, int sets) {
        final rows = [
          for (var w = 0; w < workouts; w++)
            for (var i = 0; i < (w == 0 ? sets - workouts + 1 : 1); i++)
              of('w$w-$i', '2026-11-23', 'w$w', press),
        ];
        return progressOverviewFigures(
          progressWeeklySummary(
            ProgressSetsSnapshot.ready(window: window, rows: rows),
          ),
        );
      }

      expect(withSets(4, 10).setsPerWorkout, 3, reason: '2.5 rounds up');
      expect(withSets(3, 10).setsPerWorkout, 3, reason: '3.33');
      expect(withSets(3, 11).setsPerWorkout, 4, reason: '3.67');
      // 6 / 12 is 0.5 exactly; 1 / 12 is 0.083.
      expect(withSets(6, 6).workoutsPerWeek, '0.5');
      expect(withSets(1, 1).workoutsPerWeek, '0.1');
    });

    test('a zero denominator or an unknown PR count is null, never zero', () {
      final empty = progressWeeklySummary(
        ProgressSetsSnapshot.ready(window: window, rows: const []),
      );
      final figures = progressOverviewFigures(empty);
      expect(figures.workouts, 0);
      expect(figures.setsPerWorkout, isNull);
      expect(figures.busiest, isNull);
      expect(figures.prs, isNull, reason: 'no PR read given');
      // Warm-ups only: a workout, no working set, so no busiest week.
      final warm = progressOverviewFigures(
        progressWeeklySummary(
          ProgressSetsSnapshot.ready(
            window: window,
            rows: const [],
            excluded: [
              ProgressExcludedSet(
                day: '2026-11-23',
                sessionId: 'w',
                setId: 'w1',
                reason: ProgressExclusion.warmup,
              ),
            ],
          ),
        ),
        prs: ProgressPrWeeks(window: window, counts: const {}),
      );
      expect(warm.workouts, 1);
      expect(warm.setsPerWorkout, 0);
      expect(warm.busiest, isNull);
      expect(warm.prs, 0, reason: 'read and none: a known zero');
      // PR counts of a narrower read do not cover 12 weeks.
      expect(
        progressOverviewFigures(
          empty,
          prs: ProgressPrWeeks(
            window: ProgressWindow.ending(today, weeks: 4),
            counts: const {'2026-11-23': 1},
          ),
        ).prs,
        isNull,
      );
      expect(
        () => progressOverviewFigures(
          progressWeeklySummary(ProgressSetsSnapshot.loading(window)),
        ),
        throwsStateError,
      );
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

    test('last trained: the newest day per region and role over everything '
        'loaded, in any row order', () {
      final held = snapshot([
        row('new', '2026-11-20'),
        row('old', '2026-07-06'),
        row('u', '2026-11-23', context: 'unknown-context'),
      ]);
      expect(progressLastTrained(held), {
        WorkloadMuscle.chest: '2026-11-20',
        WorkloadMuscle.triceps: '2026-11-20',
      });
      expect(
        progressLastTrained(
          held,
          role: ProgressRoleFilter.any,
        )[WorkloadMuscle.shoulders],
        '2026-11-20',
      );
      final window = ProgressWindow.ending(today);
      expect(
        progressLastTrained(ProgressSetsSnapshot.loading(window)),
        isEmpty,
      );
      expect(
        progressLastTrained(ProgressSetsSnapshot.unavailable(window)),
        isEmpty,
      );
    });

    test(
      'days between calendar days, also across a daylight saving change',
      () {
        expect(progressDaysBetween('2026-11-23', '2026-11-23'), 0);
        expect(progressDaysBetween('2026-11-25', '2026-11-23'), -2);
        // Europe changes on 29 March and 25 October, the USA on 8 March and
        // 1 November.
        expect(progressDaysBetween('2026-03-07', '2026-03-30'), 23);
        expect(progressDaysBetween('2026-10-24', '2026-11-02'), 9);
        expect(progressDaysBetween('2025-12-31', '2026-01-01'), 1);
      },
    );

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
