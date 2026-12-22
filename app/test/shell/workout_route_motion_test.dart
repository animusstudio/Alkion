import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/session/active_session_screen.dart';
import 'package:alkion/session/session_manager.dart';
import 'package:alkion/session/session_summary_screen.dart';
import 'package:alkion/shell/app_shell.dart';
import 'package:alkion/shell/session_indicator.dart';
import 'package:alkion/shell/session_launcher.dart';
import 'package:alkion/shell/w_tab_bar.dart';
import 'package:alkion/ui/character_body.dart';
import 'package:alkion/widgets/split_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/screen_harness.dart';

// The live workout's route over the real shell, frame by frame at 120 Hz:
// starting, resuming from the indicator, from a notification tap and from
// History, minimising and finishing. While the route does not fully cover
// the shell, nothing in the shell or the tab under it moves, resizes, fades
// or changes text; the room kept for the indicator and the indicator
// itself come and go only under cover. The route leaves on the exit curve,
// the indicator does not replay an entrance on a tab change, and a slow
// start keeps Today's Start control busy until the screen opens. Under
// reduced motion every state is reached in one frame.

const _frame = Duration(microseconds: 8333);

final _l = lookupAppLocalizations(const Locale('en'));

/// One frame: whether a route covers the shell, what the shell shows, the
/// workout route's opacity when it is on screen, whether Today's Start
/// control shows it is busy, whether the route is closing and whether the
/// hero's figure is there.
typedef _Frame = ({
  bool covered,
  String shown,
  double? route,
  bool busy,
  bool closing,
  bool figure,
});

/// The room Today's hero keeps for its figure, with or without it.
final _figureRoom = find.byKey(const Key('hero-figure'));

/// The routes above the shell that can cover it.
Iterable<ModalRoute<Object?>> _routes(WidgetTester tester) => [
  for (final type in [ActiveSessionScreen, SessionSummaryScreen])
    for (final e in find.byType(type, skipOffstage: false).evaluate())
      ModalRoute.of(e)!,
];

double? _workoutOpacity(WidgetTester tester) {
  final screen = find.byType(ActiveSessionScreen, skipOffstage: false);
  if (screen.evaluate().isEmpty) return null;
  final fades = find.ancestor(
    of: screen,
    matching: find.byType(FadeTransition),
  );
  if (fades.evaluate().isEmpty) return 1;
  return tester.widget<FadeTransition>(fades.first).opacity.value;
}

/// Whether a route fully covers the shell: opaque and at rest at the top.
bool _covered(WidgetTester tester) =>
    _routes(tester).any((r) => r.opaque && r.animation!.value == 1);

/// The product of the opacities between [element] and the shell.
double _opacity(Element element) {
  var opacity = 1.0;
  element.visitAncestorElements((a) {
    final w = a.widget;
    if (w is AppShell) return false;
    if (w is FadeTransition) opacity *= w.opacity.value;
    if (w is Opacity) opacity *= w.opacity;
    return true;
  });
  return opacity;
}

String _rect(Rect r) =>
    '${r.left.toStringAsFixed(1)},${r.top.toStringAsFixed(1)} '
    '${r.width.toStringAsFixed(1)}x${r.height.toStringAsFixed(1)}';

/// What the shell shows, as one comparable text: the tab content's box and
/// opacity, the tab bar, the indicator (box and opacity, its own fades
/// included) and every line of text on the current tab with its box,
/// opacity and words. Digits read as `#` (clocks tick on their own), and
/// Today's Start control, which shows its busy state, is left out. So is the
/// body artwork's own status text: the running workout's hero lets go of the
/// native view until the route has closed, inside a box that keeps its size.
String _shown(WidgetTester tester) {
  final shell = find.byType(AppShell);
  final lines = <String>[];
  final stack = find
      .descendant(of: shell, matching: find.byType(IndexedStack))
      .evaluate();
  if (stack.isNotEmpty) {
    final box = stack.first.renderObject! as RenderBox;
    lines.add(
      'tabs ${_rect(box.localToGlobal(Offset.zero) & box.size)} '
      '${_opacity(stack.first).toStringAsFixed(3)}',
    );
  }
  for (final e
      in find
          .descendant(of: shell, matching: find.byType(WTabBar))
          .evaluate()) {
    lines.add('bar ${_rect(tester.getRect(find.byWidget(e.widget)))}');
  }
  final pill = find.descendant(
    of: shell,
    matching: find.byType(SessionIndicator),
  );
  for (final e in pill.evaluate()) {
    var opacity = _opacity(e);
    for (final f
        in find
            .descendant(of: pill, matching: find.byType(FadeTransition))
            .evaluate()) {
      opacity *= (f.widget as FadeTransition).opacity.value;
    }
    final box = e.renderObject! as RenderBox;
    lines.add(
      'pill ${_rect(box.localToGlobal(Offset.zero) & box.size)} '
      '${opacity.toStringAsFixed(3)}',
    );
  }
  final start = find.byKey(const Key('today-start'));
  final excluded = {
    ...find.descendant(of: start, matching: find.byType(RichText)).evaluate(),
    ...find.descendant(of: pill, matching: find.byType(RichText)).evaluate(),
    ...find
        .descendant(
          of: find.byType(CharacterBody),
          matching: find.byType(RichText),
        )
        .evaluate(),
  };
  for (final e
      in find.descendant(of: shell, matching: _figureRoom).evaluate()) {
    final box = e.renderObject! as RenderBox;
    if (!box.hasSize) continue;
    lines.add('body ${_rect(box.localToGlobal(Offset.zero) & box.size)}');
  }
  for (final e
      in find
          .descendant(of: shell, matching: find.byType(RichText))
          .evaluate()) {
    if (excluded.contains(e)) continue;
    final paragraph = e.renderObject! as RenderBox;
    if (!paragraph.hasSize) continue;
    final text = (e.widget as RichText).text.toPlainText().replaceAll(
      RegExp(r'\d'),
      '#',
    );
    lines.add(
      '${_rect(paragraph.localToGlobal(Offset.zero) & paragraph.size)} '
      '${_opacity(e).toStringAsFixed(3)} $text',
    );
  }
  return lines.join('\n');
}

_Frame _sample(WidgetTester tester, SessionManager manager) => (
  covered: _covered(tester),
  shown: _shown(tester),
  route: _workoutOpacity(tester),
  busy: find.byKey(const Key('today-start-busy')).evaluate().isNotEmpty,
  closing: manager.routeState.value == WorkoutRouteState.closing,
  figure: find
      .descendant(of: _figureRoom, matching: find.byType(CharacterBody))
      .evaluate()
      .isNotEmpty,
);

/// Pumps [frames] 120 Hz frames, sampling after each.
Future<List<_Frame>> _trace(
  WidgetTester tester,
  SessionManager manager, {
  int frames = 50,
}) async {
  final samples = <_Frame>[];
  for (var i = 0; i < frames; i++) {
    await tester.pump(_frame);
    samples.add(_sample(tester, manager));
  }
  return samples;
}

/// Pumps 120 Hz frames, letting the store answer between them, until
/// [done]; samples each frame. Store work runs only while the test lets
/// real time pass, so the frames keep their 120 Hz spacing.
Future<List<_Frame>> _traceUntil(
  WidgetTester tester,
  SessionManager manager,
  bool Function() done, {
  int limit = 600,
}) async {
  final samples = <_Frame>[];
  for (var i = 0; i < limit && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    if (done()) break;
    await tester.pump(_frame);
    samples.add(_sample(tester, manager));
  }
  expect(done(), isTrue, reason: 'the store answered');
  return samples;
}

/// The shell's own parts of [shown]: the tab content's box, the tab bar
/// and the indicator.
String _chrome(String shown) => shown
    .split('\n')
    .where(
      (l) =>
          l.startsWith('tabs') || l.startsWith('bar') || l.startsWith('pill'),
    )
    .join('\n');

/// Every frame in which no route covers the shell shows [rest]; with
/// [chromeOnly], only the shell's own parts are compared.
void _expectStill(
  List<_Frame> frames,
  String rest,
  String what, {
  bool chromeOnly = false,
}) {
  var uncovered = 0;
  for (final (i, f) in frames.indexed) {
    if (f.covered) continue;
    uncovered++;
    expect(
      chromeOnly ? _chrome(f.shown) : f.shown,
      chromeOnly ? _chrome(rest) : rest,
      reason: '$what: frame $i (workout route at ${f.route}) differs',
    );
  }
  debugPrint('$what: $uncovered uncovered frames of ${frames.length} still');
}

NavigatorState _navigator(WidgetTester tester) =>
    tester.state<NavigatorState>(find.byType(Navigator).first);

Future<void> _tab(WidgetTester tester, int index) => tester.tap(
  find.descendant(
    of: find.byType(WTabBar),
    matching: find.byKey(ValueKey('destination-$index')),
  ),
);

void main() {
  final harness = ScreenHarness();
  tearDown(harness.close);

  for (final reduced in [false, true]) {
    final motion = reduced ? 'reduced motion' : 'motion';
    testWidgets('the shell holds still around the workout route ($motion)', (
      tester,
    ) async {
      if (reduced) {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            FakeAccessibilityFeatures.allOn;
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
      }
      await harness.open(tester);
      setPhone(tester, width: 412);
      final manager = harness.manager;
      final states = <WorkoutRouteState>[];
      void heard() => states.add(manager.routeState.value);
      manager.routeState.addListener(heard);
      addTearDown(() => manager.routeState.removeListener(heard));
      addTearDown(() => manager.active?.dispose());
      await tester.pumpWidget(harness.wrap(const AppShell()));
      await settleReal(tester, ticks: 10);

      List<WorkoutRouteState> took() {
        final taken = [...states];
        states.clear();
        return taken;
      }

      void expectStates(List<WorkoutRouteState> normal, String what) {
        final expected = reduced
            ? normal
                  .where(
                    (s) =>
                        s != WorkoutRouteState.opening &&
                        s != WorkoutRouteState.closing,
                  )
                  .toList()
            : normal;
        expect(took(), expected, reason: what);
      }

      // Reduced motion: no animation is left running once a change is
      // shown.
      void expectAtRest(String what) {
        if (reduced) expect(tester.hasRunningAnimations, isFalse, reason: what);
      }

      // ── Start from Today, slow: the store does not answer for a while.
      final start = find.byKey(const Key('today-start'));
      await tester.ensureVisible(start);
      await settleReal(tester, ticks: 2);
      final rest = _shown(tester);
      await tester.tap(start);
      final stalled = await _trace(tester, manager, frames: 60);
      expect(_navigator(tester).canPop(), isFalse);
      expect(find.byKey(const Key('today-start-busy')), findsOneWidget);
      expect(
        tester
            .widget<IgnorePointer>(
              find
                  .ancestor(of: start, matching: find.byType(IgnorePointer))
                  .first,
            )
            .ignoring,
        isTrue,
      );
      // A second tap is ignored.
      await tester.tap(start, warnIfMissed: false);
      final launching = await _traceUntil(
        tester,
        manager,
        () => _navigator(tester).canPop(),
      );
      final opening = await _trace(tester, manager, frames: 50);
      _expectStill([...stalled, ...launching, ...opening], rest, 'start');
      // Busy in every frame until the screen covers Today.
      for (final (i, f) in [...stalled, ...launching, ...opening].indexed) {
        if (f.covered) break;
        expect(f.busy, isTrue, reason: 'frame $i');
      }
      expect(
        find.byType(ActiveSessionScreen, skipOffstage: false),
        findsOneWidget,
      );
      expect(manager.routeState.value, WorkoutRouteState.open);
      expectStates([
        WorkoutRouteState.opening,
        WorkoutRouteState.open,
      ], 'start');
      expect(find.byKey(const Key('today-start-busy')), findsNothing);
      await settleReal(tester, ticks: 10);
      expectAtRest('start');

      // ── Minimise: the route leaves on the exit curve over a shell that
      // is already at rest.
      await tester.tap(find.byKey(const Key('session-minimize')));
      final minimise = await _trace(tester, manager, frames: 40);
      final minimised = _shown(tester);
      _expectStill(minimise, minimised, 'minimise from Today');
      expect(minimised, contains(_l.todayResumeWorkout));
      // The figure comes once the route has closed, in the room kept for it.
      expect(minimised, contains('body '));
      expect(minimise.any((f) => f.closing), !reduced);
      for (final (i, f) in minimise.indexed) {
        expect(f.figure, !f.closing, reason: 'minimise: frame $i');
      }
      if (!reduced) {
        debugPrint(
          'exit frames: ${minimise[0].route}, ${minimise[1].route}, '
          '${minimise[2].route}',
        );
        expect(minimise[0].route, 1, reason: 'the first exit frame');
        expect(minimise[1].route, lessThan(.9), reason: 'the second');
      }
      expectStates([
        WorkoutRouteState.closing,
        WorkoutRouteState.closed,
      ], 'minimise');
      expectAtRest('minimise');

      // ── The indicator across tab changes: no entrance, no fade.
      await _tab(tester, 2);
      await settleReal(tester, ticks: 5);
      String pill() =>
          _shown(tester).split('\n').firstWhere((l) => l.startsWith('pill'));
      final pillAtRest = pill();
      expect(pillAtRest, endsWith(' 1.000'));
      for (final index in [1, 3, 4, 2]) {
        await _tab(tester, index);
        for (var i = 0; i < 40; i++) {
          await tester.pump(_frame);
          expect(pill(), pillAtRest, reason: 'tab $index, frame $i');
        }
      }
      await settleReal(tester, ticks: 2);

      // ── Resume from the indicator on History.
      final history = _shown(tester);
      expect(history, contains('pill'));
      await tester.tap(find.byType(SessionIndicator));
      final fromPill = await _trace(tester, manager, frames: 50);
      _expectStill(fromPill, history, 'resume from the indicator');
      expectStates([
        WorkoutRouteState.opening,
        WorkoutRouteState.open,
      ], 'resume from the indicator');
      await settleReal(tester, ticks: 5);
      expectAtRest('resume from the indicator');

      // ── Minimise over History: the indicator and its room are there
      // from the first frame the route uncovers.
      await tester.tap(find.byKey(const Key('session-minimize')));
      final minimiseHistory = await _trace(tester, manager, frames: 40);
      expect(_shown(tester), history);
      _expectStill(minimiseHistory, history, 'minimise over History');
      took();

      // ── A notification tap opens the workout from a frame callback.
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => openActiveSession(_navigator(tester).context, manager),
      );
      WidgetsBinding.instance.scheduleFrame();
      final fromNotification = await _trace(tester, manager, frames: 50);
      _expectStill(fromNotification, history, 'notification tap');
      expectStates([
        WorkoutRouteState.opening,
        WorkoutRouteState.open,
      ], 'notification tap');
      await settleReal(tester, ticks: 5);

      // ── Finish: the summary takes over under cover; leaving it uncovers
      // History without the indicator.
      final controller = manager.active!;
      // One working set. A catalog warm-up with no earlier warm-up has no
      // values to log, so the first working set, which the earlier workout
      // prefilled, is the live set.
      controller.focusSet(controller.draft.blocks.first.workingSets.first);
      await settleReal(tester, ticks: 5);
      for (var i = 0; i < 6 && controller.doneWork == 0; i++) {
        await tester.tap(find.byKey(const Key('log-set-bar')));
        await settleReal(tester, ticks: 5);
      }
      expect(controller.doneWork, greaterThan(0));
      await tester.tap(find.byKey(const Key('session-menu')));
      await settleReal(tester, ticks: 5);
      await tester.tap(find.text(_l.sessionFinishWorkout));
      await settleReal(tester, ticks: 3);
      if (find.text(_l.sessionFinishAnyway).evaluate().isNotEmpty) {
        await tester.tap(find.text(_l.sessionFinishAnyway));
      }
      final finishing = await _traceUntil(
        tester,
        manager,
        () =>
            find.byType(SessionSummaryScreen).evaluate().isNotEmpty &&
            find
                .byType(ActiveSessionScreen, skipOffstage: false)
                .evaluate()
                .isEmpty,
      );
      expect(
        finishing.where((f) => !f.covered),
        isEmpty,
        reason: 'the shell stays covered while Finish hands over',
      );
      await settleReal(tester, ticks: 10);
      expect(manager.routeState.value, WorkoutRouteState.closed);
      expect(took().last, WorkoutRouteState.closed);
      await tester.tap(find.text(_l.commonDone).last);
      final leaving = await _trace(tester, manager, frames: 40);
      final finished = _shown(tester);
      expect(finished, isNot(contains('pill')));
      _expectStill(leaving, finished, 'leaving the summary');
      expectAtRest('finish');

      // ── Resume the finished workout from its History row.
      final sessionId = manager.lastFinished!.sessionId;
      await tester.tap(find.byKey(ValueKey('history-expand-$sessionId')));
      await settleReal(tester, ticks: 10);
      final resume = find.byKey(const ValueKey('history-resume'));
      await tester.ensureVisible(resume);
      await settleReal(tester, ticks: 5);
      final row = _shown(tester);
      await tester.tap(resume);
      final resuming = await _traceUntil(
        tester,
        manager,
        () => _navigator(tester).canPop(),
      );
      final fromHistory = await _trace(tester, manager, frames: 50);
      // The row takes the workout it now resumes (its actions change) only
      // under the route: History, the row included, holds still.
      _expectStill([...resuming, ...fromHistory], row, 'resume from History');
      expectStates([
        WorkoutRouteState.opening,
        WorkoutRouteState.open,
      ], 'resume from History');
      await settleReal(tester, ticks: 5);
      expectAtRest('resume from History');

      expect(tester.takeException(), isNull);
      await tester.runAsync(() => manager.active!.discard());
      await settleReal(tester, ticks: 10);
      await tester.runAsync(() => manager.forgetFinished(sessionId));
      await harness.unmount(tester);
    });
  }

  testWidgets('a running hero first built while the route closes waits with '
      'its figure too', (tester) async {
    await harness.open(tester);
    setPhone(tester, width: 412);
    final manager = harness.manager;
    addTearDown(() => manager.active?.dispose());
    await tester.pumpWidget(harness.wrap(const AppShell()));
    await settleReal(tester, ticks: 10);
    final start = find.byKey(const Key('today-start'));
    await tester.ensureVisible(start);
    await settleReal(tester, ticks: 2);
    await tester.tap(start);
    await _traceUntil(tester, manager, () => _navigator(tester).canPop());
    // Left before the route covers Today, which still shows the day.
    await _trace(tester, manager, frames: 5);
    expect(manager.routeState.value, WorkoutRouteState.opening);
    expect(find.byType(SplitCard), findsOneWidget);
    _navigator(tester).pop();
    final closing = await _trace(tester, manager, frames: 40);
    expect(find.text(_l.todayResumeWorkout), findsWidgets);
    expect(closing.first.closing, isTrue);
    for (final (i, f) in closing.indexed) {
      expect(f.figure, !f.closing, reason: 'frame $i');
    }
    await tester.runAsync(() => manager.active!.discard());
    await settleReal(tester, ticks: 10);
    await harness.unmount(tester);
  });

  testWidgets('a start that opens no screen ends the busy state', (
    tester,
  ) async {
    await harness.open(tester);
    setPhone(tester, width: 412);
    await tester.pumpWidget(harness.wrap(const AppShell()));
    await settleReal(tester, ticks: 10);
    final card = tester.widget<SplitCard>(find.byType(SplitCard));
    // The day is gone by the time the start reads it.
    final day = card.days.first.day;
    await tester.runAsync(
      () => harness.database.execute(
        'UPDATE day_templates SET deleted = 1 WHERE id = ?',
        [day.id],
      ),
    );
    card.onStart(day);
    await tester.pump();
    expect(card.starting!.value, isTrue);
    await settleReal(tester, ticks: 10);
    expect(find.text(_l.trainingStartUnavailable), findsOneWidget);
    await tester.tap(find.text(_l.commonOk));
    await settleReal(tester, ticks: 5);
    expect(card.starting!.value, isFalse);
    expect(harness.manager.hasActive, isFalse);
    await harness.unmount(tester);
  });
}
