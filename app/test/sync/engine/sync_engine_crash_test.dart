import 'package:alkion/sync/engine/sync_engine.dart';
import 'package:alkion/sync/engine/sync_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../tool/sync_reference/reference_server.dart';
import 'engine_support.dart';

// Sync engine plan E-A13: a cycle is stopped at every point where it can
// stop (before and after each request, before each write of the engine's
// state and after each server record was written) and a new engine over the
// same store must converge from what was left, without the full check.

void main() {
  final phones = <Phone>[];
  final servers = <ReferenceServer>[];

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

  Future<Phone> phone(ReferenceServer server) async {
    final phone = await Phone.open(server);
    phones.add(phone);
    return phone;
  }

  Future<void> closeAll() async {
    for (final phone in phones) {
      await phone.close();
    }
    for (final server in servers) {
      await server.close();
    }
    phones.clear();
    servers.clear();
  }

  /// No record has two changes without an answer, and every change that is
  /// out has the bytes it was frozen with.
  Future<void> expectFrozenChangesSound(Phone phone, String at) async {
    final open = await phone.changes({
      SyncChangeState.waiting,
      SyncChangeState.sent,
    });
    final records = {for (final c in open) '${c.collection.name}/${c.wireId}'};
    expect(records, hasLength(open.length), reason: at);
    final rows = await phone.store.getAll(
      'SELECT c.change_id FROM sync_changes c LEFT JOIN sync_change_states s '
      'ON s.profile_id=c.profile_id AND s.change_id=c.change_id '
      'WHERE s.change_id IS NULL',
    );
    expect(rows, isEmpty, reason: at);
  }

  /// Runs [scene] once per point where B's cycle can stop, stops it there,
  /// and checks that a new engine converges. Returns how many points the
  /// cycle has. With [epochChange] the server's epoch changes under the
  /// first cycle, which then ends early and is followed by a first
  /// connection.
  Future<int> sweep(
    Future<(Phone, Phone)> Function() scene,
    Future<void> Function(Phone a, Phone b, String at) expectEnd, {
    bool firstConnection = false,
    bool epochChange = false,
  }) async {
    // How many points an undisturbed cycle passes.
    var (a, b) = await scene();
    final counter = FaultPlan();
    b
      ..faults = counter
      ..feedLimit = 2
      ..restart();
    if (epochChange) {
      expect((await b.sync()).outcome, SyncCycleOutcome.epochChanged);
      b
        ..faults = null
        ..restart();
      await b.synced();
      await a.synced();
      await b.synced();
    } else {
      await b.synced();
    }
    await a.synced();
    await expectEnd(a, b, 'undisturbed');
    final points = counter.points;
    await closeAll();

    for (var point = 0; point < points; point++) {
      final at = 'stopped at point $point of $points';
      (a, b) = await scene();
      final plan = FaultPlan()..failAt = point;
      b
        ..faults = plan
        ..feedLimit = 2
        ..restart();
      // A stop is a stop wherever it falls, also right after a server
      // record was written: the cycle ends there.
      expect((await b.sync()).ok, isFalse, reason: at);
      expect(plan.fired, isTrue, reason: at);
      await expectFrozenChangesSound(b, at);

      // The app starts again: nothing the old engine knew is left.
      b
        ..faults = null
        ..restart();
      var recovered = await b.sync();
      if (epochChange && recovered.outcome == SyncCycleOutcome.epochChanged) {
        // Stopped before the server answered with its new epoch.
        recovered = await b.sync();
      }
      expect(recovered.ok, isTrue, reason: '$at: ${recovered.error}');
      // After a first connection was done the listing is not read again:
      // what was left must be enough.
      if (!firstConnection && !epochChange) {
        expect(recovered.fullCheck, isFalse, reason: at);
      }
      await a.synced();
      await b.synced();
      await a.synced();
      await expectFrozenChangesSound(b, at);
      expect(await b.drift(), isEmpty, reason: at);
      expect(await a.drift(), isEmpty, reason: at);
      expect(await b.snapshot(), await a.snapshot(), reason: at);
      expect(await b.keptAside(), isEmpty, reason: at);
      await expectEnd(a, b, at);
      await closeAll();
    }
    return points;
  }

  test('E-A13 a cycle stopped at any point leaves records, kept-aside copies, '
      'frozen changes and the cursor consistent', () async {
    late String log;
    Future<(Phone, Phone)> scene() async {
      final server = await ReferenceServer.start(policy: SyncPolicy.merge);
      servers.add(server);
      final a = await phone(server);
      final chest = await a.target('chest', 10, note: 'bar');
      final back = await a.target('back', 8);
      log = await a.log('2026-12-01', exercise: chest, a: '60', b: '62');
      await a.synced();
      final b = await phone(server);
      await b.synced();

      // The other side's work, with a workout the feed delivers before
      // its exercise.
      await a.editTarget(chest, {'target_sets': 11});
      final legs = await a.target('legs', 6);
      await a.log('2026-12-02', exercise: legs, a: '40');
      await a.editLog(log, {'weight_kg': '61'});
      await a.deleteTarget(back);
      await a.synced();
      await a.serverPut(
        wo,
        newId(),
        logBody('2026-12-04', exercise: wire('core'), a: '20'),
      );
      await a.serverPut(ex, wire('core'), targetBody('core', 3));
      await later();

      // This phone's work, not sent yet: another part of two records,
      // an edit of a record deleted meanwhile, and new records.
      final own = (await b.targetOf('chest'))!['id'] as String;
      await b.editTarget(own, {'user_id': 'cable'});
      await b.editTarget((await b.targetOf('back'))!['id'] as String, {
        'target_sets': 9,
      });
      await b.editLog(log, {'created_at': '70'});
      final arms = await b.target('arms', 4);
      await b.log('2026-12-03', exercise: arms, a: '90');

      // Protocol 8.2: once, right after this phone's changes went out and
      // before their answers are settled, it edits a third part of the
      // workout. The stops after it lose the answer with the edit made.
      var once = true;
      b.afterCall = (call) async {
        if (call != 'push' || !once) return;
        once = false;
        await later();
        await b.editLog(log, {'date': '2026-12-08'});
      };
      return (a, b);
    }

    final points = await sweep(scene, (a, b, at) async {
      final held = await b.serverRecords();
      expect(held, hasLength(9), reason: at);
      expect(held['workouts/$log']!.body['date'], '2026-12-08', reason: at);
      final chest = held['exercises/${wire('chest')}']!;
      expect(chest.body['target_sets'], 11, reason: at);
      expect((chest.body['binding']! as Map)['note'], 'cable', reason: at);
      expect(held['exercises/${wire('back')}']!.deleted, isTrue, reason: at);
      expect(held['workouts/$log']!.body['sets'], [
        {'id': 'a', 'value': '61'},
        {'id': 'b', 'value': '70'},
      ], reason: at);
    });
    expect(points, greaterThan(30));
  }, timeout: const Timeout(Duration(minutes: 10)));

  test('E-A13 E-A21 a first connection with data on both sides, stopped at any '
      'point, ends with the union and nothing stored twice', () async {
    Future<(Phone, Phone)> scene() async {
      final server = await ReferenceServer.start(policy: SyncPolicy.merge);
      servers.add(server);
      final a = await phone(server);
      final chest = await a.target('chest', 10, note: 'bar');
      await a.target('back', 8);
      await a.log('2026-12-01', exercise: chest, a: '60', b: '62');
      await a.synced();
      await later();

      final b = await phone(server);
      await b.target('chest', 10, note: 'bar');
      await b.target('back', 9);
      final arms = await b.target('arms', 4);
      await b.log('2026-12-03', exercise: arms, a: '90');
      final gone = await b.target('legs', 6);
      await b.deleteTarget(gone);
      return (a, b);
    }

    final points = await sweep(scene, (a, b, at) async {
      final held = await b.serverRecords();
      expect(held, hasLength(6), reason: at);
      expect(
        held['exercises/${wire('back')}']!.body['target_sets'],
        9,
        reason: at,
      );
      expect((await b.rows('muscle_targets')).length, 4, reason: at);
      expect((await b.rows('bodyweight_logs')).length, 2, reason: at);
    }, firstConnection: true);
    expect(points, greaterThan(20));
  }, timeout: const Timeout(Duration(minutes: 10)));

  test('E-A13 E-A23 a cycle the epoch changes under, stopped at any point, '
      'retires its changes once and loses no record', () async {
    late String log;
    Future<(Phone, Phone)> scene() async {
      final server = await ReferenceServer.start(policy: SyncPolicy.merge);
      servers.add(server);
      final a = await phone(server);
      final chest = await a.target('chest', 10, note: 'bar');
      final back = await a.target('back', 8);
      log = await a.log('2026-12-01', exercise: chest, a: '60', b: '62');
      await a.synced();
      final b = await phone(server);
      await b.synced();
      await a.editTarget(chest, {'target_sets': 11});
      await a.deleteTarget(back);
      await a.synced();
      await a.editLog(log, {'weight_kg': '61'});
      await a.synced();
      // A copy the old epoch leaves kept aside here: the record is in use.
      b.busy = (local) => local.id == log;
      await b.synced();
      expect(await b.keptAside(), hasLength(1));
      await later();

      // This phone's work, not sent yet.
      await b.editLog(log, {'created_at': '70'});
      final arms = await b.target('arms', 4);
      await b.log('2026-12-03', exercise: arms, a: '90');

      // Once, after this phone's session was read, the server loses
      // everything and changes its epoch: the push is answered 409.
      var once = true;
      b.afterCall = (call) async {
        if (call != 'session' || !once) return;
        once = false;
        b.busy = null;
        server.reset();
      };
      return (a, b);
    }

    final points = await sweep(scene, (a, b, at) async {
      final held = await b.serverRecords();
      expect(held, hasLength(5), reason: at);
      final chest = held['exercises/${wire('chest')}']!;
      expect(chest.body['target_sets'], 11, reason: at);
      expect(held['exercises/${wire('back')}']!.deleted, isTrue, reason: at);
      expect(held['exercises/${wire('arms')}']!.deleted, isFalse, reason: at);
      expect((held['workouts/$log']!.body['sets']! as List).last, {
        'id': 'b',
        'value': '70',
      }, reason: at);
      // Every change that was out when the epoch changed was retired, and
      // none of them is left without an answer.
      expect(
        await b.changes({SyncChangeState.waiting, SyncChangeState.sent}),
        isEmpty,
        reason: at,
      );
    }, epochChange: true);
    expect(points, greaterThan(10));
  }, timeout: const Timeout(Duration(minutes: 10)));
}
