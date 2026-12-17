import 'package:alkion/store/local_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:alkion/data/history_numeric_evidence.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/session/resume.dart';
import 'package:alkion/ui/history_screen.dart';
import 'package:alkion/ui/catalog_history_editor.dart';
import 'package:alkion/data/session_writer.dart' show UnsavedEditors;
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:alkion/theme/alkion_icon.dart';
import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/motion.dart';
import 'package:alkion/util/dates.dart';
import 'package:alkion/widgets/card.dart';

import '../support/app_fonts.dart';
import '../support/l10n_harness.dart';
import '../support/layout_expect.dart';
import '../support/icon_finders.dart';

/// Only `setsForSession` and `deleteSession` are real, and both complete at
/// once: the card's body has no database to deadlock `pumpWidget` on.
class FakeSessionRepository implements SessionRepository {
  FakeSessionRepository(this.sets);
  List<LoggedSet> sets;
  int loads = 0;
  final deleted = <String>[];
  final deletedRevisions = <int?>[];

  @override
  Future<List<LoggedSet>> setsForSession(String sessionId) {
    loads++;
    return Future.value(sets);
  }

  /// When set, deleteSession is refused with it (nothing deleted).
  Object? deleteError;

  @override
  Future<void> deleteSession(String id, {int? observedRevision}) {
    final error = deleteError;
    if (error != null) {
      return Future.error(error);
    }
    deleted.add(id);
    deletedRevisions.add(observedRevision);
    return Future.value();
  }

  /// The stored session, read fresh before an editor opens.
  @override
  Future<SessionSummaryRow?> sessionById(String id) => Future.value(
    SessionSummaryRow(id: id, localRevision: 1, date: '2026-09-23'),
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

HistorySessionRow sessionRow() => HistorySessionRow(
  localRevision: 1,
  id: 'S',
  date: '2026-09-23',
  splitLabel: 'Upper A · Push',
  durationMin: 40,
  exerciseCount: 1,
  prCount: 0,
  tonnageKg: 500,
);

LoggedSet logged(double w) => LoggedSet(
  id: 's1',
  exerciseId: 'bench',
  setNumber: 1,
  weightKg: w,
  reps: 5,
  rir: 1,
  isWarmup: false,
  isTopSet: true,
  isPr: false,
);

/// A stored-row set carrying [load] as its preserved weight text, flagged
/// top by its stored catalog result (`catalog_top`, as History reads it).
LoggedSet storedSet(Object? load, {Object? reps = 5}) => LoggedSet.fromRow({
  'id': 's1',
  'exercise_id': 'bench',
  'set_number': 1,
  'weight_kg': load,
  'reps': reps,
  'rir': 1,
  'is_warmup': 0,
  'is_top_set': 0,
  'is_pr': 0,
  'catalog_top': 1,
  'catalog_pr': 0,
});

/// Every reported Flutter error with its stack; `takeException` keeps one.
Future<List<FlutterErrorDetails>> recordErrors(
  Future<void> Function() body,
) async {
  final errors = <FlutterErrorDetails>[];
  final previous = FlutterError.onError;
  FlutterError.onError = errors.add;
  try {
    await body();
  } finally {
    FlutterError.onError = previous;
  }
  for (final e in errors) {
    // ignore: avoid_print
    print('SESSION-CARD-ERROR ${e.exceptionAsString()}\n${e.stack}');
  }
  return errors;
}

final catalog = {
  'bench': const Exercise(
    id: 'bench',
    name: 'Bench',
    slug: 'bench',
    compound: true,
    isTemplate: false,
  ),
};

/// The expanded rows' visible `weight × reps` text.
List<String> rowTexts(WidgetTester tester) => [
  for (final r in tester.widgetList<RichText>(
    find.descendant(
      of: find.byType(SessionCardBody),
      matching: find.byType(RichText),
    ),
  ))
    if (r.text.toPlainText(includeSemanticsLabels: false).contains('×'))
      r.text.toPlainText(includeSemanticsLabels: false),
];

final l = lookupAppLocalizations(const Locale('en'));

final resumeAction = find.byKey(const ValueKey('history-resume'));
final addAction = find.byKey(const ValueKey('history-add-exercise'));
final deleteAction = find.byKey(const ValueKey('history-delete-session'));

Widget card(
  FakeSessionRepository repo, {
  HistorySessionRow? session,
  bool catalogLoaded = true,
  SessionResumeState state = SessionResumeState.none,
  VoidCallback? onResume,
  HistoryDeleted? onDeleted,
  Unit unit = Unit.kg,
  TextDirection direction = TextDirection.ltr,
}) => wrapL10n(
  Directionality(
    textDirection: direction,
    child: SessionCard(
      session: session ?? sessionRow(),
      catalogMap: catalog,
      catalogLoaded: catalogLoaded,
      sessionRepo: repo,
      units: UnitService()..setUnit(unit),
      resumeState: state,
      onResume: onResume,
      onDeleted: onDeleted,
    ),
  ),
);

Future<void> expand(WidgetTester tester) async {
  await tester.tap(
    findGlyph(AlkionGlyph.chevronRight).first,
  ); // the header chevron
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() => initializeDateFormatting());
  // A refused delete stays owed in the app-wide registry; keep tests apart.
  setUp(UnsavedEditors.instance.resetForTesting);
  tearDown(UnsavedEditors.instance.resetForTesting);

  for (final direction in TextDirection.values) {
    testWidgets('history disclosure opens down in $direction', (tester) async {
      await tester.pumpWidget(
        card(FakeSessionRepository([logged(100)]), direction: direction),
      );
      double turns() => tester
          .widget<RotationTransition>(
            find.descendant(
              of: find.byType(FoldChevron),
              matching: find.byType(RotationTransition),
            ),
          )
          .turns
          .value;
      expect(turns(), 0);
      await expand(tester);
      expect(turns(), direction == TextDirection.rtl ? -0.25 : 0.25);
      await expand(tester);
      expect(turns(), 0);
    });
  }

  testWidgets(
    'an available session offers Resume first, then Add exercise and Delete',
    (tester) async {
      var resumed = 0;
      await tester.pumpWidget(
        card(
          FakeSessionRepository([logged(100)]),
          state: SessionResumeState.available,
          onResume: () => resumed++,
        ),
      );
      await expand(tester);

      expect(resumeAction, findsOneWidget);
      expect(find.text('Resume workout'), findsOneWidget);
      expect(addAction, findsOneWidget);
      expect(deleteAction, findsOneWidget);
      // One row, in reading order, when the width allows.
      final rects = [
        for (final a in [resumeAction, addAction, deleteAction])
          tester.getRect(a),
      ];
      for (final r in rects.skip(1)) {
        expect(r.center.dy, closeTo(rects.first.center.dy, 0.01));
      }
      expect(rects[0].right, lessThanOrEqualTo(rects[1].left));
      expect(rects[1].right, lessThanOrEqualTo(rects[2].left));

      await tester.tap(resumeAction);
      expect(resumed, 1);
    },
  );

  testWidgets(
    'an in-progress session offers only Resume, and its rows are not editable',
    (tester) async {
      var resumed = 0;
      await tester.pumpWidget(
        card(
          FakeSessionRepository([logged(100)]),
          state: SessionResumeState.inProgress,
          onResume: () => resumed++,
        ),
      );
      await expand(tester);

      expect(resumeAction, findsOneWidget);
      expect(addAction, findsNothing);
      expect(deleteAction, findsNothing);
      expect(find.text('Bench'), findsOneWidget);
      // Only the header chevron: tappable exercise rows carry their own.
      expect(findGlyph(AlkionGlyph.chevronRight), findsOneWidget);

      await tester.tap(resumeAction);
      expect(resumed, 1);
    },
  );

  testWidgets('without a resume state the card keeps its usual actions', (
    tester,
  ) async {
    await tester.pumpWidget(card(FakeSessionRepository([logged(100)])));
    await expand(tester);

    expect(resumeAction, findsNothing);
    expect(addAction, findsOneWidget);
    expect(deleteAction, findsOneWidget);
    expect(findGlyph(AlkionGlyph.chevronRight), findsNWidgets(2));
  });

  testWidgets('the duration reads as whole minutes, not an abbreviation', (
    tester,
  ) async {
    await tester.pumpWidget(card(FakeSessionRepository([logged(100)])));
    await tester.pumpAndSettle();

    expect(find.textContaining('40\u00a0min'), findsOneWidget);
    expect(find.textContaining('40m'), findsNothing);
  });

  group('the workout row (A2)', () {
    HistorySessionRow row({
      String? label = 'Upper A · Push',
      int? minutes = 40,
      int prs = 0,
      String date = '2026-09-23',
    }) => HistorySessionRow(
      localRevision: 1,
      id: 'S',
      date: date,
      splitLabel: label,
      durationMin: minutes,
      exerciseCount: 3,
      prCount: prs,
      tonnageKg: 500,
    );

    testWidgets('shows the date, the name and one meta line', (tester) async {
      await tester.pumpWidget(card(FakeSessionRepository([]), session: row()));
      expect(find.text('23'), findsOneWidget);
      expect(find.text('SEP'), findsOneWidget);
      // The name alone; its focus opens the meta line.
      expect(find.text('Upper A'), findsOneWidget);
      expect(
        find.text(
          [
            'Push',
            '3\u00a0exercises',
            '40\u00a0min',
          ].join(historyMetaSeparator),
        ),
        findsOneWidget,
      );
      expect(historyMetaSeparator, '\u00a0· ');
    });

    testWidgets('a count stays with its noun when the meta line wraps '
        '(320 dp, 2.0x, de)', (tester) async {
      tester.view.physicalSize = const Size(640, 1800);
      tester.view.devicePixelRatio = 2;
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final de = lookupAppLocalizations(const Locale('de'));
      await tester.pumpWidget(
        wrapL10n(
          SingleChildScrollView(
            child: SessionCard(
              session: HistorySessionRow(
                localRevision: 1,
                id: 'S',
                date: '2026-09-23',
                splitLabel: 'Oberkörper · Brust und Schultern',
                durationMin: 57,
                exerciseCount: 1,
                prCount: 2,
                tonnageKg: 500,
              ),
              catalogMap: catalog,
              sessionRepo: FakeSessionRepository([]),
              units: UnitService(),
            ),
          ),
          locale: const Locale('de'),
        ),
      );
      await tester.pumpAndSettle();
      final meta = [
        'Brust und Schultern',
        de.historyExerciseCountShort(1),
        de.plainHistoryDurationMinutes(57),
      ].join(historyMetaSeparator);
      expect(de.historyExerciseCountShort(1), '1\u00a0Übung');
      expect(de.plainHistoryDurationMinutes(57), '57\u00a0Min.');
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: find.text(meta), matching: find.byType(RichText)),
      );
      double lineOf(int offset) => paragraph
          .getOffsetForCaret(TextPosition(offset: offset), Rect.zero)
          .dy;
      expect(
        lineOf(meta.length - 1),
        greaterThan(lineOf(0)),
        reason: 'the line must wrap for this to prove anything',
      );
      // Every no-break space keeps both of its neighbours on one line.
      for (var i = 0; i < meta.length; i++) {
        if (meta[i] != '\u00a0') continue;
        expect(lineOf(i - 1), lineOf(i + 1), reason: 'split at $i of "$meta"');
      }
      expect(tester.takeException(), isNull);
      expectNoSplitWords(tester, within: find.byType(SessionCard));
    });

    testWidgets('the meta line skips the parts a workout lacks', (
      tester,
    ) async {
      await tester.pumpWidget(
        card(
          FakeSessionRepository([]),
          session: row(label: 'Upper A', minutes: null),
        ),
      );
      expect(find.text('Upper A'), findsOneWidget);
      expect(find.text('3\u00a0exercises'), findsOneWidget);
      await tester.pumpWidget(
        card(FakeSessionRepository([]), session: row(label: null)),
      );
      expect(find.text('—'), findsOneWidget);
      expect(
        find.text(
          ['3\u00a0exercises', '40\u00a0min'].join(historyMetaSeparator),
        ),
        findsOneWidget,
      );
    });

    testWidgets('carries the PR mark and count only with PRs', (tester) async {
      final semantics = tester.ensureSemantics();
      final mark = find.byKey(const Key('history-pr-count'));
      await tester.pumpWidget(card(FakeSessionRepository([]), session: row()));
      expect(mark, findsNothing);
      expect(findGlyph(AlkionGlyph.energy), findsNothing);
      await tester.pumpWidget(
        card(FakeSessionRepository([]), session: row(prs: 3)),
      );
      expect(mark, findsOneWidget);
      expect(
        find.descendant(of: mark, matching: findGlyph(AlkionGlyph.energy)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: mark, matching: find.text('3')),
        findsOneWidget,
      );
      // Spoken as words in the row's one node, never a bare "3".
      final header = tester.getSemantics(
        find.byKey(const ValueKey('history-expand-S')),
      );
      expect(header.label, contains(l.historyPrCount(3)));
      semantics.dispose();
    });

    testWidgets('shows no relative age and no coverage text', (tester) async {
      final today = isoDate(DateTime.now());
      for (final evidence in [
        null,
        historyVolumeOf([storedSet('x')]),
        historyVolumeOf([storedSet('80'), storedSet('x')]),
      ]) {
        await tester.pumpWidget(
          card(
            FakeSessionRepository([]),
            session: HistorySessionRow(
              localRevision: 1,
              id: 'S',
              date: today,
              splitLabel: 'Upper A',
              exerciseCount: 1,
              prCount: 0,
              tonnageKg: 500,
              volumeEvidence: evidence,
            ),
          ),
        );
        expect(find.textContaining(localizedDaysAgo(l, today)), findsNothing);
        for (final coverage in [
          l.alkionVolumeNoEvidence,
          l.historyKnownSetsShort(0, 1),
          l.historyKnownSetsShort(1, 2),
        ]) {
          expect(find.textContaining(coverage), findsNothing);
        }
      }
    });

    testWidgets('is flat: no card, clip or border; the press spans the width '
        'and the hairline is inset 16 dp', (tester) async {
      tester.view.physicalSize = const Size(412, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        card(FakeSessionRepository([]), session: row(prs: 1)),
      );
      final within = find.byType(SessionCard);
      for (final type in [WCard, Card, ClipRRect]) {
        expect(
          find.descendant(of: within, matching: find.byType(type)),
          findsNothing,
          reason: '$type',
        );
      }
      for (final box in tester.widgetList<DecoratedBox>(
        find.descendant(of: within, matching: find.byType(DecoratedBox)),
      )) {
        final d = box.decoration;
        if (d is BoxDecoration) {
          expect(d.border, isNull);
          expect(d.borderRadius, isNull);
        }
      }
      final header = find.byKey(const ValueKey('history-expand-S'));
      expect(tester.getRect(header).left, 0);
      expect(tester.getRect(header).right, 412);
      expect(tester.getSize(header).height, greaterThanOrEqualTo(76));
      final style = tester.widget<TextButton>(header).style!;
      expect(style.shape!.resolve({}), const RoundedRectangleBorder());
      final hairline = tester
          .widgetList<ColoredBox>(
            find.descendant(of: within, matching: find.byType(ColoredBox)),
          )
          .where((b) => b.color == tester.element(within).tokens.line)
          .map((b) => tester.getRect(find.byWidget(b)))
          .where((r) => r.height == 1);
      expect(hairline.single.left, 16);
      expect(hairline.single.right, 412 - 16);
    });
  });

  testWidgets('a confirmed Delete removes the session and reports it', (
    tester,
  ) async {
    final repo = FakeSessionRepository([logged(100)]);
    var deletedCalls = 0;
    await tester.pumpWidget(card(repo, onDeleted: () async => deletedCalls++));
    await expand(tester);

    await tester.tap(deleteAction);
    await tester.pumpAndSettle();
    expect(repo.deleted, isEmpty); // nothing before the confirm
    await tester.tap(find.text('Delete')); // the showWConfirm confirm button
    await tester.pumpAndSettle();

    expect(repo.deleted, ['S']);
    expect(repo.deletedRevisions, [1]);
    expect(deletedCalls, 1);
  });

  testWidgets('a refused Delete is shown and reports nothing', (tester) async {
    final repo = FakeSessionRepository([logged(100)])
      ..deleteError = const StoreException('recovery_required');
    var deletedCalls = 0;
    await tester.pumpWidget(card(repo, onDeleted: () async => deletedCalls++));
    await expand(tester);

    await tester.tap(deleteAction);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();

    // A local recovery refusal is explained without exposing a raw error.
    final l = lookupAppLocalizations(const Locale('en'));
    expect(find.text(l.alkionStoreRecoveryTitle), findsOneWidget);
    expect(find.text(l.alkionStoreRecoveryBody), findsOneWidget);
    expect(find.textContaining('recovery_required'), findsNothing);
    expect(repo.deleted, isEmpty);
    expect(deletedCalls, 0);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
  });

  testWidgets('a cancelled Delete keeps the session', (tester) async {
    final repo = FakeSessionRepository([logged(100)]);
    var deletedCalls = 0;
    await tester.pumpWidget(card(repo, onDeleted: () async => deletedCalls++));
    await expand(tester);

    await tester.tap(deleteAction);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(repo.deleted, isEmpty);
    expect(deletedCalls, 0);
  });

  testWidgets('a session with no sets still shows its actions', (tester) async {
    await tester.pumpWidget(
      card(FakeSessionRepository([]), state: SessionResumeState.available),
    );
    await expand(tester);

    expect(resumeAction, findsOneWidget);
    expect(deleteAction, findsOneWidget);
  });

  testWidgets('a new row object reloads the sets without blanking the card', (
    tester,
  ) async {
    final repo = FakeSessionRepository([logged(100)]);
    await tester.pumpWidget(card(repo));
    await expand(tester);
    expect(find.textContaining('100', findRichText: true), findsOneWidget);

    repo.sets = [logged(102.5)];
    await tester.pumpWidget(
      card(repo, session: sessionRow()),
    ); // a NEW row object
    expect(find.byKey(const Key('history-session-loading')), findsNothing);
    await tester.pumpAndSettle();
    expect(repo.loads, 2);
    expect(find.textContaining('102.5', findRichText: true), findsOneWidget);
  });

  testWidgets('the same row object does not reload', (tester) async {
    final repo = FakeSessionRepository([logged(100)]);
    final row = sessionRow();
    await tester.pumpWidget(card(repo, session: row));
    await expand(tester);
    await tester.pumpWidget(
      card(repo, session: row, state: SessionResumeState.available),
    );
    await tester.pumpAndSettle();
    expect(repo.loads, 1);
  });

  for (final (name, load) in [
    ('400-digit', List.filled(400, '9').join()),
    ('Infinity', 'Infinity'),
    ('-Infinity', '-Infinity'),
    ('NaN', 'NaN'),
  ]) {
    testWidgets('an expanded $name top load shows no number and never throws', (
      tester,
    ) async {
      final errors = await recordErrors(() async {
        await tester.pumpWidget(card(FakeSessionRepository([storedSet(load)])));
        await expand(tester);
      });
      expect(
        errors.map((e) => e.exceptionAsString()).toList(),
        isEmpty,
        reason: '$name must not throw',
      );
      for (final shown in ['NaN', 'Infinity', '9223372036854775807']) {
        expect(
          find.textContaining(shown, findRichText: true),
          findsNothing,
          reason: '$name must not show $shown',
        );
      }
      expect(rowTexts(tester), ['— ×5']);
      expect(find.text(l.alkionLoadUnavailable), findsOneWidget);
    });
  }

  testWidgets('a selected set with unavailable reps shows ×— in kg and lb', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final repo = FakeSessionRepository([storedSet('12.5', reps: null)]);
    await tester.pumpWidget(card(repo));
    await expand(tester);
    expect(rowTexts(tester), ['12.5kg ×—']);
    expect(
      find.bySemanticsLabel(RegExp(l.alkionRepsUnavailableLabel)),
      findsOneWidget,
    );
    expect(find.text(l.alkionLoadUnavailable), findsNothing);
    await tester.pumpWidget(card(repo, unit: Unit.lb));
    await tester.pumpAndSettle();
    expect(rowTexts(tester), ['28lb ×—']);
    semantics.dispose();
  });

  testWidgets(
    'a flagged unknown load is shown unavailable, never a lower valid set',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final flagged = storedSet('Infinity');
      final valid = LoggedSet.fromRow({
        ...flagged.rawFields,
        'id': 's2',
        'weight_kg': '100',
        'catalog_top': 0,
        'catalog_pr': 1,
      });
      await tester.pumpWidget(card(FakeSessionRepository([flagged, valid])));
      await expand(tester);
      expect(rowTexts(tester), ['— ×5']);
      // The bolt follows the selected (non-PR) set.
      expect(
        find.descendant(
          of: find.byType(SessionCardBody),
          matching: findGlyph(AlkionGlyph.energy),
        ),
        findsNothing,
      );
      expect(
        find.bySemanticsLabel(RegExp(l.alkionLoadUnavailableLabel)),
        findsOneWidget,
      );
      semantics.dispose();
    },
  );

  // Neither set is flagged, so the bolt follows the exact heaviest qualified
  // load, never Summary's double top (which ranks Infinity first).
  for (final (first, second, bolt) in [
    (('Infinity', 1), ('100', 0), false),
    (('100', 1), ('Infinity', 0), true),
  ]) {
    testWidgets('unflagged [${first.$1} pr=${first.$2}, ${second.$1} '
        'pr=${second.$2}] shows the 100 kg set${bolt ? ' with' : ' without'} '
        'its bolt', (tester) async {
      LoggedSet unflagged(String id, String load, int pr) => LoggedSet.fromRow({
        ...storedSet(load).rawFields,
        'id': id,
        'catalog_top': 0,
        'catalog_pr': pr,
      });
      await tester.pumpWidget(
        card(
          FakeSessionRepository([
            unflagged('a', first.$1, first.$2),
            unflagged('b', second.$1, second.$2),
          ]),
        ),
      );
      await expand(tester);
      expect(rowTexts(tester), ['100kg ×5']);
      expect(
        find.descendant(
          of: find.byType(SessionCardBody),
          matching: findGlyph(AlkionGlyph.energy),
        ),
        bolt ? findsOneWidget : findsNothing,
      );
    });
  }

  test('the coverage line reads History evidence', () {
    HistoryVolumeEvidence? of(List<LoggedSet>? sets) =>
        sets == null ? null : historyVolumeOf(sets);
    final cases = <(List<LoggedSet>?, String?)>[
      // No evidence at all, and none known: said so.
      (null, l.alkionVolumeNoEvidence),
      ([storedSet('NaN'), storedSet('')], l.alkionVolumeNoEvidence),
      // Partial: the known count.
      (
        [storedSet(List.filled(400, '9').join()), storedSet('x')],
        l.historyKnownSetsShort(1, 2),
      ),
      // Full or empty: no line.
      ([storedSet('80')], null),
      ([], null),
    ];
    for (final (sets, line) in cases) {
      expect(historyCoverageLine(l, of(sets)), line, reason: '$sets');
    }
    expect(historyVolumeOf([]).state, HistoryVolumeState.empty);
  });

  testWidgets(
    'Resume, Add exercise, Delete session and the exercise row all meet the 48dp tap target',
    (tester) async {
      await tester.pumpWidget(
        card(
          FakeSessionRepository([logged(100)]),
          state: SessionResumeState.available,
        ),
      );
      await expand(tester);

      for (final action in [resumeAction, addAction, deleteAction]) {
        expect(tester.getSize(action).height, greaterThanOrEqualTo(48));
      }
      final blockRow = find.ancestor(
        of: find.text('Bench'),
        matching: find.byType(GestureDetector),
      );
      expect(tester.getSize(blockRow.first).height, greaterThanOrEqualTo(48));
    },
  );

  LoggedSet gone() => LoggedSet(
    id: 'g1',
    exerciseId: 'removed-exercise-id',
    setNumber: 1,
    weightKg: 60,
    reps: 8,
    isWarmup: false,
    isTopSet: true,
    isPr: false,
  );

  testWidgets('an unknown exercise reads "Deleted exercise", read-only with '
      'no chevron', (tester) async {
    final semantics = tester.ensureSemantics();
    final edited = <ExerciseBlockData>[];
    final blocks = [
      ExerciseBlockData(
        exerciseId: 'removed-exercise-id',
        sets: [gone()],
        topWeight: 60,
        topReps: 8,
        isPr: false,
      ),
      ExerciseBlockData(
        exerciseId: 'bench',
        sets: [logged(100)],
        topWeight: 100,
        topReps: 5,
        isPr: false,
      ),
    ];
    await tester.pumpWidget(
      wrapL10n(
        SessionCardBody(
          blocks: blocks,
          catalogMap: catalog,
          units: UnitService(),
          onEditExercise: edited.add,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Deleted exercise'), findsOneWidget);
    expect(find.text('removed-exercise-id'), findsNothing);
    // Only the known row has a chevron.
    expect(findGlyph(AlkionGlyph.chevronRight), findsOneWidget);
    await tester.tap(find.text('Deleted exercise'));
    await tester.pumpAndSettle();
    expect(edited, isEmpty);
    await tester.tap(find.text('Bench'));
    await tester.pumpAndSettle();
    expect(edited.single.exerciseId, 'bench');
    expect(
      tester
          .getSemantics(find.text('Deleted exercise'))
          .getSemanticsData()
          .flagsCollection
          .isButton,
      isFalse,
    );
    semantics.dispose();
  });

  testWidgets('known rows stay a skeleton until the catalog loads', (
    tester,
  ) async {
    final repo = FakeSessionRepository([logged(100)]);
    await tester.pumpWidget(card(repo, catalogLoaded: false));
    await expand(tester);
    expect(
      find.byKey(const Key('history-session-loading'), skipOffstage: false),
      findsOneWidget,
    );
    expect(find.text('Deleted exercise'), findsNothing);
    expect(find.text('bench'), findsNothing);
    await tester.pumpWidget(card(repo));
    await tester.pumpAndSettle();
    expect(find.text('Bench'), findsOneWidget);
  });

  testWidgets('Add exercise without the exercise catalog shows the '
      'not-included state and writes nothing', (tester) async {
    // The fake has no write methods: any write would throw.
    final repo = FakeSessionRepository([logged(100)]);
    await tester.pumpWidget(card(repo));
    await expand(tester);
    await tester.tap(addAction);
    await tester.pumpAndSettle();
    expect(find.text(l.catalogNotIncludedTitle), findsOneWidget);
    expect(find.text(l.catalogNotIncluded), findsOneWidget);
    // No list of stored exercises and no set editor to add one with.
    expect(find.text('Bench'), findsOneWidget, reason: 'only the card row');
    expect(find.byType(CatalogHistoryEditor), findsNothing);
    await tester.tap(find.text(l.commonOk));
    await tester.pumpAndSettle();
    expect(find.text(l.catalogNotIncludedTitle), findsNothing);
    expect(find.byType(CatalogHistoryEditor), findsNothing);
    expect(tester.takeException(), isNull);
  });

  group('typed rows', () {
    setUpAll(preloadAppFonts);

    LoggedSet typedSet(String id, int number, Map<String, String> values) =>
        LoggedSet(
          id: id,
          exerciseId: 'typed',
          setNumber: number,
          weightKg: 0,
          reps: 0,
          isWarmup: false,
          isTopSet: false,
          isPr: false,
          catalog: CatalogSetEvidence(
            selection: CatalogSelectionEvidence(
              exerciseId: 'typed',
              contextId: 'synthetic-context',
              contextRevision: 1,
              displayLabel: 'Typed sit-up',
              profile: CatalogMeasurementProfileEvidence.forKey(
                'reps_duration_optional_load',
              ),
            ),
            metrics: {
              for (final MapEntry(:key, :value) in values.entries)
                key: CatalogMetricEvidence.fromInput(
                  value,
                  metric: key,
                  unit: CatalogMetricEvidence.defaultUnit(key),
                ),
            },
          ),
        );

    final sets = [
      typedSet('t1', 1, {
        'repetitions': '12',
        'duration': '30',
        'reported_load': '142.5',
      }),
      typedSet('t2', 2, {'repetitions': '15'}),
    ];

    testWidgets('read in the compact form, not the labelled summary', (
      tester,
    ) async {
      await tester.pumpWidget(card(FakeSessionRepository(sets)));
      await expand(tester);
      expect(find.text('142.5 kg × 12 · 30 s'), findsOneWidget);
      expect(find.text('15 reps'), findsOneWidget);
      expect(find.textContaining('Load (kg)'), findsNothing);
      expect(find.textContaining('Repetitions:'), findsNothing);
    });

    testWidgets('a set with no valid metric keeps the dash, in order', (
      tester,
    ) async {
      await tester.pumpWidget(
        card(FakeSessionRepository([...sets, typedSet('t3', 3, {})])),
      );
      await expand(tester);
      final texts = [
        for (final t in tester.widgetList<Text>(
          find.descendant(
            of: find.byType(Wrap).first,
            matching: find.byType(Text),
          ),
        ))
          t.data ?? t.textSpan!.toPlainText(),
      ];
      expect(texts, ['142.5 kg × 12 · 30 s', '15 reps', '—']);
    });

    for (final code in ['en', 'de', 'it']) {
      testWidgets('fit 320dp / 2.0x ($code)', (tester) async {
        tester.view.physicalSize = const Size(320, 1600);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(
              size: Size(320, 1600),
              textScaler: TextScaler.linear(2.0),
            ),
            child: wrapL10n(
              SingleChildScrollView(
                child: SessionCard(
                  session: sessionRow(),
                  catalogMap: catalog,
                  sessionRepo: FakeSessionRepository(sets),
                  units: UnitService(),
                ),
              ),
              locale: Locale(code),
            ),
          ),
        );
        await expand(tester);
        expect(tester.takeException(), isNull);
        final text = find.text('142.5 kg × 12 · 30 s');
        expect(tester.getRect(text).right, lessThanOrEqualTo(320));
        expectNoSplitWords(tester);
      });
    }
  });
}
