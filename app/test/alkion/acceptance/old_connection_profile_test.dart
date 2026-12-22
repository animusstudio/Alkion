import 'dart:convert';
import 'dart:io';

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/main.dart';
import 'package:alkion/sync/connection.dart';
import 'package:alkion/sync/connection_record.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../catalog/catalog_fixture.dart';
import '../../sync/sign_in_support.dart';

CatalogBundle _bundle() =>
    CatalogBundle.fromJsonString(jsonEncode(syntheticCatalog()));

/// Plan E-A34: a profile that had the retired manual-send connection opens
/// with its data intact and its old tables, and is offered to connect again
/// through the new sign-in. Synthetic rows only.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temporary;
  AlkionRuntime? runtime;
  setUp(() async {
    runtime = null;
    temporary = await Directory.systemTemp.createTemp('alkion-old-conn-');
  });
  tearDown(() async {
    await runtime?.close();
    await temporary.delete(recursive: true);
  });

  Directory root() =>
      Directory('${temporary.path}/dev.animusstudio.alkion.dev');

  Future<AlkionRuntime> open() => AlkionRuntime.open(
    root(),
    catalogBundle: _bundle(),
    // The new connection reads its own record and the in-memory secrets;
    // nothing of the retired connection is read.
    syncFactory: (store) => SyncConnectionController(
      secrets: MemorySecretStore(),
      records: LocalSyncConnectionRecords(store),
    ),
  );

  const oldTables = [
    'animus_remote_attachments',
    'animus_operation_origins',
    'animus_exchange_intents',
    'animus_recovery_archives',
    'animus_response_evidence',
    'animus_recovery_stages',
    'animus_recovery_stage_rows',
    'animus_released_attachments',
    'animus_attachment_release_leases',
  ];

  Future<Map<String, Object?>> snapshot(AlkionRuntime r) async {
    final tables = [
      for (final row in await r.store.getAll(
        "SELECT name FROM sqlite_master WHERE type='table' "
        "AND name LIKE 'animus_%' ORDER BY name",
      ))
        row['name'] as String,
    ];
    return {
      'tables': tables,
      'triggers': [
        for (final row in await r.store.getAll(
          "SELECT name FROM sqlite_master WHERE type='trigger' "
          "AND name LIKE 'animus_%' ORDER BY name",
        ))
          row['name'],
      ],
      'version': (await r.store.getAll('PRAGMA user_version')).single,
      for (final table in [
        ...tables,
        'operations',
        'operation_attempts',
        'local_state',
      ])
        table: await r.store.getAll('SELECT * FROM $table ORDER BY 1,2,3'),
    };
  }

  test('E-A34: a profile that had the old connection opens with its rows and '
      'tables intact and is offered to connect again', () async {
    runtime = await open();
    final first = runtime!;
    final profile = first.store.profileId;
    await first.store.writeTransaction((tx) async {
      // An essential action and its outbox row from before.
      await tx.execute(
        'INSERT INTO operations(profile_id,family,operation_id,target_kind,'
        "target_id,action,semantic_version,base_local_revision,eligibility,"
        'input_bytes,input_hash,result_bytes) '
        "VALUES(?,'bodyweight','op-old-1','bodyweight','bw-old-1','create',1,0,"
        "'awaitingAttachment',x'0102',?,x'0304')",
        [profile, 'h-old-1'],
      );
      await tx.execute(
        'INSERT INTO operation_attempts(profile_id,family,operation_id,'
        'attempt_id,translation_version,request_bytes,request_hash,'
        'binding_bytes,attempted_at) '
        "VALUES(?,'bodyweight','op-old-1','attempt-old-1','1',x'0506',?,x'07',"
        "'2026-12-01T00:00:00Z')",
        [profile, 'r-old-1'],
      );
      // The old connection's own tables and settings.
      await tx.execute(
        'INSERT INTO animus_remote_attachments(profile_id,attachment_id,'
        'binding_bytes,binding_hash,state,revision,created_at) '
        "VALUES(?,'attachment-old-1',x'0809',?,'ready',1,'2026-12-01T00:00:00Z')",
        [profile, 'binding-old-1'],
      );
      await tx.execute(
        'INSERT INTO animus_operation_origins(profile_id,family,operation_id,'
        'attachment_id,operation_generation,created_at) '
        "VALUES(?,'bodyweight','op-old-1','attachment-old-1',?,"
        "'2026-12-01T00:00:00Z')",
        [profile, '00000000-0000-0000-0000-000000000001'],
      );
      for (final key in const [
        'animus.native-workout.attachment/1',
        'animus.native-workout.selection/1/synthetic',
      ]) {
        await tx.execute(
          'INSERT INTO local_state(profile_id,state_kind,state_key,generation,'
          'revision,payload_bytes,status,updated_at) '
          "VALUES(?,'semanticSetting',?,1,1,?,'current','2026-12-01T00:00:00Z')",
          [profile, key, utf8.encode('{"synthetic":true}')],
        );
      }
    });
    final before = await snapshot(first);
    expect(before['tables'], containsAll(oldTables));
    await first.close();
    runtime = null;

    runtime = await open();
    final second = runtime!;
    // Nothing was dropped, rewritten or added: same schema version, same
    // old tables and triggers, byte-identical rows.
    expect(await snapshot(second), before);
    expect(
      (await second.store.getAll(
        "SELECT payload_bytes FROM local_state WHERE state_key='"
        "animus.native-workout.attachment/1'",
      )).single['payload_bytes'],
      utf8.encode('{"synthetic":true}'),
    );
    // Offered to connect again: the new connection has no record and shows
    // the Sign in row; the old attachment is not read as a connection.
    final sync = second.sync!;
    for (var i = 0; i < 50; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(sync.connection, isNull);
    expect(sync.phase, SyncConnectionPhase.disconnected);
    expect(await LocalSyncConnectionRecords(second.store).load(), isNull);
    expect(second.syncHost?.current.value, isNull);
  });
}
