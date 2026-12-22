import 'dart:convert';

import '../domain/catalog_execution.dart';
import '../domain/evidence.dart';
import '../store/local_store.dart';

final class CatalogPersonalState {
  CatalogPersonalState({
    required this.revision,
    required Set<String> favorites,
    required List<Map<String, Object?>> recents,
    Map<String, String> labels = const {},
    this.carried = false,
  }) : favorites = Set.unmodifiable(favorites),
       recents = List.unmodifiable(
         recents.map((r) => Map<String, Object?>.unmodifiable(r)),
       ),
       labels = Map.unmodifiable(labels);
  final int revision;
  final Set<String> favorites;
  final List<Map<String, Object?>> recents;
  final Map<String, String> labels;

  /// Read from another bundle's row: it may name variants this bundle does
  /// not have.
  final bool carried;
}

/// Throws unless [choice] is an entry of [CatalogPersonalState.recents] this
/// build can read.
void checkSavedCatalogChoice(Map<String, Object?> choice) {
  catalogEvidenceKeys(Map<String, dynamic>.from(choice), {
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
  final custom = choice['variantId'] == null;
  // An older build's owned-exercise choice names nothing else.
  final owned = custom && choice['ownedExerciseId'] != null;
  if (choice['version'] != 1 ||
      choice['variantId'] is! String? ||
      choice['nickname'] is! String? ||
      (!owned && choice['setupId'] is! String) ||
      (custom &&
          !owned &&
          (choice['customId'] is! String ||
              choice['customName'] is! String ||
              choice['customProfile'] is! String ||
              choice['personalGroups'] is! List ||
              (choice['personalGroups'] as List).any((g) => g is! String)))) {
    throw const FormatException('Unreadable personal choice');
  }
}

final class PreparedCatalogPersonalState {
  PreparedCatalogPersonalState(
    this.token,
    this.key,
    this.expectedRevision,
    this.bytes,
  );
  final StoreToken token;
  final String key;
  final int expectedRevision;
  final List<int> bytes;
}

final class CatalogPersonalStateStore {
  const CatalogPersonalStateStore.local(this.db);
  final LocalDatabase db;
  String _key(String digest) => 'exercise-discovery:$digest:shared';

  /// The personal state saved for [bundleDigest], read in [tx]. When none is
  /// saved yet, the one last saved for another bundle, as
  /// [CatalogPersonalState.carried] at revision 0: the first change then
  /// writes this bundle's own row, and the other row is never touched.
  Future<CatalogPersonalState> loadIn(
    LocalRead tx, {
    required String bundleDigest,
  }) async {
    final row = await tx.localState(
      LocalStateKind.catalogSelection,
      _key(bundleDigest),
    );
    return row == null
        ? await _carriedIn(tx) ??
              CatalogPersonalState(revision: 0, favorites: {}, recents: [])
        : _decode(row, bundleDigest);
  }

  /// The latest state any bundle saved, or null. A row this build cannot
  /// read is skipped and kept: the next older one is taken.
  Future<CatalogPersonalState?> _carriedIn(LocalRead tx) async {
    final rows = [
      for (final row in await tx.getAll(
        "SELECT state_key,revision,payload_bytes,updated_at FROM local_state "
        "WHERE profile_id=? AND state_kind=? "
        "AND state_key LIKE 'exercise-discovery:%:shared'",
        [tx.profileId, LocalStateKind.catalogSelection.name],
      ))
        (
          row: row,
          key: row['state_key'] as String,
          at:
              DateTime.tryParse('${row['updated_at']}') ??
              DateTime.fromMillisecondsSinceEpoch(0),
        ),
    ];
    rows.sort((a, b) {
      final time = b.at.compareTo(a.at);
      return time != 0 ? time : a.key.compareTo(b.key);
    });
    for (final (:row, :key, at: _) in rows) {
      try {
        final saved = _decode(row, key.split(':')[1]);
        saved.recents.forEach(checkSavedCatalogChoice);
        return CatalogPersonalState(
          revision: 0,
          favorites: saved.favorites,
          recents: saved.recents,
          carried: true,
        );
      } on Object {
        continue;
      }
    }
    return null;
  }

  static CatalogPersonalState _decode(
    Map<String, dynamic> row,
    String bundleDigest,
  ) {
    final json = decodeCatalogBytes(row['payload_bytes']!);
    catalogEvidenceKeys(json, {
      'format',
      'version',
      'bundleDigest',
      'scope',
      'favorites',
      'recents',
      'labels',
    });
    if (json['format'] != 'alkion-personal-catalog' ||
        json['version'] != 1 ||
        json['bundleDigest'] != bundleDigest ||
        json['scope'] != 'shared') {
      throw const StoreException('catalog_personal_state_preserved');
    }
    return CatalogPersonalState(
      revision: row['revision'] as int,
      favorites: (json['favorites'] as List).cast<String>().toSet(),
      recents: (json['recents'] as List)
          .map((r) => Map<String, Object?>.from(r as Map))
          .toList(),
      labels: Map<String, String>.from(json['labels'] as Map),
    );
  }

  PreparedCatalogPersonalState prepare({
    required String bundleDigest,
    required int expectedRevision,
    required Set<String> favorites,
    required List<Map<String, Object?>> recents,
    Map<String, String> labels = const {},
  }) => PreparedCatalogPersonalState(
    db.token,
    _key(bundleDigest),
    expectedRevision,
    List.unmodifiable(
      localBytes({
        'format': 'alkion-personal-catalog',
        'version': 1,
        'bundleDigest': bundleDigest,
        'scope': 'shared',
        'favorites': favorites.toList()..sort(),
        'recents': recents,
        'labels': labels,
      }),
    ),
  );
  Future<int> commitPrepared(PreparedCatalogPersonalState intent) =>
      db.writeTransaction((tx) async {
        final previous = await tx.localState(
          LocalStateKind.catalogSelection,
          intent.key,
        );
        if (previous != null &&
            previous['revision'] == intent.expectedRevision + 1 &&
            base64Encode((previous['payload_bytes'] as List).cast<int>()) ==
                base64Encode(intent.bytes)) {
          return previous['revision'] as int;
        }
        return tx.putLocalState(
          LocalStateKind.catalogSelection,
          intent.key,
          localBytes(jsonDecode(utf8.decode(intent.bytes))),
          expectedRevision: intent.expectedRevision,
        );
      }, expected: intent.token);
}
