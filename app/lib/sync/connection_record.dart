import '../domain/evidence.dart' show localBytes;
import '../store/local_store.dart';
import 'core/json_fields.dart';
import 'core/secret_store.dart';
import 'core/server_address.dart';
import 'core/server_identity.dart';
import 'core/tokens.dart';

/// Which server and account this profile is connected to. Never a secret:
/// the tokens stay in the OS secret store under [secretKey].
final class SyncConnectionRecord {
  SyncConnectionRecord({
    required this.identity,
    required this.serverName,
    required this.method,
    required this.accountId,
    required this.accountName,
    required this.httpWarningShown,
    required this.signedIn,
  });

  final ServerIdentity identity;
  final String serverName;
  final SyncSignInMethod method;
  final String accountId;
  final String accountName;

  /// The plain-HTTP warning was shown and accepted for this server (D7).
  final bool httpWarningShown;

  /// False after Disconnect: the tokens are gone, the rest is kept (C8).
  final bool signedIn;

  ServerAddress get address => identity.address;
  SyncSecretKey get secretKey => SyncSecretKey(identity, accountId);

  SyncConnectionRecord disconnected() => SyncConnectionRecord(
    identity: identity,
    serverName: serverName,
    method: method,
    accountId: accountId,
    accountName: accountName,
    httpWarningShown: httpWarningShown,
    signedIn: false,
  );

  Map<String, Object?> toJson() => {
    'format': 'alkion-sync-connection/1',
    'address': address.toString(),
    'server_id': identity.serverId,
    'server_name': serverName,
    'method': method.name,
    'account_id': accountId,
    'account_name': accountName,
    'http_warning_shown': httpWarningShown,
    'signed_in': signedIn,
  };

  /// Null for anything [toJson] did not write.
  static SyncConnectionRecord? fromJson(Map<String, Object?> json) {
    try {
      final method = SyncSignInMethod.values
          .where((m) => m.name == json['method'])
          .firstOrNull;
      if (json['format'] != 'alkion-sync-connection/1' || method == null) {
        return null;
      }
      final address = ServerAddress.parse(
        jsonString(json, 'address', maxLength: ServerAddress.maxLength),
      );
      if (address.toString() != json['address']) return null;
      return SyncConnectionRecord(
        identity: ServerIdentity(
          address,
          jsonString(json, 'server_id', maxLength: 128),
        ),
        serverName: jsonString(json, 'server_name', maxLength: 200),
        method: method,
        accountId: jsonString(json, 'account_id', maxLength: 256),
        accountName: jsonString(
          json,
          'account_name',
          minLength: 0,
          maxLength: 200,
        ),
        httpWarningShown: jsonBool(json, 'http_warning_shown'),
        signedIn: jsonBool(json, 'signed_in'),
      );
    } on FormatException {
      return null;
    } on ArgumentError {
      return null;
    } on ServerAddressException {
      return null;
    }
  }

  @override
  String toString() => 'SyncConnectionRecord(${identity.serverId})';
}

abstract interface class SyncConnectionRecords {
  Future<SyncConnectionRecord?> load();
  Future<void> save(SyncConnectionRecord record);
}

/// The record in the profile's local state, as one semantic setting (the
/// house pattern of `animus.native-workout.attachment/1`): no schema change.
final class LocalSyncConnectionRecords implements SyncConnectionRecords {
  LocalSyncConnectionRecords(this.database);

  static const key = 'alkion.sync.connection/1';
  final LocalDatabase database;

  @override
  Future<SyncConnectionRecord?> load() => database.readTransaction((tx) async {
    final row = await tx.localState(LocalStateKind.semanticSetting, key);
    if (row == null ||
        row['status'] != 'active' ||
        row['generation'] != tx.token.generation) {
      return null;
    }
    try {
      return SyncConnectionRecord.fromJson(
        decodeSyncObject((row['payload_bytes'] as List).cast<int>()),
      );
    } on FormatException {
      return null;
    }
  });

  @override
  Future<void> save(SyncConnectionRecord record) =>
      database.writeTransaction((tx) async {
        final row = await tx.localState(LocalStateKind.semanticSetting, key);
        await tx.putLocalState(
          LocalStateKind.semanticSetting,
          key,
          localBytes(record.toJson()),
          expectedRevision: row?['revision'] as int? ?? 0,
        );
      });
}
