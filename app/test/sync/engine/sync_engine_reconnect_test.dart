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

  /// The epoch recorded with the server-written copy of a muscle's record.
  Future<String?> epochOf(Phone phone, String muscle) async {
    final id = (await phone.targetOf(muscle))!['id'] as String;
    final copy = await phone.storage.read(
      (sync) =>
          sync.serverCopyOf(SyncLocalRecord(SyncLocalKind.muscleTarget, id)),
    );
    return copy!.epoch;
  }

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

    test('E-A21 takes the server\'s copy of the same epoch whatever the edit '
        'times say: an edit that was made earlier and arrived later is not '
        'sent over (last arrival wins)', () async {
      final server = await serve(policy: SyncPolicy.lastArrival);
      final b = await phone(server);
      final key = 'exercises/${wire('chest')}';
      final t0 = DateTime.utc(2026, 12, 1, 8);
      final v1 = await b.serverPut(
        ex,
        wire('chest'),
        targetBody('chest', 10),
        editedAt: t0,
      );
      // One phone edits late in the day and syncs at once.
      await b.serverPut(
        ex,
        wire('chest'),
        targetBody('chest', 12),
        baseVersion: v1.record!.version,
        editedAt: t0.add(const Duration(hours: 12)),
      );
      // This phone downloads that copy, and a backup of it is taken.
      expect((await b.synced()).downloaded, 1);
      expect(await epochOf(b, 'chest'), server.epoch);
      // Another phone edited in the morning, offline, and syncs only now:
      // the server takes it and stores its earlier edit time.
      final late = await b.serverPut(
        ex,
        wire('chest'),
        targetBody('chest', 11),
        baseVersion: v1.record!.version,
        editedAt: t0.add(const Duration(hours: 2)),
      );
      expect(late.result, 'applied');
      final held = (await b.serverRecords())[key]!;
      expect(held.editedAt, '2026-12-01T10:00:00.000Z');

      await b.forgetSyncState();
      final result = await b.synced();
      expect(
        [result.firstConnection, result.sent, result.downloaded],
        [true, 0, 1],
      );
      expect(b.api.pushes, isEmpty);
      expect((await b.targetOf('chest'))!['target_sets'], 11);
      expect((await b.serverRecords())[key]!.version, held.version);
      expect(await b.marks(), isEmpty);
      expect(await b.drift(), isEmpty);
    });

    for (final policy in SyncPolicy.values) {
      test('E-A21 E11 never takes a delete the server made in the same '
          'epoch over a live record: the copy is kept aside and a restore '
          'is sent (${policy.name})', () async {
        final server = await serve(policy: policy);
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
          expect(await p.marks(), isEmpty);
          expect(await p.drift(), isEmpty);
        }
      });

      test('E-A21 E11 a live record the server deleted in the same epoch '
          'stays on the phone when the server refuses the restore '
          '(${policy.name})', () async {
        final server = await serve(policy: policy);
        final a = await phone(server);
        final chest = await a.target('chest', 10);
        await a.synced();
        final b = await phone(server);
        await b.synced();
        await later();
        await a.deleteTarget(chest);
        await a.synced();

        await b.forgetSyncState();
        b.api.reject[wire('chest')] = {'reason': 'not_allowed'};
        final result = await b.synced();
        final sent = b.api.pushes.single.single;
        expect([sent['kind'], sent['base_version']], ['restore', null]);
        expect([result.rejected, result.downloaded], [1, 0]);
        final marks = [
          'rejected exercises/${wire('chest')} not_allowed',
          'keptAside exercises/${wire('chest')} localWork',
        ];
        expect(await b.marks(), marks);
        expect((await b.targetOf('chest'))!['deleted'], 0);
        expect((await b.targetOf('chest'))!['target_sets'], 10);

        // Nothing moves on later cycles: the record stays live on the phone
        // and deleted on the server until the user decides.
        final pushes = b.api.pushes.length;
        await b.synced();
        expect(b.api.pushes, hasLength(pushes));
        expect((await b.targetOf('chest'))!['deleted'], 0);
        expect(await b.drift(marks: marks), isEmpty);
        expect(
          (await b.serverRecords())['exercises/${wire('chest')}']!.deleted,
          isTrue,
        );
      });
    }

    test('E-A21 a copy applied before the epoch was recorded follows the '
        'edit times and never takes a delete: the server may have gone '
        'back', () async {
      final server = await serve();
      final a = await phone(server);
      final chest = await a.target('chest', 10);
      final arms = await a.target('arms', 4);
      await a.synced();
      final b = await phone(server);
      b.withoutEpoch = true;
      b.restart();
      expect((await b.synced()).downloaded, 2);
      expect(await epochOf(b, 'chest'), isNull);
      await later();
      await a.editTarget(arms, {'target_sets': 5});
      await a.deleteTarget(chest);
      await a.synced();

      await b.forgetSyncState();
      final result = await b.synced();
      // The later edit applies; the delete does not, and the live record
      // goes as `restore` for the server to decide.
      final sent = b.api.pushes.single.single;
      expect(
        [sent['id'], sent['kind'], sent['base_version']],
        [wire('chest'), 'restore', null],
      );
      expect([result.applied, result.downloaded], [1, 1]);
      expect((await b.targetOf('arms'))!['target_sets'], 5);
      expect((await b.targetOf('chest'))!['deleted'], 0);
      await a.synced();
      expect((await a.targetOf('chest'))!['deleted'], 0);
      for (final p in [a, b]) {
        expect(await p.drift(), isEmpty);
      }
    });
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

  group('the same content', () {
    test('E-A21 a list its format calls unordered is compared by its '
        'entries: the same record with the list in another sequence is '
        'matched on a first connection, and nothing is sent or '
        'written', () async {
      for (final unordered in [true, false]) {
        final a = await phone(await serve());
        final log = await a.log('2026-12-01', a: '60', b: '8');
        if (unordered) a.format<LogFormat>().unordered = 'sets';
        final body = (await a.built(SyncLocalKind.bodyweight, log))!.body;
        final held = await a.serverPut(wo, log, {
          ...body,
          'sets': (body['sets']! as List).reversed.toList(),
        });

        final result = await a.synced();
        expect(result.firstConnection, isTrue);
        expect(await a.rows('bodyweight_logs'), hasLength(1));
        if (unordered) {
          expect([result.sent, result.downloaded, result.keptAside], [0, 0, 0]);
          expect(a.api.pushes, isEmpty);
          expect((await a.state(wo, log))!.serverVersion, held.record!.version);
          expect(await a.drift(), isEmpty);
        } else {
          // The sequence is content: the phone's record is its own work,
          // and the server decides.
          expect(result.sent, 1);
        }
      }
    });
  });

  group('a first meeting', () {
    test('E-A21 the same content on both sides is recorded as held by the '
        'server; a later download keeps that, an epoch change forgets '
        'it', () async {
      final server = await serve();
      final a = await phone(server);
      final chest = await a.target('chest', 10);
      await a.synced();
      final b = await phone(server);
      final mine = await b.target('chest', 10);
      final own = await b.storage.read(
        (sync) =>
            sync.revisionsOf(SyncLocalRecord(SyncLocalKind.muscleTarget, mine)),
      );
      await b.synced();
      expect(b.api.pushes, isEmpty);
      expect((await b.state(ex, wire('chest')))!.matched, own);
      // So are the revisions of a change the server answered applied.
      final sent = await a.storage.read(
        (sync) => sync.revisionsOf(
          SyncLocalRecord(SyncLocalKind.muscleTarget, chest),
        ),
      );
      expect((await a.state(ex, wire('chest')))!.matched, sent);

      await later();
      await a.editTarget(chest, {'target_sets': 12});
      await a.synced();
      expect((await b.synced()).downloaded, 1);
      final state = (await b.state(ex, wire('chest')))!;
      expect(state.matched, own);
      expect(state.settled, isNot(own));

      await later();
      await a.editTarget(chest, {'target_sets': 13});
      await a.synced();
      final edited = await a.storage.read(
        (sync) => sync.revisionsOf(
          SyncLocalRecord(SyncLocalKind.muscleTarget, chest),
        ),
      );
      expect((await a.state(ex, wire('chest')))!.matched, edited);

      // An epoch change forgets what the server held: it may hold it no
      // more. The phone that still holds the record sends it again.
      server.reset();
      expect((await b.sync()).ok, isTrue);
      expect((await b.state(ex, wire('chest')))!.matched, isNot(own));
    });
  });

  group('an account used before', () {
    test('E-A22 what another server wrote meanwhile is this phone\'s data '
        'for the first one: its records are sent there with their edit '
        'times and none stays kept aside', () async {
      final one = await serve();
      final two = await serve();
      final p = await phone(one);
      await p.target('chest', 10);
      await p.synced();
      await later();
      // The second server holds a later chest and a record of its own.
      final q = await phone(two);
      await q.target('chest', 12);
      await q.target('arms', 4);
      await q.synced();
      final other = await q.serverRecords();

      // Connected to the second server: it rewrites chest and brings arms.
      p.restart(to: two);
      expect((await p.sync()).pause, SyncPauseReason.mergeQuestion);
      await p.engine.answerMerge(SyncMergeAnswer.merge);
      final merged = await p.synced();
      expect([merged.superseded, merged.downloaded], [1, 2]);
      expect((await p.targetOf('chest'))!['target_sets'], 12);
      // Meanwhile another phone edits chest on the first server.
      await later();
      final r = await phone(one);
      await r.synced();
      await r.editTarget((await r.targetOf('chest'))!['id'] as String, {
        'target_sets': 13,
      });
      await r.synced();

      // Back to the first server: not a first connection.
      p.restart(to: one);
      final result = await p.synced();
      expect(result.firstConnection, isFalse);
      final sent = {
        for (final push in p.api.pushes)
          for (final change in push) change['id']: change,
      };
      expect(sent.keys, unorderedEquals([wire('chest'), wire('arms')]));
      expect(sent[wire('arms')]!['base_version'], isNull);
      expect(sent[wire('chest')]!['base_version'], isNotNull);
      for (final id in sent.keys) {
        expect(
          sent[id]!['edited_at'],
          other['exercises/$id']!.editedAt,
          reason: '$id',
        );
      }
      expect(await p.keptAside(), isEmpty);
      expect(await p.marks(), isEmpty);
      expect(await p.drift(), isEmpty);
      await r.synced();
      expect(await r.drift(), isEmpty);
      expect(await p.snapshot(), await r.snapshot());
      expect((await p.targetOf('arms'))!['target_sets'], 4);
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

  group('a record deleted on the phone', () {
    for (final policy in SyncPolicy.values) {
      test('E-A21 E11 a first connection sends no delete over a live server '
          'record with a derived ID: the phone takes the server\'s, and a '
          'delete made afterwards still deletes (${policy.name})', () async {
        final server = await serve(policy: policy);
        final a = await phone(server);
        final chest = await a.target('chest', 10);
        await a.synced();
        // This phone once had the same goal and removed it.
        final b = await phone(server);
        final mine = await b.target('chest', 12);
        await later();
        await b.deleteTarget(mine);

        final result = await b.synced();
        expect(b.api.pushes, isEmpty);
        expect(
          [result.firstConnection, result.sent, result.downloaded],
          [true, 0, 1],
        );
        final now = (await b.targetOf('chest'))!;
        expect([now['deleted'], now['target_sets']], [0, 10]);
        await a.synced();
        expect((await a.row('muscle_targets', chest))!['deleted'], 0);
        for (final p in [a, b]) {
          expect(await p.marks(), isEmpty);
          expect(await p.drift(), isEmpty);
        }

        // E-A19: a delete of the record now met names its base and deletes.
        await later();
        await b.deleteTarget(now['id'] as String);
        await b.synced();
        final sent = b.api.pushes.single.single;
        expect(sent['kind'], 'delete');
        expect(sent['base_version'], isNotNull);
        await a.synced();
        expect((await a.row('muscle_targets', chest))!['deleted'], 1);
        for (final p in [a, b]) {
          expect(await p.drift(), isEmpty);
        }
      });

      test('E-A21 E11 a restored backup sends no delete over a live server '
          'record with a random ID (${policy.name})', () async {
        final server = await serve(policy: policy);
        final a = await phone(server);
        final log = await a.log('2026-12-01', a: '80');
        await a.synced();
        final b = await phone(server);
        await b.synced();
        await later();
        await b.deleteLog(log);

        await b.forgetSyncState();
        final result = await b.synced();
        expect(b.api.pushes, isEmpty);
        expect([result.sent, result.downloaded], [0, 1]);
        expect((await b.row('bodyweight_logs', log))!['deleted'], 0);
        await a.synced();
        expect((await a.row('bodyweight_logs', log))!['deleted'], 0);
        for (final p in [a, b]) {
          expect(await p.marks(), isEmpty);
          expect(await p.drift(), isEmpty);
        }
      });

      test('E-A23 after an epoch change a delete never sent does not go out '
          'over the record another phone sent live (${policy.name})', () async {
        final server = await serve(policy: policy);
        final a = await phone(server);
        final chest = await a.target('chest', 10);
        await a.synced();
        final b = await phone(server);
        await b.synced();
        await later();
        await b.deleteTarget((await b.targetOf('chest'))!['id'] as String);

        server.reset();
        await a.synced();
        final result = await b.synced();
        expect(b.api.pushes, isEmpty);
        expect([result.firstConnection, result.downloaded], [true, 1]);
        expect((await b.targetOf('chest'))!['deleted'], 0);
        await a.synced();
        expect((await a.row('muscle_targets', chest))!['deleted'], 0);
        for (final p in [a, b]) {
          expect(await p.marks(), isEmpty);
          expect(await p.drift(), isEmpty);
        }
      });
    }

    test('E-A21 E11 while the server\'s live copy cannot apply it waits '
        'aside, and still no delete is frozen', () async {
      final server = await serve();
      final a = await phone(server);
      final chest = await a.target('chest', 10);
      await a.synced();
      final b = await phone(server);
      final mine = await b.target('chest', 12);
      await later();
      await b.deleteTarget(mine);
      b.busy = (local) => local.kind == SyncLocalKind.muscleTarget;

      final waiting = await b.synced();
      expect([waiting.sent, waiting.keptAside], [0, 1]);
      expect(await b.changes(), isEmpty);
      expect((await b.targetOf('chest'))!['deleted'], 1);

      b.busy = null;
      final result = await b.synced();
      expect(b.api.pushes, isEmpty);
      expect(result.downloaded, 1);
      expect((await b.targetOf('chest'))!['deleted'], 0);
      await a.synced();
      expect((await a.row('muscle_targets', chest))!['deleted'], 0);
      for (final p in [a, b]) {
        expect(await p.marks(), isEmpty);
        expect(await p.drift(), isEmpty);
      }
    });

    test('a deleted record the server does not hold still goes out as a '
        'delete without a base (protocol 8.2)', () async {
      final b = await phone(await serve());
      final mine = await b.target('chest', 12);
      await later();
      await b.deleteTarget(mine);

      final result = await b.synced();
      final sent = b.api.pushes.single.single;
      expect([sent['kind'], sent['base_version']], ['delete', null]);
      expect(result.applied, 1);
      expect(
        (await b.serverRecords())['exercises/${wire('chest')}']!.deleted,
        isTrue,
      );
      expect(await b.drift(), isEmpty);
    });
  });
}
