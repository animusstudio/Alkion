import 'dart:ui' show SemanticsAction, Tristate;
import 'dart:async';

import 'package:alkion/data/body_workload.dart';
import 'package:alkion/data/progress_sets.dart';
import 'package:alkion/data/progress_weeks.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/motion.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/ui/progress_heatmap.dart';
import 'package:alkion/ui/progress_muscles.dart';
import 'package:alkion/ui/progress_period.dart';
import 'package:alkion/widgets/dot_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/scheduler.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import '../data/progress_period_bins_test.dart'
    show
        musclesRow,
        musclesSnapshot,
        musclesToday,
        musclesWarmup,
        musclesWindow;
import '../support/app_fonts.dart';
import '../support/layout_expect.dart';
import '../support/screen_harness.dart'
    show describeCondition, layoutConditions;

/// Records what the section asks the body surface to draw.
final class SurfaceProbe {
  final requests = <ProgressBodySurface>[];
  int builds = 0;
  ProgressBodySurface get last => requests.last;

  Widget build(BuildContext context, ProgressBodySurface surface) {
    builds++;
    requests.add(surface);
    return const ColoredBox(key: Key('stub-body'), color: Color(0xFF00FF00));
  }
}

/// The section as the Progress screen mounts it: no horizontal padding, so
/// the region rows reach the edges.
Widget musclesApp(Widget child, {Locale locale = const Locale('en')}) =>
    MaterialApp(
      theme: buildTheme(Brightness.dark, accents[0]),
      locale: locale,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: SingleChildScrollView(
          key: const Key('muscles-scroll'),
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: child,
        ),
      ),
    );

Future<SurfaceProbe> pumpMuscles(
  WidgetTester tester,
  ProgressSetsSnapshot snapshot, {
  Locale locale = const Locale('en'),
  bool visible = true,
  SurfaceProbe? probe,
  DateTime? today,
}) async {
  final p = probe ?? SurfaceProbe();
  await tester.pumpWidget(
    musclesApp(
      ProgressMusclesSection(
        // A new snapshot is a new section: it listens to its stream once.
        key: ObjectKey(snapshot),
        window: musclesWindow,
        snapshots: Stream.value(snapshot),
        today: today ?? musclesToday,
        visible: visible,
        bodySurface: p.build,
      ),
      locale: locale,
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  return p;
}

Future<void> tapKey(WidgetTester tester, Key key) async {
  await tester.ensureVisible(find.byKey(key));
  await tester.pump();
  await tester.tap(find.byKey(key));
  // The tap's frame starts a fold; the next one, past its spring, ends it.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
}

/// Chooses the period from the section's own period row.
Future<void> choosePeriod(WidgetTester tester, int weeks) =>
    tapKey(tester, ProgressPeriodTabs.optionKey(weeks));

Future<void> chooseRole(WidgetTester tester, ProgressRoleFilter role) =>
    tapKey(tester, ValueKey('progress-muscles-role-${role.name}'));

Future<void> tapRegion(WidgetTester tester, WorkloadMuscle region) =>
    tapKey(tester, ProgressMusclesSection.regionKey(region));

/// Taps the open trend's week [i] in the middle of its column.
Future<void> tapWeek(WidgetTester tester, int i) async {
  final week = find.byKey(ValueKey('progress-muscles-week-$i'));
  await tester.ensureVisible(week);
  await tester.pump();
  await tester.tapAt(tester.getCenter(week));
  await tester.pump();
}

String textOf(WidgetTester tester, Key key) {
  final widget = tester.widget(
    find.descendant(of: find.byKey(key), matching: find.byType(Text)).first,
  );
  // Spaces as read; an inline glyph is not text.
  return ((widget as Text).data ??
          widget.textSpan!.toPlainText(includePlaceholders: false))
      .replaceAll('\u00A0', ' ');
}

/// The count a region's row shows.
int regionCount(WidgetTester tester, WorkloadMuscle region) => int.parse(
  tester
      .widget<Text>(
        find.byKey(ValueKey('progress-muscles-count-${region.name}')),
      )
      .data!,
);

/// The regions in the order the list shows them, top to bottom.
List<WorkloadMuscle> shownOrder(WidgetTester tester) {
  final rows = [
    for (final region in WorkloadMuscle.values)
      (
        region: region,
        top: tester
            .getTopLeft(find.byKey(ProgressMusclesSection.regionKey(region)))
            .dy,
      ),
  ]..sort((a, b) => a.top.compareTo(b.top));
  return [for (final row in rows) row.region];
}

/// The region whose trend is open, or null.
WorkloadMuscle? openRegion(WidgetTester tester) {
  final open = [
    for (final region in WorkloadMuscle.values)
      if (tester
              .getSemantics(
                find.byKey(ProgressMusclesSection.regionKey(region)),
              )
              .getSemanticsData()
              .flagsCollection
              .isExpanded ==
          Tristate.isTrue)
        region,
  ];
  expect(open.length, lessThanOrEqualTo(1));
  final trend = find.byKey(const Key('progress-muscles-trend'));
  expect(trend, open.isEmpty ? findsNothing : findsOneWidget);
  return open.isEmpty ? null : open.single;
}

int trendWeeks(WidgetTester tester) => tester
    .widget<DotColumns>(find.byKey(const Key('progress-muscles-trend')))
    .values
    .length;

String selectedWeek(WidgetTester tester) =>
    textOf(tester, const Key('progress-muscles-selected-week'));

/// Press sets (primary chest + triceps, secondary shoulders) across weeks,
/// one back set, one unknown-profile set, and warm-ups.
ProgressSetsSnapshot mixed() => musclesSnapshot(
  [
    musclesRow('p1', '2026-11-23'),
    musclesRow('p2', '2026-11-24'),
    musclesRow('p3', '2026-11-16'),
    musclesRow('p-old', '2026-09-14'),
    musclesRow('p-older', '2026-06-08'),
    musclesRow('r1', '2026-11-23', context: 'row'),
    musclesRow('u1', '2026-11-23', context: 'unknown'),
  ],
  excluded: [
    musclesWarmup('w1', '2026-11-23'),
    musclesWarmup('w2', '2026-11-23'),
    musclesWarmup('w3', '2026-11-16'),
  ],
);

/// Back is the busiest region, so it ranks above chest; shoulders only
/// under All.
ProgressSetsSnapshot rowHeavy() => musclesSnapshot([
  musclesRow('r1', '2026-11-23', context: 'row'),
  musclesRow('r2', '2026-11-23', context: 'row'),
  musclesRow('r3', '2026-11-16', context: 'row'),
  musclesRow('p1', '2026-11-23'),
  musclesRow('s1', '2026-11-23', context: 'assist'),
  musclesRow('s2', '2026-11-16', context: 'assist'),
  musclesRow('s3', '2026-11-09', context: 'assist'),
  musclesRow('s4', '2026-11-02', context: 'assist'),
]);

void main() {
  setUpAll(() async {
    await initializeDateFormatting();
    await preloadAppFonts();
  });

  final l = lookupAppLocalizations(const Locale('en'));

  group('A8 data first', () {
    testWidgets('the page runs period, header, figure, legend, unattributed '
        'line, ranked regions; no explanatory paragraph or boxed row', (
      tester,
    ) async {
      await pumpMuscles(tester, mixed());
      double top(Finder f) => tester.getTopLeft(f).dy;
      final order = [
        find.byKey(const Key('progress-period')),
        find.byKey(const Key('progress-muscles-info')),
        find.byKey(const Key('stub-body')),
        find.byKey(const Key('progress-muscles-roles')),
        find.byKey(const Key('progress-heatmap-legend')),
        find.byKey(const Key('progress-muscles-unattributed')),
        find.byKey(const Key('progress-muscles-regions')),
      ];
      for (final f in order) {
        expect(f, findsOneWidget);
      }
      for (var i = 1; i < order.length; i++) {
        expect(
          top(order[i]),
          greaterThan(top(order[i - 1])),
          reason: '${order[i]} below ${order[i - 1]}',
        );
      }
      expect(find.text(l.progressMusclesTitle.toUpperCase()), findsOneWidget);
      // What the page used to explain now lives in the sheet.
      for (final paragraph in [
        l.progressMusclesSource,
        l.progressMusclesSharedNote,
        l.progressMusclesInfoRoles,
        l.progressMusclesInfoCoverage,
        l.progressHeatmapLegendNote(12),
      ]) {
        expect(find.text(paragraph), findsNothing);
      }
      expect(find.byType(Card), findsNothing);
      expect(
        find.descendant(
          of: find.byType(ProgressMusclesSection),
          matching: find.byWidgetPredicate(
            (w) =>
                w is Material &&
                w.shape is RoundedRectangleBorder &&
                (w.shape! as RoundedRectangleBorder).side != BorderSide.none,
          ),
        ),
        findsNothing,
        reason: 'no bordered box in the section',
      );
    });

    testWidgets('the info button opens "How sets are counted"', (tester) async {
      await pumpMuscles(tester, mixed());
      final info = find.byKey(const Key('progress-muscles-info'));
      expect(tester.getSize(info).width, greaterThanOrEqualTo(48));
      expect(tester.getSize(info).height, greaterThanOrEqualTo(48));
      expect(
        tester.getSemantics(info),
        isSemantics(
          tooltip: l.progressMusclesInfo,
          isButton: true,
          hasTapAction: true,
        ),
      );
      await tapKey(tester, const Key('progress-muscles-info'));
      await tester.pumpAndSettle();
      final sheet = find.byKey(const Key('progress-muscles-info-sheet'));
      expect(sheet, findsOneWidget);
      expect(
        find.descendant(of: sheet, matching: find.text(l.progressMusclesInfo)),
        findsOneWidget,
      );
      expect(find.byType(AlertDialog), findsNothing);
      String part(String key) =>
          textOf(tester, Key('progress-muscles-info-$key'));
      expect(part('source'), contains("Today's weekly volume"));
      expect(part('roles'), contains('Warm-ups never count.'));
      expect(part('overlap'), contains('never added up'));
      expect(
        part('shading'),
        contains(
          'working-set counts in the last 12 weeks, not muscle '
          'activation',
        ),
      );
      expect(part('coverage'), startsWith('Coverage. Partial.'));
      expect(part('roles'), startsWith('Roles. Primary counts'));
      expect(
        part('coverage'),
        endsWith('1 set in this period is not attributed in this view.'),
      );
      await tester.tap(find.byTooltip(l.commonDone));
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
    });

    testWidgets('the unattributed line counts the view and opens the same '
        'sheet; at zero there is no line', (tester) async {
      await pumpMuscles(
        tester,
        musclesSnapshot([
          musclesRow('p', '2026-11-23'),
          musclesRow('s1', '2026-11-23', context: 'assist'),
          musclesRow('s2', '2026-11-23', context: 'assist'),
          musclesRow('st', '2026-11-23', context: 'stretch'),
          musclesRow('u', '2026-11-23', context: 'unknown'),
        ]),
      );
      // Primary: the two secondary-only sets, the stretch set and the
      // unknown-profile set are not attributed in this view.
      final line = find.byKey(const Key('progress-muscles-unattributed'));
      expect(
        textOf(tester, const Key('progress-muscles-unattributed')),
        '4 sets not attributed',
      );
      expect(tester.getSize(line).height, greaterThanOrEqualTo(48));
      expect(
        tester.getSemantics(line),
        isSemantics(
          label: '4\u00A0sets not attributed',
          isButton: true,
          hasTapAction: true,
        ),
      );
      await chooseRole(tester, ProgressRoleFilter.any);
      expect(
        textOf(tester, const Key('progress-muscles-unattributed')),
        '2 sets not attributed',
      );
      await tapKey(tester, const Key('progress-muscles-unattributed'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('progress-muscles-info-sheet')),
        findsOneWidget,
      );
      expect(
        textOf(tester, const Key('progress-muscles-info-coverage')),
        endsWith('2 sets in this period are not attributed in this view.'),
      );
      await tester.tap(find.byTooltip(l.commonDone));
      await tester.pumpAndSettle();

      // Every set attributed: no line, and the sheet still says coverage is
      // partial without a count.
      await pumpMuscles(
        tester,
        musclesSnapshot([musclesRow('p', '2026-11-23')]),
      );
      expect(line, findsNothing);
      await tapKey(tester, const Key('progress-muscles-info'));
      await tester.pumpAndSettle();
      final coverage = textOf(
        tester,
        const Key('progress-muscles-info-coverage'),
      );
      expect(coverage, startsWith('Coverage. Partial.'));
      expect(coverage, isNot(contains('in this period')));
      await tester.tap(find.byTooltip(l.commonDone));
      await tester.pumpAndSettle();
    });

    testWidgets('warm-ups never count', (tester) async {
      await pumpMuscles(tester, mixed());
      // Three warm-ups exist in the period; none is a counted set.
      await choosePeriod(tester, 4);
      expect(regionCount(tester, WorkloadMuscle.chest), 3);
      expect(
        textOf(tester, const Key('progress-muscles-unattributed')),
        '1 set not attributed',
      );
    });
  });

  group('A8 role toggle', () {
    testWidgets('Primary is the default; All adds secondary sets and '
        're-ranks the list', (tester) async {
      await pumpMuscles(tester, rowHeavy());
      final primary = find.byKey(
        const ValueKey('progress-muscles-role-primary'),
      );
      final any = find.byKey(const ValueKey('progress-muscles-role-any'));
      expect(
        find.descendant(of: primary, matching: find.text('Primary')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: any, matching: find.text('All')),
        findsOneWidget,
      );
      expect(
        tester.getSemantics(primary),
        isSemantics(
          label: 'Primary',
          isButton: true,
          isSelected: true,
          isInMutuallyExclusiveGroup: true,
          hasTapAction: true,
        ),
      );
      expect(tester.getSemantics(any), isSemantics(isSelected: false));
      expect(
        tester.getSemantics(find.byKey(const Key('progress-muscles-roles'))),
        isSemantics(label: l.progressMusclesRoleLabel),
      );
      for (final option in [primary, any]) {
        final size = tester.getSize(option);
        expect(size.width, greaterThanOrEqualTo(48));
        expect(size.height, greaterThanOrEqualTo(48));
      }
      expect(regionCount(tester, WorkloadMuscle.shoulders), 0);
      expect(shownOrder(tester).take(3), [
        WorkloadMuscle.back,
        WorkloadMuscle.chest,
        WorkloadMuscle.triceps,
      ]);

      await chooseRole(tester, ProgressRoleFilter.any);
      expect(tester.getSemantics(any), isSemantics(isSelected: true));
      expect(tester.getSemantics(primary), isSemantics(isSelected: false));
      // Four assist sets and the press set's secondary shoulders.
      expect(regionCount(tester, WorkloadMuscle.shoulders), 5);
      expect(regionCount(tester, WorkloadMuscle.back), 3);
      expect(shownOrder(tester).take(3), [
        WorkloadMuscle.shoulders,
        WorkloadMuscle.back,
        WorkloadMuscle.chest,
      ]);
    });

    testWidgets('the role pair stays on screen while the artwork is not '
        'ready', (tester) async {
      await tester.pumpWidget(
        musclesApp(
          ProgressMusclesSection(
            window: musclesWindow,
            snapshots: Stream.value(mixed()),
            visible: true,
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('Artwork unavailable'), findsOneWidget);
      expect(find.byKey(const Key('progress-muscles-roles')), findsOneWidget);
      expect(find.byKey(const Key('progress-heatmap-views')), findsNothing);
      await chooseRole(tester, ProgressRoleFilter.any);
      expect(regionCount(tester, WorkloadMuscle.shoulders), 4);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('A9 ranked regions', () {
    testWidgets('all 13 regions are listed by count, ties in region order, '
        'zeros included and readable', (tester) async {
      await pumpMuscles(tester, mixed());
      final order = shownOrder(tester);
      expect(order, hasLength(13));
      // Chest and triceps share four sets; back has one; the rest none.
      expect(order.take(3), [
        WorkloadMuscle.chest,
        WorkloadMuscle.triceps,
        WorkloadMuscle.back,
      ]);
      expect(order.skip(3), [
        for (final region in WorkloadMuscle.values)
          if (!{
            WorkloadMuscle.chest,
            WorkloadMuscle.triceps,
            WorkloadMuscle.back,
          }.contains(region))
            region,
      ]);
      for (final region in order.skip(3)) {
        expect(regionCount(tester, region), 0);
      }
      final t = buildTheme(
        Brightness.dark,
        accents[0],
      ).extension<WorkoutTokens>()!;
      final calves = tester.widget<Text>(
        find.descendant(
          of: find.byKey(
            ProgressMusclesSection.regionKey(WorkloadMuscle.calves),
          ),
          matching: find.text('Calves'),
        ),
      );
      expect(calves.style!.color, t.dim, reason: 'zero rows are not faded');
      for (final region in WorkloadMuscle.values) {
        final row = find.byKey(ProgressMusclesSection.regionKey(region));
        expect(tester.getSize(row).height, greaterThanOrEqualTo(48));
        final bar = tester.widget<DotBar>(
          find.descendant(of: row, matching: find.byType(DotBar)),
        );
        expect(bar.value, regionCount(tester, region));
        expect(bar.max, 4, reason: 'every bar is scaled to the largest');
      }
    });

    testWidgets('rows reach the edges; hairlines and content are inset', (
      tester,
    ) async {
      await pumpMuscles(tester, mixed());
      final width =
          tester.view.physicalSize.width / tester.view.devicePixelRatio;
      final row = find.byKey(
        ProgressMusclesSection.regionKey(WorkloadMuscle.back),
      );
      expect(tester.getTopLeft(row).dx, 0);
      expect(tester.getSize(row).width, width);
      expect(
        tester
            .getTopLeft(find.descendant(of: row, matching: find.text('Back')))
            .dx,
        16,
      );
      expect(
        tester
            .getTopRight(
              find.byKey(const ValueKey('progress-muscles-count-back')),
            )
            .dx,
        width - 16,
      );
    });

    testWidgets('the busiest region opens first; a tap opens another and '
        'closes the first; tapping the open row closes it', (tester) async {
      await pumpMuscles(tester, mixed());
      expect(openRegion(tester), WorkloadMuscle.chest);
      expect(selectedWeek(tester), 'Chest · week of 23 Nov · 2 sets');
      final chestBar = tester.widget<DotBar>(
        find.descendant(
          of: find.byKey(
            ProgressMusclesSection.regionKey(WorkloadMuscle.chest),
          ),
          matching: find.byType(DotBar),
        ),
      );
      expect(chestBar.emphasis, isTrue);

      await tapRegion(tester, WorkloadMuscle.back);
      expect(openRegion(tester), WorkloadMuscle.back);
      expect(selectedWeek(tester), 'Back · week of 23 Nov · 1 set');
      // The trend sits under its row.
      expect(
        tester.getTopLeft(find.byKey(const Key('progress-muscles-trend'))).dy,
        greaterThan(
          tester
              .getBottomLeft(
                find.byKey(
                  ProgressMusclesSection.regionKey(WorkloadMuscle.back),
                ),
              )
              .dy,
        ),
      );

      await tapRegion(tester, WorkloadMuscle.back);
      expect(openRegion(tester), isNull);
      expect(
        find.byKey(const Key('progress-muscles-selected-week')),
        findsNothing,
      );
      // A closed list stays closed across a period change.
      await choosePeriod(tester, 26);
      expect(openRegion(tester), isNull);
    });

    testWidgets('a role change that removes the unattributed line keeps '
        'the open trend mounted, with no fade of its own', (tester) async {
      await pumpMuscles(
        tester,
        musclesSnapshot([
          musclesRow('p1', '2026-11-23'),
          musclesRow('p2', '2026-11-16'),
          musclesRow('s1', '2026-11-23', context: 'assist'),
        ]),
      );
      await tapRegion(tester, WorkloadMuscle.triceps);
      final trend = find.byKey(
        const ValueKey('progress-muscles-trend-triceps'),
      );
      // Its fold is its entrance: nothing in it fades.
      void noFade() {
        final fold = find.ancestor(of: trend, matching: find.byType(Fold));
        for (final type in [Opacity, FadeTransition, AnimatedOpacity]) {
          expect(
            find.descendant(of: fold, matching: find.byType(type)),
            findsNothing,
            reason: 'a $type on the trend',
          );
        }
      }

      noFade();
      final state = tester.element(trend);
      final rows = tester.element(
        find.byKey(const Key('progress-muscles-regions')),
      );
      expect(
        find.byKey(const Key('progress-muscles-unattributed')),
        findsOneWidget,
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('progress-muscles-role-any')),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('progress-muscles-role-any')));
      await tester.pump();
      // Every set is attributed under All: the line goes.
      expect(
        find.byKey(const Key('progress-muscles-unattributed')),
        findsNothing,
      );
      expect(openRegion(tester), WorkloadMuscle.triceps);
      expect(tester.element(trend), same(state));
      expect(
        tester.element(find.byKey(const Key('progress-muscles-regions'))),
        same(rows),
      );
      noFade();
      await tester.pump();
      noFade();
      // And back: the line returns, the trend stays.
      await chooseRole(tester, ProgressRoleFilter.primary);
      expect(
        find.byKey(const Key('progress-muscles-unattributed')),
        findsOneWidget,
      );
      expect(tester.element(trend), same(state));
      noFade();
    });

    testWidgets('a tap on the chosen period changes nothing but still '
        'reaches the screen', (tester) async {
      final calls = <int>[];
      final snapshot = mixed();
      await tester.pumpWidget(
        musclesApp(
          ProgressMusclesSection(
            window: musclesWindow,
            snapshots: Stream.value(snapshot),
            weeks: 4,
            shownWeeks: 4,
            onWeeksChanged: calls.add,
            visible: true,
            bodySurface: SurfaceProbe().build,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tapWeek(tester, 2);
      expect(selectedWeek(tester), 'Chest · week of 16 Nov · 1 set');
      await choosePeriod(tester, 4);
      expect(calls, [4], reason: 'the screen hears the tap (it may retry)');
      expect(selectedWeek(tester), 'Chest · week of 16 Nov · 1 set');
      expect(openRegion(tester), WorkloadMuscle.chest);
    });

    testWidgets('a chosen region stays open across period and role changes, '
        'wherever it ranks', (tester) async {
      await pumpMuscles(tester, rowHeavy());
      expect(openRegion(tester), WorkloadMuscle.back);
      await tapRegion(tester, WorkloadMuscle.chest);
      await chooseRole(tester, ProgressRoleFilter.any);
      expect(openRegion(tester), WorkloadMuscle.chest);
      expect(shownOrder(tester).indexOf(WorkloadMuscle.chest), 2);
      await choosePeriod(tester, 4);
      expect(openRegion(tester), WorkloadMuscle.chest);
      await chooseRole(tester, ProgressRoleFilter.primary);
      await choosePeriod(tester, 52);
      expect(openRegion(tester), WorkloadMuscle.chest);
      expect(trendWeeks(tester), 52);
    });

    testWidgets('the tapped row stays in place in every frame of the '
        'transfer, in both directions and at the end of the scroll range', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(412, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await pumpMuscles(tester, mixed());
      final position = tester
          .state<ScrollableState>(
            find.descendant(
              of: find.byKey(const Key('muscles-scroll')),
              matching: find.byType(Scrollable),
            ),
          )
          .position;
      Finder row(WorkloadMuscle region) =>
          find.byKey(ProgressMusclesSection.regionKey(region));
      // An offset change after a frame was drawn shows that frame at the old
      // offset and moves the content a frame later: a visible jump.
      final lateMoves = <SchedulerPhase>[];
      void watch() {
        final phase = SchedulerBinding.instance.schedulerPhase;
        if (phase == SchedulerPhase.postFrameCallbacks ||
            phase == SchedulerPhase.persistentCallbacks) {
          lateMoves.add(phase);
        }
      }

      position.addListener(watch);
      addTearDown(() => position.removeListener(watch));

      /// Taps [region] and checks its row in every 120 Hz frame until the
      /// folds rest: same place, the offset only moved before layout, and
      /// still once they rest.
      Future<void> tapStill(
        WorkloadMuscle region,
        WorkloadMuscle? opens,
      ) async {
        final before = tester.getTopLeft(row(region)).dy;
        await tester.tap(row(region));
        for (var i = 0; i < 60; i++) {
          await tester.pump(const Duration(microseconds: 8333));
          expect(
            tester.getTopLeft(row(region)).dy,
            moreOrLessEquals(before, epsilon: .5),
            reason: '$region at frame $i',
          );
        }
        expect(lateMoves, isEmpty, reason: '$region: moved after a frame');
        final settled = position.pixels;
        for (var i = 0; i < 4; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(position.pixels, settled, reason: '$region offset moved again');
        expect(
          tester.getTopLeft(row(region)).dy,
          moreOrLessEquals(before, epsilon: .5),
          reason: '$region after the frames that follow',
        );
        expect(openRegion(tester), opens);
        expect(tester.binding.transientCallbackCount, 0);
      }

      // Below the open chest: chest's trend closes above the tapped row.
      expect(openRegion(tester), WorkloadMuscle.chest);
      await tester.ensureVisible(row(WorkloadMuscle.calves));
      await tester.pump();
      await tapStill(WorkloadMuscle.calves, WorkloadMuscle.calves);
      // Above the open calves: the closing trend is below; nothing moves.
      await tapStill(WorkloadMuscle.back, WorkloadMuscle.back);
      // Closing the open row.
      await tapStill(WorkloadMuscle.back, null);
      // The last row at the end of the scroll range, with a trend above.
      await tester.ensureVisible(row(WorkloadMuscle.chest));
      await tester.pump();
      await tapStill(WorkloadMuscle.chest, WorkloadMuscle.chest);
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();
      final last = shownOrder(tester).last;
      expect(position.pixels, position.maxScrollExtent);
      await tapStill(last, last);
    });

    testWidgets('the trend follows the period: 4, 12, 26 and 52 weeks, the '
        'chosen week read exactly', (tester) async {
      await pumpMuscles(tester, mixed());
      final expected = {4: 3, 12: 4, 26: 5, 52: 5};
      final first = {4: '2 Nov', 12: '7 Sep', 26: '1 Jun', 52: '1 Dec'};
      for (final weeks in progressPeriods) {
        await choosePeriod(tester, weeks);
        expect(trendWeeks(tester), weeks);
        expect(regionCount(tester, WorkloadMuscle.chest), expected[weeks]);
        expect(
          tester
              .widget<DotColumns>(
                find.byKey(const Key('progress-muscles-trend')),
              )
              .values
              .fold<num>(0, (a, b) => a + b!),
          expected[weeks],
          reason: 'the weekly trend adds up to the row count',
        );
        // The newest week is chosen at first.
        expect(selectedWeek(tester), 'Chest · week of 23 Nov · 2 sets');
        final trend = find.byKey(const Key('progress-muscles-trend'));
        expect(tester.getSize(trend).height, 54);
        for (final date in [first[weeks]!, '23 Nov']) {
          expect(
            find.descendant(
              of: find.byKey(const Key('progress-muscles-regions')),
              matching: find.text(date),
            ),
            findsOneWidget,
            reason: '$weeks weeks: $date',
          );
        }
      }
      // Tapping a week reads its exact count.
      await choosePeriod(tester, 4);
      await tapWeek(tester, 2);
      expect(selectedWeek(tester), 'Chest · week of 16 Nov · 1 set');
      await tapWeek(tester, 0);
      expect(selectedWeek(tester), 'Chest · week of 2 Nov · 0 sets');
      // Dragging across the trend scrubs to the newest week.
      final trend = find.byKey(const Key('progress-muscles-trend'));
      await tester.dragFrom(
        tester.getTopLeft(trend) + Offset(4, tester.getSize(trend).height / 2),
        Offset(tester.getSize(trend).width - 8, 0),
      );
      await tester.pump();
      expect(selectedWeek(tester), 'Chest · week of 23 Nov · 2 sets');
      // Another region starts again at its newest week.
      await tapWeek(tester, 2);
      await tapRegion(tester, WorkloadMuscle.triceps);
      expect(selectedWeek(tester), 'Triceps · week of 23 Nov · 2 sets');
    });

    testWidgets('semantics: rows are buttons with count and expanded state; '
        'the trend is one adjustable control; the week line is live', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pumpMuscles(tester, mixed());
      expect(
        tester.getSemantics(
          find.byKey(ProgressMusclesSection.regionKey(WorkloadMuscle.chest)),
        ),
        isSemantics(
          label: 'Chest, 4 sets, Today',
          isButton: true,
          hasExpandedState: true,
          isExpanded: true,
          hasTapAction: true,
        ),
      );
      expect(
        tester.getSemantics(
          find.byKey(ProgressMusclesSection.regionKey(WorkloadMuscle.back)),
        ),
        isSemantics(
          label: 'Back, 1 set, Today',
          isButton: true,
          hasExpandedState: true,
          isExpanded: false,
        ),
      );
      final trend = find.byKey(const Key('progress-muscles-trend'));
      expect(
        tester.getSemantics(trend),
        isSemantics(
          label: l.progressMusclesChartCaption,
          value: 'Chest · week of 23\u00A0Nov · 2\u00A0sets',
          decreasedValue: 'Chest · week of 16\u00A0Nov · 1\u00A0set',
          hasDecreaseAction: true,
          hasIncreaseAction: false,
        ),
      );
      final node = tester.getSemantics(trend);
      node.owner!.performAction(node.id, SemanticsAction.decrease);
      await tester.pump();
      expect(selectedWeek(tester), 'Chest · week of 16 Nov · 1 set');
      expect(
        tester.getSemantics(
          find.byKey(const Key('progress-muscles-selected-week')),
        ),
        isSemantics(isLiveRegion: true),
      );
      handle.dispose();
    });

    testWidgets('each region says how many days ago it was last trained, '
        'whatever the period; none says the weeks read (T3)', (tester) async {
      String ago(WorkloadMuscle region) =>
          textOf(tester, ProgressMusclesSection.lastTrainedKey(region));
      final snapshot = musclesSnapshot(
        [
          musclesRow('p1', '2026-11-22'),
          musclesRow('a1', '2026-11-23', context: 'assist'),
          // Outside the 4 weeks chosen below, inside what is loaded.
          musclesRow('r1', '2026-09-14', context: 'row'),
        ],
        excluded: [musclesWarmup('w1', '2026-11-23')],
      );
      await pumpMuscles(tester, snapshot, today: DateTime(2026, 11, 23, 23));
      expect(ago(WorkloadMuscle.chest), 'Yesterday');
      expect(ago(WorkloadMuscle.triceps), 'Yesterday');
      expect(ago(WorkloadMuscle.back), '70 days ago');
      expect(ago(WorkloadMuscle.quads), 'Not in the last 52 weeks');
      // Only a secondary relationship reaches the shoulders today; under
      // Primary the press's own secondary does not count either.
      expect(ago(WorkloadMuscle.shoulders), 'Not in the last 52 weeks');
      await choosePeriod(tester, 4);
      expect(regionCount(tester, WorkloadMuscle.back), 0);
      expect(ago(WorkloadMuscle.back), '70 days ago');
      await chooseRole(tester, ProgressRoleFilter.any);
      expect(ago(WorkloadMuscle.shoulders), 'Today');
      expect(ago(WorkloadMuscle.chest), 'Yesterday');
    });

    testWidgets('a workout dated after today counts as today, and a new day '
        'moves the lines without a new read (T3)', (tester) async {
      final snapshot = musclesSnapshot([musclesRow('p1', '2026-11-25')]);
      final snapshots = Stream.value(snapshot).asBroadcastStream();
      String chest() => textOf(
        tester,
        ProgressMusclesSection.lastTrainedKey(WorkloadMuscle.chest),
      );
      Future<void> pump(DateTime today) async {
        await tester.pumpWidget(
          musclesApp(
            ProgressMusclesSection(
              window: musclesWindow,
              snapshots: snapshots,
              today: today,
              visible: true,
              bodySurface: SurfaceProbe().build,
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
      }

      await pump(musclesToday);
      expect(chest(), 'Today');
      await pump(DateTime(2026, 11, 26));
      expect(chest(), 'Yesterday');
      await pump(DateTime(2026, 11, 28));
      expect(chest(), '3 days ago');
    });

    testWidgets('a row is as tall open as closed (T3)', (tester) async {
      await pumpMuscles(tester, mixed());
      double height(WorkloadMuscle region) => tester
          .getSize(find.byKey(ProgressMusclesSection.regionKey(region)))
          .height;
      final before = {
        for (final region in WorkloadMuscle.values) region: height(region),
      };
      await tapRegion(tester, WorkloadMuscle.quads);
      expect(openRegion(tester), WorkloadMuscle.quads);
      for (final region in WorkloadMuscle.values) {
        expect(height(region), before[region], reason: '$region');
      }
    });

    testWidgets('two regions sharing sets each show their own count and no '
        'total appears', (tester) async {
      await pumpMuscles(
        tester,
        musclesSnapshot([
          musclesRow('p1', '2026-11-23'),
          musclesRow('p2', '2026-11-23'),
          musclesRow('p3', '2026-11-24'),
        ]),
      );
      expect(regionCount(tester, WorkloadMuscle.chest), 3);
      expect(regionCount(tester, WorkloadMuscle.triceps), 3);
      await tapRegion(tester, WorkloadMuscle.triceps);
      expect(selectedWeek(tester), 'Triceps · week of 23 Nov · 3 sets');
      // Chest and triceps share all three sets: nothing shows six.
      expect(find.textContaining(RegExp(r'(?<!\d)6(?!\d)')), findsNothing);
      expect(find.textContaining('3'), findsWidgets);
    });
  });

  group('read states', () {
    testWidgets('a fresh profile shows a plain empty state', (tester) async {
      final probe = await pumpMuscles(tester, musclesSnapshot(const []));
      expect(find.byKey(const Key('progress-muscles-empty')), findsOneWidget);
      expect(find.byKey(const Key('progress-heatmap')), findsNothing);
      expect(find.byKey(const Key('progress-muscles-regions')), findsNothing);
      expect(find.byKey(const Key('progress-muscles-roles')), findsNothing);
      expect(
        find.byKey(const Key('progress-muscles-unattributed')),
        findsNothing,
      );
      expect(find.byKey(const Key('progress-muscles-info')), findsOneWidget);
      expect(probe.builds, 0);
    });

    testWidgets('a period with only older sets or warm-ups is an empty '
        'period', (tester) async {
      await pumpMuscles(
        tester,
        musclesSnapshot(
          [musclesRow('old', '2026-06-08')],
          excluded: [musclesWarmup('w', '2026-11-23')],
        ),
      );
      expect(
        textOf(tester, const Key('progress-muscles-period-empty')),
        'No working sets in the last 12 weeks.',
      );
      expect(find.byKey(const Key('progress-muscles-regions')), findsNothing);
      await choosePeriod(tester, 26);
      expect(find.byKey(const Key('progress-muscles-trend')), findsOneWidget);
    });

    testWidgets('no attributed set: its message, the role pair and the '
        'unattributed line; no list, no body', (tester) async {
      final probe = await pumpMuscles(
        tester,
        musclesSnapshot([musclesRow('s1', '2026-11-23', context: 'assist')]),
      );
      expect(
        find.byKey(const Key('progress-muscles-no-attributed')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('progress-muscles-roles')), findsOneWidget);
      expect(
        textOf(tester, const Key('progress-muscles-unattributed')),
        '1 set not attributed',
      );
      expect(find.byKey(const Key('progress-muscles-regions')), findsNothing);
      expect(probe.builds, 0);
      await chooseRole(tester, ProgressRoleFilter.any);
      expect(find.byKey(const Key('progress-muscles-regions')), findsOneWidget);
      expect(openRegion(tester), WorkloadMuscle.shoulders);
    });

    testWidgets('loading reads "—", never zero; a failed read says so', (
      tester,
    ) async {
      final controller = StreamController<ProgressSetsSnapshot>();
      addTearDown(controller.close);
      await tester.pumpWidget(
        musclesApp(
          ProgressMusclesSection(
            window: musclesWindow,
            snapshots: controller.stream,
            visible: true,
            bodySurface: SurfaceProbe().build,
          ),
        ),
      );
      await tester.pump();
      expect(find.byKey(const Key('progress-muscles-loading')), findsOneWidget);
      expect(
        tester.getSemantics(find.byKey(const Key('progress-muscles-loading'))),
        isSemantics(label: l.progressMusclesLoading),
      );
      expect(find.text('0'), findsNothing);
      expect(find.byKey(const Key('progress-muscles-regions')), findsNothing);
      expect(
        find.byKey(const Key('progress-muscles-unattributed')),
        findsNothing,
      );
      controller.add(ProgressSetsSnapshot.unavailable(musclesWindow));
      await tester.pump();
      await tester.pump();
      expect(
        find.byKey(const Key('progress-muscles-unavailable')),
        findsOneWidget,
      );
      expect(find.text('0'), findsNothing);
      expect(find.byKey(const Key('progress-muscles-regions')), findsNothing);
    });
  });

  group('A12 layout', () {
    final rows = [
      for (var w = 0; w < 26; w++)
        for (final context in const ['press', 'row', 'unknown'])
          musclesRow(
            '$context-$w',
            progressAddWeeks(musclesWindow.lastWeeks(26).first, w),
            context: context,
          ),
    ];
    final conditions = [
      ...layoutConditions,
      for (final width in const [320.0, 412.0])
        (width: width, textScale: 3.0, locale: const Locale('de')),
    ];
    for (final c in conditions) {
      for (final state in const ['data', 'no-attributed', 'empty']) {
        testWidgets('$state at ${describeCondition(c)}', (tester) async {
          tester.view.physicalSize = Size(c.width, 900);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          tester.platformDispatcher.textScaleFactorTestValue = c.textScale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          final snapshot = switch (state) {
            'data' => musclesSnapshot(rows),
            'no-attributed' => musclesSnapshot([
              musclesRow('s', '2026-11-23', context: 'assist'),
            ]),
            _ => musclesSnapshot(const []),
          };
          await pumpMuscles(tester, snapshot, locale: c.locale);
          if (state == 'data') {
            await choosePeriod(tester, 26);
            await tapRegion(tester, WorkloadMuscle.hamstrings);
            expect(openRegion(tester), WorkloadMuscle.hamstrings);
            // Every row's name, bar and count stay inside the row.
            for (final region in WorkloadMuscle.values) {
              final row = tester.getRect(
                find.byKey(ProgressMusclesSection.regionKey(region)),
              );
              for (final part in [
                find.byKey(ValueKey('progress-muscles-count-${region.name}')),
                find.descendant(
                  of: find.byKey(ProgressMusclesSection.regionKey(region)),
                  matching: find.byType(DotBar),
                ),
              ]) {
                final rect = tester.getRect(part);
                expect(row.contains(rect.topLeft), isTrue, reason: '$region');
                expect(
                  rect.right,
                  lessThanOrEqualTo(row.right - 16 + .5),
                  reason: '$region',
                );
              }
            }
          }
          expect(tester.takeException(), isNull);
          expectNoSplitWords(
            tester,
            within: find.byType(ProgressMusclesSection),
            where: '$state ${describeCondition(c)}',
          );
          // The two pairs on the figure never overlap.
          final views = find.byKey(const Key('progress-heatmap-views'));
          if (views.evaluate().isNotEmpty) {
            expect(
              tester
                  .getRect(views)
                  .overlaps(
                    tester.getRect(
                      find.byKey(const Key('progress-muscles-roles')),
                    ),
                  ),
              isFalse,
            );
          }
          if (state != 'empty') {
            await tapKey(tester, const Key('progress-muscles-info'));
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            expectNoSplitWords(
              tester,
              within: find.byKey(const Key('progress-muscles-info-sheet')),
              where: 'sheet $state ${describeCondition(c)}',
            );
            // Every paragraph is shown whole: no line cap, no ellipsis, and
            // the sheet scrolls to its last one.
            const parts = ['source', 'roles', 'overlap', 'shading', 'coverage'];
            for (final part in parts) {
              final paragraph = tester.renderObject<RenderParagraph>(
                find.descendant(
                  of: find.byKey(Key('progress-muscles-info-$part')),
                  matching: find.byType(RichText),
                ),
              );
              expect(paragraph.maxLines, isNull, reason: part);
              expect(paragraph.overflow, TextOverflow.clip, reason: part);
              expect(paragraph.didExceedMaxLines, isFalse, reason: part);
            }
            final sheet = find.byKey(const Key('progress-muscles-info-sheet'));
            await tester.drag(sheet, const Offset(0, -20000));
            await tester.pumpAndSettle();
            final viewport = tester.getRect(sheet);
            final coverage = tester.getRect(
              find.byKey(const Key('progress-muscles-info-coverage')),
            );
            final scroll = tester
                .state<ScrollableState>(
                  find.descendant(of: sheet, matching: find.byType(Scrollable)),
                )
                .position;
            expect(scroll.pixels, scroll.maxScrollExtent);
            expect(
              coverage.bottom,
              inInclusiveRange(viewport.top, viewport.bottom + .5),
              reason: 'the last paragraph ends inside the sheet',
            );
          }
        });
      }
    }
  });
}
