import 'dart:convert';

import 'package:alkion/data/exercise_repository.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/data/records_in_use.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/data/session_writer.dart' show UnsavedEditors;
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/domain/evidence.dart';
import 'package:alkion/domain/local_action.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/sync/engine/sync_engine.dart';
import 'package:alkion/sync/engine/sync_storage.dart';
import 'package:alkion/ui/add_weight_sheet.dart';
import 'package:alkion/ui/catalog_history_editor.dart';
import 'package:alkion/ui/day_editor.dart';
import 'package:alkion/ui/editor_guard.dart';
import 'package:alkion/ui/exercise_editor.dart';
import 'package:alkion/ui/record_hold.dart';
import 'package:alkion/ui/sync/sync_activity.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../alkion/domains/local_screen_harness.dart';
import '../support/app_fonts.dart';
import '../support/l10n_harness.dart';
import 'sync_ui_support.dart' show FakeSource;

// Sync engine plan C6, E-A12: every editor of a synced record holds it in
// RecordsInUse while open and releases it on every way out.

final l = lookupAppLocalizations(const Locale('en'));

class _Probe extends StatefulWidget {
  const _Probe({this.fail = false});
  final bool fail;
  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> with HoldsRecord {
  @override
  void initState() {
    super.initState();
    holdRecord(RecordKind.workout, 'w1');
  }

  @override
  Widget build(BuildContext context) {
    if (widget.fail) throw StateError('editor failed to build');
    return const Text('editor');
  }
}

/// Every save fails while [failure] is set.
class _Sessions implements SessionRepository {
  Object? failure = StateError('synthetic save failure');

  PreparedDomainAction _prepare(int base, Map<String, Object?> input) =>
      PreparedDomainAction(
        LocalAction(
          operationId: domainUuid.v4(),
          target: const LocalRef('test-profile', RecordKind.workout, 'w'),
          action: LocalActionKind.catalogWorkoutEdit,
          baseLocalRevision: base,
          createdAt: OperationInstant.now(),
          input: jsonDecode(jsonEncode(input)) as Map<String, Object?>,
        ),
        const StoreToken('test-profile', 1),
      );

  @override
  PreparedDomainAction prepareHistoryEdit(
    String sessionId,
    int base,
    Map<String, Object?> input, {
    String? operationId,
  }) => _prepare(base, input);

  @override
  Future<LocalActionResult> commitPrepared(PreparedDomainAction intent) async {
    throw failure!;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

LoggedSet _set(String id) => LoggedSet(
  id: id,
  localRevision: 1,
  workoutRevision: 4,
  exerciseId: 'synthetic',
  setNumber: 1,
  weightKg: 0,
  reps: 0,
  isWarmup: false,
  isTopSet: false,
  isPr: false,
  blockId: 'block',
  catalog: CatalogSetEvidence(
    selection: CatalogSelectionEvidence(
      exerciseId: 'synthetic',
      contextId: 'dumbbell',
      contextRevision: 1,
      profile: CatalogMeasurementProfileEvidence.forKey(
        'reps_duration_optional_load',
      ),
      displayLabel: 'Synthetic dumbbell sit-up',
    ),
    metrics: {
      'repetitions': CatalogMetricEvidence.fromInput(
        '8',
        metric: 'repetitions',
        unit: 'count',
      ),
    },
  ),
);

/// Sync notes on the record [id]: a clash and a change that
/// waits.
Future<SyncActivity> _noted(SyncLocalKind kind, String id) async {
  final source = FakeSource()
    ..snapshot = SyncActivitySnapshot(
      status: const SyncStatus(waiting: 0, marks: []),
      records: [
        SyncRecordNotes(
          collection: SyncCollection.splits,
          wireId: 'w',
          local: SyncLocalRecord(kind, id),
          notes: const [
            SyncNote(SyncNoteKind.waitingLong),
            SyncNote(SyncNoteKind.changedElsewhere),
          ],
        ),
      ],
    );
  final activity = SyncActivity(
    ValueNotifier<SyncActivitySource?>(source),
    disconnect: () async {},
  );
  await activity.refresh();
  return activity;
}

/// An editor holds the record, so its mark leaves the clash and its answers
/// out, and keeps every other note.
Future<void> _expectNoClash(WidgetTester tester) async {
  expect(find.text(l.syncMarkWaiting), findsOneWidget);
  final sheets = find.byType(BottomSheet).evaluate().length;
  await tester.tap(find.text(l.syncMarkWaiting));
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
  expect(find.byType(BottomSheet).evaluate().length, sheets + 1);
  expect(find.text(l.syncNoteWaitingLong), findsOneWidget);
  expect(find.text(l.syncMarkChangedElsewhere), findsNothing);
  expect(find.text(l.syncUseMine), findsNothing);
  expect(find.text(l.syncKeepCurrent), findsNothing);
  Navigator.of(tester.element(find.text(l.syncNoteWaitingLong))).pop();
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  setUpAll(preloadAppFonts);
  late RecordsInUse inUse;
  setUp(() {
    inUse = RecordsInUse();
    UnsavedEditors.instance.resetForTesting();
  });
  tearDown(UnsavedEditors.instance.resetForTesting);

  Widget opener(Widget Function() editor, {bool sheet = false}) =>
      Provider<RecordsInUse?>.value(
        value: inUse,
        child: ChangeNotifierProvider<UnitService>.value(
          value: UnitService(),
          child: wrapL10n(
            Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => sheet
                    ? showModalBottomSheet<void>(
                        context: context,
                        isScrollControlled: true,
                        isDismissible: false,
                        enableDrag: false,
                        builder: (_) => editor(),
                      )
                    : Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => Scaffold(body: editor()),
                        ),
                      ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );

  testWidgets('E-A12 an editor holds its record while open, also while the '
      'app is in the background, and releases it on back', (tester) async {
    await tester.pumpWidget(opener(() => const _Probe()));
    expect(inUse.inUse(RecordKind.workout, 'w1'), isFalse);
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(inUse.inUse(RecordKind.workout, 'w1'), isTrue);

    // Nothing syncs in the background; the editor is still open on return.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(inUse.inUse(RecordKind.workout, 'w1'), isTrue);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(inUse.inUse(RecordKind.workout, 'w1'), isTrue);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('editor'), findsNothing);
    expect(inUse.inUse(RecordKind.workout, 'w1'), isFalse);
  });

  testWidgets('E-A12 an editor that failed releases its hold once it is '
      'gone', (tester) async {
    await tester.pumpWidget(opener(() => const _Probe(fail: true)));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isStateError);
    expect(inUse.inUse(RecordKind.workout, 'w1'), isTrue);
    await tester.pumpWidget(const SizedBox());
    expect(inUse.inUse(RecordKind.workout, 'w1'), isFalse);
  });

  testWidgets('E-A12 the weigh-in sheet holds its entry and releases it on '
      'back', (tester) async {
    final activity = await _noted(SyncLocalKind.bodyweight, 'bw1');
    addTearDown(activity.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<RecordsInUse?>.value(value: inUse),
          ChangeNotifierProvider<SyncActivity?>.value(value: activity),
        ],
        child: ChangeNotifierProvider<UnitService>.value(
          value: UnitService(),
          child: wrapL10n(
            Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showAddWeightSheet(
                  context,
                  selected: const BodyweightEntry(
                    date: '2026-12-01',
                    weightKg: 72,
                    id: 'bw1',
                    localRevision: 1,
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text(l.bodyweightEditTitle), findsOneWidget);
    expect(inUse.inUse(RecordKind.bodyweight, 'bw1'), isTrue);
    await _expectNoClash(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text(l.bodyweightEditTitle), findsNothing);
    expect(inUse.inUse(RecordKind.bodyweight, 'bw1'), isFalse);
  });

  testWidgets('E-A12 the workout editor keeps its hold through a failed '
      'save and releases it when closed', (tester) async {
    final sessions = _Sessions();
    await tester.pumpWidget(
      opener(
        () => CatalogHistoryEditor(
          sessionId: 'w',
          block: ExerciseBlockData(
            exerciseId: 'synthetic',
            sets: [_set('a')],
            topWeight: 0,
            topReps: 0,
            isPr: false,
          ),
          repository: sessions,
        ),
        sheet: true,
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(inUse.inUse(RecordKind.workout, 'w'), isTrue);
    await tester.tap(find.byTooltip(l.commonRemove));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l.commonSave));
    await tester.pumpAndSettle();
    expect(find.text(l.editorSaveFailed), findsOneWidget);
    await tester.tap(find.text(l.commonOk));
    await tester.pumpAndSettle();
    expect(find.byType(CatalogHistoryEditor), findsOneWidget);
    expect(inUse.inUse(RecordKind.workout, 'w'), isTrue);

    await tester.tap(find.byType(IconButton).first);
    await tester.pumpAndSettle();
    if (find.text(l.commonDiscard).evaluate().isNotEmpty) {
      await tester.tap(find.text(l.commonDiscard));
      await tester.pumpAndSettle();
    }
    expect(find.byType(CatalogHistoryEditor), findsNothing);
    expect(inUse.inUse(RecordKind.workout, 'w'), isFalse);
  });

  group('Plan editors over a real store', () {
    final harness = ScreenHarness();
    tearDown(harness.close);

    for (final (name, kind, id) in [
      ('day', RecordKind.trainingDay, 'd1'),
      ('exercise', RecordKind.exercise, 'ex1'),
    ]) {
      testWidgets('E-A12 the $name editor holds its record while open and '
          'releases it when it closes', (tester) async {
        await harness.open(tester);
        setPhone(tester, width: 412);
        final guard = EditorGuard();
        final activity = await _noted(
          SyncLocalKind.values.byName(kind.name),
          id,
        );
        addTearDown(activity.dispose);
        await tester.pumpWidget(
          harness.wrap(
            Scaffold(
              body: kind == RecordKind.trainingDay
                  ? DayEditor(id: id, onBack: () {}, guard: guard)
                  : ExerciseEditor(id: id, onBack: () {}, guard: guard),
            ),
            extra: [
              Provider<RecordsInUse?>.value(value: inUse),
              ChangeNotifierProvider<SyncActivity?>.value(value: activity),
            ],
          ),
        );
        expect(inUse.inUse(kind, id), isTrue, reason: 'held from the open');
        await settleUntilFound(
          tester,
          find.byType(ListView),
          where: '$name editor',
        );
        expect(inUse.inUse(kind, id), isTrue);
        await _expectNoClash(tester);
        await harness.unmount(tester);
        expect(inUse.inUse(kind, id), isFalse);
      });
    }
  });
}
