import 'dart:async';

import 'package:alkion/data/models.dart';
import 'package:alkion/data/stats_repository.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/session/weekly_volume_sheet.dart';
import 'package:alkion/theme/motion.dart';
import 'package:alkion/widgets/glyph_loading.dart';
import 'package:alkion/widgets/volume_bars.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_fonts.dart';
import '../support/l10n_harness.dart';
import '../support/sheet_motion_expect.dart';

/// One stream the sheet reads, counting how often it is listened to.
class _Feed<T> {
  var listens = 0;
  late final controller = StreamController<T>(onListen: () => listens++);
  Stream<T> get stream => controller.stream;
  bool get listening => controller.hasListener;
}

final _sheet = find.byType(BottomSheet, skipOffstage: false);
Finder _inSheet(Finder matching) =>
    find.descendant(of: _sheet, matching: matching, skipOffstage: false);

/// A week of full-body training: ten groups with real bars against their
/// targets.
final _populated = WeeklyMuscleVolume(
  groups: const [
    (muscle: 'chest', sets: 12),
    (muscle: 'back', sets: 14),
    (muscle: 'shoulders', sets: 10),
    (muscle: 'biceps', sets: 8),
    (muscle: 'triceps', sets: 8),
    (muscle: 'quads', sets: 12),
    (muscle: 'hamstrings', sets: 8),
    (muscle: 'glutes', sets: 10),
    (muscle: 'calves', sets: 6),
    (muscle: 'core', sets: 6),
  ],
  unknownSets: 0,
);
const _targets = [
  MuscleTarget(id: 't1', muscle: 'chest', targetSets: 14),
  MuscleTarget(id: 't2', muscle: 'back', targetSets: 16),
  MuscleTarget(id: 't3', muscle: 'shoulders', targetSets: 12),
  MuscleTarget(id: 't4', muscle: 'quads', targetSets: 12),
];

void main() {
  setUpAll(preloadAppFonts);
  late _Feed<WeeklyMuscleVolume> volume;
  late _Feed<List<MuscleTarget>> targets;
  late ActiveSessionController controller;
  late ValueNotifier<bool> hosted;

  setUp(() {
    volume = _Feed();
    targets = _Feed();
    hosted = ValueNotifier(true);
    controller = ActiveSessionController()
      ..seedForTest(
        SessionDraft(
          templateId: null,
          name: 'W',
          focus: '',
          startedAt: DateTime.now(),
          blocks: const [],
        ),
      );
  });
  tearDown(() {
    controller.dispose();
    hosted.dispose();
  });

  /// A phone with an open button that [hosted] can take away while the
  /// navigator stays.
  Future<void> host(WidgetTester tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      wrapL10n(
        ValueListenableBuilder<bool>(
          valueListenable: hosted,
          builder: (context, shown, _) => shown
              ? Center(
                  child: Builder(
                    builder: (context) => TextButton(
                      onPressed: () => showWeeklyVolumeSheetFor(
                        context,
                        controller: controller,
                        weekStart: DateTime(2026, 12, 14),
                        volume: volume.stream,
                        targets: targets.stream,
                      ),
                      child: const Text('open'),
                    ),
                  ),
                )
              : const SizedBox(),
        ),
      ),
    );
  }

  AppLocalizations l10n(WidgetTester tester) =>
      AppLocalizations.of(tester.element(find.byType(Scaffold).first));

  testWidgets('a slow read opens after the grace with loading lines, then '
      'fills', (tester) async {
    await host(tester);
    await tester.tap(find.text('open'));
    await tester.pump(Motion.grace ~/ 2);
    expect(_sheet, findsNothing);
    await tester.pump(Motion.grace ~/ 2);
    await tester.pump();
    expect(_sheet, findsOneWidget);
    expect(_inSheet(find.byType(GlyphSkeleton)), findsOneWidget);
    expect(find.bySemanticsLabel(l10n(tester).todayVolumeLoading), findsOne);

    volume.controller.add(_populated);
    targets.controller.add(_targets);
    await tester.pump();
    await tester.pump(Motion.slow);
    expect(_inSheet(find.byType(GlyphSkeleton)), findsNothing);
    expect(_inSheet(find.byType(VolumeBars)), findsOneWidget);
    expect((volume.listens, targets.listens), (1, 1));

    Navigator.of(tester.element(_sheet)).pop();
    await tester.pump();
    await tester.pump(Motion.slow);
    await tester.pump();
    expect(_sheet, findsNothing);
    expect(volume.listening || targets.listening, isFalse);
  });

  testWidgets('a failed read still opens, saying volume is unavailable', (
    tester,
  ) async {
    await host(tester);
    volume.controller.addError(StateError('read failed'));
    await tester.tap(find.text('open'));
    // The failure is known at once, so the sheet does not wait the grace.
    await tester.pump();
    await tester.pump();
    expect(_sheet, findsOneWidget);
    expect(
      _inSheet(find.text(l10n(tester).todayVolumeUnavailable)),
      findsOneWidget,
    );
    expect((volume.listens, targets.listens), (1, 1));
    Navigator.of(tester.element(_sheet)).pop();
    await tester.pump(Motion.slow);
    expect(volume.listening || targets.listening, isFalse);
  });

  testWidgets('a second call while the first waits opens one sheet', (
    tester,
  ) async {
    await host(tester);
    await tester.tap(find.text('open'));
    await tester.pump(Motion.grace ~/ 4);
    await tester.tap(find.text('open'));
    await tester.pump(Motion.grace);
    await tester.pump(Motion.slow);
    expect(_sheet, findsOneWidget);
    expect((volume.listens, targets.listens), (1, 1));
    Navigator.of(tester.element(_sheet)).pop();
    await tester.pump(Motion.slow);
  });

  testWidgets('a caller gone during the wait opens nothing and stops '
      'listening', (tester) async {
    await host(tester);
    await tester.tap(find.text('open'));
    await tester.pump(Motion.grace ~/ 4);
    expect(volume.listening && targets.listening, isTrue);
    hosted.value = false;
    await tester.pump();
    await tester.pump(Motion.grace);
    await tester.pump(Motion.slow);
    expect(_sheet, findsNothing);
    expect(volume.listening || targets.listening, isFalse);
    expect((volume.listens, targets.listens), (1, 1));
  });

  testWidgets('a populated week', (tester) async {
    await host(tester);
    volume.controller.add(_populated);
    targets.controller.add(_targets);
    final trace = await expectSheetMotion(
      tester,
      name: 'weekly volume, populated',
      tall: true,
      content: find.byType(VolumeBars),
      open: () => tester.tap(find.text('open')),
    );
    // Ten groups take about half of a 915 dp screen: the tall timing.
    expect(trace.restHeight! / 915, greaterThan(.45));
  });
}
