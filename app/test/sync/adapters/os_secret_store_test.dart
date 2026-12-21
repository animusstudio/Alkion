import 'package:alkion/animus/adapters/linux_secret_service_guard.dart';
import 'package:alkion/animus/adapters/secure_storage.dart';
import 'package:alkion/sync/adapters/os_secret_store.dart';
import 'package:alkion/sync/core/secret_store.dart';
import 'package:alkion/sync/core/server_address.dart';
import 'package:alkion/sync/core/server_identity.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final address = ServerAddress.parse('https://sync.example.org');
  final server = ServerIdentity(address, 'example-server-0001');
  const animusKey = 'alkion.animus.v1.synthetic';

  test('keys are per server identity and account, in a new namespace', () {
    final key = SyncSecretKey(server, 'account-7f3c');
    expect(key.storageKey, startsWith('alkion.sync.v1.'));
    expect(key.storageKey, isNot(contains('alkion.animus')));
    expect(key.toString(), isNot(contains('account-7f3c')));
    // Same server and account: the same key (C8).
    expect(
      SyncSecretKey(
        ServerIdentity(
          ServerAddress.parse('HTTPS://sync.example.org:443/'),
          'example-server-0001',
        ),
        'account-7f3c',
      ),
      key,
    );
    final others = [
      SyncSecretKey(server, 'account-other'),
      SyncSecretKey(
        ServerIdentity(address, 'example-server-0002'),
        'account-7f3c',
      ),
      SyncSecretKey(
        ServerIdentity(
          ServerAddress.parse('https://sync.example.org/other'),
          'example-server-0001',
        ),
        'account-7f3c',
      ),
    ];
    for (final other in others) {
      expect(other.storageKey, isNot(key.storageKey));
    }
    expect(() => SyncSecretKey(server, ''), throwsArgumentError);
  });

  test(
    'C5/C8: write, read back, delete; the Animus keys stay untouched',
    () async {
      final native = _SyntheticSecureStorage()
        ..values[animusKey] = 'animus-envelope';
      final store = _store(native);
      final key = SyncSecretKey(server, 'default');
      await store.write(key, 'synthetic-tokens');
      expect(await store.read(key), 'synthetic-tokens');
      expect(native.values.keys, {animusKey, key.storageKey});

      // A known server ID at another address finds no stored token (C5).
      final moved = SyncSecretKey(
        ServerIdentity(
          ServerAddress.parse('http://192.0.2.10:8080'),
          'example-server-0001',
        ),
        'default',
      );
      expect(await store.read(moved), isNull);

      // Disconnect removes only this key (C8).
      await store.delete(key);
      expect(await store.read(key), isNull);
      expect(native.values, {animusKey: 'animus-envelope'});
      expect(
        native.keysTouched.where((k) => k.startsWith('alkion.animus')),
        isEmpty,
      );
    },
  );

  test('Android namespace differs from the Animus connection', () {
    final options = OsSyncSecretStore.androidOptions.toMap();
    expect(options['storageNamespace'], 'alkion_sync_v1');
    expect(
      options['storageNamespace'],
      isNot(OsAnimusSecretStore.androidOptions.toMap()['storageNamespace']),
    );
    expect(options['resetOnError'], 'false');
    expect(options['migrateOnAlgorithmChange'], 'false');
  });

  test(
    'platform faults, a refused guard and lost writes are unavailable',
    () async {
      final key = SyncSecretKey(server, 'default');
      final failing = _SyntheticSecureStorage()
        ..failure = PlatformException(code: 'private-detail');
      await expectLater(
        _store(failing).read(key),
        throwsA(isA<SyncSecretStoreUnavailable>()),
      );
      final lost = _SyntheticSecureStorage()..discardWrites = true;
      await expectLater(
        _store(lost).write(key, 'x'),
        throwsA(isA<SyncSecretStoreUnavailable>()),
      );
      final guarded = _SyntheticSecureStorage();
      final refused = OsSyncSecretStore(
        storage: guarded,
        linuxGuard: LinuxSecretServiceGuard(
          environment: () => const {'SECRET_BACKEND': 'file'},
          isSandboxed: () async => false,
          hasService: () async => true,
        ),
      );
      await expectLater(
        refused.write(key, 'x'),
        throwsA(isA<SyncSecretStoreUnavailable>()),
      );
      expect(guarded.calls, 0);
      final empty = _SyntheticSecureStorage();
      await expectLater(
        _store(empty).write(key, ''),
        throwsA(isA<SyncSecretStoreUnavailable>()),
      );
      await expectLater(
        _store(empty).write(key, 'x' * (OsSyncSecretStore.maxValueBytes + 1)),
        throwsA(isA<SyncSecretStoreUnavailable>()),
      );
      expect(empty.calls, 0);
    },
  );
}

OsSyncSecretStore _store(FlutterSecureStorage storage) => OsSyncSecretStore(
  storage: storage,
  linuxGuard: LinuxSecretServiceGuard(
    environment: () => const {},
    isSandboxed: () async => false,
    hasService: () async => true,
  ),
);

final class _SyntheticSecureStorage extends FlutterSecureStorage {
  final values = <String, String>{};
  final keysTouched = <String>[];
  int calls = 0;
  Object? failure;
  bool discardWrites = false;

  void _before(String key) {
    calls++;
    keysTouched.add(key);
    if (failure != null) throw failure!;
  }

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
    _before(key);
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
    _before(key);
    if (!discardWrites && value != null) values[key] = value;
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
    _before(key);
    values.remove(key);
  }
}
