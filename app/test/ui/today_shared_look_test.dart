import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/day_template_repository.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/ui/body_figure.dart';
import 'package:alkion/ui/today_screen.dart';
import 'package:alkion/util/dates.dart';
import 'package:alkion/widgets/card.dart';
import 'package:alkion/widgets/dot_chart.dart';
import 'package:alkion/widgets/fit_label.dart';
import 'package:alkion/widgets/plan_form.dart';
import 'package:alkion/widgets/split_card.dart';
import 'package:alkion/widgets/volume_bars.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../catalog/muscle_fixture.dart';
import '../data/catalog_body_workload_test.dart' show configure;
import '../support/screen_harness.dart';

// Today in the shared look (plan 2026-12-17, U1, U5, U6): no box but the two
// heroes' own buttons, the stat band, the flat weekly volume, at a narrow phone with large
// text in four languages.

final _bundle = syntheticCatalogBundle(
  targetGroups: syntheticTargetGroups,
  secondaryGroups: syntheticSecondaryGroups,
);

late CatalogOwnedSelection _curl, _press;

/// A synthetic week: two workouts with volume in three groups, targets for
/// them, a planned day for today and bodyweight entries.
Future<void> _seed(FixtureDatabase d) async {
  _curl = await seedCatalogExercise(d, _bundle, SyntheticVariant.curl);
  _press = await seedCatalogExercise(
    d,
    _bundle,
    SyntheticVariant.standingPress,
  );
  final now = DateTime.now();
  await seedDay(
    d,
    'd1',
    longDay,
    position: 0,
    focus: longFocus,
    exerciseIds: [_press.exercise.id, _curl.exercise.id],
    weekday: now.weekday - 1,
  );
  await seedSession(
    d,
    'w1',
    date: now,
    label: longDay,
    dayId: 'd1',
    sets: [
      (_press.exercise.id, 42.5, 8, 1, false),
      (_press.exercise.id, 42.5, 7, 1, false),
      (_curl.exercise.id, 14, 10, 1, false),
    ],
  );
  for (final (group, target) in [('biceps', 10), ('shoulders', 12)]) {
    await d.execute(
      'INSERT INTO muscle_targets (id, user_id, muscle, target_sets, created_at) '
      "VALUES (?, 'u1', ?, ?, ?)",
      ['t-$group', group, target, now.toUtc().toIso8601String()],
    );
  }
  for (var i = 0; i < 4; i++) {
    await seedBodyweight(d, now.subtract(Duration(days: i * 3)), 82.4 - i * .2);
  }
}

/// A catalog whose one exercise trains [_mappedRegions]: the shared synthetic
/// catalog maps no muscle to the body figure.
CatalogBundle _mappedBundle() {
  final fixture = SyntheticMuscleCatalog();
  configure(fixture, const [
    (
      node: 'primary',
      kind: 'strength',
      role: 'primary',
      regions: ['chest', 'shoulders'],
      parent: null,
    ),
    (
      node: 'secondary',
      kind: 'strength',
      role: 'secondary',
      regions: ['biceps', 'triceps', 'core'],
      parent: null,
    ),
  ]);
  return fixture.load();
}

final _mapped = _mappedBundle();

/// The top four of the mapped exercise's five regions, in their fixed order.
const _mappedTop = ['chest', 'shoulders', 'biceps', 'triceps'];

/// One plan day, [longDay], holding the mapped exercise.
Future<void> _seedMapped(FixtureDatabase d) async {
  _curl = await seedCatalogExercise(d, _mapped, 'synthetic_curl');
  await seedDay(
    d,
    'd1',
    longDay,
    position: 0,
    focus: longFocus,
    exerciseIds: [_curl.exercise.id],
  );
}

Widget _today(ScreenHarness h, {Locale locale = const Locale('en')}) => h.wrap(
  Scaffold(
    body: TodayScreen(
      onStart: (_) {},
      onOpenExercise: (_) {},
      onOpenProfile: () {},
      onResume: () {},
    ),
  ),
  locale: locale,
);

/// A running workout with one [_curl] block, on the plan day
/// [dayId] or, when null, on none.
Future<ActiveSessionController> _run(
  WidgetTester tester,
  ScreenHarness harness, {
  String? dayId,
  String name = 'Synthetic live',
}) async {
  final controller = ActiveSessionController()
    ..seedForTest(
      SessionDraft(
        templateId: dayId,
        name: name,
        focus: longFocus,
        startedAt: DateTime.now().subtract(const Duration(minutes: 5)),
        blocks: [],
      ),
    );
  addTearDown(controller.dispose);
  await tester.runAsync(
    () => controller.addCatalogBlock(
      _curl.exercise,
      _curl.selection,
      sessionRepo: SessionRepository.local(harness.database),
    ),
  );
  harness.manager.register(controller);
  await settleReal(tester, ticks: 8);
  return controller;
}

/// The muscles the hero lists with their counts, top first.
Map<String, int> _heroBars(WidgetTester tester) => {
  for (final row in tester.widgetList<Padding>(
    find.descendant(
      of: find.byType(HeroLayout),
      matching: find.byWidgetPredicate(
        (w) => '${w.key}'.contains('workload-top-') && w is Padding,
      ),
    ),
  ))
    (row.key! as ValueKey<String>).value.replaceFirst(
      'workload-top-',
      '',
    ): tester
        .widget<DotBar>(
          find.descendant(
            of: find.byWidget(row),
            matching: find.byType(DotBar),
          ),
        )
        .value!
        .toInt(),
};

/// The running hero's clock line, as text.
String _clockLine(WidgetTester tester) => tester
    .widgetList<FitLabel>(
      find.descendant(
        of: find.byType(HeroLayout),
        matching: find.byWidgetPredicate(
          (w) => w is FitLabel && w.span != null,
        ),
      ),
    )
    .single
    .span!
    .toPlainText()
    .replaceAll('\u00a0', ' ');

/// Whether [element] is part of a filled button (Start, Resume) or of the
/// body artwork, which draws its own surface.
bool _isAction(Element element) {
  var inside = false;
  element.visitAncestorElements((a) {
    if (a.widget is FilledButton || a.widget is BodyFigure) {
      inside = true;
      return false;
    }
    return a.widget is! TodayScreen;
  });
  return inside;
}

/// Fails on any fill other than the page's, and any border other than one
/// hairline side, except the Start and Resume buttons.
void _expectFlat(WidgetTester tester, WorkoutTokens t) {
  final today = find.byType(TodayScreen);
  for (final element
      in find
          .descendant(of: today, matching: find.byType(DecoratedBox))
          .evaluate()) {
    if (_isAction(element)) continue;
    final decoration = (element.widget as DecoratedBox).decoration;
    if (decoration is! BoxDecoration) continue;
    final color = decoration.color;
    expect(
      color == null || color == t.bg || color.a == 0,
      isTrue,
      reason: 'a filled box on Today: $color',
    );
    final border = decoration.border;
    if (border is Border) {
      final sides = [
        border.top,
        border.right,
        border.bottom,
        border.left,
      ].where((s) => s.style != BorderStyle.none && s.color.a > 0);
      final box =
          border.top.style != BorderStyle.none &&
          border.left.style != BorderStyle.none &&
          border.right.style != BorderStyle.none;
      expect(box, isFalse, reason: 'a bordered box on Today');
      expect(
        sides.every((s) => s.width <= 1),
        isTrue,
        reason: 'a rule thicker than a hairline',
      );
    }
  }
  for (final element
      in find
          .descendant(of: today, matching: find.byType(Material))
          .evaluate()) {
    if (_isAction(element)) continue;
    final color = (element.widget as Material).color;
    expect(
      color == null || color.a == 0 || color == t.bg,
      isTrue,
      reason: 'a filled surface on Today: $color',
    );
  }
}

Future<void> _openToday(
  WidgetTester tester,
  ScreenHarness harness, {
  Locale locale = const Locale('en'),
}) async {
  await tester.pumpWidget(_today(harness, locale: locale));
  await settleUntilFound(
    tester,
    find.byType(SplitCard),
    where: 'Today ${locale.languageCode}',
  );
  await settleReal(tester, ticks: 10);
}

void main() {
  final harness = ScreenHarness();
  tearDown(harness.close);

  testWidgets('Today holds no box, not even the hero; the stats are the shared '
      'band and the weekly volume sits on the page', (tester) async {
    setPhone(tester, width: 412, height: 2000);
    await harness.open(tester, catalog: _bundle, seed: _seed);
    await _openToday(tester, harness);
    final t = tester.element(find.byType(TodayScreen)).tokens;
    expect(find.byType(SplitCard), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(TodayScreen),
        matching: find.byType(WCard),
      ),
      findsNothing,
    );
    expect(find.byKey(const Key('today-stats-band')), findsOneWidget);
    expect(find.byType(VolumeBars), findsOneWidget);
    _expectFlat(tester, t);

    // A running workout: its hero is flat too; the weekly volume shows its
    // live part on the page.
    await _run(tester, harness);
    expect(
      find.descendant(
        of: find.byType(TodayScreen),
        matching: find.byType(WCard),
      ),
      findsNothing,
    );
    final l = AppLocalizations.of(tester.element(find.byType(TodayScreen)));
    expect(find.text(l.todayResumeWorkout), findsWidgets);
    expect(find.byKey(const Key('volume-live-legend')), findsOneWidget);
    _expectFlat(tester, t);
    harness.manager.clear();
    await settleReal(tester, ticks: 4);
    await harness.unmount(tester);
  });

  testWidgets("the running hero shows its plan day's muscles, the clock and "
      'the sets, and the same figure', (tester) async {
    setPhone(tester, width: 412, height: 2000);
    await harness.open(tester, catalog: _mapped, seed: _seedMapped);
    await _openToday(tester, harness);
    final planned = _heroBars(tester);
    expect(planned.keys, _mappedTop);
    final l = AppLocalizations.of(tester.element(find.byType(TodayScreen)));
    final controller = await _run(tester, harness, dayId: 'd1');
    expect(find.byType(SplitCard), findsNothing);
    final hero = find.byType(HeroLayout);
    expect(find.descendant(of: hero, matching: find.text(longDay)), findsOne);
    expect(find.text(l.todayActiveNow), findsOneWidget);
    expect(find.text(longFocus), findsNothing);
    expect(_heroBars(tester), planned);
    expect(_clockLine(tester), matches(r'^5:\d\d · 0/\d+ sets$'));
    expect(find.byType(BodyFigure), findsOneWidget);
    expect(tester.getRect(find.byType(BodyFigure)).right, 412);

    // Resting: the countdown takes the clock's place.
    controller.setRestRaw(DateTime.now(), 90);
    await tester.pump(const Duration(seconds: 1));
    expect(_clockLine(tester), matches(r'^Rest 1:(30|29|28) · 0/\d+ sets$'));
    controller.setRestRaw(null, 0);
    harness.manager.clear();
    await settleReal(tester, ticks: 4);
    expect(find.byType(SplitCard), findsOneWidget);
    await harness.unmount(tester);
  });

  testWidgets('a running day outside the rotation still shows its muscles', (
    tester,
  ) async {
    setPhone(tester, width: 412, height: 2000);
    await harness.open(
      tester,
      catalog: _mapped,
      seed: (d) async {
        await _seedMapped(d);
        await seedDay(
          d,
          'd2',
          'Paused day',
          position: 1,
          exerciseIds: [_curl.exercise.id],
        );
      },
    );
    await tester.runAsync(() async {
      final days = DayTemplateRepository.local(harness.database);
      final day = (await days.byId('d2'))!;
      await days.commitPrepared(
        days.prepareSetActive('d2', day.localRevision!, false),
      );
    });
    await _openToday(tester, harness);
    await _run(tester, harness, dayId: 'd2');
    expect(find.text('Paused day'), findsOneWidget);
    expect(_heroBars(tester).keys, _mappedTop);
    harness.manager.clear();
    await settleReal(tester, ticks: 4);
    await harness.unmount(tester);
  });

  testWidgets('a running workout with no plan day counts only the sets done', (
    tester,
  ) async {
    setPhone(tester, width: 412, height: 2000);
    await harness.open(tester, catalog: _mapped, seed: _seedMapped);
    await _openToday(tester, harness);
    final l = AppLocalizations.of(tester.element(find.byType(TodayScreen)));
    final controller = await _run(tester, harness);
    expect(find.text('Synthetic live'), findsOneWidget);
    expect(_heroBars(tester), isEmpty);
    expect(find.text(l.bodyEmpty), findsOneWidget);
    controller.draft.blocks.single.workingSets.first.done = true;
    // Logging starts a rest, which notifies.
    controller.setRestRaw(DateTime.now(), 90);
    await settleReal(tester, ticks: 4);
    expect(_heroBars(tester), {for (final r in _mappedTop) r: 1});
    harness.manager.clear();
    await settleReal(tester, ticks: 4);
    await harness.unmount(tester);
  });

  for (final code in ['en', 'it', 'de', 'es']) {
    testWidgets('the running hero holds at 320dp and 2.0x ($code)', (
      tester,
    ) async {
      setPhone(tester, width: 320, textScale: 2.0);
      await harness.open(tester, catalog: _mapped, seed: _seedMapped);
      await _openToday(tester, harness, locale: Locale(code));
      final controller = await _run(tester, harness, dayId: 'd1');
      controller.setRestRaw(DateTime.now(), 90);
      await tester.pump(const Duration(seconds: 1));
      await expectLayoutHoldsWhileScrolling(
        tester,
        find.byType(TodayScreen),
        'Today running 320dp 2.0x $code',
      );
      controller.setRestRaw(null, 0);
      harness.manager.clear();
      await settleReal(tester, ticks: 4);
      await harness.unmount(tester);
    });
  }

  for (final code in ['en', 'it', 'de', 'es']) {
    testWidgets('a rest starting or ending moves nothing in the running hero '
        '($code)', (tester) async {
      setPhone(tester, width: 320, height: 2000);
      await harness.open(tester, catalog: _mapped, seed: _seedMapped);
      await _openToday(tester, harness, locale: Locale(code));
      final controller = await _run(tester, harness, dayId: 'd1');
      final l = lookupAppLocalizations(Locale(code));
      for (final (width, scale) in [
        (320.0, 1.0),
        (360.0, 1.0),
        (412.0, 1.0),
        (320.0, 1.3),
        (412.0, 1.3),
        (320.0, 2.0),
      ]) {
        setPhone(tester, width: width, height: 2000, textScale: scale);
        await tester.pump();
        (double, double) tops() => (
          tester.getTopLeft(find.byKey(const Key('body-workload-entry'))).dy,
          tester
              .getTopLeft(find.widgetWithText(PrimaryBtn, l.todayResumeWorkout))
              .dy,
        );
        final running = tops();
        controller.setRestRaw(DateTime.now(), 90);
        await tester.pump(const Duration(seconds: 1));
        expect(_clockLine(tester), contains('1:'));
        expect(tops(), running, reason: '$width ${scale}x');
        controller.setRestRaw(null, 0);
        await tester.pump(const Duration(seconds: 1));
        expect(tops(), running, reason: '$width ${scale}x');
      }
      harness.manager.clear();
      await settleReal(tester, ticks: 4);
      await harness.unmount(tester);
    });
  }

  testWidgets('a volume row and the stat band read as one node each', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    setPhone(tester, width: 412, height: 2000);
    await harness.open(tester, catalog: _bundle, seed: _seed);
    await _openToday(tester, harness);
    final l = AppLocalizations.of(tester.element(find.byType(TodayScreen)));
    // Shoulders: two press sets; target 12.
    expect(
      find.bySemanticsLabel(l.volumeRowSemantics('Shoulders (en)', 2, 12)),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(l.volumeRowSemantics('Biceps (en)', 1, 10)),
      findsOneWidget,
    );
    String spoken(String key) =>
        tester.getSemantics(find.byKey(Key(key))).label;
    expect(
      spoken('today-stat-sets'),
      startsWith('${l.todaySetsThisWeek.toUpperCase()}\n3'),
    );
    expect(
      spoken('today-stat-prs'),
      startsWith('${l.todayPrsThisWeek.toUpperCase()}\n0'),
    );
    expect(
      spoken('today-stat-bodyweight'),
      startsWith('${l.todayBodyweight.toUpperCase()}\n82.4'),
    );
    expect(
      tester.getSemantics(find.byKey(const Key('today-stat-bodyweight'))),
      matchesSemantics(
        label: '${l.todayBodyweight.toUpperCase()}\n82.4\nkg',
        isButton: true,
        hasTapAction: true,
        hasFocusAction: true,
        isFocusable: true,
      ),
    );
    semantics.dispose();
    await harness.unmount(tester);
  });

  for (final code in ['en', 'it', 'de', 'es']) {
    testWidgets('Today holds at 320dp and 2.0x with 48dp targets ($code)', (
      tester,
    ) async {
      setPhone(tester, width: 320, textScale: 2.0);
      await harness.open(tester, catalog: _bundle, seed: _seed);
      await _openToday(tester, harness, locale: Locale(code));
      await expectLayoutHoldsWhileScrolling(
        tester,
        find.byType(TodayScreen),
        'Today 320dp 2.0x $code',
      );
      // Every tap target but Start is at least 48 dp each way,
      // checked as each comes into view.
      final list = tester.state<ScrollableState>(
        verticalScrollableIn(find.byType(TodayScreen)),
      );
      final position = list.position;
      var checked = 0;
      for (var step = 0; step <= 30; step++) {
        for (final element
            in find
                .descendant(
                  of: find.byType(TodayScreen),
                  matching: find.byWidgetPredicate(
                    (w) =>
                        (w is InkWell && w.onTap != null) ||
                        (w is GestureDetector && w.onTap != null),
                  ),
                )
                .evaluate()) {
          if (_isAction(element)) continue;
          final box = element.renderObject! as RenderBox;
          if (!box.hasSize || !box.attached) continue;
          expect(
            box.size.width >= 48 && box.size.height >= 48,
            isTrue,
            reason: '${element.widget.runtimeType} ${box.size} ($code)',
          );
          checked++;
        }
        if (position.pixels >= position.maxScrollExtent) break;
        position.jumpTo(
          (position.pixels + position.viewportDimension * .8).clamp(
            0,
            position.maxScrollExtent,
          ),
        );
        await settleReal(tester, ticks: 2);
      }
      expect(checked, greaterThan(0));
      await harness.unmount(tester);
    });
  }

  test('the synthetic week falls in the week Today reads', () {
    expect(
      isoDate(DateTime.now()).compareTo(isoDate(weekStart(DateTime.now()))),
      greaterThanOrEqualTo(0),
    );
  });
}
