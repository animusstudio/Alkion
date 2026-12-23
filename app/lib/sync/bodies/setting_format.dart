// Flutter-free: no Flutter import (sync engine plan C5).

import 'dart:convert';

import '../../domain/evidence.dart';
import '../../store/local_store.dart';
import '../../store/sync_tables.dart';
import '../engine/body_format.dart';
import '../engine/sync_api.dart';
import '../engine/sync_storage.dart';
import 'measure_support.dart';

/// Writes the user's own [value] of the synced setting [settingKey], held in
/// the preference row [stateKey], back as a local change. False, with
/// nothing written, when the user has just changed that row and its save is
/// still owed.
typedef SettingRestorer =
    Future<bool> Function(String stateKey, String settingKey, Object? value);

/// The settings (`settings`, `alkion-setting` version 1, protocol 7.6): one
/// record per key of [syncedSettingKeys], the wire ID and the local ID being
/// the key. A device-only key (every other key of the preference rows) has
/// no history and never travels.
///
/// What the phone sends comes from the settings history
/// (`sync_setting_revisions`): its latest revision is the value and its edit
/// time. A server value is written to the stored preference row with the
/// row's revision as the expected one and recorded as a `server` revision
/// with the server's version, in the same transaction.
///
/// A key this app does not know is refused as an unknown body: the server's
/// record is kept and never sent over (protocol 7.6). A deleted setting
/// record changes nothing: the setting keeps its local value, and its next
/// edit is sent as a restore.
///
/// Use mine puts the user's own value back through [restorer] when one is
/// given: the app's preference services, so what they show, the base of
/// their next save and the stored row agree. Without one (no service holds
/// the row) it writes the row itself.
final class SettingFormat implements SyncBodyFormat<LocalTransaction> {
  SettingFormat(this.store, {this.restorer});
  final LocalDatabase store;
  final SettingRestorer? restorer;

  static const _format = 'alkion-setting';
  static const _members = {'format', 'version', 'key', 'value'};
  static final _key = RegExp(r'^[a-z][a-z0-9_]{0,63}$');
  static final _locale = RegExp(r'^[a-z]{2,3}$');

  @override
  SyncCollection get collection => SyncCollection.settings;
  @override
  SyncLocalKind get localKind => SyncLocalKind.setting;

  /// The protocol's rule for each synced key's value (7.6).
  static final Map<String, bool Function(Object?)> _rules = {
    'profile_name': (v) => v is String && characters(v) <= 200,
    'unit': (v) => v == 'kg' || v == 'lb',
    'mode': (v) => v == 'dark' || v == 'light',
    'accent': (v) => v is int && v >= 0 && v <= 4294967295,
    'locale': (v) => v == null || (v is String && _locale.hasMatch(v)),
    'body_style': (v) => v == 'male' || v == 'female',
    'rest_compound_seconds': (v) => v is int && v >= 0,
    'rest_isolation_seconds': (v) => v is int && v >= 0,
    'training_rep_entry': (v) => v == 'fixed' || v == 'range',
    'training_rir_controls': (v) => v == 'off' || v == 'show',
    'training_muscle_targets': (v) => v is bool,
    'bodyweight_goal': (v) => v == 'cut' || v == 'bulk' || v == 'maintain',
  };

  static bool _known(String key) => syncedSettingKeys.containsKey(key);

  /// Whether [value] is one the protocol allows for the synced [key].
  static bool valueFits(String key, Object? value) =>
      _rules[key]?.call(value) ?? false;

  @override
  Future<String?> wireIdOf(LocalTransaction records, String localId) async {
    if (!_known(localId)) return null;
    final any = await records.getOptional(
      'SELECT 1 AS x FROM sync_setting_revisions WHERE profile_id=? AND setting_key=? LIMIT 1',
      [records.profileId, localId],
    );
    return any == null ? null : localId;
  }

  @override
  Future<String?> localIdFor(LocalTransaction records, String wireId) async =>
      _known(wireId) ? wireId : null;

  @override
  List<SyncRecordRef> referencesOf(Map<String, Object?> body) => const [];

  @override
  Future<SyncLocalBody?> read(
    LocalTransaction records,
    SyncStorageReader sync,
    SyncIds<LocalTransaction> ids,
    String localId,
  ) async {
    if (!_known(localId)) return null;
    final history = await sync.settingHistory(localId);
    if (history.isEmpty) return null;
    final latest = history.last;
    final Object? value;
    try {
      value = jsonDecode(latest.valueJson);
    } on FormatException {
      return null;
    }
    // A stored value outside the protocol's range stays on the phone.
    if (!valueFits(localId, value)) return null;
    return SyncLocalBody(
      wireId: localId,
      body: {'format': _format, 'version': 1, 'key': localId, 'value': value},
      deleted: false,
      editedAt: latest.editedAt,
    );
  }

  @override
  SyncApplyRefused? check(Map<String, Object?> body) {
    final envelope = checkEnvelope(body, _format);
    if (envelope != null) return envelope;
    final key = body['key'];
    if (key is! String || !_key.hasMatch(key) || !body.containsKey('value')) {
      return const SyncApplyRefused.malformed();
    }
    // The schema forbids the device-only key outright.
    if (key == 'notifications_explained') {
      return const SyncApplyRefused.malformed();
    }
    if (_known(key) && !valueFits(key, body['value'])) {
      return const SyncApplyRefused.malformed();
    }
    if (hasUnknownMember(body, _members)) {
      return const SyncApplyRefused.unknownMembers();
    }
    // A key of a newer app: kept, never applied or sent (protocol 7.6).
    return _known(key) ? null : const SyncApplyRefused.unknownVersion();
  }

  @override
  Future<SyncApplyResult> apply(
    LocalTransaction records,
    SyncStorageWriter sync,
    SyncIds<LocalTransaction> ids,
    SyncIncomingRecord record, {
    String? localId,
  }) async {
    final body = record.body;
    final refusal = check(body);
    if (refusal != null) return refusal;
    final key = body['key']! as String;
    if (key != record.wireId) return const SyncApplyRefused.malformed();
    if (record.deleted) return SyncApplied(key);
    final value = body['value'];
    final stateKey = syncedSettingKeys[key]!;
    final row = await records.localState(
      LocalStateKind.semanticSetting,
      stateKey,
    );
    final stored = <String, Object?>{};
    if (row != null) {
      final decoded = jsonDecode(
        utf8.decode((row['payload_bytes'] as List).cast<int>()),
      );
      // Overwriting bytes that are not a preference object would lose them.
      if (decoded is! Map) {
        throw StateError('The $stateKey preference row is not an object');
      }
      stored.addAll(Map<String, Object?>.from(decoded));
    }
    if (stored.containsKey(key) &&
        jsonEncode(stored[key]) == jsonEncode(value)) {
      return SyncApplied(key);
    }
    stored[key] = value;
    final bytes = localBytes(stored);
    await records.putLocalState(
      LocalStateKind.semanticSetting,
      stateKey,
      bytes,
      expectedRevision: row?['revision'] as int? ?? 0,
    );
    await recordSettingRevisions(
      records,
      stateKey,
      bytes,
      origin: SettingOrigin.server,
      serverVersion: record.version,
      editedAt: DateTime.tryParse(record.editedAt),
    );
    return SyncApplied(key);
  }

  /// A setting is never a duplicate of another record.
  @override
  Future<void> hide(LocalTransaction records, String localId) async {}

  @override
  Future<SyncReturnOutcome> returnRows(
    String localId,
    List<SyncRowReturn> rows,
  ) async {
    if (!_known(localId) || rows.length != 1) return SyncReturnOutcome.changed;
    final entry = rows.single;
    final stateKey = syncedSettingKeys[localId]!;
    final restorer = this.restorer;
    if (restorer != null) {
      final valueJson = await store.readTransaction(
        (tx) => _valueToReturn(tx, localId, entry),
      );
      return valueJson != null &&
              await restorer(stateKey, localId, jsonDecode(valueJson))
          ? SyncReturnOutcome.done
          : SyncReturnOutcome.changed;
    }
    return store.writeTransaction((tx) async {
      final valueJson = await _valueToReturn(tx, localId, entry);
      if (valueJson == null) return SyncReturnOutcome.changed;
      final row = await tx.localState(LocalStateKind.semanticSetting, stateKey);
      final stored = <String, Object?>{};
      if (row != null) {
        final decoded = jsonDecode(
          utf8.decode((row['payload_bytes'] as List).cast<int>()),
        );
        // Overwriting bytes that are not a preference object would lose them.
        if (decoded is! Map) {
          throw StateError('The $stateKey preference row is not an object');
        }
        stored.addAll(Map<String, Object?>.from(decoded));
      }
      stored[localId] = jsonDecode(valueJson);
      final bytes = localBytes(stored);
      await tx.putLocalState(
        LocalStateKind.semanticSetting,
        stateKey,
        bytes,
        expectedRevision: row?['revision'] as int? ?? 0,
      );
      await recordSettingRevisions(tx, stateKey, bytes);
      return SyncReturnOutcome.done;
    });
  }

  /// The value of [key] at the position [entry] goes back to, as JSON; null
  /// when the setting is no longer at the position [entry] names.
  static Future<String?> _valueToReturn(
    LocalRead tx,
    String key,
    SyncRowReturn entry,
  ) async {
    final latest = await tx.getOptional(
      'SELECT MAX(position) AS position FROM sync_setting_revisions WHERE profile_id=? AND setting_key=?',
      [tx.profileId, key],
    );
    if (latest?['position'] != entry.row.revision) return null;
    final row = await tx.getOptional(
      'SELECT value_json FROM sync_setting_revisions WHERE profile_id=? AND setting_key=? AND position=?',
      [tx.profileId, key, entry.to],
    );
    return row?['value_json'] as String?;
  }
}
