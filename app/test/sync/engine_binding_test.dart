import 'dart:convert';
import 'dart:io';

import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/sync/adapters/http_sync_api.dart';
import 'package:alkion/sync/connection_record.dart';
import 'package:alkion/sync/core/server_identity.dart';
import 'package:alkion/sync/core/tokens.dart';
import 'package:alkion/sync/core/transport.dart';
import 'package:alkion/sync/engine/sync_engine.dart';
import 'package:alkion/sync/engine_binding.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

// Sync engine plan E-A1: with the build flag off, or with no signed-in
// connection, there is no engine, so nothing can make a request.

void main() {
  final loopback = Loopback();
  late Directory root;
  late LocalStore store;
  late StubServer stub;
  var transports = 0;

  setUp(() async {
    transports = 0;
    root = await Directory.systemTemp.createTemp('alkion-sync-binding-');
    final profile = await AlkionProfile.open(
      supportRoot: Directory('${root.path}/dev.animusstudio.alkion.dev'),
    );
    store = await LocalStore.open(
      profile: profile,
      expectedProfileId: profile.profileId,
    );
    stub = await loopback.serve(
      answer(404, utf8.encode('{"error":"not_found"}')),
    );
  });
  tearDown(() async {
    await store.close();
    await loopback.close();
    await root.delete(recursive: true);
  });

  SyncConnectionRecord connection({bool signedIn = true}) =>
      SyncConnectionRecord(
        identity: ServerIdentity(stub.address, 'server-1'),
        serverName: 'Example',
        method: SyncSignInMethod.none,
        accountId: 'default',
        accountName: '',
        httpWarningShown: true,
        signedIn: signedIn,
      );

  SyncEngineBinding? build({
    required bool enabled,
    required SyncConnectionRecord? connection,
  }) => syncEngineFor(
    database: store,
    connection: connection,
    authorization: const NoSyncAuthorization(),
    formats: const [],
    enabled: enabled,
    transportFor: (address) {
      transports++;
      return SyncTransport(address);
    },
  );

  test('E-A1 no engine without the flag, without a connection or after '
      'Disconnect; none of them opens a transport', () {
    expect(build(enabled: false, connection: connection()), isNull);
    expect(build(enabled: true, connection: null), isNull);
    expect(
      build(enabled: true, connection: connection(signedIn: false)),
      isNull,
    );
    expect(transports, 0);
    expect(stub.requests, isEmpty);
  });

  test('E-A1 a connected profile gets its engine; building it makes no '
      'request, only a cycle does', () async {
    final binding = build(enabled: true, connection: connection())!;
    expect(transports, 1);
    expect(binding.engine.account.accountId, 'default');
    expect(binding.engine.account.serverId, 'server-1');
    expect(binding.engine.account.serverAddress, stub.address.toString());
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(stub.requests, isEmpty);

    final result = await binding.engine.runCycle();
    expect(result.outcome, SyncCycleOutcome.failed);
    expect(result.failure, 'not_found');
    expect(stub.requests, isNotEmpty);
    await binding.close();
  });
}
