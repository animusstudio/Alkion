import 'dart:convert';
import 'dart:io';

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/main.dart';
import 'package:alkion/sync/connection.dart';
import 'package:alkion/sync/connection_record.dart';
import 'package:alkion/sync/core/server_address.dart';
import 'package:alkion/sync/core/server_identity.dart';
import 'package:alkion/sync/core/tokens.dart';
import 'package:flutter_test/flutter_test.dart';

import '../catalog/catalog_fixture.dart';
import 'sign_in_support.dart';

CatalogBundle _bundle() =>
    CatalogBundle.fromJsonString(jsonEncode(syntheticCatalog()));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temporary;
  AlkionRuntime? runtime;
  setUp(() async {
    runtime = null;
    temporary = await Directory.systemTemp.createTemp('alkion-sync-wiring-');
  });
  tearDown(() async {
    await runtime?.close();
    await temporary.delete(recursive: true);
  });

  Directory root() =>
      Directory('${temporary.path}/dev.animusstudio.alkion.dev');

  SyncConnectionRecord record() => SyncConnectionRecord(
    identity: ServerIdentity(
      ServerAddress.parse('http://127.0.0.1:9'),
      'server-1',
    ),
    serverName: 'Wiring server',
    method: SyncSignInMethod.none,
    accountId: 'default',
    accountName: '',
    httpWarningShown: true,
    signedIn: true,
  );

  test('C1: with the flag off (the default) the runtime has no sync '
      'connection', () async {
    runtime = await AlkionRuntime.open(root(), catalogBundle: _bundle());
    expect(runtime!.sync, isNull);
  });

  test('D10: a profile started with a connection keeps it, reads it at '
      'open and calls no server', () async {
    final transports = <ServerAddress>[];
    runtime = await AlkionRuntime.open(
      root(),
      catalogBundle: _bundle(),
      syncRecord: record(),
      syncFactory: (store) => SyncConnectionController(
        secrets: MemorySecretStore(),
        records: LocalSyncConnectionRecords(store),
        transportFor: (origin) {
          transports.add(origin);
          throw StateError('no network at open');
        },
      ),
    );
    final sync = runtime!.sync!;
    for (
      var i = 0;
      i < 200 && sync.phase != SyncConnectionPhase.connected;
      i++
    ) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(sync.phase, SyncConnectionPhase.connected);
    expect(sync.connection!.serverName, 'Wiring server');
    expect(transports, isEmpty);
    expect(
      (await LocalSyncConnectionRecords(runtime!.store).load())!.signedIn,
      isTrue,
    );
  });
}
