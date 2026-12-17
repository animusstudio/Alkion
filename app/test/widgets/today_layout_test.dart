import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:alkion/widgets/fit_label.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/ui/today_stat_tiles.dart';
import 'package:alkion/widgets/stat_band.dart';
import 'package:alkion/widgets/volume_bars.dart';
import 'package:alkion/widgets/week_strip.dart';

import '../support/app_fonts.dart';
import '../support/l10n_harness.dart';
import '../support/layout_expect.dart';

Future<void> _pumpAt(
  WidgetTester tester,
  Widget child, {
  required double width,
  double scale = 1.0,
  double padding = 16,
}) async {
  tester.view.physicalSize = Size(width, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData(
        size: Size(width, 900),
        textScaler: TextScaler.linear(scale),
      ),
      child: wrapL10n(
        SingleChildScrollView(
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: padding),
            child: child,
          ),
        ),
      ),
    ),
  );
  await tester.pump(const Duration(seconds: 1)); // let mount animations land
}

void main() {
  setUpAll(preloadAppFonts);

  testWidgets(
    'seven-day rotation keeps targets and reveals selection without changing it',
    (tester) async {
      final days = [
        for (var i = 0; i < 7; i++)
          (name: 'Day ${i + 1}', weekday: i, isNext: i == 0, done: false),
      ];
      final reports = <int>[];
      var selected = 6;
      late StateSetter rebuild;
      await _pumpAt(
        tester,
        StatefulBuilder(
          builder: (context, setState) {
            rebuild = setState;
            return WeekStrip(
              days: days,
              selectedIndex: selected,
              onSelect: reports.add,
            );
          },
        ),
        width: 320,
        scale: 2,
      );
      await tester.pumpAndSettle();
      for (var i = 0; i < 7; i++) {
        final chip = find.byKey(ValueKey('week-chip-$i'));
        expect(tester.getSize(chip).width, greaterThanOrEqualTo(48));
        expect(tester.getSize(chip).height, greaterThanOrEqualTo(48));
      }
      final last = tester.getRect(find.byKey(const ValueKey('week-chip-6')));
      expect(last.left, greaterThanOrEqualTo(16));
      expect(last.right, lessThanOrEqualTo(304));
      expect(reports, isEmpty);
      rebuild(() => selected = 0);
      await tester.pumpAndSettle();
      final first = tester.getRect(find.byKey(const ValueKey('week-chip-0')));
      expect(first.left, greaterThanOrEqualTo(16));
      expect(first.right, lessThanOrEqualTo(304));
      expect(
        reports,
        isEmpty,
        reason: 'revealing a selected day is not a selection callback',
      );
      await tester.tap(find.byKey(const ValueKey('week-chip-0')));
      expect(reports, [0]);
      expect(tester.takeException(), isNull);
    },
  );

  group('WeekStrip at 320dp and 2.0x', () {
    const days = [
      (
        name: 'Oberkörper Schwerpunkt Brust & Schultern',
        weekday: 0,
        isNext: true,
        done: false,
      ),
      (name: 'Pull', weekday: 2, isNext: false, done: true),
      (name: 'Legs', weekday: 4, isNext: false, done: false),
    ];
    Widget strip() => WeekStrip(days: days, selectedIndex: 0, onSelect: (_) {});

    testWidgets(
      'a long name shrinks a little or ellipsizes, never to a speck',
      (tester) async {
        await _pumpAt(tester, strip(), width: 320, scale: 2.0);
        final rect = tester.getRect(find.text(days[0].name));
        expect(rect.height, greaterThanOrEqualTo(13 * 2.0 * 0.8));
        expect(tester.takeException(), isNull);
        expectNoSplitWords(tester, within: find.byType(WeekStrip));
      },
    );

    testWidgets('NEXT keeps its full line height', (tester) async {
      await _pumpAt(tester, strip(), width: 320, scale: 2.0);
      final next = find.text('NEXT');
      final p = tester.renderObject<RenderParagraph>(next);
      final line = p.getFullHeightForCaret(const TextPosition(offset: 0));
      expect(tester.getSize(next).height, greaterThanOrEqualTo(line - 0.5));
    });
  });

  for (final code in ['en', 'de', 'it', 'es']) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('Today\'s stat band never splits a word or cuts a figure at '
          '320dp ${scale}x ($code)', (tester) async {
        tester.view.physicalSize = const Size(320, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MediaQuery(
            data: MediaQueryData(
              size: const Size(320, 900),
              textScaler: TextScaler.linear(scale),
            ),
            child: wrapL10n(
              SingleChildScrollView(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Builder(
                    builder: (context) {
                      final l = AppLocalizations.of(context);
                      AsyncSnapshot<T> data<T>(T v) =>
                          AsyncSnapshot.withData(ConnectionState.active, v);
                      return StatBand(
                        cells: [
                          StatCell(
                            label: l.todayBodyweight,
                            value: '182.4',
                            unit: 'lb',
                            onTap: () {},
                          ),
                          todaySetsCell(
                            l,
                            thisWeek: data(112),
                            lastWeek: data(127),
                          ),
                          todayPrsCell(
                            l,
                            localeName: code,
                            prs: data(13),
                            recent: data(const [
                              (
                                exerciseId: 'x',
                                weight: 100,
                                reps: 5,
                                date: '2026-09-27',
                              ),
                            ]),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
              locale: Locale(code),
            ),
          ),
        );
        await tester.pump(const Duration(seconds: 1));
        expect(tester.takeException(), isNull);
        expectNoSplitWords(tester, within: find.byType(StatBand));
        for (final value in ['182.4', '112', '13']) {
          expectOneLine(tester, find.text(value));
        }
        final tap = find.descendant(
          of: find.byType(StatBand),
          matching: find.byType(InkWell),
        );
        expect(tester.getSize(tap).height, greaterThanOrEqualTo(48));
        expect(tester.getSize(tap).width, greaterThanOrEqualTo(48));
      });
    }
  }

  testWidgets('volume counts stay whole and names aren’t cut at 2.0x (320dp)', (
    tester,
  ) async {
    await _pumpAt(
      tester,
      const VolumeBars(
        rows: [
          (muscle: 'Shoulders', sets: 12, target: 10),
          (muscle: 'Chest', sets: 4, target: 12),
        ],
      ),
      width: 320,
      scale: 2.0,
      padding: 0,
    );
    expect(tester.takeException(), isNull);
    expectNoSplitWords(tester, within: find.byType(VolumeBars));
    expectOneLine(tester, find.text('12/10'));
    final name = tester.renderObject<RenderFitLabel>(
      find.ancestor(
        of: find.text('Shoulders'),
        matching: find.byType(FitLabel),
      ),
    );
    expect(name.ellipsized, isFalse);
  });
}
