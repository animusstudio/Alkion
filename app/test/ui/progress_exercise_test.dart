import 'package:alkion/catalog_ui/catalog_media_widgets.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/ui/progress_exercise.dart';
import 'package:alkion/ui/progress_exercise_picker.dart';
import 'package:alkion/theme/alkion_icon.dart';
import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:alkion/widgets/fit_label.dart';
import 'package:alkion/widgets/line_chart.dart';
import 'package:alkion/widgets/pr_badge.dart';
import 'package:alkion/widgets/stat_band.dart';
import 'package:alkion/widgets/text_motion.dart';
import 'package:alkion/widgets/text_tabs.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/screen_harness.dart';
import 'progress_exercise_fixture.dart';

final _l = lookupAppLocalizations(const Locale('en'));

const _stats = Key('progress-exercise-stats');
const _header = Key('progress-exercise-header');
const _selector = Key('progress-exercise-selector');

String _statValue(WidgetTester tester, String label) =>
    ProgressCatalogFixture.bandValue(tester, _stats, label);

List<double> _chartValues(WidgetTester tester) => [
  for (final p in tester.widget<LineChart>(find.byType(LineChart)).series)
    p.value,
];

String _revealed(WidgetTester tester, String key) =>
    tester.widget<RevealText>(find.byKey(Key(key))).text;

String? _label(WidgetTester tester, String key) =>
    tester.widget<FitLabel>(find.byKey(Key(key))).text;

/// The exercise's name in the header.
String _name(WidgetTester tester) =>
    _revealed(tester, 'progress-exercise-name');

/// The shown variation's name in the selector.
String _variation(WidgetTester tester) =>
    _revealed(tester, 'progress-exercise-variation-name');

/// "9 Jan" as the header, selector and pickers set it: never split.
String _day(String text) => text.replaceAll(' ', '\u00A0');

/// The setup the chart, figures and log belong to.
bool _shows(WidgetTester tester, String contextId) =>
    find.byKey(ValueKey('progress-lift:$contextId')).evaluate().isNotEmpty;

int _logRows(WidgetTester tester) {
  var n = 0;
  while (find
      .byKey(ValueKey('progress-exercise-log-$n'))
      .evaluate()
      .isNotEmpty) {
    n++;
  }
  return n;
}

/// Today for these tests: dates in 2026 read without a year.
final _today = DateTime(2026, 12, 10);

Future<void> _pump(
  WidgetTester tester,
  ProgressCatalogFixture f, {
  String? initialExerciseId,
  double height = 2400,
}) async {
  setPhone(tester, width: 412, height: height);
  await tester.pumpWidget(
    f.wrap(
      ProgressExerciseSection(
        initialExerciseId: initialExerciseId,
        now: _today,
      ),
    ),
  );
  await settleReal(tester, ticks: 20);
}

Future<void> _chooseVariation(WidgetTester tester, String contextId) async {
  await tester.tap(find.byKey(_selector));
  await settleReal(tester, ticks: 10);
  await _chooseVariationRow(tester, contextId);
}

/// Taps [contextId]'s row in the open variation picker.
Future<void> _chooseVariationRow(WidgetTester tester, String contextId) async {
  expect(find.byType(ProgressVariationPicker), findsOneWidget);
  await tester.tap(find.byKey(ProgressVariationPicker.rowKey(contextId)));
  await settleReal(tester, ticks: 20);
  expect(find.byType(ProgressVariationPicker), findsNothing);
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
    'with nothing logged the picker stays reachable; a not-logged exercise '
    'shows its header and the never-logged message',
    (tester) async {
      await f.open(tester);
      final curl = await f.setup(tester, key: 'neutral_curl');
      await _pump(tester, f);
      expect(find.text(_l.progressExerciseEmpty), findsOneWidget);
      await tester.tap(find.text(_l.progressChooseExercise));
      await settleReal(tester, ticks: 10);
      final picker = find.byType(ProgressExercisePicker);
      expect(
        find.descendant(
          of: picker,
          matching: find.text(_l.progressExerciseNotLogged.toUpperCase()),
        ),
        findsOneWidget,
      );
      final row = tester.widget<ProgressPickerRow>(
        find.byType(ProgressPickerRow),
      );
      expect(row.title, 'Curl');
      expect(row.subtitle, isNull, reason: 'no date for a not-logged one');
      await tester.tap(find.byType(ProgressPickerRow));
      await settleReal(tester, ticks: 20);

      expect(_name(tester), 'Curl');
      expect(find.byKey(const Key('progress-exercise-workouts')), findsNothing);
      expect(find.text(_l.catalogProgressNeverLogged), findsOneWidget);
      // The one variation differs from the exercise's name: named plainly.
      expect(find.byKey(_selector), findsNothing);
      expect(
        find.byKey(const Key('progress-exercise-variation')),
        findsOneWidget,
      );
      expect(find.byType(LineChart), findsNothing);
      expect(curl.exerciseId, isNotEmpty);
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
      expect(_name(tester), 'Shoulder press');
      expect(_shows(tester, press.contextId), isTrue);
      expect(
        _label(tester, 'progress-exercise-workouts'),
        _l.progressExerciseWorkoutsLast(1, _day('8 Jan')),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await settleReal(tester, ticks: 5);

      await _pump(tester, f, initialExerciseId: curl.exerciseId);
      expect(_name(tester), 'Curl');
      expect(_shows(tester, curl.contextId), isTrue);
      expect(
        _label(tester, 'progress-exercise-workouts'),
        _l.progressExerciseWorkoutsLast(1, _day('1 Jan')),
      );
      await f.close(tester);
    },
  );

  testWidgets(
    'two variations logged in one workout: the section opens on the one the '
    'variation picker lists first, whichever way the route goes',
    (tester) async {
      await f.open(tester);
      final neutral = await f.setup(tester, key: 'neutral_curl');
      final preacher = await f.setup(tester, key: 'preacher_neutral_curl');
      await f.log(tester, '2026-01-01', [
        fixtureSet(preacher, '60'),
        fixtureSet(neutral, '40'),
      ]);
      await _pump(tester, f);
      // A tie on the workout: by variation name, so the neutral curl.
      expect(_shows(tester, neutral.contextId), isTrue);
      await tester.tap(find.byKey(_selector));
      await settleReal(tester, ticks: 10);
      final first = tester.widget<ProgressPickerRow>(
        find
            .descendant(
              of: find.byType(ProgressVariationPicker),
              matching: find.byType(ProgressPickerRow),
            )
            .first,
      );
      expect(first.key, ProgressVariationPicker.rowKey(neutral.contextId));
      await tester.tapAt(const Offset(200, 10));
      await settleReal(tester, ticks: 20);

      // The exact exercise from outside: its most recently trained variation
      // and machine, a tie broken the same way.
      await tester.pumpWidget(const SizedBox.shrink());
      await settleReal(tester, ticks: 5);
      await _pump(tester, f, initialExerciseId: preacher.exerciseId);
      expect(_shows(tester, preacher.contextId), isTrue);
      await f.close(tester);
    },
  );

  testWidgets(
    'two machines of a variation logged in one workout: the default machine '
    'opens, as the variation picker lists it first',
    (tester) async {
      await f.open(tester);
      final home = await f.setup(
        tester,
        key: 'neutral_curl',
        setupId: 'a-home-rack',
        nickname: 'Home rack',
      );
      final standard = await f.setup(tester, key: 'neutral_curl');
      await f.log(tester, '2026-01-01', [
        fixtureSet(home, '40'),
        fixtureSet(standard, '45'),
      ]);
      await _pump(tester, f);
      expect(_shows(tester, standard.contextId), isTrue);
      await f.close(tester);
    },
  );

  testWidgets(
    'several exercises logged in the same last workout: the section opens on '
    'the exercise the exercise picker lists first',
    (tester) async {
      await f.open(tester);
      final press = await f.setup(tester, key: 'standing_press');
      final curl = await f.setup(tester, key: 'neutral_curl');
      await f.log(tester, '2026-01-08', [
        fixtureSet(press, '50'),
        fixtureSet(curl, '40'),
      ]);
      await _pump(tester, f);
      expect(_name(tester), 'Curl');
      expect(_shows(tester, curl.contextId), isTrue);
      await tester.tap(find.byKey(_header));
      await settleReal(tester, ticks: 10);
      final first = tester.widget<ProgressPickerRow>(
        find.byType(ProgressPickerRow).first,
      );
      expect(first.title, 'Curl');
      await f.close(tester);
    },
  );

  testWidgets(
    'the header counts each workout of any variation or machine once; each '
    'variation and machine keeps its own line, figures, log and count',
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
      // Three workouts across three setups (five logged setup-workouts).
      expect(_name(tester), 'Curl');
      expect(
        _label(tester, 'progress-exercise-workouts'),
        _l.progressExerciseWorkoutsLast(3, _day('9 Jan')),
      );
      // Most recently trained: the neutral curl on its standard machine.
      expect(_variation(tester), 'Neutral dumbbell curl');
      expect(
        _label(tester, 'progress-exercise-machine'),
        '${_l.progressMachineStandard} · '
        '${_l.progressExerciseWorkoutsLast(3, _day('9 Jan'))}',
      );
      expect(_chartValues(tester), [40, 42.5, 41]);
      expect(_statValue(tester, _l.progressStatBest), '42.5');
      expect(find.text(_l.progressWorkoutsCount(3)), findsOneWidget);
      expect(_logRows(tester), 3);

      await _chooseVariation(tester, preacher.contextId);
      expect(_variation(tester), 'Preacher neutral dumbbell curl');
      expect(_shows(tester, preacher.contextId), isTrue);
      expect(_chartValues(tester), [60, 62.5]);
      expect(_statValue(tester, _l.progressStatBest), '62.5');
      expect(_statValue(tester, _l.progressStatCurrent), '62.5');
      expect(find.text(_l.progressWorkoutsCount(2)), findsOneWidget);
      expect(_logRows(tester), 2);
      // The header still counts the whole exercise.
      expect(
        _label(tester, 'progress-exercise-workouts'),
        _l.progressExerciseWorkoutsLast(3, _day('9 Jan')),
      );

      // The other machine of the same variation: a single point, its own
      // best, its own count; never the variation's other line.
      await _chooseVariation(tester, home.contextId);
      expect(_variation(tester), 'Preacher neutral dumbbell curl');
      expect(
        _label(tester, 'progress-exercise-machine'),
        'Home rack · ${_l.progressExerciseWorkoutsLast(1, _day('8 Jan'))}',
      );
      expect(find.byType(LineChart), findsNothing);
      expect(find.text(_l.progressTrendNeedsMore), findsOneWidget);
      expect(_statValue(tester, _l.progressStatBest), '90');
      expect(find.text(_l.progressWorkoutsCount(1)), findsOneWidget);
      expect(_logRows(tester), 1);
      await f.close(tester);
    },
  );

  testWidgets(
    'the variation picker lists logged variations by their latest day, '
    'machines within them by theirs, with the same counts as the selector '
    'and the log',
    (tester) async {
      await f.open(tester);
      final neutral = await f.setup(tester, key: 'neutral_curl');
      final preacher = await f.setup(tester, key: 'preacher_neutral_curl');
      final second = await f.setup(
        tester,
        key: 'preacher_neutral_curl',
        setupId: 'second',
      );
      // Never logged: not in the variation picker.
      await f.setup(tester, key: 'preacher_cable_curl');
      await f.log(tester, '2026-02-01', [fixtureSet(second, '30')]);
      await f.log(tester, '2026-02-02', [fixtureSet(neutral, '40')]);
      await f.log(tester, '2026-02-03', [fixtureSet(preacher, '50')]);
      await f.log(tester, '2026-02-04', [fixtureSet(preacher, '51')]);
      await f.log(tester, '2026-02-04', [fixtureSet(preacher, '52')]);

      await _pump(tester, f);
      expect(_shows(tester, preacher.contextId), isTrue);
      await tester.tap(find.byKey(_selector));
      await settleReal(tester, ticks: 10);
      final picker = find.byType(ProgressVariationPicker);
      expect(
        find.descendant(of: picker, matching: find.text('Curl')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: picker,
          matching: find.text(
            _l.progressExerciseVariationMachine.toUpperCase(),
          ),
        ),
        findsOneWidget,
      );
      final rows = tester
          .widgetList<ProgressPickerRow>(
            find.descendant(
              of: picker,
              matching: find.byType(ProgressPickerRow),
            ),
          )
          .toList();
      // The preacher curl (4 Feb) before the neutral curl (2 Feb); its
      // standard machine (4 Feb) before machine 2 (1 Feb).
      expect(
        [for (final r in rows) (r.title, r.subtitle, r.selected)],
        [
          (
            'Preacher neutral dumbbell curl',
            '${_l.progressMachineStandard} · '
                '${_l.progressExerciseWorkoutsLast(3, _day('4 Feb'))}',
            true,
          ),
          (
            'Preacher neutral dumbbell curl',
            '${_l.progressMachineNumber(2)} · '
                '${_l.progressExerciseWorkoutsLast(1, _day('1 Feb'))}',
            false,
          ),
          (
            'Neutral dumbbell curl',
            '${_l.progressMachineStandard} · '
                '${_l.progressExerciseWorkoutsLast(1, _day('2 Feb'))}',
            false,
          ),
        ],
      );
      // Close without a choice.
      await tester.tapAt(const Offset(200, 20));
      await settleReal(tester, ticks: 10);
      expect(picker, findsNothing);

      // One number: two workouts on one day are two workouts in the
      // selector, the picker and the log header alike, and two log rows.
      expect(_label(tester, 'progress-exercise-machine'), rows.first.subtitle);
      expect(find.text(_l.progressWorkoutsCount(3)), findsOneWidget);
      expect(_logRows(tester), 3);
      expect(
        _label(tester, 'progress-exercise-workouts'),
        _l.progressExerciseWorkoutsLast(5, _day('4 Feb')),
      );
      await f.close(tester);
    },
  );

  testWidgets(
    'two workouts on one day on one machine are two workouts everywhere: '
    'two log rows, and "2 workouts" in the log header, the selector, the '
    'variation picker and the exercise header',
    (tester) async {
      await f.open(tester);
      final neutral = await f.setup(tester, key: 'neutral_curl');
      final preacher = await f.setup(tester, key: 'preacher_neutral_curl');
      await f.log(tester, '2026-03-01', [fixtureSet(preacher, '50')]);
      await f.log(tester, '2026-03-02', [fixtureSet(neutral, '40')]);
      await f.log(tester, '2026-03-02', [fixtureSet(neutral, '42.5')]);
      await _pump(tester, f);
      expect(_shows(tester, neutral.contextId), isTrue);
      expect(_logRows(tester), 2);
      expect(
        tester
            .widget<Text>(find.byKey(const Key('progress-exercise-log-count')))
            .data,
        _l.progressWorkoutsCount(2),
      );
      final line =
          '${_l.progressMachineStandard} · '
          '${_l.progressExerciseWorkoutsLast(2, _day('2 Mar'))}';
      expect(_label(tester, 'progress-exercise-machine'), line);
      // Three workouts in all: one of the preacher curl, two of the neutral.
      expect(
        _label(tester, 'progress-exercise-workouts'),
        _l.progressExerciseWorkoutsLast(3, _day('2 Mar')),
      );
      await tester.tap(find.byKey(_selector));
      await settleReal(tester, ticks: 10);
      final shownRow = tester.widget<ProgressPickerRow>(
        find.descendant(
          of: find.byKey(ProgressVariationPicker.rowKey(neutral.contextId)),
          matching: find.byType(ProgressPickerRow),
          matchRoot: true,
        ),
      );
      expect(shownRow.subtitle, line);
      await f.close(tester);
    },
  );

  testWidgets(
    'a workout with no readable reps is counted but has no row; with no '
    'readable workout at all the values read as unavailable, never as '
    '"log this exercise"',
    (tester) async {
      await f.open(tester);
      final curl = await f.setup(tester, key: 'neutral_curl');
      final press = await f.setup(tester, key: 'standing_press');
      // Exact, valid reps beyond any whole number the app can read: a
      // logged workout without a readable point.
      const unreadable = '99999999999999999999';
      await f.log(tester, '2026-04-01', [
        fixtureSet(curl, '40', reps: unreadable),
      ]);
      await f.log(tester, '2026-04-02', [fixtureSet(curl, '40')]);
      await f.log(tester, '2026-04-03', [
        fixtureSet(press, '50', reps: unreadable),
      ]);
      await _pump(tester, f, initialExerciseId: curl.exerciseId);
      expect(_name(tester), 'Curl');
      // The header counts both workouts; the log lists and counts its row.
      expect(
        _label(tester, 'progress-exercise-workouts'),
        _l.progressExerciseWorkoutsLast(2, _day('2 Apr')),
      );
      expect(_logRows(tester), 1);
      expect(
        tester
            .widget<Text>(find.byKey(const Key('progress-exercise-log-count')))
            .data,
        _l.progressWorkoutsCount(1),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await settleReal(tester, ticks: 5);

      await _pump(tester, f, initialExerciseId: press.exerciseId);
      expect(_name(tester), 'Shoulder press');
      expect(
        _label(tester, 'progress-exercise-workouts'),
        _l.progressExerciseWorkoutsLast(1, _day('3 Apr')),
      );
      expect(
        find.byKey(const Key('progress-exercise-unreadable')),
        findsOneWidget,
      );
      expect(find.text(_l.alkionValuesUnavailable), findsOneWidget);
      expect(find.text(_l.catalogProgressNeverLogged), findsNothing);
      expect(find.byType(LineChart), findsNothing);
      await f.close(tester);
    },
  );

  testWidgets(
    'one logged variation: no selector, and a plain line only when it adds '
    'to the header',
    (tester) async {
      await f.open(tester);
      final custom = await f.setup(tester, customName: 'Synthetic row');
      final garage = await f.setup(
        tester,
        key: 'standing_press',
        setupId: 'garage',
        nickname: 'Garage bar',
      );
      await f.log(tester, '2026-01-01', [fixtureSet(custom, '30')]);
      await f.log(tester, '2026-01-02', [fixtureSet(garage, '50')]);

      // A custom exercise on its standard machine: the header says it all.
      await _pump(tester, f, initialExerciseId: custom.exerciseId);
      expect(_name(tester), 'Synthetic row');
      expect(find.byKey(_selector), findsNothing);
      expect(
        find.byKey(const Key('progress-exercise-variation')),
        findsNothing,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await settleReal(tester, ticks: 5);

      // A nicknamed machine: the variation and machine are named, not
      // pressable.
      await _pump(tester, f, initialExerciseId: garage.exerciseId);
      expect(_name(tester), 'Shoulder press');
      expect(find.byKey(_selector), findsNothing);
      final line = find.byKey(const Key('progress-exercise-variation'));
      expect(line, findsOneWidget);
      expect(
        find.descendant(
          of: line,
          matching: find.byWidgetPredicate(
            (w) =>
                w is FitLabel &&
                w.span?.toPlainText() ==
                    'Standing barbell shoulder press · Garage bar',
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.ancestor(of: line, matching: find.byType(InkWell)),
        findsNothing,
      );
      await f.close(tester);
    },
  );

  testWidgets(
    'the header names the primary muscles, else the equipment, else the '
    'custom wording; no legacy wording shows',
    (tester) async {
      await f.open(tester, targetGroups: syntheticTargetGroups);
      final press = await f.setup(tester, key: 'standing_press');
      final machine = await f.setup(tester, key: 'unknown_machine_curl');
      final custom = await f.setup(tester, customName: 'Synthetic row');
      await f.log(tester, '2026-01-01', [fixtureSet(custom, '30')]);
      await f.log(tester, '2026-01-02', [fixtureSet(machine, '40')]);
      await f.log(tester, '2026-01-03', [fixtureSet(press, '50')]);
      await _pump(tester, f);
      expect(
        _label(tester, 'progress-exercise-muscles'),
        'Shoulders (en) · Triceps (en)',
      );
      expect(
        find.textContaining(RegExp('legacy', caseSensitive: false)),
        findsNothing,
      );
      for (final (id, muscles) in [
        (machine.exerciseId, 'Machine'),
        (custom.exerciseId, _l.catalogCustomExercise),
      ]) {
        await tester.pumpWidget(const SizedBox.shrink());
        await settleReal(tester, ticks: 5);
        await _pump(tester, f, initialExerciseId: id);
        expect(_label(tester, 'progress-exercise-muscles'), muscles);
      }
      await f.close(tester);
    },
  );

  testWidgets('artwork in the header, else the neutral tile', (tester) async {
    await f.open(tester, artwork: true);
    final bench = await f.setup(tester, key: SyntheticVariant.artworkBench);
    final custom = await f.setup(tester, customName: 'Synthetic row');
    await f.log(tester, '2026-01-01', [fixtureSet(custom, '30')]);
    await f.log(tester, '2026-01-02', [fixtureSet(bench, '80')]);
    await _pump(tester, f);
    final header = find.byKey(_header);
    final art = find.descendant(
      of: header,
      matching: find.byType(CatalogArtworkThumbnail),
    );
    expect(art, findsOneWidget);
    expect(tester.getSize(art), const Size(76, 82));
    expect(
      find.descendant(
        of: header,
        matching: find.byKey(const Key('slot-thumbnail-neutral')),
      ),
      findsNothing,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await settleReal(tester, ticks: 5);
    await _pump(tester, f, initialExerciseId: custom.exerciseId);
    final tile = find.descendant(
      of: find.byKey(_header),
      matching: find.byKey(const Key('slot-thumbnail-neutral')),
    );
    expect(tile, findsOneWidget);
    expect(tester.getSize(tile), const Size(76, 82));
    await f.close(tester);
  });

  testWidgets('a non-load profile shows the not-tracked-yet state', (
    tester,
  ) async {
    await f.open(tester);
    final run = await f.setup(tester, key: 'test_duration_distance_optional');
    await f.log(tester, '2026-01-01', [fixtureSet(run, '')]);
    await _pump(tester, f);
    expect(_name(tester), 'Plank');
    expect(_label(tester, 'progress-exercise-muscles'), isNotEmpty);
    expect(find.text(_l.catalogProgressUnsupported), findsOneWidget);
    expect(find.byType(LineChart), findsNothing);
    expect(find.byKey(const Key('progress-exercise-metrics')), findsNothing);
    await f.close(tester);
  });

  testWidgets(
    'the header, selector, tabs and log rows each speak as one node',
    (tester) async {
      final handle = tester.ensureSemantics();
      await f.open(tester);
      final neutral = await f.setup(tester, key: 'neutral_curl');
      final preacher = await f.setup(tester, key: 'preacher_neutral_curl');
      await f.log(tester, '2026-01-01', [
        fixtureSet(neutral, '40'),
        fixtureSet(preacher, '60'),
      ]);
      await f.log(tester, '2026-01-08', [fixtureSet(neutral, '42.5')]);
      await _pump(tester, f);
      expect(
        tester.getSemantics(find.byKey(_header)),
        isSemantics(
          isButton: true,
          hasTapAction: true,
          onTapHint: _l.progressChooseExercise,
          label:
              'Curl\nDumbbells\n'
              '${_l.progressExerciseWorkoutsLast(2, _day('8 Jan'))}',
        ),
      );
      expect(
        tester.getSemantics(find.byKey(_selector)),
        isSemantics(
          isButton: true,
          hasTapAction: true,
          onTapHint: _l.progressChooseVariation,
          label:
              '${_l.progressExerciseVariationMachine.toUpperCase()}\n'
              'Neutral dumbbell curl\n'
              '${_l.progressMachineStandard} · '
              '${_l.progressExerciseWorkoutsLast(2, _day('8 Jan'))}',
        ),
      );
      expect(
        tester.getSemantics(find.byKey(const ValueKey('progress-metric-top'))),
        isSemantics(
          isButton: true,
          isSelected: true,
          isInMutuallyExclusiveGroup: true,
          hasTapAction: true,
          label: _l.progressMetricTopSet.toUpperCase(),
        ),
      );
      expect(
        tester.getSemantics(
          find.byKey(const ValueKey('progress-exercise-log-0')),
        ),
        isSemantics(label: '8 Jan\n42.5kg × 5\nPR'),
      );
      expect(
        tester.getSemantics(
          find.byKey(const ValueKey('progress-exercise-log-1')),
        ),
        isSemantics(label: '1 Jan\n40kg × 5'),
      );
      expect(tester.getSize(find.byKey(_header)).height, greaterThan(48));
      handle.dispose();
      await f.close(tester);
    },
  );

  testWidgets('the metric tabs are one group named for the choice', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await f.open(tester);
    final curl = await f.setup(tester, key: 'neutral_curl');
    await f.log(tester, '2026-01-01', [fixtureSet(curl, '40')]);
    await _pump(tester, f);
    expect(find.bySemanticsLabel(_l.progressMetricChoice), findsOneWidget);
    expect(find.bySemanticsLabel(_l.progressSectionExercise), findsNothing);
    handle.dispose();
    await f.close(tester);
  });

  testWidgets('Best is in the text colour; the log marks a PR with the plain '
      'glyph and "PR", no border and no fill', (tester) async {
    final handle = tester.ensureSemantics();
    await f.open(tester);
    final curl = await f.setup(tester, key: 'neutral_curl');
    await f.log(tester, '2026-01-01', [fixtureSet(curl, '40')]);
    await f.log(tester, '2026-01-08', [fixtureSet(curl, '42.5')]);
    await _pump(tester, f);
    final band = tester.widget<StatBand>(find.byKey(_stats));
    expect(band.cells.map((c) => c.accent), everyElement(isFalse));
    final mark = find.byKey(const Key('progress-exercise-pr'));
    expect(mark, findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('progress-exercise-log-0')),
        matching: mark,
      ),
      findsOneWidget,
    );
    expect(find.byType(PRBadge), findsNothing);
    // The plain mark still says PR when the row is read aloud.
    expect(
      tester.getSemantics(
        find.byKey(const ValueKey('progress-exercise-log-0')),
      ),
      isSemantics(label: '8 Jan\n42.5kg × 5\nPR'),
    );
    expect(
      tester.getSemantics(
        find.byKey(const ValueKey('progress-exercise-log-1')),
      ),
      isSemantics(label: '1 Jan\n40kg × 5'),
    );
    expect(
      find.descendant(
        of: mark,
        matching: find.byWidgetPredicate(
          (w) =>
              (w is Container && w.decoration != null) ||
              w is DecoratedBox ||
              w is ColoredBox,
        ),
      ),
      findsNothing,
    );
    final tokens = tester.element(mark).tokens;
    expect(
      tester
          .widget<AlkionIcon>(
            find.descendant(of: mark, matching: find.byType(AlkionIcon)),
          )
          .color,
      tokens.accentText,
    );
    expect(
      tester
          .widget<Text>(find.descendant(of: mark, matching: find.text('PR')))
          .style!
          .color,
      tokens.accentText,
    );
    handle.dispose();
    await f.close(tester);
  });

  testWidgets('a date from an earlier year carries its year in the header, the '
      'selector, both pickers and the log; this year\'s stay short', (
    tester,
  ) async {
    await f.open(tester);
    final neutral = await f.setup(tester, key: 'neutral_curl');
    final preacher = await f.setup(tester, key: 'preacher_neutral_curl');
    await f.log(tester, '2025-11-20', [fixtureSet(preacher, '50')]);
    await f.log(tester, '2025-12-09', [fixtureSet(neutral, '38')]);
    await f.log(tester, '2026-01-09', [fixtureSet(neutral, '40')]);
    await _pump(tester, f);
    expect(
      _label(tester, 'progress-exercise-workouts'),
      _l.progressExerciseWorkoutsLast(3, _day('9 Jan')),
    );
    expect(
      _label(tester, 'progress-exercise-machine'),
      '${_l.progressMachineStandard} · '
      '${_l.progressExerciseWorkoutsLast(2, _day('9 Jan'))}',
    );
    // The log: this year's row short, last year's with its year.
    for (final (i, date) in const ['9 Jan', '9 Dec 2025'].indexed) {
      expect(
        find.descendant(
          of: find.byKey(ValueKey('progress-exercise-log-$i')),
          matching: find.text(date),
        ),
        findsOneWidget,
        reason: date,
      );
    }
    // The variation picker: the preacher curl was last trained in 2025.
    await tester.tap(find.byKey(_selector));
    await settleReal(tester, ticks: 10);
    expect(
      tester
          .widget<ProgressPickerRow>(
            find.byKey(ProgressVariationPicker.rowKey(preacher.contextId)),
          )
          .subtitle,
      '${_l.progressMachineStandard} · '
      '${_l.progressExerciseWorkoutsLast(1, _day('20 Nov 2025'))}',
    );
    await _chooseVariationRow(tester, preacher.contextId);
    expect(
      _label(tester, 'progress-exercise-machine'),
      '${_l.progressMachineStandard} · '
      '${_l.progressExerciseWorkoutsLast(1, _day('20 Nov 2025'))}',
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('progress-exercise-log-0')),
        matching: find.text('20 Nov 2025'),
      ),
      findsOneWidget,
    );
    await f.close(tester);
  });

  testWidgets('the shown variation leaving the data falls back to the last '
      'trained one, without an error', (tester) async {
    await f.open(tester);
    final neutral = await f.setup(tester, key: 'neutral_curl');
    final preacher = await f.setup(tester, key: 'preacher_neutral_curl');
    await f.log(tester, '2026-01-01', [fixtureSet(preacher, '50')]);
    await f.log(tester, '2026-01-08', [fixtureSet(neutral, '40')]);
    await _pump(tester, f);
    await _chooseVariation(tester, preacher.contextId);
    expect(_shows(tester, preacher.contextId), isTrue);
    // Fixture: retire the context (no app action deletes one yet).
    await tester.runAsync(
      () => f.database.writeTransaction(
        (tx) => tx.execute(
          'UPDATE exercise_tracking_contexts SET deleted=1 '
          'WHERE profile_id=? AND id=?',
          [tx.profileId, preacher.contextId],
        ),
      ),
    );
    await settleReal(tester, ticks: 30);
    expect(tester.takeException(), isNull);
    expect(_shows(tester, neutral.contextId), isTrue);
    expect(find.byKey(_selector), findsNothing);
    await f.close(tester);
  });

  testWidgets('metrics are word tabs; e1RM keeps one decimal, so a '
      'sub-kilogram gain shows', (tester) async {
    await f.open(tester);
    final curl = await f.setup(tester, key: 'neutral_curl');
    await f.log(tester, '2026-01-01', [fixtureSet(curl, '100')]);
    await f.log(tester, '2026-01-08', [fixtureSet(curl, '100.5')]);
    await _pump(tester, f);
    final tabs = tester.widget<TextTabs<String>>(
      find.byKey(const Key('progress-exercise-metrics')),
    );
    expect(tabs.style, TextTabStyle.word);
    expect(
      [for (final o in tabs.options) o.value],
      [for (final m in kMetrics) m.id],
    );
    await tester.tap(find.byKey(const ValueKey('progress-metric-e1rm')));
    await settleReal(tester, ticks: 10);
    // 100 x5 -> 116.67, 100.5 x5 -> 117.25.
    expect(_statValue(tester, _l.progressStatCurrent), '117.3');
    expect(_statValue(tester, _l.progressStatBest), '117.3');
    expect(_statValue(tester, _l.progressStat12wkDelta), '+0.6');
    expect(find.text('116.7kg'), findsOneWidget);
    expect(find.text('+0.6'), findsNWidgets(2)); // 12wk figure, newer row
    expect(
      find.text(_l.progressByWorkout(_l.progressMetricEst1rm).toUpperCase()),
      findsOneWidget,
    );
    await f.close(tester);
  });

  testWidgets('lb shows whole pounds and the changes between them', (
    tester,
  ) async {
    await f.open(tester, unit: Unit.lb);
    final curl = await f.setup(tester, key: 'neutral_curl');
    // 102.5, 95, 97.5, 100 kg display as 226, 209, 215, 220 lb; no later
    // workout beats the first, so every newer row reads its change.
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

  // The 12-week figure reads the change between the displayed top sets.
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
