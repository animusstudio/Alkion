import 'dart:async';
import 'dart:convert';
import 'dart:ui' show SemanticsAction;

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:alkion/domain/evidence.dart' show localBytes;
import 'package:alkion/domain/local_action.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/data/exercise_repository.dart' show DomainRecovery;
import 'package:alkion/shell/app_shell.dart';
import 'package:alkion/catalog_ui/catalog_picker.dart';
import 'package:alkion/ui/day_editor.dart';
import 'package:alkion/ui/day_slot_card.dart';
import 'package:alkion/ui/day_view.dart';
import 'package:alkion/ui/exercise_editor.dart';
import 'package:alkion/ui/plan_screen.dart';
import 'package:alkion/ui/split_tab.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:alkion/widgets/plan_form.dart';
import 'package:alkion/theme/alkion_icon.dart';

import '../support/screen_harness.dart';

// Delay only the chosen application save before forwarding to real apply.
// Holding LocalStore's maintenance transaction would also block the reads
// needed to reopen the next editor; this seam tests route ownership, not SQL.
class _DelayedPlanSaveDatabase extends RealZoneDatabase {
  _DelayedPlanSaveDatabase(FixtureDatabase db) : super(db, db.zone);
  final started = Completer<void>();
  final released = Completer<void>();
  @override
  Future<LocalActionResult> apply(
    LocalAction action,
    Future<Object?> Function(LocalTransaction) mutate, {
    StoreToken? expected,
  }) async {
    if (action.target.id == 'd2' && action.action == LocalActionKind.planEdit) {
      if (!started.isCompleted) {
        started.complete();
      }
      await released.future;
    }
    return super.apply(action, mutate, expected: expected);
  }
}

// These adapters only hold recovery or refuse one request before real apply.
// Every successful mutation still executes its production repository and store.
class _EditorRecoveryGate {
  _EditorRecoveryGate(this.db, {this.enabled = true});
  final FixtureDatabase db;
  bool enabled;
  final started = Completer<void>();
  final released = Completer<void>();
  int completed = 0;
  DomainRecovery get service => DomainRecovery(
    () => db.zone.run(() async {
      if (enabled) {
        if (!started.isCompleted) {
          started.complete();
        }
        await released.future;
      }
      await db.store.recover();
      completed++;
    }),
  );
  void release() {
    if (!released.isCompleted) {
      released.complete();
    }
  }
}

class _EditorApplyAudit extends RealZoneDatabase {
  _EditorApplyAudit(FixtureDatabase db, {this.failFirstDelete = false})
    : super(db, db.zone);
  bool failFirstDelete;
  final attempts = <({LocalAction action, StoreToken? token})>[];
  @override
  Future<LocalActionResult> apply(
    LocalAction action,
    Future<Object?> Function(LocalTransaction) mutate, {
    StoreToken? expected,
  }) {
    attempts.add((action: action, token: expected));
    if (failFirstDelete && action.action == LocalActionKind.definitionDelete) {
      failFirstDelete = false;
      return Future.error(const StoreException('synthetic_before_apply'));
    }
    return super.apply(action, mutate, expected: expected);
  }
}

List<String?> _exerciseEditorIds(WidgetTester tester) => [
  for (final e in tester.widgetList<ExerciseEditor>(
    find.byType(ExerciseEditor),
  ))
    e.id,
];

/// The synthetic catalog the exercise editor tests open with: exercises are
/// edited through the catalog browser, which lists stored custom exercises.
final _bundle = syntheticCatalogBundle();

/// The stored ids of [_seedWithCustom]'s custom exercises.
late String _benchId, _newId;

/// [seedLong], plus custom exercises named as two of its rows.
Future<void> _seedWithCustom(FixtureDatabase d) async {
  await seedLong(d);
  _benchId = await seedExercise(
    d,
    'custom-bench',
    'Bench Press',
    catalog: _bundle,
  );
  final added = await seedCustomExercise(
    d,
    _bundle,
    'Brand New Movement',
    customId: 'custom-new',
  );
  _newId = added.exercise.id;
  // A slot of its own on day d1, so deleting it asks about days and
  // removes the slot. It pins the exercise's selection, as the day editor
  // writes it: a slot without one is refused when the delete removes it.
  await d.execute(
    'INSERT INTO day_template_items (id, day_template_id, exercise_id, position, '
    'target_warmup_sets, target_working_sets, target_rep_low, target_rep_high, '
    'target_rir_low, target_rir_high, is_template, created_by, created_at, '
    'tracking_context_id, catalog_selection_bytes) '
    "VALUES ('d1-custom', 'd1', ?, 4, 1, 3, 6, 10, 1, 2, 0, 'u1', ?, ?, ?)",
    [
      _newId,
      DateTime.now().toUtc().toIso8601String(),
      added.selection.contextId,
      localBytes(added.selection.toJson()),
    ],
  );
}

/// Opens the custom exercise [name] from the Exercises tab's catalog
/// browser: its row's details, then Edit exercise.
Future<void> _openNamedExercise(WidgetTester tester, String name) async {
  await tester.tap(
    find
        .descendant(
          of: find.byType(PlanScreen),
          matching: find.text(_l.planTabExercises),
        )
        .first,
  );
  final search = find.descendant(
    of: find.byType(PlanScreen),
    matching: find.byKey(const Key('catalog-search')),
  );
  await settleUntilFound(tester, search, where: 'exercise library');
  await tester.enterText(search, name);
  await tester.pump();
  await tester.pump();
  final row = find.descendant(
    of: find.byType(CatalogPickerRow),
    matching: find.text(name),
  );
  await settleUntilFound(tester, row, where: 'custom exercise row');
  // The library's stored-exercise watch names the row's exercise for Edit.
  await settleReal(tester, ticks: 10);
  await tester.ensureVisible(row.first);
  await tester.pump();
  await tester.tap(row.first);
  await settleReal(tester, ticks: 5);
  final edit = find.text(_l.planEditExercise);
  await tester.ensureVisible(edit.last);
  await tester.pump();
  await tester.tap(edit.last);
  await settleUntilFound(
    tester,
    find.descendant(
      of: find.byType(ExerciseEditor),
      matching: find.byType(ListView),
    ),
    where: 'exercise editor',
  );
  // Let the details sheet finish closing above the editor.
  await settleReal(tester, ticks: 10);
}

Future<void> _recordEditorDisposal(
  WidgetTester tester,
  ScreenHarness harness,
  _EditorApplyAudit audit,
  String label,
  String table,
  String id,
  _EditorRecoveryGate gate,
) async {
  final row = await tester.runAsync(
    () => harness.database.get('SELECT * FROM $table WHERE id=?', [id]),
  );
  final operations = await tester.runAsync(
    () => harness.database.getAll(
      'SELECT * FROM operations WHERE target_id=?',
      [id],
    ),
  );
  debugPrintSynchronously(
    'ALKION_EDITOR_DISPOSAL ${jsonEncode({
      'case': label,
      'profile_id': harness.database.profileId,
      'row': row,
      'operations': operations,
      'recovery_completed': gate.completed,
      'day_editors': _dayEditorIds(tester),
      'exercise_editors': _exerciseEditorIds(tester),
      'attempts': [
        for (final attempt in audit.attempts) {'operation_id': attempt.action.operationId, 'input_hash': attempt.action.hash, 'input_bytes': attempt.action.bytes, 'base': attempt.action.baseLocalRevision, 'target': attempt.action.target.toJson(), 'action': attempt.action.action.name, 'token_profile': attempt.token?.profileId, 'token_generation': attempt.token?.generation},
      ],
    })}',
  );
}

Future<void> _expectEditorOperation(
  WidgetTester tester,
  ScreenHarness harness,
  _EditorApplyAudit audit,
  String id,
  String action, {
  int attempts = 1,
}) async {
  expect(audit.attempts, hasLength(attempts));
  final first = audit.attempts.first;
  for (final attempt in audit.attempts) {
    expect(attempt.action.operationId, first.action.operationId);
    expect(attempt.action.bytes, first.action.bytes);
    expect(attempt.action.hash, first.action.hash);
    expect(attempt.action.baseLocalRevision, 1);
    expect(attempt.token?.profileId, first.token?.profileId);
    expect(attempt.token?.generation, first.token?.generation);
  }
  expect(first.token?.profileId, harness.database.profileId);
  expect(first.token?.generation, harness.database.token.generation);
  // The custom exercise's own creation is an earlier operation on it.
  final operations = await tester.runAsync(
    () => harness.database.getAll(
      'SELECT * FROM operations WHERE target_id=? AND action=?',
      [id, action],
    ),
  );
  expect(operations, hasLength(1));
  expect(operations!.single['action'], action);
  expect(operations.single['operation_id'], first.action.operationId);
  expect(operations.single['input_bytes'], first.action.bytes);
  expect(operations.single['input_hash'], first.action.hash);
  expect(operations.single['base_local_revision'], 1);
}

final _l = lookupAppLocalizations(const Locale('en'));

Finder get _discardTitle => find.text(_l.planDiscardTitle);

// Field renders its label upper-cased.
Finder _inField(String label, Finder matching) => find.descendant(
  of: find.ancestor(
    of: find.text(label.toUpperCase()),
    matching: find.byType(Field),
  ),
  matching: matching,
);

Finder get _workingSetsInc =>
    _inField(_l.dayEditorWorkingSets, find.byKey(const Key('stepper-inc')));
Finder get _workingSetsDec =>
    _inField(_l.dayEditorWorkingSets, find.byKey(const Key('stepper-dec')));
Finder _workingSetsShows(String v) =>
    _inField(_l.dayEditorWorkingSets, find.text(v));

Finder _dayCard(String name) =>
    find.byWidgetPredicate((w) => w is SplitDayCard && w.name == name);

/// The ids of the day editors mounted now, fading ones included.
List<String?> _dayEditorIds(WidgetTester tester) => [
  for (final e in tester.widgetList<DayEditor>(find.byType(DayEditor))) e.id,
];

Future<void> _tapVisible(WidgetTester tester, Finder target) async {
  final editor = find.byType(ExerciseEditor).evaluate().isNotEmpty
      ? find.byType(ExerciseEditor)
      : find.byType(DayEditor);
  await scrollIntoView(tester, editor, target);
  await Scrollable.ensureVisible(tester.element(target), alignment: 0.5);
  await settleReal(tester, ticks: 2);
  expect(target.hitTestable(), findsOneWidget);
  await tester.tap(target.hitTestable());
  await settleReal(tester, ticks: 3);
}

/// Mounts the shell and switches to the Plan tab.
Future<void> _openPlan(
  WidgetTester tester,
  ScreenHarness harness, {
  LocalDatabase? database,
  DomainRecovery? recovery,
}) async {
  await tester.pumpWidget(
    harness.wrap(
      AppShell(onLogout: () async {}, auth: Object()),
      extra: [
        if (database != null) Provider<LocalDatabase>.value(value: database),
        if (recovery != null) Provider<DomainRecovery>.value(value: recovery),
      ],
    ),
  );
  await settleReal(tester);
  await openTab(tester, AlkionGlyph.plan);
}

/// The day views mounted now for [id], fading ones included.
Finder _dayView(String id) =>
    find.byWidgetPredicate((w) => w is DayView && w.id == id);

/// The ids of the day views mounted now, fading ones included.
List<String> _dayViewIds(WidgetTester tester) => [
  for (final v in tester.widgetList<DayView>(find.byType(DayView))) v.id,
];

/// Taps the card named [name], which opens that day's view.
Future<void> _viewDay(WidgetTester tester, [String name = longDay]) async {
  await settleUntilFound(tester, _dayCard(name), where: 'Plan split');
  await tester.tap(_dayCard(name));
  await settleUntilFound(tester, find.byType(DayView), where: 'day view');
}

/// The open view's Edit, called through the widget so these navigation
/// tests do not depend on the view's own layout.
Future<void> _editFromView(WidgetTester tester, [String id = 'd1']) async {
  tester.widget<DayView>(_dayView(id)).onEdit();
  await tester.pump();
  await settleUntilFound(tester, find.byType(DaySlotCard), where: 'day editor');
}

/// Opens seedLong's four-slot day: its card shows the view, whose Edit
/// opens the editor.
Future<void> _openDay(WidgetTester tester) async {
  await _viewDay(tester);
  await _editFromView(tester);
}

/// Expands the open day's Bench Press slot, scrolling it to the top.
Future<void> _expandBenchPress(WidgetTester tester) => _tapVisible(
  tester,
  find.descendant(
    of: find.byType(DayEditor),
    matching: find.text('Bench Press'),
  ),
);

/// Opens the custom Bench Press from the Exercises sub-tab.
Future<void> _openExercise(WidgetTester tester) =>
    _openNamedExercise(tester, 'Bench Press');

/// A system back press, as the platform delivers it.
Future<void> _back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await settleReal(tester, ticks: 10);
}

/// An Android predictive back gesture, started at the left edge and committed.
Future<void> _predictiveBack(WidgetTester tester) async {
  Future<void> send(String method, [Object? arguments]) =>
      tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        SystemChannels.backGesture.name,
        SystemChannels.backGesture.codec.encodeMethodCall(
          MethodCall(method, arguments),
        ),
        (_) {},
      );
  await send('startBackGesture', <String, Object?>{
    'touchOffset': <double>[5.0, 300.0],
    'progress': 0.0,
    'swipeEdge': 0,
  });
  await send('commitBackGesture');
  await settleReal(tester, ticks: 10);
}

/// Real-async ticks with short frames until [until] holds: database work
/// lands, but a 220ms editor fade does not finish.
Future<void> _shortTicks(
  WidgetTester tester, {
  required bool Function() until,
}) async {
  for (var i = 0; i < 30 && !until(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump(const Duration(milliseconds: 4));
  }
}

void main() {
  final harness = ScreenHarness();
  tearDown(harness.close);

  group('day editor', () {
    testWidgets('a day card opens the view; Back there returns to the list '
        'without asking', (tester) async {
      await harness.open(tester);
      setPhone(tester, width: 412);
      await _openPlan(tester, harness);
      await _viewDay(tester);
      await settleReal(tester, ticks: 6);
      expect(_dayViewIds(tester), ['d1']);
      expect(find.byType(DayEditor), findsNothing);
      expect(find.byType(SplitTab), findsNothing);
      expect(find.text(_l.planTabSplit), findsOneWidget);
      final plan = tester.state<PlanScreenState>(find.byType(PlanScreen));
      expect(plan.hasUnsavedEdits, isFalse);

      await _back(tester);
      expect(_discardTitle, findsNothing);
      expect(find.byType(DayView), findsNothing);
      expect(_dayCard(longDay), findsOneWidget);

      // The header chevron does the same.
      await _viewDay(tester);
      await tester.tap(find.byKey(const Key('plan-editor-back')));
      await settleReal(tester, ticks: 10);
      expect(find.byType(DayView), findsNothing);
      expect(_dayCard(longDay), findsOneWidget);
      await harness.unmount(tester);
    });

    testWidgets('untouched, back from the editor returns to the view '
        'without asking', (tester) async {
      await harness.open(tester);
      setPhone(tester, width: 412);
      await _openPlan(tester, harness);
      await _openDay(tester);
      expect(find.text(_l.planEditDay), findsOneWidget);

      await _back(tester);
      expect(_discardTitle, findsNothing);
      expect(find.byType(DayEditor), findsNothing);
      expect(_dayViewIds(tester), ['d1']);

      await _back(tester);
      expect(find.byType(DayView), findsNothing);
      expect(_dayCard(longDay), findsOneWidget);
      await harness.unmount(tester);
    });

    testWidgets('the card menu Edit and New training day open the editor '
        'directly and Back returns to the list', (tester) async {
      await harness.open(tester);
      setPhone(tester, width: 412);
      await _openPlan(tester, harness);
      await settleUntilFound(tester, _dayCard(longDay), where: 'Plan split');
      await tester.tap(
        find
            .descendant(
              of: _dayCard(longDay),
              matching: find.byTooltip(_l.trainingDayActions(longDay)),
            )
            .first,
      );
      await settleReal(tester, ticks: 10);
      await tester.tap(find.text(_l.planEditDay).last);
      await settleUntilFound(
        tester,
        find.byType(DaySlotCard),
        where: 'day editor',
      );
      expect(find.byType(DayView), findsNothing);
      expect(_dayEditorIds(tester), ['d1']);

      await _back(tester);
      expect(find.byType(DayEditor), findsNothing);
      expect(find.byType(DayView), findsNothing);
      expect(_dayCard(longDay), findsOneWidget);

      final create = find.text(_l.planNewDay);
      await scrollIntoView(tester, find.byType(SplitTab), create);
      await tester.tap(create);
      await settleUntilFound(tester, find.byType(DayEditor), where: 'new day');
      expect(_dayEditorIds(tester), [null]);
      expect(find.byType(DayView), findsNothing);

      await _back(tester);
      expect(find.byType(DayEditor), findsNothing);
      expect(find.byType(DayView), findsNothing);
      expect(_dayCard(longDay), findsOneWidget);
      await harness.unmount(tester);
    });

    testWidgets('a view that reports its day gone returns to the list', (
      tester,
    ) async {
      await harness.open(tester);
      setPhone(tester, width: 412);
      await _openPlan(tester, harness);
      await _viewDay(tester);
      tester.widget<DayView>(_dayView('d1')).onClose();
      await settleReal(tester, ticks: 10);
      expect(find.byType(DayView), findsNothing);
      expect(_dayCard(longDay), findsOneWidget);
      await harness.unmount(tester);
    });

    testWidgets('a stepped count asks before back discards it', (tester) async {
      await harness.open(tester);
      setPhone(tester, width: 412);
      await _openPlan(tester, harness);
      await _openDay(tester);
      await _expandBenchPress(tester);
      await _tapVisible(tester, _workingSetsInc);

      await _back(tester);
      expect(_discardTitle, findsOneWidget);
      expect(find.text(_l.planDiscardDayMessage), findsOneWidget);
      expect(find.byType(DayEditor), findsOneWidget);
      await harness.unmount(tester);
    });

    testWidgets('a count stepped up and back down does not ask', (
      tester,
    ) async {
      await harness.open(tester);
      setPhone(tester, width: 412);
      await _openPlan(tester, harness);
      await _openDay(tester);
      await _expandBenchPress(tester);
      await _tapVisible(tester, _workingSetsInc);
      await _tapVisible(tester, _workingSetsDec);

      await _back(tester);
      expect(_discardTitle, findsNothing);
      expect(find.byType(DayEditor), findsNothing);
      await harness.unmount(tester);
    });

    testWidgets('a half-typed count asks before back discards it', (
      tester,
    ) async {
      await harness.open(tester);
      setPhone(tester, width: 412);
      await _openPlan(tester, harness);
      await _openDay(tester);
      await _expandBenchPress(tester);
      await _tapVisible(tester, _workingSetsShows('3'));
      final field = _inField(_l.dayEditorWorkingSets, find.byType(TextField));
      expect(field, findsOneWidget);
      // Still focused: nothing has committed the typed value yet.
      await tester.enterText(field, '5');
      await tester.pump();

      await _back(tester);
      expect(_discardTitle, findsOneWidget);
      await harness.unmount(tester);
    });

    testWidgets('an edited day name asks before back discards it', (
      tester,
    ) async {
      await harness.open(tester);
      setPhone(tester, width: 412);
      await _openPlan(tester, harness);
      await _openDay(tester);
      await tester.enterText(
        _inField(_l.dayEditorName, find.byType(TextField)),
        'Renamed day',
      );
      await tester.pump();

      await _back(tester);
      expect(_discardTitle, findsOneWidget);
      await harness.unmount(tester);
    });

    testWidgets('Keep editing keeps the edit; Discard returns to the view and '
        'drops it', (tester) async {
      await harness.open(tester);
      setPhone(tester, width: 412);
      await _openPlan(tester, harness);
      await _openDay(tester);
      await _expandBenchPress(tester);
      await _tapVisible(tester, _workingSetsInc);
      expect(_workingSetsShows('4'), findsOneWidget);

      await _back(tester);
      await tester.tap(find.text(_l.commonKeepEditing));
      await settleReal(tester, ticks: 10);
      expect(_discardTitle, findsNothing);
      expect(_workingSetsShows('4'), findsOneWidget);

      await _back(tester);
      await tester.tap(find.text(_l.commonDiscard));
      await settleReal(tester, ticks: 10);
      expect(_discardTitle, findsNothing);
      expect(find.byType(DayEditor), findsNothing);
      expect(_dayViewIds(tester), [
        'd1',
      ], reason: 'Discard returns to the view');

      await _editFromView(tester);
      await _expandBenchPress(tester);
      expect(_workingSetsShows('3'), findsOneWidget);
      await harness.unmount(tester);
    });

    testWidgets('Save returns to the view without asking', (tester) async {
      await harness.open(tester);
      setPhone(tester, width: 412);
      await _openPlan(tester, harness);
      await _openDay(tester);
      await _expandBenchPress(tester);
      await _tapVisible(tester, _workingSetsInc);

      final save = find.text(_l.dayEditorSaveChanges);
      await scrollIntoView(tester, find.byType(DayEditor), save);
      await tester.tap(save);
      await settleReal(tester, ticks: 15);
      expect(_discardTitle, findsNothing);
      expect(find.byType(DayEditor), findsNothing);
      expect(_dayViewIds(tester), ['d1']);

      // A fresh editor from the view loads the saved value.
      await _editFromView(tester);
      await _expandBenchPress(tester);
      expect(_workingSetsShows('4'), findsOneWidget);
      await harness.unmount(tester);
    });

    testWidgets('a Delete from the view\'s editor lands on the view, '
        'which closes on its own', (tester) async {
      await harness.open(tester);
      setPhone(tester, width: 412);
      await _openPlan(tester, harness);
      await _viewDay(tester, 'Pull');
      await _editFromView(tester, 'd2');
      final delete = find.text(_l.dayEditorDeleteButton);
      await scrollIntoView(tester, find.byType(DayEditor), delete);
      await tester.tap(delete);
      await settleUntilFound(
        tester,
        find.text(_l.dayEditorDeleteTitle),
        where: 'day delete confirm',
      );
      await tester.tap(find.text(_l.commonDelete));
      await settleReal(tester, ticks: 15);
      expect(find.byType(DayEditor), findsNothing);
      expect(_discardTitle, findsNothing);
      // The view sees its day gone and closes the route by itself.
      await settleReal(tester, ticks: 10);
      expect(find.byType(DayView), findsNothing);
      expect(_dayCard('Pull'), findsNothing);
      expect(_dayCard(longDay), findsOneWidget);
      await harness.unmount(tester);
    });

    testWidgets('an edit survives a trip to another tab, with no prompt', (
      tester,
    ) async {
      await harness.open(tester);
      setPhone(tester, width: 412);
      await _openPlan(tester, harness);
      await _openDay(tester);
      await _expandBenchPress(tester);
      await _tapVisible(tester, _workingSetsInc);

      for (final destination in [AlkionGlyph.history, AlkionGlyph.profile]) {
        await openTab(tester, destination);
        expect(
          find.text(_l.planDiscardTitle, skipOffstage: false),
          findsNothing,
        );
        expect(find.byType(DayEditor, skipOffstage: false), findsOneWidget);
      }

      await openTab(tester, AlkionGlyph.plan);
      expect(_discardTitle, findsNothing);
      expect(_workingSetsShows('4'), findsOneWidget);
      await harness.unmount(tester);
    });

    testWidgets('a tap that falls through to the outgoing list keeps the '
        'opened view', (tester) async {
      await harness.open(tester);
      setPhone(tester, width: 412);
      await _openPlan(tester, harness);
      await settleUntilFound(tester, _dayCard('Pull'), where: 'Plan split');
      await tester.tap(_dayCard(longDay));
      await tester.pump(const Duration(milliseconds: 50));
      // The new view is fading in; the list is fading out.
      await tester.tap(_dayCard('Pull'), warnIfMissed: false);
      await tester.pump();

      await settleReal(tester, ticks: 10);
      expect(_dayViewIds(tester), ['d1']);
      expect(find.byType(DayEditor), findsNothing);
      await harness.unmount(tester);
    });

    testWidgets('a late Edit from a view that was left opens nothing', (
      tester,
    ) async {
      await harness.open(tester);
      setPhone(tester, width: 412);
      await _openPlan(tester, harness);
      await _viewDay(tester);
      final stale = tester.widget<DayView>(_dayView('d1'));
      await _back(tester);
      stale.onEdit();
      await settleReal(tester, ticks: 10);
      expect(find.byType(DayEditor), findsNothing);
      expect(find.byType(DayView), findsNothing);
      expect(_dayCard(longDay), findsOneWidget);
      await harness.unmount(tester);
    });

    testWidgets('a save that lands after its editor closed leaves the next '
        'editor open', (tester) async {
      await harness.open(tester);
      setPhone(tester, width: 412);
      final delayed = _DelayedPlanSaveDatabase(harness.database);
      await _openPlan(tester, harness, database: delayed);
      await _viewDay(tester, 'Pull');
      await _editFromView(tester, 'd2');
      final save = find.text(_l.dayEditorSaveChanges);
      await scrollIntoView(tester, find.byType(DayEditor), save);
      final pullSave = find.descendant(
        of: find.byWidgetPredicate((w) => w is DayEditor && w.id == 'd2'),
        matching: find.ancestor(of: save, matching: find.byType(PrimaryBtn)),
      );
      bool pullSaveEnabled() => tester.widget<PrimaryBtn>(pullSave).enabled;

      try {
        await tester.tap(save);
        await tester.pump();
        await _shortTicks(tester, until: () => delayed.started.isCompleted);
        expect(
          delayed.started.isCompleted,
          isTrue,
          reason: 'the real save reached the forwarding gate',
        );
        expect(pullSaveEnabled(), isFalse, reason: 'the save is waiting');

        // Saving, it steps back to the view without asking, then fades out
        // for 220ms; a second back leaves the view for the list.
        await tester.binding.handlePopRoute();
        await tester.pump();
        expect(_discardTitle, findsNothing);
        expect(_dayView('d2'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pump();
        final card = _dayCard(longDay).hitTestable();
        await _shortTicks(tester, until: () => card.evaluate().isNotEmpty);
        await tester.tap(card);
        await tester.pump();
        await _shortTicks(
          tester,
          until: () => _dayView('d1').evaluate().isNotEmpty,
        );
        tester.widget<DayView>(_dayView('d1')).onEdit();
        await tester.pump();
        expect(
          pullSave,
          findsOneWidget,
          reason: 'the saving editor is still fading out',
        );

        delayed.released.complete();
        // The closed editor re-enables its Save right after calling back, and
        // only while it is still mounted.
        await _shortTicks(tester, until: pullSaveEnabled);
        expect(
          pullSaveEnabled(),
          isTrue,
          reason: 'the save finished while its editor was fading out',
        );
        await settleReal(tester, ticks: 10);
        expect(_dayEditorIds(tester), ['d1']);
        expect(find.byType(DayView), findsNothing);
        final saved = await tester.runAsync(
          () => harness.database.get(
            'SELECT revision FROM day_templates WHERE id=?',
            ['d2'],
          ),
        );
        expect(
          saved!['revision'],
          2,
          reason: 'the delayed production save really committed',
        );
        final operations = await tester.runAsync(
          () => harness.database.getAll(
            'SELECT action,base_local_revision FROM operations WHERE target_id=?',
            ['d2'],
          ),
        );
        expect(operations!.map((r) => r['action']), ['planEdit']);
        expect(operations.single['base_local_revision'], 1);
      } finally {
        if (!delayed.released.isCompleted) {
          delayed.released.complete();
        }
        await harness.unmount(tester);
      }
    });

    testWidgets(
      'a save waiting for recovery survives editor disposal and leaves the next editor open',
      (tester) async {
        await harness.open(tester);
        setPhone(tester, width: 412);
        final started = Completer<void>();
        final release = Completer<void>();
        final recovery = DomainRecovery(
          () => harness.database.zone.run(() async {
            if (!started.isCompleted) {
              started.complete();
            }
            await release.future;
            await harness.database.store.recover();
          }),
        );
        await _openPlan(tester, harness, recovery: recovery);
        await _viewDay(tester, 'Pull');
        await _editFromView(tester, 'd2');
        final save = find.text(_l.dayEditorSaveChanges);
        await scrollIntoView(tester, find.byType(DayEditor), save);
        try {
          await tester.tap(save);
          await _shortTicks(tester, until: () => started.isCompleted);
          expect(
            started.isCompleted,
            isTrue,
            reason: 'save is waiting before production apply',
          );
          await _back(tester);
          expect(
            _dayEditorIds(tester),
            isEmpty,
            reason: 'the old State is fully disposed',
          );
          expect(_dayViewIds(tester), ['d2']);
          await _back(tester);
          await _openDay(tester);
          expect(_dayEditorIds(tester), ['d1']);
          release.complete();
          await settleReal(tester, ticks: 10);
          final saved = await tester.runAsync(
            () => harness.database.get(
              'SELECT revision FROM day_templates WHERE id=?',
              ['d2'],
            ),
          );
          final operations = await tester.runAsync(
            () => harness.database.getAll(
              'SELECT action,base_local_revision FROM operations WHERE target_id=?',
              ['d2'],
            ),
          );
          if (saved!['revision'] != 2) {
            final inventory = await tester.runAsync(
              harness.database.store.inventory,
            );
            debugPrintSynchronously(
              'ALKION_EARLY_SAVE_FIXTURE ${jsonEncode(inventory)}',
            );
          }
          expect(
            saved['revision'],
            2,
            reason:
                'the frozen save must commit after its original State is disposed',
          );
          expect(operations!.map((r) => r['action']), ['planEdit']);
          expect(operations.single['base_local_revision'], 1);
          expect(
            _dayEditorIds(tester),
            ['d1'],
            reason: 'the old save must not close the new editor',
          );
        } finally {
          if (!release.isCompleted) {
            release.complete();
          }
          await harness.unmount(tester);
        }
      },
    );

    testWidgets('two back presses queued together ask once', (tester) async {
      await harness.open(tester);
      setPhone(tester, width: 412);
      await _openPlan(tester, harness);
      await _openDay(tester);
      await _expandBenchPress(tester);
      await _tapVisible(tester, _workingSetsInc);

      final first = tester.binding.handlePopRoute();
      final second = tester.binding.handlePopRoute();
      await first;
      await second;
      await settleReal(tester, ticks: 10);
      expect(_discardTitle, findsOneWidget);
      expect(find.byType(DayEditor), findsOneWidget);
      await harness.unmount(tester);
    });

    testWidgets('a close requested while one is asking is refused', (
      tester,
    ) async {
      await harness.open(tester);
      setPhone(tester, width: 412);
      await _openPlan(tester, harness);
      await _openDay(tester);
      await _expandBenchPress(tester);
      await _tapVisible(tester, _workingSetsInc);

      final plan = tester.state<PlanScreenState>(find.byType(PlanScreen));
      final first = plan.requestClose();
      final second = plan.requestClose();
      await settleReal(tester, ticks: 10);
      expect(_discardTitle, findsOneWidget);
      expect(await second, isFalse);

      await tester.tap(find.text(_l.commonDiscard));
      await settleReal(tester, ticks: 10);
      expect(await first, isTrue);
      expect(find.byType(DayEditor), findsNothing);
      expect(
        find.byType(DayView),
        findsNothing,
        reason: 'requestClose closes everything, not one step',
      );
      expect(_dayCard(longDay), findsOneWidget);
      await harness.unmount(tester);
    });

    testWidgets('a predictive back gesture asks before discarding', (
      tester,
    ) async {
      await harness.open(tester);
      setPhone(tester, width: 412);
      await _openPlan(tester, harness);
      await _openDay(tester);
      await _expandBenchPress(tester);
      await _tapVisible(tester, _workingSetsInc);

      await _predictiveBack(tester);
      expect(_discardTitle, findsOneWidget);
      expect(find.byType(DayEditor), findsOneWidget);
      await harness.unmount(tester);
    });
  });

  group('exercise editor', () {
    testWidgets('the header chevron closes it untouched and asks once edited', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await harness.open(tester, catalog: _bundle, seed: _seedWithCustom);
      setPhone(tester, width: 412);
      await _openPlan(tester, harness);
      await _openExercise(tester);
      // The Back muscle chip has the same label; target the editor control.
      final chevron = find.byKey(const Key('plan-editor-back'));
      final backSemantics = tester.getSemantics(chevron).getSemanticsData();
      expect(backSemantics.label, _l.commonBack);
      expect(backSemantics.flagsCollection.isButton, isTrue);
      expect(backSemantics.hasAction(SemanticsAction.tap), isTrue);

      await tester.tap(chevron);
      await settleReal(tester, ticks: 10);
      expect(_discardTitle, findsNothing);
      expect(find.byType(ExerciseEditor), findsNothing);

      await _openExercise(tester);
      await _tapVisible(tester, find.byType(Toggle));
      await tester.tap(chevron);
      await settleReal(tester, ticks: 10);
      expect(_discardTitle, findsOneWidget);
      expect(find.text(_l.planDiscardExerciseMessage), findsOneWidget);
      await tester.tap(find.text(_l.commonKeepEditing));
      await settleReal(tester, ticks: 10);
      expect(_discardTitle, findsNothing);

      // A screen reader's activation goes through the same check.
      final backNode = tester.getSemantics(chevron);
      tester.semantics.tap(
        find.semantics.byPredicate((node) => node.id == backNode.id),
      );
      await settleReal(tester, ticks: 10);
      expect(_discardTitle, findsOneWidget);
      await tester.tap(find.text(_l.commonDiscard));
      await settleReal(tester, ticks: 10);
      expect(find.byType(ExerciseEditor), findsNothing);
      semantics.dispose();
      await harness.unmount(tester);
    });

    testWidgets('switching to lb behind an untouched editor does not ask', (
      tester,
    ) async {
      await harness.open(tester, catalog: _bundle, seed: _seedWithCustom);
      setPhone(tester, width: 412);
      await _openPlan(tester, harness);
      await _openExercise(tester);

      await openTab(tester, AlkionGlyph.home);
      harness.units.setUnit(Unit.lb);
      await settleReal(tester, ticks: 5);
      await openTab(tester, AlkionGlyph.plan);

      await _back(tester);
      expect(_discardTitle, findsNothing);
      expect(find.byType(ExerciseEditor), findsNothing);
      await harness.unmount(tester);
    });
  });

  group('upstream editor disposal', () {
    testWidgets(
      'day delete survives recovery disposal and keeps the next editor',
      (tester) async {
        await harness.open(tester);
        setPhone(tester, width: 412);
        final gate = _EditorRecoveryGate(harness.database);
        final audit = _EditorApplyAudit(harness.database);
        await _openPlan(
          tester,
          harness,
          database: audit,
          recovery: gate.service,
        );
        await _viewDay(tester, 'Pull');
        await _editFromView(tester, 'd2');
        final delete = find.text(_l.dayEditorDeleteButton);
        await scrollIntoView(tester, find.byType(DayEditor), delete);
        try {
          await tester.tap(delete);
          await settleUntilFound(
            tester,
            find.text(_l.dayEditorDeleteTitle),
            where: 'day delete confirm',
          );
          await tester.tap(find.text(_l.commonDelete));
          await _shortTicks(tester, until: () => gate.started.isCompleted);
          expect(gate.started.isCompleted, isTrue);
          expect(
            audit.attempts,
            isEmpty,
            reason: 'no mutation before recovery release',
          );
          await _back(tester);
          expect(
            _dayEditorIds(tester),
            isEmpty,
            reason: 'the deleting State is fully disposed',
          );
          // Back stepped to the day's view; leave it for the list.
          if (find.byType(DayView).evaluate().isNotEmpty) {
            await _back(tester);
          }
          await _openDay(tester);
          gate.release();
          await settleReal(tester, ticks: 10);
          expect(gate.completed, 1);
          await _recordEditorDisposal(
            tester,
            harness,
            audit,
            'day-delete',
            'day_templates',
            'd2',
            gate,
          );
          final row = await tester.runAsync(
            () => harness.database.get(
              'SELECT * FROM day_templates WHERE id=?',
              ['d2'],
            ),
          );
          expect([row!['revision'], row['deleted']], [2, 1]);
          final slot = await tester.runAsync(
            () => harness.database.get(
              'SELECT * FROM day_template_items WHERE id=?',
              ['d2-i0'],
            ),
          );
          expect([slot!['revision'], slot['deleted']], [2, 1]);
          await _expectEditorOperation(
            tester,
            harness,
            audit,
            'd2',
            'planDelete',
          );
          expect(_dayEditorIds(tester), ['d1']);
        } finally {
          gate.release();
          await harness.unmount(tester);
        }
      },
    );

    testWidgets(
      'exercise save survives recovery disposal and keeps the next editor',
      (tester) async {
        await harness.open(tester, catalog: _bundle, seed: _seedWithCustom);
        setPhone(tester, width: 412);
        final gate = _EditorRecoveryGate(harness.database);
        final audit = _EditorApplyAudit(harness.database);
        await _openPlan(
          tester,
          harness,
          database: audit,
          recovery: gate.service,
        );
        await _openNamedExercise(tester, 'Brand New Movement');
        await tester.enterText(
          _inField(_l.exerciseEditorName, find.byType(TextField)),
          'Edited before disposal',
        );
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await settleReal(tester, ticks: 3);
        final save = find.text(_l.exerciseEditorSave);
        await scrollIntoView(tester, find.byType(ExerciseEditor), save);
        try {
          await _tapVisible(tester, save);
          await _shortTicks(tester, until: () => gate.started.isCompleted);
          expect(gate.started.isCompleted, isTrue);
          expect(
            audit.attempts,
            isEmpty,
            reason: 'no mutation before recovery release',
          );
          await _back(tester);
          expect(
            _exerciseEditorIds(tester),
            isEmpty,
            reason: 'the saving State is fully disposed',
          );
          await _openExercise(tester);
          gate.release();
          await settleReal(tester, ticks: 10);
          expect(gate.completed, 1);
          await _recordEditorDisposal(
            tester,
            harness,
            audit,
            'exercise-save',
            'exercises',
            _newId,
            gate,
          );
          final row = await tester.runAsync(
            () => harness.database.get('SELECT * FROM exercises WHERE id=?', [
              _newId,
            ]),
          );
          expect(
            [row!['revision'], row['deleted'], row['name']],
            [2, 0, 'Edited before disposal'],
          );
          await _expectEditorOperation(
            tester,
            harness,
            audit,
            _newId,
            'definitionEdit',
          );
          expect(_exerciseEditorIds(tester), [_benchId]);
        } finally {
          gate.release();
          await harness.unmount(tester);
        }
      },
    );

    testWidgets(
      'exercise confirmed delete survives recovery disposal and keeps the next editor',
      (tester) async {
        await harness.open(tester, catalog: _bundle, seed: _seedWithCustom);
        setPhone(tester, width: 412);
        final gate = _EditorRecoveryGate(harness.database);
        final audit = _EditorApplyAudit(harness.database);
        await _openPlan(
          tester,
          harness,
          database: audit,
          recovery: gate.service,
        );
        await _openNamedExercise(tester, 'Brand New Movement');
        final delete = find.text(_l.exerciseEditorDeleteButton);
        await scrollIntoView(tester, find.byType(ExerciseEditor), delete);
        try {
          await tester.tap(delete);
          await settleUntilFound(
            tester,
            find.text(_l.exerciseEditorDeleteTitle),
            where: 'exercise delete confirm',
          );
          await tester.tap(find.text(_l.commonDelete));
          await _shortTicks(tester, until: () => gate.started.isCompleted);
          expect(gate.started.isCompleted, isTrue);
          expect(
            audit.attempts,
            isEmpty,
            reason: 'no mutation before recovery release',
          );
          await _back(tester);
          expect(
            _exerciseEditorIds(tester),
            isEmpty,
            reason: 'the deleting State is fully disposed',
          );
          await _openExercise(tester);
          gate.release();
          await settleReal(tester, ticks: 10);
          expect(gate.completed, 1);
          await _recordEditorDisposal(
            tester,
            harness,
            audit,
            'exercise-confirmed-delete',
            'exercises',
            _newId,
            gate,
          );
          final row = await tester.runAsync(
            () => harness.database.get('SELECT * FROM exercises WHERE id=?', [
              _newId,
            ]),
          );
          expect([row!['revision'], row['deleted']], [2, 1]);
          final slot = await tester.runAsync(
            () => harness.database.get(
              'SELECT * FROM day_template_items WHERE id=?',
              ['d1-custom'],
            ),
          );
          expect([slot!['revision'], slot['deleted']], [2, 1]);
          await _expectEditorOperation(
            tester,
            harness,
            audit,
            _newId,
            'definitionDelete',
          );
          expect(_exerciseEditorIds(tester), [_benchId]);
        } finally {
          gate.release();
          await harness.unmount(tester);
        }
      },
    );

    testWidgets(
      'exercise pending delete retry survives recovery disposal with the same request',
      (tester) async {
        await harness.open(tester, catalog: _bundle, seed: _seedWithCustom);
        setPhone(tester, width: 412);
        final gate = _EditorRecoveryGate(harness.database, enabled: false);
        final audit = _EditorApplyAudit(
          harness.database,
          failFirstDelete: true,
        );
        await _openPlan(
          tester,
          harness,
          database: audit,
          recovery: gate.service,
        );
        await _openNamedExercise(tester, 'Brand New Movement');
        final delete = find.text(_l.exerciseEditorDeleteButton);
        await scrollIntoView(tester, find.byType(ExerciseEditor), delete);
        try {
          await tester.tap(delete);
          await settleUntilFound(
            tester,
            find.text(_l.exerciseEditorDeleteTitle),
            where: 'exercise delete confirm',
          );
          await tester.tap(find.text(_l.commonDelete));
          await settleUntilFound(
            tester,
            find.text(_l.commonOk),
            where: 'first delete refused before real apply',
          );
          expect(audit.attempts, hasLength(1));
          final original = audit.attempts.single;
          expect(original.action.action, LocalActionKind.definitionDelete);
          final before = await tester.runAsync(
            () => harness.database.get('SELECT * FROM exercises WHERE id=?', [
              _newId,
            ]),
          );
          expect([before!['revision'], before['deleted']], [1, 0]);
          expect(
            await tester.runAsync(
              () => harness.database.getAll(
                "SELECT * FROM operations WHERE target_id=? AND action='definitionDelete'",
                [_newId],
              ),
            ),
            isEmpty,
          );
          await tester.tap(find.text(_l.commonOk));
          await settleReal(tester, ticks: 3);
          gate.enabled = true;
          await tester.tap(delete);
          await _shortTicks(tester, until: () => gate.started.isCompleted);
          expect(gate.started.isCompleted, isTrue);
          expect(
            audit.attempts,
            hasLength(1),
            reason: 'retry has not reached real apply',
          );
          expect(
            find.text(_l.exerciseEditorDeleteTitle),
            findsNothing,
            reason: 'pending request retries without new confirmation',
          );
          await _back(tester);
          expect(
            _exerciseEditorIds(tester),
            isEmpty,
            reason: 'the retrying State is fully disposed',
          );
          await _openExercise(tester);
          gate.release();
          await settleReal(tester, ticks: 10);
          expect(gate.completed, 2);
          await _recordEditorDisposal(
            tester,
            harness,
            audit,
            'exercise-retry-delete',
            'exercises',
            _newId,
            gate,
          );
          final row = await tester.runAsync(
            () => harness.database.get('SELECT * FROM exercises WHERE id=?', [
              _newId,
            ]),
          );
          expect([row!['revision'], row['deleted']], [2, 1]);
          await _expectEditorOperation(
            tester,
            harness,
            audit,
            _newId,
            'definitionDelete',
            attempts: 2,
          );
          expect(
            audit.attempts.last.action.operationId,
            original.action.operationId,
          );
          expect(audit.attempts.last.action.bytes, original.action.bytes);
          expect(audit.attempts.last.token, same(original.token));
          expect(_exerciseEditorIds(tester), [_benchId]);
        } finally {
          gate.release();
          await harness.unmount(tester);
        }
      },
    );
  });

  testWidgets('back on Today with unsaved Plan edits asks before exiting', (
    tester,
  ) async {
    final pops = <MethodCall>[];
    // The channel also carries haptics and SystemChrome calls.
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'SystemNavigator.pop') {
          pops.add(call);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await harness.open(tester);
    setPhone(tester, width: 412);
    await _openPlan(tester, harness);
    await _openDay(tester);
    await _expandBenchPress(tester);
    await _tapVisible(tester, _workingSetsInc);
    await openTab(tester, AlkionGlyph.home);

    await _back(tester);
    expect(_discardTitle, findsOneWidget);
    // The shell switched to Plan, so the editor is on screen again.
    expect(find.byType(DayEditor), findsOneWidget);
    expect(pops, isEmpty);

    await tester.tap(find.text(_l.commonKeepEditing));
    await settleReal(tester, ticks: 10);
    expect(_workingSetsShows('4'), findsOneWidget);
    expect(pops, isEmpty);

    await openTab(tester, AlkionGlyph.home);
    await _back(tester);
    await tester.tap(find.text(_l.commonDiscard));
    await settleReal(tester, ticks: 10);
    expect(pops, hasLength(1));
    await harness.unmount(tester);
  });
}
