import 'dart:convert';
import 'dart:typed_data';

/// The spreadsheet form of the history export: one line per set, and one per
/// drop under its set. Column names are fixed English; an unknown value is an
/// empty cell, never zero.
const historyCsvColumns = [
  'date',
  'workout',
  'exercise',
  'setup',
  'superset',
  'set',
  'type',
  'load',
  'load_unit',
  'resistance',
  'reps',
  'duration',
  'duration_unit',
  'distance',
  'distance_unit',
  'rir',
  'workout_minutes',
  'workout_notes',
];

/// Writes [document], as `buildHistoryExport` returns it, as RFC 4180 CSV in
/// UTF-8 with a byte order mark. [notes] holds the workout notes of each of
/// the document's sessions, in the same order. Null when no workout has a set.
Uint8List? historyCsvBytes(Map<String, Object?> document, List<String?> notes) {
  final out = StringBuffer('\uFEFF');
  void line(Iterable<String> cells) =>
      out.write('${cells.map(_quoted).join(',')}\r\n');
  line(historyCsvColumns);
  final header = out.length;
  final sessions = (document['sessions'] as List).cast<Map>();
  assert(sessions.length == notes.length);
  for (var i = 0; i < sessions.length; i++) {
    final session = sessions[i];
    // Sets count per exercise name over the workout, also where its sets
    // stand apart in the document.
    final counts = <String, int>{};
    for (final exercise in (session['exercises'] as List).cast<Map>()) {
      final execution = exercise['execution'] as Map?;
      // The name History shows.
      final name = '${execution?['label'] ?? exercise['name'] ?? ''}';
      for (final set in (exercise['sets'] as List).cast<Map>()) {
        final number = counts[name] = (counts[name] ?? 0) + 1;
        final warmup = _valid(set['warmup']);
        void row(Map? measurements, {required bool drop}) {
          // A set without catalog data holds `weight_kg` and `reps` instead.
          final load = measurements == null
              ? _valid(set['weight_kg'])
              : _recorded(measurements['reported_load']);
          final reps = measurements == null
              ? _valid(set['reps'])
              : _recorded(measurements['repetitions']);
          final duration = _recorded(measurements?['duration']);
          final distance = _recorded(measurements?['distance']);
          String unit(String metric, Object? value) =>
              value == null ? '' : '${(measurements?[metric] as Map)['unit']}';
          // Tells help from added weight: `assistance`, `external`, `band`.
          final resistance = execution?['resistance_source'];
          line([
            _text(session['date']),
            _text(session['label']),
            _text(name),
            _text(execution?['setup']),
            '${exercise['superset'] ?? ''}',
            '$number',
            drop
                ? 'drop'
                : switch (warmup) {
                    true => 'warmup',
                    false => 'working',
                    _ => '',
                  },
            '${load ?? ''}',
            measurements == null
                ? (load == null ? '' : 'kg')
                : unit('reported_load', load),
            resistance == 'unknown' ? '' : '${resistance ?? ''}',
            '${reps ?? ''}',
            '${duration ?? ''}',
            unit('duration', duration),
            '${distance ?? ''}',
            unit('distance', distance),
            // Effort belongs to the set, not to its drops.
            drop ? '' : '${_valid(set['rir']) ?? ''}',
            '${_valid(session['duration_min']) ?? ''}',
            _text(notes[i]),
          ]);
        }

        row(set['measurements'] as Map?, drop: false);
        for (final drop in (set['drops'] as List? ?? const []).cast<Map>()) {
          row(drop, drop: true);
        }
      }
    }
  }
  return out.length == header ? null : utf8.encode(out.toString());
}

/// The value of a `{value, state}` entry, or null unless it is valid.
Object? _valid(Object? entry) =>
    entry is Map && entry['state'] == 'valid' ? entry['value'] : null;

/// The recorded text of a `{state, raw, unit}` metric, or null unless valid.
Object? _recorded(Object? metric) =>
    metric is Map && metric['state'] == 'valid' ? metric['raw'] : null;

/// A text cell that a spreadsheet would read as a formula gets a leading
/// apostrophe. Number cells do not pass through here.
String _text(Object? value) {
  final text = '${value ?? ''}';
  return text.startsWith(RegExp('[=+\\-@\t\r]')) ? "'$text" : text;
}

String _quoted(String cell) => cell.contains(RegExp('[,"\r\n]'))
    ? '"${cell.replaceAll('"', '""')}"'
    : cell;
