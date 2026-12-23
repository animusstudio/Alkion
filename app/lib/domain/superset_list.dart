import 'dart:math' as math;

import 'supersets.dart';

/// One entry of a [SupersetList]: an exercise on its own, or a superset.
final class SupersetEntry<T extends Object> {
  const SupersetEntry._(this.id, this.items);

  /// The stored ID of a superset; null for an exercise on its own and for a
  /// superset just made, which gets its ID from [SupersetList.placed].
  final String? id;

  /// At least one exercise, in order; a superset has two or more.
  final List<T> items;

  bool get isSuperset => items.length > 1;
}

/// A row of a flat list of the entries: an exercise, or with a null [item]
/// the heading over the exercises of a superset.
typedef SupersetRow<T extends Object> = ({SupersetEntry<T> entry, T? item});

/// The exercises of a day or workout as the list a person sees and moves:
/// each entry is an exercise or a whole superset, so no change here can
/// separate one (supersets and drop sets S11).
///
/// Every change returns a new list and touches no item; [placed] gives the
/// order and the IDs to write. An item is found by `==`.
final class SupersetList<T extends Object> {
  const SupersetList._(this.entries);

  /// [items] in their order, grouped as [readSupersets] reads them.
  factory SupersetList(
    Iterable<T> items, {
    required String? Function(T item) supersetId,
  }) {
    final supersets = readSupersets(
      items,
      block: (item) => item,
      supersetId: supersetId,
    ).byBlock;
    final entries = <SupersetEntry<T>>[];
    for (final item in items) {
      final superset = supersets[item];
      if (superset == null) {
        entries.add(SupersetEntry._(null, List.unmodifiable([item])));
      } else if (superset.blocks.first == item) {
        entries.add(SupersetEntry._(superset.id, superset.blocks));
      }
    }
    return SupersetList._(List.unmodifiable(entries));
  }

  final List<SupersetEntry<T>> entries;

  /// The entry that holds [item].
  SupersetEntry<T> entryOf(T item) => entries[_indexOf(item)];

  /// The exercises done in turns with [item]; empty when it is on its own.
  List<T> partnersOf(T item) => [
    for (final other in entryOf(item).items)
      if (other != item) other,
  ];

  /// [item] at the end of the superset of [to], or as its partner when [to]
  /// is on its own. It leaves the superset it was in.
  SupersetList<T> add(T item, {required T to}) {
    if (item == to || entryOf(to).items.contains(item)) return this;
    final rest = remove(item);
    final index = rest._indexOf(to);
    return rest._replace(index, [
      _entry(rest.entries[index].id, [...rest.entries[index].items, item]),
    ]);
  }

  /// [item] on its own, just below the superset it was in.
  SupersetList<T> takeOut(T item) {
    final index = _indexOf(item);
    if (!entries[index].isSuperset) return this;
    return _replace(index, [
      _without(entries[index], item),
      _entry(null, [item]),
    ]);
  }

  /// Every exercise of [item]'s superset on its own, in the same order.
  SupersetList<T> split(T item) {
    final index = _indexOf(item);
    return _replace(index, [
      for (final each in entries[index].items) _entry(null, [each]),
    ]);
  }

  /// The list without [item].
  SupersetList<T> remove(T item) {
    final index = _indexOf(item);
    final entry = entries[index];
    return _replace(index, [if (entry.isSuperset) _without(entry, item)]);
  }

  /// The entry at [from] at the final index [to].
  SupersetList<T> moveEntry(int from, int to) =>
      SupersetList._(_moved(entries, from, to));

  /// The exercise at [from] of the superset [entry] at the final index [to]
  /// inside it.
  SupersetList<T> moveInside(SupersetEntry<T> entry, int from, int to) {
    final index = entries.indexOf(entry);
    return _replace(index, [_entry(entry.id, _moved(entry.items, from, to))]);
  }

  /// The entries as rows of one flat list: a superset is its heading and then
  /// its exercises.
  List<SupersetRow<T>> get rows => [
    for (final entry in entries) ...[
      if (entry.isSuperset) (entry: entry, item: null),
      for (final item in entry.items) (entry: entry, item: item),
    ],
  ];

  /// The row at [from] of [rows] dropped at the final index [to], as a
  /// reorderable list reports it. A heading moves its whole superset; over its
  /// own exercises it goes one place down. An exercise of a superset moves
  /// only inside it, and past either end it stays the first or the last.
  /// Anything else dropped among the rows of a superset goes past all of it.
  SupersetList<T> moveRow(int from, int to) {
    final rows = this.rows;
    final (:entry, :item) = rows[from];
    final length = entry.items.length;
    if (entry.isSuperset && item != null) {
      final place = entry.items.indexOf(item);
      return moveInside(entry, place, (place + to - from).clamp(0, length - 1));
    }
    final at = entries.indexOf(entry);
    final down = to > from;
    if (entry.isSuperset && down && to - from <= length) {
      return moveEntry(at, math.min(at + 1, entries.length - 1));
    }
    rows.removeAt(from);
    final beyond = {
      for (final row in down ? rows.take(to) : rows.skip(to)) row.entry,
    };
    return moveEntry(
      at,
      entries
          .where((other) => other != entry && beyond.contains(other) == down)
          .length,
    );
  }

  /// Every item in order with the superset ID to write: null on its own, and
  /// one from [newId] for a superset that has none yet or shares its ID with
  /// an earlier one, which could otherwise run together with it.
  List<({T item, String? supersetId})> placed(String Function() newId) {
    final used = <String>{};
    final result = <({T item, String? supersetId})>[];
    for (final entry in entries) {
      String? id;
      if (entry.isSuperset) {
        id = entry.id;
        if (id == null || !used.add(id)) used.add(id = newId());
      }
      for (final item in entry.items) {
        result.add((item: item, supersetId: id));
      }
    }
    return result;
  }

  int _indexOf(T item) {
    final index = entries.indexWhere((entry) => entry.items.contains(item));
    if (index < 0) throw ArgumentError.value(item, 'item', 'Not in the list');
    return index;
  }

  SupersetList<T> _replace(int index, List<SupersetEntry<T>> by) =>
      SupersetList._(
        List.unmodifiable([
          ...entries.take(index),
          ...by,
          ...entries.skip(index + 1),
        ]),
      );

  /// A superset of one ends.
  static SupersetEntry<T> _entry<T extends Object>(String? id, List<T> items) =>
      SupersetEntry._(items.length > 1 ? id : null, List.unmodifiable(items));

  static SupersetEntry<T> _without<T extends Object>(
    SupersetEntry<T> entry,
    T item,
  ) => _entry(entry.id, [
    for (final other in entry.items)
      if (other != item) other,
  ]);

  static List<E> _moved<E>(List<E> list, int from, int to) {
    final moved = [...list];
    moved.insert(to, moved.removeAt(from));
    return List.unmodifiable(moved);
  }
}
