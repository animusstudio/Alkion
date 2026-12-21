import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/session/catalog_set_values_editor.dart';
import 'package:alkion/session/log_set_bar.dart';
import 'package:alkion/session/set_line.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:alkion/widgets/ruler_picker.dart';

import '../support/app_fonts.dart';
import '../support/catalog_rows.dart';
import '../support/l10n_harness.dart';

// P7: the busy Finish bar, set-line and RIR semantics and the coarse
// duration/distance rulers.

final AppLocalizations _l = lookupAppLocalizations(const Locale('en'));

/// A catalog set of [load] kg × [reps], as every live set is.
SetState _s({
  bool done = false,
  bool warmup = false,
  int? rir = 1,
  String load = '140',
  String reps = '6',
}) => syntheticLiveSet(
  's1',
  syntheticSelection('press'),
  load: load,
  reps: reps,
  rir: warmup ? null : rir,
  warmup: warmup,
  done: done,
);

void main() {
  setUpAll(preloadAppFonts);

  group('Finish bar', () {
    Widget bar({required bool busy, VoidCallback? onFinish}) => wrapL10n(
      Scaffold(
        bottomNavigationBar: LogSetBar(
          live: null,
          canFinish: true,
          busy: busy,
          unit: UnitService(),
          onLog: () {},
          onFinish: onFinish ?? () {},
        ),
      ),
    );

    testWidgets('busy: disabled, labelled, live and visibly working', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      var finishes = 0;
      await tester.pumpWidget(bar(busy: true, onFinish: () => finishes++));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text(_l.sessionFinishSaving), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byKey(const Key('log-set-bar'))),
        isA<FilledButton>().having((b) => b.onPressed, 'onPressed', isNull),
      );
      expect(find.byKey(const Key('log-set-bar-progress')), findsOneWidget);
      final data = tester
          .getSemantics(find.bySemanticsLabel(_l.sessionFinishSaving))
          .getSemanticsData();
      expect(data.flagsCollection.isLiveRegion, isTrue);
      expect(data.hasAction(SemanticsAction.tap), isFalse);
      await tester.tap(find.byKey(const Key('log-set-bar')));
      expect(finishes, 0);
      handle.dispose();
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('busy under reduced motion shows no spinner', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures.allOn;
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await tester.pumpWidget(bar(busy: true));
      expect(find.text(_l.sessionFinishSaving), findsOneWidget);
      expect(find.byKey(const Key('log-set-bar-progress')), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('idle: Finish is tappable', (tester) async {
      var finishes = 0;
      await tester.pumpWidget(bar(busy: false, onFinish: () => finishes++));
      expect(find.text(_l.sessionFinishWorkout), findsOneWidget);
      await tester.tap(find.byKey(const Key('log-set-bar')));
      expect(finishes, 1);
    });
  });

  group('set line semantics', () {
    Widget line(SetState s, {int idx = 1}) => SetLine(
      set: s,
      workIndex: s.isWarmup ? -1 : idx,
      isLiveTop: false,
      isLivePr: false,
      showRirPrompt: false,
      onTap: () {},
      onRir: (_) {},
    );

    for (final (name, set, idx, label) in [
      ('logged', _s(done: true), 1, 'Set 1, 140 kg × 6, RIR 1, done'),
      // A pending line shows its values dimmed and reads them, then its
      // state (plan 2026-12-18 D2, A4).
      ('pending', _s(), 3, 'Set 3, 140 kg × 6, not done'),
      (
        'warm-up',
        _s(warmup: true, load: '70', reps: '8'),
        -1,
        'Warm-up, 70 kg × 8, not done',
      ),
      (
        'logged warm-up',
        _s(warmup: true, load: '70', reps: '8', done: true),
        -1,
        'Warm-up, 70 kg × 8, done',
      ),
    ]) {
      testWidgets('a $name line reads its state', (tester) async {
        final handle = tester.ensureSemantics();
        await tester.pumpWidget(wrapL10n(line(set, idx: idx)));
        final data = tester
            .getSemantics(find.byType(SetLine))
            .getSemanticsData();
        expect(data.label, label);
        expect(data.flagsCollection.isButton, isTrue);
        handle.dispose();
      });
    }

    test('a logged set without values reads as no value, never zero', () {
      final set = _s(done: true)
        ..catalog = CatalogSetEvidence(
          selection: syntheticSelection('press'),
          metrics: const {},
        );
      expect(setLineSemanticsLabel(_l, set, 2), 'Set 2, no value, RIR 1, done');
    });
  });

  group('coarse catalog rulers', () {
    CatalogSetEvidence evidence() => CatalogSetEvidence(
      selection: CatalogSelectionEvidence(
        exerciseId: 'synthetic',
        contextId: 'track',
        contextRevision: 1,
        profile: CatalogMeasurementProfileEvidence.forKey(
          'duration_distance_optional',
        ),
        displayLabel: 'Synthetic run',
      ),
      metrics: {
        'duration': CatalogMetricEvidence.fromInput(
          '60',
          metric: 'duration',
          unit: 's',
        ),
        'distance': CatalogMetricEvidence.fromInput(
          '400',
          metric: 'distance',
          unit: 'm',
        ),
      },
    );

    testWidgets('duration steps 5 s and distance 10 m, with no fine zoom', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrapL10n(
          SingleChildScrollView(
            child: CatalogSetValuesEditor(
              evidence: evidence(),
              unit: UnitService(),
              onMetricChanged: (metric, text, unit) {},
            ),
          ),
        ),
      );
      for (final (metric, step) in [('duration', 5.0), ('distance', 10.0)]) {
        final ruler = tester.widget<RulerPicker>(
          find.byKey(ValueKey('catalog-ruler-$metric')),
        );
        expect(ruler.step, step, reason: metric);
        expect(ruler.fineStep, isNull, reason: metric);
      }
    });
  });
}
