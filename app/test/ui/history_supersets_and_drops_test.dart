import 'dart:convert';

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/export/alkion_exports.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/session/catalog_set_values_editor.dart';
import 'package:alkion/session/session_summary_screen.dart';
import 'package:alkion/ui/catalog_history_editor.dart';
import 'package:alkion/ui/history_screen.dart';
import 'package:alkion/ui/workout_sections.dart';
import 'package:alkion/units/unit_format.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:alkion/util/dates.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../alkion/workflows/history_extreme_shell_test.dart' show historyVolume;
import '../support/finished_catalog_workout.dart';
import '../support/pump_until.dart';
import '../support/screen_harness.dart';

// Supersets and drop sets after the workout (S14, S15): History, its editor,
// the summary and the export of the same finished workouts. Synthetic catalog
// and a disposable store only.

const _phone = (width: 412.0, textScale: 1.0, locale: Locale('en'));
const _bracket = Key('superset-bracket');
final _en = lookupAppLocalizations(const Locale('en'));

void main() {
  final harness = ScreenHarness();
  tearDown(harness.close);

  late CatalogOwnedSelection curl, press, cable;

  Future<void> open(
    WidgetTester tester,
    Future<void> Function(FixtureDatabase d) seed, {
    bool artwork = false,
  }) async {
    final CatalogBundle bundle = syntheticCatalogBundle(artwork: artwork);
    await harness.open(
      tester,
      catalog: bundle,
      seed: (d) async {
        curl = await seedCatalogExercise(d, bundle, SyntheticVariant.curl);
        press = await seedCatalogExercise(
          d,
          bundle,
          SyntheticVariant.standingPress,
        );
        cable = await seedCatalogExercise(
          d,
          bundle,
          SyntheticVariant.preacherCurl,
        );
        await seed(d);
      },
    );
  }

  /// Curl (its last set with three drops) and press in a superset, then the
  /// cable curl on its own.
  Future<void> seedSuperset(FixtureDatabase d) => finishCatalogWorkout(
    d,
    'w',
    DateTime.now(),
    [
      (curl, '60', '8', false),
      (curl, '60', '8', false),
      (press, '40', '10', false),
      (cable, '30', '12', false),
    ],
    drops: const {
      1: [('47.5', '8'), ('37.5', '7'), ('30', '6')],
    },
    supersets: {curl.exercise.id: 'x', press.exercise.id: 'x'},
  );

  Future<void> showHistory(
    WidgetTester tester,
    String id, {
    LayoutCondition c = _phone,
  }) async {
    setPhone(tester, width: c.width, height: 1400, textScale: c.textScale);
    await tester.pumpWidget(
      harness.wrap(const Scaffold(body: HistoryScreen()), locale: c.locale),
    );
    final row = find.byKey(ValueKey('history-expand-$id'));
    await settleUntilFound(tester, row, where: 'History');
    await tester.ensureVisible(row);
    await settleUntilFound(tester, row.hitTestable(), where: 'the row');
    await tester.tap(row);
    await settleUntilFound(
      tester,
      find.byType(SessionCardBody),
      where: 'the open workout',
    );
    await settleReal(tester, ticks: 10);
  }

  Future<void> showSummary(
    WidgetTester tester,
    String id, {
    LayoutCondition c = _phone,
  }) async {
    setPhone(tester, width: c.width, height: 1400, textScale: c.textScale);
    await tester.pumpWidget(
      harness.wrap(SessionSummaryScreen(sessionId: id), locale: c.locale),
    );
    await pumpUntilFound(tester, find.byType(SummaryExerciseRow));
    await settleReal(tester, ticks: 10);
  }

  /// The one workout of today's export.
  Future<Map<String, dynamic>> exported(WidgetTester tester) async {
    final today = isoDate(DateTime.now());
    final document = await tester.runAsync(
      () => harness.database.readTransaction(
        (tx) => buildHistoryExport(
          tx,
          from: today,
          to: today,
          exportedAt: '2026-12-23T08:00:00Z',
        ),
      ),
    );
    final decoded = jsonDecode(utf8.decode(exportBytes(document!))) as Map;
    expect(decoded['version'], 2);
    return ((decoded['sessions'] as List).single as Map)
        .cast<String, dynamic>();
  }

  Finder row(String name) => find
      .ancestor(
        of: find.textContaining(name),
        matching: find.byType(TextButton),
      )
      .first;

  testWidgets('A3 60 × 8 with two drops: one set, 1,122.5 kg and the record '
      'on 60 × 8, in History, the summary and the export', (tester) async {
    await open(tester, (d) async {
      final now = DateTime.now();
      // Its drop is heavier than the later set and is no record to beat.
      await finishCatalogWorkout(
        d,
        'earlier',
        DateTime(now.year, now.month, now.day - 1),
        [(curl, '50', '8', false)],
        drops: const {
          0: [('90', '2')],
        },
      );
      await finishCatalogWorkout(
        d,
        'w',
        now,
        [(curl, '60', '8', false)],
        drops: const {
          0: [('47.5', '8'), ('37.5', '7')],
        },
      );
    });
    final volume = fmtVolume(1122.5, Unit.kg);

    await showHistory(tester, 'w');
    final item = row(curl.selection.displayLabel);
    for (final text in ['kg', '60×8', '↓47.5×8', '↓37.5×7']) {
      expect(
        find.descendant(of: item, matching: find.text(text)),
        findsOneWidget,
        reason: text,
      );
    }
    // The record's mark stands with the set's own values.
    expect(
      find.descendant(
        of: find
            .ancestor(
              of: find.byKey(const Key('history-catalog-pr')),
              matching: find.byType(FittedBox),
            )
            .first,
        matching: find.text('60×8'),
      ),
      findsOneWidget,
    );
    final semantics = tester.ensureSemantics();
    expect(
      tester.getSemantics(item).label,
      allOf(contains('drop 47.5 kg × 8'), contains('drop 37.5 kg × 7')),
    );
    semantics.dispose();
    final card = tester
        .widgetList<SessionCard>(find.byType(SessionCard))
        .singleWhere((card) => card.session.id == 'w');
    expect(card.session.volumeEvidence!.known, 1);
    expect(card.session.volumeEvidence!.total, 1);
    expect(card.session.volumeEvidence!.knownSum.displayKg(), 1122.5);
    // With the earlier workout's 50 × 8 and 90 × 2.
    expect(historyVolume(fmtVolume(1702.5, Unit.kg)), findsOneWidget);
    expect(find.byKey(_bracket), findsNothing);

    await showSummary(tester, 'w');
    Finder tile(String name) => find.byKey(ValueKey('summary-stat-$name'));
    expect(
      find.descendant(of: tile('volume'), matching: find.text(volume)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: tile('sets'), matching: find.text('1')),
      findsOneWidget,
    );
    final spoken = tester.ensureSemantics();
    expect(
      tester.getSemantics(find.text('60 kg × 8')).label,
      '60 kg × 8\ndrop 47.5 kg × 8\ndrop 37.5 kg × 7\nRIR 2',
    );
    spoken.dispose();
    expect(find.text('↓47.5×8'), findsOneWidget);
    expect(find.text('↓37.5×7'), findsOneWidget);

    final exercise =
        ((await exported(tester))['exercises'] as List).single as Map;
    expect(exercise.containsKey('superset'), isFalse);
    final set = (exercise['sets'] as List).single as Map;
    List<String> raw(Map<dynamic, dynamic> part) => [
      for (final metric in ['reported_load', 'repetitions'])
        (part[metric] as Map)['raw'] as String,
    ];
    expect(raw(set['measurements'] as Map), ['60', '8']);
    expect((set['drops'] as List).map((drop) => raw(drop as Map)), [
      ['47.5', '8'],
      ['37.5', '7'],
    ]);
    await harness.unmount(tester);
  });

  testWidgets('A17 a superset stands under its label and bracket in History '
      'and the summary, and is numbered in the export', (tester) async {
    await open(tester, seedSuperset);
    final names = [
      for (final owned in [curl, press, cable]) owned.selection.displayLabel,
    ];
    void expectBracket(Finder Function(String name) rowOf) {
      expect(find.byKey(_bracket), findsOneWidget);
      expect(find.text(_en.superset.toUpperCase()), findsOneWidget);
      final semantics = tester.ensureSemantics();
      expect(
        find.bySemanticsLabel('${_en.superset}: ${names[0]}, ${names[1]}'),
        findsOneWidget,
      );
      semantics.dispose();
      final bracket = tester.getRect(find.byKey(_bracket));
      final rows = [for (final name in names) tester.getRect(rowOf(name))];
      expect(bracket.top, inInclusiveRange(rows[0].top, rows[0].bottom));
      expect(bracket.bottom, inInclusiveRange(rows[1].top, rows[1].bottom));
      expect(rows[2].top, greaterThan(rows[1].bottom));
    }

    await showHistory(tester, 'w');
    expectBracket(row);
    await showSummary(tester, 'w');
    expectBracket(
      (name) => find.ancestor(
        of: find.text(name),
        matching: find.byType(SummaryExerciseRow),
      ),
    );
    expect(
      [
        for (final e in (await exported(tester))['exercises'] as List)
          (e as Map)['superset'],
      ],
      [1, 1, null],
    );
    await harness.unmount(tester);
  });

  testWidgets('A4 an ID on separated exercises, on one or on some sets reads '
      'as ordinary exercises in History, the summary and the export', (
    tester,
  ) async {
    await open(tester, seedSuperset);
    for (final (name, ids) in [
      ('separated exercises', ['x', 'x', null, 'x']),
      ('one exercise', ['x', 'x', null, null]),
      ('some sets of an exercise', ['x', null, 'x', null]),
    ]) {
      await tester.runAsync(
        () => harness.database.writeTransaction((tx) async {
          for (final (i, id) in ids.indexed) {
            await tx.execute(
              'UPDATE sets SET superset_id=? WHERE profile_id=? AND id=?',
              [id, tx.profileId, 'w-$i'],
            );
          }
        }),
      );
      await tester.pumpWidget(const SizedBox());
      await showHistory(tester, 'w');
      expect(find.byKey(_bracket), findsNothing, reason: name);
      expect(find.text(_en.superset.toUpperCase()), findsNothing, reason: name);
      await showSummary(tester, 'w');
      expect(find.byKey(_bracket), findsNothing, reason: name);
      expect(
        ((await exported(tester))['exercises'] as List).where(
          (e) => (e as Map).containsKey('superset'),
        ),
        isEmpty,
        reason: name,
      );
    }
    await harness.unmount(tester);
  });

  test('A4 the sections of a superset are together only where they stand '
      'together', () {
    CatalogSetEvidence evidence(String context) => CatalogSetEvidence(
      selection: CatalogSelectionEvidence(
        exerciseId: 'synthetic',
        contextId: context,
        contextRevision: 1,
        profile: CatalogMeasurementProfileEvidence.forKey('load_reps'),
        displayLabel: 'Synthetic',
      ),
      metrics: loadAndReps('20', '8'),
    );
    var number = 0;
    LoggedSet set(String block, String? superset, [String setup = 'a']) =>
        LoggedSet(
          id: 'set-${++number}',
          exerciseId: block,
          setNumber: number,
          weightKg: 20,
          reps: 8,
          isWarmup: false,
          isTopSet: false,
          isPr: false,
          blockId: block,
          supersetId: superset,
          catalog: evidence(setup),
        );
    List<String> read(List<LoggedSet> sets) => [
      for (final group in workoutSectionGroups(groupSetsIntoBlocks(sets)))
        '${group.isSuperset ? 'superset ' : ''}'
            '${group.sections.map((s) => s.sets.first.blockId).join()}',
    ];
    expect(read([set('A', 'x'), set('B', 'x'), set('C', null)]), [
      'superset AB',
      'C',
    ]);
    // Two setups are two sections of one exercise.
    expect(read([set('A', 'x'), set('A', 'x', 'b'), set('B', 'x')]), [
      'superset AAB',
    ]);
    expect(read([set('A', 'x'), set('A', 'x', 'b')]), ['A', 'A']);
    // A set added later at the end keeps its own section.
    expect(
      read([set('A', 'x'), set('B', 'x'), set('C', null), set('A', 'x')]),
      ['superset AB', 'C', 'A'],
    );
    // So do sets added later to each of its exercises.
    expect(
      read([
        set('A', 'x'),
        set('B', 'x'),
        set('C', null),
        set('A', 'x'),
        set('B', 'x'),
      ]),
      ['superset AB', 'C', 'A', 'B'],
    );
    // Directly beside its superset a later section joins it.
    expect(read([set('A', 'x'), set('B', 'x'), set('A', 'x')]), [
      'superset ABA',
    ]);
    // Two supersets next to each other stay two.
    expect(read([set('A', 'x'), set('B', 'x'), set('C', 'y'), set('D', 'y')]), [
      'superset AB',
      'superset CD',
    ]);
    expect(read([]), isEmpty);
  });

  testWidgets('A17 the History editor edits, adds and deletes drops, which '
      'the store keeps', (tester) async {
    await open(tester, seedSuperset);
    Future<List<List<String>>> stored(String id) async {
      final sets = await tester.runAsync(
        () => SessionRepository.local(harness.database).setsForSession('w'),
      );
      final set = sets!.singleWhere((set) => set.id == id);
      expect(set.supersetId, 'x');
      return [
        for (final part in [set.catalog!.metrics, ...set.catalog!.drops])
          [
            part['reported_load']!.raw! as String,
            part['repetitions']!.raw! as String,
          ],
      ];
    }

    Future<void> edit(Future<void> Function() change) async {
      await tester.tap(row(curl.selection.displayLabel));
      await settleUntilFound(
        tester,
        find.byType(CatalogHistoryEditor),
        where: 'the editor',
      );
      await settleReal(tester, ticks: 10);
      await change();
      await settleReal(tester, ticks: 4);
      await tester.tap(find.text(_en.commonSave));
      for (
        var i = 0;
        i < 100 && find.byType(CatalogHistoryEditor).evaluate().isNotEmpty;
        i++
      ) {
        await settleReal(tester, ticks: 1);
      }
      expect(find.byType(CatalogHistoryEditor), findsNothing);
      await settleReal(tester, ticks: 10);
    }

    // The set's own values and each drop, from the top.
    void type(int part, String metric, String text) => tester
        .widgetList<CatalogSetValuesEditor>(
          find.byType(CatalogSetValuesEditor, skipOffstage: false),
        )
        .elementAt(part)
        .onMetricChanged(
          metric,
          text,
          metric == 'repetitions' ? 'count' : 'kg',
        );

    await showHistory(tester, 'w');
    tester.view.physicalSize = const Size(824, 8000);
    await settleReal(tester, ticks: 4);

    await edit(() async {
      expect(find.text(_en.historyDrop(3)), findsOneWidget);
      type(2, 'reported_load', '45');
      // The set's own values, which keep its drops.
      type(1, 'repetitions', '9');
    });
    expect(await stored('w-1'), [
      ['60', '9'],
      ['45', '8'],
      ['37.5', '7'],
      ['30', '6'],
    ]);
    expect(find.text('↓45×8'), findsOneWidget);

    await edit(() async {
      await tester.tap(find.byTooltip(_en.historyRemoveDrop(2)));
      await settleReal(tester, ticks: 4);
      expect(find.text(_en.historyDrop(3)), findsNothing);
      // The second set's: a new drop opens lighter than the part before.
      await tester.tap(find.text(_en.historyAddDrop).last);
      await settleReal(tester, ticks: 4);
      type(4, 'reported_load', '22');
      await tester.tap(find.text(_en.historyAddDrop).first);
    });
    expect(await stored('w-1'), [
      ['60', '9'],
      ['45', '8'],
      ['30', '6'],
      ['22', '6'],
    ]);
    expect(await stored('w-0'), [
      ['60', '8'],
      ['47.5', '8'],
    ]);

    await edit(
      () => tester.tap(find.byTooltip(_en.historyRemoveDrop(1)).first),
    );
    expect(await stored('w-0'), [
      ['60', '8'],
    ]);
    expect(find.byKey(_bracket), findsOneWidget);
    expect(tester.takeException(), isNull);
    await harness.unmount(tester);
  });

  // Spanish is outside the sweep's locales.
  for (final c in [
    ...layoutConditions,
    for (final width in [320.0, 412.0])
      for (final textScale in [1.0, 2.0])
        (width: width, textScale: textScale, locale: const Locale('es')),
  ]) {
    final name = describeCondition(c);
    testWidgets('A15 a superset with three drops holds in History, its editor '
        'and the summary at $name', (tester) async {
      await open(tester, seedSuperset, artwork: true);
      await showSummary(tester, 'w', c: c);
      await expectLayoutHoldsWhileScrolling(
        tester,
        find.byType(SessionSummaryScreen),
        'Summary $name',
      );
      await showHistory(tester, 'w', c: c);
      await expectLayoutHoldsWhileScrolling(
        tester,
        find.byType(HistoryScreen),
        'History $name',
      );
      // No drop is cut off or leaves the screen.
      for (final drop in ['↓47.5×8', '↓37.5×7', '↓30×6']) {
        expect(
          tester.getRect(find.text(drop)).right,
          lessThanOrEqualTo(c.width),
        );
      }
      final item = row(curl.selection.displayLabel);
      await scrollIntoView(tester, find.byType(HistoryScreen), item);
      await tester.tap(item);
      final editor = find.byType(CatalogHistoryEditor);
      await settleUntilFound(tester, editor, where: 'the editor');
      await settleReal(tester, ticks: 10);
      await expectLayoutHoldsWhileScrolling(tester, editor, 'Editor $name');
      final l = lookupAppLocalizations(c.locale);
      final remove = find.ancestor(
        of: find.byTooltip(l.historyRemoveDrop(1)),
        matching: find.byType(IconButton),
      );
      await scrollIntoView(tester, editor, remove);
      expect(tester.getSize(remove).shortestSide, greaterThanOrEqualTo(48));
      await harness.unmount(tester);
    });
  }
}
