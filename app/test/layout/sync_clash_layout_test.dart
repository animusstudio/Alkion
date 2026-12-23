import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/sync/engine/sync_storage.dart';
import 'package:alkion/ui/sync/sync_activity.dart';
import 'package:alkion/ui/sync/sync_record_mark.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../support/app_fonts.dart';
import '../support/screen_harness.dart';
import '../ui/sync_ui_support.dart';

// Use my values plan, A11: the mark and the sheet of a clash on the
// narrowest and the usual phone, at both ends of the text sizes, in every
// language of the app.

final _long = clashesOf(
  SyncLocalKind.trainingDay,
  [
    clashOf(
      'trainingDay',
      side({
        'name': 'Upper body',
        'focus': 'Chest and shoulders',
        'scheduled_weekday': 2,
        'is_active': 1,
        'notes': 'Start with the heavy sets, then slow down.',
        'finished_at': 'a',
      }),
      side({
        'name': 'Upper body A',
        'focus': null,
        'scheduled_weekday': 3,
        'is_active': 0,
        'notes': null,
        'finished_at': 'b',
      }),
    ),
    clashOf(
      'workoutSet',
      setSide('102.5', '12', rir: 2),
      setSide('97.5', '12', rir: 1, warmup: true, label: 'Left rack'),
      place: benchPlace(1, name: 'Incline dumbbell bench press'),
    ),
    clashOf(
      'workoutSet',
      removedSide,
      setSide('60', '10', number: 12, warmup: true),
      place: benchPlace(12, name: 'Overhead triceps extension'),
    ),
    clashOf(
      'workoutSet',
      withDrops(setSide('102.5', '12', number: 13), ['80']),
      withDrops(setSide('102.5', '12', number: 13), [
        for (var load = 90; load > 30; load -= 10) '$load.25',
      ], unit: 'lb'),
      place: benchPlace(13, name: 'Incline dumbbell bench press'),
    ),
    clashOf(
      'trainingSlot',
      side({
        'target_working_sets': 3,
        'target_drops': 5,
        'catalog_selection_bytes': selectionOf('Overhead triceps extension'),
      }),
      side({
        'target_working_sets': 4,
        'target_drops': null,
        'catalog_selection_bytes': selectionOf('Overhead triceps extension'),
      }),
    ),
    clashOf(
      'exercise',
      side({'name': 'Row', 'equip': 'Cable', 'compound': 1}),
      side({'name': 'Wide row', 'equip': null, 'compound': 0}),
    ),
    clashOf('trackingContext', side({'label': 'Tall'}), side({'label': null})),
    clashOf(
      'bodyweight',
      side({'date': '2026-09-23', 'weight_kg': '80.5'}),
      side({'date': '2026-09-23', 'weight_kg': '81.4'}),
    ),
    clashOf(
      'muscleTarget',
      side({'muscle': 'shoulders', 'target_sets': 14}),
      side({'muscle': 'shoulders', 'target_sets': 0}),
    ),
    for (final (key, now, yours) in [
      ('training_rep_entry', 'fixed', 'range'),
      ('body_style', 'male', 'female'),
    ])
      clashOf('setting', side({'value': now}), side({'value': yours}), id: key),
  ],
  supersets: (
    now: const [
      ['Incline dumbbell bench press', 'Overhead triceps extension', 'Row'],
      ['Lateral raise', null],
    ],
    yours: const [],
  ),
);

void main() {
  setUpAll(preloadAppFonts);

  testWidgets('A11 the sheet of a clash shows every word whole and keeps '
      'both answers in reach under a long list', (tester) async {
    final activity = SyncActivity(
      ValueNotifier<SyncActivitySource?>(null),
      disconnect: () async {},
    );
    addTearDown(activity.dispose);
    for (final (width, height, scale, code) in [
      for (final (width, height) in [(320.0, 568.0), (412.0, 915.0)])
        for (final scale in [1.0, 2.0])
          for (final locale in AppLocalizations.supportedLocales)
            (width, height, scale, locale.languageCode),
      // Lying on its side.
      (640.0, 320.0, 2.0, 'de'),
    ]) {
      final where = '$code $width × $height, text $scale';
      final l = lookupAppLocalizations(Locale(code));
      setPhone(tester, width: width, height: height, textScale: scale);
      await tester.pumpWidget(
        ChangeNotifierProvider<SyncActivity?>.value(
          value: activity,
          child: syncApp(
            Scaffold(
              body: SafeArea(
                child: SyncNotesMark(
                  notes: SyncRecordNotes(
                    collection: SyncCollection.splits,
                    wireId: 'w',
                    local: const SyncLocalRecord(
                      SyncLocalKind.trainingDay,
                      'r1',
                    ),
                    notes: const [SyncNote(SyncNoteKind.changedElsewhere)],
                    clashes: _long,
                  ),
                ),
              ),
            ),
            locale: code,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expectWholeText(tester, where: '$where mark');
      await tester.tap(find.text(l.syncMarkChangedElsewhere));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: where);
      expectWholeText(tester, where: where);

      final list = find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(Scrollable),
      );
      final view = Offset.zero & Size(width, height);
      for (final (i, label) in [l.syncUseMine, l.syncKeepCurrent].indexed) {
        final action = find.byKey(ValueKey('sheet-action-$i'));
        expect(tester.getSize(action).height, greaterThanOrEqualTo(48));
        if (height < 400) await tester.ensureVisible(action);
        await tester.pump();
        expect(view.contains(tester.getCenter(find.text(label))), isTrue);
        expect(
          find.text(label).hitTestable(),
          findsOneWidget,
          reason: '$where: $label',
        );
      }
      final last = find.byKey(const ValueKey('sync-clash-18'));
      expect(last, findsOneWidget);
      await tester.dragUntilVisible(
        find.text(l.syncClashOther).last,
        list.first,
        const Offset(0, -200),
      );
      expect(
        find.text(l.syncKeepCurrent).hitTestable(),
        findsOneWidget,
        reason: '$where: still there at the end of the list',
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    }
  });
}
