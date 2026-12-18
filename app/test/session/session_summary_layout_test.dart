import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/domain/evidence.dart' show localBytes;
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/session/session_summary_screen.dart';
import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:alkion/widgets/stat_band.dart';

import '../support/app_fonts.dart';
import '../support/l10n_harness.dart';
import '../support/layout_expect.dart';
import '../support/pump_until.dart';
import '../support/screen_harness.dart';

CatalogSetEvidence _typed(String reps) => CatalogSetEvidence(
  selection: CatalogSelectionEvidence(
    exerciseId: 'synthetic-exercise',
    contextId: 'synthetic-context',
    contextRevision: 1,
    displayLabel: 'Synthetic press',
    contextLabel: 'Machine A',
    profile: CatalogMeasurementProfileEvidence.forKey('load_reps'),
  ),
  metrics: {
    'repetitions': CatalogMetricEvidence.fromInput(
      reps,
      metric: 'repetitions',
      unit: CatalogMetricEvidence.defaultUnit('repetitions'),
    ),
    'reported_load': CatalogMetricEvidence.fromInput(
      '142.5',
      metric: 'reported_load',
      unit: CatalogMetricEvidence.defaultUnit('reported_load'),
    ),
  },
);

LoggedSet _set(
  int n, {
  int? rir,
  bool warmup = false,
  bool top = false,
  bool catalog = false,
  double kg = 100,
  int reps = 6,
}) => LoggedSet(
  id: 'x$n',
  exerciseId: 'ex',
  setNumber: n,
  weightKg: kg,
  reps: reps,
  rir: rir,
  isWarmup: warmup,
  isTopSet: top,
  isPr: false,
  catalog: catalog ? _typed('$reps') : null,
  blockId: catalog ? 'b' : null,
);

ExerciseBlockData _block(List<LoggedSet> sets, {bool pr = false}) {
  final top = sets.firstWhere((s) => s.isTopSet, orElse: () => sets.first);
  return ExerciseBlockData(
    exerciseId: 'ex',
    sets: sets,
    topWeight: top.weightKg,
    topReps: top.reps,
    isPr: pr,
  );
}

/// Plants the stored catalog PR result of set [setId], as a derivation
/// written for the set's current revisions would (`one_pr_rule_test.dart`).
Future<void> _plantPr(FixtureDatabase d, String setId) =>
    d.writeTransaction((tx) async {
      final row = (await tx.getAll(
        'SELECT s.session_id, s.revision AS sr, se.revision AS wr '
        'FROM sets s JOIN sessions se ON se.id=s.session_id WHERE s.id=?',
        [setId],
      )).single;
      await tx.execute('INSERT INTO derived_results VALUES(?,?,?,?,?,?,?,?)', [
        tx.profileId,
        'catalog-workout:${row['session_id']}:${row['wr']}:set:$setId:'
            '${row['sr']}',
        'catalog-load/1',
        'exact-context',
        localBytes({'set': setId}),
        localBytes({'is_top_set': 1, 'is_pr': 1}),
        localBytes({'compatibilityKey': 'summary-machine'}),
        DateTime.now().toUtc().toIso8601String(),
      ]);
    });

void main() {
  setUpAll(preloadAppFonts);

  Widget row(
    ExerciseBlockData block, {
    String name = 'Bench Press',
    Locale locale = const Locale('en'),
  }) => wrapL10n(
    Builder(
      builder: (context) => SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: SummaryExerciseRow(
          block: block,
          name: name,
          unit: UnitService(),
          tokens: context.tokens,
        ),
      ),
    ),
    locale: locale,
  );

  Finder rirTags() => find.byKey(const Key('summary-set-rir'));

  group('catalog rows', () {
    testWidgets('each working set with a RIR shows the tag on the right', (
      tester,
    ) async {
      await tester.pumpWidget(
        row(
          _block([
            _set(1, catalog: true, warmup: true, reps: 12),
            _set(2, catalog: true, rir: 2),
            _set(3, catalog: true),
            _set(4, catalog: true, rir: 0),
          ]),
        ),
      );
      // The warm-up and the set with no RIR show none.
      expect(rirTags(), findsNWidgets(2));
      expect(find.text('RIR 2'), findsOneWidget);
      expect(find.text('RIR 0'), findsOneWidget);
      final tag = tester.getRect(find.text('RIR 2'));
      final values = tester.getRect(
        find
            .byWidgetPredicate(
              (w) => w is RichText && w.text.toPlainText().contains('142.5'),
            )
            .first,
      );
      expect(tag.left, greaterThan(values.right));
      expect(
        tester.getRect(rirTags().first).right,
        moreOrLessEquals(800 - 16 - 16, epsilon: 1),
      );
    });

    testWidgets('a warm-up never shows one, even when a value is stored', (
      tester,
    ) async {
      await tester.pumpWidget(
        row(
          _block([
            _set(1, catalog: true, warmup: true, rir: 3),
            _set(2, catalog: true),
          ]),
        ),
      );
      expect(rirTags(), findsNothing);
      expect(find.textContaining('RIR'), findsNothing);
    });

    testWidgets('an out-of-range stored RIR shows as stored', (tester) async {
      await tester.pumpWidget(row(_block([_set(1, catalog: true, rir: 9)])));
      expect(find.text('RIR 9'), findsOneWidget);
    });

    testWidgets('the spoken line includes the RIR', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(row(_block([_set(1, catalog: true, rir: 2)])));
      final label = tester.getSemantics(rirTags()).label;
      expect(label, contains('RIR 2'));
      expect(label, contains('142.5'));
      handle.dispose();
    });
  });

  group('classic rows', () {
    testWidgets('the top set shows its RIR beside the TOP tag', (tester) async {
      await tester.pumpWidget(
        row(
          _block([
            _set(1, warmup: true, kg: 60, reps: 12),
            _set(2, kg: 100, rir: 1, top: true),
            _set(3, kg: 90, rir: 3),
          ]),
        ),
      );
      expect(rirTags(), findsOneWidget);
      expect(find.text('RIR 1'), findsOneWidget);
      expect(find.text('TOP SET'), findsOneWidget);
      expect(
        tester.getRect(find.text('RIR 1')).right,
        lessThan(tester.getRect(find.text('TOP SET')).left),
      );
    });

    testWidgets('no RIR on the top set shows no RIR text', (tester) async {
      await tester.pumpWidget(
        row(_block([_set(1, kg: 100, top: true), _set(2, kg: 90, rir: 2)])),
      );
      expect(find.textContaining('RIR'), findsNothing);
      expect(find.text('TOP SET'), findsOneWidget);
    });

    testWidgets('the unflagged top is found by weight and reps', (
      tester,
    ) async {
      await tester.pumpWidget(
        row(
          _block([
            _set(1, kg: 80, rir: 4),
            _set(2, kg: 100, rir: 1),
          ]).withTop(100, 6),
        ),
      );
      expect(find.text('RIR 1'), findsOneWidget);
      expect(find.text('RIR 4'), findsNothing);
    });

    testWidgets('a PR row shows the RIR beside the PR badge', (tester) async {
      await tester.pumpWidget(
        row(_block([_set(1, rir: 2, top: true)], pr: true)),
      );
      expect(find.text('RIR 2'), findsOneWidget);
      expect(find.text('PR'), findsOneWidget);
    });

    testWidgets('the spoken line includes the RIR', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(row(_block([_set(1, rir: 2, top: true)])));
      expect(tester.getSemantics(rirTags()).label, contains('RIR 2'));
      handle.dispose();
    });
  });

  for (final width in const [320.0, 412.0]) {
    for (final code in const ['en', 'de', 'it']) {
      for (final catalog in const [true, false]) {
        testWidgets(
          'the ${catalog ? 'catalog' : 'classic'} row holds at ${width}dp, 2x, '
          '$code',
          (tester) async {
            tester.view.physicalSize = Size(width, 900);
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.reset);
            tester.platformDispatcher.textScaleFactorTestValue = 2.0;
            addTearDown(
              tester.platformDispatcher.clearTextScaleFactorTestValue,
            );
            await tester.pumpWidget(
              row(
                _block([
                  _set(1, catalog: catalog, rir: 12, top: true, kg: 142.5),
                  _set(2, catalog: catalog, rir: 3, reps: 10),
                ], pr: true),
                name: longExercise,
                locale: Locale(code),
              ),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            expect(rirTags(), findsWidgets);
            // Every tag stays on screen, inside the row's padding.
            for (final tag in rirTags().evaluate()) {
              final rect = tester.getRect(find.byWidget(tag.widget));
              expect(rect.left, greaterThanOrEqualTo(16));
              expect(rect.right, lessThanOrEqualTo(width - 16));
            }
            expectNoSplitWords(tester, where: '$width $code catalog=$catalog');
          },
        );
      }
    }
  }

  for (final scale in [1.0, 2.0]) {
    testWidgets('the summary holds at 320dp and ${scale}x', (tester) async {
      final harness = ScreenHarness();
      addTearDown(harness.close);
      await harness.open(tester);
      setPhone(tester, width: 320, textScale: scale);
      await tester.pumpWidget(
        harness.wrap(const SessionSummaryScreen(sessionId: 's0')),
      );
      await pumpUntilFound(tester, find.text(longExercise));
      await settleReal(tester, ticks: 10);
      // Each classic row shows its top set's RIR (the seed logs RIR 1, 2, 0).
      expect(find.text('RIR 1'), findsWidgets);
      expect(find.text('RIR 0'), findsWidgets);
      await expectLayoutHoldsWhileScrolling(
        tester,
        find.byType(SessionSummaryScreen),
        'Summary 320dp ${scale}x',
      );
      await harness.unmount(tester);
    });
  }
  for (final code in const ['en', 'it', 'de', 'es']) {
    testWidgets('the summary holds at 320dp and 2.0x in $code', (tester) async {
      final harness = ScreenHarness();
      addTearDown(harness.close);
      await harness.open(tester);
      setPhone(tester, width: 320, textScale: 2.0);
      await tester.pumpWidget(
        harness.wrap(
          const SessionSummaryScreen(sessionId: 's0'),
          locale: Locale(code),
        ),
      );
      await pumpUntilFound(tester, find.text(longExercise));
      await settleReal(tester, ticks: 10);
      expect(find.byKey(const Key('summary-stats-band')), findsOneWidget);
      await expectLayoutHoldsWhileScrolling(
        tester,
        find.byType(SessionSummaryScreen),
        'Summary 320dp 2.0x $code',
      );
      await harness.unmount(tester);
    });
  }

  testWidgets('the figures sit in the shared stat band with no tile fill, '
      'each cell read as label and value', (tester) async {
    final semantics = tester.ensureSemantics();
    final harness = ScreenHarness();
    addTearDown(harness.close);
    await harness.open(tester);
    setPhone(tester, width: 412);
    await tester.pumpWidget(
      harness.wrap(const SessionSummaryScreen(sessionId: 's0')),
    );
    await pumpUntilFound(tester, find.text(longExercise));
    await settleReal(tester, ticks: 10);
    final l = AppLocalizations.of(
      tester.element(find.byType(SessionSummaryScreen)),
    );
    final band = find.byKey(const Key('summary-stats-band'));
    expect(band, findsOneWidget);
    final cells = tester.widget<StatBand>(band).cells;
    expect(
      [for (final c in cells) c.label],
      [l.summaryDuration, l.summarySets, l.summaryVolume, l.summaryPrs],
    );
    // The seeded workout: 71 minutes; the PR cell takes the accent only
    // with a PR, as the tile did.
    expect(cells[0].value, '71m');
    final prs = int.parse(cells[3].value);
    expect(cells[3].accent, prs > 0);
    // No filled tile is left around a figure.
    for (final box in tester.widgetList<DecoratedBox>(
      find.descendant(of: band, matching: find.byType(DecoratedBox)),
    )) {
      final decoration = box.decoration;
      if (decoration is BoxDecoration) {
        expect(decoration.color, isNull);
        expect(decoration.borderRadius, isNull);
      }
    }
    expect(
      tester
          .getSemantics(find.byKey(const ValueKey('summary-stat-duration')))
          .label,
      '${l.summaryDuration.toUpperCase()}\n71m',
    );
    semantics.dispose();
    await harness.unmount(tester);
  });

  testWidgets('the sets and PRs figures are the workout\'s, and only a PR '
      'figure above zero takes the accent', (tester) async {
    // The seeded workout s0: five working sets and one warm-up; a stored
    // PR result on the top set of its first exercise (s0-s1) makes one PR.
    for (final withPr in [true, false]) {
      final harness = ScreenHarness();
      await harness.open(
        tester,
        seed: (d) async {
          await seedLong(d);
          if (withPr) {
            await _plantPr(d, 's0-s1');
          }
        },
      );
      setPhone(tester, width: 412);
      await tester.pumpWidget(
        harness.wrap(const SessionSummaryScreen(sessionId: 's0')),
      );
      await pumpUntilFound(tester, find.text(longExercise));
      await settleReal(tester, ticks: 10);
      // The theme's tokens, not the summary's own expression.
      final tokens = tester.element(find.byType(SessionSummaryScreen)).tokens;
      Color? drawn(String key, String value) => tester
          .widget<Text>(
            find.descendant(
              of: find.byKey(ValueKey(key)),
              matching: find.text(value),
            ),
          )
          .style
          ?.color;
      final prs = withPr ? '1' : '0';
      expect(drawn('summary-stat-sets', '5'), tokens.text);
      expect(
        drawn('summary-stat-prs', prs),
        withPr ? tokens.accentText : tokens.text,
        reason: 'PRs $prs',
      );
      await harness.unmount(tester);
      await harness.close();
    }
  });

  // Working sets whose load is not a usable number leave the volume a known
  // subtotal: the caption says how many sets it is based on, and with none
  // known the volume shows "—".
  for (final (label, unknown) in [('one', 1), ('every', -1)]) {
    testWidgets('with $label working set unreadable the summary says what '
        'its volume is based on', (tester) async {
      final harness = ScreenHarness();
      addTearDown(harness.close);
      late int total;
      await harness.open(
        tester,
        seed: (d) async {
          await seedLong(d);
          final working = await d.getAll(
            "SELECT id FROM sets WHERE session_id = 's0' AND is_warmup = 0 "
            'ORDER BY set_number',
          );
          total = working.length;
          for (final row in unknown < 0 ? working : working.take(unknown)) {
            // The seeded sets are catalog ones: their load is read from
            // their catalog evidence, which now holds unreadable text.
            final stored = CatalogSetEvidence.fromJson(
              decodeCatalogBytes(
                (await d.get(
                      'SELECT catalog_set_bytes FROM sets WHERE id = ?',
                      [row['id']],
                    ))['catalog_set_bytes']
                    as Object,
              ),
            );
            final unreadable = CatalogSetEvidence(
              selection: stored.selection,
              metrics: {
                ...stored.metrics,
                'reported_load': CatalogMetricEvidence.fromInput(
                  'unknown',
                  metric: 'reported_load',
                  unit: 'kg',
                ),
              },
            );
            await d.execute(
              "UPDATE sets SET weight_kg = 'unknown', catalog_set_bytes = ? "
              'WHERE id = ?',
              [localBytes(unreadable.toJson()), row['id']],
            );
          }
        },
      );
      final known = unknown < 0 ? 0 : total - unknown;
      await tester.pumpWidget(
        harness.wrap(const SessionSummaryScreen(sessionId: 's0')),
      );
      await pumpUntilFound(tester, find.text(longExercise));
      await settleReal(tester, ticks: 10);
      final l = AppLocalizations.of(
        tester.element(find.byType(SessionSummaryScreen)),
      );
      expect(total, greaterThan(1));
      expect(find.text(l.plainWorkoutBasedOn(known, total)), findsOneWidget);
      expect(find.textContaining('Known subtotal'), findsNothing);
      final volumeTile = find.byKey(const ValueKey('summary-stat-volume'));
      expect(
        find.descendant(of: volumeTile, matching: find.text('—')),
        known == 0 ? findsOneWidget : findsNothing,
      );
      expect(tester.takeException(), isNull);
      await harness.unmount(tester);
    });
  }
}

extension on ExerciseBlockData {
  /// The same block with its top set named by weight and reps alone.
  ExerciseBlockData withTop(double kg, int reps) => ExerciseBlockData(
    exerciseId: exerciseId,
    sets: sets,
    topWeight: kg,
    topReps: reps,
    isPr: isPr,
  );
}
