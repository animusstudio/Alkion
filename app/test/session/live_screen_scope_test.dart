import 'package:alkion/data/models.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/session/active_session_screen.dart';
import 'package:alkion/session/live_set_card.dart';
import 'package:alkion/session/session_header.dart';
import 'package:alkion/session/session_manager.dart';
import 'package:alkion/session/set_values_editor.dart';
import 'package:alkion/settings/settings_service.dart';
import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:alkion/widgets/ruler_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../support/app_fonts.dart';
import '../support/screen_harness.dart' show setPhone;

// What the live screen shows follows the workout although no change rebuilds
// the whole screen any more: each part listens to what it shows. Time comes
// from an injected clock.

final _l = lookupAppLocalizations(const Locale('en'));

/// Answers only the two lookups `addBlock` makes.
class _Lookups implements SessionRepository {
  @override
  Future<LastTopReference> lastTopSetEvidence(
    String exerciseId, {
    String? beforeDate,
    String? excludeSessionId,
  }) async => const LastTopReference(null);

  @override
  Future<double?> bestTopSet(
    String exerciseId, {
    String? excludeSessionId,
  }) async => null;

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

Widget _app(ActiveSessionController controller) => MultiProvider(
  providers: [
    ChangeNotifierProvider<ActiveSessionController>.value(value: controller),
    ChangeNotifierProvider<SessionManager>(create: (_) => SessionManager()),
    ChangeNotifierProvider<SettingsService>(create: (_) => SettingsService()),
    ChangeNotifierProvider<UnitService>(create: (_) => UnitService()),
  ],
  child: MaterialApp(
    theme: buildTheme(Brightness.dark, accents[0]),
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

/// The screen over a workout of a catalog exercise and a classic one,
/// started [elapsed] before the injected [now].
final class _Live {
  _Live({Duration elapsed = const Duration(minutes: 1, seconds: 5)})
    : typed = _typedBlock('press'),
      classic = _classicBlock('bench') {
    controller.seedForTest(
      SessionDraft(
        templateId: 't',
        name: 'Day',
        focus: '',
        startedAt: now.subtract(elapsed),
        blocks: [typed, classic],
      ),
    );
  }

  DateTime now = DateTime.now();
  final controller = ActiveSessionController();
  final BlockState typed, classic;

  Future<void> mount(WidgetTester tester) async {
    setPhone(tester, width: 420, height: 2400);
    ActiveSessionScreen.clock = () => now;
    addTearDown(() => ActiveSessionScreen.clock = DateTime.now);
    await tester.pumpWidget(_app(controller));
    await tester.pump(const Duration(milliseconds: 600));
  }

  /// One second passes: the clock moves and the screen's ticker fires.
  Future<void> second(WidgetTester tester) async {
    now = now.add(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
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

  testWidgets('a typed value on a classic live set moves its ruler', (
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

    final adding = c.addBlock(_exercise('row'), sessionRepo: _Lookups());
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
}
