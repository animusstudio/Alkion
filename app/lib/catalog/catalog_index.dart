import 'catalog_bundle.dart';
import 'catalog_labels.dart';
import 'catalog_normalize.dart';
import 'catalog_priority.dart';

export 'catalog_normalize.dart'
    show catalogNormalize, catalogNormalizationPolicy;

const _particles = <String>{
  'a',
  'al',
  'allo',
  'alla',
  'alle',
  'agli',
  'ai',
  'con',
  'contro',
  'da',
  'dal',
  'dalla',
  'dalle',
  'dall',
  'dei',
  'del',
  'della',
  'delle',
  'dell',
  'di',
  'e',
  'ed',
  'i',
  'il',
  'in',
  'la',
  'le',
  'lo',
  'on',
  'per',
  'su',
  'sul',
  'sulla',
  'sulle',
  'the',
  'to',
  'un',
  'una',
  'with',
  'and',
  'at',
  'of',
  'for',
  'from',
  'against',
};

class CatalogPersonalAlias {
  const CatalogPersonalAlias({
    required this.id,
    required this.profileId,
    required this.locale,
    required this.text,
    required this.kind,
    required this.targetId,
    this.hidden = false,
  });
  final String id, profileId, locale, text, kind, targetId;
  final bool hidden;
  Map<String, dynamic> toJson() => {
    'id': id,
    'profile_id': profileId,
    'locale': locale,
    'text': text,
    'kind': kind,
    'target_id': targetId,
  };
}

class CatalogHit {
  const CatalogHit({
    required this.kind,
    required this.id,
    required this.key,
    required this.tier,
    required this.label,
    required this.recognizedQuery,
    this.admittedVariantIds,
    this.match = 0,
  });
  final String kind, id, key, label, recognizedQuery;

  /// How well the words match, lower first: the tier, then direct, canonical
  /// and localized matches. Hits with the same value match equally well.
  final int match;

  /// Search-produced navigation pins its admitted children. Null is reserved
  /// for a caller-created unfiltered browse hit; an empty list admits nothing.
  final List<String>? admittedVariantIds;

  /// 0 exact, 1 composed/browse, 2 prefix, 3 visible spelling suggestion.
  final int tier;
  bool get isNavigation => kind != 'variant';
  bool get corrected => tier == 3;
  String? get variantId => kind == 'variant' ? id : null;
}

class CatalogGroupAction {
  const CatalogGroupAction({
    required this.groupKey,
    required this.label,
    required this.kind,
  });
  final String groupKey, label, kind;
}

class CatalogSearchResult {
  CatalogSearchResult({
    required this.status,
    required List<CatalogHit> strict,
    required List<CatalogHit> suggested,
    required List<String> corrections,
    required List<String> unresolvedTokens,
    required this.identity,
    List<CatalogHit> secondaryStrict = const [],
    List<CatalogHit> secondarySuggested = const [],
    List<CatalogGroupAction> groupActions = const [],
    this.scopeUnavailableReason,
  }) : secondaryStrict = List.unmodifiable(secondaryStrict),
       secondarySuggested = List.unmodifiable(secondarySuggested),
       groupActions = List.unmodifiable(groupActions),
       strict = List.unmodifiable(strict),
       suggested = List.unmodifiable(suggested),
       corrections = List.unmodifiable(corrections),
       unresolvedTokens = List.unmodifiable(unresolvedTokens);
  final String status, identity;
  final List<CatalogHit> strict, suggested, secondaryStrict, secondarySuggested;
  final List<CatalogGroupAction> groupActions;
  final String? scopeUnavailableReason;
  // Filled once by the owning index, using the same admitted membership.
  List<String>? _availableEquipment;

  late final List<CatalogHit> secondaryRows = _rows(secondaryStrict);

  /// Exercises shown above the families and collections they belong to.
  static const _topMatches = 5;

  static List<CatalogHit> _rows(List<CatalogHit> hits) {
    final navigation = hits.where((h) => h.isNavigation).toList();
    return List.unmodifiable(
      navigation.isEmpty
          ? hits
          : [
              ...hits.where((h) => !h.isNavigation).take(_topMatches),
              ...navigation,
            ],
    );
  }

  /// [rows] with the exercises of [recent] first among equal matches.
  List<CatalogHit> rowsWith(List<String> recent) =>
      recent.isEmpty ? rows : _rows(catalogRecentFirst(strict, recent));

  List<CatalogHit> secondaryRowsWith(List<String> recent) => recent.isEmpty
      ? secondaryRows
      : _rows(catalogRecentFirst(secondaryStrict, recent));

  Set<String> _ids(Iterable<CatalogHit> hits) => Set.unmodifiable({
    for (final hit in hits)
      if (hit.variantId != null) hit.variantId! else ...?hit.admittedVariantIds,
  });
  late final Set<String> variantIds = _ids(strict);
  late final Set<String> secondaryVariantIds = _ids(secondaryStrict);
  late final Set<String> _suggestedVariantIds = _ids([
    ...suggested,
    ...secondarySuggested,
  ]);
  bool admitsVariant(String id, {bool includeSuggestions = false}) =>
      variantIds.contains(id) ||
      secondaryVariantIds.contains(id) ||
      (includeSuggestions && _suggestedVariantIds.contains(id));
  final List<String> corrections, unresolvedTokens;

  /// Primary rows show the best few exercises, then the broad family and
  /// collection navigation, while strict retains every execution for
  /// drill-down and independent parity checks.
  late final List<CatalogHit> rows = _rows(strict);
}

/// [hits] with the exercises of [recent] (variant ids, latest first) ahead of
/// others that match equally well. It never passes a better match and never
/// adds a hit.
List<CatalogHit> catalogRecentFirst(
  List<CatalogHit> hits,
  List<String> recent,
) {
  if (recent.isEmpty || hits.length < 2) return hits;
  final used = {for (final (i, id) in recent.indexed.toList().reversed) id: i};
  final order = [
    for (final (i, hit) in hits.indexed)
      (hit, used[hit.variantId] ?? recent.length, i),
  ];
  order.sort((a, b) {
    final match = a.$1.match.compareTo(b.$1.match);
    if (match != 0) return match;
    final recency = a.$2.compareTo(b.$2);
    return recency != 0 ? recency : a.$3.compareTo(b.$3);
  });
  return [for (final (hit, _, _) in order) hit];
}

/// The singular of an English plural, the word itself otherwise. Only a search
/// key: it is applied to both sides and never shown.
String _singular(String word) {
  if (word.length < 3 ||
      !word.endsWith('s') ||
      word.endsWith('ss') ||
      word.endsWith('us') ||
      word.endsWith('is')) {
    return word;
  }
  final stem = word.substring(0, word.length - 1);
  final sibilant =
      word.length > 4 && ['che', 'she', 'sse', 'xe'].any(stem.endsWith);
  return sibilant ? stem.substring(0, stem.length - 1) : stem;
}

class _Label {
  _Label(this.term, this.ids, this.words) : key = words.join(' ');
  final CatalogTerm term;
  final Set<String> ids;
  final List<String> words;
  final String key;
}

class _Scope {
  final scope = <String>{}, admitted = <String>{};
}

class _Ranked {
  _Ranked(this.hit, this.rank);
  final CatalogHit hit;
  final List<Comparable<dynamic>> rank;
}

/// Immutable, synchronous offline index. Construct a new snapshot on a profile,
/// locale, bundle or effective personal vocabulary change; identity fences async
/// callers without a global cache or recents shared between profiles.
class CatalogIndex {
  /// Built-in titles use localized canonical names, with explicit personal
  /// names taking precedence. Persist this only for a newly selected name.
  static const labelPolicy = 'localized-canonical/1';

  CatalogIndex(
    this.bundle, {
    this.locale = 'en',
    this.profileId,
    int? generation,
    String? overlayIdentity,
    List<CatalogPersonalAlias> personalAliases = const [],
  }) {
    final effective =
        personalAliases
            .where(
              (a) => profileId != null && a.profileId == profileId && !a.hidden,
            )
            .toList()
          ..sort((a, b) {
            final localA = a.locale == locale, localB = b.locale == locale;
            if (localA != localB) return localA ? -1 : 1;
            return a.id.compareTo(b.id);
          });
    for (final alias in effective) {
      _personalNames.putIfAbsent(
        '${alias.kind}:${alias.targetId}',
        () => alias.text,
      );
    }
    identity = catalogHash(
      catalogCanonicalJson([
        bundle.digest,
        bundle.searchRevision,
        bundle.browse?.digest,
        bundle.browse?.classificationRevision,
        bundle.browseUnavailableReason,
        catalogNormalizationPolicy,
        'bilingual-canonical-labels-v4-singular-joined-priority',
        locale,
        profileId,
        generation,
        overlayIdentity,
        effective.map((a) => a.toJson()).toList(),
      ]),
    );
    for (final v in bundle.variants.values) {
      (_familyMembers[v.familyId] ??= <String>{}).add(v.id);
    }
    final terms = <CatalogTerm>[];
    for (final kind in ['family', 'variant', 'collection', 'equipment_model']) {
      final entities = switch (kind) {
        'family' => bundle.families.values,
        'variant' => bundle.variants.values,
        'collection' => bundle.collections.values,
        _ => bundle.equipmentModels.values,
      };
      for (final e in entities) {
        for (final name in e.names.entries) {
          terms.add(
            CatalogTerm(
              id: 'canonical:$kind:${e.id}:${name.key}',
              text: name.value,
              locale: name.key,
              kind: kind,
              targetId: e.id,
              source: 'canonical',
            ),
          );
        }
      }
    }
    terms.addAll(bundle.terms);
    for (final alias in effective) {
      if (alias.locale != locale) continue;
      terms.add(
        CatalogTerm(
          id: alias.id,
          text: alias.text,
          locale: alias.locale,
          kind: alias.kind,
          targetId: alias.targetId,
          source: 'personal',
        ),
      );
    }
    // Built-in vocabulary is bilingual independently of presentation. Personal
    // aliases keep their existing profile and interface-locale admission above.
    terms.retainWhere(
      (t) => t.locale == 'en' || t.locale == 'it' || t.locale == locale,
    );
    final written = [
      for (final t in terms)
        catalogNormalize(t.text).split(' ').map(_singular).toList(),
    ];
    // The whole vocabulary first: it decides which spellings are one word.
    for (final words in written) {
      String? previous;
      for (final word in words) {
        _vocabulary.add(word);
        if (previous != null && _joinable(previous, word)) {
          _pairs['$previous$word'] ??= [previous, word];
        }
        previous = word;
      }
    }
    for (final (position, term) in terms.indexed) {
      if (bundle.entity(term.kind, term.targetId) == null) {
        throw const CatalogFormatException('Personal alias target unavailable');
      }
      final ids = _targetIds(
        term.kind,
        term.targetId,
      ).where((id) => term.selector.matches(bundle.variants[id]!)).toSet();
      final label = _Label(term, ids, _keyWords(written[position]));
      (_exact[label.key] ??= <_Label>[]).add(label);
      if ((term.source == 'aliases' || term.source == 'personal') &&
          (term.hasSelector || term.kind == 'variant')) {
        final scope = _aliasScopes[label.key] ??= _Scope();
        final familyIds = term.kind == 'family'
            ? {term.targetId}
            : _targetIds(
                term.kind,
                term.targetId,
              ).map((id) => bundle.variants[id]!.familyId).toSet();
        for (final id in familyIds) {
          scope.scope.addAll(_familyMembers[id] ?? {});
        }
        scope.admitted.addAll(ids);
      }
      if (term.source != 'scoped_terms' &&
          !term.qualifier &&
          !{'bench', 'panca'}.contains(label.key) &&
          term.kind != 'equipment_model') {
        (_anchors[label.key] ??= <String>{}).addAll(ids);
        final movement = _semanticKey(label.words);
        (_movementAnchors[movement] ??= <String>{}).addAll(ids);
        if (term.source == 'canonical' && term.kind == 'variant') {
          (_canonicalWords[movement] ??= <String>{}).addAll(ids);
        }
      }
      var tokenIds = ids;
      if (term.qualifier) {
        tokenIds = term.kind == 'variant'
            ? ids
            : bundle.variants.values
                  .where(term.selector.matches)
                  .map((v) => v.id)
                  .toSet();
        (_qualifiers[label.key] ??= <String>{}).addAll(tokenIds);
      }
      // The parts of a joined word stay searchable on their own.
      for (final word in {...label.words, ...written[position]}) {
        (_tokens[word] ??= <String>{}).addAll(tokenIds);
      }
    }
  }
  final CatalogBundle bundle;
  final String locale;
  final String? profileId;
  late final String identity;
  final _familyMembers = <String, Set<String>>{};
  final _targetMembers = <(String, String), Set<String>>{};
  final _normalizedNames = <String, String>{};
  // Bound retained query snapshots to this immutable vocabulary/profile index.
  static const _searchCacheLimit = 32;
  final _searchResults = <String, CatalogSearchResult>{};
  final _personalNames = <String, String>{};
  final _displayNames = <String, String>{};
  final _identifyingNames = <String, String>{};
  final _tokens = <String, Set<String>>{},
      _anchors = <String, Set<String>>{},
      _movementAnchors = <String, Set<String>>{},
      _canonicalWords = <String, Set<String>>{},
      _qualifiers = <String, Set<String>>{};
  final _aliasScopes = <String, _Scope>{};
  final _exact = <String, List<_Label>>{};
  final _vocabulary = <String>{};
  // Adjacent vocabulary words by their joined spelling: situp, sit up.
  final _pairs = <String, List<String>>{};

  static bool _joinable(String a, String b) =>
      a.length > 1 &&
      b.length > 1 &&
      !_particles.contains(a) &&
      !_particles.contains(b);

  /// The search key of normalized [words], for vocabulary and queries alike:
  /// plurals become singular, two words the vocabulary also writes as one are
  /// joined (dead lift), and an unknown word that is two adjacent vocabulary
  /// words is split (situp). Anything else, such as a word still being typed,
  /// stays as written.
  List<String> _keyWords(Iterable<String> words) {
    final result = <String>[];
    for (final word in words) {
      if (word.isEmpty) continue;
      final single = _singular(word);
      if (result.isNotEmpty &&
          _joinable(result.last, single) &&
          _vocabulary.contains('${result.last}$single')) {
        result.last = '${result.last}$single';
      } else if (_vocabulary.contains(single)) {
        result.add(single);
      } else {
        result.addAll(_pairs[single] ?? [word]);
      }
    }
    return result;
  }

  late final Map<String, List<String>> _leads = {
    for (final MapEntry(:key, :value) in catalogQueryLeads.entries)
      _keyWords(key.split(' ')).join(' '): value,
  };

  Set<String> _targetIds(String kind, String id) => _targetMembers.putIfAbsent(
    (kind, id),
    () => Set.unmodifiable(switch (kind) {
      'variant' => bundle.variants.containsKey(id) ? {id} : <String>{},
      'family' => _familyMembers[id] ?? <String>{},
      _ =>
        bundle.variants.values
            .where((v) => bundle.targetMatches(kind, id, v))
            .map((v) => v.id)
            .toSet(),
    }),
  );

  List<CatalogVariant> variantsFor(
    CatalogHit hit, {
    CatalogFilter filter = const CatalogFilter(),
  }) {
    final admitted = hit.admittedVariantIds;
    final candidates = admitted == null
        ? bundle.variants.values
        : admitted.map((id) => bundle.variants[id]).whereType<CatalogVariant>();
    final variants = candidates
        .where(
          (v) =>
              bundle.targetMatches(hit.kind, hit.id, v) &&
              filter.matches(v, browse: bundle.browse),
        )
        .toList();
    if (admitted == null) {
      variants.sort((a, b) => compareVariants(a.id, b.id));
    }
    return List.unmodifiable(variants);
  }

  int compareVariants(String a, String b) {
    final left = variantLabel(a), right = variantLabel(b);
    final normalized = _normalizedLabel(
      'variant',
      a,
    ).compareTo(_normalizedLabel('variant', b));
    if (normalized != 0) return normalized;
    final displayed = left.compareTo(right);
    return displayed != 0 ? displayed : a.compareTo(b);
  }

  /// Exercises of [hits] in the order a flat list shows them: search order with
  /// [recent] first among equal matches. Exercises only a browsed family or
  /// collection admits, as with an empty query, follow by name.
  List<String> variantOrder(
    List<CatalogHit> hits, {
    List<String> recent = const [],
  }) {
    final ids = {
      for (final hit in catalogRecentFirst(hits, recent)) ?hit.variantId,
    };
    final browsed = {
      for (final hit in hits) ...?hit.admittedVariantIds,
    }.difference(ids).toList()..sort(compareVariants);
    return [...ids, ...browsed];
  }

  String _normalizedLabel(String kind, String id) => _normalizedNames
      .putIfAbsent('$kind:$id', () => catalogNormalize(labelFor(kind, id)));

  String variantLabel(String id, {String query = ''}) =>
      labelFor('variant', id, query: query);

  String labelFor(String kind, String id, {String query = ''}) =>
      _displayNames.putIfAbsent('$kind:$id', () => _stableLabel(kind, id));

  String _stableLabel(String kind, String id) {
    final entity = bundle.entity(kind, id);
    if (entity == null) {
      throw ArgumentError.value(id, 'id', 'Unknown catalog entity');
    }
    final canonical = entity.names[locale] ?? entity.names['en']!;
    // Vocabulary admits results; it must never turn the query into their name.
    // Personal names retain their exact text across interface locale changes.
    final personal = _personalNames['$kind:$id'];
    if (personal != null) return personal;
    return canonical;
  }

  /// A self-contained execution name for surfaces without a separate subtitle.
  /// Picker rows use variantLabel plus distinctions among their visible siblings.
  String identifyingVariantLabel(String id) =>
      _identifyingNames.putIfAbsent(id, () => _identifyingLabel(id));

  // Immutable snapshot vocabulary: group displayed names once, rather than
  // scanning the entire catalog for each newly rendered row. Locale, personal
  // aliases, bundle and profile are already fenced by this index's identity.
  late final Map<String, List<CatalogVariant>> _labelSiblings = () {
    final groups = <String, List<CatalogVariant>>{};
    for (final variant in bundle.variants.values) {
      (groups[variantLabel(variant.id)] ??= []).add(variant);
    }
    return groups;
  }();

  String _identifyingLabel(String id) {
    final label = variantLabel(id);
    if (_personalNames.containsKey('variant:$id')) return label;
    final variant = bundle.variants[id]!;
    final siblings = _labelSiblings[label]!;
    if (siblings.length == 1) return label;
    final distinction = CatalogLabels(locale).distinction(variant, siblings);
    if (distinction.isEmpty) {
      return variant.names[locale] ?? variant.names['en']!;
    }
    final matching = siblings.where(
      (v) => CatalogLabels(locale).distinction(v, siblings) == distinction,
    );
    // Missing or identical dimensions cannot justify a fabricated distinction.
    if (matching.length > 1) {
      return variant.names[locale] ?? variant.names['en']!;
    }
    return '$label · $distinction';
  }

  Set<String> _intent(List<String> words) {
    final spans = <Set<String>>[];
    var pos = 0;
    while (pos < words.length) {
      final qualifier = _longest(words, pos, _qualifiers);
      if (qualifier != null) {
        spans.add(_qualifiers[qualifier]!);
        pos += qualifier.split(' ').length;
        continue;
      }
      final anchor = _longest(words, pos, _anchors);
      if (anchor != null) {
        spans.add(_anchors[anchor]!);
        pos += anchor.split(' ').length;
        continue;
      }
      if (!_particles.contains(words[pos])) {
        spans.add(_tokens[words[pos]] ?? {});
      }
      pos++;
    }
    var intent = _intersect(spans);
    if (intent.isEmpty && spans.isNotEmpty) {
      intent = _intersect(
        words
            .where((w) => !_particles.contains(w))
            .map((w) => _tokens[w] ?? {}),
      );
    }
    var longest = 0;
    final anchored = <String>{};
    final queryCounts = _counts(words.where((w) => !_particles.contains(w)));
    for (final entry in _movementAnchors.entries) {
      final keys = entry.key.split(' ');
      if (entry.key.isEmpty ||
          !_counts(
            keys,
          ).entries.every((e) => (queryCounts[e.key] ?? 0) >= e.value)) {
        continue;
      }
      if (keys.length > longest) {
        anchored.clear();
        longest = keys.length;
      }
      if (keys.length == longest) anchored.addAll(entry.value);
    }
    if (anchored.isNotEmpty) {
      final families = anchored
          .map((id) => bundle.variants[id]!.familyId)
          .toSet();
      intent = intent
          .where((id) => families.contains(bundle.variants[id]!.familyId))
          .toSet();
    }
    return intent;
  }

  Set<String> _qualified(
    List<String> words,
    Set<String> original, {
    bool includeAliases = true,
  }) {
    var allowed = Set<String>.of(original), pos = 0;
    while (pos < words.length) {
      final phrase = _longest(words, pos, _qualifiers);
      if (phrase != null) {
        allowed = allowed.intersection(_qualifiers[phrase]!);
        pos += phrase.split(' ').length;
      } else {
        pos++;
      }
    }
    if (!includeAliases) return allowed;
    final familyScope = <String>{};
    for (final label in _exact[words.join(' ')] ?? <_Label>[]) {
      if (label.term.source == 'canonical' && label.term.kind == 'family') {
        familyScope.addAll(_familyMembers[label.term.targetId] ?? {});
      }
    }
    final exactIds = _canonicalWords[_semanticKey(words)] ?? <String>{};
    pos = 0;
    while (pos < words.length) {
      final phrase = _longest(words, pos, _aliasScopes);
      if (phrase != null) {
        final scope = _aliasScopes[phrase]!;
        allowed.removeAll(
          scope.scope
              .difference(scope.admitted)
              .difference(familyScope)
              .difference(exactIds),
        );
        pos += phrase.split(' ').length;
      } else {
        pos++;
      }
    }
    return allowed;
  }

  List<CatalogBrowseGroup> get browseGroups {
    final groups =
        bundle.browse?.groups.values.toList() ?? <CatalogBrowseGroup>[];
    groups.sort((a, b) {
      final order = catalogNormalize(
        groupLabel(a),
      ).compareTo(catalogNormalize(groupLabel(b)));
      return order != 0 ? order : a.key.compareTo(b.key);
    });
    return List.unmodifiable(groups);
  }

  String groupLabel(CatalogBrowseGroup group) =>
      group.names[locale] ?? group.names['en']!;

  String? scopeUnavailableReason(CatalogFilter filter) {
    if (filter.groupKey == null) return null;
    if (bundle.browse == null) {
      return bundle.browseUnavailableReason ?? 'missing';
    }
    if (filter.groupKey != CatalogFilter.unclassified &&
        !bundle.browse!.groups.containsKey(filter.groupKey)) {
      return 'unsupported_group';
    }
    return null;
  }

  static String _groupWord(String text) =>
      catalogNormalize(text).split(' ').map(_singular).join(' ');

  // Browse groups by their name and synonyms, so a query is one lookup.
  late final Map<String, List<CatalogGroupAction>> _groupWords = () {
    final words = <String, List<CatalogGroupAction>>{};
    for (final group in browseGroups) {
      final action = CatalogGroupAction(
        groupKey: group.key,
        label: groupLabel(group),
        kind: group.kind,
      );
      for (final word in {
        for (final name in [?group.names[locale], ...?group.synonyms[locale]])
          _groupWord(name),
      }) {
        (words[word] ??= []).add(action);
      }
    }
    return words;
  }();

  List<CatalogGroupAction> groupActions(String query) =>
      List.unmodifiable(_groupWords[_groupWord(query)] ?? const []);

  /// Useful for favorites/recents without a second, less restrictive matcher.
  bool matchesVariant(
    String id, {
    String query = '',
    CatalogFilter filter = const CatalogFilter(),
    bool includeSuggestions = false,
  }) => search(
    query,
    filter: filter,
  ).admitsVariant(id, includeSuggestions: includeSuggestions);

  /// Remove only the equipment constraint: selected scope, query and family stay.
  List<String> availableEquipment(
    String query, {
    CatalogFilter filter = const CatalogFilter(),
  }) {
    final result = search(
      query,
      filter: filter.copyWith(equipmentKinds: const []),
    );
    return result._availableEquipment ??= _equipmentFor(result);
  }

  List<String> _equipmentFor(CatalogSearchResult result) {
    final kinds = <String>{
      for (final id in {...result.variantIds, ...result.secondaryVariantIds})
        bundle.variants[id]!.equipmentKind,
    }.toList();
    kinds.sort((a, b) {
      final order = catalogNormalize(
        CatalogLabels(locale).equipment(a),
      ).compareTo(catalogNormalize(CatalogLabels(locale).equipment(b)));
      return order != 0 ? order : a.compareTo(b);
    });
    return List.unmodifiable(kinds);
  }

  /// Custom groups are explicit personal choices, never inferred anatomy facts.
  bool matchesCustomName(
    String name, {
    String query = '',
    CatalogFilter filter = const CatalogFilter(),
    Set<String> personalGroups = const {},
  }) {
    if (filter.familyIds.isNotEmpty ||
        filter.equipmentKinds.isNotEmpty ||
        filter.facets.isNotEmpty ||
        filter.excludedFacets.isNotEmpty ||
        scopeUnavailableReason(filter) != null) {
      return false;
    }
    final group = filter.groupKey;
    if (group == CatalogFilter.unclassified && personalGroups.isNotEmpty) {
      return false;
    }
    if (group != null &&
        group != CatalogFilter.unclassified &&
        !personalGroups.contains(group)) {
      return false;
    }
    return catalogNormalize(name).contains(catalogNormalize(query));
  }

  CatalogSearchResult search(
    String query, {
    CatalogFilter filter = const CatalogFilter(),
  }) {
    // Input-limit responses must not retain arbitrarily large query strings.
    if (query.length > 200) return _searchResult(query, filter);
    final key = catalogCanonicalJson([query, filter.toJson()]);
    final cached = _searchResults.remove(key);
    if (cached != null) {
      _searchResults[key] = cached;
      return cached;
    }
    final result = _searchResult(query, filter);
    _searchResults[key] = result;
    if (_searchResults.length > _searchCacheLimit) {
      _searchResults.remove(_searchResults.keys.first);
    }
    return result;
  }

  CatalogSearchResult _searchResult(String query, CatalogFilter filter) {
    final primary = _search(
      query,
      filter: filter.copyWith(includeSecondary: false),
    );
    final secondary = filter.includeSecondary && filter.groupKey != null
        ? _search(query, filter: filter, secondaryOnly: true)
        : null;
    final unavailable = scopeUnavailableReason(filter);
    return CatalogSearchResult(
      status: unavailable == null ? primary.status : 'browse_unavailable',
      strict: primary.strict,
      suggested: primary.suggested,
      secondaryStrict: secondary?.strict ?? const [],
      secondarySuggested: secondary?.suggested ?? const [],
      groupActions: groupActions(query),
      scopeUnavailableReason: unavailable,
      corrections: {...primary.corrections, ...?secondary?.corrections}.toList()
        ..sort(),
      unresolvedTokens: primary.unresolvedTokens,
      identity: catalogHash(
        catalogCanonicalJson([identity, query, filter.toJson()]),
      ),
    );
  }

  CatalogSearchResult _search(
    String query, {
    CatalogFilter filter = const CatalogFilter(),
    bool secondaryOnly = false,
  }) {
    final words = _keyWords(catalogNormalize(query).split(' ')),
        key = words.join(' ');
    final resultIdentity = catalogHash(
      catalogCanonicalJson([identity, query, filter.toJson()]),
    );
    final unresolved = words
        .where((w) => !_tokens.containsKey(w) && !_particles.contains(w))
        .toList();
    CatalogSearchResult result(
      String status,
      List<CatalogHit> strict,
      List<CatalogHit> suggested,
      List<String> corrections,
    ) => CatalogSearchResult(
      status: status,
      strict: strict,
      suggested: suggested,
      corrections: corrections,
      unresolvedTokens: unresolved,
      identity: resultIdentity,
    );
    if (query.length > 200 || words.length > 12) {
      return result('input_limit', [], [], []);
    }
    final filtered = bundle.variants.values
        .where(
          (v) => filter.matches(
            v,
            browse: bundle.browse,
            secondaryOnly: secondaryOnly,
          ),
        )
        .map((v) => v.id)
        .toSet();
    final allowed = _qualified(words, filtered),
        literalQualified = _qualified(words, filtered, includeAliases: false);
    final lead = _leads[key] ?? const <String>[];
    final found = <String, _Ranked>{};
    final navigationAdmission = <String, Set<String>>{};
    void add(
      String kind,
      String id,
      int tier, {
      bool direct = false,
      bool canonical = false,
      bool localized = false,
      List<String>? recognized,
      Set<String>? admitted,
    }) {
      if (kind != 'variant') {
        (navigationAdmission['$kind:$id'] ??= <String>{}).addAll(
          admitted ?? _targetIds(kind, id).intersection(allowed),
        );
      }
      final e = bundle.entity(kind, id)!;
      final recognizedQuery = (recognized ?? words).join(' ');
      final match =
          tier * 8 +
          (direct ? 0 : 4) +
          (canonical ? 0 : 2) +
          (localized ? 0 : 1);
      final leads = kind == 'variant' ? lead.indexOf(e.key) : -1;
      final row = _Ranked(
        CatalogHit(
          kind: kind,
          id: id,
          key: e.key,
          tier: tier,
          label: labelFor(kind, id, query: recognizedQuery),
          recognizedQuery: recognizedQuery,
          match: match,
        ),
        [
          match,
          if (words.isNotEmpty && key.length > 1) ...[
            leads < 0 ? lead.length : leads,
            e is CatalogVariant
                ? catalogPriority[e.key] ?? catalogPriority.length
                : 0,
            e is CatalogVariant ? e.facets.length : 0,
          ],
          _normalizedLabel(kind, id),
          labelFor(kind, id),
          id,
        ],
      );
      final old = found['$kind:$id'];
      if (old == null || _compare(row.rank, old.rank) < 0) {
        found['$kind:$id'] = row;
      }
    }

    final corrections = <String>{};
    if (words.isEmpty || key.length == 1) {
      for (final f in bundle.families.values) {
        if ((_familyMembers[f.id] ?? {}).intersection(allowed).isNotEmpty) {
          add('family', f.id, 1, direct: true);
        }
      }
    } else {
      for (final label in _exact[key] ?? <_Label>[]) {
        final t = label.term;
        if (t.kind == 'equipment_model' &&
            catalogLiteralKey(t.text) != catalogLiteralKey(query)) {
          continue;
        }
        final unscopedModel =
            t.kind == 'equipment_model' &&
            filter.groupKey == null &&
            !secondaryOnly &&
            filter.familyIds.isEmpty &&
            filter.equipmentKinds.isEmpty &&
            filter.facets.isEmpty &&
            filter.excludedFacets.isEmpty;
        if (unscopedModel || label.ids.intersection(allowed).isNotEmpty) {
          // For a query with leads, another language's name for some other
          // exercise is an ordinary match.
          final otherName =
              lead.isNotEmpty &&
              t.source == 'canonical' &&
              t.locale != locale &&
              t.kind == 'variant' &&
              !lead.contains(bundle.variants[t.targetId]!.key);
          // A scoped term's target is an editorial vocabulary carrier, not
          // permission to navigate to every execution in that family.
          if (!otherName &&
              (t.kind == 'variant' ||
                  (!t.qualifier && t.source != 'scoped_terms'))) {
            add(
              t.kind,
              t.targetId,
              0,
              direct: true,
              canonical: t.source == 'canonical',
              localized: t.locale == locale,
              admitted: label.ids.intersection(allowed),
            );
          }
          for (final id in label.ids.intersection(allowed)) {
            add('variant', id, 1);
          }
        }
      }
      // A muscle word means the exercises that train it, before exercises
      // that only have the word in their name.
      for (final action in groupActions(query)) {
        final group = CatalogFilter(groupKey: action.groupKey);
        for (final id in filtered) {
          if (group.matches(bundle.variants[id]!, browse: bundle.browse)) {
            add('variant', id, 1, direct: true);
          }
        }
      }
      final intent = _intent(words);
      for (final id in intent.intersection(allowed)) {
        add('variant', id, 1);
      }
      final last = words.last;
      final prefixable =
          !_tokens.containsKey(last) ||
          (intent.isEmpty &&
              !_anchors.containsKey(last) &&
              !_qualifiers.containsKey(last));
      if (last.length >= 2 && prefixable) {
        for (final completion in _tokens.keys) {
          if (completion == last || !completion.startsWith(last)) continue;
          final completed = _keyWords([
            ...words.take(words.length - 1),
            completion,
          ]);
          for (final id in _intent(
            completed,
          ).intersection(_qualified(completed, literalQualified))) {
            add('variant', id, 2, recognized: completed);
          }
        }
      }
      final unknown = [
        for (var i = 0; i < words.length; i++)
          if (!_tokens.containsKey(words[i])) i,
      ];
      if (unknown.isNotEmpty &&
          unknown.length <= 2 &&
          unknown.every(
            (i) =>
                words[i].length > 3 && RegExp(r'^[a-z]+$').hasMatch(words[i]),
          )) {
        final choices = <List<(String, int)>>[];
        for (final i in unknown) {
          final word = words[i], budget = words[i].length < 8 ? 1 : 2;
          final options = <(String, int)>[];
          for (final candidate in _tokens.keys) {
            if ((word.length - candidate.length).abs() > budget) continue;
            final distance = _distance(word, candidate);
            if (distance <= budget) options.add((candidate, distance));
          }
          choices.add(options);
        }
        void visit(int n, List<(String, int)> chosen) {
          if (n < choices.length) {
            for (final choice in choices[n]) {
              visit(n + 1, [...chosen, choice]);
            }
            return;
          }
          if (chosen.fold<int>(0, (sum, e) => sum + e.$2) > 2) return;
          final typed = List<String>.of(words);
          for (var i = 0; i < unknown.length; i++) {
            typed[unknown[i]] = chosen[i].$1;
          }
          final corrected = _keyWords(typed);
          final ids = _intent(
            corrected,
          ).intersection(_qualified(corrected, literalQualified));
          if (ids.isNotEmpty) corrections.add(corrected.join(' '));
          for (final id in ids) {
            add('variant', id, 3, recognized: corrected);
          }
        }

        visit(0, []);
      }
    }
    final ordered = found.values.toList()
      ..sort((a, b) => _compare(a.rank, b.rank));
    CatalogHit pinNavigation(_Ranked ranked) {
      final hit = ranked.hit;
      if (!hit.isNavigation) return hit;
      final admitted = navigationAdmission['${hit.kind}:${hit.id}']!;
      // Drill-down preserves concrete result ranking; browse children follow
      // their displayed labels, independently of incidental bundle/UUID order.
      final children = ordered
          .where((r) => r.hit.kind == 'variant' && admitted.contains(r.hit.id))
          .map((r) => r.hit.id)
          .toList();
      if (children.isEmpty) {
        children.addAll(bundle.variants.keys.where(admitted.contains));
        children.sort(compareVariants);
      }
      return CatalogHit(
        kind: hit.kind,
        id: hit.id,
        key: hit.key,
        tier: hit.tier,
        label: hit.label,
        recognizedQuery: hit.recognizedQuery,
        match: hit.match,
        admittedVariantIds: List.unmodifiable(children),
      );
    }

    return result(
      words.isEmpty || key.length == 1 ? 'browse' : 'ok',
      ordered.where((r) => r.hit.tier < 3).map(pinNavigation).toList(),
      ordered.where((r) => r.hit.tier == 3).map(pinNavigation).toList(),
      corrections.toList()..sort(),
    );
  }
}

String _semanticKey(Iterable<String> words) =>
    (words.where((w) => !_particles.contains(w)).toList()..sort()).join(' ');
Map<String, int> _counts(Iterable<String> words) {
  final result = <String, int>{};
  for (final w in words) {
    result[w] = (result[w] ?? 0) + 1;
  }
  return result;
}

String? _longest(List<String> words, int pos, Map<String, dynamic> map) {
  for (var end = words.length; end > pos; end--) {
    final phrase = words.sublist(pos, end).join(' ');
    if (map.containsKey(phrase)) return phrase;
  }
  return null;
}

Set<String> _intersect(Iterable<Set<String>> spans) {
  final iterator = spans.iterator;
  if (!iterator.moveNext()) return {};
  var result = Set<String>.of(iterator.current);
  while (iterator.moveNext()) {
    result = result.intersection(iterator.current);
  }
  return result;
}

int _compare(List<Comparable<dynamic>> a, List<Comparable<dynamic>> b) {
  for (var i = 0; i < a.length; i++) {
    final value = a[i].compareTo(b[i]);
    if (value != 0) return value;
  }
  return 0;
}

int _distance(String a, String b) {
  final grid = List.generate(
    a.length + 1,
    (i) => List.generate(
      b.length + 1,
      (j) => i == 0
          ? j
          : j == 0
          ? i
          : 0,
    ),
  );
  for (var i = 1; i <= a.length; i++) {
    for (var j = 1; j <= b.length; j++) {
      var value = grid[i - 1][j] + 1;
      for (final other in [
        grid[i][j - 1] + 1,
        grid[i - 1][j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1),
      ]) {
        if (other < value) value = other;
      }
      if (i > 1 &&
          j > 1 &&
          a[i - 1] == b[j - 2] &&
          a[i - 2] == b[j - 1] &&
          grid[i - 2][j - 2] + 1 < value) {
        value = grid[i - 2][j - 2] + 1;
      }
      grid[i][j] = value;
    }
  }
  return grid[a.length][b.length];
}
