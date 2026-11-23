import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/ui/progress_exercise.dart';
import 'package:alkion/ui/progress_exercise_picker.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:alkion/widgets/line_chart.dart';
import 'package:alkion/widgets/progress_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/screen_harness.dart';
import 'progress_exercise_fixture.dart';

final _l = lookupAppLocalizations(const Locale('en'));

Finder _stat(String label) => find.ancestor(
  of: find.text(label.toUpperCase()),
  matching: find.byType(BigStat),
);

String _statValue(WidgetTester tester, String label) =>
    tester.widget<BigStat>(_stat(label)).value;

List<double> _chartValues(WidgetTester tester) => [
  for (final p in tester.widget<LineChart>(find.byType(LineChart)).series)
    p.value,
];

ProgressSelectorRow _selector(WidgetTester tester) =>
    tester.widget<ProgressSelectorRow>(
      find.byKey(const Key('progress-exercise-selector')),
    );

Future<void> _pump(
  WidgetTester tester,
  ProgressCatalogFixture f, {
  String? initialExerciseId,
  double height = 1600,
}) async {
  setPhone(tester, width: 412, height: height);
  await tester.pumpWidget(
    f.wrap(ProgressExerciseSection(initialExerciseId: initialExerciseId)),
  );
  await settleReal(tester, ticks: 20);
}

Finder _inPicker(Finder finder) =>
    find.descendant(of: find.byType(ProgressExercisePicker), matching: finder);

Finder _pickerText(String text) => _inPicker(find.text(text));

Future<void> _openPicker(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('progress-exercise-selector')));
  await settleReal(tester, ticks: 10);
  expect(find.byType(ProgressExercisePicker), findsOneWidget);
}

void main() {
  final f = ProgressCatalogFixture();

  testWidgets('a fresh profile shows a plain empty state and no picker', (
    tester,
  ) async {
    await f.open(tester);
    await _pump(tester, f);
    expect(find.byKey(const Key('progress-exercise-empty')), findsOneWidget);
    expect(find.text(_l.progressExerciseEmpty), findsOneWidget);
    expect(find.text(_l.progressChooseExercise), findsNothing);
    expect(find.byType(LineChart), findsNothing);
    await f.close(tester);
  });

  testWidgets(
    'setups without logged sets keep the empty state, with the picker reachable',
    (tester) async {
      await f.open(tester);
      await f.setup(tester, key: 'neutral_curl');
      await _pump(tester, f);
      expect(find.text(_l.progressExerciseEmpty), findsOneWidget);
      await tester.tap(find.text(_l.progressChooseExercise));
      await settleReal(tester, ticks: 10);
      // One setup only: the family row names it, without a logged mark.
      expect(_pickerText('Curl'), findsOneWidget);
      expect(
        _inPicker(find.byKey(const Key('progress-picker-logged'))),
        findsNothing,
      );
      await f.close(tester);
    },
  );

  testWidgets(
    'opens on the last trained setup; an initial exercise wins; warm-ups do '
    'not count',
    (tester) async {
      await f.open(tester);
      final curl = await f.setup(tester, key: 'neutral_curl');
      final press = await f.setup(tester, key: 'standing_press');
      await f.log(tester, '2026-01-01', [fixtureSet(curl, '40')]);
      await f.log(tester, '2026-01-08', [fixtureSet(press, '50')]);
      // Later, but only a warm-up of the curl: the press stays last trained.
      await f.log(tester, '2026-01-15', [fixtureSet(curl, '20', warmup: true)]);
      await _pump(tester, f);
      expect(_selector(tester).title, 'Standing barbell shoulder press');
      await tester.pumpWidget(const SizedBox.shrink());
      await settleReal(tester, ticks: 5);

      await _pump(tester, f, initialExerciseId: curl.exerciseId);
      expect(_selector(tester).title, 'Neutral dumbbell curl');
      await f.close(tester);
    },
  );

  testWidgets(
    'two variants of one family keep their own line and best; the picker goes '
    'family, variant, setup and marks logged entries',
    (tester) async {
      await f.open(tester);
      final neutral = await f.setup(tester, key: 'neutral_curl');
      final preacher = await f.setup(tester, key: 'preacher_neutral_curl');
      final home = await f.setup(
        tester,
        key: 'preacher_neutral_curl',
        setupId: 'home-rack',
        nickname: 'Home rack',
      );
      await f.setup(tester, key: 'preacher_cable_curl');
      await f.log(tester, '2026-01-01', [
        fixtureSet(neutral, '40'),
        fixtureSet(preacher, '60'),
      ]);
      await f.log(tester, '2026-01-08', [
        fixtureSet(neutral, '42.5'),
        fixtureSet(preacher, '62.5'),
        fixtureSet(home, '90'),
      ]);
      await f.log(tester, '2026-01-09', [fixtureSet(neutral, '41')]);

      await _pump(tester, f);
      expect(_selector(tester).title, 'Neutral dumbbell curl');
      expect(_chartValues(tester), [40, 42.5, 41]);
      expect(_statValue(tester, _l.progressStatBest), '42.5');

      await _openPicker(tester);
      // Families first: one curl family, logged.
      expect(
        find.byKey(
          const Key(
            'progress-picker-family:family:'
            '10000000-0000-4000-8000-000000000001',
          ),
        ),
        findsOneWidget,
      );
      await tester.tap(_pickerText('Curl'));
      await settleReal(tester, ticks: 10);
      // Variants: three, two of them logged; the cable curl has no data.
      expect(_pickerText('Neutral dumbbell curl'), findsOneWidget);
      expect(_pickerText('Preacher neutral dumbbell curl'), findsOneWidget);
      expect(_pickerText('Preacher cable curl'), findsOneWidget);
      expect(
        _inPicker(find.byKey(const Key('progress-picker-logged'))),
        findsNWidgets(2),
      );
      await tester.tap(_pickerText('Preacher neutral dumbbell curl'));
      await settleReal(tester, ticks: 10);
      // Setups: the default and the nicknamed one, each its own line.
      expect(_pickerText(_l.progressExerciseDefaultSetup), findsOneWidget);
      expect(_pickerText('Home rack'), findsOneWidget);
      await tester.tap(_pickerText(_l.progressExerciseDefaultSetup));
      await settleReal(tester, ticks: 20);

      expect(find.byType(ProgressExercisePicker), findsNothing);
      expect(_selector(tester).title, 'Preacher neutral dumbbell curl');
      expect(_chartValues(tester), [60, 62.5]);
      expect(_statValue(tester, _l.progressStatBest), '62.5');
      expect(_statValue(tester, _l.progressStatCurrent), '62.5');

      await _openPicker(tester);
      await tester.tap(_pickerText('Curl'));
      await settleReal(tester, ticks: 10);
      await tester.tap(_pickerText('Preacher neutral dumbbell curl'));
      await settleReal(tester, ticks: 10);
      await tester.tap(_pickerText('Home rack'));
      await settleReal(tester, ticks: 20);
      // The other setup of the same variant: a single point, its own best.
      expect(find.text(_l.progressTrendNeedsMore), findsOneWidget);
      expect(_statValue(tester, _l.progressStatBest), '90');
      expect(_selector(tester).subtitle, contains('Home rack'));
      await f.close(tester);
    },
  );

  testWidgets('search matches family names, then variants, then setups', (
    tester,
  ) async {
    await f.open(tester);
    final neutral = await f.setup(tester, key: 'neutral_curl');
    await f.setup(tester, key: 'preacher_cable_curl');
    final press = await f.setup(tester, key: 'standing_press');
    await f.setup(
      tester,
      key: 'standing_press',
      setupId: 'garage',
      nickname: 'Garage bar',
    );
    await f.log(tester, '2026-01-01', [fixtureSet(neutral, '40')]);
    await f.log(tester, '2026-01-02', [fixtureSet(press, '50')]);
    await _pump(tester, f);
    await _openPicker(tester);
    final search = find.byKey(const Key('progress-picker-search'));

    // "curl" names the family: one family row, no variant or setup rows.
    await tester.enterText(search, 'curl');
    await settleReal(tester, ticks: 5);
    expect(
      find.text(_l.progressExerciseFamilies.toUpperCase()),
      findsOneWidget,
    );
    expect(find.text(_l.progressExerciseVariants.toUpperCase()), findsNothing);
    expect(_pickerText('Curl'), findsOneWidget);

    // "cable" names only a variant of that family.
    await tester.enterText(search, 'cable');
    await settleReal(tester, ticks: 5);
    expect(find.text(_l.progressExerciseFamilies.toUpperCase()), findsNothing);
    expect(
      find.text(_l.progressExerciseVariants.toUpperCase()),
      findsOneWidget,
    );
    expect(_pickerText('Preacher cable curl'), findsOneWidget);

    // "garage" names only a setup.
    await tester.enterText(search, 'garage');
    await settleReal(tester, ticks: 5);
    expect(find.text(_l.progressExerciseSetups.toUpperCase()), findsOneWidget);
    expect(_pickerText('Garage bar'), findsOneWidget);
    await tester.tap(_pickerText('Garage bar'));
    await settleReal(tester, ticks: 20);
    expect(_selector(tester).title, 'Standing barbell shoulder press');
    expect(_selector(tester).subtitle, contains('Garage bar'));
    expect(find.text(_l.catalogProgressNeverLogged), findsOneWidget);

    await _openPicker(tester);
    await tester.enterText(search, 'zzz');
    await settleReal(tester, ticks: 5);
    expect(find.text(_l.progressExerciseNoMatch('zzz')), findsOneWidget);
    await f.close(tester);
  });

  testWidgets(
    'the subtitle names the equipment, never blank, and no legacy wording shows',
    (tester) async {
      await f.open(tester);
      final curl = await f.setup(tester, key: 'neutral_curl');
      final custom = await f.setup(tester, customName: 'Synthetic row');
      await f.log(tester, '2026-01-01', [fixtureSet(custom, '30')]);
      await f.log(tester, '2026-01-02', [fixtureSet(curl, '40')]);
      await _pump(tester, f);
      expect(_selector(tester).subtitle, 'Dumbbells');
      expect(find.text(_l.alkionLegacyFallback), findsNothing);
      expect(find.text(_l.catalogLegacyExercise), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await settleReal(tester, ticks: 5);
      await _pump(tester, f, initialExerciseId: custom.exerciseId);
      expect(_selector(tester).title, 'Synthetic row');
      expect(_selector(tester).subtitle, _l.catalogCustomExercise);
      await f.close(tester);
    },
  );

  testWidgets('a non-load profile shows the not-tracked-yet state', (
    tester,
  ) async {
    await f.open(tester);
    final run = await f.setup(tester, key: 'test_duration_distance_optional');
    await f.log(tester, '2026-01-01', [fixtureSet(run, '')]);
    await _pump(tester, f);
    expect(_selector(tester).title, 'Synthetic duration_distance_optional');
    expect(_selector(tester).subtitle, isNotEmpty);
    expect(find.text(_l.catalogProgressUnsupported), findsOneWidget);
    expect(find.byType(LineChart), findsNothing);
    expect(find.byType(MetricTabs), findsNothing);
    await f.close(tester);
  });

  testWidgets('e1RM keeps one decimal, so a sub-kilogram gain shows', (
    tester,
  ) async {
    await f.open(tester);
    final curl = await f.setup(tester, key: 'neutral_curl');
    await f.log(tester, '2026-01-01', [fixtureSet(curl, '100')]);
    await f.log(tester, '2026-01-08', [fixtureSet(curl, '100.5')]);
    await _pump(tester, f);
    await tester.tap(find.text(_l.progressMetricEst1rm));
    await settleReal(tester, ticks: 10);
    // 100 x5 -> 116.67, 100.5 x5 -> 117.25.
    expect(_statValue(tester, _l.progressStatCurrent), '117.3');
    expect(_statValue(tester, _l.progressStatBest), '117.3');
    expect(_statValue(tester, _l.progressStat12wkDelta), '+0.6');
    expect(find.text('116.7kg'), findsOneWidget);
    expect(find.text('+0.6'), findsNWidgets(2)); // 12wk tile, newer row
    await f.close(tester);
  });

  testWidgets('lb shows whole pounds and the changes between them', (
    tester,
  ) async {
    await f.open(tester, unit: Unit.lb);
    final curl = await f.setup(tester, key: 'neutral_curl');
    // 102.5, 95, 97.5, 100 kg display as 226, 209, 215, 220 lb; no later
    // session beats the first, so every newer row reads its change.
    for (final (date, kg) in const [
      ('2026-01-01', '102.5'),
      ('2026-01-08', '95'),
      ('2026-01-15', '97.5'),
      ('2026-01-22', '100'),
    ]) {
      await f.log(tester, date, [fixtureSet(curl, kg)]);
    }
    await _pump(tester, f);
    expect(_statValue(tester, _l.progressStatCurrent), '220');
    expect(_statValue(tester, _l.progressStatBest), '226');
    expect(_statValue(tester, _l.progressStat12wkDelta), '−6');
    expect(find.text('215lb × 5'), findsOneWidget);
    // The rows read the change between the shown values: 220 − 215 and
    // 215 − 209, where subtracting raw values would read +6 twice.
    expect(find.text('+5'), findsOneWidget);
    expect(find.text('+6'), findsOneWidget);
    expect(find.text('−17'), findsOneWidget);
    await f.close(tester);
  });

  // The 12-week tile reads the change between the displayed top sets.
  for (final (unit, before, after, beforeReps, afterReps, shown, change)
      in const [
        (Unit.lb, '99.75', '100', '5', '5', '220', 'same'),
        (Unit.lb, '100', '100.1', '5', '5', '221', '+1'),
        (Unit.lb, '99.75', '100', '6', '8', '220', '+2 reps'),
        (Unit.kg, '60', '60.25', '5', '5', '60.25', '+0.25'),
      ]) {
    testWidgets('${unit.name} $before x$beforeReps -> $after x$afterReps reads '
        '$change', (tester) async {
      await f.open(tester, unit: unit);
      final curl = await f.setup(tester, key: 'neutral_curl');
      await f.log(tester, '2026-01-01', [
        fixtureSet(curl, before, reps: beforeReps),
      ]);
      await f.log(tester, '2026-01-08', [
        fixtureSet(curl, after, reps: afterReps),
      ]);
      await _pump(tester, f);
      expect(_statValue(tester, _l.progressStatCurrent), shown);
      expect(_statValue(tester, _l.progressStatBest), shown);
      expect(_statValue(tester, _l.progressStat12wkDelta), change);
      await f.close(tester);
    });
  }
}
