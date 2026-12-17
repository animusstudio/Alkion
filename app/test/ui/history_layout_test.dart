import 'dart:async';

import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/ui/history_screen.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:alkion/util/dates.dart';
import 'package:alkion/widgets/fit_label.dart';
import 'package:alkion/widgets/stat_band.dart';

import '../support/app_fonts.dart';
import '../support/l10n_harness.dart';
import '../support/layout_expect.dart';
import '../support/pump_until.dart';
import '../support/screen_harness.dart';
import '../support/stored_rows.dart';
import '../alkion/workflows/history_extreme_shell_test.dart'
    show daysBefore, expectWhole, exportBytes, historyVolume, setRow;

class _NoSets implements SessionRepository {
  @override
  Future<List<LoggedSet>> setsForSession(String sessionId) =>
      Future.value(const []);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The summary row's semantics node speaks the unavailable volume as words:
/// the tile's `—` is never read out.
void expectSpokenUnavailable(WidgetTester tester, AppLocalizations l) {
  final node = tester.getSemantics(
    find.bySemanticsLabel(
      RegExp('(^|\n)${RegExp.escape(l.alkionVolumeUnavailableLabel)}(\n|\$)'),
    ),
  );
  expect(node.label.split('\n'), contains(l.alkionVolumeUnavailableLabel));
  expect(node.label, isNot(contains('—')));
}

/// The volume section reads as one node: the spoken unavailable volume and its
/// label, never the `—`.
void expectVolumeSectionSpeaksUnavailable(
  WidgetTester tester,
  AppLocalizations l,
) {
  final node = tester.getSemantics(
    find.byKey(const ValueKey('history-summary-2')),
  );
  expect(node.label, contains(l.alkionVolumeUnavailableLabel));
  expect(node.label, contains(l.historySummaryVolume.toUpperCase()));
  expect(node.label, isNot(contains('—')));
}

/// The volume tile's `—`, whose spoken label is [l]'s unavailable volume.
Finder volumeDash(AppLocalizations l) => find.byWidgetPredicate(
  (w) =>
      w is Text &&
      w.data == '—' &&
      w.semanticsLabel == l.alkionVolumeUnavailableLabel,
);

/// [text] shown under the Volume figure.
Finder volumeDetail(String text) => find.descendant(
  of: find.byKey(const ValueKey('history-summary-2')),
  matching: find.text(text),
);

void main() {
  setUpAll(() async {
    await initializeDateFormatting();
    await preloadAppFonts();
  });

  testWidgets('a session card holds at 320dp and 2.0x (PR badge, long name)', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final yesterday = isoDate(DateTime.now().subtract(const Duration(days: 1)));
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(
          size: Size(320, 900),
          textScaler: TextScaler.linear(2.0),
        ),
        child: wrapL10n(
          SingleChildScrollView(
            child: SessionCard(
              session: HistorySessionRow(
                id: 'S',
                date: yesterday,
                splitLabel: 'Oberkörper Schwerpunkt Brust & Schultern · Brust',
                durationMin: 71,
                exerciseCount: 4,
                prCount: 1,
                tonnageKg: 5000,
              ),
              catalogMap: const {},
              sessionRepo: _NoSets(),
              units: UnitService(),
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expectNoSplitWords(tester, within: find.byType(SessionCard));
  });

  group('HistoryScreen', () {
    final harness = ScreenHarness();
    tearDown(harness.close);

    testWidgets('week header, cards and 4-week summary hold at 320dp, 2.0x', (
      tester,
    ) async {
      await harness.open(tester);
      setPhone(tester, width: 320, textScale: 2.0);
      await tester.pumpWidget(
        harness.wrap(const Scaffold(body: HistoryScreen())),
      );
      await pumpUntilFound(tester, find.byType(SessionCard));
      await settleReal(tester, ticks: 5);
      expectLayoutHolds(tester, 'History 320dp 2.0x');
      await harness.unmount(tester);
    });

    testWidgets('an expanded card keeps its footer actions inside it at 320dp, '
        '2.0x in Italian', (tester) async {
      await harness.open(tester);
      setPhone(tester, width: 320, textScale: 2.0);
      await tester.pumpWidget(
        harness.wrap(
          const Scaffold(body: HistoryScreen()),
          locale: const Locale('it'),
        ),
      );
      await pumpUntilFound(tester, find.byType(SessionCard));
      await settleReal(tester, ticks: 5);
      final card = find.byType(SessionCard).first;
      await tester.ensureVisible(card);
      await tester.tap(card, warnIfMissed: false);
      await settleReal(tester, ticks: 15);
      final delete = find.text('Elimina allenamento');
      await scrollIntoView(tester, find.byType(HistoryScreen), delete);
      expect(tester.takeException(), isNull);
      for (final label in [find.text('Aggiungi esercizio'), delete]) {
        expectOneLine(tester, label);
        expect(
          tester.getRect(label).right,
          lessThanOrEqualTo(tester.getRect(card).right + 0.01),
        );
      }
      await expectLayoutHoldsWhileScrolling(
        tester,
        find.byType(HistoryScreen),
        'History expanded 320dp 2.0x it',
      );
      await harness.unmount(tester);
    });
  });
  group('HistoryScreen 4-week band', () {
    final harness = ScreenHarness();
    tearDown(harness.close);

    final band = find.byKey(const ValueKey('history-summary-band'));
    final sections = [
      for (var i = 0; i < 3; i++) find.byKey(ValueKey('history-summary-$i')),
    ];

    for (final dark in [true, false]) {
      for (final locale in ['en', 'de', 'es', 'it']) {
        for (final width in [320.0, 412.0]) {
          for (final scale in [1.0, 2.0]) {
            final name =
                '${dark ? 'dark' : 'light'} $locale ${width.toInt()}dp '
                '${scale}x';
            testWidgets('is a flat band of equal sections: $name', (
              tester,
            ) async {
              await harness.open(tester);
              setPhone(tester, width: width, textScale: scale);
              final brightness = dark ? Brightness.dark : Brightness.light;
              await tester.pumpWidget(
                harness.wrap(
                  Theme(
                    data: buildTheme(brightness, accents[0]),
                    child: const Scaffold(body: HistoryScreen()),
                  ),
                  locale: Locale(locale),
                ),
              );
              await pumpUntilFound(tester, band);
              await settleReal(tester, ticks: 5);
              expectLayoutHolds(tester, 'band $name');

              final rects = [for (final s in sections) tester.getRect(s)];
              final stacked = rects[1].top > rects[0].top + 1;
              // The list pads 16 dp each side.
              expect(tester.getSize(band).width, width - 32, reason: name);
              // A normal phone at 1x always has room for the row.
              if (width == 412 && scale == 1.0) {
                expect(stacked, isFalse, reason: 'row expected: $name');
              }
              for (final r in rects.skip(1)) {
                expect(r.width, closeTo(rects.first.width, 0.01), reason: name);
              }
              if (stacked) {
                expect(rects[1].top, greaterThan(rects[0].bottom - 0.01));
                expect(rects[2].top, greaterThan(rects[1].bottom - 0.01));
              } else {
                // The row reserves its lines: equal heights in every locale.
                for (final r in rects.skip(1)) {
                  expect(
                    r.height,
                    closeTo(rects.first.height, 0.01),
                    reason: name,
                  );
                }
                expect(rects[1].left, greaterThan(rects[0].right - 0.01));
                expect(rects[2].left, greaterThan(rects[1].right - 0.01));
                expect(rects[1].top, closeTo(rects[0].top, 0.01));
              }

              // The period is named once, above the band, not in its labels.
              final l = lookupAppLocalizations(Locale(locale));
              final period = l.historySummaryPeriod.toUpperCase();
              expect(find.text(period), findsOneWidget, reason: name);
              expect(
                tester.getRect(find.text(period)).bottom,
                lessThanOrEqualTo(tester.getRect(band).top),
                reason: name,
              );
              expect(
                find.descendant(
                  of: band,
                  matching: find.textContaining(
                    RegExp(RegExp.escape(period), caseSensitive: false),
                  ),
                ),
                findsNothing,
                reason: name,
              );

              // The band's own hairlines: 1 px tokens.line above and below
              // only, no fill, radius, shadow or shape.
              final tokens = tester.element(band).tokens;
              final frame = find
                  .descendant(of: band, matching: find.byType(DecoratedBox))
                  .first;
              final own =
                  tester.widget<DecoratedBox>(frame).decoration
                      as BoxDecoration;
              final border = own.border as Border;
              for (final side in [border.top, border.bottom]) {
                expect(side.color, tokens.line, reason: name);
                expect(side.width, 1, reason: name);
                expect(side.style, BorderStyle.solid, reason: name);
              }
              expect(border.left, BorderSide.none, reason: name);
              expect(border.right, BorderSide.none, reason: name);
              expect(own.borderRadius, isNull, reason: name);
              expect(own.color, isNull, reason: name);
              expect(own.boxShadow, isNull, reason: name);
              expect(own.shape, BoxShape.rectangle, reason: name);

              // No card anywhere inside the band.
              final decorations = tester.widgetList<DecoratedBox>(
                find.descendant(of: frame, matching: find.byType(DecoratedBox)),
              );
              for (final d in decorations) {
                final deco = d.decoration as BoxDecoration;
                expect(deco.borderRadius, isNull, reason: name);
                expect(deco.color, isNull, reason: name);
                expect(deco.boxShadow, isNull, reason: name);
                expect(deco.shape, BoxShape.rectangle, reason: name);
              }
              for (final type in [ClipRRect, Material, Card, PhysicalModel]) {
                expect(
                  find.descendant(of: band, matching: find.byType(type)),
                  findsNothing,
                  reason: '$type in $name',
                );
              }
              final rules = tester.widgetList<ColoredBox>(
                find.descendant(of: band, matching: find.byType(ColoredBox)),
              );
              expect(rules.length, 2, reason: name);
              for (final rule in rules) {
                expect(rule.color, tokens.line, reason: name);
              }

              // Legible: nothing ellipsized, no value shrunk below 18 sp (row)
              // or 16 sp (stacked).
              // RichText, not Text: a value with a spoken label sits inside
              // a Semantics render object.
              final texts = find.descendant(
                of: band,
                matching: find.byType(RichText),
              );
              expect(texts, findsWidgets);
              for (final element in texts.evaluate()) {
                final paragraph = element.renderObject! as RenderParagraph;
                final data = (element.widget as RichText).text.toPlainText();
                expect(
                  paragraph.didExceedMaxLines,
                  isFalse,
                  reason: '$data $name',
                );
              }
              final values = find.descendant(
                of: band,
                matching: find.byWidgetPredicate(
                  (w) => w is Text && w.style?.fontSize == 22,
                ),
              );
              expect(values, findsNWidgets(3), reason: name);
              for (final value in values.evaluate()) {
                final box = value.renderObject! as RenderBox;
                final shrink =
                    tester.getRect(find.byWidget(value.widget)).width /
                    box.size.width;
                expect(
                  22 * scale * shrink,
                  greaterThanOrEqualTo(stacked ? 16 : 18),
                  reason: '${(value.widget as Text).data} $name',
                );
              }
              await harness.unmount(tester);
            });
          }
        }
      }
    }

    testWidgets('each section reads as one node: value and label', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await harness.open(tester);
      setPhone(tester, width: 412);
      await tester.pumpWidget(
        harness.wrap(const Scaffold(body: HistoryScreen())),
      );
      await pumpUntilFound(tester, band);
      await settleReal(tester, ticks: 5);
      final l = lookupAppLocalizations(const Locale('en'));
      final labels = [
        l.historySummarySessions,
        l.historySummaryPrs,
        l.historySummaryVolume,
      ];
      for (var i = 0; i < 3; i++) {
        final node = tester.getSemantics(sections[i]);
        expect(node.label, contains(labels[i].toUpperCase()));
        // The value is part of the same node.
        final value = tester.widget<Text>(
          find.descendant(
            of: sections[i],
            matching: find.byWidgetPredicate(
              (w) => w is Text && w.style?.fontSize == 22,
            ),
          ),
        );
        expect(node.label, contains(value.semanticsLabel ?? value.data!));
      }
      semantics.dispose();
      await harness.unmount(tester);
    });
  });

  group('HistoryScreen volume states', () {
    final harness = ScreenHarness();
    tearDown(harness.close);

    Future<void> mount(
      WidgetTester tester,
      String locale, {
      List<Map<String, Object?>>? sets,
      List<HistorySessionRow>? rows,
    }) async {
      await harness.open(
        tester,
        seed: (db) async {
          if (sets == null) return;
          // Sets without catalog bytes, on purpose: History's volume over
          // sets without catalog evidence (their stored `weight_kg` text).
          await seedStoredRows(
            db.store,
            dataOf(exportBytes([('s', daysBefore(0))], sets)),
          );
        },
      );
      setPhone(tester, width: 320, textScale: 2.0);
      await tester.pumpWidget(
        harness.wrap(
          Scaffold(
            body: HistoryScreen(
              sessions: rows == null ? null : Stream.value(rows),
            ),
          ),
          locale: Locale(locale),
        ),
      );
      await pumpUntilFound(tester, find.byType(SessionCard));
      await settleReal(tester, ticks: 5);
    }

    for (final locale in ['en', 'de', 'es', 'it']) {
      final l = lookupAppLocalizations(Locale(locale));

      testWidgets('no known evidence: an explained, spoken dash and 0/N in '
          '$locale at 320dp 2.0x', (tester) async {
        final semantics = tester.ensureSemantics();
        await mount(
          tester,
          locale,
          sets: [
            setRow('a', 's', '9999oops', reps: 5),
            setRow('b', 's', '', number: 2, reps: 5),
          ],
        );
        expect(volumeDash(l), findsOneWidget);
        expectSpokenUnavailable(tester, l);
        expectVolumeSectionSpeaksUnavailable(tester, l);
        expect(find.textContaining('0kg'), findsNothing);
        // Under the Volume figure only, never on the row.
        expect(volumeDetail(l.alkionVolumeNoEvidence), findsOneWidget);
        expect(find.text(l.alkionVolumeNoEvidence), findsOneWidget);
        expect(find.text(l.historyKnownSetsShort(0, 2)), findsNothing);
        expectWhole(tester, l.alkionVolumeNoEvidence);
        expectLayoutHolds(tester, 'none $locale');
        semantics.dispose();
        await harness.unmount(tester);
      });

      testWidgets('partial coverage names the known sets under Volume only, '
          'in $locale', (tester) async {
        await mount(
          tester,
          locale,
          sets: [
            setRow('a', 's', '80', reps: 5),
            setRow('b', 's', '9999oops', number: 2, reps: 5),
          ],
        );
        expect(historyVolume('400kg'), findsOneWidget);
        expect(volumeDetail(l.historyKnownSetsShort(1, 2)), findsOneWidget);
        expect(find.text(l.historyKnownSetsShort(1, 2)), findsOneWidget);
        expect(find.text(l.alkionVolumeNoEvidence), findsNothing);
        expectWhole(tester, l.historyKnownSetsShort(1, 2));
        expectLayoutHolds(tester, 'partial $locale');
        await harness.unmount(tester);
      });

      testWidgets('full coverage shows no coverage line in $locale', (
        tester,
      ) async {
        await mount(tester, locale, sets: [setRow('a', 's', '80', reps: 5)]);
        expect(historyVolume('400kg'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('history-summary-2')),
            matching: find.byType(FitLabel),
          ),
          findsOneWidget,
          reason: 'the label only, no detail',
        );
        expect(find.text(l.alkionVolumeNoEvidence), findsNothing);
        expect(find.text(l.historyKnownSetsShort(1, 1)), findsNothing);
        await harness.unmount(tester);
      });

      testWidgets('a row without evidence leaves the window unavailable, '
          'never its tonnage or zero, in $locale', (tester) async {
        final semantics = tester.ensureSemantics();
        await mount(
          tester,
          locale,
          rows: [
            HistorySessionRow(
              id: 'bare',
              localRevision: 1,
              date: daysBefore(0),
              exerciseCount: 1,
              prCount: 0,
              tonnageKg: 500,
            ),
            HistorySessionRow(
              id: 'known',
              localRevision: 1,
              date: daysBefore(1),
              exerciseCount: 1,
              prCount: 0,
              tonnageKg: 400,
              volumeEvidence: historyVolumeOf([
                const LoggedSet(
                  id: 'k',
                  exerciseId: 'e',
                  setNumber: 1,
                  weightKg: 80,
                  reps: 5,
                  isWarmup: false,
                  isTopSet: true,
                  isPr: false,
                ),
              ]),
            ),
          ],
        );
        expect(volumeDash(l), findsOneWidget);
        expectSpokenUnavailable(tester, l);
        expectVolumeSectionSpeaksUnavailable(tester, l);
        for (final legacy in ['500kg', '400kg', '900kg', '0kg']) {
          expect(find.text(legacy), findsNothing, reason: legacy);
        }
        // Only the Volume figure explains; the count is unknown.
        expect(volumeDetail(l.alkionVolumeNoEvidence), findsOneWidget);
        expect(find.text(l.alkionVolumeNoEvidence), findsOneWidget);
        expect(find.textContaining(RegExp(r'\d/\d')), findsNothing);
        expectWhole(tester, l.alkionVolumeNoEvidence);
        expectLayoutHolds(tester, 'bare $locale');
        semantics.dispose();
        await harness.unmount(tester);
      });

      testWidgets('an empty window shows 0kg and 0lb, unexplained, in '
          '$locale', (tester) async {
        await mount(tester, locale, sets: [setRow('w', 's', '60', warmup: 1)]);
        expect(historyVolume('0kg'), findsOneWidget);
        expect(volumeDash(l), findsNothing);
        expect(find.text(l.alkionVolumeNoEvidence), findsNothing);
        expect(find.textContaining(RegExp(r'\d/\d')), findsNothing);
        harness.units.setUnit(Unit.lb);
        await settleReal(tester, ticks: 5);
        expect(historyVolume('0lb'), findsOneWidget);
        expect(volumeDash(l), findsNothing);
        expectLayoutHolds(tester, 'empty $locale');
        await harness.unmount(tester);
      });
    }

    testWidgets('while the workouts load, every figure is a dash, never a '
        'zero, covered by the reveal that alone says it is loading', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final l = lookupAppLocalizations(const Locale('en'));
      await harness.open(tester);
      setPhone(tester, width: 412);
      final never = StreamController<List<HistorySessionRow>>();
      addTearDown(never.close);
      await tester.pumpWidget(
        harness.wrap(Scaffold(body: HistoryScreen(sessions: never.stream))),
      );
      await settleReal(tester, ticks: 5);
      for (var i = 0; i < 3; i++) {
        final cell = find.byKey(ValueKey('history-summary-$i'));
        expect(
          find.descendant(of: cell, matching: find.text('—')),
          findsOneWidget,
        );
      }
      // The covered summary is not announced; the reveal's label is.
      expect(find.bySemanticsLabel(RegExp(l.todayStatLoading)), findsOneWidget);
      for (final zero in ['0', '0kg']) {
        expect(find.text(zero), findsNothing, reason: zero);
      }
      // The header's count is unread too: empty, never "0 workouts".
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('history-sessions-logged')))
            .data,
        isEmpty,
      );
      expect(find.text(l.historySessionsLogged(0)), findsNothing);
      expect(find.text(l.historyEmpty), findsNothing);
      expect(find.text(l.alkionVolumeNoEvidence), findsNothing);
      expect(
        find.byKey(const ValueKey('history-summary-unavailable')),
        findsNothing,
      );
      semantics.dispose();
      await harness.unmount(tester);
    });

    testWidgets('a failed read shows and speaks every figure as not loaded, '
        'never loading or zero', (tester) async {
      final semantics = tester.ensureSemantics();
      final l = lookupAppLocalizations(const Locale('en'));
      await harness.open(tester);
      setPhone(tester, width: 412);
      await tester.pumpWidget(
        harness.wrap(
          Scaffold(
            body: HistoryScreen(
              sessions: Stream<List<HistorySessionRow>>.error(
                StateError('synthetic read failure'),
              ),
            ),
          ),
        ),
      );
      await settleReal(tester, ticks: 5);
      for (var i = 0; i < 3; i++) {
        final cell = find.byKey(ValueKey('history-summary-$i'));
        expect(
          find.descendant(of: cell, matching: find.text('—')),
          findsOneWidget,
        );
        final spoken = tester.getSemantics(cell).label;
        expect(spoken, contains(l.plainTodayCouldntLoad));
        expect(spoken, isNot(contains(l.todayStatLoading)));
        expect(spoken, isNot(contains('—')));
      }
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('history-summary-unavailable')),
          matching: find.text(l.plainTodayCouldntLoad),
        ),
        findsOneWidget,
      );
      for (final zero in ['0', '0kg']) {
        expect(find.text(zero), findsNothing, reason: zero);
      }
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('history-sessions-logged')))
            .data,
        isEmpty,
      );
      expect(find.text(l.historyEmpty), findsNothing);
      expect(find.text(l.alkionVolumeNoEvidence), findsNothing);
      expect(find.textContaining('synthetic read failure'), findsNothing);
      expectLayoutHolds(tester, 'failed read');
      semantics.dispose();
      await harness.unmount(tester);
    });

    testWidgets('the volume number and its unit are set apart, spoken whole', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await harness.open(tester);
      setPhone(tester, width: 412);
      await tester.pumpWidget(
        harness.wrap(const Scaffold(body: HistoryScreen())),
      );
      await pumpUntilFound(tester, find.byType(SessionCard));
      await settleReal(tester, ticks: 5);
      final cell = find.byKey(const ValueKey('history-summary-2'));
      final number = tester.widget<Text>(historyVolume('5.9t'));
      expect(number.data, '5.9');
      final tokens = tester.element(cell).tokens;
      expect(number.style?.fontSize, StatBand.valueStyle(tokens).fontSize);
      final unit = tester.widget<Text>(
        find.descendant(of: cell, matching: find.text('t')),
      );
      expect(unit.style?.fontSize, StatBand.unitStyle(tokens).fontSize);
      expect(unit.style?.color, tokens.dim);
      expect(tester.getSemantics(cell).label, contains('5.9t'));
      semantics.dispose();
      await harness.unmount(tester);
    });
  });
}
