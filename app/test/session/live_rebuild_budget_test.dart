import 'dart:async';
import 'dart:io';

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/data/day_template_repository.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/domain/evidence.dart';
import 'package:alkion/main.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/session/active_session_screen.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/util/dates.dart';
import 'package:alkion/widgets/ruler_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import '../support/app_fonts.dart';
import '../support/screen_harness.dart';

// Rebuild budgets for the live workout screen in the real app (AlkionApp over
// a real runtime and store), on a realistic workout: seven exercises and 26
// sets, with ten earlier workouts behind them. Counts are element rebuilds;
// first builds (an element mounting) are not rebuilds.
//
// The budgets hold for the whole app: the live route and the tabs behind it.
// The rebuilds under ActiveSessionScreen are reported apart, with the owner
// each rebuild is charged to.

const _idleBudget = 20;
const _tickBudget = 50;
const _logBudget = 300;

/// Logging the last set of an exercise over all its frames. Past the frame
/// it is logged in (held to [_logBudget]), animations rebuild one small
/// builder each per frame: the chevrons of the finished exercise's fold and
/// the next one's (about 40 frames each; the folds themselves only relay
/// out), the one-shot entrance of the blocks the collapse brings into the
/// list's build range and of their sets (hidden in their collapsed blocks),
/// the toast in both the live and the covered shell scaffold, and the
/// confirmation line.
const _logCeiling = 450;

const _variants = [
  SyntheticVariant.standingPress,
  SyntheticVariant.curl,
  SyntheticVariant.seatedPress,
  SyntheticVariant.cableCurl,
  SyntheticVariant.preacherCurl,
  SyntheticVariant.machineCurl,
  SyntheticVariant.artworkBench,
];

/// One plan day of seven catalog exercises (five with a warm-up, 26 sets in
/// all) and ten earlier workouts of the same exercises.
Future<void> _seedTraining(LocalStore store, CatalogBundle bundle) async {
  final owned = [
    for (final variant in _variants)
      await seedCatalogExercise(store, bundle, variant),
  ];
  await DayTemplateRepository.local(store).saveDay(
    draft: DayDraft(
      name: 'Full',
      slots: [
        for (var i = 0; i < owned.length; i++)
          SlotDraft(
            exerciseId: owned[i].exercise.id,
            workSets: 3,
            warmupSets: i < 5 ? 1 : 0,
            catalog: owned[i].selection,
          ),
      ],
    ),
  );
  final workouts = WorkoutRepository.local(store);
  final now = DateTime.now();
  for (var i = 0; i < 10; i++) {
    final date = now.subtract(Duration(days: 2 + i * 3));
    final id = 'live-budget-$i';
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
    for (var e = 0; e < owned.length; e++) {
      final selection = owned[e].selection;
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
                        ? '${30 + e * 5 + (10 - i)}'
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
}

/// Rebuilds since the last [reset], all of them and those under the live
/// route, with the owners they are charged to and the most rebuilt types
/// for a failure message.
final class _Counts {
  int all = 0, live = 0;
  final _byType = <String, int>{};
  final _byOwner = <String, int>{};
  final _built = Expando<bool>('live-budget-built');
  RebuildDirtyWidgetCallback? _previous;

  void install() {
    _previous = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = _onBuild;
  }

  void uninstall() => debugOnRebuildDirtyWidget = _previous;

  void reset() {
    all = live = 0;
    _byType.clear();
    _byOwner.clear();
  }

  void _onBuild(Element element, bool builtOnce) {
    _previous?.call(element, builtOnce);
    if (_built[element] != true) {
      _built[element] = true;
      return;
    }
    all++;
    var onLiveRoute = false;
    element.visitAncestorElements((ancestor) {
      if (ancestor.widget is ActiveSessionScreen) onLiveRoute = true;
      return !onLiveRoute;
    });
    if (onLiveRoute) live++;
    final type = '${onLiveRoute ? '' : 'behind:'}${element.widget.runtimeType}';
    _byType[type] = (_byType[type] ?? 0) + 1;
    final owner = '${onLiveRoute ? '' : 'behind:'}${_ownerOf(element)}';
    _byOwner[owner] = (_byOwner[owner] ?? 0) + 1;
  }

  /// The nearest of [_owners] at or above [element], or its own type.
  static String _ownerOf(Element element) {
    String name(Widget w) => w.runtimeType.toString().split('<').first;
    final own = name(element.widget);
    if (_owners.contains(own)) return own;
    String? found;
    element.visitAncestorElements((ancestor) {
      final n = name(ancestor.widget);
      if (_owners.contains(n)) found = n;
      return found == null && ancestor.widget is! ActiveSessionScreen;
    });
    return found ?? 'other:$own';
  }

  /// The app's widgets a rebuild is charged to.
  static const _owners = {
    'Reveal',
    'Fold',
    'SetLine',
    'LiveSetCard',
    'ExerciseBlock',
    'SessionHeader',
    'LogSetBar',
    'ConfirmedSetFeedback',
    'SnackBar',
    'RulerPicker',
    'CatalogSetValuesEditor',
    'TodayScreen',
  };

  ({int all, int live, String summary}) get snapshot {
    final entries = _byType.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final owners = _byOwner.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return (
      all: all,
      live: live,
      summary:
          'live route $live, whole app $all; by owner: '
          '${owners.map((e) => '${e.key}: ${e.value}').join(', ')}; top: '
          '${entries.take(16).map((e) => '${e.key}: ${e.value}').join(', ')}',
    );
  }
}

/// The real app over a seeded disposable store, at the owner's phone size.
final class _App {
  late Directory _temp;
  late AlkionRuntime runtime;
  final counts = _Counts();

  /// The live screen's clock; [idleSecond] moves it.
  DateTime now = DateTime.now();

  Future<void> open(WidgetTester tester) async {
    setPhone(tester, width: 420, height: 933);
    ActiveSessionScreen.clock = () => now;
    addTearDown(() => ActiveSessionScreen.clock = DateTime.now);
    await tester.runAsync(() async {
      await initializeDateFormatting();
      await preloadAppFonts();
      _temp = await Directory.systemTemp.createTemp('alkion-live-budget-');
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
        artwork: true,
        targetGroups: syntheticTargetGroups,
        secondaryGroups: syntheticSecondaryGroups,
      );
      runtime = await AlkionRuntime.open(
        Directory('${_temp.path}/dev.animusstudio.alkion.dev'),
        catalogBundle: bundle,
      );
      await _seedTraining(runtime.store, bundle);
    });
    counts.install();
    addTearDown(counts.uninstall);
    await tester.pumpWidget(
      AlkionApp(
        runtime: runtime,
        databaseOverride: RealZoneDatabase(runtime.store, Zone.current),
      ),
    );
    await settleReal(tester, ticks: 20);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await settleReal(tester, ticks: 5);
    final active = runtime.sessions.active;
    // The workout's draft writes ran in the test's fake zone, so the close
    // that joins them runs there too, pumped while the store answers.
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

  /// Starts the day from Today and waits for the live screen. Seven
  /// exercises take many store round trips, each answered between frames.
  Future<ActiveSessionController> startWorkout(WidgetTester tester) async {
    final start = find.byKey(const Key('today-start'));
    for (var i = 0; i < 100 && start.evaluate().isEmpty; i++) {
      await settleReal(tester, ticks: 1);
    }
    await tester.ensureVisible(start);
    await settleReal(tester, ticks: 2);
    await tester.tap(start);
    for (
      var i = 0;
      i < 1500 && find.byType(ActiveSessionScreen).evaluate().isEmpty;
      i++
    ) {
      await settleReal(tester, ticks: 1);
    }
    expect(find.byType(ActiveSessionScreen), findsOneWidget);
    await settleReal(tester, ticks: 20);
    final controller = runtime.sessions.active!;
    expect(controller.draft.blocks, hasLength(7));
    expect(
      controller.draft.blocks.fold<int>(0, (n, b) => n + b.allSets.length),
      26,
    );
    return controller;
  }

  /// Pumps until a stretch of frames rebuilds no more than a few clock
  /// ticks would, so late reads and animations from earlier steps are not
  /// counted.
  Future<void> settleQuiet(WidgetTester tester) async {
    for (var i = 0; i < 40; i++) {
      counts.reset();
      await settleReal(tester, ticks: 15);
      if (counts.all <= 100) return;
    }
    fail('the app never went quiet: ${counts.snapshot.summary}');
  }

  /// Rebuilds caused by [action] and the [frames] 60 Hz frames after it,
  /// and those of the first of them alone.
  Future<
    ({
      ({int all, int live, String summary}) first,
      ({int all, int live, String summary}) total,
    })
  >
  measure(
    WidgetTester tester,
    FutureOr<void> Function() action, {
    int frames = 40,
  }) async {
    await settleQuiet(tester);
    counts.reset();
    await action();
    late ({int all, int live, String summary}) first;
    for (var i = 0; i < frames; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 4)),
      );
      await tester.pump(const Duration(milliseconds: 16));
      if (i == 0) first = counts.snapshot;
    }
    return (first: first, total: counts.snapshot);
  }

  /// Rebuilds over one second with nothing touched: the clock moves one
  /// second and four quarter-second frames let the screen's one-second
  /// ticker fire exactly once.
  Future<({int all, int live, String summary})> idleSecond(
    WidgetTester tester,
  ) async {
    now = DateTime.now();
    await settleQuiet(tester);
    counts.reset();
    now = now.add(const Duration(seconds: 1));
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 4)),
      );
      await tester.pump(const Duration(milliseconds: 250));
    }
    return counts.snapshot;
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

void main() {
  testWidgets('a live workout stays within its rebuild budgets on a '
      'realistic workout', (tester) async {
    final app = _App();
    await app.open(tester);
    final controller = await app.startWorkout(tester);

    // Log the warm-up and the first working set, so the rest row, its
    // countdown and its Next line show.
    for (var i = 0; i < 2; i++) {
      _fillLive(controller);
      await settleReal(tester, ticks: 2);
      await tester.tap(find.byKey(const Key('log-set-bar')));
      await settleReal(tester, ticks: 10);
    }
    expect(controller.resting, isTrue);

    final idle = await app.idleSecond(tester);

    // One value crossing of the live set's load ruler, as a drag reports it.
    final tick = (await app.measure(tester, () {
      final ruler = tester.widget<RulerPicker>(
        find.byKey(const ValueKey('catalog-ruler-reported_load')),
      );
      ruler.onChanged(ruler.value + 1);
    }, frames: 5)).total;

    // The second working set: the next set is in the same exercise.
    _fillLive(controller);
    final logged = (await app.measure(tester, () async {
      await tester.tap(find.byKey(const Key('log-set-bar')));
    })).total;
    // The last set of the exercise: it collapses and the next one opens.
    _fillLive(controller);
    final first = controller.draft.blocks.first;
    final lastOfBlock = await app.measure(tester, () async {
      await tester.tap(find.byKey(const Key('log-set-bar')));
    });
    expect(first.allSets.every((s) => s.done), isTrue);
    expect(identical(controller.liveSet!.block, first), isFalse);

    debugPrint('idle second: ${idle.summary}');
    debugPrint('ruler tick: ${tick.summary}');
    debugPrint('logged set: ${logged.summary}');
    debugPrint(
      'logged last set of an exercise, first frame: '
      '${lastOfBlock.first.summary}',
    );
    debugPrint(
      'logged last set of an exercise, all frames: '
      '${lastOfBlock.total.summary}',
    );
    expect(idle.all, lessThanOrEqualTo(_idleBudget), reason: idle.summary);
    expect(tick.all, lessThanOrEqualTo(_tickBudget), reason: tick.summary);
    expect(logged.all, lessThanOrEqualTo(_logBudget), reason: logged.summary);
    expect(
      lastOfBlock.first.all,
      lessThanOrEqualTo(_logBudget),
      reason: lastOfBlock.first.summary,
    );
    expect(
      lastOfBlock.total.all,
      lessThanOrEqualTo(_logCeiling),
      reason: lastOfBlock.total.summary,
    );
    await app.close(tester);
  });
}
