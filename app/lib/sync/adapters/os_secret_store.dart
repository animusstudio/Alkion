import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'linux_secret_service_guard.dart';
import '../core/secret_store.dart';

/// Android Keystore-backed AES-GCM / Linux libsecret / the iOS Keychain, with no
/// alternate store, under its own namespace: it never reads or writes the Animus
/// connection's keys. Creation is inert; only explicit operations touch the OS
/// store.
final class OsSyncSecretStore implements SyncSecretStore {
  OsSyncSecretStore({
    FlutterSecureStorage? storage,
    LinuxSecretServiceGuard? linuxGuard,
    @visibleForTesting bool? isIOS,
  }) : _storage =
           storage ??
           const FlutterSecureStorage(
             aOptions: androidOptions,
             iOptions: iosOptions,
           ),
       _linuxGuard = linuxGuard ?? LinuxSecretServiceGuard(),
       _isIOS = isIOS ?? Platform.isIOS;

  static const maxValueBytes = 256 * 1024;
  static const androidOptions = AndroidOptions(
    storageNamespace: 'alkion_sync_v1',
    resetOnError: false,
    migrateOnAlgorithmChange: false,
  );

  /// Readable from the first unlock after a restart, so a renewal that ends as
  /// the phone locks keeps its new token. Never in iCloud and never on another
  /// phone. [IOSOptions.accountName] is the Keychain's service name.
  ///
  /// The plugin finds an entry only with the accessibility it was written with:
  /// a later change here hides the sign-ins of earlier versions. It overwrites
  /// by deleting and adding, so an app killed between the two signs in again.
  static const iosOptions = IOSOptions(
    accountName: 'alkion_sync_v1',
    accessibility: KeychainAccessibility.first_unlock_this_device,
    synchronizable: false,
  );
  static const _forgetLimit = Duration(seconds: 3);

  final FlutterSecureStorage _storage;
  final LinuxSecretServiceGuard _linuxGuard;
  final bool _isIOS;

  Future<T> _guard<T>(Future<T> Function() operation) async {
    if (!_isIOS && !Platform.isAndroid && !Platform.isLinux) {
      throw const SyncSecretStoreUnavailable();
    }
    try {
      if (!_isIOS && Platform.isLinux) await _linuxGuard.check();
      return await operation();
    } on PlatformException {
      // Platform messages can include private keyring/credential details.
      throw const SyncSecretStoreUnavailable();
    } on MissingPluginException {
      throw const SyncSecretStoreUnavailable();
    } on Exception {
      // The Linux guard's own refusal.
      throw const SyncSecretStoreUnavailable();
    }
  }

  @override
  Future<String?> read(SyncSecretKey key) => _guard(() async {
    final value = await _storage.read(key: key.storageKey);
    if (value != null && utf8.encode(value).length > maxValueBytes) {
      throw const SyncSecretStoreUnavailable();
    }
    return value;
  });

  @override
  Future<void> write(SyncSecretKey key, String value) async {
    if (value.isEmpty || utf8.encode(value).length > maxValueBytes) {
      throw const SyncSecretStoreUnavailable();
    }
    await _guard(() => _storage.write(key: key.storageKey, value: value));
    if (await _guard(() => _storage.read(key: key.storageKey)) != value) {
      throw const SyncSecretStoreUnavailable();
    }
  }

  @override
  Future<void> delete(SyncSecretKey key) =>
      _guard(() => _storage.delete(key: key.storageKey));

  /// Deletes every entry under the name in [iosOptions], and no other. iOS keeps
  /// them when an app is removed; Android does not, so elsewhere this does
  /// nothing. Only for a start that found no profile. The start never fails or
  /// waits long because of it. A delete that ends after the limit still comes
  /// before the write of a new sign-in: the plugin runs its calls in order.
  Future<void> forgetEarlierInstallation() async {
    if (!_isIOS) return;
    try {
      await _storage.deleteAll().timeout(_forgetLimit);
    } on Object {
      // The entries stay. No profile names them, so nothing reads them.
    }
  }
}
