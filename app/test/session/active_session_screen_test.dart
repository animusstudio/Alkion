import 'dart:async';
import 'dart:convert';
import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/session/catalog_set_values_editor.dart';
import 'package:alkion/session/live_set_card.dart';
import 'package:alkion/widgets/pending_input.dart';
import 'package:alkion/data/active_session_draft.dart';
import 'package:alkion/data/finished_session_store.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/session/session_summary_screen.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/session/catalog_set_defaults.dart'
    show CatalogValueOrigin;
import 'package:alkion/session/active_session_screen.dart';
import 'package:alkion/session/confirmed_set_feedback.dart';
import 'package:alkion/widgets/state_motion.dart';
import 'package:alkion/session/session_manager.dart';
import 'package:alkion/session/session_header.dart';
import 'package:alkion/session/set_line.dart';
import 'package:alkion/session/exercise_picker_sheet.dart';
import 'package:alkion/settings/settings_service.dart';
import 'package:alkion/theme/alkion_icon.dart';
import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:alkion/widgets/ruler_picker.dart';
import 'package:alkion/widgets/fit_label.dart';
import '../support/l10n_harness.dart';
import '../support/app_fonts.dart';
import '../support/layout_expect.dart';
import '../support/catalog_rows.dart';
import '../support/fake_stores.dart';
import '../support/sheet_rows.dart';
import '../support/screen_harness.dart' as real;
import '../alkion/domains/prepared_intent_retry_test.dart' show FaultDatabase;

/// Minimal providers for isolated live controls. Store-backed Finish tests use
/// the existing real SQLite ScreenHarness below.
Widget _harness(
  ActiveSessionController controller, {
  SettingsService? settings,
  Locale locale = const Locale('en'),
  Brightness brightness = Brightness.dark,
  UnitService? unit,
}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<ActiveSessionController>.value(value: controller),
      ChangeNotifierProvider<SessionManager>(create: (_) => SessionManager()),
      ChangeNotifierProvider<SettingsService>.value(
        value: settings ?? SettingsService(),
      ),
      if (unit == null)
        ChangeNotifierProvider<UnitService>(create: (_) => UnitService())
      else
        ChangeNotifierProvider<UnitService>.value(value: unit),
    ],
    child: MaterialApp(
      theme: buildTheme(brightness, accents[0]),
      locale: locale,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: const ActiveSessionScreen(),
    ),
  );
}

const _bench = Exercise(
  id: 'bench',
  name: 'Bench',
  slug: 'bench',
  compound: true,
  isTemplate: false,
);

const _compound = Exercise(
  id: 'squat',
  name: 'Squat',
  slug: 'squat',
  compound: true,
  isTemplate: false,
);

/// A block of [ex], as the app builds one: it carries a selection (its
/// first typed set's, else [ex]'s synthetic one), and a set given without
/// typed evidence gets the evidence of its own weight and reps under it.
BlockState _block({
  required List<SetState> warm,
  required List<SetState> work,
  Exercise ex = _compound,
}) {
  final selection =
      [
        ...warm,
        ...work,
      ].map((s) => s.catalog?.selection).nonNulls.firstOrNull ??
      syntheticSelection(ex.id, label: ex.name, externalLoad: true);
  for (final set in [...warm, ...work]) {
    if (set.catalog != null) continue;
    set
      ..catalog = syntheticSetEvidence(
        ex.id,
        real.syntheticLoadText(set.weightKg),
        '${set.reps}',
        selection: selection,
      )
      ..weightKg = 0
      ..reps = 0
      ..weightUnavailable = true;
  }
  return _blockOf(warm: warm, work: work, ex: ex, selection: selection);
}

BlockState _blockOf({
  required List<SetState> warm,
  required List<SetState> work,
  required Exercise ex,
  required CatalogSelectionEvidence selection,
}) => BlockState(
  exercise: ex,
  catalogSelection: selection,
  targetRepRange: (low: 8, high: 10),
  resolved: ResolvedSlot(
    exercise: ex,
    workSets: work.length,
    warmupSets: warm.length,
    repLow: 8,
    repHigh: 10,
    rirLow: 1,
    rirHigh: 1,
  ),
  warmupSets: warm,
  workingSets: work,
  expanded: true,
);

SessionDraft _draftWith(List<BlockState> blocks) => SessionDraft(
  templateId: 't',
  name: 'Leg day',
  focus: '',
  startedAt: DateTime.now(),
  blocks: blocks,
);

/// Ends the test by swapping in a widget with no ticker, so the screen's
/// 1-second Timer.periodic actually disposes before the test binding checks
/// for pending timers.
Future<void> _teardown(WidgetTester tester) =>
    tester.pumpWidget(const SizedBox());

CatalogSetEvidence _typedEvidence({
  String context = 'Machine A',
  String profile = 'load_reps',
  String load = '020.500',
  String unit = 'lb',
}) => CatalogSetEvidence(
  selection: CatalogSelectionEvidence(
    exerciseId: _compound.id,
    contextId: context,
    contextRevision: 1,
    profile: CatalogMeasurementProfileEvidence.forKey(profile),
    displayLabel: 'Synthetic execution',
    contextLabel: context,
    resistanceSource: 'external',
    loadConvention: 'reported_mass',
  ),
  metrics: {
    if (profile == 'load_reps') ...{
      'reported_load': CatalogMetricEvidence.fromInput(
        load,
        metric: 'reported_load',
        unit: unit,
      ),
      'repetitions': CatalogMetricEvidence.fromInput(
        '08',
        metric: 'repetitions',
        unit: 'count',
      ),
    } else ...{
      'duration': CatalogMetricEvidence.fromInput(
        '00065.250',
        metric: 'duration',
        unit: 's',
      ),
      'distance': CatalogMetricEvidence.fromInput(
        '100.125',
        metric: 'distance',
        unit: 'm',
      ),
    },
  },
);

SetState _typedSet(
  String id,
  CatalogSetEvidence evidence, {
  bool done = false,
  bool warmup = false,
}) => SetState(
  id: id,
  weightKg: 0,
  reps: 0,
  rir: null,
  isWarmup: warmup,
  done: done,
  catalog: evidence,
);

class _RefusingPreferences extends real.RealZoneDatabase {
  _RefusingPreferences(super.database, super.zone);
  bool refuse = true;
  @override
  Future<T> writeTransaction<T>(
    Future<T> Function(LocalTransaction) callback, {
    StoreToken? expected,
  }) => refuse
      ? Future.error(const StoreException('synthetic_write_failure'))
      : super.writeTransaction(callback, expected: expected);
}

void main() {
  setUpAll(preloadAppFonts);
  for (final range in [null, (low: 5, high: 9)]) {
    testWidgets(
      'target $range survives draft separately from default actual seeds',
      (tester) async {
        final harness = real.ScreenHarness();
        addTearDown(harness.close);
        await harness.open(tester);
        await tester.runAsync(
          () => harness.settings.setRepEntry(RepEntry.range),
        );
        final original = buildCatalogBlock(
          resolved: const ResolvedSlot(
            exercise: _compound,
            workSets: 1,
            warmupSets: 0,
            repLow: 8,
            repHigh: 8,
            rirLow: null,
            rirHigh: null,
          ),
          selection: _typedEvidence().selection,
          repRange: range,
        );
        final observations = original.workingSets.single.toJson();
        final restored = BlockState.fromJson(original.toJson());
        expect(restored.targetRepRange, range);
        expect(restored.workingSets.single.toJson(), observations);
        final oldDraft = original.toJson()..remove('targetRepRange');
        expect(
          BlockState.fromJson(oldDraft).targetRepRange,
          isNull,
          reason: 'old resolved values cannot prove an authored target',
        );
        final controller = ActiveSessionController();
        addTearDown(controller.dispose);
        controller.seedForTest(_draftWith([restored]));
        await tester.pumpWidget(
          _harness(controller, settings: harness.settings),
        );
        await tester.pump(const Duration(milliseconds: 400));
        expect(
          find.byKey(const Key('live-rep-range')),
          range == null ? findsNothing : findsOneWidget,
        );
        if (range != null) expect(find.text('5–9'), findsOneWidget);
        expect(restored.workingSets.single.toJson(), observations);
        // Neither the resolved seed nor a range target is an actual: the set
        // opens with the live workout usability D1 seed (the range's low end,
        // else 8, and 0 kg), each value marked as seeded, never as its own.
        final opened = restored.workingSets.single;
        expect(
          {
            for (final e in opened.catalog!.metrics.entries)
              e.key: '${e.value.raw} ${e.value.unit}',
          },
          {'repetitions': '${range?.low ?? 8} count', 'reported_load': '0 kg'},
        );
        expect(opened.catalogOrigins, {
          'repetitions': CatalogValueOrigin.seed,
          'reported_load': CatalogValueOrigin.seed,
        });
        expect(opened.catalogTouched, isFalse);
        await _teardown(tester);
      },
    );
  }
  testWidgets(
    'failed preference persistence and retry preserve active evidence',
    (tester) async {
      final harness = real.ScreenHarness();
      addTearDown(harness.close);
      await harness.open(tester);
      final database = _RefusingPreferences(harness.database, Zone.current);
      final settings = SettingsService.local(database);
      addTearDown(settings.dispose);
      await tester.runAsync(settings.load);
      final controller = ActiveSessionController();
      addTearDown(controller.dispose);
      final set = _typedSet('unchanged', _typedEvidence())..rir = 99;
      final block = _block(warm: [], work: [set]);
      controller.seedForTest(_draftWith([block]));
      final before = set.toJson();
      final prescription = block.resolved;
      await tester.pumpWidget(_harness(controller, settings: settings));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.runAsync(
        () => expectLater(
          settings.setRirControls(RirControls.show),
          throwsA(isA<StoreException>()),
        ),
      );
      await tester.pump();
      expect(find.byKey(const Key('rir-2')), findsOneWidget);
      expect(set.toJson(), before);
      expect(block.resolved, same(prescription));
      database.refuse = false;
      await tester.runAsync(settings.flushPersistence);
      expect(set.toJson(), before);
      expect(block.resolved, same(prescription));
      await _teardown(tester);
    },
  );
  for (final profile in ['load_reps', 'duration_distance_optional']) {
    for (final range in [null, (low: 5, high: 9)]) {
      testWidgets(
        'catalog target $range for $profile survives resume separately from observations',
        (tester) async {
          final harness = real.ScreenHarness();
          addTearDown(harness.close);
          await harness.open(tester);
          await tester.runAsync(
            () => harness.settings.setRepEntry(RepEntry.range),
          );
          final original = buildCatalogBlock(
            resolved: _block(
              warm: [],
              work: [_typedSet('seed', _typedEvidence())],
            ).resolved,
            selection: _typedEvidence(profile: profile).selection,
            targets: _typedEvidence(profile: profile).metrics,
            repRange: range,
          );
          final restored = BlockState.fromJson(original.toJson());
          expect(restored.targetRepRange, range);
          final controller = ActiveSessionController();
          addTearDown(controller.dispose);
          controller.seedForTest(_draftWith([restored]));
          await tester.pumpWidget(
            _harness(controller, settings: harness.settings),
          );
          await tester.pump(const Duration(milliseconds: 400));
          expect(
            find.byKey(const Key('live-rep-range')),
            profile == 'load_reps' && range != null
                ? findsOneWidget
                : findsNothing,
          );
          expect(
            restored.workingSets.single.catalog!.toJson(),
            original.workingSets.single.catalog!.toJson(),
          );
          await _teardown(tester);
        },
      );
    }
  }

  testWidgets(
    'the exercise menu and the open set\'s foot have separate scopes; logged removal can be cancelled',
    (tester) async {
      final controller = ActiveSessionController();
      addTearDown(controller.dispose);
      final logged = _typedSet('logged', _typedEvidence(), done: true);
      final block = _block(warm: [], work: [logged])
        ..catalogSelection = logged.catalog!.selection;
      controller.seedForTest(_draftWith([block]));
      controller.focusSet(logged);
      await tester.pumpWidget(_harness(controller));
      await tester.pump(const Duration(milliseconds: 400));
      final before = logged.toJson();
      await tester.tap(find.byKey(const Key('block-menu-squat')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Add set'), findsOneWidget);
      // Add warm-up is the exercise's (plan 2026-12-18 D5); what belongs to
      // one set is not in this menu.
      expect(find.text('Add warm-up'), findsOneWidget);
      final rows = [for (final row in sheetRows(tester)) row.label];
      expect(rows, isNot(contains('Mark as not done')));
      expect(rows, isNot(contains('Delete set')));
      await tester.tapAt(const Offset(5, 5));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      // No set has a menu (plan 2026-12-18 D6): its two actions are at
      // the foot of the open set.
      expect(find.byTooltip('SET 1 options'), findsNothing);
      expect(find.byKey(const Key('set-menu-logged')), findsNothing);
      expect(find.text('Add set'), findsNothing);
      expect(find.text('Add warm-up'), findsNothing);
      expect(
        find.descendant(
          of: find.byType(LiveSetCard),
          matching: find.text('Mark as not done'),
        ),
        findsOneWidget,
      );
      final delete = find.byKey(const Key('live-delete-set'));
      await tester.ensureVisible(delete);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(delete);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Remove set?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(block.workingSets, [logged]);
      expect(logged.toJson(), before);
      await _teardown(tester);
    },
  );

  testWidgets(
    'live preferences change presentation without rewriting observations or targets',
    (tester) async {
      real.setPhone(tester, width: 412);
      final controller = ActiveSessionController();
      final harness = real.ScreenHarness();
      addTearDown(harness.close);
      await harness.open(tester);
      final settings = harness.settings;
      addTearDown(controller.dispose);
      final a = SetState(
        id: 'a',
        weightKg: 60.25,
        reps: 7,
        rir: 4,
        isWarmup: false,
        done: false,
      );
      final block = _block(warm: [], work: [a]);
      controller.seedForTest(_draftWith([block]));
      final before = a.toJson();
      final prescription = block.resolved;
      controller.startRest(90);
      final restStart = controller.restStart;
      await tester.pumpWidget(_harness(controller, settings: settings));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const Key('rir-2')), findsNothing);
      expect(find.byKey(const Key('live-rep-range')), findsNothing);
      await tester.runAsync(() => settings.setRirControls(RirControls.show));
      await tester.runAsync(() => settings.setRepEntry(RepEntry.range));
      await tester.pump();
      expect(find.byKey(const Key('rir-2')), findsOneWidget);
      expect(find.byKey(const Key('live-rep-range')), findsOneWidget);
      expect(a.toJson(), before);
      expect(block.resolved, same(prescription));
      await tester.runAsync(() => settings.setRestCompoundSeconds(45));
      await tester.pump();
      expect(controller.restStart, restStart);
      expect(controller.restTotal, 90);
      await tester.runAsync(() => settings.setRirControls(RirControls.off));
      await tester.runAsync(() => settings.setRepEntry(RepEntry.fixed));
      await tester.pump();
      expect(find.byKey(const Key('rir-2')), findsNothing);
      expect(find.byKey(const Key('live-rep-range')), findsNothing);
      expect(a.toJson(), before);
      await tester.tap(find.byKey(const Key('log-set-bar')));
      await tester.pump();
      expect(
        controller.restTotal,
        45,
        reason: 'new rest defaults apply to the next timer',
      );
      await _teardown(tester);
    },
  );

  for (final refuseCommit in [false, true]) {
    testWidgets(
      'held Finish hides the not-saved notice and ${refuseCommit ? 'failed retry' : 'success'} stays truthful',
      (tester) async {
        final harness = real.ScreenHarness();
        ActiveSessionController? controller;
        SessionManager? manager;
        final releases = <Completer<void>>[];
        try {
          // Bench as a custom definition whose synthetic context pins
          // the block's selection.
          await harness.open(
            tester,
            seed: (db) => real.seedExercise(db, 'bench', 'Bench'),
          );
          final bench = syntheticSelection(
            'bench',
            label: 'Bench',
            externalLoad: true,
          );
          late Zone zone;
          late FaultDatabase database;
          await tester.runAsync(() async {
            zone = Zone.current;
            final drafts = DraftStore.local(harness.database);
            await drafts.load();
            controller = ActiveSessionController(draftStore: drafts)
              ..seedForTest(
                SessionDraft(
                  templateId: null,
                  name: 'Synthetic workout',
                  focus: '',
                  startedAt: DateTime.now(),
                  blocks: [
                    _block(
                      ex: _bench,
                      warm: [],
                      work: [
                        syntheticLiveSet(
                          'finish-set',
                          bench,
                          rir: 1,
                          done: true,
                        ),
                      ],
                    )..catalogSelection = bench,
                  ],
                ),
              );
            await controller!.flushPersistence();
            manager = SessionManager(
              draftStore: drafts,
              finishedStore: FinishedSessionStore.local(harness.database),
            );
            manager!.register(controller!);
            await manager!.flushPersistence();
            final release = Completer<void>();
            releases.add(release);
            database = FaultDatabase(
              harness.database.store,
              beforeCommit: refuseCommit,
              gate: release,
            );
          });
          Future<void> mount() => tester.pumpWidget(
            harness.wrap(
              const ActiveSessionScreen(),
              extra: [
                Provider<LocalDatabase>.value(
                  value: real.RealZoneDatabase(database, zone),
                ),
                ChangeNotifierProvider<SessionManager>.value(value: manager!),
                ChangeNotifierProvider<ActiveSessionController>.value(
                  value: controller!,
                ),
              ],
            ),
          );
          await mount();
          await real.settleReal(tester, ticks: 3);
          final l = AppLocalizations.of(
            tester.element(find.byType(ActiveSessionScreen)),
          );
          final warning = find.text(l.finishNotSavedBanner);
          expect(warning, findsNothing);
          await tester.tap(find.byKey(const Key('log-set-bar')));
          await real.settleReal(tester, ticks: 2);
          final intent = controller!.pendingFinish!;
          expect(
            database.actions,
            hasLength(1),
            reason: 'real Finish is waiting at the gate',
          );
          expect(
            controller!.callbacksFrozenListenable.value,
            isTrue,
            reason: 'the write fence remains active',
          );
          expect(
            warning,
            findsNothing,
            reason: 'in-flight Finish has not failed',
          );
          expect(find.byType(SessionSummaryScreen), findsNothing);
          expect(find.byType(SuccessMark), findsNothing);
          expect(
            await tester.runAsync(
              () => harness.database.getAll('SELECT * FROM sessions'),
            ),
            isEmpty,
          );
          // The held Finish is visibly busy, and neither back nor minimize
          // can leave before its summary.
          expect(find.text(l.sessionFinishSaving), findsOneWidget);
          expect(
            tester
                .widget<PopScope<Object?>>(
                  find.byWidgetPredicate((w) => w is PopScope),
                )
                .canPop,
            isFalse,
          );
          await tester.tap(find.bySemanticsLabel(l.sessionMinimize));
          await real.settleReal(tester, ticks: 1);
          expect(find.byType(ActiveSessionScreen), findsOneWidget);
          await tester.runAsync(() async => releases.single.complete());
          if (refuseCommit) {
            await real.settleUntilFound(
              tester,
              find.text(l.sessionSaveFailedMessage),
              where: 'real COMMIT refusal',
            );
            expect(
              warning,
              findsOneWidget,
              reason: 'failed Finish must expose preserved work',
            );
            expect(controller!.pendingFinish, same(intent));
            expect(controller!.hasSession, isTrue);
            expect(manager!.lastFinished, isNull);
            expect(find.byType(SessionSummaryScreen), findsNothing);
            expect(find.byType(SuccessMark), findsNothing);
            expect(
              await tester.runAsync(
                () => harness.database.getAll('SELECT * FROM sessions'),
              ),
              isEmpty,
            );
            final screenState = tester.state(find.byType(ActiveSessionScreen));
            final first = database;
            await tester.runAsync(() async {
              final release = Completer<void>();
              releases.add(release);
              database = FaultDatabase(harness.database.store, gate: release);
            });
            await mount();
            await tester.pump();
            expect(
              tester.state(find.byType(ActiveSessionScreen)),
              same(screenState),
            );
            expect(warning, findsOneWidget);
            await tester.tap(find.byKey(const Key('log-set-bar')));
            await real.settleReal(tester, ticks: 2);
            expect(controller!.pendingFinish, same(intent));
            expect(
              database.actions,
              hasLength(1),
              reason: 'same intent retry is held before COMMIT',
            );
            expect(
              warning,
              findsNothing,
              reason: 'retrying must rebuild even though callbacks stay frozen',
            );
            expect(controller!.callbacksFrozenListenable.value, isTrue);
            expect(find.byType(SessionSummaryScreen), findsNothing);
            expect(find.byType(SuccessMark), findsNothing);
            expect(first.actions.single.hash, database.actions.single.hash);
            await tester.runAsync(() async => releases.last.complete());
          }
          await real.settleUntilFound(
            tester,
            find.byType(SessionSummaryScreen),
            where: 'durable Finish',
          );
          await real.settleUntilFound(
            tester,
            find.byType(SuccessMark),
            where: 'confirmed summary mark',
          );
          final sessions = await tester.runAsync(
            () => harness.database.getAll('SELECT * FROM sessions'),
          );
          final operations = await tester.runAsync(
            () => harness.database.getAll(
              "SELECT * FROM operations WHERE action='catalogWorkoutFinish'",
            ),
          );
          final sets = await tester.runAsync(
            () => harness.database.getAll('SELECT * FROM sets'),
          );
          expect(sessions!.single['id'], intent.action.target.id);
          expect(operations!.single['operation_id'], intent.action.operationId);
          expect(operations.single['input_hash'], intent.action.hash);
          expect(sets!.single['id'], 'finish-set');
          final stored = await tester.runAsync(
            () => storedCatalogSet(
              harness.database,
              sets.single['catalog_set_bytes'] as Object,
            ),
          );
          expect(stored!.metrics['repetitions']!.raw, '5');
          expect(manager!.lastFinished!.sessionId, intent.action.target.id);
          expect(tester.takeException(), isNull);
        } finally {
          await tester.runAsync(() async {
            for (final release in releases) {
              if (!release.isCompleted) release.complete();
            }
          });
          await harness.unmount(tester);
          controller?.dispose();
          manager?.dispose();
          await harness.close();
        }
      },
      timeout: const Timeout(Duration(seconds: 30)),
    );
  }
  for (final code in ['en', 'de', 'es', 'it']) {
    testWidgets(
      'without the exercise catalog the live picker shows the not-included '
      'state and adds nothing in $code at 320dp 2x',
      (tester) async {
        tester.view.physicalSize = const Size(320, 800);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        var done = false;
        Exercise? picked;
        await tester.pumpWidget(
          wrapL10n(
            Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  picked = await showExercisePicker(context);
                  done = true;
                },
                child: const Text('Open'),
              ),
            ),
            locale: Locale(code),
          ),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        final l = lookupAppLocalizations(Locale(code));
        expect(find.text(l.catalogNotIncludedTitle), findsOneWidget);
        expect(find.text(l.catalogNotIncluded), findsOneWidget);
        expect(find.byType(TextField), findsNothing);
        expectNoSplitWords(tester);
        await tester.tap(find.text(l.commonOk));
        await tester.pumpAndSettle();
        expect(done, isTrue);
        expect(picked, isNull);
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets('logging a warm-up starts no rest', (tester) async {
    final controller = ActiveSessionController();
    final warm = SetState(
      id: 'w1',
      weightKg: 20,
      reps: 8,
      rir: null,
      isWarmup: true,
      done: false,
    );
    final work = SetState(
      id: 's1',
      weightKg: 100,
      reps: 8,
      rir: 1,
      isWarmup: false,
      done: false,
    );
    controller.seedForTest(
      _draftWith([
        _block(warm: [warm], work: [work]),
      ]),
    );

    await tester.pumpWidget(_harness(controller));
    await tester.pump();

    await tester.tap(find.byKey(const Key('log-set-bar')));
    await tester.pump();

    expect(controller.resting, isFalse);
    expect(warm.done, isTrue);

    await _teardown(tester);
  });

  testWidgets(
    'logging a working set on a compound exercise with no per-exercise '
    'rest override starts rest at the settings compound default',
    (tester) async {
      final controller = ActiveSessionController();
      final work = SetState(
        id: 's1',
        weightKg: 100,
        reps: 8,
        rir: 1,
        isWarmup: false,
        done: false,
      );
      controller.seedForTest(
        _draftWith([
          _block(warm: [], work: [work]),
        ]),
      );
      final settings = SettingsService();

      await tester.pumpWidget(_harness(controller, settings: settings));
      await tester.pump();

      await tester.tap(find.byKey(const Key('log-set-bar')));
      await tester.pump();

      expect(work.done, isTrue);
      expect(controller.resting, isTrue);
      expect(controller.restTotal, settings.restCompoundSeconds);
      expect(settings.restCompoundSeconds, 180);
      // The logged-set Undo toast stays up for three seconds.
      expect(
        tester.widget<SnackBar>(find.byType(SnackBar)).duration,
        const Duration(seconds: 3),
      );

      await _teardown(tester);
    },
  );

  testWidgets(
    'explicitly delete a pending set, then Undo restores it at its index',
    (tester) async {
      final controller = ActiveSessionController();
      final s0 = SetState(
        id: 's0',
        weightKg: 100,
        reps: 8,
        rir: 1,
        isWarmup: false,
        done: false,
      );
      final s1 = SetState(
        id: 's1',
        weightKg: 100,
        reps: 8,
        rir: 1,
        isWarmup: false,
        done: false,
      );
      final block = _block(warm: [], work: [s0, s1]);
      controller.seedForTest(_draftWith([block]));

      await tester.pumpWidget(_harness(controller));
      await tester.pump();
      // Let the blocks' one-shot Reveal entrance animations finish.
      await tester.pump(const Duration(milliseconds: 400));

      expect(block.workingSets, [s0, s1]);

      // Delete set is at the foot of the open set; a pending one goes
      // without a question, and the bar moves to the next set.
      expect(controller.liveSet!.set, same(s0));
      final delete = find.byKey(const Key('live-delete-set'));
      await tester.ensureVisible(delete);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(delete);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(block.workingSets, [s1]);
      expect(controller.liveSet!.set, same(s1));
      expect(find.text('Log set 1'), findsOneWidget);
      // Removal, the more destructive action, offers Undo for five seconds.
      expect(
        tester.widget<SnackBar>(find.byType(SnackBar)).duration,
        const Duration(seconds: 5),
      );

      // A real tap on the SnackBarAction is geometrically unreliable in a
      // narrow test surface (the bar sits right above the pinned LogSetBar and
      // widget-test hit-testing on SnackBars is a known-flaky area) — invoke
      // its callback directly; this still exercises exactly what the screen
      // wires up (`_removeSet`'s `SnackBarAction.onPressed`).
      final action = tester.widget<SnackBarAction>(find.byType(SnackBarAction));
      action.onPressed();
      await tester.pump();

      expect(block.workingSets, [s0, s1]);
      // The restored set is the first pending one again: the bar's set.
      expect(controller.liveSet!.set, same(s0));

      await _teardown(tester);
    },
  );

  testWidgets('a ruler change stays on its set when another set is tapped', (
    tester,
  ) async {
    final controller = ActiveSessionController();
    final s0 = SetState(
      id: 's0',
      weightKg: 100,
      reps: 8,
      rir: 1,
      isWarmup: false,
      done: false,
    );
    final s1 = SetState(
      id: 's1',
      weightKg: 120,
      reps: 8,
      rir: 1,
      isWarmup: false,
      done: false,
    );
    final block = _block(warm: [], work: [s0, s1]);
    controller.seedForTest(_draftWith([block]));

    await tester.pumpWidget(_harness(controller));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(controller.liveSet!.set.id, 's0');

    // ~180 dp/s: comfortably above the 120 dp/s zoom-in threshold and below
    // the 300 dp/s fling dead zone, so it stays a plain 2-step coarse swipe.
    await tester.timedDrag(
      find.byKey(const Key('catalog-ruler-reported_load')),
      const Offset(-2 * RulerPicker.defaultItemExtent, 0),
      const Duration(milliseconds: 800),
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100)); // let the tape snap
    }
    expect(syntheticLoadOf(s0), '102');

    await tester.ensureVisible(find.byType(SetLine));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byType(SetLine));
    await tester.pump();
    expect(s0.done, isFalse, reason: 'the row was tapped, not the bar');

    expect(tester.takeException(), isNull);
    expect(syntheticLoadOf(s0), '102');
    expect(syntheticLoadOf(s1), '120');
    expect(controller.liveSet!.set.id, 's1');

    await _teardown(tester);
  });

  // A moving value on a set that is not logged reaches the controller as a
  // value tick (saved by its timed save); on a logged set it stays an
  // immediate change.
  for (final logged in [false, true]) {
    testWidgets('the catalog load ruler reports '
        '${logged ? 'immediate changes on a logged set' : 'value ticks'}', (
      tester,
    ) async {
      real.setPhone(tester, width: 412);
      final controller = ActiveSessionController();
      addTearDown(controller.dispose);
      final a = _typedSet(
        'typed-a',
        _typedEvidence(load: '60', unit: 'kg'),
        done: logged,
      );
      final b = _typedSet('typed-b', _typedEvidence(context: 'Machine B'));
      final block = _block(warm: [], work: [a, b])
        ..catalogSelection = a.catalog!.selection;
      controller.seedForTest(_draftWith([block]));
      if (logged) controller.focusSet(a);
      await tester.pumpWidget(_harness(controller));
      await tester.pump(const Duration(milliseconds: 400));
      final heard = <bool>[];
      controller.addListener(() => heard.add(controller.notifyingValueTick));
      await tester.timedDrag(
        find.byKey(const Key('catalog-ruler-reported_load')),
        const Offset(-2 * RulerPicker.defaultItemExtent, 0),
        const Duration(milliseconds: 800),
      );
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(a.catalog!.metrics['reported_load']!.raw, isNot('60'));
      expect(heard, isNotEmpty);
      expect(heard, everyElement(!logged));
      expect(tester.takeException(), isNull);
      await _teardown(tester);
    });
  }

  // A typed value and the effort chip of the live card: on a set that is
  // not logged each is a value tick, written by the timed save within the
  // interval and not by a flush at once; on a logged set each is written at
  // once by the owning manager's flush.
  for (final logged in [false, true]) {
    testWidgets(
      'a typed value and the effort chip on '
      '${logged ? 'a logged set are written at once' : 'an unlogged set are saved by the timed save'}',
      (tester) async {
        real.setPhone(tester, width: 412);
        final harness = real.ScreenHarness();
        addTearDown(harness.close);
        await harness.open(tester);
        final settings = harness.settings;
        await tester.runAsync(() => settings.setRirControls(RirControls.show));
        final store = FakeDraftStore();
        final controller = ActiveSessionController(draftStore: store);
        final a = _typedSet(
          'typed-a',
          _typedEvidence(load: '60', unit: 'kg'),
          done: logged,
        );
        final b = _typedSet('typed-b', _typedEvidence(context: 'Machine B'));
        final block = _block(warm: [], work: [a, b])
          ..catalogSelection = a.catalog!.selection;
        controller.seedForTest(_draftWith([block]));
        if (logged) controller.focusSet(a);
        final manager = SessionManager(draftStore: store)..register(controller);
        await tester.pumpWidget(_harness(controller, settings: settings));
        await tester.pump(const Duration(milliseconds: 400));
        expect(controller.liveSet!.set, same(a));
        final heard = <bool>[];
        controller.addListener(() => heard.add(controller.notifyingValueTick));
        SetState saved() => store.saved!.blocks.single.workingSets.first;

        /// Runs [act], then checks how its change reached the store.
        Future<void> expectWritten(
          String what,
          Future<void> Function() act,
          void Function(SetState stored) check,
        ) async {
          heard.clear();
          final saves = store.saveCount;
          await act();
          await tester.pump();
          expect(heard, isNotEmpty, reason: what);
          expect(heard, everyElement(!logged), reason: what);
          if (logged) {
            expect(store.saveCount, saves + 1, reason: '$what: at once');
            check(saved());
          } else {
            expect(store.saveCount, saves, reason: '$what: no flush at once');
            await tester.pump(
              ActiveSessionController.timedSaveInterval -
                  const Duration(milliseconds: 1),
            );
            expect(store.saveCount, saves, reason: '$what: not before');
            await tester.pump(const Duration(milliseconds: 1));
            expect(store.saveCount, saves + 1, reason: '$what: timed save');
            check(saved());
          }
        }

        await tester.tap(find.byKey(const Key('catalog-ruler-reported_load')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.enterText(
          find.byKey(const Key('number-entry-field')),
          '62.5',
        );
        await tester.pump();
        await expectWritten(
          'typed value',
          () => tester.tap(find.byKey(const Key('number-entry-done'))),
          (stored) =>
              expect(stored.catalog!.metrics['reported_load']!.raw, '62.5'),
        );
        expect(a.catalog!.metrics['reported_load']!.raw, '62.5');
        await tester.pump(const Duration(milliseconds: 400));
        final chip = find.descendant(
          of: find.byType(LiveSetCard),
          matching: find.byKey(const Key('rir-2')),
        );
        await tester.ensureVisible(chip);
        await tester.pump(const Duration(milliseconds: 400));
        await expectWritten(
          'effort chip',
          () => tester.tap(chip),
          (stored) => expect(stored.rir, 2),
        );
        expect(a.rir, 2);
        expect(tester.takeException(), isNull);
        await _teardown(tester);
        manager.dispose();
        controller.dispose();
      },
    );
  }

  // Catalog send follow-ups D3 and F3: no block the app builds lacks a
  // selection, so Add set and Add warm-up (both in the exercise menu) on one
  // show the existing save failure and change nothing.
  testWidgets('Add set and Add warm-up on a block without a selection show '
      'the save failure and change nothing', (tester) async {
    real.setPhone(tester, width: 412, height: 2400);
    final l = lookupAppLocalizations(const Locale('en'));
    final controller = ActiveSessionController();
    addTearDown(controller.dispose);
    final squat = _block(
      warm: [],
      work: [
        SetState(
          id: 'q1',
          weightKg: 100,
          reps: 8,
          rir: 1,
          isWarmup: false,
          done: false,
        ),
      ],
    );
    // Logged, so the live card stays on the catalog block.
    final native = BlockState(
      exercise: _bench,
      resolved: const ResolvedSlot(
        exercise: _bench,
        workSets: 1,
        warmupSets: 0,
        repLow: 8,
        repHigh: 10,
        rirLow: 1,
        rirHigh: 1,
      ),
      warmupSets: [],
      workingSets: [
        SetState(
          id: 'b1',
          weightKg: 80,
          reps: 8,
          rir: 1,
          isWarmup: false,
          done: true,
        ),
      ],
      expanded: true,
    );
    controller.seedForTest(_draftWith([squat, native]));
    final before = jsonEncode(controller.draft.toJson());
    final edited = controller.hasEdits;
    await tester.pumpWidget(_harness(controller));
    await tester.pump(const Duration(milliseconds: 400));

    Future<void> pick(String menu, String label) async {
      await tester.ensureVisible(find.byKey(ValueKey(menu)));
      await tester.tap(find.byKey(ValueKey(menu)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text(label));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    await pick('block-menu-bench', l.sessionAddSet);
    expect(find.text(l.catalogSaveFailed), findsOneWidget);
    expect(jsonEncode(controller.draft.toJson()), before);
    expect(controller.hasEdits, edited);
    await tester.pump(const Duration(seconds: 5));

    await pick('block-menu-bench', l.sessionAddWarmupSet);
    expect(find.text(l.catalogSaveFailed), findsOneWidget);
    expect(jsonEncode(controller.draft.toJson()), before);
    expect(controller.hasEdits, edited);
    await tester.pump(const Duration(seconds: 5));

    // Control: on the catalog block both add a set.
    await pick('block-menu-squat', l.sessionAddSet);
    await pick('block-menu-squat', l.sessionAddWarmupSet);
    expect(squat.workingSets, hasLength(2));
    expect(squat.warmupSets, hasLength(1));
    expect(find.text(l.catalogSaveFailed), findsNothing);
    await _teardown(tester);
  });

  testWidgets('long-pressing a block header opens exercise reordering', (
    tester,
  ) async {
    final controller = ActiveSessionController();
    final squat = _block(
      warm: [],
      work: [
        SetState(
          id: 'q1',
          weightKg: 100,
          reps: 8,
          rir: 1,
          isWarmup: false,
          done: true,
        ),
      ],
    )..expanded = false;
    final bench = _block(
      warm: [],
      work: [
        SetState(
          id: 'b1',
          weightKg: 80,
          reps: 8,
          rir: 1,
          isWarmup: false,
          done: false,
        ),
      ],
      ex: _bench,
    );
    controller.seedForTest(_draftWith([squat, bench]));

    await tester.pumpWidget(_harness(controller));
    await tester.pump(const Duration(milliseconds: 400));

    await tester.longPress(find.text('Squat'));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(tester.takeException(), isNull);
    expect(find.text('Reorder exercises'), findsOneWidget);
    expect(find.byKey(const ValueKey('reorder-handle-bench')), findsOneWidget);

    await _teardown(tester);
  });

  for (final mode in ['log', 'next']) {
    testWidgets('catalog $mode settles a fling on its own immutable evidence', (
      tester,
    ) async {
      real.setPhone(tester, width: 412);
      final controller = ActiveSessionController();
      addTearDown(controller.dispose);
      final a = _typedSet('typed-a', _typedEvidence(load: '60', unit: 'kg'));
      final b = _typedSet('typed-b', _typedEvidence(context: 'Machine B'));
      final block = _block(warm: [], work: [a, b])
        ..catalogSelection = a.catalog!.selection;
      controller.seedForTest(_draftWith([block]));
      await tester.pumpWidget(_harness(controller));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(LiveSetCard), findsOneWidget);
      expect(find.byType(CatalogSetValuesEditor), findsOneWidget);
      expect(find.byType(SetLine), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      await tester.fling(
        find.byKey(const Key('catalog-ruler-reported_load')),
        const Offset(-150, 0),
        3000,
      );
      await tester.pump(const Duration(milliseconds: 32));
      final shown = a.catalog!.toJson();
      if (mode == 'log') {
        await tester.tap(find.byKey(const Key('log-set-bar')));
      } else {
        await tester.ensureVisible(find.byType(SetLine));
        await tester.tap(find.byType(SetLine));
      }
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(a.catalog!.toJson(), shown);
      expect(a.done, mode == 'log');
      expect(controller.liveSet!.set, same(b));
      expect(b.catalog!.metrics['reported_load']!.raw, '020.500');
      expect(b.catalog!.metrics['reported_load']!.unit, 'lb');
      expect(controller.resting, mode == 'log');
      expect(tester.takeException(), isNull);
      await _teardown(tester);
    });
  }

  testWidgets(
    'catalog modal, done correction and RIR use the incumbent focused card',
    (tester) async {
      real.setPhone(tester, width: 412);
      final controller = ActiveSessionController();
      addTearDown(controller.dispose);
      final a = _typedSet('typed-a', _typedEvidence())..rir = 99;
      final b = _typedSet('typed-b', _typedEvidence(context: 'Machine B'));
      final block = _block(warm: [], work: [a, b])
        ..catalogSelection = a.catalog!.selection;
      final repeat =
          _block(
              warm: [],
              work: [_typedSet('repeat', _typedEvidence(context: 'Machine C'))],
            )
            ..catalogSelection = _typedEvidence(context: 'Machine C').selection
            ..expanded = false;
      controller.seedForTest(_draftWith([block, repeat]));
      final harness = real.ScreenHarness();
      addTearDown(harness.close);
      await harness.open(tester);
      final settings = harness.settings;
      await tester.runAsync(() => settings.setRirControls(RirControls.show));
      await tester.pumpWidget(_harness(controller, settings: settings));
      await tester.pump(const Duration(milliseconds: 400));
      final before = a.catalog!.toJson();
      await tester.tap(find.byKey(const Key('catalog-ruler-reported_load')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const Key('number-entry-field')), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('number-entry-field')),
        '060.250000000000001',
      );
      expect(
        a.catalog!.toJson(),
        before,
        reason: 'the modal protects uncommitted input',
      );
      await tester.pump();
      expect(
        find.byKey(const Key('number-entry-done')).hitTestable(),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('number-entry-done')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(a.catalog!.metrics['reported_load']!.raw, '060.250000000000001');
      expect(a.catalog!.metrics['reported_load']!.unit, 'kg');
      expect(a.catalog!.metrics['repetitions']!.raw, '08');
      await tester.tap(find.byKey(const Key('log-set-bar')));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(a.done, isTrue);
      final feedback = tester.widget<ConfirmedSetFeedback>(
        find.byType(ConfirmedSetFeedback),
      );
      expect(feedback.event, greaterThan(0));
      expect(feedback.loggedSet, same(a));
      expect(controller.rirPromptSetId, a.id);
      expect(a.rir, 99, reason: 'logging never normalizes an untouched RIR');
      final prompt = find.descendant(
        of: find.byType(SetLine).first,
        matching: find.byKey(const Key('rir-2')),
      );
      await tester.ensureVisible(prompt);
      await tester.tap(prompt);
      await tester.pump();
      expect(a.rir, 2);
      // The line no longer repeats the exercise; tap the logged line itself.
      final compactLabel = find.byType(SetLine).first;
      await Scrollable.ensureVisible(
        tester.element(compactLabel),
        alignment: .5,
      );
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(compactLabel.hitTestable(), findsOneWidget);
      await tester.tap(compactLabel);
      await tester.pump();
      expect(controller.liveSet!.set, same(a));
      // The set that was open folds closed while this one folds open.
      await tester.pump(const Duration(milliseconds: 800));
      expect(find.byType(LiveSetCard), findsOneWidget);
      // Tapping the selected chip clears the RIR (no Clear RIR button).
      final selected = find.descendant(
        of: find.byType(LiveSetCard),
        matching: find.byKey(const Key('rir-2')),
      );
      await tester.ensureVisible(selected);
      await tester.tap(selected);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(a.rir, isNull);
      final notDone = find.byKey(const Key('live-mark-not-done'));
      await Scrollable.ensureVisible(tester.element(notDone), alignment: .5);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(notDone);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(a.done, isFalse);
      expect(controller.liveSet!.set, same(a));
      expect(block.blockId, isNot(repeat.blockId));
      expect(b.catalog!.selection.contextLabel, 'Machine B');
      expect(
        repeat.workingSets.single.catalog!.selection.contextLabel,
        'Machine C',
      );
      commitPendingInput();
      expect(tester.takeException(), isNull);
      await _teardown(tester);
    },
  );

  for (final width in [320.0, 412.0]) {
    for (final scale in [1.0, 2.0]) {
      for (final brightness in Brightness.values) {
        for (final code in ['en', 'de', 'es', 'it']) {
          testWidgets(
            'typed workout hierarchy $width $scale $code ${brightness.name}',
            (tester) async {
              real.setPhone(tester, width: width, textScale: scale);
              final controller = ActiveSessionController();
              addTearDown(controller.dispose);
              final evidence = _typedEvidence(profile: 'distance_duration');
              final a = _typedSet('duration-a', evidence);
              final b = _typedSet(
                'duration-b',
                _typedEvidence(
                  profile: 'distance_duration',
                  context: 'Other setup',
                ),
                done: true,
              );
              final block = _block(warm: [], work: [a, b])
                ..catalogSelection = a.catalog!.selection;
              controller.seedForTest(_draftWith([block]));
              await tester.pumpWidget(
                _harness(
                  controller,
                  locale: Locale(code),
                  brightness: brightness,
                ),
              );
              await tester.pump(const Duration(milliseconds: 400));
              expect(find.byType(LiveSetCard), findsOneWidget);
              expect(find.byType(SetLine), findsOneWidget);
              expect(find.byType(CatalogSetValuesEditor), findsOneWidget);
              expect(find.byType(TextField), findsNothing);
              expect(
                find.byKey(const Key('catalog-ruler-duration')),
                findsOneWidget,
              );
              expect(
                find.byKey(const Key('catalog-ruler-distance')),
                findsOneWidget,
              );
              expect(find.textContaining('kg'), findsNothing);
              expect(find.textContaining('8–10'), findsNothing);
              expect(tester.takeException(), isNull);
              await _teardown(tester);
            },
          );
        }
      }
    }
  }

  for (final brightness in Brightness.values) {
    for (final language in ['en', 'de', 'it']) {
      testWidgets('narrow-enlarged-header $language ${brightness.name}', (
        tester,
      ) async {
        real.setPhone(tester, width: 320, textScale: 2);
        final controller = ActiveSessionController()
          ..seedForTest(real.longDraft());
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          _harness(
            controller,
            locale: Locale(language),
            brightness: brightness,
          ),
        );
        await tester.pump(const Duration(milliseconds: 400));
        final title = find.byKey(const ValueKey('block-title-ex1'));
        expect(tester.renderObject<RenderFitLabel>(title).ellipsized, isFalse);
        expect(tester.getSize(title).height, greaterThan(50));
        final l = lookupAppLocalizations(Locale(language));
        // The sub-label is the block's context alone: no muscle, no
        // separator in front of it.
        for (final label in tester.widgetList<FitLabel>(
          find.byType(FitLabel),
        )) {
          expect(label.text?.startsWith('${l.muscleChest} ·'), isNot(isTrue));
          expect(label.text?.trimLeft().startsWith('·'), isNot(isTrue));
        }
        expect(
          tester.getSize(find.byKey(const ValueKey('block-menu-ex1'))).height,
          greaterThanOrEqualTo(48),
        );
        final reps = find.byKey(const Key('catalog-ruler-repetitions'));
        await tester.ensureVisible(reps);
        await tester.pumpAndSettle();
        expect(
          tester.getRect(reps).bottom,
          lessThanOrEqualTo(
            tester.getRect(find.byKey(const Key('log-set-bar'))).top,
          ),
        );
        expect(tester.getRect(reps).top, greaterThanOrEqualTo(0));
        expect(tester.takeException(), isNull);
        await _teardown(tester);
      });
    }
  }

  testWidgets(
    'catalog live label omits only duplicate header identity and retains a different set context',
    (tester) async {
      real.setPhone(tester, width: 412);
      final controller = ActiveSessionController();
      addTearDown(controller.dispose);
      final a = _typedSet('same-header', _typedEvidence());
      final b = _typedSet(
        'different-context',
        _typedEvidence(context: 'Machine B'),
      );
      final block = _block(warm: [], work: [a, b])
        ..catalogSelection = a.catalog!.selection;
      controller.seedForTest(_draftWith([block]));
      final before = [a.toJson(), b.toJson()];
      await tester.pumpWidget(_harness(controller));
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        find.descendant(
          of: find.byType(LiveSetCard),
          matching: find.textContaining('Synthetic execution'),
        ),
        findsNothing,
      );
      controller.focusSet(b);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(LiveSetCard),
          matching: find.text('Synthetic execution · Machine B'),
        ),
        findsOneWidget,
      );
      expect([a.toJson(), b.toJson()], before);
      await _teardown(tester);
    },
  );

  for (final scale in [1.0, 2.0]) {
    testWidgets(
      'catalog card: one dim last line, no use-last button, short log bar at 320dp $scale×',
      (tester) async {
        real.setPhone(tester, width: 320, textScale: scale);
        final controller = ActiveSessionController();
        addTearDown(controller.dispose);
        final a = _typedSet('typed-a', _typedEvidence(load: '18', unit: 'kg'));
        final block = _block(warm: [], work: [a])
          ..catalogSelection = a.catalog!.selection;
        final ago = DateTime.now().subtract(const Duration(days: 3));
        block.catalogLastMetrics[a.catalog!.selection.compatibilityKey] =
            _typedEvidence(load: '18', unit: 'kg').metrics;
        block.lastTop = (
          weight: 18,
          reps: 8,
          date:
              '${ago.year}-${ago.month.toString().padLeft(2, '0')}-${ago.day.toString().padLeft(2, '0')}',
        );
        controller.seedForTest(_draftWith([block]));
        final before = a.catalog!.toJson();
        await tester.pumpWidget(_harness(controller));
        await tester.pump(const Duration(milliseconds: 400));
        final reference = find.byKey(const Key('catalog-last-reference'));
        expect(reference, findsOneWidget);
        expect(
          tester.widget<FitLabel>(reference).text,
          'last 18 kg × 08 · 3d ago',
        );
        // The first-time line shows only where there is no last session.
        expect(find.byKey(const Key('live-first-time')), findsNothing);
        expect(find.text('Use last values'), findsNothing);
        expect(find.textContaining('Load (kg):'), findsNothing);
        expect(find.text('Log set 1'), findsOneWidget);
        expect(
          tester.getSemantics(find.byKey(const Key('log-set-bar'))).label,
          'Log set 1',
        );
        expect(a.catalog!.toJson(), before);
        expectNoSplitWords(tester);
        expect(tester.takeException(), isNull);
        // The captions compare with that same line, and follow the value.
        expect(find.text('same as last time'), findsNWidgets(2));
        controller.updateCatalogMetric(a, 'reported_load', '20.5', unit: 'kg');
        await tester.pump();
        expect(find.text('+2.5 vs last time'), findsOneWidget);
        expect(find.text('same as last time'), findsOneWidget);
        expectNoSplitWords(tester);
        expect(tester.takeException(), isNull);
        await _teardown(tester);
      },
    );
  }

  testWidgets('a warm-up is not compared with the last working set', (
    tester,
  ) async {
    real.setPhone(tester, width: 412);
    final controller = ActiveSessionController();
    addTearDown(controller.dispose);
    final warm = _typedSet(
      'typed-warm',
      _typedEvidence(load: '40', unit: 'kg'),
      warmup: true,
    );
    final work = _typedSet(
      'typed-work',
      _typedEvidence(load: '60', unit: 'kg'),
    );
    final block = _block(warm: [warm], work: [work])
      ..catalogSelection = work.catalog!.selection;
    block.catalogLastMetrics[work.catalog!.selection.compatibilityKey] =
        _typedEvidence(load: '57.5', unit: 'kg').metrics;
    controller.seedForTest(_draftWith([block]));
    controller.focusSet(warm);
    await tester.pumpWidget(_harness(controller));
    await tester.pump(const Duration(milliseconds: 400));
    final change = find.byKey(const Key('set-field-change'));
    final reference = find.byKey(const Key('catalog-last-reference'));
    // The ruler stands in the same place for both kinds of set.
    double rulerTop() =>
        tester.getTopLeft(find.byType(RulerPicker).first).dy -
        tester.getTopLeft(find.byType(LiveSetCard)).dy;
    expect(reference, findsOneWidget);
    expect(change, findsNothing);
    final top = rulerTop();
    controller.focusSet(work);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('+2.5 vs last time'), findsOneWidget);
    expect(find.text('same as last time'), findsOneWidget);
    expect(reference, findsOneWidget);
    expect(rulerTop(), closeTo(top, .5));
    await _teardown(tester);
  });

  // Plan 2026-12-18 D3, A5.
  testWidgets('a catalog set without history has no last line: the '
      'first-time line stands where it would be', (tester) async {
    real.setPhone(tester, width: 412);
    final controller = ActiveSessionController();
    addTearDown(controller.dispose);
    final a = _typedSet('typed-a', _typedEvidence(load: '18', unit: 'kg'));
    final block = _block(warm: [], work: [a])
      ..catalogSelection = a.catalog!.selection;
    controller.seedForTest(_draftWith([block]));
    await tester.pumpWidget(_harness(controller));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(LiveSetCard), findsOneWidget);
    expect(find.byKey(const Key('catalog-last-reference')), findsNothing);
    expect(find.textContaining('last '), findsNothing);
    final first = find.byKey(const Key('live-first-time'));
    expect(first, findsOneWidget);
    expect(find.text('First time'), findsOneWidget);
    expect(find.byKey(const Key('set-field-change')), findsNothing);
    expect(
      find.descendant(of: find.byType(LiveSetCard), matching: first),
      findsOneWidget,
    );
    // Another setup of the same exercise has its own history: the line
    // follows the set's setup, not the exercise.
    block.catalogLastMetrics[_typedEvidence(
      context: 'Machine B',
    ).selection.compatibilityKey] = _typedEvidence(
      load: '18',
      unit: 'kg',
    ).metrics;
    controller.valueChanged(a);
    await tester.pump();
    expect(first, findsOneWidget);
    block.catalogLastMetrics[a.catalog!.selection.compatibilityKey] =
        _typedEvidence(load: '18', unit: 'kg').metrics;
    controller.valueChanged(a);
    await tester.pump();
    expect(first, findsNothing);
    expect(find.byKey(const Key('catalog-last-reference')), findsOneWidget);
    await _teardown(tester);
  });

  testWidgets(
    'logging a catalog set without its required values toasts and changes nothing',
    (tester) async {
      real.setPhone(tester, width: 412);
      final controller = ActiveSessionController();
      addTearDown(controller.dispose);
      final a = _typedSet('typed-a', _typedEvidence(load: ''));
      final block = _block(warm: [], work: [a])
        ..catalogSelection = a.catalog!.selection;
      controller.seedForTest(_draftWith([block]));
      final before = jsonEncode(controller.draft.toJson());
      await tester.pumpWidget(_harness(controller));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Log set 1'), findsOneWidget);
      await tester.tap(find.byKey(const Key('log-set-bar')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final l = lookupAppLocalizations(const Locale('en'));
      expect(find.text(l.catalogRequired), findsOneWidget);
      expect(a.done, isFalse);
      expect(controller.resting, isFalse);
      expect(jsonEncode(controller.draft.toJson()), before);
      expect(tester.takeException(), isNull);
      await _teardown(tester);
    },
  );

  for (final unit in Unit.values) {
    testWidgets(
      'a seeded set (no plan values, no history) shows no — on either ruler '
      'and logs from the bar without the required notice (${unit.name})',
      (tester) async {
        real.setPhone(tester, width: 412);
        final units = UnitService();
        addTearDown(units.dispose);
        // Unbound display units: the switch applies, its write is refused.
        await units.setUnit(unit).catchError((_) {});
        final controller = ActiveSessionController();
        addTearDown(controller.dispose);
        // Built before the screen in kg, as the launcher builds it.
        final block = buildCatalogBlock(
          resolved: const ResolvedSlot(
            exercise: _compound,
            workSets: 2,
            warmupSets: 0,
            repLow: 8,
            repHigh: 12,
            rirLow: null,
            rirHigh: null,
          ),
          selection: _typedEvidence().selection,
          repRange: (low: 10, high: 12),
        );
        controller.seedForTest(_draftWith([block]));
        await tester.pumpWidget(_harness(controller, unit: units));
        await tester.pump(const Duration(milliseconds: 400));
        final set = block.workingSets.first;
        // The screen opens the seed in the displayed unit.
        expect(controller.loadUnit, unit.name);
        for (final metric in ['reported_load', 'repetitions']) {
          final ruler = tester.widget<RulerPicker>(
            find.byKey(ValueKey('catalog-ruler-$metric')),
          );
          expect(ruler.format(ruler.value), isNot('—'), reason: metric);
          expect(
            ruler.format(ruler.value),
            metric == 'repetitions' ? '10' : '0',
          );
        }
        await tester.tap(find.byKey(const Key('log-set-bar')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        final l = lookupAppLocalizations(const Locale('en'));
        expect(find.text(l.catalogRequired), findsNothing);
        expect(set.done, isTrue);
        // Stored as typing 0 and 10 in the displayed unit would store.
        expect(
          set.catalog!.storedBytes,
          CatalogSetEvidence(
            selection: set.catalog!.selection,
            metrics: {
              'reported_load': CatalogMetricEvidence.fromInput(
                '0',
                metric: 'reported_load',
                unit: unit.name,
              ),
              'repetitions': CatalogMetricEvidence.fromInput(
                '10',
                metric: 'repetitions',
                unit: 'count',
              ),
            },
          ).storedBytes,
        );
        expect(tester.takeException(), isNull);
        await _teardown(tester);
      },
    );
  }

  testWidgets('supersets and drop sets: a record set gives the record haptic '
      'for its own log only, not again for its drop', (tester) async {
    final haptics = <Object?>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method.startsWith('HapticFeedback')) haptics.add(call.arguments);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final controller = ActiveSessionController();
    addTearDown(controller.dispose);
    final evidence = _typedEvidence(load: '60', unit: 'kg');
    final set = _typedSet('typed-a', evidence);
    final block = _block(warm: [], work: [set, _typedSet('typed-b', evidence)]);
    block.catalogBaselines[evidence.selection.compatibilityKey] =
        CatalogMetricEvidence.fromInput(
          '50',
          metric: 'reported_load',
          unit: 'kg',
        );
    controller.seedForTest(_draftWith([block]));
    controller.addDrop(block, set);
    await tester.pumpWidget(_harness(controller));
    await tester.pump(const Duration(milliseconds: 400));
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byKey(const Key('log-set-bar')));
      await tester.pump(const Duration(milliseconds: 400));
    }
    expect(set.complete, isTrue);
    expect(haptics, [
      'HapticFeedbackType.heavyImpact',
      'HapticFeedbackType.mediumImpact',
    ]);
    await _teardown(tester);
  });

  testWidgets(
    'backgrounded, the open screen leaves the rest end to the notification',
    (tester) async {
      final haptics = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method.startsWith('HapticFeedback')) {
            haptics.add(call.method);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      final controller = ActiveSessionController();
      addTearDown(controller.dispose);
      final a = SetState(
        id: 'a',
        weightKg: 60,
        reps: 8,
        rir: 1,
        isWarmup: false,
        done: false,
      );
      controller.seedForTest(
        _draftWith([
          _block(warm: [], work: [a]),
        ]),
      );
      await tester.pumpWidget(_harness(controller));
      await tester.pump();
      final manager = tester
          .element(find.byType(ActiveSessionScreen))
          .read<SessionManager>();
      expect(manager.screenOpen, isTrue);

      // Phone locked with the screen open: a rest that ends meanwhile neither
      // buzzes here nor is stopped here, so the scheduled alert stands.
      manager.didChangeAppLifecycleState(AppLifecycleState.paused);
      expect(manager.restEndAlertWanted, isTrue);
      final start = DateTime.now().subtract(const Duration(seconds: 30));
      controller.setRestRaw(start, 10);
      await tester.pump(const Duration(seconds: 2));
      expect(controller.restStart, start);
      expect(haptics, isEmpty);

      // Back in front: the over rest is stopped without a late second buzz.
      manager.didChangeAppLifecycleState(AppLifecycleState.resumed);
      expect(manager.restEndAlertWanted, isFalse);
      await tester.pump(const Duration(seconds: 1));
      expect(controller.restStart, isNull);
      expect(haptics, isEmpty);

      // In the foreground the screen still marks the end itself.
      controller.setRestRaw(DateTime.now(), 60);
      await tester.pump(const Duration(seconds: 1));
      controller.setRestRaw(
        DateTime.now().subtract(const Duration(seconds: 10)),
        10,
      );
      await tester.pump(const Duration(seconds: 1));
      expect(haptics, contains('HapticFeedback.vibrate'));
      expect(controller.restStart, isNull);
      await _teardown(tester);
    },
  );

  for (final code in ['en', 'de', 'es', 'it']) {
    testWidgets(
      'after a catalog log, Next names the set and values at 320dp 2× $code',
      (tester) async {
        real.setPhone(tester, width: 320, textScale: 2);
        final controller = ActiveSessionController();
        addTearDown(controller.dispose);
        final a = _typedSet('typed-a', _typedEvidence(load: '60', unit: 'kg'));
        final b = _typedSet('typed-b', _typedEvidence(context: 'Machine B'));
        final block = _block(warm: [], work: [a, b])
          ..catalogSelection = a.catalog!.selection;
        controller.seedForTest(_draftWith([block]));
        await tester.pumpWidget(_harness(controller, locale: Locale(code)));
        await tester.pump(const Duration(milliseconds: 400));
        final l = lookupAppLocalizations(Locale(code));
        expect(find.text(l.sessionLogSet(1)), findsOneWidget);
        await tester.tap(find.byKey(const Key('log-set-bar')));
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(a.done, isTrue);
        final next = l.sessionRestNext(
          '${l.sessionNextSet(2)} · 020.500 lb × 08',
        );
        expect(find.text(next), findsOneWidget);
        expect(find.text(l.sessionLogSet(2)), findsOneWidget);
        expectNoSplitWords(tester, within: find.byType(SessionHeader));
        expectNoSplitWords(
          tester,
          within: find.byKey(const Key('log-set-bar')),
        );
        expect(tester.takeException(), isNull);
        await _teardown(tester);
      },
    );
  }

  testWidgets(
    'timers frozen while locked: a rest that ended meanwhile gets no late buzz',
    (tester) async {
      final haptics = <String>[], said = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method.startsWith('HapticFeedback')) {
          haptics.add(call.method);
        }
        return null;
      });
      messenger.setMockDecodedMessageHandler<Object?>(
        SystemChannels.accessibility,
        (message) async {
          final map = message as Map<Object?, Object?>;
          if (map['type'] == 'announce') {
            said.add(
              (map['data'] as Map<Object?, Object?>)['message'] as String,
            );
          }
          return null;
        },
      );
      addTearDown(() {
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
        messenger.setMockDecodedMessageHandler<Object?>(
          SystemChannels.accessibility,
          null,
        );
      });
      final controller = ActiveSessionController();
      addTearDown(controller.dispose);
      controller.seedForTest(
        _draftWith([
          _block(
            warm: [],
            work: [
              SetState(
                id: 'a',
                weightKg: 60,
                reps: 8,
                rir: 1,
                isWarmup: false,
                done: false,
              ),
            ],
          ),
        ]),
      );
      controller.setRestRaw(DateTime.now(), 60);
      await tester.pumpWidget(_harness(controller));
      await tester.pump(const Duration(seconds: 1));
      final manager = tester
          .element(find.byType(ActiveSessionScreen))
          .read<SessionManager>();
      expect(haptics, isEmpty, reason: 'rest still running, guards armed');

      // Locked with no tick at all while paused; on unlock the rest has been
      // over for 10 s (the rest-end notification already marked it).
      manager.didChangeAppLifecycleState(AppLifecycleState.paused);
      controller.setRestRaw(
        DateTime.now().subtract(const Duration(seconds: 70)),
        60,
      );
      manager.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await tester.pump(const Duration(seconds: 1));
      expect(controller.restStart, isNull, reason: 'the over rest is stopped');
      expect(haptics, isEmpty);
      expect(said, isEmpty);
      await _teardown(tester);
    },
  );

  // ── Plan 2026-12-18 D5/D7: the exercise menu and closing any exercise ──

  SetState pending(String id, {bool done = false}) => SetState(
    id: id,
    weightKg: 100,
    reps: 5,
    rir: 1,
    isWarmup: false,
    done: done,
  );

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  // A7: without a catalog variant neither Show exercise nor the setup row shows.
  for (final count in [1, 2]) {
    testWidgets('the exercise menu of $count exercise(s): Add set, warm-up, '
        'Superset, Reorder (${count == 1 ? 'disabled' : 'enabled'}), Remove', (
      tester,
    ) async {
      final controller = ActiveSessionController();
      addTearDown(controller.dispose);
      controller.seedForTest(
        _draftWith([
          _block(warm: [], work: [pending('q1')]),
          if (count == 2) _block(warm: [], work: [pending('b1')], ex: _bench),
        ]),
      );
      await tester.pumpWidget(_harness(controller));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byKey(const ValueKey('block-menu-squat')));
      await settle(tester);
      final l = AppLocalizations.of(
        tester.element(find.byType(ActiveSessionScreen)),
      );
      expect(sheetRows(tester), [
        (label: l.sessionAddSet, icon: AlkionGlyph.add, enabled: true),
        (label: l.sessionAddWarmupSet, icon: AlkionGlyph.flame, enabled: true),
        (label: l.sessionSupersetWith, icon: AlkionGlyph.link, enabled: true),
        (
          label: l.sessionReorderExercises,
          icon: AlkionGlyph.reorder,
          enabled: count > 1,
        ),
        (
          label: l.sessionRemoveExercise,
          icon: AlkionGlyph.delete,
          enabled: true,
        ),
      ]);
      for (final gone in ['Move up', 'Move down', 'Add again']) {
        expect(find.text(gone), findsNothing);
      }
      await _teardown(tester);
    });
  }

  // A9: a workout's only exercise, holding the next set, closes and opens.
  testWidgets('the header closes and opens the only exercise, the one with '
      'the next set, and the closed state is saved', (tester) async {
    final semantics = tester.ensureSemantics();
    final controller = ActiveSessionController();
    addTearDown(controller.dispose);
    final squat = _block(warm: [], work: [pending('q1'), pending('q2')]);
    controller.seedForTest(_draftWith([squat]));
    var notified = 0;
    controller.addListener(() => notified++);
    await tester.pumpWidget(_harness(controller));
    await tester.pump(const Duration(milliseconds: 400));
    final header = find.byKey(const ValueKey('block-title-squat'));
    expect(find.byType(LiveSetCard), findsOneWidget);
    expect(
      tester.getSemantics(header).flagsCollection.isExpanded,
      Tristate.isTrue,
    );

    await tester.tap(header);
    await settle(tester);
    expect(squat.expanded, isFalse);
    expect(notified, 1, reason: 'a fold is an immediate, saved change');
    expect(find.byType(LiveSetCard), findsNothing);
    expect(
      tester.getSemantics(header).flagsCollection.isExpanded,
      Tristate.isFalse,
    );
    expect(controller.liveSet!.set.id, 'q1', reason: 'the bar keeps its set');

    // The draft keeps it: a resumed workout opens with the exercise closed.
    final resumed = ActiveSessionController();
    addTearDown(resumed.dispose);
    resumed.seedForTest(
      SessionDraft.fromJson(
        jsonDecode(jsonEncode(controller.draft.toJson()))
            as Map<String, dynamic>,
      ),
    );
    expect(resumed.draft.blocks.single.expanded, isFalse);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(_harness(resumed));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(LiveSetCard), findsNothing);
    expect(find.byType(LiveSetCard, skipOffstage: false), findsOneWidget);

    await tester.tap(header);
    await settle(tester);
    expect(resumed.draft.blocks.single.expanded, isTrue);
    expect(find.byType(LiveSetCard), findsOneWidget);
    semantics.dispose();
    await _teardown(tester);
  });

  // A9: the log bar logs the closed exercise's set; the exercise stays
  // closed while its next set is in it, and the next exercise opens.
  testWidgets('logging with the exercise closed logs its set and opens the '
      'next exercise', (tester) async {
    final controller = ActiveSessionController();
    addTearDown(controller.dispose);
    final squat = _block(warm: [], work: [pending('q1'), pending('q2')]);
    final bench = _block(warm: [], work: [pending('b1')], ex: _bench)
      ..expanded = false;
    // Closed exercises below, so the list can scroll.
    final extras = [
      for (var i = 0; i < 6; i++)
        _block(
          warm: [],
          work: [pending('x$i')],
          ex: Exercise(
            id: 'x$i',
            name: 'Extra $i',
            slug: 'x$i',
            compound: true,
            isTemplate: false,
          ),
        )..expanded = false,
    ];
    controller.seedForTest(_draftWith([squat, bench, ...extras]));
    await tester.pumpWidget(_harness(controller));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const ValueKey('block-title-squat')));
    await settle(tester);
    expect(squat.expanded, isFalse);
    final list = tester
        .state<ScrollableState>(
          real.verticalScrollableIn(find.byType(ActiveSessionScreen)),
        )
        .position;
    expect(list.pixels, 0);
    expect(list.maxScrollExtent, greaterThan(0));

    await tester.tap(find.byKey(const Key('log-set-bar')));
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(
      list.pixels,
      0,
      reason: 'the closed exercise\'s offstage card is not scrolled to',
    );
    expect(squat.workingSets.map((s) => s.done), [true, false]);
    expect(controller.liveSet!.set.id, 'q2');
    expect(squat.expanded, isFalse, reason: 'still closed: q2 is in it');
    expect(bench.expanded, isFalse);
    expect(find.byType(LiveSetCard), findsNothing);

    await tester.tap(find.byKey(const Key('log-set-bar')));
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(squat.workingSets.map((s) => s.done), [true, true]);
    expect(controller.liveSet!.set.id, 'b1');
    expect(bench.expanded, isTrue, reason: 'moving on opens the exercise');
    expect(find.byType(LiveSetCard), findsOneWidget);
    await _teardown(tester);
  });

  // ── Plan 2026-12-18 D8, D9: the open set closes; the bar names values ──

  /// The row of set [id], closed.
  Finder lineOf(String id) => find.descendant(
    of: find.byKey(ValueKey(id)),
    matching: find.byType(SetLine),
  );
  final bar = find.byKey(const Key('log-set-bar'));
  final title = find.byKey(const Key('live-set-title'));
  final loadRuler = find.byKey(const Key('catalog-ruler-reported_load'));

  /// The bar's label for [action] with [values] not on screen.
  String named(String action, String values) =>
      '$action · ${values.replaceAll(' ', ' ')}';

  /// Whether keyboard focus sits inside a values editor.
  bool focusInEditor() =>
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<CatalogSetValuesEditor>() !=
      null;

  SetState heavy(String id) => SetState(
    id: id,
    weightKg: 120,
    reps: 3,
    rir: 1,
    isWarmup: false,
    done: false,
  );

  // A10, A11: closing keeps the bar's set; the bar then names what it logs.
  testWidgets('the open set closes on its title row: the bar keeps its set '
      'and names its values, its row is marked next, a tap logs exactly '
      'those values and the next set stays closed', (tester) async {
    final controller = ActiveSessionController();
    addTearDown(controller.dispose);
    final q1 = pending('q1'), q2 = heavy('q2'), q3 = pending('q3');
    final squat = _block(warm: [], work: [q1, q2, q3]);
    controller.seedForTest(_draftWith([squat]));
    await tester.pumpWidget(_harness(controller));
    await tester.pump(const Duration(milliseconds: 400));
    // Open, the bar reads as it always did.
    expect(find.text('Log set 1'), findsOneWidget);
    expect(find.byType(LiveSetCard), findsOneWidget);
    final saved = jsonEncode(controller.snapshot().toJson());

    await tester.tap(title);
    await settle(tester);
    expect(controller.liveSet!.set, same(q1), reason: 'the bar keeps its set');
    expect(controller.liveSetOpen, isFalse);
    expect(
      jsonEncode(controller.snapshot().toJson()),
      saved,
      reason: 'open or closed is not in the draft',
    );
    expect(find.byType(LiveSetCard, skipOffstage: false), findsNothing);
    expect(find.byType(RulerPicker, skipOffstage: false), findsNothing);
    expect(tester.widget<SetLine>(lineOf('q1')).next, isTrue);
    expect(tester.widget<SetLine>(lineOf('q2')).next, isFalse);
    expect(find.byKey(const Key('live-set-rail')), findsOneWidget);
    final label = named('Log set 1', '100 kg × 5');
    expect(find.text(label), findsOneWidget);
    expect(find.text('Log set 1'), findsNothing);
    expect(find.bySemanticsLabel(label), findsOneWidget);

    final before = jsonEncode(q1.catalog!.toJson());
    await tester.tap(bar);
    await settle(tester);
    expect(q1.done, isTrue);
    expect(jsonEncode(q1.catalog!.toJson()), before);
    expect(controller.liveSet!.set, same(q2));
    expect(controller.liveSetOpen, isFalse, reason: 'the next stays closed');
    expect(find.byType(LiveSetCard, skipOffstage: false), findsNothing);
    expect(tester.widget<SetLine>(lineOf('q2')).next, isTrue);
    expect(find.text(named('Log set 2', '120 kg × 3')), findsOneWidget);
    // A12: the rest row names the same set and the same values.
    expect(find.text('Next · Set 2 · 120 kg × 3'), findsOneWidget);

    // A tap on a row opens that set and makes it the bar's set: its values
    // are on screen again, so the bar stops naming them.
    await tester.ensureVisible(lineOf('q3'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(lineOf('q3'));
    await settle(tester);
    expect(controller.liveSet!.set, same(q3));
    expect(controller.liveSetOpen, isTrue);
    expect(find.byType(LiveSetCard, skipOffstage: false), findsOneWidget);
    expect(find.text('Log set 3'), findsOneWidget);
    expect(find.text('Next · Set 3 · 100 kg × 5'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _teardown(tester);
  });

  // A11: a ruler still gliding is settled before the set closes, so the bar
  // names the settled value and nothing is written after the log.
  testWidgets('closing the set mid-fling settles the ruler: the bar names '
      'that value, logs it while the set still folds, and no later tick is '
      'written', (tester) async {
    final controller = ActiveSessionController();
    addTearDown(controller.dispose);
    final q1 = pending('q1'), q2 = heavy('q2');
    controller.seedForTest(
      _draftWith([
        _block(warm: [], work: [q1, q2]),
      ]),
    );
    await tester.pumpWidget(_harness(controller));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.fling(loadRuler, const Offset(-150, 0), 3000);
    await tester.pump(const Duration(milliseconds: 32));
    await tester.tap(title);
    final settled = syntheticLoadOf(q1);
    expect(settled, isNot('100'), reason: 'the fling moved the value');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 48));
    expect(
      find.byType(RulerPicker, skipOffstage: false),
      findsWidgets,
      reason: 'the editor is still folding closed',
    );
    expect(syntheticLoadOf(q1), settled);
    expect(find.text(named('Log set 1', '$settled kg × 5')), findsOneWidget);
    await tester.tap(bar);
    await tester.pump();
    expect(q1.done, isTrue);
    expect(syntheticLoadOf(q1), settled);
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
    expect(syntheticLoadOf(q1), settled, reason: 'a tick after the log');
    expect(syntheticLoadOf(q2), '120');
    expect(find.byType(RulerPicker, skipOffstage: false), findsNothing);
    expect(focusInEditor(), isFalse);
    expect(tester.takeException(), isNull);
    await _teardown(tester);
  });

  testWidgets('collapsing the exercise mid-fling settles the ruler: the bar '
      'names that value and logs it, and the offstage rulers neither glide '
      'on nor keep focus', (tester) async {
    final controller = ActiveSessionController();
    addTearDown(controller.dispose);
    final q1 = pending('q1'), q2 = heavy('q2');
    final squat = _block(warm: [], work: [q1, q2]);
    controller.seedForTest(_draftWith([squat]));
    await tester.pumpWidget(_harness(controller));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.fling(loadRuler, const Offset(-150, 0), 3000);
    await tester.pump(const Duration(milliseconds: 32));
    await tester.tap(find.byKey(const ValueKey('block-title-squat')));
    final settled = syntheticLoadOf(q1);
    expect(settled, isNot('100'), reason: 'the fling moved the value');
    await settle(tester);
    expect(squat.expanded, isFalse);
    expect(controller.liveSetOpen, isTrue, reason: 'only the exercise closed');
    expect(syntheticLoadOf(q1), settled);
    expect(find.byType(LiveSetCard), findsNothing);
    expect(find.byType(LiveSetCard, skipOffstage: false), findsOneWidget);
    expect(find.text(named('Log set 1', '$settled kg × 5')), findsOneWidget);
    expect(focusInEditor(), isFalse);

    await tester.tap(bar);
    await tester.pump();
    expect(q1.done, isTrue);
    expect(syntheticLoadOf(q1), settled);
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
    expect(syntheticLoadOf(q1), settled, reason: 'a tick after the log');
    expect(syntheticLoadOf(q2), '120');
    expect(controller.liveSet!.set, same(q2));
    expect(squat.expanded, isFalse);
    expect(find.text(named('Log set 2', '120 kg × 3')), findsOneWidget);
    expect(focusInEditor(), isFalse);
    expect(tester.takeException(), isNull);
    await _teardown(tester);
  });

  // A10: with every exercise collapsed the workout is a list of headers.
  testWidgets('with every exercise collapsed the workout is a list of '
      'headers and the bar still names and logs its set', (tester) async {
    final controller = ActiveSessionController();
    addTearDown(controller.dispose);
    final q1 = pending('q1');
    final squat = _block(warm: [], work: [q1, pending('q2')]);
    final bench = _block(warm: [], work: [heavy('b1')], ex: _bench)
      ..expanded = false;
    controller.seedForTest(_draftWith([squat, bench]));
    await tester.pumpWidget(_harness(controller));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const ValueKey('block-title-squat')));
    await settle(tester);
    for (final type in [SetLine, LiveSetTitle, LiveSetCard, RulerPicker]) {
      expect(find.byType(type), findsNothing, reason: '$type');
    }
    expect(find.byKey(const Key('live-set-rail')), findsNothing);
    final first = tester.getRect(
      find.byKey(const ValueKey('block-title-squat')),
    );
    final second = tester.getRect(
      find.byKey(const ValueKey('block-title-bench')),
    );
    expect(
      second.top - first.top,
      inInclusiveRange(48, 100),
      reason: 'one header row follows the other, nothing between them',
    );
    expect(find.text(named('Log set 1', '100 kg × 5')), findsOneWidget);
    await tester.tap(bar);
    await settle(tester);
    expect(q1.done, isTrue);
    expect(syntheticLoadOf(q1), '100');
    expect(squat.expanded, isFalse, reason: 'its next set is in it');
    expect(find.byType(SetLine), findsNothing);
    expect(tester.takeException(), isNull);
    await _teardown(tester);
  });

  // A8, A10: undo, delete and resume with a closed set.
  testWidgets('with the set closed, Undo brings the logged set back as the '
      'bar\'s set, still closed; deleting a logged set asks, moves the bar '
      'on and can be undone', (tester) async {
    final controller = ActiveSessionController();
    addTearDown(controller.dispose);
    final q1 = pending('q1'), q2 = heavy('q2');
    final squat = _block(warm: [], work: [q1, q2]);
    controller.seedForTest(_draftWith([squat]));
    await tester.pumpWidget(_harness(controller));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(title);
    await settle(tester);
    await tester.tap(bar);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(q1.done, isTrue);
    expect(controller.liveSet!.set, same(q2));
    tester.widget<SnackBarAction>(find.byType(SnackBarAction)).onPressed();
    await settle(tester);
    expect(q1.done, isFalse);
    expect(controller.liveSet!.set, same(q1));
    expect(controller.liveSetOpen, isFalse);
    expect(find.byType(LiveSetCard, skipOffstage: false), findsNothing);
    expect(find.text(named('Log set 1', '100 kg × 5')), findsOneWidget);

    // Log it again, open it by its row, and delete it from its foot.
    await tester.tap(bar);
    await settle(tester);
    await tester.tap(lineOf('q1'));
    await settle(tester);
    expect(controller.liveSet!.set, same(q1));
    expect(find.text('Update set 1'), findsOneWidget);
    final delete = find.byKey(const Key('live-delete-set'));
    await tester.ensureVisible(delete);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(delete);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Remove set?'), findsOneWidget);
    await tester.tap(find.text('Remove'));
    await settle(tester);
    expect(squat.workingSets, [q2]);
    expect(controller.liveSet!.set, same(q2), reason: 'the bar moves on');
    expect(find.text('Log set 1'), findsOneWidget);
    tester.widget<SnackBarAction>(find.byType(SnackBarAction)).onPressed();
    await settle(tester);
    expect(squat.workingSets, [q1, q2]);
    expect(q1.done, isTrue, reason: 'restored as it was');
    expect(tester.takeException(), isNull);
    await _teardown(tester);
  });

  testWidgets('a workout resumed after its set was closed opens the bar\'s '
      'set', (tester) async {
    final controller = ActiveSessionController();
    addTearDown(controller.dispose);
    controller.seedForTest(
      _draftWith([
        _block(warm: [], work: [pending('q1', done: true), pending('q2')]),
      ]),
    );
    await tester.pumpWidget(_harness(controller));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(title);
    await settle(tester);
    expect(find.byType(LiveSetCard, skipOffstage: false), findsNothing);
    final resumed = ActiveSessionController();
    addTearDown(resumed.dispose);
    resumed.seedForTest(
      SessionDraft.fromJson(
        jsonDecode(jsonEncode(controller.snapshot().toJson()))
            as Map<String, dynamic>,
      ),
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(_harness(resumed));
    await tester.pump(const Duration(milliseconds: 400));
    expect(resumed.liveSet!.set.id, 'q2');
    expect(resumed.liveSetOpen, isTrue);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('q2')),
        matching: find.byType(LiveSetCard),
      ),
      findsOneWidget,
    );
    expect(find.text('Log set 2'), findsOneWidget);
    await _teardown(tester);
  });

  // A1, A12 in pounds: a seed is built in kg before the screen is up; no
  // text made from a set's values may show it as kilograms.
  group('lb display', () {
    BlockState seeded() => buildCatalogBlock(
      resolved: const ResolvedSlot(
        exercise: _compound,
        workSets: 3,
        warmupSets: 0,
        repLow: 8,
        repHigh: 10,
        rirLow: null,
        rirHigh: null,
      ),
      selection: syntheticSelection(
        _compound.id,
        label: _compound.name,
        externalLoad: true,
      ),
    );

    void expectNoKilograms() {
      expect(
        find.byWidgetPredicate(
          (w) =>
              (w is Text &&
                  (w.data ?? w.textSpan!.toPlainText()).contains('kg')) ||
              (w is RichText && w.text.toPlainText().contains('kg')),
          skipOffstage: false,
        ),
        findsNothing,
      );
    }

    testWidgets('seeds built before the screen is up show as 0 lb on the '
        'pending rows, on the bar with the set closed and on the rest row, '
        'and are logged in pounds', (tester) async {
      final controller = ActiveSessionController();
      addTearDown(controller.dispose);
      final block = seeded();
      final sets = block.workingSets;
      expect(
        sets.map((s) => s.catalog!.metrics['reported_load']!.unit),
        everyElement('kg'),
        reason: 'built before the unit is known',
      );
      controller.seedForTest(_draftWith([block]));
      final unit = UnitService();
      unit.setUnit(Unit.lb).ignore();
      await tester.pumpWidget(_harness(controller, unit: unit));
      await tester.pump(const Duration(milliseconds: 400));
      expect(controller.loadUnit, 'lb');
      expect(find.text('0 lb × 8'), findsNWidgets(2));
      expectNoKilograms();
      await tester.tap(title);
      await settle(tester);
      expect(find.text('0 lb × 8'), findsNWidgets(3));
      expect(find.text(named('Log set 1', '0 lb × 8')), findsOneWidget);
      expectNoKilograms();
      await tester.tap(bar);
      await settle(tester);
      expect(sets.first.done, isTrue);
      expect(sets.first.catalog!.metrics['reported_load']!.unit, 'lb');
      expect(sets.first.catalog!.metrics['reported_load']!.raw, '0');
      expect(find.text('Next · Set 2 · 0 lb × 8'), findsOneWidget);
      expect(find.text(named('Log set 2', '0 lb × 8')), findsOneWidget);
      expectNoKilograms();
      await _teardown(tester);
    });

    testWidgets('a unit changed while the workout is open moves the seeded '
        'rows, the bar and the rest row with it', (tester) async {
      final controller = ActiveSessionController();
      addTearDown(controller.dispose);
      final block = seeded();
      block.workingSets.first.done = true;
      controller.seedForTest(_draftWith([block]));
      controller.startRest(90);
      final unit = UnitService();
      await tester.pumpWidget(_harness(controller, unit: unit));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(title);
      await settle(tester);
      expect(find.text(named('Log set 2', '0 kg × 8')), findsOneWidget);
      expect(find.text('Next · Set 2 · 0 kg × 8'), findsOneWidget);
      unit.setUnit(Unit.lb).ignore();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text(named('Log set 2', '0 lb × 8')), findsOneWidget);
      expect(find.text('Next · Set 2 · 0 lb × 8'), findsOneWidget);
      // The two pending rows; the logged one keeps what was stored.
      expect(find.text('0 lb × 8'), findsNWidgets(2));
      expect(find.text('0 kg × 8'), findsOneWidget);
      await _teardown(tester);
    });
  });
}
