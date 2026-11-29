import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/widgets/week_columns.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import '../support/app_fonts.dart';
import '../support/layout_expect.dart';

List<WeekColumn> _weeks(List<int?> values) => [
  for (final (i, v) in values.indexed)
    WeekColumn(
      weekStart: DateTime.utc(
        2026,
        9,
        7 + 7 * i,
      ).toIso8601String().substring(0, 10),
      value: v,
      semanticsLabel: 'week $i: ${v ?? 'none'}',
    ),
];

Widget _app(Widget child, {Locale locale = const Locale('en')}) => MaterialApp(
  theme: buildTheme(Brightness.dark, accents[0]),
  locale: locale,
  localizationsDelegates: const [
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  supportedLocales: const [Locale('en'), Locale('de'), Locale('it')],
  home: Scaffold(
    body: Padding(padding: const EdgeInsets.all(16), child: child),
  ),
);

double _barHeight(WidgetTester tester, int i) =>
    tester.getSize(find.byKey(ValueKey('week-column-bar-$i'))).height;

void main() {
  setUpAll(() async {
    await initializeDateFormatting();
    await preloadAppFonts();
  });

  testWidgets('bars scale to the largest week; no data is a marker, not 0', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(WeekColumns(weeks: _weeks([10, null, 0, 5, 20]), height: 80)),
    );
    expect(_barHeight(tester, 4), 80);
    expect(_barHeight(tester, 0), closeTo(2 + 78 * 10 / 20, .01));
    expect(_barHeight(tester, 3), closeTo(2 + 78 * 5 / 20, .01));
    // A known zero has no bar height; a week without data has a marker.
    expect(_barHeight(tester, 2), 0);
    expect(find.byKey(const ValueKey('week-column-none-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('week-column-bar-1')), findsNothing);
  });

  testWidgets('labels the first and last weeks in the locale', (tester) async {
    await tester.pumpWidget(
      _app(
        WeekColumns(weeks: _weeks(List.filled(12, 3))),
        locale: const Locale('it'),
      ),
    );
    expect(find.text('7 set'), findsOneWidget);
    expect(find.text('23 nov'), findsOneWidget);
    await tester.pumpWidget(
      _app(
        WeekColumns(weeks: _weeks(List.filled(12, 3))),
        locale: const Locale('de'),
      ),
    );
    expect(find.text('7 Sept.'), findsOneWidget);
    expect(find.text('23 Nov.'), findsOneWidget);
  });

  testWidgets('columns announce their label, selection and tap', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    int? tapped;
    await tester.pumpWidget(
      _app(
        WeekColumns(
          weeks: _weeks([1, null, 2]),
          selected: 2,
          onSelected: (i) => tapped = i,
        ),
      ),
    );
    expect(
      tester.getSemantics(find.bySemanticsLabel('week 2: 2')),
      matchesSemantics(
        label: 'week 2: 2',
        isButton: true,
        isSelected: true,
        hasSelectedState: true,
        hasTapAction: true,
      ),
    );
    expect(
      tester.getSemantics(find.bySemanticsLabel('week 1: none')),
      matchesSemantics(
        label: 'week 1: none',
        isButton: true,
        hasSelectedState: true,
        hasTapAction: true,
      ),
    );
    await tester.tap(find.bySemanticsLabel('week 1: none'));
    expect(tapped, 1);
    semantics.dispose();
  });

  testWidgets('reduced motion changes bars without animating', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        FakeAccessibilityFeatures.allOn;
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pumpWidget(_app(WeekColumns(weeks: _weeks([4, 8]))));
    expect(_barHeight(tester, 0), closeTo(2 + 86 * 4 / 8, .01));
    await tester.pumpWidget(_app(WeekColumns(weeks: _weeks([8, 8]))));
    await tester.pump();
    expect(_barHeight(tester, 0), 88);
  });

  for (final width in const [320.0, 412.0]) {
    for (final scale in const [1.0, 2.0, 3.0]) {
      for (final code in const ['en', 'de', 'it']) {
        testWidgets('no overflow at ${width.round()}dp ${scale}x $code', (
          tester,
        ) async {
          tester.view.physicalSize = Size(width, 600);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await tester.pumpWidget(
            _app(
              WeekColumns(
                weeks: _weeks([3, null, 12, 0, 7, null, 1, 9, 2, null, 4, 30]),
                selected: 11,
              ),
              locale: Locale(code),
            ),
          );
          expect(tester.takeException(), isNull);
          expectNoSplitWords(tester, within: find.byType(WeekColumns));
        });
      }
    }
  }
}
