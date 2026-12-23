import 'dart:io';
import 'dart:convert';
import 'package:alkion/domain/local_action.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/data/session_repository.dart';
import '../support/catalog_rows.dart';
import '../support/screen_harness.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:alkion/data/active_session_draft.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/util/dates.dart';

class _FailingCommit extends RealZoneDatabase {
  _FailingCommit(super.database, super.zone);
  @override
  Future<LocalActionResult> apply(
    LocalAction action,
    Future<Object?> Function(LocalTransaction) mutate, {
    StoreToken? expected,
  }) => super.apply(action, (tx) async {
    await mutate(tx);
    throw StateError('commit failed');
  }, expected: expected);
}

/// The selection of the synthetic context `seedExercise` stores for Bench.
final _bench = syntheticSelection('bench', label: 'Bench', externalLoad: true);

SessionDraft draftWith({String? sessionId, String? sessionDate}) {
  final ex = Exercise(
    id: 'bench',
    name: 'Bench',
    slug: 'bench',
    compound: true,
    isTemplate: false,
  );
  return SessionDraft(
    templateId: 'd1',
    name: 'Upper A',
    focus: 'Push',
    startedAt: DateTime.now().subtract(const Duration(minutes: 40)),
    sessionId: sessionId,
    sessionDate: sessionDate,
    blocks: [
      BlockState(
        exercise: ex,
        catalogSelection: _bench,
        resolved: ResolvedSlot(
          exercise: ex,
          workSets: 2,
          warmupSets: 1,
          repLow: 5,
          repHigh: 8,
          rirLow: 1,
          rirHigh: 2,
        ),
        warmupSets: [
          syntheticLiveSet(
            'w1',
            _bench,
            load: '40',
            reps: '8',
            warmup: true,
            done: true,
          ),
        ],
        workingSets: [
          syntheticLiveSet('s1', _bench, load: '100', rir: 1, done: true),
          syntheticLiveSet('s2', _bench, load: '100', rir: 1),
        ],
        expanded: true,
        bestKg: 90,
      ),
    ],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late FixtureDatabase db;
  late DraftStore drafts;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('alkion-finish-resume-');
    db = await FixtureDatabase.open(dir);
    await seedExercise(db, 'bench', 'Bench');
    await db.execute(
      'INSERT INTO day_templates (id,name,is_template) VALUES (?,?,0)',
      ['d1', 'Upper A'],
    );
    drafts = DraftStore.local(db);
    await drafts.load();
  });
  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });
  Future<ActiveSessionController> controller(SessionDraft draft) async {
    if (draft.sessionId != null) {
      await db.execute(
        'INSERT INTO sessions (id,date,day_template_id,split_label,duration_min) VALUES (?,?,?,?,?)',
        [draft.sessionId, draft.sessionDate, 'd1', 'Upper A', 40],
      );
      final row = (await SessionRepository.local(
        db,
      ).sessionById(draft.sessionId!))!;
      draft = SessionDraft.fromJson(
        draft.toJson()..['localRevision'] = row.localRevision,
      );
    }
    final c = ActiveSessionController(draftStore: drafts)..seedForTest(draft);
    addTearDown(c.dispose);
    await c.flushPersistence();
    return c;
  }

  test(
    'a fresh finish records a durable snapshot of the finished workout',
    () async {
      final c = await controller(draftWith());
      final id = await c.commitFinish(WorkoutRepository.local(db));
      final f = c.lastFinished!;
      expect(f.sessionId, id);
      expect(f.sessionDate, isoDate(DateTime.now()));
      expect(f.elapsedSeconds, inInclusiveRange(40 * 60, 40 * 60 + 5));
      expect(f.draft.sessionId, isNull);
      expect(f.draft.blocks.single.workingSets.map((s) => s.done), [
        true,
        false,
      ]);
      expect(
        (await db.get('SELECT day_template_id FROM sessions WHERE id=?', [
          id,
        ]))['day_template_id'],
        'd1',
      );
      expect(c.hasSession, isFalse);
      expect(await drafts.load(), isNull);
    },
  );

  test(
    'fresh native finish freezes explicit offset and exact elapsed before the atomic commit',
    () async {
      final at = DateTime(2026, 10, 29, 0, 15, 17);
      final draft = SessionDraft.fromJson(
        draftWith().toJson()
          ..['startedAt'] = at
              .subtract(const Duration(seconds: 601))
              .toIso8601String(),
      );
      final c = await controller(draft);
      final prepared = c.prepareFinish(WorkoutRepository.local(db), at: at);
      final time = prepared.input['finish_time_evidence'] as Map;
      final explicit = time['finished_at'] as String;
      expect(explicit, matches(RegExp(r'[+-]\d{2}:\d{2}$')));
      expect(DateTime.parse(explicit).isAtSameMomentAs(at), isTrue);
      expect(time['offset_minutes'], at.timeZoneOffset.inMinutes);
      expect(time['timezone'], at.timeZoneName);
      expect(time['elapsed_seconds'], 601);
      expect((prepared.input['session'] as Map)['date'], '2026-10-29');
      expect(await db.getAll('SELECT * FROM sessions'), isEmpty);
      await c.commitFinish(WorkoutRepository.local(db));
      final row = await db.get(
        'SELECT input_bytes FROM operations WHERE operation_id=?',
        [prepared.action.operationId],
      );
      final immutable =
          jsonDecode(utf8.decode((row['input_bytes'] as List).cast<int>()))
              as Map;
      expect((immutable['input'] as Map)['finish_time_evidence'], time);
      expect(c.lastFinished!.elapsedSeconds, 601);
      expect(c.lastFinished!.sessionDate, '2026-10-29');
    },
  );

  test('the snapshot is a copy the finished draft cannot change', () async {
    final original = draftWith();
    final c = await controller(original);
    await c.commitFinish(WorkoutRepository.local(db));
    original.blocks.single.workingSets.first.catalog = syntheticSetEvidence(
      'bench',
      '1',
      '5',
      selection: _bench,
    );
    expect(
      syntheticLoadOf(c.lastFinished!.draft.blocks.single.workingSets.first),
      '100',
    );
  });

  test(
    'a resumed finish revises its existing session on its original date',
    () async {
      final c = await controller(
        draftWith(sessionId: 'S', sessionDate: '2026-09-20'),
      );
      final prepared = c.prepareFinish(WorkoutRepository.local(db));
      expect(prepared.input.containsKey('finish_time_evidence'), isFalse);
      final id = await c.commitFinish(WorkoutRepository.local(db));
      expect(id, 'S');
      final sessions = await db.getAll('SELECT * FROM sessions');
      expect(sessions, hasLength(1));
      expect(sessions.single['id'], 'S');
      expect(sessions.single['date'], '2026-09-20');
      expect(sessions.single['revision'], 2);
      expect(
        (await db.get('SELECT action FROM operations WHERE target_id=?', [
          'S',
        ]))['action'],
        'catalogWorkoutReplace',
      );
      final sets = await db.getAll(
        'SELECT * FROM sets WHERE deleted=0 ORDER BY set_number',
      );
      expect(sets.map((r) => r['id']), ['w1', 's1']);
      expect(sets.every((r) => r['session_id'] == 'S'), isTrue);
      expect(c.lastFinished!.sessionId, 'S');
      expect(c.lastFinished!.sessionDate, '2026-09-20');
    },
  );

  test(
    'a finish that fails after its writes keeps the draft and records no snapshot',
    () async {
      final c = await controller(draftWith());
      final before = await db.store.inventory();
      await expectLater(
        c.commitFinish(WorkoutRepository.local(_FailingCommit(db, db.zone))),
        throwsStateError,
      );
      expect(c.lastFinished, isNull);
      expect(c.hasSession, isTrue);
      expect(c.pendingFinish, isNotNull);
      expect(await db.store.inventory(), before);
      expect(await drafts.load(), isNotNull);
    },
  );

  test('supersets and drop sets A9: a finish that failed after its writes and '
      'is tried again stores each set and drop once', () async {
    final draft = draftWith();
    final c = await controller(draft);
    final block = draft.blocks.single;
    c.addDrop(block, block.workingSets.first);
    c.logLivePart();
    await expectLater(
      c.commitFinish(WorkoutRepository.local(_FailingCommit(db, db.zone))),
      throwsStateError,
    );
    final id = await c.commitFinish(WorkoutRepository.local(db));
    final sets = await SessionRepository.local(db).setsForSession(id);
    expect(sets.map((s) => s.id), ['w1', 's1']);
    expect(sets.last.catalog!.drops, hasLength(1));
    expect(sets.last.catalog!.drops.single['reported_load']!.raw, '80');
  });

  test('discard records no snapshot', () async {
    final c = await controller(draftWith());
    await c.discard();
    expect(c.lastFinished, isNull);
    expect(await drafts.load(), isNull);
    expect(await db.getAll('SELECT * FROM operations'), isEmpty);
  });
}
