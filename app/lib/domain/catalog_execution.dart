import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;

import '../catalog/catalog_bundle.dart'
    show CatalogMeasurementProfile, catalogCanonicalJson, catalogHash;
import 'evidence.dart';

Map<String, dynamic> catalogEvidenceObject(Object? value) {
  if (value is! Map) throw const FormatException('Catalog evidence object');
  return Map<String, dynamic>.from(value);
}

void catalogEvidenceKeys(Map<String, dynamic> value, Set<String> keys) {
  if (value.keys.any((key) => !keys.contains(key))) {
    throw const FormatException('Unknown catalog evidence field');
  }
}

void _envelope(Map<String, dynamic> json, String format, Set<String> keys) {
  catalogEvidenceKeys(json, {'format', 'version', ...keys});
  if (json['format'] != format || json['version'] != 1) {
    throw const FormatException('Unsupported catalog evidence version');
  }
}

Map<String, dynamic> decodeCatalogBytes(Object value) =>
    catalogEvidenceObject(jsonDecode(utf8.decode((value as List).cast<int>())));

final class CatalogMeasurementProfileEvidence {
  CatalogMeasurementProfileEvidence({
    required this.key,
    required List<String> requiredMetrics,
    required List<String> optionalMetrics,
    required this.progressionPolicy,
  }) : requiredMetrics = List.unmodifiable(requiredMetrics),
       optionalMetrics = List.unmodifiable(optionalMetrics) {
    final expected = definitions[key];
    bool same(List<String> a, List<String> b) =>
        a.length == b.length && a.toSet().containsAll(b);
    if (expected == null ||
        !same(this.requiredMetrics, expected.$1) ||
        !same(this.optionalMetrics, expected.$2) ||
        progressionPolicy !=
            (key == 'load_reps' ? 'load_reps_only' : 'unsupported')) {
      throw const FormatException('Unsupported measurement policy');
    }
  }
  factory CatalogMeasurementProfileEvidence.fromCatalog(
    CatalogMeasurementProfile profile,
  ) => CatalogMeasurementProfileEvidence(
    key: profile.key,
    requiredMetrics: profile.requiredMetrics,
    optionalMetrics: profile.optionalMetrics,
    progressionPolicy: profile.progressionPolicy,
  );
  factory CatalogMeasurementProfileEvidence.forKey(String key) {
    final value = definitions[key];
    if (value == null) {
      throw const FormatException('Unknown measurement profile');
    }
    return CatalogMeasurementProfileEvidence(
      key: key,
      requiredMetrics: value.$1,
      optionalMetrics: value.$2,
      progressionPolicy: key == 'load_reps' ? 'load_reps_only' : 'unsupported',
    );
  }
  static const definitions = <String, (List<String>, List<String>)>{
    'load_reps': (['reported_load', 'repetitions'], []),
    'distance_duration': (['distance', 'duration'], []),
    'distance_duration_load': (['distance', 'duration', 'reported_load'], []),
    'duration_distance_optional': (['duration'], ['distance']),
    'duration_load_optional': (['duration'], ['reported_load']),
    'duration_reps_optional': (['duration'], ['repetitions']),
    'reps_distance_optional': (['repetitions'], ['distance']),
    'reps_duration_optional_load': (
      ['repetitions'],
      ['duration', 'reported_load'],
    ),
  };
  final String key, progressionPolicy;
  final List<String> requiredMetrics, optionalMetrics;
  List<String> get metrics => [...requiredMetrics, ...optionalMetrics];
  CatalogMeasurementProfile toCatalogMeasurementProfile() =>
      CatalogMeasurementProfile(
        key,
        requiredMetrics,
        optionalMetrics,
        progressionPolicy,
      );
  Map<String, Object?> toJson() => {
    'format': 'alkion-catalog-measurement-profile',
    'version': 1,
    'key': key,
    'requiredMetrics': requiredMetrics,
    'optionalMetrics': optionalMetrics,
    'progressionPolicy': progressionPolicy,
  };
  factory CatalogMeasurementProfileEvidence.fromJson(
    Map<String, dynamic> json,
  ) {
    _envelope(json, 'alkion-catalog-measurement-profile', {
      'key',
      'requiredMetrics',
      'optionalMetrics',
      'progressionPolicy',
    });
    return CatalogMeasurementProfileEvidence(
      key: json['key'] as String,
      requiredMetrics: (json['requiredMetrics'] as List).cast<String>(),
      optionalMetrics: (json['optionalMetrics'] as List).cast<String>(),
      progressionPolicy: json['progressionPolicy'] as String,
    );
  }
}

final class CatalogExecutionDefinition {
  CatalogExecutionDefinition({
    required this.profile,
    required this.displayLabel,
    Set<String> personalGroups = const {},
  }) : personalGroups = Set.unmodifiable(personalGroups);
  final CatalogMeasurementProfileEvidence profile;
  final String displayLabel;
  final Set<String> personalGroups;
  Map<String, Object?> toJson() => {
    'format': 'alkion-execution-definition',
    'version': 1,
    'profile': profile.toJson(),
    'displayLabel': displayLabel,
    'personalGroups': personalGroups.toList()..sort(),
  };
  factory CatalogExecutionDefinition.fromJson(Map<String, dynamic> json) {
    _envelope(json, 'alkion-execution-definition', {
      'profile',
      'displayLabel',
      'personalGroups',
    });
    return CatalogExecutionDefinition(
      profile: CatalogMeasurementProfileEvidence.fromJson(
        catalogEvidenceObject(json['profile']),
      ),
      displayLabel: json['displayLabel'] as String,
      personalGroups: (json['personalGroups'] as List).cast<String>().toSet(),
    );
  }
}

final class CatalogSelectionEvidence {
  CatalogSelectionEvidence({
    required this.exerciseId,
    required this.contextId,
    required this.contextRevision,
    required this.profile,
    required this.displayLabel,
    this.contextLabel = '',
    this.bindingId,
    this.bindingRevision,
    this.familyId,
    this.variantId,
    this.variantRevision,
    this.bundleDigest,
    this.musclePinNamespace,
    this.musclePinDigest,
    this.executionSha256,
    this.catalogNamespace = 'alkion-exercises',
    this.labelPolicy = 'eligible-familiar/1',
    this.resistanceSource = 'unknown',
    this.loadConvention = 'unknown',
  }) {
    final pins = [
      bindingId,
      bindingRevision,
      familyId,
      variantId,
      variantRevision,
      bundleDigest,
    ];
    if ((musclePinNamespace == null) != (musclePinDigest == null) ||
        (musclePinDigest != null &&
            (variantId == null ||
                executionSha256 == null ||
                !RegExp(r'^[0-9a-f]{64}$').hasMatch(musclePinDigest!))) ||
        exerciseId.isEmpty ||
        contextId.isEmpty ||
        contextRevision < 1 ||
        displayLabel.trim().isEmpty ||
        (pins.any((v) => v != null) && pins.any((v) => v == null)) ||
        (bindingRevision != null && bindingRevision! < 1) ||
        (variantRevision != null && variantRevision! < 1) ||
        !const {
          'external',
          'bodyweight',
          'assistance',
          'band',
          'unknown',
        }.contains(resistanceSource) ||
        !const {'reported_mass', 'unknown'}.contains(loadConvention)) {
      throw const FormatException('Unqualified catalog selection');
    }
  }
  final String exerciseId, contextId, displayLabel, contextLabel;
  final int contextRevision;
  final String? bindingId, familyId, variantId, bundleDigest;
  final String? musclePinNamespace, musclePinDigest, executionSha256;

  /// Hash of this selection's canonical JSON: the key muscle resolutions are
  /// kept and looked up by. Computed once per instance, as every field is
  /// final, so rows sharing one selection hash it once.
  late final String muscleResolutionKey = catalogHash(
    catalogCanonicalJson(toJson()),
  );

  /// The canonical bytes of this selection: what its selection pin stores
  /// (storage footprint D1).
  Uint8List get canonicalBytes => localBytes(toJson());

  /// SHA-256 of [canonicalBytes] as lowercase hex: the id of this selection's
  /// pin, by which set evidence version 2 names it (D2).
  late final String digest = sha256.convert(canonicalBytes).toString();
  final int? bindingRevision, variantRevision;
  final String catalogNamespace, labelPolicy, resistanceSource, loadConvention;
  final CatalogMeasurementProfileEvidence profile;
  bool get supportsLoadProgression =>
      profile.key == 'load_reps' &&
      resistanceSource == 'external' &&
      loadConvention == 'reported_mass';

  /// Whether a set of this selection can have drops: it records a load and
  /// repetitions (supersets and drop sets S9).
  bool get offersDrops =>
      profile.metrics.contains('reported_load') &&
      profile.metrics.contains('repetitions');

  /// What sets are compared by: last values, best loads, PRs and progress
  /// lines (saved data across catalogs D1). Two selections of one setup share
  /// it while the exercise itself is unchanged, whichever catalog bundle each
  /// was made with; another variant revision, execution, profile, resistance
  /// source or load convention separates them. A version 1 selection records
  /// no execution, so it stays with its bundle and binding revision.
  ///
  /// Never stored: a stored key is [compatibilityKey]. Computed once per
  /// instance, so rows sharing one selection encode it once.
  late final String setupKey = jsonEncode([
    exerciseId,
    contextId,
    bindingId,
    familyId,
    variantId,
    variantRevision,
    executionSha256 ?? [bundleDigest, bindingRevision],
    profile.toJson(),
    resistanceSource,
    loadConvention,
  ]);

  /// The exact context: [setupKey]'s setup in one bundle and one binding
  /// revision. Drafts, derivations and dependency lookups are keyed by it.
  // Labels/context rename revisions do not change physical comparability.
  String get compatibilityKey => jsonEncode([
    exerciseId,
    contextId,
    bindingId,
    bindingRevision,
    familyId,
    variantId,
    variantRevision,
    bundleDigest,
    profile.toJson(),
    resistanceSource,
    loadConvention,
  ]);
  Map<String, Object?> toJson() => {
    'format': 'alkion-catalog-selection',
    'version': musclePinDigest == null ? 1 : 2,
    if (musclePinDigest != null) ...{
      'musclePinNamespace': musclePinNamespace,
      'musclePinDigest': musclePinDigest,
      'executionSha256': executionSha256,
    },
    'exerciseId': exerciseId,
    'contextId': contextId,
    'contextRevision': contextRevision,
    'bindingId': bindingId,
    'bindingRevision': bindingRevision,
    'familyId': familyId,
    'variantId': variantId,
    'variantRevision': variantRevision,
    'bundleDigest': bundleDigest,
    'catalogNamespace': catalogNamespace,
    'labelPolicy': labelPolicy,
    'displayLabel': displayLabel,
    'contextLabel': contextLabel,
    'profile': profile.toJson(),
    'resistanceSource': resistanceSource,
    'loadConvention': loadConvention,
  };
  factory CatalogSelectionEvidence.fromJson(Map<String, dynamic> json) {
    if (json['version'] != 1 && json['version'] != 2) {
      throw const FormatException('Unsupported catalog selection version');
    }
    if (json['version'] == 1 &&
        [
          'musclePinNamespace',
          'musclePinDigest',
          'executionSha256',
        ].any(json.containsKey)) {
      throw const FormatException('Unexpected v1 muscle reference');
    }
    if (json['version'] == 2 &&
        [
          'musclePinNamespace',
          'musclePinDigest',
          'executionSha256',
        ].any((k) => json[k] == null)) {
      throw const FormatException('Missing v2 muscle reference');
    }
    final normalized = {...json, 'version': 1};
    _envelope(normalized, 'alkion-catalog-selection', {
      'musclePinNamespace',
      'musclePinDigest',
      'executionSha256',
      'exerciseId',
      'contextId',
      'contextRevision',
      'bindingId',
      'bindingRevision',
      'familyId',
      'variantId',
      'variantRevision',
      'bundleDigest',
      'catalogNamespace',
      'labelPolicy',
      'displayLabel',
      'contextLabel',
      'profile',
      'resistanceSource',
      'loadConvention',
    });
    return CatalogSelectionEvidence(
      exerciseId: json['exerciseId'] as String,
      contextId: json['contextId'] as String,
      contextRevision: json['contextRevision'] as int,
      bindingId: json['bindingId'] as String?,
      bindingRevision: json['bindingRevision'] as int?,
      familyId: json['familyId'] as String?,
      variantId: json['variantId'] as String?,
      variantRevision: json['variantRevision'] as int?,
      bundleDigest: json['bundleDigest'] as String?,
      musclePinNamespace: json['musclePinNamespace'] as String?,
      musclePinDigest: json['musclePinDigest'] as String?,
      executionSha256: json['executionSha256'] as String?,
      catalogNamespace: json['catalogNamespace'] as String,
      labelPolicy: json['labelPolicy'] as String,
      displayLabel: json['displayLabel'] as String,
      contextLabel: json['contextLabel'] as String,
      profile: CatalogMeasurementProfileEvidence.fromJson(
        catalogEvidenceObject(json['profile']),
      ),
      resistanceSource: json['resistanceSource'] as String,
      loadConvention: json['loadConvention'] as String,
    );
  }
  CatalogSelectionEvidence withContextLabel(String label, int revision) =>
      CatalogSelectionEvidence.fromJson({
        ...toJson(),
        'contextLabel': label,
        'contextRevision': revision,
      });
}

final class CatalogMetricEvidence {
  const CatalogMetricEvidence({
    required this.state,
    required this.raw,
    required this.unit,
  });
  final ValueState state;
  final Object? raw;
  final String unit;
  factory CatalogMetricEvidence.fromInput(
    String text, {
    required String metric,
    required String unit,
  }) {
    final value = ExactDecimal.tryParse(text);
    final valid =
        value != null &&
        (metric == 'reported_load'
            ? value.coefficient >= BigInt.zero
            : value.coefficient > BigInt.zero) &&
        (metric != 'repetitions' || RegExp(r'^\d+$').hasMatch(text));
    return CatalogMetricEvidence(
      state: text.isEmpty
          ? ValueState.empty
          : valid
          ? ValueState.valid
          : ValueState.invalid,
      raw: text,
      unit: unit,
    );
  }
  static String defaultUnit(String metric) => switch (metric) {
    'reported_load' => 'kg',
    'repetitions' => 'count',
    'duration' => 's',
    'distance' => 'm',
    _ => throw const FormatException('Unknown metric'),
  };
  void validate(String metric) {
    final units = metric == 'reported_load'
        ? {'kg', 'lb'}
        : {defaultUnit(metric)};
    if (!units.contains(unit) ||
        (state == ValueState.valid &&
            (raw is! String ||
                CatalogMetricEvidence.fromInput(
                      raw as String,
                      metric: metric,
                      unit: unit,
                    ).state !=
                    ValueState.valid)) ||
        (state == ValueState.empty && raw != '') ||
        ((state == ValueState.missing || state == ValueState.nullValue) &&
            raw != null)) {
      throw const FormatException('Malformed typed quantity');
    }
  }

  Map<String, Object?> toJson() => {
    'state': state.name,
    'raw': raw,
    'unit': unit,
  };
  factory CatalogMetricEvidence.fromJson(Map<String, dynamic> json) {
    catalogEvidenceKeys(json, {'state', 'raw', 'unit'});
    return CatalogMetricEvidence(
      state: ValueState.values.byName(json['state'] as String),
      raw: json['raw'],
      unit: json['unit'] as String,
    );
  }
  ExactDecimal? get exact => state == ValueState.valid && raw is String
      ? ExactDecimal.tryParse(raw as String)
      : null;
  ExactDecimal? get loadKg {
    final value = exact;
    if (value == null) return null;
    if (unit == 'kg') return value;
    if (unit != 'lb') return null;
    final coefficient = value.coefficient * BigInt.from(45359237);
    final scale = value.scale + 8;
    final digits = coefficient.abs().toString().padLeft(scale + 1, '0');
    final text =
        '${coefficient.isNegative ? '-' : ''}${digits.substring(0, digits.length - scale)}.${digits.substring(digits.length - scale)}';
    return ExactDecimal.parse(text);
  }
}

/// The most drops one set holds (supersets and drop sets S1).
const maxCatalogDrops = 20;

final class CatalogSetEvidence {
  /// Evidence of a new set. To change the values of a set that exists, use
  /// [withMetrics], which keeps its [drops].
  CatalogSetEvidence({
    required this.selection,
    required Map<String, CatalogMetricEvidence> metrics,
    List<Map<String, CatalogMetricEvidence>> drops = const [],
  }) : metrics = Map.unmodifiable(metrics),
       drops = List.unmodifiable([
         for (final drop in drops)
           Map<String, CatalogMetricEvidence>.unmodifiable(drop),
       ]) {
    if (drops.length > maxCatalogDrops) {
      throw const FormatException('Too many drops');
    }
    for (final part in [metrics, ...drops]) {
      if (part.keys.any((key) => !selection.profile.metrics.contains(key))) {
        throw const FormatException('Metric outside measurement policy');
      }
      for (final entry in part.entries) {
        entry.value.validate(entry.key);
      }
    }
  }
  final CatalogSelectionEvidence selection;

  /// The set's own values, without its [drops].
  final Map<String, CatalogMetricEvidence> metrics;

  /// The lighter parts done right after the set, in order, each its values
  /// by metric as [metrics] holds the set's. They count for lifted weight
  /// only ([catalogLiftedParts]); sets, top sets, records and last values
  /// read [metrics].
  final List<Map<String, CatalogMetricEvidence>> drops;

  /// This set with [metrics] as its own values. It keeps its drops.
  CatalogSetEvidence withMetrics(Map<String, CatalogMetricEvidence> metrics) =>
      CatalogSetEvidence(selection: selection, metrics: metrics, drops: drops);

  /// This set with [drops] in place of its drops.
  CatalogSetEvidence withDrops(
    List<Map<String, CatalogMetricEvidence>> drops,
  ) => CatalogSetEvidence(selection: selection, metrics: metrics, drops: drops);

  /// Whether the set's own values can be logged. Each drop is its own part:
  /// see [validPart].
  bool get validForLogging => validPart(metrics);

  /// Whether [part], this set's [metrics] or one of its [drops], can be
  /// logged: every required metric is valid and no optional one is invalid.
  bool validPart(Map<String, CatalogMetricEvidence> part) =>
      selection.profile.metrics.every((key) => _loggable(part, key));

  bool _loggable(Map<String, CatalogMetricEvidence> part, String key) {
    final metric = part[key];
    return selection.profile.requiredMetrics.contains(key)
        ? metric?.state == ValueState.valid
        : metric == null ||
              const {
                ValueState.valid,
                ValueState.missing,
                ValueState.empty,
              }.contains(metric.state);
  }

  static Map<String, Object?> _partJson(
    Map<String, CatalogMetricEvidence> part,
  ) => {for (final entry in part.entries) entry.key: entry.value.toJson()};

  /// `metrics`, and `drops` only when the set has any, so every other set
  /// keeps its bytes.
  Map<String, Object?> get _partsJson => {
    'metrics': _partJson(metrics),
    if (drops.isNotEmpty)
      'drops': [
        for (final drop in drops) {'metrics': _partJson(drop)},
      ],
  };

  /// The self-contained form, `alkion-catalog-set` version 1, which embeds
  /// its selection. An active workout draft keeps its sets in this form, so
  /// a resumed draft needs no store. Stored evidence is written as
  /// [toStoredJson] (storage footprint D2); version 1 rows stay readable.
  Map<String, Object?> toJson() => {
    'format': 'alkion-catalog-set',
    'version': 1,
    'selection': selection.toJson(),
    ..._partsJson,
  };

  /// The stored form, `alkion-catalog-set` version 2 (storage footprint D2):
  /// the metrics and drops exactly as version 1 holds them, and the selection by its
  /// [CatalogSelectionEvidence.digest], whose selection pin holds it once
  /// per profile (D1). Intents carry this object (D3) beside the selections
  /// it names (D4); `sets.catalog_set_bytes` keeps its [storedBytes].
  Map<String, Object?> toStoredJson() => {
    'format': 'alkion-catalog-set',
    'version': 2,
    'selectionDigest': selection.digest,
    ..._partsJson,
  };

  /// The canonical bytes of [toStoredJson].
  Uint8List get storedBytes => localBytes(toStoredJson());

  static Map<String, CatalogMetricEvidence> _metricsFrom(Object? json) =>
      catalogEvidenceObject(json).map(
        (key, value) => MapEntry(
          key,
          CatalogMetricEvidence.fromJson(catalogEvidenceObject(value)),
        ),
      );

  /// The `drops` of [json], none when it has no such member. Anything but a
  /// list of objects that hold `metrics` alone is malformed.
  static List<Map<String, CatalogMetricEvidence>> _dropsFrom(
    Map<String, dynamic> json,
  ) {
    if (!json.containsKey('drops')) return const [];
    final drops = json['drops'];
    if (drops is! List || drops.length > maxCatalogDrops) {
      throw const FormatException('Malformed drops');
    }
    return [
      for (final value in drops)
        () {
          final drop = catalogEvidenceObject(value);
          catalogEvidenceKeys(drop, {'metrics'});
          return _metricsFrom(drop['metrics']);
        }(),
    ];
  }

  /// Version 1 evidence, which embeds its selection.
  factory CatalogSetEvidence.fromJson(Map<String, dynamic> json) {
    _envelope(json, 'alkion-catalog-set', {'selection', 'metrics', 'drops'});
    return CatalogSetEvidence(
      selection: CatalogSelectionEvidence.fromJson(
        catalogEvidenceObject(json['selection']),
      ),
      metrics: _metricsFrom(json['metrics']),
      drops: _dropsFrom(json),
    );
  }

  /// Version 2 evidence ([toStoredJson]), whose selection [selection]
  /// supplies by digest. Throws [FormatException] when the document is
  /// malformed, its selection is not supplied, or the supplied selection is
  /// not the one its digest names.
  factory CatalogSetEvidence.fromStoredJson(
    Map<String, dynamic> json,
    CatalogSelectionEvidence Function(String digest) selection,
  ) {
    catalogEvidenceKeys(json, {
      'format',
      'version',
      'selectionDigest',
      'metrics',
      'drops',
    });
    final digest = json['selectionDigest'];
    if (json['format'] != 'alkion-catalog-set' ||
        json['version'] != 2 ||
        digest is! String ||
        !_catalogDigest.hasMatch(digest)) {
      throw const FormatException('Unsupported catalog evidence version');
    }
    final resolved = selection(digest);
    if (resolved.digest != digest) {
      throw const FormatException('Catalog selection digest mismatch');
    }
    return CatalogSetEvidence(
      selection: resolved,
      metrics: _metricsFrom(json['metrics']),
      drops: _dropsFrom(json),
    );
  }
}

/// Set evidence names a selection that its resolver could not supply: the
/// selection pin is absent from the store the evidence was read from, or
/// failed its integrity check. Readers treat it as any unreadable evidence.
final class UnresolvedCatalogSelection extends FormatException {
  const UnresolvedCatalogSelection() : super('Unresolved catalog selection');
}

/// The selection digests a stored set evidence [document] names: the one of
/// version 2, none for version 1 (which embeds its selection) or for a
/// document that is not well formed. Never throws.
Set<String> catalogSetReferences(Map<String, dynamic> document) {
  final digest = document['selectionDigest'];
  return document['format'] == 'alkion-catalog-set' &&
          document['version'] == 2 &&
          digest is String &&
          _catalogDigest.hasMatch(digest)
      ? {digest}
      : const {};
}

/// The `selections` a prepared finish, history add or edit carries
/// (storage footprint D4): each distinct selection its [evidence] names,
/// once, by digest, as its canonical object.
Map<String, Object?> catalogIntentSelections(
  Iterable<CatalogSetEvidence> evidence,
) => {for (final set in evidence) set.selection.digest: set.selection.toJson()};

/// Loads, in one batch, the canonical selections stored under [digests].
/// A digest the store cannot supply, absent or failing its integrity check,
/// is left out of the result.
typedef CatalogSelectionLoader =
    Future<Map<String, CatalogSelectionEvidence>> Function(Set<String> digests);

/// The one expansion point from stored catalog set evidence to
/// [CatalogSetEvidence] (storage footprint D6). Every reader of stored set
/// evidence goes through a resolver: `sets.catalog_set_bytes`, set evidence
/// in operation inputs and revision payloads, and exports.
///
/// A read first calls [resolve] with every stored value it is about to
/// decode. That loads each selection they reference, which the resolver does
/// not hold yet, in one call to the loader. Decoding is then synchronous
/// ([decode], [fromJson]), so a synchronous decoder such as
/// `LoggedSet.fromRow` takes a resolved resolver.
///
/// Set evidence v1 (`alkion-catalog-set` version 1) embeds its selection, so
/// it references none and never reaches the loader. Version 2 names its
/// selection by digest ([CatalogSetEvidence.toStoredJson]), which the loader
/// supplies from the selection pins of the same store.
///
/// Evidence that cannot be decoded, or whose selection is not resolved,
/// throws a [FormatException] from [decode] as a direct decode would (an
/// unresolved selection as [UnresolvedCatalogSelection]): each reader keeps
/// its existing unreadable-evidence path.
final class CatalogSetResolver {
  /// A resolver loading referenced selections through [load], which is bound
  /// to the read or write transaction (or the store generation) the
  /// evidence was read from.
  CatalogSetResolver(CatalogSelectionLoader load) : _load = load;

  /// A resolver without a store: it decodes evidence that embeds its
  /// selection, and resolves references only from [selections] (digest to
  /// canonical selection), such as those an intent carries.
  factory CatalogSetResolver.preResolved([
    Map<String, CatalogSelectionEvidence> selections = const {},
  ]) => CatalogSetResolver(_noStoredSelections).._selections.addAll(selections);

  static Future<Map<String, CatalogSelectionEvidence>> _noStoredSelections(
    Set<String> _,
  ) async => const {};

  final CatalogSelectionLoader _load;
  final _selections = <String, CatalogSelectionEvidence>{};

  /// Values parsed by [resolve] and not decoded yet: their document, so
  /// [decode] does not parse it again, and the selections it references, so
  /// a later [resolve] asks again for any still missing.
  final _parsed =
      HashMap<
        Object,
        ({Map<String, dynamic> document, Set<String> references})
      >.identity();

  /// Evidence already decoded from a resolved stored value.
  final _decoded = HashMap<Object, CatalogSetEvidence>.identity();

  /// Prepares the stored values in [stored] (raw `catalog_set_bytes`; nulls
  /// are ignored) for [decode]: each is parsed once, and every selection
  /// they reference that this resolver does not hold is loaded in one
  /// loader call. That includes the references of values an earlier call
  /// parsed but could not resolve, such as a pin written since. A value
  /// that does not parse is left for [decode] to report.
  Future<void> resolve(Iterable<Object?> stored) async {
    final digests = <String>{};
    for (final value in stored) {
      if (value == null || _decoded.containsKey(value)) continue;
      var parsed = _parsed[value];
      if (parsed == null) {
        final Map<String, dynamic> document;
        try {
          document = decodeCatalogBytes(value);
        } on Object {
          continue;
        }
        parsed = _parsed[value] = (
          document: document,
          references: catalogSetReferences(document),
        );
      }
      digests.addAll(parsed.references);
    }
    await loadSelections(digests);
  }

  /// Loads every selection in [digests] that this resolver does not hold, in
  /// one loader call, or none when it holds them all. A digest the store
  /// cannot supply stays unresolved and is asked for again by a later call.
  Future<void> loadSelections(Iterable<String> digests) async {
    final missing = {
      for (final digest in digests)
        if (!_selections.containsKey(digest)) digest,
    };
    if (missing.isEmpty) return;
    final loaded = await _load(missing);
    for (final digest in missing) {
      final selection = loaded[digest];
      if (selection != null) _selections[digest] = selection;
    }
  }

  /// The selection stored under [digest]. Throws
  /// [UnresolvedCatalogSelection] when it was not resolved: the evidence
  /// referencing it is unreadable.
  CatalogSelectionEvidence selection(String digest) =>
      _selections[digest] ?? (throw const UnresolvedCatalogSelection());

  /// The evidence in stored bytes, such as `catalog_set_bytes`. Throws, as a
  /// direct decode does, for evidence that cannot be decoded or resolved.
  CatalogSetEvidence decode(Object stored) {
    final done = _decoded[stored];
    if (done != null) return done;
    final parsed = _parsed[stored];
    if (parsed == null) return fromJson(decodeCatalogBytes(stored));
    final evidence = fromJson(parsed.document);
    _parsed.remove(stored);
    return _decoded[stored] = evidence;
  }

  /// The evidence in a decoded document, such as the set evidence object of
  /// an operation input. Version 1 embeds its selection; version 2 names it
  /// by digest, resolved through [selection].
  CatalogSetEvidence fromJson(Map<String, dynamic> document) =>
      document['version'] == 2
      ? CatalogSetEvidence.fromStoredJson(document, selection)
      : CatalogSetEvidence.fromJson(document);
}

final _catalogDigest = RegExp(r'^[0-9a-f]{64}$');

/// The hashed form of an exact-context `compatibilityKey` (storage footprint
/// D7): `sha256` of the key as lowercase hex. A key already in that form is
/// returned unchanged. A raw key, [CatalogSelectionEvidence.compatibilityKey],
/// is a JSON array, so it is never mistaken for a hashed one.
String catalogCompatibilityDigest(String key) =>
    _catalogDigest.hasMatch(key) ? key : catalogHash(key);

/// Whether two exact-context `compatibilityKey` values name the same exact
/// context. Every Dart comparison of these keys goes through here; sets are
/// compared by [CatalogSelectionEvidence.setupKey] instead.
///
/// Either side may be the raw key, as a selection computes it and older
/// `exact-context` derivations store it, or its hashed form (D7). Both are
/// compared as [catalogCompatibilityDigest]; two keys in the same form need
/// no hashing.
bool sameCatalogCompatibilityKey(String a, String b) {
  if (a == b) return true;
  final hashedA = _catalogDigest.hasMatch(a);
  if (hashedA == _catalogDigest.hasMatch(b)) return false;
  return catalogCompatibilityDigest(a) == catalogCompatibilityDigest(b);
}

/// An edit may retain unavailable evidence, but cannot author a new invalid
/// quantity by passing a display fallback through a correction/replace action.
/// A drop retains what any drop of [previous] held, because deleting one moves
/// those after it.
bool catalogLoggingChangeAllowed(
  CatalogSetEvidence next, {
  CatalogSetEvidence? previous,
}) {
  bool retained(
    Map<String, CatalogMetricEvidence> part,
    Map<String, CatalogMetricEvidence> before,
  ) => next.selection.profile.metrics.every(
    (key) =>
        next._loggable(part, key) ||
        jsonEncode(part[key]?.toJson()) == jsonEncode(before[key]?.toJson()),
  );
  if (!next.validForLogging &&
      (previous == null || !retained(next.metrics, previous.metrics))) {
    return false;
  }
  return next.drops.every(
    (drop) =>
        next.validPart(drop) ||
        (previous?.drops.any((before) => retained(drop, before)) ?? false),
  );
}

Map<String, Object?> catalogTargetsJson(
  Map<String, CatalogMetricEvidence> metrics,
) => {
  'format': 'alkion-catalog-targets',
  'version': 1,
  'metrics': {
    for (final entry in metrics.entries) entry.key: entry.value.toJson(),
  },
};
Map<String, CatalogMetricEvidence> decodeCatalogTargets(
  Object bytes,
  CatalogSelectionEvidence selection,
) {
  final json = decodeCatalogBytes(bytes);
  _envelope(json, 'alkion-catalog-targets', {'metrics'});
  final metrics = catalogEvidenceObject(json['metrics']).map(
    (key, value) => MapEntry(
      key,
      CatalogMetricEvidence.fromJson(catalogEvidenceObject(value)),
    ),
  );
  CatalogSetEvidence(selection: selection, metrics: metrics);
  return Map.unmodifiable(metrics);
}
