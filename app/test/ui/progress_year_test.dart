import 'dart:async';
import 'dart:ui' show SemanticsAction;

import 'package:alkion/data/progress_sets.dart';
import 'package:alkion/data/progress_weeks.dart';
import 'package:alkion/data/progress_year.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/ui/progress_overview.dart';
import 'package:alkion/ui/progress_screen.dart';
import 'package:alkion/ui/progress_year.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';

import '../support/app_fonts.dart';
import '../support/layout_expect.dart';
import '../support/screen_harness.dart'
    show describeCondition, layoutConditions, setPhone, settleReal;
import 'progress_exercise_fixture.dart';

// Thursday: the newest week starts on Monday 7 December 2026, the first one
// on Monday 8 December 2025.
final _today = DateTime(2026, 12, 10);
final _window = ProgressWindow.ending(_today, weeks: progressYearWeeks);

const _long = 'Kurzhantel-Schrägbankdrücken mit neutralem Griff und Pause';

ProgressYearWorkout _workout(
  String day,
  int sets, {
  String name = 'Push day',
  String? id,
}) => ProgressYearWorkout(
  id: id ?? 'w-$day-$name',
  day: day,
  name: name,
  workingSets: sets,
);

/// A busy day a year ago, one this spring and three in the newest weeks, the
/// newest with two workouts, and one dated tomorrow.
final _workouts = [
  _workout('2025-12-08', 20, name: 'First day'),
  _workout('2026-04-15', 12, name: 'Leg day'),
  _workout('2026-12-02', 0, name: ''),
  _workout('2026-12-07', 1, name: 'Pull day'),
  _workout('2026-12-09', 18),
  _workout('2026-12-09', 6, name: 'Arms'),
  _workout('2026-12-11', 40, name: 'Tomorrow'),
];

ProgressYearSource _source(List<ProgressYearWorkout> workouts) =>
    ProgressYearSource(
      window: _window,
      year: Stream.value(ProgressYear(window: _window, workouts: workouts)),
    );

Widget _app(
  Widget child, {
  Locale locale = const Locale('en'),
  Brightness brightness = Brightness.dark,
}) => ChangeNotifierProvider<UnitService>.value(
  value: UnitService(),
  child: MaterialApp(
    theme: buildTheme(brightness, accents[0]),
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
  ),
);

Future<void> _pump(
  WidgetTester tester,
  ProgressYearSource source, {
  Locale locale = const Locale('en'),
  DateTime? today,
}) async {
  await tester.pumpWidget(
    _app(
      ProgressYearSection(source: source, today: today ?? _today),
      locale: locale,
    ),
  );
  await tester.pump();
}

final _grid = find.byKey(const Key('progress-year-grid'));

ProgressYearGrid _painter(WidgetTester tester) =>
    tester.widget<CustomPaint>(_grid).painter! as ProgressYearGrid;

int _indexOf(String day) => progressDaysBetween(_window.firstWeek, day);

Future<void> _tapDay(
  WidgetTester tester,
  String day, {
  Offset nudge = Offset.zero,
}) async {
  await tester.tapAt(
    tester.getTopLeft(_grid) +
        ProgressYearGrid.cellRect(_indexOf(day)).center +
        nudge,
  );
  await tester.pump();
}

/// The readout's lines, top to bottom, spaces as read.
List<String> _readout(WidgetTester tester) => [
  for (final text in tester.widgetList<Text>(
    find.descendant(
      of: find.byKey(const Key('progress-year-picked')),
      matching: find.byType(Text),
    ),
  ))
    text.data!.replaceAll('\u00A0', ' '),
];

ScrollPosition _position(WidgetTester tester) => tester
    .state<ScrollableState>(
      find.descendant(
        of: find.byKey(const Key('progress-year-scroll')),
        matching: find.byType(Scrollable),
      ),
    )
    .position;

void main() {
  setUpAll(() async {
    await initializeDateFormatting();
    await preloadAppFonts();
  });

  testWidgets('shows the training days, the newest weeks at once, and the '
      'newest training day with its workouts', (tester) async {
    setPhone(tester, width: 412);
    await _pump(tester, _source(_workouts));
    expect(find.text('LAST 12 MONTHS'), findsOneWidget);
    // Two workouts of one day are one day; tomorrow's is not counted.
    expect(find.text('5\u00A0training days'), findsOneWidget);
    expect(_readout(tester), [
      'Wed 9 Dec',
      'Push day',
      '18 working sets',
      'Arms',
      '6 working sets',
    ]);
    final position = _position(tester);
    expect(position.maxScrollExtent, greaterThan(0));
    // Today's week is on screen from the first frame.
    final today =
        tester.getTopLeft(_grid) +
        ProgressYearGrid.cellRect(_indexOf('2026-12-10')).center;
    expect(today.dx, inInclusiveRange(16, 412 - 16));
    await tester.pump(const Duration(seconds: 1));
    expect(
      tester.getTopLeft(_grid) +
          ProgressYearGrid.cellRect(_indexOf('2026-12-10')).center,
      today,
    );
    // The oldest week is one scroll away.
    position.jumpTo(position.maxScrollExtent);
    await tester.pump();
    expect(tester.getTopLeft(_grid).dx, moreOrLessEquals(16));
  });

  testWidgets('days after today are not drawn and not picked', (tester) async {
    setPhone(tester, width: 412);
    await _pump(tester, _source(_workouts));
    expect(_painter(tester).days.dayCount, _indexOf('2026-12-10') + 1);
    // Friday's empty place is nearest to today; Sunday's lower half is
    // nearest to the Sunday before.
    await _tapDay(tester, '2026-12-11');
    expect(_readout(tester).first, 'Thu 10 Dec');
    await _tapDay(tester, '2026-12-13', nudge: const Offset(-6, 6));
    expect(_readout(tester).first, 'Sun 6 Dec');
  });

  testWidgets('a tap picks the nearest day and lists its workouts', (
    tester,
  ) async {
    setPhone(tester, width: 412);
    await _pump(tester, _source(_workouts));
    await _tapDay(tester, '2026-12-07');
    expect(_readout(tester), ['Mon 7 Dec', 'Pull day', '1 working set']);
    expect(_painter(tester).picked, _indexOf('2026-12-07'));
    // In the gap, closer to Wednesday; no name reads as in History, and a
    // workout without working sets says zero.
    await _tapDay(tester, '2026-12-02', nudge: const Offset(8, 0));
    expect(_readout(tester), ['Wed 2 Dec', '—', '0 working sets']);
    await _tapDay(tester, '2026-12-03');
    expect(_readout(tester), ['Thu 3 Dec', 'No workouts']);
    // A day of last year names its year.
    _position(tester).jumpTo(_position(tester).maxScrollExtent);
    await tester.pump();
    await _tapDay(tester, '2025-12-08');
    expect(_readout(tester), [
      'Mon 8 Dec 2025',
      'First day',
      '20 working sets',
    ]);
  });

  test('every point of the grid picks a drawn day, a square its own', () {
    final count = _indexOf('2026-12-10') + 1;
    for (var day = 0; day < count; day++) {
      final rect = ProgressYearGrid.cellRect(day);
      expect(ProgressYearGrid.dayAt(rect.center, count), day);
      expect(ProgressYearGrid.dayAt(rect.topLeft, count), day);
      expect(ProgressYearGrid.dayAt(rect.bottomRight, count), day);
    }
    final size = ProgressYearGrid.sizeFor(progressYearWeeks);
    for (var x = -20.0; x < size.width + 20; x += 7) {
      for (var y = -20.0; y < size.height + 20; y += 7) {
        expect(
          ProgressYearGrid.dayAt(Offset(x, y), count),
          inInclusiveRange(0, count - 1),
        );
      }
    }
    // The first week when it is the only one.
    expect(ProgressYearGrid.dayAt(const Offset(9, 110), 3), 2);
  });

  test('the steps differ clearly in brightness in every accent and theme', () {
    for (final accent in accents) {
      for (final tokens in [
        WorkoutTokens.dark(accent),
        WorkoutTokens.light(accent),
      ]) {
        final colors = ProgressYearGrid.colorsFor(tokens);
        expect(colors, hasLength(ProgressYearDays.steps + 1));
        for (var i = 1; i < colors.length; i++) {
          expect(
            contrastRatio(colors[i - 1], colors[i]),
            greaterThan(1.3),
            reason: '$accent step $i',
          );
        }
        expect(contrastRatio(colors.last, tokens.bg), greaterThan(3));
      }
    }
  });

  testWidgets('month names stand apart and stay inside the grid', (
    tester,
  ) async {
    for (final locale in AppLocalizations.supportedLocales) {
      for (final scale in const [1.0, 2.0]) {
        for (final today in [
          _today,
          // The month before the grid's second one starts in its first week,
          // or a week before the end.
          DateTime(2026, 12, 1),
          DateTime(2026, 12, 31),
          DateTime(2027, 1, 24),
          DateTime(2027, 3, 1),
        ]) {
          setPhone(tester, width: 320, textScale: scale);
          final window = ProgressWindow.ending(today, weeks: progressYearWeeks);
          await _pump(
            tester,
            ProgressYearSource(
              window: window,
              year: Stream.value(
                ProgressYear(
                  window: window,
                  workouts: [_workout(progressAddDays(window.firstWeek, 9), 3)],
                ),
              ),
            ),
            locale: locale,
            today: today,
          );
          final months = find.byKey(const Key('progress-year-months'));
          final area = tester.getRect(months);
          final labels = [
            for (final element
                in find
                    .descendant(of: months, matching: find.byType(Text))
                    .evaluate())
              tester.getRect(find.byElementPredicate((e) => e == element)),
          ]..sort((a, b) => a.left.compareTo(b.left));
          final where = '$locale $scale $today';
          expect(labels.length, inInclusiveRange(11, 13), reason: where);
          for (final (i, label) in labels.indexed) {
            expect(
              label.left,
              greaterThanOrEqualTo(
                i == 0 ? area.left : labels[i - 1].right + 4,
              ),
              reason: where,
            );
            expect(label.right, lessThanOrEqualTo(area.right + .1));
            expect(label.bottom, lessThanOrEqualTo(area.bottom + .1));
          }
          await tester.pumpWidget(const SizedBox.shrink());
        }
      }
    }
  });

  testWidgets('assistive technology gets one adjustable control over the '
      'training days, and the grid follows it', (tester) async {
    final handle = tester.ensureSemantics();
    setPhone(tester, width: 412);
    await _pump(tester, _source(_workouts));
    final section = find.byKey(const Key('progress-year'));
    expect(
      tester.getSemantics(section),
      isSemantics(
        label: 'Last 12 months, 5 training days',
        value:
            'Wed 9 Dec: Push day, 18\u00A0working sets, '
            'Arms, 6\u00A0working sets',
        decreasedValue: 'Mon 7 Dec: Pull day, 1\u00A0working set',
        hasDecreaseAction: true,
        hasIncreaseAction: false,
      ),
    );
    expect(tester.getSemantics(section).childrenCount, 0);
    void act(SemanticsAction action) {
      final node = tester.getSemantics(section);
      node.owner!.performAction(node.id, action);
    }

    act(SemanticsAction.decrease);
    await tester.pump();
    expect(_readout(tester).first, 'Mon 7 Dec');
    act(SemanticsAction.decrease);
    await tester.pump();
    expect(
      tester.getSemantics(section),
      isSemantics(
        value: 'Wed 2 Dec: 0\u00A0working sets',
        increasedValue: 'Mon 7 Dec: Pull day, 1\u00A0working set',
      ),
    );
    expect(_position(tester).pixels, 0);
    // Months back: the grid brings the day into view.
    act(SemanticsAction.decrease);
    await tester.pumpAndSettle();
    expect(_readout(tester).first, 'Wed 15 Apr');
    final dx =
        tester.getTopLeft(_grid).dx +
        ProgressYearGrid.cellRect(_indexOf('2026-04-15')).center.dx;
    expect(dx, inInclusiveRange(16, 412 - 16));
    act(SemanticsAction.decrease);
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(section),
      isSemantics(hasDecreaseAction: false, hasIncreaseAction: true),
    );
    // From a day without a workout, the training days around it.
    _position(tester).jumpTo(0);
    await tester.pump();
    await _tapDay(tester, '2026-12-08');
    expect(
      tester.getSemantics(section),
      isSemantics(
        value: 'Tue 8 Dec: No workouts',
        decreasedValue: 'Mon 7 Dec: Pull day, 1\u00A0working set',
        increasedValue:
            'Wed 9 Dec: Push day, 18\u00A0working sets, '
            'Arms, 6\u00A0working sets',
      ),
    );
    handle.dispose();
  });

  testWidgets('under reduced motion a step is in view in the next frame', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        FakeAccessibilityFeatures.allOn;
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final handle = tester.ensureSemantics();
    setPhone(tester, width: 412);
    await _pump(
      tester,
      _source([_workout('2026-01-05', 4), _workout('2026-12-09', 4)]),
    );
    final node = tester.getSemantics(find.byKey(const Key('progress-year')));
    node.owner!.performAction(node.id, SemanticsAction.decrease);
    await tester.pump();
    expect(_position(tester).pixels, greaterThan(0));
    expect(tester.binding.transientCallbackCount, 0);
    expect(_readout(tester).first, 'Mon 5 Jan');
    handle.dispose();
  });

  testWidgets('a live change keeps the picked day; without one the newest '
      'training day follows', (tester) async {
    setPhone(tester, width: 412);
    final years = StreamController<ProgressYear>();
    addTearDown(years.close);
    void add(List<ProgressYearWorkout> workouts) =>
        years.add(ProgressYear(window: _window, workouts: workouts));
    await _pump(
      tester,
      ProgressYearSource(window: _window, year: years.stream),
    );
    // Loading, and a year without a workout, show nothing.
    expect(find.byKey(const Key('progress-year')), findsNothing);
    add(const []);
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('progress-year')), findsNothing);
    add([_workout('2026-12-07', 3)]);
    await tester.pump();
    await tester.pump();
    expect(_readout(tester).first, 'Mon 7 Dec');
    add([_workout('2026-12-07', 3), _workout('2026-12-09', 3)]);
    await tester.pump();
    await tester.pump();
    expect(_readout(tester).first, 'Wed 9 Dec');
    await _tapDay(tester, '2026-12-07');
    add([_workout('2026-12-07', 3), _workout('2026-12-10', 3)]);
    await tester.pump();
    await tester.pump();
    expect(_readout(tester).first, 'Mon 7 Dec');
    years.addError(StateError('synthetic'));
    await tester.pump();
    await tester.pump();
    expect(
      find.text('The last 12 months could not be loaded.'),
      findsOneWidget,
    );
    expect(_grid, findsNothing);
  });

  group('in the Overview', () {
    final period = ProgressWindow.ending(_today);
    ProgressOverviewSource overview(ProgressSetsSnapshot snapshot) =>
        ProgressOverviewSource(
          window: period,
          snapshots: Stream.value(snapshot),
          prWeeks: Stream.value(
            ProgressPrWeeks(window: period, counts: const {}),
          ),
          year: _source([_workout('2026-02-02', 9, name: 'Leg day')]),
        );

    for (final (name, snapshot, key) in [
      (
        'an empty period',
        ProgressSetsSnapshot.ready(window: period, rows: const []),
        'progress-overview-empty',
      ),
      (
        'a failed period read',
        ProgressSetsSnapshot.unavailable(period),
        'progress-overview-unavailable',
      ),
    ]) {
      testWidgets('$name still shows the year under it', (tester) async {
        setPhone(tester, width: 412);
        await tester.pumpWidget(
          _app(
            ProgressOverviewSection(source: overview(snapshot), today: _today),
          ),
        );
        await tester.pumpAndSettle();
        final above = tester.getRect(find.byKey(Key(key)));
        final year = tester.getRect(find.byKey(const Key('progress-year')));
        expect(year.top, greaterThanOrEqualTo(above.bottom));
        expect(_readout(tester), ['Mon 2 Feb', 'Leg day', '9 working sets']);
        // The period does not move it.
        await tester.tap(find.text('4'));
        await tester.pumpAndSettle();
        expect(_readout(tester).first, 'Mon 2 Feb');
      });
    }

    testWidgets('the app coming back on another day brings today along, and a '
        'later week moves the window', (tester) async {
      setPhone(tester, width: 412, height: 1600);
      var now = DateTime(2026, 11, 28, 22); // Saturday.
      final windows = <ProgressWindow>[];
      await tester.pumpWidget(
        _app(
          SizedBox(
            height: 1500,
            child: ProgressScreen(
              clock: () => now,
              watchSnapshots: (w) {
                windows.add(w);
                return Stream.multi(
                  (c) => c.add(
                    ProgressSetsSnapshot.ready(window: w, rows: const []),
                  ),
                );
              },
              watchPrWeeks: (w) => Stream.multi(
                (c) => c.add(ProgressPrWeeks(window: w, counts: const {})),
              ),
              watchYear: (w) => Stream.multi(
                (c) => c.add(ProgressYear(window: w, workouts: _workouts)),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      ProgressOverviewSection overview() =>
          tester.widget(find.byType(ProgressOverviewSection));
      Future<void> away(DateTime until) async {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        now = until;
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
      }

      final first = overview();
      await away(DateTime(2026, 11, 28, 23));
      expect(identical(overview(), first), isTrue);
      await away(DateTime(2026, 11, 29, 7));
      expect(overview().today, DateTime(2026, 11, 29, 7));
      expect(windows, hasLength(1));
      await away(DateTime(2026, 11, 30, 7));
      expect(windows.map((w) => w.lastWeek), ['2026-11-23', '2026-11-30']);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the screen reads the year once, whatever the period, and '
        'again after it failed', (tester) async {
      final f = ProgressCatalogFixture();
      await f.open(tester);
      setPhone(tester, width: 412, height: 1600);
      final windows = <ProgressWindow>[];
      final visible = ValueNotifier<bool>(true);
      addTearDown(visible.dispose);
      var fail = true;
      await tester.pumpWidget(
        f.wrap(
          ProgressScreen(
            now: _today,
            visibility: visible,
            watchSnapshots: (w) => Stream.multi(
              (c) =>
                  c.add(ProgressSetsSnapshot.ready(window: w, rows: const [])),
            ),
            watchPrWeeks: (w) => Stream.multi(
              (c) => c.add(ProgressPrWeeks(window: w, counts: const {})),
            ),
            watchYear: (w) {
              windows.add(w);
              final failing = fail;
              return Stream.multi(
                (c) => failing
                    ? c.addError(StateError('synthetic'))
                    : c.add(ProgressYear(window: w, workouts: _workouts)),
              );
            },
          ),
        ),
      );
      await settleReal(tester, ticks: 10);
      expect(
        find.byKey(const Key('progress-year-unavailable')),
        findsOneWidget,
      );
      // Still failing when shown again; the chosen period tapped reads again.
      visible.value = false;
      await settleReal(tester, ticks: 3);
      visible.value = true;
      await settleReal(tester, ticks: 10);
      expect(windows, hasLength(2));
      fail = false;
      await tester.tap(find.text('12'));
      await settleReal(tester, ticks: 10);
      expect(windows, [_window, _window, _window]);
      expect(_readout(tester).first, 'Wed 9 Dec');
      await _tapDay(tester, '2026-12-07');
      await tester.tap(find.text('52'));
      await settleReal(tester, ticks: 10);
      expect(windows, hasLength(3));
      expect(_readout(tester).first, 'Mon 7 Dec');
      expect(tester.takeException(), isNull);
      await f.close(tester);
    });
  });

  group('layout', () {
    for (final c in [
      ...layoutConditions,
      for (final width in const [320.0, 360.0, 412.0])
        (width: width, textScale: 3.0, locale: const Locale('de')),
    ]) {
      testWidgets(describeCondition(c), (tester) async {
        setPhone(tester, width: c.width, textScale: c.textScale);
        await _pump(
          tester,
          _source([
            ..._workouts,
            _workout('2026-12-10', 1234, name: _long),
            _workout('2026-12-10', 12, name: 'Oberkörper'),
          ]),
          locale: c.locale,
        );
        void check(String state) {
          expect(tester.takeException(), isNull);
          expectNoSplitWords(
            tester,
            within: find.byType(ProgressYearSection),
            where: '$state ${describeCondition(c)}',
          );
          for (final element
              in find
                  .descendant(
                    of: find.byKey(const Key('progress-year-picked')),
                    matching: find.byType(Text),
                  )
                  .evaluate()) {
            final rect = tester.getRect(
              find.byElementPredicate((e) => e == element),
            );
            expect(rect.right, lessThanOrEqualTo(c.width - 16 + .5));
          }
        }

        check('workouts');
        await _tapDay(tester, '2026-12-08');
        check('empty day');
        final year = StreamController<ProgressYear>();
        addTearDown(year.close);
        year.addError(StateError('synthetic'));
        await tester.pumpWidget(const SizedBox.shrink());
        await _pump(
          tester,
          ProgressYearSource(window: _window, year: year.stream),
          locale: c.locale,
        );
        await tester.pump();
        expect(
          find.byKey(const Key('progress-year-unavailable')),
          findsOneWidget,
        );
        check('unavailable');
      });
    }
  });
}
