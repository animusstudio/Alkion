import 'dart:async';
import 'dart:io';

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/data/bodyweight_repository.dart';
import 'package:alkion/data/day_template_repository.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/domain/evidence.dart';
import 'package:alkion/main.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/session/active_session_screen.dart';
import 'package:alkion/shell/app_shell.dart';
import 'package:alkion/shell/session_indicator.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/shell/w_tab_bar.dart';
import 'package:alkion/ui/progress_screen.dart';
import 'package:alkion/ui/character_body.dart';
import 'package:alkion/ui/today_screen.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:alkion/util/dates.dart';
import 'package:alkion/widgets/ruler_picker.dart';
import 'package:alkion/widgets/volume_bars.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import '../support/app_fonts.dart';
import '../support/pump_until.dart' show pumpUntil;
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

/// The fixed time the app and the seeded training read (a Wednesday, midday),
/// so no run crosses midnight or a week boundary.
final _now = DateTime(2026, 12, 9, 12);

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
  final now = _now;
  // Oldest first, so each workout's rising top load is a stored PR.
  for (var i = 29; i >= 0; i--) {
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
    AppShell.clock = () => _now;
    addTearDown(() => AppShell.clock = null);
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

/// Gives the live set its required measurements where it has none, as the
/// rulers would.
void _fillLive(ActiveSessionController controller) {
  final set = controller.liveSet!.set;
  for (final key in set.catalog!.selection.profile.requiredMetrics) {
    if (set.catalog!.metrics[key]?.state == ValueState.valid) continue;
    controller.updateCatalogMetric(set, key, key == 'repetitions' ? '8' : '40');
  }
}

/// The text of every line under the first widget of [type] (a private one).
String _textsOf(WidgetTester tester, String type) {
  final first = find
      .byWidgetPredicate((w) => w.runtimeType.toString() == type)
      .first;
  final texts = find.descendant(of: first, matching: find.byType(Text));
  return [
    for (final text in tester.widgetList<Text>(texts))
      text.data ?? text.textSpan!.toPlainText(),
  ].join(' | ');
}

/// The workout's done sets Today's weekly volume shows, over all its rows.
int _weeklyLive(WidgetTester tester) =>
    (tester.widget<VolumeBars>(find.byType(VolumeBars)).live ?? const []).fold(
      0,
      (n, row) => n + row.live,
    );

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
      debugPrint('tab $from to $to: ${counted.rebuilds} rebuilds');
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
        // A rest reconciled from a notification tap, as the owner applies it.
        controller.setRestRaw(DateTime.now(), 90);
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
    debugPrint('notification: ${counted.rebuilds} rebuilds');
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
    // On Today wherever its list is scrolled (starting a workout scrolls it).
    Finder onToday(Finder finder) => find.descendant(
      of: find.byType(TodayScreen),
      matching: finder,
      skipOffstage: false,
    );
    final resume = onToday(find.text('Resume workout', skipOffstage: false));
    expect(find.byType(SessionIndicator), findsNothing);
    await app.minimisedWorkout(tester);
    // Today shows the resume hero instead of the indicator.
    expect(selected(0), isTrue);
    expect(find.byType(SessionIndicator), findsNothing);
    expect(resume, findsOneWidget);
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
    expect(resume, findsNothing);
    expect(
      onToday(find.byKey(const Key('today-start'), skipOffstage: false)),
      findsOneWidget,
    );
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
        debugPrint(
          '${from.name} to ${to.name}: ${change.rebuilds} rebuilds in the '
          'change frame',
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
    bool only(String unit, String other, Finder Function(String) shows) =>
        shows(unit).evaluate().isNotEmpty && shows(other).evaluate().isEmpty;
    Finder inApp(String unit) => textWithAnyOf(app0, [unit]);
    // The tile holds a dash without a unit until the store answers.
    await pumpUntil(
      tester,
      () => only('kg', 'lb', find.text),
      reason: 'the bodyweight in kg on Today',
    );
    await app.tab(tester, 1);
    await app.section(tester, ProgressSection.bodyweight);
    await pumpUntil(
      tester,
      () => inApp('kg').evaluate().isNotEmpty,
      reason: 'kg in the Bodyweight section',
    );
    unawaited(app.runtime.units.setUnit(Unit.lb));
    await pumpUntil(
      tester,
      () => only('lb', 'kg', inApp),
      reason: 'the Bodyweight section in lb',
    );
    await app.tab(tester, 0);
    await pumpUntil(
      tester,
      () => only('lb', 'kg', find.text),
      reason: 'the bodyweight in lb on Today',
    );
    await app.tab(tester, 2);
    // Language: the tab bar and the visible tab follow.
    unawaited(app.runtime.settings.setLocaleOverride('de'));
    await pumpUntil(
      tester,
      () => find.text('Verlauf').evaluate().isNotEmpty,
      reason: 'the tab bar in German',
    );
    unawaited(app.runtime.settings.setLocaleOverride(null));
    await pumpUntil(
      tester,
      () => find.text('Verlauf').evaluate().isEmpty,
      reason: 'the tab bar in English again',
    );
    // The Plan toggle follows the muscle-target preference.
    await app.tab(tester, 3);
    final targets = find.text('Targets');
    final shown = targets.evaluate().isNotEmpty;
    unawaited(
      app.runtime.settings.setMuscleTargetsEnabled(
        !app.runtime.settings.muscleTargetsEnabled,
      ),
    );
    await pumpUntil(
      tester,
      () => targets.evaluate().isNotEmpty != shown,
      reason: 'the Plan toggle to follow the preference',
    );
    await app.close(tester);
  });

  testWidgets('no body view lives under the live workout; Today makes one '
      'when it shows again', (tester) async {
    final app = _App();
    await app.open(tester);
    setPhone(tester, width: 420, height: 2600);
    final bodies = find.byType(CharacterBody, skipOffstage: false);
    Finder resume() => find.text('Resume workout', skipOffstage: false);
    final start = find.byKey(const Key('today-start'));
    await settleUntilFound(tester, start, where: 'Today');
    await settleReal(tester, ticks: 10);
    expect(bodies, findsOneWidget);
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
    await settleReal(tester, ticks: 10);
    // The hero is there under the route, without its figure.
    expect(resume(), findsOneWidget);
    expect(bodies, findsNothing);

    // Twice: the first time the hero was never on screen before.
    for (var i = 0; i < 2; i++) {
      appNavigatorKey.currentState!.pop();
      await settleReal(tester, ticks: 10);
      expect(bodies, findsOneWidget);
      final top = tester.getTopLeft(resume()).dy;
      await tester.tap(resume());
      await settleReal(tester, ticks: 10);
      expect(find.byType(ActiveSessionScreen), findsOneWidget);
      expect(bodies, findsNothing);
      expect(tester.getTopLeft(resume()).dy, top);
    }
    appNavigatorKey.currentState!.pop();
    await settleReal(tester, ticks: 10);
    // Another tab hides Today: its body goes too.
    await app.tab(tester, 4);
    expect(bodies, findsNothing);
    await app.close(tester);
  });

  testWidgets('Today follows nothing while the live workout covers it and is '
      'current on the first frame it shows again', (tester) async {
    final app = _App();
    await app.open(tester);
    // Tall enough that Today builds every section.
    setPhone(tester, width: 420, height: 2600);
    await app.visitAll(tester);
    await app.settleQuiet(tester);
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
    final controller = app.runtime.sessions.active!;
    // Minimised once, so Today shows the resume hero, then opened again.
    appNavigatorKey.currentState!.pop();
    await settleReal(tester, ticks: 10);
    final heroBefore = _textsOf(tester, '_ResumeHero');
    expect(heroBefore, isNotEmpty);
    final liveBefore = _weeklyLive(tester);
    await tester.tap(find.text('Resume workout'));
    await settleReal(tester, ticks: 10);
    expect(find.byType(ActiveSessionScreen), findsOneWidget);

    // An idle second: the live clock ticks; Today's does not.
    await app.settleQuiet(tester, allowTicking: true);
    app.reset();
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 4)),
      );
      await tester.pump(const Duration(milliseconds: 250));
    }
    expect(app.owners['TodayScreen'], isNull, reason: app.summary);

    // A ruler tick changes the workout; Today's weekly volume does not follow.
    await app.measure(tester, () async {
      final ruler = tester.widget<RulerPicker>(
        find.byKey(const ValueKey('catalog-ruler-reported_load')),
      );
      ruler.onChanged(ruler.value + 1);
    }, frames: 5);
    expect(app.owners['TodayScreen'], isNull, reason: app.summary);

    // The warm-up and the first working set, logged while covered.
    for (var i = 0; i < 2; i++) {
      _fillLive(controller);
      await settleReal(tester, ticks: 2);
      await tester.tap(find.byKey(const Key('log-set-bar')));
      await settleReal(tester, ticks: 10);
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 1100)),
    );

    // Minimised: the first frame shows the current hero and volume.
    appNavigatorKey.currentState!.pop();
    await tester.pump();
    expect(_textsOf(tester, '_ResumeHero'), isNot(heroBefore));
    final liveShown = _weeklyLive(tester);
    expect(liveShown, greaterThan(liveBefore));
    await settleReal(tester, ticks: 10);
    expect(_weeklyLive(tester), liveShown);

    // Shown again, Today follows the workout again: a set logged without
    // the live screen, as a notification action would, shows in the weekly
    // volume on the next frame.
    _fillLive(controller);
    expect(controller.logLivePart(showRir: false), isNotNull);
    await tester.pump();
    expect(_weeklyLive(tester), greaterThan(liveShown));
    await settleReal(tester, ticks: 10);
    await app.close(tester);
  });
}
