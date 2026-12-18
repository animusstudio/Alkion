import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/domain/evidence.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/ui/today_screen.dart';
import 'package:alkion/util/dates.dart';
import 'package:alkion/widgets/section_label.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/screen_harness.dart';

// Today has no recent PR list (plan 2026-12-17, D11, U12; owner 2026-12-18):
// with PRs stored, Today shows no Recent PRs label, no PR rows and no space
// for them, while the stat band's PR cell keeps its count and "last" line.

/// The section's former label, in the four languages.
const _formerLabels = [
  'Recent PRs',
  'PR recenti',
  'Neueste PRs',
  'PRs recientes',
];

final _bundle = syntheticCatalogBundle(targetGroups: syntheticTargetGroups);

/// Plants the stored catalog PR result of set [setId], as a derivation for
/// the set's current revisions would.
Future<void> _plantPr(FixtureDatabase d, String setId) => d.writeTransaction((
  tx,
) async {
  final row = (await tx.getAll(
    'SELECT s.session_id, s.revision AS sr, se.revision AS wr '
    'FROM sets s JOIN sessions se ON se.id=s.session_id WHERE s.id=?',
    [setId],
  )).single;
  await tx.execute('INSERT INTO derived_results VALUES(?,?,?,?,?,?,?,?)', [
    tx.profileId,
    'catalog-workout:${row['session_id']}:${row['wr']}:set:$setId:${row['sr']}',
    'catalog-load/1',
    'exact-context',
    localBytes({'set': setId}),
    localBytes({'is_top_set': 1, 'is_pr': 1}),
    localBytes({'compatibilityKey': setId}),
    DateTime.now().toUtc().toIso8601String(),
  ]);
});

/// Every text on screen, as plain strings.
Iterable<String> _texts(WidgetTester tester) => [
  for (final e in find.byType(RichText).evaluate())
    (e.widget as RichText).text.toPlainText(),
];

void main() {
  final harness = ScreenHarness();
  tearDown(harness.close);

  for (final code in const ['en', 'it', 'de', 'es']) {
    testWidgets('Today shows no recent PR section with PRs stored ($code)', (
      tester,
    ) async {
      final now = DateTime.now();
      final earlier = DateTime(now.year, now.month, now.day - 20, 9);
      late List<String> names;
      await harness.open(
        tester,
        catalog: _bundle,
        seed: (d) async {
          final curl = await seedCatalogExercise(
            d,
            _bundle,
            SyntheticVariant.curl,
          );
          final press = await seedCatalogExercise(
            d,
            _bundle,
            SyntheticVariant.standingPress,
          );
          names = [curl.exercise.name, press.exercise.name];
          await seedSession(
            d,
            'old',
            date: earlier,
            label: 'Synthetic earlier',
            sets: [(press.exercise.id, 40, 5, 1, false)],
          );
          await seedSession(
            d,
            'now',
            date: now,
            label: 'Synthetic week',
            sets: [
              (curl.exercise.id, 22.5, 6, 1, false),
              (press.exercise.id, 42.5, 5, 1, false),
            ],
          );
          for (final set in ['old-s0', 'now-s0', 'now-s1']) {
            await _plantPr(d, set);
          }
        },
      );
      final locale = Locale(code);
      final l = lookupAppLocalizations(locale);
      setPhone(tester, width: 412, height: 1600);
      await tester.pumpWidget(
        harness.wrap(
          Scaffold(
            body: TodayScreen(
              onStart: (_) {},
              onOpenExercise: (_) {},
              onOpenProfile: () {},
              onResume: () {},
            ),
          ),
          locale: locale,
        ),
      );
      final volumeLabel = find.byWidgetPredicate(
        (w) => w is SectionLabel && w.label == l.todayWeeklyVolume,
      );
      await settleUntilFound(tester, volumeLabel, where: 'Today ($code)');
      await settleReal(tester, ticks: 20);

      // The stat band keeps the PR count and the latest PR's day.
      final prs = find.byKey(const Key('today-stat-prs'));
      expect(
        find.descendant(of: prs, matching: find.text('2')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: prs,
          matching: find.text(l.todayLastPrDate(fmtDate(isoDate(now), code))),
        ),
        findsOneWidget,
      );

      // No label of the former section, in any language and any case, and
      // no row naming a PR's exercise.
      final texts = _texts(tester).map((t) => t.toLowerCase()).toList();
      for (final label in _formerLabels) {
        expect(
          texts.where((t) => t.contains(label.toLowerCase())),
          isEmpty,
          reason: label,
        );
      }
      for (final name in names) {
        expect(find.text(name), findsNothing, reason: name);
      }

      // The weekly volume follows the stat band at the section spacing.
      final band = tester.getRect(find.byKey(const Key('today-stats-band')));
      expect(tester.getRect(volumeLabel).top - band.bottom, 24);
      await harness.unmount(tester);
    });
  }
}
