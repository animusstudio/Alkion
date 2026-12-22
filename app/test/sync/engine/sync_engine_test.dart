import 'dart:convert';

import 'package:alkion/sync/engine/canonical_json.dart';
import 'package:alkion/sync/engine/sync_api.dart';
import 'package:alkion/sync/engine/sync_engine.dart';
import 'package:alkion/sync/engine/sync_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../tool/sync_reference/reference_server.dart';
import 'engine_support.dart';

// Sync engine plan C2: the engine core against the reference server, with
// the stand-in body format of engine_support.dart over real stores in
// temporary directories. Test names carry the plan's acceptance IDs.

void main() {
  final phones = <Phone>[];
  final servers = <ReferenceServer>[];

  Future<ReferenceServer> serve({
    SyncPolicy policy = SyncPolicy.merge,
    int maxChanges = 100,
    int maxChangeBytes = 1048576,
    int maxRequestBytes = 4194304,
    int maxFetch = 200,
  }) async {
    final server = await ReferenceServer.start(
      policy: policy,
      maxChanges: maxChanges,
      maxChangeBytes: maxChangeBytes,
      maxRequestBytes: maxRequestBytes,
      maxFetch: maxFetch,
    );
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

  Future<int> count(Phone phone, String table) async =>
      (await phone.store.get('SELECT COUNT(*) AS n FROM $table'))['n'] as int;

  group('first connection', () {
    test('E-A21 an empty server receives everything, deleted records as '
        'deletes, exercises before the workouts that use them', () async {
      final server = await serve();
      final a = await phone(server);
      final chest = await a.target('chest', 10, note: 'bar');
      await a.target('back', 8);
      final gone = await a.target('legs', 6);
      await a.deleteTarget(gone);
      await a.log('2026-12-01', exercise: chest, a: '60', b: '62');

      final result = await a.synced();
      expect(result.firstConnection, isTrue);
      expect(result.fullCheck, isTrue);
      expect([result.sent, result.applied, result.waiting], [4, 4, 0]);
      expect(a.api.pushes, hasLength(2));
      expect({for (final c in a.api.pushes[0]) c['collection']}, {'exercises'});
      expect(
        {for (final c in a.api.pushes[0]) c['id']: c['kind']},
        {wire('chest'): 'put', wire('back'): 'put', wire('legs'): 'delete'},
      );
      final workout = a.api.pushes[1].single;
      expect(workout['collection'], 'workouts');
      expect((workout['body']! as Map)['exercise_id'], wire('chest'));
      expect(workout['base_version'], isNull);

      final held = await a.serverRecords();
      expect(held, hasLength(4));
      expect(held['exercises/${wire('legs')}']!.deleted, isTrue);
      expect(await a.drift(), isEmpty);

      // Nothing is left to do: the next cycle asks for the session and the
      // feed only.
      final calls = a.api.calls.length;
      final again = await a.synced();
      expect(again.firstConnection, isFalse);
      expect(a.api.calls.sublist(calls), ['session', 'feed']);
    });

    test(
      'E-A9 E-A24 a second profile downloads everything through the '
      'server-record path and sees a later change without a restart',
      () async {
        final server = await serve();
        final a = await phone(server);
        final chest = await a.target('chest', 10, note: 'bar');
        await a.target('back', 8);
        final log = await a.log(
          '2026-12-01',
          exercise: chest,
          a: '60',
          b: '62',
        );
        await a.synced();

        final b = await phone(server);
        final result = await b.synced();
        expect([result.downloaded, result.sent, result.keptAside], [3, 0, 0]);
        expect(
          {for (final r in result.records) '${r.collection.name}/${r.wireId}'},
          {
            'exercises/${wire('chest')}',
            'exercises/${wire('back')}',
            'workouts/$log',
          },
        );
        await later();
        expect(b.applied, hasLength(3));
        final theirs = (await b.targetOf('chest'))!;
        expect([theirs['target_sets'], theirs['user_id']], [10, 'bar']);
        final workout = (await b.row('bodyweight_logs', log))!;
        expect(workout['user_id'], theirs['id']);
        expect([workout['weight_kg'], workout['created_at']], ['60', '62']);
        // A record the server brought is no local action: no journal row,
        // and each revision names the server record it came from.
        expect(await count(b, 'operations'), 0);
        expect(await count(b, 'sync_revision_origins'), 3);
        expect(await count(b, 'sync_changes'), 0);
        expect(await b.drift(), isEmpty);

        await a.editTarget(chest, {'target_sets': 12});
        await a.synced();
        b.applied.clear();
        final next = await b.synced();
        expect(next.downloaded, 1);
        await later();
        expect(b.applied.single.wireId, wire('chest'));
        expect(b.applied.single.local.id, theirs['id']);
        expect((await b.targetOf('chest'))!['target_sets'], 12);
        expect(await a.drift(), isEmpty);
        expect(await b.drift(), isEmpty);
      },
    );
  });

  group('frozen changes', () {
    Future<(Phone, String)> lostAnswer() async {
      final a = await phone(await serve());
      final chest = await a.target('chest', 10);
      var lose = true;
      a.api.after = (call) async {
        if (call == 'push' && lose) {
          lose = false;
          throw const SyncApiFailure(SyncApiFailureKind.unreachable);
        }
      };
      final lost = await a.sync();
      expect(lost.outcome, SyncCycleOutcome.unreachable);
      expect(lost.waiting, 1);
      expect((await a.changes()).single.state, SyncChangeState.sent);
      // The server did apply it; only the answer was lost.
      expect(await a.serverRecords(), hasLength(1));
      return (a, chest);
    }

    test('E-A6 a lost answer and a resend create no duplicate', () async {
      final (a, _) = await lostAnswer();
      final frozen = (await a.changes()).single.bytes;
      final again = await a.synced();
      expect([again.sent, again.applied, again.waiting], [1, 1, 0]);
      expect(a.api.pushes, hasLength(2));
      expect(jsonEncode(a.api.pushes[1]), jsonEncode(a.api.pushes[0]));
      expect(utf8.decode(frozen), canonicalJson(a.api.pushes[1].single));
      final held = await a.serverRecords();
      expect(held.values.single.version, 'v1');
      expect((await a.state(ex, wire('chest')))!.serverVersion, 'v1');
      expect(await a.drift(), isEmpty);
    });

    test('E-A6 an edit after a lost answer goes on top of that answer, after '
        'the first change went again unchanged', () async {
      final (a, chest) = await lostAnswer();
      await a.editTarget(chest, {'target_sets': 14});
      final again = await a.synced();
      expect([again.sent, again.applied, again.waiting], [2, 2, 0]);
      expect(a.api.pushes, hasLength(3));
      expect(jsonEncode(a.api.pushes[1]), jsonEncode(a.api.pushes[0]));
      final edit = a.api.pushes[2].single;
      expect(edit['base_version'], 'v1');
      expect((edit['body']! as Map)['target_sets'], 14);
      expect(edit['change_id'], isNot(a.api.pushes[0].single['change_id']));
      final held = (await a.serverRecords()).values.single;
      expect([held.version, held.body['target_sets']], ['v2', 14]);
      expect(
        [for (final c in await a.changes()) c.state],
        [SyncChangeState.answered, SyncChangeState.answered],
      );
      expect(await a.drift(), isEmpty);
    });

    test('E-A2 with the server unreachable local actions complete and go out '
        'at the next successful cycle', () async {
      final a = await phone(await serve());
      var down = true;
      a.api.before = (call) async {
        if (down) throw const SyncApiFailure(SyncApiFailureKind.unreachable);
      };
      final chest = await a.target('chest', 10);
      await a.editTarget(chest, {'target_sets': 11});
      final offline = await a.sync();
      expect(offline.outcome, SyncCycleOutcome.unreachable);
      expect(a.api.calls, ['session']);
      expect((await a.row('muscle_targets', chest))!['target_sets'], 11);
      final status = await a.engine.status();
      expect([status.waiting, status.unread], [0, 1]);
      expect(status.lastSuccessAt, isNull);

      down = false;
      final online = await a.synced();
      expect([online.sent, online.applied], [1, 1]);
      expect((await a.engine.status()).unread, 0);
      expect((await a.engine.status()).lastSuccessAt, isNotNull);
      expect(await a.drift(), isEmpty);
    });
  });

  /// Two profiles on one server, both holding `chest` (10 sets, note
  /// `bar`) and one workout that uses it, with nothing waiting.
  Future<(Phone, Phone, String, String)> pair(SyncPolicy policy) async {
    final server = await serve(policy: policy);
    final a = await phone(server);
    final chest = await a.target('chest', 10, note: 'bar');
    final log = await a.log('2026-12-01', exercise: chest, a: '60', b: '62');
    await a.synced();
    final b = await phone(server);
    await b.synced();
    await later();
    b.applied.clear();
    return (a, b, chest, log);
  }

  Future<String> idOf(Phone phone, String muscle) async =>
      (await phone.targetOf(muscle))!['id'] as String;

  Future<List<String>> marks(Phone phone) => phone.marks();

  group('answers', () {
    test('E-A7 a rejected change keeps the record, is marked with its reason, '
        'is not sent again until edited, and its dependents wait', () async {
      final a = await phone(await serve());
      final chest = await a.target('chest', 10);
      await a.target('back', 8);
      final log = await a.log('2026-12-01', exercise: chest);
      a.api.reject[wire('chest')] = {'reason': 'not_allowed', 'detail': 'No.'};

      final result = await a.synced();
      expect(
        [result.sent, result.applied, result.rejected, result.heldBack],
        [2, 1, 1, 1],
      );
      expect(result.waiting, 1);
      expect((await a.row('muscle_targets', chest))!['target_sets'], 10);
      expect(await marks(a), [
        'rejected exercises/${wire('chest')} not_allowed',
        'heldBack workouts/$log null',
      ]);
      final rejection = (await a.state(ex, wire('chest')))!.rejection!;
      expect(jsonDecode(utf8.decode(rejection.detail!)), {
        'reason': 'not_allowed',
        'detail': 'No.',
      });

      // Rejected is final for those bytes.
      final pushes = a.api.pushes.length;
      final again = await a.synced();
      expect(a.api.pushes, hasLength(pushes));
      expect([again.heldBack, again.waiting], [1, 1]);

      // Edited, it goes again; the server takes it and the dependent follows.
      a.api.reject.clear();
      await a.editTarget(chest, {'target_sets': 11});
      final edited = await a.synced();
      expect([edited.applied, edited.heldBack, edited.waiting], [2, 0, 0]);
      expect(await marks(a), isEmpty);
      expect(await a.drift(), isEmpty);
    });

    test(
      'E-A7 E-A18 Use the server\'s version replaces a rejected record; '
      'Restore my version brings the local one back as a new change',
      () async {
        final (a, b, chest, _) = await pair(SyncPolicy.merge);
        await b.editTarget(await idOf(b, 'chest'), {'target_sets': 12});
        await b.synced();
        await a.editTarget(chest, {'target_sets': 11});
        a.api.reject[wire('chest')] = {'reason': 'not_allowed'};
        final rejected = await a.synced();
        expect([rejected.rejected, rejected.keptAside], [1, 1]);
        expect((await a.row('muscle_targets', chest))!['target_sets'], 11);
        expect(await marks(a), [
          'rejected exercises/${wire('chest')} not_allowed',
          'keptAside exercises/${wire('chest')} localWork',
        ]);

        a.applied.clear();
        expect(
          await a.engine.useServerVersion(ex, wire('chest')),
          SyncRecordActionOutcome.done,
        );
        expect((await a.row('muscle_targets', chest))!['target_sets'], 12);
        expect(await marks(a), isEmpty);
        await later();
        expect(a.applied.single.local.id, chest);
        expect(await a.drift(), isEmpty);

        expect(
          await a.engine.restoreMyVersion(ex, wire('chest')),
          SyncRecordActionOutcome.done,
        );
        expect((await a.row('muscle_targets', chest))!['target_sets'], 11);
        a.api.reject.clear();
        final restored = await a.synced();
        expect([restored.sent, restored.applied], [1, 1]);
        expect(
          (await a.serverRecords())['exercises/${wire('chest')}']!
              .body['target_sets'],
          11,
        );
        expect(await a.drift(), isEmpty);
        expect(
          await a.engine.useServerVersion(ex, newId()),
          SyncRecordActionOutcome.unknownRecord,
        );
      },
    );

    test('E-A17 different parts changed on each side end on both sides '
        '(merging policy)', () async {
      final (a, b, chest, log) = await pair(SyncPolicy.merge);
      final theirs = await idOf(b, 'chest');
      await a.editTarget(chest, {'target_sets': 12});
      await a.editLog(log, {'weight_kg': '65'});
      await later();
      await b.editTarget(theirs, {'user_id': 'cable'});
      await b.editLog(log, {'created_at': '70'});
      expect((await a.synced()).applied, 2);

      final merged = await b.synced();
      expect([merged.sent, merged.merged, merged.downloaded], [2, 2, 2]);
      for (final p in [a, b]) {
        if (p == a) expect((await a.synced()).downloaded, 2);
        final target = (await p.targetOf('chest'))!;
        expect([target['target_sets'], target['user_id']], [12, 'cable']);
        final workout = (await p.row('bodyweight_logs', log))!;
        expect([workout['weight_kg'], workout['created_at']], ['65', '70']);
        expect(await p.drift(), isEmpty);
      }
      expect(await a.snapshot(), await b.snapshot());
    });

    test('E-A18 the same part changed on each side: the server\'s result '
        'shows, and Restore my version sends the local one again', () async {
      final (a, b, chest, _) = await pair(SyncPolicy.merge);
      final theirs = await idOf(b, 'chest');
      await a.editTarget(chest, {'target_sets': 12});
      await later();
      await b.editTarget(theirs, {'target_sets': 14});
      expect((await b.synced()).applied, 1);

      final lost = await a.synced();
      expect([lost.superseded, lost.downloaded, lost.keptAside], [1, 1, 0]);
      expect((await a.row('muscle_targets', chest))!['target_sets'], 14);
      expect(await marks(a), isEmpty);

      await later();
      expect(
        await a.engine.restoreMyVersion(ex, wire('chest')),
        SyncRecordActionOutcome.done,
      );
      expect((await a.row('muscle_targets', chest))!['target_sets'], 12);
      expect((await a.synced()).applied, 1);
      expect((await b.synced()).downloaded, 1);
      expect((await b.row('muscle_targets', theirs))!['target_sets'], 12);
      // The record now holds this phone's own revision.
      expect(
        await a.engine.restoreMyVersion(ex, wire('chest')),
        SyncRecordActionOutcome.nothingToRestore,
      );
      expect(await a.drift(), isEmpty);
      expect(await b.drift(), isEmpty);
    });

    for (final policy in SyncPolicy.values) {
      test('E-A19 a delete against an edit ends deleted on both sides and '
          'restorable (${policy.name})', () async {
        final (a, b, chest, _) = await pair(policy);
        final theirs = await idOf(b, 'chest');
        await a.deleteTarget(chest);
        await later();
        await b.editTarget(theirs, {'target_sets': 14});
        await a.synced();

        final lost = await b.synced();
        expect([lost.superseded, lost.downloaded], [1, 1]);
        expect((await b.row('muscle_targets', theirs))!['deleted'], 1);
        expect(await a.drift(), isEmpty);
        expect(await b.drift(), isEmpty);

        // The edit is still in the history: it comes back as a restore.
        await later();
        expect(
          await b.engine.restoreMyVersion(ex, wire('chest')),
          SyncRecordActionOutcome.done,
        );
        final restored = await b.synced();
        expect(restored.applied, 1);
        expect(b.api.pushes.last.single['kind'], 'restore');
        await a.synced();
        final mine = (await a.row('muscle_targets', chest))!;
        expect([mine['deleted'], mine['target_sets']], [0, 14]);
        expect(await a.snapshot(), await b.snapshot());
      });
    }

    test('E-A21 a duplicate answer hides the local copy in favour of the '
        'server\'s record and leaves it restorable', () async {
      final a = await phone(await serve());
      await a.synced();
      final other = newId();
      await a.serverPut(wo, other, logBody('2026-12-03', a: '80'));
      final mine = await a.log('2026-12-03', a: '80');
      a.api.reject[mine] = {'reason': 'duplicate', 'duplicate_of': other};

      final result = await a.synced();
      expect([result.rejected, result.downloaded], [1, 1]);
      expect((await a.row('bodyweight_logs', mine))!['deleted'], 1);
      expect((await a.row('bodyweight_logs', other))!['deleted'], 0);
      await later();
      expect(
        {for (final r in a.applied) '${r.local.id} ${r.deleted}'},
        {'$mine true', '$other false'},
      );
      expect(await marks(a), ['rejected workouts/$mine duplicate']);
      // The hide and the download are server records, not local actions.
      expect(await count(a, 'sync_revision_origins'), 2);
      expect(await count(a, 'operations'), 1);

      final pushes = a.api.pushes.length;
      await a.synced();
      expect(a.api.pushes, hasLength(pushes));
      expect(
        await a.engine.restoreMyVersion(wo, mine),
        SyncRecordActionOutcome.done,
      );
      expect((await a.row('bodyweight_logs', mine))!['deleted'], 0);
    });

    test('E-A5 a 401 is refreshed once, then pauses with "Sign in again" and '
        'keeps the waiting change; other failures are reported', () async {
      final a = await phone(await serve());
      await a.target('chest', 10);
      a.api.before = (call) async {
        if (call == 'push') {
          throw const SyncApiFailure(SyncApiFailureKind.unauthorized);
        }
      };
      final paused = await a.sync();
      expect(
        [paused.outcome, paused.pause],
        [SyncCycleOutcome.paused, SyncPauseReason.signInAgain],
      );
      expect([a.api.reauthorizations, paused.waiting], [1, 1]);

      // With a refresh that works the request goes again in the same cycle.
      var fail = true;
      a.api.refreshes = true;
      a.api.before = (call) async {
        if (call == 'push' && fail) {
          fail = false;
          throw const SyncApiFailure(SyncApiFailureKind.unauthorized);
        }
      };
      final resumed = await a.synced();
      expect([a.api.reauthorizations, resumed.applied], [2, 1]);
      expect((await a.changes()).single.state, SyncChangeState.answered);

      await a.target('back', 8);
      a.api.before = (call) async {
        if (call == 'feed') {
          throw const SyncApiFailure(
            SyncApiFailureKind.retryLater,
            retryAfter: Duration(seconds: 30),
            message: 'Busy',
          );
        }
      };
      final busy = await a.sync();
      expect(
        [busy.outcome, busy.retryAfter, busy.message, busy.applied],
        [SyncCycleOutcome.retryLater, const Duration(seconds: 30), 'Busy', 1],
      );
      a.api.before = (call) async =>
          throw const SyncApiFailure(SyncApiFailureKind.forbidden);
      expect((await a.sync()).pause, SyncPauseReason.notAllowed);
      a.api.before = null;
      a.api.onSession = (s) => SyncSessionInfo(
        accountId: 'someone-else',
        collections: s.collections,
        limits: s.limits,
        epoch: s.epoch,
      );
      expect((await a.sync()).pause, SyncPauseReason.otherAccount);
    });
  });

  group('session', () {
    SyncSessionInfo only(SyncSessionInfo s, Map<SyncCollection, bool> c) =>
        SyncSessionInfo(
          accountId: s.accountId,
          collections: c,
          limits: s.limits,
          epoch: s.epoch,
        );

    test('E-A8 a collection the session does not name stays local with no '
        'error, and is sent once the session names it', () async {
      final a = await phone(await serve());
      a.api.onSession = (s) => only(s, {ex: true});
      final chest = await a.target('chest', 10);
      final log = await a.log('2026-12-01', exercise: chest);
      final first = await a.synced();
      expect([first.sent, first.waiting], [1, 0]);
      expect(a.api.listings, [ex]);
      expect(await marks(a), isEmpty);
      expect(await a.stateOf(SyncLocalKind.bodyweight, log), isNull);
      expect((await a.serverRecords()).keys, ['exercises/${wire('chest')}']);

      a.api.onSession = null;
      a.api.listings.clear();
      final second = await a.synced();
      expect(
        [second.firstConnection, second.sent, second.applied],
        [false, 1, 1],
      );
      expect(a.api.listings, [wo]);
      expect(await a.drift(), isEmpty);
    });

    test('E-A8 a read-only collection is downloaded and not sent; made '
        'writable, its local edit goes', () async {
      final (a, b, _, _) = await pair(SyncPolicy.merge);
      final c = await phone(a.server);
      c.api.onSession = (s) => only(s, {ex: false});
      expect((await c.synced()).downloaded, 1);
      final theirs = await idOf(c, 'chest');
      await c.editTarget(theirs, {'target_sets': 14});
      final readOnly = await c.synced();
      expect([readOnly.sent, readOnly.waiting], [0, 0]);
      expect(c.api.pushes, isEmpty);

      c.api.onSession = (s) => only(s, {ex: true});
      expect((await c.synced()).applied, 1);
      await b.synced();
      expect((await b.targetOf('chest'))!['target_sets'], 14);
    });

    test('E-A8 no request is over the session\'s limits', () async {
      final server = await serve(maxChanges: 2, maxFetch: 2);
      final a = await phone(server);
      for (var i = 0; i < 5; i++) {
        await a.target('m$i', i);
      }
      expect((await a.synced()).applied, 5);
      expect([for (final p in a.api.pushes) p.length], [2, 2, 1]);
      final b = await phone(server);
      expect((await b.synced()).downloaded, 5);
      expect([for (final f in b.api.fetches) f.length], [2, 2, 1]);

      // The smallest limits a session may name.
      final small = await serve(maxRequestBytes: 65536, maxChangeBytes: 16384);
      final c = await phone(small);
      for (var i = 0; i < 8; i++) {
        await c.target('m$i', i, note: 'x' * 10000);
      }
      await c.target('large', 1, note: 'x' * 20000);
      final result = await c.synced();
      expect([result.sent, result.applied, result.rejected], [8, 8, 1]);
      expect([for (final p in c.api.pushes) p.length], [6, 2]);
      expect(c.api.pushBytes, everyElement(lessThanOrEqualTo(65536)));
      // Over the change limit: rejected here, never sent.
      expect(jsonEncode(c.api.pushes), isNot(contains(wire('large'))));
      final large = 'rejected exercises/${wire('large')} too_large';
      expect(await marks(c), [large]);
      expect(await c.drift(marks: [large]), isEmpty);
    });

    test(
      'E-A3 a record its format does not send appears in no request',
      () async {
        final a = await phone(await serve());
        await a.target('local-draft', 3);
        await a.target('chest', 10);
        expect((await a.synced()).sent, 1);
        expect(jsonEncode(a.api.pushes), isNot(contains('local-draft')));
        expect(await a.serverRecords(), hasLength(1));
        expect(await a.drift(), isEmpty);
      },
    );

    test('E-A22 another server asks once before merging; declining sends '
        'nothing', () async {
      final one = await serve();
      final two = await serve();
      final a = await phone(one);
      await a.target('chest', 10);
      await a.synced();

      a.restart(to: two);
      final asked = await a.sync();
      expect(
        [asked.outcome, asked.pause],
        [SyncCycleOutcome.paused, SyncPauseReason.mergeQuestion],
      );
      await a.engine.answerMerge(SyncMergeAnswer.decline);
      final declined = await a.sync();
      expect(declined.pause, SyncPauseReason.mergeDeclined);
      expect(a.api.calls, isEmpty);
      expect(await a.serverRecords(), isEmpty);

      await a.engine.answerMerge(SyncMergeAnswer.merge);
      final merged = await a.synced();
      expect([merged.firstConnection, merged.applied], [true, 1]);
      expect(await a.serverRecords(), hasLength(1));
      expect((await a.synced()).sent, 0);
      expect(await count(a, 'muscle_targets'), 1);

      // The first server's state was kept: back there, nothing goes again.
      a.restart(to: one);
      final back = await a.synced();
      expect([back.firstConnection, back.sent], [false, 0]);
      expect(a.api.calls, ['session', 'feed']);
    });

    test('E-A23 an epoch change deletes nothing local and the next cycle '
        'merges', () async {
      final server = await serve();
      final a = await phone(server);
      final chest = await a.target('chest', 10);
      await a.log('2026-12-01', exercise: chest);
      await a.synced();
      await a.serverPut(ex, wire('legs'), targetBody('legs', 6));
      await a.synced();
      expect(await count(a, 'muscle_targets'), 2);

      server.reset();
      await a.editTarget(chest, {'target_sets': 12});
      final result = await a.synced();
      expect([result.firstConnection, result.applied], [true, 3]);
      expect(await count(a, 'muscle_targets'), 2);
      expect(await count(a, 'bodyweight_logs'), 1);
      final held = await a.serverRecords();
      expect(held, hasLength(3));
      expect(held['exercises/${wire('chest')}']!.body['target_sets'], 12);
      expect(await a.drift(), isEmpty);
    });

    test('E-A23 an epoch change between two requests of one cycle: the '
        'unanswered change reaches the server once, as a new change', () async {
      final server = await serve();
      final a = await phone(server);
      final chest = await a.target('chest', 10);
      final log = await a.log('2026-12-01', exercise: chest);
      await a.synced();
      await a.editTarget(chest, {'target_sets': 12});
      var once = true;
      a.api.before = (call) async {
        if (call == 'push' && once) {
          once = false;
          server.reset();
        }
      };
      final changed = await a.sync();
      expect(changed.outcome, SyncCycleOutcome.epochChanged);
      expect((await a.changes()).last.state, SyncChangeState.retired);
      expect((await a.row('muscle_targets', chest))!['target_sets'], 12);
      expect((await a.row('bodyweight_logs', log))!['deleted'], 0);
      final account = (await a.accountState())!;
      expect(
        [account.epoch, account.feedCursor, account.firstConnectionDone],
        [server.epoch, null, false],
      );
      expect(await a.serverRecords(), isEmpty);

      final next = await a.synced();
      expect([next.firstConnection, next.applied], [true, 2]);
      final ids = [
        for (final push in a.api.pushes)
          for (final change in push)
            if (change['id'] == wire('chest')) change['change_id'],
      ];
      expect(ids, hasLength(3));
      expect(ids.toSet(), hasLength(3));
      final held = (await a.serverRecords())['exercises/${wire('chest')}']!;
      expect([held.version, held.body['target_sets']], ['v1', 12]);
      expect(await a.drift(), isEmpty);
    });

    test('E-A26 a new engine over the same store resumes without sending '
        'everything again', () async {
      final a = await phone(await serve());
      await a.target('chest', 10);
      await a.synced();
      a.restart();
      final resumed = await a.synced();
      expect(a.api.calls, ['session', 'feed']);
      expect(
        [resumed.firstConnection, resumed.sent, resumed.downloaded],
        [false, 0, 0],
      );
    });

    test('a stored position beyond the history starts the change detection '
        'from the beginning and sends nothing twice', () async {
      final a = await phone(await serve());
      final chest = await a.target('chest', 10);
      await a.target('back', 8);
      await a.synced();
      await a.editTarget(chest, {'target_sets': 12});
      await a.storage.transaction((sync, _) async {
        final own = (await sync.account(a.account))!;
        await sync.putAccount(
          own.copyWith(position: const RevisionPosition(1 << 40, 1 << 40)),
        );
      });
      final result = await a.synced();
      expect([result.sent, result.applied], [1, 1]);
      expect(
        (await a.accountState())!.position,
        await a.storage.read((sync) => sync.latestPosition()),
      );
      expect(await a.drift(), isEmpty);
    });

    test('a second call during a cycle does nothing', () async {
      final a = await phone(await serve());
      await a.target('chest', 10);
      final first = a.sync();
      expect((await a.sync()).outcome, SyncCycleOutcome.busy);
      expect((await first).applied, 1);
    });
  });

  group('downloads', () {
    test('E-A10 a delete on the server hides the record and leaves it '
        'restorable', () async {
      final (a, b, chest, _) = await pair(SyncPolicy.merge);
      final theirs = await idOf(b, 'chest');
      await a.deleteTarget(chest);
      await a.synced();
      final result = await b.synced();
      expect(result.records.single.deleted, isTrue);
      final hidden = (await b.row('muscle_targets', theirs))!;
      expect([hidden['deleted'], hidden['target_sets']], [1, 10]);

      await b.editTarget(theirs, {});
      expect((await b.synced()).applied, 1);
      expect(b.api.pushes.last.single['kind'], 'restore');
      await a.synced();
      expect((await a.row('muscle_targets', chest))!['deleted'], 0);
      expect(await a.snapshot(), await b.snapshot());
    });

    test('E-A10 E-A25 a record missing on the server is kept and marked; '
        'Send everything again restores it there', () async {
      final (a, b, chest, _) = await pair(SyncPolicy.merge);
      a.server.forget('exercises', wire('chest'));
      final checked = await a.synced(fullCheck: true);
      expect([checked.fullCheck, checked.missing], [true, 1]);
      expect((await a.row('muscle_targets', chest))!['deleted'], 0);
      expect(await marks(a), ['missing exercises/${wire('chest')} null']);

      // Not sent again by itself.
      final pushes = a.api.pushes.length;
      final again = await a.synced(fullCheck: true);
      expect(again.missing, 0);
      expect(a.api.pushes, hasLength(pushes));

      await a.engine.sendEverythingAgain();
      final sent = await a.synced();
      expect([sent.firstConnection, sent.sent, sent.applied], [true, 1, 1]);
      expect(a.api.pushes.last.single['base_version'], isNull);
      expect(await marks(a), isEmpty);
      expect(await a.drift(), isEmpty);
      await b.synced();
      expect(await b.drift(), isEmpty);
    });

    test('E-A11 E-A12 a record in use is identical after a download; its '
        'save goes out, the server decides, and the result applies when it '
        'is free', () async {
      final (a, b, _, log) = await pair(SyncPolicy.merge);
      b.busy = (local) => local.id == log;
      await a.editLog(log, {'weight_kg': '65'});
      await a.synced();
      final before = await b.row('bodyweight_logs', log);
      final kept = await b.synced();
      expect([kept.downloaded, kept.keptAside], [0, 1]);
      expect(await b.row('bodyweight_logs', log), before);
      expect(await marks(b), ['keptAside workouts/$log localWork']);

      await later();
      await b.editLog(log, {'created_at': '70'});
      final saved = await b.synced();
      expect([saved.sent, saved.merged, saved.downloaded], [1, 1, 0]);
      final mine = (await b.row('bodyweight_logs', log))!;
      expect([mine['weight_kg'], mine['created_at']], ['60', '70']);

      b.busy = null;
      expect((await b.synced()).downloaded, 1);
      final merged = (await b.row('bodyweight_logs', log))!;
      expect([merged['weight_kg'], merged['created_at']], ['65', '70']);
      expect(await marks(b), isEmpty);
      expect(await b.drift(), isEmpty);
    });

    test('E-A14 a workout that arrives before its exercise applies once the '
        'exercise arrives; the cursor is not stuck', () async {
      final server = await serve();
      final b = await phone(server);
      await b.synced();
      final workout = newId();
      await b.serverPut(
        wo,
        workout,
        logBody('2026-12-02', exercise: wire('chest'), a: '50'),
      );
      final waits = await b.synced();
      expect([waits.downloaded, waits.keptAside], [0, 1]);
      expect(await marks(b), ['keptAside workouts/$workout missingDependency']);
      final calls = b.api.calls.length;
      await b.synced();
      expect(b.api.calls.sublist(calls), ['session', 'feed']);

      await b.serverPut(ex, wire('chest'), targetBody('chest', 10));
      final both = await b.synced();
      expect(both.downloaded, 2);
      expect(await b.keptAside(), isEmpty);
      expect(
        (await b.row('bodyweight_logs', workout))!['user_id'],
        await idOf(b, 'chest'),
      );

      // The same order inside one cycle, one record per page.
      final second = newId();
      await b.serverPut(
        wo,
        second,
        logBody('2026-12-03', exercise: wire('back'), a: '55'),
      );
      await b.serverPut(ex, wire('back'), targetBody('back', 8));
      b.feedLimit = 1;
      b.restart();
      final paged = await b.synced();
      expect([paged.downloaded, paged.keptAside], [2, 1]);
      expect(b.api.calls.where((c) => c == 'feed').length, greaterThan(1));
      expect(await b.keptAside(), isEmpty);
      expect(await b.drift(), isEmpty);
    });

    test('E-A15 a malformed body, an unknown version and a body its format '
        'fails on are kept aside and marked; the rest applies', () async {
      final server = await serve();
      final b = await phone(server);
      await b.synced();
      final bad = newId();
      await b.serverPut(ex, bad, {
        'format': 'stand-in',
        'version': 1,
        'muscle': 5,
      });
      await b.serverPut(ex, wire('arms'), targetBody('arms', 4, version: 2));
      await b.serverPut(ex, wire('core'), targetBody('core', 4));
      await b.serverPut(ex, wire('chest'), targetBody('chest', 10));
      b.format<TargetFormat>().failApply.add(wire('core'));

      final result = await b.synced();
      expect([result.downloaded, result.keptAside], [1, 3]);
      expect(
        {for (final copy in await b.keptAside()) copy.wireId: copy.reason},
        {
          bad: KeptAsideReason.malformedBody,
          wire('arms'): KeptAsideReason.unknownBody,
          wire('core'): KeptAsideReason.malformedBody,
        },
      );
      expect(await count(b, 'muscle_targets'), 1);
      expect((await b.engine.status()).marks, hasLength(3));
      final calls = b.api.calls.length;
      await b.synced();
      expect(b.api.calls.sublist(calls), ['session', 'feed']);
      expect(
        await b.drift(
          marks: [
            'keptAside exercises/$bad malformedBody',
            'keptAside exercises/${wire('arms')} unknownBody',
            'keptAside exercises/${wire('core')} malformedBody',
          ],
        ),
        isEmpty,
      );

      // A new engine the host asks to try the malformed copies again, as
      // after an app update: the one that failed applies.
      b.retryMalformed = true;
      b.restart();
      expect((await b.synced()).downloaded, 1);
      expect(await b.targetOf('core'), isNotNull);
      expect(await b.keptAside(), hasLength(2));
    });

    test('E-A16 an expired cursor reads the feed again with no local '
        'delete; what the feed never delivered is found by the full check, '
        'asked or daily, and fetched by ID', () async {
      final (a, b, _, _) = await pair(SyncPolicy.merge);
      await b.storage.transaction((sync, _) async {
        final own = (await sync.account(b.account))!;
        await sync.putAccount(own.copyWith(feedCursor: 'c.gone.1'));
      });
      await a.target('legs', 6);
      await a.synced();
      b.api.calls.clear();
      final expired = await b.synced();
      expect(expired.downloaded, 1);
      expect(await count(b, 'muscle_targets'), 2);
      expect(await count(b, 'bodyweight_logs'), 1);
      expect(b.api.calls, ['session', 'feed', 'feed']);
      expect((await b.accountState())!.feedCursor, isNot('c.gone.1'));
      expect(await b.drift(), isEmpty);

      b.api.onFeed = (page) =>
          SyncFeedPage(records: const [], cursor: page.cursor, more: page.more);
      await a.target('arms', 4);
      await a.synced();
      expect((await b.synced()).downloaded, 0);
      final asked = await b.synced(fullCheck: true);
      expect([asked.fullCheck, asked.downloaded], [true, 1]);
      expect(b.api.fetches.last, [SyncRecordRef(ex, wire('arms'))]);

      await a.target('core', 4);
      await a.synced();
      expect((await b.synced()).fullCheck, isFalse);
      b.clock = () => DateTime.now().add(const Duration(hours: 25));
      final daily = await b.synced();
      expect([daily.fullCheck, daily.downloaded], [true, 1]);
      expect(await b.drift(), isEmpty);
    });

    test('E-A27 E-A28 the same record made on two profiles is one record on '
        'the server and one on each, and stays editable on both', () async {
      final server = await serve();
      final a = await phone(server);
      final b = await phone(server);
      final mine = await a.target('chest', 10);
      final theirs = await b.target('chest', 10);
      final log = await a.log('2026-12-01', exercise: mine);
      await a.synced();
      final first = await b.synced();
      expect([first.sent, first.downloaded], [0, 1]);
      expect(b.api.pushes, isEmpty);
      expect(await count(b, 'muscle_targets'), 1);
      expect((await b.row('bodyweight_logs', log))!['user_id'], theirs);
      expect(await b.serverRecords(), hasLength(2));

      await b.editTarget(theirs, {'target_sets': 12});
      await b.synced();
      await a.synced();
      expect((await a.row('muscle_targets', mine))!['target_sets'], 12);
      await later();
      await a.editTarget(mine, {'target_sets': 13});
      await a.synced();
      await b.synced();
      expect((await b.row('muscle_targets', theirs))!['target_sets'], 13);

      // Made with other content on a third profile: still one record.
      await later();
      final c = await phone(server);
      final third = await c.target('chest', 20);
      final joined = await c.synced();
      expect([joined.sent, joined.applied, joined.keptAside], [1, 1, 1]);
      expect(await c.keptAside(), isEmpty);
      await a.synced();
      await b.synced();
      for (final p in [a, b, c]) {
        expect(await count(p, 'muscle_targets'), 1);
        expect(await p.drift(), isEmpty);
      }
      expect((await c.row('muscle_targets', third))!['target_sets'], 20);
      expect(await a.snapshot(), await c.snapshot());
      expect(await c.serverRecords(), hasLength(2));
    });

    test('E-A21 data on both sides ends with the union and no delete; a '
        'record already there with the same content is not sent', () async {
      final server = await serve();
      final a = await phone(server);
      await a.target('chest', 10, note: 'bar');
      await a.target('back', 8);
      await a.synced();
      await later();
      final b = await phone(server);
      await b.target('chest', 10, note: 'bar');
      await b.target('back', 9);
      final legs = await b.target('legs', 6);
      await b.log('2026-12-05', exercise: legs);

      final first = await b.synced();
      expect(first.firstConnection, isTrue);
      expect([first.sent, first.applied, first.downloaded], [3, 3, 0]);
      expect({
        for (final push in b.api.pushes)
          for (final c in push) c['id'],
      }, isNot(contains(wire('chest'))));
      expect(await b.keptAside(), isEmpty);
      await a.synced();
      final held = await a.serverRecords();
      expect(held, hasLength(4));
      expect(held.values.where((r) => r.deleted), isEmpty);
      expect(held['exercises/${wire('back')}']!.body['target_sets'], 9);
      for (final p in [a, b]) {
        expect(await count(p, 'muscle_targets'), 3);
        expect(await count(p, 'bodyweight_logs'), 1);
        expect(await p.drift(), isEmpty);
      }
      expect(await a.snapshot(), await b.snapshot());
    });
  });

  group('settings', () {
    Future<Phone> settingsPhone(ReferenceServer server) async {
      final phone = await Phone.open(
        server,
        formats: (store) => [SettingFormat(store)],
      );
      phones.add(phone);
      return phone;
    }

    test('E-A9 a synced setting travels with its history; a device-only '
        'key and an unknown key do not', () async {
      final server = await serve();
      final a = await settingsPhone(server);
      await a.setting('mode', 'dark');
      await a.setting('haptics', true);
      final sent = await a.synced();
      expect([sent.sent, sent.applied], [1, 1]);
      expect((await a.serverRecords()).keys, ['settings/mode']);

      final b = await settingsPhone(server);
      final got = await b.synced();
      expect(got.downloaded, 1);
      expect(await b.settingValue('mode'), 'dark');
      await later();
      expect(b.applied.single.local.kind, SyncLocalKind.setting);
      expect(b.applied.single.local.id, 'mode');
      final history = await b.store.getAll(
        'SELECT origin,server_version FROM sync_setting_revisions',
      );
      expect(history.single['origin'], 'server');
      expect((await b.synced()).sent, 0);
      expect(b.api.pushes, isEmpty);

      await later();
      await a.setting('mode', 'light');
      await a.synced();
      await b.serverPut(SyncCollection.settings, 'future_key', {
        'format': 'stand-in',
        'version': 1,
        'key': 'future_key',
        'value': 1,
      });
      final next = await b.synced();
      expect([next.downloaded, next.keptAside], [1, 1]);
      expect(await b.settingValue('mode'), 'light');

      await later();
      await b.setting('mode', 'dark');
      expect((await b.synced()).applied, 1);
      await a.synced();
      expect(await a.settingValue('mode'), 'dark');
      expect(await a.settingValue('haptics'), true);
    });
  });

  group('status', () {
    test('E-A31 the status counts waiting changes and marks a change that '
        'has waited more than a day', () async {
      final a = await phone(await serve());
      await a.target('chest', 10);
      a.api.before = (call) async {
        if (call == 'push') {
          throw const SyncApiFailure(SyncApiFailureKind.unreachable);
        }
      };
      expect((await a.sync()).outcome, SyncCycleOutcome.unreachable);
      var status = await a.engine.status();
      expect([status.waiting, status.unread, status.marks.length], [1, 0, 0]);
      expect(status.lastSuccessAt, isNull);
      a.clock = () => DateTime.now().add(const Duration(days: 2));
      status = await a.engine.status();
      expect(await marks(a), ['waitingLong exercises/${wire('chest')} null']);
      a.api.before = null;
      await a.synced();
      status = await a.engine.status();
      expect([status.waiting, status.marks.length], [0, 0]);
      expect(status.lastSuccessAt, isNotNull);
    });
  });

  for (final policy in SyncPolicy.values) {
    test('E-A20 E-A24 E-A32 two profiles with work on both sides converge '
        'with no drift (${policy.name})', () async {
      final (a, b, chest, log) = await pair(policy);
      final theirs = await idOf(b, 'chest');
      await a.editTarget(chest, {'target_sets': 11});
      final back = await a.target('back', 8);
      await a.log('2026-12-02', exercise: back, a: '40');
      await a.editLog(log, {'weight_kg': '61'});
      await later();
      await b.editTarget(theirs, {'target_sets': 13, 'user_id': 'cable'});
      await b.target('back', 9);
      final legs = await b.target('legs', 5);
      await b.log('2026-12-03', exercise: legs, a: '90', b: '95');
      await b.deleteLog(log);
      // B, the later editor, is answered first; A arrives last. The engine
      // takes what the server answers and never compares the times itself.
      await b.synced();
      await a.synced();
      await b.synced();
      await a.synced();

      for (final p in [a, b]) {
        expect(await p.drift(), isEmpty);
        expect(await marks(p), isEmpty);
        expect(await count(p, 'muscle_targets'), 3);
        expect(await count(p, 'bodyweight_logs'), 3);
      }
      expect(await a.snapshot(), await b.snapshot());
      final held = await a.serverRecords();
      expect(held, hasLength(6));
      expect(held['workouts/$log']!.deleted, isTrue);
      // Under "last arrival wins" A's older edit stays; under the merging
      // policy B's later one does. The app is the same in both.
      expect(
        held['exercises/${wire('chest')}']!.body['target_sets'],
        policy == SyncPolicy.merge ? 13 : 11,
      );
    });
  }

  group('the base of the next change', () {
    for (final lost in [false, true]) {
      test('protocol 8.2 an edit made while a change is out names the base '
          'of that change, so X, Y and Z end everywhere'
          '${lost ? ' (answer lost and resent)' : ''}', () async {
        final (a, b, _, log) = await pair(SyncPolicy.merge);
        // The other profile changes part Y and syncs first.
        await b.editLog(log, {'created_at': '70'});
        expect((await b.synced()).applied, 1);
        await later();
        // This phone changes part X; while its change is out it edits part
        // Z, before the answer is settled.
        await a.editLog(log, {'weight_kg': '65'});
        a.api.pushes.clear();
        var once = true;
        a.api.after = (call) async {
          if (call != 'push' || !once) return;
          once = false;
          await later();
          await a.editLog(log, {'date': '2026-12-09'});
          if (lost) throw const SyncApiFailure(SyncApiFailureKind.unreachable);
        };
        final first = await a.sync();
        if (lost) {
          expect(first.outcome, SyncCycleOutcome.unreachable);
          expect((await a.changes()).last.state, SyncChangeState.sent);
          expect((await a.synced()).merged, 2);
        } else {
          expect([first.ok, first.merged], [true, 2]);
        }

        final sent = [for (final push in a.api.pushes) ...push];
        expect(sent, hasLength(lost ? 3 : 2));
        if (lost) expect(jsonEncode(sent[1]), jsonEncode(sent[0]));
        // The first answer returned a newer version; the edit made
        // meanwhile still names the base the answered change named.
        final changes = await a.changes();
        final base = changes.last.baseVersion;
        expect(base, isNotNull);
        expect({for (final change in sent) change['base_version']}, {base});
        final answered = jsonDecode(
          utf8.decode(changes[changes.length - 2].answer!),
        );
        expect(((answered as Map)['record'] as Map)['version'], isNot(base));
        expect((sent.last['body']! as Map)['date'], '2026-12-09');

        await b.synced();
        final held = (await a.serverRecords())['workouts/$log']!;
        expect(held.body['date'], '2026-12-09');
        expect(held.body['sets'], [
          {'id': 'a', 'value': '65'},
          {'id': 'b', 'value': '70'},
        ]);
        for (final p in [a, b]) {
          final row = (await p.row('bodyweight_logs', log))!;
          expect(
            [row['weight_kg'], row['created_at'], row['date']],
            ['65', '70', '2026-12-09'],
          );
          expect(await p.drift(), isEmpty);
          expect(await p.keptAside(), isEmpty);
        }
        expect(await a.snapshot(), await b.snapshot());
        expect((await a.state(wo, log))!.serverVersion, held.version);
      });
    }

    test('protocol 8.2 a server record that could not be adopted leaves the '
        'base where it was', () async {
      final (a, b, _, log) = await pair(SyncPolicy.merge);
      b.busy = (local) => local.id == log;
      await a.editLog(log, {'weight_kg': '65'});
      await a.synced();
      await later();
      await b.editLog(log, {'created_at': '70'});
      final base = (await b.state(wo, log))!.serverVersion;
      expect((await b.synced()).merged, 1);
      // Merged on the server, not adopted here: still built on the old base.
      expect((await b.state(wo, log))!.serverVersion, base);
      await later();
      await b.editLog(log, {'date': '2026-12-09'});
      b.api.pushes.clear();
      await b.synced();
      expect(b.api.pushes.single.single['base_version'], base);
      b.busy = null;
      await b.synced();
      await a.synced();
      final row = (await a.row('bodyweight_logs', log))!;
      expect(
        [row['weight_kg'], row['created_at'], row['date']],
        ['65', '70', '2026-12-09'],
      );
      expect(await a.snapshot(), await b.snapshot());
      expect(await b.drift(), isEmpty);
    });
  });

  group('unknown members', () {
    test('protocol 7.8 a body with a member this app does not know is kept '
        'aside like an unknown version, never applied in part, and its '
        'record is not sent while it stays so', () async {
      final (a, b, chest, _) = await pair(SyncPolicy.merge);
      final base = (await a.state(ex, wire('chest')))!.serverVersion;
      // A newer app on the same account adds a member.
      final newer = await a.serverPut(ex, wire('chest'), {
        ...targetBody('chest', 12, note: 'bar'),
        'tempo': 'slow',
      }, baseVersion: base);
      await a.serverPut(ex, wire('back'), targetBody('back', 8));
      final got = await a.synced();
      expect([got.downloaded, got.keptAside], [1, 1]);
      // None of it is applied, not even the member this app knows.
      expect((await a.row('muscle_targets', chest))!['target_sets'], 10);
      expect(await marks(a), [
        'keptAside exercises/${wire('chest')} unknownBody',
      ]);
      expect((await a.state(ex, wire('chest')))!.serverVersion, base);

      // A local edit is frozen and waits: sending it would drop the member.
      await later();
      await a.editTarget(chest, {'user_id': 'cable'});
      a.api.pushes.clear();
      final held = await a.synced();
      expect([held.sent, held.waiting, held.heldBack], [0, 1, 1]);
      expect(a.api.pushes, isEmpty);
      expect(
        (await a.serverRecords())['exercises/${wire('chest')}']!.body['tempo'],
        'slow',
      );

      // The same one level down, with local work on the record: the newer
      // copy is kept for the same reason, and the change still waits.
      final nested = await a.serverPut(ex, wire('chest'), {
        ...targetBody('chest', 13),
        'binding': {'id': 'binding', 'note': 'bar', 'grip': 'wide'},
      }, baseVersion: newer.record!.version);
      final still = await a.synced();
      expect([still.sent, still.keptAside], [0, 1]);
      final kept = (await a.keptAside()).single;
      expect(
        [kept.reason, kept.serverVersion],
        [KeptAsideReason.unknownBody, nested.record!.version],
      );
      expect(a.api.pushes, isEmpty);
      expect((await a.row('muscle_targets', chest))!['user_id'], 'cable');

      // The server holds a body this app can read again: the change goes
      // with the base it was frozen on, and the server decides.
      await a.serverPut(
        ex,
        wire('chest'),
        targetBody('chest', 14, note: 'bar'),
        baseVersion: nested.record!.version,
      );
      expect((await a.synced()).sent, 0);
      final free = await a.synced();
      expect([free.sent, free.merged, free.heldBack], [1, 1, 0]);
      expect(a.api.pushes.single.single['base_version'], base);
      final mine = (await a.row('muscle_targets', chest))!;
      expect([mine['target_sets'], mine['user_id']], [14, 'cable']);
      expect(await marks(a), isEmpty);
      await b.synced();
      expect(await a.drift(), isEmpty);
      expect(await b.drift(), isEmpty);
      expect(await a.snapshot(), await b.snapshot());
    });

    test('protocol 7.8 an answer whose record this app cannot read in full '
        'is not adopted, and the next edit waits', () async {
      final (a, _, chest, _) = await pair(SyncPolicy.merge);
      final base = (await a.state(ex, wire('chest')))!.serverVersion;
      await a.serverPut(ex, wire('chest'), {
        ...targetBody('chest', 10, note: 'bar'),
        'tempo': 'slow',
      }, baseVersion: base);
      // The phone has not seen it; its own change is merged with it.
      a.api.onFeed = (page) =>
          SyncFeedPage(records: const [], cursor: page.cursor, more: page.more);
      await later();
      await a.editTarget(chest, {'user_id': 'cable'});
      final merged = await a.synced();
      expect([merged.merged, merged.downloaded, merged.keptAside], [1, 0, 1]);
      expect((await a.keptAside()).single.reason, KeptAsideReason.unknownBody);
      expect((await a.state(ex, wire('chest')))!.serverVersion, base);
      await a.editTarget(chest, {'target_sets': 11});
      a.api.pushes.clear();
      final held = await a.synced();
      expect([held.sent, held.waiting, held.heldBack], [0, 1, 1]);
      expect(a.api.pushes, isEmpty);
      final server = (await a.serverRecords())['exercises/${wire('chest')}']!;
      expect(
        [server.body['tempo'], (server.body['binding']! as Map)['note']],
        ['slow', 'cable'],
      );
    });
  });

  group('removed parts', () {
    for (final removerFirst in [true, false]) {
      for (final removalLater in [true, false]) {
        test('E-A19 a set removed on one side and edited on the other ends '
            'removed: the removal is ${removalLater ? 'later' : 'earlier'} '
            'and arrives ${removerFirst ? 'first' : 'last'}', () async {
          final (a, b, _, log) = await pair(SyncPolicy.merge);
          Future<void> remove() => a.editLog(log, {'created_at': null});
          Future<void> edit() => b.editLog(log, {'created_at': '70'});
          if (removalLater) {
            await edit();
            await later();
            await remove();
          } else {
            await remove();
            await later();
            await edit();
          }
          final order = removerFirst ? [a, b] : [b, a];
          await order[0].synced();
          await order[1].synced();
          await order[0].synced();
          final held = (await a.serverRecords())['workouts/$log']!;
          expect(held.body['sets'], [
            {'id': 'a', 'value': '60'},
          ]);
          for (final p in [a, b]) {
            expect(
              (await p.row('bodyweight_logs', log))!['created_at'],
              isNull,
            );
            expect(await p.drift(), isEmpty);
          }
          expect(await a.snapshot(), await b.snapshot());
        });
      }
    }
  });
}
