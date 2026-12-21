import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/session/live_set_card.dart';
import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:alkion/util/dates.dart';
import 'package:alkion/session/catalog_set_values_editor.dart';
import 'package:alkion/widgets/rir_picker.dart';
import 'package:alkion/widgets/tag.dart';

import '../support/app_fonts.dart';
import '../support/catalog_rows.dart';
import '../support/l10n_harness.dart';
import '../support/layout_expect.dart';
import '../support/rir_expect.dart';

const _ex = Exercise(
  id: 'lp',
  name: 'Leg press',
  slug: 'lp',
  compound: true,
  isTemplate: false,
);

/// A live catalog set of 140 kg × 6, as the workout holds it.
SetState _s({bool done = false, bool warmup = false}) => syntheticLiveSet(
  's',
  syntheticSelection('lp', label: 'Leg press', externalLoad: true),
  load: '140',
  reps: '6',
  rir: warmup ? null : 1,
  warmup: warmup,
  done: done,
);

void main() {
  // Real metrics: the RIR row's layout depends on the caption's width.
  setUpAll(preloadAppFonts);

  late int changes;
  late int unlogs;
  late int deletes;
  late int closes;
  setUp(() {
    changes = 0;
    unlogs = 0;
    deletes = 0;
    closes = 0;
  });

  const openSet = Key('open-set');

  /// The open set as the exercise block lays it out: the title row over the
  /// editor, the rail down their leading edge.
  Widget card(
    SetState s, {
    int idx = 2,
    ({double weight, int reps, String date})? last,
    bool lastUnavailable = false,
    ({int low, int high})? range,
    Widget? reference,
    bool firstTime = false,
    bool closable = true,
    bool deletable = true,
  }) => Stack(
    key: openSet,
    children: [
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          LiveSetTitle(
            set: s,
            workIndex: s.isWarmup ? -1 : idx,
            repRange: range,
            onClose: closable ? () => closes++ : null,
          ),
          LiveSetCard(
            set: s,
            exercise: _ex,
            lastTop: last,
            lastTopUnavailable: lastUnavailable,
            now: DateTime.now(),
            unit: UnitService(),
            onChanged: () => changes++,
            onMarkNotDone: () => unlogs++,
            onDelete: deletable ? () => deletes++ : null,
            valuesEditor: CatalogSetValuesEditor(
              evidence: s.catalog!,
              unit: UnitService(),
              onMetricChanged: (_, __, ___) {},
            ),
            reference: reference,
            firstTime: firstTime,
          ),
        ],
      ),
      const Positioned.fill(child: LiveSetRail()),
    ],
  );

  Widget host(
    Widget child, {
    Locale locale = const Locale('en'),
    double width = 260,
  }) => wrapL10n(
    SingleChildScrollView(
      child: SizedBox(width: width, child: child),
    ),
    locale: locale,
  );

  testWidgets('labels: pending set, warm-up, logged', (tester) async {
    await tester.pumpWidget(host(card(_s())));
    expect(find.text('SET 2'), findsOneWidget);
    await tester.pumpWidget(host(card(_s(warmup: true))));
    expect(find.text('WARM-UP'), findsOneWidget);
    await tester.pumpWidget(host(card(_s(done: true), idx: 1)));
    expect(find.text('SET 1 · LOGGED'), findsOneWidget);
  });

  testWidgets('a logged working set can still correct its RIR', (tester) async {
    final s = _s(done: true);
    await tester.pumpWidget(host(card(s)));
    expect(tester.getSize(find.byKey(const Key('rir-3'))).height, 48);
    await tester.tap(find.byKey(const Key('rir-3')));
    expect(s.rir, 3);
    expect(changes, 1);
  });

  // The open set's width in a block on a 320dp and a 412dp phone (the
  // page's 16dp inset on each side), and the chip rows its RIR row must
  // fall into there.
  for (final (width, scale, rows) in const [
    (288.0, 1.0, 2),
    (288.0, 2.0, 2),
    (380.0, 1.0, 1),
    (380.0, 2.0, 1),
  ]) {
    testWidgets(
      'every RIR chip is at least 48x48 at ${width.toInt()}dp / ${scale}x, '
      'in $rows row${rows == 1 ? '' : 's'}',
      (tester) async {
        await tester.pumpWidget(
          MediaQuery(
            data: MediaQueryData(
              size: Size(width + 32, 900),
              textScaler: TextScaler.linear(scale),
            ),
            child: host(card(_s(done: true)), width: width),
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
    await tester.pumpWidget(host(card(_s(done: true)), width: 288));
    await tester.pumpAndSettle();
    expect(expectRirChipsAtLeast48(tester), 2);
    expectCaptionOnFirstRirRow(tester, find.text('RIR'));
  });

  for (final code in ['en', 'it']) {
    testWidgets('a tap on the RIR caption explains RIR ($code)', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final locale = Locale(code);
      await tester.pumpWidget(host(card(_s()), locale: locale));
      final l = lookupAppLocalizations(locale);
      expect(find.text(l.plainWorkoutRirHint), findsNothing);
      // A screen reader hears the hint as the caption's tooltip.
      expect(
        tester.getSemantics(find.text('RIR')).tooltip,
        l.plainWorkoutRirHint,
      );
      await tester.tap(find.text('RIR'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(l.plainWorkoutRirHint), findsOneWidget);
      expect(changes, 0, reason: 'the hint changes no value');
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.text(l.plainWorkoutRirHint), findsNothing);
      handle.dispose();
    });
  }

  testWidgets('RIR is available for pending work and absent for warm-ups', (
    tester,
  ) async {
    await tester.pumpWidget(host(card(_s())));
    expect(find.byKey(const Key('rir-0')), findsOneWidget);
    await tester.pumpWidget(host(card(_s(done: true, warmup: true))));
    expect(find.byKey(const Key('rir-0')), findsNothing);
  });

  testWidgets(
    'shows existing history and omits repetitive empty-history guidance',
    (tester) async {
      await tester.pumpWidget(
        host(
          card(
            _s(),
            last: (weight: 140, reps: 9, date: isoDate(DateTime.now())),
          ),
        ),
      );
      expect(find.text('last 140kg × 9 · today'), findsOneWidget);
      await tester.pumpWidget(host(card(_s())));
      expect(find.text('No previous data'), findsNothing);
    },
  );

  // Plan 2026-12-18 D6, A8: the set's actions are at the foot of the open
  // set; no set has a menu.
  testWidgets('the foot holds Delete set, and Mark as not done for a logged '
      'set; each is a 48dp target; no menu button', (tester) async {
    final tokens = WorkoutTokens.dark(accents[0]);
    final delete = find.byKey(const Key('live-delete-set'));
    final notDone = find.byKey(const Key('live-mark-not-done'));

    await tester.pumpWidget(host(card(_s())));
    expect(find.text('Mark as not done'), findsNothing);
    expect(notDone, findsNothing);
    expect(find.text('Delete set'), findsOneWidget);
    expect(
      tester.widget<Text>(find.text('Delete set')).style!.color,
      tokens.danger,
    );
    expect(find.byType(IconButton), findsNothing);
    await tester.tap(delete);
    expect(deletes, 1);
    expect(unlogs, 0);

    await tester.pumpWidget(host(card(_s(done: true))));
    for (final target in [delete, notDone]) {
      final size = tester.getSize(target);
      expect(size.height, greaterThanOrEqualTo(48));
      expect(size.width, greaterThanOrEqualTo(48));
    }
    // Mark as not done leads; Delete set follows it.
    expect(
      tester.getTopLeft(notDone).dx,
      lessThan(tester.getTopLeft(delete).dx),
    );
    await tester.tap(notDone);
    expect(unlogs, 1);
    expect(deletes, 1);
    await tester.tap(delete);
    expect(deletes, 2);
    expect(find.byType(IconButton), findsNothing);
  });

  testWidgets('without a delete handler the foot shows no Delete set', (
    tester,
  ) async {
    await tester.pumpWidget(host(card(_s(), deletable: false)));
    expect(find.byKey(const Key('live-delete-set')), findsNothing);
    await tester.pumpWidget(host(card(_s(done: true), deletable: false)));
    expect(find.byKey(const Key('live-delete-set')), findsNothing);
    expect(find.byKey(const Key('live-mark-not-done')), findsOneWidget);
  });

  // Plan 2026-12-18 D8, A10: a tap on the title row closes the set.
  testWidgets('the title row is one 48dp button, read as expanded, and a '
      'tap on it closes the set', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(host(card(_s(), range: (low: 8, high: 12))));
    final title = find.byKey(const Key('live-set-title'));
    expect(tester.getSize(title).height, greaterThanOrEqualTo(48));
    expect(tester.getSize(title).width, 260);
    final node = tester.getSemantics(title);
    expect(node.flagsCollection.isButton, isTrue);
    expect(node.flagsCollection.isExpanded, Tristate.isTrue);
    expect(node.getSemanticsData().label, 'SET 2');
    await tester.tap(title);
    expect(closes, 1);
    // Anywhere on the row, its end included.
    await tester.tapAt(tester.getRect(title).centerRight - const Offset(8, 0));
    expect(closes, 2);
    expect(changes, 0);
    handle.dispose();
  });

  testWidgets('where a set cannot be closed the title is plain text', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(host(card(_s(), closable: false)));
    expect(find.byKey(const Key('live-set-title')), findsNothing);
    expect(
      tester.getSemantics(find.text('SET 2')).flagsCollection.isButton,
      isFalse,
    );
    handle.dispose();
  });

  testWidgets('no overflow at 320dp / 1.3× (it)', (tester) async {
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(
          size: Size(320, 900),
          textScaler: TextScaler.linear(1.3),
        ),
        child: host(
          card(
            _s(done: true),
            last: (weight: 142.5, reps: 12, date: '2026-09-01'),
          ),
          locale: const Locale('it'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  // Plan 2026-12-18 D10, A15: the open set is flat. What draws a fill or a
  // border under it is an input (the rulers, the RIR chips), a tag or a
  // button, never a container of its own; its one mark is the rail.
  bool draws(Widget w) => switch (w) {
    DecoratedBox(decoration: BoxDecoration(:final color, :final border)) =>
      color != null || border != null,
    DecoratedBox() => true,
    ColoredBox(:final color) => color.a > 0,
    Container(:final decoration, :final color) =>
      decoration != null || color != null,
    Material(:final color, :final type) =>
      type != MaterialType.transparency && color != null && color.a > 0,
    Card() => true,
    _ => false,
  };
  List<Widget> ownBoxes(WidgetTester tester) => [
    for (final element
        in find
            .descendant(
              of: find.byKey(openSet),
              matching: find.byWidgetPredicate(draws),
            )
            .evaluate())
      if (element.findAncestorWidgetOfExactType<RirPicker>() == null &&
          element.findAncestorWidgetOfExactType<CatalogSetValuesEditor>() ==
              null &&
          element.findAncestorWidgetOfExactType<Tag>() == null &&
          element.findAncestorWidgetOfExactType<TextButton>() == null &&
          element.findAncestorWidgetOfExactType<LiveSetRail>() == null)
        element.widget,
  ];
  final rail = find.byKey(const Key('live-set-rail'));

  for (final brightness in Brightness.values) {
    testWidgets('the open set has no box, fill or outline: its one mark is '
        'a 2dp accent rail down its leading edge (${brightness.name})', (
      tester,
    ) async {
      final tokens = brightness == Brightness.dark
          ? WorkoutTokens.dark(accents[0])
          : WorkoutTokens.light(accents[0]);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(brightness, accents[0]),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SingleChildScrollView(
              child: card(_s(done: true), range: (low: 8, high: 12)),
            ),
          ),
        ),
      );
      expect(ownBoxes(tester), isEmpty);
      expect(rail, findsOneWidget);
      expect(tester.widget<ColoredBox>(rail).color, tokens.accentText);
      final mark = tester.getRect(rail);
      final section = tester.getRect(find.byKey(openSet));
      expect(mark.width, LiveSetRail.width);
      expect(LiveSetRail.width, 2);
      expect(mark.left, section.left);
      expect((mark.top, mark.bottom), (section.top, section.bottom));
      // The title and the foot start at the section's inset from the rail.
      expect(tester.getRect(find.text('SET 2 · LOGGED')).left, liveSetInset);
      expect(tester.getRect(find.text('Delete set')).left, greaterThan(16));
    });
  }

  // The rail is a non-text UI mark on the page: it needs 3:1 against it, in
  // both themes and for every accent (the check the outline had).
  for (final brightness in Brightness.values) {
    test('the rail reads against the page in ${brightness.name}', () {
      for (final accent in accents) {
        final t = brightness == Brightness.dark
            ? WorkoutTokens.dark(accent)
            : WorkoutTokens.light(accent);
        expect(
          contrastRatio(t.accentText, t.bg),
          greaterThanOrEqualTo(3),
          reason: '$accent on ${t.bg}',
        );
      }
    });
  }

  testWidgets('the rail takes no pointer: a tap on it reaches the title row', (
    tester,
  ) async {
    await tester.pumpWidget(host(card(_s())));
    await tester.tapAt(tester.getRect(rail).topCenter + const Offset(0, 24));
    expect(closes, 1);
  });

  // Plan 2026-12-18 D3, A5: the first-time line shows only where there is
  // no last-session reference.
  for (final code in ['en', 'it', 'de', 'es']) {
    testWidgets('an exercise with no earlier session says it is the first '
        'time ($code)', (tester) async {
      final locale = Locale(code);
      final l = lookupAppLocalizations(locale);
      final line = find.byKey(const Key('live-first-time'));
      await tester.pumpWidget(
        host(card(_s(), firstTime: true), locale: locale),
      );
      expect(line, findsOneWidget);
      expect(find.text(l.sessionFirstTime), findsOneWidget);
      expect(l.sessionFirstTime, isNotEmpty);
      // Not with a last-session reference of any kind.
      await tester.pumpWidget(
        host(
          card(
            _s(),
            firstTime: true,
            last: (weight: 140, reps: 9, date: isoDate(DateTime.now())),
          ),
          locale: locale,
        ),
      );
      expect(line, findsNothing);
      expect(find.text(l.sessionFirstTime), findsNothing);
      await tester.pumpWidget(
        host(
          card(_s(), firstTime: true, lastUnavailable: true),
          locale: locale,
        ),
      );
      expect(find.text(l.sessionFirstTime), findsNothing);
      expect(find.text(l.alkionBaselineUnavailable), findsOneWidget);
      await tester.pumpWidget(
        host(
          card(
            _s(),
            firstTime: true,
            reference: const SizedBox(key: Key('ref'), height: 20),
          ),
          locale: locale,
        ),
      );
      expect(find.text(l.sessionFirstTime), findsNothing);
      expect(find.byKey(const Key('ref')), findsOneWidget);
      // Nor where an earlier session exists.
      await tester.pumpWidget(host(card(_s()), locale: locale));
      expect(find.text(l.sessionFirstTime), findsNothing);
    });
  }

  test('the first-time line is its own words in each language', () {
    final lines = {
      for (final code in ['en', 'it', 'de', 'es'])
        lookupAppLocalizations(Locale(code)).sessionFirstTime,
    };
    expect(lines, hasLength(4));
  });

  testWidgets('a rep range is a tag beside the label, read as "Rep range"', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(host(card(_s(), range: (low: 8, high: 12))));
    expect(find.text('8–12'), findsOneWidget);
    expect(find.textContaining('Rep range:'), findsNothing);
    expect(
      tester.getCenter(find.text('8–12')).dy,
      closeTo(tester.getCenter(find.text('SET 2')).dy, 2),
    );
    expect(
      tester
          .getSemantics(find.byKey(const Key('live-rep-range')))
          .getSemanticsData()
          .label,
      'Rep range 8–12',
    );
    handle.dispose();
  });

  testWidgets('a fixed or absent rep range shows no tag', (tester) async {
    await tester.pumpWidget(host(card(_s(), range: (low: 10, high: 10))));
    expect(find.byKey(const Key('live-rep-range')), findsNothing);
    await tester.pumpWidget(host(card(_s())));
    expect(find.byKey(const Key('live-rep-range')), findsNothing);
  });

  testWidgets('tapping the selected RIR chip clears it; no Clear RIR button', (
    tester,
  ) async {
    final s = _s(done: true);
    await tester.pumpWidget(host(card(s)));
    expect(find.text('Clear RIR'), findsNothing);
    await tester.tap(find.byKey(const Key('rir-1')));
    expect(s.rir, isNull);
    expect(changes, 1);
  });

  testWidgets('without a reference the card keeps no gap for it', (
    tester,
  ) async {
    const marker = SizedBox(key: Key('ref'), height: 20);
    await tester.pumpWidget(host(card(_s(), reference: marker)));
    final withRef = tester.getSize(find.byType(LiveSetCard)).height;
    await tester.pumpWidget(host(card(_s())));
    final without = tester.getSize(find.byType(LiveSetCard)).height;
    // Only the reference and its 10dp gap go.
    expect(withRef - without, 30);
    // The first-time line takes the reference's place, gap included.
    await tester.pumpWidget(host(card(_s(), firstTime: true)));
    expect(
      tester.getSize(find.byType(LiveSetCard)).height - without,
      10 + tester.getSize(find.byKey(const Key('live-first-time'))).height,
    );
  });

  for (final code in ['en', 'de', 'it', 'es']) {
    testWidgets('label, range tag, last line and foot actions fit 320dp / '
        '2.0x ($code)', (tester) async {
      tester.view.physicalSize = const Size(320, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(
            size: Size(320, 1400),
            textScaler: TextScaler.linear(2.0),
          ),
          child: host(
            card(
              _s(done: true),
              idx: 12,
              range: (low: 10, high: 15),
              last: (weight: 142.5, reps: 12, date: '2026-09-01'),
            ),
            locale: Locale(code),
            width: 288,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('10–15'), findsOneWidget);
      expectNoSplitWords(tester);
      for (final key in [
        'live-set-title',
        'live-mark-not-done',
        'live-delete-set',
      ]) {
        final size = tester.getSize(find.byKey(Key(key)));
        expect(size.height, greaterThanOrEqualTo(48), reason: key);
        expect(size.width, greaterThanOrEqualTo(48), reason: key);
      }
      // The first-time line fits too.
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(
            size: Size(320, 1400),
            textScaler: TextScaler.linear(2.0),
          ),
          child: host(
            card(_s(), idx: 12, firstTime: true),
            locale: Locale(code),
            width: 288,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('live-first-time')), findsOneWidget);
      expectNoSplitWords(tester);
    });
  }
}
