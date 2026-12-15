import 'dart:async';
import 'dart:io';

import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/progress_sets.dart';
import 'package:alkion/data/progress_weeks.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/store/schema.dart';
import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/ui/progress_overview.dart';
import 'package:alkion/ui/progress_period.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:alkion/widgets/dot_chart.dart';
import 'package:alkion/widgets/stat_band.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';

import '../catalog/muscle_fixture.dart';
import '../data/catalog_body_workload_test.dart' show configure;
import '../support/app_fonts.dart';
import '../support/layout_expect.dart';
import '../support/screen_harness.dart'
    show RealZoneDatabase, describeCondition, layoutConditions, settleReal;

// Monday 2026-11-23: the newest week is 2026-11-23..29, the 12 Overview weeks
// start on Monday 2026-09-07.
final _today = DateTime(2026, 11, 23);
final _window = ProgressWindow.ending(_today);
final _wide = ProgressWindow.ending(_today, weeks: progressMaxWeeks);

const _longName =
    'Single-Arm Cable Lateral Raise with Wrist Strap (Behind Back)';
const _longGerman =
    'Kurzhantel-Schrägbankdrücken mit neutralem Griff und Pause';

/// A custom exercise's selection (no catalog family), or with [family] a
/// catalog variant of that family.
CatalogSelectionEvidence _selection({
  String exercise = 'synthetic-press',
  String context = 'press-default',
  String label = 'Synthetic press',
  String? family,
  String? variant,
}) => CatalogSelectionEvidence(
  exerciseId: exercise,
  contextId: context,
  contextRevision: 1,
  profile: CatalogMeasurementProfileEvidence.forKey('load_reps'),
  displayLabel: label,
  bindingId: family == null ? null : 'binding-$exercise',
  bindingRevision: family == null ? null : 1,
  familyId: family,
  variantId: family == null ? null : variant ?? 'variant-$exercise',
  variantRevision: family == null ? null : 1,
  bundleDigest: family == null ? null : 'synthetic-digest',
);

ProgressSetRow _row(
  String id,
  String day, {
  String session = 's1',
  CatalogSelectionEvidence? selection,
}) {
  final s = selection ?? _selection();
  return ProgressSetRow(
    day: day,
    sessionId: session,
    setId: id,
    exerciseId: s.exerciseId,
    selection: s,
  );
}

ProgressSetsSnapshot _ready(
  List<ProgressSetRow> rows, {
  int unqualified = 0,
  ProgressWindow? window,
  List<ProgressExcludedSet> excluded = const [],
}) => ProgressSetsSnapshot.ready(
  window: window ?? _window,
  rows: rows,
  excluded: excluded,
  unqualifiedSessions: unqualified,
);

ProgressPrWeeks _prs(Map<String, int> counts, {ProgressWindow? window}) =>
    ProgressPrWeeks(window: window ?? _window, counts: counts);

/// Two workouts in the newest week, one three weeks earlier, nothing else.
List<ProgressSetRow> _twoWeeks() => [
  _row('a1', '2026-11-23', session: 'a'),
  _row('a2', '2026-11-23', session: 'a'),
  _row('b1', '2026-11-25', session: 'b'),
  _row('c1', '2026-11-02', session: 'c'),
  _row('c2', '2026-11-02', session: 'c'),
  _row('c3', '2026-11-02', session: 'c'),
];

/// A known period for the tiles: four workouts in three of the 12 weeks,
/// two variants of one catalog family and one custom exercise, and an older
/// workout of another family outside the 12 weeks.
List<ProgressSetRow> _tilesPeriod() {
  final press = _selection(
    exercise: 'press',
    context: 'press',
    family: 'family-a',
  );
  final curl = _selection(
    exercise: 'curl',
    context: 'curl',
    family: 'family-a',
    variant: 'variant-curl',
  );
  final sled = _selection(exercise: 'sled', context: 'sled');
  final row = _selection(exercise: 'row', context: 'row', family: 'family-b');
  return [
    _row('a1', '2026-11-23', session: 'a', selection: press),
    _row('a2', '2026-11-23', session: 'a', selection: press),
    _row('b1', '2026-11-25', session: 'b', selection: curl),
    for (var i = 0; i < 4; i++)
      _row('d$i', '2026-11-17', session: 'd', selection: sled),
    for (var i = 0; i < 3; i++)
      _row('c$i', '2026-11-02', session: 'c', selection: press),
    _row('o1', '2026-08-03', session: 'o', selection: row),
  ];
}

const _tilesPrs = {'2026-11-23': 2, '2026-11-02': 1, '2026-08-03': 5};

ProgressOverviewSource _source(
  Stream<ProgressSetsSnapshot> snapshots, {
  Stream<ProgressPrWeeks>? prs,
  ProgressWindow? window,
}) => ProgressOverviewSource(
  window: window ?? _window,
  snapshots: snapshots,
  prWeeks: prs ?? Stream.value(_prs(const {}, window: window)),
);

Widget _app(
  Widget child, {
  Locale locale = const Locale('en'),
  LocalDatabase? db,
}) {
  final app = MaterialApp(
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
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<UnitService>.value(value: UnitService()),
      if (db != null) Provider<LocalDatabase>.value(value: db),
    ],
    child: app,
  );
}

Future<void> _pump(
  WidgetTester tester,
  ProgressOverviewSource source, {
  Locale locale = const Locale('en'),
}) async {
  await tester.pumpWidget(
    _app(ProgressOverviewSection(source: source), locale: locale),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

/// The no-break space that keeps a count with its noun.
const _nbsp = '\u00A0';

Finder _text(String needle) => find.textContaining(needle);

DotColumns _columns(WidgetTester tester) =>
    tester.widget<DotColumns>(find.byType(DotColumns));

/// The readout of the selected week, its lines joined by " | ".
String _readout(WidgetTester tester) => tester
    .widgetList<Text>(
      find.descendant(
        of: find.byKey(const Key('progress-overview-selected-week')),
        matching: find.byType(Text),
      ),
    )
    .map((t) => t.data)
    .join(' | ')
    .replaceAll(_nbsp, ' ');

/// A tile's value, unit and detail, as the band shows them.
String _tile(WidgetTester tester, String name) => tester
    .widgetList<Text>(
      find.descendant(
        of: find.byKey(ValueKey('progress-overview-tile-$name')),
        matching: find.byType(Text),
      ),
    )
    .map((t) => t.data ?? t.textSpan!.toPlainText())
    .skip(1) // The label.
    .join(' | ');

Future<void> _tapWeek(WidgetTester tester, int i) async {
  await tester.tap(
    find.byKey(ValueKey('progress-overview-week-$i')),
    warnIfMissed: false,
  );
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting();
    await preloadAppFonts();
  });

  group('A6 working sets per week', () {
    testWidgets('one dot column per week; a week without workouts is none, '
        'never zero; the newest week is selected', (tester) async {
      await _pump(tester, _source(Stream.value(_ready(_twoWeeks()))));
      final values = _columns(tester).values;
      expect(values, hasLength(progressDefaultWeeks));
      expect(values.last, 3);
      expect(values[8], 3, reason: 'week of 2 Nov');
      // Ten weeks have no workouts: null (lights nothing), never 0.
      expect(values.where((v) => v == null), hasLength(10));
      expect(values.where((v) => v == 0), isEmpty);
      expect(_columns(tester).selected, 11);
      expect(_readout(tester), 'Week of 23 Nov | 2 workouts · 3 working sets');
      expect(find.text('max 3'), findsOneWidget);
      // The axis names the first and last week.
      expect(find.text('7 Sep'), findsOneWidget);
      expect(find.text('23 Nov'), findsWidgets);
    });

    testWidgets('a tap selects a week; one without workouts says so in '
        'words, not "—" or a blank', (tester) async {
      await _pump(tester, _source(Stream.value(_ready(_twoWeeks()))));
      await _tapWeek(tester, 10);
      expect(_columns(tester).selected, 10);
      expect(_readout(tester), 'Week of 16 Nov | No workouts');
      await _tapWeek(tester, 8);
      expect(_readout(tester), 'Week of 2 Nov | 1 workout · 3 working sets');
      expect(
        find.descendant(
          of: find.byKey(const Key('progress-overview-selected-week')),
          matching: find.text('—'),
        ),
        findsNothing,
      );
    });

    testWidgets('the readout names the week\'s PRs', (tester) async {
      await _pump(
        tester,
        _source(
          Stream.value(_ready(_twoWeeks())),
          prs: Stream.value(_prs({'2026-11-23': 2, '2026-11-02': 1})),
        ),
      );
      expect(
        _readout(tester),
        'Week of 23 Nov | 2 workouts · 3 working sets · 2 PRs',
      );
      await _tapWeek(tester, 8);
      expect(
        _readout(tester),
        'Week of 2 Nov | 1 workout · 3 working sets · 1 PR',
      );
    });

    testWidgets('PRs that could not be read are named in the readout; none '
        'and still loading leave them out', (tester) async {
      final prs = StreamController<ProgressPrWeeks>.broadcast();
      addTearDown(prs.close);
      await _pump(
        tester,
        _source(Stream.value(_ready(_twoWeeks())), prs: prs.stream),
      );
      const known = 'Week of 23 Nov | 2 workouts · 3 working sets';
      expect(_readout(tester), known, reason: 'loading');
      prs.add(_prs({'2026-11-02': 1}));
      await tester.pump();
      await tester.pump();
      expect(_readout(tester), known, reason: 'no PRs this week');
      prs.addError(StateError('synthetic'));
      await tester.pump();
      await tester.pump();
      expect(_readout(tester), '$known · PRs unavailable');
      // The phrase never breaks inside; only the separators may wrap.
      final detail = tester
          .widgetList<Text>(
            find.descendant(
              of: find.byKey(const Key('progress-overview-selected-week')),
              matching: find.byType(Text),
            ),
          )
          .last
          .data!;
      expect(
        detail,
        '2${_nbsp}workouts · 3${_nbsp}working sets · PRs${_nbsp}unavailable',
      );
      expect(
        _columns(tester).semanticsValue!(11).replaceAll(_nbsp, ' '),
        'Week of 23 Nov: 2 workouts · 3 working sets · PRs unavailable',
      );
    });

    testWidgets('assistive technology gets one adjustable control that '
        'speaks each week', (tester) async {
      final semantics = tester.ensureSemantics();
      await _pump(
        tester,
        _source(
          Stream.value(_ready(_twoWeeks())),
          prs: Stream.value(_prs({'2026-11-23': 2})),
        ),
      );
      final node = tester.getSemantics(find.byType(DotColumns));
      expect(node.label, 'Working sets per week');
      expect(
        node.value.replaceAll(_nbsp, ' '),
        'Week of 23 Nov: 2 workouts · 3 working sets · 2 PRs',
      );
      expect(node.value, contains('2${_nbsp}workouts'));
      expect(node.decreasedValue, 'Week of 16 Nov: No workouts');
      expect(node.childrenCount, 0, reason: 'no node per column');
      expect(
        node,
        isSemantics(hasIncreaseAction: false, hasDecreaseAction: true),
      );
      node.owner!.performAction(node.id, SemanticsAction.decrease);
      await tester.pump(const Duration(milliseconds: 400));
      expect(_readout(tester), 'Week of 16 Nov | No workouts');
      semantics.dispose();
    });

    testWidgets('a week of warm-ups only has a workout and zero working '
        'sets', (tester) async {
      final snapshot = _ready(
        [_row('a1', '2026-11-16', session: 'a')],
        excluded: [
          ProgressExcludedSet(
            day: '2026-11-24',
            sessionId: 'w',
            setId: 'w1',
            reason: ProgressExclusion.warmup,
          ),
        ],
      );
      await _pump(tester, _source(Stream.value(snapshot)));
      expect(_columns(tester).values.last, 0);
      expect(_readout(tester), 'Week of 23 Nov | 1 workout · 0 working sets');
    });

    testWidgets('workouts without a valid date are reported, not counted', (
      tester,
    ) async {
      await _pump(
        tester,
        _source(Stream.value(_ready(_twoWeeks(), unqualified: 2))),
      );
      expect(
        find.text('2 workouts without a valid date are not counted.'),
        findsOneWidget,
      );
      expect(_tile(tester, 'workouts'), startsWith('3 |'));

      await tester.pumpWidget(const SizedBox());
      await _pump(tester, _source(Stream.value(_ready(_twoWeeks()))));
      expect(
        find.byKey(const Key('progress-overview-unqualified')),
        findsNothing,
      );
    });
  });

  group('A7 tiles', () {
    testWidgets('six figures for a known period, including the ratios; no '
        'PR list', (tester) async {
      await _pump(
        tester,
        _source(
          Stream.value(_ready(_tilesPeriod())),
          prs: Stream.value(_prs(_tilesPrs)),
        ),
      );
      final band = tester.widget<StatBand>(
        find.byKey(const Key('progress-overview-tiles')),
      );
      expect(band.columns, 2);
      expect(band.cells.map((c) => c.label), [
        'Workouts',
        'Working sets',
        'Active weeks',
        'PRs',
        'Exercises',
        'Busiest week',
      ]);
      // Four workouts in 12 weeks: 0.3 a week.
      expect(_tile(tester, 'workouts'), '4 | 0.3 per week');
      // Ten working sets over four workouts: 2.5, rounded half up.
      expect(_tile(tester, 'sets'), '10 | 3 per workout');
      expect(_tile(tester, 'active'), contains('3'));
      expect(band.cells[2].unit, '/ 12');
      // The PRs of the 12 weeks; the August week is outside them.
      expect(_tile(tester, 'prs'), '3');
      // Press and curl share a family; the custom sled is its own; the
      // August row is outside the period.
      expect(_tile(tester, 'exercises'), '2');
      expect(band.cells[5].value, '4');
      expect(band.cells[5].unit, 'sets');
      expect(band.cells[5].detail, '16 Nov');
      // Today's list stays on Today.
      expect(find.text('RECENT PRS'), findsNothing);
      expect(_text('Recent PRs'), findsNothing);
    });

    testWidgets('grouped counts and a wider period', (tester) async {
      final rows = [
        for (var w = 0; w < 52; w++)
          for (var i = 0; i < 40; i++)
            _row(
              'w$w-$i',
              progressAddWeeks(_wide.firstWeek, w),
              session: 'w$w-${i % 2}',
            ),
      ];
      await _pump(
        tester,
        _source(
          Stream.value(_ready(rows, window: _wide)),
          window: _wide,
          prs: Stream.value(_prs(const {}, window: _wide)),
        ),
      );
      await tester.tap(find.byKey(ProgressPeriodTabs.optionKey(52)));
      await tester.pump(const Duration(milliseconds: 400));
      expect(_columns(tester).values, hasLength(52));
      expect(_tile(tester, 'workouts'), '104 | 2.0 per week');
      expect(_tile(tester, 'sets'), '2,080 | 20 per workout');
      expect(_tile(tester, 'prs'), '0');
      expect(find.text('7 Sep'), findsNothing);
      for (final (weeks, first) in const [
        (4, '2 Nov'),
        (12, '7 Sep'),
        (26, '1 Jun'),
      ]) {
        await tester.tap(find.byKey(ProgressPeriodTabs.optionKey(weeks)));
        await tester.pump(const Duration(milliseconds: 400));
        expect(_columns(tester).values, hasLength(weeks));
        expect(find.text(first), findsOneWidget, reason: '$weeks weeks');
        expect(
          tester.widget<StatBand>(find.byType(StatBand)).cells[2].unit,
          '/ $weeks',
        );
      }
    });

    testWidgets('PRs not read yet, not covering the period, or failed show '
        'the dash, never zero; the other figures stand', (tester) async {
      final semantics = tester.ensureSemantics();
      final prs = StreamController<ProgressPrWeeks>.broadcast();
      addTearDown(prs.close);
      await _pump(
        tester,
        _source(Stream.value(_ready(_tilesPeriod())), prs: prs.stream),
      );
      expect(_tile(tester, 'prs'), '—');
      expect(_tile(tester, 'workouts'), '4 | 0.3 per week');
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('progress-overview-tile-prs')),
          matching: find.bySemanticsLabel(RegExp('Loading')),
        ),
        findsOneWidget,
      );
      // No PR text in the readout while unknown.
      expect(_readout(tester), isNot(contains('PR')));

      // Counts of a window that misses the period's first weeks.
      prs.add(_prs(_tilesPrs, window: ProgressWindow.ending(_today, weeks: 4)));
      await tester.pump();
      await tester.pump();
      expect(_tile(tester, 'prs'), '—');

      prs.add(_prs(_tilesPrs));
      await tester.pump();
      await tester.pump();
      expect(_tile(tester, 'prs'), '3');

      prs.addError(StateError('synthetic'));
      await tester.pump();
      await tester.pump();
      expect(_tile(tester, 'prs'), '—');
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('progress-overview-tile-prs')),
          matching: find.bySemanticsLabel(RegExp('PRs unavailable')),
        ),
        findsOneWidget,
      );
      semantics.dispose();
    });

    testWidgets('a period of warm-ups only has no busiest week and no zero '
        'denominator', (tester) async {
      final snapshot = _ready(
        const [],
        excluded: [
          ProgressExcludedSet(
            day: '2026-11-24',
            sessionId: 'w',
            setId: 'w1',
            reason: ProgressExclusion.warmup,
          ),
        ],
      );
      await _pump(tester, _source(Stream.value(snapshot)));
      expect(_tile(tester, 'workouts'), '1 | 0.1 per week');
      expect(_tile(tester, 'sets'), '0 | 0 per workout');
      expect(_tile(tester, 'busiest'), '—');
    });
  });

  group('A7 empty, loading and unavailable', () {
    testWidgets('a fresh profile shows a plain empty state, no zeros', (
      tester,
    ) async {
      await _pump(
        tester,
        _source(
          Stream.value(_ready(const [])),
          prs: Stream.value(_prs({'2026-11-23': 1})),
        ),
      );
      expect(find.byKey(const Key('progress-overview-empty')), findsOneWidget);
      expect(find.text('No workouts in the last 12 weeks'), findsOneWidget);
      expect(find.byType(DotColumns), findsNothing);
      expect(find.byType(StatBand), findsNothing);
      expect(_text('0 workouts'), findsNothing);
      // The period stays reachable.
      expect(find.byType(ProgressPeriodTabs), findsOneWidget);
    });

    testWidgets('a period without workouts is empty even when older weeks '
        'have some', (tester) async {
      await _pump(
        tester,
        _source(Stream.value(_ready([_row('o1', '2026-06-01')]))),
      );
      expect(find.text('No workouts in the last 12 weeks'), findsOneWidget);
      await tester.tap(find.byKey(ProgressPeriodTabs.optionKey(26)));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(DotColumns), findsOneWidget);
      expect(_tile(tester, 'workouts'), '1 | 0.0 per week');
    });

    testWidgets('loading is not empty and unavailable is not zero', (
      tester,
    ) async {
      final snapshots = StreamController<ProgressSetsSnapshot>.broadcast();
      addTearDown(snapshots.close);
      await _pump(tester, _source(snapshots.stream));
      expect(
        find.byKey(const Key('progress-overview-loading')),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('Loading training weeks…'), findsOneWidget);
      expect(find.byKey(const Key('progress-overview-empty')), findsNothing);
      expect(find.byType(DotColumns), findsNothing);
      expect(find.byType(StatBand), findsNothing);

      snapshots.add(ProgressSetsSnapshot.unavailable(_window));
      await tester.pump();
      await tester.pump();
      expect(
        find.text('Training weeks unavailable. They could not be loaded.'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('progress-overview-empty')), findsNothing);
      expect(find.byType(StatBand), findsNothing);
      expect(_text('0 workouts'), findsNothing);

      snapshots.add(_ready(_twoWeeks()));
      await tester.pump();
      await tester.pump();
      expect(find.byType(DotColumns), findsOneWidget);

      snapshots.addError(StateError('synthetic'));
      await tester.pump();
      await tester.pump();
      expect(
        find.byKey(const Key('progress-overview-unavailable')),
        findsOneWidget,
      );
      expect(find.byType(StatBand), findsNothing);
    });

    testWidgets('a read that changes the height settles in one frame under '
        'reduced motion, with no framework error, and grows in steps '
        'otherwise', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures.allOn;
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      final snapshots = StreamController<ProgressSetsSnapshot>.broadcast();
      addTearDown(snapshots.close);
      await _pump(tester, _source(snapshots.stream));
      final section = find.byType(ProgressOverviewSection);
      final loading = tester.getSize(section).height;
      snapshots.add(_ready(_twoWeeks()));
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);
      final ready = tester.getSize(section).height;
      expect(ready, greaterThan(loading + 50));
      expect(
        ready,
        tester.getSize(find.byKey(const Key('progress-overview'))).height,
      );
      expect(tester.binding.transientCallbackCount, 0);

      // With motion the same change grows a step at a time.
      tester.platformDispatcher.clearAllTestValues();
      final again = StreamController<ProgressSetsSnapshot>.broadcast();
      addTearDown(again.close);
      await tester.pumpWidget(const SizedBox());
      await _pump(tester, _source(again.stream));
      again.add(_ready(_twoWeeks()));
      await tester.pump();
      var last = tester.getSize(section).height;
      expect(last, moreOrLessEquals(loading));
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(microseconds: 8333));
        final now = tester.getSize(section).height;
        expect(now - last, inInclusiveRange(0, (ready - loading) * .06 + 1e-6));
        last = now;
      }
      expect(last, ready);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the empty state keeps the unqualified count', (tester) async {
      await _pump(
        tester,
        _source(Stream.value(_ready(const [], unqualified: 1))),
      );
      expect(find.byKey(const Key('progress-overview-empty')), findsOneWidget);
      expect(
        find.text('1 workout without a valid date is not counted.'),
        findsOneWidget,
      );
    });
  });

  group('A5 period', () {
    testWidgets('the period row offers 4, 12, 26 and 52 weeks, 12 first, '
        'each spoken in weeks', (tester) async {
      final semantics = tester.ensureSemantics();
      await _pump(tester, _source(Stream.value(_ready(_twoWeeks()))));
      for (final weeks in progressPeriods) {
        final option = find.byKey(ProgressPeriodTabs.optionKey(weeks));
        expect(
          tester.getSemantics(option),
          isSemantics(
            label: '$weeks weeks',
            isSelected: weeks == 12,
            isButton: true,
          ),
        );
      }
      semantics.dispose();
    });

    testWidgets('a section owned by the screen reports a choice and shows '
        'the screen\'s period', (tester) async {
      final chosen = <int>[];
      Future<void> pump(int weeks, int shown) async {
        await tester.pumpWidget(
          _app(
            ProgressOverviewSection(
              source: _source(Stream.value(_ready(_twoWeeks()))),
              weeks: weeks,
              shownWeeks: shown,
              onWeeksChanged: chosen.add,
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
      }

      await pump(12, 12);
      await tester.tap(find.byKey(ProgressPeriodTabs.optionKey(4)));
      expect(chosen, [4]);
      // While a wider read loads the row shows the choice and the content
      // keeps the shown period.
      await pump(26, 12);
      expect(
        tester
            .widget<ProgressPeriodTabs>(find.byType(ProgressPeriodTabs))
            .weeks,
        26,
      );
      expect(_columns(tester).values, hasLength(12));
      // Never more weeks than the snapshot holds.
      await pump(52, 52);
      expect(_columns(tester).values, hasLength(26));
    });

    testWidgets('a period chosen in the other section clears the selected '
        'week, so it does not come back when the period widens again', (
      tester,
    ) async {
      final source = _source(Stream.value(_ready(_twoWeeks())));
      Future<void> pump(int weeks) async {
        await tester.pumpWidget(
          _app(
            ProgressOverviewSection(
              source: source,
              weeks: weeks,
              shownWeeks: weeks,
              onWeeksChanged: (_) {},
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
      }

      await pump(12);
      await _tapWeek(tester, 5);
      expect(_readout(tester), 'Week of 12 Oct | No workouts');
      // Muscles chooses 4 weeks, then 12 again.
      await pump(4);
      await pump(12);
      expect(_columns(tester).selected, 11);
      expect(_readout(tester), startsWith('Week of 23 Nov'));
    });
  });

  group('real disposable store', () {
    late Directory root;
    late LocalStore store;
    late LocalDatabase db;
    late CatalogSelectionEvidence selection;

    Future<void> open(WidgetTester tester) => tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('alkion-overview-');
      final identity = await AlkionProfile.open(
        supportRoot: Directory('${root.path}/dev.animusstudio.alkion.dev'),
      );
      store = await LocalStore.open(
        profile: identity,
        expectedProfileId: identity.profileId,
        schema: catalogExecutionSchemaRegistry(),
      );
      db = RealZoneDatabase(store, Zone.current);
      final fixture = SyntheticMuscleCatalog();
      configure(fixture, const [
        (
          node: 'press',
          kind: 'strength',
          role: 'primary',
          regions: ['chest'],
          parent: null,
        ),
      ]);
      final repo = CatalogExecutionRepository.local(store);
      selection = (await repo.commitPrepared(
        await repo.prepareSelection(
          bundle: fixture.load(),
          variantId: SyntheticMuscleCatalog.variantId,
          displayLabel: 'Synthetic press',
        ),
      )).selection;
    });

    Future<void> close() async {
      await store.close();
      await root.delete(recursive: true);
    }

    /// One synthetic workout on [date] with [sets] (id, warm-up), as in
    /// `test/data/progress_sets_test.dart`.
    Future<void> finish(
      String id,
      String date,
      List<({String id, bool warmup})> sets,
    ) async {
      final draft = await store.readTransaction(
        (tx) =>
            tx.localState(LocalStateKind.draft, WorkoutRepository.activeKey),
      );
      final revision = await commitWorkflowState(
        store,
        PreparedWorkflowState(
          store,
          {'draftId': id},
          {'draftId': id, 'restStart': null, 'restTotal': 0},
          draft?['revision'] as int? ?? 0,
        ),
      );
      final evidence = CatalogSetEvidence(
        selection: selection,
        metrics: {
          for (final metric in selection.profile.metrics)
            metric: CatalogMetricEvidence.fromInput(
              '10',
              metric: metric,
              unit: CatalogMetricEvidence.defaultUnit(metric),
            ),
        },
      );
      final repo = WorkoutRepository.local(store);
      await repo.commitPrepared(
        repo.prepareFinish(
          write: SessionWrite(
            id: id,
            dateIso: date,
            sets: [
              for (final (i, set) in sets.indexed)
                SetWrite(
                  id: set.id,
                  exerciseId: selection.exerciseId,
                  setNumber: i + 1,
                  weightKg: null,
                  reps: 0,
                  rir: null,
                  isWarmup: set.warmup,
                  catalog: evidence,
                  blockId: 'synthetic-block',
                ),
            ],
          ),
          baseRevision: 0,
          setBases: {},
          recovery: const {'synthetic': true},
          draftRevision: revision,
          draftId: id,
        ),
      );
    }

    Future<void> mount(WidgetTester tester) async {
      await tester.pumpWidget(
        _app(
          ProgressOverviewSection(
            source: ProgressOverviewSource.local(db, now: _today),
          ),
          db: db,
        ),
      );
      await settleReal(tester);
    }

    Future<void> unmount(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await settleReal(tester, ticks: 5);
    }

    testWidgets('a fresh catalog profile shows the empty state', (
      tester,
    ) async {
      await open(tester);
      addTearDown(() => tester.runAsync(close));
      await mount(tester);
      expect(find.byKey(const Key('progress-overview-empty')), findsOneWidget);
      expect(find.byType(DotColumns), findsNothing);
      await unmount(tester);
    });

    testWidgets('finished workouts fill their weeks and live-update', (
      tester,
    ) async {
      await open(tester);
      addTearDown(() => tester.runAsync(close));
      await tester.runAsync(
        () => finish('sunday', '2026-11-22', [
          (id: 'sun-warm', warmup: true),
          (id: 'sun-1', warmup: false),
          (id: 'sun-2', warmup: false),
        ]),
      );
      await mount(tester);
      expect(_columns(tester).values.last, isNull);
      expect(_columns(tester).values[10], 2);
      expect(_tile(tester, 'workouts'), startsWith('1 |'));
      // The newest week is selected and has no workouts.
      expect(_readout(tester), 'Week of 23 Nov | No workouts');
      // The PR read answered: one same-load workout is no PR.
      expect(_tile(tester, 'prs'), '0');

      await tester.runAsync(
        () => finish('monday', '2026-11-23', [(id: 'mon-1', warmup: false)]),
      );
      await settleReal(tester);
      expect(_columns(tester).values.last, 1);
      expect(_tile(tester, 'workouts'), startsWith('2 |'));
      expect(_tile(tester, 'sets'), startsWith('3 |'));
      await unmount(tester);
    });
  });

  group('layout', () {
    final rows = [
      for (var w = 0; w < 12; w += 2)
        _row(
          'l$w',
          progressAddWeeks('2026-09-07', w),
          session: 'l$w',
          selection: _selection(
            exercise: 'long-$w',
            context: 'long-$w',
            label: w.isEven ? _longName : _longGerman,
          ),
        ),
      for (var i = 0; i < 1234; i++)
        _row('m$i', '2026-11-24', session: 'm${i % 3}'),
    ];

    // Android's largest font scale is 200%, the sweep's 2.0 (as in
    // `test/layout/`); 3.0 is checked beyond it for headroom.
    final conditions = [
      ...layoutConditions,
      for (final width in const [320.0, 412.0])
        (width: width, textScale: 3.0, locale: const Locale('de')),
    ];
    for (final c in conditions) {
      for (final state in const ['weeks', 'empty', 'unavailable']) {
        testWidgets('$state at ${describeCondition(c)}', (tester) async {
          tester.view.physicalSize = Size(c.width, 900);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          tester.platformDispatcher.textScaleFactorTestValue = c.textScale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          final snapshot = switch (state) {
            'weeks' => _ready(rows, unqualified: 3),
            'empty' => _ready(const [], unqualified: 1),
            _ => ProgressSetsSnapshot.unavailable(_window),
          };
          await _pump(
            tester,
            _source(
              Stream.value(snapshot),
              prs: Stream.value(_prs({'2026-11-23': 1234})),
            ),
            locale: c.locale,
          );
          if (state == 'weeks') {
            expect(find.byType(StatBand), findsOneWidget);
            // The busiest week, so the readout is at its longest.
            await _tapWeek(tester, 11);
            expect(tester.takeException(), isNull);
            expectNoSplitWords(
              tester,
              within: find.byType(ProgressOverviewSection),
              where: '$state ${describeCondition(c)}',
            );
            // And an empty week, so its words are laid out too.
            await _tapWeek(tester, 10);
          }
          expect(tester.takeException(), isNull);
          expectNoSplitWords(
            tester,
            within: find.byType(ProgressOverviewSection),
            where: '$state ${describeCondition(c)}',
          );
        });
      }
    }
  });
}
