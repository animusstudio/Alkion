import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:alkion/catalog_ui/catalog_set_format.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/session/set_line.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/widgets/tag.dart';

import '../support/app_fonts.dart';
import '../support/l10n_harness.dart';
import '../support/layout_expect.dart';
import '../support/rir_expect.dart';
import 'package:alkion/widgets/rir_picker.dart';
import '../support/fold_trace.dart';

/// A catalog set of [load] [unit] × [reps], as every live set is.
SetState _s({
  bool done = false,
  bool warmup = false,
  int? rir = 1,
  String load = '140',
  String reps = '6',
  String unit = 'kg',
}) => SetState(
  id: 's1',
  weightKg: 0,
  reps: 0,
  rir: warmup ? null : rir,
  isWarmup: warmup,
  done: done,
  catalog: _typed(
    metrics: {
      'reported_load': _q('reported_load', load, unit),
      'repetitions': _q('repetitions', reps),
    },
  ),
)..weightUnavailable = true;

CatalogSetEvidence _typed({
  String profile = 'load_reps',
  Map<String, CatalogMetricEvidence> metrics = const {},
}) => CatalogSetEvidence(
  selection: CatalogSelectionEvidence(
    exerciseId: 'synthetic-exercise',
    contextId: 'synthetic-context',
    contextRevision: 1,
    displayLabel: 'Synthetic press',
    contextLabel: 'Machine A',
    profile: CatalogMeasurementProfileEvidence.forKey(profile),
  ),
  metrics: metrics,
);

CatalogMetricEvidence _q(String metric, String raw, [String? unit]) =>
    CatalogMetricEvidence.fromInput(
      raw,
      metric: metric,
      unit: unit ?? CatalogMetricEvidence.defaultUnit(metric),
    );

void main() {
  setUpAll(preloadAppFonts);

  late int taps;
  late List<int?> rirs;
  setUp(() {
    taps = 0;
    rirs = [];
  });

  Widget line(
    SetState s, {
    bool prompt = false,
    bool top = false,
    int idx = 1,
    String? variant,
    bool next = false,
  }) => SetLine(
    set: s,
    workIndex: s.isWarmup ? -1 : idx,
    isLiveTop: top,
    isLivePr: false,
    showRirPrompt: prompt,
    next: next,
    onTap: () => taps++,
    onRir: rirs.add,
    variantLabel: variant,
  );

  /// The colour of the measured numbers of the line's compact [values].
  Color? valueColor(WidgetTester tester, String values) =>
      (tester.widget<Text>(find.text(values)).textSpan! as TextSpan)
          .children!
          .first
          .style!
          .color;

  testWidgets(
    'the whole row carries button semantics but keeps its text readable',
    (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(wrapL10n(line(_s(done: true), top: true)));
      final node = tester.getSemantics(find.byType(SetLine));
      expect(node.flagsCollection.isButton, isTrue);
      expect(find.text('140 kg × 6'), findsOneWidget);
      expect(find.text('TOP SET'), findsOneWidget);
      handle.dispose();
    },
  );

  // Plan 2026-12-18 D2, A4: a pending row shows the values it opens with,
  // dimmed, where it was blank; a logged row is unchanged.
  testWidgets('a pending line is a 48dp tap target showing its values '
      'dimmed; a logged line shows them in the text colour', (tester) async {
    final tokens = WorkoutTokens.dark(accents[0]);
    await tester.pumpWidget(wrapL10n(line(_s())));
    expect(find.text('140 kg × 6'), findsOneWidget);
    expect(valueColor(tester, '140 kg × 6'), tokens.dim);
    expect(find.textContaining('RIR'), findsNothing);
    expect(find.text('1'), findsOneWidget);
    expect(
      tester.getSize(find.byType(SetLine)).height,
      greaterThanOrEqualTo(48),
    );
    await tester.tap(find.byType(SetLine));
    expect(taps, 1);

    await tester.pumpWidget(wrapL10n(line(_s(done: true))));
    expect(valueColor(tester, '140 kg × 6'), tokens.text);
  });

  testWidgets('a pending catalog line shows its compact values and reads '
      'them with "not done": no exercise, no prompt', (tester) async {
    final set = _s()
      ..catalog = _typed(
        profile: 'load_reps',
        metrics: {
          'reported_load': _q('reported_load', '18'),
          'repetitions': _q('repetitions', '12'),
        },
      );
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(wrapL10n(line(set, idx: 2)));
    final l = AppLocalizations.of(tester.element(find.byType(SetLine)));
    expect(find.text(l.catalogRequired), findsNothing);
    expect(find.textContaining('Synthetic press'), findsNothing);
    expect(find.textContaining('Machine A'), findsNothing);
    expect(find.text('18 kg × 12'), findsOneWidget);
    expect(find.byKey(const Key('set-line-rir')), findsNothing);
    final node = tester.getSemantics(find.byType(SetLine));
    expect(node.getSemanticsData().label, 'Set 2, 18 kg × 12, not done');
    expect(node.flagsCollection.isSelected, Tristate.none);
    await tester.tap(find.byType(SetLine));
    expect(taps, 1);
    handle.dispose();
  });

  for (final code in ['en', 'it', 'de', 'es']) {
    testWidgets('a pending line reads its values with "not done" ($code)', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        wrapL10n(line(_s(), idx: 3), locale: Locale(code)),
      );
      final l = lookupAppLocalizations(Locale(code));
      expect(
        tester.getSemantics(find.byType(SetLine)).getSemanticsData().label,
        '${l.sessionSetSpoken(3)}, 140 kg × 6, ${l.sessionSetStateNotDone}',
      );
      handle.dispose();
    });
  }

  testWidgets('a pending line with no valid value shows none and reads only '
      'its state', (tester) async {
    final handle = tester.ensureSemantics();
    final set = _s()..catalog = _typed(profile: 'duration_load_optional');
    await tester.pumpWidget(wrapL10n(line(set)));
    expect(find.text('—'), findsNothing);
    expect(find.byType(CatalogSetText), findsNothing);
    expect(
      tester.getSemantics(find.byType(SetLine)).getSemanticsData().label,
      'Set 1, not done',
    );
    // Logged with no valid value, it says so, as before.
    await tester.pumpWidget(wrapL10n(line(set..done = true)));
    expect(find.text('—'), findsOneWidget);
    expect(
      tester.getSemantics(find.byType(SetLine)).getSemanticsData().label,
      'Set 1, no value, RIR 1, done',
    );
    handle.dispose();
  });

  testWidgets('the closed row of the log bar\'s set is read as selected', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(wrapL10n(line(_s(), next: true)));
    final node = tester.getSemantics(find.byType(SetLine));
    expect(node.flagsCollection.isSelected, Tristate.isTrue);
    expect(node.flagsCollection.isButton, isTrue);
    expect(node.getSemanticsData().label, 'Set 1, 140 kg × 6, not done');
    handle.dispose();
  });

  testWidgets(
    'a logged catalog line shows the compact form, RIR as a muted tag, and '
    'never the exercise name',
    (tester) async {
      final set = _s(done: true, rir: 2)
        ..catalog = _typed(
          metrics: {
            'reported_load': _q('reported_load', '18'),
            'repetitions': _q('repetitions', '12'),
          },
        );
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(wrapL10n(line(set, idx: 2)));
      expect(find.text('18 kg × 12'), findsOneWidget);
      expect(find.textContaining('Load (kg)'), findsNothing);
      expect(find.textContaining('Synthetic press'), findsNothing);
      final tag = tester.widget<Tag>(find.byKey(const Key('set-line-rir')));
      expect((tag.label, tag.tone), ('RIR 2', TagTone.mute));
      expect(
        tester.getSemantics(find.byType(SetLine)).getSemanticsData().label,
        'Set 2, 18 kg × 12, RIR 2, done',
      );
      handle.dispose();
    },
  );

  testWidgets('a different variant shows once, dim, and is read after the '
      'name', (tester) async {
    final set = _s(done: true, rir: null)
      ..catalog = _typed(
        metrics: {
          'reported_load': _q('reported_load', '40', 'lb'),
          'repetitions': _q('repetitions', '8'),
        },
      );
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      wrapL10n(line(set, idx: 3, variant: 'Cable · Machine B')),
    );
    expect(find.text('Cable · Machine B'), findsOneWidget);
    expect(find.text('40 lb × 8'), findsOneWidget);
    expect(
      tester.getSemantics(find.byType(SetLine)).getSemanticsData().label,
      'Set 3, Cable · Machine B, 40 lb × 8, done',
    );
    handle.dispose();
  });

  testWidgets('a pending line in a different variant shows it with its '
      'values and reads it after the name', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(wrapL10n(line(_s(), variant: 'Machine B')));
    expect(find.text('Machine B'), findsOneWidget);
    expect(find.text('140 kg × 6'), findsOneWidget);
    expect(
      tester.getSemantics(find.byType(SetLine)).getSemanticsData().label,
      'Set 1, Machine B, 140 kg × 6, not done',
    );
    handle.dispose();
  });

  testWidgets('a logged line in a different variant shows it once, dim', (
    tester,
  ) async {
    await tester.pumpWidget(
      wrapL10n(line(_s(done: true), variant: 'Machine B')),
    );
    expect(find.text('Machine B'), findsOneWidget);
  });

  testWidgets('a logged line shows its RIR and the TOP tag', (tester) async {
    await tester.pumpWidget(wrapL10n(line(_s(done: true), top: true)));
    expect(find.text('RIR 1'), findsOneWidget);
    expect(find.text('TOP SET'), findsOneWidget);
  });

  testWidgets('tapping the selected chip in the strip clears the RIR', (
    tester,
  ) async {
    await tester.pumpWidget(wrapL10n(line(_s(done: true), prompt: true)));
    await tester.pumpAndSettle();
    expect(find.text('Clear RIR'), findsNothing);
    await tester.tap(find.byKey(const Key('rir-1')));
    expect(rirs, [null]);
    expect(taps, 0);
  });

  testWidgets('a logged working set with no RIR shows no RIR text', (
    tester,
  ) async {
    await tester.pumpWidget(wrapL10n(line(_s(done: true, rir: null))));
    expect(find.text('140 kg × 6'), findsOneWidget);
    expect(find.textContaining('RIR'), findsNothing);
  });

  testWidgets(
    'the RIR strip shows 48dp chips; a chip tap sets RIR, not focus',
    (tester) async {
      await tester.pumpWidget(wrapL10n(line(_s(done: true), prompt: true)));
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byKey(const Key('rir-2'))).height, 48);
      await tester.tap(find.byKey(const Key('rir-2')));
      expect(rirs, [2]);
      expect(taps, 0);
    },
  );

  // The line's width in a block on a 320dp and a 412dp phone (the list
  // padding, block border and sets padding take 58dp), and the chip rows
  // the strip must fall into there.
  for (final (width, scale, rows) in const [
    (262.0, 1.0, 2),
    (262.0, 2.0, 2),
    (354.0, 1.0, 1),
    (354.0, 2.0, 2),
  ]) {
    testWidgets(
      'every RIR chip is at least 48x48 at ${width.toInt()}dp / ${scale}x, '
      'in $rows row${rows == 1 ? '' : 's'}',
      (tester) async {
        await tester.pumpWidget(
          MediaQuery(
            data: MediaQueryData(
              size: Size(width + 58, 900),
              textScaler: TextScaler.linear(scale),
            ),
            child: wrapL10n(
              SizedBox(width: width, child: line(_s(done: true), prompt: true)),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(expectRirChipsAtLeast48(tester), rows);
      },
    );
  }

  testWidgets('in two rows the RIR caption sits level with the first', (
    tester,
  ) async {
    await tester.pumpWidget(
      wrapL10n(SizedBox(width: 262, child: line(_s(done: true), prompt: true))),
    );
    await tester.pumpAndSettle();
    expect(expectRirChipsAtLeast48(tester), 2);
    expectCaptionOnFirstRirRow(tester, find.text('RIR'));
  });

  testWidgets(
    'a tap in the gap between the chip rows neither sets RIR nor focuses the set',
    (tester) async {
      await tester.pumpWidget(
        wrapL10n(
          SizedBox(width: 262, child: line(_s(done: true), prompt: true)),
        ),
      );
      await tester.pumpAndSettle();
      final top = tester.getRect(find.byKey(const Key('rir-0')));
      final bottom = tester.getRect(find.byKey(const Key('rir-3')));
      expect(bottom.top, greaterThan(top.bottom)); // two rows, with a gap
      await tester.tapAt(Offset(top.center.dx, (top.bottom + bottom.top) / 2));
      await tester.pumpAndSettle();
      expect(taps, 0);
      expect(rirs, isEmpty);
    },
  );

  // In two rows the strip has blank space the chips don't cover: beside the
  // second row, under the caption, and the strip's bottom padding. A tap
  // there would turn the logged set back into the live card.
  testWidgets(
    'a tap in the strip beside or below the chips neither sets RIR nor focuses the set',
    (tester) async {
      await tester.pumpWidget(
        wrapL10n(
          SizedBox(width: 262, child: line(_s(done: true), prompt: true)),
        ),
      );
      await tester.pumpAndSettle();
      expect(expectRirChipsAtLeast48(tester), 2);
      final lineRect = tester.getRect(find.byType(SetLine));
      final second = tester.getRect(find.byKey(const Key('rir-3')));
      final beside = Offset(second.left - 6, second.center.dy);
      final below = Offset(
        tester.getRect(find.byKey(const Key('rir-4'))).center.dx,
        second.bottom + 4,
      );
      for (final (where, point) in [
        ('beside the second row', beside),
        ('in the bottom padding', below),
      ]) {
        expect(lineRect.contains(point), isTrue, reason: where);
        await tester.tapAt(point);
        await tester.pumpAndSettle();
        expect(taps, 0, reason: where);
        expect(rirs, isEmpty, reason: where);
      }
    },
  );

  testWidgets('a warm-up never shows the RIR strip and shows its tag', (
    tester,
  ) async {
    await tester.pumpWidget(
      wrapL10n(line(_s(done: true, warmup: true), prompt: true)),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('rir-0')), findsNothing);
    expect(find.text('WARM-UP'), findsOneWidget);
  });

  testWidgets('a pending warm-up shows its tag and its values dimmed, no '
      'index', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(wrapL10n(line(_s(warmup: true))));
    expect(find.text('WARM-UP'), findsOneWidget);
    expect(
      valueColor(tester, '140 kg × 6'),
      WorkoutTokens.dark(accents[0]).dim,
    );
    expect(find.text('W'), findsNothing);
    expect(
      tester.getSemantics(find.byType(SetLine)).getSemanticsData().label,
      'Warm-up, 140 kg × 6, not done',
    );
    handle.dispose();
  });

  testWidgets('a tap on the strip RIR caption explains RIR, not focus', (
    tester,
  ) async {
    await tester.pumpWidget(wrapL10n(line(_s(done: true), prompt: true)));
    await tester.pumpAndSettle();
    final l = lookupAppLocalizations(const Locale('en'));
    await tester.tap(find.text('RIR'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(l.plainWorkoutRirHint), findsOneWidget);
    expect(taps, 0);
    expect(rirs, isEmpty);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets(
    'the logged value takes the full row width instead of ellipsising',
    (tester) async {
      // A done TOP working set with both the inline RIR text and the TOP tag
      // showing (the widest realistic combination), at a width whose free
      // space the old Flexible-vs-Spacer 50/50 split couldn't fit into.
      await tester.pumpWidget(
        wrapL10n(
          SizedBox(
            width: 380,
            child: line(_s(done: true, load: '142.5', reps: '10'), top: true),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final para = tester.renderObject<RenderParagraph>(
        find.text('142.5 kg × 10'),
      );
      expect(para.didExceedMaxLines, isFalse);
    },
  );

  testWidgets('no overflow at 320dp / 1.3× (it)', (tester) async {
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(
          size: Size(320, 800),
          textScaler: TextScaler.linear(1.3),
        ),
        child: wrapL10n(
          SizedBox(
            width: 260,
            child: line(_s(done: true), prompt: true, top: true),
          ),
          locale: const Locale('it'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  for (final lb in [true, false]) {
    for (final width in [320.0, 412.0]) {
      for (final pr in [false, true]) {
        testWidgets(
          'a logged ${pr ? 'PR' : 'TOP'} row shows weight and reps whole at '
          '${width.toInt()}dp / 2.0x in ${lb ? 'lb' : 'kg'}',
          (tester) async {
            tester.view.physicalSize = Size(width, 900);
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.reset);
            final reps = lb ? 10 : 12;
            final set = _s(
              done: true,
              rir: 2,
              load: lb ? '65' : '142.5',
              reps: '$reps',
              unit: lb ? 'lb' : 'kg',
            );
            await tester.pumpWidget(
              MediaQuery(
                data: MediaQueryData(
                  size: Size(width, 900),
                  textScaler: const TextScaler.linear(2.0),
                ),
                child: wrapL10n(
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: SetLine(
                      set: set,
                      workIndex: 1,
                      isLiveTop: !pr,
                      isLivePr: pr,
                      showRirPrompt: false,
                      onTap: () {},
                      onRir: (_) {},
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            final paras = find
                .byType(RichText)
                .evaluate()
                .map((e) => e.renderObject)
                .whereType<RenderParagraph>()
                .where((p) => p.text.toPlainText().contains('×'))
                .toList();
            expect(paras, hasLength(1));
            final p = paras.single;
            final plain = p.text.toPlainText();
            expect(plain, endsWith('$reps'));
            expect(plain, isNot(contains('…')));
            expect(p.didExceedMaxLines, isFalse);
            // The group may scale down but must stay inside the row.
            final box = tester.getRect(
              find.byWidgetPredicate(
                (w) => w is RichText && w.text.toPlainText().contains('×'),
              ),
            );
            expect(box.right, lessThanOrEqualTo(width - 16));
            expectNoSplitWords(tester);
          },
        );
      }
    }
  }

  for (final code in ['en', 'de', 'it', 'es']) {
    testWidgets('a logged catalog line with variant, RIR tag and PR fits '
        '320dp / 2.0x ($code)', (tester) async {
      tester.view.physicalSize = const Size(320, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final set = _s(done: true, rir: 3)
        ..catalog = _typed(
          profile: 'reps_duration_optional_load',
          metrics: {
            'repetitions': _q('repetitions', '12'),
            'duration': _q('duration', '30'),
            'reported_load': _q('reported_load', '142.5'),
          },
        );
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(
            size: Size(320, 900),
            textScaler: TextScaler.linear(2.0),
          ),
          child: wrapL10n(
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 29),
              child: SetLine(
                set: set,
                workIndex: 1,
                isLiveTop: true,
                isLivePr: true,
                showRirPrompt: false,
                onTap: () {},
                onRir: (_) {},
                variantLabel: 'Synthetic long variant · Machine B',
              ),
            ),
            locale: Locale(code),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final p = tester.renderObject<RenderParagraph>(
        find.text('142.5 kg × 12 · 30 s'),
      );
      expect(p.didExceedMaxLines, isFalse);
      expect(
        tester.getRect(find.text('142.5 kg × 12 · 30 s')).right,
        lessThanOrEqualTo(320 - 29),
      );
      expect(find.byKey(const Key('set-line-rir')), findsOneWidget);
      expectNoSplitWords(tester);
    });
  }

  testWidgets('the RIR strip folds in and out, the row below moving only '
      'with it, still mounted mid-collapse, in one frame under reduced '
      'motion', (tester) async {
    Widget host(bool prompt) => wrapL10n(
      Column(
        children: [
          line(_s(done: true), prompt: prompt),
          const SizedBox(key: Key('below'), height: 10),
        ],
      ),
    );
    await tester.pumpWidget(host(false));
    final folds = foldsIn(find.byType(SetLine));
    final below = find.byKey(const Key('below'));
    expectFoldsAlone(
      await traceFolds(
        tester,
        folds: folds,
        neighbour: below,
        change: () => tester.pumpWidget(host(true)),
      ),
    );
    var midway = false;
    expectFoldsAlone(
      await traceFolds(
        tester,
        folds: folds,
        neighbour: below,
        change: () => tester.pumpWidget(host(false)),
        atFrame: {
          12: () => midway = find.byType(RirPicker).evaluate().isNotEmpty,
        },
      ),
    );
    expect(midway, isTrue);
    expect(find.byType(RirPicker), findsNothing);

    tester.platformDispatcher.accessibilityFeaturesTestValue =
        FakeAccessibilityFeatures.allOn;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await tester.pumpWidget(host(true));
    expect(find.byType(RirPicker), findsOneWidget);
    expect(tester.getSize(folds).height, greaterThan(0));
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pumpWidget(host(false));
    expect(find.byType(RirPicker), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
