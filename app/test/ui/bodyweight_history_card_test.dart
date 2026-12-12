import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/settings/bodyweight_goal.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:alkion/util/dates.dart';
import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/ui/bodyweight_view.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/widgets/line_chart.dart';
import 'package:alkion/widgets/stat_band.dart';

import '../support/l10n_harness.dart';
import '../support/app_fonts.dart';
import '../support/layout_expect.dart';
import '../support/screen_harness.dart';

/// Stored entries (kg) for the card, oldest first.
List<BodyweightEntry> _entries(List<(String, double?)> rows) => [
  for (final (date, kg) in rows)
    BodyweightEntry(date: date, weightKg: kg, id: 'bw-$date', localRevision: 1),
];

final _series = _entries([
  ('2026-09-06', 67.0),
  ('2026-09-18', 67.3), // +0.3
  ('2026-09-24', 66.3), // −1
]);

/// Today for the rows' dates: entries from 2026 read without a year.
final _today = DateTime(2026, 10, 30);

Color _colorOf(WidgetTester tester, String text) =>
    tester.widget<Text>(find.text(text)).style!.color!;

void main() {
  setUpAll(preloadAppFonts);
  testWidgets('deltas are always signed, with a true minus', (tester) async {
    await tester.pumpWidget(
      wrapL10n(
        SingleChildScrollView(
          child: BodyweightHistoryCard(
            today: _today,
            entries: _series,
            unit: Unit.kg,
            goal: BodyweightGoal.maintain,
          ),
        ),
      ),
    );
    expect(find.text('−1'), findsOneWidget);
    expect(find.text('+0.3'), findsOneWidget);
  });

  testWidgets('on cut, a loss is accent and a gain is neutral', (tester) async {
    await tester.pumpWidget(
      wrapL10n(
        SingleChildScrollView(
          child: BodyweightHistoryCard(
            today: _today,
            entries: _series,
            unit: Unit.kg,
            goal: BodyweightGoal.cut,
          ),
        ),
      ),
    );
    final tokens = tester.element(find.byType(BodyweightHistoryCard)).tokens;
    expect(_colorOf(tester, '−1'), tokens.accent);
    expect(_colorOf(tester, '+0.3'), tokens.dim);
  });

  testWidgets('on maintain nothing is coloured', (tester) async {
    await tester.pumpWidget(
      wrapL10n(
        SingleChildScrollView(
          child: BodyweightHistoryCard(
            today: _today,
            entries: _series,
            unit: Unit.kg,
            goal: BodyweightGoal.maintain,
          ),
        ),
      ),
    );
    final tokens = tester.element(find.byType(BodyweightHistoryCard)).tokens;
    expect(_colorOf(tester, '−1'), tokens.dim);
    expect(_colorOf(tester, '+0.3'), tokens.dim);
  });

  testWidgets('the date fits on one line', (tester) async {
    await tester.pumpWidget(
      wrapL10n(
        SingleChildScrollView(
          child: SizedBox(
            width: 360,
            child: BodyweightHistoryCard(
              today: _today,
              entries: _series,
              unit: Unit.kg,
              goal: BodyweightGoal.cut,
            ),
          ),
        ),
      ),
    );
    // One line of 12pt mono, never wrapped (it may ellipsize at large scales).
    final date = find.textContaining('24');
    expect(tester.getSize(date.first).height, lessThan(24));
  });

  testWidgets('a delta that displays as 0 reads "same" and is never coloured', (
    tester,
  ) async {
    final series = _entries([
      ('2026-09-06', 67.00),
      ('2026-09-07', 67.03), // +0.03 → "same"
    ]);
    await tester.pumpWidget(
      wrapL10n(
        SingleChildScrollView(
          child: BodyweightHistoryCard(
            today: _today,
            entries: series,
            unit: Unit.kg,
            goal: BodyweightGoal.bulk,
          ),
        ),
      ),
    );
    final tokens = tester.element(find.byType(BodyweightHistoryCard)).tokens;
    expect(find.text('same'), findsOneWidget);
    expect(_colorOf(tester, 'same'), tokens.dim);
  });

  testWidgets(
    'a delta is taken between the displayed values: 67.04 to 67.06 reads +0.1',
    (tester) async {
      // 67.04 → 67.06 displays 67 → 67.1; the raw +0.02 read "same".
      final series = _entries([('2026-09-06', 67.04), ('2026-09-07', 67.06)]);
      await tester.pumpWidget(
        wrapL10n(
          SingleChildScrollView(
            child: BodyweightHistoryCard(
              today: _today,
              entries: series,
              unit: Unit.kg,
              goal: BodyweightGoal.bulk,
            ),
          ),
        ),
      );
      final tokens = tester.element(find.byType(BodyweightHistoryCard)).tokens;
      expect(find.text('+0.1'), findsOneWidget);
      expect(_colorOf(tester, '+0.1'), tokens.accentText);
    },
  );

  testWidgets(
    'rows that display the same weight read "same", neutral, on bulk',
    (tester) async {
      // 67.06 → 67.14 displays 67.1 → 67.1; the raw +0.08 read "+0.1".
      final series = _entries([('2026-09-06', 67.06), ('2026-09-07', 67.14)]);
      await tester.pumpWidget(
        wrapL10n(
          SingleChildScrollView(
            child: BodyweightHistoryCard(
              today: _today,
              entries: series,
              unit: Unit.kg,
              goal: BodyweightGoal.bulk,
            ),
          ),
        ),
      );
      final tokens = tester.element(find.byType(BodyweightHistoryCard)).tokens;
      expect(find.text('same'), findsOneWidget);
      expect(_colorOf(tester, 'same'), tokens.dim);
    },
  );

  testWidgets(
    'the oldest visible row still shows a delta when older entries exist',
    (tester) async {
      // 26 entries, one per day; the card caps display at 24, newest first, so
      // series[0] and series[1] are dropped and series[2] is the oldest shown
      // (the 24th visible row). Its delta must come from series[1] (+3.5, a
      // value distinct from every other consecutive delta, which is +1).
      final values = [
        0.0,
        2.5,
        6.0,
        for (var i = 3; i < 26; i++) 6.0 + (i - 2),
      ];
      final series = _entries([
        for (var i = 0; i < 26; i++)
          // 2026-08-06 .. 2026-08-31
          ('2026-08-${(6 + i).toString().padLeft(2, '0')}', values[i]),
      ]);
      await tester.pumpWidget(
        wrapL10n(
          SingleChildScrollView(
            child: BodyweightHistoryCard(
              today: _today,
              entries: series,
              unit: Unit.kg,
              goal: BodyweightGoal.maintain,
            ),
          ),
        ),
      );
      expect(find.text('+3.5'), findsOneWidget);
    },
  );
  testWidgets('wide values and signed deltas remain whole at 320dp 2x', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(2)),
        child: wrapL10n(
          Padding(
            padding: const EdgeInsets.all(16),
            child: SingleChildScrollView(
              child: BodyweightHistoryCard(
                today: _today,
                // 1388.8 lb and 1489.9 lb.
                entries: _entries([
                  ('2026-09-06', 1388.8 / UnitService.lbFactor),
                  ('2026-09-07', 1489.9 / UnitService.lbFactor),
                ]),
                unit: Unit.lb,
                goal: BodyweightGoal.maintain,
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('1489.9lb'), findsOneWidget);
    expect(find.text('+101.1'), findsOneWidget);
    expectNoSplitWords(tester, within: find.byType(BodyweightHistoryCard));
    expect(tester.takeException(), isNull);
  });
  testWidgets('stored unavailable measurements are not described as no entries', (
    tester,
  ) async {
    setPhone(tester, width: 412);
    final harness = ScreenHarness();
    addTearDown(harness.close);
    addTearDown(() => harness.unmount(tester));
    await harness.open(
      tester,
      seed: (database) async {
        final values = <String?>[null, '', 'invalid'];
        for (var index = 0; index < values.length; index++) {
          await database.execute(
            'INSERT INTO bodyweight_logs (id, date, weight_kg) VALUES (?, ?, ?)',
            ['unavailable-$index', '2026-10-${10 + index}', values[index]],
          );
        }
      },
    );
    await tester.pumpWidget(
      harness.wrap(Scaffold(body: BodyweightView(now: _today))),
    );
    final l = lookupAppLocalizations(const Locale('en'));
    await settleUntilFound(
      tester,
      find.text(l.bodyweightUnavailable),
      where: 'three unavailable stored measurements',
    );
    expect(find.text(l.bodyweightEmpty), findsNothing);
    expect(find.text(l.bodyweightUnavailable), findsWidgets);
    expect(tester.widget<LineChart>(find.byType(LineChart)).series, isEmpty);
    final stats = tester.widget<StatBand>(find.byType(StatBand)).cells;
    expect(stats.map((stat) => stat.value), everyElement('—'));
    await scrollIntoView(
      tester,
      find.byType(BodyweightView),
      find.text(l.plainHistoryEntries.toUpperCase()),
    );
    expect(find.text(l.bodyweightEmpty), findsNothing);
    // Each is an ordinary row with a formatted date, not loose ISO text.
    final card = find.byType(BodyweightHistoryCard);
    expect(
      find.descendant(of: card, matching: find.text(l.bodyweightUnavailable)),
      findsNWidgets(3),
    );
    expect(
      find.descendant(
        of: card,
        matching: find.text(fmtDate('2026-10-12', 'en', weekday: true)),
      ),
      findsOneWidget,
    );
    expect(find.textContaining('2026-10-12'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  group('plain entries heading and undated note', () {
    Future<void> open(
      WidgetTester tester,
      List<(String, String)> rows,
      Locale locale,
    ) async {
      setPhone(tester, width: 412);
      final harness = ScreenHarness();
      addTearDown(harness.close);
      addTearDown(() => harness.unmount(tester));
      await harness.open(
        tester,
        seed: (database) async {
          for (final (id, date) in rows) {
            await database.execute(
              'INSERT INTO bodyweight_logs (id, date, weight_kg) VALUES (?, ?, ?)',
              [id, date, '70.0'],
            );
          }
        },
      );
      await tester.pumpWidget(
        harness.wrap(
          Scaffold(body: BodyweightView(now: _today)),
          locale: locale,
        ),
      );
      final l = lookupAppLocalizations(locale);
      await settleUntilFound(
        tester,
        find.text(l.bodyweightEntriesCount(rows.length)),
        where: 'the stored entries',
      );
    }

    for (final code in ['en', 'it']) {
      final locale = Locale(code);
      testWidgets('one heading and no note when all are dated ($code)', (
        tester,
      ) async {
        await open(tester, [('a', '2026-10-10'), ('b', '2026-10-11')], locale);
        final l = lookupAppLocalizations(locale);
        expect(find.text(l.plainHistoryEntries.toUpperCase()), findsOneWidget);
        expect(find.text(l.plainHistoryUndatedEntries(1)), findsNothing);
        expect(find.text(l.plainTodayNoDate), findsNothing);
      });

      testWidgets('one undated entry shows the singular note ($code)', (
        tester,
      ) async {
        await open(tester, [('a', '2026-10-10'), ('b', 'not-a-date')], locale);
        final l = lookupAppLocalizations(locale);
        await scrollIntoView(
          tester,
          find.byType(BodyweightView),
          find.text(l.plainHistoryUndatedEntries(1)),
        );
        expect(find.text(l.plainHistoryUndatedEntries(1)), findsOneWidget);
        expect(find.text(l.plainTodayNoDate), findsWidgets);
        expect(find.textContaining('not-a-date'), findsNothing);
      });

      testWidgets('several undated entries show the plural note ($code)', (
        tester,
      ) async {
        await open(tester, [
          ('a', '2026-10-10'),
          ('b', 'bad-1'),
          ('c', 'bad-2'),
        ], locale);
        final l = lookupAppLocalizations(locale);
        await scrollIntoView(
          tester,
          find.byType(BodyweightView),
          find.text(l.plainHistoryUndatedEntries(2)),
        );
        expect(find.text(l.plainHistoryUndatedEntries(2)), findsOneWidget);
        expect(find.text(l.plainHistoryUndatedEntries(1)), findsNothing);
        expect(find.textContaining('bad-1'), findsNothing);
        expect(find.textContaining('bad-2'), findsNothing);
      });
    }
  });

  group('bodyweightMonthBaseline', () {
    final now = DateTime(2026, 10, 30, 18, 45);
    LineChartPoint rec(String date, double value) =>
        (date: date, value: value, reps: 0);

    test('is the earliest entry in the window other than the current one', () {
      final series = [
        rec('2026-09-20', 90),
        rec('2026-10-01', 85),
        rec('2026-10-10', 84),
        rec('2026-10-25', 80),
      ];
      expect(bodyweightMonthBaseline(series, now: now)?.date, '2026-10-01');
    });

    test('the window starts 30 calendar days before now, inclusive', () {
      expect(
        bodyweightMonthBaseline([
          rec('2026-09-29', 90),
          rec('2026-09-30', 88),
          rec('2026-10-25', 80),
        ], now: now)?.date,
        '2026-09-30',
      );
    });

    test('is null with one entry, or with only older entries', () {
      expect(
        bodyweightMonthBaseline([rec('2026-10-25', 80)], now: now),
        isNull,
      );
      expect(
        bodyweightMonthBaseline([
          rec('2026-08-01', 90),
          rec('2026-09-29', 88),
          rec('2026-10-25', 80),
        ], now: now),
        isNull,
      );
      // The current entry itself is never its own baseline, even when it
      // is the only one inside the window.
      expect(
        bodyweightMonthBaseline([
          rec('2026-09-01', 90),
          rec('2026-10-29', 80),
        ], now: now),
        isNull,
      );
    });

    test('ignores entries dated after now and unavailable dates', () {
      expect(
        bodyweightMonthBaseline([
          rec('not-a-date', 70),
          rec('2026-11-02', 75),
          rec('2026-11-03', 80),
        ], now: now),
        isNull,
      );
    });

    test('defaults now to today', () {
      final today = DateTime.now();
      final yesterday = isoDate(today.subtract(const Duration(days: 1)));
      expect(
        bodyweightMonthBaseline([
          rec(yesterday, 81),
          rec(isoDate(today), 80),
        ])?.date,
        yesterday,
      );
    });
  });

  testWidgets('dated rows are 48 dp buttons; undated rows are not', (
    tester,
  ) async {
    final opened = <String?>[];
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      wrapL10n(
        SingleChildScrollView(
          child: BodyweightHistoryCard(
            today: _today,
            entries: _entries([('not-a-date', 80), ('2026-09-24', 66.3)]),
            unit: Unit.kg,
            goal: BodyweightGoal.maintain,
            onEdit: (entry) => opened.add(entry.id),
          ),
        ),
      ),
    );
    final dated = find.ancestor(
      of: find.text(fmtDate('2026-09-24', 'en', weekday: true)),
      matching: find.byType(InkWell),
    );
    expect(dated, findsOneWidget);
    expect(tester.getSize(dated).height, greaterThanOrEqualTo(48));
    expect(
      tester.getSemantics(dated),
      isSemantics(
        isButton: true,
        hasTapAction: true,
        onTapHint: 'Edit entry',
        // Its delta is taken from the previous readable entry.
        label: 'Thu 24 Sep\n66.3kg\n−13.7',
      ),
    );
    final undated = find.text(
      lookupAppLocalizations(const Locale('en')).plainTodayNoDate,
    );
    expect(
      find.ancestor(of: undated, matching: find.byType(InkWell)),
      findsNothing,
    );
    await tester.tap(undated, warnIfMissed: false);
    await tester.tap(dated);
    expect(opened, ['bw-2026-09-24']);
    handle.dispose();
  });

  testWidgets(
    'the section is flat: no card or bordered box, the figures in one band, '
    'entries as edge-to-edge rows between hairlines',
    (tester) async {
      setPhone(tester, width: 412, height: 2400);
      final harness = ScreenHarness();
      addTearDown(harness.close);
      addTearDown(() => harness.unmount(tester));
      await harness.open(
        tester,
        seed: (database) async {
          for (final (date, kg) in const [
            ('2026-10-10', '81.4'),
            ('2026-10-20', '80.9'),
            ('2026-10-25', '80.2'),
          ]) {
            await database.execute(
              'INSERT INTO bodyweight_logs (id, date, weight_kg) '
              'VALUES (?, ?, ?)',
              ['bw-$date', date, kg],
            );
          }
        },
      );
      await tester.pumpWidget(
        harness.wrap(
          Scaffold(body: BodyweightView(now: DateTime(2026, 10, 30))),
        ),
      );
      final l = lookupAppLocalizations(const Locale('en'));
      await settleUntilFound(
        tester,
        find.byType(BodyweightHistoryCard),
        where: 'the stored entries',
      );
      final view = find.byType(BodyweightView);
      bool boxed(Decoration? d) =>
          d is BoxDecoration &&
          (d.borderRadius != null ||
              (d.border is Border &&
                  (d.border! as Border).top != BorderSide.none &&
                  (d.border! as Border).left != BorderSide.none));
      final boxes = find.descendant(
        of: view,
        matching: find.byWidgetPredicate(
          (w) =>
              (w is Container && boxed(w.decoration)) ||
              (w is DecoratedBox && boxed(w.decoration)),
        ),
      );
      expect(boxes, findsNothing);
      expect(find.byType(Card), findsNothing);

      // The figures sit in the one stat band.
      final band = tester.widget<StatBand>(
        find.byKey(const Key('bodyweight-stats')),
      );
      expect(band.cells, hasLength(3));
      expect(find.byKey(const Key('bodyweight-summary')), findsOneWidget);

      // Each dated entry is one button reaching the screen edges, with its
      // content inset, followed by a hairline.
      final card = find.byType(BodyweightHistoryCard);
      final rows = find.descendant(of: card, matching: find.byType(InkWell));
      expect(rows, findsNWidgets(3));
      for (final row in rows.evaluate()) {
        final rect = tester.getRect(find.byWidget(row.widget));
        expect(rect.left, 0);
        expect(rect.width, 412);
        expect(rect.height, greaterThanOrEqualTo(48));
      }
      final date = tester.getRect(
        find.text(fmtDate('2026-10-25', 'en', weekday: true)),
      );
      expect(date.left, 16);
      final lines = find.descendant(
        of: card,
        matching: find.byWidgetPredicate(
          (w) => w is SizedBox && w.height == 1 && w.child is ColoredBox,
        ),
      );
      expect(lines, findsNWidgets(3));
      expect(tester.getRect(lines.first).left, 16);
      expect(tester.getRect(lines.first).right, 412 - 16);
      expect(find.text(l.bodyweightEmpty), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
