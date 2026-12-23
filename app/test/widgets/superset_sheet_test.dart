import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/theme/alkion_icon.dart';
import 'package:alkion/widgets/superset_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_fonts.dart';
import '../support/l10n_harness.dart';
import '../support/layout_expect.dart';
import '../support/screen_harness.dart' show setPhone;

// The superset sheet (supersets and drop sets S11; A13, A15).

final en = lookupAppLocalizations(const Locale('en'));

const _row0 = ValueKey('superset-exercise-0');
const _another = Key('superset-another-exercise');
const _split = Key('superset-split');
const _takeOut = Key('superset-take-out');

/// Opens the sheet for Curl over [others]; what a row ran is in the list.
Future<List<String>> _open(
  WidgetTester tester,
  List<({String name, bool member, bool inAnother})> others, {
  Locale locale = const Locale('en'),
  String exercise = 'Curl',
}) async {
  final ran = <String>[];
  await tester.pumpWidget(
    wrapL10n(
      Builder(
        builder: (context) => TextButton(
          onPressed: () => showSupersetSheet(
            context,
            exercise: exercise,
            others: [
              for (final other in others)
                SupersetSheetExercise(
                  name: other.name,
                  detail: '3×8–12',
                  member: other.member,
                  inAnother: other.inAnother,
                  onTap: () => ran.add(other.name),
                ),
            ],
            onAnotherExercise: () => ran.add('another'),
            onSplit: () => ran.add('split'),
            onTakeOut: () => ran.add('take out'),
          ),
          child: const Text('open'),
        ),
      ),
      locale: locale,
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return ran;
}

({String name, bool member, bool inAnother}) _other(
  String name, {
  bool member = false,
  bool inAnother = false,
}) => (name: name, member: member, inAnother: inAnother);

void main() {
  setUpAll(preloadAppFonts);

  testWidgets('on its own: every exercise and one more, nothing to undo', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final ran = await _open(tester, [
      _other('Bench'),
      _other('Row', inAnother: true),
    ]);
    expect(find.text(en.superset.toUpperCase()), findsOneWidget);
    expect(find.text(en.supersetSheetIntro('Curl')), findsOneWidget);
    expect(find.text('3×8–12'), findsOneWidget);
    expect(find.text('3×8–12 · in another superset'), findsOneWidget);
    expect(find.byKey(_another), findsOneWidget);
    expect(find.byKey(_split), findsNothing);
    expect(find.byKey(_takeOut), findsNothing);
    expect(
      tester.getSemantics(find.byKey(_row0)),
      isSemantics(
        label: 'Bench\n3×8–12',
        isButton: true,
        hasSelectedState: true,
        isSelected: false,
        hasTapAction: true,
      ),
    );
    await tester.tap(find.text('Bench'));
    await tester.pumpAndSettle();
    expect(ran, ['Bench']);
    expect(find.byKey(_another), findsNothing, reason: 'the sheet closed');
    semantics.dispose();
  });

  testWidgets('a pair: its partner is marked and it can be split', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final ran = await _open(tester, [
      _other('Bench', member: true),
      _other('Row'),
    ]);
    expect(
      tester.getSemantics(find.byKey(_row0)),
      isSemantics(
        label: 'Bench\n3×8–12',
        hasSelectedState: true,
        isSelected: true,
      ),
    );
    expect(
      find.byWidgetPredicate(
        (w) => w is AlkionIcon && w.glyph == AlkionGlyph.check,
      ),
      findsOneWidget,
    );
    expect(find.byKey(_takeOut), findsNothing);
    await tester.tap(find.byKey(_split));
    await tester.pumpAndSettle();
    expect(ran, ['split']);
    semantics.dispose();
  });

  testWidgets('three: this exercise can leave, or all of them', (tester) async {
    final three = [_other('Bench', member: true), _other('Row', member: true)];
    var ran = await _open(tester, three);
    expect(find.byKey(_split), findsOneWidget);
    await tester.tap(find.byKey(_takeOut));
    await tester.pumpAndSettle();
    expect(ran, ['take out']);

    ran = await _open(tester, three);
    await tester.tap(find.byKey(_another));
    await tester.pumpAndSettle();
    expect(ran, ['another']);
  });

  testWidgets('closing the sheet runs nothing', (tester) async {
    final ran = await _open(tester, [_other('Bench')]);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.byKey(_another), findsNothing);
    expect(ran, isEmpty);
  });

  for (final code in ['en', 'de', 'es', 'it']) {
    for (final width in [320.0, 412.0]) {
      for (final textScale in [1.0, 2.0]) {
        final where = '${width.round()}dp ${textScale}x $code';
        testWidgets('holds at $where', (tester) async {
          final semantics = tester.ensureSemantics();
          setPhone(tester, width: width, textScale: textScale);
          await _open(
            tester,
            locale: Locale(code),
            exercise: 'Kurzhantel-Schrägbankdrücken mit neutralem Griff',
            [
              _other(
                'Single-Arm Cable Lateral Raise with Wrist Strap',
                member: true,
              ),
              _other('Bankdrücken mit engem Griff und Pause', member: true),
              _other('Barbell Row', inAnother: true),
              _other('Bench Press'),
            ],
          );
          void holds() {
            expect(tester.takeException(), isNull, reason: where);
            expectNoSplitWords(tester, where: where);
            for (final text in tester.renderObjectList<RenderParagraph>(
              find.byType(RichText),
            )) {
              expect(text.didExceedMaxLines, isFalse, reason: where);
            }
          }

          holds();
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await tester.ensureVisible(find.byKey(_split));
          await tester.pumpAndSettle();
          holds();
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          expect(find.byKey(_split).hitTestable(), findsOneWidget);
          semantics.dispose();
        });
      }
    }
  }
}
