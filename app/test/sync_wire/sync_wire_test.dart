import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/sync_reference/canonical_json.dart';
import '../../tool/sync_reference/reference_server.dart';
import 'wire_support.dart';

/// Drives a server at the wire, with the checks of the protocol document's
/// "what a server must do" table. Set ALKION_SYNC_WIRE_URL to test another
/// server; otherwise the reference server runs in-process.
void main() {
  // An external server may merge where the reference applies as sent.
  final Matcher applied = isExternal
      ? isIn(['applied', 'merged'])
      : equals('applied');
  late Target target;
  late WireClient c;
  setUpAll(() async {
    target = await Target.start();
    c = await target.client();
  });
  tearDownAll(() async {
    c.close();
    await target.stop();
  });

  Future<Map<String, Object?>> pushOne(Map<String, Object?> change) async {
    final res = await c.push([change]);
    expect(res.status, 200, reason: res.text);
    return res.result(0);
  }

  Future<Map<String, Object?>?> held(String collection, String id) async {
    final res = await c.fetch([(collection, id)]);
    expect(res.status, 200, reason: res.text);
    final records = res.list('records');
    return records.isEmpty ? null : records.single;
  }

  test('the suite derives record IDs as section 6.7 publishes', () {
    expect(derivedId(_exerciseName), '46f25335-af1a-5d47-abdb-f65fc4c4e821');
    expect(Goal('example-muscle').id, 'abd2cecf-f490-5421-94f1-96ea07434ded');
  });

  group('R1 discovery and session', () {
    test(
      'discovery names the version, the API prefix and the sign-in',
      () async {
        final res = await c.discovery();
        expect(res.status, 200);
        final doc = res.map;
        expect(doc['protocol'], 'alkion-sync');
        expect(doc['versions'], contains(1));
        expect((doc['api']! as Map)['1'], isA<String>());
        expect(doc['server'], containsPair('id', isNotEmpty));
        expect(((doc['sign_in']! as Map)['methods']! as List), isNotEmpty);
        expect(doc.containsKey('epoch'), isFalse);
      },
    );

    test('session names account, collections, limits and epoch', () async {
      final res = await c.session();
      expect(res.status, 200, reason: res.text);
      final doc = res.map;
      expect((doc['account']! as Map)['id'], isNotEmpty);
      expect((doc['collections']! as Map).keys, isNotEmpty);
      final limits = doc['limits']! as Map;
      for (final key in [
        'max_request_bytes',
        'max_changes',
        'max_change_bytes',
        'max_fetch',
      ]) {
        expect(limits[key], isA<int>());
      }
      expect(doc['epoch'], c.epoch);
    });

    test('a none server needs no Authorization header', () async {
      final discovery = (await c.discovery()).map;
      final methods = (discovery['sign_in']! as Map)['methods']! as List;
      if (!methods.contains('none')) return;
      final bare = WireClient(target.address);
      addTearDown(bare.close);
      bare.apiPrefix = c.apiPrefix;
      final res = await bare.session();
      expect(res.status, 200);
    });
  });

  group('R2 push', () {
    test('a change is stored and fetched back as sent', () async {
      final goal = Goal.fresh();
      final id = goal.id;
      final body = goal.body(12);
      final result = await pushOne(change('goals', id, body, editedAt: at(1)));
      expect(result['result'], 'applied');
      final record = result['record']! as Map;
      expect(record['collection'], 'goals');
      expect(record['id'], id);
      expect(record['deleted'], false);
      expect(record['edited_at'], at(1));
      expect(record['body'], body);
      expect(record['version'], isNotEmpty);
      expect(await held('goals', id), record);
    });

    // Replays a change after the record moved on; [rewrite] turns the exact
    // bytes of the first push into the bytes of the replay.
    Future<void> replayAfterEdit(String Function(String bytes) rewrite) async {
      final goal = Goal.fresh();
      final id = goal.id;
      final first = change('goals', id, goal.body(10), editedAt: at(1));
      final firstBytes = '{"changes":[${canonicalJson(first)}]}';
      final firstPush = await c.push(const [], rawBody: firstBytes);
      expect(firstPush.status, 200, reason: firstPush.text);
      final firstAnswer = firstPush.result(0);
      final feedEnd = await c.feedEnd();

      // Another edit moves the record on, then the first change comes again.
      final second = await pushOne(
        change(
          'goals',
          id,
          goal.body(11),
          baseVersion: (firstAnswer['record']! as Map)['version'] as String,
          editedAt: at(2),
        ),
      );
      expect(second['result'], isIn(['applied', 'merged']));
      final replay = await c.push(const [], rawBody: rewrite(firstBytes));
      expect(replay.status, 200, reason: replay.text);
      expect(replay.result(0), firstAnswer);

      // The replay stored nothing: the record is the second edit only.
      final (after, _) = await c.readFeed(cursor: feedEnd);
      expect(
        after.where((r) => r['id'] == id).map((r) => r['version']).toSet(),
        {(second['record']! as Map)['version']},
      );
    }

    test(
      'the same change ID and bytes replays the first answer',
      () => replayAfterEdit((bytes) => bytes),
    );

    test(
      'the same change in other key order and spacing replays too',
      () => replayAfterEdit(
        (bytes) => jsonEncode({
          'changes': [
            Map.fromEntries(
              ((jsonDecode(bytes) as Map)['changes'] as List).single.entries
                  .toList()
                  .reversed,
            ),
          ],
        }).replaceAll(',"', ', "'),
      ),
      skip: isExternal ? onlyInProcess : null,
    );

    test('the same change ID with other bytes is rejected as reused', () async {
      final goal = Goal.fresh();
      final id = goal.id;
      final changeId = uuid();
      final first = await pushOne(
        change('goals', id, goal.body(10), changeId: changeId),
      );
      final reused = await pushOne(
        change('goals', id, goal.body(20), changeId: changeId),
      );
      expect(reused['result'], 'rejected');
      expect(reused['reason'], 'change_id_reused');
      expect(
        ((await held('goals', id))!)['version'],
        (first['record']! as Map)['version'],
      );
      expect((await held('goals', id))!['body'], goal.body(10));
    });

    test(
      'a malformed change is rejected alone and the rest are processed',
      () async {
        final good1 = Goal.fresh();
        final good2 = Goal.fresh();
        final badGoal = Goal.fresh();
        final bad = change('goals', badGoal.id, badGoal.body(1));
        bad['body'] = 'not an object';
        final res = await c.push([
          change('goals', good1.id, good1.body(1)),
          bad,
          change('goals', good2.id, good2.body(2)),
        ]);
        expect(res.status, 200, reason: res.text);
        expect(res.result(0)['result'], 'applied');
        expect(res.result(1)['result'], 'rejected');
        expect(res.result(1)['reason'], 'invalid_body');
        expect(res.result(1)['change_id'], bad['change_id']);
        expect(res.result(2)['result'], 'applied');
        expect(await held('goals', good2.id), isNotNull);

        // A request that is not valid as a whole is a 400.
        final whole = await c.push(const [], rawBody: '{"changes": 5}');
        expect(whole.status, 400);
        expect(whole.map['error'], 'invalid_request');
      },
      skip: isExternal ? onlyInProcess : null,
    );

    test('a batch over max_changes is refused and nothing is stored', () async {
      final max = c.limits['max_changes']! as int;
      final goals = [for (var i = 0; i <= max; i++) Goal.fresh()];
      final ids = [for (final goal in goals) goal.id];
      final res = await c.push([
        for (final goal in goals) change('goals', goal.id, goal.body(5)),
      ]);
      expect(res.status, 413, reason: res.text);
      expect(res.map['error'], 'too_large');
      final fetched = await c.fetch([
        ('goals', ids.first),
        ('goals', ids.last),
      ]);
      expect(fetched.list('records'), isEmpty);
    });
  });

  group('R3 deleted records', () {
    test('a delete for an ID never held is kept as a deleted record', () async {
      final goal = Goal.fresh();
      final id = goal.id;
      final before = await c.feedEnd();
      final result = await pushOne(
        change('goals', id, goal.body(0), kind: 'delete', editedAt: at(3)),
      );
      expect(result['result'], applied);
      final record = result['record']! as Map;
      expect(record['deleted'], true);
      expect(record['body'], goal.body(0));

      // Readable in fetch, listing and feed.
      expect((await held('goals', id))!['deleted'], true);
      final (feed, _) = await c.readFeed(cursor: before);
      expect(feed.singleWhere((r) => r['id'] == id)['deleted'], true);
      final entries = await _listAll(c, 'goals');
      expect(entries.singleWhere((e) => e['id'] == id)['deleted'], true);
    });

    test('restore revives a deleted record', () async {
      final goal = Goal.fresh();
      final id = goal.id;
      final deleted = await pushOne(
        change('goals', id, goal.body(8), kind: 'delete', editedAt: at(1)),
      );
      final deletedVersion = (deleted['record']! as Map)['version'];
      final before = await c.feedEnd();
      final revived = await pushOne(
        change(
          'goals',
          id,
          goal.body(9),
          kind: 'restore',
          baseVersion: deletedVersion as String,
          editedAt: at(2),
        ),
      );
      expect(revived['result'], applied);
      final record = revived['record']! as Map;
      expect(record['deleted'], false);
      expect(record['body'], goal.body(9));
      expect(record['version'], isNot(deletedVersion));
      final (feed, _) = await c.readFeed(cursor: before);
      expect(feed.singleWhere((r) => r['id'] == id)['deleted'], false);
    });

    test(
      'a put never revives a deleted record',
      () async {
        final goal = Goal.fresh();
        final id = goal.id;
        final deleted = await pushOne(
          change('goals', id, goal.body(8), kind: 'delete', editedAt: at(1)),
        );
        final answer = await pushOne(
          change(
            'goals',
            id,
            goal.body(9),
            baseVersion: (deleted['record']! as Map)['version'] as String,
            editedAt: at(2),
          ),
        );
        expect(answer['result'], 'superseded');
        expect((answer['record']! as Map)['deleted'], true);
        expect((await held('goals', id))!['deleted'], true);
      },
      skip: isExternal ? onlyInProcess : null,
    );
  });

  group('R4 feed, listing and fetch', () {
    test('the feed pages by cursor and skips nothing', () async {
      final start = await c.feedEnd();
      final goals = [for (var i = 0; i < 5; i++) Goal.fresh()];
      final ids = [for (final goal in goals) goal.id];
      for (final goal in goals) {
        await pushOne(change('goals', goal.id, goal.body(3)));
      }
      final seen = <String>[];
      String? cursor = start;
      var pages = 0;
      for (var more = true; more; pages++) {
        final res = await c.feed(cursor: cursor, limit: 2);
        expect(res.status, 200, reason: res.text);
        expect(res.list('records').length, lessThanOrEqualTo(2));
        seen.addAll(res.list('records').map((r) => r['id']! as String));
        cursor = res.map['cursor'] as String;
        more = res.map['more']! as bool;
        expect(pages, lessThan(20));
      }
      expect(seen.toSet().containsAll(ids), isTrue);
      expect(pages, greaterThan(1));
      // Nothing new after the last cursor.
      final again = await c.feed(cursor: cursor);
      expect(again.list('records'), isEmpty);
      expect(again.map['more'], false);
    });

    test('a later change to a record shows again in the feed', () async {
      final goal = Goal.fresh();
      final id = goal.id;
      final first = await pushOne(change('goals', id, goal.body(3)));
      final start = await c.feedEnd();
      final second = await pushOne(
        change(
          'goals',
          id,
          goal.body(4),
          baseVersion: (first['record']! as Map)['version'] as String,
          editedAt: at(5),
        ),
      );
      final (feed, _) = await c.readFeed(cursor: start);
      final mine = feed.where((r) => r['id'] == id).toList();
      expect(mine, isNotEmpty);
      expect(mine.last['version'], (second['record']! as Map)['version']);
      expect(mine.last['body'], goal.body(4));
    });

    test('the listing pages and names deleted records', () async {
      final liveGoal = Goal.fresh();
      final goneGoal = Goal.fresh();
      final live = liveGoal.id;
      final gone = goneGoal.id;
      final a = await pushOne(change('goals', live, liveGoal.body(3)));
      final b = await pushOne(
        change('goals', gone, goneGoal.body(0), kind: 'delete'),
      );
      final entries = await _listAll(c, 'goals', limit: 2);
      final byId = {for (final e in entries) e['id']: e};
      expect(byId[live]!['version'], (a['record']! as Map)['version']);
      expect(byId[live]!['deleted'], false);
      expect(byId[gone]!['version'], (b['record']! as Map)['version']);
      expect(byId[gone]!['deleted'], true);
      expect(entries.length, byId.length, reason: 'an ID is listed twice');
    });

    test('fetch returns held records and names the ones it lacks', () async {
      final goal = Goal.fresh();
      final id = goal.id;
      final absent = Goal.fresh().id;
      final result = await pushOne(change('goals', id, goal.body(7)));
      final res = await c.fetch([('goals', id), ('goals', absent)]);
      expect(res.status, 200, reason: res.text);
      expect(res.list('records').single, result['record']);
      expect(res.list('missing').single, {'collection': 'goals', 'id': absent});
    });

    test(
      'an expired or foreign cursor answers cursor_expired',
      () async {
        for (final cursor in ['not-a-cursor', 'c.other-epoch.1']) {
          final res = await c.feed(cursor: cursor);
          expect(res.status, 410, reason: cursor);
          expect(res.map['error'], 'cursor_expired');
        }
        final other = await Target.start(local: true);
        addTearDown(other.stop);
        final otherClient = await other.client();
        addTearDown(otherClient.close);
        final foreign = Goal.fresh();
        await otherClient.push([change('goals', foreign.id, foreign.body(2))]);
        final foreignCursor = await otherClient.feedEnd();
        final res = await c.feed(cursor: foreignCursor);
        expect(res.status, 410);
        expect(res.map['error'], 'cursor_expired');
      },
      skip: isExternal ? onlyInProcess : null,
    );
  });

  group('R5 epoch', () {
    test(
      'a wrong or missing epoch is refused with the current epoch',
      () async {
        final mismatch = Goal.fresh();
        Future<void> expectMismatch(Resp res, String what) async {
          expect(res.status, 409, reason: what);
          expect(res.map['error'], 'epoch_mismatch', reason: what);
          expect(res.map['epoch'], c.epoch, reason: what);
        }

        // A wrong epoch, then no epoch header at all.
        for (final (epoch, sendEpoch) in [
          ('not-the-epoch', true),
          (null, false),
        ]) {
          await expectMismatch(
            await c.push(
              [change('goals', mismatch.id, mismatch.body(1))],
              epoch: epoch,
              sendEpoch: sendEpoch,
            ),
            'push',
          );
          await expectMismatch(
            await c.feed(epoch: epoch, sendEpoch: sendEpoch),
            'feed',
          );
          await expectMismatch(
            await c.listing('goals', epoch: epoch, sendEpoch: sendEpoch),
            'listing',
          );
          await expectMismatch(
            await c.fetch(
              [('goals', mismatch.id)],
              epoch: epoch,
              sendEpoch: sendEpoch,
            ),
            'fetch',
          );
        }
      },
    );

    test('a refused push stores nothing', () async {
      final goal = Goal.fresh();
      final id = goal.id;
      final res = await c.push([
        change('goals', id, goal.body(1)),
      ], epoch: 'not-the-epoch');
      expect(res.status, 409);
      expect(await held('goals', id), isNull);
    });

    test('the session needs no epoch', () async {
      final res = await c.send(
        'GET',
        '${target.address}/${c.apiPrefix}/session',
        headers: {
          'alkion-epoch': 'not-the-epoch',
          if (c.token != null) 'authorization': 'Bearer ${c.token}',
        },
      );
      expect(res.status, 200);
    });

    test(
      'after a reset the data is gone and the old cursor is refused',
      () async {
        final server = target.server!;
        final goal = Goal.fresh();
        final id = goal.id;
        await pushOne(change('goals', id, goal.body(1)));
        final oldCursor = await c.feedEnd();
        final oldEpoch = c.epoch!;

        server.reset();
        final session = (await c.session()).map;
        final newEpoch = session['epoch']! as String;
        expect(newEpoch, isNot(oldEpoch));

        final stale = await c.feed(epoch: oldEpoch);
        expect(stale.status, 409);
        expect(stale.map['epoch'], newEpoch);
        final cursor = await c.feed(cursor: oldCursor, epoch: newEpoch);
        expect(cursor.status, 410);
        expect(cursor.map['error'], 'cursor_expired');
        final gone = await c.fetch([('goals', id)], epoch: newEpoch);
        expect(gone.list('missing'), hasLength(1));
        // Put the client back on the new epoch for the other tests.
        c.epoch = newEpoch;
      },
      skip: isExternal ? onlyInProcess : null,
    );
  });

  group('R6 policies', () {
    late Target lastArrival;
    late Target merge;
    setUpAll(() async {
      lastArrival = await Target.start(
        policy: SyncPolicy.lastArrival,
        credentials: true,
        local: true,
      );
      merge = await Target.start(policy: SyncPolicy.merge, local: true);
    });
    tearDownAll(() async {
      await lastArrival.stop();
      await merge.stop();
    });

    test(
      'last arrival: the last put wins, two clients read the same',
      () async {
        final a = await lastArrival.client();
        final b = await lastArrival.client();
        addTearDown(a.close);
        addTearDown(b.close);
        expect(a.token, isNot(b.token));
        final goal = Goal.fresh();
        final id = goal.id;
        final first = await a.push([
          change('goals', id, goal.body(10), editedAt: at(9)),
        ]);
        final version =
            (first.result(0)['record']! as Map)['version'] as String;
        // b sends an older edit later, from the same base: it still wins.
        final second = await b.push([
          change(
            'goals',
            id,
            goal.body(20),
            baseVersion: version,
            editedAt: at(1),
          ),
        ]);
        expect(second.result(0)['result'], 'applied');
        expect((second.result(0)['record']! as Map)['body'], goal.body(20));

        final (fromA, _) = await a.readFeed();
        final (fromB, _) = await b.readFeed();
        expect(fromA, fromB);
        expect(fromA.singleWhere((r) => r['id'] == id)['body'], goal.body(20));
      },
    );

    group('merge', () {
      late WireClient a;
      late WireClient b;
      setUpAll(() async {
        a = await merge.client();
        b = await merge.client();
      });
      tearDownAll(() {
        a.close();
        b.close();
      });

      Map<String, Object?> workout(int reps1, int reps2, {String note = 'x'}) =>
          {
            'format': 'alkion-workout',
            'version': 1,
            'date': '2026-03-14',
            'notes': note,
            'selections': [_selection('sel-a')],
            'sets': [
              {
                ..._set('set-1', 1, 'sel-a', reps1),
                'unknown_member': [1, 2],
              },
              _set('set-2', 2, 'sel-a', reps2),
            ],
          };

      Future<String> create(String id) async {
        final res = await a.push([
          change('workouts', id, workout(10, 10), editedAt: at(0)),
        ]);
        return (res.result(0)['record']! as Map)['version'] as String;
      }

      test('different parts are both kept', () async {
        final id = uuid();
        final v1 = await create(id);
        final first = await a.push([
          change(
            'workouts',
            id,
            workout(11, 10),
            baseVersion: v1,
            editedAt: at(1),
          ),
        ]);
        expect(first.result(0)['result'], 'applied');
        final second = await b.push([
          change(
            'workouts',
            id,
            workout(10, 12),
            baseVersion: v1,
            editedAt: at(2),
          ),
        ]);
        expect(second.result(0)['result'], 'merged');
        final record = second.result(0)['record']! as Map;
        expect(record['body'], workout(11, 12));
        expect(record['version'], isNot(v1));
        final fetched = await a.fetch([('workouts', id)]);
        expect(fetched.list('records').single['body'], workout(11, 12));
      });

      test(
        'the later edit wins for the same part, whatever arrives last',
        () async {
          final id = uuid();
          final v1 = await create(id);
          await a.push([
            change(
              'workouts',
              id,
              workout(15, 10),
              baseVersion: v1,
              editedAt: at(10),
            ),
          ]);
          // An older edit of the same set arrives later: the server keeps 15.
          final older = await b.push([
            change(
              'workouts',
              id,
              workout(12, 10),
              baseVersion: v1,
              editedAt: at(5),
            ),
          ]);
          expect(older.result(0)['result'], 'superseded');
          expect((older.result(0)['record']! as Map)['body'], workout(15, 10));
          // A newer edit arriving later wins.
          final newer = await b.push([
            change(
              'workouts',
              id,
              workout(18, 10),
              baseVersion: v1,
              editedAt: at(20),
            ),
          ]);
          expect(newer.result(0)['result'], 'applied');
          expect((newer.result(0)['record']! as Map)['body'], workout(18, 10));
        },
      );

      test('a delete beats an edit, in either order', () async {
        // Delete first, then an edit from an older base: the record stays deleted.
        final id = uuid();
        final v1 = await create(id);
        await a.push([
          change(
            'workouts',
            id,
            workout(10, 10),
            kind: 'delete',
            baseVersion: v1,
            editedAt: at(1),
          ),
        ]);
        final edit = await b.push([
          change(
            'workouts',
            id,
            workout(30, 10),
            baseVersion: v1,
            editedAt: at(50),
          ),
        ]);
        expect(edit.result(0)['result'], 'superseded');
        expect((edit.result(0)['record']! as Map)['deleted'], true);

        // Edit first, then a delete with an older edit time: the delete wins.
        final other = uuid();
        final w1 = await create(other);
        await a.push([
          change(
            'workouts',
            other,
            workout(30, 10),
            baseVersion: w1,
            editedAt: at(50),
          ),
        ]);
        final delete = await b.push([
          change(
            'workouts',
            other,
            workout(10, 10),
            kind: 'delete',
            baseVersion: w1,
            editedAt: at(2),
          ),
        ]);
        expect(delete.result(0)['result'], isIn(['applied', 'merged']));
        expect((delete.result(0)['record']! as Map)['deleted'], true);
      });

      test('a part one side removed stays removed, in either order', () async {
        Map<String, Object?> oneSet() => {
          ...workout(10, 10),
          'sets': [(workout(10, 10)['sets']! as List).first],
        };
        // Removed first; an edit of the removed set with a later edit time
        // arrives afterwards and does not bring it back.
        final id = uuid();
        final v1 = await create(id);
        final removed = await a.push([
          change('workouts', id, oneSet(), baseVersion: v1, editedAt: at(1)),
        ]);
        expect(removed.result(0)['result'], 'applied');
        final edited = await b.push([
          change(
            'workouts',
            id,
            workout(10, 12),
            baseVersion: v1,
            editedAt: at(2),
          ),
        ]);
        expect(edited.result(0)['result'], 'superseded');
        expect((edited.result(0)['record']! as Map)['body'], oneSet());

        // Edited first; the removal has an older edit time, arrives last
        // and still removes the set.
        final other = uuid();
        final w1 = await create(other);
        await a.push([
          change(
            'workouts',
            other,
            workout(10, 12),
            baseVersion: w1,
            editedAt: at(5),
          ),
        ]);
        final late = await b.push([
          change('workouts', other, oneSet(), baseVersion: w1, editedAt: at(1)),
        ]);
        expect(late.result(0)['result'], 'applied');
        expect((late.result(0)['record']! as Map)['body'], oneSet());
        // A part of another set changed on the other side is still merged.
        final third = uuid();
        final x1 = await create(third);
        await a.push([
          change(
            'workouts',
            third,
            workout(11, 10),
            baseVersion: x1,
            editedAt: at(5),
          ),
        ]);
        final both = await b.push([
          change('workouts', third, oneSet(), baseVersion: x1, editedAt: at(1)),
        ]);
        expect(both.result(0)['result'], 'merged');
        expect((both.result(0)['record']! as Map)['body'], {
          ...workout(11, 10),
          'sets': [(workout(11, 10)['sets']! as List).first],
        });
      });

      test('two sets that each bring a new selection both keep it', () async {
        Map<String, Object?> set(String id, String selection) =>
            _set(id, 1, selection, 10);
        Map<String, Object?> body(List<String> selections, List sets) => {
          'format': 'alkion-workout',
          'version': 1,
          'date': '2026-03-14',
          'selections': [for (final id in selections) _selection(id)],
          'sets': sets,
        };
        final id = uuid();
        final base = body(['sel-a'], [set('set-1', 'sel-a')]);
        final v1 =
            ((await a.push([change('workouts', id, base)])).result(0)['record']!
                    as Map)['version']
                as String;
        await a.push([
          change(
            'workouts',
            id,
            body(
              ['sel-a', 'sel-c'],
              [set('set-1', 'sel-a'), set('set-3', 'sel-c')],
            ),
            baseVersion: v1,
            editedAt: at(1),
          ),
        ]);
        final res = await b.push([
          change(
            'workouts',
            id,
            body(
              ['sel-a', 'sel-d'],
              [set('set-1', 'sel-a'), set('set-4', 'sel-d')],
            ),
            baseVersion: v1,
            editedAt: at(2),
          ),
        ]);
        expect(res.result(0)['result'], 'merged');
        final merged = (res.result(0)['record']! as Map)['body']! as Map;
        final sets = merged['sets']! as List;
        expect(sets.map((x) => (x as Map)['id']).toSet(), {
          'set-1',
          'set-3',
          'set-4',
        });
        final selections = (merged['selections']! as List)
            .map((x) => (x as Map)['id'])
            .toSet();
        for (final x in sets) {
          expect(selections, contains((x as Map)['selection_id']));
        }
        expect(selections, {'sel-a', 'sel-c', 'sel-d'});
      });

      test('restore revives a deleted record', () async {
        final id = uuid();
        final v1 = await create(id);
        final deleted = await a.push([
          change(
            'workouts',
            id,
            workout(10, 10),
            kind: 'delete',
            baseVersion: v1,
            editedAt: at(1),
          ),
        ]);
        final dv = (deleted.result(0)['record']! as Map)['version'] as String;
        final revived = await b.push([
          change(
            'workouts',
            id,
            workout(10, 11),
            kind: 'restore',
            baseVersion: dv,
            editedAt: at(2),
          ),
        ]);
        expect(revived.result(0)['result'], 'applied');
        expect((revived.result(0)['record']! as Map)['deleted'], false);
      });
    });
  }, skip: isExternal ? onlyInProcess : null);

  group('R1 password step', () {
    late Target secured;
    setUpAll(() async {
      secured = await Target.start(credentials: true, local: true);
    });
    tearDownAll(() => secured.stop());

    test('discovery offers the step and the session needs a token', () async {
      final client = WireClient(secured.address);
      addTearDown(client.close);
      final discovery = (await client.discovery()).map;
      final sign = discovery['sign_in']! as Map;
      expect(sign['methods'], ['steps']);
      expect((sign['steps']! as Map)['challenge_endpoint'], isA<String>());
      final bare = await client.session();
      expect(bare.status, 401);
      expect(bare.map['error'], 'unauthorized');
      client.token = 'made-up';
      expect((await client.session()).status, 401);
    });

    test('a wrong password is refused and gives no token', () async {
      final client = WireClient(secured.address);
      addTearDown(client.close);
      final discovery = (await client.discovery()).map;
      expect(await client.signIn(discovery, 'sam', 'wrong'), isNull);

      // Look at the refusal itself: the same step again, with a message.
      final first = await client.challenge(discovery, {
        'client_id': 'alkion',
        'response_type': 'code',
        'code_challenge': 'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM',
        'code_challenge_method': 'S256',
      });
      expect(first.status, 403);
      expect(first.map['error'], 'insufficient_authorization');
      expect((first.map['step']! as Map)['kind'], 'credentials');
      final refused = await client.challenge(discovery, {
        'response_type': 'code',
        'code_challenge': 'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM',
        'code_challenge_method': 'S256',
        'auth_session': first.map['auth_session']! as String,
        'username': 'sam',
        'password': 'wrong',
      });
      expect(refused.status, 403);
      expect(refused.map.containsKey('authorization_code'), isFalse);
      expect((refused.map['step']! as Map)['message'], isNotEmpty);

      final badCode = await client.exchange(discovery, {
        'grant_type': 'authorization_code',
        'code': 'made-up',
        'client_id': 'alkion',
        'code_verifier': 'x',
      });
      expect(badCode.status, 400);
      expect(badCode.map.containsKey('access_token'), isFalse);

      final unknown = await client.challenge(discovery, {
        'response_type': 'code',
        'code_challenge': 'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM',
        'code_challenge_method': 'S256',
        'auth_session': 'made-up',
        'username': 'sam',
        'password': 'correct horse',
      });
      expect(unknown.status, 400);
      expect(unknown.map['error'], 'invalid_session');
    });

    test('the right password gives a token that opens the session', () async {
      final client = WireClient(secured.address);
      addTearDown(client.close);
      await client.open(user: 'sam', password: 'correct horse');
      expect(client.token, isNotNull);
      final session = await client.session();
      expect(session.status, 200);
      // Data calls need the token too.
      client.token = null;
      final fetch = await client.fetch([('goals', Goal.fresh().id)]);
      expect(fetch.status, 401);
    });
  }, skip: isExternal ? onlyInProcess : null);
}

/// A catalog selection entry of a workout body, as the schema asks.
Map<String, Object?> _selection(String id) => {
  'id': id,
  'selection': {'format': 'alkion-catalog-selection', 'version': 1},
};

const _exerciseName = 'exercise:alkion-exercises:example-variant-press-barbell';

/// A set of a workout body with every member the schema requires. The
/// exercise is a catalog-bound one, so its ID is derived (section 6.7).
Map<String, Object?> _set(String id, int number, String selection, int reps) =>
    {
      'id': id,
      'exercise_id': derivedId(_exerciseName),
      'tracking_context_id': 'default',
      'block_id': 'block-1',
      'set_number': number,
      'is_warmup': false,
      'rir': null,
      'selection_id': selection,
      'measurements': {
        'repetitions': {'state': 'valid', 'raw': '$reps', 'unit': 'count'},
      },
    };

Future<List<Map<String, Object?>>> _listAll(
  WireClient c,
  String collection, {
  int limit = 100,
}) async {
  final entries = <Map<String, Object?>>[];
  String? page;
  do {
    final res = await c.listing(collection, page: page, limit: limit);
    if (res.status != 200) {
      throw StateError('listing ${res.status} ${res.text}');
    }
    entries.addAll(res.list('entries'));
    page = res.map['next_page'] as String?;
  } while (page != null);
  return entries;
}
