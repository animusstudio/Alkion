import 'package:flutter/material.dart';

import '../theme/motion.dart';
import 'alkion_brand.dart';

/// Decorative, one-shot first-use opening. It draws nothing of its own: the
/// page's [AlkionEntryArm] plays the character frames where it stands, and
/// each [AlkionEntryReveal] fades in after them, so the arm and the name never
/// move. The page stays mounted, so auth/picker callbacks and local-step
/// navigation cannot replay the opening.
class AlkionEntryOpening extends StatefulWidget {
  const AlkionEntryOpening({
    super.key,
    required this.enabled,
    required this.child,
  });

  final bool enabled;
  final Widget child;

  @override
  State<AlkionEntryOpening> createState() => _AlkionEntryOpeningState();
}

class _AlkionEntryOpeningState extends State<AlkionEntryOpening>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _controller;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final intro = Motion.of(context, Motion.entryIntro);
    final handoff = Motion.of(context, Motion.base);
    _controller.duration = intro + handoff;
    if (!widget.enabled || intro == Duration.zero) {
      _controller.value = 1;
      _started = true;
    } else if (!_started) {
      _started = true;
      // Four 640px-wide frames at most; no runtime SVG or unbounded decode.
      for (var i = 0; i < 4; i++) {
        precacheImage(AssetImage(AlkionArm.assetFor(i)), context);
      }
      _controller.forward();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_controller.isCompleted) return;
    if (state == AppLifecycleState.resumed) {
      _controller.forward();
    } else {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _OpeningScope(
    progress: _controller,
    child: AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        final playing = _controller.value < 1;
        return Stack(
          fit: StackFit.expand,
          children: [
            ExcludeSemantics(
              excluding: playing,
              child: ExcludeFocus(
                excluding: playing,
                child: IgnorePointer(ignoring: playing, child: child),
              ),
            ),
            if (playing)
              Semantics(
                label: 'Alkion, by Animus',
                onTap: _skip,
                child: GestureDetector(
                  key: const Key('first-entry-opening'),
                  behavior: HitTestBehavior.opaque,
                  onTap: _skip,
                ),
              ),
          ],
        );
      },
    ),
  );

  void _skip() => _controller.value = 1;
}

/// The opening's progress for the parts of the page that take part in it.
class _OpeningScope extends InheritedWidget {
  const _OpeningScope({required this.progress, required super.child});

  /// From 0 to 1 over [Motion.entryIntro] and then [Motion.base].
  final Animation<double> progress;

  static Animation<double> of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_OpeningScope>()?.progress ??
      kAlwaysCompleteAnimation;

  @override
  bool updateShouldNotify(_OpeningScope oldWidget) =>
      progress != oldWidget.progress;
}

/// The page's arm: the opening's sparse character frames while it plays, the
/// finished arm otherwise.
class AlkionEntryArm extends StatelessWidget {
  const AlkionEntryArm({super.key, required this.width});
  final double width;

  @override
  Widget build(BuildContext context) {
    final progress = _OpeningScope.of(context);
    return AnimatedBuilder(
      animation: progress,
      builder: (context, _) {
        final total = (Motion.entryIntro + Motion.base).inMilliseconds;
        final elapsed = (progress.value * total).round();
        // Three steps to the finished arm, which then stays.
        final step = Motion.entryIntro.inMilliseconds ~/ 3;
        return AlkionArm(frame: (elapsed ~/ step).clamp(0, 3), width: width);
      },
    );
  }
}

/// What the page shows only once the opening's arm is finished.
class AlkionEntryReveal extends StatelessWidget {
  const AlkionEntryReveal({super.key, required this.child});
  final Widget child;

  static final _fade = CurveTween(curve: Motion.entryRevealCurve);

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: _OpeningScope.of(context).drive(_fade),
    child: child,
  );
}
