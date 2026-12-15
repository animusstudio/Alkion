import 'dart:async';

import 'package:alkion/data/bodyweight_repository.dart';
import 'package:alkion/data/progress_sets.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/ui/bodyweight_view.dart';
import 'package:alkion/ui/progress_exercise.dart';
import 'package:alkion/ui/progress_muscles.dart';
import 'package:alkion/ui/progress_overview.dart';
import 'package:alkion/ui/progress_period.dart';
import 'package:alkion/ui/progress_screen.dart';
import 'package:alkion/ui/progress_segments.dart';
import 'package:alkion/widgets/text_motion.dart';
import 'package:flutter/material.dart';
import 'dart:ui' as ui;
import 'package:flutter_test/flutter_test.dart';

import '../data/progress_period_bins_test.dart'
    show musclesResolutions, musclesRow, musclesSnapshot, musclesToday;
import 'package:alkion/data/progress_weeks.dart';
import 'package:alkion/widgets/dot_chart.dart';
import '../support/layout_expect.dart';
import '../support/screen_harness.dart';
import 'progress_exercise_fixture.dart';
import 'progress_muscles_test.dart' show SurfaceProbe;

// Monday 2026-11-23: every window ends in the week of 2026-11-23..29.
final _now = DateTime(2026, 11, 23);
final _l = lookupAppLocalizations(const Locale('en'));

Finder _segment(ProgressSection s) =>
    find.byKey(ValueKey('progress-section-${s.name}'));

Future<void> _show(WidgetTester tester, ProgressSection section) async {
  await tester.tap(_segment(section));
  await settleReal(tester, ticks: 10);
}

bool _isSelected(WidgetTester tester, Finder finder) =>
    tester.getSemantics(finder).getSemanticsData().flagsCollection.isSelected ==
    ui.Tristate.isTrue;

/// The one section the IndexedStack shows.
ProgressSection _shown(WidgetTester tester) {
  final shown = [
    if (find.byType(ProgressOverviewSection).evaluate().isNotEmpty)
      ProgressSection.overview,
    if (find.byType(ProgressMusclesSection).evaluate().isNotEmpty)
      ProgressSection.muscles,
    if (find.byType(ProgressExerciseSection).evaluate().isNotEmpty)
      ProgressSection.exercise,
    if (find.byType(BodyweightView).evaluate().isNotEmpty)
      ProgressSection.bodyweight,
  ];
  expect(shown, hasLength(1), reason: 'onstage sections: $shown');
  for (final section in ProgressSection.values) {
    expect(
      _isSelected(tester, _segment(section)),
      section == shown.single,
      reason: '$section selected',
    );
  }
  return shown.single;
}

/// A never-ending, re-listenable snapshot stream that sends [snapshot].
Stream<ProgressSetsSnapshot> _steady(ProgressSetsSnapshot snapshot) =>
    Stream.multi((controller) => controller.add(snapshot));

/// A real store whose first [failures] Progress set watches fail, as a store
/// that is busy or replaced would; later watches read normally.
class _FailingSets extends RealZoneDatabase {
  _FailingSets(super.database, super.zone, {required this.failures});
  int failures;
  int watches = 0;
  @override
  Stream<List<Map<String, dynamic>>> watch(
    String sql, {
    List<Object?> parameters = const [],
  }) {
    if (sql == progressSetsSql) {
      watches++;
      if (failures > 0) {
        failures--;
        return Stream.error(const StoreException('profile_in_use'));
      }
    }
    return super.watch(sql, parameters: parameters);
  }
}

/// A never-ending, re-listenable PR stream with no PRs over [window].
Stream<ProgressPrWeeks> _noPrs(ProgressWindow window) => Stream.multi(
  (controller) =>
      controller.add(ProgressPrWeeks(window: window, counts: const {})),
);

String _scope(WidgetTester tester) => tester
    .widget<Text>(
      find.descendant(
        of: find.byKey(const Key('progress-scope')),
        matching: find.byType(Text),
      ),
    )
    .data!
    .replaceAll('\u00A0', ' ');

int _overviewWeeks(WidgetTester tester) =>
    tester.widget<DotColumns>(find.byType(DotColumns)).values.length;

/// The period option of [weeks] in [owner]'s section: both sections use
/// the same period row and keys.
Finder _periodOption(String owner, int weeks) => find.descendant(
  of: find.byKey(ValueKey('progress-section-body-$owner')),
  matching: find.byKey(ProgressPeriodTabs.optionKey(weeks)),
);

Future<void> _period(WidgetTester tester, String owner, int weeks) async {
  await tester.tap(_periodOption(owner, weeks));
  await settleReal(tester, ticks: 5);
}

/// Whether the Muscles body may show: its `visible`, and its `visibility`
/// listenable when it has one.
bool _musclesVisible(WidgetTester tester) {
  final section = tester.widget<ProgressMusclesSection>(
    find.byType(ProgressMusclesSection, skipOffstage: false),
  );
  return section.visible && (section.visibility?.value ?? true);
}

void main() {
  testWidgets('opens on Overview and reaches every section; a fresh profile '
      'shows a plain empty state in each (A1, A9)', (tester) async {
    final f = ProgressCatalogFixture();
    await f.open(tester);
    setPhone(tester, width: 412);
    await tester.pumpWidget(f.wrap(ProgressScreen(now: _now)));
    await settleReal(tester, ticks: 20);

    final segments = tester.widget<ProgressSegments>(
      find.byType(ProgressSegments).first,
    );
    expect(segments.options.map((o) => o.label), [
      _l.progressSectionOverview,
      _l.progressSectionMuscles,
      _l.progressSectionExercise,
      _l.progressSectionBodyweight,
    ]);
    expect(_shown(tester), ProgressSection.overview);
    expect(find.byKey(const Key('progress-overview-empty')), findsOneWidget);
    expect(find.text('No workouts in the last 12 weeks'), findsOneWidget);
    // Sections are built on first visit.
    expect(
      find.byType(ProgressMusclesSection, skipOffstage: false),
      findsNothing,
    );

    await _show(tester, ProgressSection.muscles);
    expect(_shown(tester), ProgressSection.muscles);
    expect(find.byKey(const Key('progress-muscles-empty')), findsOneWidget);

    await _show(tester, ProgressSection.exercise);
    expect(_shown(tester), ProgressSection.exercise);
    expect(find.byKey(const Key('progress-exercise-empty')), findsOneWidget);

    await _show(tester, ProgressSection.bodyweight);
    expect(_shown(tester), ProgressSection.bodyweight);
    expect(find.text(_l.bodyweightEmpty), findsWidgets);

    await _show(tester, ProgressSection.overview);
    expect(_shown(tester), ProgressSection.overview);
    expect(tester.takeException(), isNull);
    await f.close(tester);
  });

  testWidgets('Today targets open their section and never trap the screen', (
    tester,
  ) async {
    final f = ProgressCatalogFixture();
    await f.open(tester);
    final curl = await f.setup(tester, key: 'neutral_curl');
    final press = await f.setup(tester, key: 'standing_press');
    await f.log(tester, '2026-11-16', [
      fixtureSet(curl, '40'),
      fixtureSet(press, '50'),
    ]);
    setPhone(tester, width: 412);
    Future<void> pump(String? target, int request) async {
      await tester.pumpWidget(
        f.wrap(
          ProgressScreen(
            now: _now,
            initialTarget: target,
            targetRequest: request,
          ),
        ),
      );
      await settleReal(tester, ticks: 20);
    }

    String exerciseName() => tester
        .widget<RevealText>(find.byKey(const Key('progress-exercise-name')))
        .text;

    await pump(curl.exerciseId, 1);
    expect(_shown(tester), ProgressSection.exercise);
    expect(exerciseName(), 'Curl');

    // Away and back: the Exercise section keeps the target's exercise.
    await _show(tester, ProgressSection.overview);
    expect(_shown(tester), ProgressSection.overview);
    await _show(tester, ProgressSection.exercise);
    expect(_shown(tester), ProgressSection.exercise);
    expect(exerciseName(), 'Curl');

    // The same Today row again, while another section shows.
    await _show(tester, ProgressSection.muscles);
    await pump(curl.exerciseId, 2);
    expect(_shown(tester), ProgressSection.exercise);

    // Another exercise target opens on that exercise.
    await pump(press.exerciseId, 3);
    expect(_shown(tester), ProgressSection.exercise);
    expect(exerciseName(), 'Shoulder press');

    // The bodyweight target opens Bodyweight, and the switcher still works.
    await pump(bwId, 4);
    expect(_shown(tester), ProgressSection.bodyweight);
    await _show(tester, ProgressSection.overview);
    expect(_shown(tester), ProgressSection.overview);
    await _show(tester, ProgressSection.exercise);
    expect(_shown(tester), ProgressSection.exercise);
    expect(exerciseName(), 'Shoulder press');
    await _show(tester, ProgressSection.bodyweight);
    expect(_shown(tester), ProgressSection.bodyweight);
    expect(tester.takeException(), isNull);
    await f.close(tester);
  });

  testWidgets('Muscles is visible only while shown on the current tab, and '
      'section choices survive switching', (tester) async {
    final f = ProgressCatalogFixture();
    await f.open(tester);
    final curl = await f.setup(tester, key: 'neutral_curl');
    for (final date in ['2026-10-05', '2026-11-02', '2026-11-16']) {
      await f.log(tester, date, [fixtureSet(curl, '40')]);
    }
    setPhone(tester, width: 412, height: 1600);
    final probe = SurfaceProbe();
    Future<void> pump({bool visible = true}) async {
      await tester.pumpWidget(
        f.wrap(
          ProgressScreen(now: _now, visible: visible, bodySurface: probe.build),
        ),
      );
      await settleReal(tester, ticks: 20);
    }

    await pump();
    // Overview: choose an older week.
    await tester.tap(find.byKey(const Key('progress-overview-weeks')));
    await settleReal(tester, ticks: 3);
    String selectedWeek() => tester
        .widgetList<Text>(
          find.descendant(
            of: find.byKey(const Key('progress-overview-selected-week')),
            matching: find.byType(Text),
          ),
        )
        .map((t) => t.data)
        .join();
    final weekBefore = selectedWeek();
    expect(weekBefore, isNot(contains('23 Nov')));

    await _show(tester, ProgressSection.muscles);
    expect(_musclesVisible(tester), isTrue);
    await _show(tester, ProgressSection.overview);
    expect(_musclesVisible(tester), isFalse);
    expect(selectedWeek(), weekBefore, reason: 'the chosen week is kept');

    await _show(tester, ProgressSection.muscles);
    final period4 = _periodOption('muscles', 4);
    await tester.tap(period4);
    await settleReal(tester, ticks: 5);
    expect(_isSelected(tester, period4), isTrue);

    // The period is shared: Overview shows 4 weeks too.
    await _show(tester, ProgressSection.overview);
    expect(_musclesVisible(tester), isFalse);
    expect(_isSelected(tester, _periodOption('overview', 4)), isTrue);
    await _show(tester, ProgressSection.exercise);
    expect(_musclesVisible(tester), isFalse);
    await _show(tester, ProgressSection.bodyweight);
    expect(_musclesVisible(tester), isFalse);

    await _show(tester, ProgressSection.muscles);
    expect(_musclesVisible(tester), isTrue);
    expect(_isSelected(tester, period4), isTrue, reason: 'period kept');

    // Another shell tab shows: Muscles stays selected but is not visible.
    // (The synthetic catalog attributes no region, so no body is drawn here;
    // the attributed-body test below covers the mount.)
    await pump(visible: false);
    expect(_shown(tester), ProgressSection.muscles);
    expect(_musclesVisible(tester), isFalse);
    await pump();
    expect(_musclesVisible(tester), isTrue);
    expect(_isSelected(tester, period4), isTrue);
    expect(tester.takeException(), isNull);
    await f.close(tester);
  });

  testWidgets('a title and a scope line name what is on screen, and the '
      'scope follows the period (A4)', (tester) async {
    final f = ProgressCatalogFixture();
    await f.open(tester);
    setPhone(tester, width: 412);
    final rows = [musclesRow('p1', '2026-11-16')];
    await tester.pumpWidget(
      f.wrap(
        ProgressScreen(
          now: _now,
          bodySurface: SurfaceProbe().build,
          watchSnapshots: (w) =>
              _steady(ProgressSetsSnapshot.ready(window: w, rows: rows)),
          watchPrWeeks: _noPrs,
        ),
      ),
    );
    await settleReal(tester, ticks: 10);
    expect(find.text('Progress'), findsOneWidget);
    // Monday 7 September to Sunday 29 November.
    expect(_scope(tester), 'Last 12 weeks · 7 Sep – 29 Nov');
    await _period(tester, 'overview', 4);
    expect(_scope(tester), 'Last 4 weeks · 2 Nov – 29 Nov');
    await _show(tester, ProgressSection.muscles);
    expect(_scope(tester), 'Last 4 weeks · 2 Nov – 29 Nov');
    await _period(tester, 'muscles', 26);
    expect(_scope(tester), 'Last 26 weeks · 1 Jun – 29 Nov');
    await _show(tester, ProgressSection.exercise);
    expect(_scope(tester), 'All time');
    await _show(tester, ProgressSection.bodyweight);
    expect(_scope(tester), 'All time');
    await _show(tester, ProgressSection.overview);
    expect(_scope(tester), 'Last 26 weeks · 1 Jun – 29 Nov');
    expect(tester.takeException(), isNull);
    await f.close(tester);
  });

  testWidgets('Overview and Muscles share one period, 12 by default; only '
      '52 weeks reads wider, and what is shown stays while it loads (A5)', (
    tester,
  ) async {
    final f = ProgressCatalogFixture();
    await f.open(tester);
    setPhone(tester, width: 412, height: 1600);
    final windows = <ProgressWindow>[], prWindows = <ProgressWindow>[];
    final wide = StreamController<ProgressSetsSnapshot>.broadcast();
    addTearDown(wide.close);
    final rows = [
      musclesRow('p1', '2026-11-16'),
      // Inside 52 weeks, outside 26.
      musclesRow('p-old', '2026-02-02', session: 'old'),
    ];
    ProgressSetsSnapshot ready(ProgressWindow w) => ProgressSetsSnapshot.ready(
      window: w,
      rows: [
        for (final row in rows)
          if (w.contains(row.day)) row,
      ],
      recorded: musclesResolutions,
    );
    await tester.pumpWidget(
      f.wrap(
        ProgressScreen(
          now: _now,
          bodySurface: SurfaceProbe().build,
          watchSnapshots: (w) {
            windows.add(w);
            return w.weekCount == progressMaxWeeks
                ? wide.stream
                : _steady(ready(w));
          },
          watchPrWeeks: (w) {
            prWindows.add(w);
            return _noPrs(w);
          },
        ),
      ),
    );
    await settleReal(tester, ticks: 10);
    // Default: 12 weeks over the 26-week read.
    expect(windows.map((w) => w.weekCount), [progressReadWeeks]);
    expect(prWindows, windows);
    expect(_overviewWeeks(tester), 12);
    expect(_isSelected(tester, _periodOption('overview', 12)), isTrue);

    // Overview to Muscles, and back: one period, no new read.
    await _period(tester, 'overview', 26);
    expect(_overviewWeeks(tester), 26);
    await _show(tester, ProgressSection.muscles);
    final muscles26 = _periodOption('muscles', 26);
    expect(_isSelected(tester, muscles26), isTrue);
    await _period(tester, 'muscles', 4);
    await _show(tester, ProgressSection.overview);
    expect(_isSelected(tester, _periodOption('overview', 4)), isTrue);
    expect(_overviewWeeks(tester), 4);
    expect(windows, hasLength(1));

    // 52 weeks: one wider read ending in the same week. Until it arrives
    // the 4 weeks stay on screen, with no loading state.
    await _period(tester, 'overview', 52);
    expect(windows.map((w) => w.weekCount), [26, 52]);
    expect(windows.last.lastWeek, windows.first.lastWeek);
    expect(prWindows, windows);
    expect(_isSelected(tester, _periodOption('overview', 52)), isTrue);
    expect(_overviewWeeks(tester), 4);
    expect(find.byKey(const Key('progress-overview-loading')), findsNothing);
    expect(_scope(tester), startsWith('Last 4 weeks'));

    wide.add(ready(windows.last));
    await settleReal(tester, ticks: 5);
    expect(_overviewWeeks(tester), 52);
    // Across New Year both dates name their year.
    expect(_scope(tester), 'Last 52 weeks · 1 Dec 2025 – 29 Nov 2026');
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('progress-overview-tile-workouts')),
        matching: find.text('2'),
      ),
      findsOneWidget,
      reason: 'the older workout is counted',
    );
    // Muscles follows, over the same read.
    await _show(tester, ProgressSection.muscles);
    expect(_isSelected(tester, _periodOption('muscles', 52)), isTrue);
    expect(
      find.byKey(const ValueKey('progress-muscles-week-51')),
      findsOneWidget,
    );

    // Shorter again: no new read.
    await _period(tester, 'muscles', 12);
    await _show(tester, ProgressSection.overview);
    expect(_overviewWeeks(tester), 12);
    expect(windows, hasLength(2));
    expect(tester.takeException(), isNull);
    await f.close(tester);
  });

  testWidgets('a failed wider read shows the unavailable state; the next '
      'period choice reads again, the shorter one over the default read (A5)', (
    tester,
  ) async {
    final f = ProgressCatalogFixture();
    await f.open(tester);
    setPhone(tester, width: 412);
    final windows = <ProgressWindow>[];
    ProgressSetsSnapshot ready(ProgressWindow w) => ProgressSetsSnapshot.ready(
      window: w,
      rows: [musclesRow('p1', '2026-11-16')],
    );
    await tester.pumpWidget(
      f.wrap(
        ProgressScreen(
          now: _now,
          watchSnapshots: (w) {
            windows.add(w);
            // The first wider read fails as the store's watch does
            // (unavailable, then the stream ends); any later one arrives.
            final firstWide =
                w.weekCount == progressMaxWeeks &&
                windows.where((r) => r.weekCount == progressMaxWeeks).length ==
                    1;
            if (!firstWide) return _steady(ready(w));
            return Stream.multi(
              (c) => c
                ..add(ProgressSetsSnapshot.unavailable(w))
                ..close(),
            );
          },
          watchPrWeeks: _noPrs,
        ),
      ),
    );
    await settleReal(tester, ticks: 10);
    await _period(tester, 'overview', 52);
    expect(
      find.byKey(const Key('progress-overview-unavailable')),
      findsOneWidget,
    );
    expect(find.byType(DotColumns), findsNothing);
    expect(_scope(tester), startsWith('Last 52 weeks'));

    // 12 weeks: the tap is the retry, over the default read the user had.
    await _period(tester, 'overview', 12);
    expect(windows.map((w) => w.weekCount), [26, 52, 26]);
    expect(
      find.byKey(const Key('progress-overview-unavailable')),
      findsNothing,
    );
    expect(_overviewWeeks(tester), 12);
    expect(_scope(tester), startsWith('Last 12 weeks'));

    // 52 again reads again, and this time it arrives.
    await _period(tester, 'overview', 52);
    expect(windows.map((w) => w.weekCount), [26, 52, 26, 52]);
    expect(_overviewWeeks(tester), 52);
    expect(_scope(tester), startsWith('Last 52 weeks'));
    expect(tester.takeException(), isNull);
    await f.close(tester);
  });

  testWidgets('a failed PR read is read again on the next period choice', (
    tester,
  ) async {
    final f = ProgressCatalogFixture();
    await f.open(tester);
    setPhone(tester, width: 412, height: 1600);
    final prWindows = <ProgressWindow>[];
    await tester.pumpWidget(
      f.wrap(
        ProgressScreen(
          now: _now,
          watchSnapshots: (w) => _steady(
            ProgressSetsSnapshot.ready(
              window: w,
              rows: [musclesRow('p1', '2026-11-16')],
            ),
          ),
          watchPrWeeks: (w) {
            prWindows.add(w);
            if (prWindows.length == 1) {
              return Stream.multi(
                (c) => c.addError(const StoreException('profile_in_use')),
              );
            }
            return Stream.multi(
              (c) => c.add(
                ProgressPrWeeks(window: w, counts: const {'2026-11-16': 1}),
              ),
            );
          },
        ),
      ),
    );
    await settleReal(tester, ticks: 10);
    Finder prTile(String text) => find.descendant(
      of: find.byKey(const ValueKey('progress-overview-tile-prs')),
      matching: find.text(text),
    );
    expect(prTile('—'), findsOneWidget);
    await _period(tester, 'overview', 4);
    expect(prWindows, hasLength(2));
    expect(prWindows.last, prWindows.first, reason: 'the same window');
    expect(prTile('1'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await f.close(tester);
  });

  testWidgets('tapping the chosen period again retries a failed read: the '
      'snapshots, then the PR weeks alone', (tester) async {
    final f = ProgressCatalogFixture();
    await f.open(tester);
    setPhone(tester, width: 412, height: 1600);
    final windows = <ProgressWindow>[], prWindows = <ProgressWindow>[];
    await tester.pumpWidget(
      f.wrap(
        ProgressScreen(
          now: _now,
          watchSnapshots: (w) {
            windows.add(w);
            // The default read fails as the store's watch does.
            if (windows.length == 1) {
              return Stream.multi(
                (c) => c
                  ..add(ProgressSetsSnapshot.unavailable(w))
                  ..close(),
              );
            }
            return _steady(
              ProgressSetsSnapshot.ready(
                window: w,
                rows: [musclesRow('p1', '2026-11-16')],
              ),
            );
          },
          watchPrWeeks: (w) {
            prWindows.add(w);
            // The first two PR reads fail.
            if (prWindows.length <= 2) {
              return Stream.multi(
                (c) => c.addError(const StoreException('profile_in_use')),
              );
            }
            return Stream.multi(
              (c) => c.add(
                ProgressPrWeeks(window: w, counts: const {'2026-11-16': 1}),
              ),
            );
          },
        ),
      ),
    );
    await settleReal(tester, ticks: 10);
    expect(
      find.byKey(const Key('progress-overview-unavailable')),
      findsOneWidget,
    );
    expect(
      _isSelected(tester, find.byKey(ProgressPeriodTabs.optionKey(12))),
      isTrue,
    );
    Finder prTile(String text) => find.descendant(
      of: find.byKey(const ValueKey('progress-overview-tile-prs')),
      matching: find.text(text),
    );

    // 12 again: the snapshots are read again (and the PR weeks with them).
    await _period(tester, 'overview', 12);
    expect(windows, hasLength(2));
    expect(_overviewWeeks(tester), 12);
    expect(prWindows, hasLength(2));
    expect(prTile('—'), findsOneWidget);

    // 12 again: only the failed PR weeks are read again.
    await _period(tester, 'overview', 12);
    expect(windows, hasLength(2));
    expect(prWindows, hasLength(3));
    expect(prTile('1'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await f.close(tester);
  });

  testWidgets('tapping the chosen period again in a healthy state reads '
      'nothing and keeps the selected week', (tester) async {
    final f = ProgressCatalogFixture();
    await f.open(tester);
    setPhone(tester, width: 412, height: 1600);
    final windows = <ProgressWindow>[], prWindows = <ProgressWindow>[];
    await tester.pumpWidget(
      f.wrap(
        ProgressScreen(
          now: _now,
          watchSnapshots: (w) {
            windows.add(w);
            return _steady(
              ProgressSetsSnapshot.ready(
                window: w,
                rows: [musclesRow('p1', '2026-11-16')],
              ),
            );
          },
          watchPrWeeks: (w) {
            prWindows.add(w);
            return _noPrs(w);
          },
        ),
      ),
    );
    await settleReal(tester, ticks: 10);
    await tester.tap(
      find.byKey(const ValueKey('progress-overview-week-5')),
      warnIfMissed: false,
    );
    await settleReal(tester, ticks: 3);
    expect(tester.widget<DotColumns>(find.byType(DotColumns)).selected, 5);
    await _period(tester, 'overview', 12);
    expect(windows, hasLength(1));
    expect(prWindows, hasLength(1));
    expect(tester.widget<DotColumns>(find.byType(DotColumns)).selected, 5);
    expect(tester.takeException(), isNull);
    await f.close(tester);
  });

  testWidgets('nothing is built or read until Progress is first shown, and '
      'a later week moves the window when it is shown again', (tester) async {
    final f = ProgressCatalogFixture();
    await f.open(tester);
    setPhone(tester, width: 412);
    var now = DateTime(2026, 11, 22, 23, 30); // Sunday.
    final windows = <ProgressWindow>[];
    Stream<ProgressSetsSnapshot> watch(ProgressWindow window) {
      windows.add(window);
      return _steady(ProgressSetsSnapshot.ready(window: window, rows: []));
    }

    Future<void> pump({bool visible = true}) async {
      await tester.pumpWidget(
        f.wrap(
          ProgressScreen(
            clock: () => now,
            visible: visible,
            watchSnapshots: watch,
          ),
        ),
      );
      await settleReal(tester, ticks: 10);
    }

    // The shell builds every tab at launch: Progress stays empty.
    await pump(visible: false);
    for (final type in [
      ProgressOverviewSection,
      ProgressMusclesSection,
      ProgressExerciseSection,
      BodyweightView,
    ]) {
      expect(find.byType(type, skipOffstage: false), findsNothing);
    }
    expect(windows, isEmpty);

    await pump();
    expect(_shown(tester), ProgressSection.overview);
    expect(find.byKey(const Key('progress-overview-empty')), findsOneWidget);
    expect(windows.map((w) => w.lastWeek), ['2026-11-16']);

    // Shown again in the same week: the same window and stream.
    now = DateTime(2026, 11, 22, 23, 59);
    await pump(visible: false);
    await pump();
    expect(windows, hasLength(1));

    // Monday: nothing moves while hidden; shown, the window does.
    now = DateTime(2026, 11, 23, 0, 5);
    await pump(visible: false);
    expect(windows, hasLength(1));
    await pump();
    expect(windows.map((w) => w.lastWeek), ['2026-11-16', '2026-11-23']);
    expect(
      tester
          .widget<ProgressOverviewSection>(find.byType(ProgressOverviewSection))
          .source!
          .window
          .lastWeek,
      '2026-11-23',
    );
    expect(find.byKey(const Key('progress-overview-empty')), findsOneWidget);

    // Muscles shares that window and stream.
    await _show(tester, ProgressSection.muscles);
    expect(windows, hasLength(2));
    expect(
      tester
          .widget<ProgressMusclesSection>(find.byType(ProgressMusclesSection))
          .window!
          .lastWeek,
      '2026-11-23',
    );
    expect(find.byKey(const Key('progress-muscles-empty')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await f.close(tester);
  });

  testWidgets('a kept section is rebuilt when Progress is shown again on a new '
      'day, and kept on the same day', (tester) async {
    final f = ProgressCatalogFixture();
    await f.open(tester);
    setPhone(tester, width: 412);
    var now = DateTime(2026, 11, 24, 9); // Tuesday.
    final visible = ValueNotifier<bool>(true);
    addTearDown(visible.dispose);
    final windows = <ProgressWindow>[];
    await tester.pumpWidget(
      f.wrap(
        ProgressScreen(
          clock: () => now,
          visibility: visible,
          watchSnapshots: (window) {
            windows.add(window);
            return _steady(
              ProgressSetsSnapshot.ready(window: window, rows: []),
            );
          },
        ),
      ),
    );
    await settleReal(tester, ticks: 10);
    ProgressOverviewSection overview() =>
        tester.widget(find.byType(ProgressOverviewSection));
    final first = overview();

    // Later the same day: the held section is the same widget.
    visible.value = false;
    now = DateTime(2026, 11, 24, 18);
    await settleReal(tester, ticks: 5);
    visible.value = true;
    await settleReal(tester, ticks: 5);
    expect(identical(overview(), first), isTrue);

    // The next day, still in that week: the window stays and the section
    // is built again for the new day.
    visible.value = false;
    now = DateTime(2026, 11, 25, 7);
    await settleReal(tester, ticks: 5);
    expect(identical(overview(), first), isTrue);
    visible.value = true;
    await settleReal(tester, ticks: 5);
    expect(windows, hasLength(1));
    expect(identical(overview(), first), isFalse);
    expect(overview().source, same(first.source));
    expect(tester.takeException(), isNull);
    await f.close(tester);
  });

  testWidgets('a Today target that arrives while Progress is hidden opens its '
      'section when shown, and builds nothing else', (tester) async {
    final f = ProgressCatalogFixture();
    await f.open(tester);
    final curl = await f.setup(tester, key: 'neutral_curl');
    setPhone(tester, width: 412);
    var watches = 0;
    Future<void> pump(
      String? target,
      int request, {
      bool visible = true,
    }) async {
      await tester.pumpWidget(
        f.wrap(
          ProgressScreen(
            now: _now,
            initialTarget: target,
            targetRequest: request,
            visible: visible,
            watchSnapshots: (window) {
              watches++;
              return _steady(
                ProgressSetsSnapshot.ready(window: window, rows: []),
              );
            },
          ),
        ),
      );
      await settleReal(tester, ticks: 10);
    }

    await pump(null, 0, visible: false);
    await pump(bwId, 1, visible: false);
    expect(find.byType(BodyweightView, skipOffstage: false), findsNothing);
    await pump(bwId, 1);
    expect(_shown(tester), ProgressSection.bodyweight);
    expect(
      find.byType(ProgressOverviewSection, skipOffstage: false),
      findsNothing,
    );
    expect(watches, 0, reason: 'Bodyweight reads no set snapshots');

    // The tab is left, then a Today exercise row opens it again.
    await pump(bwId, 1, visible: false);
    await pump(curl.exerciseId, 2, visible: false);
    await pump(curl.exerciseId, 2);
    expect(_shown(tester), ProgressSection.exercise);
    // The same row again while shown, then the switcher still works.
    await _show(tester, ProgressSection.overview);
    await pump(curl.exerciseId, 3);
    expect(_shown(tester), ProgressSection.exercise);
    await _show(tester, ProgressSection.overview);
    expect(_shown(tester), ProgressSection.overview);
    expect(watches, 1);
    expect(tester.takeException(), isNull);
    await f.close(tester);
  });

  testWidgets('an unavailable read is retried when Overview or Muscles is '
      'shown again, and a recovered store is read (F1)', (tester) async {
    final f = ProgressCatalogFixture();
    await f.open(tester);
    final curl = await f.setup(tester, key: 'neutral_curl');
    await f.log(tester, '2026-11-16', [fixtureSet(curl, '40')]);
    final db = _FailingSets(f.runtime.store, f.zone, failures: 2);
    setPhone(tester, width: 412, height: 1600);
    Future<void> pump({bool visible = true}) async {
      await tester.pumpWidget(
        f.wrap(
          ProgressScreen(now: _now, visible: visible),
          db: db,
        ),
      );
      await settleReal(tester, ticks: 20);
    }

    const overviewUnavailable = Key('progress-overview-unavailable');
    await pump();
    expect(find.byKey(overviewUnavailable), findsOneWidget);
    expect(db.watches, 1);

    // Shown again after another tab: read again (and it fails again).
    await pump(visible: false);
    expect(db.watches, 1, reason: 'no read while hidden');
    await pump();
    expect(db.watches, 2);
    expect(find.byKey(overviewUnavailable), findsOneWidget);

    // Muscles shown: read again; the store has recovered.
    await _show(tester, ProgressSection.muscles);
    expect(db.watches, 3);
    expect(find.byKey(const Key('progress-muscles-unavailable')), findsNothing);
    expect(
      find.byWidgetPredicate(
        (w) =>
            w.key == const Key('progress-muscles-regions') ||
            w.key == const Key('progress-muscles-no-attributed'),
      ),
      findsOneWidget,
    );

    // Overview shares the recovered stream: no further read.
    await _show(tester, ProgressSection.overview);
    expect(find.byKey(overviewUnavailable), findsNothing);
    expect(find.byKey(const Key('progress-overview-weeks')), findsOneWidget);
    await _show(tester, ProgressSection.muscles);
    expect(db.watches, 3);
    expect(tester.takeException(), isNull);
    await f.close(tester);
  });

  testWidgets('the attributed Muscles body is mounted only while Muscles '
      'shows on the visible tab (F6)', (tester) async {
    final f = ProgressCatalogFixture();
    await f.open(tester);
    setPhone(tester, width: 412, height: 1600);
    final probe = SurfaceProbe();
    // Press sets: primary chest and triceps are attributed.
    final snapshot = musclesSnapshot([
      musclesRow('p1', '2026-11-23'),
      musclesRow('p2', '2026-11-16'),
    ]);
    Future<void> pump({bool visible = true}) async {
      await tester.pumpWidget(
        f.wrap(
          ProgressScreen(
            clock: () => musclesToday,
            visible: visible,
            bodySurface: probe.build,
            watchSnapshots: (_) => _steady(snapshot),
          ),
        ),
      );
      await settleReal(tester, ticks: 10);
    }

    final body = find.byKey(const Key('stub-body'), skipOffstage: false);
    final hidden = find.byKey(
      const Key('progress-heatmap-hidden'),
      skipOffstage: false,
    );
    await pump();
    expect(_shown(tester), ProgressSection.overview);
    expect(body, findsNothing);
    expect(probe.builds, 0);

    await _show(tester, ProgressSection.muscles);
    expect(find.byKey(const Key('progress-heatmap')), findsOneWidget);
    expect(body, findsOneWidget);
    expect(hidden, findsNothing);
    expect(probe.builds, greaterThan(0));

    for (final other in [
      ProgressSection.overview,
      ProgressSection.exercise,
      ProgressSection.bodyweight,
    ]) {
      await _show(tester, other);
      expect(body, findsNothing, reason: '$other');
      expect(hidden, findsOneWidget, reason: '$other');
    }

    await _show(tester, ProgressSection.muscles);
    expect(body, findsOneWidget);
    expect(hidden, findsNothing);

    // Another shell tab: Muscles stays selected, its body is unmounted.
    await pump(visible: false);
    expect(body, findsNothing);
    expect(hidden, findsOneWidget);
    final hiddenBuilds = probe.builds;
    await pump();
    expect(body, findsOneWidget);
    expect(hidden, findsNothing);
    expect(probe.builds, greaterThan(hiddenBuilds));
    expect(tester.takeException(), isNull);
    await f.close(tester);
  });

  group('A10 layout', () {
    for (final c in [
      ...layoutConditions,
      (width: 320.0, textScale: 2.0, locale: const Locale('es')),
    ]) {
      final name = describeCondition(c);
      testWidgets('every section holds at $name', (tester) async {
        final f = ProgressCatalogFixture();
        await f.open(tester);
        final curl = await f.setup(tester, key: 'neutral_curl');
        final long = await f.setup(
          tester,
          key: 'preacher_neutral_curl',
          setupId: 'long-setup',
          nickname: longExercise2,
        );
        final custom = await f.setup(tester, customName: longExercise);
        for (final (i, date) in const [
          '2026-09-28',
          '2026-10-19',
          '2026-11-09',
          '2026-11-23',
        ].indexed) {
          await f.log(tester, date, [
            fixtureSet(curl, '${40 + i * 2.5}', reps: '${8 + i}'),
            fixtureSet(long, '1022.75'),
            fixtureSet(custom, '${140 + i}'),
          ]);
        }
        await tester.runAsync(() async {
          final bw = BodyweightRepository.local(f.database);
          await bw.logBodyweight(dateIso: '2026-11-20', kg: 81.4);
          await bw.logBodyweight(dateIso: '2026-11-22', kg: 80.9);
        });
        setPhone(tester, width: c.width, textScale: c.textScale);
        await tester.pumpWidget(
          f.wrap(
            ProgressScreen(now: _now, bodySurface: SurfaceProbe().build),
            locale: c.locale,
          ),
        );
        await settleReal(tester, ticks: 20);
        final switcher = find.byKey(const Key('progress-sections'));
        for (final section in ProgressSection.values) {
          await _show(tester, section);
          expect(_shown(tester), section);
          final where = 'Progress ${section.name} $name';
          expectNoSplitWords(tester, within: switcher, where: where);
          // The title and scope line stay compact at any text size (A4).
          final header = find.byKey(const Key('progress-header'));
          expectNoSplitWords(tester, within: header, where: where);
          expect(tester.getSize(header).height, lessThan(130), reason: where);
          // Every segment is a whole 48 dp target inside the gutters.
          for (final s in ProgressSection.values) {
            final rect = tester.getRect(_segment(s));
            expect(rect.height, greaterThanOrEqualTo(48), reason: where);
            expect(rect.left, greaterThanOrEqualTo(15.9), reason: where);
            expect(rect.right, lessThanOrEqualTo(c.width - 15.9));
          }
          await expectLayoutHoldsWhileScrolling(
            tester,
            find.byKey(ValueKey('progress-section-body-${section.name}')),
            where,
          );
        }
        // The longest scope line: 52 weeks across New Year names both years.
        await _show(tester, ProgressSection.overview);
        await _period(tester, 'overview', 52);
        await settleReal(tester, ticks: 10);
        expect(_scope(tester), contains('2025'));
        final header = find.byKey(const Key('progress-header'));
        final where = 'Progress 52 weeks $name';
        expectNoSplitWords(tester, within: header, where: where);
        expect(tester.getSize(header).height, lessThan(130), reason: where);
        await f.close(tester);
      });
    }
  });
}
