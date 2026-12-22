import 'dart:async';

import 'package:alkion/domain/local_action.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/sync/engine/sync_engine.dart';
import 'package:alkion/sync/engine/sync_storage.dart';
import 'package:alkion/sync/scheduler.dart';
import 'package:alkion/ui/sync/sync_activity.dart';
import 'package:alkion/ui/sync/sync_activity_rows.dart';
import 'package:alkion/ui/sync/sync_profile_section.dart';
import 'package:alkion/ui/animus_connection_panel.dart';
import 'package:alkion/ui/sync/sync_record_mark.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../support/app_fonts.dart';
import 'sync_ui_support.dart';

// Sync engine plan C6: what the user sees of sync, over a fake engine and
// scheduler. Test names carry the plan's acceptance IDs.

final l = lookupAppLocalizations(const Locale('en'));

/// The engine and scheduler as the screens use them, driven by the test.
final class FakeSource implements SyncActivitySource {
  FakeSource({
    this.state = const SyncSchedulerState(phase: SyncSchedulerPhase.idle),
  });

  @override
  SyncSchedulerState state;
  final _states = StreamController<SyncSchedulerState>.broadcast();
  final _applied = StreamController<List<SyncAppliedRecord>>.broadcast();
  SyncActivitySnapshot snapshot = const SyncActivitySnapshot(
    status: SyncStatus(waiting: 0, marks: []),
    records: [],
  );
  SyncRecordActionOutcome outcome = SyncRecordActionOutcome.done;
  final calls = <String>[];
  int reads = 0;

  void emit(SyncSchedulerState next) {
    state = next;
    _states.add(next);
  }

  void apply(List<SyncAppliedRecord> records) => _applied.add(records);

  @override
  Stream<SyncSchedulerState> get states => _states.stream;
  @override
  Stream<List<SyncAppliedRecord>> get applied => _applied.stream;

  @override
  Future<SyncActivitySnapshot> read() async {
    reads++;
    return snapshot;
  }

  @override
  Future<SyncSchedulerState> syncNow() async {
    calls.add('syncNow');
    return state;
  }

  @override
  Future<void> answerMerge(SyncMergeAnswer answer) async =>
      calls.add('answerMerge ${answer.name}');

  @override
  Future<void> sendEverythingAgain() async => calls.add('sendEverythingAgain');

  @override
  Future<SyncRecordActionOutcome> useServerVersion(
    SyncCollection collection,
    String wireId,
  ) async {
    calls.add('useServerVersion ${collection.name}/$wireId');
    return outcome;
  }

  @override
  Future<SyncRecordActionOutcome> restoreMyVersion(
    SyncCollection collection,
    String wireId,
  ) async {
    calls.add('restoreMyVersion ${collection.name}/$wireId');
    return outcome;
  }
}

SyncRecordNotes notesOf(
  SyncLocalKind kind,
  String id,
  List<SyncNote> notes, {
  SyncCollection collection = SyncCollection.workouts,
}) => SyncRecordNotes(
  collection: collection,
  wireId: 'wire-$id',
  local: SyncLocalRecord(kind, id),
  notes: notes,
);

void main() {
  setUpAll(preloadAppFonts);

  late FakeSource source;
  late ValueNotifier<SyncActivitySource?> sources;
  late SyncActivity activity;
  late List<String> disconnects;

  setUp(() {
    source = FakeSource();
    sources = ValueNotifier<SyncActivitySource?>(source);
    disconnects = [];
    activity = SyncActivity(
      sources,
      disconnect: () async => disconnects.add('disconnect'),
    );
  });
  tearDown(() {
    activity.dispose();
    sources.dispose();
  });

  Widget host(Widget child) => syncApp(
    ChangeNotifierProvider<SyncActivity?>.value(
      value: activity,
      child: Scaffold(body: SingleChildScrollView(child: child)),
    ),
  );

  Widget rows({List<String>? log}) => SyncActivityRows(
    onSignInAgain: () => log?.add('signInAgain'),
    onChangeServer: () => log?.add('changeServer'),
    onDisconnect: () => log?.add('disconnect'),
  );

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  /// No text on screen says or implies that everything is synced.
  void expectNoCompletenessClaim() {
    final claim = RegExp(
      r'(everything|all).*(synced|up to date|backed up)|up to date|in sync',
      caseSensitive: false,
    );
    for (final widget in find.byType(Text).evaluate()) {
      final text = (widget.widget as Text).data ?? '';
      expect(claim.hasMatch(text), isFalse, reason: text);
    }
  }

  group('Profile rows', () {
    testWidgets('E-A31 last success, the changes waiting (frozen and edited '
        'but not read yet) and Sync now; never "everything is synced"', (
      tester,
    ) async {
      final last = DateTime(2026, 12, 20, 9, 30);
      source.snapshot = SyncActivitySnapshot(
        status: SyncStatus(
          lastSuccessAt: last,
          waiting: 2,
          unread: 1,
          marks: const [],
        ),
        records: const [],
      );
      await tester.pumpWidget(host(rows()));
      await settle(tester);
      expect(find.text(l.syncLastSynced), findsOneWidget);
      expect(find.textContaining('2026'), findsOneWidget);
      expect(find.text(l.syncWaitingCount(3)), findsOneWidget);
      expect(find.byKey(const Key('sync-state')), findsNothing);
      expectNoCompletenessClaim();

      // Nothing waiting still names a count, not a promise.
      source.snapshot = const SyncActivitySnapshot(
        status: SyncStatus(waiting: 0, marks: []),
        records: [],
      );
      await activity.refresh();
      await settle(tester);
      expect(find.text(l.syncLastSyncedNever), findsOneWidget);
      expect(find.text(l.syncWaitingCount(0)), findsOneWidget);
      expectNoCompletenessClaim();

      await tapKey(tester, 'sync-now');
      await settle(tester);
      expect(source.calls, ['syncNow']);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('E-A31 syncing: the state says so and Sync now waits', (
      tester,
    ) async {
      await tester.pumpWidget(host(rows()));
      await settle(tester);
      source.emit(const SyncSchedulerState(phase: SyncSchedulerPhase.running));
      await settle(tester);
      expect(find.text(l.syncStateSyncing), findsOneWidget);
      final button = tester.widget<TextButton>(
        find.descendant(
          of: find.byKey(const Key('sync-now')),
          matching: find.byType(TextButton),
        ),
      );
      expect(button.onPressed, isNull);

      // A cycle that ended reads the status again.
      final reads = source.reads;
      source.emit(const SyncSchedulerState(phase: SyncSchedulerPhase.idle));
      await settle(tester);
      expect(source.reads, greaterThan(reads));
      expect(find.text(l.syncStateSyncing), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('E-A5 waiting to retry names the next try; the server\'s '
        'text shows under it', (tester) async {
      await tester.pumpWidget(host(rows()));
      await settle(tester);
      source.emit(
        SyncSchedulerState(
          phase: SyncSchedulerPhase.waitingToRetry,
          nextAt: DateTime(2026, 12, 21, 14, 5),
          message: 'Maintenance until two.',
        ),
      );
      await settle(tester);
      expect(find.textContaining('Trying again at'), findsOneWidget);
      expect(
        find.text(l.syncNoteServerSays('Maintenance until two.')),
        findsOneWidget,
      );
      source.emit(
        const SyncSchedulerState(phase: SyncSchedulerPhase.waitingToRetry),
      );
      await settle(tester);
      expect(find.text(l.syncStateRetryLater), findsOneWidget);
      expectNoCompletenessClaim();
      await tester.pumpWidget(const SizedBox());
    });

    for (final (reason, sentence, action) in [
      (SyncPauseReason.signInAgain, l.syncPausedSignIn, 'signInAgain'),
      (SyncPauseReason.otherAccount, l.syncPausedOtherAccount, 'signInAgain'),
      (
        SyncPauseReason.serverChanged,
        l.syncPausedServerChanged,
        'changeServer',
      ),
      (SyncPauseReason.notAllowed, l.syncPausedNotAllowed, null),
      (
        SyncPauseReason.accountUnavailable,
        l.syncPausedAccountUnavailable,
        null,
      ),
      (
        SyncPauseReason.mergeQuestion,
        l.syncPausedMergeQuestion,
        'answerMerge merge',
      ),
      (
        SyncPauseReason.mergeDeclined,
        l.syncPausedMergeDeclined,
        'answerMerge merge',
      ),
    ]) {
      testWidgets('E-A5 E-A22 paused (${reason.name}): the reason and the '
          'action that resolves it', (tester) async {
        final log = <String>[];
        await tester.pumpWidget(host(rows(log: log)));
        await settle(tester);
        source.emit(
          SyncSchedulerState(phase: SyncSchedulerPhase.paused, pause: reason),
        );
        await settle(tester);
        expect(find.text(sentence), findsOneWidget);
        if (action == null) {
          expect(find.byKey(const Key('sync-paused-action')), findsNothing);
          // Sync now asks the server again.
          await tapKey(tester, 'sync-now');
          await settle(tester);
          expect(source.calls, ['syncNow']);
        } else {
          await tapKey(tester, 'sync-paused-action');
          await settle(tester);
          expect([...log, ...source.calls], [action]);
        }
        expectNoCompletenessClaim();
        await tester.pumpWidget(const SizedBox());
      });
    }

    testWidgets('E-A25 Send everything again asks first and says what it '
        'does', (tester) async {
      await tester.pumpWidget(host(rows()));
      await settle(tester);
      await tapKey(tester, 'sync-send-everything');
      await settle(tester);
      expect(find.text(l.syncSendEverythingAgainBody), findsOneWidget);
      await tester.tap(find.text(l.commonCancel));
      await settle(tester);
      expect(source.calls, isEmpty);

      await tapKey(tester, 'sync-send-everything');
      await settle(tester);
      await tester.tap(find.text(l.syncSendEverythingAgainConfirm));
      await settle(tester);
      expect(source.calls, ['sendEverythingAgain']);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a known setting with a note shows one Settings row; an '
        'unknown setting key never shows', (tester) async {
      source.snapshot = SyncActivitySnapshot(
        status: const SyncStatus(waiting: 0, marks: []),
        records: [
          notesOf(SyncLocalKind.setting, 'unit', const [
            SyncNote(SyncNoteKind.rejected, reason: 'not_allowed'),
          ], collection: SyncCollection.settings),
        ],
      );
      await tester.pumpWidget(host(rows()));
      await settle(tester);
      expect(find.text(l.syncSettingsNotesTitle), findsOneWidget);
      expect(find.text(l.syncMarkRejected), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('record marks', () {
    Future<void> mark(
      WidgetTester tester,
      List<SyncNote> notes, {
      RecordKind kind = RecordKind.workout,
    }) async {
      source.snapshot = SyncActivitySnapshot(
        status: const SyncStatus(waiting: 0, marks: []),
        records: [notesOf(SyncLocalKind.values.byName(kind.name), 'r1', notes)],
      );
      await activity.refresh();
      await tester.pumpWidget(
        host(
          Column(
            children: [
              SyncRecordMark(kind: kind, id: 'r1'),
              // Another record carries none.
              SyncRecordMark(kind: kind, id: 'r2'),
            ],
          ),
        ),
      );
      await settle(tester);
    }

    /// Use the server's version from the open sheet, confirmed.
    Future<void> useServer(WidgetTester tester) async {
      await tester.tap(find.text(l.syncUseServerVersion));
      await settle(tester);
      await tester.tap(find.text(l.syncUseServerVersion).last);
      await settle(tester);
    }

    Future<void> open(WidgetTester tester, RecordKind kind) async {
      await tester.tap(find.byKey(ValueKey('sync-mark-${kind.name}-r1')));
      await settle(tester);
      expect(find.byKey(const Key('sync-record-sheet')), findsOneWidget);
    }

    testWidgets('E-A7 a rejected change shows the server\'s reason and '
        'offers Use the server\'s version', (tester) async {
      await mark(tester, const [
        SyncNote(
          SyncNoteKind.rejected,
          reason: 'not_allowed',
          serverText: 'Read-only account.',
        ),
      ]);
      expect(find.text(l.syncMarkRejected), findsOneWidget);
      expect(
        find.byKey(const ValueKey('sync-mark-workout-r2')),
        findsNothing,
        reason: 'only a record with a note is marked',
      );
      await open(tester, RecordKind.workout);
      expect(find.text(l.syncNoteRejectedNotAllowed), findsOneWidget);
      expect(
        find.text(l.syncNoteServerSays('Read-only account.')),
        findsOneWidget,
      );
      expect(find.text(l.syncRestoreMyVersion), findsNothing);
      await useServer(tester);
      expect(source.calls, ['useServerVersion workouts/wire-r1']);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('E-A7 E-A18 Use the server\'s version asks first and says '
        'the phone\'s version comes back; declined, nothing changes', (
      tester,
    ) async {
      await mark(tester, const [
        SyncNote(SyncNoteKind.rejected, reason: 'not_allowed'),
      ]);
      await open(tester, RecordKind.workout);
      await tester.tap(find.text(l.syncUseServerVersion));
      await settle(tester);
      expect(find.text(l.syncUseServerVersionTitle), findsOneWidget);
      expect(find.text(l.syncUseServerVersionBody), findsOneWidget);
      await tester.tap(find.text(l.commonCancel));
      await settle(tester);
      expect(find.text(l.syncUseServerVersionTitle), findsNothing);
      expect(source.calls, isEmpty);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('E-A7 an action that cannot run says so', (tester) async {
      source.outcome = SyncRecordActionOutcome.pendingChange;
      await mark(tester, const [
        SyncNote(SyncNoteKind.rejected, reason: 'something_new'),
      ]);
      await open(tester, RecordKind.workout);
      expect(find.text(l.syncNoteRejected), findsOneWidget);
      await useServer(tester);
      expect(find.text(l.syncActionBusy), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('E-A18 Updated from the server offers Restore my version', (
      tester,
    ) async {
      await mark(tester, const [
        SyncNote(SyncNoteKind.updatedFromServer),
      ], kind: RecordKind.muscleTarget);
      expect(find.text(l.syncMarkUpdated), findsOneWidget);
      await open(tester, RecordKind.muscleTarget);
      expect(find.text(l.syncNoteUpdated), findsOneWidget);
      expect(find.text(l.syncUseServerVersion), findsNothing);
      await tester.tap(find.text(l.syncRestoreMyVersion));
      await settle(tester);
      expect(source.calls, ['restoreMyVersion workouts/wire-r1']);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('E-A25 missing on the server offers to send it again, '
        'after the confirmation', (tester) async {
      await mark(tester, const [
        SyncNote(SyncNoteKind.missing),
      ], kind: RecordKind.exercise);
      expect(find.text(l.syncMarkMissing), findsOneWidget);
      await open(tester, RecordKind.exercise);
      expect(find.text(l.syncNoteMissing), findsOneWidget);
      await tester.tap(find.text(l.syncSendEverythingAgain).last);
      await settle(tester);
      expect(find.text(l.syncSendEverythingAgainBody), findsOneWidget);
      await tester.tap(find.text(l.syncSendEverythingAgainConfirm));
      await settle(tester);
      expect(source.calls, ['sendEverythingAgain']);
      await tester.pumpWidget(const SizedBox());
    });

    for (final (reason, sentence) in [
      ('localWork', l.syncNoteKeptEdited),
      ('missingDependency', l.syncNoteKeptWaitsFor),
      ('unknownBody', l.syncNoteKeptNewerApp),
      ('malformedBody', l.syncNoteKeptUnreadable),
    ]) {
      testWidgets('E-A31 a copy kept aside ($reason) says why in plain '
          'words', (tester) async {
        await mark(tester, [
          SyncNote(SyncNoteKind.keptAside, reason: reason),
        ], kind: RecordKind.bodyweight);
        expect(find.text(l.syncMarkKeptAside), findsOneWidget);
        await open(tester, RecordKind.bodyweight);
        expect(find.text(sentence), findsOneWidget);
        expect(
          find.text(l.syncUseServerVersion),
          reason == 'localWork' ? findsOneWidget : findsNothing,
        );
        await tester.pumpWidget(const SizedBox());
      });
    }

    for (final (kind, sentence) in [
      (SyncNoteKind.waitingLong, l.syncNoteWaitingLong),
      (SyncNoteKind.heldBack, l.syncNoteHeldBack),
    ]) {
      testWidgets('E-A31 a change that waits (${kind.name}) is marked', (
        tester,
      ) async {
        await mark(tester, [SyncNote(kind)], kind: RecordKind.trainingDay);
        expect(find.text(l.syncMarkWaiting), findsOneWidget);
        await open(tester, RecordKind.trainingDay);
        expect(find.text(sentence), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      });
    }

    testWidgets('E-A9 an applied record reads the notes again', (tester) async {
      await mark(tester, const []);
      final reads = source.reads;
      source.apply([
        const SyncAppliedRecord(
          collection: SyncCollection.workouts,
          wireId: 'w',
          local: SyncLocalRecord(SyncLocalKind.workout, 'r1'),
          deleted: false,
        ),
      ]);
      await settle(tester);
      expect(source.reads, greaterThan(reads));
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('the other-account question', () {
    final navigator = GlobalKey<NavigatorState>();

    Widget prompt() => ChangeNotifierProvider<SyncActivity?>.value(
      value: activity,
      child: SyncMergePrompt(
        navigatorKey: navigator,
        child: MaterialApp(
          navigatorKey: navigator,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: SizedBox()),
        ),
      ),
    );

    Future<void> ask(WidgetTester tester) async {
      await tester.pumpWidget(prompt());
      await settle(tester);
      expect(find.text(l.syncMergeTitle), findsNothing);
      source.emit(
        const SyncSchedulerState(
          phase: SyncSchedulerPhase.paused,
          pause: SyncPauseReason.mergeQuestion,
        ),
      );
      await settle(tester);
      expect(find.text(l.syncMergeTitle), findsOneWidget);
      expect(find.text(l.syncMergeBody), findsOneWidget);
    }

    testWidgets('E-A22 accepted: the data is merged and synced', (
      tester,
    ) async {
      await ask(tester);
      await tester.tap(find.text(l.syncMergeConfirm));
      await settle(tester);
      expect(source.calls, ['answerMerge merge']);
      expect(disconnects, isEmpty);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('E-A22 declined: the answer is kept and the connection '
        'ends, so nothing is sent; it is asked once', (tester) async {
      await ask(tester);
      await tester.tap(find.text(l.syncMergeDecline));
      await settle(tester);
      expect(source.calls, ['answerMerge decline']);
      expect(disconnects, ['disconnect']);

      // The same pause again does not ask again.
      source.emit(
        const SyncSchedulerState(
          phase: SyncSchedulerPhase.paused,
          pause: SyncPauseReason.mergeQuestion,
        ),
      );
      await settle(tester);
      expect(find.text(l.syncMergeTitle), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('with sync off', () {
    testWidgets('C6: no marks, no rows, no question without a running '
        'engine; Profile keeps today\'s row', (tester) async {
      // The flag off: no activity in the tree at all.
      await tester.pumpWidget(
        syncApp(
          Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  const SyncRecordMark(kind: RecordKind.workout, id: 'r1'),
                  rows(),
                  const ProfileConnectionSection(),
                ],
              ),
            ),
          ),
        ),
      );
      await settle(tester);
      expect(find.byType(SyncNotesMark), findsNothing);
      expect(find.byKey(const Key('sync-activity-rows')), findsNothing);
      expect(find.byType(AnimusConnectionPanel), findsOneWidget);

      // A connection without a running engine: nothing either.
      sources.value = null;
      await tester.pumpWidget(
        host(
          const Column(
            children: [SyncRecordMark(kind: RecordKind.workout, id: 'r1')],
          ),
        ),
      );
      await settle(tester);
      expect(activity.active, isFalse);
      expect(find.byType(SyncNotesMark), findsNothing);
      await tester.pumpWidget(host(rows()));
      await settle(tester);
      expect(find.byKey(const Key('sync-activity-rows')), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
