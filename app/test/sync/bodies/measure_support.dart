import 'dart:convert';
import 'dart:io';

import 'package:alkion/data/bodyweight_repository.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/data/muscle_target_repository.dart';
import 'package:alkion/domain/evidence.dart';
import 'package:alkion/settings/settings_service.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/store/sync_tables.dart';
import 'package:alkion/sync/bodies/measure_formats.dart';
import 'package:alkion/sync/engine/body_format.dart';
import 'package:alkion/sync/engine/canonical_json.dart';
import 'package:alkion/sync/engine/sync_storage.dart';

import '../engine/engine_support.dart' hide SettingFormat;

// Sync engine plan C5: helpers for the measure formats' tests. Local edits go
// through the app's own repositories and preference writer, so the tests see
// what the screens write.

/// The formats of the three measure collections over a phone's store.
List<SyncBodyFormat<LocalTransaction>> measure(LocalStore store) =>
    measureFormats(store);

/// A protocol example body.
Map<String, Object?> example(String name) =>
    jsonDecode(
          File(
            '../docs/alkion/sync-protocol/examples/$name',
          ).readAsStringSync(),
        )
        as Map<String, Object?>;

// ------------------------------------------------------------- weigh-ins

/// A new weigh-in as the add-weight sheet writes it; returns its local ID.
Future<String> weigh(LocalStore store, String date, String kg) async {
  final repo = BodyweightRepository.local(store);
  final intent = repo.prepareMeasurement(
    dateIso: date,
    kg: DecimalEvidence(ValueState.valid, kg),
  );
  await repo.commitPrepared(intent);
  return intent.action.target.id;
}

Future<BodyweightEntry> _entry(LocalStore store, String id) async =>
    BodyweightEntry.fromRow(
      (await store.getOptional('SELECT * FROM bodyweight_logs WHERE id=?', [
        id,
      ]))!,
    );

Future<void> reweigh(LocalStore store, String id, String kg) async {
  final repo = BodyweightRepository.local(store);
  final entry = await _entry(store, id);
  await repo.commitPrepared(
    repo.prepareMeasurement(
      dateIso: entry.date,
      selected: entry,
      kg: DecimalEvidence(ValueState.valid, kg),
    ),
  );
}

Future<void> unweigh(LocalStore store, String id) async {
  final repo = BodyweightRepository.local(store);
  final entry = await _entry(store, id);
  await repo.commitPrepared(
    repo.prepareMeasurement(
      dateIso: entry.date,
      selected: entry,
      kg: entry.weightEvidence!,
      delete: true,
    ),
  );
}

Future<Map<String, dynamic>> weighRow(LocalStore store, String id) =>
    store.get('SELECT * FROM bodyweight_logs WHERE id=?', [id]);

/// The weigh-in rows of [date], live first, newest write last.
Future<List<Map<String, dynamic>>> weighRows(LocalStore store, String date) =>
    store.getAll(
      'SELECT * FROM bodyweight_logs WHERE date=? ORDER BY deleted,rowid',
      [date],
    );

// ----------------------------------------------------------------- goals

/// A new goal as the goals screen writes it; returns its local ID.
Future<String> goal(LocalStore store, String muscle, int sets) async {
  final repo = MuscleTargetRepository.local(store);
  final intent = repo.prepareTarget(muscle: muscle, sets: sets);
  await repo.commitPrepared(intent);
  return intent.action.target.id;
}

Future<MuscleTarget> _target(LocalStore store, String id) async =>
    MuscleTarget.fromRow(
      (await store.getOptional('SELECT * FROM muscle_targets WHERE id=?', [
        id,
      ]))!,
    );

Future<void> editGoal(LocalStore store, String id, int sets) async {
  final repo = MuscleTargetRepository.local(store);
  final existing = await _target(store, id);
  await repo.commitPrepared(
    repo.prepareTarget(muscle: existing.muscle, sets: sets, existing: existing),
  );
}

Future<void> dropGoal(LocalStore store, String id) => editGoal(store, id, 0);

Future<Map<String, dynamic>> goalRow(LocalStore store, String id) =>
    store.get('SELECT * FROM muscle_targets WHERE id=?', [id]);

/// The goal rows of [muscle], live first.
Future<List<Map<String, dynamic>>> goalRows(LocalStore store, String muscle) =>
    store.getAll(
      'SELECT * FROM muscle_targets WHERE muscle=? ORDER BY deleted,rowid',
      [muscle],
    );

// -------------------------------------------------------------- settings

/// A setting saved as the preferences save it: the whole row through
/// `LocalPreferences`, with the history written beside it.
Future<void> save(LocalStore store, String key, Object? value) async {
  final row = syncedSettingKeys[key] ?? 'settings';
  final preferences = LocalPreferences(store, row);
  final stored = await preferences.load();
  await preferences.save({...stored, key: value});
  await preferences.flushPersistence();
}

/// What the stored preference row of [key] holds for it.
Future<Object?> stored(LocalStore store, String key) async =>
    (await LocalPreferences(
      store,
      syncedSettingKeys[key] ?? 'settings',
    ).load())[key];

// ------------------------------------------------------------ comparisons

/// Every local record of the three collections that travels: its
/// `collection/wireId` with the deleted flag and canonical body, as it would
/// be sent now.
Future<Map<String, String>> localBodies(Phone phone) async {
  final all = <String, String>{};
  Future<void> add(String collection, SyncLocalKind kind, String id) async {
    final body = await phone.built(kind, id);
    if (body != null) {
      all['$collection/${body.wireId}'] =
          '${body.deleted} ${canonicalJson(body.body)}';
    }
  }

  for (final row in await phone.rows('bodyweight_logs')) {
    await add('bodyweight', SyncLocalKind.bodyweight, row['id'] as String);
  }
  for (final row in await phone.rows('muscle_targets')) {
    await add('goals', SyncLocalKind.muscleTarget, row['id'] as String);
  }
  for (final key in syncedSettingKeys.keys) {
    await add('settings', SyncLocalKind.setting, key);
  }
  return all;
}

/// Every local record that travels is held by the server (E-A32), apart from
/// those the engine marks.
Future<List<String>> missingOnServer(Phone phone) async {
  final held = (await phone.serverRecords()).keys.toSet();
  return [
    for (final key in (await localBodies(phone)).keys)
      if (!held.contains(key)) key,
  ];
}

// ------------------------------------------------------ the schema rules

final _day = RegExp(r'^[0-9]{4}-[0-9]{2}-[0-9]{2}$');
final _decimal = RegExp(r'^[+-]?[0-9]+(\.[0-9]+)?$');
final _settingKey = RegExp(r'^[a-z][a-z0-9_]{0,63}$');

/// The problems of [body] against the protocol's schema for [collection]
/// (`body-bodyweight`, `body-goals`, `body-settings`), written out again
/// here from the schema files: empty when it conforms.
List<String> schemaProblems(String collection, Map<String, Object?> body) {
  final problems = <String>[];
  void need(bool ok, String what) {
    if (!ok) problems.add(what);
  }

  bool time(Object? v) => v == null || (v is String && v.runes.length <= 64);
  switch (collection) {
    case 'bodyweight':
      need(body['format'] == 'alkion-bodyweight', 'format');
      need(body['version'] == 1, 'version');
      need(
        body['date'] is String && _day.hasMatch(body['date']! as String),
        'date',
      );
      need(body.containsKey('weight_kg'), 'weight_kg required');
      final w = body['weight_kg'];
      need(w == null || (w is String && _decimal.hasMatch(w)), 'weight_kg');
      need(time(body['created_at']), 'created_at');
      need(
        body.keys.every(
          const {
            'format',
            'version',
            'date',
            'weight_kg',
            'created_at',
            'legacy',
          }.contains,
        ),
        'members',
      );
    case 'goals':
      need(body['format'] == 'alkion-goal', 'format');
      need(body['version'] == 1, 'version');
      final m = body['muscle'];
      need(
        m is String &&
            m.runes.isNotEmpty &&
            m.runes.length <= 200 &&
            RegExp(r'\S').hasMatch(m),
        'muscle',
      );
      final t = body['target_sets'];
      need(t is int && t >= 0 && t <= 40, 'target_sets');
      need(time(body['created_at']), 'created_at');
      need(
        body.keys.every(
          const {
            'format',
            'version',
            'muscle',
            'target_sets',
            'created_at',
            'legacy',
          }.contains,
        ),
        'members',
      );
    case 'settings':
      need(body['format'] == 'alkion-setting', 'format');
      need(body['version'] == 1, 'version');
      final k = body['key'];
      need(k is String && _settingKey.hasMatch(k), 'key');
      need(body.containsKey('value'), 'value required');
      final v = body['value'];
      final fits = <String, bool Function(Object?)>{
        'profile_name': (v) => v is String && v.runes.length <= 200,
        'unit': (v) => const ['kg', 'lb'].contains(v),
        'mode': (v) => const ['dark', 'light'].contains(v),
        'accent': (v) => v is int && v >= 0 && v <= 4294967295,
        'locale': (v) =>
            v == null || (v is String && RegExp(r'^[a-z]{2,3}$').hasMatch(v)),
        'body_style': (v) => const ['male', 'female'].contains(v),
        'rest_compound_seconds': (v) => v is int && v >= 0,
        'rest_isolation_seconds': (v) => v is int && v >= 0,
        'training_rep_entry': (v) => const ['fixed', 'range'].contains(v),
        'training_rir_controls': (v) => const ['off', 'show'].contains(v),
        'training_muscle_targets': (v) => v is bool,
        'bodyweight_goal': (v) => const ['cut', 'bulk', 'maintain'].contains(v),
      };
      if (fits[k] != null) need(fits[k]!(v), 'value of $k');
      need(k != 'notifications_explained', 'device-only key');
      need(
        body.keys.every(const {'format', 'version', 'key', 'value'}.contains),
        'members',
      );
  }
  // No floating-point number anywhere (protocol 7).
  void walk(Object? v) {
    if (v is double) problems.add('floating-point number');
    if (v is Map) v.values.forEach(walk);
    if (v is List) v.forEach(walk);
  }

  walk(body);
  return problems;
}
