import 'dart:io';
import 'package:alkion/data/active_session_draft.dart';
import '../support/screen_harness.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/session/catalog_set_defaults.dart'
    show CatalogValueOrigin;
import 'package:alkion/data/session_repository.dart'
    show CatalogLastSet, CatalogLoadReference;
import 'package:alkion/domain/catalog_execution.dart';
import '../support/catalog_rows.dart';

Future<ActiveSessionController> _persistedController(
  ActiveSessionController source,
) async {
  final draft = source.snapshot();
  source.dispose();
  final dir = await Directory.systemTemp.createTemp('alkion-controller-edit-');
  final db = await FixtureDatabase.open(dir);
  final drafts = DraftStore.local(db);
  await drafts.load();
  // Each block's exercise as a custom definition whose synthetic context
  // pins the block's selection ([_catalogBlock]).
  for (final b in draft.blocks) {
    await seedExercise(db, b.exercise.id, b.exercise.name);
  }
  await drafts.save(draft);
  final c = ActiveSessionController.fromDraft(draft, draftStore: drafts);
  addTearDown(() async {
    c.dispose();
    await db.close();
    await dir.delete(recursive: true);
  });
  return c;
}

Exercise _ex(String id) =>
    Exercise(id: id, name: id, slug: id, compound: true, isTemplate: false);

/// The selection of [exId]'s synthetic context as `seedExercise` stores it.
CatalogSelectionEvidence _selection(String exId) =>
    syntheticSelection(exId, label: exId, externalLoad: true);

/// [exId]'s block in its synthetic catalog context.
BlockState _catalogBlock(
  String exId, {
  List<SetState>? warm,
  List<SetState>? work,
}) {
  final e = _ex(exId);
  return BlockState(
    exercise: e,
    catalogSelection: _selection(exId),
    resolved: ResolvedSlot(
      exercise: e,
      workSets: 3,
      warmupSets: 1,
      repLow: 5,
      repHigh: 8,
      rirLow: 1,
      rirHigh: 2,
    ),
    warmupSets: warm ?? [],
    workingSets: work ?? [],
    expanded: true,
  );
}

/// A pending catalog set of [load] kg × 5 in [exId]'s context.
SetState _pending(String id, String exId, String load, {bool warmup = false}) =>
    syntheticLiveSet(
      id,
      _selection(exId),
      load: load,
      rir: warmup ? null : 1,
      warmup: warmup,
    );

/// A logged catalog set of [load] kg × 5 in [exId]'s context.
SetState _logged(String id, String exId, String load) =>
    syntheticLiveSet(id, _selection(exId), load: load, rir: 1, done: true);

ActiveSessionController _seeded(List<BlockState> blocks) =>
    ActiveSessionController()..seedForTest(
      SessionDraft(
        templateId: null,
        name: 'Upper A',
        focus: '',
        startedAt: DateTime.now().subtract(const Duration(minutes: 30)),
        blocks: blocks,
      ),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('removeSet', () {
    test('removes a working set and notifies', () {
      final b = _catalogBlock(
        'bench',
        work: [_pending('s1', 'bench', '100'), _pending('s2', 'bench', '100')],
      );
      final c = _seeded([b]);
      var notifies = 0;
      c.addListener(() => notifies++);
      c.removeSet(b, b.workingSets.first);
      expect(b.workingSets.map((s) => s.id), ['s2']);
      expect(notifies, 1);
    });

    test('removes a warm-up set', () {
      final b = _catalogBlock(
        'bench',
        warm: [_pending('w1', 'bench', '40', warmup: true)],
        work: [_pending('s1', 'bench', '100')],
      );
      final c = _seeded([b]);
      c.removeSet(b, b.warmupSets.single);
      expect(b.warmupSets, isEmpty);
      expect(b.workingSets.single.id, 's1');
    });

    test(
      'a removed done set is not written at finish, and set numbers stay contiguous',
      () async {
        final b = _catalogBlock(
          'bench',
          work: [
            _logged('s1', 'bench', '100'),
            _logged('s2', 'bench', '95'),
            _logged('s3', 'bench', '95'),
          ],
        );
        final c = _seeded([b]);
        c.removeSet(b, b.workingSets[1]);
        final local = await _persistedController(c);
        await local.flushPersistence();
        final db = local.draftStore!.database!;
        final id = await local.commitFinish(WorkoutRepository.local(db));
        final sets = await db.getAll(
          'SELECT * FROM sets WHERE session_id=? AND deleted=0 ORDER BY set_number',
          [id],
        );
        expect(sets.map((r) => r['id']), ['s1', 's3']);
        expect(sets.map((r) => r['set_number']), [1, 2]);
      },
    );
  });

  group('moveBlockTo', () {
    late BlockState a, b, d;
    late ActiveSessionController c;
    setUp(() {
      a = _catalogBlock('a');
      b = _catalogBlock('b');
      d = _catalogBlock('d');
      c = _seeded([a, b, d]);
    });

    test('moves a block down and up and notifies', () {
      var notifies = 0;
      c.addListener(() => notifies++);
      c.moveBlockTo(0, 1);
      expect(c.draft.blocks.map((x) => x.exercise.id), ['b', 'a', 'd']);
      c.moveBlockTo(2, 1);
      expect(c.draft.blocks.map((x) => x.exercise.id), ['b', 'd', 'a']);
      expect(notifies, 2);
    });

    test('is a no-op past either end', () {
      var notifies = 0;
      c.addListener(() => notifies++);
      c.moveBlockTo(0, -1);
      c.moveBlockTo(2, 3);
      expect(c.draft.blocks.map((x) => x.exercise.id), ['a', 'b', 'd']);
      expect(notifies, 0);
    });

    test('the finished workout keeps the new order', () async {
      a.workingSets.add(_logged('sa', 'a', '50'));
      d.workingSets.add(_logged('sd', 'd', '50'));
      c.moveBlockTo(2, 0);
      final local = await _persistedController(c);
      await local.flushPersistence();
      final db = local.draftStore!.database!;
      final id = await local.commitFinish(WorkoutRepository.local(db));
      final sets = await db.getAll(
        'SELECT * FROM sets WHERE session_id=? AND deleted=0 ORDER BY set_number',
        [id],
      );
      expect(sets.map((r) => r['id']), ['sd', 'sa']);
      expect(local.lastFinished!.draft.blocks.map((x) => x.exercise.id), [
        'd',
        'a',
        'b',
      ]);
    });
  });

  group('catalog prefill', () {
    final selection = CatalogSelectionEvidence(
      exerciseId: 'cat',
      contextId: 'cat-context',
      contextRevision: 1,
      displayLabel: 'Synthetic curl',
      profile: CatalogMeasurementProfileEvidence.forKey('load_reps'),
    );
    CatalogMetricEvidence v(String metric, String text, [String? unit]) =>
        CatalogMetricEvidence.fromInput(
          text,
          metric: metric,
          unit: unit ?? CatalogMetricEvidence.defaultUnit(metric),
        );
    CatalogLastSet last(bool warmup, String load, String reps) =>
        CatalogLastSet(
          isWarmup: warmup,
          metrics: {
            'reported_load': v('reported_load', load, 'lb'),
            'repetitions': v('repetitions', reps),
          },
        );
    final reference = CatalogLoadReference(
      lastSets: [
        last(true, '45', '10'),
        last(false, '88.5', '007'),
        last(false, '90', '5'),
      ],
      lastMetrics: {
        'reported_load': v('reported_load', '90', 'lb'),
        'repetitions': v('repetitions', '5'),
      },
    );
    BlockState block({bool prefill = true}) {
      final e = _ex('cat');
      return buildCatalogBlock(
        resolved: ResolvedSlot(
          exercise: e,
          workSets: 3,
          warmupSets: 2,
          repLow: 5,
          repHigh: 8,
          rirLow: null,
          rirHigh: null,
        ),
        selection: selection,
        reference: prefill ? reference : const CatalogLoadReference(),
      );
    }

    Map<String, Object?> raw(SetState s) => {
      for (final e in s.catalog!.metrics.entries)
        e.key: '${e.value.raw} ${e.value.unit}',
    };

    test('a fresh prefilled draft is pristine and discards silently', () {
      final b = block();
      final c = _seeded([b]);
      expect(b.warmupSets.map(raw), [
        {'reported_load': '45 lb', 'repetitions': '10 count'},
        // No same-numbered warm-up last time: the live workout usability D1
        // seed (a warm-up never takes the top set or the plan's reps).
        {'reported_load': '0 kg', 'repetitions': '8 count'},
      ]);
      expect(b.workingSets.map(raw), [
        {'reported_load': '88.5 lb', 'repetitions': '007 count'},
        {'reported_load': '90 lb', 'repetitions': '5 count'},
        {'reported_load': '90 lb', 'repetitions': '5 count'},
      ]);
      // History values are the sets' own; only the seed is marked.
      expect(b.allSets.map((s) => s.catalogOrigins), [
        isEmpty,
        {
          'reported_load': CatalogValueOrigin.seed,
          'repetitions': CatalogValueOrigin.seed,
        },
        isEmpty,
        isEmpty,
        isEmpty,
      ]);
      expect(b.allSets.any((s) => s.catalogTouched), isFalse);
      expect(b.catalogLastSets[selection.compatibilityKey], hasLength(3));
      expect(c.hasEdits, isFalse);
      c.updateCatalogMetric(b.workingSets.first, 'repetitions', '8');
      expect(c.hasEdits, isTrue, reason: 'an edited prefilled set asks');
      c.dispose();
    });

    test('appended sets prefill from the block reference, untouched', () {
      final b = block();
      final c = _seeded([b]);
      c.addSet(b);
      c.addWarmupSet(b);
      expect(raw(b.workingSets.last), {
        'reported_load': '90 lb',
        'repetitions': '5 count',
      });
      expect(b.workingSets.last.catalogTouched, isFalse);
      expect(b.workingSets.last.catalogOrigins, isEmpty);
      // The third warm-up has no same-numbered set and never takes the top:
      // it opens with the seed, marked.
      expect(raw(b.warmupSets.last), {
        'reported_load': '0 kg',
        'repetitions': '8 count',
      });
      expect(b.warmupSets.last.catalogOrigins.values.toSet(), {
        CatalogValueOrigin.seed,
      });
      c.dispose();
    });

    test('logging a prefilled set stores the evidence typing would', () {
      final prefilled = block(), typed = block(prefill: false);
      final typedSet = typed.workingSets.first;
      final c = _seeded([prefilled, typed]);
      expect(raw(typedSet), {
        'reported_load': '0 kg',
        'repetitions': '8 count',
      });
      c.updateCatalogMetric(typedSet, 'reported_load', '88.5', unit: 'lb');
      c.updateCatalogMetric(typedSet, 'repetitions', '007');
      c.focusSet(prefilled.workingSets.first);
      expect(c.logLivePart()?.set, same(prefilled.workingSets.first));
      expect(
        prefilled.workingSets.first.catalog!.storedBytes,
        typedSet.catalog!.storedBytes,
      );
      c.dispose();
    });
  });
}
