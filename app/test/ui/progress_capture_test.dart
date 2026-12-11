import 'dart:io';
import 'dart:ui' as ui;

import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/theme/typography.dart';
import 'package:alkion/ui/progress_period.dart';
import 'package:alkion/ui/progress_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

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
  ),
  (
    name: 'overview-52w-412',
    section: ProgressSection.overview,
    weeks: 52,
    width: 412,
    height: 1500,
    textScale: 1,
    locale: const Locale('en'),
  ),
  (
    name: 'overview-12w-320-2x-de',
    section: ProgressSection.overview,
    weeks: 12,
    width: 320,
    height: 2400,
    textScale: 2,
    locale: const Locale('de'),
  ),
];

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
              ProgressScreen(now: _now, bodySurface: SurfaceProbe().build),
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
          await tester.tap(find.byKey(ProgressPeriodTabs.optionKey(weeks)));
          await settleReal(tester, ticks: 30);
        }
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
