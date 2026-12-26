import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../l10n/app_localizations.dart';
import '../theme/alkion_icon.dart';
import '../theme/app_theme.dart';
import '../theme/exercise_look.dart';
import '../theme/motion.dart';
import '../util/power_save.dart';

/// The silent film of an exercise over its [still], in a loop. It starts by
/// itself, but with reduced motion or battery saver only on a tap; a tap
/// pauses it and the next one goes on. It also pauses while its route is not
/// the current one and while the app is in the background. Where no film can
/// play, the still is all there is.
class ExerciseFilm extends StatefulWidget {
  const ExerciseFilm({
    super.key,
    required this.asset,
    required this.still,
    required this.plain,
    required this.tone,
  });

  final String asset;

  /// The still in its look. It is there at once and stays below the film.
  final Widget still;

  /// The file of the still, without the look.
  final ImageProvider plain;
  final ExerciseTone tone;

  @override
  State<ExerciseFilm> createState() => _ExerciseFilmState();
}

class _ExerciseFilmState extends State<ExerciseFilm>
    with WidgetsBindingObserver {
  /// Only the phones have a player.
  bool _failed = switch (defaultTargetPlatform) {
    TargetPlatform.android || TargetPlatform.iOS => false,
    _ => true,
  };

  /// Whether the film waits for a tap to start. Decided once, when the page
  /// opens.
  bool? _onTap;

  VideoPlayerController? _film;
  bool _ready = false;

  /// Whether the person wants it to stand still.
  bool _paused = false;

  /// Whether the page's route is the current one.
  bool _current = true;

  /// Whether the app is not in the background.
  bool _inFront = true;

  /// What the player was told last.
  bool _playing = false;

  /// Whether there is a film to pause or to go on with. One that starts by
  /// itself counts only once it can play.
  bool get _hasFilm => !_failed && (_ready || _onTap!);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _current = ModalRoute.of(context)?.isCurrent ?? true;
    if (_onTap == null) {
      final onTap = _onTap = _paused =
          PowerSave.on.value ||
          Motion.of(context, Motion.base) == Duration.zero;
      // The player is made while the page opens, so the film is there sooner.
      if (!onTap) _open();
    }
    _follow();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _inFront =
        state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
    _follow();
  }

  void _open() {
    if (_failed) return;
    final film = _film = VideoPlayerController.asset(
      widget.asset,
      videoPlayerOptions: VideoPlayerOptions(
        // Music of other apps goes on, and a film that repeats for ever does
        // not keep the screen awake.
        mixWithOthers: true,
        preventsDisplaySleepDuringVideoPlayback: false,
        // The background is up to [_follow]: the package's own way does not
        // go on after a phone that was locked twice.
        allowBackgroundPlayback: true,
      ),
    );
    // The package keeps the loop and the wish to play until it can follow
    // them.
    unawaited(_ask(film.setLooping(true)));
    film.addListener(_onChange);
    unawaited(_ask(film.initialize()));
  }

  void _follow() {
    final film = _film;
    final playing = !_paused && _current && _inFront;
    if (film == null || playing == _playing) return;
    _playing = playing;
    unawaited(_ask(playing ? film.play() : film.pause()));
  }

  Future<void> _ask(Future<void> answer) async {
    try {
      await answer;
    } on Object {
      _fail();
    }
  }

  void _onChange() {
    final film = _film!;
    if (film.value.hasError) return _fail();
    if (film.value.isInitialized && !_ready) setState(() => _ready = true);
  }

  /// The still stays, and nothing says that there was a film.
  void _fail() {
    if (!mounted || _failed) return;
    setState(() {
      _failed = true;
      _ready = false;
    });
    _close();
  }

  void _close() {
    final film = _film;
    _film = null;
    film?.removeListener(_onChange);
    film?.dispose().ignore();
  }

  void _toggle() {
    setState(() => _paused = !_paused);
    if (_film == null) _open();
    _follow();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final hasFilm = _hasFilm;
    final action = _paused ? l.catalogFilmPlay : l.catalogFilmPause;
    return Semantics(
      image: hasFilm ? null : true,
      button: hasFilm ? true : null,
      label: hasFilm
          ? '${l.catalogArtworkDescription}\n$action'
          : l.catalogArtworkDescription,
      onTap: hasFilm ? _toggle : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: hasFilm ? _toggle : null,
        child: Stack(
          fit: StackFit.expand,
          children: [
            widget.still,
            if (_ready)
              RepaintBoundary(
                child: ValueListenableBuilder(
                  valueListenable: ExerciseLook.loading,
                  builder: (context, loading, _) => loading
                      ? const SizedBox()
                      : ExerciseFilmPicture(
                          still: Image(
                            image: widget.plain,
                            fit: BoxFit.contain,
                            excludeFromSemantics: true,
                            errorBuilder: (_, _, _) => const SizedBox(),
                          ),
                          film: VideoPlayer(_film!),
                          tone: widget.tone,
                          accent: context.tokens.accent,
                        ),
                ),
              ),
            // In a corner: people pause to look at the position.
            if (hasFilm && _paused)
              const Positioned(
                right: 16,
                bottom: 16,
                child: AlkionIcon(
                  AlkionGlyph.play,
                  size: 24,
                  color: ExerciseLook.ink,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
