// NEVER start this program on a phone, or on any device whose app holds data
// somebody wants to keep: it carries the app's own identity and writes a
// workout. It is for a disposable install on an iOS simulator, through
// `make -C app test-ios-simulator SIMULATOR=<id> ALKION_OUTPUT=<folder>`.
//
// It is the real app, from its own main(), over real storage: the first
// screen, Start on this phone, a workout with one set and the page of its
// exercise, History before and after the runtime is closed and opened again,
// and the five tabs. On iOS it also uses the real Keychain, and the start must
// delete the sign-in that an earlier installation left there. The data is
// synthetic. It stops before the app starts on Android, on a real iPhone, and
// where the app's folder already holds something; Linux (for trying a change
// to it) also needs an explicit XDG_DATA_HOME.
//
// It is a program of its own, not a `flutter test integration_test`: the
// integration_test package would add itself to the Android builds. In the
// folder ALKION_OUTPUT it leaves its pictures, steps.txt and, last, result.txt
// with PASS or FAIL; without a result it did not finish. It does not exit.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:alkion/catalog_ui/exercise_film.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/main.dart' as app;
import 'package:alkion/session/session_summary_screen.dart';
import 'package:alkion/sync/adapters/os_secret_store.dart';
import 'package:alkion/sync/core/secret_store.dart';
import 'package:alkion/sync/core/server_address.dart';
import 'package:alkion/sync/core/server_identity.dart';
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
    }

    _step('first screen');
    await app.main();
    final start = find.byKey(const Key('first-start-local'));
    await _waitFor(start.hitTestable(), 'the first screen to take a tap');
    if (Platform.isIOS) await _expectSignInsForgotten();
    // Its artwork loads while the opening moves.
    await tester.pump(const Duration(seconds: 2));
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
    await _showExercise(l);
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
    await _openTab(0, find.byType(TodayScreen), '2-today');
    // No native body view here: the figure's own fallback stands in for it.
    expect(find.text(l.bodyArtworkUnavailable), findsWidgets);
    await _openTab(3, find.byType(PlanScreen), '3-plan');
    await _openTab(2, find.byType(HistoryScreen), '4-history');
    await _openTab(1, find.byType(ProgressScreen), '5-progress');
    await _openTab(4, find.byType(ProfileScreen), '6-profile');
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

  Future<void> _openTab(int index, Finder screen, String picture) async {
    await _tap(find.byKey(ValueKey('destination-$index')));
    await _waitFor(screen.hitTestable(), 'to show $screen');
    // The loads and entrances of a first visit; an exception in one of them
    // fails here, not at the next tab.
    await tester.pump(const Duration(seconds: 2));
    _expectHealthy('$screen to settle');
    _expectNoErrorState(screen);
    await _picture(picture);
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

  /// What the app painted last, as a PNG; it holds no status bar. A picture
  /// of one single colour shows nothing, so it fails.
  Future<void> _picture(String name) async {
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
      await File('$_output/$name.png').writeAsBytes(png!.buffer.asUint8List());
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
    try {
      await _picture('failure');
    } on Object catch (error) {
      debugPrint('app flow: no picture of the failed screen: $error');
    }
  }
}
