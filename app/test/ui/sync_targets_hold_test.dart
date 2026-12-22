import 'dart:async';

import 'package:alkion/data/muscle_target_repository.dart';
import 'package:alkion/data/records_in_use.dart';
import 'package:alkion/domain/local_action.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/theme/alkion_icon.dart';
import 'package:alkion/ui/targets_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../support/icon_finders.dart';
import '../support/screen_harness.dart';

// Sync engine plan C6, E8 and E-A12: a goal's write holds the goal before
// its first read, so no sync cycle applies between the read and the commit;
// a muscle whose goal was removed holds its stored row, which a server copy
// of that muscle's goal is applied to.

/// Says, at every read of a goal's values and at the commit, which goals
/// were held then. The lookup of a muscle's row IDs is not counted: it only
/// names what to hold, and the values are read after the hold.
class _Watching extends RealZoneDatabase {
  _Watching(super.database, super.zone, this.inUse, this.ids);
  final RecordsInUse inUse;
  final List<String> ids;
  bool armed = false;
  final seen = <String>[];

  void _look(String at, [String sql = '']) {
    if (!armed || sql.startsWith('SELECT id ')) return;
    seen.add(
      '$at ${[for (final id in ids) inUse.inUse(RecordKind.muscleTarget, id)]}',
    );
  }

  @override
  Future<Map<String, dynamic>?> getOptional(
    String sql, [
    List<Object?> parameters = const [],
  ]) {
    if (sql.contains('muscle_targets')) _look('read', sql);
    return super.getOptional(sql, parameters);
  }

  @override
  Future<List<Map<String, dynamic>>> getAll(
    String sql, [
    List<Object?> parameters = const [],
  ]) {
    if (sql.contains('muscle_targets')) _look('read', sql);
    return super.getAll(sql, parameters);
  }

  @override
  Future<LocalActionResult> apply(
    LocalAction action,
    Future<Object?> Function(LocalTransaction) mutate, {
    StoreToken? expected,
  }) {
    _look('commit');
    return super.apply(action, mutate, expected: expected);
  }
}

void main() {
  for (final (name, removed) in [('a goal', false), ('a removed goal', true)]) {
    testWidgets('E-A12 the write of $name holds its stored row from before '
        'the first read until the commit ends', (tester) async {
      final h = ScreenHarness();
      addTearDown(h.close);
      await h.open(tester, seed: (_) async {});
      setPhone(tester, width: 412);
      final inUse = RecordsInUse();
      late _Watching database;
      await tester.runAsync(() async {
        final repo = MuscleTargetRepository.local(h.database);
        final made = repo.prepareTarget(muscle: 'chest', sets: 10);
        await repo.commitPrepared(made);
        final id = made.action.target.id;
        if (removed) {
          final row = (await repo.watchTargets().first).single;
          await repo.commitPrepared(
            repo.prepareTarget(muscle: 'chest', sets: 0, existing: row),
          );
        }
        database = _Watching(h.database, Zone.current, inUse, [id]);
      });
      await tester.pumpWidget(
        h.wrap(
          const Scaffold(body: TargetsTab()),
          extra: [
            Provider<LocalDatabase>.value(value: database),
            Provider<RecordsInUse?>.value(value: inUse),
          ],
        ),
      );
      await settleReal(tester);
      database.armed = true;
      final row = find
          .ancestor(of: find.text('Chest'), matching: find.byType(Padding))
          .first;
      await tester.tap(
        find.descendant(of: row, matching: findGlyph(AlkionGlyph.add)),
      );
      await settleReal(tester);
      expect(database.seen, isNotEmpty);
      expect(
        database.seen,
        everyElement(endsWith('[true]')),
        reason: 'held at every read and at the commit',
      );
      expect(database.seen.last, startsWith('commit'));
      expect(inUse.inUse(RecordKind.muscleTarget, database.ids.single), false);
      await h.unmount(tester);
    });
  }
}
