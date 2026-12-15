import 'dart:io';
import 'dart:ui' as ui;

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/data/body_workload.dart';
import 'package:alkion/data/bodyweight_repository.dart';
import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/progress_sets.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/theme/typography.dart';
import 'package:alkion/ui/progress_exercise_picker.dart';
import 'package:alkion/ui/progress_muscles.dart';
import 'package:alkion/ui/progress_period.dart';
import 'package:alkion/ui/progress_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../catalog/muscle_fixture.dart';
import '../data/catalog_body_workload_test.dart' show configure;
import '../data/progress_period_bins_test.dart'
    show musclesRow, musclesSelection;
import '../support/app_fonts.dart';
import '../support/screen_harness.dart';
import 'progress_exercise_fixture.dart';
import 'progress_muscles_test.dart' show SurfaceProbe;

// Optional retained visual evidence of the Progress screen over a synthetic
// year. Skipped unless an explicit absolute directory is named:
// PROGRESS_CAPTURE_DIR=/tmp/alkion-progress make -C app test
//   TEST='test/ui/progress_capture_test.dart'
//
// Each [_Shot] names a section and its state; a later section adds its own
// shots (and the taps that reach its state) to [_shots].
const _captureKey = ValueKey('progress-capture');
final _destination = Platform.environment['PROGRESS_CAPTURE_DIR'];

// Thursday: the newest week starts on Monday 7 December 2026.
final _now = DateTime(2026, 12, 10);

typedef _Shot = ({
  String name,
  ProgressSection section,
  int? weeks,
  double width,
  double height,
  double textScale,
  Locale locale,
  Future<void> Function(WidgetTester tester)? then,
  bool muscles,
});

final List<_Shot> _shots = [
  (
    name: 'overview-12w-412',
    section: ProgressSection.overview,
    weeks: 12,
    width: 412,
    height: 1500,
    textScale: 1,
    locale: const Locale('en'),
    then: null,
    muscles: false,
  ),
  (
    name: 'overview-52w-412',
    section: ProgressSection.overview,
    weeks: 52,
    width: 412,
    height: 1500,
    textScale: 1,
    locale: const Locale('en'),
    then: null,
    muscles: false,
  ),
  (
    name: 'overview-12w-320-2x-de',
    section: ProgressSection.overview,
    weeks: 12,
    width: 320,
    height: 2400,
    textScale: 2,
    locale: const Locale('de'),
    then: null,
    muscles: false,
  ),
  (
    name: 'muscles-12w-412',
    section: ProgressSection.muscles,
    weeks: 12,
    width: 412,
    height: 1500,
    textScale: 1,
    locale: const Locale('en'),
    then: null,
    muscles: true,
  ),
  (
    name: 'muscles-12w-412-region-open',
    section: ProgressSection.muscles,
    weeks: 12,
    width: 412,
    height: 915,
    textScale: 1,
    locale: const Locale('en'),
    then: _openThirdRegion,
    muscles: true,
  ),
  (
    name: 'muscles-12w-320-2x-de',
    section: ProgressSection.muscles,
    weeks: 12,
    width: 320,
    height: 2400,
    textScale: 2,
    locale: const Locale('de'),
    then: null,
    muscles: true,
  ),
  (
    name: 'exercise-412',
    section: ProgressSection.exercise,
    weeks: null,
    width: 412,
    height: 1500,
    textScale: 1,
    locale: const Locale('en'),
    then: _chooseCurl,
    muscles: false,
  ),
  (
    name: 'exercise-412-exercise-picker',
    section: ProgressSection.exercise,
    weeks: null,
    width: 412,
    height: 915,
    textScale: 1,
    locale: const Locale('en'),
    then: _openExercisePicker,
    muscles: false,
  ),
  (
    name: 'exercise-412-variation-picker',
    section: ProgressSection.exercise,
    weeks: null,
    width: 412,
    height: 915,
    textScale: 1,
    locale: const Locale('en'),
    then: _openVariationPicker,
    muscles: false,
  ),
  (
    name: 'exercise-320-2x-de',
    section: ProgressSection.exercise,
    weeks: null,
    width: 320,
    height: 2400,
    textScale: 2,
    locale: const Locale('de'),
    then: _chooseCurl,
    muscles: false,
  ),
  (
    name: 'bodyweight-412',
    section: ProgressSection.bodyweight,
    weeks: null,
    width: 412,
    height: 1500,
    textScale: 1,
    locale: const Locale('en'),
    then: null,
    muscles: false,
  ),
];

/// The fixture catalog maps no muscle to a body region, so the Muscles shots
/// read a synthetic year of region-mapped sets instead (the Overview shots
/// keep the store). Profiles: name → (primary regions, secondary regions).
const _muscleProfiles = {
  'press': (['chest', 'triceps'], ['shoulders']),
  'row': (['back'], ['biceps', 'forearms']),
  'squat': (['quads', 'glutes'], ['hamstrings', 'adductors', 'core']),
  'hinge': (['hamstrings', 'glutes'], ['back', 'forearms']),
  'overhead': (['shoulders'], ['triceps', 'core']),
  'curl': (['biceps'], ['forearms']),
  'raise': (['calves'], <String>[]),
  'abduction': (['abductors'], ['glutes']),
};

CatalogMuscleProfile _profileOf((List<String>, List<String>) regions) {
  final fixture = SyntheticMuscleCatalog();
  configure(fixture, [
    (
      node: 'primary',
      kind: 'strength',
      role: 'primary',
      regions: regions.$1,
      parent: null,
    ),
    if (regions.$2.isNotEmpty)
      (
        node: 'secondary',
        kind: 'strength',
        role: 'secondary',
        regions: regions.$2,
        parent: null,
      ),
  ]);
  return fixture.load().muscleProfileFor(SyntheticMuscleCatalog.variantId)!;
}

final Map<String, CatalogMuscleResolution> _muscleResolutions = {
  for (final entry in _muscleProfiles.entries)
    musclesSelection(entry.key).muscleResolutionKey: CatalogMuscleResolution(
      profile: _profileOf(entry.value),
    ),
  musclesSelection('unknown').muscleResolutionKey:
      const CatalogMuscleResolution(reason: 'missing_pin'),
};

/// Three or four workouts most weeks over [window], two weeks off, and a
/// few sets without a muscle profile.
Stream<ProgressSetsSnapshot> _musclesYear(ProgressWindow window) {
  final contexts = [..._muscleProfiles.keys, 'unknown'];
  final rows = <ProgressSetRow>[];
  final weeks = window.lastWeeks(window.weekCount);
  for (final (w, start) in weeks.indexed) {
    if (w % 17 == 8) continue;
    final monday = DateTime.parse(start);
    final workouts = 3 + (w % 4 == 1 ? 1 : 0);
    for (var k = 0; k < workouts; k++) {
      final day = monday.add(Duration(days: k * 2));
      final date =
          '${day.year}-${day.month.toString().padLeft(2, '0')}-'
          '${day.day.toString().padLeft(2, '0')}';
      if (date.compareTo('2026-12-10') > 0) continue;
      for (var e = 0; e < 3; e++) {
        final context = contexts[(w + k * 3 + e * 2) % contexts.length];
        final sets = 2 + (w * 7 + k * 5 + e * 3) % 3;
        for (var n = 0; n < sets; n++) {
          rows.add(
            musclesRow(
              'set-$w-$k-$e-$n',
              date,
              context: context,
              session: 'workout-$w-$k',
            ),
          );
        }
      }
    }
  }
  final snapshot = ProgressSetsSnapshot.ready(
    window: window,
    rows: rows,
    recorded: _muscleResolutions,
  );
  return Stream.multi((controller) => controller.add(snapshot));
}

/// Opens the third region of the Muscles list and scrolls the list up to
/// the figure's toggles, as a phone shows it.
Future<void> _openThirdRegion(WidgetTester tester) async {
  final rows = [
    for (final region in WorkloadMuscle.values)
      find.byKey(ProgressMusclesSection.regionKey(region)),
  ]..sort((a, b) => tester.getTopLeft(a).dy.compareTo(tester.getTopLeft(b).dy));
  await tester.ensureVisible(rows[2]);
  await settleReal(tester, ticks: 5);
  await tester.tap(rows[2]);
  await settleReal(tester, ticks: 10);
  final scroll = find.ancestor(
    of: find.byType(ProgressMusclesSection),
    matching: find.byType(Scrollable),
  );
  final position = tester.state<ScrollableState>(scroll.first).position;
  final roles = tester.getTopLeft(
    find.byKey(const Key('progress-muscles-roles')),
  );
  final top = tester.getTopLeft(scroll.first).dy;
  position.jumpTo(position.pixels + roles.dy - top - 24);
  await settleReal(tester, ticks: 10);
}

/// Opens the exercise picker from the Exercise header.
Future<void> _openExercisePicker(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('progress-exercise-header')));
  await settleReal(tester, ticks: 20);
}

/// Shows the curls, the exercise with three logged variations.
Future<void> _chooseCurl(WidgetTester tester) async {
  await _openExercisePicker(tester);
  await tester.tap(
    find.descendant(
      of: find.byType(ProgressExercisePicker),
      matching: find.text('Curl'),
    ),
  );
  await settleReal(tester, ticks: 20);
}

/// Opens the variation picker of the curls.
Future<void> _openVariationPicker(WidgetTester tester) async {
  await _chooseCurl(tester);
  await tester.tap(find.byKey(const Key('progress-exercise-selector')));
  await settleReal(tester, ticks: 20);
}

Future<void> _loadCaptureFonts() async {
  await preloadAppFonts();
  // Explicit registration keeps the test-only Ahem face out of the capture.
  for (final face in [
    (WorkoutType.body().fontFamily!, 'SpaceGrotesk-Regular.ttf'),
    (
      WorkoutType.body(weight: FontWeight.w500).fontFamily!,
      'SpaceGrotesk-Medium.ttf',
    ),
    (WorkoutType.mono().fontFamily!, 'SpaceMono-Regular.ttf'),
  ]) {
    await (FontLoader(
      face.$1,
    )..addFont(rootBundle.load('assets/google_fonts/${face.$2}'))).load();
  }
}

/// A synthetic year: three or four workouts most weeks, two empty weeks,
/// slowly rising loads so PRs appear, across catalog and custom exercises.
Future<void> _seedYear(WidgetTester tester, ProgressCatalogFixture f) async {
  final lifts = <CatalogSelectionEvidence>[
    await f.setup(tester, key: 'neutral_curl'),
    await f.setup(tester, key: 'standing_press'),
    await f.setup(tester, key: 'seated_press'),
    await f.setup(tester, key: 'preacher_neutral_curl'),
    await f.setup(tester, key: 'preacher_cable_curl'),
    await f.setup(tester, customName: 'Synthetic sled push'),
    await f.setup(tester, customName: 'Synthetic hip thrust'),
  ];
  const lastWeek = '2026-12-07';
  final monday = DateTime.utc(2026, 12, 7);
  for (var back = 51; back >= 0; back--) {
    if (back == 8 || back == 33) continue; // Two weeks off.
    final week = monday.subtract(Duration(days: 7 * back));
    final workouts = back == 0 ? 2 : 3 + (back % 4 == 1 ? 1 : 0);
    for (var w = 0; w < workouts; w++) {
      final day = week.add(Duration(days: w * 2));
      final date =
          '${day.year}-${day.month.toString().padLeft(2, '0')}-'
          '${day.day.toString().padLeft(2, '0')}';
      if (date.compareTo(lastWeek) > 0 && back == 0 && w > 1) continue;
      final progress = 51 - back;
      final sets = <FixtureSet>[];
      for (var e = 0; e < 2 + (back * 5 + w * 3) % 4; e++) {
        final lift = lifts[(w * 3 + e + back) % lifts.length];
        final load = 20 + progress * .5 + e * 5;
        final count = 2 + (back * 7 + w * 5 + e * 3) % 4;
        for (var s = 0; s < count; s++) {
          sets.add(fixtureSet(lift, '$load', reps: '${8 - s % 3}'));
        }
      }
      await f.log(tester, date, sets);
    }
  }
  // A bodyweight entry about every eight days over the last three months.
  await tester.runAsync(() async {
    final bodyweight = BodyweightRepository.local(f.database);
    for (var i = 0; i < 12; i++) {
      final day = DateTime.utc(2026, 9, 14).add(Duration(days: i * 8));
      await bodyweight.logBodyweight(
        dateIso:
            '${day.year}-${day.month.toString().padLeft(2, '0')}-'
            '${day.day.toString().padLeft(2, '0')}',
        kg: 82.4 - i * .3 + (i % 3 == 1 ? .4 : 0),
      );
    }
  });
}

void main() {
  testWidgets(
    'captures Progress over a synthetic year',
    (tester) async {
      final directory = Directory(_destination!);
      final f = ProgressCatalogFixture();
      await f.open(tester);
      await tester.runAsync(_loadCaptureFonts);
      await _seedYear(tester, f);
      for (final shot in _shots) {
        // A fresh app per shot, so a sheet a shot opened is gone.
        await tester.pumpWidget(const SizedBox.shrink());
        await settleReal(tester, ticks: 2);
        setPhone(
          tester,
          width: shot.width,
          height: shot.height,
          textScale: shot.textScale,
        );
        tester.view.padding = const FakeViewPadding(top: 48);
        tester.view.viewPadding = const FakeViewPadding(top: 48);
        await tester.pumpWidget(
          RepaintBoundary(
            key: _captureKey,
            child: f.wrap(
              ProgressScreen(
                // Each shot starts on a fresh screen with its own reads.
                key: ValueKey(shot.name),
                now: _now,
                bodySurface: SurfaceProbe().build,
                watchSnapshots: shot.muscles ? _musclesYear : null,
              ),
              locale: shot.locale,
            ),
          ),
        );
        await settleReal(tester, ticks: 20);
        if (shot.section != ProgressSection.overview) {
          await tester.tap(
            find.byKey(ValueKey('progress-section-${shot.section.name}')),
          );
          await settleReal(tester, ticks: 20);
        }
        final weeks = shot.weeks;
        if (weeks != null) {
          await tester.tap(
            find.descendant(
              of: find.byKey(
                ValueKey('progress-section-body-${shot.section.name}'),
              ),
              matching: find.byKey(ProgressPeriodTabs.optionKey(weeks)),
            ),
          );
          await settleReal(tester, ticks: 30);
        }
        await shot.then?.call(tester);
        expect(tester.takeException(), isNull);
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(_captureKey),
        );
        final image = (await tester.runAsync(
          () => boundary.toImage(pixelRatio: 2),
        ))!;
        try {
          await tester.runAsync(() async {
            await directory.create(recursive: true);
            final png = await image.toByteData(format: ui.ImageByteFormat.png);
            await File(
              '${directory.path}/${shot.name}.png',
            ).writeAsBytes(png!.buffer.asUint8List());
          });
        } finally {
          image.dispose();
        }
      }
      await f.close(tester);
    },
    skip: _destination == null || !Directory(_destination!).isAbsolute,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
