import 'package:uuid/uuid.dart';

import '../../domain/supersets.dart';
import '../engine/sync_storage.dart';

// The supersets of a day or workout once the user's values are back (use my
// values plan D6, supersets S3 and S17). Only the exercises a superset joins
// count, never its ID, and the IDs worked out here are the ones written, so
// what is shown is what comes of it.

/// The live rows of a day or workout, in their order.
final class _Rows {
  _Rows(Iterable<(String, SyncRowContent)> rows)
    : rows = [
        for (final row in rows)
          if (!row.$2.deleted) row,
      ] {
    this.rows.sort((a, b) {
      final (x, y) = (_place(a.$2), _place(b.$2));
      final order = x is num && y is num ? x.compareTo(y) : 0;
      return order != 0 ? order : a.$1.compareTo(b.$1);
    });
  }
  final List<(String, SyncRowContent)> rows;

  static Object? _place(SyncRowContent row) =>
      row.fields['set_number'] ?? row.fields['position'];

  static String? idOf(SyncRowContent row) => switch (row.fields[_superset]) {
    final String id => id,
    _ => null,
  };

  /// An item is an exercise; a set names its block, an old one none.
  static String block((String, SyncRowContent) row) {
    final fields = row.$2.fields;
    return fields.containsKey('set_number')
        ? '${fields['block_id'] ?? fields['exercise_id']}'
        : row.$1;
  }

  late final Map<String, Object?> exercises = {
    for (final row in rows) block(row): row.$2.fields['exercise_id'],
  };
  late final Map<String, Superset<String>> supersets = readSupersets(
    rows,
    block: block,
    supersetId: (row) => idOf(row.$2),
  ).byBlock;
}

const _superset = 'superset_id';

/// [SyncStorageReader.supersetsAfter].
SyncSupersetReturn supersetsAfter({
  required Iterable<(String, SyncRowContent)> was,
  required Iterable<(String, SyncRowContent)> now,
  required Iterable<(String, SyncRowContent)> after,
  required Set<String> returning,
  required Set<String> moved,
}) {
  final had = _Rows(was), here = _Rows(now), then = _Rows(after);
  final place = {
    for (final (index, block) in then.exercises.keys.indexed) block: index,
  };
  Set<String> blocksOf(Set<String> ids) => {
    for (final row in then.rows)
      if (ids.contains(row.$1)) _Rows.block(row),
  };
  final back = blocksOf(returning), joined = blocksOf(moved);

  /// Its exercises are all there, with none between them.
  bool stands(Superset<String> superset) {
    final places = [for (final block in superset.blocks) ?place[block]]..sort();
    return places.length == superset.blocks.length &&
        places.last - places.first == places.length - 1;
  }

  // Which superset each exercise goes to: the one it is in now, unless the
  // user's own comes back.
  final goes = <String, Superset<String>?>{
    for (final block in place.keys) block: here.supersets[block],
  };
  for (final own in had.supersets.values.toSet()) {
    final mine = own.blocks.where(back.contains).toList();
    if (mine.isEmpty) continue;
    final all = own.blocks.toSet();
    bool within(Superset<String> other) => other.blocks.every(all.contains);
    if (mine.any(
      (block) => switch (here.supersets[block]) {
        final other? => other.blocks.length == all.length && within(other),
        null => false,
      },
    )) {
      continue;
    }
    // Where the user changed only other values, a superset the other phone
    // made is not ended for the user's, nor changed for one of its members.
    bool stay(String block) => switch (here.supersets[block]) {
      final other? => stands(other),
      null => false,
    };
    final leave =
        !mine.any(joined.contains) &&
        (mine.every(stay) ||
            own.blocks.any(
              (block) => stay(block) && !within(here.supersets[block]!),
            ));
    if (!leave && stands(own)) {
      for (final block in own.blocks) {
        goes[block] = own;
      }
    } else {
      for (final block in mine) {
        if (joined.contains(block)) goes[block] = null;
      }
    }
  }
  for (final block in back) {
    // The user took it out of its superset.
    if (had.supersets[block] == null && joined.contains(block)) {
      goes[block] = null;
    }
  }

  // Neighbours that go to one superset form it. No ID is left on an exercise
  // that is in none, and no two supersets share one: exercises that move
  // later would join them.
  final formed = <List<String>>[];
  Superset<String>? last;
  for (final block in place.keys) {
    final superset = goes[block];
    if (superset != null && identical(superset, last)) {
      formed.last.add(block);
    } else {
      formed.add([block]);
    }
    last = superset;
  }
  formed.removeWhere((blocks) => blocks.length < 2);
  final ids = <String, String>{};
  bool stays(List<String> blocks) =>
      identical(goes[blocks.first], here.supersets[blocks.first]);
  // Those that stay choose first, so their rows need no other ID.
  for (final blocks in [
    ...formed.where(stays),
    ...formed.where((blocks) => !stays(blocks)),
  ]) {
    var id = goes[blocks.first]!.id;
    if (ids.containsValue(id)) {
      // The same each time it is worked out.
      id = const Uuid().v5(Namespace.oid.value, '$id/${blocks.first}');
    }
    for (final block in blocks) {
      ids[block] = id;
    }
  }

  final before = here.supersets.values.toSet().map((s) => s.blocks).toList();
  Set<String>? partners(List<List<String>> supersets, String block) =>
      supersets.where((blocks) => blocks.contains(block)).firstOrNull?.toSet();
  bool same(String block) {
    final a = partners(before, block), b = partners(formed, block);
    return a?.length == b?.length && (a == null || a.containsAll(b!));
  }

  List<List<Object?>> exercises(_Rows rows, List<List<String>> supersets) => [
    for (final blocks in supersets)
      [for (final block in blocks) rows.exercises[block]],
  ];
  return SyncSupersetReturn(
    now: exercises(here, before),
    after: exercises(then, formed),
    differ: '$before' != '$formed',
    ids: {
      for (final row in then.rows)
        if (returning.contains(row.$1) ||
            _Rows.idOf(row.$2) != ids[_Rows.block(row)])
          row.$1: ids[_Rows.block(row)],
    },
    changed: {
      for (final row in then.rows)
        if (!same(_Rows.block(row))) row.$1,
    },
  );
}
