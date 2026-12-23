import 'dart:async';

import 'package:alkion/domain/local_action.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/sync/engine/clashes.dart';
import 'package:alkion/sync/engine/sync_engine.dart';
import 'package:alkion/sync/engine/sync_storage.dart';
import 'package:alkion/sync/scheduler.dart';
import 'package:alkion/theme/alkion_icon.dart';
import 'package:alkion/theme/motion.dart';
import 'package:alkion/ui/alkion_recovery/recovery_format.dart';
import 'package:alkion/ui/profile_rows.dart';
import 'package:alkion/ui/sync/sync_activity.dart';
import 'package:alkion/ui/sync/sync_activity_rows.dart';
import 'package:alkion/ui/sync/sync_profile_section.dart';
import 'package:alkion/ui/sync/sync_record_mark.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';

import '../support/app_fonts.dart';
import '../support/layout_expect.dart';
import 'sync_ui_support.dart';

// Sync engine plan C6: what the user sees of sync, over a fake engine and
// scheduler. Test names carry the plan's acceptance IDs.

final l = lookupAppLocalizations(const Locale('en'));

SyncRecordNotes notesOf(
  SyncLocalKind kind,
  String id,
  List<SyncNote> notes, {
  SyncCollection collection = SyncCollection.workouts,
  SyncRecordClashes? clashes,
}) => SyncRecordNotes(
  collection: collection,
  wireId: 'wire-$id',
  local: SyncLocalRecord(kind, id),
  notes: notes,
  clashes: clashes,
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

  Widget host(Widget child, {String locale = 'en'}) => syncApp(
    ChangeNotifierProvider<SyncActivity?>.value(
      value: activity,
      child: Scaffold(body: SingleChildScrollView(child: child)),
    ),
    locale: locale,
  );

  Widget rows({List<String>? log}) => SyncActivityRows(
    onSignInAgain: () => log?.add('signInAgain'),
    onChangeServer: () => log?.add('changeServer'),
    onDisconnect: () => log?.add('disconnect'),
  );

  /// Profile's Server group around the sync parts, without its server row.
  Widget server({List<String>? log, String label = 'Server'}) => ProfileGroup(
    label: label,
    heading: SyncGroupLabel(label),
    children: [rows(log: log)],
  );

  void synced({DateTime? at, int waiting = 0, int unread = 0}) =>
      source.snapshot = SyncActivitySnapshot(
        status: SyncStatus(
          lastSuccessAt: at,
          waiting: waiting,
          unread: unread,
          marks: const [],
        ),
        records: const [],
      );

  final status = find.byKey(const Key('sync-status'));
  final refresh = find.byKey(const Key('sync-refresh'));

  /// What the label line says at its end.
  String statusText(WidgetTester tester) => tester
      .widget<RichText>(
        find.descendant(of: status, matching: find.byType(RichText)),
      )
      .text
      .toPlainText();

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
      final shown = widget.widget as Text;
      final text = shown.data ?? shown.textSpan!.toPlainText();
      expect(claim.hasMatch(text), isFalse, reason: text);
    }
  }

  group('Profile rows', () {
    testWidgets('E-A31 A5 the label line says when it last synced, or the '
        'changes waiting (frozen and edited but not read yet) with that '
        'time; never "everything is synced"', (tester) async {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day, 14, 5);
      synced(at: today);
      await tester.pumpWidget(host(server()));
      await settle(tester);
      expect(statusText(tester), l.syncLastSyncedAt('14:05'));
      expect(find.byKey(const Key('sync-state')), findsNothing);
      expect(find.byType(ProfileRow), findsNothing);
      expectNoCompletenessClaim();

      synced(at: today, waiting: 2, unread: 1);
      await activity.refresh();
      await settle(tester);
      expect(statusText(tester), '3\u00a0changes to send\u00a0· 14:05');

      synced(at: today, unread: 1);
      await activity.refresh();
      await settle(tester);
      expect(statusText(tester), '1\u00a0change to send\u00a0· 14:05');
      expectNoCompletenessClaim();
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('A5 before the first success it says so, and still names '
        'the changes waiting', (tester) async {
      await tester.pumpWidget(host(server()));
      await settle(tester);
      expect(statusText(tester), l.syncNotSyncedYet);

      synced(waiting: 2);
      await activity.refresh();
      await settle(tester);
      expect(
        statusText(tester),
        '2\u00a0changes to send\u00a0· ${l.syncNotSyncedYet}',
      );
      expectNoCompletenessClaim();
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('A5 a count that cannot be read is not shown, and with '
        'nothing known the line says nothing', (tester) async {
      final now = DateTime.now();
      source.readFails = true;
      sources.value = null;
      sources.value = source;
      await tester.pumpWidget(host(server()));
      await settle(tester);
      expect(status, findsNothing);
      expect(refresh, findsOneWidget);

      source.emit(
        SyncSchedulerState(
          phase: SyncSchedulerPhase.idle,
          lastSuccessAt: DateTime(now.year, now.month, now.day, 14, 5),
        ),
      );
      await settle(tester);
      expect(statusText(tester), l.syncLastSyncedAt('14:05'));
      await tester.pumpWidget(const SizedBox());
    });

    test('A5 the time is the clock today, else the date, with its year when '
        'it is another one', () async {
      for (final code in ['en', 'de', 'es', 'it']) {
        await initializeDateFormatting(code);
      }
      final now = DateTime(2026, 12, 22, 0, 30);
      String short(DateTime at, [String locale = 'en']) =>
          fmtShortInstant(at, locale, now: now);
      expect(short(DateTime(2026, 12, 22, 0, 5)), '00:05');
      expect(short(DateTime(2026, 12, 21, 23, 55)), 'Dec\u00a021');
      expect(short(DateTime(2026, 12, 21), 'de'), '21.\u00a0Dez.');
      expect(short(DateTime(2026, 12, 21), 'es'), '21\u00a0dic');
      expect(short(DateTime(2026, 12, 21), 'it'), '21\u00a0dic');
      expect(short(DateTime(2025, 12, 22)), 'Dec\u00a022,\u00a02025');
      // A stored UTC instant is read in local time.
      expect(short(DateTime(2026, 12, 22, 0, 5).toUtc()), '00:05');
    });

    testWidgets('A6 the refresh button has a 48 dp target and a spoken name, '
        'and starts one sync', (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(host(server()));
      await settle(tester);
      expect(tester.getSize(refresh), const Size(48, 48));
      expect(
        tester.getSemantics(refresh),
        isSemantics(
          tooltip: l.syncSyncNow,
          isButton: true,
          isEnabled: true,
          hasTapAction: true,
        ),
      );
      // The status is one node, and its changes are not announced.
      expect(find.semantics.byLabel(l.syncNotSyncedYet), findsOne);
      expect(
        find.semantics.byLabel(l.syncNotSyncedYet).evaluate().single,
        isSemantics(label: l.syncNotSyncedYet, isLiveRegion: false),
      );

      // A second tap while the first is under way starts nothing.
      final done = source.holdSync = Completer<void>();
      await tester.tap(refresh);
      await tester.tap(refresh);
      await tester.pump();
      await tester.tap(refresh);
      await tester.pump();
      expect(source.calls, ['syncNow']);
      expect(statusText(tester), l.syncStateSyncing);
      done.complete();
      await settle(tester);
      expect(statusText(tester), l.syncNotSyncedYet);
      await tester.tap(refresh);
      await settle(tester);
      expect(source.calls, ['syncNow', 'syncNow']);
      await tester.pumpWidget(const SizedBox());
      semantics.dispose();
    });

    testWidgets('E-A31 A5 A6 a sync that runs on its own shows once, on the '
        'label line, and the button waits', (tester) async {
      synced(waiting: 2);
      await tester.pumpWidget(host(server()));
      await settle(tester);
      source.emit(const SyncSchedulerState(phase: SyncSchedulerPhase.running));
      await settle(tester);
      expect(statusText(tester), l.syncStateSyncing);
      expect(find.byKey(const Key('sync-state')), findsNothing);
      expect(tester.widget<IconButton>(refresh).onPressed, isNull);

      // A cycle that ended reads the status again.
      final reads = source.reads;
      synced();
      source.emit(const SyncSchedulerState(phase: SyncSchedulerPhase.idle));
      await settle(tester);
      expect(source.reads, greaterThan(reads));
      // The state stream runs outside the test's fake time.
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await settle(tester);
      expect(statusText(tester), l.syncNotSyncedYet);
      expect(tester.widget<IconButton>(refresh).onPressed, isNotNull);
      await tester.pumpWidget(const SizedBox());
    });

    /// The icon's rotation matrix.
    Matrix4 turn(WidgetTester tester) => tester
        .widget<Transform>(
          find
              .ancestor(
                of: find.descendant(
                  of: refresh,
                  matching: find.byType(AlkionIcon),
                ),
                matching: find.byType(Transform),
              )
              .first,
        )
        .transform;

    testWidgets('A6 the icon turns one step per tick while a sync runs and '
        'rests upright after it', (tester) async {
      await tester.pumpWidget(host(server()));
      await settle(tester);
      expect(turn(tester), Matrix4.identity());
      source.emit(const SyncSchedulerState(phase: SyncSchedulerPhase.running));
      await tester.pump();
      await tester.pump();
      final seen = <Matrix4>[];
      final frame = Motion.tick ~/ 4;
      for (var i = 0; i < 40; i++) {
        await tester.pump(frame);
        final now = turn(tester).clone();
        if (seen.isEmpty || seen.last != now) seen.add(now);
      }
      expect(
        seen.length,
        inInclusiveRange(9, 12),
        reason: '40 frames, four to a tick',
      );
      source.emit(const SyncSchedulerState(phase: SyncSchedulerPhase.idle));
      await settle(tester);
      expect(turn(tester), Matrix4.identity());
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('A6 under reduced motion the icon stands still', (
      tester,
    ) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures.allOn;
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await tester.pumpWidget(host(server()));
      await settle(tester);
      source.emit(const SyncSchedulerState(phase: SyncSchedulerPhase.running));
      await tester.pump();
      for (var i = 0; i < 5; i++) {
        await tester.pump(Motion.tick);
        expect(turn(tester), Matrix4.identity());
      }
      expect(statusText(tester), l.syncStateSyncing);
      expect(tester.binding.hasScheduledFrame, isFalse);
      await tester.pumpWidget(const SizedBox());
    });

    /// The group as one of the shell's kept-mounted tabs.
    Widget tab({required bool shown}) => host(
      IndexedStack(index: shown ? 0 : 1, children: [server(), const Text('x')]),
    );

    testWidgets('A6 in a hidden tab the icon asks for no frames', (
      tester,
    ) async {
      await tester.pumpWidget(tab(shown: false));
      await settle(tester);
      source.emit(const SyncSchedulerState(phase: SyncSchedulerPhase.running));
      // The button's own change to disabled ends; the turn would not.
      await settle(tester);
      expect(tester.binding.hasScheduledFrame, isFalse);

      // Shown while the sync still runs, it turns; hidden again, it stops.
      await tester.pumpWidget(tab(shown: true));
      await settle(tester);
      expect(tester.binding.hasScheduledFrame, isTrue);
      await tester.pumpWidget(tab(shown: false));
      await settle(tester);
      expect(tester.binding.hasScheduledFrame, isFalse);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('A5 a tab shown again reads the changes waiting again, once', (
      tester,
    ) async {
      await tester.pumpWidget(tab(shown: true));
      await settle(tester);
      expect(statusText(tester), l.syncNotSyncedYet);

      await tester.pumpWidget(tab(shown: false));
      await settle(tester);
      final reads = source.reads;
      synced(waiting: 2);
      await tester.pumpWidget(tab(shown: true));
      await settle(tester);
      expect(statusText(tester), startsWith(l.syncChangesToSend(2)));
      expect(source.reads, reads + 1);

      // Another dependency changing is not a visit.
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await settle(tester);
      expect(source.reads, reads + 1);
      await tester.pumpWidget(const SizedBox());
    });

    for (final code in ['en', 'de', 'es', 'it']) {
      testWidgets('A5 the label line holds at 320 and 412 dp, 1x and 2x, '
          'in $code', (tester) async {
        final t = lookupAppLocalizations(Locale(code));
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        tester.view.devicePixelRatio = 1;
        for (final (width, scale) in [
          (320.0, 1.0),
          (320.0, 2.0),
          (412.0, 1.0),
          (412.0, 2.0),
        ]) {
          tester.view.physicalSize = Size(width, 800);
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          for (final (at, waiting, running) in [
            (null, 0, false),
            (null, 128, false),
            (DateTime(2025, 12, 28), 0, false),
            (DateTime(2025, 12, 28), 128, false),
            (null, 0, true),
          ]) {
            final where = '$code ${width}dp ${scale}x $at $waiting $running';
            await tester.pumpWidget(const SizedBox());
            synced(at: at, waiting: waiting);
            source.emit(
              SyncSchedulerState(
                phase: running
                    ? SyncSchedulerPhase.running
                    : SyncSchedulerPhase.idle,
              ),
            );
            await activity.refresh();
            await tester.pumpWidget(
              host(server(label: t.syncGroup), locale: code),
            );
            await settle(tester);
            expect(tester.takeException(), isNull, reason: where);
            expect(status, findsOneWidget, reason: where);
            expectNoSplitWords(tester, where: where);
            for (final p in tester.renderObjectList<RenderParagraph>(
              find.byType(RichText),
            )) {
              expect(p.didExceedMaxLines, isFalse, reason: where);
            }
            expect(
              tester.getRect(status).overlaps(tester.getRect(refresh)),
              isFalse,
              reason: where,
            );
            expect(tester.getSize(refresh), const Size(48, 48), reason: where);
          }
        }
        await tester.pumpWidget(const SizedBox());
      });
    }

    testWidgets('E-A5 waiting to retry names the next try; the server\'s '
        'text shows under it', (tester) async {
      await tester.pumpWidget(host(server()));
      await settle(tester);
      source.emit(
        SyncSchedulerState(
          phase: SyncSchedulerPhase.waitingToRetry,
          nextAt: DateTime(2026, 1, 21, 14, 5),
          message: 'Maintenance until two.',
        ),
      );
      await settle(tester);
      expect(find.textContaining('Trying again at'), findsOneWidget);
      expect(find.textContaining('2026'), findsOneWidget, reason: 'not today');
      expect(
        find.text(l.syncNoteServerSays('Maintenance until two.')),
        findsOneWidget,
      );
      final now = DateTime.now();
      source.emit(
        SyncSchedulerState(
          phase: SyncSchedulerPhase.waitingToRetry,
          nextAt: DateTime(now.year, now.month, now.day, 14, 20),
        ),
      );
      await settle(tester);
      expect(find.text(l.syncStateRetryAt('14:20')), findsOneWidget);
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
        await tester.pumpWidget(host(server(log: log)));
        await settle(tester);
        source.emit(
          SyncSchedulerState(phase: SyncSchedulerPhase.paused, pause: reason),
        );
        await settle(tester);
        expect(find.text(sentence), findsOneWidget);
        if (action == null) {
          expect(find.byKey(const Key('sync-paused-action')), findsNothing);
          // The refresh button asks the server again.
          await tapKey(tester, 'sync-refresh');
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

    testWidgets('A7 Send everything again is not offered in Profile', (
      tester,
    ) async {
      synced(waiting: 2);
      await tester.pumpWidget(host(server()));
      await settle(tester);
      expect(find.text(l.syncSendEverythingAgain), findsNothing);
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
      await tester.pumpWidget(host(server()));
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
      SyncRecordClashes? clashes,
    }) async {
      source.snapshot = SyncActivitySnapshot(
        status: const SyncStatus(waiting: 0, marks: []),
        records: [
          notesOf(
            SyncLocalKind.values.byName(kind.name),
            'r1',
            notes,
            clashes: clashes,
          ),
        ],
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
      expect(find.text(l.syncUseMine), findsNothing);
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

    const clashed = [SyncNote(SyncNoteKind.changedElsewhere)];
    SyncRecordClashes bench({String now = '71'}) =>
        clashesOf(SyncLocalKind.workout, [
          clashOf(
            'workoutSet',
            setSide(now, '8'),
            setSide('61', '8'),
            place: benchPlace(1),
          ),
          clashOf(
            'workoutSet',
            removedSide,
            setSide('60', '10', number: 2),
            place: benchPlace(2),
          ),
        ]);

    testWidgets('A1 A5 A11 a clash is marked, listed with both values and '
        'answered as a whole by Use mine, without a second question; a '
        'screen reader hears title, Now and Yours of each', (tester) async {
      final semantics = tester.ensureSemantics();
      final clashes = bench();
      await mark(tester, clashed, clashes: clashes);
      expect(find.text('Changed on your other phone'), findsOneWidget);
      await open(tester, RecordKind.workout);
      expect(
        [
          for (var i = 0; i < 2; i++)
            tester
                .getSemantics(find.byKey(ValueKey('sync-clash-$i')))
                .label
                .replaceAll('\u00a0', ' ')
                .split('\n'),
        ],
        [
          ['Bench press, set 1', 'Now', '71 kg × 8', 'Yours', '61 kg × 8'],
          ['Bench press, set 2', 'Now', 'Removed', 'Yours', '60 kg × 10'],
        ],
      );
      expect(find.byKey(const ValueKey('sync-clash-2')), findsNothing);
      final words = RegExp(
        r'version|server|sync|restore|copy',
        caseSensitive: false,
      );
      expect(
        [
          for (final text in tester.widgetList<RichText>(
            find.descendant(
              of: find.byType(BottomSheet),
              matching: find.byType(RichText),
            ),
          ))
            text.text.toPlainText(),
        ].where(words.hasMatch),
        isEmpty,
      );
      expect(find.text(l.syncUseServerVersion), findsNothing);
      await tester.tap(find.text('Use mine'));
      await settle(tester);
      expect(source.calls, ['useMine workouts/wire-r1']);
      expect(source.answered, same(clashes), reason: 'what was shown');
      expect(find.byType(BottomSheet), findsNothing);
      await tester.pumpWidget(const SizedBox());
      semantics.dispose();
    });

    testWidgets('A7 Keep what\'s there now answers the list, and the mark '
        'goes with the note', (tester) async {
      final clashes = bench();
      await mark(tester, clashed, clashes: clashes);
      await open(tester, RecordKind.workout);
      synced();
      await tester.tap(find.text('Keep what\'s there now'));
      await settle(tester);
      expect(source.calls, ['keepCurrent workouts/wire-r1']);
      expect(source.answered, same(clashes));
      expect(find.byType(SyncNotesMark), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('A8 a record that changed since says so, and the next look '
        'shows what is there then', (tester) async {
      source.outcome = SyncRecordActionOutcome.changedSinceShown;
      await mark(tester, clashed, clashes: bench());
      await open(tester, RecordKind.workout);
      source.snapshot = SyncActivitySnapshot(
        status: const SyncStatus(waiting: 0, marks: []),
        records: [
          notesOf(
            SyncLocalKind.workout,
            'r1',
            clashed,
            clashes: bench(now: '75'),
          ),
        ],
      );
      await activity.refresh();
      await tester.tap(find.text('Use mine'));
      await settle(tester);
      expect(find.text('This has changed since. Look again.'), findsOneWidget);
      await open(tester, RecordKind.workout);
      expect(find.text('75 kg × 8'), findsOneWidget);
      expect(find.text('71 kg × 8'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    for (final (label, call, outcome, said) in [
      (
        'Use mine',
        'useMine',
        SyncRecordActionOutcome.nothingToUse,
        l.syncActionNothingToUse,
      ),
      (
        'Keep what\'s there now',
        'keepCurrent',
        SyncRecordActionOutcome.changedSinceShown,
        l.syncActionChangedSince,
      ),
    ]) {
      testWidgets('A8 the mark went while the sheet was open: $label still '
          'reaches the engine, and the user is told', (tester) async {
        source.outcome = outcome;
        await mark(tester, clashed, clashes: bench());
        await open(tester, RecordKind.workout);
        synced();
        await activity.refresh();
        await settle(tester);
        expect(find.byType(SyncNotesMark), findsNothing);
        await tester.tap(find.text(label));
        await settle(tester);
        expect(source.calls, ['$call workouts/wire-r1']);
        expect(find.text(said), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      });
    }

    testWidgets('A8 sync stopped while the sheet was open: the user is '
        'told', (tester) async {
      await mark(tester, clashed, clashes: bench());
      await open(tester, RecordKind.workout);
      sources.value = null;
      await settle(tester);
      await tester.tap(find.text('Use mine'));
      await settle(tester);
      expect(find.text(l.syncActionFailed), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    test('A8 every other answer says why nothing changed', () {
      String? said(
        SyncRecordActionOutcome outcome, [
        SyncLocalKind kind = SyncLocalKind.workout,
      ]) => syncOutcomeText(l, outcome, kind, clash: true);
      expect(
        [
          said(SyncRecordActionOutcome.done),
          said(SyncRecordActionOutcome.nothingToUse),
          said(SyncRecordActionOutcome.pendingChange),
          said(SyncRecordActionOutcome.placeTaken, SyncLocalKind.bodyweight),
          said(SyncRecordActionOutcome.placeTaken, SyncLocalKind.muscleTarget),
          said(SyncRecordActionOutcome.failed),
        ],
        [
          null,
          l.syncActionNothingToUse,
          l.syncActionInUse,
          l.syncActionWeighInTaken,
          l.syncActionGoalTaken,
          l.syncActionFailed,
        ],
      );
    });

    testWidgets('a clash beside another note: that note stays as it is, the '
        'list and its answers follow', (tester) async {
      await mark(tester, const [
        SyncNote(SyncNoteKind.keptAside, reason: 'localWork'),
        ...clashed,
      ], clashes: bench());
      expect(find.text(l.syncMarkKeptAside), findsOneWidget);
      await open(tester, RecordKind.workout);
      for (final text in [
        l.syncNoteKeptEdited,
        l.syncMarkChangedElsewhere,
        '71 kg × 8',
        l.syncUseServerVersion,
        l.syncUseMine,
        l.syncKeepCurrent,
      ]) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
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
      expect(source.calls, isEmpty, reason: 'not before the confirm');
      await tester.tap(find.text(l.commonCancel));
      await settle(tester);
      expect(find.text(l.syncSendEverythingAgainBody), findsNothing);
      expect(source.calls, isEmpty);

      await open(tester, RecordKind.exercise);
      await tester.tap(find.text(l.syncSendEverythingAgain).last);
      await settle(tester);
      expect(source.calls, isEmpty);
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
      expect(find.byKey(const Key('sync-profile-group')), findsNothing);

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
