import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/ui/exercise_editor.dart';
import 'package:alkion/widgets/fit_label.dart';
import 'package:alkion/widgets/plan_form.dart';
import 'package:alkion/widgets/stepper.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/screen_harness.dart';

final _l = lookupAppLocalizations(const Locale('en'));
final _bundle = syntheticCatalogBundle();

Future<void> _open(WidgetTester tester, ScreenHarness h, String id) async {
  setPhone(tester, width: 412);
  await tester.pumpWidget(
    h.wrap(
      Scaffold(
        body: ExerciseEditor(id: id, onBack: () {}),
      ),
    ),
  );
  await settleUntilFound(
    tester,
    find.descendant(
      of: find.byType(ExerciseEditor),
      matching: find.byType(ListView),
    ),
    where: 'exercise editor',
  );
}

/// Every field label the editor shows, as rendered (upper-cased).
Set<String> _fieldLabels(WidgetTester tester) => {
  for (final field in tester.widgetList<Field>(
    find.descendant(
      of: find.byType(ExerciseEditor),
      matching: find.byType(Field),
    ),
  ))
    field.label.toUpperCase(),
};

Future<Map<String, dynamic>> _row(
  WidgetTester tester,
  ScreenHarness h,
  String id,
) async => (await tester.runAsync(
  () => h.database.get(
    'SELECT name, muscle_group, base_weight_kg, plate_step_kg, '
    'default_warmup_sets, execution_definition_bytes '
    'FROM exercises WHERE id=?',
    [id],
  ),
))!;

Future<void> _rename(WidgetTester tester, String name) async {
  await tester.enterText(
    find
        .descendant(
          of: find.byType(ExerciseEditor),
          matching: find.byType(TextField),
        )
        .first,
    name,
  );
  await tester.pump();
}

Future<void> _save(WidgetTester tester) async {
  final save = find.text(_l.exerciseEditorSave);
  await scrollIntoView(tester, find.byType(ExerciseEditor), save);
  await tester.tap(save);
  await settleReal(tester, ticks: 10);
}

void main() {
  final harness = ScreenHarness();
  tearDown(harness.close);

  for (final custom in [false, true]) {
    final kind = custom ? 'custom' : 'catalog';
    testWidgets(
      'a $kind exercise shows only its catalog fields: no muscle chips and '
      'no start weight; saving keeps the stored legacy columns',
      (tester) async {
        late String id;
        await harness.open(
          tester,
          catalog: _bundle,
          seed: (d) async {
            id = await seedExercise(
              d,
              'synthetic-$kind',
              'Synthetic $kind',
              catalog: _bundle,
              variant: custom ? null : SyntheticVariant.curl,
            );
          },
        );
        final before = await _row(tester, harness, id);
        await _open(tester, harness, id);
        expect(find.byType(ChipSelect<String>), findsNothing);
        expect(
          find.byKey(const Key('exercise-editor-catalog-groups')),
          findsOneWidget,
        );
        await scrollIntoView(
          tester,
          find.byType(ExerciseEditor),
          find.text(_l.trainingAdvanced),
        );
        await tester.tap(find.text(_l.trainingAdvanced));
        await settleReal(tester, ticks: 3);
        // Identity fields, the catalog note in place of the muscle choice,
        // and only the default prescription under Advanced.
        final labels = _fieldLabels(tester);
        expect(
          labels,
          containsAll([
            _l.exerciseEditorName.toUpperCase(),
            _l.exerciseEditorMuscleGroup.toUpperCase(),
            _l.exerciseEditorEquipment.toUpperCase(),
          ]),
        );
        expect(labels, isNot(contains('START WEIGHT')));
        expect(find.textContaining('Start weight'), findsNothing);
        expect(find.textContaining('Plate step'), findsNothing);
        // The always-empty Personal record row and the Stats section that
        // held only it are gone (store follow-ups E5).
        final shown = [
          for (final w in tester.widgetList<Text>(find.byType(Text)))
            w.data ?? w.textSpan?.toPlainText() ?? '',
          for (final w in tester.widgetList<FitLabel>(find.byType(FitLabel)))
            w.text ?? w.span?.toPlainText() ?? '',
        ];
        expect(shown, isNotEmpty);
        for (final text in shown) {
          expect(
            text,
            isNot(
              matches(
                RegExp(
                  r'personal record|best logged set|^stats$|tracked per exercise',
                  caseSensitive: false,
                ),
              ),
            ),
          );
        }
        for (final stepper in tester.widgetList<WStepper>(
          find.byType(WStepper),
        )) {
          expect(stepper.semanticLabel, isNot(contains('Start weight')));
        }

        await _rename(tester, 'Renamed $kind exercise');
        await _save(tester);
        final after = await _row(tester, harness, id);
        expect(after['name'], 'Renamed $kind exercise');
        for (final column in [
          'muscle_group',
          'base_weight_kg',
          'plate_step_kg',
          'execution_definition_bytes',
        ]) {
          expect(after[column], before[column], reason: column);
        }
        await harness.unmount(tester);
      },
    );
  }

  testWidgets(
    'saving never writes the muscle group or start-weight columns it no '
    'longer shows',
    (tester) async {
      late String id;
      await harness.open(
        tester,
        catalog: _bundle,
        seed: (d) async {
          id = await seedExercise(d, 'stored', 'Stored', catalog: _bundle);
          // Values an older build stored in the columns the editor dropped.
          await d.execute(
            "UPDATE exercises SET muscle_group='back', base_weight_kg='20.00', "
            "plate_step_kg='2.50' WHERE id=?",
            [id],
          );
        },
      );
      final before = await _row(tester, harness, id);
      expect(
        [
          before['muscle_group'],
          before['base_weight_kg'],
          before['plate_step_kg'],
        ],
        ['back', '20.00', '2.50'],
      );
      await _open(tester, harness, id);
      await _rename(tester, 'Stored renamed');
      await _save(tester);
      final after = await _row(tester, harness, id);
      expect(after['name'], 'Stored renamed');
      expect(
        [
          after['muscle_group'],
          after['base_weight_kg'],
          after['plate_step_kg'],
        ],
        ['back', '20.00', '2.50'],
      );
      await harness.unmount(tester);
    },
  );
}
