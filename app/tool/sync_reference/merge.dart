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

/// Per part: a part of the base that one side removed stays removed, whatever
/// the other side did to it; a side that did not change a part takes the other
/// side's version; when both changed it, [mineWins] picks. Naming an optional
/// member that holds nothing, or leaving it out, changes no part
/// ([_compared]); the part kept is stored as it was sent.
Map<String, Object?> mergeParts(
  Map<String, Object?> base,
  Map<String, Object?> theirs,
  Map<String, Object?> mine, {
  required bool mineWins,
}) {
  bool same(Map<String, Object?> a, Map<String, Object?> b, String key) =>
      a.containsKey(key) == b.containsKey(key) &&
      canonicalJson(_compared(key, a[key])) ==
          canonicalJson(_compared(key, b[key]));
  final keys = {...theirs.keys, ...mine.keys, ...base.keys};
  final out = <String, Object?>{};
  for (final key in keys) {
    if (base.containsKey(key) &&
        !(mine.containsKey(key) && theirs.containsKey(key))) {
      continue;
    }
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

/// [part] in the form in which two versions of it are compared: an item or a
/// set without a `superset_id`, `targets.drops` or `drops` that holds nothing,
/// which means the same as a missing one (sections 7.2 and 7.3).
Object? _compared(String key, Object? part) {
  if (part is! Map<String, Object?>) return part;
  bool none(Object? value) =>
      value == null || value == '' || (value is List && value.isEmpty);
  final out = {...part};
  if (key.startsWith('items/') || key.startsWith('sets/')) {
    if (none(out['superset_id'])) out.remove('superset_id');
  }
  if (key.startsWith('sets/') && none(out['drops'])) out.remove('drops');
  final targets = out['targets'];
  if (key.startsWith('items/') &&
      targets is Map<String, Object?> &&
      targets['drops'] == null) {
    out['targets'] = {...targets}..remove('drops');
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

/// Workout `selections` entries never change once written (same `id`, same
/// selection), so a merge takes their union by `id` from the base and both
/// sides and keeps those a set of the result names. A set is never separated
/// from its selection.
Map<String, Object?> keepSelections(
  Map<String, Object?> merged,
  List<Map<String, Object?>> sources,
) {
  if (!sources.any((b) => b['selections'] is List)) return merged;
  final union = <String, Object?>{};
  for (final body in sources) {
    for (final entry in (body['selections'] as List?) ?? const []) {
      if (entry is Map && entry['id'] is String) {
        union.putIfAbsent(entry['id'] as String, () => entry);
      }
    }
  }
  final used = {
    for (final set in (merged['sets'] as List?) ?? const [])
      if (set is Map && set['selection_id'] is String)
        set['selection_id'] as String,
  };
  return {
    ...merged,
    'selections': [
      for (final e in union.entries)
        if (used.contains(e.key)) e.value,
    ],
  };
}
