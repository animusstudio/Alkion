import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/data/active_session_draft.dart';
import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/day_template_repository.dart';
import 'package:alkion/data/exercise_repository.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/domain/local_action.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/session/active_session_screen.dart';
import 'package:alkion/session/session_manager.dart';
import 'package:alkion/shell/session_launcher.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/util/error_message.dart';
import 'package:alkion/util/prescription_format.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../catalog/muscle_fixture.dart';
import '../support/app_fonts.dart';
import '../support/finished_catalog_workout.dart';
import '../support/screen_harness.dart';
import '../support/store_call_counter.dart';

// Starting a workout from a plan day: at most five store calls and no write
// before the live screen opens, and the started workout is the one the
// build made before the upgrade of an older selection moved after the
// screen opened (its slots, loads and selections field by field). The
// launch gate still refuses a second start while the first is in flight.
// Synthetic catalogs, fixed dates and disposable stores only.

/// Today's build, kept as the reference the launcher's workout must equal:
/// each slot's exercise, the upgrade of an older selection committed before
/// any block is built, then each block's load reference and dependencies.
/// Run after the launcher's start on the same store it sees the upgrade
/// that start committed, exactly as the build that committed it did.
Future<List<BlockState>> referenceBuild(
  DayTemplate template,
  LocalDatabase db, {
  CatalogBundle? currentBundle,
}) async {
  final exerciseRepo = ExerciseRepository.local(db);
  final sessionRepo = SessionRepository.local(db);
  final prescriptions = <ResolvedSlot>[];
  final originSlotIds = <String?>[];
  final originSlotRevisions = <int?>[];
  final selections = <CatalogSelectionEvidence?>[];
  final catalogTargets = <Map<String, CatalogMetricEvidence>>[];
  final authoredRepRanges = <RepPair?>[];
  for (final slot in template.slots) {
    final exercise = await exerciseRepo.byId(slot.exerciseId);
    if (exercise == null) continue;
    prescriptions.add(
      slot.catalog == null
          ? resolveFreshPrescription(slot, exercise)
          : resolveSlot(slot, exercise),
    );
    originSlotIds.add(slot.id);
    originSlotRevisions.add(slot.localRevision);
    selections.add(slot.catalog);
    catalogTargets.add(slot.catalogTargets);
    authoredRepRanges.add(authoredRepRangeFor(slot, exercise));
  }
  if (currentBundle != null) {
    final repository = CatalogExecutionRepository.local(db);
    final resolutions = await repository.resolveMuscles(
      [
        for (final selection in selections)
          if (selection != null) selection,
      ],
      currentBundle: currentBundle,
      currentAssessment: true,
    );
    final upgraded = <String, CatalogSelectionEvidence>{};
    for (var i = 0; i < selections.length; i++) {
      final selection = selections[i];
      if (selection == null ||
          resolutions[selection.muscleResolutionKey]?.profile == null) {
        continue;
      }
      if (selection.bundleDigest == currentBundle.digest) continue;
      var frozen = upgraded[selection.muscleResolutionKey];
      if (frozen == null) {
        final owned = await repository.commitPrepared(
          await repository.prepareSelection(
            bundle: currentBundle,
            variantId: selection.variantId,
            setupId: selection.contextId,
            catalogNamespace: selection.catalogNamespace,
            displayLabel: selection.displayLabel,
          ),
        );
        frozen = owned.selection;
        upgraded[selection.muscleResolutionKey] = frozen;
      }
      selections[i] = frozen;
    }
  }
  final blocks = <BlockState>[];
  for (var i = 0; i < prescriptions.length; i++) {
    final resolved = prescriptions[i];
    if (selections[i] case final selection?) {
      final reference = await sessionRepo.catalogLoadReference(
        selection,
        includeLastSets: true,
      );
      final dependencies = await CatalogExecutionRepository.local(
        db,
      ).dependenciesForSelection(selection);
      final block = buildCatalogBlock(
        resolved: resolved,
        selection: selection,
        targets: catalogTargets[i],
        repRange: authoredRepRanges[i],
        originSlotId: originSlotIds[i],
        originSlotRevision: originSlotRevisions[i],
        reference: reference,
      );
      block.catalogDependencies.addAll(dependencies);
      blocks.add(block);
      continue;
    }
    final reference = await sessionRepo.lastTopSetEvidence(
      resolved.exercise.id,
    );
    final block = buildBlock(
      resolved: resolved,
      repRange: authoredRepRanges[i],
      lastTopKg: reference.value?.weight,
      originSlotId: originSlotIds[i],
      originSlotRevision: originSlotRevisions[i],
    );
    block.bestKg = await sessionRepo.bestTopSet(resolved.exercise.id);
    block.lastTop = reference.value;
    block.lastTopUnavailable = reference.unavailable;
    blocks.add(block);
  }
  expandOnlyFirst(blocks);
  return blocks;
}

/// [block] as its draft keeps it, without the ids each build draws anew.
Object? comparable(BlockState block) {
  final json = jsonDecode(jsonEncode(block.toJson())) as Map<String, dynamic>;
  json.remove('blockId');
  for (final key in ['warmupSets', 'workingSets']) {
    for (final set in json[key] as List) {
      (set as Map).remove('id');
    }
  }
  return json;
}

/// The variants of the seeded day, one slot each.
const _variants = [
  SyntheticVariant.standingPress,
  SyntheticVariant.curl,
  SyntheticVariant.preacherCurl,
  SyntheticVariant.cableCurl,
  SyntheticVariant.machineCurl,
  SyntheticVariant.seatedPress,
];

/// Six catalog exercises and a custom one on one plan day, and earlier
/// workouts on four of them so their blocks prefill; then one more custom
/// exercise with no workout (a non-catalog slot would be refused).
Future<void> seedFullDay(FixtureDatabase d, CatalogBundle bundle) async {
  final owned = [
    for (final variant in _variants)
      await seedCatalogExercise(d, bundle, variant),
    await seedCustomExercise(d, bundle, 'Synthetic band row'),
  ];
  final plain = await seedCustomExercise(d, bundle, 'Synthetic plain lift');
  await finishCatalogWorkout(d, 'week-1', DateTime(2026, 12, 1), [
    (owned[0], '40', '8', false),
    (owned[0], '42.5', '6', false),
    (owned[1], '12', '10', false),
    (owned[6], '30', '12', false),
  ]);
  await finishCatalogWorkout(d, 'week-2', DateTime(2026, 12, 8), [
    (owned[0], '20', '10', true),
    (owned[0], '45', '8', false),
    (owned[2], '14', '10', false),
    (owned[2], '16', '8', false),
  ]);
  await DayTemplateRepository.local(d).saveDay(
    draft: DayDraft(
      name: 'Synthetic full',
      slots: [
        for (final (i, o) in owned.indexed)
          SlotDraft(
            exerciseId: o.exercise.id,
            workSets: 3,
            warmupSets: i.isEven ? 1 : 0,
            catalog: o.selection,
          ),
        SlotDraft(
          exerciseId: plain.exercise.id,
          workSets: 2,
          warmupSets: 1,
          catalog: plain.selection,
        ),
      ],
    ),
  );
}

/// One slot on the single variant of [old], with an earlier workout logged
/// under that selection; the store's context is still at [old].
Future<void> seedOlderDay(FixtureDatabase d, SyntheticMuscleCatalog old) async {
  final repo = CatalogExecutionRepository.local(d);
  final owned = await repo.commitPrepared(
    await repo.prepareSelection(
      bundle: old.load(),
      variantId: SyntheticMuscleCatalog.variantId,
      displayLabel: 'Synthetic curl',
      resistanceSource: 'external',
      loadConvention: 'reported_mass',
    ),
  );
  await finishCatalogWorkout(d, 'older', DateTime(2026, 12, 8), [
    (owned, '14', '10', false),
    (owned, '16', '8', false),
  ]);
  await DayTemplateRepository.local(d).saveDay(
    draft: DayDraft(
      name: 'Synthetic older',
      slots: [
        SlotDraft(
          exerciseId: owned.exercise.id,
          workSets: 2,
          warmupSets: 1,
          catalog: owned.selection,
        ),
      ],
    ),
  );
}

/// Forwards to [inner] but fails every catalog definition and setup action,
/// as a store refusing the selection upgrade would; workouts still commit.
final class _FailingCatalogActions implements LocalDatabase {
  _FailingCatalogActions(this.inner);
  final LocalDatabase inner;
  static const failure = StoreException('synthetic_upgrade_refused');

  @override
  String get profileId => inner.profileId;

  @override
  StoreToken get token => inner.token;

  @override
  Future<LocalActionResult> apply(
    LocalAction action,
    Future<Object?> Function(LocalTransaction tx) mutate, {
    StoreToken? expected,
  }) => switch (action.action) {
    LocalActionKind.catalogDefinitionCreate ||
    LocalActionKind.catalogContextCreate ||
    LocalActionKind.catalogContextRename => Future.error(failure),
    _ => inner.apply(action, mutate, expected: expected),
  };

  @override
  Future<List<Map<String, dynamic>>> getAll(
    String sql, [
    List<Object?> parameters = const [],
  ]) => inner.getAll(sql, parameters);

  @override
  Future<Map<String, dynamic>> get(
    String sql, [
    List<Object?> parameters = const [],
  ]) => inner.get(sql, parameters);

  @override
  Future<Map<String, dynamic>?> getOptional(
    String sql, [
    List<Object?> parameters = const [],
  ]) => inner.getOptional(sql, parameters);

  @override
  Stream<List<Map<String, dynamic>>> watch(
    String sql, {
    List<Object?> parameters = const [],
  }) => inner.watch(sql, parameters: parameters);

  @override
  Future<T> readTransaction<T>(
    Future<T> Function(LocalRead tx) callback, {
    StoreToken? expected,
  }) => inner.readTransaction(callback, expected: expected);

  @override
  Future<T> writeTransaction<T>(
    Future<T> Function(LocalTransaction tx) callback, {
    StoreToken? expected,
  }) => inner.writeTransaction(callback, expected: expected);
}

/// A start button over [harness]'s store, counted by [counter], with a
/// manager whose drafts go through the same counter. With
/// [failCatalogActions] the store refuses catalog definition and setup
/// actions.
final class _Launch {
  _Launch(this.harness, {this.failCatalogActions = false});
  final ScreenHarness harness;
  final bool failCatalogActions;
  late StoreCallCounter counter;
  late SessionManager manager;
  late DayTemplate day;

  /// Store calls counted when the manager registered the workout and at
  /// the end of the live screen's first frame. Writes are every write
  /// transaction, domain actions only the applied ones: the draft save that
  /// precedes registration (plan D4) is a write but no domain action.
  int? atRegister, actionsAtRegister, atScreen, writesAtScreen, actionsAtScreen;

  /// Every store call in order, with `register` where the manager took the
  /// workout and `screen` after the live screen's first frame.
  final events = <String>[];

  int get _actions => counter.calls.entries
      .where((e) => e.key.startsWith('apply '))
      .fold(0, (n, e) => n + e.value);

  Future<void> mount(WidgetTester tester, {int starts = 1}) async {
    counter = StoreCallCounter(
      failCatalogActions
          ? _FailingCatalogActions(harness.database)
          : harness.database,
      log: events,
    );
    await tester.runAsync(() async {
      manager = SessionManager(draftStore: DraftStore.local(counter));
      day = (await DayTemplateRepository.local(
        harness.database,
      ).watchDays().first).single;
    });
    manager.addListener(() {
      if (manager.hasActive && atRegister == null) {
        atRegister = counter.total;
        actionsAtRegister = _actions;
        events.add('register');
      }
    });
    // Runs after each frame's build, layout and paint.
    var noting = true;
    addTearDown(() => noting = false);
    tester.binding.addPersistentFrameCallback((_) {
      if (!noting || atScreen != null) return;
      if (find.byType(ActiveSessionScreen).evaluate().isEmpty) return;
      atScreen = counter.total;
      writesAtScreen = counter.writeTransactions;
      actionsAtScreen = _actions;
      events.add('screen');
    });
    addTearDown(() => manager.active?.dispose());
    addTearDown(manager.dispose);
    await tester.pumpWidget(
      harness.wrap(
        Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () {
                for (var i = 0; i < starts; i++) {
                  unawaited(startSession(context, template: day));
                }
              },
              child: const Text('Start'),
            ),
          ),
        ),
        extra: [
          Provider<LocalDatabase>.value(value: counter),
          ChangeNotifierProvider<SessionManager>.value(value: manager),
        ],
      ),
    );
    await settleReal(tester, ticks: 3);
  }

  /// Taps Start and pumps until the live screen has drawn its first frame.
  Future<void> start(WidgetTester tester) async {
    counter.reset();
    events.clear();
    atRegister = actionsAtRegister = null;
    atScreen = writesAtScreen = actionsAtScreen = null;
    await tester.tap(find.text('Start'));
    for (var i = 0; i < 400 && atScreen == null; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
      await tester.pump(const Duration(milliseconds: 1));
    }
    expect(find.byType(ActiveSessionScreen), findsOneWidget);
    expect(atScreen, isNotNull);
  }

  /// Before the live screen's first frame, nothing was written but the
  /// draft save that precedes registration, and after registration the
  /// store was asked nothing at all.
  void expectOnlyDraftWrite() {
    expect(actionsAtRegister, 0, reason: counter.summary());
    expect(actionsAtScreen, 0, reason: counter.summary());
    expect(writesAtScreen, lessThanOrEqualTo(1), reason: counter.summary());
    final register = events.indexOf('register');
    final screen = events.indexOf('screen');
    expect(register, isNonNegative, reason: '$events');
    expect(screen, greaterThan(register), reason: '$events');
    expect(events.sublist(register + 1, screen), isEmpty, reason: '$events');
    expect(atScreen, atRegister);
  }

  /// Waits until the store has answered everything asked of it so far.
  Future<void> storeIdle(WidgetTester tester) async {
    for (var round = 0; round < 3; round++) {
      await settleReal(tester, ticks: 10);
      var done = false;
      unawaited(
        harness.database
            .readTransaction((_) async {})
            .whenComplete(() => done = true),
      );
      for (var i = 0; i < 400 && !done; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(done, isTrue, reason: 'the store answered');
    }
  }

  Future<void> discard(WidgetTester tester) async {
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await settleReal(tester, ticks: 10);
    await tester.runAsync(() => manager.active!.discard());
    await settleReal(tester, ticks: 3);
  }
}

void main() {
  setUpAll(preloadAppFonts);
  final harness = ScreenHarness();
  tearDown(harness.close);

  testWidgets('a start makes at most five store calls, writes nothing before '
      'the live screen and builds the same workout', (tester) async {
    final bundle = syntheticCatalogBundle();
    await harness.open(
      tester,
      catalog: bundle,
      seed: (d) => seedFullDay(d, bundle),
    );
    final launch = _Launch(harness);
    await launch.mount(tester);
    await launch.start(tester);
    expect(
      launch.atRegister,
      lessThanOrEqualTo(5),
      reason: launch.counter.summary(),
    );
    launch.expectOnlyDraftWrite();
    await launch.storeIdle(tester);

    final controller = launch.manager.active!;
    late List<BlockState> expected;
    await tester.runAsync(() async {
      expected = await referenceBuild(
        launch.day,
        harness.database,
        currentBundle: bundle,
      );
    });
    final blocks = controller.draft.blocks;
    expect(blocks, hasLength(8));
    expect(blocks.map(comparable).toList(), expected.map(comparable).toList());
    expect(
      [for (final b in blocks) controller.originSlotIdFor(b)],
      [for (final s in launch.day.slots) s.id],
    );
    expect(controller.draft.templateId, launch.day.id);
    expect(controller.draft.name, launch.day.name);
    // The seeded loads reached the blocks.
    expect(blocks.first.lastTop, isNotNull);
    expect(blocks.first.catalogDependencies, isNotEmpty);
    await launch.discard(tester);
    await harness.unmount(tester);
  });

  for (final reduced in [false, true]) {
    testWidgets('an older selection is upgraded after the live screen opens, '
        'and the workout ends as the build that upgraded first'
        '${reduced ? ' (reduced motion)' : ''}', (tester) async {
      if (reduced) {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            FakeAccessibilityFeatures.allOn;
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
      }
      final old = SyntheticMuscleCatalog();
      final current = SyntheticMuscleCatalog(previous: old, role: 'secondary');
      final bundle = current.load();
      await harness.open(
        tester,
        catalog: bundle,
        seed: (d) => seedOlderDay(d, old),
      );
      final launch = _Launch(harness);
      await launch.mount(tester);
      await launch.start(tester);
      expect(
        launch.atRegister,
        lessThanOrEqualTo(5),
        reason: launch.counter.summary(),
      );
      launch.expectOnlyDraftWrite();
      if (!reduced) {
        // While the screen's opening transition runs, the upgrade waits.
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(launch.counter.total, launch.atScreen, reason: 'mid-transition');
        expect(launch.counter.writeTransactions, launch.writesAtScreen);
      }
      await launch.storeIdle(tester);
      expect(
        launch.counter.calls.keys.where((k) => k.startsWith('apply catalog')),
        isNotEmpty,
        reason: 'the upgrade committed: ${launch.counter.summary()}',
      );
      final screen = launch.events.indexOf('screen');
      expect(
        launch.events.indexWhere((e) => e.startsWith('apply catalog')),
        greaterThan(screen),
        reason: '${launch.events}',
      );
      final controller = launch.manager.active!;
      final block = controller.draft.blocks.single;
      expect(block.catalogSelection!.bundleDigest, bundle.digest);
      late List<BlockState> expected;
      await tester.runAsync(() async {
        expected = await referenceBuild(
          launch.day,
          harness.database,
          currentBundle: bundle,
        );
      });
      expect(comparable(block), comparable(expected.single));

      // The next start finds the context current: still no write.
      await launch.discard(tester);
      await launch.start(tester);
      expect(launch.atRegister, lessThanOrEqualTo(5));
      launch.expectOnlyDraftWrite();
      await launch.storeIdle(tester);
      expect(
        launch.counter.calls.keys.where((k) => k.startsWith('apply catalog')),
        isEmpty,
        reason: launch.counter.summary(),
      );
      expect(
        comparable(launch.manager.active!.draft.blocks.single),
        comparable(expected.single),
      );
      await launch.discard(tester);
      await harness.unmount(tester);
    });
  }

  testWidgets('a failing upgrade leaves the workout as built, reports once '
      'and blocks neither logging nor finishing', (tester) async {
    final old = SyntheticMuscleCatalog();
    final current = SyntheticMuscleCatalog(previous: old, role: 'secondary');
    final bundle = current.load();
    await harness.open(
      tester,
      catalog: bundle,
      seed: (d) => seedOlderDay(d, old),
    );
    final launch = _Launch(harness, failCatalogActions: true);
    await launch.mount(tester);
    final reported = <FlutterErrorDetails>[];
    final previous = FlutterError.onError;
    FlutterError.onError = reported.add;
    try {
      await launch.start(tester);
      final controller = launch.manager.active!;
      final block = controller.draft.blocks.single;
      final older = block.catalogSelection!;
      final built = comparable(block);
      await launch.storeIdle(tester);
      expect(reported, hasLength(1));
      expect(reported.single.exception, same(_FailingCatalogActions.failure));
      expect(identical(block.catalogSelection, older), isTrue);
      expect(comparable(block), built);

      final first = block.workingSets.first;
      controller.toggleDone(block, first);
      expect(first.done, isTrue);
      late String id;
      await tester.runAsync(() async {
        id = await controller.commitFinish(
          WorkoutRepository.local(launch.counter),
        );
      });
      await launch.storeIdle(tester);
      late List<LoggedSet> stored;
      await tester.runAsync(() async {
        stored = await SessionRepository.local(
          harness.database,
        ).setsForSession(id);
      });
      expect(stored.map((s) => s.id), contains(first.id));
      expect(
        stored.map((s) => s.catalog!.selection.bundleDigest),
        everyElement(older.bundleDigest),
      );
      expect(reported, hasLength(1));
    } finally {
      FlutterError.onError = previous;
    }
    await harness.unmount(tester);
  });

  testWidgets('a second start while the first is in flight is refused', (
    tester,
  ) async {
    final bundle = syntheticCatalogBundle();
    await harness.open(
      tester,
      catalog: bundle,
      seed: (d) => seedFullDay(d, bundle),
    );
    final launch = _Launch(harness);
    await launch.mount(tester, starts: 2);
    var registrations = 0;
    final registered = <ActiveSessionController>{};
    launch.manager.addListener(() {
      if (launch.manager.active case final c? when registered.add(c)) {
        registrations++;
      }
    });
    await launch.start(tester);
    await launch.storeIdle(tester);
    expect(registrations, 1);
    expect(find.byType(ActiveSessionScreen), findsOneWidget);
    expect(
      launch.atRegister,
      lessThanOrEqualTo(5),
      reason: 'the refused start read nothing: ${launch.counter.summary()}',
    );
    await launch.discard(tester);
    await harness.unmount(tester);
  });

  testWidgets('a read failing inside the start shows the same error and '
      'starts nothing', (tester) async {
    final bundle = syntheticCatalogBundle();
    await harness.open(
      tester,
      catalog: bundle,
      seed: (d) => seedFullDay(d, bundle),
    );
    final launch = _Launch(harness);
    await launch.mount(tester);
    debugFailMuscleResolutionWorker = true;
    addTearDown(() => debugFailMuscleResolutionWorker = false);
    launch.counter.reset();
    await tester.tap(find.text('Start'));
    await launch.storeIdle(tester);
    final l = lookupAppLocalizations(const Locale('en'));
    final mapped = userMessage(
      l,
      const StoreException(muscleResolutionWorkerFailed),
    );
    expect(find.text(l.editorSaveFailed), findsOneWidget);
    expect(find.text(mapped.message), findsOneWidget);
    expect(launch.manager.hasActive, isFalse);
    expect(find.byType(ActiveSessionScreen), findsNothing);
    expect(launch.counter.writeTransactions, 0);
    await tester.tap(find.text(l.commonOk));
    await settleReal(tester, ticks: 5);

    // The gate was released: the next start works.
    debugFailMuscleResolutionWorker = false;
    await launch.start(tester);
    await launch.storeIdle(tester);
    expect(launch.manager.hasActive, isTrue);
    await launch.discard(tester);
    await harness.unmount(tester);
  });

  group('a block the user changed before the upgrade lands', () {
    late Directory root;
    late FixtureDatabase store;
    late CatalogBundle bundle;
    late DayTemplate day;
    final controllers = <ActiveSessionController>[];
    setUp(() async {
      root = await Directory.systemTemp.createTemp('alkion-upgrade-');
      store = await FixtureDatabase.open(root, catalog: true);
      final old = SyntheticMuscleCatalog();
      bundle = SyntheticMuscleCatalog(previous: old, role: 'secondary').load();
      await seedOlderDay(store, old);
      day = (await DayTemplateRepository.local(store).watchDays().first).single;
    });
    tearDown(() async {
      for (final c in controllers) {
        c.dispose();
      }
      controllers.clear();
      await store.close();
      await root.delete(recursive: true);
    });

    Future<ActiveSessionController> build([
      LocalDatabase? db,
      DraftStore? drafts,
    ]) async {
      final controller = ActiveSessionController(draftStore: drafts);
      controllers.add(controller);
      await controller.buildFromTemplate(
        day,
        exerciseRepo: ExerciseRepository.local(db ?? store),
        sessionRepo: SessionRepository.local(db ?? store),
        currentBundle: bundle,
      );
      return controller;
    }

    Future<void> upgrade(ActiveSessionController c) =>
        c.upgradeSelections(SessionRepository.local(store));

    /// The block and every one of its sets are still on [older].
    void expectOlder(BlockState block, CatalogSelectionEvidence older) {
      expect(identical(block.catalogSelection, older), isTrue);
      expect(
        block.allSets.map((s) => s.catalog!.selection.bundleDigest),
        everyElement(older.bundleDigest),
      );
    }

    /// The upgrade committed: the next build takes the current context in
    /// one read and no write.
    Future<void> expectCommitted() async {
      final counter = StoreCallCounter(store);
      final next = await build(counter);
      expect(counter.total, 1, reason: counter.summary());
      expect(
        next.draft.blocks.single.catalogSelection!.bundleDigest,
        bundle.digest,
      );
    }

    test('an untouched block, expanded or not, takes the upgrade', () async {
      final controller = await build();
      final block = controller.draft.blocks.single;
      expect(block.catalogSelection!.bundleDigest, isNot(bundle.digest));
      block.expanded = !block.expanded;
      await upgrade(controller);
      expect(block.catalogSelection!.bundleDigest, bundle.digest);
      expect(
        block.allSets.map((s) => s.catalog!.selection.bundleDigest),
        everyElement(bundle.digest),
      );
    });

    test('a logged set keeps the older selection, and the upgrade still '
        'commits', () async {
      final controller = await build();
      final block = controller.draft.blocks.single;
      final older = block.catalogSelection!;
      block.workingSets.first.done = true;
      await upgrade(controller);
      expectOlder(block, older);
      await expectCommitted();
    });

    test(
      'a typed metric on a prefilled set keeps the older selection',
      () async {
        final controller = await build();
        final block = controller.draft.blocks.single;
        final older = block.catalogSelection!;
        final set = block.workingSets.first;
        controller.updateCatalogMetric(set, 'repetitions', '9');
        await upgrade(controller);
        expectOlder(block, older);
        expect(set.catalog!.metrics['repetitions']!.raw, '9');
        await expectCommitted();
      },
    );

    test('an added set keeps the older selection', () async {
      final controller = await build();
      final block = controller.draft.blocks.single;
      final older = block.catalogSelection!;
      controller.addSet(block);
      await upgrade(controller);
      expect(block.workingSets, hasLength(3));
      expectOlder(block, older);
    });

    test('a removed set keeps the older selection', () async {
      final controller = await build();
      final block = controller.draft.blocks.single;
      final older = block.catalogSelection!;
      controller.removeSet(block, block.workingSets.last);
      await upgrade(controller);
      expect(block.workingSets, hasLength(1));
      expectOlder(block, older);
    });

    test('a removed set restored before the upgrade lands keeps the older '
        'selection', () async {
      final controller = await build();
      final block = controller.draft.blocks.single;
      final older = block.catalogSelection!;
      final set = block.workingSets.first;
      final index = controller.removeSet(block, set);
      controller.restoreSet(block, set, index);
      await upgrade(controller);
      expectOlder(block, older);
    });

    test('a set removed, a set added, the upgrade landing and the removal '
        'undone leave one selection in the block', () async {
      final controller = await build();
      final block = controller.draft.blocks.single;
      final older = block.catalogSelection!;
      final removed = block.workingSets.first;
      final index = controller.removeSet(block, removed);
      controller.addSet(block);
      expect(block.workingSets, hasLength(block.resolved.workSets));
      await upgrade(controller);
      controller.restoreSet(block, removed, index);
      expect(block.workingSets, hasLength(3));
      expectOlder(block, older);
    });

    test('a finish begun before the upgrade lands keeps the workout as '
        'built', () async {
      final controller = await build(store, DraftStore.local(store));
      final block = controller.draft.blocks.single;
      final older = block.catalogSelection!;
      final built = comparable(block);
      controller.prepareFinish(WorkoutRepository.local(store));
      expect(controller.finishPending, isTrue);
      await upgrade(controller);
      expectOlder(block, older);
      expect(comparable(block), built);
      await expectCommitted();
    });

    test('a workout disposed before the upgrade lands changes nothing in '
        'memory and throws nothing', () async {
      final controller = await build();
      final block = controller.draft.blocks.single;
      final older = block.catalogSelection!;
      final built = comparable(block);
      controllers.remove(controller);
      controller.dispose();
      await upgrade(controller);
      expectOlder(block, older);
      expect(comparable(block), built);
    });
  });
}
