import 'dart:ui' show PointMode;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/motion.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/widgets/dot_chart.dart';
import 'package:alkion/widgets/volume_bars.dart';
import '../support/app_fonts.dart';
import '../support/l10n_harness.dart';
import '../support/layout_expect.dart';

final _tokens = buildTheme(
  Brightness.dark,
  accents[0],
).extension<WorkoutTokens>()!;

Future<void> _pump(
  WidgetTester tester,
  List<({String muscle, int sets, int target})> rows, [
  List<({int live, int pending})>? live,
]) async {
  await tester.pumpWidget(wrapL10n(VolumeBars(rows: rows, live: live)));
  await tester.pumpAndSettle();
}

/// The dot bar of row [row].
DotBar _bar(WidgetTester tester, [int row = 0]) => tester.widget<DotBar>(
  find
      .descendant(of: find.byType(VolumeBars), matching: find.byType(DotBar))
      .at(row),
);

/// The painter of row [row]'s dot bar.
DotBarPainter _painter(WidgetTester tester, [int row = 0]) =>
    tester
            .widget<CustomPaint>(
              find
                  .descendant(
                    of: find
                        .descendant(
                          of: find.byType(VolumeBars),
                          matching: find.byType(DotBar),
                        )
                        .at(row),
                    matching: find.byType(CustomPaint),
                  )
                  .first,
            )
            .painter!
        as DotBarPainter;

/// The segment ends row [row]'s bar paints at its laid-out width.
({int done, int live, int planned}) _ends(WidgetTester tester, [int row = 0]) {
  final p = _painter(tester, row);
  final width = tester
      .getSize(
        find
            .descendant(
              of: find.byType(VolumeBars),
              matching: find.byType(DotBar),
            )
            .at(row),
      )
      .width;
  return DotBar.segmentColumns(
    p.value,
    p.max,
    DotBar.columnsFor(width),
    live: p.live,
    planned: p.planned,
  );
}

int _columns(WidgetTester tester, [int row = 0]) => DotBar.columnsFor(
  tester
      .getSize(
        find
            .descendant(
              of: find.byType(VolumeBars),
              matching: find.byType(DotBar),
            )
            .at(row),
      )
      .width,
);

String _count(WidgetTester tester, [int row = 0]) => tester
    .widget<Text>(find.byKey(const Key('volume-count')).at(row))
    .textSpan!
    .toPlainText();

/// The colour of every dot of each draw call [box] paints, one entry per
/// call.
List<(int, int)> _calls(RenderObject box) {
  final calls = <(int, int)>[];
  expect(
    box,
    paints..everything((method, arguments) {
      if (method == #drawRawPoints) {
        expect(arguments[0], PointMode.points);
        final paint = arguments[2] as Paint;
        calls.add((
          paint.color.toARGB32(),
          (arguments[1] as List<double>).length ~/ 2,
        ));
      }
      if (method == #drawRect || method == #drawRRect) {
        fail('a dot bar draws batched points only');
      }
      return true;
    }),
  );
  return calls;
}

void main() {
  setUpAll(preloadAppFonts);

  testWidgets('the rows sit on the page: no card, fill, border or track', (
    tester,
  ) async {
    await _pump(tester, [
      (muscle: 'chest', sets: 6, target: 12),
      (muscle: 'back', sets: 12, target: 12),
    ]);
    for (final type in [Card, Material, DecoratedBox, Container]) {
      expect(
        find.descendant(
          of: find.byType(VolumeBars),
          matching: find.byType(type),
        ),
        findsNothing,
        reason: '$type',
      );
    }
    expect(
      find.descendant(
        of: find.byType(VolumeBars),
        matching: find.byType(DotBar),
      ),
      findsNWidgets(2),
    );
  });

  testWidgets('each bar sweeps in once, in at most the dot bar sweep', (
    tester,
  ) async {
    await tester.pumpWidget(
      wrapL10n(
        VolumeBars(
          rows: [
            for (var i = 0; i < 11; i++)
              (muscle: 'muscle $i', sets: 4 + i, target: 16),
          ],
        ),
      ),
    );
    final ends = [for (var i = 0; i < 11; i++) _ends(tester, i).done];
    // The first frame lights part of a bar at most; after the sweep every
    // bar is whole, with no stagger between rows.
    expect(_painter(tester, 10).visible, lessThan(ends[10]));
    await tester.pump(Motion.ticks(DotBar.sweepTicks));
    for (var i = 0; i < 11; i++) {
      expect(_painter(tester, i).visible, ends[i], reason: 'row $i');
    }
    await tester.pumpAndSettle();
  });

  testWidgets('the widest live count fits under inherited letter spacing', (
    tester,
  ) async {
    await tester.pumpWidget(
      wrapL10n(
        const DefaultTextStyle(
          style: TextStyle(letterSpacing: 0.25),
          child: VolumeBars(
            rows: [(muscle: 'chest', sets: 8, target: 12)],
            live: [(live: 3, pending: 3)],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final paragraph = tester.renderObject<RenderParagraph>(
      find.descendant(
        of: find.byKey(const Key('volume-count')),
        matching: find.byType(RichText),
      ),
    );
    expect(_count(tester), '8+3/12 → 14');
    expect(paragraph.didExceedMaxLines, isFalse);
    expect(
      paragraph.getMaxIntrinsicWidth(double.infinity),
      lessThanOrEqualTo(paragraph.size.width),
    );
  });

  testWidgets('the widest live count fits with the system bold-text setting', (
    tester,
  ) async {
    await tester.pumpWidget(
      wrapL10n(
        const MediaQuery(
          data: MediaQueryData(boldText: true),
          child: VolumeBars(
            rows: [(muscle: 'chest', sets: 8, target: 12)],
            live: [(live: 3, pending: 3)],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final paragraph = tester.renderObject<RenderParagraph>(
      find.descendant(
        of: find.byKey(const Key('volume-count')),
        matching: find.byType(RichText),
      ),
    );
    expect(_count(tester), '8+3/12 → 14');
    expect(paragraph.didExceedMaxLines, isFalse);
    expect(
      paragraph.getMaxIntrinsicWidth(double.infinity),
      lessThanOrEqualTo(paragraph.size.width),
    );
  });

  testWidgets('each bar fills against its OWN target, not the global max', (
    tester,
  ) async {
    await _pump(tester, [
      (muscle: 'quads', sets: 8, target: 16), // 50% of its own target
      (muscle: 'back', sets: 14, target: 14), // 100%
    ]);
    expect((_bar(tester, 0).value, _bar(tester, 0).max), (8, 16));
    expect((_bar(tester, 1).value, _bar(tester, 1).max), (14, 14));
    expect(_ends(tester, 0).done, (_columns(tester, 0) / 2).round());
    expect(_ends(tester, 1).done, _columns(tester, 1));
  });

  testWidgets('under target is dim, at target the accent; the full bar is '
      'the target', (tester) async {
    await _pump(tester, [
      (muscle: 'chest', sets: 11, target: 12),
      (muscle: 'back', sets: 12, target: 12),
    ]);
    expect(_bar(tester, 0).emphasis, isFalse);
    expect(_painter(tester, 0).lit, _tokens.dim);
    expect(_bar(tester, 1).emphasis, isTrue);
    expect(_painter(tester, 1).lit, _tokens.accent);
    // One column short of the end at 11 of 12; every column at 12.
    expect(_ends(tester, 0).done, lessThan(_columns(tester, 0)));
    expect(_ends(tester, 1).done, _columns(tester, 1));
    // The bar ends where the count column begins.
    final bar = tester.getRect(find.byType(DotBar).first);
    final count = tester.getRect(find.byKey(const Key('volume-count')).first);
    expect(bar.right, lessThanOrEqualTo(count.left));
  });

  testWidgets('over-target clamps to a full bar', (tester) async {
    await _pump(tester, [(muscle: 'chest', sets: 20, target: 12)]);
    expect(_ends(tester).done, _columns(tester));
    expect(_bar(tester).emphasis, isTrue);
  });

  testWidgets('zero target does not divide by zero (empty bar)', (
    tester,
  ) async {
    await _pump(tester, [(muscle: 'x', sets: 5, target: 0)]);
    expect(_ends(tester).done, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a row speaks group, value and target as one node', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _pump(tester, [(muscle: 'Chest', sets: 8, target: 12)]);
    expect(
      find.bySemanticsLabel('Chest: 8 sets done this week, target 12'),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('8/12'), findsNothing);
    semantics.dispose();
  });

  test('the spoken row takes singular and plural forms in four languages', () {
    final cases = <String, List<String>>{
      'en': [
        'Chest: 1 set done this week, target 12',
        'Chest: 2 sets done this week, target 12',
        'Chest: 1 set done this week, 3 this workout, 1 planned, target 12',
        'Chest: 2 sets done this week, 3 this workout, 5 planned, target 12',
      ],
      'it': [
        'Chest: 1 serie fatta questa settimana, obiettivo 12',
        'Chest: 2 serie fatte questa settimana, obiettivo 12',
        'Chest: 1 serie fatta questa settimana, 3 in questa sessione, '
            '1 pianificata, obiettivo 12',
        'Chest: 2 serie fatte questa settimana, 3 in questa sessione, '
            '5 pianificate, obiettivo 12',
      ],
      'de': [
        'Chest: 1 Satz diese Woche erledigt, Ziel 12',
        'Chest: 2 Sätze diese Woche erledigt, Ziel 12',
        'Chest: 1 Satz diese Woche erledigt, 3 in diesem Training, '
            '1 geplant, Ziel 12',
        'Chest: 2 Sätze diese Woche erledigt, 3 in diesem Training, '
            '5 geplant, Ziel 12',
      ],
      'es': [
        'Chest: 1 serie hecha esta semana, objetivo 12',
        'Chest: 2 series hechas esta semana, objetivo 12',
        'Chest: 1 serie hecha esta semana, 3 en este entrenamiento, '
            '1 planificada, objetivo 12',
        'Chest: 2 series hechas esta semana, 3 en este entrenamiento, '
            '5 planificadas, objetivo 12',
      ],
    };
    for (final MapEntry(key: code, value: want) in cases.entries) {
      final l = lookupAppLocalizations(Locale(code));
      expect(l.volumeRowSemantics('Chest', 1, 12), want[0], reason: code);
      expect(l.volumeRowSemantics('Chest', 2, 12), want[1], reason: code);
      expect(
        l.volumeLiveSemantics('Chest', 1, 3, 1, 12),
        want[2],
        reason: code,
      );
      expect(
        l.volumeLiveSemantics('Chest', 2, 3, 5, 12),
        want[3],
        reason: code,
      );
    }
  });

  testWidgets('a bar draws one call per colour: two at rest, three live', (
    tester,
  ) async {
    await _pump(
      tester,
      [
        (muscle: 'chest', sets: 6, target: 12),
        (muscle: 'back', sets: 2, target: 12),
      ],
      [(live: 3, pending: 3), (live: 0, pending: 0)],
    );
    RenderObject box(int row) => tester.renderObject(
      find
          .descendant(
            of: find.byType(DotBar).at(row),
            matching: find.byType(CustomPaint),
          )
          .first,
    );
    final live = _calls(box(0));
    final faded = _tokens.dim.withValues(
      alpha: _tokens.dim.a * DotBarPainter.fadedAlpha,
    );
    expect(
      [for (final c in live) c.$1],
      [_tokens.dim.toARGB32(), faded.toARGB32(), _tokens.surface3.toARGB32()],
    );
    final columns = _columns(tester);
    final ends = _ends(tester);
    // Done: both rows; live: both rows; planned: one dot a column.
    expect(live[0].$2, ends.done * 2);
    expect(
      live[1].$2,
      (ends.live - ends.done) * 2 + (ends.planned - ends.live),
    );
    expect(live.fold<int>(0, (n, c) => n + c.$2), columns * 2);
    expect(_calls(box(1)), hasLength(2));
  });

  group('live mode', () {
    testWidgets('draws done, this-workout and planned segments in order', (
      tester,
    ) async {
      await _pump(
        tester,
        [(muscle: 'chest', sets: 6, target: 12)],
        [(live: 3, pending: 3)],
      );
      final p = _painter(tester);
      expect((p.value, p.live, p.planned, p.max), (6, 3, 3, 12));
      final columns = _columns(tester);
      final ends = _ends(tester);
      expect(ends.done, (columns * .5).round());
      expect(ends.live, (columns * .75).round());
      expect(ends.planned, columns);
      expect(find.byKey(const Key('volume-live-legend')), findsOneWidget);
      expect(find.byKey(const Key('volume-live-segments')), findsOneWidget);
      // Under target: the dim dots, the workout's the same colour faded.
      expect(p.lit, _tokens.dim);
    });

    testWidgets('the legend is neutral, not one row\'s target colour', (
      tester,
    ) async {
      await _pump(
        tester,
        [
          (muscle: 'chest', sets: 12, target: 12),
          (muscle: 'back', sets: 2, target: 12),
        ],
        [(live: 1, pending: 1), (live: 1, pending: 1)],
      );
      final swatches = find.byKey(const Key('volume-legend-swatch'));
      expect(swatches, findsNWidgets(3));
      final painted = [
        for (final e in swatches.evaluate())
          ...find
              .descendant(
                of: find.byWidget(e.widget),
                matching: find.byType(CustomPaint),
              )
              .evaluate()
              .map((p) => (p.widget as CustomPaint).painter)
              .whereType<DotBarPainter>(),
      ];
      expect(
        [for (final p in painted) p.lit],
        [legendColor(_tokens), legendColor(_tokens), legendColor(_tokens)],
      );
      // Done, this workout, planned.
      expect(
        [for (final p in painted) (p.value, p.live, p.planned)],
        [(1, 0, 0), (0, 1, 0), (0, 0, 1)],
      );
      expect(legendColor(_tokens), isNot(_tokens.dim));
      expect(legendColor(_tokens), isNot(_tokens.accent));
      // Rows still colour by their own target.
      expect(_painter(tester, 0).lit, _tokens.accent);
      expect(_painter(tester, 1).lit, _tokens.dim);
    });

    testWidgets('count reads done+live/target → planned', (tester) async {
      await _pump(
        tester,
        [
          (muscle: 'chest', sets: 8, target: 12),
          (muscle: 'back', sets: 4, target: 10),
          (muscle: 'quads', sets: 5, target: 9),
          (muscle: 'calves', sets: 2, target: 6),
        ],
        [
          (live: 3, pending: 3),
          (live: 0, pending: 0),
          (live: 0, pending: 2),
          (live: 4, pending: 0),
        ],
      );
      expect(_count(tester, 0), '8+3/12 → 14');
      // No live part keeps today's format.
      expect(_count(tester, 1), '4/10');
      expect(_count(tester, 2), '5/9 → 7');
      expect(_count(tester, 3), '2+4/6');
      expect(VolumeBars.countParts(8, 12, live: 3, pending: 3), (
        count: '8+3/12',
        planned: '14',
      ));
      expect(VolumeBars.countParts(8, 12), (count: '8/12', planned: null));
    });

    testWidgets('segments stop at the bar end', (tester) async {
      await _pump(
        tester,
        [(muscle: 'chest', sets: 10, target: 12)],
        [(live: 4, pending: 5)],
      );
      final columns = _columns(tester);
      final ends = _ends(tester);
      expect(ends.done, (columns * 10 / 12).round());
      expect(ends.live, columns);
      expect(ends.planned, columns);
      final bar = tester.getRect(find.byType(DotBar));
      final count = tester.getRect(find.byKey(const Key('volume-count')));
      expect(bar.right, lessThanOrEqualTo(count.left));
    });

    testWidgets('a small workout part still shows one column', (tester) async {
      expect(DotBar.segmentColumns(6, 100, 30, live: 1, planned: 1), (
        done: 2,
        live: 3,
        planned: 4,
      ));
      expect(DotBar.segmentColumns(100, 100, 30, live: 1, planned: 1), (
        done: 30,
        live: 30,
        planned: 30,
      ));
    });

    testWidgets('over target follows done + live, not planned', (tester) async {
      await _pump(
        tester,
        [
          (muscle: 'chest', sets: 9, target: 12),
          (muscle: 'back', sets: 9, target: 12),
        ],
        [(live: 3, pending: 0), (live: 2, pending: 5)],
      );
      expect(_painter(tester, 0).lit, _tokens.accent);
      expect(_painter(tester, 1).lit, _tokens.dim);
    });

    testWidgets('each row speaks done, this workout and planned counts', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await _pump(
        tester,
        [(muscle: 'Chest', sets: 8, target: 12)],
        [(live: 3, pending: 3)],
      );
      expect(
        find.bySemanticsLabel(
          'Chest: 8 sets done this week, 3 this workout, 14 planned, '
          'target 12',
        ),
        findsOneWidget,
      );
      semantics.dispose();
    });

    testWidgets('reduced motion lands the segments at once', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures.allOn;
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await tester.pumpWidget(
        wrapL10n(
          const VolumeBars(
            rows: [(muscle: 'chest', sets: 6, target: 12)],
            live: [(live: 3, pending: 3)],
          ),
        ),
      );
      await tester.pump();
      expect(_painter(tester).visible, _ends(tester).planned);
    });

    testWidgets('the rows keep their place when live mode starts', (
      tester,
    ) async {
      const rows = [(muscle: 'chest', sets: 6, target: 12)];
      await tester.pumpWidget(wrapL10n(const VolumeBars(rows: rows)));
      await tester.pumpAndSettle();
      final row = tester.element(find.byKey(const ValueKey(0)));
      await tester.pumpWidget(
        wrapL10n(const VolumeBars(rows: rows, live: [(live: 1, pending: 2)])),
      );
      await tester.pump();
      expect(tester.element(find.byKey(const ValueKey(0))), same(row));
      await tester.pumpAndSettle();
      final columns = _columns(tester);
      expect(_ends(tester).planned, (columns * .75).round());
    });

    for (final code in ['en', 'de', 'it', 'es']) {
      testWidgets('live legend and counts fit 320dp at 2.0x ($code)', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(320, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(
              size: Size(320, 900),
              textScaler: TextScaler.linear(2.0),
            ),
            child: wrapL10n(
              const SingleChildScrollView(
                child: VolumeBars(
                  rows: [
                    (muscle: 'Shoulders', sets: 12, target: 10),
                    (muscle: 'Hamstrings', sets: 8, target: 12),
                  ],
                  live: [(live: 3, pending: 4), (live: 10, pending: 10)],
                ),
              ),
              locale: Locale(code),
            ),
          ),
        );
        await tester.pump(const Duration(seconds: 1));
        expect(tester.takeException(), isNull);
        expectNoSplitWords(tester, within: find.byType(VolumeBars));
        for (final count
            in find.byKey(const Key('volume-count')).evaluate().toList()) {
          expectOneLine(
            tester,
            find.descendant(
              of: find.byWidget(count.widget),
              matching: find.byType(RichText),
            ),
          );
        }
      });
    }
  });
}
