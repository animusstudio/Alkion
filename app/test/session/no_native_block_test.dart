import 'dart:convert';
import 'dart:io';

import 'package:alkion/data/active_session_draft.dart';
import 'package:alkion/data/exercise_repository.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/store/local_store.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/catalog_rows.dart';
import '../support/screen_harness.dart';

/// Catalog send follow-ups D3 and F3: every exercise, plan slot and set of a
/// profile the app opens carries catalog data, so the live workout has no
/// path for a block without a selection. Called without one, `addBlock`,
/// `buildFromTemplate`, `addSet`, `addWarmupSet` and `prepareFinish` fail as
/// `catalog_bytes_required` before anything is stored: the draft in memory,
/// the stored draft, the store rows and the outbox are as they were. Real
/// SQLite, synthetic rows.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late FixtureDatabase db;
  late DraftStore drafts;
  late ActiveSessionController c;
  late Exercise bench;
  final selection = syntheticSelection(
    'bench',
    label: 'Bench',
    externalLoad: true,
  );

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('alkion-no-native-block-');
    db = await FixtureDatabase.open(dir);
    await seedExercise(db, 'bench', 'Bench');
    bench = (await ExerciseRepository.local(db).byId('bench'))!;
    drafts = DraftStore.local(db);
    await drafts.load();
    c = ActiveSessionController(draftStore: drafts);
  });
  tearDown(() async {
    c.dispose();
    await db.close();
    await dir.delete(recursive: true);
  });

  Matcher refused() => throwsA(
    isA<StoreException>().having(
      (e) => e.category,
      'category',
      catalogBytesRequired,
    ),
  );

  /// Every stored row (the outbox and the stored draft included) and the
  /// draft in memory of [controller].
  Future<Map<String, Object?>> state(ActiveSessionController controller) async {
    await controller.flushPersistence();
    return {
      'store': await db.store.inventory(),
      'draft': controller.draftOrNull == null
          ? null
          : jsonEncode(controller.draftOrNull!.toJson()),
    };
  }

  /// A running workout of one catalog bench block with one logged set,
  /// written to the draft store.
  Future<void> running() async {
    c.seedEmpty(name: 'Synthetic', focus: '');
    await c.addBlock(
      bench,
      sessionRepo: SessionRepository.local(db),
      catalogSelection: selection,
    );
    final set = c.draft.blocks.single.workingSets.first;
    c.updateCatalogMetric(set, 'reported_load', '60');
    c.updateCatalogMetric(set, 'repetitions', '5');
    c.focusSet(set);
    c.logLivePart(showRir: false);
    await c.flushPersistence();
    expect((await DraftStore.local(db).load())!.blocks, hasLength(1));
  }

  /// A block of [bench] without a catalog selection: one working set of
  /// 60 kg × 5, logged when [done].
  BlockState nativeBlock({required bool done}) => BlockState(
    exercise: bench,
    resolved: ResolvedSlot(
      exercise: bench,
      workSets: 1,
      warmupSets: 0,
      repLow: 5,
      repHigh: 5,
      rirLow: null,
      rirHigh: null,
    ),
    warmupSets: [],
    workingSets: [
      SetState(
        id: 'native-set',
        weightKg: 60,
        reps: 5,
        rir: null,
        isWarmup: false,
        done: done,
      ),
    ],
    expanded: true,
  );

  DayTemplate day({required bool withNativeSlot}) => DayTemplate(
    id: 'synthetic-day',
    name: 'Synthetic day',
    position: 0,
    slots: [
      Slot(
        id: 'slot-catalog',
        exerciseId: 'bench',
        position: 0,
        workSets: 2,
        warmupSets: 0,
        catalog: selection,
      ),
      if (withNativeSlot)
        const Slot(
          id: 'slot-native',
          exerciseId: 'bench',
          position: 1,
          workSets: 2,
          warmupSets: 0,
        ),
    ],
  );

  test('addBlock without a selection changes nothing', () async {
    await running();
    final before = await state(c);
    for (final allowRepeat in [false, true]) {
      await expectLater(
        c.addBlock(
          bench,
          sessionRepo: SessionRepository.local(db),
          allowRepeat: allowRepeat,
        ),
        refused(),
      );
      expect(await state(c), before, reason: 'allowRepeat: $allowRepeat');
    }
    expect(c.persistenceOwed, isFalse);

    // Control: with its selection the same add appends a block.
    await c.addBlock(
      bench,
      sessionRepo: SessionRepository.local(db),
      allowRepeat: true,
      catalogSelection: selection,
    );
    expect(c.draft.blocks, hasLength(2));
  });

  test('buildFromTemplate with a slot without a selection changes nothing, '
      'on a running workout and on a fresh controller', () async {
    await running();
    final before = await state(c);
    Future<void> build(ActiveSessionController controller, DayTemplate t) =>
        controller.buildFromTemplate(
          t,
          exerciseRepo: ExerciseRepository.local(db),
          sessionRepo: SessionRepository.local(db),
        );

    await expectLater(build(c, day(withNativeSlot: true)), refused());
    expect(await state(c), before);

    final fresh = ActiveSessionController(draftStore: drafts);
    addTearDown(fresh.dispose);
    await expectLater(build(fresh, day(withNativeSlot: true)), refused());
    expect(fresh.hasSession, isFalse);
    expect(await state(fresh), {...before, 'draft': null});

    // Control: the same day without that slot builds.
    final control = ActiveSessionController();
    addTearDown(control.dispose);
    await build(control, day(withNativeSlot: false));
    expect(control.draft.blocks.single.catalogSelection, selection);
  });

  test('addSet and addWarmupSet on a block without a selection change '
      'nothing', () async {
    await running();
    // Added in memory only: no path of the app builds one.
    final native = nativeBlock(done: false);
    c.draft.blocks.add(native);
    final before = await state(c);
    expect(() => c.addSet(native), refused());
    expect(() => c.addWarmupSet(native), refused());
    expect(native.allSets, hasLength(1));
    expect(c.persistenceOwed, isFalse);
    expect(await state(c), before);

    // Control: on the catalog block the same adds append a set each.
    final block = c.draft.blocks.first;
    final working = block.workingSets.length, warmups = block.warmupSets.length;
    c.addSet(block);
    c.addWarmupSet(block);
    expect(block.workingSets, hasLength(working + 1));
    expect(block.warmupSets, hasLength(warmups + 1));
    expect(block.allSets.every((s) => s.catalog != null), isTrue);
    expect(c.persistenceOwed, isTrue);
  });

  /// After a refused finish saving is still alive: the callbacks are not
  /// frozen, and an edit of the catalog set is owed a save that a flush
  /// writes. Returns the state after that save.
  Future<Map<String, Object?>> stillSaving(String reps) async {
    expect(c.callbacksFrozenListenable.value, isFalse);
    expect(c.persistenceOwed, isFalse);
    final set = c.draft.blocks.first.workingSets.first;
    c.updateCatalogMetric(set, 'repetitions', reps);
    expect(c.persistenceOwed, isTrue);
    final after = await state(c);
    expect(c.persistenceOwed, isFalse);
    final stored = (await DraftStore.local(db).load())!;
    expect(
      stored.blocks.first.workingSets.first.catalog!.toStoredJson(),
      set.catalog!.toStoredJson(),
    );
    return after;
  }

  for (final done in [true, false]) {
    test(
      'prepareFinish with a block without a selection '
      '${done ? 'and a done set' : 'and no done set'} changes nothing',
      () async {
        await running();
        if (!done) {
          c.undoLog(c.draft.blocks.single.workingSets.first);
          await c.flushPersistence();
        }
        // Added in memory only: no path of the app builds one.
        c.draft.blocks.add(nativeBlock(done: done));
        var before = await state(c);
        expect(
          c.draft.blocks.expand((b) => b.allSets).any((s) => s.done),
          done,
        );

        final repository = WorkoutRepository.local(db);
        expect(() => c.prepareFinish(repository), refused());
        expect(c.pendingFinish, isNull);
        expect(c.finishPending, isFalse);
        expect(await state(c), before);
        before = await stillSaving('6');

        // The production finish refuses the same way.
        await expectLater(c.commitFinish(repository), refused());
        expect(c.pendingFinish, isNull);
        expect(c.hasSession, isTrue);
        expect(await state(c), before);
        await stillSaving('7');
        expect(
          await db.getAll('SELECT * FROM operations WHERE action LIKE ?', [
            '%Finish',
          ]),
          isEmpty,
        );

        // Control: without that block the same workout finishes.
        c.removeBlock(c.draft.blocks.last);
        await c.commitFinish(repository);
        expect(c.hasSession, isFalse);
      },
    );
  }
}
