// NEVER start this program on a phone, or on any device whose app holds data
// somebody wants to keep: it carries the app's own identity and writes a
// workout. It is for a disposable install on an iOS simulator, through
// `make -C app test-ios-simulator SIMULATOR=<id> ALKION_OUTPUT=<folder>`.
//
// It is the real app, from its own main(), over real storage: the first
// screen, Start on this phone, a workout with one set and the page of its
// exercise, History before and after the runtime is closed and opened again,
// and the five tabs. On iOS it also uses the real Keychain, and the start must
// delete the sign-in that an earlier installation left there. And it uses the
// body figure there: coloured by the logged set on Today and in Progress, and
// in Explore tapped, turned, and still answering after the app was in the
// background and after the process of its page ended. Linux has no figure and
// must say so. The data is synthetic. It stops before the app starts on
// Android, on a real iPhone, and where the app's folder already holds
// something; Linux (for trying a change to it) also needs an explicit
// XDG_DATA_HOME.
//
// It is a program of its own, not a `flutter test integration_test`: the
// integration_test package would add itself to the Android builds. In the
// folder ALKION_OUTPUT it leaves its pictures, steps.txt and, last, result.txt
// with PASS or FAIL; without a result it did not finish. It does not exit.
// What only the Mac can do, a picture of the whole screen, sending the app to
// the background and ending the figure's page, it asks of ios_simulator.py with
// the file request.txt, which that script deletes once it is done.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:alkion/catalog_ui/catalog_muscle_explorer.dart';
import 'package:alkion/catalog_ui/exercise_film.dart';
import 'package:alkion/data/body_workload.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/main.dart' as app;
import 'package:alkion/session/session_summary_screen.dart';
import 'package:alkion/sync/adapters/os_secret_store.dart';
import 'package:alkion/sync/core/secret_store.dart';
import 'package:alkion/sync/core/server_address.dart';
import 'package:alkion/sync/core/server_identity.dart';
import 'package:alkion/ui/character_body.dart';
import 'package:alkion/ui/history_screen.dart';
import 'package:alkion/ui/launch_failure_app.dart';
import 'package:alkion/ui/plan_screen.dart';
import 'package:alkion/ui/profile_screen.dart';
import 'package:alkion/ui/progress_screen.dart';
import 'package:alkion/ui/today_screen.dart';
import 'package:alkion/widgets/stat_band.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';

import '../test/support/pump_until.dart';

/// Where the result and the pictures go: a folder of the machine that runs the
/// simulator, whose apps can write there. Built in, because Dart gives an app
/// on iOS an empty `Platform.environment`.
const _output = String.fromEnvironment('ALKION_OUTPUT');

/// A debug build on a small shared machine is slow; only a step that does not
/// happen at all takes this long.
const _patience = Duration(seconds: 90);

/// Bench press in the bundled catalog: load and repetitions, both opened with
/// a value, so its set can be logged as it is.
const _benchPress = 'a0489f36-f3bb-56c0-b0e3-c992c45fa5ae';

/// Where muscles are on the figure from the front: from the middle of its top
/// edge, in shares of its height.
const _musclePoints = {
  WorkloadMuscle.chest: Offset(.04, .23),
  WorkloadMuscle.core: Offset(.04, .38),
  WorkloadMuscle.quads: Offset(.08, .58),
};

void main() {
  _AppFlowBinding().framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  // Everything the framework counts as a failure, also after the body ended.
  final failures = <String>[];
  final report = reportTestException;
  reportTestException = (details, description) {
    failures.add(details.toString());
    report(details, description);
  };
  var finished = false;
  tearDownAll(() => _writeResult(failures, finished: finished));

  testWidgets('a workout is kept and every tab opens', (tester) async {
    final flow = _Flow(tester);
    try {
      await flow.run();
      finished = true;
    } catch (_) {
      await flow.describeScreen();
      rethrow;
    }
  });
}

/// Renamed into place, so a reader never sees half a result.
void _writeResult(List<String> failures, {required bool finished}) {
  final result = finished && failures.isEmpty
      ? 'PASS'
      : 'FAIL\n${failures.isEmpty ? 'no failure was reported' : failures.join('\n')}';
  debugPrint('app flow: $result');
  if (_output.isEmpty) return;
  File('$_output/result.part')
    ..writeAsStringSync('$result\n', flush: true)
    ..renameSync('$_output/result.txt');
}

/// The test binding with the device's own screen, keyboard and network in
/// place of the test ones.
final class _AppFlowBinding extends LiveTestWidgetsFlutterBinding {
  Size? _surface;

  @override
  bool get overrideHttpClient => false;

  @override
  bool get registerTestTextInput => false;

  /// Flutter turns accessibility on by itself on every iOS simulator, a moment
  /// after the start. The end of a test would count that as the test's own.
  @override
  int get debugOutstandingSemanticsHandles =>
      super.debugOutstandingSemanticsHandles -
      (platformDispatcher.semanticsEnabled ? 1 : 0);

  @override
  TestDefaultBinaryMessenger createBinaryMessenger() =>
      _FigureMessenger(super.createBinaryMessenger());

  /// The description would be painted over the app, and into the pictures.
  @override
  void setLabel(String value) {}

  @override
  Future<void> setSurfaceSize(Size? size) async {
    _surface = size;
    handleMetricsChanged();
  }

  @override
  ViewConfiguration createViewConfigurationFor(RenderView renderView) {
    final view = renderView.flutterView;
    return TestViewConfiguration.fromView(
      view: view,
      size: _surface ?? view.physicalSize / view.devicePixelRatio,
    );
  }
}

/// Writes down what the figure's page says about itself, for a machine nobody
/// can look at: each new status with its numbers, in figure.txt and the log.
final class _FigureMessenger extends TestDefaultBinaryMessenger {
  _FigureMessenger(super.delegate);

  static const _channel = 'dev.animusstudio.alkion/character-body/';
  static final _clock = Stopwatch()..start();
  static String last = 'nothing';
  static final statuses = <Object?>[];
  final _status = <String, Object?>{};

  @override
  void setMessageHandler(String channel, MessageHandler? handler) {
    if (handler == null || !channel.startsWith(_channel)) {
      return super.setMessageHandler(channel, handler);
    }
    super.setMessageHandler(channel, (message) {
      if (message != null) _note(channel, message);
      return handler(message);
    });
  }

  void _note(String channel, ByteData message) {
    final said = const StandardMethodCodec().decodeMethodCall(message);
    final event = said.arguments;
    final status = event is Map ? event['status'] : event;
    if (_status[channel] == status) return;
    _status[channel] = status;
    statuses.add(status);
    last =
        '${(_clock.elapsedMilliseconds / 1000).toStringAsFixed(1)} s, view '
        '${channel.substring(_channel.length)}: ${said.method} $event';
    debugPrint('app flow: figure at $last');
    if (_output.isEmpty) return;
    File(
      '$_output/figure.txt',
    ).writeAsStringSync('$last\n', mode: FileMode.append, flush: true);
  }
}

typedef _Shot = ({ByteData pixels, int width, int height});

/// A figure's place in a picture, cell by cell. In a cell's average the
/// figure's small signs are an even tone, and the waves behind it stay below
/// [_least]. A cell is lit where the figure is, and coloured where a muscle
/// has some of the accent.
final class _FigureShot {
  _FigureShot(_Shot shot, Rect area, CharacterBody body)
    : rows = (_columns * area.height / area.width).round() {
    List<double> parts(Color color) => [color.r, color.g, color.b];
    final page = parts(body.background);
    final ink = parts(body.neutral), accent = parts(body.accent);
    final grey = accent.reduce((a, b) => a + b) / 3;
    var inkSquare = 0.0, accentSquare = 0.0;
    for (var i = 0; i < 3; i++) {
      ink[i] -= page[i];
      accent[i] -= grey;
      inkSquare += ink[i] * ink[i];
      accentSquare += accent[i] * accent[i];
    }
    for (var row = 0; row < rows; row++) {
      for (var column = 0; column < _columns; column++) {
        final cell = _average(
          shot,
          Rect.fromLTWH(
            area.left + column * area.width / _columns,
            area.top + row * area.height / rows,
            area.width / _columns,
            area.height / rows,
          ),
        );
        var light = 0.0, tint = 0.0;
        for (var i = 0; i < 3; i++) {
          light += (cell[i] - page[i]) * ink[i] / inkSquare;
          // The accent without its grey has no grey: a grey cell gives 0.
          tint += (cell[i] - page[i]) * accent[i] / accentSquare;
        }
        lit.add(light > _least);
        // One set gives a muscle a fifth of the accent.
        coloured.add(light > _least && tint > light * .1);
      }
    }
  }

  static const _columns = 20;
  static const _least = .08;
  final int rows;
  final lit = <bool>[], coloured = <bool>[];

  static List<double> _average(_Shot shot, Rect cell) {
    final sum = [0.0, 0.0, 0.0];
    var count = 0;
    final right = cell.right.round().clamp(0, shot.width);
    final bottom = cell.bottom.round().clamp(0, shot.height);
    for (var y = cell.top.round().clamp(0, shot.height); y < bottom; y++) {
      for (var x = cell.left.round().clamp(0, shot.width); x < right; x++) {
        final at = (y * shot.width + x) * 4;
        for (var i = 0; i < 3; i++) {
          sum[i] += shot.pixels.getUint8(at + i) / 255;
        }
        count++;
      }
    }
    return [for (final part in sum) count == 0 ? 0 : part / count];
  }

  double _share(bool Function(double x, double y) within) {
    var cells = 0, found = 0;
    for (var i = 0; i < lit.length; i++) {
      if (!within(
        (i % _columns + .5) / _columns,
        (i ~/ _columns + .5) / rows,
      )) {
        continue;
      }
      cells++;
      if (lit[i]) found++;
    }
    return found / cells;
  }

  /// What keeps this from being the figure that was asked for, or null. The
  /// trunk is in the middle in every turn, and nothing is at the two sides:
  /// neither a bare page, nor one that hides the background, nor a line of
  /// text looks like that.
  String? missing({required bool trained, _FigureShot? unlike}) {
    final trunk = _share((x, y) => (x - .5).abs() < .1 && y > .15 && y < .45);
    final sides = _share((x, _) => x < .05 || x > .95);
    if (trunk < .6 || sides > .1) {
      return 'no figure: ${_percent(trunk)} of its middle and '
          '${_percent(sides)} of its sides are drawn';
    }
    final muscles = coloured.where((cell) => cell).length;
    if (trained && muscles < 4) {
      return 'the figure has no coloured muscle ($muscles cells)';
    }
    if (unlike != null) {
      var changed = 0;
      for (var i = 0; i < lit.length; i++) {
        if (lit[i] != unlike.lit[i]) changed++;
      }
      final share = changed / lit.where((cell) => cell).length;
      if (share < .25) return 'the figure looks as before (${_percent(share)})';
    }
    return null;
  }

  static String _percent(double share) => '${(share * 100).round()} %';
}

final class _Flow {
  _Flow(this.tester);
  final WidgetTester tester;

  Future<void> run() async {
    await _requireDisposableApp();
    if (Platform.isLinux) {
      // A phone's screen, as on the simulator, not the desktop window.
      await tester.binding.setSurfaceSize(const Size(402, 874));
    }

    if (Platform.isIOS) {
      _step('keychain');
      await _keychainRoundTrip();
      await _leaveSignIns();
      _step('live activity');
      await _liveActivityRoundTrip();
    }

    _step('first screen');
    await app.main();
    final start = find.byKey(const Key('first-start-local'));
    await _waitFor(start.hitTestable(), 'the first screen to take a tap');
    if (Platform.isIOS) await _expectSignInsForgotten();
    // Its artwork loads while the opening moves.
    await tester.pump(const Duration(seconds: 2));
    await _picture('1-first-screen');
    if (Platform.isIOS) {
      _step('the data stays out of the backup');
      expect(
        await const MethodChannel(
          'dev.animusstudio.alkion/backup-exclusion',
        ).invokeMethod<bool>('isExcluded'),
        isTrue,
        reason: "the app's data would go into the iPhone's backup",
      );
    }

    _step('start on this phone');
    await tester.tap(start);
    await _waitFor(find.byType(TodayScreen), 'Today after Start');

    _step('a workout with one set');
    await _tap(find.byKey(const Key('today-start')));
    final l = AppLocalizations.of(tester.element(find.byType(TodayScreen)));
    if (Platform.isIOS) {
      // A fresh installation was never asked, so the explanation comes first.
      await _tap(find.text(l.alkionNotificationsExplainLater));
    }
    await _waitFor(find.text(l.sessionAddExercise), 'the open workout');
    await _expectScreenKeptOn(true);
    await _tap(find.text(l.sessionAddExercise));
    final search = find.byKey(const Key('catalog-search'));
    await _waitFor(search.hitTestable(), 'the exercise picker');
    await _explore(l);
    final name = _runtime.catalog!
        .index(l.localeName)
        .variantLabel(_benchPress);
    await tester.enterText(search, name);
    await _tap(find.byKey(const ValueKey('variant:$_benchPress@default')));
    await _showExercise(l);
    await _tap(find.byKey(const Key('log-set-bar')));
    await _waitUntil(
      () => _runtime.sessions.active?.canFinish ?? false,
      'the logged set to make the workout finishable',
    );
    await _todayInWorkout(l);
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
    await _expectScreenKeptOn(false);
    await _expectInHistory(workout, name);

    _step('close and open again');
    final closed = _runtime;
    runApp(const SizedBox.shrink());
    await pumpUntilGone(tester, find.byType(app.AlkionApp));
    await closed.close().timeout(_patience);
    if (Platform.isIOS) {
      await _keychain(
        'the entry before opening again',
        () => _alkionKeychain.write(key: _earlierKey, value: 'kept'),
      );
    }
    await app.main();
    await _waitFor(find.byType(TodayScreen), 'Today after opening again');
    if (Platform.isIOS) await _expectSignInKept();
    expect(_runtime, isNot(same(closed)));
    await _expectInHistory(workout, name);

    _step('the five tabs');
    final today = find.byType(TodayScreen);
    await _openTab(0, today);
    // With no plan it shows the empty workout, so no muscle is coloured.
    await _expectFigure(_bodyIn(today), '2-today');
    await _openTab(3, find.byType(PlanScreen), '3-plan');
    await _openTab(2, find.byType(HistoryScreen), '4-history');
    final progress = find.byType(ProgressScreen);
    await _openTab(1, progress, '5-progress');
    await _tap(find.byKey(const ValueKey('progress-section-muscles')));
    await _expectFigure(
      _bodyIn(progress),
      '12-progress-muscles',
      trained: true,
    );
    await _openTab(4, find.byType(ProfileScreen), '6-profile');

    _step('Today again');
    await _openTab(0, today);
    final before = await _expectFigure(_bodyIn(today), '13-today-again');
    if (before != null) {
      await _turn(_bodyIn(today));
      await _expectFigure(_bodyIn(today), '14-today-turned', unlike: before);
    }
  }

  /// Explore's figure under real gestures, before and after the background.
  Future<void> _explore(AppLocalizations l) async {
    _step('the figure in Explore');
    await _tap(find.byKey(const Key('catalog-browse-muscles')));
    final explorer = find.byType(CatalogMuscleExplorer);
    await _waitFor(explorer.hitTestable(), 'Explore');
    final body = _bodyIn(explorer);
    if (Platform.isIOS) {
      await _waitForFigure(body);
      // Explore has come to rest, so a point stays where it is.
      await tester.pump(const Duration(seconds: 1));
      final first = await _tapMuscle(body);
      final front = await _expectFigure(body, '8-explore', trained: true);
      await _turn(body);
      await _expectFigure(body, '9-explore-turned', unlike: front);

      _step('the background and back');
      await _leaveAndReturn();
      await _waitForFigure(body);
      await _tap(find.byKey(const Key('catalog-body-reset')));
      final second = await _tapMuscle(body, not: first);
      await _expectFigure(body, '10-explore-after-background', trained: true);

      _step('a new page for the figure');
      final third = await _expectNewPage(
        body,
        second,
        '15-explore-new-page',
        () => _askHost('end the page'),
      );
      await _expectNewPage(
        body,
        third,
        '16-explore-new-page-after-background',
        () => _leaveAndReturn(endPage: true),
      );
    } else {
      await _expectFigure(body, '8-explore');
    }
    await _tap(
      find.descendant(of: explorer, matching: find.byTooltip(l.commonDone)),
    );
    await pumpUntilGone(tester, explorer, timeout: _patience);
  }

  /// After [end] ended the process of the figure's page, as iOS does to free
  /// memory, the figure loads again by itself and answers a tap on a muscle
  /// other than [selected]. That muscle is the result.
  Future<WorkloadMuscle> _expectNewPage(
    Finder body,
    WorkloadMuscle selected,
    String name,
    Future<void> Function() end,
  ) async {
    final before = _FigureMessenger.statuses.length;
    await end();
    await _waitUntil(() {
      final since = _FigureMessenger.statuses.skip(before);
      if (since.lastOrNull == 'error' || since.lastOrNull == 'unavailable') {
        fail(
          'The figure did not load again.\n'
          'The page said last: ${_FigureMessenger.last}',
        );
      }
      return since.contains('loading') && since.last == 'ready';
    }, 'the figure to load again after its page ended');
    await _waitForFigure(body);
    final next = await _tapMuscle(body, not: selected);
    await _expectFigure(body, name, trained: true);
    return next;
  }

  /// Today shows a running workout without a plan by the sets done so far.
  Future<void> _todayInWorkout(AppLocalizations l) async {
    _step('Today during the workout');
    await _tap(find.byKey(const Key('session-minimize')));
    final resume = find.text(l.todayResumeWorkout);
    await _waitFor(resume.hitTestable(), 'the running workout on Today');
    await _expectFigure(
      _bodyIn(find.byType(TodayScreen)),
      '11-today-in-a-workout',
      trained: true,
    );
    await _tap(resume);
  }

  /// What the iPhone itself says; the app sends its wish without waiting.
  Future<void> _expectScreenKeptOn(bool wanted) async {
    if (!Platform.isIOS) return;
    const channel = MethodChannel('dev.animusstudio.alkion/keep-screen-on');
    final waited = Stopwatch()..start();
    while (waited.elapsed < _patience) {
      if (await channel.invokeMethod<bool>('isOn') == wanted) return;
      await tester.pump(const Duration(milliseconds: 100));
    }
    fail(
      'The iPhone does not ${wanted ? 'keep' : 'stop keeping'} its screen on.',
    );
  }

  Finder _bodyIn(Finder screen) =>
      find.descendant(of: screen, matching: find.byType(CharacterBody));

  /// Waits until the figure on [body] has loaded and its cover is gone.
  Future<void> _waitForFigure(Finder body) async {
    await _waitFor(body, 'a figure: $body');
    final l = AppLocalizations.of(tester.element(body));
    bool shows(Finder finder) =>
        find.descendant(of: body, matching: finder).evaluate().isNotEmpty;
    try {
      await _waitUntil(() {
        if (shows(find.text(l.bodyArtworkUnavailable))) {
          fail('The figure says "${l.bodyArtworkUnavailable}": $body');
        }
        return body.evaluate().isNotEmpty &&
            !shows(find.text(l.bodyLoadingArtwork)) &&
            !shows(find.byKey(const Key('character-body-loading-silhouette')));
      }, 'the figure to be ready: $body');
    } on TestFailure catch (failure) {
      fail('${failure.message}\nThe page said last: ${_FigureMessenger.last}');
    }
  }

  /// Takes the picture [name], which must show the figure of [body]: with a
  /// coloured muscle if [trained], and turned against [unlike]. Linux has no
  /// figure: there the app must say so.
  Future<_FigureShot?> _expectFigure(
    Finder body,
    String name, {
    bool trained = false,
    _FigureShot? unlike,
  }) async {
    if (!Platform.isIOS) {
      await _waitFor(body, 'a figure: $body');
      final l = AppLocalizations.of(tester.element(body));
      await _waitFor(
        find.descendant(
          of: body,
          matching: find.text(l.bodyArtworkUnavailable),
        ),
        'the text in place of the figure',
      );
      await _picture(name);
      return null;
    }
    await _waitForFigure(body);
    final clock = Stopwatch()..start();
    while (true) {
      final shot = await _picture(name);
      final area = tester.getRect(body);
      final scale = shot.width / tester.binding.renderViews.single.size.width;
      final figure = _FigureShot(
        shot,
        Rect.fromLTRB(
          area.left * scale,
          area.top * scale,
          area.right * scale,
          area.bottom * scale,
        ),
        tester.widget(body),
      );
      final missing = figure.missing(trained: trained, unlike: unlike);
      if (missing == null) return figure;
      if (clock.elapsed > _patience) {
        fail(
          'The picture $name shows $missing.\n'
          'The page said last: ${_FigureMessenger.last}',
        );
      }
      // Its cover still dissolves, or it makes its first turn, which takes
      // eight seconds and shows the back.
      await tester.pump(const Duration(seconds: 1));
      _expectHealthy('the figure in the picture $name');
    }
  }

  /// Taps muscles until the page answers with one, which must be the tapped
  /// one; [not] is selected already.
  Future<WorkloadMuscle> _tapMuscle(Finder body, {WorkloadMuscle? not}) async {
    for (var round = 0; round < 3; round++) {
      for (final MapEntry(key: muscle, value: point) in _musclePoints.entries) {
        if (muscle == not) continue;
        final area = tester.getRect(body);
        await tester.tapAt(area.topCenter + point * area.height);
        // The app waits two seconds for the page's answer.
        for (var i = 0; i < 30; i++) {
          await tester.pump(const Duration(milliseconds: 100));
          _expectHealthy('the answer to a tap on the ${muscle.name}');
          final selected = tester.widget<CharacterBody>(body).selectedRegion;
          if (selected == null || selected == not) continue;
          expect(selected, muscle, reason: 'the muscle a tap selected');
          return selected;
        }
      }
    }
    fail(
      'No tap on the figure selected a muscle'
      '${not == null ? '' : ' other than the ${not.name}'}.\n'
      'The page said last: ${_FigureMessenger.last}',
    );
  }

  /// Drags across the figure and waits until it has stopped turning.
  Future<void> _turn(Finder body) async {
    double yaw() => tester.widget<CharacterBody>(body).controller.yaw;
    final before = yaw();
    await tester.timedDragFrom(
      tester.getCenter(body),
      const Offset(-100, 0),
      const Duration(milliseconds: 500),
    );
    await _waitUntil(() => yaw() != before, 'a drag to turn the figure');
    await tester.pump(const Duration(seconds: 2));
  }

  /// Sends the app to the background and brings it back, as opening another
  /// app and returning does. With [endPage] the figure's page ends meanwhile.
  Future<void> _leaveAndReturn({bool endPage = false}) async {
    final states = <AppLifecycleState>[];
    final listener = AppLifecycleListener(onStateChange: states.add);
    try {
      await _askHost(endPage ? 'end the page in the background' : 'background');
      await _waitUntil(
        () => states.lastOrNull == AppLifecycleState.resumed,
        'the app to be in front again',
      );
      expect(
        states,
        contains(AppLifecycleState.paused),
        reason: 'the app was never in the background',
      );
    } finally {
      listener.dispose();
    }
  }

  /// iOS shows the extension's view while another app is in front: a rest that
  /// counts down, and the same Live Activity after its end.
  Future<void> _liveActivityRoundTrip() async {
    const channel = MethodChannel('dev.animusstudio.alkion/workout-activity');
    final now = DateTime.now().millisecondsSinceEpoch;
    final shown = await channel.invokeMethod<String>('show', {
      'started_at': now - 65000,
      'name': 'Push day',
      'next': 'Next · Bench press',
      'rest_label': 'Rest',
      'rest_end_label': 'Rest finished',
      'add_rest_label': '+30s',
      'skip_rest_label': 'Skip rest',
      'rest_start': now,
      'rest_end': now + 20000,
    });
    final state = await channel.invokeMapMethod<String, Object?>('state');
    expect(shown, 'shown', reason: '$state');
    expect(state!['activities'], hasLength(1), reason: '$state');
    await _askHost('away live-activity');
    await channel.invokeMethod<void>('end');
    final ended = await channel.invokeMapMethod<String, Object?>('state');
    expect(ended!['activities'], isEmpty, reason: '$ended');
  }

  /// Lets ios_simulator.py do [request]. No frame comes in the background, so
  /// this ends after the return.
  Future<void> _askHost(String request) async {
    final file = File('$_output/request.txt');
    File('$_output/request.part')
      ..writeAsStringSync(request, flush: true)
      ..renameSync(file.path);
    await _waitUntil(() => !file.existsSync(), 'the Mac to do: $request');
  }

  /// The page of the workout's only exercise, with its film.
  Future<void> _showExercise(AppLocalizations l) async {
    _step('the exercise page');
    await _tap(
      find.byWidgetPredicate(
        (widget) => switch (widget.key) {
          ValueKey<String>(:final value) => value.startsWith('block-menu-'),
          _ => false,
        },
      ),
    );
    await _tap(find.text(l.sessionShowExercise));
    final film = find.byType(ExerciseFilm);
    await _waitFor(film.hitTestable(), 'the exercise page');
    // Linux has no player: the still is all there is.
    if (!Platform.isLinux) {
      final player = find.descendant(
        of: film,
        matching: find.byType(VideoPlayer),
      );
      await _waitFor(player, 'the film to be ready');
      final value = tester.widget<VideoPlayer>(player).controller;
      await _waitUntil(
        () => value.value.isPlaying && value.value.position > Duration.zero,
        'the film to play',
      );
    }
    await tester.pump(const Duration(seconds: 2));
    _expectHealthy('the exercise page to settle');
    await _picture('7-exercise');
    await _tap(find.byTooltip(l.commonDone));
    await pumpUntilGone(tester, film, timeout: _patience);
  }

  /// Only a disposable install on a simulator, or on Linux, may be driven.
  Future<void> _requireDisposableApp() async {
    if (Platform.isIOS) {
      // A simulator keeps its apps' folders in the Mac's own CoreSimulator
      // folder. An iPhone has no such folder.
      final support = await getApplicationSupportDirectory();
      if (!support.path.contains('/CoreSimulator/Devices/')) {
        fail('This program never runs on a real iPhone: ${support.path}');
      }
    } else if (!Platform.isLinux) {
      fail('This program runs on an iOS simulator, or on Linux.');
    } else if (!Platform.environment.containsKey('XDG_DATA_HOME')) {
      fail('Set XDG_DATA_HOME to a fresh disposable folder.');
    }
    if (_output.isEmpty) fail('Build with ALKION_OUTPUT, a fresh folder.');
    final root = await app.checkedAlkionSupportRoot();
    if (root.existsSync() && root.listSync().isNotEmpty) {
      fail('The app already has data here; use a fresh install.');
    }
  }

  /// The app's own entries in the Keychain, and one that is not its sign-in.
  static const _alkionKeychain = FlutterSecureStorage(
    iOptions: OsSyncSecretStore.iosOptions,
  );

  /// The same entries, if they could move to another phone: a read finds only
  /// what was kept the way it asks for.
  static const _movableKeychain = FlutterSecureStorage(
    iOptions: IOSOptions(
      accountName: 'alkion_sync_v1',
      accessibility: KeychainAccessibility.first_unlock,
    ),
  );
  static const _otherKeychain = FlutterSecureStorage(
    iOptions: IOSOptions(accountName: 'alkion_app_flow'),
  );
  static const _earlierKey = 'alkion.sync.v1.app-flow-earlier';

  /// The store the sign-in uses, over the real Keychain.
  Future<void> _keychainRoundTrip() async {
    final store = OsSyncSecretStore();
    final key = SyncSecretKey(
      ServerIdentity(ServerAddress.parse('https://sync.example.org'), 'flow'),
      'flow',
    );
    try {
      await store.write(key, 'one');
      await store.write(key, 'two');
      expect(await store.read(key), 'two');
      await store.delete(key);
      expect(await store.read(key), isNull);
      await store.delete(key);
    } on SyncSecretStoreUnavailable {
      // The store keeps the reason to itself; the same calls without it tell.
      final slot = key.storageKey;
      final answers = [
        for (final (name, call) in <(String, Future<Object?> Function())>[
          ('write', () => _alkionKeychain.write(key: slot, value: 'one')),
          ('overwrite', () => _alkionKeychain.write(key: slot, value: 'two')),
          ('read', () => _alkionKeychain.read(key: slot)),
          ('delete', () => _alkionKeychain.delete(key: slot)),
          ('delete again', () => _alkionKeychain.delete(key: slot)),
        ])
          '$name: ${await call().then((v) => '$v', onError: (Object e) => '$e')}',
      ];
      fail('The secret store does not work. The Keychain says: $answers');
    }
  }

  /// What an earlier installation leaves behind, and something else.
  Future<void> _leaveSignIns() =>
      _keychain('the entries before the start', () async {
        await _alkionKeychain.write(key: _earlierKey, value: 'earlier');
        await _otherKeychain.write(key: _earlierKey, value: 'other');
        expect(await _alkionKeychain.read(key: _earlierKey), 'earlier');
        expect(
          await _movableKeychain.read(key: _earlierKey),
          isNull,
          reason: 'a sign-in is not bound to this phone',
        );
      });

  Future<void> _expectSignInsForgotten() =>
      _keychain('the entries after the start', () async {
        expect(
          await _alkionKeychain.readAll(),
          isEmpty,
          reason: "an earlier installation's sign-in is still in the Keychain",
        );
        expect(
          await _otherKeychain.read(key: _earlierKey),
          'other',
          reason: "the start deleted more than Alkion's sign-ins",
        );
        await _otherKeychain.delete(key: _earlierKey);
      });

  /// With a profile there, a start deletes no sign-in.
  Future<void> _expectSignInKept() =>
      _keychain('the entry after opening again', () async {
        expect(
          await _alkionKeychain.read(key: _earlierKey),
          'kept',
          reason: 'opening again deleted a sign-in of the profile',
        );
        await _alkionKeychain.delete(key: _earlierKey);
      });

  /// A refusal in the Keychain's own words, with its status, such as -34018.
  Future<void> _keychain(String what, Future<void> Function() use) async {
    try {
      await use();
    } on PlatformException catch (error) {
      fail('The Keychain refused $what: $error');
    }
  }

  app.AlkionRuntime get _runtime =>
      tester.widget<app.AlkionApp>(find.byType(app.AlkionApp)).runtime;

  void _step(String name) {
    debugPrint('app flow: $name');
    File(
      '$_output/steps.txt',
    ).writeAsStringSync('$name\n', mode: FileMode.append, flush: true);
  }

  /// Waits for [condition]; a launch failure screen, a write the store refused
  /// or an exception the app threw ends the wait at once with its cause.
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
    if (find.byType(app.AlkionApp).evaluate().isNotEmpty) {
      final refused = _runtime.persistenceFailure.value;
      expect(refused, isNull, reason: 'waiting for $reason');
    }
  }

  Future<void> _tap(Finder finder) async {
    await _waitFor(finder.hitTestable(), 'to take a tap: $finder');
    await tester.tap(finder.hitTestable().first);
    await tester.pump();
  }

  Future<void> _openTab(int index, Finder screen, [String? picture]) async {
    await _tap(find.byKey(ValueKey('destination-$index')));
    await _waitFor(screen.hitTestable(), 'to show $screen');
    // The loads and entrances of a first visit; an exception in one of them
    // fails here, not at the next tab.
    await tester.pump(const Duration(seconds: 2));
    _expectHealthy('$screen to settle');
    _expectNoErrorState(screen);
    if (picture != null) await _picture(picture);
  }

  /// What the tabs show in place of a value they could not read. Plan has no
  /// such state: it shows an empty list.
  void _expectNoErrorState(Finder screen) {
    final l = AppLocalizations.of(tester.element(screen));
    for (final key in const [
      'history-summary-unavailable',
      'progress-overview-unavailable',
      'progress-year-unavailable',
      'profile-stats-unavailable',
    ]) {
      expect(
        find.byKey(ValueKey(key)),
        findsNothing,
        reason: '$screen shows an error state',
      );
    }
    for (final text in [
      l.plainTodayCouldntLoad,
      l.bodyReadUnavailable,
      l.progressOverviewPrsUnavailable,
      l.progressOverviewPrsUnavailable.replaceAll(' ', '\u00A0'),
    ]) {
      expect(find.text(text), findsNothing, reason: '$screen shows an error');
      // A stat's dash says why only to a screen reader.
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is StatBand &&
              widget.cells.any((cell) => cell.semanticsLabel == text),
        ),
        findsNothing,
        reason: '$screen holds a stat it could not read',
      );
    }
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

  /// The screen as a PNG. On iOS the Mac takes it, because a picture of what
  /// Flutter painted leaves native views out. A picture of one single colour
  /// shows nothing, so it fails; the system's bars do not count.
  Future<_Shot> _picture(String name) async {
    final file = File('$_output/$name.png');
    final ui.Image image;
    if (Platform.isIOS) {
      await _askHost('picture $name');
      final codec = await ui.instantiateImageCodec(await file.readAsBytes());
      image = (await codec.getNextFrame()).image;
      codec.dispose();
    } else {
      final view = tester.binding.renderViews.single;
      image = await (view.debugLayer! as OffsetLayer).toImage(
        Offset.zero & view.flutterView.physicalSize,
      );
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      await file.writeAsBytes(png!.buffer.asUint8List());
    }
    try {
      final pixels = (await image.toByteData())!;
      final bar = image.height ~/ 10 * image.width;
      final middle = pixels.buffer.asUint32List(
        bar * 4,
        image.width * image.height - 2 * bar,
      );
      expect(
        middle.any((pixel) => pixel != middle.first),
        isTrue,
        reason: 'the picture $name is empty',
      );
      return (pixels: pixels, width: image.width, height: image.height);
    } finally {
      image.dispose();
    }
  }

  /// A failed step's screen, for a machine nobody can look at.
  Future<void> describeScreen() async {
    if (_output.isEmpty) return;
    final texts = [
      for (final element in find.byType(RichText).evaluate())
        (element.widget as RichText).text.toPlainText(),
    ];
    debugPrint('app flow: texts on the failed screen: $texts');
    // On iOS ios_simulator.py takes it, when it reads the result.
    if (Platform.isIOS) return;
    try {
      await _picture('failure');
    } on Object catch (error) {
      debugPrint('app flow: no picture of the failed screen: $error');
    }
  }
}
