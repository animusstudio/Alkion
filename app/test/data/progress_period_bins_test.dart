import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/data/body_workload.dart';
import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/progress_period_bins.dart';
import 'package:alkion/data/progress_sets.dart';
import 'package:alkion/data/progress_weeks.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:flutter_test/flutter_test.dart';

import '../catalog/muscle_fixture.dart';
import 'catalog_body_workload_test.dart' show configure;

// Synthetic muscle fixtures shared by the Muscles widget tests. Independent of
// any exercise corpus or owner data.

/// Monday 2026-11-23: the newest week is 2026-11-23..29.
final musclesToday = DateTime(2026, 11, 23);
// The widest read, so every period of [progressPeriods] fits.
final musclesWindow = ProgressWindow.ending(
  musclesToday,
  weeks: progressMaxWeeks,
);

CatalogMuscleProfile _profile(
  List<
    ({
      String node,
      String kind,
      String? role,
      List<String> regions,
      String? parent,
    })
  >
  rows,
) {
  final f = SyntheticMuscleCatalog();
  configure(f, rows);
  return f.load().muscleProfileFor(SyntheticMuscleCatalog.variantId)!;
}

/// Primary on chest and triceps, secondary on shoulders.
final pressProfile = _profile(const [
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

/// Only a secondary relationship (shoulders): attributed in "all roles" only.
final assistProfile = _profile(const [
  (
    node: 'assist',
    kind: 'strength',
    role: 'secondary',
    regions: ['shoulders'],
    parent: null,
  ),
]);

/// Only a stretch target (core): never a strength region.
final stretchProfile = _profile(const [
  (
    node: 'stretch',
    kind: 'stretch_target',
    role: null,
    regions: ['core'],
    parent: null,
  ),
]);

/// Primary on back only, so it shares no set with [pressProfile].
final rowProfile = _profile(const [
  (
    node: 'row',
    kind: 'strength',
    role: 'primary',
    regions: ['back'],
    parent: null,
  ),
]);

CatalogSelectionEvidence musclesSelection(String context) =>
    CatalogSelectionEvidence(
      exerciseId: 'synthetic-$context',
      contextId: context,
      contextRevision: 1,
      profile: CatalogMeasurementProfileEvidence.forKey('load_reps'),
      displayLabel: 'Synthetic $context',
    );

/// Recorded resolutions by context: `press`, `assist`, `stretch`, `row`, and
/// `unknown` (no usable profile).
final Map<String, CatalogMuscleResolution> musclesResolutions = {
  musclesSelection('press').muscleResolutionKey: CatalogMuscleResolution(
    profile: pressProfile,
  ),
  musclesSelection('assist').muscleResolutionKey: CatalogMuscleResolution(
    profile: assistProfile,
  ),
  musclesSelection('stretch').muscleResolutionKey: CatalogMuscleResolution(
    profile: stretchProfile,
  ),
  musclesSelection('row').muscleResolutionKey: CatalogMuscleResolution(
    profile: rowProfile,
  ),
  musclesSelection('unknown').muscleResolutionKey:
      const CatalogMuscleResolution(reason: 'missing_pin'),
};

ProgressSetRow musclesRow(
  String id,
  String day, {
  String context = 'press',
  String? session,
}) => ProgressSetRow(
  day: day,
  sessionId: session ?? 'session-$day',
  setId: id,
  exerciseId: 'synthetic-$context',
  selection: musclesSelection(context),
);

ProgressExcludedSet musclesWarmup(String id, String day) => ProgressExcludedSet(
  day: day,
  sessionId: 'session-$day',
  setId: id,
  reason: ProgressExclusion.warmup,
);

ProgressSetsSnapshot musclesSnapshot(
  List<ProgressSetRow> rows, {
  List<ProgressExcludedSet> excluded = const [],
}) => ProgressSetsSnapshot.ready(
  window: musclesWindow,
  rows: rows,
  excluded: excluded,
  recorded: musclesResolutions,
);

void main() {
  group('period bins', () {
    test('one week reproduces the per-workout bins', () {
      expect(progressPeriodBinLabels(1), workloadCountBins);
      for (var count = 0; count <= 40; count++) {
        expect(progressPeriodScore(count, 1), workloadCountScore(count));
      }
    });

    test('edges are the per-workout edges times the weeks', () {
      expect(progressPeriodBinLabels(4), [
        '0',
        '1–4',
        '5–12',
        '13–24',
        '25–40',
        '41+',
      ]);
      expect(progressPeriodBinLabels(12), [
        '0',
        '1–12',
        '13–36',
        '37–72',
        '73–120',
        '121+',
      ]);
      expect(progressPeriodBinLabels(26), [
        '0',
        '1–26',
        '27–78',
        '79–156',
        '157–260',
        '261+',
      ]);
    });

    test('a count takes the bin of its average sets per week, rounded up', () {
      const expected = {
        0: 0.0,
        1: .2,
        4: .2,
        5: .4,
        12: .4,
        13: .6,
        24: .6,
        25: .8,
        40: .8,
        41: 1.0,
        500: 1.0,
      };
      expected.forEach((count, score) {
        expect(progressPeriodScore(count, 4), score, reason: '$count sets');
      });
      expect(progressPeriodScore(-1, 4), 0);
      expect(() => progressPeriodScore(1, 0), throwsArgumentError);
      expect(() => progressPeriodBinLabels(0), throwsArgumentError);
    });

    test('bin indexes agree with the labels for every period', () {
      for (final weeks in progressPeriods) {
        final labels = progressPeriodBinLabels(weeks);
        for (var count = 0; count <= 300; count++) {
          final label = labels[progressPeriodBin(count, weeks)];
          final parts = label.replaceAll('+', '').split('–').map(int.parse);
          expect(count, greaterThanOrEqualTo(parts.first), reason: label);
          if (!label.endsWith('+')) {
            expect(count, lessThanOrEqualTo(parts.last), reason: label);
          }
        }
      }
    });
  });

  group('view', () {
    test('period counts are the weekly counts summed per region; regions '
        'sharing sets each keep their own count', () {
      final snapshot = musclesSnapshot([
        musclesRow('a', '2026-11-23'),
        musclesRow('b', '2026-11-24'),
        musclesRow('c', '2026-11-10'),
        musclesRow('r', '2026-11-10', context: 'row'),
        musclesRow('old', '2026-06-01'),
      ]);
      for (final weeks in progressPeriods) {
        for (final role in ProgressRoleFilter.values) {
          final view = progressMusclesView(snapshot, weeks: weeks, role: role);
          for (final region in WorkloadMuscle.values) {
            final weekly = view.weeklyCounts(region);
            expect(weekly, hasLength(weeks));
            expect(
              view.periodCounts[region],
              weekly.fold<int>(0, (a, b) => a + b),
              reason: '$region $weeks $role',
            );
          }
        }
      }
      final four = progressMusclesView(snapshot, weeks: 4);
      expect(four.periodCounts[WorkloadMuscle.chest], 3);
      expect(four.periodCounts[WorkloadMuscle.triceps], 3);
      expect(four.periodCounts[WorkloadMuscle.back], 1);
      expect(four.periodCounts[WorkloadMuscle.shoulders], 0);
      expect(four.eligibleSets, 4);
      expect(four.attributedSets, 4);
      expect(four.unattributedSets, 0);
      final any = progressMusclesView(
        snapshot,
        weeks: 4,
        role: ProgressRoleFilter.any,
      );
      expect(any.periodCounts[WorkloadMuscle.shoulders], 3);
      final wide = progressMusclesView(snapshot, weeks: 26);
      expect(wide.periodCounts[WorkloadMuscle.chest], 4);
      expect(wide.eligibleSets, 5);
      expect(
        wide.periodScores[WorkloadMuscle.chest],
        progressPeriodScore(4, 26),
      );
    });

    test('M1: a secondary-only set is not attributed under primary', () {
      final snapshot = musclesSnapshot([
        musclesRow('s1', '2026-11-23', context: 'assist'),
        musclesRow('s2', '2026-11-24', context: 'assist'),
      ]);
      final primary = progressMusclesView(snapshot, weeks: 4);
      // The data layer's coverage counts them as mapped (any kind or role)…
      expect(primary.summary.counters!.attributedSets, 2);
      expect(primary.summary.counters!.hasAttributedSets, isTrue);
      // …but no strength region shows them in the primary view.
      expect(primary.periodCounts.values.every((c) => c == 0), isTrue);
      expect(primary.eligibleSets, 2);
      expect(primary.attributedSets, 0);
      expect(primary.unattributedSets, 2);
      expect(primary.hasAttributedSets, isFalse);

      final any = progressMusclesView(
        snapshot,
        weeks: 4,
        role: ProgressRoleFilter.any,
      );
      expect(any.attributedSets, 2);
      expect(any.unattributedSets, 0);
      expect(any.periodCounts[WorkloadMuscle.shoulders], 2);
    });

    test('M1: a non-strength-only set is attributed in no view', () {
      final snapshot = musclesSnapshot([
        musclesRow('st', '2026-11-23', context: 'stretch'),
        musclesRow('p', '2026-11-23'),
        musclesRow('u', '2026-11-23', context: 'unknown'),
      ]);
      expect(
        progressMusclesView(
          snapshot,
          weeks: 4,
        ).summary.counters!.attributedSets,
        2,
      );
      for (final role in ProgressRoleFilter.values) {
        final view = progressMusclesView(snapshot, weeks: 4, role: role);
        expect(view.eligibleSets, 3, reason: '$role');
        expect(view.attributedSets, 1, reason: '$role');
        expect(view.unattributedSets, 2, reason: '$role');
        expect(view.periodCounts[WorkloadMuscle.core], 0, reason: '$role');
      }
    });

    test('warm-ups never count, but a warm-up-only profile is not fresh', () {
      final snapshot = musclesSnapshot(
        [musclesRow('a', '2026-11-23')],
        excluded: [
          musclesWarmup('w1', '2026-11-23'),
          musclesWarmup('w2', '2026-11-24'),
        ],
      );
      final view = progressMusclesView(snapshot, weeks: 4);
      expect(view.eligibleSets, 1);
      expect(view.periodCounts[WorkloadMuscle.chest], 1);
      final warmOnly = progressMusclesView(
        musclesSnapshot(const [], excluded: [musclesWarmup('w', '2026-11-23')]),
        weeks: 4,
      );
      expect(warmOnly.hasAnyRows, isTrue);
      expect(warmOnly.eligibleSets, 0);
    });

    test('fresh, loading and unavailable', () {
      final fresh = progressMusclesView(musclesSnapshot(const []), weeks: 12);
      expect(fresh.isReady, isTrue);
      expect(fresh.hasAnyRows, isFalse);
      expect(fresh.eligibleSets, 0);
      expect(fresh.hasAttributedSets, isFalse);
      for (final snapshot in [
        ProgressSetsSnapshot.loading(musclesWindow),
        ProgressSetsSnapshot.unavailable(musclesWindow),
      ]) {
        final view = progressMusclesView(snapshot, weeks: 12);
        expect(view.isReady, isFalse);
        expect(view.availability, snapshot.availability);
        expect(view.periodCounts, isEmpty);
        expect(view.weeklyCounts(WorkloadMuscle.chest), isEmpty);
      }
    });

    test('a supplied summary for the same period is reused', () {
      final snapshot = musclesSnapshot([musclesRow('a', '2026-11-23')]);
      final summary = progressMuscleSummary(snapshot, weeks: 4);
      final view = progressMusclesView(
        snapshot,
        weeks: 4,
        role: ProgressRoleFilter.any,
        summary: summary,
      );
      expect(identical(view.summary, summary), isTrue);
      expect(view.periodCounts[WorkloadMuscle.shoulders], 1);
    });

    test('a supplied summary decides attribution with its own source', () {
      // Only recorded profiles exist, so the current source attributes none.
      final snapshot = musclesSnapshot([musclesRow('a', '2026-11-23')]);
      final current = progressMuscleSummary(
        snapshot,
        weeks: 4,
        source: ProgressMuscleSource.current,
      );
      final view = progressMusclesView(snapshot, weeks: 4, summary: current);
      expect(view.periodCounts[WorkloadMuscle.chest], 0);
      expect(view.attributedSets, 0);
      expect(view.unattributedSets, 1);
      final recorded = progressMusclesView(
        snapshot,
        weeks: 4,
        source: ProgressMuscleSource.current,
        summary: progressMuscleSummary(snapshot, weeks: 4),
      );
      expect(recorded.attributedSets, 1);
    });
  });
}
