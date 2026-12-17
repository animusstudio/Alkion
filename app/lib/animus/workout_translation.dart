import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// The retired native send's translation name. Selections, attempts and
/// bindings an older build froze still carry it: it is read only to
/// recognise that retained evidence, which is never sent again.
const animusWorkoutTranslation = 'alkion-native-workout-send/1';
const animusWireLimit = 1024 * 1024;

/// The canonical budget of a definition command. A workout command may use
/// the whole [animusWireLimit] as its canonical budget.
const animusDefinitionCanonicalLimit = 64 * 1024;

/// The per-kind semantic versions of the catalog workout send. They select
/// the v2 payload of the `definition` and `workout` members.
const animusDefinitionV2 = 'training-definition-v2';
const animusWorkoutV2 = 'training-workout-v2';

/// The public typed command encoding (including zero fields) is distinct from
/// the HTTP representation. Field order and HTML escaping match the captured
/// typed contract. Only v2 definition and workout commands are encoded;
/// other command families and versions are deliberately not encoded.
final class AnimusCommandBytes {
  AnimusCommandBytes(Map<String, dynamic> command)
    : wire = Uint8List.fromList(utf8.encode(jsonEncode(command))),
      canonical = Uint8List.fromList(utf8.encode(_goJson(_command(command))));
  final Uint8List wire, canonical;
  String get wireHash => sha256.convert(wire).toString();
  String get canonicalHash => sha256.convert(canonical).toString();
  bool get withinBudget =>
      wire.length <= animusWireLimit &&
      canonical.length <=
          (jsonDecode(utf8.decode(wire))['definition'] != null
              ? animusDefinitionCanonicalLimit
              : animusWireLimit);
}

String _goJson(Object? value) => jsonEncode(value)
    .replaceAll('<', r'\u003c')
    .replaceAll('>', r'\u003e')
    .replaceAll('&', r'\u0026')
    .replaceAll('\u2028', r'\u2028')
    .replaceAll('\u2029', r'\u2029');
Map<String, dynamic> uploadMap(Object? v) =>
    Map<String, dynamic>.from(v as Map);
Map<String, dynamic> _map(Object? v) => v is Map ? uploadMap(v) : {};

// Typed time.Time values use RFC3339Nano; the raw Value evidence remains
// unchanged. In particular Dart's .000 must not change the server receipt hash.
// A v2 instant keeps at most the nine fractional digits the server reads.
String _instant(String text) {
  final match = RegExp(
    r'^(.*T\d{2}:\d{2}:\d{2})(?:\.(\d+))?(Z|[+-]\d{2}:\d{2})$',
  ).firstMatch(text);
  if (match == null) throw const FormatException('Unsupported instant');
  var fraction = match[2] ?? '';
  if (fraction.length > 9) fraction = fraction.substring(0, 9);
  fraction = fraction.replaceFirst(RegExp(r'0+$'), '');
  final offset = match[3] == '+00:00' || match[3] == '-00:00' ? 'Z' : match[3]!;
  return '${match[1]}${fraction.isEmpty ? '' : '.$fraction'}$offset';
}

Map<String, dynamic> _ref(Object? v) {
  final m = _map(v);
  return {'kind': m['kind'] ?? '', 'id': m['id'] ?? ''};
}

Map<String, dynamic> _base(Object? v) {
  final m = _map(v);
  return {'target': _ref(m['target']), 'revision': m['revision'] ?? 0};
}

Map<String, dynamic> _command(Map<String, dynamic> m) {
  if ((m['definition'] == null) == (m['workout'] == null) ||
      m['semantic_version'] != animusDefinitionV2 &&
          m['semantic_version'] != animusWorkoutV2) {
    throw const FormatException('Unsupported command');
  }
  return _commandV2(m);
}

// A v2 command is hashed as the server re-marshals its typed v2 payload: the
// envelope as in v1, then only the members a v2 payload defines, in their
// declared order. Selections, measurements and workout text are maps there,
// so their keys are sorted; the measurement profile keeps its field order.
Map<String, dynamic> _commandV2(Map<String, dynamic> m) {
  final definition = m['semantic_version'] == animusDefinitionV2;
  final payload = _map(m[definition ? 'definition' : 'workout']);
  if (payload.isEmpty) throw const FormatException('Unsupported command');
  return {
    'operation_id': m['operation_id'] ?? '',
    'target': _ref(m['target']),
    'base_revision': m['base_revision'] ?? 0,
    'semantic_version': m['semantic_version'],
    'dependencies': m['dependencies'],
    'related_bases': (m['related_bases'] as List?)?.map(_base).toList(),
    if (definition)
      'definition': {
        'action': payload['action'] ?? '',
        'definition': _definitionV2(payload['definition']),
      }
    else
      'workout': _workoutV2(payload),
  };
}

Map<String, dynamic> _profileV2(Object? v) {
  final m = _map(v);
  return {
    'format': m['format'] ?? '',
    'version': m['version'] ?? 0,
    'key': m['key'] ?? '',
    'requiredMetrics': m['requiredMetrics'] ?? const [],
    'optionalMetrics': m['optionalMetrics'] ?? const [],
    'progressionPolicy': m['progressionPolicy'] ?? '',
  };
}

// A definition without any catalog field is a custom one.
Map<String, dynamic> _definitionV2(Object? v) {
  final m = _map(v);
  if (!['exerciseId', 'catalogNamespace', 'variantId'].any(m.containsKey)) {
    return {
      'displayLabel': m['displayLabel'] ?? '',
      'personalGroups': m['personalGroups'] ?? const [],
      'profile': _profileV2(m['profile']),
    };
  }
  return {
    'exerciseId': m['exerciseId'] ?? '',
    'catalogNamespace': m['catalogNamespace'] ?? '',
    'variantId': m['variantId'] ?? '',
    'profile': _profileV2(m['profile']),
  };
}

Map<String, dynamic> _selectionV2(Object? v) {
  final m = _map(v);
  final keys = m.keys.toList()..sort();
  return {for (final k in keys) k: k == 'profile' ? _profileV2(m[k]) : m[k]};
}

Map<String, dynamic> _setV2(Object? v) {
  final m = _map(v), metrics = _map(m['measurements']);
  final keys = metrics.keys.toList()..sort();
  return {
    'id': m['id'] ?? '',
    'selection_id': m['selection_id'] ?? '',
    'set_number': m['set_number'] ?? 0,
    'is_warmup': m['is_warmup'] ?? false,
    'rir': m['rir'],
    'measurements': {
      for (final k in keys)
        k: {
          'state': _map(metrics[k])['state'] ?? '',
          'raw': _map(metrics[k])['raw'],
          'unit': _map(metrics[k])['unit'] ?? '',
        },
    },
  };
}

// Workout text keeps only its present members; its raw is the value's own
// JSON, which for valid and empty text is the value.
Map<String, dynamic> _workoutV2(Map<String, dynamic> w) {
  final metadata = _map(w['workout']), draft = _map(w['draft']);
  return {
    'action': w['action'] ?? '',
    if (w['finished_at'] != null)
      'finished_at': _instant(w['finished_at'] as String),
    'workout': {
      for (final f in ['notes', 'split_label'])
        if (metadata[f] != null)
          f: {
            'state': _map(metadata[f])['state'] ?? '',
            'raw': _map(metadata[f])['value'],
            'value': _map(metadata[f])['value'],
          },
    },
    'definition_bases': (w['definition_bases'] as List? ?? const [])
        .map(_base)
        .toList(),
    'draft': {
      'started_at': draft['started_at'] == null
          ? null
          : _instant(draft['started_at'] as String),
      'elapsed_seconds': draft['elapsed_seconds'] ?? 0,
      'selections': [
        for (final e in draft['selections'] as List? ?? const [])
          {
            'id': _map(e)['id'] ?? '',
            'selection': _selectionV2(_map(e)['selection']),
          },
      ],
      'blocks': [
        for (final b in draft['blocks'] as List? ?? const [])
          {
            'id': _map(b)['id'] ?? '',
            'exercise': _ref(_map(b)['exercise']),
            'sets': (_map(b)['sets'] as List? ?? const []).map(_setV2).toList(),
          },
      ],
    },
  };
}
