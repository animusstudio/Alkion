import 'dart:convert';
import 'dart:typed_data';

import 'package:alkion/data/bodyweight_repository.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/data/records_in_use.dart';
import 'package:alkion/domain/evidence.dart';
import 'package:alkion/domain/local_action.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/sync/engine/body_format.dart';
import 'package:alkion/sync/engine/sync_engine.dart';
import 'package:alkion/sync/engine/sync_storage.dart';
import 'package:alkion/ui/sync/sync_activity.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/sync_reference/reference_server.dart';
import '../sync/bodies/measure_support.dart';
import '../sync/engine/engine_support.dart' hide SettingFormat;
import '../sync/engine/engine_support.dart' as stand_in show SettingFormat;

// Sync engine plan C6: which records the screens mark, read from a real
// engine over real stores against the in-process reference server.

void main() {
  final phones = <Phone>[];
  final servers = <ReferenceServer>[];

  Future<ReferenceServer> serve() async {
    final server = await ReferenceServer.start(policy: SyncPolicy.merge);
    servers.add(server);
    return server;
  }

  Future<Phone> phone(
    ReferenceServer server, {
    List<SyncBodyFormat<LocalTransaction>> Function(LocalStore)? formats,
  }) async {
    final phone = await Phone.open(server, formats: formats ?? standInFormats);
    phones.add(phone);
    return phone;
  }

  tearDown(() async {
    for (final phone in phones) {
      await phone.close();
    }
    for (final server in servers) {
      await server.close();
    }
    phones.clear();
    servers.clear();
  });

  Future<List<SyncRecordNotes>> notes(Phone phone) async =>
      syncRecordNotes(phone.engine, await phone.engine.status());

  Future<List<String>> described(Phone phone) async => [
    for (final record in await notes(phone))
      for (final note in record.notes)
        '${note.kind.name} ${record.local.id} ${note.reason} '
            '${note.serverText}',
  ];

  Future<(Phone, Phone, String)> pair() async {
    final server = await serve();
    final a = await phone(server);
    final chest = await a.target('chest', 10, note: 'bar');
    await a.synced();
    final b = await phone(server);
    await b.synced();
    await later();
    return (a, b, chest);
  }

  test('E-A18 only a record the server changed after a conflict is noted '
      'Changed on your other phone, until Use mine', () async {
    final (a, b, chest) = await pair();
    final theirs = (await b.targetOf('chest'))!['id'] as String;
    await a.editTarget(chest, {'target_sets': 12});
    await later();
    await b.editTarget(theirs, {'target_sets': 14});
    await b.synced();
    expect(await described(b), isEmpty, reason: 'its change was applied');

    final lost = await a.synced();
    expect(lost.superseded, 1);
    expect(await described(a), ['changedElsewhere $chest null null']);

    expect(
      await a.useMine(SyncCollection.exercises, wire('chest')),
      SyncRecordActionOutcome.done,
    );
    expect(
      await described(a),
      isEmpty,
      reason: 'the phone holds its own version again',
    );
    await a.synced();
    await b.synced();
    expect(
      await described(b),
      isEmpty,
      reason: 'a plain download is not a conflict',
    );
  });

  test('E-A7 E-A18 after a rejection, Use the server\'s version shows '
      'Changed on your other phone, and Use mine brings the phone\'s '
      'version back', () async {
    final (a, b, chest) = await pair();
    await b.editTarget((await b.targetOf('chest'))!['id'] as String, {
      'target_sets': 12,
    });
    await b.synced();
    await a.editTarget(chest, {'target_sets': 11});
    a.api.reject[wire('chest')] = {'reason': 'not_allowed'};
    await a.synced();
    expect((await described(a)).first, startsWith('rejected $chest'));

    expect(
      await a.engine.useServerVersion(SyncCollection.exercises, wire('chest')),
      SyncRecordActionOutcome.done,
    );
    expect((await a.row('muscle_targets', chest))!['target_sets'], 12);
    expect(await described(a), ['changedElsewhere $chest null null']);

    expect(
      await a.useMine(SyncCollection.exercises, wire('chest')),
      SyncRecordActionOutcome.done,
    );
    expect((await a.row('muscle_targets', chest))!['target_sets'], 11);
    expect(await described(a), isEmpty);
  });

  test('E-A18 after a copy kept aside, Use the server\'s version over an '
      'unsent edit shows Changed on your other phone until Use mine', () async {
    final (a, b, chest) = await pair();
    await b.editTarget((await b.targetOf('chest'))!['id'] as String, {
      'target_sets': 14,
    });
    await b.synced();
    a.busy = (local) => local.id == chest;
    expect((await a.synced()).keptAside, 1);
    a.busy = null;
    // Edited on the phone; the next cycle has not read it yet.
    await a.editTarget(chest, {'target_sets': 13});
    expect(
      await a.engine.useServerVersion(SyncCollection.exercises, wire('chest')),
      SyncRecordActionOutcome.done,
    );
    expect((await a.row('muscle_targets', chest))!['target_sets'], 14);
    expect(await described(a), ['changedElsewhere $chest null null']);

    expect(
      await a.useMine(SyncCollection.exercises, wire('chest')),
      SyncRecordActionOutcome.done,
    );
    expect((await a.row('muscle_targets', chest))!['target_sets'], 13);
    expect(await described(a), isEmpty);
  });

  test('a server copy over a version the server already took is not '
      'noted', () async {
    final (a, b, chest) = await pair();
    await b.editTarget((await b.targetOf('chest'))!['id'] as String, {
      'target_sets': 15,
    });
    await b.synced();
    expect((await a.synced()).downloaded, 1);
    expect((await a.row('muscle_targets', chest))!['target_sets'], 15);
    expect(await described(a), isEmpty);
  });

  test('E-A18 E-A21 a record equal on both sides when they first met, then '
      'changed elsewhere and downloaded, is not noted: the server already '
      'held the phone\'s version, also after a restored backup', () async {
    final server = await serve();
    final a = await phone(server);
    final chest = await a.target('chest', 10, note: 'bar');
    await a.synced();
    // The same content under the same ID: nothing is sent or written.
    final b = await phone(server);
    final mine = await b.target('chest', 10, note: 'bar');
    final first = await b.synced();
    expect([first.sent, first.downloaded], [0, 0]);
    await later();
    await a.editTarget(chest, {'target_sets': 15});
    await a.synced();
    expect((await b.synced()).downloaded, 1);
    expect((await b.row('muscle_targets', mine))!['target_sets'], 15);
    expect(await described(b), isEmpty);

    // A record this phone made and sent, met again after a restore: the
    // answers that said the server took it are gone with the sync state.
    final back = await a.target('back', 8);
    await a.synced();
    await a.forgetSyncState();
    final again = await a.synced();
    expect([again.sent, again.downloaded], [0, 0]);
    await b.synced();
    await later();
    await b.editTarget((await b.targetOf('back'))!['id'] as String, {
      'target_sets': 9,
    });
    await b.synced();
    expect((await a.synced()).downloaded, 1);
    expect((await a.row('muscle_targets', back))!['target_sets'], 9);
    expect(await described(a), isEmpty);
  });

  test('E-A18 E-A23 a version the server took in an earlier epoch is not '
      'held now: when the server went back and its copy replaces the '
      'phone\'s, the record is noted and Use mine brings it '
      'back', () async {
    final server = await serve();
    final a = await phone(server);
    final chest = await a.target('chest', 10);
    await a.synced();
    await later();
    await a.editTarget(chest, {'target_sets': 12});
    expect((await a.synced()).applied, 1);
    expect(await described(a), isEmpty);

    // The server starts a new epoch from an older state, edited since.
    server.reset();
    await a.serverPut(
      SyncCollection.exercises,
      wire('chest'),
      targetBody('chest', 14),
      editedAt: DateTime.now().add(const Duration(minutes: 1)),
    );
    final result = await a.synced();
    expect(
      [result.firstConnection, result.merged + result.superseded],
      [true, 1],
    );
    expect((await a.row('muscle_targets', chest))!['target_sets'], 14);
    expect(await described(a), ['changedElsewhere $chest null null']);
    expect(
      await a.useMine(SyncCollection.exercises, wire('chest')),
      SyncRecordActionOutcome.done,
    );
    expect((await a.row('muscle_targets', chest))!['target_sets'], 12);
    expect(await described(a), isEmpty);
  });

  test('E-A18 E-A23 a delete the server took in an earlier epoch is noted '
      'when the server went back and its live copy replaces it', () async {
    final server = await serve();
    final a = await phone(server);
    final chest = await a.target('chest', 10);
    await a.synced();
    await later();
    await a.deleteTarget(chest);
    expect((await a.synced()).applied, 1);

    server.reset();
    await a.serverPut(
      SyncCollection.exercises,
      wire('chest'),
      targetBody('chest', 10),
    );
    final result = await a.synced();
    expect([result.firstConnection, result.downloaded], [true, 1]);
    expect(a.api.pushes.last.single['kind'], 'delete');
    expect((await a.row('muscle_targets', chest))!['deleted'], 0);
    expect(await described(a), ['changedElsewhere $chest null null']);
  });

  test('E-A18 the note goes once another server version replaced the one '
      'that replaced the phone\'s: restoring would undo a later edit made '
      'elsewhere', () async {
    final (a, b, chest) = await pair();
    final theirs = (await b.targetOf('chest'))!['id'] as String;
    await a.editTarget(chest, {'target_sets': 12});
    await later();
    await b.editTarget(theirs, {'target_sets': 14});
    await b.synced();
    expect((await a.synced()).superseded, 1);
    expect(await described(a), ['changedElsewhere $chest null null']);

    await later();
    await b.editTarget(theirs, {'target_sets': 15});
    await b.synced();
    expect((await a.synced()).downloaded, 1);
    expect((await a.row('muscle_targets', chest))!['target_sets'], 15);
    expect(await described(a), isEmpty);
  });

  test('E-A7 E-A18 a setting is noted like a record after Use the server\'s '
      'version over a rejected value, and not after a plain '
      'download', () async {
    final server = await serve();
    Future<Phone> settings() =>
        phone(server, formats: (store) => [stand_in.SettingFormat(store)]);
    final a = await settings();
    await a.setting('mode', 'dark');
    await a.synced();
    final b = await settings();
    await b.synced();
    await later();
    await b.setting('mode', 'light');
    await b.synced();
    expect((await a.synced()).downloaded, 1);
    expect(await described(a), isEmpty, reason: 'the server held dark');

    await later();
    await b.setting('mode', 'system');
    await b.synced();
    await a.setting('mode', 'dark');
    a.api.reject['mode'] = {'reason': 'not_allowed'};
    await a.synced();
    expect((await described(a)).first, startsWith('rejected mode'));
    expect(
      await a.engine.useServerVersion(SyncCollection.settings, 'mode'),
      SyncRecordActionOutcome.done,
    );
    expect(await a.settingValue('mode'), 'system');
    expect(await described(a), ['changedElsewhere mode null null']);

    // Another value from elsewhere: the user's own is further back now.
    a.api.reject.clear();
    await later();
    await b.setting('mode', 'light');
    await b.synced();
    expect((await a.synced()).downloaded, 1);
    expect(await described(a), isEmpty);
  });

  test('A3 parts of a record changed on each phone and merged are not noted, '
      'nor is the other phone\'s later correction of what this one '
      'changed', () async {
    final (a, b, chest) = await pair();
    final theirs = (await b.targetOf('chest'))!['id'] as String;
    // The stand-in keeps both parts in one row, so the server's merge
    // replaces the row of each phone; its fields lost nothing here.
    await a.editTarget(chest, {'target_sets': 12});
    await a.synced();
    await b.editTarget(theirs, {'user_id': 'cable'});
    await b.synced();
    await a.synced();
    expect(await described(a), isEmpty);
    await later();
    await b.synced();
    await b.editTarget(theirs, {'target_sets': 15});
    await b.synced();
    expect((await a.synced()).downloaded, 1);
    expect(await described(a), isEmpty);
  });

  test('A7 the note carries what clashed; Keep takes it away for good, and a '
      'later clash is noted again', () async {
    final (a, b, chest) = await pair();
    final theirs = (await b.targetOf('chest'))!['id'] as String;
    Future<void> clash(int mine, int other) async {
      await later();
      await a.editTarget(chest, {'target_sets': mine});
      await later();
      await b.editTarget(theirs, {'target_sets': other});
      await b.synced();
      expect((await a.synced()).superseded, 1);
    }

    await clash(12, 14);
    final note = (await notes(a)).single;
    expect(note.of(SyncNoteKind.changedElsewhere), isNotNull);
    final row = note.clashes!.rows.single;
    expect(
      [
        row.changed,
        row.now.fields['target_sets'],
        row.yours.fields['target_sets'],
      ],
      [
        {'target_sets'},
        14,
        12,
      ],
    );
    final writes = await a.rows('record_revisions');
    expect(
      await a.engine.keepCurrent(note.collection, note.wireId, note.clashes),
      SyncRecordActionOutcome.done,
    );
    expect(await described(a), isEmpty);
    a.restart();
    final full = await a.synced(fullCheck: true);
    expect([full.sent, full.downloaded], [0, 0]);
    expect(await described(a), isEmpty);
    expect(await a.rows('record_revisions'), hasLength(writes.length));
    expect((await a.row('muscle_targets', chest))!['target_sets'], 14);

    await clash(16, 18);
    expect(await described(a), ['changedElsewhere $chest null null']);
  });

  test('E-A7 a rejection carries the server\'s own text', () async {
    final a = await phone(await serve());
    final chest = await a.target('chest', 10);
    a.api.reject[wire('chest')] = {
      'reason': 'not_allowed',
      'detail': 'Read-only account.',
    };
    await a.synced();
    expect(await described(a), [
      'rejected $chest not_allowed Read-only account.',
    ]);
  });

  test('E-A25 a record missing on the server is noted', () async {
    final (a, _, chest) = await pair();
    a.server.forget('exercises', wire('chest'));
    await a.synced(fullCheck: true);
    expect(await described(a), ['missing $chest null null']);
  });

  test('a copy kept aside for a setting key this app does not know is '
      'never shown; a known key is', () async {
    final (a, _, _) = await pair();
    final account = a.engine.account;
    await a.storage.transaction((sync, _) async {
      for (final (wireId, key) in [
        ('s-new', 'future_key'),
        ('s-unit', 'unit'),
      ]) {
        await sync.putRecord(
          account,
          SyncRecordState(
            collection: SyncCollection.settings,
            wireId: wireId,
            local: SyncLocalRecord(SyncLocalKind.setting, key),
          ),
        );
        await sync.keepAside(
          account,
          KeptAsideCopy(
            collection: SyncCollection.settings,
            wireId: wireId,
            serverVersion: 'v1',
            bytes: Uint8List.fromList(utf8.encode('{}')),
            reason: KeptAsideReason.unknownBody,
            keptAt: DateTime.now(),
          ),
        );
      }
    });
    final shown = await notes(a);
    expect([for (final r in shown) r.local.id], ['unit']);
  });

  test('E-A12 a weigh-in open in an editor is not replaced by a download; '
      'its save succeeds and the server decides', () async {
    final server = await serve();
    final a = await phone(server, formats: measure);
    final inUse = RecordsInUse();
    a.busy = (local) =>
        local.kind != SyncLocalKind.setting &&
        inUse.inUse(RecordKind.values.byName(local.kind.name), local.id);
    final mine = await weigh(a.store, '2026-12-01', '72.0');
    await a.synced();
    final b = await phone(server, formats: measure);
    await b.synced();
    final theirs = (await weighRows(b.store, '2026-12-01')).first['id'];

    // The sheet opens on the entry and holds it.
    final open = BodyweightEntry.fromRow(await weighRow(a.store, mine));
    final hold = inUse.hold(RecordKind.bodyweight, mine);
    await reweigh(b.store, theirs as String, '73.0');
    await b.synced();
    final download = await a.synced();
    expect(download.keptAside, 1);
    expect((await weighRow(a.store, mine))['weight_kg'], '72.0');
    expect(
      [for (final r in await notes(a)) r.headline.kind],
      [SyncNoteKind.keptAside],
    );

    // Save, as the sheet does, on the entry it opened with.
    final repo = BodyweightRepository.local(a.store);
    await repo.commitPrepared(
      repo.prepareMeasurement(
        dateIso: open.date,
        selected: open,
        kg: DecimalEvidence(ValueState.valid, '71.5'),
      ),
    );
    hold.release();
    expect((await weighRow(a.store, mine))['weight_kg'], '71.5');
    await a.synced();
    await b.synced();
    expect(
      (await weighRow(a.store, mine))['weight_kg'],
      (await weighRow(b.store, theirs))['weight_kg'],
      reason: 'the server decided, and both phones show its result',
    );
  });
}
