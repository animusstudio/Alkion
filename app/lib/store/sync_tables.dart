import 'dart:convert';

import 'package:sqlite3/common.dart' show CommonDatabase;

import 'local_store.dart';
import 'schema.dart';

/// The synced settings (sync protocol 7.6) and the stored preference row
/// each one lives in. Every other key of those rows is device-only and has
/// no history. Migration 10 seeds the same keys from the same rows.
const syncedSettingKeys = <String, String>{
  'profile_name': 'settings',
  'unit': 'units',
  'mode': 'settings',
  'accent': 'settings',
  'locale': 'settings',
  'body_style': 'settings',
  'rest_compound_seconds': 'settings',
  'rest_isolation_seconds': 'settings',
  'training_rep_entry': 'settings',
  'training_rir_controls': 'settings',
  'training_muscle_targets': 'settings',
  'bodyweight_goal': 'settings',
};

/// The answers in the `settings` row that belong to one installation: that it
/// was asked once for notifications and for exact alarms. A restore keeps the
/// installation's own and never brings those of another one.
const installationSettingKeys = {
  'notifications_explained',
  'exact_alarms_offered',
};

/// The sync connection record's key in `local_state` (`semanticSetting`),
/// written by `LocalSyncConnectionRecords`; the store cannot import the
/// sync code, so a test keeps the two equal.
const syncConnectionStateKey = 'alkion.sync.connection/1';

/// Where a setting revision came from.
enum SettingOrigin {
  /// Seeded by migration 10 from the value stored before it; its edit time
  /// is the stored row's last save, an upper bound of the real edit.
  migration,

  /// Saved on this phone.
  local,

  /// Written by applying the server's record.
  server,
}

/// The server record a local revision is written from (sync engine E6):
/// what [LocalTransaction.asServerRecord] records beside every revision
/// written inside it. The store cannot import the sync code, so the
/// collection travels by its wire name.
final class ServerRecordSource {
  const ServerRecordSource({
    required this.serverAddress,
    required this.serverId,
    required this.accountId,
    required this.collection,
    required this.wireId,
    required this.serverVersion,
    required this.appliedAt,
    this.editedAt,
    this.epoch,
  });
  final String serverAddress;
  final String serverId;
  final String accountId;
  final String collection;
  final String wireId;

  /// The version applied; for a local copy hidden after a `duplicate`
  /// answer, the version of the record it was hidden in favour of.
  final String serverVersion;
  final DateTime appliedAt;

  /// The server record's own edit time (its envelope's `edited_at`): what
  /// the record is sent with again while the user has not edited it since.
  /// Null when the revision is not a server record's content (a local copy
  /// hidden after a `duplicate` answer).
  final DateTime? editedAt;

  /// The server's epoch the record was read under (sync protocol 11): a
  /// later live copy of the same record from the same epoch replaces this
  /// one, since a server never goes back within an epoch. Null like
  /// [editedAt].
  final String? epoch;
}

/// A UTC instant with millisecond precision, `YYYY-MM-DDThh:mm:ss.sssZ`
/// (sync protocol 6.5).
String utcMillis(DateTime time) {
  final utc = time.toUtc();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${utc.year.toString().padLeft(4, '0')}-${two(utc.month)}-'
      '${two(utc.day)}T${two(utc.hour)}:${two(utc.minute)}:${two(utc.second)}.'
      '${utc.millisecond.toString().padLeft(3, '0')}Z';
}

/// Appends one setting revision per synced key of the preference row
/// [stateKey] whose value in [payload] differs from the key's latest
/// revision, inside [tx]. Called by every save of the `settings` and
/// `units` rows; device-only keys and other rows record nothing. A payload
/// that is not a JSON object records nothing. A store below migration 10
/// (only older test registries open one) has no history to write.
Future<int> recordSettingRevisions(
  LocalTransaction tx,
  String stateKey,
  List<int> payload, {
  SettingOrigin origin = SettingOrigin.local,
  String? serverVersion,
  DateTime? editedAt,
}) async {
  if (tx.schemaVersion < syncEngineVersion ||
      !syncedSettingKeys.containsValue(stateKey)) {
    return 0;
  }
  if ((origin == SettingOrigin.server) != (serverVersion != null)) {
    throw ArgumentError('A server revision names its version, no other does');
  }
  final Object? decoded;
  try {
    decoded = jsonDecode(utf8.decode(payload));
  } on FormatException {
    return 0;
  }
  if (decoded is! Map<String, Object?>) return 0;
  final at = utcMillis(editedAt ?? DateTime.now());
  var written = 0;
  for (final MapEntry(key: key, value: row) in syncedSettingKeys.entries) {
    if (row != stateKey || !decoded.containsKey(key)) continue;
    final value = jsonEncode(decoded[key]);
    final latest = await tx.getOptional(
      'SELECT value_json FROM sync_setting_revisions WHERE profile_id=? AND setting_key=? ORDER BY position DESC LIMIT 1',
      [tx.profileId, key],
    );
    if (latest?['value_json'] == value) continue;
    await tx.execute(
      'INSERT INTO sync_setting_revisions SELECT ?,COALESCE(MAX(position),0)+1,?,?,?,?,? FROM sync_setting_revisions WHERE profile_id=?',
      [tx.profileId, key, value, at, origin.name, serverVersion, tx.profileId],
    );
    written++;
  }
  return written;
}

/// Removes every row of the sync state ([syncStateTables]) and the sync
/// connection record from [db], a raw connection to a backup snapshot or a
/// restore's staged generation, inside the caller's transaction. Settings
/// history, revision origins and finish times are the user's data and stay.
/// A snapshot below migration 10 can only hold the connection record.
/// Returns whether anything was removed; with nothing to remove it writes
/// nothing.
///
/// Accounts go first: a frozen change, its answer and its state may only
/// be deleted once their account is gone (migration 10's triggers), and the
/// deferred keys check at COMMIT that no sync row is left without one.
bool purgeSyncState(CommonDatabase db) {
  final version = db.select('PRAGMA user_version').single.values.single as int;
  final connection = db.select(
    "SELECT 1 FROM local_state WHERE state_kind='semanticSetting' AND state_key=? LIMIT 1",
    [syncConnectionStateKey],
  ).isNotEmpty;
  final state =
      version >= syncEngineVersion &&
      db
          .select(
            syncStateTables
                .map((table) => 'SELECT 1 FROM $table')
                .join(' UNION ALL '),
          )
          .isNotEmpty;
  if (!connection && !state) return false;
  if (state) {
    for (final table in const [
      'sync_accounts',
      'sync_change_states',
      'sync_change_answers',
      'sync_changes',
      'sync_records',
      'sync_kept_aside',
    ]) {
      db.execute('DELETE FROM $table');
    }
  }
  if (connection) {
    db.execute(
      "DELETE FROM local_state WHERE state_kind='semanticSetting' AND state_key=?",
      [syncConnectionStateKey],
    );
  }
  return true;
}
