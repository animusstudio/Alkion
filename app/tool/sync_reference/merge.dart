import 'canonical_json.dart';

/// Splits a body into the parts the protocol names (section 6.2): `fields`,
/// `binding`, `contexts/<id>`, `items/<id>`, `sets/<id>` and `order`.
Map<String, Object?> splitParts(String collection, Map<String, Object?> body) {
  final fields = Map<String, Object?>.of(body);
  final parts = <String, Object?>{};
  if (collection == 'exercises' && fields.containsKey('binding')) {
    parts['binding'] = fields.remove('binding');
  }
  final arrayKey = _arrayKeys[collection];
  if (arrayKey != null && _splittable(fields[arrayKey])) {
    final list = fields.remove(arrayKey)! as List;
    for (final item in list) {
      parts['$arrayKey/${(item as Map)['id']}'] = item;
    }
    if (collection != 'exercises') {
      parts['order'] = [for (final item in list) (item as Map)['id']];
    }
  }
  parts['fields'] = fields;
  return parts;
}

/// Puts the parts back together. Items follow the `order` part when there is
/// one, then any item the order does not name.
Map<String, Object?> joinParts(String collection, Map<String, Object?> parts) {
  final body = Map<String, Object?>.of(
    (parts['fields'] as Map<String, Object?>?) ?? <String, Object?>{},
  );
  if (parts.containsKey('binding')) body['binding'] = parts['binding'];
  final arrayKey = _arrayKeys[collection];
  if (arrayKey != null) {
    final prefix = '$arrayKey/';
    final items = <String, Object?>{
      for (final e in parts.entries)
        if (e.key.startsWith(prefix)) e.key.substring(prefix.length): e.value,
    };
    if (items.isNotEmpty || parts.containsKey('order')) {
      final ids = <String>[
        for (final id in (parts['order'] as List?) ?? const [])
          if (items.containsKey(id)) id as String,
      ];
      for (final id in items.keys) {
        if (!ids.contains(id)) ids.add(id);
      }
      body[arrayKey] = [for (final id in ids) items[id]];
    }
  }
  return body;
}

/// Per part: a side that did not change it takes the other side's version; when
/// both changed it, [mineWins] picks.
Map<String, Object?> mergeParts(
  Map<String, Object?> base,
  Map<String, Object?> theirs,
  Map<String, Object?> mine, {
  required bool mineWins,
}) {
  bool same(Map<String, Object?> a, Map<String, Object?> b, String key) =>
      a.containsKey(key) == b.containsKey(key) &&
      canonicalJson(a[key]) == canonicalJson(b[key]);
  final keys = {...theirs.keys, ...mine.keys, ...base.keys};
  final out = <String, Object?>{};
  for (final key in keys) {
    final Map<String, Object?> source;
    if (same(mine, base, key)) {
      source = theirs;
    } else if (same(theirs, base, key)) {
      source = mine;
    } else {
      source = mineWins ? mine : theirs;
    }
    if (source.containsKey(key)) out[key] = source[key];
  }
  return out;
}

const _arrayKeys = {
  'exercises': 'contexts',
  'splits': 'items',
  'workouts': 'sets',
};

bool _splittable(Object? list) =>
    list is List && list.every((e) => e is Map && e['id'] is String);
