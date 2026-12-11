import 'dart:async';

import 'package:alkion/data/body_workload.dart';
import 'package:alkion/data/progress_sets.dart';
import 'package:alkion/data/progress_weeks.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/ui/progress_heatmap.dart';
import 'package:alkion/ui/progress_muscles.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import '../data/progress_period_bins_test.dart'
    show musclesRow, musclesSnapshot, musclesWarmup, musclesWindow;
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
          padding: const EdgeInsets.all(16),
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
}) async {
  final p = probe ?? SurfaceProbe();
  await tester.pumpWidget(
    musclesApp(
      ProgressMusclesSection(
        window: musclesWindow,
        snapshots: Stream.value(snapshot),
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
  await tester.pump(const Duration(milliseconds: 600));
}

String textOf(WidgetTester tester, Key key) {
  final widget = tester.widget(
    find.descendant(of: find.byKey(key), matching: find.byType(Text)).first,
  );
  return (widget as Text).data ?? widget.textSpan!.toPlainText();
}

int chipCount(WidgetTester tester, WorkloadMuscle region) => int.parse(
  tester
      .widget<Text>(
        find.byKey(ValueKey('progress-muscles-count-${region.name}')),
      )
      .data!,
);

int barCount() => find
    .byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith(
            'progress-muscles-bar-',
          ),
    )
    .evaluate()
    .length;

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

void main() {
  setUpAll(() async {
    await initializeDateFormatting();
    await preloadAppFonts();
  });

  group('A3 weekly sets per region', () {
    testWidgets('13-region chooser; the busiest region is chosen first and a '
        'tap chooses another', (tester) async {
      await pumpMuscles(tester, mixed());
      for (final region in WorkloadMuscle.values) {
        expect(
          find.byKey(ValueKey('progress-muscles-region-${region.name}')),
          findsOneWidget,
        );
      }
      // 12 weeks by default: p1, p2, p3, p-old on chest.
      expect(
        textOf(tester, const Key('progress-muscles-region-period')),
        'Chest: 4 sets in 12 weeks',
      );
      expect(barCount(), 12);
      await tapKey(tester, const ValueKey('progress-muscles-region-back'));
      expect(
        textOf(tester, const Key('progress-muscles-region-period')),
        'Back: 1 set in 12 weeks',
      );
      expect(
        textOf(tester, const Key('progress-muscles-selected-week')),
        'Week of 23 Nov: 1 set',
      );
    });

    testWidgets('the period switches between 4, 12, 26 and 52 weeks', (
      tester,
    ) async {
      await pumpMuscles(tester, mixed());
      final expected = {4: 3, 12: 4, 26: 5, 52: 5};
      for (final weeks in progressPeriods) {
        await tapKey(tester, ValueKey('progress-muscles-period-$weeks'));
        expect(barCount(), weeks);
        expect(
          textOf(tester, const Key('progress-muscles-region-period')),
          'Chest: ${expected[weeks]} sets in $weeks weeks',
        );
        expect(chipCount(tester, WorkloadMuscle.chest), expected[weeks]);
      }
      // Selecting a week reads its exact count.
      await tapKey(tester, const ValueKey('progress-muscles-period-4'));
      await tapKey(tester, const ValueKey('progress-muscles-bar-2'));
      expect(
        textOf(tester, const Key('progress-muscles-selected-week')),
        'Week of 16 Nov: 1 set',
      );
      await tapKey(tester, const ValueKey('progress-muscles-bar-3'));
      expect(
        textOf(tester, const Key('progress-muscles-selected-week')),
        'Week of 23 Nov: 2 sets',
      );
    });

    testWidgets('primary is the default; all roles adds secondary sets', (
      tester,
    ) async {
      await pumpMuscles(tester, mixed());
      expect(chipCount(tester, WorkloadMuscle.shoulders), 0);
      expect(
        tester.getSemantics(
          find.byKey(const ValueKey('progress-muscles-role-primary')),
        ),
        isSemantics(isSelected: true),
      );
      await tapKey(tester, const ValueKey('progress-muscles-role-any'));
      expect(chipCount(tester, WorkloadMuscle.shoulders), 4);
      expect(chipCount(tester, WorkloadMuscle.chest), 4);
      await tapKey(tester, const ValueKey('progress-muscles-region-shoulders'));
      expect(
        textOf(tester, const Key('progress-muscles-region-period')),
        'Shoulders: 4 sets in 12 weeks',
      );
    });

    testWidgets('warm-ups never count', (tester) async {
      await pumpMuscles(tester, mixed());
      // Three warm-ups exist in the period; none is a counted set.
      await tapKey(tester, const ValueKey('progress-muscles-period-4'));
      expect(chipCount(tester, WorkloadMuscle.chest), 3);
      expect(
        textOf(tester, const Key('progress-muscles-coverage')),
        'Muscle coverage is partial. 1 set in this period is not attributed '
        'to a muscle in this view.',
      );
    });

    testWidgets('the coverage line gives the per-view unattributed count', (
      tester,
    ) async {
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
      expect(
        textOf(tester, const Key('progress-muscles-coverage')),
        'Muscle coverage is partial. 4 sets in this period are not attributed '
        'to a muscle in this view.',
      );
      await tapKey(tester, const ValueKey('progress-muscles-role-any'));
      expect(
        textOf(tester, const Key('progress-muscles-coverage')),
        'Muscle coverage is partial. 2 sets in this period are not attributed '
        'to a muscle in this view.',
      );
    });

    testWidgets('full attribution still says coverage is partial; the source '
        'is labelled', (tester) async {
      await pumpMuscles(
        tester,
        musclesSnapshot([musclesRow('p', '2026-11-23')]),
      );
      expect(
        textOf(tester, const Key('progress-muscles-coverage')),
        startsWith('Muscle coverage is partial.'),
      );
      expect(
        textOf(tester, const Key('progress-muscles-source')),
        contains("Today's weekly volume"),
      );
    });
  });

  group('A5 shared sets', () {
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
      expect(chipCount(tester, WorkloadMuscle.chest), 3);
      expect(chipCount(tester, WorkloadMuscle.triceps), 3);
      await tapKey(tester, const ValueKey('progress-muscles-region-triceps'));
      expect(
        textOf(tester, const Key('progress-muscles-region-period')),
        'Triceps: 3 sets in 12 weeks',
      );
      // Chest and triceps share all three sets: nothing shows six.
      expect(find.textContaining(RegExp(r'(?<!\d)6(?!\d)')), findsNothing);
      expect(find.textContaining('3'), findsWidgets);
      expect(
        find.byKey(const Key('progress-muscles-shared-note')),
        findsOneWidget,
      );
    });
  });

  group('A9 and read states', () {
    testWidgets('a fresh profile shows a plain empty state', (tester) async {
      final probe = await pumpMuscles(tester, musclesSnapshot(const []));
      expect(find.byKey(const Key('progress-muscles-empty')), findsOneWidget);
      expect(find.byKey(const Key('progress-heatmap')), findsNothing);
      expect(find.byKey(const Key('progress-muscles-chart')), findsNothing);
      expect(find.byKey(const Key('progress-muscles-coverage')), findsNothing);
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
      await tapKey(tester, const ValueKey('progress-muscles-period-26'));
      expect(find.byKey(const Key('progress-muscles-chart')), findsOneWidget);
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
      expect(find.text('0'), findsNothing);
      controller.add(ProgressSetsSnapshot.unavailable(musclesWindow));
      await tester.pump();
      await tester.pump();
      expect(
        find.byKey(const Key('progress-muscles-unavailable')),
        findsOneWidget,
      );
    });
  });

  group('A10 layout', () {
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
            await tapKey(tester, const ValueKey('progress-muscles-period-26'));
            await tapKey(
              tester,
              const ValueKey('progress-muscles-region-hamstrings'),
            );
          }
          expect(tester.takeException(), isNull);
          expectNoSplitWords(
            tester,
            within: find.byType(ProgressMusclesSection),
            where: '$state ${describeCondition(c)}',
          );
        });
      }
    }
  });
}
