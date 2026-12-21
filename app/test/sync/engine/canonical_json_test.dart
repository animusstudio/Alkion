import 'dart:convert';

import 'package:alkion/sync/engine/body_format.dart';
import 'package:alkion/sync/engine/canonical_json.dart';
import 'package:flutter_test/flutter_test.dart';

// Sync engine plan C2: the canonical form of a change (sync protocol 8.2,
// RFC 8785) and derived wire IDs (protocol 6.7).

void main() {
  test('members are sorted, nothing is added, and only what JSON requires '
      'is escaped', () {
    expect(
      canonicalJson({
        'b': [1, true, null, -0, 9007199254740991],
        'a': {'z': '', 'y': 'é "q" \\ \n \u0001 / \u007f €'},
      }),
      r'{"a":{"y":"é \"q\" \\ \n \u0001 / '
      '\u007f'
      r' €","z":""},"b":[1,true,null,0,9007199254740991]}',
    );
    expect(canonicalJson(<String, Object?>{}), '{}');
    expect(utf8.decode(canonicalJsonBytes({'k': 'é'})), '{"k":"é"}');
    expect(canonicalJsonBytes({'k': 'é'}), hasLength(10));
  });

  test('member names sort by UTF-16 code units, as RFC 8785 says', () {
    final value = {
      '\u20ac': 'Euro Sign',
      '\r': 'Carriage Return',
      '\ufb33': 'Hebrew Letter Dalet With Dagesh',
      '1': 'One',
      '\u{1f600}': 'Emoji: Grinning Face',
      '\u0080': 'Control',
      '\u00f6': 'Latin Small Letter O With Diaeresis',
    };
    expect((jsonDecode(canonicalJson(value)) as Map).keys.toList(), [
      '\r',
      '1',
      '\u0080',
      '\u00f6',
      '\u20ac',
      '\u{1f600}',
      '\ufb33',
    ]);
  });

  test('what a change may not hold is refused: a floating-point number, a '
      'whole number a double cannot hold, an unpaired surrogate', () {
    for (final value in <Object?>[
      {'n': 1.5},
      {'n': 9007199254740992},
      {'n': -9007199254740992},
      {'s': 'a\ud800b'},
      {'\udc00': 1},
      {1: 'a'},
      {'d': DateTime.utc(2026)},
    ]) {
      expect(
        () => canonicalJson(value),
        throwsFormatException,
        reason: '$value',
      );
    }
    // A received document is kept as it is read.
    expect(
      canonicalJson({'n': 1.5, 's': 'a\ud800b'}, strict: false),
      isNotEmpty,
    );
    expect(
      () => canonicalJson({'n': double.nan}, strict: false),
      throwsFormatException,
    );
  });

  test('derived wire IDs match the protocol\'s examples', () {
    expect(
      derivedSyncWireId(
        'exercise:alkion-exercises:example-variant-press-barbell',
      ),
      '46f25335-af1a-5d47-abdb-f65fc4c4e821',
    );
    expect(
      derivedSyncWireId('goal:example-muscle'),
      'abd2cecf-f490-5421-94f1-96ea07434ded',
    );
    expect(isSyncWireId('abd2cecf-f490-5421-94f1-96ea07434ded'), isTrue);
    expect(isSyncWireId('mode'), isTrue);
    expect(isSyncWireId(''), isFalse);
    expect(isSyncWireId('a b'), isFalse);
    expect(isSyncWireId('x' * 65), isFalse);
  });
}
