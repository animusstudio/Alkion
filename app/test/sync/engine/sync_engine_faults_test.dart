import 'dart:convert';

import 'package:alkion/sync/engine/clashes.dart';
import 'package:alkion/sync/engine/sync_api.dart';
import 'package:alkion/sync/engine/sync_engine.dart';
import 'package:alkion/sync/engine/sync_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../tool/sync_reference/reference_server.dart';
import 'engine_support.dart';

// Sync engine plan C2: limits a session changes, requests a server refuses,
// formats and stores that fail, and the user's operations beside a cycle.
// Stand-in formats over real stores, against the reference server.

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

  group('limits', () {
    test('E-A8 a change frozen before the session lowered the change limit '
        'and never sent is not sent and is marked, until the record is '
        'edited', () async {
      final a = await phone(await serve());
      await a.synced();
      final large = await a.target('large', 1, note: 'x' * 20000);
      // The app stops after freezing the change, before it goes out.
      a.faults = FaultPlan()..failOn = 'markSent';
      a.restart();
      expect((await a.sync()).ok, isFalse);
      expect(
        [for (final change in await a.changes()) change.state],
        [SyncChangeState.waiting],
      );

      a.faults = null;
      a.restart();
      a.api.onSession = (s) => sessionWith(s, maxChangeBytes: 16384);
      final result = await a.synced();
      expect([result.sent, result.rejected, result.waiting], [0, 1, 0]);
      expect(a.api.pushes, isEmpty);
      final mark = 'rejected exercises/${wire('large')} too_large';
      expect(await a.drift(marks: [mark]), isEmpty);
      expect((await a.synced()).sent, 0);

      await a.editTarget(large, {'user_id': 'short'});
      expect((await a.synced()).applied, 1);
      expect(await a.drift(), isEmpty);
    });

    test('E-A6 E-A8 a change that went out before the session lowered the '
        'change limit goes again with the same bytes and is not marked: the '
        'server may hold it', () async {
      for (final stored in [true, false]) {
        final server = await serve();
        final a = await phone(server);
        await a.synced();
        await a.target('large', 1, note: 'x' * 20000);
        // The request goes out and its answer is lost, or it never arrives.
        if (stored) {
          a.afterCall = (call) async {
            if (call == 'push') {
              throw const SyncApiFailure(SyncApiFailureKind.unreachable);
            }
          };
        } else {
          a.api.before = (call) async {
            if (call == 'push') {
              throw const SyncApiFailure(SyncApiFailureKind.unreachable);
            }
          };
        }
        expect((await a.sync()).outcome, SyncCycleOutcome.unreachable);
        final sent = (await a.changes()).single;
        expect(sent.state, SyncChangeState.sent);
        expect(
          (await a.serverRecords()).keys,
          stored ? [contains(wire('large'))] : isEmpty,
        );

        a.afterCall = null;
        a.api.before = null;
        a.api.pushes.clear();
        a.api.onSession = (s) => sessionWith(s, maxChangeBytes: 16384);
        final result = await a.synced();
        expect(
          [result.sent, result.applied, result.rejected, result.waiting],
          [1, 1, 0, 0],
        );
        expect(a.api.pushes.single.single['change_id'], sent.changeId);
        expect(await a.drift(), isEmpty);
      }
    });

    test('E-A6 E-A8 a lone change the server refuses with 413 is marked only '
        'when it never went out before: one sent earlier is held for this '
        'cycle while the other changes and the feed go on', () async {
      for (final wentOut in [true, false]) {
        final a = await phone(await serve());
        await a.synced();
        final chest = await a.target('chest', 10);
        if (wentOut) {
          // The request never arrives; the change is recorded as sent.
          a.api.before = (call) async {
            if (call == 'push') {
              throw const SyncApiFailure(SyncApiFailureKind.unreachable);
            }
          };
          expect((await a.sync()).outcome, SyncCycleOutcome.unreachable);
          a.api.before = null;
        }
        final change = (await a.changes()).singleOrNull;
        expect(change?.state, wentOut ? SyncChangeState.sent : null);
        // Another change, a workout that names the refused record, and a
        // record to download.
        await a.target('back', 8);
        final log = await a.log('2026-12-01', exercise: chest);
        await a.serverPut(ex, wire('arms'), targetBody('arms', 4));
        a.api.pushes.clear();
        a.api.onPush = (changes) {
          if (changes.any((c) => c['id'] == wire('chest'))) {
            throw const SyncApiFailure(SyncApiFailureKind.tooLarge);
          }
        };

        final refused = await a.sync();
        expect(refused.ok, isTrue);
        expect((await a.targetOf('arms'))!['target_sets'], 4);
        expect(a.api.pushes.last.single['id'], wire('back'));
        if (!wentOut) {
          // Marked: the workout that names it is held back as usual.
          expect(
            [refused.applied, refused.rejected, refused.heldBack],
            [1, 1, 1],
          );
          expect(await a.marks(), [
            'rejected exercises/${wire('chest')} too_large',
            'heldBack workouts/$log null',
          ]);
          continue;
        }
        expect(
          [
            refused.applied,
            refused.rejected,
            refused.heldBack,
            refused.waiting,
          ],
          [1, 0, 2, 2],
        );
        expect(
          (await a.changes({SyncChangeState.sent})).single.changeId,
          change!.changeId,
        );
        expect(await a.marks(), isEmpty);

        // Once the server takes it, it goes with the same bytes, and what
        // waited for it follows.
        a.api.onPush = null;
        a.api.pushes.clear();
        final taken = await a.synced();
        expect([taken.applied, taken.heldBack, taken.waiting], [2, 0, 0]);
        expect(a.api.pushes.first.single['change_id'], change.changeId);
        expect(await a.drift(), isEmpty);
      }
    });

    test('E-A8 a change that fits no request on its own is not sent and is '
        'marked', () async {
      final a = await phone(await serve());
      await a.synced();
      a.api.onSession = (s) => sessionWith(s, maxRequestBytes: 65536);
      await a.target('small', 1);
      // Within the change limit, over the request limit with its envelope.
      await a.target('wide', 1, note: 'x' * 65500);
      final result = await a.synced();
      expect([result.sent, result.applied, result.rejected], [1, 1, 1]);
      expect([for (final p in a.api.pushes) p.length], [1]);
      expect(a.api.pushBytes, everyElement(lessThanOrEqualTo(65536)));
      expect(jsonEncode(a.api.pushes), isNot(contains(wire('wide'))));
      final mark = 'rejected exercises/${wire('wide')} too_large';
      expect(await a.drift(marks: [mark]), isEmpty);
    });

    test('E-A8 after a 413 the session is read again, once, and its limits '
        'and collections hold for the rest of the cycle', () async {
      final a = await phone(await serve());
      await a.synced();
      final chest = await a.target('chest', 10);
      await a.target('back', 8);
      await a.log('2026-12-01', exercise: chest);
      var sessions = 0;
      a.api.onSession = (s) => ++sessions == 1
          ? s
          : sessionWith(s, collections: {ex: true, wo: false}, maxChanges: 1);
      var refused = false;
      a.api.onPush = (changes) {
        if (refused) return;
        refused = true;
        throw const SyncApiFailure(SyncApiFailureKind.tooLarge);
      };
      a.api.calls.clear();

      final result = await a.synced();
      expect(a.api.calls.where((c) => c == 'session'), hasLength(2));
      // The refused request, then one change each; the workout's collection
      // is read-only now, so its change waits.
      expect([for (final p in a.api.pushes) p.length], [2, 1, 1]);
      expect(
        {
          for (final p in a.api.pushes)
            for (final c in p) c['collection'],
        },
        {'exercises'},
      );
      expect([result.applied, result.waiting], [2, 1]);

      a.api.onSession = null;
      expect((await a.synced()).applied, 1);
      expect(await a.drift(), isEmpty);
    });

    test('E-A8 E-A14 a collection the session read again after a 413 no '
        'longer names is listed and compared when it comes back', () async {
      final server = await serve();
      final a = await phone(server);
      final chest = await a.target('chest', 10);
      await a.synced();
      final b = await phone(server);
      await b.synced();
      // The other phone adds a workout; this one has an exercise to send.
      final log = await a.log('2026-12-01', exercise: chest);
      await a.synced();
      await b.target('back', 8);
      var sessions = 0;
      b.api.onSession = (s) =>
          ++sessions == 1 ? s : sessionWith(s, collections: {ex: true});
      var refused = false;
      b.api.onPush = (changes) {
        if (refused) return;
        refused = true;
        throw const SyncApiFailure(SyncApiFailureKind.tooLarge);
      };
      final narrow = await b.synced();
      // The feed moved past the workout without applying it.
      expect([narrow.applied, narrow.downloaded], [1, 0]);
      expect(await b.row('bodyweight_logs', log), isNull);
      expect((await b.accountState())!.collections, {ex: true});

      b.api.onSession = null;
      b.api.onPush = null;
      b.api.listings.clear();
      final back = await b.synced();
      expect(b.api.listings, [wo]);
      expect(back.downloaded, 1);
      expect(await b.row('bodyweight_logs', log), isNotNull);
      expect(await b.drift(), isEmpty);
    });

    test('E-A7 after a 400 for several changes each goes alone, and the one '
        'refused alone is rejected as an invalid body', () async {
      final a = await phone(await serve());
      await a.synced();
      for (final muscle in ['m0', 'm1', 'm2']) {
        await a.target(muscle, 1);
      }
      a.api.onPush = (changes) {
        if (changes.length > 1 || changes.single['id'] == wire('m1')) {
          throw const SyncApiFailure(SyncApiFailureKind.invalidRequest);
        }
      };
      final result = await a.synced();
      expect([for (final p in a.api.pushes) p.length], [3, 1, 1, 1]);
      expect([result.applied, result.rejected, result.waiting], [2, 1, 0]);
      final mark = 'rejected exercises/${wire('m1')} invalid_body';
      expect(await a.drift(marks: [mark]), isEmpty);
    });

    test('E-A7 a change the server refuses with a 4xx other than 400 is not '
        'rejected: it is held for this cycle, the other changes and the feed '
        'go on, and it goes again in the next', () async {
      // Whichever of the request's changes it is, the first or a later one.
      for (final refused in ['m0', 'm1']) {
        final a = await phone(await serve());
        await a.synced();
        for (final muscle in ['m0', 'm1', 'm2']) {
          await a.target(muscle, 1);
        }
        await a.serverPut(ex, wire('arms'), targetBody('arms', 4));
        a.api.onPush = (changes) {
          if (changes.any((c) => c['id'] == wire(refused))) {
            throw const SyncApiFailure(SyncApiFailureKind.refused);
          }
        };
        for (var cycle = 0; cycle < 2; cycle++) {
          a.api.pushes.clear();
          final result = await a.sync();
          expect(result.ok, isTrue);
          // The first cycle finds the change one request each.
          expect([
            for (final p in a.api.pushes) p.length,
          ], cycle == 0 ? [3, 1, 1, 1] : [1]);
          expect(
            [result.applied, result.rejected, result.heldBack, result.waiting],
            [cycle == 0 ? 2 : 0, 0, 1, 1],
          );
          expect(await a.marks(), isEmpty);
        }
        expect((await a.targetOf('arms'))!['target_sets'], 4);

        a.api.onPush = null;
        expect((await a.synced()).applied, 1);
        expect(await a.drift(), isEmpty);
      }
    });

    test('E-A7 a server that refuses every push ends the cycle as failed '
        'with its message after a few single requests: it is not hidden '
        'behind held changes', () async {
      for (final kind in [
        SyncApiFailureKind.refused,
        SyncApiFailureKind.tooLarge,
      ]) {
        final a = await phone(await serve());
        await a.synced();
        for (var i = 0; i < 6; i++) {
          await a.target('m$i', 1);
        }
        if (kind == SyncApiFailureKind.tooLarge) {
          // Changes that went out before are not marked on a 413.
          a.api.before = (call) async {
            if (call == 'push') {
              throw const SyncApiFailure(SyncApiFailureKind.unreachable);
            }
          };
          expect((await a.sync()).outcome, SyncCycleOutcome.unreachable);
          a.api.before = null;
        }
        final success = (await a.accountState())!.lastSuccessAt;
        a.api.onPush = (_) =>
            throw SyncApiFailure(kind, message: 'This account may not write.');
        for (var cycle = 0; cycle < 2; cycle++) {
          a.api.pushes.clear();
          final result = await a.sync();
          expect(
            [result.outcome, result.failure, result.message],
            [
              SyncCycleOutcome.failed,
              'invalid_request',
              'This account may not write.',
            ],
          );
          // The request, once more after a 413 made the session be read
          // again, then three changes alone; the other three are not
          // tried.
          expect(
            [for (final p in a.api.pushes) p.length],
            kind == SyncApiFailureKind.tooLarge
                ? [6, 6, 1, 1, 1]
                : [6, 1, 1, 1],
          );
          expect([result.rejected, result.waiting], [0, 6]);
          expect(await a.marks(), isEmpty);
          expect((await a.accountState())!.lastSuccessAt, success);
        }

        a.api.onPush = null;
        expect((await a.synced()).applied, 6);
        expect(await a.drift(), isEmpty);
      }
    });

    test('E-A7 a push the transport refuses before sending ends the cycle and '
        'rejects no change', () async {
      final a = await phone(await serve());
      await a.synced();
      for (final muscle in ['m0', 'm1']) {
        await a.target(muscle, 1);
      }
      a.api.onPush = (_) =>
          throw const SyncApiFailure(SyncApiFailureKind.notSent);
      final result = await a.sync();
      expect(
        [result.outcome, result.failure, result.rejected, result.waiting],
        [SyncCycleOutcome.failed, 'invalid_request', 0, 2],
      );
      expect(a.api.pushes, hasLength(1));
      expect(await a.marks(), isEmpty);

      a.api.onPush = null;
      expect((await a.synced()).applied, 2);
      expect(await a.drift(), isEmpty);
    });

    test('E-A8 a fetch request stays within the request limit whatever '
        'number of records the session allows', () async {
      final server = await serve();
      final a = await phone(server);
      for (var i = 0; i < 12; i++) {
        await a.target('m$i', i);
      }
      await a.synced();
      final b = await phone(server);
      b.api.requestLimit = 400;
      final result = await b.synced();
      expect(result.downloaded, 12);
      expect(b.api.fetches.length, greaterThan(2));
      for (final fetch in b.api.fetches) {
        final body = jsonEncode({
          'records': [
            for (final ref in fetch)
              {'collection': ref.collection.name, 'id': ref.wireId},
          ],
        });
        expect(utf8.encode(body).length, lessThanOrEqualTo(400));
      }
      expect(await b.drift(), isEmpty);
    });

    test('a feed answer too large to read is asked for again in smaller '
        'pages, and no record is skipped', () async {
      final server = await serve();
      final a = await phone(server);
      final b = await phone(server);
      await b.synced();
      for (var i = 0; i < 7; i++) {
        await a.target('m$i', i);
      }
      await a.synced();
      b.api.feedLimits.clear();
      b.api.onFeedRequest = (limit) {
        if (limit > 3) {
          throw const SyncApiFailure(SyncApiFailureKind.responseTooLarge);
        }
      };
      final result = await b.synced();
      expect(b.api.feedLimits.take(4), [50, 12, 3, 3]);
      expect(result.downloaded, 7);
      expect(await b.drift(), isEmpty);
    });
  });

  group('long answers', () {
    test('E-A12 one cycle reads only so many feed pages; the next reads on '
        'from the stored cursor', () async {
      final server = await serve();
      final b = await phone(server);
      await b.synced();
      for (var i = 0; i < 5; i++) {
        await b.serverPut(ex, wire('m$i'), targetBody('m$i', i + 1));
      }
      b
        ..feedLimit = 1
        ..feedPages = 2
        ..restart();

      final success = (await b.accountState())!.lastSuccessAt;
      final reads = <List<Object>>[];
      for (var cycle = 0; cycle < 3; cycle++) {
        await later();
        b.api.calls.clear();
        final result = await b.synced();
        reads.add([
          b.api.calls.where((c) => c == 'feed').length,
          result.downloaded,
          result.more,
          // A cycle that left pages unread is not a success yet.
          (await b.accountState())!.lastSuccessAt == success,
        ]);
      }
      expect(reads, [
        [2, 2, true, true],
        [2, 2, true, true],
        [1, 1, false, false],
      ]);
      expect(await b.drift(), isEmpty);
    });

    test('E-A12 E-A21 one cycle reads only so many listing pages: a first '
        'connection sends nothing until the listing ended, reads each page '
        'once, and then goes on as usual', () async {
      final server = await serve();
      final a = await phone(server);
      for (var i = 0; i < 3; i++) {
        await a.target('m$i', i + 1);
      }
      await a.log('2026-12-01', a: '80');
      await a.synced();
      final pages = <SyncCollection, int>{};
      a
        ..listingLimit = 1
        ..restart();
      a.api.listings.clear();
      await a.synced(fullCheck: true);
      for (final collection in a.api.listings) {
        pages[collection] = (pages[collection] ?? 0) + 1;
      }
      expect(pages[ex], greaterThan(2));

      // Another phone holds one of the records already, and one of its own.
      final b = await phone(server);
      await b.target('m1', 2);
      await b.target('back', 8);
      b
        ..listingLimit = 1
        ..listingPages = 2
        ..restart();
      var cycles = 0;
      while (true) {
        final before = b.api.listings.length;
        final result = await b.synced();
        cycles++;
        expect(b.api.listings.length - before, lessThanOrEqualTo(2));
        if (!result.more) {
          expect([result.firstConnection, result.applied], [true, 1]);
          break;
        }
        // Nothing goes out before the server's records are known.
        expect([result.firstConnection, result.sent], [false, 0]);
        expect(b.api.pushes, isEmpty);
        expect(await b.changes(), isEmpty);
        expect(cycles, lessThan(10));
      }
      expect(cycles, greaterThan(1));
      // Every page was read once, over several cycles.
      final read = <SyncCollection, int>{};
      for (final collection in b.api.listings) {
        read[collection] = (read[collection] ?? 0) + 1;
      }
      expect(read, pages);
      expect(b.api.pushes.single.single['id'], wire('back'));
      expect(await b.drift(), isEmpty);
    });

    test('E-A12 a daily check whose listing is longer than one cycle reads '
        'ends the cycle as usual and goes on in the next', () async {
      final server = await serve();
      final a = await phone(server);
      for (var i = 0; i < 4; i++) {
        await a.target('m$i', i + 1);
      }
      await a.synced();
      a
        ..listingLimit = 1
        ..listingPages = 2
        ..restart();
      final first = await a.synced(fullCheck: true);
      expect([first.fullCheck, first.more], [false, true]);
      expect((await a.accountState())!.lastSuccessAt, isNotNull);
      var result = first;
      for (var i = 0; i < 10 && result.more; i++) {
        result = await a.synced();
      }
      expect([result.fullCheck, result.more], [true, false]);
      expect(await a.drift(), isEmpty);
    });
  });

  group('a listing over several cycles', () {
    test('E-A10 E-A12 a record settled after the listing began is not marked '
        'missing when the check ends', () async {
      final server = await serve();
      final a = await phone(server);
      for (var i = 0; i < 2; i++) {
        await a.target('m$i', i + 1);
      }
      for (final date in ['2026-12-01', '2026-12-02', '2026-12-03']) {
        await a.log(date);
      }
      await a.synced();
      a
        ..listingLimit = 1
        ..restart();
      a.api.listings.clear();
      await a.synced(fullCheck: true);
      final exercisePages = a.api.listings.where((c) => c == ex).length;

      // One cycle lists the exercises to their end and not the workouts.
      a
        ..listingPages = exercisePages + 1
        ..restart();
      final first = await a.synced(fullCheck: true);
      expect([first.fullCheck, first.more], [false, true]);
      // A new exercise is sent and settled while the check goes on.
      await a.target('new', 5);
      var result = first;
      for (var i = 0; i < 10 && result.more; i++) {
        result = await a.synced();
      }
      expect([result.fullCheck, result.missing], [true, 0]);
      expect(await a.marks(), isEmpty);
      expect(await a.drift(), isEmpty);

      // A record the server lost is still found missing by a later check.
      server.forget('exercises', wire('new'));
      a
        ..listingPages = 200
        ..restart();
      expect((await a.synced(fullCheck: true)).missing, 1);
      expect(await a.marks(), ['missing exercises/${wire('new')} null']);
    });
  });

  group('faults', () {
    test('a failure of the store inside a format ends the cycle and marks no '
        'record; the next cycle applies it', () async {
      final b = await phone(await serve());
      await b.synced();
      await b.serverPut(ex, wire('arms'), targetBody('arms', 4));
      await b.serverPut(ex, wire('core'), targetBody('core', 3));
      b.format<TargetFormat>().failStore.add(wire('core'));

      final failed = await b.sync();
      expect(
        [failed.outcome, failed.failure],
        [SyncCycleOutcome.failed, 'internal'],
      );
      expect('${failed.error}', contains('no_such_table'));
      expect(await b.keptAside(), isEmpty);
      expect(await b.marks(), isEmpty);
      // The page rolled back whole.
      expect(await b.rows('muscle_targets'), isEmpty);

      b.format<TargetFormat>().failStore.clear();
      expect((await b.synced()).downloaded, 2);
      expect(await b.drift(), isEmpty);
    });

    test('E-A15 a body that passes its check and that a table constraint '
        'refuses costs that record only: it is kept aside and the feed goes '
        'on, in this cycle and the next', () async {
      final b = await phone(await serve());
      await b.synced();
      await b.serverPut(ex, wire('arms'), targetBody('arms', 4));
      await b.serverPut(ex, wire('core'), targetBody('core', 3));
      await b.serverPut(ex, wire('legs'), targetBody('legs', 6));
      b.format<TargetFormat>().failConstraint.add(wire('core'));

      final result = await b.synced();
      expect([result.downloaded, result.keptAside], [2, 1]);
      final mark = 'keptAside exercises/${wire('core')} malformedBody';
      expect(await b.marks(), [mark]);
      expect(await b.targetOf('core'), isNull);
      // The cursor is past it: the next cycle asks for nothing again.
      final cursor = (await b.accountState())!.feedCursor;
      await b.serverPut(ex, wire('back'), targetBody('back', 8));
      final next = await b.synced();
      expect([next.downloaded, next.keptAside], [1, 0]);
      expect((await b.accountState())!.feedCursor, isNot(cursor));
      expect(await b.drift(marks: [mark]), isEmpty);

      // A new engine does not try that version again: a refusal by the
      // store would cost a recovery of its connections at every launch.
      b.restart();
      final tried = <String>[];
      b.format<TargetFormat>().onApply = tried.add;
      final launched = await b.synced();
      expect([launched.downloaded, launched.keptAside], [0, 0]);
      expect(tried, isEmpty);
      expect(await b.drift(marks: [mark]), isEmpty);

      // Another version of the record is tried like any download.
      await b.serverPut(ex, wire('core'), targetBody('core', 5));
      expect((await b.synced()).downloaded, 1);
      expect(tried, [wire('core')]);
      expect((await b.targetOf('core'))!['target_sets'], 5);
      expect(await b.drift(), isEmpty);
    });

    test('E-A15 a copy kept aside as malformed is tried again by a cycle '
        'that runs the full check, and by no other', () async {
      final b = await phone(await serve());
      await b.synced();
      await b.serverPut(ex, wire('core'), targetBody('core', 3));
      b.format<TargetFormat>().failConstraint.add(wire('core'));
      expect((await b.synced()).keptAside, 1);
      final mark = 'keptAside exercises/${wire('core')} malformedBody';

      final tried = <String>[];
      b.format<TargetFormat>()
        ..failConstraint.clear()
        ..onApply = tried.add;
      expect((await b.synced()).downloaded, 0);
      b.restart();
      b.format<TargetFormat>().onApply = tried.add;
      expect((await b.synced()).downloaded, 0);
      expect(tried, isEmpty);
      expect(await b.marks(), [mark]);

      // Sync now, like the daily check, asks the format again.
      final checked = await b.synced(fullCheck: true);
      expect([checked.fullCheck, checked.downloaded], [true, 1]);
      expect(tried, [wire('core')]);
      expect((await b.targetOf('core'))!['target_sets'], 3);
      expect(await b.drift(), isEmpty);
    });

    test('E-A15 Use the server\'s version tries a copy kept aside as '
        'malformed again', () async {
      final b = await phone(await serve());
      await b.target('core', 3);
      await b.synced();
      await b.serverPut(ex, wire('core'), targetBody('core', 5));
      b.format<TargetFormat>().failConstraint.add(wire('core'));
      expect((await b.synced()).keptAside, 1);

      b.restart();
      expect((await b.synced()).downloaded, 0);
      expect(
        await b.engine.useServerVersion(ex, wire('core')),
        SyncRecordActionOutcome.done,
      );
      expect((await b.targetOf('core'))!['target_sets'], 5);
      expect(await b.drift(), isEmpty);
    });

    test('E-A23 a record a format failed on is tried again after an epoch '
        'change: its version text may name other content', () async {
      final server = await serve();
      final b = await phone(server);
      await b.synced();
      final first = await b.serverPut(
        ex,
        wire('chest'),
        targetBody('chest', 10),
      );
      b.format<TargetFormat>().failApply.add(wire('chest'));
      expect((await b.synced()).keptAside, 1);
      b.format<TargetFormat>().failApply.clear();
      // The same engine does not ask the format about that version again.
      expect((await b.synced()).downloaded, 0);
      expect(await b.targetOf('chest'), isNull);

      server.reset();
      final again = await b.serverPut(
        ex,
        wire('chest'),
        targetBody('chest', 12),
      );
      expect(again.record!.version, first.record!.version);
      final result = await b.synced();
      expect([result.firstConnection, result.downloaded], [true, 1]);
      expect((await b.targetOf('chest'))!['target_sets'], 12);
      expect(await b.drift(), isEmpty);
    });

    test('E-A15 a format that fails to find the local record of one wire ID '
        'costs that record only: it is kept aside and the page goes '
        'on', () async {
      final b = await phone(await serve());
      await b.synced();
      await b.serverPut(ex, wire('arms'), targetBody('arms', 4));
      await b.serverPut(ex, wire('core'), targetBody('core', 3));
      await b.serverPut(ex, wire('chest'), targetBody('chest', 10));
      b.format<TargetFormat>().failLocate.add(wire('core'));

      final result = await b.synced();
      expect([result.downloaded, result.keptAside], [2, 1]);
      final mark = 'keptAside exercises/${wire('core')} malformedBody';
      expect(await b.drift(marks: [mark]), isEmpty);
      final calls = b.api.calls.length;
      await b.synced();
      expect(b.api.calls.sublist(calls), ['session', 'feed']);

      // A new engine leaves it aside, unless the host asks for another
      // try, as after an app update.
      b.restart();
      expect((await b.synced()).downloaded, 0);
      b.retryMalformed = true;
      b.restart();
      expect((await b.synced()).downloaded, 1);
      expect(await b.drift(), isEmpty);
    });

    test('E-A11 a record whose change has no answer is not overwritten, '
        'even when no local record speaks for its ID; the newer copy the '
        'feed passed is fetched after the answer', () async {
      final server = await serve();
      final a = await phone(server);
      final log = await a.log('2026-12-01', a: '60', b: '62');
      await a.synced();
      final b = await phone(server);
      await b.synced();
      await later();

      // This phone's change reaches the server; its answer is lost.
      await b.editLog(log, {'created_at': '70'});
      var lost = false;
      b.afterCall = (call) async {
        if (call != 'push' || lost) return;
        lost = true;
        throw const SyncApiFailure(SyncApiFailureKind.unreachable);
      };
      expect((await b.sync()).outcome, SyncCycleOutcome.unreachable);
      await later();
      await a.synced();
      await a.editLog(log, {'weight_kg': '65'});
      await a.synced();

      // A cycle that cannot send it reads the feed with the change open.
      b.api.onSession = (s) =>
          sessionWith(s, collections: {ex: true, wo: false});
      b.format<LogFormat>().unspoken.add(log);
      final reading = await b.synced();
      expect([reading.sent, reading.downloaded, reading.waiting], [0, 0, 1]);
      final row = (await b.row('bodyweight_logs', log))!;
      expect([row['weight_kg'], row['created_at']], ['60', '70']);
      expect((await b.keptAside()).single.reason, KeptAsideReason.localWork);

      // The answer is the first one, with the record as it was then.
      b.api.onSession = null;
      b.format<LogFormat>().unspoken.clear();
      final result = await b.synced();
      expect([result.sent, result.downloaded, result.waiting], [1, 1, 0]);
      final settled = (await b.row('bodyweight_logs', log))!;
      expect([settled['weight_kg'], settled['created_at']], ['65', '70']);
      expect(await b.keptAside(), isEmpty);
      for (final p in [a, b]) {
        expect(await p.drift(), isEmpty);
      }
    });

    test('E-A21 after a duplicate answer the local copy is hidden only once '
        'the record the server named is on the phone', () async {
      final a = await phone(await serve());
      await a.synced();
      final other = newId();
      // The other record references an exercise that is not there yet.
      await a.serverPut(
        wo,
        other,
        logBody('2026-12-03', exercise: wire('ghost'), a: '80'),
      );
      final mine = await a.log('2026-12-03', a: '80');
      a.api.reject[mine] = {'reason': 'duplicate', 'duplicate_of': other};

      final result = await a.synced();
      expect([result.rejected, result.downloaded, result.keptAside], [1, 0, 1]);
      // The user still sees the one copy the phone has.
      expect((await a.row('bodyweight_logs', mine))!['deleted'], 0);
      expect(await a.row('bodyweight_logs', other), isNull);
      final marks = [
        'rejected workouts/$mine duplicate',
        'keptAside workouts/$other missingDependency',
      ];
      expect(await a.marks(), unorderedEquals(marks));

      await a.serverPut(ex, wire('ghost'), targetBody('ghost', 3));
      final next = await a.synced();
      expect(next.downloaded, 2);
      expect((await a.row('bodyweight_logs', other))!['deleted'], 0);
      expect((await a.row('bodyweight_logs', mine))!['deleted'], 1);
      expect(await a.marks(), ['rejected workouts/$mine duplicate']);
      expect(await a.useMine(wo, mine), SyncRecordActionOutcome.nothingToUse);
      expect((await a.row('bodyweight_logs', mine))!['deleted'], 1);
    });
  });

  group('beside a cycle', () {
    test('Use the server\'s version and a cycle never run together', () async {
      final a = await phone(await serve());
      await a.target('chest', 10);
      await a.synced();

      final using = a.engine.useServerVersion(ex, wire('chest'));
      expect((await a.engine.runCycle()).outcome, SyncCycleOutcome.busy);
      expect(await using, SyncRecordActionOutcome.done);

      final cycle = a.engine.runCycle();
      expect(
        await a.engine.useServerVersion(ex, wire('chest')),
        SyncRecordActionOutcome.pendingChange,
      );
      expect((await cycle).ok, isTrue);
      expect(await a.drift(), isEmpty);
    });

    test('E-A10 Send everything again asked while a cycle runs is done when '
        'the next one starts: the running cycle would record its own first '
        'connection as done over it', () async {
      final server = await serve();
      final a = await phone(server);
      final log = await a.log('2026-12-01', a: '60');
      await a.synced();
      server.forget('workouts', log);
      await a.synced(fullCheck: true);
      expect(await a.marks(), ['missing workouts/$log null']);

      final cycle = a.engine.runCycle();
      expect(await a.engine.sendEverythingAgain(), isFalse);
      expect((await cycle).ok, isTrue);
      expect(await a.marks(), ['missing workouts/$log null']);
      expect((await a.accountState())!.firstConnectionDone, isTrue);

      final result = await a.synced();
      expect([result.firstConnection, result.applied], [true, 1]);
      expect(await a.drift(), isEmpty);

      // With no cycle running it is done at once.
      expect(await a.engine.sendEverythingAgain(), isTrue);
      expect((await a.accountState())!.firstConnectionDone, isFalse);
      expect((await a.synced()).firstConnection, isTrue);
      expect((await a.synced()).firstConnection, isFalse);
    });

    test('E-A18 Use the server\'s version refreshes the sign-in after a 401 '
        'like a cycle', () async {
      final server = await serve();
      final a = await phone(server);
      final chest = await a.target('chest', 10);
      await a.synced();
      await a.serverPut(ex, wire('chest'), targetBody('chest', 12));
      await later();
      await a.editTarget(chest, {'target_sets': 11});
      var refused = false;
      a.api
        ..refreshes = true
        ..before = (call) async {
          if (call == 'fetch' && !refused) {
            refused = true;
            throw const SyncApiFailure(SyncApiFailureKind.unauthorized);
          }
        };

      expect(
        await a.engine.useServerVersion(ex, wire('chest')),
        SyncRecordActionOutcome.done,
      );
      expect(a.api.reauthorizations, 1);
      expect((await a.row('muscle_targets', chest))!['target_sets'], 12);
    });

    test('E-A18 Use the server\'s version applies no earlier copy when the '
        'server no longer holds the record, or refuses to say', () async {
      final server = await serve();
      final a = await phone(server);
      final chest = await a.target('chest', 10);
      await a.synced();
      // A newer server copy waits aside behind an unsent edit.
      await a.serverPut(ex, wire('chest'), targetBody('chest', 12));
      await later();
      await a.editTarget(chest, {'target_sets': 11});
      a.api.reject[wire('chest')] = {'reason': 'not_allowed'};
      final rejected = await a.synced();
      expect([rejected.rejected, rejected.keptAside], [1, 1]);
      final marks = await a.marks();

      server.forget('exercises', wire('chest'));
      expect(
        await a.engine.useServerVersion(ex, wire('chest')),
        SyncRecordActionOutcome.noServerRecord,
      );
      a.api.before = (call) async {
        if (call == 'fetch') {
          throw const SyncApiFailure(SyncApiFailureKind.forbidden);
        }
      };
      expect(
        await a.engine.useServerVersion(ex, wire('chest')),
        SyncRecordActionOutcome.failed,
      );
      expect((await a.row('muscle_targets', chest))!['target_sets'], 11);
      expect(await a.marks(), marks);
      expect(await a.keptAside(), hasLength(1));

      // A server that cannot be reached leaves the copy kept aside to use.
      a.api.before = (call) async {
        if (call == 'fetch') {
          throw const SyncApiFailure(SyncApiFailureKind.unreachable);
        }
      };
      expect(
        await a.engine.useServerVersion(ex, wire('chest')),
        SyncRecordActionOutcome.done,
      );
      expect((await a.row('muscle_targets', chest))!['target_sets'], 12);
    });

    /// A phone whose edit of the chest target lost to the server's 14, and
    /// what it is shown of that.
    Future<(Phone, String, SyncRecordClashes)> clash() async {
      final p = await phone(await serve());
      final chest = await p.target('chest', 10);
      await p.synced();
      await later();
      await p.editTarget(chest, {'target_sets': 12});
      await later();
      await p.serverPut(ex, wire('chest'), targetBody('chest', 14));
      expect((await p.synced()).superseded, 1);
      return (p, chest, (await p.clashesOf(ex, wire('chest')))!);
    }

    Future<Object?> setsOf(Phone p, String id) async =>
        (await p.row('muscle_targets', id))!['target_sets'];

    test('A3 a format that fails while the engine only asks what a waiting '
        'answer holds does not put the record aside for good', () async {
      final p = await phone(await serve());
      final chest = await p.target('chest', 10);
      await p.synced();
      await later();
      await p.editTarget(chest, {'target_sets': 12});
      await later();
      await p.serverPut(ex, wire('chest'), targetBody('chest', 14));
      p.busy = (_) => true;
      final failing = p.format<TargetFormat>().failApply..add(wire('chest'));
      final result = await p.synced();
      expect([result.superseded, result.keptAside], [1, 1]);
      expect(await setsOf(p, chest), 12);
      failing.clear();
      p.busy = null;
      expect((await p.synced()).downloaded, 1);
      expect(await setsOf(p, chest), 14);
      expect(await p.clashesOf(ex, wire('chest')), isNotNull);
    });

    test('A8 Use mine and Keep leave a record in use alone, and one a '
        'running cycle may change', () async {
      final (p, chest, shown) = await clash();
      final writes = await p.rows('record_revisions');
      p.busy = (local) => local.id == chest;
      for (final answer in [p.engine.useMine, p.engine.keepCurrent]) {
        expect(
          await answer(ex, wire('chest'), shown),
          SyncRecordActionOutcome.pendingChange,
        );
      }
      p.busy = null;
      final cycle = p.engine.runCycle();
      for (final answer in [p.engine.useMine, p.engine.keepCurrent]) {
        expect(
          await answer(ex, wire('chest'), shown),
          SyncRecordActionOutcome.pendingChange,
        );
      }
      expect((await cycle).ok, isTrue);
      expect(await p.rows('record_revisions'), hasLength(writes.length));

      // While one runs no cycle starts.
      final using = p.engine.useMine(ex, wire('chest'), shown);
      expect((await p.engine.runCycle()).outcome, SyncCycleOutcome.busy);
      expect(await using, SyncRecordActionOutcome.done);
      expect(await setsOf(p, chest), 12);
    });

    test('A8 nothing is written when the record changed after it was shown: '
        'edited here, or replaced from elsewhere', () async {
      final (p, chest, shown) = await clash();
      await p.editTarget(chest, {'user_id': 'cable'});
      expect(await p.clashesOf(ex, wire('chest')), isNull);
      final writes = await p.rows('record_revisions');
      for (final answer in [p.engine.useMine, p.engine.keepCurrent]) {
        expect(
          await answer(ex, wire('chest'), shown),
          SyncRecordActionOutcome.changedSinceShown,
        );
      }
      expect(await p.rows('record_revisions'), hasLength(writes.length));
      expect(await setsOf(p, chest), 14);

      final (q, other, stale) = await clash();
      await later();
      await q.serverPut(ex, wire('chest'), targetBody('chest', 15));
      expect((await q.synced()).downloaded, 1);
      expect(
        await q.engine.useMine(ex, wire('chest'), stale),
        SyncRecordActionOutcome.changedSinceShown,
      );
      expect(await setsOf(q, other), 15);

      // A value that clashed again since is not the one shown.
      await later();
      await q.editTarget(other, {'target_sets': 16});
      await later();
      await q.serverPut(ex, wire('chest'), targetBody('chest', 17));
      expect((await q.synced()).superseded, 1);
      expect(
        await q.engine.useMine(ex, wire('chest'), stale),
        SyncRecordActionOutcome.changedSinceShown,
      );
      // Nor is one the user was never shown.
      expect(
        await q.engine.useMine(ex, wire('chest'), null),
        SyncRecordActionOutcome.changedSinceShown,
      );
      expect(await setsOf(q, other), 17);
    });

    test('A9 a lost answer after Use mine creates no duplicate', () async {
      final (p, chest, shown) = await clash();
      expect(
        await p.engine.useMine(ex, wire('chest'), shown),
        SyncRecordActionOutcome.done,
      );
      p.api.after = (call) async {
        if (call == 'push') {
          throw const SyncApiFailure(SyncApiFailureKind.unreachable);
        }
      };
      expect((await p.sync()).outcome, SyncCycleOutcome.unreachable);
      p.restart();
      final again = await p.synced();
      expect([again.sent, again.applied], [1, 1]);
      expect(await setsOf(p, chest), 12);
      expect(await p.rows('muscle_targets'), hasLength(1));
      final server = await p.serverRecords();
      expect(server.keys, ['exercises/${wire('chest')}']);
      expect(server.values.single.body['target_sets'], 12);
      expect(await p.engine.clashes(), isEmpty);
      expect(await p.drift(), isEmpty);
    });

    test('A7 an interrupted Keep leaves the offer as it was', () async {
      final (p, _, _) = await clash();
      p
        ..faults = FaultPlan()
        ..restart();
      final again = (await p.clashesOf(ex, wire('chest')))!;
      p.faults!.failAt = p.faults!.points;
      expect(
        await p.engine.keepCurrent(ex, wire('chest'), again),
        SyncRecordActionOutcome.failed,
      );
      expect(await p.clashesOf(ex, wire('chest')), isNotNull);
      expect(
        await p.engine.keepCurrent(ex, wire('chest'), again),
        SyncRecordActionOutcome.done,
      );
      expect(await p.clashesOf(ex, wire('chest')), isNull);
    });

    test('E-A10 Send everything again leaves a record whose change is out to '
        'that change; an answer that is not adopted keeps its base '
        'whole', () async {
      final server = await serve();
      final a = await phone(server);
      final log = await a.log('2026-12-01', a: '60');
      await a.synced();
      final base = (await a.state(wo, log))!.serverVersion;

      // An edit whose change is stored and never leaves.
      await later();
      await a.editLog(log, {'weight_kg': '61'});
      a.api.before = (call) async {
        if (call == 'push') {
          throw const SyncApiFailure(SyncApiFailureKind.unreachable);
        }
      };
      expect((await a.sync()).outcome, SyncCycleOutcome.unreachable);
      a.api.before = null;
      // The server loses the record; a cycle that may not send finds it
      // missing while the change is still out.
      server.forget('workouts', log);
      a.api.onSession = (s) =>
          sessionWith(s, collections: {ex: true, wo: false});
      final checked = await a.synced(fullCheck: true);
      expect([checked.sent, checked.missing, checked.waiting], [0, 1, 1]);
      expect(await a.marks(), ['missing workouts/$log null']);
      a.api.onSession = null;
      // Another phone made the record again, with a later edit.
      await a.serverPut(
        wo,
        log,
        logBody('2026-12-01', a: '99'),
        editedAt: DateTime.now().add(const Duration(minutes: 1)),
      );

      await a.engine.sendEverythingAgain();
      a.busy = (local) => local.id == log;
      final result = await a.synced();
      expect([result.sent, result.superseded], [1, 1]);
      final state = (await a.state(wo, log))!;
      expect([state.serverVersion, state.serverDeleted], [base, false]);
      expect((await a.row('bodyweight_logs', log))!['weight_kg'], '61');

      a.busy = null;
      await a.synced();
      expect((await a.row('bodyweight_logs', log))!['weight_kg'], '99');
      expect(await a.drift(), isEmpty);
    });
  });
}
