import 'package:alkion/data/body_workload.dart';
import 'package:alkion/data/progress_period_bins.dart';
import 'package:alkion/data/progress_sets.dart';
import 'package:alkion/data/progress_weeks.dart';
import 'package:alkion/ui/progress_heatmap.dart';
import 'package:alkion/ui/progress_muscles.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import '../data/progress_period_bins_test.dart'
    show musclesRow, musclesSnapshot, musclesWarmup, musclesWindow;
import '../support/app_fonts.dart';
import '../support/layout_expect.dart';
import '../support/screen_harness.dart'
    show describeCondition, layoutConditions;
import 'progress_muscles_test.dart'
    show SurfaceProbe, chipCount, musclesApp, pumpMuscles, tapKey;

ProgressSetsSnapshot _mixed() => musclesSnapshot(
  [
    musclesRow('p1', '2026-11-23'),
    musclesRow('p2', '2026-11-24'),
    musclesRow('p3', '2026-11-16'),
    musclesRow('p4', '2026-11-02'),
    musclesRow('p-old', '2026-09-14'),
    musclesRow('p-older', '2026-06-08'),
    musclesRow('r1', '2026-11-23', context: 'row'),
    musclesRow('s1', '2026-11-23', context: 'assist'),
  ],
  excluded: [musclesWarmup('w1', '2026-11-23')],
);

void main() {
  setUpAll(() async {
    await initializeDateFormatting();
    await preloadAppFonts();
  });

  group('A4 heatmap', () {
    testWidgets('colours use the same counts as the A3 chart for the period '
        'and role', (tester) async {
      final snapshot = _mixed();
      final probe = await pumpMuscles(tester, snapshot);
      for (final role in ProgressRoleFilter.values) {
        await tapKey(tester, ValueKey('progress-muscles-role-${role.name}'));
        for (final weeks in progressPeriods) {
          await tapKey(tester, ValueKey('progress-muscles-period-$weeks'));
          final summary = progressMuscleSummary(snapshot, weeks: weeks);
          final surface = probe.last;
          for (final region in WorkloadMuscle.values) {
            // The A3 chart's weekly counts for this period, summed: each set
            // is in exactly one week.
            final chart = summary
                .weeklyCounts(region, role: role)
                .fold<int>(0, (a, b) => a + b);
            expect(chipCount(tester, region), chart, reason: '$region');
            expect(
              surface.scores[region],
              progressPeriodScore(chart, weeks),
              reason: '$region $weeks $role',
            );
          }
        }
      }
      // The chosen A3 region is accented on the body.
      await tapKey(tester, const ValueKey('progress-muscles-region-back'));
      expect(probe.last.selected, WorkloadMuscle.back);
    });

    testWidgets('the legend shows period set-count bins, not activation', (
      tester,
    ) async {
      await pumpMuscles(tester, _mixed());
      for (final weeks in progressPeriods) {
        await tapKey(tester, ValueKey('progress-muscles-period-$weeks'));
        final labels = progressPeriodBinLabels(weeks);
        for (final (i, label) in labels.indexed) {
          expect(
            find.descendant(
              of: find.byKey(ValueKey('progress-heatmap-bin-$i')),
              matching: find.text(label),
            ),
            findsOneWidget,
          );
        }
        expect(
          find.text(
            'Shading shows working-set counts in the last $weeks weeks, '
            'not muscle activation.',
          ),
          findsOneWidget,
        );
      }
      expect(find.text('1–4'), findsNothing);
      await tapKey(tester, const ValueKey('progress-muscles-period-4'));
      expect(find.text('1–4'), findsOneWidget);
      expect(find.text('41+'), findsOneWidget);
    });

    testWidgets('M1: secondary-only sets under primary show an empty state, '
        'not a cold body', (tester) async {
      final probe = await pumpMuscles(
        tester,
        musclesSnapshot([
          musclesRow('s1', '2026-11-23', context: 'assist'),
          musclesRow('s2', '2026-11-16', context: 'assist'),
        ]),
      );
      expect(
        find.byKey(const Key('progress-muscles-no-attributed')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('progress-heatmap')), findsNothing);
      expect(probe.builds, 0);
      expect(
        find.textContaining('2 sets in this period are not attributed'),
        findsOneWidget,
      );
      await tapKey(tester, const ValueKey('progress-muscles-role-any'));
      expect(find.byKey(const Key('progress-heatmap')), findsOneWidget);
      expect(
        probe.last.scores[WorkloadMuscle.shoulders],
        progressPeriodScore(2, progressDefaultWeeks),
      );
      expect(
        find.byKey(const Key('progress-muscles-no-attributed')),
        findsNothing,
      );
    });

    testWidgets('non-strength-only sets show the empty state in every view', (
      tester,
    ) async {
      final probe = await pumpMuscles(
        tester,
        musclesSnapshot([musclesRow('st', '2026-11-23', context: 'stretch')]),
      );
      for (final role in ProgressRoleFilter.values) {
        await tapKey(tester, ValueKey('progress-muscles-role-${role.name}'));
        expect(
          find.byKey(const Key('progress-muscles-no-attributed')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('progress-heatmap')), findsNothing);
      }
      expect(probe.builds, 0);
    });
  });

  group('visible', () {
    testWidgets('a hidden section mounts no body; showing it mounts the body '
        'again for the visit', (tester) async {
      final probe = SurfaceProbe();
      final visible = ValueNotifier(false);
      addTearDown(visible.dispose);
      final stream = Stream.value(_mixed());
      await tester.pumpWidget(
        musclesApp(
          ValueListenableBuilder<bool>(
            valueListenable: visible,
            builder: (_, shown, _) => ProgressMusclesSection(
              window: musclesWindow,
              snapshots: stream,
              visible: shown,
              bodySurface: probe.build,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const Key('progress-heatmap')), findsOneWidget);
      expect(find.byKey(const Key('progress-heatmap-hidden')), findsOneWidget);
      expect(find.byKey(const Key('stub-body')), findsNothing);
      expect(probe.builds, 0);
      final hiddenSize = tester.getSize(
        find.byKey(const Key('progress-heatmap-hidden')),
      );

      visible.value = true;
      await tester.pump();
      expect(find.byKey(const Key('stub-body')), findsOneWidget);
      expect(tester.getSize(find.byKey(const Key('stub-body'))), hiddenSize);
      final shownBuilds = probe.builds;
      expect(shownBuilds, greaterThan(0));

      visible.value = false;
      await tester.pump();
      expect(find.byKey(const Key('stub-body')), findsNothing);
      visible.value = true;
      await tester.pump();
      expect(find.byKey(const Key('stub-body')), findsOneWidget);
      expect(probe.builds, greaterThan(shownBuilds));
    });

    testWidgets('the default body surface falls back to readable text '
        'without a native renderer', (tester) async {
      await tester.pumpWidget(
        musclesApp(
          const ProgressHeatmap(
            counts: {WorkloadMuscle.chest: 3},
            weeks: 4,
            visible: true,
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('Artwork unavailable'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('A10 legend layout', () {
    final conditions = [
      ...layoutConditions,
      for (final width in const [320.0, 412.0])
        (width: width, textScale: 3.0, locale: const Locale('de')),
    ];
    for (final c in conditions) {
      testWidgets('26 weeks at ${describeCondition(c)}', (tester) async {
        tester.view.physicalSize = Size(c.width, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        tester.platformDispatcher.textScaleFactorTestValue = c.textScale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pumpWidget(
          musclesApp(
            ProgressHeatmap(
              counts: const {WorkloadMuscle.chest: 300},
              weeks: 26,
              visible: true,
              surface: SurfaceProbe().build,
            ),
            locale: c.locale,
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        expectNoSplitWords(
          tester,
          within: find.byType(ProgressHeatmap),
          where: describeCondition(c),
        );
      });
    }
  });
}
