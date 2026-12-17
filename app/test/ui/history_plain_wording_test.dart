import 'dart:async';

import 'package:alkion/data/active_session_draft.dart' show DraftStore;
import 'package:alkion/data/finished_session_store.dart';
import 'package:alkion/data/history_numeric_evidence.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/session/active_session_controller.dart'
    show SessionDraft;
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/data/session_writer.dart' show UnsavedEditors;
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/session/session_manager.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/theme/alkion_icon.dart';
import 'package:alkion/ui/history_screen.dart';
import 'package:alkion/ui/catalog_history_editor.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:alkion/util/dates.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';

import '../support/icon_finders.dart';
import '../support/l10n_harness.dart';
import '../support/pump_until.dart';
import '../support/screen_harness.dart';

/// Exception text no screen may show.
const _raw = 'SqliteException(10): disk I/O error at /data/user/0/x.db';

/// Only what a [SessionCard] reads; a delete fails with [deleteError].
class _Repository implements SessionRepository {
  Object? deleteError;
  final deleted = <String>[];

  @override
  Future<List<LoggedSet>> setsForSession(String sessionId) => Future.value([
    const LoggedSet(
      id: 's1',
      exerciseId: 'bench',
      setNumber: 1,
      weightKg: 100,
      reps: 5,
      isWarmup: false,
      isTopSet: true,
      isPr: false,
    ),
  ]);

  @override
  Future<void> deleteSession(String id, {int? observedRevision}) {
    if (deleteError case final error?) return Future.error(error);
    deleted.add(id);
    return Future.value();
  }

  @override
  Future<SessionSummaryRow?> sessionById(String id) => Future.value(
    SessionSummaryRow(id: id, localRevision: 1, date: '2026-09-23'),
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A manager whose last finish is [finished] and which has no draft store,
/// so resuming it fails before anything is read or written.
class _FailingResumeManager extends SessionManager {
  _FailingResumeManager(this.finished);
  final FinishedSession finished;

  @override
  FinishedSession? get lastFinished => finished;

  /// Each resume attempt reads the draft store once, then fails on null.
  int resumeAttempts = 0;

  @override
  DraftStore? get draftStore {
    resumeAttempts++;
    return null;
  }
}

const _bench = Exercise(
  id: 'bench',
  name: 'Bench',
  slug: 'bench',
  compound: true,
  isTemplate: false,
);

HistorySessionRow _row({
  String id = 'S',
  String? date,
  int exercises = 1,
  HistoryVolumeEvidence? volume,
}) => HistorySessionRow(
  id: id,
  localRevision: 1,
  date: date ?? isoDate(DateTime.now()),
  splitLabel: 'Upper A',
  durationMin: 40,
  exerciseCount: exercises,
  prCount: 0,
  tonnageKg: 500,
  volumeEvidence: volume,
);

LoggedSet _stored(Object? load) => LoggedSet.fromRow({
  'id': 's1',
  'exercise_id': 'bench',
  'set_number': 1,
  'weight_kg': load,
  'reps': 5,
  'rir': 1,
  'is_warmup': 0,
  'is_top_set': 1,
  'is_pr': 0,
});

Widget _card(_Repository repo, Locale locale, {HistorySessionRow? session}) =>
    wrapL10n(
      ChangeNotifierProvider<UnitService>.value(
        value: UnitService(),
        child: SingleChildScrollView(
          child: SessionCard(
            session: session ?? _row(),
            catalogMap: const {'bench': _bench},
            sessionRepo: repo,
            units: UnitService(),
          ),
        ),
      ),
      locale: locale,
    );

Future<void> _expand(WidgetTester tester) async {
  await tester.tap(findGlyph(AlkionGlyph.chevronRight).first);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() => initializeDateFormatting());
  setUp(UnsavedEditors.instance.resetForTesting);
  tearDown(UnsavedEditors.instance.resetForTesting);

  for (final code in ['en', 'it']) {
    final locale = Locale(code);
    final l = lookupAppLocalizations(locale);

    group('History plain wording ($code)', () {
      testWidgets('a failed delete shows a plain sentence and one action, '
          'never the exception text', (tester) async {
        final repo = _Repository()..deleteError = StateError(_raw);
        await tester.pumpWidget(_card(repo, locale));
        await _expand(tester);
        await tester.tap(find.byKey(const ValueKey('history-delete-session')));
        await tester.pumpAndSettle();
        await tester.tap(find.text(l.commonDelete));
        await tester.pumpAndSettle();
        expect(find.text(l.editorSaveFailed), findsOneWidget);
        expect(find.text(l.errorUnexpected), findsOneWidget);
        expect(find.textContaining('Sqlite'), findsNothing);
        expect(find.textContaining('/data'), findsNothing);
        expect(find.widgetWithText(TextButton, l.commonOk), findsOneWidget);
        expect(repo.deleted, isEmpty);
        await tester.tap(find.text(l.commonOk));
        await tester.pumpAndSettle();
      });

      testWidgets('an owed History write that failed for good is offered the '
          'one discard dialog: Keep editing keeps it, Discard drops it', (
        tester,
      ) async {
        const key = 'catalog-history:synthetic';
        Future<void> write() =>
            Future.error(const StoreException('revision_conflict'));
        UnsavedEditors.instance.owe(key, 'catalog_history', write);
        await tester.pumpWidget(_card(_Repository(), locale));
        await _expand(tester);

        Future<void> openOwed() async {
          await tester.tap(find.text('Bench'));
          await tester.pumpAndSettle();
          expect(find.byType(CatalogHistoryEditor), findsNothing);
          expect(find.text(l.editorSaveFailed), findsOneWidget);
          await tester.tap(find.text(l.commonDiscard));
          await tester.pumpAndSettle();
          expect(find.text(l.plainHistoryDiscardTitle), findsOneWidget);
          for (final word in ['owed', 'stored', 'pending']) {
            expect(find.textContaining(word), findsNothing, reason: word);
          }
        }

        await openOwed();
        await tester.tap(find.text(l.commonKeepEditing));
        await tester.pumpAndSettle();
        expect(find.text(l.plainHistoryDiscardTitle), findsNothing);
        expect(UnsavedEditors.instance.owed().map((o) => o.key), [key]);

        await openOwed();
        await tester.tap(find.text(l.commonDiscard).last);
        await tester.pumpAndSettle();
        expect(find.text(l.plainHistoryDiscardTitle), findsNothing);
        expect(UnsavedEditors.instance.owed(), isEmpty);
      });

      testWidgets('exercise counts are words with plurals; the coverage line '
          'reads "N of M sets" and sits with Volume, not the row', (
        tester,
      ) async {
        final repo = _Repository();
        final volume = historyVolumeOf([_stored('80'), _stored('x')]);
        await tester.pumpWidget(
          _card(repo, locale, session: _row(volume: volume)),
        );
        expect(
          find.text(
            [
              l.historyExerciseCountShort(1),
              l.plainHistoryDurationMinutes(40),
            ].join(historyMetaSeparator),
          ),
          findsOneWidget,
        );
        expect(find.text(l.historyKnownSetsShort(1, 2)), findsNothing);
        expect(historyCoverageLine(l, volume), l.historyKnownSetsShort(1, 2));
        await tester.pumpWidget(
          _card(repo, locale, session: _row(exercises: 3)),
        );
        expect(
          find.textContaining(l.historyExerciseCountShort(3)),
          findsOneWidget,
        );
        // A count stays with its noun: the no-break space.
        final words = {
          'en': (
            '1\u00a0exercise',
            '3\u00a0exercises',
            '1 of 2\u00a0sets',
            '1 of 1\u00a0set',
          ),
          'it': (
            '1\u00a0esercizio',
            '3\u00a0esercizi',
            '1 di 2\u00a0serie',
            '1 di 1\u00a0serie',
          ),
        }[code]!;
        expect(l.historyExerciseCountShort(1), words.$1);
        expect(l.historyExerciseCountShort(3), words.$2);
        expect(l.historyKnownSetsShort(1, 2), words.$3);
        expect(l.historyKnownSetsShort(1, 1), words.$4);
      });

      testWidgets('an undated workout reads "No date", never its raw date', (
        tester,
      ) async {
        await tester.pumpWidget(
          _card(_Repository(), locale, session: _row(date: '2026-02-30x')),
        );
        expect(find.text(l.plainTodayNoDate), findsOneWidget);
        expect(find.textContaining('2026-02-30x'), findsNothing);
        expect(find.text('?'), findsNothing);
      });
    });

    group('History screen plain wording ($code)', () {
      final harness = ScreenHarness();
      tearDown(harness.close);

      testWidgets('a failed resume shows a plain sentence and Try again, '
          'never the exception text', (tester) async {
        await harness.open(tester);
        setPhone(tester, width: 412);
        final now = DateTime.now();
        final manager = _FailingResumeManager(
          FinishedSession(
            sessionId: 'R',
            sessionDate: isoDate(now),
            finishedAt: now,
            elapsedSeconds: 2400,
            draft: SessionDraft(
              templateId: null,
              name: 'Upper A',
              focus: '',
              startedAt: now,
              blocks: [],
            ),
          ),
        );
        addTearDown(manager.dispose);
        final sessions = StreamController<List<HistorySessionRow>>.broadcast();
        addTearDown(sessions.close);
        await tester.pumpWidget(
          harness.wrap(
            Scaffold(body: HistoryScreen(sessions: sessions.stream)),
            locale: locale,
            extra: [
              ChangeNotifierProvider<SessionManager>.value(value: manager),
            ],
          ),
        );
        sessions.add([_row(id: 'R')]);
        await pumpUntilFound(tester, find.byType(SessionCard));
        await tester.tap(find.byKey(const ValueKey('history-expand-R')));
        await settleReal(tester, ticks: 10);
        final before = manager.resumeAttempts;
        await tester.tap(find.byKey(const ValueKey('history-resume')));
        await settleReal(tester, ticks: 10);
        expect(manager.resumeAttempts, before + 1);
        expect(
          find.text('${l.plainHistoryResumeFailed} ${l.errorUnexpected}'),
          findsOneWidget,
        );
        expect(
          find.widgetWithText(SnackBarAction, l.alkionRetry),
          findsOneWidget,
        );
        expect(find.textContaining('Null'), findsNothing);
        expect(find.textContaining('Exception'), findsNothing);

        // Try again runs the resume once more; it fails the same way and
        // says so again.
        await tester.tap(find.widgetWithText(SnackBarAction, l.alkionRetry));
        await settleReal(tester, ticks: 10);
        expect(manager.resumeAttempts, before + 2);
        expect(
          find.text('${l.plainHistoryResumeFailed} ${l.errorUnexpected}'),
          findsOneWidget,
        );
        await harness.unmount(tester);
      });
    });
  }
}
