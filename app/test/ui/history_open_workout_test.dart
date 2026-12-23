import 'dart:ui' show Tristate;

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/catalog_ui/catalog_media_widgets.dart';
import 'package:alkion/catalog_ui/catalog_set_format.dart';
import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/domain/local_action.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/ui/history_screen.dart';
import 'package:alkion/util/dates.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/pump_until.dart';
import '../support/screen_harness.dart';

// An open History workout (A3): one row per exercise with its artwork, its
// sets wrapping in logged order, the unit written once only when every set
// shares it, the stored text exactly, PR sets marked and the actions.
// Synthetic catalog and a disposable store only.

/// One finished catalog workout, written by the production finish: [sets]
/// are (exercise, metrics, warm-up).
Future<void> _finishCatalogWorkout(
  LocalDatabase d,
  String id,
  DateTime day,
  String label,
  List<(CatalogOwnedSelection, Map<String, (String, String)>, bool)> sets,
) async {
  final executions = CatalogExecutionRepository.local(d);
  final writer = WorkoutRepository.local(d);
  final dependencies = <String, OperationDependency>{};
  final writes = <SetWrite>[];
  for (final (owned, metrics, warmup) in sets) {
    for (final dependency in await executions.dependenciesForSelection(
      owned.selection,
    )) {
      dependencies[dependency.operationId] = dependency;
    }
    writes.add(
      SetWrite(
        id: '$id-${writes.length}',
        exerciseId: owned.selection.exerciseId,
        setNumber: writes.length + 1,
        weightKg: null,
        reps: 0,
        rir: warmup ? null : 2,
        isWarmup: warmup,
        blockId: '$id-${owned.selection.exerciseId}',
        catalog: CatalogSetEvidence(
          selection: owned.selection,
          metrics: {
            for (final MapEntry(key: metric, value: (raw, unit))
                in metrics.entries)
              metric: CatalogMetricEvidence.fromInput(
                raw,
                metric: metric,
                unit: unit,
              ),
          },
        ),
      ),
    );
  }
  final draft = await d.readTransaction(
    (tx) => tx.localState(LocalStateKind.draft, WorkoutRepository.activeKey),
  );
  final draftRevision = await commitWorkflowState(
    d,
    PreparedWorkflowState(
      d,
      {'draftId': id},
      {'draftId': id, 'restStart': null, 'restTotal': 0},
      draft?['revision'] as int? ?? 0,
    ),
  );
  await writer.commitPrepared(
    writer.prepareFinish(
      write: SessionWrite(
        id: id,
        dateIso: isoDate(day),
        splitLabel: label,
        durationMin: 57,
        sets: writes,
      ),
      baseRevision: 0,
      setBases: const {},
      recovery: const {'synthetic_fixture': 'history-open-capture'},
      draftRevision: draftRevision,
      draftId: id,
      dependencies: dependencies.values.toList(),
    ),
  );
}

/// Synthetic History with one workout to open (also the visual capture's): a bench with artwork,
/// several sets in one unit and a PR over last week; a curl logged in kg and
/// lb; a timed hold; a custom row whose stored `7.50` stays as stored.
Future<void> seedOpenHistory(FixtureDatabase d, CatalogBundle bundle) async {
  final bench = await seedCatalogExercise(
    d,
    bundle,
    SyntheticVariant.artworkBench,
  );
  final curl = await seedCatalogExercise(d, bundle, SyntheticVariant.curl);
  final hold = await seedCatalogExercise(
    d,
    bundle,
    SyntheticVariant.forProfile('duration_reps_optional'),
  );
  final row = await seedCustomExercise(d, bundle, 'Synthetic band row');
  Map<String, (String, String)> lift(
    String kg,
    String reps, [
    String u = 'kg',
  ]) => {'reported_load': (kg, u), 'repetitions': (reps, 'count')};
  final now = DateTime.now();
  await _finishCatalogWorkout(
    d,
    'open-earlier',
    DateTime(now.year, now.month, now.day - 7),
    'Upper heavy · bench focus',
    [(bench, lift('80', '5'), false), (bench, lift('95', '3'), false)],
  );
  await _finishCatalogWorkout(
    d,
    'open-today',
    DateTime(now.year, now.month, now.day),
    'Upper heavy · bench focus',
    [
      (bench, lift('60', '5'), true),
      (bench, lift('80', '3'), false),
      (bench, lift('100', '2'), false),
      (bench, lift('107.5', '5'), false),
      (bench, lift('107.5', '5'), false),
      (bench, lift('107.5', '4'), false),
      (curl, lift('12.5', '10'), false),
      (curl, lift('30', '8', 'lb'), false),
      (hold, {'duration': ('60', 's')}, false),
      (hold, {'duration': ('45', 's')}, false),
      (hold, {'duration': ('45', 's')}, false),
      (row, lift('30', '10'), false),
      (row, lift('7.50', '12'), false),
    ],
  );
}

const _bench = 'Synthetic bench';
const _curl = 'Neutral dumbbell curl';
const _hold = 'Synthetic duration_reps_optional';
const _row = 'Synthetic band row';

/// The row of the exercise named [name] in the open workout.
Finder exerciseRow(String name) => find
    .ancestor(of: find.textContaining(name), matching: find.byType(TextButton))
    .first;

/// The visible texts of [name]'s set flow, in reading order (top, then left).
List<String> setTexts(WidgetTester tester, String name) {
  final wrap = find.descendant(
    of: exerciseRow(name),
    matching: find.byType(Wrap),
  );
  final texts = find.descendant(of: wrap, matching: find.byType(Text));
  final items =
      [
        for (final e in texts.evaluate())
          (
            rect: tester.getRect(find.byWidget(e.widget)),
            text: switch (e.widget) {
              Text(:final data?) => data,
              Text(:final textSpan?) => textSpan.toPlainText(),
              _ => '',
            },
          ),
      ]..sort((a, b) {
        final dy = a.rect.center.dy - b.rect.center.dy;
        if (dy.abs() > 4) return dy.sign.toInt();
        return a.rect.left.compareTo(b.rect.left);
      });
  return [for (final i in items) i.text];
}

void main() {
  group('the shared unit', () {
    final l = lookupAppLocalizations(const Locale('en'));
    CatalogSetEvidence set(String profile, Map<String, (String, String)> m) =>
        CatalogSetEvidence(
          selection: CatalogSelectionEvidence(
            exerciseId: 'synthetic-exercise',
            contextId: 'synthetic-context',
            contextRevision: 1,
            displayLabel: 'Synthetic exercise',
            profile: CatalogMeasurementProfileEvidence.forKey(profile),
          ),
          metrics: {
            for (final MapEntry(key: metric, value: (raw, unit)) in m.entries)
              metric: CatalogMetricEvidence.fromInput(
                raw,
                metric: metric,
                unit: unit,
              ),
          },
        );
    CatalogSetEvidence lift(String load, String reps, [String unit = 'kg']) =>
        set('load_reps', {
          'reported_load': (load, unit),
          'repetitions': (reps, 'count'),
        });
    CatalogSetEvidence timed(String s) =>
        set('duration_reps_optional', {'duration': (s, 's')});
    List<List<CatalogSetRun>> runs(List<CatalogSetEvidence> sets) => [
      for (final s in sets) catalogSetRuns(s, l),
    ];
    String flow(List<CatalogSetEvidence> sets) {
      final r = runs(sets);
      final unit = catalogSharedUnit(r);
      return [
        ?unit,
        for (final s in r)
          (unit == null ? s : catalogRunsWithoutUnit(s))
              .map((run) => run.text)
              .join(),
      ].join('  ');
    }

    test('is written once when every set is load × reps in one unit', () {
      expect(flow([lift('50', '6'), lift('62.5', '4')]), 'kg  50×6  62.5×4');
      expect(flow([lift('100', '5', 'lb')]), 'lb  100×5');
    });

    test('stays with each set when the units or shapes differ', () {
      expect(
        flow([lift('12.5', '10'), lift('30', '8', 'lb')]),
        '12.5 kg × 10  30 lb × 8',
      );
      expect(
        flow([
          lift('40', '8'),
          set('load_reps', {'repetitions': ('8', 'count')}),
        ]),
        '40 kg × 8  8 reps',
      );
    });

    test('stays with each single quantity', () {
      expect(flow([timed('60'), timed('45'), timed('45')]), '60 s  45 s  45 s');
      expect(
        flow([
          set('load_reps', {'repetitions': ('12', 'count')}),
          set('load_reps', {'repetitions': ('15', 'count')}),
        ]),
        '12 reps  15 reps',
      );
    });

    test('values stay the stored text, and a set without a valid metric '
        'does not decide', () {
      final sets = [lift('7.50', '12'), lift('062.50', '4')];
      expect(flow(sets), 'kg  7.50×12  062.50×4');
      final empty = set('load_reps', {});
      expect(catalogSetRuns(empty, l), isEmpty);
      expect(catalogSharedUnit(runs([lift('50', '6'), empty])), 'kg');
      expect(catalogSharedUnit(runs([empty])), isNull);
    });
  });

  group('an open workout', () {
    final harness = ScreenHarness();
    tearDown(harness.close);

    Future<void> openWorkout(
      WidgetTester tester, {
      double width = 412,
      double textScale = 1,
      Locale locale = const Locale('en'),
    }) async {
      final bundle = syntheticCatalogBundle(artwork: true);
      await harness.open(
        tester,
        catalog: bundle,
        seed: (d) => seedOpenHistory(d, bundle),
      );
      setPhone(tester, width: width, height: 1400, textScale: textScale);
      await tester.pumpWidget(
        harness.wrap(const Scaffold(body: HistoryScreen()), locale: locale),
      );
      final open = find.byKey(const ValueKey('history-expand-open-today'));
      await settleUntilFound(tester, open, where: 'History');
      await tester.ensureVisible(open);
      // The row is built before the reveal lets a tap through.
      await tapWhenReady(
        tester,
        open,
        reason: 'the History row to take a tap under the reveal',
      );
      await settleUntilFound(
        tester,
        find.byType(SessionCardBody),
        where: 'the open workout',
      );
      // The body is open once its actions are built and its size stops
      // changing from one tick to the next.
      final body = find.byType(SessionCardBody);
      final actions = find.byKey(const ValueKey('history-add-exercise'));
      Rect? last;
      await pumpUntil(tester, () {
        if (actions.evaluate().isEmpty) return false;
        final now = tester.getRect(body);
        final stable = now == last;
        last = now;
        return stable;
      }, reason: 'the open workout to be built and to stop growing');
    }

    testWidgets('opens in place under its row, expanded in semantics', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await openWorkout(tester);
      final header = find.byKey(const ValueKey('history-expand-open-today'));
      expect(
        tester.getSemantics(header).flagsCollection.isExpanded,
        Tristate.isTrue,
      );
      final body = find.byType(SessionCardBody);
      expect(
        find.ancestor(of: body, matching: find.byType(SessionCard)),
        findsOneWidget,
      );
      expect(
        tester.getRect(body).top,
        greaterThanOrEqualTo(tester.getRect(header).bottom - 0.01),
      );
      semantics.dispose();
      await harness.unmount(tester);
    });

    testWidgets('each exercise shows its artwork, or the neutral tile', (
      tester,
    ) async {
      await openWorkout(tester);
      expect(
        find.descendant(
          of: exerciseRow(_bench),
          matching: find.byType(CatalogArtworkThumbnail),
        ),
        findsOneWidget,
      );
      for (final name in [_curl, _hold, _row]) {
        final row = exerciseRow(name);
        expect(
          find.descendant(
            of: row,
            matching: find.byKey(const Key('slot-thumbnail-neutral')),
          ),
          findsOneWidget,
          reason: name,
        );
        expect(
          tester.getSize(
            find.descendant(
              of: row,
              matching: find.byKey(const Key('slot-thumbnail-neutral')),
            ),
          ),
          const Size(44, 48),
        );
      }
      await harness.unmount(tester);
    });

    testWidgets('sets read in logged order, the unit once only when shared, '
        'the stored text exactly', (tester) async {
      await openWorkout(tester);
      expect(setTexts(tester, _bench), [
        'kg',
        '60×5',
        '80×3',
        '100×2',
        '107.5×5',
        '107.5×5',
        '107.5×4',
      ]);
      // Mixed units and single quantities keep their full text.
      expect(setTexts(tester, _curl), ['12.5 kg × 10', '30 lb × 8']);
      expect(setTexts(tester, _hold), ['60 s', '45 s', '45 s']);
      // `7.50` is stored text, never reformatted to `7.5`.
      expect(setTexts(tester, _row), ['kg', '30×10', '7.50×12']);
      expect(find.text('7.5×12'), findsNothing);
      await harness.unmount(tester);
    });

    testWidgets('sets wrap across the width on a narrow screen', (
      tester,
    ) async {
      await openWorkout(tester, width: 320, textScale: 2);
      final wrap = find.descendant(
        of: exerciseRow(_bench),
        matching: find.byType(Wrap),
      );
      final tops = {
        for (final e
            in find
                .descendant(of: wrap, matching: find.byType(Text))
                .evaluate())
          tester.getRect(find.byWidget(e.widget)).top.round(),
      };
      expect(tops.length, greaterThan(1), reason: 'one flow over lines');
      // Still in logged order, read line by line.
      expect(setTexts(tester, _bench).skip(1).toList(), [
        '60×5',
        '80×3',
        '100×2',
        '107.5×5',
        '107.5×5',
        '107.5×4',
      ]);
      expect(tester.getRect(wrap).right, lessThanOrEqualTo(320));
      await harness.unmount(tester);
    });

    testWidgets('a stored PR set carries the accent PR glyph beside it', (
      tester,
    ) async {
      await openWorkout(tester);
      final mark = find.byKey(const Key('history-catalog-pr'));
      expect(mark, findsOneWidget);
      expect(
        find.descendant(of: exerciseRow(_bench), matching: mark),
        findsOneWidget,
      );
      // Beside its set, in the same item of the flow.
      final item = find.ancestor(of: mark, matching: find.byType(FittedBox));
      expect(
        find.descendant(of: item.first, matching: find.text('107.5×5')),
        findsOneWidget,
      );
      await harness.unmount(tester);
    });

    testWidgets('the actions keep their keys, order and 48 dp targets', (
      tester,
    ) async {
      await openWorkout(tester);
      final add = find.byKey(const ValueKey('history-add-exercise'));
      final delete = find.byKey(const ValueKey('history-delete-session'));
      await scrollIntoView(tester, find.byType(HistoryScreen), delete);
      for (final action in [add, delete]) {
        expect(tester.getSize(action).height, greaterThanOrEqualTo(48));
      }
      // One row, Add exercise first, Delete at the trailing edge.
      expect(
        tester.getRect(add).center.dy,
        closeTo(tester.getRect(delete).center.dy, 0.01),
      );
      expect(tester.getRect(add).right, lessThan(tester.getRect(delete).left));
      expect(tester.getRect(delete).right, closeTo(412 - 16, 0.01));
      // Each exercise row opens its editor and meets the target too.
      expect(tester.getSize(exerciseRow(_bench)).height, greaterThan(48));
      await harness.unmount(tester);
    });

    for (final c in layoutConditions) {
      final name = describeCondition(c);
      testWidgets('holds with the workout open at $name', (tester) async {
        await openWorkout(
          tester,
          width: c.width,
          textScale: c.textScale,
          locale: c.locale,
        );
        await expectLayoutHoldsWhileScrolling(
          tester,
          find.byType(HistoryScreen),
          'History open $name',
        );
        await harness.unmount(tester);
      });
    }
  });
}
