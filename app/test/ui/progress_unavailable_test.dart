import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/ui/progress_screen.dart';
import 'package:alkion/widgets/line_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/screen_harness.dart';
import 'progress_exercise_fixture.dart';

final _l = lookupAppLocalizations(const Locale('en'));

String _statValue(WidgetTester tester, String label) =>
    ProgressCatalogFixture.bandValue(
      tester,
      const Key('progress-exercise-stats'),
      label,
    );

List<double> _chartValues(WidgetTester tester) => [
  for (final p in tester.widget<LineChart>(find.byType(LineChart)).series)
    p.value,
];

/// A real store whose first catalog setup watch fails.
class _FailingSetups extends RealZoneDatabase {
  _FailingSetups(super.database, super.zone);
  int failures = 1;
  @override
  Stream<List<Map<String, dynamic>>> watch(
    String sql, {
    List<Object?> parameters = const [],
  }) {
    if (sql.contains('exercise_tracking_contexts') && failures > 0) {
      failures--;
      return Stream.error(const StoreException('profile_in_use'));
    }
    return super.watch(sql, parameters: parameters);
  }
}

Future<void> _pump(
  WidgetTester tester,
  ProgressCatalogFixture f, {
  String? target,
  LocalDatabase? db,
}) async {
  setPhone(tester, width: 412, height: 1600);
  await tester.pumpWidget(
    f.wrap(ProgressScreen(initialTarget: target), db: db),
  );
  await settleReal(tester, ticks: 20);
  if (target == null) {
    // Progress opens on Overview; the Exercise section is one tap away.
    await tester.tap(find.byKey(const ValueKey('progress-section-exercise')));
    await settleReal(tester, ticks: 20);
  }
}

void main() {
  final f = ProgressCatalogFixture();

  testWidgets(
    'unavailable top sets are left out of the chart and stats, shown as — in '
    'the log; volume leaves out only the workout with no known set',
    (tester) async {
      await f.open(tester);
      final curl = await f.setup(tester, key: 'neutral_curl');
      final huge = '9' * 400; // Exact, but beyond any displayable double.
      await f.log(tester, '2026-01-01', [fixtureSet(curl, huge)]);
      await f.log(tester, '2026-01-08', [fixtureSet(curl, '100')]);
      await f.log(tester, '2026-01-15', [fixtureSet(curl, '102.5')]);
      await f.log(tester, '2026-01-22', [
        fixtureSet(curl, huge),
        fixtureSet(curl, '50'),
      ]);
      await _pump(tester, f);
      expect(tester.widget<LineChart>(find.byType(LineChart)).series, [
        (date: '2026-01-08', value: 100.0, reps: 5),
        (date: '2026-01-15', value: 102.5, reps: 5),
      ]);
      expect(_statValue(tester, _l.progressStatCurrent), '102.5');
      expect(_statValue(tester, _l.progressStatBest), '102.5');
      expect(_statValue(tester, _l.progressStat12wkDelta), '+2.5');
      expect(
        tester
            .widget<Text>(find.byKey(const Key('progress-exercise-log-count')))
            .data,
        _l.progressWorkoutsCount(4),
      );
      final missing = find.byWidgetPredicate(
        (w) =>
            w is Text &&
            w.data == '—' &&
            w.semanticsLabel == _l.alkionValuesUnavailable,
      );
      expect(missing, findsNWidgets(2));

      await tester.tap(find.byKey(const Key('progress-metric-volume')));
      await settleReal(tester, ticks: 5);
      expect(_chartValues(tester), [500, 512.5, 250]);
      await f.close(tester);
    },
  );

  testWidgets('a workout whose only set has a drop that cannot be counted has '
      'no volume, never 0, and keeps its top set', (tester) async {
    await f.open(tester);
    final curl = await f.setup(tester, key: 'neutral_curl');
    // The last drop is exact, but beyond any displayable double.
    final unknown = [('40', '5'), ('9' * 400, '5')];
    await f.log(tester, '2026-01-01', [fixtureSet(curl, '100')]);
    await f.log(tester, '2026-01-08', [
      fixtureSet(curl, '90', drops: const [('50', '2')]),
    ]);
    // Partly known: the volume of the set that can be counted.
    await f.log(tester, '2026-01-15', [
      fixtureSet(curl, '80'),
      fixtureSet(curl, '60', drops: unknown),
    ]);
    await f.log(tester, '2026-01-22', [fixtureSet(curl, '95', drops: unknown)]);
    await _pump(tester, f);
    expect(_chartValues(tester), [100, 90, 80, 95]);

    await tester.tap(find.byKey(const Key('progress-metric-volume')));
    await settleReal(tester, ticks: 5);
    expect(_chartValues(tester), [500, 550, 400]);
    expect(_statValue(tester, _l.progressStatCurrent), '400');
    expect(_statValue(tester, _l.progressStatBest), '550');
    expect(_statValue(tester, _l.progressStat12wkDelta), '−100');
    expect(find.text(_l.alkionKnownSubtotal(3, 5)), findsOneWidget);
    Finder inRow(int row, Finder of) => find.descendant(
      of: find.byKey(ValueKey('progress-exercise-log-$row')),
      matching: of,
    );
    // Newest first: no value and no change for the unknown one.
    expect(
      inRow(
        0,
        find.byWidgetPredicate(
          (w) =>
              w is Text &&
              w.data == '—' &&
              w.semanticsLabel == _l.alkionValuesUnavailable,
        ),
      ),
      findsOneWidget,
    );
    expect(inRow(0, find.textContaining(RegExp('[−+]|^0'))), findsNothing);
    expect(inRow(1, find.textContaining('400')), findsWidgets);
    await f.close(tester);
  });

  testWidgets('a never-logged exercise asks for a first log', (tester) async {
    await f.open(tester);
    final curl = await f.setup(tester, key: 'neutral_curl');
    await _pump(tester, f, target: curl.exerciseId);
    expect(find.text(_l.catalogProgressNeverLogged), findsOneWidget);
    expect(find.text(_l.catalogProgressUnsupported), findsNothing);
    expect(find.byKey(const Key('catalog-progress-error')), findsNothing);
    await f.close(tester);
  });

  testWidgets('an unsupported profile keeps its own message', (tester) async {
    await f.open(tester);
    final run = await f.setup(tester, key: 'test_duration_distance_optional');
    await _pump(tester, f, target: run.exerciseId);
    expect(find.text(_l.catalogProgressUnsupported), findsOneWidget);
    expect(find.text(_l.catalogProgressNeverLogged), findsNothing);
    await f.close(tester);
  });

  testWidgets('a load error shows the mapped message and Retry works', (
    tester,
  ) async {
    await f.open(tester);
    final curl = await f.setup(tester, key: 'neutral_curl');
    final db = _FailingSetups(f.runtime.store, f.zone);
    await _pump(tester, f, target: curl.exerciseId, db: db);
    expect(find.byKey(const Key('catalog-progress-error')), findsOneWidget);
    expect(find.text(_l.catalogProgressLoadFailed), findsOneWidget);
    expect(find.text(_l.errorBusy), findsOneWidget);
    expect(find.textContaining('profile_in_use'), findsNothing);

    await tester.tap(find.text(_l.trainingRetry));
    await settleReal(tester, ticks: 20);
    expect(find.byKey(const Key('catalog-progress-error')), findsNothing);
    expect(find.text(_l.catalogProgressNeverLogged), findsOneWidget);
    expect(db.failures, 0);
    await f.close(tester);
  });
}
