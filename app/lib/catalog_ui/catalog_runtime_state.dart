import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:uuid/uuid.dart';

import '../catalog/catalog.dart';
import '../data/catalog_execution_repository.dart';
import '../data/exercise_repository.dart';
import '../data/models.dart';
import '../data/catalog_personal_state.dart';
import '../domain/catalog_execution.dart';
import '../domain/local_action.dart';
import '../store/local_store.dart';
import 'catalog_scope.dart';

/// Normal-app adapter. Its maps are presentation caches; set, routine and
/// measurement truth lives in the admitted store and the versioned draft.
class CatalogRuntimeState extends ChangeNotifier {
  CatalogRuntimeState(this.bundle, this.database)
    : repository = CatalogExecutionRepository.local(database),
      _token = database.token;
  final CatalogBundle bundle;
  final LocalDatabase database;
  final CatalogExecutionRepository repository;
  final StoreToken _token;
  bool _active = true;
  final _owned = <String, Exercise>{};
  final _results = <String, CatalogOwnedSelection>{};
  final _prepared = <String, PreparedCatalogSelection>{};
  final _pending = <String, Future<Exercise>>{};
  final _indexes = <String, CatalogIndex>{};
  final _memories = <String, _PersonalMemory>{};
  final _dirty = <String>{};
  final _personalIntents = <String, PreparedCatalogPersonalState>{};
  String _locale = 'en';
  Future<void>? _savingPersonal;
  static const uuid = Uuid();

  final List<CatalogChoice> recents = [];
  final Set<String> favorites = {};
  final Map<String, CatalogChoice> choices = {};
  final Map<String, CatalogChoice> exercises = {};
  final Map<String, List<CatalogChoice>> setups = {};
  final Map<String, CatalogChoice> setContexts = {};
  final Map<Object, CatalogChoice> blockContexts = {};

  bool get active =>
      _active &&
      database.token.profileId == _token.profileId &&
      database.token.generation == _token.generation;
  void _requireActive() {
    if (!active) throw const StoreException('stale_catalog_runtime');
  }

  String get indexProfileId => _token.profileId;
  CatalogIndex index(String locale) {
    _requireActive();
    _activateLocale(locale);
    return _indexes.putIfAbsent(locale, () {
      _indexBuilds++;
      return CatalogIndex(
        bundle,
        locale: locale,
        profileId: indexProfileId,
        generation: _token.generation,
      );
    });
  }

  int _indexBuilds = 0;

  /// How many indexes have been built, in all locales.
  @visibleForTesting
  int get indexBuilds => _indexBuilds;

  /// Builds the index for [locale] at the first frame boundary at which
  /// nothing animates, so a screen that needs it later finds it ready. A
  /// screen that asks first builds it itself and this then finds it built; a
  /// state that was disposed or replaced meanwhile builds nothing. Reads and
  /// writes nothing in the store. Call it from a frame callback: it waits for
  /// the animations that are running, whose frames drive the retries.
  void buildIndexWhenIdle(String locale) {
    final scheduler = SchedulerBinding.instance;
    if (!active) return;
    if (scheduler.transientCallbackCount > 0) {
      scheduler.addPostFrameCallback((_) => buildIndexWhenIdle(locale));
      return;
    }
    index(locale);
  }

  List<Exercise> get ownedExercises => List.unmodifiable(_owned.values);

  /// The stored catalog or custom choice of [exercise]. Only an exercise with
  /// catalog selection data has one (see [exercises]); asking for any other
  /// is a programming error.
  CatalogChoice choiceForOwned(Exercise exercise) =>
      exercises[exercise.id] ??
      (throw StateError('Exercise without a catalog choice'));

  CatalogMeasurementProfile measurement(CatalogChoice choice) =>
      choice.variantId == null
      ? bundle.measurementProfiles[choice.customProfile ?? 'load_reps']!
      : bundle.measurementFor(bundle.variants[choice.variantId]!);
  String label(CatalogChoice choice, String locale, {String? query}) =>
      choice.customName ??
      (choice.setupId == 'default'
          ? index(locale).variantLabel(choice.variantId!)
          : identifyingLabel(choice, locale));
  String identifyingLabel(CatalogChoice choice, String locale) =>
      choice.customName ??
      index(locale).identifyingVariantLabel(choice.variantId!);

  String distinction(CatalogChoice choice, String locale) {
    if (choice.nickname?.isNotEmpty == true) return choice.nickname!;
    final variant = bundle.variants[choice.variantId];
    if (variant == null) return '';
    if (choice.setupId != 'default') {
      final ordinal =
          (setups[choice.variantId]?.indexWhere(
                (s) => s.setupId == choice.setupId,
              ) ??
              -1) +
          1;
      return '${CatalogLabels(locale).equipment(variant.equipmentKind)} · $ordinal';
    }
    return CatalogLabels(
      locale,
    ).distinction(variant, bundle.variantsForFamily(variant.familyId));
  }

  CatalogChoice newSetup(CatalogChoice current, String nickname) {
    final choice = CatalogChoice.variant(
      current.variantId!,
      setupId: uuid.v4(),
      nickname: nickname.trim().isEmpty ? null : nickname.trim(),
    );
    (setups[current.variantId!] ??= []).add(choice);
    notifyListeners();
    return choice;
  }

  /// Reads the personal state, every owned exercise, its selections and
  /// their dependencies in one read transaction, then fills the caches.
  Future<void> initialize() async {
    final exerciseRepository = ExerciseRepository.local(database);
    final (saved, owned) = await database.readTransaction((tx) async {
      final saved = await CatalogPersonalStateStore.local(
        database,
      ).loadIn(tx, bundleDigest: bundle.digest);
      final owned =
          <
            (
              Exercise,
              List<(CatalogSelectionEvidence, List<OperationDependency>)>,
            )
          >[];
      for (final exercise in await exerciseRepository.allIn(tx)) {
        owned.add((
          exercise,
          [
            for (final selection in await repository.selectionsForExerciseIn(
              tx,
              exercise.id,
            ))
              (selection, await catalogSelectionDependencies(tx, selection)),
          ],
        ));
      }
      return (saved, owned);
    });
    _requireActive();
    for (final locale in ['shared']) {
      final memory = _PersonalMemory(saved.revision);
      for (final reference in saved.recents) {
        // An older build's owned-exercise choice is dropped silently, and so
        // is another bundle's choice of a variant this one does not have.
        if (saved.carried && !_offered(reference['variantId'])) continue;
        final choice = _decodeChoice(reference);
        if (choice == null) continue;
        choices[choice.key] = choice;
        if (reference['recent'] != false) memory.recents.add(choice);
      }
      memory.favorites.addAll(
        saved.favorites.where(
          (key) =>
              !key.startsWith('owned:') &&
              (!saved.carried ||
                  !key.startsWith('variant:') ||
                  _offered(key.substring(8).split('@').first)),
        ),
      );
      _memories[locale] = memory;
      for (final presentationLocale in ['en', 'it', 'de', 'es']) {
        _memories[presentationLocale] = memory;
      }
    }
    for (final (exercise, selections) in owned) {
      _owned[exercise.id] = exercise;
      for (final (selection, dependencies) in selections) {
        final choice = choiceForSelection(selection, exercise: exercise);
        _results[choice.key] = CatalogOwnedSelection(
          exercise: exercise,
          selection: selection,
          dependencies: dependencies,
        );
        if (repository.isDefaultContext(selection)) {
          exercises[exercise.id] = choice;
        } else {
          exercises.putIfAbsent(exercise.id, () => choice);
        }
        choices[choice.key] = choice;
        if (selection.variantId case final variant?) {
          if (!repository.isDefaultContext(selection) &&
              !(setups[variant] ?? []).any(
                (known) => known.setupId == choice.setupId,
              )) {
            (setups[variant] ??= []).add(choice);
          }
        }
      }
    }
    _activateLocale(_locale);
  }

  CatalogChoice choiceForSelection(
    CatalogSelectionEvidence selection, {
    Exercise? exercise,
  }) {
    final variant = bundle.variants[selection.variantId];
    if (variant != null &&
        variant.revision == selection.variantRevision &&
        (selection.bundleDigest == bundle.digest ||
            _sameExecution(selection, variant))) {
      return CatalogChoice.variant(
        variant.id,
        setupId: repository.isDefaultContext(selection)
            ? 'default'
            : selection.contextId,
        nickname: selection.contextLabel,
      );
    }
    return CatalogChoice.custom(
      selection.displayLabel,
      selection.profile.key,
      id: selection.exerciseId,
      setupId: repository.isDefaultContext(selection)
          ? 'default'
          : selection.contextId,
      nickname: selection.contextLabel,
      personalGroups: exercise?.executionDefinition?.personalGroups ?? const {},
    );
  }

  /// Whether [selection], saved with another bundle, is the execution this
  /// bundle calls [variant]: the rule an upgrade of the selection checks. A
  /// selection without a recorded execution never is.
  bool _sameExecution(
    CatalogSelectionEvidence selection,
    CatalogVariant variant,
  ) =>
      selection.executionSha256 != null &&
      selection.executionSha256 ==
          bundle.muscleProfileFor(variant.id)?.executionSha256 &&
      catalogCanonicalJson(selection.profile.toJson()) ==
          catalogCanonicalJson(
            CatalogMeasurementProfileEvidence.fromCatalog(
              bundle.measurementFor(variant),
            ).toJson(),
          );

  /// The name of a saved [selection]: the catalog's in [locale], or the name
  /// it was saved with when it was saved with another bundle.
  String selectionLabel(CatalogSelectionEvidence selection, String locale) =>
      selection.bundleDigest == bundle.digest
      ? identifyingLabel(choiceForSelection(selection), locale)
      : selection.displayLabel;

  CatalogSelectionEvidence? selectionFor(CatalogChoice choice) =>
      _results[choice.key]?.selection;
  List<OperationDependency> dependenciesFor(CatalogChoice choice) =>
      _results[choice.key]?.dependencies ?? const [];

  void remember(CatalogChoice choice, {String? locale, String? query}) {
    _requireActive();
    _activateLocale(locale ?? _locale);
    choices[choice.key] = choice;
    recents.removeWhere((c) => c.key == choice.key);
    recents.insert(0, choice);
    if (recents.length > 12) recents.removeLast();
    _changedPersonal();
    notifyListeners();
  }

  void toggleFavorite(CatalogChoice choice) {
    _requireActive();
    choices[choice.key] = choice;
    if (!favorites.add(choice.key)) favorites.remove(choice.key);
    _changedPersonal();
    notifyListeners();
  }

  void _activateLocale(String locale) {
    final memory = _memories[locale];
    if (memory == null) return;
    _locale = locale;
    recents
      ..clear()
      ..addAll(memory.recents);
    favorites
      ..clear()
      ..addAll(memory.favorites);
  }

  void _changedPersonal() {
    final memory = _memories.putIfAbsent(_locale, () => _PersonalMemory(0));
    memory.recents
      ..clear()
      ..addAll(recents);
    memory.favorites
      ..clear()
      ..addAll(favorites);
    // Recents and favorites do not change retrieval vocabulary or labels.
    _dirty.add('shared');
    unawaited(flushPersistence().catchError((Object _) {}));
  }

  /// Whether a saved choice's [variantId] can be chosen here; a custom
  /// exercise names none.
  bool _offered(Object? variantId) =>
      variantId == null || bundle.variants.containsKey(variantId);

  Map<String, Object?> _encodeChoice(
    CatalogChoice choice, {
    required bool recent,
  }) => {
    'version': 1,
    'recent': recent,
    'variantId': choice.variantId,
    'customId': choice.customId,
    'customName': choice.customName,
    'customProfile': choice.customProfile,
    // Older builds wrote an owned-exercise id here; the shape is kept.
    'ownedExerciseId': null,
    'setupId': choice.setupId,
    'nickname': choice.nickname,
    'personalGroups': choice.personalGroups.toList()..sort(),
  };

  /// The persisted choice, or null for an older build's owned-exercise
  /// choice, which no longer exists.
  CatalogChoice? _decodeChoice(Map<String, Object?> json) {
    catalogEvidenceKeys(Map<String, dynamic>.from(json), {
      'version',
      'recent',
      'variantId',
      'customId',
      'customName',
      'customProfile',
      'ownedExerciseId',
      'setupId',
      'nickname',
      'personalGroups',
    });
    if (json['version'] != 1) {
      throw const FormatException('Newer personal choice');
    }
    if (json['variantId'] case final String id) {
      if (!bundle.variants.containsKey(id)) {
        throw const FormatException('Foreign catalog choice');
      }
      return CatalogChoice.variant(
        id,
        setupId: json['setupId'] as String,
        nickname: json['nickname'] as String?,
      );
    }
    if (json['ownedExerciseId'] != null) return null;
    return CatalogChoice.custom(
      json['customName'] as String,
      json['customProfile'] as String,
      id: json['customId'] as String,
      setupId: json['setupId'] as String,
      nickname: json['nickname'] as String?,
      personalGroups: (json['personalGroups'] as List).cast<String>().toSet(),
    );
  }

  List<Map<String, Object?>> _memoryJson(_PersonalMemory memory) => [
    for (final choice in memory.recents) _encodeChoice(choice, recent: true),
    for (final key in memory.favorites)
      if (!memory.recents.any((c) => c.key == key) && choices[key] != null)
        _encodeChoice(choices[key]!, recent: false),
  ];

  Future<Exercise> materialize(
    CatalogChoice choice,
    ExerciseRepository repo, {
    required String locale,
  }) async {
    _requireActive();
    final saved = _results[choice.key];
    // One saved with another bundle is upgraded before new use.
    if (saved case final result?
        when choice.variantId == null ||
            result.selection.bundleDigest == bundle.digest) {
      remember(choice, locale: locale);
      return result.exercise;
    }
    if (_pending[choice.key] case final pending?) return pending;
    Future<Exercise> resolve() async {
      final variant = bundle.variants[choice.variantId];
      final source = catalogResistanceSource(variant);
      final previous = _results.values
          .where(
            (r) => choice.variantId == null
                ? r.selection.exerciseId == choice.customId
                : r.selection.variantId == choice.variantId,
          )
          .firstOrNull;
      final prepared =
          _prepared[choice.key] ??
          (previous != null && saved == null && choice.setupId != 'default'
              ? repository.prepareNewContext(
                  previous.selection,
                  contextId: choice.setupId,
                  nickname: choice.nickname,
                  dependencies: previous.dependencies,
                )
              : await repository.prepareSelection(
                  bundle: choice.variantId == null ? null : bundle,
                  variantId: choice.variantId,
                  displayLabel: identifyingLabel(choice, locale),
                  labelPolicy: choice.variantId == null
                      ? 'eligible-familiar/1'
                      : CatalogIndex.labelPolicy,
                  setupId: choice.setupId,
                  nickname: choice.nickname,
                  customId: choice.customId,
                  profile: CatalogMeasurementProfileEvidence.fromCatalog(
                    measurement(choice),
                  ),
                  personalGroups: choice.personalGroups,
                  resistanceSource: source,
                  loadConvention: source == 'external'
                      ? 'reported_mass'
                      : 'unknown',
                ));
      _requireActive();
      _prepared[choice.key] = prepared;
      final result = await repository.commitPrepared(prepared);
      _requireActive();
      _results[choice.key] = result;
      _owned[result.exercise.id] = result.exercise;
      exercises.putIfAbsent(result.exercise.id, () => choice);
      _prepared.remove(choice.key);
      remember(choice, locale: locale);
      return result.exercise;
    }

    final pending = resolve();
    _pending[choice.key] = pending;
    try {
      return await pending;
    } finally {
      if (active) _pending.remove(choice.key);
    }
  }

  Future<void> flushPersistence() {
    if (_savingPersonal case final pending?) return pending;
    final result = _writePersonal();
    _savingPersonal = result;
    return result.whenComplete(() => _savingPersonal = null);
  }

  Future<void> _writePersonal() async {
    final store = CatalogPersonalStateStore.local(database);
    while (_dirty.isNotEmpty || _personalIntents.isNotEmpty) {
      final locale = _personalIntents.keys.firstOrNull ?? _dirty.first;
      final memory = _memories[locale]!;
      final intent = _personalIntents.putIfAbsent(locale, () {
        _dirty.remove(locale);
        return store.prepare(
          bundleDigest: bundle.digest,
          expectedRevision: memory.revision,
          favorites: memory.favorites,
          recents: _memoryJson(memory),
        );
      });
      final revision = await store.commitPrepared(intent);
      _requireActive();
      memory.revision = revision;
      _personalIntents.remove(locale);
    }
  }

  @override
  void dispose() {
    _active = false;
    _indexes.clear();
    super.dispose();
  }
}

class _PersonalMemory {
  _PersonalMemory(this.revision);
  int revision;
  final recents = <CatalogChoice>[];
  final favorites = <String>{};
}

/// Only explicit equipment/facet vocabulary establishes a load mode. A
/// personal nickname or a matching exercise name is never consulted.
String catalogResistanceSource(CatalogVariant? variant) {
  if (variant == null) return 'unknown';
  final explicit = variant.facets['resistance_source'];
  if (const {
    'external',
    'bodyweight',
    'assistance',
    'band',
    'unknown',
  }.contains(explicit)) {
    return explicit!;
  }
  final vocabulary = {variant.equipmentKind, ...variant.facets.values};
  if (vocabulary.any(
    const {'band', 'elastic_band', 'resistance_band'}.contains,
  )) {
    return 'band';
  }
  if (vocabulary.any(
    const {'assistance', 'assisted', 'counterweight'}.contains,
  )) {
    return 'assistance';
  }
  if (variant.equipmentKind == 'bodyweight') return 'bodyweight';
  // Plate-loaded bars and the sled take a reported external mass. A sled has
  // load progression only where its profile is `load_reps`; other implements
  // (sandbag, medicine ball, atlas stone, yoke, tire) stay unknown.
  if (const {
    'barbell',
    'dumbbell',
    'kettlebell',
    'machine',
    'cable',
    'plate',
    'weight_stack',
    'smith_machine',
    'free_weight',
    'ez_bar',
    'trap_bar',
    'safety_bar',
    'axle',
    'neutral_grip_bar',
    'landmine',
    'sled',
  }.contains(variant.equipmentKind)) {
    return 'external';
  }
  return 'unknown';
}
