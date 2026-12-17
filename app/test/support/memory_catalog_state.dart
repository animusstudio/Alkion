import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/catalog_ui/catalog_runtime_state.dart';
import 'package:alkion/catalog_ui/catalog_scope.dart';
import 'package:alkion/data/exercise_repository.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/store/local_store.dart';

import 'synthetic_catalog.dart';

const _profileId = 'memory-catalog-test';

/// Test-only store stand-in. The in-memory state below never reads or writes
/// it; any call fails loudly instead of touching a profile.
class _InertDatabase implements LocalDatabase {
  @override
  String get profileId => _profileId;
  @override
  StoreToken get token => const StoreToken(_profileId, 0);
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('MemoryCatalogState has no store');
}

/// An in-memory [CatalogRuntimeState] for picker, browser and label tests that
/// need no admitted store. Recents, favorites and indexes stay in memory; an
/// explicit [materialize] creates an ordinary exercise in the repository the
/// caller passes, without catalog selection evidence. With [definitions] the
/// exercise carries an execution definition (its catalog bytes), which a
/// store of the catalog schema requires, still without a selection.
///
/// Tests that need stored catalog-bound or custom exercises use the real
/// runtime instead: `ScreenHarness.open(tester, catalog: ...)` with the seeds
/// in `synthetic_catalog.dart`.
class MemoryCatalogState extends CatalogRuntimeState {
  MemoryCatalogState(CatalogBundle bundle, {this.definitions = false})
    : super(bundle, _InertDatabase());

  /// Over the shared synthetic bundle; see [syntheticCatalogBundle] for
  /// [artwork] and the optional browse classification.
  MemoryCatalogState.synthetic({
    bool artwork = false,
    Map<String, Set<String>>? targetGroups,
    Map<String, Set<String>> secondaryGroups = const {},
    Map<String, Set<String>> activityGroups = const {},
    bool definitions = false,
  }) : this(
         syntheticCatalogBundle(
           artwork: artwork,
           targetGroups: targetGroups,
           secondaryGroups: secondaryGroups,
           activityGroups: activityGroups,
         ),
         definitions: definitions,
       );

  final bool definitions;

  final _indexes = <String, CatalogIndex>{};
  final _materialized = <String, Exercise>{};
  final _pending = <String, Future<Exercise>>{};
  final _intents = <String, PreparedDomainAction>{};

  @override
  bool get active => true;
  @override
  String get indexProfileId => _profileId;
  @override
  List<Exercise> get ownedExercises => const [];
  @override
  CatalogIndex index(String locale) => _indexes.putIfAbsent(
    locale,
    () => CatalogIndex(bundle, locale: locale, profileId: indexProfileId),
  );

  @override
  void remember(CatalogChoice choice, {String? locale, String? query}) {
    choices[choice.key] = choice;
    recents.removeWhere((c) => c.key == choice.key);
    recents.insert(0, choice);
    if (recents.length > 12) recents.removeLast();
    notifyListeners();
  }

  @override
  void toggleFavorite(CatalogChoice choice) {
    choices[choice.key] = choice;
    if (!favorites.add(choice.key)) favorites.remove(choice.key);
    notifyListeners();
  }

  @override
  Future<Exercise> materialize(
    CatalogChoice choice,
    ExerciseRepository repo, {
    required String locale,
  }) async {
    if (_materialized[choice.definitionKey] case final exercise?) {
      return exercise;
    }
    if (_pending[choice.definitionKey] case final pending?) return pending;
    Future<Exercise> create() async {
      final intent = _intents.putIfAbsent(
        choice.definitionKey,
        () => repo.prepareExercise(
          ExerciseDraft(
            name: identifyingLabel(choice, locale),
            equip: choice.variantId == null
                ? null
                : CatalogLabels(
                    locale,
                  ).equipment(bundle.variants[choice.variantId]!.equipmentKind),
            compound: false,
            defaultWarmupSets: 0,
            defaultWorkingSets: 1,
            defaultRepLow: 8,
            defaultRepHigh: 8,
            executionDefinition: definitions
                ? CatalogExecutionDefinition(
                    profile: choice.variantId == null
                        ? CatalogMeasurementProfileEvidence.forKey(
                            choice.customProfile!,
                          )
                        : CatalogMeasurementProfileEvidence.fromCatalog(
                            bundle.measurementFor(
                              bundle.variants[choice.variantId]!,
                            ),
                          ),
                    displayLabel: identifyingLabel(choice, locale),
                  )
                : null,
          ),
        ),
      );
      await repo.commitPrepared(intent);
      final id = intent.action.target.id;
      final exercise = (await repo.byId(id))!;
      exercises[id] = choice.variantId == null
          ? choice
          : CatalogChoice.variant(choice.variantId!);
      _materialized[choice.definitionKey] = exercise;
      _intents.remove(choice.definitionKey);
      remember(choice);
      return exercise;
    }

    final future = create();
    _pending[choice.definitionKey] = future;
    try {
      return await future;
    } finally {
      _pending.remove(choice.definitionKey);
    }
  }
}
