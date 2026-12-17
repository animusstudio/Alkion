import 'package:flutter_test/flutter_test.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/data/volume_attribution.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/session/live_weekly_volume.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/ui/today_labels.dart';

import '../support/catalog_rows.dart';

/// What `addBlock` reads for a selection, from a store with no history:
/// no load reference and no recorded dependency.
class _Lookups implements SessionRepository {
  @override
  LocalDatabase get db => _EmptyStore();

  @override
  Future<CatalogLoadReference> catalogLoadReference(
    CatalogSelectionEvidence selection, {
    String? excludeSessionId,
    bool includeLastSets = false,
  }) async => const CatalogLoadReference();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Every read inside a read transaction finds no row.
final class _EmptyStore implements LocalDatabase {
  @override
  Future<T> readTransaction<T>(
    Future<T> Function(LocalRead tx) callback, {
    StoreToken? expected,
  }) => callback(_EmptyRead());

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _EmptyRead implements LocalRead {
  @override
  String get profileId => 'synthetic-profile';

  @override
  Future<Map<String, dynamic>?> getOptional(
    String sql, [
    List<Object?> parameters = const [],
  ]) async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A synthetic exercise; [muscle] is its stored `muscle_group`, which never
/// decides weekly volume.
Exercise _ex(String id, {String muscle = ''}) =>
    Exercise(id: id, name: id, slug: id, compound: true, isTemplate: false);

SetState _set(String id, {bool done = false, bool warmup = false}) => SetState(
  id: id,
  weightKg: 20,
  reps: 8,
  rir: warmup ? null : 1,
  isWarmup: warmup,
  done: done,
);

/// A catalog block of [id]: it carries [id]'s synthetic selection, and each
/// set the typed evidence of its 20 kg × 8.
BlockState _block(
  String id, {
  String muscle = '',
  List<SetState> warm = const [],
  List<SetState> work = const [],
}) {
  final e = _ex(id, muscle: muscle);
  final selection = syntheticSelection(id);
  for (final set in [...warm, ...work]) {
    set.catalog = syntheticSetEvidence(id, '20', '8', selection: selection);
  }
  return BlockState(
    exercise: e,
    catalogSelection: selection,
    resolved: ResolvedSlot(
      exercise: e,
      workSets: work.length,
      warmupSets: warm.length,
      repLow: 8,
      repHigh: 10,
      rirLow: 1,
      rirHigh: 2,
    ),
    warmupSets: [...warm],
    workingSets: [...work],
    expanded: true,
  );
}

SessionDraft _draft(
  List<BlockState> blocks, {
  String? sessionId,
  String? sessionDate,
  Map<String, int> setBases = const {},
}) => SessionDraft(
  templateId: null,
  name: 'Synthetic',
  focus: '',
  startedAt: DateTime(2026, 11, 4, 9),
  blocks: blocks,
  sessionId: sessionId,
  sessionDate: sessionDate,
  setBases: setBases,
);

final _week = DateTime(2026, 11, 2); // Monday
final _now = DateTime(2026, 11, 4, 10);

/// Catalog target groups by exercise id, standing in for
/// `catalogVolumeTargets` over a reviewed classification.
const _targetGroups = {
  'bench': {'chest'},
  'fly': {'chest'},
  'squat': {'quads'},
};
Set<String> _catalogTargets(String exerciseId, String? variantId) =>
    _targetGroups[exerciseId] ?? const {};

DraftVolume _of(SessionDraft d, {VolumeTargets? targets = _catalogTargets}) =>
    DraftVolume.of(d, weekStart: _week, now: _now, targets: targets);

void main() {
  group('DraftVolume', () {
    test('splits done and not-done working sets; warm-ups never count', () {
      final v = _of(
        _draft([
          _block(
            'bench',
            warm: [_set('w1', done: true), _set('w2')],
            work: [_set('a', done: true), _set('b', done: true), _set('c')],
          ),
          _block(
            'fly',
            // A warm-up flagged set inside the working list is still skipped.
            work: [_set('d'), _set('e', warmup: true, done: true)],
          ),
          _block('squat', work: [_set('f')]),
        ]),
      );
      expect(v.live, {'chest': 2});
      expect(v.pending, {'chest': 2, 'quads': 1});
      expect(v.unknownLive, 0);
    });

    test(
      'a block with no catalog target group counts as unknown once done',
      () {
        for (final targets in [_catalogTargets, null]) {
          final v = _of(
            _draft([
              // A stored muscle group is not a target group.
              _block(
                'labeled',
                muscle: 'chest',
                work: [_set('a', done: true), _set('b')],
              ),
            ]),
            targets: targets,
          );
          // Never a blank-named group; the not-done set stays out of the note.
          expect(v.live, isEmpty);
          expect(v.pending, isEmpty);
          expect(v.unknownLive, 1);
        }
      },
    );

    test('each block counts for its catalog target groups', () {
      final asked = <String>[];
      Set<String> targets(String exerciseId, String? variantId) {
        asked.add(exerciseId);
        return switch (exerciseId) {
          'one' => {'biceps'},
          'two' => {'shoulders', 'triceps'},
          _ => const {},
        };
      }

      final v = _of(
        _draft([
          _block('one', work: [_set('a', done: true), _set('b')]),
          _block('two', work: [_set('c', done: true)]),
          _block('labeled', muscle: 'chest', work: [_set('d', done: true)]),
        ]),
        targets: targets,
      );
      expect(v.live, {'biceps': 1, 'shoulders': 1, 'triceps': 1});
      expect(v.pending, {'biceps': 1});
      expect(v.unknownLive, 1);
      // Every block asks the catalog, a stored-group one included.
      expect(asked, ['one', 'two', 'labeled']);
    });

    test('a resumed workout skips rows the stat already holds', () {
      final v = _of(
        _draft(
          [
            _block(
              'bench',
              work: [_set('logged', done: true), _set('new', done: true)],
            ),
          ],
          sessionId: 'saved',
          sessionDate: '2026-11-03',
          setBases: {'logged': 1},
        ),
      );
      expect(v.live, {'chest': 1});
    });

    test('a resumed workout from an earlier week adds nothing this week', () {
      final blocks = [
        _block('bench', work: [_set('a', done: true), _set('b')]),
      ];
      for (final date in [null, '2026-11-01']) {
        final v = _of(_draft(blocks, sessionId: 'saved', sessionDate: date));
        expect(v.live, isEmpty, reason: '$date');
        expect(v.pending, isEmpty, reason: '$date');
      }
    });
  });

  group('LiveWeeklyVolume.combine', () {
    const volume = [(muscle: 'chest', sets: 8), (muscle: 'back', sets: 10)];
    const targets = {'chest': 12, 'back': 10, 'quads': 9};

    test('with no workout the rows are exactly weeklyVolumeRows', () {
      final c = LiveWeeklyVolume.combine(
        volume: volume,
        unknownSets: 2,
        targets: targets,
      );
      expect(c.rows, weeklyVolumeRows(volume, targets));
      expect(c.live, isNull);
      expect(c.unknownSets, 2);
    });

    test('adds live and pending parts; live-only muscles get rows', () {
      final c = LiveWeeklyVolume.combine(
        volume: volume,
        unknownSets: 2,
        targets: targets,
        draft: const DraftVolume(
          live: {'chest': 3, 'biceps': 1},
          pending: {'chest': 3, 'biceps': 2, 'calves': 4},
          unknownLive: 1,
        ),
      );
      // Ordered by planned total (chest 14, back 10, calves 4, biceps 3),
      // then the untouched target.
      expect(c.rows, [
        (muscle: 'chest', sets: 8, target: 12),
        (muscle: 'back', sets: 10, target: 10),
        // No target: the planned total is the target.
        (muscle: 'calves', sets: 0, target: 4),
        (muscle: 'biceps', sets: 0, target: 3),
        (muscle: 'quads', sets: 0, target: 9),
      ]);
      expect(c.live, [
        (live: 3, pending: 3),
        (live: 0, pending: 0),
        (live: 0, pending: 4),
        (live: 1, pending: 2),
        (live: 0, pending: 0),
      ]);
      // Done unknown sets join the note; planned ones wait until done.
      expect(c.unknownSets, 3);
    });

    test('a target under a key that is no catalog group adds no row', () {
      const stored = {'chest': 12, 'legs': 6, '': 3};
      for (final draft in [null, DraftVolume.empty]) {
        final c = LiveWeeklyVolume.combine(
          volume: volume,
          unknownSets: 0,
          targets: stored,
          draft: draft,
        );
        expect(c.rows.map((r) => r.muscle), [
          'back',
          'chest',
        ], reason: '$draft');
      }
    });

    test('an empty draft keeps the static rows with zero live parts', () {
      final c = LiveWeeklyVolume.combine(
        volume: volume,
        unknownSets: 0,
        targets: targets,
        draft: DraftVolume.empty,
      );
      expect(c.rows, weeklyVolumeRows(volume, targets));
      expect(c.live, everyElement((live: 0, pending: 0)));
    });
  });

  group('follows controller changes', () {
    late ActiveSessionController controller;
    late BlockState bench;
    setUp(() {
      bench = _block('bench', work: [_set('a'), _set('b')]);
      controller = ActiveSessionController()..seedForTest(_draft([bench]));
    });
    tearDown(() => controller.dispose());

    /// `[live, pending]`, compared deeply.
    List<Map<String, int>> read() {
      final v = _of(controller.draft);
      return [v.live, v.pending];
    }

    test('set done, set added and removed, block added and removed', () async {
      var notified = 0;
      controller.addListener(() => notified++);
      expect(read(), [
        <String, int>{},
        {'chest': 2},
      ]);

      controller.toggleDone(bench, bench.workingSets.first);
      expect(read(), [
        {'chest': 1},
        {'chest': 1},
      ]);

      controller.addSet(bench);
      expect(read(), [
        {'chest': 1},
        {'chest': 2},
      ]);

      controller.removeSet(bench, bench.workingSets.last);
      expect(read(), [
        {'chest': 1},
        {'chest': 1},
      ]);

      controller.addWarmupSet(bench);
      expect(read(), [
        {'chest': 1},
        {'chest': 1},
      ]);

      await controller.addBlock(
        _ex('squat'),
        sessionRepo: _Lookups(),
        catalogSelection: syntheticSelection('squat'),
      );
      final squat = controller.draft.blocks.last;
      expect(read()[1]['quads'], squat.workingSets.length);
      expect(squat.workingSets, isNotEmpty);

      controller.removeBlock(squat);
      expect(read(), [
        {'chest': 1},
        {'chest': 1},
      ]);
      expect(notified, 6);
    });
  });
}
