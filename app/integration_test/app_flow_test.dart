// The real app, from its own main(), over real storage: the first screen,
// Start on this phone, a workout with one set, History before and after the
// runtime is closed and opened again, and the five tabs.
//
// `make -C app test-ios-simulator SIMULATOR=<id>` runs it on a booted iOS
// simulator. Its data is synthetic, and it refuses a storage folder that
// already holds something.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/main.dart' as app;
import 'package:alkion/session/session_summary_screen.dart';
import 'package:alkion/ui/history_screen.dart';
import 'package:alkion/ui/launch_failure_app.dart';
import 'package:alkion/ui/plan_screen.dart';
import 'package:alkion/ui/profile_screen.dart';
import 'package:alkion/ui/progress_screen.dart';
import 'package:alkion/ui/today_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../test/support/pump_until.dart';

/// Where the pictures go: an absolute folder of the machine that runs the
/// simulator, whose apps can write there. Empty takes none.
const _pictures = String.fromEnvironment('ALKION_PICTURES');

/// A debug build on a small shared machine is slow; only a step that does not
/// happen at all takes this long.
const _patience = Duration(seconds: 90);

/// Bench press in the bundled catalog: load and repetitions, both opened with
/// a value, so its set can be logged as it is.
const _benchPress = 'a0489f36-f3bb-56c0-b0e3-c992c45fa5ae';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized().framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets(
    'a workout is kept and every tab opens',
    (tester) async {
      final flow = _Flow(tester);
      try {
        await flow.run();
      } catch (_) {
        await flow.describeScreen();
        rethrow;
      }
    },
    timeout: const Timeout(Duration(minutes: 15)),
  );
}

final class _Flow {
  _Flow(this.tester);
  final WidgetTester tester;

  Future<void> run() async {
    await _requireEmptyStorage();
    if (Platform.isLinux) {
      // A phone's screen, as on the simulator, not the desktop window.
      await tester.binding.setSurfaceSize(const Size(402, 874));
    }

    _step('first screen');
    await app.main();
    final start = find.byKey(const Key('first-start-local'));
    await _waitFor(start.hitTestable(), 'the first screen to take a tap');
    await _picture('1-first-screen');

    _step('start on this phone');
    await tester.tap(start);
    await _waitFor(find.byType(TodayScreen), 'Today after Start');

    _step('a workout with one set');
    await _tap(find.byKey(const Key('today-start')));
    final l = AppLocalizations.of(tester.element(find.byType(TodayScreen)));
    await _tap(find.text(l.sessionAddExercise));
    final search = find.byKey(const Key('catalog-search'));
    await _waitFor(search.hitTestable(), 'the exercise picker');
    final name = _runtime.catalog!
        .index(l.localeName)
        .variantLabel(_benchPress);
    await tester.enterText(search, name);
    await _tap(find.byKey(const ValueKey('variant:$_benchPress@default')));
    await _tap(find.byKey(const Key('log-set-bar')));
    await _waitUntil(
      () => _runtime.sessions.active?.canFinish ?? false,
      'the logged set to make the workout finishable',
    );
    await _tap(find.text(l.sessionFinishWorkout));
    await _waitFor(find.byType(SessionSummaryScreen), 'the workout summary');
    final workout = _runtime.sessions.lastFinished!.sessionId;
    final done = find.text(l.commonDone);
    await _waitFor(find.byType(Scrollable), 'the loaded summary');
    await tester.scrollUntilVisible(
      done,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await _tap(done);
    await pumpUntilGone(
      tester,
      find.byType(SessionSummaryScreen),
      timeout: _patience,
    );
    await _expectInHistory(workout, name);

    _step('close and open again');
    final closed = _runtime;
    runApp(const SizedBox.shrink());
    await pumpUntilGone(tester, find.byType(app.AlkionApp));
    await closed.close().timeout(_patience);
    await app.main();
    await _waitFor(find.byType(TodayScreen), 'Today after opening again');
    expect(_runtime, isNot(same(closed)));
    await _expectInHistory(workout, name);

    _step('the five tabs');
    await _openTab(0, find.byType(TodayScreen), '2-today');
    // No native body view here: the figure's own fallback stands in for it.
    expect(find.text(l.bodyArtworkUnavailable), findsWidgets);
    await _openTab(3, find.byType(PlanScreen), '3-plan');
    await _openTab(2, find.byType(HistoryScreen), '4-history');
    await _openTab(1, find.byType(ProgressScreen), '5-progress');
    await _openTab(4, find.byType(ProfileScreen), '6-profile');
  }

  /// Only a disposable install may be driven, never a folder with data.
  Future<void> _requireEmptyStorage() async {
    if (!Platform.isIOS && !Platform.isLinux) {
      fail('This test runs on the iOS simulator, or on Linux.');
    }
    if (Platform.isLinux &&
        !Platform.environment.containsKey('XDG_DATA_HOME')) {
      fail('Set XDG_DATA_HOME to a fresh disposable folder.');
    }
    final root = await app.checkedAlkionSupportRoot();
    if (root.existsSync() && root.listSync().isNotEmpty) {
      fail('The app already has data here; use a fresh install.');
    }
  }

  app.AlkionRuntime get _runtime =>
      tester.widget<app.AlkionApp>(find.byType(app.AlkionApp)).runtime;

  void _step(String name) => debugPrint('app flow: $name');

  /// Waits for [condition]; a launch failure screen or an exception the app
  /// threw ends the wait at once with its cause.
  Future<void> _waitUntil(bool Function() condition, String reason) async {
    await pumpUntil(
      tester,
      () {
        _expectHealthy(reason);
        return condition();
      },
      reason: reason,
      timeout: _patience,
    );
    _expectHealthy(reason);
  }

  Future<void> _waitFor(Finder finder, String reason) =>
      _waitUntil(() => finder.evaluate().isNotEmpty, reason);

  void _expectHealthy(String reason) {
    final failure = find.byType(LaunchFailureScreen).evaluate().firstOrNull;
    if (failure != null) {
      final error = (failure.widget as LaunchFailureScreen).error;
      fail(
        'The app shows its launch failure screen, waiting for $reason: '
        '$error',
      );
    }
    expect(tester.takeException(), isNull, reason: 'waiting for $reason');
  }

  Future<void> _tap(Finder finder) async {
    await _waitFor(finder.hitTestable(), 'to take a tap: $finder');
    await tester.tap(finder.hitTestable().first);
    await tester.pump();
  }

  Future<void> _openTab(int index, Finder screen, String picture) async {
    await _tap(find.byKey(ValueKey('destination-$index')));
    await _waitFor(screen.hitTestable(), 'to show $screen');
    // The loads and entrances of a first visit; an exception in one of them
    // fails here, not at the next tab.
    await tester.pump(const Duration(seconds: 2));
    _expectHealthy('$screen to settle');
    await _picture(picture);
  }

  /// [workout] is a History row that opens to [exercise] and its one set.
  Future<void> _expectInHistory(String workout, String exercise) async {
    await _tap(find.byKey(const ValueKey('destination-2')));
    final row = find.byKey(ValueKey(workout));
    await _waitFor(row, 'the finished workout in History');
    expect(find.byType(SessionCard), findsOneWidget);
    await _tap(find.byKey(ValueKey('history-expand-$workout')));
    await _waitFor(
      find.descendant(of: row, matching: find.textContaining(exercise)),
      "the workout's exercise in History",
    );
  }

  /// What the app painted last, as a PNG; it holds no status bar. A picture
  /// of one single colour shows nothing, so it fails.
  Future<void> _picture(String name) async {
    if (_pictures.isEmpty) return;
    final view = tester.binding.renderViews.single;
    final image = await (view.debugLayer! as OffsetLayer).toImage(
      Offset.zero & view.flutterView.physicalSize,
    );
    try {
      final pixels = (await image.toByteData())!.buffer.asUint32List();
      expect(
        pixels.any((pixel) => pixel != pixels.first),
        isTrue,
        reason: 'the picture $name is empty',
      );
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      await File(
        '$_pictures/$name.png',
      ).writeAsBytes(png!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  }

  /// A failed step's screen, for a machine nobody can look at.
  Future<void> describeScreen() async {
    final texts = [
      for (final element in find.byType(RichText).evaluate())
        (element.widget as RichText).text.toPlainText(),
    ];
    debugPrint('app flow: texts on the failed screen: $texts');
    try {
      await _picture('failure');
    } on Object catch (error) {
      debugPrint('app flow: no picture of the failed screen: $error');
    }
  }
}
