import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:alkion/theme/motion.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/session/session_header.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:alkion/theme/alkion_icon.dart';
import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/widgets/fit_label.dart';

import '../support/l10n_harness.dart';
import '../support/icon_finders.dart';
import '../support/layout_expect.dart';
import '../support/fold_trace.dart';

const _ex = Exercise(
  id: 'lc',
  name: 'Lying leg curl',
  slug: 'lc',
  compound: false,
  isTemplate: false,
);

/// A catalog set in a load-and-reps context; an empty [load] or [reps]
/// leaves that value out.
SetState _typed(
  String id, {
  bool warmup = false,
  bool done = false,
  String load = '18',
  String reps = '12',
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
      displayLabel: 'Seated leg curl, single leg with ankle strap',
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
        reps,
        metric: 'repetitions',
        unit: 'count',
      ),
    },
  ),
);

BlockState _blockOf(List<SetState> warm, List<SetState> work) => BlockState(
  exercise: _ex,
  resolved: const ResolvedSlot(
    exercise: _ex,
    workSets: 1,
    warmupSets: 0,
    repLow: 8,
    repHigh: 10,
    rirLow: 1,
    rirHigh: 1,
  ),
  warmupSets: warm,
  workingSets: work,
  expanded: true,
);

final _draft = SessionDraft(
  templateId: 't',
  name: 'Lower B',
  focus: 'Posterior Chain',
  startedAt: DateTime(2026, 9, 24, 16),
  blocks: const [],
);

/// The header's wall clock: 1:02 into the workout.
final _now = DateTime(2026, 9, 24, 16, 1, 2);
DateTime _clock() => _now;

/// The screen's one-second ticks; these headers show a fixed time.
final _ticks = ChangeNotifier();

void main() {
  late int adds, skips, menus, mins;
  setUp(() => adds = skips = menus = mins = 0);

  // The remaining line is painted: read its fraction and fill from the
  // painter rather than from a laid-out box.
  final track = find.byKey(const Key('rest-remaining-track'));
  RemainingLinePainter linePainter(WidgetTester tester) =>
      tester
              .widget<CustomPaint>(
                find.descendant(of: track, matching: find.byType(CustomPaint)),
              )
              .painter!
          as RemainingLinePainter;
  double fillOf(WidgetTester tester) => linePainter(tester).fraction.value;
  Color fillColorOf(WidgetTester tester) => linePainter(tester).fill;

  Widget header({
    DateTime? restStart,
    int restTotal = 0,
    DateTime? restEndedAt,
    bool showRestRow = false,
    Locale locale = const Locale('en'),
    TextDirection direction = TextDirection.ltr,
    String nextLabel = 'Next · Lying leg curl · Set 1 · 40kg × 8',
    bool restExtensionAvailable = true,
    int doneWork = 1,
    int prCount = 0,
    SessionDraft? draft,
  }) => wrapL10n(
    Directionality(
      textDirection: direction,
      child: SessionHeader(
        draft: draft ?? _draft,
        doneWork: doneWork,
        totalWork: 14,
        prCount: prCount,
        restStart: restStart,
        restTotal: restTotal,
        restEndedAt: restEndedAt,
        showRestRow: showRestRow,
        restExtensionAvailable: restExtensionAvailable,
        nextLabel: ValueNotifier(nextLabel),
        ticks: _ticks,
        now: _clock,
        onMinimize: () => mins++,
        onMenu: () => menus++,
        onAdd30s: () => adds++,
        onSkip: () => skips++,
      ),
    ),
    locale: locale,
  );

  for (final direction in TextDirection.values) {
    testWidgets('minimize points down and keeps its target in $direction', (
      tester,
    ) async {
      await tester.pumpWidget(header(direction: direction));
      final button = find.byKey(const Key('session-minimize'));
      expect(
        find.descendant(
          of: button,
          matching: findGlyph(AlkionGlyph.chevronDown),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: button,
          matching: findGlyph(AlkionGlyph.chevronRight),
        ),
        findsNothing,
      );
      expect(tester.getSize(button), const Size(48, 48));
      await tester.tap(button);
      expect(mins, 1);
    });
  }

  testWidgets('before the first log: no rest row', (tester) async {
    await tester.pumpWidget(header());
    expect(find.text('REST'), findsNothing);
    expect(find.text('+30s'), findsNothing);
    expect(find.text('1:02'), findsOneWidget);
  });

  testWidgets('resting: countdown, next line and 48dp chips that fire', (
    tester,
  ) async {
    await tester.pumpWidget(header(restStart: _now, restTotal: 90));
    expect(find.text('REST'), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('rest-clock'))).data,
      '1:30',
    );
    expect(
      find.text('Next · Lying leg curl · Set 1 · 40kg × 8'),
      findsOneWidget,
    );
    final add = find.byKey(const Key('rest-add'));
    final skip = find.byKey(const Key('rest-skip'));
    expect(tester.getSize(add).height, greaterThanOrEqualTo(48));
    expect(tester.getSize(skip).height, greaterThanOrEqualTo(48));
    await tester.tap(add);
    await tester.tap(skip);
    expect((adds, skips), (1, 1));
  });

  testWidgets(
    'after rest: RESTED counts up from the end, chips keep their space but are gone',
    (tester) async {
      await tester.pumpWidget(
        header(
          showRestRow: true,
          restEndedAt: _now.subtract(const Duration(seconds: 84)),
        ),
      );
      expect(find.text('RESTED'), findsOneWidget);
      expect(find.text('1:24'), findsOneWidget);
      expect(
        find.text('Next · Lying leg curl · Set 1 · 40kg × 8'),
        findsOneWidget,
      );
      expect(find.text('+30s').hitTestable(), findsNothing);
      expect(find.bySemanticsLabel('+30s'), findsNothing);
    },
  );

  testWidgets('after rest with no known end: the label without a time', (
    tester,
  ) async {
    await tester.pumpWidget(header(showRestRow: true));
    expect(find.text('RESTED'), findsOneWidget);
    expect(find.textContaining(':'), findsOneWidget); // only the elapsed 1:02
  });

  testWidgets(
    "a finished countdown the controller hasn't stopped yet reads as rested from its end",
    (tester) async {
      await tester.pumpWidget(
        header(
          showRestRow: true,
          restStart: _now.subtract(const Duration(seconds: 100)),
          restTotal: 90,
        ),
      );
      expect(find.text('RESTED'), findsOneWidget);
      expect(find.text('0:10'), findsOneWidget);
    },
  );

  testWidgets('a future end clamps to 0:00; a very long rest caps at 99:59', (
    tester,
  ) async {
    await tester.pumpWidget(
      header(
        showRestRow: true,
        restEndedAt: _now.add(const Duration(minutes: 5)),
      ),
    );
    expect(find.text('0:00'), findsOneWidget);
    await tester.pumpWidget(
      header(
        showRestRow: true,
        restEndedAt: _now.subtract(const Duration(hours: 3)),
      ),
    );
    expect(find.text('99:59'), findsOneWidget);
  });

  for (final width in const [412.0, 320.0]) {
    for (final scale in const [1.0, 2.0]) {
      for (final locale in const [
        Locale('en'),
        Locale('de'),
        Locale('es'),
        Locale('it'),
      ]) {
        testWidgets(
          'resting and rested are the same height at ${width}dp / $scale× ${locale.languageCode}',
          (tester) async {
            tester.view.physicalSize = Size(width, 900);
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.reset);
            Future<double> heightOf(Widget h) async {
              await tester.pumpWidget(
                MediaQuery(
                  data: MediaQueryData(
                    size: Size(width, 900),
                    textScaler: TextScaler.linear(scale),
                  ),
                  child: h,
                ),
              );
              expect(tester.takeException(), isNull);
              expect(
                tester.getTopLeft(find.byKey(const Key('session-progress'))).dx,
                tester.getTopLeft(find.byKey(const Key('session-title'))).dx,
              );
              return tester.getSize(find.byType(SessionHeader)).height;
            }

            final resting = await heightOf(
              header(
                showRestRow: true,
                restStart: _now,
                restTotal: 180,
                locale: locale,
              ),
            );
            final rested = await heightOf(
              header(
                showRestRow: true,
                restEndedAt: _now.subtract(const Duration(seconds: 84)),
                locale: locale,
              ),
            );
            final unknown = await heightOf(
              header(showRestRow: true, locale: locale),
            );
            expect(rested, resting);
            expect(unknown, resting);
          },
        );
      }
    }
  }

  testWidgets('menu and minimize are labelled 48dp buttons', (tester) async {
    await tester.pumpWidget(header());
    await tester.tap(find.bySemanticsLabel('Workout options'));
    await tester.tap(find.bySemanticsLabel('Minimize'));
    expect((menus, mins), (1, 1));
    expect(
      tester.getSize(find.byKey(const Key('session-menu'))).height,
      greaterThanOrEqualTo(48),
    );
  });

  testWidgets('no overflow at 320dp / 1.3× (de) while resting', (tester) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(
          size: Size(320, 800),
          textScaler: TextScaler.linear(1.3),
        ),
        child: header(
          restStart: _now,
          restTotal: 180,
          locale: const Locale('de'),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    final skip = find.byKey(const Key('rest-skip'));
    expect(tester.getSize(skip).width, greaterThanOrEqualTo(56));
    expect(tester.getSize(skip).height, greaterThanOrEqualTo(48));
    final nextLine = find.text('Next · Lying leg curl · Set 1 · 40kg × 8');
    expect(tester.getSize(nextLine).width, greaterThanOrEqualTo(200));
  });

  testWidgets('392dp / 1.0× en: the next line gets its own full-width row', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(392, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(size: Size(392, 800)),
        child: header(restStart: _now, restTotal: 90),
      ),
    );
    final next = find.text('Next · Lying leg curl · Set 1 · 40kg × 8');
    expect(tester.getSize(next).width, greaterThanOrEqualTo(300));
  });

  testWidgets(
    '392dp / 1.0× en: the rest chips hug their labels instead of filling the row',
    (tester) async {
      tester.view.physicalSize = const Size(392, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(size: Size(392, 800)),
          child: header(restStart: _now, restTotal: 90),
        ),
      );
      for (final key in const [Key('rest-add'), Key('rest-skip')]) {
        final size = tester.getSize(find.byKey(key));
        expect(size.width, inInclusiveRange(56, 100), reason: '$key');
        expect(size.height, 48, reason: '$key');
      }
    },
  );

  for (final width in const [360.0, 412.0]) {
    testWidgets(
      '${width}dp / 1.0× de: the Skip chip shows its whole label while resting',
      (tester) async {
        tester.view.physicalSize = Size(width, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MediaQuery(
            data: MediaQueryData(size: Size(width, 800)),
            child: header(
              restStart: _now,
              restTotal: 90,
              locale: const Locale('de'),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        for (final key in const [Key('rest-add'), Key('rest-skip')]) {
          final paragraph = tester.renderObject<RenderParagraph>(
            find
                .descendant(
                  of: find.byKey(key),
                  matching: find.byType(RichText),
                )
                .first,
          );
          expect(paragraph.didExceedMaxLines, isFalse, reason: '$key');
        }
      },
    );
  }

  testWidgets('412dp / 1.0× en: the rest clock is drawn at full size', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(412, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(size: Size(412, 800)),
        child: header(restStart: _now, restTotal: 90),
      ),
    );
    final clock = find.byKey(const Key('rest-clock'));
    final laidOut = tester.getSize(clock);
    final drawn = tester.getRect(clock);
    expect(drawn.width, closeTo(laidOut.width, 0.01));
    expect(drawn.height, closeTo(laidOut.height, 0.01));
    // The chips still sit flush right, inside the 12dp end padding.
    expect(
      tester.getRect(find.byKey(const Key('rest-skip'))).right,
      closeTo(400, 0.01),
    );
  });

  testWidgets('remaining line and endpoint use the current rest total', (
    tester,
  ) async {
    final start = _now.subtract(const Duration(seconds: 36));
    Future<void> expectScale(
      int total,
      String endpoint,
      double fraction,
    ) async {
      await tester.pumpWidget(header(restStart: start, restTotal: total));
      expect(
        tester.widget<Text>(find.byKey(const Key('rest-total'))).data,
        endpoint,
      );
      expect(tester.getSize(track).height, 2);
      expect(fillOf(tester), closeTo(fraction, 0.01));
      final semantics = tester.widget<Semantics>(
        find.byKey(const Key('rest-remaining-value')),
      );
      expect(
        semantics.properties.value,
        '${total == 120 ? '1:24' : '1:54'} / $endpoint',
      );
    }

    await expectScale(120, '2:00', 0.7);
    // Extending rest keeps the same origin and changes both the scale and
    // countdown; the accepted specimen's 120 seconds is never hard-coded.
    await expectScale(150, '2:30', 0.76);
  });

  testWidgets('outside rest the line retains completed set progress', (
    tester,
  ) async {
    await tester.pumpWidget(header());
    expect(find.byKey(const Key('rest-scale')), findsNothing);
    expect(fillOf(tester), closeTo(1 / 14, 0.0001));
  });

  for (final code in const ['en', 'de', 'es', 'it']) {
    testWidgets('the Next row fits at 320dp / 2× $code with the exercise', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final l = lookupAppLocalizations(Locale(code));
      final s = _typed('t', warmup: true);
      final label = restNextLabel(l, UnitService(), (
        block: _blockOf([s], []),
        set: s,
      ));
      expect(label, contains('Seated leg curl'));
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(
            size: Size(320, 900),
            textScaler: TextScaler.linear(2),
          ),
          child: header(
            showRestRow: true,
            restStart: _now,
            restTotal: 90,
            locale: Locale(code),
            nextLabel: label,
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.text(label), findsOneWidget);
      expect(find.bySemanticsLabel(label), findsOneWidget);
      expectNoSplitWords(tester);
    });
  }

  for (final code in ['en', 'de', 'es', 'it']) {
    testWidgets('320×568 / 2× $code: only a long title is cut, on its second '
        'line, and the header leaves half the screen', (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final long = SessionDraft(
        templateId: 't',
        name: 'Oberkörper Schwerpunkt Brust & Schultern',
        focus: '',
        // Three digits of minutes: the widest clock.
        startedAt: _now.subtract(const Duration(minutes: 128)),
        blocks: const [],
      );
      for (final (resting, saved, draft) in [
        (true, true, _draft),
        (true, true, long),
        (true, false, _draft),
        (false, true, _draft),
      ]) {
        final where = '$code resting $resting, saved $saved, ${draft.name}';
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(
          Align(
            alignment: Alignment.topCenter,
            child: header(
              showRestRow: true,
              restStart: resting ? _now : null,
              restTotal: 90,
              restEndedAt: resting
                  ? null
                  : _now.subtract(const Duration(minutes: 12)),
              restExtensionAvailable: saved,
              doneWork: 12,
              prCount: 3,
              draft: draft,
              locale: Locale(code),
            ),
          ),
        );
        expect(tester.takeException(), isNull, reason: where);
        expectNoSplitWords(tester, where: where);
        final labels = find.descendant(
          of: find.byType(SessionHeader),
          matching: find.byType(FitLabel),
        );
        for (final element in labels.evaluate()) {
          final label = element.widget as FitLabel;
          final fit =
              tester.renderObject(
                    find
                        .descendant(
                          of: find.byWidget(label),
                          matching: find.byWidgetPredicate(
                            (w) => w is SingleChildRenderObjectWidget,
                          ),
                        )
                        .first,
                  )
                  as RenderFitLabel;
          if (label.key == const Key('session-title')) {
            expect(fit.ellipsized, draft == long, reason: where);
            final title = tester.renderObject<RenderParagraph>(
              find.descendant(
                of: find.byWidget(label),
                matching: find.byType(RichText),
              ),
            );
            expect(title.maxLines, 2, reason: where);
            continue;
          }
          expect(fit.ellipsized, isFalse, reason: '$where: ${label.text}');
        }
        final skip = find.byKey(const Key('rest-skip'));
        for (final target in [
          find.byKey(const Key('session-minimize')),
          find.byKey(const Key('session-menu')),
          if (resting) ...[find.byKey(const Key('rest-add')), skip],
        ]) {
          expect(tester.getSize(target).width, greaterThanOrEqualTo(48));
          expect(tester.getSize(target).height, greaterThanOrEqualTo(48));
        }
        expect(
          tester.getSize(find.byType(SessionHeader)).height,
          lessThanOrEqualTo(568 / 2),
        );
        if (resting && saved) {
          final before = skips;
          await tester.ensureVisible(skip);
          await tester.pump();
          await tester.tap(skip);
          expect(skips, before + 1, reason: where);
        }
      }
    });
  }

  group('restNextLabel', () {
    final l = lookupAppLocalizations(const Locale('en'));
    final unit = UnitService();
    SetState classic(
      String id, {
      double kg = 40,
      bool warmup = false,
      bool done = false,
    }) => SetState(
      id: id,
      weightKg: kg,
      reps: 8,
      rir: warmup ? null : 1,
      isWarmup: warmup,
      done: done,
    );

    test('the exercise leads while its block has no logged set', () {
      final s = classic('s');
      expect(
        restNextLabel(l, unit, (block: _blockOf([], [s]), set: s)),
        'Next · Lying leg curl · Set 1 · 40kg × 8',
      );
      final w = classic('w', kg: 20, warmup: true);
      expect(
        restNextLabel(l, unit, (block: _blockOf([w], []), set: w)),
        'Next · Lying leg curl · Warm-up · 20kg × 8',
      );
    });

    test('after a logged set in the block, only the set and values', () {
      final w = classic('w', kg: 20, warmup: true, done: true);
      final s = classic('s');
      expect(
        restNextLabel(l, unit, (block: _blockOf([w], [s]), set: s)),
        'Next · Set 1 · 40kg × 8',
      );
    });

    test('a classic set with unavailable values says so', () {
      final s = classic('s')..weightUnavailable = true;
      final done = classic('d', done: true);
      expect(
        restNextLabel(l, unit, (block: _blockOf([], [done, s]), set: s)),
        'Next · Set 2 · Values unavailable',
      );
    });

    test('catalog sets use the compact values and the same rule', () {
      final t1 = _typed('t1');
      expect(
        restNextLabel(l, unit, (block: _blockOf([], [t1]), set: t1)),
        'Next · Seated leg curl, single leg with ankle strap · Set 1 · '
        '18 kg × 12',
      );
      final done = _typed('d', done: true);
      final t2 = _typed('t2', load: '20.5');
      final warm = _typed('w', warmup: true, load: '10');
      final b = _blockOf([warm], [done, t2]);
      expect(
        restNextLabel(l, unit, (block: b, set: t2)),
        'Next · Set 2 · 20.5 kg × 12',
      );
      expect(
        restNextLabel(l, unit, (block: b, set: warm)),
        'Next · Warm-up · 10 kg × 12',
      );
    });

    test('a catalog set without values shows none', () {
      final done = _typed('d', done: true);
      final empty = _typed('e', load: '', reps: '');
      final repsOnly = _typed('r', load: '');
      final b = _blockOf([], [done, empty, repsOnly]);
      expect(restNextLabel(l, unit, (block: b, set: empty)), 'Next · Set 2');
      expect(
        restNextLabel(l, unit, (block: b, set: repsOnly)),
        'Next · Set 3 · 12 reps',
      );
    });

    test('nothing left: finish', () {
      expect(restNextLabel(l, unit, null), 'Next · Finish workout');
    });

    test(
      'while a logged set is open for correction, names the real next set',
      () {
        final s1 = classic('s1', done: true);
        final s2 = classic('s2', kg: 42.5);
        final c = ActiveSessionController()
          ..seedForTest(
            SessionDraft(
              templateId: null,
              name: 'W',
              focus: '',
              startedAt: DateTime(2026, 9, 29, 10),
              blocks: [
                _blockOf([], [s1, s2]),
              ],
            ),
          );
        c.focusSet(s1);
        expect(
          restNextLabel(l, unit, c.nextPendingSet),
          'Next · Set 2 · 42.5kg × 8',
        );
      },
    );
  });

  // ── Fluid rest line (round 2, A4) and the header accents (A5) ────────────

  // Every frame callback still registered: a running ticker holds one.
  int frameCallbacks(WidgetTester tester) =>
      tester.binding.transientCallbackCount;
  // One theme instance for every pump: a fresh `buildTheme` per pump makes
  // MaterialApp's implicit theme animations run and hold frame callbacks.
  final themes = {
    for (final b in Brightness.values) b: buildTheme(b, accents[0]),
  };
  Widget steady({
    DateTime? restStart,
    int restTotal = 0,
    DateTime? restEndedAt,
    bool showRestRow = false,
    Brightness brightness = Brightness.dark,
  }) => MaterialApp(
    theme: themes[brightness],
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
      body: SessionHeader(
        draft: _draft,
        doneWork: 3,
        totalWork: 12,
        prCount: 0,
        restStart: restStart,
        restTotal: restTotal,
        restEndedAt: restEndedAt,
        showRestRow: showRestRow || restStart != null,
        nextLabel: ValueNotifier('Next'),
        ticks: _ticks,
        now: _clock,
        onMinimize: () {},
        onMenu: () {},
        onAdd30s: () {},
        onSkip: () {},
      ),
    ),
  );

  testWidgets('with animations on the rest fill moves between second ticks', (
    tester,
  ) async {
    await tester.pumpWidget(steady(restStart: _now, restTotal: 90));
    final clock = tester.widget<Text>(find.byKey(const Key('rest-clock'))).data;
    final first = fillOf(tester);
    expect(frameCallbacks(tester), greaterThan(0));
    CustomPaint line() => tester.widget<CustomPaint>(
      find.descendant(of: track, matching: find.byType(CustomPaint)),
    );
    final painted = line();
    await tester.pump(const Duration(milliseconds: 250));
    final quarter = fillOf(tester);
    // A tick repaints the same painter; nothing was rebuilt.
    expect(line(), same(painted));
    await tester.pump(const Duration(milliseconds: 250));
    final half = fillOf(tester);
    // A quarter second of a 90 s rest each, well inside one second.
    expect(first - quarter, closeTo(0.25 / 90, 0.001));
    expect(quarter - half, closeTo(0.25 / 90, 0.001));
    // The line sits behind its own repaint boundary.
    expect(
      find.descendant(of: track, matching: find.byType(RepaintBoundary)),
      findsOneWidget,
    );
    // The countdown text keeps its once-per-second step.
    expect(
      tester.widget<Text>(find.byKey(const Key('rest-clock'))).data,
      clock,
    );
  });

  testWidgets('+30s retargets the moving fill at once', (tester) async {
    final start = _now.subtract(const Duration(seconds: 45));
    await tester.pumpWidget(steady(restStart: start, restTotal: 90));
    await tester.pump(const Duration(milliseconds: 100));
    expect(fillOf(tester), closeTo(45 / 90, 0.01));
    await tester.pumpWidget(steady(restStart: start, restTotal: 120));
    expect(fillOf(tester), closeTo(75 / 120, 0.01));
    await tester.pump(const Duration(milliseconds: 500));
    expect(fillOf(tester), lessThan(75 / 120));
    expect(frameCallbacks(tester), greaterThan(0));
  });

  testWidgets('under reduced motion the fill steps per second with no ticker', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        FakeAccessibilityFeatures.allOn;
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final start = _now;
    await tester.pumpWidget(steady(restStart: start, restTotal: 90));
    expect(fillOf(tester), 1.0);
    expect(frameCallbacks(tester), 0);
    await tester.pump(const Duration(milliseconds: 500));
    expect(fillOf(tester), 1.0);
    expect(tester.binding.hasScheduledFrame, isFalse);
    // The header's next second-tick rebuild moves it by one whole step.
    await tester.pumpWidget(
      steady(
        restStart: start.subtract(const Duration(seconds: 1)),
        restTotal: 90,
      ),
    );
    expect(fillOf(tester), 89 / 90);
    expect(frameCallbacks(tester), 0);
  });

  testWidgets('the ticker stops when no rest runs, off screen and on dispose', (
    tester,
  ) async {
    await tester.pumpWidget(steady());
    expect(frameCallbacks(tester), 0);
    await tester.pumpWidget(steady(showRestRow: true));
    // The rest row folds in; once it is open nothing ticks.
    await tester.pump(Motion.springSettle);
    expect(frameCallbacks(tester), 0);

    await tester.pumpWidget(steady(restStart: _now, restTotal: 90));
    expect(frameCallbacks(tester), greaterThan(0));
    // Rest over (Skip, or the countdown reached 0): the stepped row returns.
    await tester.pumpWidget(steady(showRestRow: true, restEndedAt: _now));
    // Hiding +30s/Skip moves focus, whose one-off rebuild lands next frame.
    await tester.pump();
    expect(frameCallbacks(tester), 0);

    // A covered route disables its tickers; the line stops and resumes.
    final start = _now;
    Widget gated(bool enabled) => TickerMode(
      enabled: enabled,
      child: steady(restStart: start, restTotal: 90),
    );
    await tester.pumpWidget(gated(true));
    expect(frameCallbacks(tester), greaterThan(0));
    await tester.pumpWidget(gated(false));
    expect(frameCallbacks(tester), 0);
    await tester.pumpWidget(gated(true));
    expect(frameCallbacks(tester), greaterThan(0));

    await tester.pumpWidget(const SizedBox());
    expect(frameCallbacks(tester), 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a rest already run out starts no ticker', (tester) async {
    // Inside the second before the screen ticker stops a finished rest.
    await tester.pumpWidget(
      steady(
        restStart: _now.subtract(const Duration(milliseconds: 90500)),
        restTotal: 91,
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    expect(fillOf(tester), 0);
    expect(frameCallbacks(tester), 0);
  });

  for (final brightness in Brightness.values) {
    WorkoutTokens tokensFor(Color accent) => brightness == Brightness.dark
        ? WorkoutTokens.dark(accent)
        : WorkoutTokens.light(accent);

    testWidgets('the rest fill and set progress use the accent in '
        '${brightness.name}; their text stays neutral', (tester) async {
      final tokens = tokensFor(accents[0]);
      await tester.pumpWidget(steady(brightness: brightness));
      expect(fillColorOf(tester), tokens.accentText);
      expect(fillOf(tester), closeTo(3 / 12, 0.0001));
      final progress = tester.widget<FitLabel>(
        find.byKey(const Key('session-progress')),
      );
      expect(progress.style?.color, tokens.dim);

      await tester.pumpWidget(
        steady(restStart: _now, restTotal: 90, brightness: brightness),
      );
      expect(fillColorOf(tester), tokens.accentText);
      expect(
        tester.widget<Text>(find.byKey(const Key('rest-clock'))).style?.color,
        tokens.text,
      );
      await tester.pumpWidget(const SizedBox());
    });

    test('every accent reads at 3:1 on the rest track and page in '
        '${brightness.name}', () {
      for (final accent in accents) {
        final t = tokensFor(accent);
        for (final ground in [t.surface3, t.bg]) {
          expect(
            contrastRatio(t.accentText, ground),
            greaterThanOrEqualTo(3),
            reason: '$accent on $ground',
          );
        }
      }
    });
  }

  testWidgets('the rest row folds in with the first logged set, the line '
      'under the header moving only with it', (tester) async {
    await tester.pumpWidget(steady());
    final folds = foldsIn(find.byType(SessionHeader));
    // The header's last child, its bottom hairline.
    final bottom = find
        .descendant(
          of: find.byType(SessionHeader),
          matching: find.byType(Container),
        )
        .last;
    final samples = await traceFolds(
      tester,
      folds: folds,
      neighbour: bottom,
      change: () => tester.pumpWidget(steady(restStart: _now, restTotal: 90)),
    );
    expectFoldsAlone(samples);

    tester.platformDispatcher.accessibilityFeaturesTestValue =
        FakeAccessibilityFeatures.allOn;
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(steady());
    await tester.pumpWidget(steady(showRestRow: true));
    expect(
      tester.getSize(folds.first).height + tester.getSize(folds.last).height,
      samples.last.folds,
    );
    expect(tester.takeException(), isNull);
  });
}
