import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/session/catalog_set_values_editor.dart';
import 'package:alkion/session/set_values_editor.dart';
import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:alkion/widgets/fit_label.dart';
import 'package:alkion/widgets/ruler_picker.dart';

import '../support/catalog_rows.dart';
import '../support/l10n_harness.dart';
import '../support/app_fonts.dart';
import '../support/layout_expect.dart';

/// The caption above each live ruler ([SetFieldGuide]), shown by the live
/// load and repetitions rulers of a catalog set ([CatalogSetValuesEditor]):
/// the field's name and the change since the last time.
void main() {
  setUpAll(preloadAppFonts);

  final selection = syntheticSelection('synthetic', externalLoad: true);

  /// A load and repetitions editor of [load] kg × [reps], after a last time
  /// of [last].
  Widget editor({
    UnitService? unit,
    String load = '60',
    String reps = '8',
    (String load, String unit, String reps)? last,
  }) => CatalogSetValuesEditor(
    evidence: syntheticSetEvidence(
      'synthetic',
      load,
      reps,
      selection: selection,
    ),
    unit: unit ?? UnitService(),
    last: last == null
        ? null
        : {
            'reported_load': CatalogMetricEvidence.fromInput(
              last.$1,
              metric: 'reported_load',
              unit: last.$2,
            ),
            'repetitions': CatalogMetricEvidence.fromInput(
              last.$3,
              metric: 'repetitions',
              unit: 'count',
            ),
          },
    onMetricChanged: (metric, text, unit) {},
  );

  Widget host(Widget child) => wrapL10n(
    SingleChildScrollView(child: SizedBox(width: 380, child: child)),
  );

  Finder guide(int i) => find.byType(SetFieldGuide).at(i);
  Finder change(int i) => find.descendant(
    of: guide(i),
    matching: find.byKey(const Key('set-field-change')),
  );
  String? changeText(WidgetTester tester, int i) =>
      change(i).evaluate().isEmpty ? null : tester.widget<Text>(change(i)).data;
  String? rulerUnit(WidgetTester tester, String metric) => tester
      .widget<RulerPicker>(find.byKey(ValueKey('catalog-ruler-$metric')))
      .unitLabel;

  testWidgets('without a last time the caption is the name alone; the unit '
      'shows once, under the value', (tester) async {
    SharedPreferences.setMockInitialValues({});
    for (final unit in [UnitService(), UnitService()..setUnit(Unit.lb)]) {
      await tester.pumpWidget(host(editor(unit: unit)));
      expect(find.byType(SetFieldGuide), findsNWidgets(2));
      final tokens = tester.element(guide(0)).tokens;
      for (final (i, name) in ['LOAD', 'REPETITIONS'].indexed) {
        final texts = find.descendant(
          of: guide(i),
          matching: find.byType(Text),
        );
        expect(texts, findsOneWidget);
        final text = tester.widget<Text>(texts);
        expect(text.data, name);
        expect(text.style!.color, tokens.dim);
        expect(text.style!.letterSpacing, closeTo(0.72, 1e-9));
        expect(
          find.descendant(of: guide(i), matching: find.byType(CustomPaint)),
          findsNothing,
          reason: 'the caption draws no marker square or dashed leader',
        );
      }
      expect(rulerUnit(tester, 'reported_load'), unit.uLabel);
      expect(rulerUnit(tester, 'repetitions'), 'reps');
    }
  });

  testWidgets('the caption shows the change since the last time in the '
      'displayed unit: accent when higher, dim when lower or the same', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final kg = UnitService(), lb = UnitService()..setUnit(Unit.lb);
    for (final (unit, load, last, expected, higher) in [
      (kg, '60', ('57.5', 'kg', '8'), '+2.5 vs last time', true),
      (kg, '60', ('60.25', 'kg', '8'), '−0.25 vs last time', false),
      (kg, '60', ('60', 'kg', '8'), 'same as last time', false),
      // Stored in the other unit, compared as it reads in the shown one:
      // 100 lb is 45.36 kg; 60 kg is 132 lb and 57.5 kg is 127 lb.
      (kg, '60', ('100', 'lb', '8'), '+14.64 vs last time', true),
      (lb, '60', ('57.5', 'kg', '8'), '+5 vs last time', true),
      (lb, '60', ('132', 'lb', '8'), 'same as last time', false),
    ]) {
      await tester.pumpWidget(host(editor(unit: unit, load: load, last: last)));
      final tokens = tester.element(guide(0)).tokens;
      final where = '$load kg after $last in ${unit.uLabel}';
      expect(changeText(tester, 0), expected, reason: where);
      expect(
        tester.widget<Text>(change(0)).style!.color,
        higher ? tokens.accentText : tokens.dim,
        reason: where,
      );
      expect(changeText(tester, 1), 'same as last time');
      // On the name's row, at its right edge.
      expect(
        tester.getRect(change(0)).right,
        moreOrLessEquals(tester.getRect(guide(0)).right),
      );
      expect(
        tester.getRect(change(0)).overlaps(tester.getRect(find.text('LOAD'))),
        isFalse,
      );
    }
    await tester.pumpWidget(host(editor(reps: '6', last: ('60', 'kg', '8'))));
    expect(changeText(tester, 1), '−2 vs last time');
    // A value that is not set yet has nothing to compare.
    await tester.pumpWidget(host(editor(load: '', last: ('60', 'kg', '8'))));
    expect(changeText(tester, 0), isNull);
    // Neither has a last time that did not record it.
    await tester.pumpWidget(host(editor(last: ('', 'kg', '8'))));
    expect(changeText(tester, 0), isNull);
    expect(changeText(tester, 1), 'same as last time');
  });

  testWidgets('the ruler names the field and its unit; the change is one '
      'stop of its own', (tester) async {
    final semantics = tester.ensureSemantics();
    try {
      await tester.pumpWidget(host(editor(last: ('57.5', 'kg', '8'))));
      expect(find.bySemanticsLabel('LOAD'), findsNothing);
      expect(find.bySemanticsLabel('kg'), findsNothing);
      expect(find.bySemanticsLabel('Load (kg)'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('vs last time')), findsOneWidget);
      expect(find.bySemanticsLabel('Load, +2.5 vs last time'), findsOneWidget);
      expect(
        find.bySemanticsLabel('Repetitions, same as last time'),
        findsOneWidget,
      );
    } finally {
      semantics.dispose();
    }
  });

  for (final code in ['en', 'de', 'it', 'es']) {
    testWidgets('captions and changes fit without splitting at 320dp $code', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      for (final scale in [1.0, 2.0]) {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        Future<double> show(String load, String reps) async {
          await tester.pumpWidget(
            wrapL10n(
              SingleChildScrollView(
                child: editor(load: load, reps: reps, last: ('60', 'kg', '12')),
              ),
              locale: Locale(code),
            ),
          );
          expect(tester.takeException(), isNull);
          for (var i = 0; i < 2; i++) {
            final where = '$code caption $i at ${scale}x';
            expectNoSplitWords(tester, within: guide(i), where: where);
            final name = find.descendant(
              of: guide(i),
              matching: find.byType(FitLabel),
            );
            expect(
              tester.renderObject<RenderFitLabel>(name).ellipsized,
              isFalse,
              reason: where,
            );
            expect(
              tester.getRect(name).overlaps(tester.getRect(change(i))),
              isFalse,
              reason: where,
            );
            expect(
              tester.getRect(change(i)).right,
              lessThanOrEqualTo(320 - 16 + 0.01),
              reason: where,
            );
          }
          return tester.getSize(find.byType(CatalogSetValuesEditor)).height;
        }

        // A changing value never moves the ruler under the finger.
        final height = await show('60', '12');
        expect(await show('242.25', '8'), height);
        expect(await show('57.5', '100'), height);
        // Neither does the first value of a set that had none: the change's
        // room is there before it, unseen and silent.
        final semantics = tester.ensureSemantics();
        await tester.pumpWidget(
          wrapL10n(
            SingleChildScrollView(
              child: editor(load: '', reps: '12', last: ('60', 'kg', '12')),
            ),
            locale: Locale(code),
          ),
        );
        expect(tester.takeException(), isNull);
        expect(changeText(tester, 0), isNull);
        expect(changeText(tester, 1), isNotNull);
        final l = lookupAppLocalizations(Locale(code));
        expect(
          find.bySemanticsLabel(RegExp(RegExp.escape(l.sessionSameAsLastTime))),
          findsOneWidget,
          reason: 'only the repetitions have a change to announce',
        );
        expect(
          tester.getSize(find.byType(CatalogSetValuesEditor)).height,
          height,
        );
        semantics.dispose();
      }
    });
  }
}
