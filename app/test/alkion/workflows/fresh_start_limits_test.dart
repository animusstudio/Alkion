import 'dart:convert';
import 'dart:typed_data';

import 'package:alkion/data/active_session_draft.dart';
import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/exercise_repository.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import '../../catalog/muscle_fixture.dart';
import '../../support/catalog_rows.dart';
import '../../support/stored_rows.dart';
import 'compatibility_history_test.dart' show seed, checkpoint, archiveOwned;
import 'package:alkion/domain/local_action.dart';
import 'package:alkion/store/local_store.dart';

Uint8List freshPlanBytes() => Uint8List.fromList(
  utf8.encode(
    jsonEncode({
      'format': 'reps-export',
      'version': 1,
      'kind': 'full',
      'settings': {},
      'data': {
        'exercises': [
          {
            'id': 'lift',
            'name': 'Synthetic lift',
            'compound': 0,
            'muscle_group': 'chest',
            'plate_step_kg': '2.50',
            'default_working_sets': 100,
            'default_warmup_sets': 100,
            'is_template': 0,
          },
        ],
        'day_templates': [
          {
            'id': 'plan',
            'name': 'Synthetic plan',
            'position': 1,
            'is_template': 0,
          },
        ],
        'day_template_items': [
          {
            'id': 'slot',
            'day_template_id': 'plan',
            'exercise_id': 'lift',
            'position': 1,
            'target_working_sets': 100,
            'target_warmup_sets': 0,
            'is_template': 0,
          },
        ],
        'sessions': [
          {
            'id': 'history',
            'date': '2026-10-16',
            'split_label': 'Synthetic history',
          },
        ],
        'sets': [
          {
            'id': 'old-set',
            'session_id': 'history',
            'exercise_id': 'lift',
            'set_number': 100,
            'weight_kg': '20.000000',
            'reps': 100,
            'is_warmup': 0,
            'is_top_set': 0,
            'is_pr': 0,
          },
        ],
        'bodyweight_logs': [],
        'muscle_targets': [],
      },
    }),
  ),
);

DayTemplate plan(List<Slot> slots) =>
    DayTemplate(id: 'plan', name: 'Synthetic plan', position: 1, slots: slots);

/// With [catalog], the slot pins its definition's synthetic selection: a
/// persisted draft built from pre-catalog slots makes the profile legacy
/// (spec D1) and it would not reopen.
Slot slot({int? work, int? warm, String id = 'lift', bool catalog = false}) =>
    Slot(
      exerciseId: id,
      position: 1,
      workSets: work,
      warmupSets: warm,
      catalog: catalog ? syntheticSelection(id) : null,
    );
ResolvedSlot prescription(Exercise exercise, int work, int warm) =>
    ResolvedSlot(
      exercise: exercise,
      workSets: work,
      warmupSets: warm,
      repLow: 8,
      repHigh: 12,
      rirLow: 1,
      rirHigh: 1,
    );
Matcher limit(FreshSessionLimit expected) => isA<FreshSessionLimitException>()
    .having((e) => e.limit, 'offending limit', expected);

// Allocation-order oracle: touching the first valid exercise's generation
// inputs throws. A later invalid prescription must win before buildBlock starts.
class GenerationTrap extends Exercise {
  GenerationTrap()
    : super(
        id: 'trap',
        name: 'Generation trap',
        slug: '',
        compound: false,
        isTemplate: false,
      );
  int generationReads = 0;
  @override
  bool get compound {
    generationReads++;
    throw StateError('generation started before full preflight');
  }
}

class Definitions implements ExerciseRepository {
  Definitions(this.values);
  final Map<String, Exercise> values;
  int reads = 0;
  @override
  Future<Exercise?> byId(String id) async {
    reads++;
    return values[id];
  }

  @override
  Future<Exercise?> byIdIn(LocalRead tx, String id) => byId(id);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final exercise = Exercise.fromRow({'id': 'lift', 'name': 'Synthetic lift'});
  for (final counts in [(1, 0), (99, 99)]) {
    test('direct builder accepts inclusive ${counts.$1}/${counts.$2}', () {
      final block = buildBlock(
        resolved: prescription(exercise, counts.$1, counts.$2),
      );
      expect(block.workingSets, hasLength(counts.$1));
      expect(block.warmupSets, hasLength(counts.$2));
    });
  }
  for (final counts in [(0, 0), (-1, 0), (100, 0), (1, -1), (1, 100)]) {
    test(
      'direct builder refuses ${counts.$1}/${counts.$2} before generation',
      () {
        final trap = GenerationTrap();
        expect(
          () => buildBlock(resolved: prescription(trap, counts.$1, counts.$2)),
          throwsA(
            limit(
              counts.$1 < 1 || counts.$1 > 99
                  ? FreshSessionLimit.workingSets
                  : FreshSessionLimit.warmupSets,
            ),
          ),
        );
        expect(trap.generationReads, 0);
      },
    );
  }
  test(
    'later invalid slot prevents generation of earlier valid slots; slot cap precedes lookups',
    () async {
      final h = await StoreHarness.open('workflow-fresh-order');
      final controller = ActiveSessionController();
      try {
        final trap = GenerationTrap();
        final defs = Definitions({'trap': trap, 'lift': exercise});
        await expectLater(
          controller.buildFromTemplate(
            plan([
              slot(work: 1, warm: 0, id: 'trap'),
              slot(work: 100, warm: 0),
            ]),
            exerciseRepo: defs,
            sessionRepo: SessionRepository.local(h.store),
          ),
          throwsA(limit(FreshSessionLimit.workingSets)),
        );
        expect(trap.generationReads, 0);
        expect(controller.hasSession, isFalse);
        await expectLater(
          controller.buildFromTemplate(
            plan(
              List.generate(
                100,
                (i) => slot(id: 'trap', work: 5, warm: i == 99 ? 6 : 5),
              ),
            ),
            exerciseRepo: defs,
            sessionRepo: SessionRepository.local(h.store),
          ),
          throwsA(limit(FreshSessionLimit.generatedSets)),
        );
        expect(trap.generationReads, 0);
        defs.reads = 0;
        await expectLater(
          controller.buildFromTemplate(
            plan(List.filled(101, slot(id: 'missing'))),
            exerciseRepo: defs,
            sessionRepo: SessionRepository.local(h.store),
          ),
          throwsA(limit(FreshSessionLimit.templateSlots)),
        );
        expect(defs.reads, 0);
        expect(controller.hasSession, isFalse);
      } finally {
        controller.dispose();
        await h.store.close();
        await archiveOwned(h.root);
      }
    },
  );
  for (final c in [
    (work: 1, warm: 0, slots: 100, error: null, catalog: true),
    (work: 5, warm: 5, slots: 100, error: null, catalog: true),
    (work: 99, warm: 99, slots: 1, error: null, catalog: true),
    for (final catalog in [false, true]) ...[
      (
        work: 5,
        warm: 5,
        slots: 100,
        error: FreshSessionLimit.generatedSets,
        catalog: catalog,
      ),
      (
        work: 0,
        warm: 0,
        slots: 1,
        error: FreshSessionLimit.workingSets,
        catalog: catalog,
      ),
      (
        work: -1,
        warm: 0,
        slots: 1,
        error: FreshSessionLimit.workingSets,
        catalog: catalog,
      ),
      (
        work: 100,
        warm: 0,
        slots: 1,
        error: FreshSessionLimit.workingSets,
        catalog: catalog,
      ),
      (
        work: 1,
        warm: -1,
        slots: 1,
        error: FreshSessionLimit.warmupSets,
        catalog: catalog,
      ),
      (
        work: 1,
        warm: 100,
        slots: 1,
        error: FreshSessionLimit.warmupSets,
        catalog: catalog,
      ),
    ],
  ]) {
    test('real repository fresh counts $c', () async {
      final h = await StoreHarness.open('workflow-fresh-boundary');
      final drafts = DraftStore.local(h.store);
      final controller = ActiveSessionController(draftStore: drafts);
      try {
        await seed(h.store, RecordKind.exercise, 'lift', {
          'name': 'Synthetic lift',
          'plate_step_kg': '2.50',
        });
        await drafts.load();
        final before = await h.store.inventory();
        final slots = List.generate(
          c.slots,
          (i) => slot(
            work: c.work,
            warm:
                c.warm +
                (c.error == FreshSessionLimit.generatedSets && i == c.slots - 1
                    ? 1
                    : 0),
            catalog: c.catalog,
          ),
        );
        final build = controller.buildFromTemplate(
          plan(slots),
          exerciseRepo: ExerciseRepository.local(h.store),
          sessionRepo: SessionRepository.local(h.store),
        );
        if (c.error != null) {
          await expectLater(build, throwsA(limit(c.error!)));
          expect(controller.hasSession, isFalse);
          await controller.flushPersistence();
          expect(drafts.pending, isNull);
          expect(await h.store.inventory(), before);
          await checkpoint(h.store, h.root, 'refused');
          expect(await h.reopenTwice(), before);
        } else {
          await build;
          expect(controller.draft.blocks, hasLength(c.slots));
          expect(
            controller.draft.blocks.expand((b) => b.allSets),
            hasLength(c.slots * (c.work + c.warm)),
          );
          await controller.flushPersistence();
          final after = await h.store.inventory();
          await checkpoint(h.store, h.root, 'accepted');
          expect(await h.reopenTwice(), after);
          expect(
            (await DraftStore.local(h.store).load())!.blocks,
            hasLength(c.slots),
          );
        }
      } finally {
        controller.dispose();
        await h.store.close();
        await archiveOwned(h.root);
      }
    });
  }
  for (final c in [
    (work: 0, warm: 0, error: FreshSessionLimit.workingSets),
    (work: -1, warm: 0, error: FreshSessionLimit.workingSets),
    (work: 100, warm: 0, error: FreshSessionLimit.workingSets),
    (work: 1, warm: -1, error: FreshSessionLimit.warmupSets),
    (work: 1, warm: 100, error: FreshSessionLimit.warmupSets),
  ]) {
    test(
      'real repository refuses $c after an earlier slot needing a selection upgrade',
      () async {
        final h = await StoreHarness.open('workflow-fresh-upgrade');
        final drafts = DraftStore.local(h.store);
        final controller = ActiveSessionController(draftStore: drafts);
        try {
          final old = SyntheticMuscleCatalog();
          final current = SyntheticMuscleCatalog(
            previous: old,
            role: 'secondary',
          );
          final repo = CatalogExecutionRepository.local(h.store);
          final owned = await repo.commitPrepared(
            await repo.prepareSelection(
              bundle: old.load(),
              variantId: SyntheticMuscleCatalog.variantId,
              displayLabel: 'Synthetic compound',
            ),
          );
          await seed(h.store, RecordKind.exercise, 'lift', {
            'name': 'Synthetic lift',
          });
          await drafts.load();
          final bundle = current.load();
          expect(owned.selection.bundleDigest, isNot(bundle.digest));
          final before = await h.store.inventory();
          final slots = [
            Slot(
              exerciseId: owned.exercise.id,
              position: 0,
              workSets: 2,
              warmupSets: 0,
              catalog: owned.selection,
            ),
            slot(work: c.work, warm: c.warm, catalog: true),
          ];
          Future<void> start() => controller.buildFromTemplate(
            plan(slots),
            exerciseRepo: ExerciseRepository.local(h.store),
            sessionRepo: SessionRepository.local(h.store),
            currentBundle: bundle,
          );
          await expectLater(start(), throwsA(limit(c.error)));
          expect(controller.hasSession, isFalse);
          await controller.flushPersistence();
          expect(drafts.pending, isNull);
          expect(await h.store.inventory(), before);
          await checkpoint(h.store, h.root, 'refused');
          expect(await h.reopenTwice(), before);

          // Control: without the invalid slot the same start does upgrade, so
          // the unchanged inventory above is the refusal's doing. The build
          // itself writes nothing; the upgrade commits after it.
          final control = ActiveSessionController(
            draftStore: DraftStore.local(h.store),
          );
          await control.buildFromTemplate(
            plan([slots.first]),
            exerciseRepo: ExerciseRepository.local(h.store),
            sessionRepo: SessionRepository.local(h.store),
            currentBundle: bundle,
          );
          expect(await h.store.inventory(), before);
          await control.upgradeSelections(SessionRepository.local(h.store));
          expect(
            control
                .draft
                .blocks
                .single
                .workingSets
                .first
                .catalog!
                .selection
                .bundleDigest,
            bundle.digest,
          );
          await control.flushPersistence();
          expect(await h.store.inventory(), isNot(before));
          control.dispose();
        } finally {
          controller.dispose();
          await h.store.close();
          await archiveOwned(h.root);
        }
      },
    );
  }
  test(
    'real fallback precedence, missing exercise policy and addBlock defaults',
    () async {
      final h = await StoreHarness.open('workflow-fresh-fallback');
      final c = ActiveSessionController();
      try {
        await seed(h.store, RecordKind.exercise, 'defaults', {
          'name': 'Defaults',
          'default_working_sets': 99,
          'default_warmup_sets': 99,
        });
        await seed(h.store, RecordKind.exercise, 'fallback', {
          'name': 'Fallback',
        });
        await seed(h.store, RecordKind.exercise, 'bad', {
          'name': 'Bad defaults',
          'default_working_sets': 100,
        });
        final ex = ExerciseRepository.local(h.store),
            sessions = SessionRepository.local(h.store);
        await c.buildFromTemplate(
          plan([
            slot(id: 'defaults', work: 1, warm: 0),
            slot(id: 'defaults'),
            slot(id: 'fallback'),
            slot(id: 'missing', work: 100),
            slot(id: 'bad', work: 2, warm: 0),
          ]),
          exerciseRepo: ex,
          sessionRepo: sessions,
        );
        expect(
          c.draft.blocks.map(
            (b) => (b.workingSets.length, b.warmupSets.length),
          ),
          [(1, 0), (99, 99), (3, 0), (2, 0)],
        );
        c.seedEmpty(name: 'Unrelated', focus: '');
        await expectLater(
          c.addBlock((await ex.byId('bad'))!, sessionRepo: sessions),
          throwsA(limit(FreshSessionLimit.workingSets)),
        );
        expect(c.draft.blocks, isEmpty);
        await c.addBlock((await ex.byId('fallback'))!, sessionRepo: sessions);
        expect(c.draft.blocks.single.workingSets, hasLength(3));
        await expectLater(
          c.buildFromTemplate(
            plan([slot(id: 'bad')]),
            exerciseRepo: ex,
            sessionRepo: sessions,
          ),
          throwsA(limit(FreshSessionLimit.workingSets)),
        );
        expect(c.draft.name, 'Unrelated');
      } finally {
        c.dispose();
        await h.store.close();
        await archiveOwned(h.root);
      }
    },
  );
}
