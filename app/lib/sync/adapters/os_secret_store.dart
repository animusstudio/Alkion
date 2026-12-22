import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../animus/adapters/linux_secret_service_guard.dart';
import '../core/secret_store.dart';

/// Android Keystore-backed AES-GCM / Linux libsecret, with no alternate store,
/// under its own namespace: it never reads or writes the Animus connection's
/// keys. Creation is inert; only explicit operations touch the OS store.
final class OsSyncSecretStore implements SyncSecretStore {
  OsSyncSecretStore({
    FlutterSecureStorage? storage,
    LinuxSecretServiceGuard? linuxGuard,
  }) : _storage =
           storage ?? const FlutterSecureStorage(aOptions: androidOptions),
       _linuxGuard = linuxGuard ?? LinuxSecretServiceGuard();

  static const maxValueBytes = 256 * 1024;
  static const androidOptions = AndroidOptions(
    storageNamespace: 'alkion_sync_v1',
    resetOnError: false,
    migrateOnAlgorithmChange: false,
  );
  final FlutterSecureStorage _storage;
  final LinuxSecretServiceGuard _linuxGuard;

  Future<T> _guard<T>(Future<T> Function() operation) async {
    if (!Platform.isAndroid && !Platform.isLinux) {
      throw const SyncSecretStoreUnavailable();
    }
    try {
      if (Platform.isLinux) await _linuxGuard.check();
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
}
