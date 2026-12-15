import 'dart:async';
import 'dart:io';

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/data/bodyweight_repository.dart';
import 'package:alkion/data/day_template_repository.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/main.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/session/active_session_screen.dart';
import 'package:alkion/shell/session_indicator.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/shell/w_tab_bar.dart';
import 'package:alkion/ui/progress_screen.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:alkion/util/dates.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import '../support/app_fonts.dart';
import '../support/rebuild_counter.dart';
import '../support/screen_harness.dart';

// Rebuild budgets for moving around the real app (AlkionApp over a real
// runtime and store) with every tab and Progress section visited, so all of
// them are mounted. Counts are element rebuilds; first builds (an element
// mounting) are not rebuilds.

const _tabBudget = 150;
const _settingBudget = 200;
const _sectionBudget = 100;

/// A return to a Progress section over all its frames. Past the frame the
/// section changes in (held to [_sectionBudget]), the selected segment's
/// colour and glitch motion and the focus scopes of the two sections that
/// swap visibility rebuild on later frames.
const _sectionCeiling = 300;

/// Synthetic training through the production repositories: four catalog
/// exercises on three plan days, ten weeks of three workouts with rising
/// loads, and a bodyweight entry every other day.
Future<void> _seedTraining(LocalStore store, CatalogBundle bundle) async {
  final owned = [
    for (final variant in [
      SyntheticVariant.standingPress,
      SyntheticVariant.curl,
      SyntheticVariant.seatedPress,
      SyntheticVariant.cableCurl,
    ])
      await seedCatalogExercise(store, bundle, variant),
  ];
  final days = DayTemplateRepository.local(store);
  for (final (name, slots) in [
    ('Push', [0, 2]),
    ('Arms', [1, 3]),
    ('Full', [0, 1]),
  ]) {
    await days.saveDay(
      draft: DayDraft(
        name: name,
        slots: [
          for (final i in slots)
            SlotDraft(
              exerciseId: owned[i].exercise.id,
              workSets: 3,
              warmupSets: 1,
              catalog: owned[i].selection,
            ),
        ],
      ),
    );
  }
  final workouts = WorkoutRepository.local(store);
  final now = DateTime.now();
  for (var i = 0; i < 30; i++) {
    final date = now.subtract(Duration(days: 1 + i * 2));
    final id = 'budget-$i';
    final draft = await store.readTransaction(
      (tx) => tx.localState(LocalStateKind.draft, WorkoutRepository.activeKey),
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
    final writes = <SetWrite>[];
    for (var e = 0; e < 2; e++) {
      final selection = owned[(i + e) % owned.length].selection;
      for (var s = 0; s < 3; s++) {
        writes.add(
          SetWrite(
            id: '$id-$e-$s',
            exerciseId: selection.exerciseId,
            setNumber: writes.length + 1,
            weightKg: null,
            reps: 0,
            rir: null,
            isWarmup: false,
            catalog: CatalogSetEvidence(
              selection: selection,
              metrics: {
                for (final metric in selection.profile.metrics)
                  metric: CatalogMetricEvidence.fromInput(
                    metric == 'reported_load'
                        ? '${40 + (30 - i) + s}'
                        : metric == 'repetitions'
                        ? '8'
                        : '30',
                    metric: metric,
                    unit: CatalogMetricEvidence.defaultUnit(metric),
                  ),
              },
            ),
            blockId: '$id-block-$e',
          ),
        );
      }
    }
    await workouts.commitPrepared(
      workouts.prepareFinish(
        write: SessionWrite(id: id, dateIso: isoDate(date), sets: writes),
        baseRevision: 0,
        setBases: {},
        recovery: const {'synthetic': true},
        draftRevision: revision,
        draftId: id,
      ),
    );
  }
  final bodyweight = BodyweightRepository.local(store);
  for (var i = 0; i < 35; i++) {
    await bodyweight.logBodyweight(
      dateIso: isoDate(now.subtract(Duration(days: i * 2))),
      kg: 82 - i * 0.1,
    );
  }
}

/// The real app over a seeded disposable store, at the owner's phone size.
final class _App {
  late Directory _temp;
  late AlkionRuntime runtime;
  final rebuilds = RebuildCounter();

  /// Builds (first and again) since the last [reset], by the nearest owner:
  /// a tab screen, the tab bar or the live workout screen, else the shell.
  final owners = <String, int>{};
  RebuildDirtyWidgetCallback? _previousHook;

  static const _ownerTypes = {
    'TodayScreen',
    'ProgressScreen',
    'HistoryScreen',
    'PlanScreen',
    'ProfileScreen',
    'WTabBar',
    'ActiveSessionScreen',
  };

  void _attribute(Element element, bool builtOnce) {
    _previousHook?.call(element, builtOnce);
    var owner = 'shell';
    element.visitAncestorElements((ancestor) {
      final type = ancestor.widget.runtimeType.toString();
      if (!_ownerTypes.contains(type)) return true;
      owner = type;
      return false;
    });
    owners[owner] = (owners[owner] ?? 0) + 1;
  }

  void reset() {
    rebuilds.reset();
    owners.clear();
  }

  /// The counts and the owners that built most, for a failure message.
  String get summary {
    final entries = owners.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return '${rebuilds.summary}; builds by owner: '
        '${entries.map((e) => '${e.key}: ${e.value}').join(', ')}';
  }

  Future<void> open(WidgetTester tester) async {
    setPhone(tester, width: 420, height: 933);
    await tester.runAsync(() async {
      await initializeDateFormatting();
      await preloadAppFonts();
      _temp = await Directory.systemTemp.createTemp('alkion-nav-budget-');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => _temp.path,
      );
      messenger.setMockMethodCallHandler(
        const MethodChannel('dev.fluttercommunity.plus/package_info'),
        (call) async => <String, dynamic>{
          'appName': 'Alkion Dev',
          'packageName': 'dev.animusstudio.alkion.dev',
          'version': '0.16.0',
          'buildNumber': '34',
          'buildSignature': '',
        },
      );
      final bundle = syntheticCatalogBundle(
        targetGroups: syntheticTargetGroups,
        secondaryGroups: syntheticSecondaryGroups,
      );
      runtime = await AlkionRuntime.open(
        Directory('${_temp.path}/dev.animusstudio.alkion.dev'),
        catalogBundle: bundle,
      );
      await _seedTraining(runtime.store, bundle);
    });
    rebuilds.install();
    _previousHook = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = _attribute;
    await tester.pumpWidget(
      AlkionApp(
        runtime: runtime,
        databaseOverride: RealZoneDatabase(runtime.store, Zone.current),
      ),
    );
    await settleReal(tester, ticks: 20);
  }

  Future<void> close(WidgetTester tester) async {
    debugOnRebuildDirtyWidget = _previousHook;
    _previousHook = null;
    rebuilds.uninstall();
    await tester.pumpWidget(const SizedBox());
    await settleReal(tester, ticks: 5);
    final active = runtime.sessions.active;
    // A workout's draft writes ran in the test's fake zone, so the close that
    // joins them runs there too, pumped while the store answers.
    var closed = false;
    unawaited(runtime.close().whenComplete(() => closed = true));
    for (var i = 0; i < 2000 && !closed; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump();
    }
    expect(closed, isTrue, reason: 'the runtime closed');
    active?.dispose();
    await tester.runAsync(() => _temp.delete(recursive: true));
  }

  Future<void> tab(WidgetTester tester, int index) async {
    await tester.tap(
      find.descendant(
        of: find.byType(WTabBar),
        matching: find.byKey(ValueKey('destination-$index')),
      ),
    );
    await settleReal(tester, ticks: 10);
  }

  Future<void> section(WidgetTester tester, ProgressSection section) async {
    await tester.tap(find.byKey(ValueKey('progress-section-${section.name}')));
    await settleReal(tester, ticks: 10);
  }

  /// Every tab and Progress section once, ending on Today.
  Future<void> visitAll(WidgetTester tester) async {
    await tab(tester, 2);
    await tab(tester, 1);
    for (final s in [
      ProgressSection.muscles,
      ProgressSection.exercise,
      ProgressSection.bodyweight,
      ProgressSection.overview,
    ]) {
      await section(tester, s);
    }
    await tab(tester, 3);
    await tab(tester, 4);
    await tab(tester, 0);
    await settleReal(tester, ticks: 10);
  }

  /// Pumps, a frame at a time with real time between frames, until [done]
  /// completes. Store work started from the app runs in the test's fake
  /// zone, so it needs both.
  Future<void> pumpUntil(WidgetTester tester, Future<void> done) async {
    var finished = false;
    unawaited(done.whenComplete(() => finished = true));
    for (var i = 0; i < 4000 && !finished; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(finished, isTrue, reason: 'the store answered');
  }

  /// Waits until the store has answered everything asked of it so far: the
  /// preference writes, then a read queued behind every queued read, write
  /// and watch result (the store runs them one at a time, in order).
  Future<void> storeIdle(WidgetTester tester) async {
    await pumpUntil(tester, runtime.settings.flushPersistence());
    await pumpUntil(tester, runtime.units.flushPersistence());
    await pumpUntil(tester, runtime.store.readTransaction((_) async {}));
  }

  /// Pumps until the store is idle and a stretch of frames after it rebuilds
  /// nothing, so late reads from earlier steps (a stream's first rows, a
  /// one-shot load) are not counted. Rebuilds alone are not enough: a queued
  /// store answer can take longer than any stretch of quiet frames.
  ///
  /// With [allowTicking], the once-a-second workout clocks may rebuild: the
  /// stretch then only has to stay under a few dozen rebuilds.
  Future<void> settleQuiet(
    WidgetTester tester, {
    bool allowTicking = false,
  }) async {
    for (var i = 0; i < 40; i++) {
      reset();
      await storeIdle(tester);
      await settleReal(tester, ticks: 15);
      if (rebuilds.rebuilds <= (allowTicking ? 100 : 0)) return;
    }
    fail('the app never went quiet: $summary');
  }

  /// Rebuilds caused by [action] and the [frames] 60 Hz frames after it
  /// (640 ms by default, past every transition it starts).
  Future<RebuildCounter> measure(
    WidgetTester tester,
    Future<void> Function() action, {
    int frames = 40,
    bool quiet = true,
  }) async {
    if (quiet) await settleQuiet(tester);
    reset();
    await action();
    for (var i = 0; i < frames; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 4)),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    return rebuilds;
  }

  /// A live workout, started from Today and minimised, as the user leaves it.
  Future<ActiveSessionController> minimisedWorkout(WidgetTester tester) async {
    await tab(tester, 0);
    final start = find.byKey(const Key('today-start'));
    await tester.ensureVisible(start);
    await settleReal(tester, ticks: 2);
    await tester.tap(start);
    for (
      var i = 0;
      i < 200 && find.byType(ActiveSessionScreen).evaluate().isEmpty;
      i++
    ) {
      await settleReal(tester, ticks: 1);
    }
    expect(find.byType(ActiveSessionScreen), findsOneWidget);
    await settleReal(tester, ticks: 10);
    // Back minimises the workout.
    appNavigatorKey.currentState!.pop();
    await settleReal(tester, ticks: 10);
    expect(find.byType(ActiveSessionScreen), findsNothing);
    return runtime.sessions.active!;
  }
}

void main() {
  testWidgets('switching to a visited tab rebuilds at most $_tabBudget', (
    tester,
  ) async {
    final app = _App();
    await app.open(tester);
    await app.visitAll(tester);
    for (final (from, to) in [(0, 2), (2, 1), (1, 3), (3, 4), (4, 0), (0, 1)]) {
      await app.tab(tester, from);
      final counted = await app.measure(tester, () async {
        await tester.tap(
          find.descendant(
            of: find.byType(WTabBar),
            matching: find.byKey(ValueKey('destination-$to')),
          ),
        );
      });
      expect(
        counted.rebuilds,
        lessThanOrEqualTo(_tabBudget),
        reason: 'tab $from to $to: ${app.summary}',
      );
    }
    await app.close(tester);
  });

  testWidgets('a workout notification while minimised rebuilds only the '
      'workout views', (tester) async {
    final app = _App();
    await app.open(tester);
    await app.visitAll(tester);
    final controller = await app.minimisedWorkout(tester);
    await app.tab(tester, 2);
    expect(find.byType(SessionIndicator), findsOneWidget);
    await app.settleQuiet(tester, allowTicking: true);
    // One frame with no time passing: the indicator's and the resume hero's
    // clocks tick once a second on their own.
    final counted = await app.measure(
      tester,
      () async {
        controller.markChanged();
        await tester.pump();
      },
      frames: 0,
      quiet: false,
    );
    for (final screen in [
      'AppShell',
      'TodayScreen',
      'ProgressScreen',
      'HistoryScreen',
      'PlanScreen',
      'ProfileScreen',
      'IndexedStack',
    ]) {
      expect(
        counted.rebuildsByType[screen],
        isNull,
        reason: '$screen rebuilt: ${app.summary}',
      );
    }
    expect(counted.rebuilds, lessThanOrEqualTo(80), reason: app.summary);
    await app.close(tester);
  });

  testWidgets('the workout indicator and the tab bar follow the workout and '
      'the tab', (tester) async {
    final app = _App();
    await app.open(tester);
    await app.visitAll(tester);
    bool selected(int index) => tester
        .widget<Semantics>(
          find
              .ancestor(
                of: find.byKey(ValueKey('destination-$index')),
                matching: find.byType(Semantics),
              )
              .first,
        )
        .properties
        .selected!;
    expect(find.byType(SessionIndicator), findsNothing);
    await app.minimisedWorkout(tester);
    // Today shows the resume hero instead of the indicator.
    expect(selected(0), isTrue);
    expect(find.byType(SessionIndicator), findsNothing);
    expect(find.text('Resume workout'), findsOneWidget);
    for (final index in [1, 2, 3, 4]) {
      await app.tab(tester, index);
      expect(selected(index), isTrue);
      expect(selected(0), isFalse);
      expect(find.byType(SessionIndicator), findsOneWidget, reason: '$index');
    }
    // Ending the workout removes the indicator and the resume hero.
    app.runtime.sessions.clear();
    await settleReal(tester, ticks: 10);
    expect(find.byType(SessionIndicator), findsNothing);
    await app.tab(tester, 0);
    expect(find.text('Resume workout'), findsNothing);
    expect(find.byKey(const Key('today-start')), findsOneWidget);
    await app.close(tester);
  });

  testWidgets('a rest setting rebuilds under $_settingBudget and starts no '
      'theme animation; an accent change still animates', (tester) async {
    final app = _App();
    await app.open(tester);
    await app.visitAll(tester);
    MaterialApp materialApp() =>
        tester.widget<MaterialApp>(find.byType(MaterialApp));
    final theme = materialApp().theme;
    final settings = app.runtime.settings;
    final counted = await app.measure(tester, () async {
      unawaited(
        settings.setRestCompoundSeconds(settings.restCompoundSeconds + 5),
      );
      await tester.pump();
      expect(tester.hasRunningAnimations, isFalse);
    });
    expect(counted.rebuilds, lessThan(_settingBudget), reason: app.summary);
    expect(identical(materialApp().theme, theme), isTrue);

    unawaited(settings.setAccent(const Color(0xFF3D7BFF)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.hasRunningAnimations, isTrue);
    expect(identical(materialApp().theme, theme), isFalse);
    await settleReal(tester, ticks: 10);
    await app.close(tester);
  });

  testWidgets('returning to a visited Progress section rebuilds at most '
      '$_sectionBudget in the frame it changes and leaves the other sections '
      'alone', (tester) async {
    final app = _App();
    await app.open(tester);
    await app.visitAll(tester);
    await app.tab(tester, 1);
    // Builds under each section's body, by the section's key.
    final bySection = <ProgressSection, int>{};
    const bodyKey = 'progress-section-body-';
    final previous = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      previous?.call(element, builtOnce);
      element.visitAncestorElements((ancestor) {
        final key = ancestor.widget.key;
        if (key is! ValueKey<String> || !key.value.startsWith(bodyKey)) {
          return true;
        }
        final section = ProgressSection.values.byName(
          key.value.substring(bodyKey.length),
        );
        bySection[section] = (bySection[section] ?? 0) + 1;
        return false;
      });
    };
    Future<void> tapSection(ProgressSection to) =>
        tester.tap(find.byKey(ValueKey('progress-section-${to.name}')));
    try {
      for (final (from, to) in [
        (ProgressSection.overview, ProgressSection.muscles),
        (ProgressSection.muscles, ProgressSection.exercise),
        (ProgressSection.exercise, ProgressSection.bodyweight),
        (ProgressSection.bodyweight, ProgressSection.overview),
      ]) {
        await app.section(tester, from);
        final change = await app.measure(
          tester,
          () => tapSection(to),
          frames: 1,
        );
        expect(
          change.rebuilds,
          lessThanOrEqualTo(_sectionBudget),
          reason: '${from.name} to ${to.name}, first frame: ${app.summary}',
        );

        await app.section(tester, from);
        final counted = await app.measure(tester, () {
          bySection.clear();
          return tapSection(to);
        });
        expect(
          counted.rebuilds,
          lessThanOrEqualTo(_sectionCeiling),
          reason: '${from.name} to ${to.name}: ${app.summary}',
        );
        for (final other in ProgressSection.values) {
          if (other == from || other == to) continue;
          expect(
            bySection[other],
            isNull,
            reason: '${from.name} to ${to.name} rebuilt ${other.name}',
          );
        }
      }
    } finally {
      debugOnRebuildDirtyWidget = previous;
    }
    await app.close(tester);
  });

  testWidgets('settings-driven labels follow on tabs the shell does not '
      'rebuild', (tester) async {
    final app = _App();
    await app.open(tester);
    await app.visitAll(tester);
    // Today's bodyweight tile and the Progress Bodyweight section (a kept
    // section the screen does not rebuild) show the chosen unit.
    final app0 = find.byType(MaterialApp);
    expect(find.text('kg'), findsWidgets);
    await app.tab(tester, 1);
    await app.section(tester, ProgressSection.bodyweight);
    expect(textWithAnyOf(app0, ['kg']), findsWidgets);
    unawaited(app.runtime.units.setUnit(Unit.lb));
    await settleReal(tester, ticks: 10);
    expect(textWithAnyOf(app0, ['kg']), findsNothing);
    expect(textWithAnyOf(app0, ['lb']), findsWidgets);
    await app.tab(tester, 0);
    expect(find.text('lb'), findsWidgets);
    expect(find.text('kg'), findsNothing);
    await app.tab(tester, 2);
    // Language: the tab bar and the visible tab follow.
    unawaited(app.runtime.settings.setLocaleOverride('de'));
    await settleReal(tester, ticks: 10);
    expect(find.text('Verlauf'), findsWidgets);
    unawaited(app.runtime.settings.setLocaleOverride(null));
    await settleReal(tester, ticks: 10);
    // The Plan toggle follows the muscle-target preference.
    await app.tab(tester, 3);
    final targets = find.text('Targets');
    final shown = targets.evaluate().isNotEmpty;
    unawaited(
      app.runtime.settings.setMuscleTargetsEnabled(
        !app.runtime.settings.muscleTargetsEnabled,
      ),
    );
    await settleReal(tester, ticks: 10);
    expect(targets.evaluate().isNotEmpty, !shown);
    await app.close(tester);
  });
}
