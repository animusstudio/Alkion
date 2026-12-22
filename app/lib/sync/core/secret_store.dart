// Flutter-free: dart: libraries and package:crypto only.

import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'server_identity.dart';

/// Where one account's secrets on one server live (plan D4, sync protocol
/// section 4.5). A new server identity or another account is another key, so
/// a known server ID reported from a different address finds nothing.
final class SyncSecretKey {
  SyncSecretKey(this.server, this.accountId) {
    if (accountId.isEmpty || accountId.length > 256) {
      throw ArgumentError('Invalid account ID');
    }
  }

  /// Distinct from the Animus connection's `alkion.animus.v1.` keys.
  static const prefix = 'alkion.sync.v1.';

  final ServerIdentity server;
  final String accountId;

  /// Hashing names a slot; it is neither encryption nor token validation.
  String get storageKey =>
      '$prefix${sha256.convert(utf8.encode(jsonEncode([server.address.toString(), server.serverId, accountId])))}';

  @override
  bool operator ==(Object other) =>
      other is SyncSecretKey && other.storageKey == storageKey;

  @override
  int get hashCode => storageKey.hashCode;

  @override
  String toString() => 'SyncSecretKey';
}

/// One bounded opaque value per key, held only in the OS secret store.
/// No plaintext, SQLite, preferences or file fallback.
abstract interface class SyncSecretStore {
  Future<String?> read(SyncSecretKey key);

  /// Stores [value] and reads it back; a mismatch fails as unavailable.
  Future<void> write(SyncSecretKey key, String value);
  Future<void> delete(SyncSecretKey key);
}

final class SyncSecretStoreUnavailable implements Exception {
  const SyncSecretStoreUnavailable();

  @override
  String toString() => 'Sync secure storage unavailable';
}
