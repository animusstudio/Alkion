import 'dart:async';
import 'dart:io';

import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/progress_exercise_history.dart';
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
import 'package:alkion/ui/today_stat_tiles.dart' show TodayRecentPr;
import 'package:alkion/units/unit_service.dart';
import 'package:alkion/widgets/week_columns.dart';
import 'package:flutter/material.dart';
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

const _longName =
    'Single-Arm Cable Lateral Raise with Wrist Strap (Behind Back)';
const _longGerman =
    'Kurzhantel-Schrägbankdrücken mit neutralem Griff und Pause';

CatalogSelectionEvidence _selection({
  String exercise = 'synthetic-press',
  String context = 'press-default',
  String label = 'Synthetic press',
  String nickname = '',
}) => CatalogSelectionEvidence(
  exerciseId: exercise,
  contextId: context,
  contextRevision: 1,
  profile: CatalogMeasurementProfileEvidence.forKey('load_reps'),
  displayLabel: label,
  contextLabel: nickname,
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

ProgressSetsSnapshot _ready(List<ProgressSetRow> rows, {int unqualified = 0}) =>
    ProgressSetsSnapshot.ready(
      window: _window,
      rows: rows,
      unqualifiedSessions: unqualified,
    );

TodayRecentPr _pr(
  String exercise,
  String date, {
  double? weight = 102.5,
  int? reps = 5,
}) => (exerciseId: exercise, weight: weight, reps: reps, date: date);

/// Two sessions in the newest week, one three weeks earlier, nothing else.
List<ProgressSetRow> _twoWeeks() => [
  _row('a1', '2026-11-23', session: 'a'),
  _row('a2', '2026-11-23', session: 'a'),
  _row('b1', '2026-11-25', session: 'b'),
  _row('c1', '2026-11-02', session: 'c'),
  _row('c2', '2026-11-02', session: 'c'),
  _row('c3', '2026-11-02', session: 'c'),
];

ProgressOverviewSource _source(
  Stream<ProgressSetsSnapshot> snapshots, {
  Stream<List<TodayRecentPr>>? prs,
  Set<String> defaults = const {'press-default'},
  Stream<List<ProgressSetupHistory>>? setups,
}) => ProgressOverviewSource(
  window: _window,
  snapshots: snapshots,
  recentPrs: prs ?? Stream.value(const []),
  isDefaultSetup: (s) => defaults.contains(s.contextId),
  setups: setups ?? const Stream.empty(),
);

Widget _app(
  Widget child, {
  Locale locale = const Locale('en'),
  UnitService? units,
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
      ChangeNotifierProvider<UnitService>.value(value: units ?? UnitService()),
      if (db != null) Provider<LocalDatabase>.value(value: db),
    ],
    child: app,
  );
}

Future<void> _pump(
  WidgetTester tester,
  ProgressOverviewSource source, {
  Locale locale = const Locale('en'),
  UnitService? units,
}) async {
  await tester.pumpWidget(
    _app(
      ProgressOverviewSection(source: source),
      locale: locale,
      units: units,
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Finder _text(String needle) => find.textContaining(needle);

void main() {
  setUpAll(() async {
    await initializeDateFormatting();
    await preloadAppFonts();
  });

  group('A2 weekly sessions and working sets', () {
    testWidgets('a week with no sessions reads as no sessions', (tester) async {
      await _pump(tester, _source(Stream.value(_ready(_twoWeeks()))));

      // Period totals over the 12 weeks, and the newest week selected.
      expect(_text('3 sessions · 6 working sets'), findsOneWidget);
      expect(_text('Week of 23 Nov'), findsOneWidget);
      expect(_text('2 sessions · 3 working sets'), findsOneWidget);

      final columns = tester.widget<WeekColumns>(find.byType(WeekColumns));
      expect(columns.weeks, hasLength(progressDefaultWeeks));
      expect(columns.weeks.first.weekStart, '2026-09-07');
      expect(columns.weeks.last.weekStart, '2026-11-23');
      // Ten weeks have no sessions: a null value (hollow marker), never 0.
      expect(columns.weeks.where((w) => w.value == null), hasLength(10));
      expect(columns.weeks.where((w) => w.value == 0), isEmpty);
      expect(columns.weeks[10].semanticsLabel, 'Week of 16 Nov: No sessions');
      expect(
        columns.weeks[8].semanticsLabel,
        'Week of 2 Nov: 1 session · 3 working sets',
      );

      // Selecting an empty week says so in words, not "-" or a blank.
      await tester.tap(find.byKey(const ValueKey('week-column-none-10')));
      await tester.pump(const Duration(milliseconds: 400));
      final selected = find.byKey(const Key('progress-overview-selected-week'));
      expect(
        find.descendant(of: selected, matching: _text('Week of 16 Nov')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: selected, matching: find.text('No sessions')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: selected, matching: find.text('—')),
        findsNothing,
      );
    });

    testWidgets('a week of warm-ups only has sessions and zero working sets', (
      tester,
    ) async {
      final snapshot = ProgressSetsSnapshot.ready(
        window: _window,
        rows: [_row('a1', '2026-11-16', session: 'a')],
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
      final columns = tester.widget<WeekColumns>(find.byType(WeekColumns));
      expect(columns.weeks.last.value, 0);
      expect(_text('1 session · 0 working sets'), findsOneWidget);
    });

    testWidgets('unqualified sessions are excluded with a visible count', (
      tester,
    ) async {
      await _pump(
        tester,
        _source(Stream.value(_ready(_twoWeeks(), unqualified: 2))),
      );
      expect(
        find.text('2 sessions without a valid date are not counted.'),
        findsOneWidget,
      );
      // Not added to any week or to the totals.
      expect(_text('3 sessions · 6 working sets'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await _pump(tester, _source(Stream.value(_ready(_twoWeeks()))));
      expect(
        find.byKey(const Key('progress-overview-unqualified')),
        findsNothing,
      );
    });

    testWidgets('PRs name their exercise and setup; others are left out', (
      tester,
    ) async {
      final nick = _selection(
        exercise: 'synthetic-row',
        context: 'row-garage',
        label: 'Synthetic row',
        nickname: 'Garage rack',
      );
      final added = _selection(
        exercise: 'synthetic-curl',
        context: 'curl-added',
        label: 'Synthetic curl',
      );
      final squatA = _selection(
        exercise: 'synthetic-squat',
        context: 'squat-a',
        label: 'Synthetic squat',
      );
      final squatB = _selection(
        exercise: 'synthetic-squat',
        context: 'squat-b',
        label: 'Synthetic squat',
      );
      final rows = [
        ..._twoWeeks(),
        _row('r1', '2026-11-24', session: 'b', selection: nick),
        _row('k1', '2026-11-18', session: 'd', selection: added),
        _row('q1', '2026-11-12', session: 'e', selection: squatA),
        _row('q2', '2026-11-12', session: 'e', selection: squatB),
        // Older than the 12 Overview weeks but inside the snapshot window.
        _row('o1', '2026-08-03', session: 'f'),
      ];
      final prs = [
        _pr('synthetic-row', '2026-11-24', weight: 80, reps: 8),
        // A legacy PR: no catalog set of that exercise on that day.
        _pr('legacy-bench', '2026-11-23', weight: 120),
        _pr('synthetic-press', '2026-11-23', weight: 102.5, reps: null),
        _pr('synthetic-curl', '2026-11-18', weight: null, reps: 12),
        _pr('synthetic-squat', '2026-11-12', weight: 140, reps: 3),
        // Outside the 12 weeks.
        _pr('synthetic-press', '2026-08-03'),
      ];
      await _pump(
        tester,
        _source(Stream.value(_ready(rows)), prs: Stream.value(prs)),
      );

      final list = find.byKey(const Key('progress-overview-prs'));
      expect(list, findsOneWidget);
      Finder row(int i) => find.byKey(ValueKey('progress-overview-pr-$i'));
      expect(row(4), findsNothing);
      String rowText(int i) => tester
          .widgetList<Text>(
            find.descendant(of: row(i), matching: find.byType(Text)),
          )
          .map((t) => t.data ?? t.textSpan!.toPlainText())
          .join(' | ');

      expect(rowText(0), contains('Synthetic row'));
      expect(rowText(0), contains('Garage rack · Tue 24 Nov'));
      expect(rowText(0), contains('80kg ×8'));
      expect(rowText(1), contains('Synthetic press'));
      expect(rowText(1), contains('Standard setup · Mon 23 Nov'));
      expect(rowText(1), contains('102.5kg ×—'));
      expect(rowText(2), contains('Synthetic curl'));
      expect(rowText(2), contains('Added setup · Wed 18 Nov'));
      // An unknown load is "—", never 0.
      expect(rowText(2), contains('— ×12'));
      expect(rowText(2), isNot(contains('0kg')));
      expect(rowText(3), contains('Synthetic squat'));
      expect(rowText(3), contains('Setup not identified · Thu 12 Nov'));

      // No legacy row, no blank subtitle, nothing outside the 12 weeks.
      expect(
        find.descendant(of: list, matching: _text('legacy')),
        findsNothing,
      );
      expect(find.descendant(of: list, matching: _text('120')), findsNothing);
      expect(find.descendant(of: list, matching: _text('Aug')), findsNothing);
    });

    testWidgets('an added setup is numbered by creation order, as in the '
        'Exercise picker', (tester) async {
      final older = _selection(
        exercise: 'synthetic-curl',
        context: 'curl-z-older',
        label: 'Synthetic curl',
      );
      final newer = _selection(
        exercise: 'synthetic-curl',
        context: 'curl-a-newer',
        label: 'Synthetic curl',
      );
      final setups = [
        ProgressSetupHistory(selection: newer, createdAt: '2026-11-10T00:00Z'),
        ProgressSetupHistory(selection: older, createdAt: '2026-10-01T00:00Z'),
      ];
      await _pump(
        tester,
        _source(
          Stream.value(
            _ready([_row('n1', '2026-11-24', session: 'b', selection: newer)]),
          ),
          prs: Stream.value([_pr('synthetic-curl', '2026-11-24')]),
          setups: Stream.value(setups),
        ),
      );
      await tester.pump();
      // The newer context sorts first by id, but was created second.
      expect(_text('Setup 3 · Tue 24 Nov'), findsOneWidget);
      expect(_text('Added setup'), findsNothing);
    });

    testWidgets('PR weights use the display unit formatter', (tester) async {
      final units = UnitService();
      // Display only: the unbound service keeps lb without persisting it.
      unawaited(units.setUnit(Unit.lb));
      await _pump(
        tester,
        _source(
          Stream.value(_ready(_twoWeeks())),
          prs: Stream.value([_pr('synthetic-press', '2026-11-23')]),
        ),
        units: units,
      );
      final expected = '${units.fmtWt(102.5)}${units.uLabel}';
      expect(expected, '226lb');
      expect(_text(expected), findsOneWidget);
    });

    testWidgets('PR stream loading, unavailable and empty are distinct', (
      tester,
    ) async {
      final prs = StreamController<List<TodayRecentPr>>.broadcast();
      addTearDown(prs.close);
      await _pump(
        tester,
        _source(Stream.value(_ready(_twoWeeks())), prs: prs.stream),
      );
      expect(
        find.byKey(const Key('progress-overview-prs-loading')),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('Loading recent PRs…'), findsOneWidget);

      prs.add(const []);
      await tester.pump();
      await tester.pump();
      expect(find.text('No PRs in the last 12 weeks'), findsOneWidget);

      prs.addError(StateError('synthetic'));
      await tester.pump();
      await tester.pump();
      expect(
        find.text('Recent PRs unavailable. They could not be loaded.'),
        findsOneWidget,
      );
    });
  });

  group('A9 empty, loading and unavailable', () {
    testWidgets('a fresh profile shows a plain empty state', (tester) async {
      await _pump(
        tester,
        _source(
          Stream.value(_ready(const [])),
          prs: Stream.value([_pr('legacy-bench', '2026-11-23')]),
        ),
      );
      expect(find.byKey(const Key('progress-overview-empty')), findsOneWidget);
      expect(find.text('No sessions in the last 12 weeks'), findsOneWidget);
      expect(find.byType(WeekColumns), findsNothing);
      expect(find.text('RECENT PRS'), findsNothing);
      expect(find.byKey(const Key('progress-overview-prs')), findsNothing);
      expect(_text('0 sessions'), findsNothing);
    });

    testWidgets('legacy-only PRs and sets never become rows', (tester) async {
      // The snapshot carries only catalog-backed rows (T1); a PR of an
      // exercise without them is not listed.
      await _pump(
        tester,
        _source(
          Stream.value(_ready([_row('a1', '2026-11-23')])),
          prs: Stream.value([_pr('legacy-bench', '2026-11-23')]),
        ),
      );
      expect(find.text('No PRs in the last 12 weeks'), findsOneWidget);
      expect(find.byKey(const Key('progress-overview-prs')), findsNothing);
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
      expect(find.byType(WeekColumns), findsNothing);

      snapshots.add(ProgressSetsSnapshot.unavailable(_window));
      await tester.pump();
      await tester.pump();
      expect(
        find.text('Training weeks unavailable. They could not be loaded.'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('progress-overview-empty')), findsNothing);
      expect(_text('0 sessions'), findsNothing);

      snapshots.add(_ready(_twoWeeks()));
      await tester.pump();
      await tester.pump();
      expect(find.byType(WeekColumns), findsOneWidget);

      snapshots.addError(StateError('synthetic'));
      await tester.pump();
      await tester.pump();
      expect(
        find.byKey(const Key('progress-overview-unavailable')),
        findsOneWidget,
      );
    });

    testWidgets('the empty state keeps the unqualified count', (tester) async {
      await _pump(
        tester,
        _source(Stream.value(_ready(const [], unqualified: 1))),
      );
      expect(find.byKey(const Key('progress-overview-empty')), findsOneWidget);
      expect(
        find.text('1 session without a valid date is not counted.'),
        findsOneWidget,
      );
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
      expect(find.byType(WeekColumns), findsNothing);
      await unmount(tester);
    });

    testWidgets('finished sessions fill their weeks and live-update', (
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
      final columns = tester.widget<WeekColumns>(find.byType(WeekColumns));
      expect(columns.weeks.last.value, isNull);
      expect(columns.weeks[10].value, 2);
      expect(_text('1 session · 2 working sets'), findsOneWidget);
      // The newest week is selected and has no sessions.
      expect(
        find.descendant(
          of: find.byKey(const Key('progress-overview-selected-week')),
          matching: find.text('No sessions'),
        ),
        findsOneWidget,
      );
      // No PR stored: the read finds none.
      expect(find.text('No PRs in the last 12 weeks'), findsOneWidget);

      await tester.runAsync(
        () => finish('monday', '2026-11-23', [(id: 'mon-1', warmup: false)]),
      );
      await settleReal(tester);
      final updated = tester.widget<WeekColumns>(find.byType(WeekColumns));
      expect(updated.weeks.last.value, 1);
      expect(_text('2 sessions · 3 working sets'), findsOneWidget);
      await unmount(tester);
    });
  });

  group('A10 layout', () {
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
            nickname: w == 4 ? 'Hammer Strength Iso-Lateral Brustpresse' : '',
          ),
        ),
    ];
    final prs = [
      for (var w = 10; w >= 0; w -= 2)
        _pr(
          'long-$w',
          progressAddWeeks('2026-09-07', w),
          weight: 1234.75,
          reps: 120,
        ),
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
            _source(Stream.value(snapshot), prs: Stream.value(prs)),
            locale: c.locale,
          );
          if (state == 'weeks') {
            expect(
              find.byKey(const Key('progress-overview-prs')),
              findsOneWidget,
            );
            // Select an empty week so its words are laid out too.
            await tester.tap(find.byKey(const ValueKey('week-column-none-11')));
            await tester.pump(const Duration(milliseconds: 400));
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
