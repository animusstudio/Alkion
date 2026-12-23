import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/session/catalog_set_values_editor.dart';
import 'package:alkion/session/live_set_card.dart';
import 'package:alkion/session/log_set_bar.dart';
import 'package:alkion/session/session_header.dart' show restNextLabel;
import 'package:alkion/session/session_manager.dart' show notificationNextName;
import 'package:alkion/units/unit_service.dart';
import 'package:alkion/widgets/ruler_picker.dart';
import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/tokens.dart';

import '../support/l10n_harness.dart';
import '../support/app_fonts.dart';
import '../support/layout_expect.dart';

const _ex = Exercise(
  id: 'lp',
  name: 'Leg press',
  slug: 'lp',
  compound: true,
  isTemplate: false,
);

BlockState _block(List<SetState> warm, List<SetState> work) => BlockState(
  exercise: _ex,
  resolved: const ResolvedSlot(
    exercise: _ex,
    workSets: 3,
    warmupSets: 1,
    repLow: 6,
    repHigh: 8,
    rirLow: 1,
    rirHigh: 1,
  ),
  warmupSets: warm,
  workingSets: work,
  expanded: true,
);

SetState _s(String id, {bool warmup = false, bool done = false}) => SetState(
  id: id,
  weightKg: warmup ? 70 : 140,
  reps: warmup ? 8 : 6,
  rir: warmup ? null : 1,
  isWarmup: warmup,
  done: done,
);

/// A catalog set in a load-and-reps context; [load] empty leaves it without
/// that value.
SetState _typed(
  String id, {
  bool warmup = false,
  bool done = false,
  String load = '18',
}) => SetState(
  id: id,
  weightKg: 0,
  reps: 0,
  rir: null,
  isWarmup: warmup,
  done: done,
  catalog: CatalogSetEvidence(
    selection: CatalogSelectionEvidence(
      exerciseId: _ex.id,
      contextId: 'machine-a',
      contextRevision: 1,
      profile: CatalogMeasurementProfileEvidence.forKey('load_reps'),
      displayLabel: 'Synthetic leg press',
      contextLabel: 'Machine A',
      resistanceSource: 'external',
      loadConvention: 'reported_mass',
    ),
    metrics: {
      'reported_load': CatalogMetricEvidence.fromInput(
        load,
        metric: 'reported_load',
        unit: 'kg',
      ),
      'repetitions': CatalogMetricEvidence.fromInput(
        '12',
        metric: 'repetitions',
        unit: 'count',
      ),
    },
  ),
);

/// [set]'s block in its selection's context, as the live workout builds it.
BlockState _catalogBlock(SetState set) => BlockState(
  exercise: _ex,
  resolved: const ResolvedSlot(
    exercise: _ex,
    workSets: 1,
    warmupSets: 0,
    repLow: 6,
    repHigh: 8,
    rirLow: 1,
    rirHigh: 1,
  ),
  catalogSelection: set.catalog!.selection,
  warmupSets: [],
  workingSets: [set],
  expanded: true,
);

/// The live card's values editor for [set], wired as the workout screen
/// wires it: each ruler or typed change is a value change of the set.
Widget _editor(ActiveSessionController c, SetState set, StateSetter setState) =>
    CatalogSetValuesEditor(
      evidence: set.catalog!,
      unit: UnitService(),
      onMetricChanged: (metric, text, unit) => setState(
        () => c.updateCatalogMetric(
          set,
          metric,
          text,
          unit: unit,
          asValueChange: true,
        ),
      ),
    );

/// The load of [set]'s evidence, exactly as typed.
Object? _load(SetState set) => set.catalog!.metrics['reported_load']?.raw;

void main() {
  setUpAll(preloadAppFonts);
  final unit = UnitService();
  final l = lookupAppLocalizations(const Locale('en'));

  for (final brightness in Brightness.values) {
    for (final code in ['en', 'de', 'es', 'it']) {
      for (final kind in ['set', 'warm-up', 'catalog', 'named']) {
        testWidgets(
          'the log action stays readable and logs once at 320dp 2x $kind $code ${brightness.name}',
          (tester) async {
            // 'named': the set's values are not on screen, so the label
            // carries them (plan 2026-12-18 D9).
            final named = kind == 'named';
            final s = switch (kind) {
              'warm-up' => _s('live', warmup: true),
              'catalog' || 'named' => _typed('live', load: '142.5'),
              _ => _s('live'),
            };
            final live = s.isWarmup
                ? (block: _block([s], []), set: s)
                : (block: _block([], [s]), set: s);
            final local = lookupAppLocalizations(Locale(code));
            final label = LogSetBar.labelFor(
              local,
              unit,
              live,
              false,
              valuesShown: !named,
            )!;
            final action = s.isWarmup
                ? local.sessionLogWarmup
                : local.sessionLogSet(1);
            expect(
              label,
              named ? '$action · 142.5\u00a0kg\u00a0×\u00a012' : action,
            );
            var logs = 0;
            await tester.pumpWidget(
              wrapL10n(
                Theme(
                  data: buildTheme(brightness, defaultWorkoutAccent),
                  child: MediaQuery(
                    data: const MediaQueryData(
                      textScaler: TextScaler.linear(2),
                    ),
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: SizedBox(
                        width: 320,
                        child: LogSetBar(
                          live: live,
                          valuesShown: !named,
                          canFinish: false,
                          unit: unit,
                          onLog: () => logs++,
                          onFinish: () {},
                        ),
                      ),
                    ),
                  ),
                ),
                locale: Locale(code),
              ),
            );
            final bar = find.byKey(const Key('log-set-bar'));
            expect(tester.getSize(bar).height, greaterThanOrEqualTo(48));
            final paragraph = tester.renderObject<RenderParagraph>(
              find.text(label),
            );
            expect(paragraph.didExceedMaxLines, isFalse);
            expect(paragraph.text.toPlainText(), label);
            if (named) {
              // The values stay whole on one line: a line never ends
              // inside "142.5 kg × 12".
              final values = label.indexOf('142.5');
              final lines = {
                for (var i = values; i < label.length; i++)
                  paragraph
                      .getBoxesForSelection(
                        TextSelection(baseOffset: i, extentOffset: i + 1),
                      )
                      .first
                      .top,
              };
              expect(lines, hasLength(1), reason: label);
            }
            expect(tester.getSemantics(bar).label, label);
            expectNoSplitWords(tester);
            final button = tester.widget<FilledButton>(bar);
            final background = button.style!.backgroundColor!.resolve({})!;
            final foreground = button.style!.foregroundColor!.resolve({})!;
            final a = background.computeLuminance(),
                b = foreground.computeLuminance();
            expect(
              a > b ? (a + .05) / (b + .05) : (b + .05) / (a + .05),
              greaterThanOrEqualTo(4.5),
            );
            await tester.tap(bar);
            expect(logs, 1);
            if (kind == 'set') {
              expect(s.weightKg, 140);
              expect(s.reps, 6);
            }
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }

  group('labelFor', () {
    final w = _s('w', warmup: true);
    final a1 = _s('a1', done: true);
    final a2 = _s('a2');
    final b = _block([w], [a1, a2]);

    test('pending working set', () {
      expect(
        LogSetBar.labelFor(l, unit, (block: b, set: a2), true),
        'Log set 2',
      );
    });
    test('pending warm-up', () {
      expect(
        LogSetBar.labelFor(l, unit, (block: b, set: w), false),
        'Log warm-up',
      );
    });
    test('catalog sets read like classic ones, with or without values', () {
      final tw = _typed('tw', warmup: true);
      final t1 = _typed('t1', done: true);
      final t2 = _typed('t2');
      final empty = _typed('t3', load: '');
      final typed = _block([tw], [t1, t2, empty]);
      String? label(SetState s) =>
          LogSetBar.labelFor(l, unit, (block: typed, set: s), true);
      expect(label(t2), 'Log set 2');
      expect(label(empty), 'Log set 3');
      expect(label(tw), 'Log warm-up');
      expect(label(t1), 'Update set 1');
    });
    test('with the values not on screen the label names them, each value '
        'whole on its line', () {
      final tw = _typed('tw', warmup: true, load: '10');
      final t1 = _typed('t1', done: true);
      final t2 = _typed('t2', load: '20.5');
      final repsOnly = _typed('t3', load: '');
      final none = _typed('t4')
        ..catalog = CatalogSetEvidence(
          selection: t1.catalog!.selection,
          metrics: const {},
        );
      final typed = _block([tw], [t1, t2, repsOnly, none]);
      String? label(SetState s) => LogSetBar.labelFor(
        l,
        unit,
        (block: typed, set: s),
        true,
        valuesShown: false,
      );
      expect(label(t2), 'Log set 2 · 20.5\u00a0kg\u00a0×\u00a012');
      expect(label(tw), 'Log warm-up · 10\u00a0kg\u00a0×\u00a012');
      expect(label(t1), 'Update set 1 · 18\u00a0kg\u00a0×\u00a012');
      expect(label(repsOnly), 'Log set 3 · 12\u00a0reps');
      expect(label(none), 'Log set 4', reason: 'no valid value to name');
      // Two values: the label may wrap between them, not inside one.
      final timed = _typed('t5')
        ..catalog = CatalogSetEvidence(
          selection: CatalogSelectionEvidence(
            exerciseId: _ex.id,
            contextId: 'track',
            contextRevision: 1,
            profile: CatalogMeasurementProfileEvidence.forKey(
              'duration_distance_optional',
            ),
            displayLabel: 'Synthetic run',
          ),
          metrics: {
            'duration': CatalogMetricEvidence.fromInput(
              '65.25',
              metric: 'duration',
              unit: 's',
            ),
            'distance': CatalogMetricEvidence.fromInput(
              '100.125',
              metric: 'distance',
              unit: 'm',
            ),
          },
        );
      expect(
        LogSetBar.labelFor(
          l,
          unit,
          (block: _block([], [timed]), set: timed),
          true,
          valuesShown: false,
        ),
        'Log set 1 · 65.25\u00a0s · 100.125\u00a0m',
      );
      // A set without catalog data (old data) names its stored values.
      expect(
        LogSetBar.labelFor(
          l,
          unit,
          (block: b, set: a2),
          true,
          valuesShown: false,
        ),
        'Log set 2 · 140kg\u00a0×\u00a06',
      );
      expect(
        LogSetBar.labelFor(l, unit, null, true, valuesShown: false),
        'Finish workout',
      );
      // What the bar names is what the rest row's Next line names.
      for (final s in [tw, t2, repsOnly, none, timed, a2]) {
        expect(
          label(s)!.replaceAll('\u00a0', ' '),
          s == none ? 'Log set 4' : endsWith(' · ${liveSetValues(l, unit, s)}'),
        );
      }
    });

    test('logged working set being corrected', () {
      expect(
        LogSetBar.labelFor(l, unit, (block: b, set: a1), true),
        'Update set 1',
      );
    });
    test('logged warm-up being corrected', () {
      final dw = _s('dw', warmup: true, done: true);
      expect(
        LogSetBar.labelFor(l, unit, (block: _block([dw], []), set: dw), true),
        'Update warm-up',
      );
    });
    test('nothing live: finish when possible, hidden otherwise', () {
      expect(LogSetBar.labelFor(l, unit, null, true), 'Finish workout');
      expect(LogSetBar.labelFor(l, unit, null, false), isNull);
    });
  });

  // Plan 2026-12-18 D9, A12: one source for the bar's set and its values.
  test('the bar, the rest row and the notification name the same set, with '
      'the same seeded and carried values', () {
    final selection = _typed('x').catalog!.selection;
    BlockState built() => buildCatalogBlock(
      resolved: const ResolvedSlot(
        exercise: _ex,
        workSets: 3,
        warmupSets: 0,
        repLow: 6,
        repHigh: 8,
        rirLow: null,
        rirHigh: null,
      ),
      selection: selection,
    );
    final first = built();
    final c = ActiveSessionController()
      ..seedForTest(
        SessionDraft(
          templateId: null,
          name: 'W',
          focus: '',
          startedAt: DateTime(2026, 9, 24),
          blocks: [first, built()],
        ),
      );
    addTearDown(c.dispose);
    String bar() => LogSetBar.labelFor(
      l,
      unit,
      c.liveSet,
      false,
      valuesShown: false,
    )!.replaceAll('\u00a0', ' ');
    String rest() => restNextLabel(l, unit, c.nextPendingSet);
    final sets = first.workingSets;

    // Seeded: nothing typed yet.
    expect(c.nextPendingSet!.set, same(c.liveSet!.set));
    expect(bar(), 'Log set 1 · 0 kg × 8');
    expect(rest(), 'Next · Synthetic leg press · Set 1 · 0 kg × 8');
    expect(notificationNextName(c), 'Synthetic leg press');

    // Carried: the logged values moved to the sets that follow.
    c.updateCatalogMetric(sets[0], 'reported_load', '42.5', unit: 'kg');
    c.updateCatalogMetric(sets[0], 'repetitions', '9');
    c.logLivePart();
    expect(c.nextPendingSet!.set, same(c.liveSet!.set));
    expect(bar(), 'Log set 2 · 42.5 kg × 9');
    expect(rest(), 'Next · Set 2 · 42.5 kg × 9');

    // A later set the user tapped is the bar's set and the next one.
    c.focusSet(sets[2]);
    c.closeLiveSet();
    expect(c.nextPendingSet!.set, same(sets[2]));
    expect(bar(), 'Log set 3 · 42.5 kg × 9');
    expect(rest(), 'Next · Set 3 · 42.5 kg × 9');

    // A logged set under correction is the bar's set; it is never "next".
    c.focusSet(sets[0]);
    expect(bar(), 'Update set 1 · 42.5 kg × 9');
    expect(rest(), 'Next · Set 2 · 42.5 kg × 9');

    // In pounds a seed is 0 lb everywhere; a carried value keeps its unit.
    c.loadUnit = 'lb';
    c.logLivePart();
    c.logLivePart();
    c.logLivePart();
    expect(bar(), 'Log set 1 · 0 lb × 8');
    expect(rest(), 'Next · Synthetic leg press · Set 1 · 0 lb × 8');
    expect(notificationNextName(c), 'Synthetic leg press');
  });

  testWidgets('the bar is 56dp tall, labelled, and logs on tap', (
    tester,
  ) async {
    final s = _s('a1');
    var logs = 0;
    await tester.pumpWidget(
      wrapL10n(
        Align(
          alignment: Alignment.bottomCenter,
          child: LogSetBar(
            live: (block: _block([], [s]), set: s),
            canFinish: false,
            unit: unit,
            onLog: () => logs++,
            onFinish: () {},
          ),
        ),
      ),
    );
    final bar = find.byKey(const Key('log-set-bar'));
    expect(tester.getSize(bar).height, 56);
    expect(find.text('Log set 1'), findsOneWidget);
    expect(find.bySemanticsLabel('Log set 1'), findsOneWidget);
    expect(
      tester.getSemantics(bar),
      matchesSemantics(
        label: 'Log set 1',
        isButton: true,
        hasEnabledState: true,
        isEnabled: true,
        hasTapAction: true,
      ),
    );
    await tester.tap(bar);
    expect(logs, 1);
  });

  testWidgets('renders nothing when there is nothing to log or finish', (
    tester,
  ) async {
    await tester.pumpWidget(
      wrapL10n(
        LogSetBar(
          live: null,
          canFinish: false,
          unit: unit,
          onLog: () {},
          onFinish: () {},
        ),
      ),
    );
    expect(find.byKey(const Key('log-set-bar')), findsNothing);
  });

  testWidgets('with nothing live it finishes', (tester) async {
    var finishes = 0;
    await tester.pumpWidget(
      wrapL10n(
        Align(
          alignment: Alignment.bottomCenter,
          child: LogSetBar(
            live: null,
            canFinish: true,
            unit: unit,
            onLog: () {},
            onFinish: () => finishes++,
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('log-set-bar')));
    expect(finishes, 1);
  });

  testWidgets('the bar logs exactly what the load ruler shows', (tester) async {
    final s = _typed('a1', load: '140');
    final block = _catalogBlock(s);
    final c = ActiveSessionController()
      ..seedForTest(
        SessionDraft(
          templateId: null,
          name: 'W',
          focus: '',
          startedAt: DateTime(2026, 9, 24),
          blocks: [block],
        ),
      );
    await tester.pumpWidget(
      wrapL10n(
        StatefulBuilder(
          builder: (context, setState) => Column(
            children: [
              LiveSetCard(
                set: s,
                exercise: _ex,
                lastTop: null,
                now: DateTime.now(),
                unit: unit,
                onChanged: () => setState(() => c.valueChanged(s)),
                onMarkNotDone: () {},
                valuesEditor: _editor(c, s, setState),
              ),
              const Spacer(),
              LogSetBar(
                live: c.liveSet,
                canFinish: c.canFinish,
                unit: unit,
                onLog: () => setState(() => c.logLivePart()),
                onFinish: () {},
              ),
            ],
          ),
        ),
      ),
    );
    // ~180 dp/s: comfortably above the 120 dp/s zoom-in threshold and below
    // the 300 dp/s fling dead zone, so it stays a plain 2-step coarse swipe.
    await tester.timedDrag(
      find.byKey(const Key('catalog-ruler-reported_load')),
      const Offset(-2 * RulerPicker.defaultItemExtent, 0),
      const Duration(milliseconds: 800),
    );
    await tester.pumpAndSettle();
    // The label names the set; the value is on the card.
    expect(find.text('Log set 1'), findsOneWidget);
    await tester.tap(find.byKey(const Key('log-set-bar')));
    await tester.pump();
    expect(_load(s), '142');
    expect(s.done, isTrue);
  });

  testWidgets(
    'tapping the bar mid-fling logs the value shown and stops the tape',
    (tester) async {
      final s = _typed('a1', load: '140');
      final block = _catalogBlock(s);
      final c = ActiveSessionController()
        ..seedForTest(
          SessionDraft(
            templateId: null,
            name: 'W',
            focus: '',
            startedAt: DateTime(2026, 9, 24),
            blocks: [block],
          ),
        );
      await tester.pumpWidget(
        wrapL10n(
          StatefulBuilder(
            builder: (context, setState) => Column(
              children: [
                LiveSetCard(
                  set: s,
                  exercise: _ex,
                  lastTop: null,
                  now: DateTime.now(),
                  unit: unit,
                  onChanged: () => setState(() => c.valueChanged(s)),
                  onMarkNotDone: () {},
                  valuesEditor: _editor(c, s, setState),
                ),
                const Spacer(),
                LogSetBar(
                  live: c.liveSet,
                  canFinish: c.canFinish,
                  unit: unit,
                  onLog: () => setState(() => c.logLivePart()),
                  onFinish: () {},
                ),
              ],
            ),
          ),
        ),
      );
      await tester.fling(
        find.byKey(const Key('catalog-ruler-reported_load')),
        const Offset(-150, 0),
        3000,
      );
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 16));
      final shown = _load(s);
      await tester.tap(find.byKey(const Key('log-set-bar')));
      await tester.pumpAndSettle();
      expect(s.done, isTrue);
      expect(
        _load(s),
        shown,
        reason: 'the fling kept writing after the set was logged',
      );
    },
  );

  testWidgets('a long German label ellipsises on a narrow phone', (
    tester,
  ) async {
    final s = _s('a1');
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(
          size: Size(320, 800),
          textScaler: TextScaler.linear(1.3),
        ),
        child: wrapL10n(
          Align(
            alignment: Alignment.bottomCenter,
            child: SizedBox(
              width: 320,
              child: LogSetBar(
                live: (block: _block([], [s]), set: s),
                canFinish: false,
                unit: unit,
                onLog: () {},
                onFinish: () {},
              ),
            ),
          ),
          locale: const Locale('de'),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  });
}
