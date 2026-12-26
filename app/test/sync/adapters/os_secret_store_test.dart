import 'dart:async';

import 'package:alkion/sync/adapters/linux_secret_service_guard.dart';
import 'package:alkion/sync/adapters/os_secret_store.dart';
import 'package:alkion/sync/core/secret_store.dart';
import 'package:alkion/sync/core/server_address.dart';
import 'package:alkion/sync/core/server_identity.dart';
import 'package:flutter/foundation.dart';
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

  test('Android namespace differs from the old Animus connection', () {
    final options = OsSyncSecretStore.androidOptions.toMap();
    expect(options['storageNamespace'], 'alkion_sync_v1');
    expect(options['storageNamespace'], isNot('alkion_animus_v1'));
    expect(options['resetOnError'], 'false');
    expect(options['migrateOnAlgorithmChange'], 'false');
    // Changed only by these three: another option could lose what is stored.
    expect(
      options,
      const AndroidOptions(
        storageNamespace: 'alkion_sync_v1',
        resetOnError: false,
        migrateOnAlgorithmChange: false,
      ).toMap(),
    );
  });

  group('iOS', () {
    final key = SyncSecretKey(server, 'default');
    late _Keychain keychain;
    setUp(() => keychain = _Keychain()..install());

    test(
      'the Keychain entry stays on this phone, under its own name',
      () async {
        final store = OsSyncSecretStore(isIOS: true);
        await store.write(key, 'synthetic-tokens');
        await store.write(key, 'synthetic-tokens-2');
        expect(await store.read(key), 'synthetic-tokens-2');
        expect(keychain.entries, {
          'alkion_sync_v1': {key.storageKey: 'synthetic-tokens-2'},
        });
        await store.delete(key);
        expect(await store.read(key), isNull);
        await store.delete(key);
        for (final options in keychain.options) {
          expect(options['accountName'], 'alkion_sync_v1');
          expect(options['accessibility'], 'first_unlock_this_device');
          expect(options['synchronizable'], 'false');
          expect(options['useSecureEnclave'], 'false');
          expect(options, isNot(contains('groupId')));
        }
      },
    );

    test(
      'A5: what the Keychain refuses is unavailable, with no detail',
      () async {
        final store = OsSyncSecretStore(isIOS: true);
        for (final refusal in [
          PlatformException(
            code: 'Unexpected security result code',
            message: 'Code: -34018, Message: private-detail',
            details: -34018,
          ),
          MissingPluginException('private-detail'),
        ]) {
          keychain.refusal = refusal;
          for (final operation in <Future<Object?> Function()>[
            () => store.read(key),
            () => store.write(key, 'synthetic-tokens'),
            () => store.delete(key),
          ]) {
            await expectLater(
              operation(),
              throwsA(
                isA<SyncSecretStoreUnavailable>().having(
                  (e) => '$e',
                  'text',
                  'Sync secure storage unavailable',
                ),
              ),
            );
          }
        }
        expect(keychain.entries, isEmpty);
      },
    );

    test(
      'A4: an earlier installation loses its sign-ins, and only those',
      () async {
        keychain.entries
          ..['alkion_sync_v1'] = {key.storageKey: 'earlier', 'other': 'earlier'}
          ..['another_name'] = {key.storageKey: 'kept'};
        await OsSyncSecretStore(isIOS: true).forgetEarlierInstallation();
        expect(keychain.entries, {
          'another_name': {key.storageKey: 'kept'},
        });
        expect(keychain.methods, ['deleteAll']);
      },
    );

    testWidgets(
      'A4: a Keychain that refuses or hangs does not hold the start',
      (tester) async {
        final store = OsSyncSecretStore(isIOS: true);
        keychain.refusal = PlatformException(code: 'private-detail');
        await store.forgetEarlierInstallation();

        keychain
          ..refusal = null
          ..hang = Completer<void>();
        var started = false;
        unawaited(
          store.forgetEarlierInstallation().then((_) => started = true),
        );
        await tester.pump(const Duration(seconds: 2));
        expect(started, isFalse);
        await tester.pump(const Duration(seconds: 1));
        expect(started, isTrue);
        // Its late answer, here a failure, disturbs nothing.
        keychain.refusal = PlatformException(code: 'private-detail');
        keychain.hang!.complete();
        await tester.pump();
        debugDefaultTargetPlatformOverride = null;
      },
    );

    test('elsewhere nothing is forgotten', () async {
      await OsSyncSecretStore(isIOS: false).forgetEarlierInstallation();
      expect(keychain.methods, isEmpty);
    });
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

/// The Keychain behind the plugin's own channel, so the options that reach it
/// are the real ones: name, then key, then value.
final class _Keychain {
  final entries = <String, Map<String, String>>{};
  final options = <Map<Object?, Object?>>[];
  final methods = <String>[];
  Exception? refusal;
  Completer<void>? hang;

  void install() {
    const channel = MethodChannel(
      'plugins.it_nomads.com/flutter_secure_storage',
    );
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          ..setMockMethodCallHandler(channel, _answer);
    // The plugin picks its options by the platform Flutter reports.
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(channel, null);
    });
  }

  Future<Object?> _answer(MethodCall call) async {
    final arguments = call.arguments as Map<Object?, Object?>;
    final options = arguments['options']! as Map<Object?, Object?>;
    methods.add(call.method);
    this.options.add(options);
    await hang?.future;
    if (refusal case final refusal?) throw refusal;
    final name = options['accountName']! as String;
    final key = arguments['key'] as String?;
    switch (call.method) {
      case 'read':
        return entries[name]?[key];
      case 'write':
        (entries[name] ??= {})[key!] = arguments['value']! as String;
      case 'delete':
        entries[name]?.remove(key);
      case 'deleteAll':
        entries.remove(name);
      default:
        throw MissingPluginException();
    }
    return null;
  }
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
