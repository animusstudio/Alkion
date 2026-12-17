import 'dart:async';

import 'package:alkion/data/exercise_repository.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/data/session_writer.dart' show UnsavedEditors;
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/domain/local_action.dart';
import 'package:alkion/session/catalog_set_values_editor.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/catalog_ui/catalog_picker.dart';
import 'package:alkion/ui/catalog_history_editor.dart';
import 'package:alkion/ui/history_screen.dart';
import 'package:alkion/theme/alkion_icon.dart';
import 'package:alkion/widgets/ruler_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/finished_catalog_workout.dart';
import '../../support/icon_finders.dart';
import '../../support/screen_harness.dart';
import '../../support/sheet_motion_expect.dart';

/// Production SQLite for every attempt; only the outcome is faulted. Before
/// COMMIT a statement breaks a deferred foreign key, so nothing lands;
/// after COMMIT the landed result is hidden from the caller (uncertain).
class _ApplyFaults implements LocalDatabase {
  _ApplyFaults(this.store, {required this.afterCommit});
  final LocalStore store;
  final bool afterCommit;
  int remaining = 0;
  final actions = <LocalAction>[];

  /// When set, every apply waits for it first.
  Completer<void>? gate;

  @override
  String get profileId => store.profileId;
  @override
  StoreToken get token => store.token;
  @override
  Future<LocalActionResult> apply(
    LocalAction action,
    Future<Object?> Function(LocalTransaction) mutate, {
    StoreToken? expected,
  }) async {
    actions.add(action);
    await gate?.future;
    final fault = remaining > 0;
    if (fault) remaining--;
    final result = await store.apply(action, (tx) async {
      final value = await mutate(tx);
      if (fault && !afterCommit) {
        await tx.execute('INSERT INTO operation_dependencies VALUES(?,?,?,?)', [
          profileId,
          action.family.name,
          action.operationId,
          'test-missing-dependency',
        ]);
      }
      return value;
    }, expected: expected);
    if (fault) throw StateError('synthetic lost COMMIT result');
    return result;
  }

  @override
  Future<List<Map<String, dynamic>>> getAll(
    String sql, [
    List<Object?> parameters = const [],
  ]) => store.getAll(sql, parameters);
  @override
  Future<Map<String, dynamic>> get(
    String sql, [
    List<Object?> parameters = const [],
  ]) => store.get(sql, parameters);
  @override
  Future<Map<String, dynamic>?> getOptional(
    String sql, [
    List<Object?> parameters = const [],
  ]) => store.getOptional(sql, parameters);
  @override
  Stream<List<Map<String, dynamic>>> watch(
    String sql, {
    List<Object?> parameters = const [],
  }) => store.watch(sql, parameters: parameters);
  @override
  Future<T> readTransaction<T>(
    Future<T> Function(LocalRead) callback, {
    StoreToken? expected,
  }) => store.readTransaction(callback, expected: expected);
  @override
  Future<T> writeTransaction<T>(
    Future<T> Function(LocalTransaction) callback, {
    StoreToken? expected,
  }) => store.writeTransaction(callback, expected: expected);
}

const exactKg = '80.125000000000000001';

/// Opens [harness] on the current schema with one finished catalog workout
/// `w` of two sets of the custom exercise Bench, `w-0` and `w-1`, each
/// [exactKg] kg × 5 at RIR 2, then runs [also]. Returns Bench's exercise id.
Future<String> _open(
  WidgetTester tester,
  ScreenHarness harness, {
  Future<void> Function(FixtureDatabase d, String bench)? also,
}) async {
  final bundle = syntheticCatalogBundle();
  late String bench;
  await harness.open(
    tester,
    catalog: bundle,
    seed: (d) async {
      final owned = await seedCustomExercise(
        d,
        bundle,
        'Bench',
        customId: 'bench',
      );
      bench = owned.exercise.id;
      await finishCatalogWorkout(d, 'w', DateTime(2026, 11, 2, 9), [
        (owned, exactKg, '5', false),
        (owned, exactKg, '5', false),
      ]);
      await also?.call(d, bench);
    },
  );
  return bench;
}

void main() {
  setUp(UnsavedEditors.instance.resetForTesting);
  tearDown(UnsavedEditors.instance.resetForTesting);

  /// Opens a real History card for session `w` over [fault].
  Future<
    ({
      SessionRepository repository,
      Map<String, dynamic> session,
      int operations,
    })
  >
  openCard(
    WidgetTester tester,
    ScreenHarness harness,
    _ApplyFaults fault, {
    required String exerciseId,
  }) async {
    late SessionRepository repository;
    late Exercise exercise;
    late Map<String, dynamic> session;
    late int operations;
    await tester.runAsync(() async {
      final store = harness.database.store;
      repository = SessionRepository.local(
        RealZoneDatabase(fault, Zone.current),
      );
      exercise = (await ExerciseRepository.local(store).byId(exerciseId))!;
      session = await store.get("SELECT * FROM sessions WHERE id='w'");
      operations = (await store.getAll('SELECT * FROM operations')).length;
    });
    setPhone(tester, width: 412, height: 1400);
    await tester.pumpWidget(
      harness.wrap(
        Scaffold(
          body: SingleChildScrollView(
            child: SessionCard(
              session: HistorySessionRow(
                id: 'w',
                localRevision: session['revision'] as int,
                date: '2026-11-02',
                splitLabel: 'Push',
                exerciseCount: 1,
                prCount: 0,
                tonnageKg: 0,
              ),
              catalogMap: {exerciseId: exercise},
              sessionRepo: repository,
              units: harness.units,
            ),
          ),
        ),
      ),
    );
    await settleReal(tester, ticks: 3);
    await tester.tap(findGlyph(AlkionGlyph.chevronRight).first);
    await settleReal(tester, ticks: 5);
    return (repository: repository, session: session, operations: operations);
  }

  Future<List<Map<String, dynamic>>> rows(
    WidgetTester tester,
    ScreenHarness harness,
    String sql,
  ) async => (await tester.runAsync(() => harness.database.store.getAll(sql)))!;

  /// Each stored set of `w` that is not deleted: its repetitions and its
  /// load, exactly as stored.
  Future<Map<String, (Object?, Object?)>> stored(
    WidgetTester tester,
    ScreenHarness harness,
  ) async => {
    for (final s in (await tester.runAsync(
      () => SessionRepository.local(harness.database.store).setsForSession('w'),
    ))!)
      s.id: (
        s.catalog!.metrics['repetitions']?.raw,
        s.catalog!.metrics['reported_load']?.raw,
      ),
  };

  /// The values editor of the editor's row [setId], or of its last row.
  Finder editorRow([String? setId]) => setId == null
      ? find
            .descendant(
              of: find.byType(CatalogHistoryEditor),
              matching: find.byType(CatalogSetValuesEditor),
            )
            .last
      : find.descendant(
          of: find.byType(CatalogHistoryEditor),
          matching: find.byKey(ValueKey(setId)),
        );

  /// Types [value] as [metric] of the editor's row [setId] (its last row by
  /// default), through the modal number entry.
  Future<void> typeMetric(
    WidgetTester tester,
    String metric,
    String value, {
    String? setId,
  }) async {
    final row = editorRow(setId);
    final typed = find.descendant(
      of: row,
      matching: find.byKey(ValueKey('catalog-type-$metric')),
    );
    final control = typed.evaluate().isNotEmpty
        ? typed.first
        : find
              .descendant(
                of: row,
                matching: find.byKey(ValueKey('catalog-ruler-$metric')),
              )
              .first;
    await tester.ensureVisible(control);
    await tester.pump();
    await tester.tap(control);
    await settleReal(tester, ticks: 5);
    await tester.enterText(find.byKey(const Key('number-entry-field')), value);
    await tester.tap(find.byKey(const Key('number-entry-done')));
    await settleReal(tester, ticks: 5);
  }

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.text('Save'));
    await settleReal(tester, ticks: 10);
  }

  /// Saves, expects the "Couldn't save" dialog and dismisses it.
  Future<void> saveFails(WidgetTester tester) async {
    await save(tester);
    await settleUntilFound(tester, find.text('OK'), where: 'write-failed');
    await tester.tap(find.text('OK'));
    await settleReal(tester, ticks: 3);
  }

  /// Closes the editor when nothing it holds is unsaved.
  Future<void> closeEditor(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Close'));
    await settleReal(tester, ticks: 10);
    expect(find.byType(CatalogHistoryEditor), findsNothing);
  }

  /// Another writer sets [setId]'s repetitions to [reps] on the store.
  Future<void> otherWriterEdits(
    WidgetTester tester,
    ScreenHarness harness,
    String setId,
    String reps,
  ) async {
    await tester.runAsync(() async {
      final other = SessionRepository.local(harness.database.store);
      final set = (await other.setsForSession(
        'w',
      )).firstWhere((s) => s.id == setId);
      await other.preloadCatalogDependencies(set.catalog!.selection);
      await other.commitPrepared(
        other.prepareCatalogSetEdit(
          sessionId: 'w',
          workoutRevision: set.workoutRevision!,
          setId: setId,
          setRevision: set.localRevision!,
          evidence: CatalogSetEvidence(
            selection: set.catalog!.selection,
            metrics: {
              ...set.catalog!.metrics,
              'repetitions': CatalogMetricEvidence.fromInput(
                reps,
                metric: 'repetitions',
                unit: 'count',
              ),
            },
          ),
        ),
      );
    });
  }

  testWidgets('a set without catalog data opens no editor: History shows '
      'the save failure and writes nothing', (tester) async {
    final harness = ScreenHarness();
    addTearDown(harness.close);
    // No profile the app opens holds such a row (catalog send follow-ups
    // D3); the fixture store plants it on purpose, after the workout's sets.
    final bench = await _open(
      tester,
      harness,
      also: (d, bench) => d.plantWithoutCatalogBytes(
        'History refuses to edit a set without catalog data',
        'INSERT INTO sets (id, session_id, exercise_id, set_number, '
            'weight_kg, reps, rir, is_warmup, is_top_set, is_pr) '
            "VALUES ('native', 'w', ?, 3, '60.00', 5, NULL, 0, 0, 0)",
        [bench],
      ),
    );
    late _ApplyFaults fault;
    await tester.runAsync(() async {
      fault = _ApplyFaults(harness.database.store, afterCommit: false);
    });
    await openCard(tester, harness, fault, exerciseId: bench);
    final before = await tester.runAsync(harness.database.store.inventory);
    // The catalog block, then the row without catalog data.
    expect(find.text('Bench'), findsNWidgets(2));
    await tester.tap(find.text('Bench').last);
    await settleReal(tester, ticks: 5);
    expect(find.byType(CatalogHistoryEditor), findsNothing);
    expect(find.text("Couldn't save"), findsOneWidget);
    await tester.tap(find.text('OK'));
    await settleReal(tester, ticks: 3);
    expect(await tester.runAsync(harness.database.store.inventory), before);
    expect(fault.actions, isEmpty);
    expect(UnsavedEditors.instance.unsaved(), isEmpty);

    // Control: the catalog block opens its editor.
    await tester.tap(find.text('Bench').first);
    await settleReal(tester, ticks: 5);
    expect(find.byType(CatalogHistoryEditor), findsOneWidget);
    await closeEditor(tester);
    await harness.unmount(tester);
  });

  for (final afterCommit in [false, true]) {
    final mode = afterCommit ? 'uncertain COMMIT' : 'refused COMMIT';
    testWidgets(
      'a History set edit after a $mode: a later edit waits behind it, the '
      'editor closes, the next flush retries it once with its own identity; '
      'untouched raw evidence, one row and outbox entry',
      (tester) async {
        final harness = ScreenHarness();
        addTearDown(harness.close);
        final bench = await _open(tester, harness);
        late _ApplyFaults fault;
        await tester.runAsync(() async {
          fault = _ApplyFaults(
            harness.database.store,
            afterCommit: afterCommit,
          );
        });
        final card = await openCard(tester, harness, fault, exerciseId: bench);
        await tester.tap(find.text('Bench'));
        await settleReal(tester, ticks: 5);
        expect(find.byType(CatalogHistoryEditor), findsOneWidget);
        // Every attempt fails until the "next flush" below.
        fault.remaining = 1000;
        await typeMetric(tester, 'repetitions', '6', setId: 'w-0');
        await saveFails(tester);
        expect(find.text('Not saved yet'), findsOneWidget);
        final original = fault.actions.single;
        // A later edit of another set waits behind the owed write: Save
        // retries that write first, with its own identity, and prepares
        // nothing newer while it fails.
        await typeMetric(tester, 'repetitions', '7', setId: 'w-1');
        await saveFails(tester);
        expect(fault.actions, hasLength(2));
        expect(
          fault.actions.map((a) => a.operationId).toSet(),
          {original.operationId},
          reason: 'every retry keeps the original identity',
        );
        // The editor can be closed: the edit no write covers is discarded
        // on the confirmed prompt; the owed write stays owed.
        await tester.tap(find.byTooltip('Close'));
        await settleReal(tester, ticks: 3);
        expect(find.text('Discard unsaved changes?'), findsOneWidget);
        await tester.tap(find.text('Discard').last);
        await settleReal(tester, ticks: 10);
        expect(find.byType(CatalogHistoryEditor), findsNothing);
        expect(UnsavedEditors.instance.unsaved(), ['catalog_history']);
        // The next flush lands it, once.
        fault.remaining = 0;
        await tester.runAsync(UnsavedEditors.instance.drainOrThrow);
        expect(UnsavedEditors.instance.unsaved(), isEmpty);
        await tester.runAsync(UnsavedEditors.instance.drainOrThrow);
        expect(fault.actions, hasLength(3));
        expect(fault.actions.map((a) => a.operationId).toSet(), {
          original.operationId,
        });
        expect(await stored(tester, harness), {
          'w-0': ('6', exactKg),
          'w-1': ('5', exactKg),
        });
        final sets = await rows(
          tester,
          harness,
          "SELECT * FROM sets WHERE session_id='w'",
        );
        expect(sets, hasLength(2), reason: 'no duplicate row');
        final after = await rows(tester, harness, 'SELECT * FROM operations');
        expect(
          after,
          hasLength(card.operations + 1),
          reason: 'one outbox entry per write',
        );
        expect(after.last['operation_id'], original.operationId);
        expect(after.last['input_bytes'], original.bytes);
        final workout = (await rows(
          tester,
          harness,
          "SELECT * FROM sessions WHERE id='w'",
        )).single;
        expect(
          workout['revision'],
          (card.session['revision'] as int) + 1,
          reason: 'no revision gap',
        );
        await harness.unmount(tester);
      },
    );
  }

  testWidgets(
    'reopening History after an owed write: blocked while it fails, then '
    'opened on fresh revisions once it lands; each write lands once',
    (tester) async {
      final harness = ScreenHarness();
      addTearDown(harness.close);
      final bench = await _open(tester, harness);
      late _ApplyFaults fault;
      await tester.runAsync(() async {
        fault = _ApplyFaults(harness.database.store, afterCommit: false);
      });
      final card = await openCard(tester, harness, fault, exerciseId: bench);
      await tester.tap(find.text('Bench'));
      await settleReal(tester, ticks: 5);
      fault.remaining = 1000;
      await typeMetric(tester, 'repetitions', '6', setId: 'w-0');
      await saveFails(tester);
      await closeEditor(tester);
      expect(UnsavedEditors.instance.unsaved(), ['catalog_history']);
      final original = fault.actions.first.operationId;

      // Still failing: no second editor opens beside the owed write.
      await tester.tap(find.text('Bench'));
      await settleReal(tester, ticks: 5);
      expect(find.byType(CatalogHistoryEditor), findsNothing);
      expect(find.text("Couldn't save"), findsOneWidget);
      expect(
        find.textContaining("Some earlier changes aren't saved yet."),
        findsOneWidget,
      );
      expect(
        find.text('Discard'),
        findsNothing,
        reason: 'a transient failure offers no discard',
      );
      await tester.tap(find.text('OK'));
      await settleReal(tester, ticks: 3);

      // It lands on the retry before the editor opens on fresh revisions.
      fault.remaining = 0;
      await tester.tap(find.text('Bench'));
      await settleReal(tester, ticks: 8);
      expect(find.byType(CatalogHistoryEditor), findsOneWidget);
      expect(UnsavedEditors.instance.unsaved(), isEmpty);
      expect(
        tester
            .widget<RulerPicker>(
              find.descendant(
                of: editorRow('w-0'),
                matching: find.byKey(
                  const ValueKey('catalog-ruler-repetitions'),
                ),
              ),
            )
            .value,
        6,
        reason: 'the landed edit shows',
      );
      await typeMetric(tester, 'repetitions', '4', setId: 'w-1');
      await save(tester);
      expect(find.text('OK'), findsNothing, reason: 'no conflict');
      expect(find.byType(CatalogHistoryEditor), findsNothing);
      final operations = await rows(
        tester,
        harness,
        'SELECT * FROM operations',
      );
      expect(operations, hasLength(card.operations + 2));
      expect(
        operations.where((o) => o['operation_id'] == original),
        hasLength(1),
      );
      expect(await stored(tester, harness), {
        'w-0': ('6', exactKg),
        'w-1': ('4', exactKg),
      });
      final workout = (await rows(
        tester,
        harness,
        "SELECT * FROM sessions WHERE id='w'",
      )).single;
      expect(workout['revision'], (card.session['revision'] as int) + 2);
      await harness.unmount(tester);
    },
  );

  testWidgets(
    'a permanent conflict is said in the editor; History offers a confirmed '
    'discard that drops only the owed set changes',
    (tester) async {
      final harness = ScreenHarness();
      addTearDown(harness.close);
      final bench = await _open(tester, harness);
      late _ApplyFaults fault;
      await tester.runAsync(() async {
        fault = _ApplyFaults(harness.database.store, afterCommit: false);
      });
      final card = await openCard(tester, harness, fault, exerciseId: bench);
      await tester.tap(find.text('Bench'));
      await settleReal(tester, ticks: 5);
      // Another writer moves the workout on after the editor read it.
      await otherWriterEdits(tester, harness, 'w-1', '6');
      await typeMetric(tester, 'repetitions', '7', setId: 'w-0');
      await saveFails(tester);
      expect(find.text('Not saved yet'), findsNothing);
      expect(
        find.byKey(const Key('history-not-saved-permanent')),
        findsOneWidget,
      );
      await closeEditor(tester);
      expect(UnsavedEditors.instance.unsaved(), ['catalog_history']);
      // Another History owed write elsewhere is not touched by this discard.
      UnsavedEditors.instance.owe('elsewhere', 'history_delete', () async {
        throw const StoreException('recovery_required');
      });

      // History shows the mapped conflict and the explicit discard.
      await tester.tap(find.text('Bench'));
      await settleReal(tester, ticks: 5);
      expect(find.byType(CatalogHistoryEditor), findsNothing);
      expect(
        find.textContaining('This changed since you opened it.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Discard'));
      await settleReal(tester, ticks: 3);
      await tester.tap(find.text('Keep editing'));
      await settleReal(tester, ticks: 3);
      expect(UnsavedEditors.instance.unsaved(), [
        'catalog_history',
        'history_delete',
      ]);
      await tester.tap(find.text('Bench'));
      await settleReal(tester, ticks: 5);
      await tester.tap(find.text('Discard'));
      await settleReal(tester, ticks: 3);
      expect(find.text('Discard unsaved changes?'), findsOneWidget);
      await tester.tap(find.text('Discard').last);
      await settleReal(tester, ticks: 3);
      expect(UnsavedEditors.instance.unsaved(), ['history_delete']);
      UnsavedEditors.instance.discard('elsewhere');
      final operations = await rows(
        tester,
        harness,
        'SELECT * FROM operations',
      );
      expect(
        operations,
        hasLength(card.operations + 1),
        reason: 'only the other writer landed',
      );
      expect(await stored(tester, harness), {
        'w-0': ('5', exactKg),
        'w-1': ('6', exactKg),
      });
      // The editor now opens and saves normally.
      await tester.tap(find.text('Bench'));
      await settleReal(tester, ticks: 8);
      expect(find.byType(CatalogHistoryEditor), findsOneWidget);
      await typeMetric(tester, 'repetitions', '7', setId: 'w-0');
      await save(tester);
      expect(find.text('OK'), findsNothing);
      expect(find.byType(CatalogHistoryEditor), findsNothing);
      expect((await stored(tester, harness))['w-0'], ('7', exactKg));
      await harness.unmount(tester);
    },
  );

  testWidgets(
    'Add set and a Remove behind a failing owed write wait and land in order '
    'once it does',
    (tester) async {
      final harness = ScreenHarness();
      addTearDown(harness.close);
      final bench = await _open(tester, harness);
      late _ApplyFaults fault;
      await tester.runAsync(() async {
        fault = _ApplyFaults(harness.database.store, afterCommit: true);
      });
      final card = await openCard(tester, harness, fault, exerciseId: bench);
      await tester.tap(find.text('Bench'));
      await settleReal(tester, ticks: 5);
      fault.remaining = 1000;
      await typeMetric(tester, 'repetitions', '6', setId: 'w-0');
      await saveFails(tester);
      final owed = fault.actions.first.operationId;
      await tester.tap(find.text('Add set'));
      await settleReal(tester, ticks: 3);
      await typeMetric(tester, 'reported_load', '20');
      await typeMetric(tester, 'repetitions', '5');
      // w-1 is the second row.
      await tester.tap(find.byTooltip('Remove').at(1));
      await settleReal(tester, ticks: 3);
      await saveFails(tester);
      expect(find.text('Not saved yet'), findsOneWidget);
      expect(
        fault.actions.map((a) => a.operationId).toSet(),
        {owed},
        reason: 'nothing newer is prepared before the owed write lands',
      );
      fault.remaining = 0;
      await save(tester);
      expect(find.text('OK'), findsNothing);
      expect(find.byType(CatalogHistoryEditor), findsNothing);
      expect(UnsavedEditors.instance.unsaved(), isEmpty);
      final operations = await rows(
        tester,
        harness,
        'SELECT * FROM operations',
      );
      expect(operations, hasLength(card.operations + 3));
      final actions = operations.skip(card.operations).toList();
      expect(actions.first['operation_id'], owed);
      final sets = await rows(
        tester,
        harness,
        "SELECT * FROM sets WHERE session_id='w' AND deleted=0 ORDER BY set_number",
      );
      expect(sets.map((r) => r['id']), ['w-0', isNot('w-1')]);
      expect(sets.last['rir'], isNull, reason: 'an added set has no RIR');
      final values = await stored(tester, harness);
      expect(values['w-0'], ('6', exactKg));
      expect(values[sets.last['id']], ('5', '20'));
      final workout = (await rows(
        tester,
        harness,
        "SELECT * FROM sessions WHERE id='w'",
      )).single;
      expect(workout['revision'], (card.session['revision'] as int) + 3);
      await harness.unmount(tester);
    },
  );

  testWidgets(
    'an owed session delete blocks only its own session; a permanent one is '
    'offered a confirmed discard; elsewhere it never blocks',
    (tester) async {
      final harness = ScreenHarness();
      addTearDown(harness.close);
      final bench = await _open(tester, harness);
      late _ApplyFaults fault;
      await tester.runAsync(() async {
        fault = _ApplyFaults(harness.database.store, afterCommit: false);
      });
      await openCard(tester, harness, fault, exerciseId: bench);
      Future<void> failing(String key, String category) async =>
          throw StoreException(category);
      // A transiently failing delete of another session: retried, not blocking.
      UnsavedEditors.instance.owe(
        'history_delete:1:other-session:3',
        'history_delete',
        () => failing('a', 'recovery_required'),
      );
      await tester.tap(find.text('Bench'));
      await settleReal(tester, ticks: 8);
      expect(find.text("Couldn't save"), findsNothing);
      expect(find.byType(CatalogHistoryEditor), findsOneWidget);
      await closeEditor(tester);

      // A permanently failing delete elsewhere: offered once, then editing opens.
      UnsavedEditors.instance.owe(
        'history_delete:1:gone-session:4',
        'history_delete',
        () => failing('b', 'revision_conflict'),
      );
      await tester.tap(find.text('Bench'));
      await settleReal(tester, ticks: 5);
      expect(find.text('Discard'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await settleReal(tester, ticks: 8);
      expect(find.byType(CatalogHistoryEditor), findsOneWidget);
      await closeEditor(tester);
      await tester.tap(find.text('Bench'));
      await settleReal(tester, ticks: 8);
      expect(find.text('Discard'), findsNothing);
      expect(find.byType(CatalogHistoryEditor), findsOneWidget);
      await closeEditor(tester);

      // A permanently failing delete of this session blocks it until discarded.
      UnsavedEditors.instance.owe(
        'history_delete:1:w:5',
        'history_delete',
        () => failing('c', 'revision_conflict'),
      );
      await tester.tap(find.text('Bench'));
      await settleReal(tester, ticks: 5);
      expect(find.byType(CatalogHistoryEditor), findsNothing);
      await tester.tap(find.text('Discard'));
      await settleReal(tester, ticks: 3);
      expect(find.text('Discard unsaved changes?'), findsOneWidget);
      await tester.tap(find.text('Discard').last);
      await settleReal(tester, ticks: 3);
      expect(
        UnsavedEditors.instance.owed().map((o) => o.key),
        isNot(contains('history_delete:1:w:5')),
      );
      await tester.tap(find.text('Bench'));
      await settleReal(tester, ticks: 8);
      expect(find.byType(CatalogHistoryEditor), findsOneWidget);
      await closeEditor(tester);
      expect(fault.actions, isEmpty, reason: 'no History write was attempted');
      await harness.unmount(tester);
    },
  );

  testWidgets('a double tap while owed work is retried opens one editor', (
    tester,
  ) async {
    final harness = ScreenHarness();
    addTearDown(harness.close);
    final bench = await _open(tester, harness);
    late _ApplyFaults fault;
    late Completer<void> slow;
    await tester.runAsync(() async {
      fault = _ApplyFaults(harness.database.store, afterCommit: false);
      slow = Completer<void>();
    });
    await openCard(tester, harness, fault, exerciseId: bench);
    UnsavedEditors.instance.owe(
      'history_delete:1:elsewhere:2',
      'history_delete',
      () => slow.future,
    );
    await tester.tap(find.text('Bench'));
    await tester.pump();
    await tester.tap(find.text('Bench'));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('history-add-exercise')));
    await tester.pump();
    await tester.runAsync(() async => slow.complete());
    await settleReal(tester, ticks: 10);
    expect(find.byType(CatalogHistoryEditor), findsOneWidget);
    expect(find.text('Add exercise'), findsOneWidget, reason: 'no picker');
    expect(find.text('Exercise catalog unavailable'), findsNothing);
    await closeEditor(tester);
    await harness.unmount(tester);
  });

  testWidgets(
    'Add exercise right after a sheet write reads the session revision '
    'fresh and lands without conflict',
    (tester) async {
      final harness = ScreenHarness();
      addTearDown(harness.close);
      final bundle = syntheticCatalogBundle();
      late String bench, custom;
      await harness.open(
        tester,
        catalog: bundle,
        seed: (d) async {
          final owned = await seedCustomExercise(
            d,
            bundle,
            'Bench',
            customId: 'bench',
          );
          bench = owned.exercise.id;
          await finishCatalogWorkout(d, 'w', DateTime(2026, 11, 2, 9), [
            (owned, exactKg, '5', false),
            (owned, exactKg, '5', false),
          ]);
          custom = await seedExercise(
            d,
            'synthetic-custom',
            'Synthetic custom row',
            catalog: bundle,
          );
        },
      );
      late _ApplyFaults fault;
      await tester.runAsync(() async {
        fault = _ApplyFaults(harness.database.store, afterCommit: false);
      });
      Future<void> typeFirst(String metric, String value) async {
        final typed = find.byKey(ValueKey('catalog-type-$metric'));
        final control = typed.evaluate().isNotEmpty
            ? typed.first
            : find.byKey(ValueKey('catalog-ruler-$metric')).first;
        await tester.ensureVisible(control);
        await tester.pump();
        await tester.tap(control);
        await settleReal(tester, ticks: 5);
        await tester.enterText(
          find.byKey(const Key('number-entry-field')),
          value,
        );
        await tester.tap(find.byKey(const Key('number-entry-done')));
        await settleReal(tester, ticks: 5);
      }

      final card = await openCard(tester, harness, fault, exerciseId: bench);
      await tester.tap(find.text('Bench'));
      await settleReal(tester, ticks: 5);
      expect(find.byType(CatalogHistoryEditor), findsOneWidget);
      await typeFirst('repetitions', '6');
      await tester.tap(find.text('Save'));
      await settleReal(tester, ticks: 10);
      expect(find.byType(CatalogHistoryEditor), findsNothing);
      // The card still holds the revision it was built with.
      await tester.tap(find.byKey(const ValueKey('history-add-exercise')));
      await settleReal(tester, ticks: 5);
      await tester.enterText(
        find.byKey(const Key('catalog-search')),
        'Synthetic custom row',
      );
      await tester.pump();
      await tester.pump();
      final row = find.byKey(ValueKey(harness.catalog.exercises[custom]!.key));
      await tester.scrollUntilVisible(
        row,
        100,
        scrollable: find
            .descendant(
              of: find.byType(CatalogPicker),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.tap(row);
      await settleReal(tester, ticks: 10);
      expect(find.byType(CatalogHistoryEditor), findsOneWidget);
      // Add exercise opens the editor on the one sheet helper, tall.
      expectHelperSheet(tester, tall: true, reason: 'History add exercise');
      for (final (metric, value) in [
        ('reported_load', '20'),
        ('repetitions', '5'),
      ]) {
        await typeFirst(metric, value);
      }
      await tester.tap(find.text('Save'));
      await settleReal(tester, ticks: 10);
      expect(find.text('OK'), findsNothing, reason: 'no conflict');
      expect(find.byType(CatalogHistoryEditor), findsNothing);
      final operations = await rows(
        tester,
        harness,
        'SELECT * FROM operations',
      );
      expect(operations, hasLength(card.operations + 2));
      final stored = await rows(
        tester,
        harness,
        "SELECT * FROM sets WHERE session_id='w' AND deleted=0",
      );
      expect(stored, hasLength(3));
      expect(stored.where((r) => r['exercise_id'] == custom), hasLength(1));
      await harness.unmount(tester);
    },
  );

  testWidgets(
    'an uncertain COMMIT reconciles once, then a permanent conflict behind it '
    'stops and can be discarded without touching the landed write',
    (tester) async {
      final harness = ScreenHarness();
      addTearDown(harness.close);
      final bench = await _open(tester, harness);
      late _ApplyFaults fault;
      await tester.runAsync(() async {
        fault = _ApplyFaults(harness.database.store, afterCommit: true);
      });
      final card = await openCard(tester, harness, fault, exerciseId: bench);
      await tester.tap(find.text('Bench'));
      await settleReal(tester, ticks: 5);
      fault.remaining = 1;
      await typeMetric(tester, 'repetitions', '6', setId: 'w-0');
      await saveFails(tester);
      expect(find.text('Not saved yet'), findsOneWidget);
      final head = fault.actions.single.operationId;
      // Another writer moves the workout on behind the uncertain head.
      await otherWriterEdits(tester, harness, 'w-1', '6');
      await typeMetric(tester, 'repetitions', '4', setId: 'w-1');
      // The head replays (reconciled, not rewritten); the edit behind it
      // conflicts for good: shown as a different failure.
      await saveFails(tester);
      expect(
        find.byKey(const Key('history-not-saved-permanent')),
        findsOneWidget,
      );
      expect(fault.actions.where((a) => a.operationId == head), hasLength(2));
      // Its owed write is discarded from History.
      await closeEditor(tester);
      await tester.tap(find.text('Bench'));
      await settleReal(tester, ticks: 5);
      expect(find.byType(CatalogHistoryEditor), findsNothing);
      await tester.tap(find.text('Discard'));
      await settleReal(tester, ticks: 3);
      await tester.tap(find.text('Discard').last);
      await settleReal(tester, ticks: 3);
      expect(UnsavedEditors.instance.unsaved(), isEmpty);
      final operations = await rows(
        tester,
        harness,
        'SELECT * FROM operations',
      );
      expect(operations, hasLength(card.operations + 2));
      expect(operations.where((o) => o['operation_id'] == head), hasLength(1));
      expect(await stored(tester, harness), {
        'w-0': ('6', exactKg),
        'w-1': ('6', exactKg),
      });
      await harness.unmount(tester);
    },
  );
}
