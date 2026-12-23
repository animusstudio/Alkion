import 'package:alkion/domain/superset_list.dart';
import 'package:flutter_test/flutter_test.dart';

// The list a person sees of a day or workout and its changes (supersets and
// drop sets S11, A13): `A B` are exercises, `A+B` a superset.

SupersetList<String> _list(String text) {
  final ids = <String, String>{};
  final items = <String>[];
  for (final (i, entry) in text.split(' ').indexed) {
    final members = entry.split('+');
    items.addAll(members);
    if (members.length > 1) {
      for (final member in members) {
        ids[member] = 'id$i';
      }
    }
  }
  return SupersetList(items, supersetId: (item) => ids[item]);
}

String _text(SupersetList<String> list) =>
    list.entries.map((entry) => entry.items.join('+')).join(' ');

/// [list] written out and read again.
String _reread(SupersetList<String> list) {
  var made = 0;
  final placed = list.placed(() => 'new${made++}');
  final ids = {for (final p in placed) p.item: p.supersetId};
  return _text(
    SupersetList([for (final p in placed) p.item], supersetId: (i) => ids[i]),
  );
}

void main() {
  for (final (name, before, change, after)
      in <
        (
          String,
          String,
          SupersetList<String> Function(SupersetList<String>),
          String,
        )
      >[
        ('two make a pair', 'A B C D', (l) => l.add('D', to: 'B'), 'A B+D C'),
        ('from above', 'A B C', (l) => l.add('A', to: 'C'), 'B C+A'),
        (
          'a third joins at the end',
          'A+B C D',
          (l) => l.add('D', to: 'A'),
          'A+B+D C',
        ),
        ('a member stays', 'A+B C', (l) => l.add('B', to: 'A'), 'A+B C'),
        (
          'one of a pair leaves it',
          'A+B C',
          (l) => l.add('A', to: 'C'),
          'B C+A',
        ),
        (
          'one of three leaves them',
          'A+B+C D+E',
          (l) => l.add('B', to: 'E'),
          'A+C D+E+B',
        ),
        (
          'taken out to just below',
          'A+B+C D',
          (l) => l.takeOut('A'),
          'B+C A D',
        ),
        (
          'a pair ends when one is taken out',
          'A+B C',
          (l) => l.takeOut('B'),
          'A B C',
        ),
        ('nothing to take out', 'A B', (l) => l.takeOut('A'), 'A B'),
        (
          'split keeps the order',
          'A B+C+D E',
          (l) => l.split('C'),
          'A B C D E',
        ),
        ('removed from three', 'A+B+C', (l) => l.remove('B'), 'A+C'),
        ('removed from a pair', 'A+B C', (l) => l.remove('A'), 'B C'),
        ('removed on its own', 'A B+C', (l) => l.remove('A'), 'B+C'),
        (
          'a superset moves as one',
          'A+B C D',
          (l) => l.moveEntry(0, 1),
          'C A+B D',
        ),
        (
          'one moves past a superset',
          'A B+C D',
          (l) => l.moveEntry(0, 1),
          'B+C A D',
        ),
        (
          'inside a superset',
          'A B+C+D',
          (l) => l.moveInside(l.entries[1], 0, 2),
          'A C+D+B',
        ),
      ]) {
    test('$name: $before to $after', () {
      final list = _list(before);
      final changed = change(list);
      expect(_text(changed), after);
      expect(_reread(changed), after, reason: 'what is written reads the same');
      expect(_text(list), before, reason: 'the list itself is unchanged');
    });
  }

  test('partners are the others of the superset', () {
    final list = _list('A+B+C D');
    expect(list.partnersOf('B'), ['A', 'C']);
    expect(list.partnersOf('D'), isEmpty);
  });

  test('only a new superset gets a new ID, and one on its own has none', () {
    final list = _list('A+B C D').add('D', to: 'C').add('B', to: 'C');
    expect(list.placed(() => 'new'), [
      (item: 'A', supersetId: null),
      (item: 'C', supersetId: 'new'),
      (item: 'D', supersetId: 'new'),
      (item: 'B', supersetId: 'new'),
    ]);
    expect(_list('A B+C D').add('D', to: 'B').placed(() => 'new'), [
      (item: 'A', supersetId: null),
      (item: 'B', supersetId: 'id1'),
      (item: 'C', supersetId: 'id1'),
      (item: 'D', supersetId: 'id1'),
    ]);
  });

  test('one ID on two supersets never makes them one', () {
    const ids = {'A': 'x', 'B': 'x', 'D': 'x', 'E': 'x', 'F': 'x'};
    SupersetList<String> read(String items) =>
        SupersetList(items.split(''), supersetId: (i) => ids[i]);
    expect(_text(read('ABCDE')), 'A+B C D+E');
    expect(_reread(read('ABCDE').moveEntry(1, 2)), 'A+B D+E C');
    // A lone exercise that holds the ID does not join either.
    expect(_reread(read('ABCF').moveEntry(1, 2)), 'A+B F C');
  });
}
