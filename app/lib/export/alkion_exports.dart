import 'dart:typed_data';

import '../data/catalog_execution_repository.dart' show catalogSetResolver;
import '../data/models.dart'
    show LoggedSet, hasQualifiedCalendarDay, setSupersets;
import '../domain/catalog_execution.dart' show CatalogMetricEvidence;
import '../domain/evidence.dart';
import '../domain/supersets.dart';
import '../store/local_store.dart';
import 'exact_json.dart';

/// Versioned Alkion export format: the display-only history export.
const historyExportFormat = 'alkion-history-export';
const exportFormatVersion = 2;

/// Display sharing: no IDs, no recovery evidence, exact load text or an
/// explicit unavailable state. Not importable as identity-preserving input.
///
/// [notes] collects the workout notes of the document's sessions, in their
/// order, for the spreadsheet; the document itself holds none.
Future<Map<String, Object?>?> buildHistoryExport(
  LocalRead tx, {
  required String from,
  required String to,
  required String exportedAt,
  List<String?>? notes,
}) async {
  CalendarDay(from);
  CalendarDay(to);
  OperationInstant(exportedAt);
  final sessions = await tx.getAll(
    'SELECT * FROM sessions WHERE profile_id=? AND deleted=0 ORDER BY date,created_at,id',
    [tx.profileId],
  );
  var undated = 0;
  final inRange = <Map<String, dynamic>>[];
  for (final s in sessions) {
    final date = s['date'];
    if (!hasQualifiedCalendarDay(date is String ? date : null)) {
      undated++;
    } else if ((date as String).compareTo(from) >= 0 &&
        date.compareTo(to) <= 0) {
      inRange.add(s);
    }
  }
  if (inRange.isEmpty) return null;
  final exercises = {
    for (final r in await tx.getAll(
      'SELECT id,name,muscle_group FROM exercises WHERE profile_id=?',
      [tx.profileId],
    ))
      r['id'] as String: r,
  };
  var unknownLoads = 0, uncertainOrders = 0;
  Map<String, Object?> state(Object? v, bool valid) => {
    'value': valid ? v : null,
    'state': v == null
        ? 'unavailable'
        : valid
        ? 'valid'
        : 'invalid',
  };
  Map<String, Object?> measurements(Map<String, CatalogMetricEvidence> part) =>
      {for (final metric in part.entries) metric.key: metric.value.toJson()};
  final out = <Map<String, Object?>>[];
  final contextOrdinals = <String, int>{};
  for (final s in inRange) {
    final sets = await tx.getAll(
      'SELECT * FROM sets WHERE profile_id=? AND deleted=0 AND session_id=? ORDER BY id',
      [tx.profileId, s['id']],
    );
    // One resolver per session, so decoded sets are not held for the range.
    final catalog = catalogSetResolver(tx);
    await catalog.resolve(sets.map((row) => row['catalog_set_bytes']));
    final qualified = sets.every((r) => r['set_number'] is int);
    // Equal ordinals are tied: the order is a deterministic id tie-break, not
    // recovered fact, so the session is flagged order_uncertain.
    final tied =
        qualified &&
        sets.map((r) => r['set_number']).toSet().length != sets.length;
    final ordered = qualified && !tied;
    if (!ordered) uncertainOrders++;
    final groups = <String, List<Map<String, dynamic>>>{};
    // Total, deterministic order: set_number when every ordinal is an
    // integer, then id; rows are read ORDER BY id otherwise.
    final sorted = [...sets]
      ..sort((a, b) {
        if (qualified) {
          final byNumber = (a['set_number'] as int).compareTo(
            b['set_number'] as int,
          );
          if (byNumber != 0) return byNumber;
        }
        return (a['id'] as String).compareTo(b['id'] as String);
      });
    final hasTyped = sorted.any(
      (row) => row['catalog_set_bytes'] != null || row['block_id'] != null,
    );
    // The reading History shows, so both number the same supersets.
    final supersets = sorted.every((row) => row['superset_id'] == null)
        ? const <String, Superset<String>>{}
        : setSupersets([
            for (final row in sorted) LoggedSet.fromRow(row, catalog: catalog),
          ]).byBlock;
    String? previousKey;
    var segment = -1;
    for (final r in sorted) {
      final evidence = r['catalog_set_bytes'] == null
          ? null
          : catalog.decode(r['catalog_set_bytes']!);
      final baseKey = evidence == null
          ? '${r['block_id'] ?? r['exercise_id']}:${r['exercise_id']}'
          : '${r['block_id']}:${evidence.selection.compatibilityKey}';
      if (baseKey != previousKey) {
        segment++;
        previousKey = baseKey;
      }
      final key = hasTyped
          ? 'segment:$segment:$baseKey'
          : r['exercise_id'] as String;
      (groups[key] ??= []).add(r);
    }
    final note = s['notes'];
    notes?.add(note is String ? note : null);
    out.add({
      'date': s['date'],
      'label': s['split_label'],
      'duration_min': state(s['duration_min'], s['duration_min'] is int),
      'order_uncertain': !ordered,
      'exercises': [
        for (final e in groups.entries)
          {
            'name': exercises[e.value.first['exercise_id']]?['name'],
            'muscle_group':
                exercises[e.value.first['exercise_id']]?['muscle_group'],
            if (e.value.first['catalog_set_bytes'] != null)
              'execution': () {
                final selection = catalog
                    .decode(e.value.first['catalog_set_bytes']!)
                    .selection;
                return {
                  'label': selection.displayLabel,
                  'setup': selection.contextLabel,
                  'setup_ordinal': contextOrdinals.putIfAbsent(
                    selection.contextId,
                    () => contextOrdinals.length + 1,
                  ),
                  'measurement_profile': selection.profile.toJson(),
                  'resistance_source': selection.resistanceSource,
                  'load_convention': selection.loadConvention,
                };
              }(),
            'superset':
                ?supersets[e.value.first['block_id'] ??
                        e.value.first['exercise_id']]
                    ?.number,
            'sets': [
              for (final r in e.value)
                () {
                  final w = DecimalEvidence.fromRow(r, 'weight_kg');
                  final evidence = r['catalog_set_bytes'] == null
                      ? null
                      : catalog.decode(r['catalog_set_bytes']!);
                  final validLoad = w.state == ValueState.valid;
                  if (evidence == null && !validLoad) unknownLoads++;
                  return <String, Object?>{
                    if (evidence != null) ...{
                      'measurements': measurements(evidence.metrics),
                      if (evidence.drops.isNotEmpty)
                        'drops': [
                          for (final drop in evidence.drops) measurements(drop),
                        ],
                    },
                    if (evidence == null) ...{
                      'weight_kg': {
                        'value': validLoad ? w.raw : null,
                        'state': w.state.name,
                      },
                      'reps': state(r['reps'], r['reps'] is int),
                    },
                    'rir': state(r['rir'], r['rir'] is int),
                    'warmup': state(
                      r['is_warmup'] is int
                          ? r['is_warmup'] != 0
                          : r['is_warmup'],
                      r['is_warmup'] is int,
                    ),
                    'captured_top_set': state(
                      r['is_top_set'] is int
                          ? r['is_top_set'] != 0
                          : r['is_top_set'],
                      r['is_top_set'] is int,
                    ),
                    'captured_pr': state(
                      r['is_pr'] is int ? r['is_pr'] != 0 : r['is_pr'],
                      r['is_pr'] is int,
                    ),
                  };
                }(),
            ],
          },
      ],
    });
  }
  return {
    'format': historyExportFormat,
    'version': exportFormatVersion,
    'kind': 'history-share',
    'importable': false,
    'exported_at': exportedAt,
    'unit': 'kg',
    'date_range': {'from': from, 'to': to},
    'sessions': out,
    'coverage': {
      'sessions_without_qualified_date_excluded': undated,
      'sets_with_unavailable_load': unknownLoads,
      'sessions_with_uncertain_order': uncertainOrders,
      'excluded':
          'identifiers, source evidence, drafts, outbox, attempts, reviews and recovery state',
      'load_fallback': 'none; unavailable loads are never shown as zero',
    },
  };
}

/// Encodes an export document exactly.
Uint8List exportBytes(Map<String, Object?> document) =>
    encodeExactJson(document);
