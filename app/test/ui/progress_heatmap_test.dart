import 'dart:ui' show Tristate;
import 'dart:math' as math;

import 'package:alkion/data/body_workload.dart';
import 'package:alkion/data/progress_period_bins.dart';
import 'package:alkion/data/progress_sets.dart';
import 'package:alkion/data/progress_weeks.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/ui/character_body.dart';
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
    show
        SurfaceProbe,
        choosePeriod,
        chooseRole,
        musclesApp,
        pumpMuscles,
        regionCount,
        tapKey,
        tapWeek,
        textOf;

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

/// A pill pair standing in for a toggle of a given size.
Widget _pair(String a, String b, Key key) => ProgressPillToggle<int>(
  key: key,
  label: 'pair',
  options: [
    ProgressPillOption(value: 0, label: a),
    ProgressPillOption(value: 1, label: b),
  ],
  selected: 0,
  onSelected: (_) {},
);

void main() {
  setUpAll(() async {
    await initializeDateFormatting();
    await preloadAppFonts();
  });

  final l = lookupAppLocalizations(const Locale('en'));

  group('A4 heatmap', () {
    testWidgets('colours use the same counts as the ranked list and the '
        'weekly trend for the period and role', (tester) async {
      final snapshot = _mixed();
      final probe = await pumpMuscles(tester, snapshot);
      for (final role in ProgressRoleFilter.values) {
        await chooseRole(tester, role);
        for (final weeks in progressPeriods) {
          await choosePeriod(tester, weeks);
          final summary = progressMuscleSummary(snapshot, weeks: weeks);
          final surface = probe.last;
          for (final region in WorkloadMuscle.values) {
            // The weekly counts for this period, summed: each set is in
            // exactly one week.
            final chart = summary
                .weeklyCounts(region, role: role)
                .fold<int>(0, (a, b) => a + b);
            expect(regionCount(tester, region), chart, reason: '$region');
            expect(
              surface.scores[region],
              progressPeriodScore(chart, weeks),
              reason: '$region $weeks $role',
            );
          }
        }
      }
    });

    testWidgets('the legend shows period set-count bins, not activation, and '
        'speaks what the shading means', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpMuscles(tester, _mixed());
      for (final weeks in progressPeriods) {
        await choosePeriod(tester, weeks);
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
        // The note left the page for the sheet; the legend still says it.
        expect(find.text(l.progressHeatmapLegendNote(weeks)), findsNothing);
        expect(
          tester.getSemantics(find.byKey(const Key('progress-heatmap-legend'))),
          isSemantics(
            label:
                'Shading shows working-set counts in the last $weeks weeks, '
                'not muscle activation. ${labels.join(', ')}',
          ),
        );
      }
      expect(find.text('1–4'), findsNothing);
      await choosePeriod(tester, 4);
      expect(find.text('1–4'), findsOneWidget);
      expect(find.text('41+'), findsOneWidget);
      handle.dispose();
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
        textOf(tester, const Key('progress-muscles-unattributed')),
        '2 sets not attributed',
      );
      await chooseRole(tester, ProgressRoleFilter.any);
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
        await chooseRole(tester, role);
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
      // The role choice stays while the body is not mounted.
      expect(find.byKey(const Key('progress-muscles-roles')), findsOneWidget);
      final hiddenSize = tester.getSize(
        find.byKey(const Key('progress-heatmap-hidden')),
      );

      visible.value = true;
      await tester.pump();
      expect(find.byKey(const Key('stub-body')), findsOneWidget);
      expect(tester.getSize(find.byKey(const Key('stub-body'))), hiddenSize);
      final shownBuilds = probe.builds;
      expect(shownBuilds, greaterThan(0));

      // A role change, a region tap or a week pick does not mount the body
      // again.
      final body = tester.element(find.byKey(const Key('stub-body')));
      await chooseRole(tester, ProgressRoleFilter.any);
      await tapKey(
        tester,
        ProgressMusclesSection.regionKey(WorkloadMuscle.back),
      );
      expect(tester.element(find.byKey(const Key('stub-body'))), same(body));
      await tapWeek(tester, 3);
      await tapWeek(tester, 10);
      expect(tester.element(find.byKey(const Key('stub-body'))), same(body));

      visible.value = false;
      await tester.pump();
      expect(find.byKey(const Key('stub-body')), findsNothing);
      final hiddenBuilds = probe.builds;
      visible.value = true;
      await tester.pump();
      expect(find.byKey(const Key('stub-body')), findsOneWidget);
      expect(probe.builds, greaterThan(hiddenBuilds));
    });

    testWidgets('the default body surface falls back to readable text '
        'without a native renderer, beside the trailing toggle', (
      tester,
    ) async {
      await tester.pumpWidget(
        musclesApp(
          ProgressHeatmap(
            counts: const {WorkloadMuscle.chest: 3},
            weeks: 4,
            visible: true,
            trailing: _pair('Primary', 'All', const Key('trailing')),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('Artwork unavailable'), findsOneWidget);
      expect(find.byKey(const Key('trailing')), findsOneWidget);
      // Front and Back wait for a ready body.
      expect(find.byKey(const Key('progress-heatmap-views')), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('A8 Front and Back', () {
    testWidgets('the pair turns the body and shows the view it faces; a drag '
        'away from both leaves neither chosen', (tester) async {
      final controller = CharacterBodyController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        musclesApp(
          Center(child: ProgressBodyViewToggle(controller: controller)),
        ),
      );
      final front = find.byKey(const ValueKey('progress-heatmap-view-front'));
      final back = find.byKey(const ValueKey('progress-heatmap-view-back'));
      bool? chosen(Finder f) {
        final data = tester.getSemantics(f).getSemanticsData();
        return data.flagsCollection.isSelected == Tristate.isTrue;
      }

      expect(chosen(front), isTrue);
      expect(chosen(back), isFalse);
      expect(
        tester.getSemantics(find.byKey(const Key('progress-heatmap-views'))),
        isSemantics(label: l.progressMusclesBodyView),
      );
      for (final option in [front, back]) {
        expect(tester.getSize(option).height, greaterThanOrEqualTo(48));
        expect(tester.getSize(option).width, greaterThanOrEqualTo(48));
      }

      await tester.tap(back);
      await tester.pump();
      expect(controller.yaw, math.pi);
      expect(chosen(back), isTrue);
      expect(chosen(front), isFalse);

      controller.rotateBy(.4);
      await tester.pump();
      expect(chosen(front), isFalse);
      expect(chosen(back), isFalse);

      // From between the views either one is a plain action.
      await tester.tap(front);
      await tester.pump();
      expect(controller.yaw, 0);
      expect(chosen(front), isTrue);

      // A drag that comes back to the front shows it again.
      controller.rotateBy(.4);
      controller.rotateBy(-.4);
      await tester.pump();
      expect(chosen(front), isTrue);
    });

    test('the view of a yaw', () {
      expect(ProgressBodyViewToggle.viewOf(0), ProgressBodyView.front);
      expect(
        ProgressBodyViewToggle.viewOf(2 * math.pi - .01),
        ProgressBodyView.front,
      );
      expect(ProgressBodyViewToggle.viewOf(math.pi), ProgressBodyView.back);
      expect(
        ProgressBodyViewToggle.viewOf(math.pi + .01),
        ProgressBodyView.back,
      );
      expect(ProgressBodyViewToggle.viewOf(.3), isNull);
      expect(ProgressBodyViewToggle.viewOf(math.pi / 2), isNull);
    });
  });

  group('A12 figure and legend layout', () {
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
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                children: [
                  ProgressHeatmap(
                    counts: const {WorkloadMuscle.chest: 300},
                    weeks: 26,
                    visible: true,
                    surface: SurfaceProbe().build,
                  ),
                  // Both pairs, as the ready body shows them, in the
                  // locale's words.
                  Builder(
                    builder: (context) {
                      final l = AppLocalizations.of(context);
                      return ProgressFigureControls(
                        leading: _pair(
                          l.bodyViewFront,
                          l.bodyViewBack,
                          const Key('leading'),
                        ),
                        trailing: _pair(
                          l.progressMusclesRolePrimary,
                          l.progressMusclesRoleAny,
                          const Key('trailing'),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
            locale: c.locale,
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        final leading = tester.getRect(find.byKey(const Key('leading')));
        final trailing = tester.getRect(find.byKey(const Key('trailing')));
        expect(leading.overlaps(trailing), isFalse);
        expect(leading.left, greaterThanOrEqualTo(16));
        expect(trailing.right, lessThanOrEqualTo(c.width - 16));
        expectNoSplitWords(tester, where: describeCondition(c));
      });
    }

    testWidgets('the pairs share a line at 412 dp and stack at 320 dp with '
        '2.0 text in German', (tester) async {
      Future<(Rect, Rect)> pump(double width, double scale) async {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        await tester.pumpWidget(
          musclesApp(
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: ProgressFigureControls(
                leading: _pair('Vorne', 'Hinten', const Key('leading')),
                trailing: _pair('Primär', 'Alle', const Key('trailing')),
              ),
            ),
            locale: const Locale('de'),
          ),
        );
        return (
          tester.getRect(find.byKey(const Key('leading'))),
          tester.getRect(find.byKey(const Key('trailing'))),
        );
      }

      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      var (leading, trailing) = await pump(412, 1);
      expect(leading.top, trailing.top);
      expect(leading.left, 16);
      expect(trailing.right, 412 - 16);
      (leading, trailing) = await pump(320, 3);
      expect(trailing.top, greaterThanOrEqualTo(leading.bottom));
      expect(trailing.right, 320 - 16);
    });
  });
}
