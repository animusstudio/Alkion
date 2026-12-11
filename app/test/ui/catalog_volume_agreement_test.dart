import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/domain/local_action.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/session/session_summary_screen.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/ui/history_screen.dart';
import 'package:alkion/units/unit_format.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:alkion/util/dates.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/pump_until.dart';
import '../support/screen_harness.dart';
import '../alkion/workflows/history_extreme_shell_test.dart' show historyVolume;

// Catalog workouts in History volume, A2 and A3 as shown: for the same
// catalog workouts, the History cards, the 4-week tile and each workout's
// summary show the same volume and coverage, in kg and in lb. Synthetic
// catalog and a disposable store only.

const _weighted = '00000000-0000-4000-8000-00000000a001';
const _unweighted = '00000000-0000-4000-8000-00000000a002';

/// Two finished catalog workouts, written by the production finish: today a
/// curl (a 20 kg warm-up, then 40 × 8 and 42.5 × 8) beside a custom load and
/// reps exercise of unknown resistance (30 × 10, 30 × 8); yesterday only
/// the custom exercise (35 × 10).
Future<void> _seed(FixtureDatabase d, CatalogBundle bundle) async {
  final curl = await seedCatalogExercise(d, bundle, SyntheticVariant.curl);
  final custom = await seedCustomExercise(d, bundle, 'Synthetic band row');
  final executions = CatalogExecutionRepository.local(d);
  final writer = WorkoutRepository.local(d);
  Future<void> finish(
    String id,
    DateTime day,
    List<(CatalogOwnedSelection, String, String, bool)> values,
  ) async {
    final dependencies = <String, OperationDependency>{};
    final sets = <SetWrite>[];
    for (final (owned, load, reps, warmup) in values) {
      for (final d in await executions.dependenciesForSelection(
        owned.selection,
      )) {
        dependencies[d.operationId] = d;
      }
      sets.add(
        SetWrite(
          id: '$id-${sets.length}',
          exerciseId: owned.selection.exerciseId,
          setNumber: sets.length + 1,
          weightKg: null,
          reps: 0,
          rir: warmup ? null : 2,
          isWarmup: warmup,
          blockId: '$id-${owned.selection.exerciseId}',
          catalog: CatalogSetEvidence(
            selection: owned.selection,
            metrics: {
              'reported_load': CatalogMetricEvidence.fromInput(
                load,
                metric: 'reported_load',
                unit: 'kg',
              ),
              'repetitions': CatalogMetricEvidence.fromInput(
                reps,
                metric: 'repetitions',
                unit: 'count',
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
          splitLabel: 'Synthetic agreement',
          durationMin: 45,
          sets: sets,
        ),
        baseRevision: 0,
        setBases: const {},
        recovery: const {'synthetic_fixture': 'catalog-volume-agreement'},
        draftRevision: draftRevision,
        draftId: id,
        dependencies: dependencies.values.toList(),
      ),
    );
  }

  final now = DateTime.now();
  await finish(_unweighted, DateTime(now.year, now.month, now.day - 1), [
    (custom, '35', '10', false),
  ]);
  await finish(_weighted, now, [
    (curl, '20', '10', true),
    (curl, '40', '8', false),
    (curl, '42.5', '8', false),
    (custom, '30', '10', false),
    (custom, '30', '8', false),
  ]);
}

void main() {
  final harness = ScreenHarness();
  tearDown(harness.close);

  for (final unit in Unit.values) {
    testWidgets('History cards, the 4-week tile and the summaries agree on '
        'catalog volume in ${unit.name}', (tester) async {
      final bundle = syntheticCatalogBundle();
      await harness.open(
        tester,
        catalog: bundle,
        seed: (d) => _seed(d, bundle),
        prefs: {'unit': unit.name},
      );
      final l = lookupAppLocalizations(const Locale('en'));
      // 40 × 8 + 42.5 × 8 kg; the unknown-resistance sets are not counted.
      final volume = fmtVolume(660, unit);
      Finder volumeTile() => find
          .ancestor(
            of: find.text(l.summaryVolume),
            matching: find.byType(Column),
          )
          .first;

      await tester.pumpWidget(
        harness.wrap(const Scaffold(body: HistoryScreen())),
      );
      await pumpUntilFound(tester, find.byType(SessionCard));
      await settleReal(tester, ticks: 5);
      // The tile: both workouts, 2 of 5 working sets known, under Volume.
      expect(historyVolume(volume), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('history-summary-2')),
          matching: find.text(l.historyKnownSetsShort(2, 5)),
        ),
        findsOneWidget,
      );
      // The rows show no coverage; their evidence still reads as each
      // workout's summary does: the weighted one 2 of 4, the other none.
      for (final text in [
        l.historyKnownSetsShort(2, 4),
        l.alkionVolumeNoEvidence,
      ]) {
        expect(
          find.descendant(
            of: find.byType(SessionCard),
            matching: find.text(text),
          ),
          findsNothing,
        );
      }
      final rows = {
        for (final card in tester.widgetList<SessionCard>(
          find.byType(SessionCard),
        ))
          card.session.id: historyCoverageLine(l, card.session.volumeEvidence),
      };
      expect(rows, {
        _weighted: l.historyKnownSetsShort(2, 4),
        _unweighted: l.alkionVolumeNoEvidence,
      });

      await tester.pumpWidget(
        harness.wrap(const SessionSummaryScreen(sessionId: _weighted)),
      );
      await pumpUntilFound(tester, find.text(l.summaryVolume));
      await settleReal(tester, ticks: 10);
      expect(
        find.descendant(of: volumeTile(), matching: find.text(volume)),
        findsOneWidget,
      );
      expect(find.text(l.plainWorkoutBasedOn(2, 4)), findsOneWidget);

      await tester.pumpWidget(
        harness.wrap(const SessionSummaryScreen(sessionId: _unweighted)),
      );
      await pumpUntilFound(tester, find.text(l.plainWorkoutBasedOn(0, 1)));
      await settleReal(tester, ticks: 10);
      expect(
        find.descendant(of: volumeTile(), matching: find.text('—')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await harness.unmount(tester);
    });
  }
}
