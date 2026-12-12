import 'package:alkion/catalog_ui/catalog_media_widgets.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/ui/progress_exercise.dart';
import 'package:alkion/ui/progress_exercise_picker.dart';
import 'package:alkion/widgets/text_motion.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/screen_harness.dart';
import 'progress_exercise_fixture.dart';

final _l = lookupAppLocalizations(const Locale('en'));

String _day(String text) => text.replaceAll(' ', ' ');

Finder get _picker => find.byType(ProgressExercisePicker);

List<ProgressPickerRow> _rows(WidgetTester tester) => tester
    .widgetList<ProgressPickerRow>(
      find.descendant(of: _picker, matching: find.byType(ProgressPickerRow)),
    )
    .toList();

String _name(WidgetTester tester) => tester
    .widget<RevealText>(find.byKey(const Key('progress-exercise-name')))
    .text;

bool _shows(WidgetTester tester, String contextId) =>
    find.byKey(ValueKey('progress-lift:$contextId')).evaluate().isNotEmpty;

Future<void> _pump(WidgetTester tester, ProgressCatalogFixture f) async {
  setPhone(tester, width: 412, height: 2400);
  await tester.pumpWidget(
    f.wrap(ProgressExerciseSection(now: DateTime(2026, 12, 10))),
  );
  await settleReal(tester, ticks: 20);
}

Future<void> _open(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('progress-exercise-header')));
  await settleReal(tester, ticks: 10);
  expect(_picker, findsOneWidget);
}

Future<void> _search(WidgetTester tester, String query) async {
  await tester.enterText(
    find.byKey(const Key('progress-picker-search')),
    query,
  );
  await settleReal(tester, ticks: 5);
}

void main() {
  final f = ProgressCatalogFixture();

  testWidgets(
    'logged exercises first, most recent first, with their subtitle forms; '
    'the rest under "Not logged yet" by name, without a date',
    (tester) async {
      await f.open(tester);
      final neutral = await f.setup(tester, key: 'neutral_curl');
      final preacher = await f.setup(tester, key: 'preacher_neutral_curl');
      final press = await f.setup(tester, key: 'standing_press');
      final garage = await f.setup(
        tester,
        key: 'standing_press',
        setupId: 'garage',
        nickname: 'Garage bar',
      );
      final sled = await f.setup(tester, customName: 'Synthetic sled');
      await f.setup(tester, customName: 'Zeta hold');
      await f.setup(tester, customName: 'Alpha hold');
      await f.log(tester, '2026-01-01', [
        fixtureSet(neutral, '40'),
        fixtureSet(preacher, '50'),
      ]);
      await f.log(tester, '2026-01-05', [fixtureSet(sled, '100')]);
      await f.log(tester, '2026-01-08', [
        fixtureSet(press, '50'),
        fixtureSet(garage, '45'),
      ]);
      await _pump(tester, f);
      expect(_name(tester), 'Shoulder press');
      await _open(tester);
      expect(
        find.descendant(
          of: _picker,
          matching: find.text(_l.progressSectionExercise),
        ),
        findsOneWidget,
      );
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('progress-picker-search')))
            .decoration!
            .hintText,
        _l.progressExerciseSearchHint,
      );
      expect(
        [for (final r in _rows(tester)) (r.title, r.subtitle, r.selected)],
        [
          // One variation on two machines.
          (
            'Shoulder press',
            _l.progressExerciseMachinesLast(2, _day('8 Jan')),
            true,
          ),
          ('Synthetic sled', _l.progressExerciseLast(_day('5 Jan')), false),
          // Two variations.
          ('Curl', _l.progressExerciseVariationsLast(2, _day('1 Jan')), false),
          ('Alpha hold', null, false),
          ('Zeta hold', null, false),
        ],
      );
      // The label sits between the logged and the not-logged rows.
      final label = find.descendant(
        of: _picker,
        matching: find.byKey(const Key('progress-picker-not-logged')),
      );
      expect(label, findsOneWidget);
      final labelY = tester.getTopLeft(label).dy;
      double rowY(String title) => tester
          .getTopLeft(
            find.ancestor(
              of: find.descendant(of: _picker, matching: find.text(title)),
              matching: find.byType(ProgressPickerRow),
            ),
          )
          .dy;
      expect(rowY('Curl'), lessThan(labelY));
      expect(rowY('Alpha hold'), greaterThan(labelY));

      // Choosing an exercise shows its most recently trained setup.
      await tester.tap(
        find.descendant(of: _picker, matching: find.text('Curl')),
      );
      await settleReal(tester, ticks: 20);
      expect(_picker, findsNothing);
      expect(_name(tester), 'Curl');
      // Both curls were trained on 1 Jan; the first by name among equals.
      expect(
        _shows(tester, neutral.contextId) || _shows(tester, preacher.contextId),
        isTrue,
      );
      await f.close(tester);
    },
  );

  testWidgets('search matches exercise, variation and machine names, finds the '
      'not-logged ones, and a matched variation or machine is the one shown', (
    tester,
  ) async {
    await f.open(tester);
    final neutral = await f.setup(tester, key: 'neutral_curl');
    final cable = await f.setup(tester, key: 'preacher_cable_curl');
    final press = await f.setup(tester, key: 'standing_press');
    final garage = await f.setup(
      tester,
      key: 'standing_press',
      setupId: 'garage',
      nickname: 'Garage bar',
    );
    await f.setup(tester, customName: 'Synthetic row');
    await f.log(tester, '2026-01-01', [fixtureSet(neutral, '40')]);
    await f.log(tester, '2026-01-02', [fixtureSet(press, '50')]);
    await _pump(tester, f);
    await _open(tester);

    // The exercise's own name: its usual row.
    await _search(tester, 'curl');
    expect(
      [for (final r in _rows(tester)) (r.title, r.subtitle)],
      [('Curl', _l.progressExerciseLast(_day('1 Jan')))],
    );

    // A not-logged exercise is still found, under its label.
    await _search(tester, 'row');
    expect([for (final r in _rows(tester)) r.title], ['Synthetic row']);
    expect(
      find.descendant(
        of: _picker,
        matching: find.byKey(const Key('progress-picker-not-logged')),
      ),
      findsOneWidget,
    );

    // A machine's nickname: the exercise's row names that machine.
    await _search(tester, 'garage');
    expect(
      [for (final r in _rows(tester)) (r.title, r.subtitle)],
      [('Shoulder press', 'Standing barbell shoulder press · Garage bar')],
    );
    await tester.tap(find.byType(ProgressPickerRow));
    await settleReal(tester, ticks: 20);
    expect(_name(tester), 'Shoulder press');
    expect(
      find.text(_l.catalogProgressNeverLogged),
      findsOneWidget,
      reason: 'the garage bar has nothing logged',
    );
    expect(
      tester
          .widget<RevealText>(
            find.byKey(const Key('progress-exercise-variation-name')),
          )
          .text,
      'Standing barbell shoulder press',
    );
    expect(garage.contextId, isNot(press.contextId));

    // A variation's name: choosing the row shows that variation.
    await _open(tester);
    await _search(tester, 'cable');
    expect(
      [for (final r in _rows(tester)) (r.title, r.subtitle)],
      [('Curl', 'Preacher cable curl')],
    );
    await tester.tap(find.byType(ProgressPickerRow));
    await settleReal(tester, ticks: 20);
    expect(_name(tester), 'Curl');
    expect(
      tester
          .widget<RevealText>(
            find.byKey(const Key('progress-exercise-variation-name')),
          )
          .text,
      'Preacher cable curl',
    );
    expect(find.text(_l.catalogProgressNeverLogged), findsOneWidget);
    expect(cable.exerciseId, isNotEmpty);

    await _open(tester);
    await _search(tester, 'zzz');
    expect(find.text(_l.progressExerciseNoMatch('zzz')), findsOneWidget);
    await f.close(tester);
  });

  testWidgets('rows carry 52 × 56 artwork or the neutral tile, are 48 dp '
      'buttons, and the current one is selected', (tester) async {
    final handle = tester.ensureSemantics();
    await f.open(tester, artwork: true);
    final bench = await f.setup(tester, key: 'barbell_bench_press');
    final custom = await f.setup(tester, customName: 'Synthetic row');
    await f.log(tester, '2026-01-01', [fixtureSet(custom, '30')]);
    await f.log(tester, '2026-01-02', [fixtureSet(bench, '80')]);
    await _pump(tester, f);
    await _open(tester);
    final rows = find.descendant(
      of: _picker,
      matching: find.byType(ProgressPickerRow),
    );
    expect(rows, findsNWidgets(2));
    final art = find.descendant(
      of: rows.first,
      matching: find.byType(CatalogArtworkThumbnail),
    );
    expect(art, findsOneWidget);
    expect(tester.getSize(art), const Size(52, 56));
    final tile = find.descendant(
      of: rows.last,
      matching: find.byKey(const Key('slot-thumbnail-neutral')),
    );
    expect(tile, findsOneWidget);
    expect(tester.getSize(tile), const Size(52, 56));

    final button = find.descendant(
      of: rows.first,
      matching: find.byType(InkWell),
    );
    expect(tester.getSize(button).height, greaterThanOrEqualTo(48));
    // The press reaches the sheet's edges.
    expect(tester.getSize(button).width, tester.getSize(_picker).width);
    expect(
      tester.getSemantics(button),
      isSemantics(
        isButton: true,
        isSelected: true,
        hasTapAction: true,
        label:
            'Synthetic media family\n'
            '${_l.progressExerciseLast(_day('2 Jan'))}',
      ),
    );
    expect(
      tester.getSemantics(
        find.descendant(of: rows.last, matching: find.byType(InkWell)),
      ),
      isSemantics(
        isButton: true,
        isSelected: false,
        hasTapAction: true,
        label: 'Synthetic row\n${_l.progressExerciseLast(_day('1 Jan'))}',
      ),
    );
    handle.dispose();
    await f.close(tester);
  });

  testWidgets(
    'choosing the shown exercise keeps the shown variation and machine; a '
    'search that matched another one changes it',
    (tester) async {
      await f.open(tester);
      final neutral = await f.setup(tester, key: 'neutral_curl');
      final preacher = await f.setup(tester, key: 'preacher_neutral_curl');
      final cable = await f.setup(tester, key: 'preacher_cable_curl');
      await f.log(tester, '2026-01-01', [fixtureSet(preacher, '50')]);
      await f.log(tester, '2026-01-02', [fixtureSet(cable, '20')]);
      await f.log(tester, '2026-01-08', [fixtureSet(neutral, '40')]);
      await _pump(tester, f);
      expect(_shows(tester, neutral.contextId), isTrue);
      await tester.tap(find.byKey(const Key('progress-exercise-selector')));
      await settleReal(tester, ticks: 10);
      await tester.tap(
        find.byKey(ProgressVariationPicker.rowKey(preacher.contextId)),
      );
      await settleReal(tester, ticks: 20);
      expect(_shows(tester, preacher.contextId), isTrue);

      // The shown exercise's own row: the shown variation stays.
      await _open(tester);
      await tester.tap(find.byType(ProgressPickerRow).first);
      await settleReal(tester, ticks: 20);
      expect(_shows(tester, preacher.contextId), isTrue);

      // Found by its exercise name: still the shown one.
      await _open(tester);
      await _search(tester, 'curl');
      await tester.tap(find.byType(ProgressPickerRow).first);
      await settleReal(tester, ticks: 20);
      expect(_shows(tester, preacher.contextId), isTrue);

      // Found by another variation's name: that variation.
      await _open(tester);
      await _search(tester, 'cable');
      await tester.tap(find.byType(ProgressPickerRow).first);
      await settleReal(tester, ticks: 20);
      expect(_shows(tester, cable.contextId), isTrue);
      await f.close(tester);
    },
  );

  testWidgets(
    'search folds case and accents, ignores generated machine labels, and '
    'the clear button brings the whole list back',
    (tester) async {
      await f.open(tester);
      final neutral = await f.setup(tester, key: 'neutral_curl');
      final added = await f.setup(
        tester,
        key: 'neutral_curl',
        setupId: 'added',
      );
      final accented = await f.setup(tester, customName: 'Élan rowing');
      await f.log(tester, '2026-01-01', [fixtureSet(accented, '30')]);
      await f.log(tester, '2026-01-02', [
        fixtureSet(neutral, '40'),
        fixtureSet(added, '42'),
      ]);
      await _pump(tester, f);
      await _open(tester);
      expect(_rows(tester), hasLength(2));

      await _search(tester, 'ELAN');
      expect([for (final r in _rows(tester)) r.title], ['Élan rowing']);
      await _search(tester, 'élan');
      expect([for (final r in _rows(tester)) r.title], ['Élan rowing']);

      // "Standard" and "Machine 2" are labels the app makes up, not names.
      for (final query in [
        _l.progressMachineStandard,
        _l.progressMachineNumber(2),
      ]) {
        await _search(tester, query);
        expect(_rows(tester), isEmpty, reason: query);
        expect(
          find.byKey(const Key('progress-picker-no-match')),
          findsOneWidget,
        );
      }

      await tester.tap(
        find.descendant(of: _picker, matching: find.byType(IconButton)),
      );
      await settleReal(tester, ticks: 5);
      expect(_rows(tester), hasLength(2));
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('progress-picker-search')))
            .controller!
            .text,
        isEmpty,
      );
      await f.close(tester);
    },
  );
}
