import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

const animusWorkoutTranslation = 'alkion-native-workout-send/1';
const animusWorkoutCapability = 'workout_finish_definition_bases_v1';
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
/// typed contract. Native (v1) definition and workout commands and v2
/// definition and workout commands are encoded; other command families are
/// deliberately not encoded.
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
Map<String, dynamic> uploadValue(Object? value) => {
  'state': value == null
      ? 'null'
      : value == ''
      ? 'empty'
      : 'valid',
  'raw': value,
  'value': value,
};
Map<String, dynamic> uploadRef(String kind, String id) => {
  'kind': kind,
  'id': id,
};
Map<String, dynamic> _map(Object? v) => v is Map ? uploadMap(v) : {};
Map<String, dynamic> _value(Object? v) {
  final m = _map(v);
  return {'state': m['state'] ?? '', 'raw': m['raw'], 'value': m['value']};
}

// Typed time.Time values use RFC3339Nano; the raw Value evidence remains
// unchanged. In particular Dart's .000 must not change the server receipt hash.
// A v2 instant keeps at most the nine fractional digits the server reads.
String _instant(String text, {int? digits}) {
  final match = RegExp(
    r'^(.*T\d{2}:\d{2}:\d{2})(?:\.(\d+))?(Z|[+-]\d{2}:\d{2})$',
  ).firstMatch(text);
  if (match == null) throw const FormatException('Unsupported instant');
  var fraction = match[2] ?? '';
  if (digits != null && fraction.length > digits) {
    fraction = fraction.substring(0, digits);
  }
  fraction = fraction.replaceFirst(RegExp(r'0+$'), '');
  final offset = match[3] == '+00:00' || match[3] == '-00:00' ? 'Z' : match[3]!;
  return '${match[1]}${fraction.isEmpty ? '' : '.$fraction'}$offset';
}

Map<String, dynamic> _instantValue(Object? v) {
  final out = _value(v);
  if (out['value'] is String) out['value'] = _instant(out['value'] as String);
  return out;
}

Map<String, dynamic> _ref(Object? v) {
  final m = _map(v);
  return {'kind': m['kind'] ?? '', 'id': m['id'] ?? ''};
}

Map<String, dynamic> _base(Object? v) {
  final m = _map(v);
  return {'target': _ref(m['target']), 'revision': m['revision'] ?? 0};
}

Object? _sortedMap(Object? value) {
  if (value is Map) {
    final keys = value.keys.cast<String>().toList()..sort();
    return {for (final k in keys) k: _sortedMap(value[k])};
  }
  if (value is List) return value.map(_sortedMap).toList();
  return value;
}

Map<String, dynamic> _meta(Map<String, dynamic> m) => {
  'ref': _ref(m['ref']),
  'revision': m['revision'] ?? 0,
  'deleted_at': m['deleted_at'] is String
      ? _instant(m['deleted_at'] as String)
      : m['deleted_at'],
  'evidence': m['evidence'],
  'field_attribution': _sortedMap(m['field_attribution']),
  'source_origin': m['source_origin'] ?? '',
  'raw_fields': _sortedMap(m['raw_fields']),
  'original_fields': _sortedMap(m['original_fields']),
  'unknown_fields': _sortedMap(m['unknown_fields']),
  'dependencies': m['dependencies'],
  if (m['order'] != null) 'order': m['order'],
};
const _definitionFields = [
  'id',
  'name',
  'slug',
  'muscle_group',
  'is_template',
  'created_by',
  'created_at',
  'equip',
  'compound',
  'base_weight_kg',
  'plate_step_kg',
  'default_rep_low',
  'default_rep_high',
  'default_warmup_sets',
  'default_working_sets',
  'default_rir_low',
  'default_rir_high',
  'default_rest_seconds',
];
Map<String, dynamic> _definition(Object? v) {
  final m = _map(v);
  return {..._meta(m), for (final f in _definitionFields) f: _value(m[f])};
}

Map<String, dynamic> _layers(Object? v) {
  final m = _map(v);
  return {
    'source': _value(m['source']),
    'correction': m['correction'],
    'successor': m['successor'],
  };
}

Map<String, dynamic> _targets(Object? v) {
  final m = _map(v);
  return {
    'plan_base': _base(m['plan_base']),
    'slots': m['slots'],
    'ambiguities': m['ambiguities'],
  };
}

Map<String, dynamic> _set(Object? v) {
  final m = _map(v);
  return {
    ..._meta(m),
    for (final f in [
      'id',
      'session_id',
      'exercise_id',
      'user_id',
      'set_number',
      'weight_kg',
      'reps',
      'rir',
      'is_warmup',
      'is_top_set',
      'is_pr',
      'created_at',
      'updated_at',
    ])
      f: ['created_at', 'updated_at'].contains(f)
          ? _instantValue(m[f])
          : _value(m[f]),
    'flag_derivations': m['flag_derivations'],
  };
}

Map<String, dynamic> _block(Object? v) {
  final m = _map(v);
  return {
    'id': m['id'] ?? '',
    if ((m['slot_id'] ?? '') != '') 'slot_id': m['slot_id'],
    'exercise': _ref(m['exercise']),
    'set_ids': m['set_ids'],
  };
}

Map<String, dynamic> _workout(Object? v) {
  final m = _map(v);
  return {
    ..._meta(m),
    for (final f in [
      'id',
      'user_id',
      'date',
      'split_label',
      'notes',
      'day_template_id',
      'created_at',
      'finished_at',
      'duration_min',
    ])
      f: ['created_at', 'finished_at'].contains(f)
          ? _instantValue(m[f])
          : _value(m[f]),
    'sets': (m['sets'] as List?)?.map(_set).toList(),
    'note_layers': _layers(m['note_layers']),
    'blocks': (m['blocks'] as List?)?.map(_block).toList(),
    'target_snapshot': _targets(m['target_snapshot']),
    'reference_bases': (m['reference_bases'] as List?)?.map(_base).toList(),
  };
}

Map<String, dynamic> _draftSet(Object? v) {
  final m = _map(v);
  return {
    'set': _set(m['set']),
    'done': m['done'] ?? false,
    'logged': m['logged'] ?? false,
  };
}

Map<String, dynamic> _draft(Object? v) {
  final m = _map(v);
  return {
    'notes': _value(m['notes']),
    'note_layers': _layers(m['note_layers']),
    'session_id': m['session_id'] ?? '',
    'active_session_id': m['active_session_id'] ?? '',
    'original_day': m['original_day'] ?? '',
    'day': _ref(m['day']),
    'started_at': _instant(
      m['started_at'] as String? ?? '0001-01-01T00:00:00Z',
    ),
    'elapsed_seconds': m['elapsed_seconds'] ?? 0,
    'last_finished_at': _instant(
      m['last_finished_at'] as String? ?? '0001-01-01T00:00:00Z',
    ),
    'targets': _targets(m['targets']),
    'blocks': (m['blocks'] as List?)?.map((v) {
      final b = _map(v);
      return {
        'id': b['id'] ?? '',
        'slot_id': b['slot_id'] ?? '',
        'exercise': _ref(b['exercise']),
        'definition': _definition(b['definition']),
        'rest_seconds': b['rest_seconds'] ?? 0,
        'sets': (b['sets'] as List?)?.map(_draftSet).toList(),
      };
    }).toList(),
    'recovery_sets': (m['recovery_sets'] as List?)?.map(_draftSet).toList(),
  };
}

Map<String, dynamic> _command(Map<String, dynamic> m) {
  if ((m['definition'] == null) == (m['workout'] == null)) {
    throw const FormatException('Unsupported command');
  }
  if (m['semantic_version'] == animusDefinitionV2 ||
      m['semantic_version'] == animusWorkoutV2) {
    return _commandV2(m);
  }
  return {
    'operation_id': m['operation_id'] ?? '',
    'target': _ref(m['target']),
    'base_revision': m['base_revision'] ?? 0,
    'semantic_version': m['semantic_version'] ?? '',
    'dependencies': m['dependencies'],
    'related_bases': (m['related_bases'] as List?)?.map(_base).toList(),
    if (m['definition'] != null)
      'definition': () {
        final d = _map(m['definition']);
        return {
          if (d['remove_from_plans'] == true) 'remove_from_plans': true,
          'action': d['action'] ?? '',
          'definition': _definition(d['definition']),
        };
      }(),
    if (m['workout'] != null)
      'workout': () {
        final w = _map(m['workout']);
        return {
          if (w['finished_at'] != null)
            'finished_at': _instant(w['finished_at'] as String),
          'action': w['action'] ?? '',
          'workout': _workout(w['workout']),
          if (w['draft'] != null) 'draft': _draft(w['draft']),
          if ((w['definition_bases'] as List?)?.isNotEmpty ?? false)
            'definition_bases': (w['definition_bases'] as List)
                .map(_base)
                .toList(),
          'set': _set(w['set']),
          if ((w['set_id'] ?? '') != '') 'set_id': w['set_id'],
          'block': _block(w['block']),
          if ((w['block_id'] ?? '') != '') 'block_id': w['block_id'],
          if ((w['member_ids'] as List?)?.isNotEmpty ?? false)
            'member_ids': w['member_ids'],
        };
      }(),
  };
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
      'finished_at': _instant(w['finished_at'] as String, digits: 9),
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
          : _instant(draft['started_at'] as String, digits: 9),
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

/// Native metadata is a patch: omission is distinct from explicit null. The
/// public workout contract accepts string/empty values, but not null clears.
Map<String, dynamic> nativeWorkoutMetadata(Map<String, dynamic> session) => {
  for (final field in ['split_label', 'notes'])
    if (session.containsKey(field))
      field: uploadValue(_nativeWorkoutText(session[field])),
};
Object _nativeWorkoutText(Object? value) {
  if (value is! String) throw const FormatException('Unsupported workout text');
  return value;
}

/// Only factual supported fields are translated; local metadata and ancestry
/// remain local. A missing or invalid value is never changed into a zero.
Map<String, dynamic> nativeDefinitionPatch(
  Map<String, dynamic> fields, {
  required bool create,
}) {
  final out = <String, dynamic>{};
  for (final key in fields.keys) {
    if (!_definitionFields.contains(key) ||
        [
          'id',
          'slug',
          'is_template',
          'created_by',
          'created_at',
        ].contains(key)) {
      continue;
    }
    var v = fields[key];
    if (['base_weight_kg', 'plate_step_kg'].contains(key)) {
      if (v != null &&
          (v is! String ||
              !RegExp(r'^-?(?:0|[1-9]\d*)(?:\.\d+)?$').hasMatch(v))) {
        throw const FormatException('Unsupported decimal evidence');
      }
    } else if (key == 'compound') {
      if (v != null && v != 0 && v != 1 && v is! bool) {
        throw const FormatException('Unsupported boolean');
      }
      if (v is int) v = v == 1;
    } else if (key.startsWith('default_')) {
      if (v != null && (v is! int || v < 0)) {
        throw const FormatException('Unsupported integer');
      }
    } else if (v != null && v is! String) {
      throw const FormatException('Unsupported text');
    }
    out[key] = uploadValue(v);
  }
  if (create &&
      (fields['name'] is! String ||
          (fields['name'] as String).trim().isEmpty)) {
    throw const FormatException('Missing native definition name');
  }
  if (out.isEmpty) throw const FormatException('Empty definition patch');
  return out;
}
