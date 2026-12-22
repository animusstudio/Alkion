import 'dart:io';

import 'package:alkion/sync/adapters/linux_secret_service_guard.dart';
import 'package:alkion/sync/adapters/os_secret_store.dart';
import 'package:alkion/sync/core/secret_store.dart';
import 'package:alkion/sync/core/server_address.dart';
import 'package:alkion/sync/core/server_identity.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

SyncSecretKey _key() => SyncSecretKey(
  ServerIdentity(
    ServerAddress.parse('https://sync.example.org'),
    'example-server-0001',
  ),
  'default',
);

void main() {
  test(
    'guard construction is inert and service presence is never cached',
    () async {
      var serviceChecks = 0;
      var environmentReads = 0;
      final guard = LinuxSecretServiceGuard(
        environment: () {
          environmentReads++;
          return {};
        },
        isSandboxed: () async => false,
        hasService: () async {
          serviceChecks++;
          return true;
        },
      );
      expect(environmentReads, 0);
      expect(serviceChecks, 0);
      await guard.check();
      await guard.check();
      expect(environmentReads, 2);
      expect(serviceChecks, 2);
    },
  );

  test('only unset, empty or exact service backend is permitted', () async {
    for (final backend in [null, '', 'service']) {
      await LinuxSecretServiceGuard(
        environment: () => {if (backend != null) 'SECRET_BACKEND': backend},
        isSandboxed: () async => false,
        hasService: () async => true,
      ).check();
    }
    for (final backend in [
      'file',
      'portal',
      'memory',
      'SERVICE',
      'service ',
      'unknown',
    ]) {
      var serviceChecks = 0;
      final guard = LinuxSecretServiceGuard(
        environment: () => {'SECRET_BACKEND': backend},
        isSandboxed: () async => false,
        hasService: () async {
          serviceChecks++;
          return true;
        },
      );
      await expectLater(
        guard.check(),
        throwsA(isA<SyncSecretStoreUnavailable>()),
      );
      expect(serviceChecks, 0, reason: backend);
    }
  });

  test(
    'sandbox portal selection is refused even with forced service and owner',
    () async {
      for (final values in [
        {'SECRET_BACKEND': 'service', 'SNAP_NAME': ''},
        {'SECRET_BACKEND': 'service', 'FLATPAK_ID': 'synthetic-app'},
      ]) {
        final guard = LinuxSecretServiceGuard(
          environment: () => values,
          isSandboxed: () async => false,
          hasService: () async => true,
        );
        await expectLater(
          guard.check(),
          throwsA(isA<SyncSecretStoreUnavailable>()),
        );
      }
      await expectLater(
        LinuxSecretServiceGuard(
          environment: () => {'SECRET_BACKEND': 'service'},
          isSandboxed: () async => true,
          hasService: () async => true,
        ).check(),
        throwsA(isA<SyncSecretStoreUnavailable>()),
      );
    },
  );

  test('missing service and D-Bus/environment errors are sanitized', () async {
    for (final probe in <Future<bool> Function()>[
      () async => false,
      () async => throw const SocketException('private D-Bus address'),
    ]) {
      try {
        await LinuxSecretServiceGuard(
          environment: () => {},
          isSandboxed: () async => false,
          hasService: probe,
        ).check();
        fail('Unavailable service was accepted');
      } on SyncSecretStoreUnavailable catch (error) {
        expect(error.toString(), 'Sync secure storage unavailable');
      }
    }
    await expectLater(
      LinuxSecretServiceGuard(
        environment: () => throw StateError('private environment data'),
        isSandboxed: () async => false,
        hasService: () async => true,
      ).check(),
      throwsA(isA<SyncSecretStoreUnavailable>()),
    );
  });

  test(
    'unavailable or forced-file guard prevents all native storage calls',
    () async {
      for (final backend in ['', 'file', 'portal']) {
        final native = _CountingStorage();
        final store = OsSyncSecretStore(
          storage: native,
          linuxGuard: LinuxSecretServiceGuard(
            environment: () => {'SECRET_BACKEND': backend},
            isSandboxed: () async => false,
            hasService: () async => backend.isNotEmpty,
          ),
        );
        final key = _key();
        for (final operation in <Future<Object?> Function()>[
          () => store.read(key),
          () => store.write(key, 'synthetic-envelope'),
          () => store.delete(key),
        ]) {
          await expectLater(
            operation(),
            throwsA(isA<SyncSecretStoreUnavailable>()),
          );
        }
        expect(native.calls, 0, reason: backend);
      }
    },
    skip: !Platform.isLinux,
  );

  test('each native read/write/delete rechecks service', () async {
    var serviceChecks = 0;
    final native = _CountingStorage();
    final store = OsSyncSecretStore(
      storage: native,
      linuxGuard: LinuxSecretServiceGuard(
        environment: () => {},
        isSandboxed: () async => false,
        hasService: () async {
          serviceChecks++;
          return true;
        },
      ),
    );
    final key = _key();
    await store.write(key, 'synthetic-envelope');
    await store.read(key);
    await store.delete(key);
    expect(native.calls, 4);
    expect(serviceChecks, native.calls);
  }, skip: !Platform.isLinux);

  test(
    'service loss after a write refuses the subsequent native read',
    () async {
      var serviceChecks = 0;
      final native = _CountingStorage();
      final store = OsSyncSecretStore(
        storage: native,
        linuxGuard: LinuxSecretServiceGuard(
          environment: () => {},
          isSandboxed: () async => false,
          hasService: () async => ++serviceChecks == 1,
        ),
      );
      await expectLater(
        store.write(_key(), 'synthetic-envelope'),
        throwsA(isA<SyncSecretStoreUnavailable>()),
      );
      expect(native.calls, 1);
      expect(serviceChecks, 2);
    },
    skip: !Platform.isLinux,
  );
}

final class _CountingStorage extends FlutterSecureStorage {
  int calls = 0;
  final values = <String, String>{};

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    calls++;
    return values[key];
  }

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    calls++;
    if (value != null) values[key] = value;
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    calls++;
    values.remove(key);
  }
}
