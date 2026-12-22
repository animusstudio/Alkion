import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/ui/body_figure.dart';
import 'package:alkion/ui/character_body.dart';
import 'package:alkion/widgets/dot_chart.dart';
import 'package:alkion/widgets/fit_label.dart';
import 'package:alkion/widgets/split_card.dart';

import '../support/app_fonts.dart';
import '../support/l10n_harness.dart';
import '../support/layout_expect.dart';
import '../ui/body_region_workload.dart';

const _nextName = 'Oberkörper Schwerpunkt Brust & Schultern';
const _longName = 'Beine und Gesäß mit Schwerpunkt Hinterseite';

/// Four regions, the longest names among them.
final _workload = regionWorkload({
  'hamstrings': 12,
  'quads': 9,
  'shoulders': 4,
  'forearms': 2,
});

final _days = [
  (
    day: DayTemplate(
      id: 'd1',
      name: _nextName,
      focus: 'Brust · Schultern · Trizeps · Vorderer Delta',
      scheduledWeekday: 0,
      position: 0,
      slots: const [],
    ),
    exerciseCount: 4,
    workload: _workload,
  ),
  (
    day: DayTemplate(
      id: 'd3',
      name: _longName,
      focus: null,
      scheduledWeekday: null,
      position: 1,
      slots: const [],
    ),
    exerciseCount: 1,
    workload: _workload,
  ),
];

Future<void> _pump(
  WidgetTester tester, {
  required int page,
  required double width,
  double scale = 1.0,
  Locale locale = const Locale('en'),
  bool customOnly = false,
  Brightness brightness = Brightness.dark,
  List<SplitDayEntry>? days,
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
          child: Theme(
            data: buildTheme(brightness, accents[0]),
            child: SplitCard(
              days: days ?? (customOnly ? const [] : _days),
              nextIndex: 0,
              selectedIndex: page,
              onStart: (_) {},
            ),
          ),
        ),
        locale: locale,
      ),
    ),
  );
  await tester.pump();
}

/// The figure's box never meets a text or a bar of the shown page.
void _expectFigureClear(WidgetTester tester) {
  final figure = tester.getRect(find.byType(BodyFigure));
  final screen = Offset.zero & tester.view.physicalSize;
  var checked = 0;
  for (final type in [FitLabel, Text, DotBar]) {
    for (final element
        in find
            .descendant(
              of: find.byType(HeroLayout),
              matching: find.byType(type),
            )
            .evaluate()) {
      if (find
          .descendant(
            of: find.byType(BodyFigure),
            matching: find.byWidget(element.widget),
          )
          .evaluate()
          .isNotEmpty) {
        continue;
      }
      final box = element.renderObject! as RenderBox;
      final rect = box.localToGlobal(Offset.zero) & box.size;
      if (!rect.overlaps(Rect.fromLTRB(0, 0, screen.width, 1e6))) continue;
      expect(rect.overlaps(figure), isFalse, reason: '${element.widget}');
      checked++;
    }
  }
  expect(checked, greaterThan(0));
}

/// No label of the shown page is cut.
void _expectNothingCut(WidgetTester tester, String where) {
  final screen = tester.view.physicalSize.width;
  var checked = 0;
  for (final element
      in find
          .descendant(
            of: find.byType(HeroLayout),
            matching: find.byType(FitLabel),
          )
          .evaluate()) {
    final label = tester.renderObject<RenderFitLabel>(
      find.descendant(
        of: find.byElementPredicate((e) => e == element),
        matching: find.byWidgetPredicate(
          (w) => w.runtimeType.toString() == '_FitScope',
        ),
      ),
    );
    if (label.localToGlobal(Offset.zero).dx >= screen) continue;
    final text = (element.widget as FitLabel).text;
    expect(label.ellipsized, isFalse, reason: '"$text" at $where');
    checked++;
  }
  expect(checked, greaterThan(0));
}

void main() {
  setUpAll(preloadAppFonts);

  testWidgets('a fling beside the body changes the day and a drag on it turns '
      'the figure', (tester) async {
    await _pump(tester, page: 0, width: 412);
    double? page() =>
        tester.widget<PageView>(find.byType(PageView)).controller!.page;
    final figure = tester.getRect(find.byType(BodyFigure));
    final body = tester
        .widget<CharacterBody>(find.byType(CharacterBody))
        .controller;
    final strip = tester.getRect(find.byKey(const Key('body-turn-area')));
    expect(strip.width, figure.width / 2);
    expect(strip.center, figure.center);

    await tester.dragFrom(figure.center, const Offset(-90, 0));
    await tester.pumpAndSettle();
    expect(page(), 0);
    expect(body.yaw, isNot(0));

    await tester.flingFrom(
      Offset(figure.right - 10, figure.center.dy),
      const Offset(-150, 0),
      1000,
    );
    await tester.pumpAndSettle();
    expect(page(), 1);
    final next = tester.getRect(find.byType(BodyFigure));
    await tester.flingFrom(
      Offset(next.left + 10, next.center.dy),
      const Offset(150, 0),
      1000,
    );
    await tester.pumpAndSettle();
    expect(page(), 0);

    // A tap opens the workload anywhere on the artwork, beside the strip too.
    await tester.tapAt(Offset(figure.left + 10, figure.center.dy));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
  });

  for (final (scale, stacked) in [(1.3, false), (1.5, true), (2.0, true)]) {
    for (final code in ['en', 'de', 'es', 'it']) {
      testWidgets('no text is cut at ${scale}x in $code', (tester) async {
        for (final width in [320.0, 360.0, 412.0]) {
          for (final page in [0, 1, 2]) {
            await tester.pumpWidget(const SizedBox());
            await _pump(
              tester,
              page: page,
              width: width,
              scale: scale,
              locale: Locale(code),
            );
            final where = '${width.round()}dp page $page';
            expect(tester.takeException(), isNull, reason: where);
            expect(
              heroStacked(tester.element(find.byType(HeroLayout)), width),
              stacked,
            );
            _expectNothingCut(tester, where);
            _expectFigureClear(tester);
          }
        }
      });
    }
  }

  testWidgets('the German Custom-only slide fits at 320dp', (tester) async {
    await _pump(
      tester,
      page: 0,
      width: 320,
      locale: const Locale('de'),
      customOnly: true,
    );
    expect(tester.takeException(), isNull);
    expectNoSplitWords(tester, within: find.byType(SplitCard));
  });

  testWidgets('the Custom slide fits at 320dp', (tester) async {
    await _pump(tester, page: 2, width: 320);
    expect(tester.takeException(), isNull);
    expectNoSplitWords(tester, within: find.byType(SplitCard));
  });

  testWidgets('a very long name shows whole beside the figure (de, 412dp)', (
    tester,
  ) async {
    await _pump(tester, page: 1, width: 412, locale: const Locale('de'));
    expect(tester.takeException(), isNull);
    final l = lookupAppLocalizations(const Locale('de'));
    for (final text in [_longName, l.splitSwitchTo(_longName)]) {
      final label = tester.renderObject<RenderFitLabel>(
        find.ancestor(
          of: find.text(text),
          matching: find.byWidgetPredicate(
            (w) => w.runtimeType.toString() == '_FitScope',
          ),
        ),
      );
      expect(label.ellipsized, isFalse, reason: text);
    }
    _expectFigureClear(tester);
    expectNoSplitWords(tester, within: find.byType(SplitCard));
  });

  for (final page in [0, 1, 2]) {
    for (final code in ['en', 'de', 'es', 'it']) {
      testWidgets('slide $page holds at 320dp and 2.0x in $code', (
        tester,
      ) async {
        await _pump(
          tester,
          page: page,
          width: 320,
          scale: 2.0,
          locale: Locale(code),
        );
        expect(tester.takeException(), isNull);
        _expectFigureClear(tester);
        expectNoSplitWords(tester, within: find.byType(SplitCard));
      });
    }
  }

  for (final brightness in Brightness.values) {
    testWidgets(
      'the Today figure runs to the screen edge at 412dp (${brightness.name})',
      (tester) async {
        await _pump(tester, page: 0, width: 412, brightness: brightness);
        expect(tester.takeException(), isNull);
        final figure = tester.getRect(find.byType(BodyFigure));
        // Larger than the 176 dp figure of the other screens, and the
        // artwork alone: the entry is in the info column.
        expect(figure.size, const Size(232, 406));
        expect(tester.getSize(find.byType(CharacterBody)), figure.size);
        expect(figure.right, 412);
        _expectFigureClear(tester);
        final pager = tester.getRect(find.byType(PageView));
        expect(figure.bottom, lessThanOrEqualTo(pager.bottom));
        expectNoSplitWords(tester, within: find.byType(SplitCard));
      },
    );

    testWidgets('320dp keeps the figure beside the info (${brightness.name})', (
      tester,
    ) async {
      await _pump(tester, page: 0, width: 320, brightness: brightness);
      expect(tester.takeException(), isNull);
      expect(
        tester.getSize(find.byType(BodyFigure)).width,
        greaterThan(BodyFigure.compactWidth),
      );
      expect(tester.getRect(find.byType(BodyFigure)).right, 320);
      _expectFigureClear(tester);
      expectNoSplitWords(tester, within: find.byType(SplitCard));
    });

    for (final page in [0, 2]) {
      testWidgets('large text stacks a full-size centred figure at 320dp 2x '
          '(page $page, ${brightness.name})', (tester) async {
        await _pump(
          tester,
          page: page,
          width: 320,
          scale: 2.0,
          brightness: brightness,
        );
        expect(tester.takeException(), isNull);
        final figure = tester.getRect(find.byType(BodyFigure));
        expect(figure.width, BodyFigure.largeWidth);
        final card = tester.getRect(find.byType(SplitCard));
        expect((figure.center.dx - card.center.dx).abs(), lessThan(1));
        expect(
          figure.bottom,
          lessThanOrEqualTo(tester.getRect(find.byType(PageView)).bottom),
        );
        expectNoSplitWords(tester, within: find.byType(SplitCard));
      });
    }
  }

  // A one-line name, like the loading reference.
  final typical = [
    (
      day: DayTemplate(
        id: 't1',
        name: 'Push',
        focus: 'Chest',
        position: 0,
        slots: const [],
      ),
      exerciseCount: 4,
      workload: _workload,
    ),
  ];
  for (final (width, scale, stacked) in [
    (412.0, 1.0, false),
    (320.0, 1.0, false),
    (412.0, 2.0, true),
    (320.0, 2.0, true),
  ]) {
    testWidgets('hero height is measured exactly at ${width.round()}dp '
        '${scale}x (stacked: $stacked)', (tester) async {
      for (final days in [_days, typical]) {
        await _pump(tester, page: 0, width: width, scale: scale, days: days);
        expect(tester.takeException(), isNull);
        final context = tester.element(find.byType(SplitCard));
        final card = tester.getSize(find.byType(SplitCard));
        expect(heroStacked(context, card.width), stacked);
        // The shared measure matches the hero, long name included.
        expect(splitCardHeight(context, card.width, days), card.height);
        if (identical(days, typical)) {
          // Today's loading skeleton reserves exactly this card.
          expect(splitCardLoadingHeight(context, card.width), card.height);
        } else {
          // A longer name can only grow the hero on reveal.
          expect(
            splitCardLoadingHeight(context, card.width),
            lessThanOrEqualTo(card.height),
          );
        }
      }
    });
  }

  for (final code in ['en', 'de', 'es', 'it']) {
    for (final (width, scale) in [
      (412.0, 1.0),
      (320.0, 1.0),
      (412.0, 2.0),
      (320.0, 2.0),
    ]) {
      testWidgets('the workload entry label is whole in $code at '
          '${width.round()}dp ${scale}x', (tester) async {
        await _pump(
          tester,
          page: 0,
          width: width,
          scale: scale,
          locale: Locale(code),
        );
        final l = lookupAppLocalizations(Locale(code));
        final label = find.descendant(
          of: find.byKey(const Key('body-workload-entry')),
          matching: find.text(l.bodyWorkloadEntry),
        );
        expect(label, findsOneWidget);
        expect(
          tester
              .renderObject<RenderParagraph>(
                find.descendant(of: label, matching: find.byType(RichText)),
              )
              .didExceedMaxLines,
          isFalse,
        );
        // Only the button speaks the entry; the artwork is not announced.
        final semantics = tester.ensureSemantics();
        expect(find.bySemanticsLabel(l.bodyWorkload), findsOneWidget);
        semantics.dispose();
      });
    }
  }
}
