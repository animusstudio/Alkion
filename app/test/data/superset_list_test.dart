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

  // Rows of a flat list: a superset is a heading (#) over its exercises.
  for (final (name, before, row, to, after)
      in <(String, String, String, int, String)>[
        // A # B C D
        ('heading up past one', 'A B+C D', '#', 0, 'B+C A D'),
        ('heading down over its first', 'A B+C D', '#', 2, 'A D B+C'),
        ('heading down over its own', 'A B+C D', '#', 3, 'A D B+C'),
        ('heading down past the next', 'A B+C D', '#', 4, 'A D B+C'),
        ('heading left in place', 'A B+C D', '#', 1, 'A B+C D'),
        ('heading of the last over its own', 'A B+C', '#', 3, 'A B+C'),
        ('heading of the first left in place', 'B+C A', '#', 0, 'B+C A'),
        // A D # B C E F
        ('heading to the top', 'A D B+C E F', '#', 0, 'B+C A D E F'),
        ('heading up past the nearer', 'A D B+C E F', '#', 1, 'A B+C D E F'),
        ('heading past one of two below', 'A D B+C E F', '#', 5, 'A D E B+C F'),
        ('heading to the end', 'A D B+C E F', '#', 6, 'A D E F B+C'),
        // # B C _ D E: the heading of B
        ('superset down among another', 'B+C D+E F', '#', 4, 'D+E B+C F'),
        ('superset down past another', 'B+C D+E F', '#', 5, 'D+E B+C F'),
        ('superset down past two', 'B+C D+E F', '#', 6, 'D+E F B+C'),
        // A # B C D E: members stay inside
        ('member up', 'A B+C+D E', 'C', 2, 'A C+B+D E'),
        ('member past the top', 'A B+C+D E', 'D', 0, 'A D+B+C E'),
        ('member onto the heading', 'A B+C+D E', 'C', 1, 'A C+B+D E'),
        ('member past the bottom', 'A B+C+D E', 'B', 5, 'A C+D+B E'),
        ('first member up stays', 'A B+C+D E', 'B', 0, 'A B+C+D E'),
        ('last member down stays', 'A B+C+D E', 'D', 5, 'A B+C+D E'),
        // An ordinary exercise at every place, down from above ...
        for (final (to, after) in [
          (0, 'A B+C+D E'),
          (1, 'B+C+D A E'),
          (2, 'B+C+D A E'),
          (3, 'B+C+D A E'),
          (4, 'B+C+D A E'),
          (5, 'B+C+D E A'),
        ])
          ('A at $to', 'A B+C+D E', 'A', to, after),
        // ... and up from below.
        for (final (to, after) in [
          (5, 'A B+C+D E'),
          (4, 'A E B+C+D'),
          (3, 'A E B+C+D'),
          (2, 'A E B+C+D'),
          (1, 'A E B+C+D'),
          (0, 'E A B+C+D'),
        ])
          ('E at $to', 'A B+C+D E', 'E', to, after),
      ]) {
    test('$name: $row of $before to row $to', () {
      final list = _list(before);
      final from = list.rows.indexWhere((r) => (r.item ?? '#') == row);
      final moved = list.moveRow(from, to);
      expect(_text(moved), after);
      expect(_reread(moved), after);
    });
  }

  test('the lower of two supersets goes up past the other', () {
    for (final to in [0, 1, 2]) {
      expect(_text(_list('B+C D+E F').moveRow(3, to)), 'D+E B+C F');
    }
  });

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
