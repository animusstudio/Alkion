import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';
import 'package:alkion/data/exercise_repository.dart'
    show DomainRecovery, projectionFields;
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/domain/evidence.dart' show localBytes;
import 'package:alkion/domain/local_action.dart' show LocalRef, RecordKind;
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/session/session_manager.dart';
import 'package:alkion/session/set_values_editor.dart';
import 'package:alkion/settings/settings_service.dart';
import 'package:alkion/shell/app_shell.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/ui/history_screen.dart';
import 'package:alkion/ui/set_editor_sheet.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:alkion/util/dates.dart';
import 'package:alkion/widgets/fit_label.dart';
import 'package:alkion/theme/alkion_icon.dart';

import '../../support/layout_expect.dart';
import '../domains/best_load_consumers_test.dart'
    show ConsumerHarness, importedBytes, visibility;
import '../domains/local_screen_harness.dart';
import '../../support/stored_rows.dart';

/// The accepted overflow fixture's set rows on a clock-derived in-window day,
/// plus one working set whose reps are unavailable, on its own exercise. Its
/// set number keeps Progress's default target on the fixture's existing tie.
Uint8List historyExtremeBytes(DateTime now) {
  final export =
      jsonDecode(utf8.decode(importedBytes(includeOverflow: true)))
          as Map<String, dynamic>;
  final data = export['data'] as Map<String, dynamic>;
  for (final session in data['sessions'] as List) {
    (session as Map)['date'] = isoDate(now);
  }
  (data['exercises'] as List).add({
    'id': 'reps-null',
    'name': 'Imported reps-null',
    'slug': 'reps-null',
    'muscle_group': 'chest',
    'compound': 0,
    'plate_step_kg': '2.50',
    'is_template': 0,
  });
  (data['sets'] as List).add({
    'id': 'reps-null',
    'session_id': 'old',
    'exercise_id': 'reps-null',
    'set_number': 0,
    'weight_kg': '12.5',
    'reps': null,
    'rir': null,
    'is_warmup': 0,
    'is_top_set': 1,
    'is_pr': 0,
  });
  return Uint8List.fromList(utf8.encode(jsonEncode(export)));
}

/// A small synthetic full export: one exercise per distinct set exercise.
Uint8List exportBytes(
  List<(String, String)> sessions,
  List<Map<String, Object?>> sets,
) => Uint8List.fromList(
  utf8.encode(
    jsonEncode({
      'format': 'reps-export',
      'version': 1,
      'kind': 'full',
      'settings': <String, Object?>{},
      'data': {
        'exercises': [
          for (final id in {for (final s in sets) s['exercise_id']})
            {
              'id': id,
              'name': 'Synthetic $id',
              'slug': id,
              'muscle_group': 'chest',
              'compound': 0,
              'plate_step_kg': '2.50',
              'is_template': 0,
            },
        ],
        'day_templates': [],
        'day_template_items': [],
        'sessions': [
          for (final (id, date) in sessions)
            {'id': id, 'date': date, 'created_at': '${date}T09:00:00Z'},
        ],
        'sets': sets,
        'bodyweight_logs': [],
        'muscle_targets': [],
      },
    }),
  ),
);

Map<String, Object?> setRow(
  String id,
  String session,
  String load, {
  String exercise = 'lift',
  int number = 1,
  int reps = 1,
  int warmup = 0,
}) => {
  'id': id,
  'session_id': session,
  'exercise_id': exercise,
  'set_number': number,
  'weight_kg': load,
  'reps': reps,
  'rir': null,
  'is_warmup': warmup,
  'is_top_set': 0,
  'is_pr': 0,
};

String daysBefore(int days) {
  final now = DateTime.now();
  return isoDate(DateTime(now.year, now.month, now.day - days));
}

/// Fails if any [FitLabel] showing [text] fell back to an ellipsis. With
/// [cardHeader], only the labels in a History card are checked, and each
/// must also render unshrunk across the card rather than its narrow column.
void expectWhole(WidgetTester tester, String text, {bool cardHeader = false}) {
  final label = find.byWidgetPredicate((w) => w is FitLabel && w.text == text);
  final labels = tester.widgetList<FitLabel>(
    cardHeader
        ? find.descendant(of: find.byType(SessionCard), matching: label)
        : label,
  );
  expect(labels, isNotEmpty, reason: text);
  for (final widget in labels) {
    final found = find.byWidget(widget);
    final fit = tester.renderObject<RenderFitLabel>(found);
    expect(fit.ellipsized, isFalse, reason: '"$text" is ellipsized');
    if (cardHeader) {
      expect(fit.appliedScale, 1.0, reason: '"$text" is shrunk');
      final card = tester.getSize(
        find.ancestor(of: found, matching: find.byType(SessionCard)).first,
      );
      // Laid out against the card's full row, not its narrow column.
      expect(
        fit.constraints.maxWidth,
        greaterThan(card.width * 0.85),
        reason: '"$text" is not full width',
      );
    }
  }
}

/// Every reported Flutter error with its stack; `takeException` keeps one.
class ErrorLog {
  final records = <FlutterErrorDetails>[];
  FlutterExceptionHandler? _previous;
  void start() {
    _previous = FlutterError.onError;
    FlutterError.onError = records.add;
  }

  void stop() => FlutterError.onError = _previous;

  String describe() => [
    for (var i = 0; i < records.length; i++)
      '#$i ${records[i].exceptionAsString()}\n'
          'library: ${records[i].library}\n'
          'context: ${records[i].context}\n'
          '${records[i].stack}',
  ].join('\n---\n');

  Future<void> retain(Directory root) async {
    final text = describe();
    // ignore: avoid_print
    print('HISTORY-EXTREME-ERRORS ${records.length}\n$text');
    await File('${root.path}/errors.txt').writeAsString(text, flush: true);
  }
}

/// Seeds the synthetic document's rows as stored records.
Future<void> seedInto(LocalStore db, Uint8List bytes) async {
  await seedStoredRows(db, dataOf(bytes));
}

/// Writes the next stored revision of the set [id] with [changes] (or its
/// tombstone), the way [seedStoredRows] holds the imported rows: no domain
/// action. These rows have no catalog bytes, like the pre-catalog data they
/// stand for, so a History edit of one is refused; what History shows for
/// the changed rows is the subject here.
Future<void> changeStoredSet(
  LocalDatabase db,
  String id, {
  Map<String, Object?> changes = const {},
  bool deleted = false,
}) => db.writeTransaction((tx) async {
  final ref = LocalRef(tx.profileId, RecordKind.workoutSet, id);
  final fields = {...projectionFields((await tx.record(ref))!), ...changes};
  final revision = await tx.writeRevision(
    ref,
    localBytes(fields),
    deleted: deleted,
    layer: 'sourceSelection',
  );
  await tx.putRecord(ref, revision, fields, deleted: deleted);
});

/// Stored ids of [table]; the synthetic row ids are the stored ids.
Future<Map<String, String>> localIds(LocalDatabase db, String table) async => {
  for (final row in await db.getAll('SELECT id FROM $table'))
    row['id'] as String: row['id'] as String,
};

final _en = lookupAppLocalizations(const Locale('en'));

/// The volume tile's explained `—`.
Finder volumeDash(AppLocalizations l) => find.byWidgetPredicate(
  (w) =>
      w is Text &&
      w.data == '—' &&
      w.semanticsLabel == l.alkionVolumeUnavailableLabel,
);

/// History's Volume figure reading [shown] as `fmtVolume` writes it: the
/// number in the value style (its unit set apart, small) and spoken whole.
Finder historyVolume(String shown) => find.byWidgetPredicate(
  (w) =>
      w is Text &&
      w.semanticsLabel == shown &&
      w.data != null &&
      w.data!.isNotEmpty &&
      shown.startsWith(w.data!),
  description: 'History volume $shown',
);

Finder inHistory(Finder finder) =>
    find.descendant(of: find.byType(HistoryScreen), matching: finder);

/// The expanded rows' visible `weight × reps`, in workout order.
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

/// What a summary tile shows, found through its localized caption.
Finder summaryValue(AppLocalizations l, String label, String value) =>
    find.descendant(
      of: find
          .ancestor(
            of: find.text(label.toUpperCase()),
            matching: find.byType(Column),
          )
          .first,
      matching: find.text(value),
    );

/// Mounts the shell with Today visible: History builds offstage.
Future<void> mountShell(WidgetTester tester, ConsumerHarness h) async {
  await tester.pumpWidget(h.wrap(const AppShell()));
  await settleReal(tester, ticks: 12);
  final stack = tester.widget<IndexedStack>(
    find
        .descendant(
          of: find.byType(AppShell),
          matching: find.byType(IndexedStack),
        )
        .first,
  );
  expect(stack.index, 0, reason: 'Today visible, History offstage');
  expect(find.byType(HistoryScreen, skipOffstage: false), findsOneWidget);
}

Future<void> showHistory(WidgetTester tester, ConsumerHarness h) async {
  await mountShell(tester, h);
  await openTab(tester, AlkionGlyph.history);
  await settleUntilFound(tester, find.byType(SessionCard), where: 'History');
}

Future<void> expandFirstCard(WidgetTester tester) async {
  final card = find.byType(SessionCard).first;
  await tester.ensureVisible(card);
  await tester.tap(card, warnIfMissed: false);
  await settleReal(tester, ticks: 15);
  expect(find.byType(SessionCardBody), findsOneWidget);
}

const kgRows = [
  '12.5kg ×—',
  '100kg ×5',
  '— ×5',
  '— ×5',
  '— ×5',
  '— ×5',
  '— ×5',
  '— ×5',
  '-5.25kg ×5',
  '0kg ×5',
];

/// Opens the set editor on the overflow row and its editing card, checks the
/// unavailable line, seed and caption, then closes without an edit.
Future<void> openOverflowEditor(
  WidgetTester tester,
  AppLocalizations l,
  String overflowSet,
  String exerciseName,
) async {
  await tester.ensureVisible(find.text(exerciseName));
  await tester.tap(find.text(exerciseName));
  await settleReal(tester, ticks: 10);
  final sheet = find.byType(SetEditorSheet);
  expect(sheet, findsOneWidget);
  final line = find.byKey(Key('set-line-$overflowSet'));
  final text = tester
      .widgetList<RichText>(
        find.descendant(of: line, matching: find.byType(RichText)),
      )
      .map((r) => r.text.toPlainText(includeSemanticsLabels: false))
      .join(' | ');
  expect(text, contains('—  ×  5'));
  expect(text, isNot(contains('kg')));
  await tester.tap(line);
  await settleReal(tester, ticks: 8);
  expect(
    tester.widget<SetValuesEditor>(find.byType(SetValuesEditor)).weightKg,
    0,
  );
  final ruler = tester.getSemantics(find.byKey(const Key('live-weight')));
  expect(ruler.value, '0');
  expect(
    find.descendant(of: sheet, matching: find.text(l.alkionLoadUnavailable)),
    findsOneWidget,
  );
}

/// Dismisses the sheet's route without an edit, as its barrier does.
Future<void> closeSheet(WidgetTester tester) async {
  Navigator.of(tester.element(find.byType(SetEditorSheet))).pop();
  await settleReal(tester, ticks: 10);
  expect(find.byType(SetEditorSheet), findsNothing);
}

void main() {
  testWidgets(
    'imported extreme History mounts offstage in the shell without any error',
    (tester) async {
      final h = ConsumerHarness();
      final bytes = historyExtremeBytes(DateTime.now());
      await h.open(
        tester,
        seed: (db) async {
          await seedInto(db, bytes);
          await File('${h.root.path}/manifest.json').writeAsString(
            jsonEncode({
              'artifact_sha256': sha256.convert(bytes).toString(),
              'artifact_bytes': bytes.length,
              'source_fixture_sha256': sha256
                  .convert(importedBytes(includeOverflow: true))
                  .toString(),
            }),
            flush: true,
          );
        },
      );
      final errors = ErrorLog()..start();
      var described = '';
      try {
        setPhone(tester, width: 412, height: 1400);
        await mountShell(tester, h);
      } finally {
        errors.stop();
        // Described while mounted: diagnostics of unmounted elements throw.
        described = errors.describe();
        await tester.runAsync(() => errors.retain(h.root));
        await h.unmount(tester);
        await h.close(tester);
      }
      expect(errors.records.length, 0, reason: described);
    },
  );

  testWidgets(
    'a total safe in kg and unsafe in lb is shown, unavailable, then shown',
    (tester) async {
      final h = ConsumerHarness();
      await h.open(
        tester,
        seed: (db) => seedInto(
          db,
          exportBytes(
            [('big', daysBefore(0))],
            [setRow('big', 'big', '5000000000000000')],
          ),
        ),
      );
      try {
        setPhone(tester, width: 412, height: 1400);
        await showHistory(tester, h);
        await expandFirstCard(tester);
        expect(inHistory(historyVolume('5000000000000t')), findsOneWidget);
        expect(rowTexts(tester), ['5000000000000000kg ×1']);
        h.units.setUnit(Unit.lb);
        await settleReal(tester, ticks: 8);
        expect(inHistory(volumeDash(_en)), findsOneWidget);
        expect(
          inHistory(find.text(_en.alkionVolumeOutOfRange('lb'))),
          findsOneWidget,
        );
        expect(
          inHistory(find.text(_en.historyKnownSetsShort(1, 1))),
          findsNothing,
        );
        expect(rowTexts(tester), ['— ×1']);
        h.units.setUnit(Unit.kg);
        await settleReal(tester, ticks: 8);
        expect(inHistory(historyVolume('5000000000000t')), findsOneWidget);
        expect(inHistory(volumeDash(_en)), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await h.unmount(tester);
        await h.close(tester);
      }
    },
  );

  testWidgets(
    'days 27 and 29 back, warm-ups, a deleted set and a deleted session',
    (tester) async {
      final h = ConsumerHarness();
      late Map<String, String> sets, sessions;
      await h.open(
        tester,
        seed: (db) async {
          await seedInto(
            db,
            exportBytes(
              [
                ('in', daysBefore(27)),
                ('out', daysBefore(29)),
                ('gone', daysBefore(1)),
              ],
              [
                setRow('kept', 'in', '10', reps: 3),
                setRow('warm', 'in', '500', number: 2, warmup: 1),
                setRow('dropped', 'in', '300', number: 3),
                setRow('old', 'out', '1000'),
                setRow('later', 'gone', '700'),
              ],
            ),
          );
          sets = await localIds(db, 'sets');
          sessions = await localIds(db, 'sessions');
        },
      );
      try {
        setPhone(tester, width: 412, height: 1400);
        await showHistory(tester, h);
        // 10 × 3 + 300 + 700; the warm-up and day 29 stay out.
        expect(inHistory(historyVolume('1t')), findsOneWidget);
        expect(
          summaryValue(_en, _en.historySummarySessions, '2'),
          findsOneWidget,
        );
        await tester.runAsync(
          () =>
              changeStoredSet(h.localDatabase, sets['dropped']!, deleted: true),
        );
        await settleReal(tester, ticks: 10);
        expect(inHistory(historyVolume('730kg')), findsOneWidget);
        await tester.runAsync(
          () => visibility(h.localDatabase, sessions['gone']!, restore: false),
        );
        await settleReal(tester, ticks: 10);
        expect(inHistory(historyVolume('30kg')), findsOneWidget);
        expect(
          summaryValue(_en, _en.historySummarySessions, '1'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      } finally {
        await h.unmount(tester);
        await h.close(tester);
      }
    },
  );

  testWidgets('full History evidence beyond the display bound is explained '
      'without a known/total line, though the legacy coverage disagrees', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final h = ConsumerHarness();
    final nines = List.filled(400, '9').join();
    await h.open(
      tester,
      seed: (db) => seedInto(
        db,
        exportBytes([('s', daysBefore(0))], [setRow('o', 's', nines, reps: 5)]),
      ),
    );
    try {
      final row = (await tester.runAsync(
        () =>
            SessionRepository.local(h.localDatabase).watchSessionStats().first,
      ))!.single;
      // History: one known set (full); legacy coverage: none known.
      expect((row.volumeEvidence!.known, row.volumeEvidence!.total), (1, 1));
      expect((row.coverage!.known, row.coverage!.total), (0, 1));
      expect(row.coverage!.complete, isFalse);

      setPhone(tester, width: 412, height: 1400);
      await showHistory(tester, h);
      expect(inHistory(volumeDash(_en)), findsOneWidget);
      final tile = tester.getSemantics(
        find.bySemanticsLabel(
          RegExp(
            '(^|\n)${RegExp.escape(_en.alkionVolumeUnavailableLabel)}(\n|\$)',
          ),
        ),
      );
      expect(tile.label, isNot(contains('—')));
      expect(
        inHistory(find.text(_en.alkionVolumeOutOfRange('kg'))),
        findsOneWidget,
      );
      expect(inHistory(find.text(_en.alkionVolumeNoEvidence)), findsNothing);
      // Neither the four-week line nor the card header counts a full set.
      expect(
        inHistory(find.text(_en.historyKnownSetsShort(1, 1))),
        findsNothing,
      );
      expect(
        inHistory(find.text(_en.historyKnownSetsShort(0, 1))),
        findsNothing,
      );
      expect(inHistory(find.textContaining(RegExp(r'\d/\d'))), findsNothing);
      expect(tester.takeException(), isNull);
    } finally {
      await h.unmount(tester);
      await h.close(tester);
      semantics.dispose();
    }
  });

  testWidgets('an infinite legacy tonnage next to valid evidence shows the '
      'evidence', (tester) async {
    final h = ConsumerHarness();
    await h.open(
      tester,
      seed: (db) => seedInto(
        db,
        exportBytes([('s', daysBefore(0))], [setRow('a', 's', '80', reps: 5)]),
      ),
    );
    final database = InfiniteTonnageDatabase(h.database, h.owner);
    try {
      setPhone(tester, width: 412, height: 1400);
      await tester.pumpWidget(
        h.wrap(
          Provider<LocalDatabase>.value(
            value: database,
            child: const Scaffold(body: HistoryScreen()),
          ),
        ),
      );
      await settleUntilFound(
        tester,
        find.byType(SessionCard),
        where: 'History',
      );
      final row = await tester.runAsync(
        () => SessionRepository.local(database).watchSessionStats().first,
      );
      expect(row!.single.tonnageKg, double.infinity);
      expect(historyVolume('400kg'), findsOneWidget);
      expect(volumeDash(_en), findsNothing);
      expect(tester.takeException(), isNull);
    } finally {
      await h.unmount(tester);
      await h.close(tester);
    }
  });

  for (final (locale, width, scale) in [
    ('en', 320.0, 2.0),
    ('de', 320.0, 2.0),
    ('es', 320.0, 2.0),
    ('it', 320.0, 2.0),
    ('en', 412.0, 1.0),
  ]) {
    final l = lookupAppLocalizations(Locale(locale));
    testWidgets('extreme History and its set editor hold at '
        '${width.toInt()}dp ${scale}x in $locale', (tester) async {
      final h = ConsumerHarness();
      late Map<String, String> sets;
      await h.open(
        tester,
        seed: (db) async {
          await seedInto(db, historyExtremeBytes(DateTime.now()));
          sets = await localIds(db, 'sets');
        },
      );
      try {
        setPhone(tester, width: width, textScale: scale);
        await tester.pumpWidget(localized(h, locale, const AppShell()));
        await settleReal(tester, ticks: 12);
        await openTab(tester, AlkionGlyph.history);
        await settleUntilFound(tester, find.byType(SessionCard), where: 'H');
        expect(inHistory(volumeDash(l)), findsOneWidget);
        for (final text in [
          l.alkionVolumeOutOfRange('kg'),
          l.historyKnownSetsShort(5, 11),
        ]) {
          await scrollIntoView(
            tester,
            find.byType(HistoryScreen),
            find.text(text).first,
          );
        }
        holds(tester, 'tile $locale');
        // Every new label wraps or shrinks whole; none hides the count.
        expectWhole(tester, l.alkionVolumeOutOfRange('kg'));
        // Coverage sits under the Volume figure, never on a workout row.
        expectWhole(tester, l.historyKnownSetsShort(5, 11));
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('history-summary-2')),
            matching: find.text(l.historyKnownSetsShort(5, 11)),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byType(SessionCard),
            matching: find.text(l.historyKnownSetsShort(5, 11)),
          ),
          findsNothing,
        );
        await scrollIntoView(
          tester,
          find.byType(HistoryScreen),
          find.byType(SessionCard),
        );
        await expandFirstCard(tester);
        await scrollIntoView(
          tester,
          find.byType(HistoryScreen),
          find.text(l.alkionLoadUnavailable),
        );
        expect(rowTexts(tester), kgRows);
        holds(tester, 'rows $locale');
        expectWhole(tester, l.alkionLoadUnavailable);
        await expectLayoutHoldsWhileScrolling(
          tester,
          find.byType(HistoryScreen),
          'History $locale',
        );
        await scrollIntoView(
          tester,
          find.byType(HistoryScreen),
          find.text('Imported overflow'),
        );
        await openOverflowEditor(
          tester,
          l,
          sets['overflow']!,
          'Imported overflow',
        );
        expect(tester.takeException(), isNull);
        expectNoSplitWords(
          tester,
          within: find.byType(SetEditorSheet),
          where: 'set editor $locale',
        );
        expectWhole(tester, l.alkionLoadUnavailable);
        await closeSheet(tester);
      } finally {
        await h.unmount(tester);
        await h.close(tester);
      }
    });

    testWidgets('the longest safe volume strings fit at '
        '${width.toInt()}dp ${scale}x in $locale', (tester) async {
      final h = ConsumerHarness();
      late String set;
      await h.open(
        tester,
        seed: (db) async {
          await seedInto(
            db,
            exportBytes(
              [('s', daysBefore(0))],
              [setRow('a', 's', '-9007199254740991')],
            ),
          );
          set = (await localIds(db, 'sets'))['a']!;
        },
      );
      try {
        setPhone(tester, width: width, textScale: scale);
        await tester.pumpWidget(localized(h, locale, const AppShell()));
        await settleReal(tester, ticks: 12);
        await openTab(tester, AlkionGlyph.history);
        await settleUntilFound(tester, find.byType(SessionCard), where: 'H');
        for (final (unit, load, shown) in [
          (Unit.kg, '-9007199254740991', '-9007199254740991kg'),
          (Unit.kg, '9007199254740900', '9007199254740.9t'),
          (Unit.lb, '-4085596897510254', '-9007199254740990lb'),
          (Unit.lb, '4085596897510200', '9007199254740.9k lb'),
        ]) {
          if (h.units.unit != unit) {
            h.units.setUnit(unit);
          }
          await tester.runAsync(
            () => changeStoredSet(
              h.localDatabase,
              set,
              changes: {'weight_kg': load},
            ),
          );
          await settleReal(tester, ticks: 10);
          expect(
            inHistory(historyVolume(shown)),
            findsOneWidget,
            reason: shown,
          );
          // The number and its unit both stay on the screen.
          final number = tester.widget<Text>(inHistory(historyVolume(shown)));
          final unitText = find.descendant(
            of: find.byKey(const ValueKey('history-summary-2')),
            matching: find.text(shown.substring(number.data!.length)),
          );
          for (final part in [inHistory(historyVolume(shown)), unitText]) {
            expect(
              tester.getRect(part).right,
              lessThanOrEqualTo(width),
              reason: shown,
            );
          }
          holds(tester, '$shown $locale');
        }
      } finally {
        await h.unmount(tester);
        await h.close(tester);
      }
    });
  }
}

/// [home] in [locale] over the harness providers, as [ConsumerHarness.wrap]
/// builds them: the app's own locale, so pushed sheets use it too.
Widget localized(ConsumerHarness h, String locale, Widget home) =>
    MultiProvider(
      providers: [
        Provider<LocalDatabase>.value(value: h.localDatabase),
        Provider<DomainRecovery>.value(
          value: DomainRecovery(h.database.recover),
        ),
        ChangeNotifierProvider<UnitService>.value(value: h.units),
        ChangeNotifierProvider<SettingsService>.value(value: h.settings),
        ChangeNotifierProvider<SessionManager>.value(value: h.manager),
      ],
      child: MaterialApp(
        theme: buildTheme(Brightness.dark, accents[0]),
        locale: Locale(locale),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: home,
      ),
    );

/// No exception so far, and no word split on History or an open sheet.
void holds(WidgetTester tester, String where) {
  final error = tester.takeException();
  if (error != null) fail('$where: ${error.toString().split('\n').first}');
  expectNoSplitWords(tester, within: find.byType(HistoryScreen), where: where);
}

/// Returns the legacy `tonnage` column as Infinity on the History stats
/// watch; every other value, including the evidence rows, comes from the
/// actual imported store.
class InfiniteTonnageDatabase extends RealZoneDatabase {
  InfiniteTonnageDatabase(super.database, super.zone);
  @override
  Stream<List<Map<String, dynamic>>> watch(
    String sql, {
    List<Object?> parameters = const [],
  }) {
    final source = super.watch(sql, parameters: parameters);
    if (!sql.startsWith('SELECT se.id, se.revision')) return source;
    return source.map(
      (rows) => [
        for (final row in rows) {...row, 'tonnage': double.infinity},
      ],
    );
  }
}
