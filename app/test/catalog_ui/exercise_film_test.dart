import 'dart:async';
import 'dart:ui' as ui;

import 'package:alkion/catalog/catalog_artwork.dart';
import 'package:alkion/catalog_ui/catalog_media_widgets.dart';
import 'package:alkion/catalog_ui/exercise_film.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/theme/alkion_icon.dart';
import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/exercise_look.dart';
import 'package:alkion/theme/motion.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/util/power_save.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import '../support/icon_finders.dart';

const _artwork = CatalogExerciseArtwork('back_squat', .2, 0, .8, 1);

/// A player that does what the test says and writes down what it is told.
class _FakePlayer extends VideoPlayerPlatform {
  final log = <String>[];
  final sources = <DataSource>[];

  /// The empty answer to a cancel is there because the one of the stream
  /// itself never comes in a test's own time.
  final events = StreamController<VideoEvent>(onCancel: () async {});

  /// Until this completes, there is no player yet.
  Completer<void>? making;
  Object? cannotMake;

  static const view = Key('film-view');

  int count(String call) => log.where((entry) => entry == call).length;

  /// The last word on playing.
  String? get told =>
      log.where((entry) => entry == 'play' || entry == 'pause').lastOrNull;

  void ready() => events.add(
    VideoEvent(
      eventType: VideoEventType.initialized,
      duration: const Duration(seconds: 3),
      size: const Size(960, 960),
    ),
  );

  void breaks() =>
      events.addError(PlatformException(code: 'VideoError', message: 'broken'));

  @override
  Future<void> init() async {}

  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async =>
      log.add('mix $mixWithOthers');

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    sources.add(options.dataSource);
    log.add('create');
    await making?.future;
    if (cannotMake case final error?) throw error;
    return 7;
  }

  @override
  Future<void> setPreventsDisplaySleepDuringVideoPlayback(
    int playerId,
    bool prevents,
  ) async => log.add('awake $prevents');

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => events.stream;

  @override
  Future<void> setLooping(int playerId, bool looping) async =>
      log.add('loop $looping');

  @override
  Future<void> play(int playerId) async => log.add('play');

  @override
  Future<void> pause(int playerId) async => log.add('pause');

  @override
  Future<void> setVolume(int playerId, double volume) async {}

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}

  @override
  Future<Duration> getPosition(int playerId) async =>
      const Duration(milliseconds: 500);

  @override
  Future<void> dispose(int playerId) async => log.add('dispose');

  @override
  Widget buildViewWithOptions(VideoViewOptions options) =>
      const SizedBox.expand(key: view);
}

Widget _app({bool reduced = false, Widget? home}) => MaterialApp(
  theme: buildTheme(Brightness.dark, accents[0]),
  supportedLocales: AppLocalizations.supportedLocales,
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
    child: child!,
  ),
  home: Scaffold(
    body:
        home ??
        const Column(
          children: [CatalogArtworkDetails(artwork: _artwork, maxHeight: 300)],
        ),
  ),
);

final _film = find.byKey(_FakePlayer.view);
final _sign = find.descendant(
  of: find.byType(ExerciseFilm),
  matching: findGlyph(AlkionGlyph.play),
);
final _still = find.descendant(
  of: find.byType(ExerciseFilm),
  matching: find.byType(ExercisePicture, skipOffstage: false),
);

/// Decodes the still, so that it shows, and waits for nothing else.
Future<void> _open(WidgetTester tester, Widget app) async {
  await tester.pumpWidget(app);
  final image = tester.widget<Image>(
    find.descendant(
      of: find.byType(ExerciseFilm),
      matching: find.byType(Image),
    ),
  );
  await tester.runAsync(
    () => precacheImage(image.image, tester.element(find.byType(ExerciseFilm))),
  );
  await tester.pump();
  await tester.pump(Motion.skeletonMinimum);
  await tester.pump(Motion.slow);
}

Future<void> _tap(WidgetTester tester) async {
  await tester.tap(find.byType(ExerciseFilm));
  await tester.pump();
}

Future<void> _ready(WidgetTester tester, _FakePlayer player) async {
  player.ready();
  await tester.pump();
  await tester.pump();
}

/// The one node of the picture for a screen reader.
SemanticsData _spoken(WidgetTester tester) {
  final nodes = find.semantics.byPredicate(
    (node) => node.label.contains('Exercise illustration'),
  );
  expect(nodes, findsOne);
  return nodes.evaluate().single.getSemanticsData();
}

/// The picture as it is where there is no film.
void _expectOnlyStill(WidgetTester tester) {
  expect(_still, findsOneWidget);
  expect(_film, findsNothing);
  expect(_sign, findsNothing);
  final spoken = _spoken(tester);
  expect(spoken.label, 'Exercise illustration');
  expect(spoken.flagsCollection.isImage, isTrue);
  expect(spoken.flagsCollection.isButton, isFalse);
  expect(spoken.hasAction(ui.SemanticsAction.tap), isFalse);
  expect(tester.takeException(), isNull);
}

Future<void> _background(WidgetTester tester) async {
  for (final state in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
  await tester.pump();
}

Future<void> _foreground(WidgetTester tester) async {
  for (final state in [
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
  await tester.pump();
}

/// Takes the page away. The player's clock ends with it, or the test fails.
Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _FakePlayer player;
  setUp(() {
    final before = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = player = _FakePlayer();
    addTearDown(() => VideoPlayerPlatform.instance = before);
  });

  testWidgets('the film of the exercise starts by itself, in a loop and '
      'beside the music of other apps', (tester) async {
    await _open(tester, _app());
    expect(player.sources.single.sourceType, DataSourceType.asset);
    expect(
      player.sources.single.asset,
      'assets/exercise_media/films/back_squat.mp4',
    );
    expect(player.log, ['mix true', 'create', 'awake false']);
    await _ready(tester, player);
    expect(player.log, containsAll(['loop true', 'play']));
    expect(player.told, 'play');
    expect(_sign, findsNothing);
    await _close(tester);
  });

  testWidgets('the still is there before the film and stays below it', (
    tester,
  ) async {
    await _open(tester, _app());
    _expectOnlyStill(tester);
    final place = tester.getRect(_still);
    await _ready(tester, player);
    expect(_still, findsOneWidget);
    expect(tester.getRect(_still), place);
    expect(tester.getRect(_film), place);
    // Without the shader the film alone takes the plain colours: the still
    // has them already.
    final colours = find.byType(ColorFiltered);
    expect(find.descendant(of: colours, matching: _film), findsOneWidget);
    expect(find.descendant(of: colours, matching: _still), findsNothing);
    // Its pictures repaint nothing else of the page.
    final own = find.descendant(
      of: find.byType(ExerciseFilm),
      matching: find.byType(RepaintBoundary),
    );
    expect(find.ancestor(of: _film, matching: own), findsOneWidget);
    expect(find.ancestor(of: _still, matching: own), findsNothing);
    await _close(tester);
  });

  testWidgets('a tap pauses and the next one goes on, with a sign in the '
      'corner and the words for it', (tester) async {
    await _open(tester, _app());
    await _ready(tester, player);
    var spoken = _spoken(tester);
    expect(spoken.label, 'Exercise illustration\nPause video');
    expect(spoken.flagsCollection.isButton, isTrue);
    await _tap(tester);
    expect(player.told, 'pause');
    expect(_spoken(tester).label, 'Exercise illustration\nPlay video');
    expect(tester.widget<AlkionIcon>(_sign).color, const Color(0xFFF0F0F5));
    final picture = tester.getRect(find.byType(ExerciseFilm));
    expect(
      tester.getRect(_sign),
      Rect.fromLTWH(picture.right - 40, picture.bottom - 40, 24, 24),
    );
    // The tap of a screen reader does the same.
    tester.semantics.tap(
      find.semantics.byLabel('Exercise illustration\nPlay video'),
    );
    await tester.pump();
    expect(player.told, 'play');
    expect(_sign, findsNothing);
    expect(player.count('create'), 1);
    await _close(tester);
  });

  for (final reduced in [true, false]) {
    testWidgets('with ${reduced ? 'reduced motion' : 'battery saver'} there '
        'is no player before the first tap', (tester) async {
      PowerSave.on.value = !reduced;
      addTearDown(() => PowerSave.on.value = false);
      await _open(tester, _app(reduced: reduced));
      expect(player.log, isEmpty);
      expect(_sign, findsOneWidget);
      expect(_spoken(tester).label, 'Exercise illustration\nPlay video');
      await _tap(tester);
      expect(player.count('create'), 1);
      expect(_sign, findsNothing);
      await _ready(tester, player);
      expect(player.told, 'play');
      expect(_film, findsOneWidget);
      await _tap(tester);
      expect(player.told, 'pause');
      expect(_sign, findsOneWidget);
      await _close(tester);
    });
  }

  testWidgets('a second tap while the film loads keeps it from starting', (
    tester,
  ) async {
    await _open(tester, _app(reduced: true));
    await _tap(tester);
    expect(_sign, findsNothing);
    await _tap(tester);
    expect(_sign, findsOneWidget);
    await _ready(tester, player);
    expect(player.log, isNot(contains('play')));
    expect(_sign, findsOneWidget);
    await _tap(tester);
    expect(player.told, 'play');
    expect(player.count('create'), 1);
    await _close(tester);
  });

  testWidgets('what the phone saves is asked once, when the page opens', (
    tester,
  ) async {
    addTearDown(() => PowerSave.on.value = false);
    await _open(tester, _app());
    await _ready(tester, player);
    PowerSave.on.value = true;
    await tester.pumpWidget(_app(reduced: true));
    expect(player.told, 'play');
    expect(_sign, findsNothing);
    await _close(tester);
  });

  for (final byHand in [false, true]) {
    testWidgets('a covered film pauses and '
        '${byHand ? 'stays paused if it was' : 'goes on afterwards'}', (
      tester,
    ) async {
      await _open(tester, _app());
      await _ready(tester, player);
      if (byHand) await _tap(tester);
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      unawaited(
        showDialog<void>(
          context: navigator.context,
          builder: (_) => const Text('Above'),
        ),
      );
      await tester.pump();
      expect(player.told, 'pause');
      expect(_sign, byHand ? findsOneWidget : findsNothing);
      await tester.pump(Motion.slow);
      navigator.pop();
      await tester.pump();
      expect(player.told, byHand ? 'pause' : 'play');
      await tester.pump(Motion.slow);
      await _close(tester);
    });
  }

  testWidgets('a film that is ready while something covers it waits', (
    tester,
  ) async {
    await _open(tester, _app());
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    unawaited(
      showDialog<void>(
        context: navigator.context,
        builder: (_) => const Text('Above'),
      ),
    );
    await tester.pump();
    await _ready(tester, player);
    expect(player.log, isNot(contains('play')));
    navigator.pop();
    await tester.pump();
    expect(player.told, 'play');
    await tester.pump(Motion.slow);
    await _close(tester);
  });

  testWidgets('the film stops in the background and goes on in front', (
    tester,
  ) async {
    await _open(tester, _app());
    await _ready(tester, player);
    await _background(tester);
    expect(player.told, 'pause');
    await _foreground(tester);
    expect(player.told, 'play');
    // Paused after that, it stays so when the app only lost the focus.
    await _tap(tester);
    expect(player.told, 'pause');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(player.told, 'pause');
    expect(_sign, findsOneWidget);
    await _close(tester);
  });

  testWidgets('a phone locked twice in a row does not leave the film '
      'stopped', (tester) async {
    await _open(tester, _app());
    await _ready(tester, player);
    await _background(tester);
    // The screen lights up over the lock and goes dark again.
    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
    expect(player.told, 'pause');
    await _foreground(tester);
    expect(player.told, 'play');
    expect(_sign, findsNothing);
    await _close(tester);
  });

  testWidgets('a film that is ready in the background waits', (tester) async {
    await _open(tester, _app());
    await _background(tester);
    await _ready(tester, player);
    expect(player.log, isNot(contains('play')));
    await _foreground(tester);
    expect(player.told, 'play');
    await _close(tester);
  });

  for (final (moment, steps) in [
    ('while its player is made', 0),
    ('before it is ready', 1),
    ('while it plays', 2),
  ]) {
    testWidgets('a page closed $moment lets the player go once', (
      tester,
    ) async {
      final making = player.making = Completer<void>();
      await _open(tester, _app());
      if (steps > 0) making.complete();
      await tester.pump();
      if (steps > 1) await _ready(tester, player);
      await _close(tester);
      if (steps == 0) making.complete();
      await tester.pump();
      await tester.pump();
      expect(player.count('dispose'), 1);
      expect(player.log.last, 'dispose');
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a player that cannot be made leaves the still', (tester) async {
    player.cannotMake = PlatformException(code: 'none');
    await _open(tester, _app());
    _expectOnlyStill(tester);
    await _close(tester);
  });

  testWidgets('without a player of the platform the still stays', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    try {
      await _open(tester, _app(reduced: true));
      expect(player.log, isEmpty);
      _expectOnlyStill(tester);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
    await _close(tester);
  });

  for (final tapped in [false, true]) {
    testWidgets('a film that fails while it loads'
        '${tapped ? ' after a tap' : ''} leaves the still', (tester) async {
      await _open(tester, _app(reduced: tapped));
      if (tapped) await _tap(tester);
      player.breaks();
      await tester.pump();
      await tester.pump();
      _expectOnlyStill(tester);
      expect(player.count('dispose'), 1);
      await _close(tester);
      expect(player.count('dispose'), 1);
    });
  }

  testWidgets('a film that fails while it plays leaves the still', (
    tester,
  ) async {
    await _open(tester, _app());
    await _ready(tester, player);
    player.breaks();
    await tester.pump();
    await tester.pump();
    _expectOnlyStill(tester);
    expect(player.count('dispose'), 1);
    await _tap(tester);
    expect(player.count('create'), 1);
    await _close(tester);
  });
}
