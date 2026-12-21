import 'package:alkion/sync/engine/sync_engine.dart';
import 'package:alkion/sync/engine/sync_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../tool/sync_reference/reference_server.dart';
import 'engine_support.dart';

// Sync engine plan C2: what a phone does when it meets a server anew while
// it already holds records a server wrote: a restored backup, another
// server, a new epoch. Stand-in formats over real stores, against the
// reference server.

void main() {
  final phones = <Phone>[];
  final servers = <ReferenceServer>[];

  Future<ReferenceServer> serve({SyncPolicy policy = SyncPolicy.merge}) async {
    final server = await ReferenceServer.start(policy: policy);
    servers.add(server);
    return server;
  }

  Future<Phone> phone(ReferenceServer server) async {
    final phone = await Phone.open(server);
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

  Future<String> editTime(Phone phone, String key) async =>
      (await phone.serverRecords())[key]!.editedAt;

  group('a restored backup', () {
    for (final policy in SyncPolicy.values) {
      test('E-A21 takes what the server changed meanwhile, sends nothing and '
          'marks nothing (${policy.name})', () async {
        final server = await serve(policy: policy);
        final a = await phone(server);
        final chest = await a.target('chest', 10, note: 'bar');
        await a.target('back', 8);
        final log = await a.log('2026-12-01', exercise: chest, a: '60');
        await a.synced();
        // This phone only ever downloaded the three records.
        final b = await phone(server);
        expect((await b.synced()).downloaded, 3);
        await later();
        await a.editTarget(chest, {'target_sets': 11});
        await a.editLog(log, {'weight_kg': '61'});
        await a.synced();
        final held = await a.serverRecords();

        // The backup comes back: the records and their history, no sync
        // state.
        await b.forgetSyncState();
        expect((await b.engine.status()).unread, 3);
        final result = await b.synced();
        expect(
          [
            result.firstConnection,
            result.sent,
            result.downloaded,
            result.keptAside,
          ],
          [true, 0, 2, 0],
        );
        expect(b.api.pushes, isEmpty);
        expect((await b.targetOf('chest'))!['target_sets'], 11);
        expect((await b.row('bodyweight_logs', log))!['weight_kg'], '61');
        expect(await b.marks(), isEmpty);
        expect((await b.engine.status()).unread, 0);
        expect(await b.drift(), isEmpty);
        expect(await b.snapshot(), await a.snapshot());
        expect(
          {for (final r in (await a.serverRecords()).values) r.version},
          {for (final r in held.values) r.version},
        );
      });
    }

    test('E-A21 does not send its earlier copy while the server\'s newer one '
        'waits for a record in use (last arrival wins)', () async {
      final server = await serve(policy: SyncPolicy.lastArrival);
      final a = await phone(server);
      final chest = await a.target('chest', 10);
      await a.synced();
      final b = await phone(server);
      await b.synced();
      await later();
      await a.editTarget(chest, {'target_sets': 11});
      await a.synced();

      await b.forgetSyncState();
      b.busy = (local) => local.kind == SyncLocalKind.muscleTarget;
      final waiting = await b.synced();
      expect([waiting.sent, waiting.downloaded, waiting.keptAside], [0, 0, 1]);
      expect(b.api.pushes, isEmpty);
      expect(
        (await b.serverRecords())['exercises/${wire('chest')}']!
            .body['target_sets'],
        11,
      );
      b.busy = null;
      expect((await b.synced()).downloaded, 1);
      expect((await b.targetOf('chest'))!['target_sets'], 11);
      expect(await b.drift(), isEmpty);
    });

    test(
      'E-A21 never takes a delete from its first connection: a record '
      'live in the backup and deleted on the server goes as restore',
      () async {
        final server = await serve();
        final a = await phone(server);
        final chest = await a.target('chest', 10);
        await a.synced();
        final b = await phone(server);
        await b.synced();
        await later();
        await a.deleteTarget(chest);
        await a.synced();

        await b.forgetSyncState();
        final result = await b.synced();
        final sent = b.api.pushes.single.single;
        expect([sent['kind'], sent['base_version']], ['restore', null]);
        expect([result.applied, result.downloaded], [1, 0]);
        expect((await b.targetOf('chest'))!['deleted'], 0);
        await a.synced();
        expect((await a.targetOf('chest'))!['deleted'], 0);
        for (final p in [a, b]) {
          expect(await p.drift(), isEmpty);
        }
      },
    );
  });

  group('another server', () {
    test('E-A21 E-A22 an empty second server receives every record, also '
        'those this phone only downloaded, with their original edit '
        'times', () async {
      final one = await serve();
      final two = await serve();
      final a = await phone(one);
      final chest = await a.target('chest', 10, note: 'bar');
      final gone = await a.target('legs', 6);
      await a.deleteTarget(gone);
      await a.log('2026-12-01', exercise: chest, a: '60');
      await a.synced();
      final b = await phone(one);
      expect((await b.synced()).downloaded, 3);
      final first = await b.serverRecords();
      await later();

      b.restart(to: two);
      // Honest before anything was asked: all three are still to go.
      expect((await b.engine.status()).unread, 3);
      expect((await b.sync()).pause, SyncPauseReason.mergeQuestion);
      await b.engine.answerMerge(SyncMergeAnswer.merge);
      final result = await b.synced();
      expect(
        [result.firstConnection, result.sent, result.applied],
        [true, 3, 3],
      );
      final second = await b.serverRecords();
      expect(second.keys, unorderedEquals(first.keys));
      for (final key in first.keys) {
        expect(second[key]!.editedAt, first[key]!.editedAt, reason: key);
        expect(second[key]!.deleted, first[key]!.deleted, reason: key);
      }
      expect(second['exercises/${wire('legs')}']!.deleted, isTrue);
      expect((await b.engine.status()).unread, 0);
      expect(await b.drift(), isEmpty);
    });

    test('E-A21 a copy downloaded from the first server does not beat newer '
        'content on the second', () async {
      final one = await serve();
      final two = await serve();
      final a = await phone(one);
      await a.target('chest', 11);
      await a.synced();
      await later();
      // Edited later, on the second server.
      final c = await phone(two);
      await c.target('chest', 12);
      await c.synced();
      await later();
      // Written on this phone later still: its own time must not count.
      final b = await phone(one);
      await b.synced();
      final original = await editTime(b, 'exercises/${wire('chest')}');

      b.restart(to: two);
      await b.sync();
      await b.engine.answerMerge(SyncMergeAnswer.merge);
      final result = await b.synced();
      expect(b.api.pushes.single.single['edited_at'], original);
      expect([result.sent, result.superseded], [1, 1]);
      expect((await b.targetOf('chest'))!['target_sets'], 12);
      expect(
        (await b.serverRecords())['exercises/${wire('chest')}']!
            .body['target_sets'],
        12,
      );
      expect(await b.marks(), isEmpty);
      expect(await b.drift(), isEmpty);
    });
  });

  group('a new epoch', () {
    test('E-A23 a copy newer than what the server went back to is sent with '
        'its original edit time and stays', () async {
      final server = await serve();
      final a = await phone(server);
      final chest = await a.target('chest', 10);
      await a.synced();
      final old = await editTime(a, 'exercises/${wire('chest')}');
      await later();
      await a.editTarget(chest, {'target_sets': 11});
      await a.synced();
      final edited = await editTime(a, 'exercises/${wire('chest')}');
      final b = await phone(server);
      await b.synced();

      // The server goes back to its earlier copy, under a new epoch.
      server.reset();
      await b.serverPut(
        ex,
        wire('chest'),
        targetBody('chest', 10),
        editedAt: DateTime.parse(old),
      );
      final result = await b.synced();
      final sent = b.api.pushes.single.single;
      expect(
        [sent['base_version'], sent['kind'], sent['edited_at']],
        [null, 'put', edited],
      );
      expect([result.firstConnection, result.applied], [true, 1]);
      final held = (await b.serverRecords())['exercises/${wire('chest')}']!;
      expect([held.body['target_sets'], held.editedAt], [11, edited]);
      expect((await b.targetOf('chest'))!['target_sets'], 11);
      expect(await b.marks(), isEmpty);
      expect(await b.drift(), isEmpty);
    });

    for (final policy in SyncPolicy.values) {
      test('E-A21 a first connection sends a live record the server holds '
          'deleted as restore, and no delete comes out of it '
          '(${policy.name})', () async {
        final server = await serve(policy: policy);
        final a = await phone(server);
        final chest = await a.target('chest', 10);
        await a.synced();
        await a.deleteTarget(chest);
        await a.synced();
        await later();

        final b = await phone(server);
        await b.target('chest', 12);
        final result = await b.synced();
        final sent = b.api.pushes.single.single;
        expect([sent['kind'], sent['base_version']], ['restore', null]);
        expect([result.firstConnection, result.applied], [true, 1]);
        expect((await b.targetOf('chest'))!['deleted'], 0);
        final held = (await b.serverRecords())['exercises/${wire('chest')}']!;
        expect([held.deleted, held.body['target_sets']], [false, 12]);

        await a.synced();
        final back = (await a.targetOf('chest'))!;
        expect([back['deleted'], back['target_sets']], [0, 12]);
        for (final p in [a, b]) {
          expect(await p.marks(), isEmpty);
          expect(await p.drift(), isEmpty);
        }
        expect(await a.snapshot(), await b.snapshot());
      });

      test('E-A23 after an epoch change a live record the server kept '
          'deleted goes as restore (${policy.name})', () async {
        final server = await serve(policy: policy);
        final a = await phone(server);
        final chest = await a.target('chest', 10);
        await a.synced();
        final b = await phone(server);
        await b.synced();
        await later();
        // Deleted on the other phone; this one never heard of it.
        await a.deleteTarget(chest);
        await a.synced();

        // The epoch changes and the server still holds the record deleted.
        server.reset();
        await a.synced();
        expect(
          (await a.serverRecords())['exercises/${wire('chest')}']!.deleted,
          isTrue,
        );
        await later();

        final result = await b.synced();
        final sent = b.api.pushes.single.single;
        expect([sent['kind'], sent['base_version']], ['restore', null]);
        expect([result.firstConnection, result.applied], [true, 1]);
        expect((await b.targetOf('chest'))!['deleted'], 0);
        await a.synced();
        expect((await a.targetOf('chest'))!['deleted'], 0);
        for (final p in [a, b]) {
          expect(await p.marks(), isEmpty);
          expect(await p.drift(), isEmpty);
        }
      });
    }

    test('E-A23 the copies kept aside go with the old epoch: a version text '
        'the server uses again is fetched, not trusted', () async {
      final server = await serve();
      final b = await phone(server);
      await b.synced();
      await b.serverPut(ex, wire('arms'), targetBody('arms', 4));
      final unknown = await b.serverPut(ex, wire('chest'), {
        ...targetBody('chest', 10),
        'tempo': 'slow',
      });
      await b.synced();
      final kept = (await b.keptAside()).single;
      expect(
        [kept.wireId, kept.reason, kept.serverVersion],
        [wire('chest'), KeptAsideReason.unknownBody, unknown.record!.version],
      );

      // A reset server counts its versions from the start again.
      server.reset();
      await later();
      await b.serverPut(ex, wire('arms'), targetBody('arms', 5));
      final readable = await b.serverPut(
        ex,
        wire('chest'),
        targetBody('chest', 12),
      );
      expect(readable.record!.version, kept.serverVersion);

      final result = await b.synced();
      expect([result.firstConnection, result.downloaded], [true, 2]);
      expect(await b.keptAside(), isEmpty);
      expect((await b.targetOf('chest'))!['target_sets'], 12);
      expect((await b.targetOf('arms'))!['target_sets'], 5);
      expect(await b.marks(), isEmpty);
      expect(await b.drift(), isEmpty);
    });
  });
}
