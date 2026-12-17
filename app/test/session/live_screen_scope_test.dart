import 'package:alkion/data/models.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/catalog_ui/catalog_set_format.dart';
import 'package:alkion/session/active_session_screen.dart';
import 'package:alkion/session/exercise_block.dart';
import 'package:alkion/session/live_set_card.dart';
import 'package:alkion/session/session_header.dart';
import 'package:alkion/session/session_manager.dart';
import 'package:alkion/session/set_line.dart';
import 'package:alkion/session/set_values_editor.dart';
import 'package:alkion/settings/settings_service.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:alkion/util/dates.dart';
import 'package:alkion/widgets/rir_picker.dart';
import 'package:alkion/widgets/tag.dart';
import 'package:alkion/widgets/ruler_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../support/app_fonts.dart';
import '../support/screen_harness.dart' show setPhone;

// What the live screen shows follows the workout, the clock, the unit, the
// theme and the language, although each part of it rebuilds only for what it
// shows. Time comes from an injected clock.

final _l = lookupAppLocalizations(const Locale('en'));

/// Answers only the two lookups `addBlock` makes.
/// A store with no history: an added block's selection has no load
/// reference and no recorded dependency.
class _Lookups implements SessionRepository {
  @override
  LocalDatabase get db => _EmptyStore();

  @override
  Future<CatalogLoadReference> catalogLoadReference(
    CatalogSelectionEvidence selection, {
    String? excludeSessionId,
    bool includeLastSets = false,
  }) async => const CatalogLoadReference();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Every read inside a read transaction finds no row.
final class _EmptyStore implements LocalDatabase {
  @override
  Future<T> readTransaction<T>(
    Future<T> Function(LocalRead tx) callback, {
    StoreToken? expected,
  }) => callback(_EmptyRead());

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _EmptyRead implements LocalRead {
  @override
  String get profileId => 'synthetic-profile';

  @override
  Future<Map<String, dynamic>?> getOptional(
    String sql, [
    List<Object?> parameters = const [],
  ]) async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Exercise _exercise(String id) =>
    Exercise(id: id, name: id, slug: id, compound: true, isTemplate: false);

CatalogSelectionEvidence _selection(String exerciseId) =>
    CatalogSelectionEvidence(
      exerciseId: exerciseId,
      contextId: 'context-$exerciseId',
      contextRevision: 1,
      profile: CatalogMeasurementProfileEvidence.forKey('load_reps'),
      displayLabel: 'Typed $exerciseId',
      contextLabel: '',
      resistanceSource: 'external',
      loadConvention: 'reported_mass',
    );

CatalogSetEvidence _evidence(
  CatalogSelectionEvidence selection, {
  String load = '20',
  String reps = '8',
}) => CatalogSetEvidence(
  selection: selection,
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
);

ResolvedSlot _resolved(Exercise ex, {required int work, required int warm}) =>
    ResolvedSlot(
      exercise: ex,
      workSets: work,
      warmupSets: warm,
      repLow: 8,
      repHigh: 10,
      rirLow: 1,
      rirHigh: 2,
    );

/// A catalog exercise of one warm-up and three working sets, its warm-up
/// logged, with a 30 kg best for PR detection.
BlockState _typedBlock(String id) {
  final ex = _exercise(id);
  final selection = _selection(id);
  SetState set(String n, {bool warmup = false, bool done = false}) => SetState(
    id: '$id-$n',
    weightKg: 0,
    reps: 0,
    rir: null,
    isWarmup: warmup,
    done: done,
    catalog: _evidence(selection),
  );
  return BlockState(
    exercise: ex,
    resolved: _resolved(ex, work: 3, warm: 1),
    catalogSelection: selection,
    catalogBaselines: {
      selection.compatibilityKey: CatalogMetricEvidence.fromInput(
        '30',
        metric: 'reported_load',
        unit: 'kg',
      ),
    },
    warmupSets: [set('w', warmup: true, done: true)],
    workingSets: [set('1'), set('2'), set('3')],
    expanded: true,
  );
}

/// An exercise from before the catalog: three working sets of 60 kg × 8.
BlockState _classicBlock(String id) {
  final ex = _exercise(id);
  SetState set(String n) => SetState(
    id: '$id-$n',
    weightKg: 60,
    reps: 8,
    rir: null,
    isWarmup: false,
    done: false,
  );
  return BlockState(
    exercise: ex,
    resolved: _resolved(ex, work: 3, warm: 0),
    warmupSets: [],
    workingSets: [set('1'), set('2'), set('3')],
    expanded: true,
  );
}

final _themes = {
  for (final b in Brightness.values) b: buildTheme(b, accents[0]),
};

/// The screen over a workout of a catalog exercise and a classic one,
/// started [elapsed] before the injected [now]. With [lastSession] (an ISO
/// day) both exercises carry a last-session reference from that day.
final class _Live {
  _Live({
    Duration elapsed = const Duration(minutes: 1, seconds: 5),
    DateTime? now,
    String? lastSession,
  }) : now = now ?? DateTime.now(),
       typed = _typedBlock('press'),
       classic = _classicBlock('bench') {
    if (lastSession != null) {
      typed
        ..lastTop = (weight: 18, reps: 11, date: lastSession)
        ..catalogLastMetrics[typed.catalogSelection!.compatibilityKey] =
            _evidence(typed.catalogSelection!, load: '18', reps: '11').metrics;
      classic.lastTop = (weight: 60, reps: 8, date: lastSession);
    }
    controller.seedForTest(
      SessionDraft(
        templateId: 't',
        name: 'Day',
        focus: '',
        startedAt: this.now.subtract(elapsed),
        blocks: [typed, classic],
      ),
    );
  }

  DateTime now;
  final controller = ActiveSessionController();
  final settings = SettingsService();
  final units = UnitService();
  final BlockState typed, classic;
  Brightness brightness = Brightness.dark;
  Locale locale = const Locale('en');

  Widget _app() => MultiProvider(
    providers: [
      ChangeNotifierProvider<ActiveSessionController>.value(value: controller),
      ChangeNotifierProvider<SessionManager>(create: (_) => SessionManager()),
      ChangeNotifierProvider<SettingsService>.value(value: settings),
      ChangeNotifierProvider<UnitService>.value(value: units),
    ],
    child: MaterialApp(
      theme: _themes[brightness],
      locale: locale,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: const ActiveSessionScreen(),
    ),
  );

  Future<void> mount(WidgetTester tester) async {
    setPhone(tester, width: 420, height: 2400);
    ActiveSessionScreen.clock = () => now;
    addTearDown(() => ActiveSessionScreen.clock = DateTime.now);
    await tester.pumpWidget(_app());
    await tester.pump(const Duration(milliseconds: 600));
  }

  /// Shows the app again with the current [brightness] and [locale], past
  /// the theme's change animation.
  Future<void> restyle(WidgetTester tester) async {
    await tester.pumpWidget(_app());
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// One second passes: the clock moves and the screen's ticker fires.
  Future<void> second(WidgetTester tester) async {
    now = now.add(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
  }

  /// Logs [set] as the live set, as the log bar does, without its rest.
  void log(SetState set, {bool? showRir}) {
    controller.focusSet(set);
    controller.logLiveSet(showRir: showRir);
  }

  /// Ends the test with a widget without tickers, so the screen's timer and
  /// the rest line's ticker dispose.
  Future<void> end(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  }
}

String _text(WidgetTester tester, Key key) {
  final widget = tester.widget(find.byKey(key));
  return switch (widget) {
    Text(:final data?) => data,
    Text(:final textSpan?) => textSpan.toPlainText(),
    _ => throw StateError('$key is ${widget.runtimeType}'),
  };
}

/// The plain text of everything shown under [of].
String _shown(WidgetTester tester, Finder of) => [
  for (final element
      in find.descendant(of: of, matching: find.byType(RichText)).evaluate())
    (element.widget as RichText).text.toPlainText(),
].join(' | ');

/// What a screen reader hears for [set]'s line, its top-set tag included.
String _line(WidgetTester tester, SetState set) => tester
    .getSemantics(
      find.descendant(
        of: find.byKey(ValueKey(set.id)),
        matching: find.byType(SetLine),
      ),
    )
    .label;

String _progress(WidgetTester tester) =>
    _shown(tester, find.byKey(const Key('session-progress')));

void main() {
  setUpAll(preloadAppFonts);

  testWidgets('a value tick on the live catalog set moves its ruler and the '
      'Next line; on a logged set it counts the PR in the header', (
    tester,
  ) async {
    final live = _Live();
    await live.mount(tester);
    final header = find.byType(SessionHeader);
    expect(_shown(tester, header), contains('Next · Set 1 · 20'));
    final ruler = find.byKey(const ValueKey('catalog-ruler-reported_load'));
    tester.widget<RulerPicker>(ruler).onChanged(21);
    await tester.pump();
    expect(tester.widget<RulerPicker>(ruler).value, 21);
    expect(_shown(tester, header), contains('Next · Set 1 · 21'));
    expect(_progress(tester), '0/6 sets');

    // A logged set corrected past the best is a PR in the header.
    final first = live.typed.workingSets.first;
    first.done = true;
    live.controller.focusSet(first);
    await tester.pump();
    expect(_progress(tester), '1/6 sets');
    tester.widget<RulerPicker>(ruler).onChanged(31);
    await tester.pump();
    expect(tester.widget<RulerPicker>(ruler).value, 31);
    expect(_progress(tester), '1/6 sets${_l.sessionPrCount(1)}');
    await live.end(tester);
  });

  testWidgets('each typed value on a classic live set moves its ruler', (
    tester,
  ) async {
    final live = _Live();
    await live.mount(tester);
    live.controller.focusSet(live.classic.workingSets.first);
    await tester.pump();
    final ruler = find.byKey(const Key('live-weight'));
    expect(tester.widget<RulerPicker>(ruler).value, 60);
    // As the modal entry reports a typed value.
    tester.widget<SetValuesEditor>(find.byType(SetValuesEditor)).onWeight(62.5);
    await tester.pump();
    expect(tester.widget<RulerPicker>(ruler).value, 62.5);
    expect(live.classic.workingSets.first.weightKg, 62.5);
    // The second change touches only the weight.
    tester.widget<SetValuesEditor>(find.byType(SetValuesEditor)).onWeight(65);
    await tester.pump();
    expect(tester.widget<RulerPicker>(ruler).value, 65);
    expect(live.classic.workingSets.first.weightKg, 65);
    await live.end(tester);
  });

  testWidgets('logging a set updates its row, the next live set, the header '
      'and the log bar', (tester) async {
    final live = _Live();
    await live.mount(tester);
    final first = live.typed.workingSets[0];
    final second = live.typed.workingSets[1];
    expect(tester.widget<LiveSetCard>(find.byType(LiveSetCard)).set, first);
    expect(find.text(_l.sessionLogSet(1)), findsOneWidget);
    expect(_progress(tester), '0/6 sets');

    await tester.tap(find.byKey(const Key('log-set-bar')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    expect(first.done, isTrue);
    expect(tester.widget<LiveSetCard>(find.byType(LiveSetCard)).set, second);
    expect(_progress(tester), '1/6 sets');
    expect(find.text(_l.sessionLogSet(2)), findsOneWidget);
    // The logged set's line shows its values and the done state.
    expect(
      find.bySemanticsLabel(RegExp('^Set 1, 20 kg × 8.*done')),
      findsOneWidget,
    );
    // Its log started the rest the header counts down.
    expect(live.controller.resting, isTrue);
    expect(_text(tester, const Key('rest-clock')), isNotEmpty);
    await live.end(tester);
  });

  testWidgets('the elapsed time and the rest countdown advance each second', (
    tester,
  ) async {
    final live = _Live();
    await live.mount(tester);
    live.controller.setRestRaw(
      live.now.subtract(const Duration(seconds: 10)),
      90,
    );
    await tester.pump();
    String elapsed() => _shown(
      tester,
      find
          .ancestor(
            of: find.text(_l.sessionElapsed),
            matching: find.byType(Row),
          )
          .first,
    );
    expect(elapsed(), contains('1:05'));
    expect(_text(tester, const Key('rest-clock')), '1:20');

    await live.second(tester);
    expect(elapsed(), contains('1:06'));
    expect(_text(tester, const Key('rest-clock')), '1:19');
    await live.second(tester);
    expect(elapsed(), contains('1:07'));
    expect(_text(tester, const Key('rest-clock')), '1:18');
    expect(
      tester.getSemantics(find.byKey(const Key('rest-remaining-value'))).value,
      '1:18 / 1:30',
    );

    // The countdown runs out: the open screen stops the rest.
    live.now = live.now.add(const Duration(seconds: 77));
    await live.second(tester);
    expect(live.controller.resting, isFalse);
    expect(find.text(_l.restRestedLabel), findsOneWidget);
    await live.end(tester);
  });

  testWidgets('a rest started or changed from the controller shows', (
    tester,
  ) async {
    final live = _Live();
    await live.mount(tester);
    expect(find.byKey(const Key('rest-clock')), findsOneWidget);
    expect(find.text(_l.restRestedLabel), findsOneWidget);

    live.controller.setRestRaw(live.now, 90);
    await tester.pump();
    expect(find.text(_l.restLabel), findsOneWidget);
    expect(_text(tester, const Key('rest-clock')), '1:30');
    expect(_text(tester, const Key('rest-total')), '1:30');

    live.controller.addRestTime(30);
    await tester.pump();
    expect(_text(tester, const Key('rest-clock')), '2:00');
    expect(_text(tester, const Key('rest-total')), '2:00');

    // A rest set from elsewhere, as a notification action reconciles it.
    live.controller.setRestRaw(
      live.now.subtract(const Duration(seconds: 30)),
      60,
    );
    await tester.pump();
    expect(_text(tester, const Key('rest-clock')), '0:30');
    expect(_text(tester, const Key('rest-total')), '1:00');
    // Only the start moves.
    live.controller.setRestRaw(
      live.now.subtract(const Duration(seconds: 20)),
      60,
    );
    await tester.pump();
    expect(_text(tester, const Key('rest-clock')), '0:40');

    live.controller.stopRest();
    await tester.pump();
    expect(find.text(_l.restRestedLabel), findsOneWidget);
    expect(find.byKey(const Key('rest-total')), findsNothing);
    await live.end(tester);
  });

  testWidgets('adding, removing and moving exercises and sets shows', (
    tester,
  ) async {
    final live = _Live();
    await live.mount(tester);
    final c = live.controller;
    Finder line(SetState set) => find.byKey(ValueKey(set.id));
    double top(String exercise) =>
        tester.getTopLeft(find.byKey(ValueKey('block-title-$exercise'))).dy;

    final added = c.appendCatalogSet(live.typed, live.typed.catalogSelection!);
    c.addSet(live.classic);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(line(added), findsOneWidget);
    expect(line(live.classic.workingSets.last), findsOneWidget);
    expect(live.classic.workingSets, hasLength(4));

    final removed = live.classic.workingSets[1];
    final index = c.removeSet(live.classic, removed);
    await tester.pump();
    expect(line(removed), findsNothing);
    c.restoreSet(live.classic, removed, index);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(line(removed), findsOneWidget);

    expect(top('press'), lessThan(top('bench')));
    c.moveBlock(live.classic, -1);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(top('bench'), lessThan(top('press')));

    final adding = c.addBlock(
      _exercise('row'),
      sessionRepo: _Lookups(),
      catalogSelection: _selection('row'),
    );
    await tester.pump();
    await adding;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byKey(const ValueKey('block-title-row')), findsOneWidget);

    c.removeBlock(live.classic);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byKey(const ValueKey('block-title-bench')), findsNothing);
    expect(find.byKey(const ValueKey('block-title-press')), findsOneWidget);
    await live.end(tester);
  });

  testWidgets('a unit change converts the logged lines, the Next line and '
      'the ruler', (tester) async {
    final live = _Live();
    await live.mount(tester);
    final sets = live.classic.workingSets;
    live.log(sets[0]);
    live.controller.focusSet(sets[1]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    final ruler = find.byKey(const Key('live-weight'));
    final header = find.byType(SessionHeader);
    expect(_line(tester, sets[0]), 'Set 1, 60 kg × 8, done\nTOP SET');
    expect(_shown(tester, header), contains('Next · Set 2 · 60kg × 8'));
    expect(tester.widget<RulerPicker>(ruler).value, 60);
    expect(find.text(_l.sessionLogSet(2)), findsOneWidget);

    live.units.setUnit(Unit.lb).ignore();
    await tester.pump();
    expect(_line(tester, sets[0]), 'Set 1, 132 lb × 8, done\nTOP SET');
    expect(_shown(tester, header), contains('Next · Set 2 · 132lb × 8'));
    expect(
      tester.widget<RulerPicker>(ruler).value,
      closeTo(UnitService.fromKg(60, Unit.lb), 0.01),
    );
    expect(find.text(_l.sessionLogSet(2)), findsOneWidget);
    await live.end(tester);
  });

  testWidgets('a RIR chosen on a logged line shows on that line', (
    tester,
  ) async {
    final live = _Live();
    live.settings.setRirControls(RirControls.show).ignore();
    await live.mount(tester);
    final sets = live.classic.workingSets;
    live.log(sets[0], showRir: true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    // The open RIR strip's caption joins the line's label.
    expect(_line(tester, sets[0]), 'Set 1, 60 kg × 8, done\nTOP SET\nRIR');
    final tag = find.descendant(
      of: find.byKey(ValueKey(sets[0].id)),
      matching: find.byKey(const Key('set-line-rir')),
    );
    expect(tag, findsNothing);

    for (final rir in [2, 3]) {
      tester
          .widget<RirPicker>(
            find.descendant(
              of: find.byKey(ValueKey(sets[0].id)),
              matching: find.byType(RirPicker),
            ),
          )
          .onChanged(rir);
      await tester.pump();
      expect(
        _line(tester, sets[0]),
        'Set 1, 60 kg × 8, RIR $rir, done\nTOP SET\nRIR',
      );
      expect(tester.widget<Tag>(tag).label, _l.sessionRir(rir));
    }
    await live.end(tester);
  });

  testWidgets('un-logging a line or the focused set shows on the line, the '
      'card and the log bar', (tester) async {
    final live = _Live();
    await live.mount(tester);
    final c = live.controller;
    final sets = live.classic.workingSets;
    live.log(sets[0]);
    live.log(sets[1]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(_line(tester, sets[1]), 'Set 2, 60 kg × 8, done');

    // A line that is not the top set and not live: only its state changes.
    c.toggleDone(live.classic, sets[1]);
    await tester.pump();
    expect(_line(tester, sets[1]), 'Set 2, not done');
    c.toggleDone(live.classic, sets[1]);
    await tester.pump();
    expect(_line(tester, sets[1]), 'Set 2, 60 kg × 8, done');

    // The focused logged set is marked not done: same set, same bar slot.
    c.focusSet(sets[0]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    final logged = _l.sessionLiveLogged(_l.sessionLiveSet(1));
    expect(find.text(_l.sessionUpdateSet(1)), findsOneWidget);
    expect(find.text(logged), findsOneWidget);
    c.markNotDone(sets[0]);
    await tester.pump();
    expect(find.text(_l.sessionLogSet(1)), findsOneWidget);
    expect(find.text(_l.sessionUpdateSet(1)), findsNothing);
    expect(find.text(logged), findsNothing);
    expect(find.text(_l.sessionLiveSet(1)), findsOneWidget);
    await live.end(tester);
  });

  testWidgets('a theme change recolours the set lines and the last-session '
      'line', (tester) async {
    final live = _Live(lastSession: isoDate(DateTime.now()));
    await live.mount(tester);
    final warmUp = find.byKey(ValueKey(live.typed.warmupSets.single.id));
    final reference = find.byKey(const Key('catalog-last-reference'));
    Set<Color?> colours(Finder of) => {
      for (final element
          in find
              .descendant(of: of, matching: find.byType(RichText))
              .evaluate())
        (element.widget as RichText).text.style?.color,
    };
    final dark = WorkoutTokens.dark(accents[0]);
    final light = WorkoutTokens.light(accents[0]);
    expect(colours(reference), {dark.dim});
    final darkLine = colours(warmUp);

    live.brightness = Brightness.light;
    await live.restyle(tester);
    expect(colours(reference), {light.dim});
    final lightLine = colours(warmUp);
    expect(lightLine, isNot(darkLine));
    await live.end(tester);
  });

  testWidgets('a language change relabels the set lines, the block menu and '
      'the last-session line', (tester) async {
    final day = isoDate(DateTime.now().subtract(const Duration(days: 1)));
    final live = _Live(lastSession: day);
    await live.mount(tester);
    final warmUp = live.typed.warmupSets.single;
    final reference = find.byKey(const Key('catalog-last-reference'));
    String referenceFor(AppLocalizations l) => [
      l.catalogLastRef(
        catalogSetCompact(
          _evidence(live.typed.catalogSelection!, load: '18', reps: '11'),
          l,
        ),
      ),
      l.sessionYesterday,
    ].join(' · ');
    String lineFor(AppLocalizations l) =>
        setLineSemanticsLabel(l, live.units, warmUp, -1);
    expect(_shown(tester, reference), referenceFor(_l));
    expect(find.bySemanticsLabel(lineFor(_l)), findsOneWidget);
    expect(find.bySemanticsLabel(_l.sessionExerciseOptions), findsNWidgets(2));

    final de = lookupAppLocalizations(const Locale('de'));
    live.locale = const Locale('de');
    await live.restyle(tester);
    expect(_shown(tester, reference), referenceFor(de));
    expect(find.bySemanticsLabel(lineFor(de)), findsOneWidget);
    expect(find.bySemanticsLabel(lineFor(_l)), findsNothing);
    expect(find.bySemanticsLabel(de.sessionExerciseOptions), findsNWidgets(2));
    await live.end(tester);
  });

  testWidgets('the last-session day labels follow midnight; an ordinary '
      'second leaves the block alone', (tester) async {
    final live = _Live(
      now: DateTime(2030, 3, 10, 23, 59, 58),
      lastSession: '2030-03-09',
    );
    await live.mount(tester);
    final reference = find.byKey(const Key('catalog-last-reference'));
    ExerciseBlock block() =>
        tester.widget<ExerciseBlock>(find.byType(ExerciseBlock).first);
    expect(_shown(tester, reference), endsWith(' · ${_l.sessionYesterday}'));
    final before = block();

    await live.second(tester);
    expect(block(), same(before));
    expect(_shown(tester, reference), endsWith(' · ${_l.sessionYesterday}'));

    await live.second(tester); // 00:00 on 11 March
    expect(block(), isNot(same(before)));
    expect(_shown(tester, reference), endsWith(' · ${_l.sessionDaysAgo(2)}'));

    // The classic card's reference, across the next midnight.
    live.controller.focusSet(live.classic.workingSets.first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    String classicReference() =>
        _l.sessionLastRef('60kg', 8, _l.sessionDaysAgo(live.now.day - 9));
    expect(find.text(classicReference()), findsOneWidget);
    live.now = DateTime(2030, 3, 11, 23, 59, 59);
    await live.second(tester); // 00:00 on 12 March
    expect(live.now.day, 12);
    expect(find.text(classicReference()), findsOneWidget);
    expect(
      find.text(_l.sessionLastRef('60kg', 8, _l.sessionDaysAgo(3))),
      findsOneWidget,
    );
    await live.end(tester);
  });

  testWidgets('a midnight passed in the background shows on the first frame '
      'back', (tester) async {
    final live = _Live(
      now: DateTime(2030, 3, 10, 23, 59, 58),
      lastSession: '2030-03-09',
    );
    await live.mount(tester);
    final reference = find.byKey(const Key('catalog-last-reference'));
    expect(_shown(tester, reference), endsWith(' · ${_l.sessionYesterday}'));
    final manager = tester
        .element(find.byType(ActiveSessionScreen))
        .read<SessionManager>();
    void lifecycle(AppLifecycleState state) {
      tester.binding.handleAppLifecycleStateChanged(state);
      manager.didChangeAppLifecycleState(state);
    }

    lifecycle(AppLifecycleState.paused);
    addTearDown(() => lifecycle(AppLifecycleState.resumed));
    expect(manager.appForeground, isFalse);
    await live.second(tester);
    await live.second(tester); // 00:00 on 11 March, in the background
    await live.second(tester);
    lifecycle(AppLifecycleState.resumed);
    await tester.pump(); // the first frame back, before the next tick
    expect(_shown(tester, reference), endsWith(' · ${_l.sessionDaysAgo(2)}'));
    await live.end(tester);
  });
}
