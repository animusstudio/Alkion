import 'dart:convert';

import 'package:alkion/data/session_writer.dart';
import 'package:flutter_test/flutter_test.dart';

// The selection digests a finish's recovery snapshot names are found in any
// map, not only a decoded `Map<String, dynamic>` (storage footprint T2 review,
// carried to T5): a skipped reference would leave its selection out of the
// finish and of the stored snapshot.

final _block = 'b' * 64;
final _set = 'a' * 64;

/// A recovery snapshot in the `SessionDraft.toRecoveryJson` form: the
/// block's selection as [_block], one working set whose version 2 evidence
/// names [_set], and one warm-up set with no evidence.
Map<String, Object?> _snapshot() => {
  'sessionId': 'synthetic-session',
  'draft': {
    'format': 'alkion-session-draft',
    'version': 2,
    'blocks': [
      {
        'catalogSelection': _block,
        'warmupSets': [
          {'id': 'synthetic-warmup'},
        ],
        'workingSets': [
          {
            'id': 'synthetic-set',
            'catalog': {
              'format': 'alkion-catalog-set',
              'version': 2,
              'selectionDigest': _set,
              'metrics': <String, Object?>{},
            },
          },
        ],
      },
    ],
  },
};

/// [value] with every map rebuilt as `Map<Object?, Object?>` and every list as
/// `List<Object?>`: the same content, none of it a `Map<String, dynamic>`.
Object? _loose(Object? value) => switch (value) {
  final Map map => <Object?, Object?>{
    for (final MapEntry(:key, :value) in map.entries) key: _loose(value),
  },
  final List list => <Object?>[for (final item in list) _loose(item)],
  _ => value,
};

void main() {
  test('a decoded snapshot names its block and set selections', () {
    final decoded = jsonDecode(jsonEncode(_snapshot()));
    expect(finishRecoveryReferences(decoded), {_block, _set});
  });

  test('set evidence held in a Map<Object?, Object?> is still read, and the '
      'stored snapshot then carries its selection', () {
    final loose = _loose(_snapshot());
    final working =
        ((((loose as Map)['draft'] as Map)['blocks'] as List).single
                as Map)['workingSets']
            as List;
    expect(
      (working.single as Map)['catalog'],
      isNot(isA<Map<String, dynamic>>()),
    );
    expect(finishRecoveryReferences(loose), {_block, _set});

    final selections = {_block: 'block selection', _set: 'set selection'};
    final stored = finishedRecoveryPayload(loose, selections) as Map;
    expect((stored['draft'] as Map)['selections'], selections);
  });

  test('evidence with a non-string key names nothing, and never throws', () {
    final snapshot = _loose(_snapshot()) as Map;
    final set =
        ((((snapshot['draft'] as Map)['blocks'] as List).single
                        as Map)['workingSets']
                    as List)
                .single
            as Map;
    (set['catalog'] as Map)[7] = 'not a key';
    expect(finishRecoveryReferences(snapshot), {_block});
  });

  test('anything that is not a snapshot names nothing', () {
    for (final value in <Object?>[
      null,
      'snapshot',
      const <Object?>[],
      const {'draft': 'none'},
      const {
        'draft': {'blocks': 'none'},
      },
      {
        'draft': {
          'blocks': [
            7,
            {
              'workingSets': [
                7,
                {'catalog': 'not a map'},
                {
                  'catalog': {'format': 'alkion-catalog-set', 'version': 1},
                },
              ],
            },
          ],
        },
      },
    ]) {
      expect(finishRecoveryReferences(value), isEmpty, reason: '$value');
    }
  });
}
