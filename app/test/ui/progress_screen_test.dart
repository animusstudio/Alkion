import 'dart:async';

import 'package:alkion/data/bodyweight_repository.dart';
import 'package:alkion/data/progress_sets.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/ui/bodyweight_view.dart';
import 'package:alkion/ui/progress_exercise.dart';
import 'package:alkion/ui/progress_muscles.dart';
import 'package:alkion/ui/progress_overview.dart';
import 'package:alkion/ui/progress_screen.dart';
import 'package:alkion/ui/progress_segments.dart';
import 'package:flutter/material.dart';
import 'dart:ui' as ui;
import 'package:flutter_test/flutter_test.dart';

import '../data/progress_period_bins_test.dart'
    show musclesRow, musclesSnapshot, musclesToday;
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

bool _musclesVisible(WidgetTester tester) => tester
    .widget<ProgressMusclesSection>(
      find.byType(ProgressMusclesSection, skipOffstage: false),
    )
    .visible;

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
    expect(find.text('No sessions in the last 12 weeks'), findsOneWidget);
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

    String selectorTitle() => tester
        .widgetList<Text>(
          find.descendant(
            of: find.byKey(const Key('progress-exercise-selector')),
            matching: find.byType(Text),
          ),
        )
        .map((t) => t.data ?? '')
        .join(' | ');

    await pump(curl.exerciseId, 1);
    expect(_shown(tester), ProgressSection.exercise);
    expect(selectorTitle(), contains('Neutral'));

    // Away and back: the Exercise section keeps the target's setup.
    await _show(tester, ProgressSection.overview);
    expect(_shown(tester), ProgressSection.overview);
    await _show(tester, ProgressSection.exercise);
    expect(_shown(tester), ProgressSection.exercise);
    expect(selectorTitle(), contains('Neutral'));

    // The same Today row again, while another section shows.
    await _show(tester, ProgressSection.muscles);
    await pump(curl.exerciseId, 2);
    expect(_shown(tester), ProgressSection.exercise);

    // Another exercise target opens on that exercise.
    await pump(press.exerciseId, 3);
    expect(_shown(tester), ProgressSection.exercise);
    expect(selectorTitle(), isNot(contains('Neutral')));

    // The bodyweight target opens Bodyweight, and the switcher still works.
    await pump(bwId, 4);
    expect(_shown(tester), ProgressSection.bodyweight);
    await _show(tester, ProgressSection.overview);
    expect(_shown(tester), ProgressSection.overview);
    await _show(tester, ProgressSection.exercise);
    expect(_shown(tester), ProgressSection.exercise);
    expect(selectorTitle(), isNot(contains('Neutral')));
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
    final weekBefore = tester
        .widgetList<Text>(
          find.descendant(
            of: find.byKey(const Key('progress-overview-selected-week')),
            matching: find.byType(Text),
          ),
        )
        .map((t) => t.data)
        .join();
    expect(weekBefore, isNot(contains('23 Nov')));

    await _show(tester, ProgressSection.muscles);
    expect(_musclesVisible(tester), isTrue);
    final period4 = find.byKey(const ValueKey('progress-muscles-period-4'));
    await tester.tap(period4);
    await settleReal(tester, ticks: 5);
    expect(_isSelected(tester, period4), isTrue);

    await _show(tester, ProgressSection.overview);
    expect(_musclesVisible(tester), isFalse);
    expect(
      tester
          .widgetList<Text>(
            find.descendant(
              of: find.byKey(const Key('progress-overview-selected-week')),
              matching: find.byType(Text),
            ),
          )
          .map((t) => t.data)
          .join(),
      weekBefore,
    );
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
    expect(find.byKey(const Key('progress-muscles-coverage')), findsOneWidget);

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
        await f.close(tester);
      });
    }
  });
}
