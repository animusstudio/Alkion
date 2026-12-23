import 'dart:async';
import 'dart:io';

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/catalog_ui/catalog_runtime_state.dart';
import 'package:alkion/catalog_ui/catalog_scope.dart';
import 'package:alkion/data/exercise_repository.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/main.dart';
import 'package:alkion/settings/settings_service.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:alkion/widgets/stat_band.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';

import '../support/app_fonts.dart';
import '../support/finished_catalog_workout.dart' show loadAndReps;
import '../support/screen_harness.dart';

/// One working (or warm-up) set to log in a synthetic catalog session.
typedef FixtureSet = ({
  CatalogSelectionEvidence selection,
  String load,
  String reps,
  bool warmup,
  List<(String, String)> drops,
});

FixtureSet fixtureSet(
  CatalogSelectionEvidence selection,
  String load, {
  String reps = '5',
  bool warmup = false,
  List<(String, String)> drops = const [],
}) => (
  selection: selection,
  load: load,
  reps: reps,
  warmup: warmup,
  drops: drops,
);

/// A disposable runtime over the synthetic catalog for Progress's Exercise
/// section: real store, real catalog state, catalog sets finished through the
/// production workout repository. Never reads owner data.
class ProgressCatalogFixture {
  late Directory _temporary;
  late AlkionRuntime runtime;
  late Zone _zone;
  var _sessions = 0;

  CatalogRuntimeState get catalog => runtime.catalog!;
  Zone get zone => _zone;
  LocalDatabase get database => RealZoneDatabase(runtime.store, _zone);

  /// Opens the runtime over the synthetic catalog; [artwork] adds the
  /// variation with reviewed artwork, [targetGroups] a reviewed browse
  /// classification (see [syntheticCatalogBundle]).
  Future<void> open(
    WidgetTester tester, {
    Unit unit = Unit.kg,
    bool artwork = false,
    Map<String, Set<String>>? targetGroups,
  }) async {
    await tester.runAsync(() async {
      _zone = Zone.current;
      _temporary = await Directory.systemTemp.createTemp(
        'alkion-progress-exercise-',
      );
      runtime = await AlkionRuntime.open(
        Directory('${_temporary.path}/dev.animusstudio.alkion.dev'),
        catalogBundle: syntheticCatalogBundle(
          artwork: artwork,
          targetGroups: targetGroups,
        ),
      );
      if (unit == Unit.lb) {
        runtime.units.setUnit(Unit.lb);
        await runtime.units.flushPersistence();
      }
      await initializeDateFormatting();
      await preloadAppFonts();
    });
  }

  CatalogVariant variant(String key) =>
      catalog.bundle.variants.values.firstWhere((v) => v.key == key);

  /// Materializes a setup of the variant [key] (or a custom exercise named
  /// [customName]) and returns its exact selection.
  Future<CatalogSelectionEvidence> setup(
    WidgetTester tester, {
    String? key,
    String? customName,
    String customProfile = 'load_reps',
    String setupId = 'default',
    String? nickname,
  }) async {
    late CatalogSelectionEvidence selection;
    await tester.runAsync(() async {
      final choice = customName != null
          ? CatalogChoice.custom(
              customName,
              customProfile,
              setupId: setupId,
              nickname: nickname,
            )
          : CatalogChoice.variant(
              variant(key!).id,
              setupId: setupId,
              nickname: nickname,
            );
      await catalog.materialize(
        choice,
        ExerciseRepository.local(runtime.store),
        locale: 'en',
      );
      selection = catalog.selectionFor(choice)!;
    });
    return selection;
  }

  /// Finishes one session on [date] with [sets], in order.
  Future<void> log(
    WidgetTester tester,
    String date,
    List<FixtureSet> sets,
  ) async {
    final id = 'progress-session-${_sessions++}';
    await tester.runAsync(() async {
      final store = runtime.store;
      CatalogSetEvidence evidence(FixtureSet set) => CatalogSetEvidence(
        selection: set.selection,
        metrics: {
          for (final metric in set.selection.profile.metrics)
            metric: CatalogMetricEvidence.fromInput(
              metric == 'reported_load'
                  ? set.load
                  : metric == 'repetitions'
                  ? set.reps
                  : '30',
              metric: metric,
              unit: CatalogMetricEvidence.defaultUnit(metric),
            ),
        },
        drops: [for (final (load, reps) in set.drops) loadAndReps(load, reps)],
      );
      final all = [for (final set in sets) evidence(set)];
      final draft = await store.getOptional(
        "SELECT revision FROM local_state WHERE state_kind='draft' AND state_key='active'",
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
      final repo = WorkoutRepository.local(store);
      await repo.commitPrepared(
        repo.prepareFinish(
          write: SessionWrite(
            id: id,
            dateIso: date,
            sets: [
              for (var i = 0; i < sets.length; i++)
                SetWrite(
                  id: '$id-set-$i',
                  exerciseId: sets[i].selection.exerciseId,
                  setNumber: i + 1,
                  weightKg: null,
                  reps: 0,
                  rir: null,
                  isWarmup: sets[i].warmup,
                  catalog: all[i],
                  blockId: '$id-block-$i',
                  originSlotId: 'slot-$i',
                  originSlotRevision: 1,
                ),
            ],
          ),
          baseRevision: 0,
          setBases: {},
          recovery: {
            'draft': {
              'draftId': id,
              'sets': [for (final set in all) set.toJson()],
            },
          },
          draftRevision: revision,
          draftId: id,
        ),
      );
    });
  }

  Widget wrap(
    Widget home, {
    Locale locale = const Locale('en'),
    LocalDatabase? db,
  }) => MultiProvider(
    providers: [
      Provider<LocalDatabase>.value(value: db ?? database),
      ChangeNotifierProvider<UnitService>.value(value: runtime.units),
      ChangeNotifierProvider<SettingsService>.value(value: runtime.settings),
    ],
    child: CatalogScope(
      state: catalog,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildTheme(Brightness.dark, accents[0]),
        locale: locale,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: home is Scaffold ? home : Scaffold(body: home),
      ),
    ),
  );

  /// The value of the cell labelled [label] in the stat band [band].
  static String bandValue(WidgetTester tester, Key band, String label) => tester
      .widget<StatBand>(find.byKey(band))
      .cells
      .firstWhere((c) => c.label == label)
      .value;

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await settleReal(tester, ticks: 5);
    await tester.runAsync(() async {
      await runtime.close();
      await _temporary.delete(recursive: true);
    });
  }
}
