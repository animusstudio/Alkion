import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:alkion/data/active_session_draft.dart';
import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/exercise_repository.dart';
import 'package:alkion/data/models.dart' show DayTemplate, Slot;
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/domain/local_action.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/session/catalog_set_defaults.dart'
    show CatalogValueOrigin;
import 'package:alkion/session/notification_action.dart'
    show IssuedNotificationToken;
import 'package:alkion/session/notification_envelope.dart';
import 'package:alkion/session/session_manager.dart';
import 'package:alkion/session/workout_notification.dart';
import 'package:alkion/store/local_store.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';

import '../catalog/muscle_fixture.dart';
import '../support/recording_notification.dart';
import '../support/screen_harness.dart' show FixtureDatabase, RealZoneDatabase;

// Draft saving of a live workout over a real SQLite store (spec
// 2026-12-14-startup-draft-saving, S6 and S7, A13 to A18). A moving value on
// a set that is not logged is saved by the controller's timed save at most
// once a second; every other change is saved at once. The timed save runs on
// a clock the test moves ([_Clock]), so nothing waits on real time; only the
// store's own writes are awaited.

/// The timed save's clock: a timer fires only inside [advance], at its due
/// time, and each fire is followed by the test's settle step.
final class _Clock {
  Duration now = Duration.zero;
  final _timers = <_Timer>[];

  Timer create(Duration duration, void Function() callback) {
    final timer = _Timer(now + duration, callback);
    _timers.add(timer);
    return timer;
  }

  /// Timers still armed.
  int get armed => _timers.where((t) => t.isActive).length;

  Future<void> advance(Duration by, Future<void> Function() settle) async {
    final end = now + by;
    while (true) {
      _Timer? next;
      for (final timer in _timers) {
        if (timer.isActive &&
            timer.due <= end &&
            (next == null || timer.due < next.due)) {
          next = timer;
        }
      }
      if (next == null) break;
      now = next.due;
      next.fire();
      await settle();
    }
    now = end;
  }
}

final class _Timer implements Timer {
  _Timer(this.due, this._callback);
  final Duration due;
  final void Function() _callback;
  bool _active = true;

  @override
  bool get isActive => _active;

  @override
  int get tick => _active ? 0 : 1;

  @override
  void cancel() => _active = false;

  void fire() {
    _active = false;
    _callback();
  }
}

/// Holds one store call until the test releases it.
final class _Hold {
  _Hold(this._skip);
  int _skip;
  bool _taken = false;
  final entered = Completer<void>();
  final _released = Completer<void>();

  bool take() {
    if (_taken) return false;
    if (_skip > 0) {
      _skip--;
      return false;
    }
    _taken = true;
    entered.complete();
    return true;
  }

  Future<void> get released => _released.future;
  void release() => _released.complete();
}

/// The store as the workout reaches it: every write transaction and Finish
/// commit is logged at the clock's time. Writes or one commit can be
/// refused, and one write or commit can be held.
final class _Db extends RealZoneDatabase {
  _Db(LocalDatabase database, this.clock) : super(database, Zone.current);
  final _Clock clock;
  final writes = <Duration>[];
  final commits = <Duration>[];
  bool refuseWrites = false;
  bool refuseNextCommit = false;
  _Hold? _writeHold, _commitHold;

  /// Holds the write transaction after [skip] more.
  _Hold holdWrite({int skip = 0}) => _writeHold = _Hold(skip);
  _Hold holdCommit() => _commitHold = _Hold(0);

  @override
  Future<T> writeTransaction<T>(
    Future<T> Function(LocalTransaction) callback, {
    StoreToken? expected,
  }) async {
    writes.add(clock.now);
    final hold = _writeHold;
    if (hold != null && hold.take()) await hold.released;
    if (refuseWrites) throw const StoreException('synthetic_write_refused');
    return super.writeTransaction(callback, expected: expected);
  }

  @override
  Future<LocalActionResult> apply(
    LocalAction action,
    Future<Object?> Function(LocalTransaction) mutate, {
    StoreToken? expected,
  }) async {
    commits.add(clock.now);
    final hold = _commitHold;
    if (hold != null && hold.take()) await hold.released;
    if (refuseNextCommit) {
      refuseNextCommit = false;
      throw const StoreException('synthetic_commit_refused');
    }
    return super.apply(action, mutate, expected: expected);
  }
}

/// The workout's draft store; logs each save at the clock's time.
final class _Drafts extends DraftStore {
  _Drafts(super.database, this.clock) : super.local();
  final _Clock clock;
  final saves = <Duration>[];

  @override
  Future<void> save(SessionDraft draft) {
    saves.add(clock.now);
    return super.save(draft);
  }
}

const _second = Duration(seconds: 1);
Duration _ms(int ms) => Duration(milliseconds: ms);

/// The reported load of drag tick [i]; ticks come every 100 ms from 0.
String _load(int i) => '${40 + i}';
const _initialLoad = '30';

/// One live workout over a disposable store: a press with three working
/// sets (the first logged, with a rest running) and, with [second], a row.
/// With [upgrade] the workout is built from a day with two curl slots on an
/// older catalog selection, left untouched for [ActiveSessionController
/// .upgradeSelections], and the press follows them. The controller is
/// registered with its manager, its draft saved.
final class _World {
  _World._(this.temp, this.store, this.db, this.drafts, this.clock);

  final Directory temp;
  FixtureDatabase store;
  final _Db db;
  final _Drafts drafts;
  final _Clock clock;
  late final ActiveSessionController c;
  late final SessionManager manager;
  late final CatalogOwnedSelection press, row;
  CatalogOwnedSelection? curl;
  RecordingNotification? mirror;
  final errors = <Object>[];
  final cleared = <Object>[];

  static Future<_World> open({
    bool notifications = false,
    bool second = false,
    bool upgrade = false,
    bool superset = false,
  }) async {
    final temp = await Directory.systemTemp.createTemp('alkion-draft-value-');
    final store = await FixtureDatabase.open(temp);
    final clock = _Clock();
    final db = _Db(store, clock);
    final w = _World._(temp, store, db, _Drafts(db, clock), clock);
    final catalog = CatalogExecutionRepository.local(store);
    Future<CatalogOwnedSelection> seed(String name) async =>
        catalog.commitPrepared(
          await catalog.prepareSelection(
            displayLabel: name,
            customId: name.toLowerCase().replaceAll(' ', '-'),
            profile: CatalogMeasurementProfileEvidence.forKey('load_reps'),
          ),
        );
    w.press = await seed('Synthetic press');
    w.row = await seed('Synthetic row');
    final c = w.c = ActiveSessionController(
      draftStore: w.drafts,
      saveTimer: clock.create,
    );
    final sessions = SessionRepository.local(store);
    if (upgrade) {
      final old = SyntheticMuscleCatalog();
      final current = SyntheticMuscleCatalog(previous: old, role: 'secondary');
      final curl = w.curl = await catalog.commitPrepared(
        await catalog.prepareSelection(
          bundle: old.load(),
          variantId: SyntheticMuscleCatalog.variantId,
          displayLabel: 'Synthetic curl',
        ),
      );
      await c.buildFromTemplate(
        DayTemplate(
          id: 'synthetic-day',
          name: 'Synthetic workout',
          position: 0,
          slots: [
            for (var position = 0; position < 2; position++)
              Slot(
                exerciseId: curl.exercise.id,
                position: position,
                workSets: 2,
                warmupSets: 0,
                catalog: curl.selection,
                supersetId: superset ? 'day-superset' : null,
                targetDrops: superset && position == 0 ? 2 : null,
              ),
          ],
        ),
        exerciseRepo: ExerciseRepository.local(store),
        sessionRepo: sessions,
        currentBundle: current.load(),
      );
    } else {
      c.seedEmpty(name: 'Synthetic workout', focus: '');
    }
    await c.addCatalogBlock(
      w.press.exercise,
      w.press.selection,
      sessionRepo: sessions,
    );
    if (second) {
      await c.addCatalogBlock(
        w.row.exercise,
        w.row.selection,
        sessionRepo: sessions,
      );
    }
    for (final block in c.draft.blocks) {
      if (block.exercise.id == w.curl?.exercise.id) continue;
      while (block.workingSets.length < 3) {
        c.addSet(block);
      }
      for (final set in block.workingSets) {
        c.updateCatalogMetric(set, 'reported_load', _initialLoad);
        c.updateCatalogMetric(set, 'repetitions', '8');
      }
    }
    final first = w.logged;
    c.focusSet(first);
    c.logLiveSet();
    c.startRestAfterLog(first, 90);
    await c.flushPersistence();
    final manager = w.manager = SessionManager(draftStore: w.drafts)
      ..onPersistenceError = w.errors.add
      ..onPersistenceCleared = w.cleared.add;
    if (notifications) {
      final mirror = w.mirror = RecordingNotification();
      await manager.initializeNotifications(mirror);
    }
    manager.register(c);
    await w.settle();
    w.db.writes.clear();
    w.db.commits.clear();
    w.drafts.saves.clear();
    return w;
  }

  /// The press: the first block holding its exercise.
  BlockState get block =>
      c.draft.blocks.firstWhere((b) => b.exercise.id == press.exercise.id);
  SetState get logged => block.workingSets[0];
  SetState get moving => block.workingSets[1];
  SetState get next => block.workingSets[2];

  /// One tick of the catalog load ruler on [set] (default: [moving]).
  void tick(String load, [SetState? set]) => c.updateCatalogMetric(
    set ?? moving,
    'reported_load',
    load,
    asValueChange: true,
  );

  /// Lets every save and notification step already started finish; moves
  /// no time.
  Future<void> settle() async {
    for (var i = 0; i < 3; i++) {
      await c.persistenceWorkIdle();
      await manager.notificationWorkIdle();
    }
  }

  Future<void> advance(Duration by) => clock.advance(by, settle);
  Future<void> advanceTo(Duration at) => advance(at - clock.now);

  /// Drags [moving] from [from] for [count] ticks, one every 100 ms.
  Future<void> drag({int from = 0, int count = 100}) async {
    for (var i = from; i < from + count; i++) {
      await advanceTo(_ms(100 * i));
      tick(_load(i));
    }
  }

  /// The draft as the store holds it, read on a fresh store object.
  Future<SessionDraft?> stored() => DraftStore.local(store).load();

  Future<String?> storedLoad(String setId) async {
    final draft = await stored();
    for (final block in draft?.blocks ?? const <BlockState>[]) {
      for (final set in block.allSets) {
        if (set.id == setId) {
          return set.catalog?.metrics['reported_load']?.raw as String?;
        }
      }
    }
    return null;
  }

  String get memoryLoad =>
      moving.catalog!.metrics['reported_load']!.raw as String;

  /// The workout in memory and as stored, through the same JSON path.
  Future<void> expectStoredEqualsMemory([String? reason]) async {
    final draft = await stored();
    expect(draft, isNotNull, reason: reason);
    expect(
      jsonDecode(jsonEncode(draft!.toJson())),
      jsonDecode(jsonEncode(c.snapshot().toJson())),
      reason: reason,
    );
  }

  /// Ends the process without warning: nothing is flushed, no timer fires
  /// again, the store is closed and opened again from its files.
  Future<void> endAndReopen() async {
    await store.close();
    store = await FixtureDatabase.open(temp);
  }

  Future<void> close() async {
    manager.dispose();
    c.dispose();
    await store.close();
    await temp.delete(recursive: true);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final worlds = <_World>[];
  Future<_World> world({
    bool notifications = false,
    bool second = false,
    bool upgrade = false,
    bool superset = false,
  }) async {
    final w = await _World.open(
      notifications: notifications,
      second: second,
      upgrade: upgrade,
      superset: superset,
    );
    worlds.add(w);
    return w;
  }

  tearDown(() async {
    for (final w in worlds) {
      await w.close();
    }
    worlds.clear();
  });

  group('A13 a continuous drag', () {
    test('writes about once a second while it lasts, never leaves a tick '
        'unsaved for more than a second, and stores the last value a second '
        'after the last tick', () async {
      final w = await world(notifications: true);
      final shown = w.mirror!.mirrors.length;
      await w.drag();
      final ticks = [for (var i = 0; i < 100; i++) _ms(100 * i)];
      // A second after the last tick.
      await w.advanceTo(ticks.last + _second);
      expect(await w.storedLoad(w.moving.id), _load(99));
      final saves = List.of(w.drafts.saves);
      // One write a second: 10 for 100 ticks over ten seconds.
      expect(saves, [for (var s = 1; s <= 10; s++) _second * s]);
      for (var i = 1; i < saves.length; i++) {
        expect(
          saves[i] - saves[i - 1],
          greaterThanOrEqualTo(_second),
          reason: 'at most once a second: $saves',
        );
      }
      for (final tick in ticks) {
        expect(
          saves.any((save) => save >= tick && save - tick <= _second),
          isTrue,
          reason: 'the tick at $tick is saved within a second: $saves',
        );
      }
      // A drag writes the draft and nothing else, and posts nothing.
      expect(w.db.writes, saves);
      expect(w.mirror!.mirrors, hasLength(shown));
      expect(w.c.persistenceOwed, isFalse);
      await w.advance(_second * 3);
      expect(w.drafts.saves, hasLength(saves.length));
    });

    test('the plain set entry: values a caller applied are saved the same '
        'way', () async {
      final w = await world();
      for (var i = 0; i < 25; i++) {
        await w.advanceTo(_ms(100 * i));
        w.moving.reps = 10 + i;
        w.c.valueChanged(w.moving);
      }
      await w.advanceTo(_ms(2400) + _second);
      expect(w.drafts.saves, [_ms(1000), _ms(2000), _ms(3000)]);
      final stored = await w.stored();
      expect(stored!.blocks.first.workingSets[1].reps, 34);
    });

    for (final during in ['an immediate save', 'a timed save']) {
      test('a tick while $during is writing stays owed and the timed save '
          'writes it within a second', () async {
        final w = await world();
        final hold = w.db.holdWrite();
        if (during == 'an immediate save') {
          w.c.focusSet(w.next);
        } else {
          w.tick('61');
          await w.clock.advance(_second, pumpEventQueue);
        }
        await hold.entered.future;
        final at = w.clock.now;
        w.tick('62');
        hold.release();
        await w.settle();
        expect(w.c.persistenceOwed, isTrue);
        await w.advanceTo(at + _second);
        expect(await w.storedLoad(w.moving.id), '62');
        expect(w.drafts.saves, [at, at + _second]);
        expect(w.c.persistenceOwed, isFalse);
      });
    }

    test('a value of a logged set stays immediate', () async {
      final w = await world();
      final heard = <bool>[];
      w.c.addListener(() => heard.add(w.c.notifyingValueTick));
      w.tick('50', w.logged);
      await w.settle();
      expect(heard, [false]);
      expect(w.drafts.saves, [Duration.zero]);
      expect(await w.storedLoad(w.logged.id), '50');
      expect(w.clock.armed, 0);
    });
  });

  group('A14 immediate events with a value save pending', () {
    test('log after ticks: the flush of the log writes the set and the last '
        'value at once, and the pending save is not written again', () async {
      final w = await world();
      await w.drag(count: 5);
      expect(w.drafts.saves, isEmpty);
      final at = w.clock.now;
      final set = w.moving;
      w.c.focusSet(set);
      w.c.logLiveSet();
      w.c.startRestAfterLog(set, 90);
      await w.settle();
      expect(w.clock.now, at, reason: 'no debounce time elapsed');
      expect(w.drafts.saves, isNotEmpty);
      expect(w.drafts.saves, everyElement(at));
      final stored = await w.stored();
      final storedSet = stored!.blocks.first.workingSets[1];
      expect(storedSet.done, isTrue);
      expect(storedSet.catalog!.metrics['reported_load']!.raw, _load(4));
      expect(stored.restTotal, 90);
      final saves = w.drafts.saves.length;
      await w.advance(_second * 3);
      expect(w.drafts.saves, hasLength(saves));
    });

    test('a logged set writes as it did before value ticks existed: a draft '
        'save per event, one token write and one post, all at once', () async {
      final w = await world(notifications: true);
      final shown = w.mirror!.mirrors.length;
      final set = w.moving;
      w.c.focusSet(set);
      w.c.logLiveSet();
      w.c.startRestAfterLog(set, 90);
      await w.settle();
      expect(w.drafts.saves, [Duration.zero, Duration.zero, Duration.zero]);
      expect(w.db.writes, hasLength(4));
      expect(w.mirror!.mirrors, hasLength(shown + 1));
      await w.advance(_second * 3);
      expect(w.db.writes, hasLength(4));
    });

    test('every immediate change of S6 is written by its own flush, the '
        'pending value with it, and never again by the timer', () async {
      final w = await world(second: true);
      final row = w.c.draft.blocks[1];
      late SetState removed;
      late int removedAt;
      final events = <String, FutureOr<void> Function()>{
        'focus': () => w.c.focusSet(w.next),
        'log': () => w.c.logLiveSet(),
        'RIR prompt': () => w.c.setRirFromPrompt(w.next, 2),
        'unlog': () => w.c.undoLog(w.next),
        'value on a logged set': () {
          w.logged.reps = 9;
          w.c.valueChanged(w.logged);
        },
        'catalog value without the value flag': () =>
            w.c.updateCatalogMetric(w.next, 'repetitions', '9'),
        'toggle done': () => w.c.toggleDone(w.block, w.next),
        'mark not done': () => w.c.markNotDone(w.next),
        'start rest': () => w.c.startRest(60),
        'add rest': () => w.c.addRestTime(30),
        'stop rest': () => w.c.stopRest(),
        'set rest': () => w.c.setRestRaw(DateTime.now(), 45),
        'add set': () => w.c.addSet(w.block),
        'remove set': () {
          removed = w.block.workingSets.last;
          removedAt = w.c.removeSet(w.block, removed);
        },
        'restore set': () => w.c.restoreSet(w.block, removed, removedAt),
        'add warm-up': () => w.c.addWarmupSet(w.block),
        'catalog selection': () => w.c.appendCatalogSet(row, w.press.selection),
        'move exercise up': () {
          final at = w.c.draft.blocks.indexOf(row);
          w.c.moveBlockTo(at, at - 1);
        },
        'move exercise to': () => w.c.moveBlockTo(0, 1),
        'add block': () => w.c.addBlock(
          w.row.exercise,
          sessionRepo: SessionRepository.local(w.store),
          allowRepeat: true,
          catalogSelection: w.row.selection,
        ),
        'add exercise': () async {
          final catalog = CatalogExecutionRepository.local(w.store);
          final owned = await catalog.commitPrepared(
            await catalog.prepareSelection(
              displayLabel: 'Synthetic fly',
              customId: 'synthetic-fly',
              profile: CatalogMeasurementProfileEvidence.forKey('load_reps'),
            ),
          );
          await w.c.addCatalogBlock(
            owned.exercise,
            owned.selection,
            sessionRepo: SessionRepository.local(w.store),
          );
        },
        'close or open exercise': () =>
            w.c.setExpanded(w.block, !w.block.expanded),
        'remove exercise': () => w.c.removeBlock(w.c.draft.blocks.last),
      };
      var i = 0;
      for (final MapEntry(key: name, value: event) in events.entries) {
        w.tick(_load(i++));
        await w.advance(_ms(300));
        expect(w.drafts.saves, isEmpty, reason: '$name: the value waits');
        final at = w.clock.now;
        await event();
        await w.settle();
        expect(w.drafts.saves, isNotEmpty, reason: '$name is written');
        expect(w.drafts.saves, everyElement(at), reason: '$name at once');
        await w.expectStoredEqualsMemory(name);
        expect(w.c.persistenceOwed, isFalse, reason: name);
        w.drafts.saves.clear();
        await w.advance(_second * 2);
        expect(w.drafts.saves, isEmpty, reason: '$name: not written again');
      }
    });

    // A write that copied before an immediate change must not settle it:
    // the change's own flush still writes it.
    for (final (during, event) in [
      ('a timed save', 'a set logged'),
      ('a timed save', 'a set added'),
      ('an immediate save', 'a set logged'),
      ('a notification action save', 'a set logged'),
    ]) {
      test('$event while $during is writing is written by its own flush, '
          'with no time elapsed', () async {
        final w = await world();
        final token = during == 'a notification action save'
            ? (await w.drafts.notificationToken())!
            : null;
        await w.settle();
        final hold = w.db.holdWrite();
        Future<Object?>? action;
        w.tick('61');
        switch (during) {
          case 'a timed save':
            await w.clock.advance(_second, pumpEventQueue);
          case 'an immediate save':
            w.c.focusSet(w.next);
          default:
            // A step past the next one: refused, so nothing is adopted.
            action = w.c.applyNotificationIntent(
              _intent(token!, step: token.step + 2),
            );
        }
        await hold.entered.future;
        final at = w.clock.now;
        final set = w.c.liveSet!.set;
        final sets = w.block.allSets.length;
        if (event == 'a set logged') {
          w.c.logLiveSet();
        } else {
          w.c.addSet(w.block);
        }
        hold.release();
        await action;
        await w.settle();
        expect(w.clock.now, at);
        await w.expectStoredEqualsMemory();
        final stored = (await w.stored())!.blocks.firstWhere(
          (b) => b.exercise.id == w.press.exercise.id,
        );
        if (event == 'a set logged') {
          expect(
            stored.allSets.singleWhere((s) => s.id == set.id).done,
            isTrue,
          );
        } else {
          expect(stored.allSets, hasLength(sets + 1));
        }
      });
    }

    test('a timed write held across the selection upgrade: the upgrade is '
        'written by its own flush once it lands, and a block ticked before '
        'keeps its older selection', () async {
      final w = await world(upgrade: true);
      final curls = [
        for (final b in w.c.draft.blocks)
          if (b.exercise.id == w.curl!.exercise.id) b,
      ];
      expect(curls, hasLength(2));
      final [untouched, ticked] = curls;
      final older = ticked.catalogSelection!.bundleDigest;
      expect(untouched.catalogSelection!.bundleDigest, older);
      // A tick on the second curl: its block is no longer the one built.
      final set = ticked.workingSets.first;
      w.c.updateCatalogMetric(set, 'reported_load', '12', asValueChange: true);
      // Its timed write is held in the store while the upgrade runs.
      final hold = w.db.holdWrite();
      await w.clock.advance(_second, pumpEventQueue);
      await hold.entered.future;
      final at = w.clock.now;
      final heard = <bool>[];
      w.c.addListener(() => heard.add(w.c.notifyingValueTick));
      await w.c.upgradeSelections(SessionRepository.local(w.store));
      expect(heard, [false], reason: 'one immediate change');
      expect(untouched.catalogSelection!.bundleDigest, isNot(older));
      expect(ticked.catalogSelection!.bundleDigest, older);
      expect(set.catalog!.selection.bundleDigest, older);
      expect(w.drafts.saves, [at], reason: 'only the held timed write');
      hold.release();
      await w.settle();
      expect(w.clock.now, at);
      // The held timed write, then the upgrade's flush: none lost, none
      // twice.
      expect(w.drafts.saves, [at, at]);
      expect(w.db.writes, [at, at]);
      expect(w.c.persistenceOwed, isFalse);
      await w.expectStoredEqualsMemory();
      final stored = [
        for (final b in (await w.stored())!.blocks)
          if (b.exercise.id == w.curl!.exercise.id) b,
      ];
      expect(stored[0].catalogSelection!.bundleDigest, isNot(older));
      expect(stored[1].catalogSelection!.bundleDigest, older);
      expect(
        stored[1].workingSets.first.catalog!.metrics['reported_load']!.raw,
        '12',
      );
      await w.advance(_second * 2);
      expect(w.drafts.saves, hasLength(2));
    });

    test('supersets and drop sets A16: a day starts with its superset, and '
        'its planned drops on the last working set; the selection upgrade '
        'keeps both, also when the superset is changed before it', () async {
      final w = await world(upgrade: true, superset: true);
      final [first, second, ..._] = w.c.draft.blocks;
      final drops = [...first.workingSets.last.drops];
      void expectKept() {
        expect(first.workingSets.map((s) => s.drops.length), [0, 2]);
        expect(first.workingSets.last.drops, drops);
        expect(drops.map((d) => d.metrics['repetitions']!.raw), ['8', '8']);
        expect(second.allSets.every((s) => s.drops.isEmpty), isTrue);
      }

      expectKept();
      expect(w.c.groups.first, [first, second]);
      expect(first.supersetId, 'day-superset');
      expect(first.workingSets.map((s) => s.round), [0, 1]);
      expect(second.expanded, first.expanded);
      final older = first.catalogSelection!.bundleDigest;
      w.c.joinSuperset(first, w.block);
      await w.c.upgradeSelections(SessionRepository.local(w.store));
      await w.settle();
      for (final block in [first, second]) {
        expect(block.catalogSelection!.bundleDigest, isNot(older));
      }
      expectKept();
      expect(w.c.groups.first, [first, second, w.block]);
      await w.expectStoredEqualsMemory();
    });

    test('a drop added before the selection upgrade: its exercise keeps the '
        'older selection, as one with a set added does', () async {
      final w = await world(upgrade: true, superset: true);
      final [first, second, ..._] = w.c.draft.blocks;
      final older = first.catalogSelection!.bundleDigest;
      w.c.addDrop(first, first.workingSets.first);
      await w.c.upgradeSelections(SessionRepository.local(w.store));
      expect(first.catalogSelection!.bundleDigest, older);
      expect(second.catalogSelection!.bundleDigest, isNot(older));
      await w.settle();
    });

    test('the selection upgrade after the first frame is written at once '
        'with a value save pending', () async {
      final w = await world(upgrade: true);
      final curl = w.c.draft.blocks.firstWhere(
        (b) => b.exercise.id == w.curl!.exercise.id,
      );
      final before = curl.catalogSelection!.bundleDigest;
      final heard = <bool>[];
      w.c.addListener(() => heard.add(w.c.notifyingValueTick));
      w.tick('61');
      await w.advance(_ms(300));
      expect(w.drafts.saves, isEmpty);
      final at = w.clock.now;
      await w.c.upgradeSelections(SessionRepository.local(w.store));
      await w.settle();
      expect(curl.catalogSelection!.bundleDigest, isNot(before));
      expect(heard, [true, false], reason: 'the tick, then one immediate');
      expect(w.drafts.saves, isNotEmpty);
      expect(w.drafts.saves, everyElement(at));
      await w.expectStoredEqualsMemory();
      final saves = w.drafts.saves.length;
      await w.advance(_second * 2);
      expect(w.drafts.saves, hasLength(saves));
    });

    test('seeded loads moved to the displayed unit before the selection '
        'upgrade: the blocks still upgrade, their seeds in that unit, and the '
        'move is saved by the timed save', () async {
      final w = await world(upgrade: true);
      final curls = [
        for (final b in w.c.draft.blocks)
          if (b.exercise.id == w.curl!.exercise.id) b,
      ];
      final older = curls.first.catalogSelection!.bundleDigest;
      String loadOf(SetState s) {
        final load = s.catalog!.metrics['reported_load']!;
        return '${load.raw} ${load.unit}';
      }

      for (final set in curls.expand((b) => b.allSets)) {
        expect(loadOf(set), '0 kg');
        expect(set.catalogOrigins['reported_load'], CatalogValueOrigin.seed);
      }
      final heard = <bool>[];
      w.c.addListener(() => heard.add(w.c.notifyingValueTick));
      // What the live screen does when it opens with lb displayed.
      w.c.loadUnit = 'lb';
      expect(heard, isEmpty, reason: 'a zero shows the same in both units');
      expect(w.c.persistenceOwed, isTrue);
      for (final set in curls.expand((b) => b.allSets)) {
        expect(loadOf(set), '0 lb');
      }
      await w.c.upgradeSelections(SessionRepository.local(w.store));
      await w.settle();
      for (final curl in curls) {
        expect(curl.catalogSelection!.bundleDigest, isNot(older));
        for (final set in curl.allSets) {
          expect(set.catalog!.selection.bundleDigest, isNot(older));
          expect(loadOf(set), '0 lb');
          expect(set.catalogOrigins['reported_load'], CatalogValueOrigin.seed);
        }
      }
      await w.advance(_second * 2);
      expect(w.c.persistenceOwed, isFalse);
      await w.expectStoredEqualsMemory();
    });

    test('ticks, then Finish succeeds: the value is saved once before the '
        'commit, the stored draft equals the workout while it is pending, and '
        'the timer firing meanwhile writes nothing', () async {
      final w = await world();
      await w.drag(count: 5);
      final hold = w.db.holdCommit();
      final finish = w.c.commitFinish(WorkoutRepository.local(w.db));
      await hold.entered.future;
      expect(w.c.finishPending, isTrue);
      expect(w.drafts.saves, [w.clock.now]);
      expect(await w.storedLoad(w.moving.id), _load(4));
      await w.expectStoredEqualsMemory();
      // The timer armed by the first tick would fire now.
      await w.clock.advance(_second * 2, () async {});
      expect(w.drafts.saves, hasLength(1));
      // While the Finish is pending a value change is not a value tick.
      final heard = <bool>[];
      w.c.addListener(() => heard.add(w.c.notifyingValueTick));
      w.c.valueChanged(w.next);
      expect(heard, [false]);
      expect(w.clock.armed, 0);
      hold.release();
      await finish;
      expect(w.c.hasSession, isFalse);
      expect(await w.stored(), isNull);
      expect(w.drafts.saves, hasLength(1));
      expect(w.db.commits, hasLength(1));
      await w.advance(_second * 2);
      expect(w.drafts.saves, hasLength(1));
    });

    test(
      'ticks, then Finish fails and is retried: the stored draft holds '
      'the value meanwhile and the retry commits with no second save',
      () async {
        final w = await world();
        await w.drag(count: 5);
        w.db.refuseNextCommit = true;
        final repository = WorkoutRepository.local(w.db);
        await expectLater(
          w.c.commitFinish(repository),
          throwsA(isA<StoreException>()),
        );
        expect(w.c.finishPending, isTrue);
        expect(await w.storedLoad(w.moving.id), _load(4));
        await w.expectStoredEqualsMemory();
        await w.advance(_second * 3);
        expect(w.drafts.saves, hasLength(1));
        await w.c.commitFinish(repository);
        expect(w.c.hasSession, isFalse);
        expect(await w.stored(), isNull);
        expect(w.drafts.saves, hasLength(1));
        expect(w.db.commits, hasLength(2));
      },
    );

    test('a failed save of the owed value before the commit is settled by '
        'the retry with the revision the Finish expects', () async {
      final w = await world();
      await w.drag(count: 5);
      w.db.refuseWrites = true;
      final repository = WorkoutRepository.local(w.db);
      await expectLater(
        w.c.commitFinish(repository),
        throwsA(isA<StoreException>()),
      );
      expect(w.db.commits, isEmpty);
      expect(await w.storedLoad(w.moving.id), _initialLoad);
      w.db.refuseWrites = false;
      await w.c.commitFinish(repository);
      expect(w.c.hasSession, isFalse);
      expect(await w.stored(), isNull);
      final finished = await w.store.getAll('SELECT id FROM sessions');
      expect(finished, hasLength(1));
    });
  });

  group('A15 replay', () {
    // The process ends at each moment (ms from the first tick of a ten
    // second drag) and the store is reopened.
    for (final end in [50, 950, 1000, 1050, 4450, 4500, 9950, 10000, 10500]) {
      test('ending ${end}ms into a drag reopens with every logged set, its '
          'rest and the moving value as of at most a second earlier', () async {
        final w = await world();
        final rest = (w.c.restStart, w.c.restTotal);
        final count = (end ~/ 100 + 1).clamp(0, 100);
        await w.drag(count: count);
        await w.advanceTo(_ms(end));
        final movingId = w.moving.id, loggedId = w.logged.id;
        await w.endAndReopen();
        final stored = await w.stored();
        expect(stored, isNotNull);
        final sets = stored!.blocks.single.workingSets;
        final logged = sets.singleWhere((s) => s.id == loggedId);
        expect(logged.done, isTrue);
        expect(logged.catalog!.metrics['reported_load']!.raw, _initialLoad);
        expect(logged.catalog!.metrics['repetitions']!.raw, '8');
        expect((stored.restStart, stored.restTotal), rest);
        // The value at time t: the last tick at or before t.
        String valueAt(int t) => t < 0 ? _initialLoad : _load(t ~/ 100);
        final allowed = {
          valueAt(end - 1000),
          for (var i = 0; i < count; i++)
            if (100 * i >= end - 1000 && 100 * i <= end) _load(i),
        };
        final restored = sets
            .singleWhere((s) => s.id == movingId)
            .catalog!
            .metrics['reported_load']!
            .raw;
        expect(allowed, contains(restored), reason: 'restored $restored');
      });
    }

    test('ending right after a set is logged reopens with that set', () async {
      final w = await world();
      await w.drag(count: 15);
      final set = w.moving;
      w.c.focusSet(set);
      w.c.logLiveSet();
      w.c.startRestAfterLog(set, 120);
      await w.settle();
      await w.endAndReopen();
      final stored = (await w.stored())!.blocks.single.workingSets;
      final restored = stored.singleWhere((s) => s.id == set.id);
      expect(restored.done, isTrue);
      expect(restored.catalog!.metrics['reported_load']!.raw, _load(14));
    });
  });

  group('A16 leaving and lifecycle with a value save pending', () {
    test('each non-resumed lifecycle state writes the value before its '
        'barrier completes', () async {
      final w = await world();
      var i = 0;
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.detached,
      ]) {
        w.tick(_load(i++));
        await w.advance(_ms(200));
        expect(w.drafts.saves, isEmpty, reason: state.name);
        w.manager.didChangeAppLifecycleState(state);
        await w.manager.notificationWorkIdle();
        expect(await w.storedLoad(w.moving.id), w.memoryLoad);
        expect(w.drafts.saves, [w.clock.now], reason: state.name);
        w.drafts.saves.clear();
        await w.advance(_second * 2);
        expect(w.drafts.saves, isEmpty, reason: '${state.name}: once');
      }
    });

    for (final notifications in [false, true]) {
      test('minimise writes the value at once '
          '(${notifications ? 'with' : 'without'} a notification)', () async {
        final w = await world(notifications: notifications);
        w.manager.screenOpen = true;
        await w.settle();
        w.drafts.saves.clear();
        w.tick('77');
        await w.advance(_ms(100));
        w.manager.screenOpen = false;
        await w.settle();
        expect(await w.storedLoad(w.moving.id), '77');
        expect(w.drafts.saves, [w.clock.now]);
        await w.advance(_second * 2);
        expect(w.drafts.saves, hasLength(1));
      });
    }

    test('leaving the screen while a failed Finish waits reports nothing '
        'more', () async {
      final w = await world();
      w.manager.screenOpen = true;
      await w.settle();
      w.tick('61');
      // The Finish's own save of the owed value fails: the Finish waits for
      // a retry with that save owed.
      w.db.refuseWrites = true;
      await expectLater(
        w.c.commitFinish(WorkoutRepository.local(w.db)),
        throwsA(isA<StoreException>()),
      );
      await w.settle();
      expect(w.c.finishPending, isTrue);
      expect(w.c.persistenceOwed, isTrue);
      final reported = List.of(w.errors);
      w.manager.screenOpen = false;
      await w.settle();
      expect(w.errors, reported);
    });

    test('discard clears the draft and the pending value is never written '
        'after it', () async {
      final w = await world();
      w.tick('77');
      await w.c.discard();
      expect(await w.stored(), isNull);
      await w.advance(_second * 3);
      expect(w.drafts.saves, isEmpty);
    });
  });

  group('A17 the notification', () {
    test('is refreshed after every immediate event, never after a value '
        'tick or its timed save, and posts what the workout shows', () async {
      final w = await world(notifications: true);
      final mirror = w.mirror!;
      final shown = mirror.mirrors.length;
      await w.drag(count: 30);
      await w.advance(_second * 2);
      expect(w.drafts.saves, isNotEmpty);
      expect(mirror.mirrors, hasLength(shown));
      final events = <void Function()>[
        () => w.c.focusSet(w.moving),
        () {
          w.c.logLiveSet();
          w.c.startRestAfterLog(w.moving, 75);
        },
        () => w.c.addRestTime(30),
        () => w.c.addSet(w.block),
      ];
      for (final event in events) {
        final before = mirror.mirrors.length;
        event();
        await w.settle();
        expect(mirror.mirrors.length, before + 1);
        w.tick('99', w.next);
        await w.settle();
        await w.advance(_second * 2);
        expect(mirror.mirrors.length, before + 1);
      }
      final last = mirror.mirrors.last;
      final token = (await w.drafts.notificationToken())!;
      expect(last.restStart, w.c.restStart);
      expect(last.restTotal, 105);
      expect(last.alert, w.manager.restEndAlertWanted);
      expect(
        last.payload,
        workoutNotificationPayload(
          token.action,
          token.step,
          workoutNotificationView(
            name: w.c.draft.name,
            startedAt: w.c.draft.startedAt,
            restStart: w.c.restStart,
            restTotal: w.c.restTotal,
            nextName: notificationNextName(w.c),
            locale: 'en',
          ),
        ),
      );
    });

    test('a set logged and then a tick before its refresh lands still shows '
        'the rest', () async {
      final w = await world(notifications: true);
      w.c.stopRest();
      await w.settle();
      expect(w.mirror!.mirrors.last.restStart, isNull);
      final set = w.moving;
      w.c.logLiveSet();
      w.c.startRestAfterLog(set, 80);
      w.tick('55', w.next);
      await w.settle();
      expect(w.mirror!.mirrors.last.restStart, w.c.restStart);
      expect(w.mirror!.mirrors.last.restTotal, 80);
    });

    test('a tick while that refresh is under way does not drop it', () async {
      final w = await world(notifications: true);
      w.c.stopRest();
      await w.settle();
      final shown = w.mirror!.mirrors.length;
      final set = w.moving;
      // The log's draft save passes; the refresh's token write is held.
      final hold = w.db.holdWrite(skip: 1);
      w.c.logLiveSet();
      w.c.startRestAfterLog(set, 80);
      await hold.entered.future;
      expect(w.mirror!.mirrors, hasLength(shown));
      w.tick('55', w.next);
      hold.release();
      await w.settle();
      expect(w.mirror!.mirrors, hasLength(shown + 1));
      expect(w.mirror!.mirrors.last.restTotal, 80);
      expect(w.mirror!.mirrors.last.restStart, w.c.restStart);
    });

    test('a +30s from the notification while a value save is pending keeps '
        'the extended rest and the value in the stored draft', () async {
      final w = await world();
      final token = (await w.drafts.notificationToken())!;
      w.tick('61');
      await w.advance(_ms(300));
      final outcome = await w.c.applyNotificationIntent(_intent(token));
      expect(outcome!.change, isNotNull);
      await w.settle();
      final stored = (await w.stored())!;
      expect(stored.restTotal, 120);
      expect(await w.storedLoad(w.moving.id), '61');
      await w.expectStoredEqualsMemory();
    });

    test(
      'a value moved while a notification action is saving is held while '
      'callbacks are frozen and stored within a second after it settles',
      () async {
        final w = await world();
        final token = (await w.drafts.notificationToken())!;
        w.tick('61');
        // The action saves the owed value first; that write is held, so the
        // workout stays frozen while time passes.
        final hold = w.db.holdWrite();
        // A step past the next one: refused, so nothing is adopted.
        final work = w.c.applyNotificationIntent(
          _intent(token, step: token.step + 2),
        );
        await hold.entered.future;
        expect(w.c.callbacksFrozen, isTrue);
        w.tick('62');
        // The tick's timer fires while frozen: nothing is written.
        await w.clock.advance(_ms(1500), pumpEventQueue);
        expect(w.drafts.saves, hasLength(1));
        expect(w.c.persistenceOwed, isTrue);
        hold.release();
        await work;
        await w.settle();
        expect(w.c.callbacksFrozen, isFalse);
        final settled = w.clock.now;
        expect(await w.storedLoad(w.moving.id), '61');
        await w.advance(_second);
        expect(await w.storedLoad(w.moving.id), '62');
        expect(w.drafts.saves.last - settled, lessThanOrEqualTo(_second));
        expect(w.c.persistenceOwed, isFalse);
      },
    );
  });

  group('A18 a failed timed save', () {
    test('is reported, leaves the value owed, and the next flush writes '
        'it', () async {
      final w = await world();
      w.db.refuseWrites = true;
      w.tick('70');
      await w.advance(_second);
      expect(w.drafts.saves, [_second]);
      expect(w.errors, hasLength(1));
      expect(w.errors.single, isA<StoreException>());
      expect(w.c.persistenceOwed, isTrue);
      expect(await w.storedLoad(w.moving.id), _initialLoad);
      w.db.refuseWrites = false;
      await w.manager.flushPersistence();
      expect(await w.storedLoad(w.moving.id), '70');
      expect(w.c.persistenceOwed, isFalse);
    });

    for (final notifications in [false, true]) {
      test('leaving the screen with a refused save reports it once '
          '(${notifications ? 'with' : 'without'} a notification)', () async {
        final w = await world(notifications: notifications);
        w.manager.screenOpen = true;
        await w.settle();
        w.tick('70');
        w.db.refuseWrites = true;
        w.manager.screenOpen = false;
        await w.settle();
        expect(w.errors, hasLength(1));
        expect(w.errors.single, isA<StoreException>());
        expect(w.c.persistenceOwed, isTrue);
      });
    }

    test('a set logged after it stays an owed immediate change until the '
        'write holding the set lands', () async {
      final w = await world();
      w.db.refuseWrites = true;
      w.tick('70');
      expect(w.c.persistenceOwed, isTrue);
      expect(w.c.immediateChangeOwed, isFalse, reason: 'only a tick');
      await w.advance(_second);
      expect(w.drafts.pending, isNotNull);
      w.db.refuseWrites = false;
      // The re-commit of the failed write passes; the write of the current
      // state, which holds the logged set, is held.
      final hold = w.db.holdWrite(skip: 1);
      final set = w.c.liveSet!.set;
      w.c.logLiveSet();
      await hold.entered.future;
      expect(w.c.immediateChangeOwed, isTrue);
      hold.release();
      await w.settle();
      expect(w.c.immediateChangeOwed, isFalse);
      await w.expectStoredEqualsMemory();
      final stored = (await w.stored())!.blocks.single.allSets;
      expect(stored.singleWhere((s) => s.id == set.id).done, isTrue);
    });

    test('a later tick retries it on the next timed save and clears the '
        'report', () async {
      final w = await world();
      w.db.refuseWrites = true;
      w.tick('70');
      await w.advance(_second);
      expect(w.errors, hasLength(1));
      w.db.refuseWrites = false;
      w.tick('71');
      await w.advance(_second);
      expect(await w.storedLoad(w.moving.id), '71');
      expect(w.cleared, [w.errors.single]);
      expect(w.c.persistenceOwed, isFalse);
    });
  });
}

var _intents = 0;

/// A journaled +30s on [token]'s action, at its next step unless [step]
/// names another.
NotificationIntent _intent(IssuedNotificationToken token, {int? step}) {
  final n = (++_intents).toRadixString(16).padLeft(12, '0');
  return NotificationIntent(
    intentId: '00000000-0000-4000-8000-$n',
    actionId: 'alkion.dev.add_30s',
    kind: NotificationIntentKind.add,
    tappedAt: DateTime.now().toUtc(),
    payload: NotificationEnvelope(
      action: token.action,
      step: step ?? token.step,
    ),
  );
}
