import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../data/body_workload.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../widgets/glyph_loading.dart';
import '../widgets/settle.dart';

enum CharacterBodyStyle { male, female }

enum CharacterBodyStatus { loading, ready, unavailable, error }

/// Native controls own this controller. Drag deltas are radians; positive turns
/// right. Automatic yaw updates do not notify listeners or rebuild the parent.
class CharacterBodyController extends ChangeNotifier {
  /// Camera elevation bound in radians, in either direction (45°).
  static const maxPitch = math.pi / 4;

  double _yaw = 0;
  // Camera elevation; positive looks down from above. Never animated.
  double _pitch = 0;
  double _zoom = 1;
  Offset _pan = Offset.zero;
  // Cumulative modulo turn is independent of delayed intro-turn telemetry.
  // JS applies its difference at the current rendered angle, even when the
  // native queue replaces intermediate drag messages with the latest one.
  double _turn = 0;
  bool _paused = true;
  int _command = 0;
  int _revision = 0;
  int _retry = 0;
  Future<WorkloadMuscle?> Function(Offset, Size)? _pick;

  /// Pick the visible region at a local position in the artwork bounds.
  /// Returns null for neutral/background pixels, unavailable or stale frames.
  /// The caller owns tap/drag arbitration and selection state.
  Future<WorkloadMuscle?> pick(Offset position, Size surfaceSize) async {
    if (!position.dx.isFinite ||
        !position.dy.isFinite ||
        !surfaceSize.width.isFinite ||
        !surfaceSize.height.isFinite ||
        surfaceSize.width <= 0 ||
        surfaceSize.height <= 0 ||
        position.dx < 0 ||
        position.dy < 0 ||
        position.dx >= surfaceSize.width ||
        position.dy >= surfaceSize.height) {
      return null;
    }
    return _pick?.call(position, surfaceSize);
  }

  double get yaw => _yaw;

  /// Advances with every held view (front, back, side, reset). Callers that
  /// animate the view, like orbit inertia, stop when it changes.
  int get viewCommand => _command;

  /// Camera elevation in radians, within ±[maxPitch]. Positive looks down.
  double get pitch => _pitch;
  bool get paused => _paused;
  double get zoom => _zoom;
  Offset get pan => _pan;

  /// Screen-normalized translation is shared by rendering and retained pixels.
  /// Bounds keep at least the unzoomed viewport within reach at either extreme.
  void setViewport(double zoom, Offset pan) {
    if (!zoom.isFinite || !pan.dx.isFinite || !pan.dy.isFinite) return;
    final bounded = zoom.clamp(1.0, 3.0);
    final limit = (bounded - 1) / 2;
    final nextPan = Offset(
      pan.dx.clamp(-limit, limit),
      pan.dy.clamp(-limit, limit),
    );
    if (_zoom == bounded && _pan == nextPan) return;
    _zoom = bounded;
    _pan = nextPan;
    _paused = true;
    _revision++;
    notifyListeners();
  }

  void zoomBy(double delta) => setViewport(_zoom + delta, _pan);
  void resetView() {
    _zoom = 1;
    _pan = Offset.zero;
    front();
  }

  void front() => _hold(0);
  void back() => _hold(math.pi);

  /// A held lateral view, a quarter turn from the front.
  void side() => _hold(math.pi / 2);
  void rotateBy(double radians) => orbitBy(radians, 0);

  /// One manual orbit step: [yaw] turns as [rotateBy]; [pitch] raises the
  /// camera, clamped to ±[maxPitch]. A tilt-only step held at the bound is
  /// ignored; any finite turn, including zero, pauses as before.
  void orbitBy(double yaw, double pitch) {
    if (!yaw.isFinite || !pitch.isFinite) return;
    final nextPitch = (_pitch + pitch).clamp(-maxPitch, maxPitch);
    if (yaw == 0 && pitch != 0 && nextPitch == _pitch) return;
    _yaw = (_yaw + yaw) % (math.pi * 2);
    _turn = (_turn + yaw) % (math.pi * 2);
    _pitch = nextPitch;
    _paused = true;
    _revision++;
    notifyListeners();
  }

  void _hold(double value) {
    _yaw = value % (math.pi * 2);
    _pitch = 0;
    _turn = 0;
    _paused = true;
    _command++;
    _revision++;
    notifyListeners();
  }

  void resume() {
    _paused = false;
    _revision++;
    // Do not reset the WebView's most recent automatic yaw.
    notifyListeners();
  }

  void pause() {
    _paused = true;
    _revision++;
    notifyListeners();
  }

  void retry() {
    _retry++;
    _revision++;
    notifyListeners();
  }

  /// Internal bridge acknowledgment, exposed for controller regression checks.
  @visibleForTesting
  void acknowledgeRenderedYaw({
    required double yaw,
    required Object? command,
    required Object? turn,
    required Object? revision,
  }) {
    if (yaw.isFinite &&
        yaw >= 0 &&
        yaw < math.pi * 2 &&
        revision == _revision &&
        command == _command &&
        turn == _turn) {
      _yaw = yaw;
    }
  }
}

/// An artwork surface only. Callers supply bounded sizing, native controls,
/// localized fallback/counts and horizontal GestureDetector drag arbitration.
/// [visible] MUST include pager, route, sheet and viewport visibility. App
/// lifecycle is additionally observed here and in the native hosts.
class CharacterBody extends StatefulWidget {
  @visibleForTesting
  static bool debugForceAndroid = false;

  @visibleForTesting
  static bool debugForceIos = false;

  const CharacterBody({
    super.key,
    required this.style,
    required this.scores,
    required this.neutral,
    required this.accent,
    required this.background,
    required this.brightness,
    required this.visible,
    required this.reducedMotion,
    required this.compact,
    required this.controller,
    this.pickingEnabled = false,
    this.selectedRegion,
    this.onStatus,
    this.onIntroStarted,
    this.fallback,
  });

  final CharacterBodyStyle style;
  final Map<WorkloadMuscle, double> scores;
  final Color neutral;
  final Color accent;
  final Color background;
  final Brightness brightness;
  final bool visible;
  final bool reducedMotion;
  final bool compact;
  final CharacterBodyController controller;
  final bool pickingEnabled;
  final WorkloadMuscle? selectedRegion;
  final ValueChanged<CharacterBodyStatus>? onStatus;

  /// Called once per mount, when the renderer reports that the intro turn is
  /// running. A mount that never draws its intro never calls it.
  final VoidCallback? onIntroStarted;
  final Widget? fallback;

  @override
  State<CharacterBody> createState() => _CharacterBodyState();
}

/// Bridge protocol shared by display, status and pick messages. Version 5 adds
/// the view's camera `pitch`; every side rejects other versions.
const _protocol = 5;

class _CharacterPick {
  _CharacterPick(
    this.position,
    this.size,
    this.serial,
    this.generation,
    this.rendered,
    this.channel,
  );
  final Offset position;
  final Size size;
  final int serial;
  final int generation;
  final Map<String, int> rendered;
  final MethodChannel channel;
  final result = Completer<WorkloadMuscle?>();
}

class _CharacterBodyState extends State<CharacterBody>
    with WidgetsBindingObserver {
  MethodChannel? _channel;
  CharacterBodyStatus _status = CharacterBodyStatus.loading;
  bool _resumed = true;
  // Display pipelining: the latest state goes out at most once per frame,
  // without awaiting earlier acknowledgements, and at most [_maxInFlight]
  // unacknowledged messages per channel (native replaces them latest-wins).
  static const _maxInFlight = 2;
  bool _pending = false;
  bool _frameFlush = false;
  bool _immediateFlush = false;
  int _inFlight = 0;
  int _channelGeneration = 0;
  int _retryGeneration = 0;
  int _generation = 0;
  int _requestId = 0;
  int _pickSerial = 0;
  Map<String, int>? _rendered;
  Size? _size;
  bool _picking = false;
  bool _introReported = false;
  _CharacterPick? _queuedPick;

  /// The shell's tab settle ([SettleScope]): while it moves, a shown body's
  /// display message waits, and the latest state leaves once it stops.
  SettleClock? _settle;
  bool _settleHeld = false;

  void _invalidatePick() {
    _generation++;
    _pickSerial++;
    _rendered = null;
    _queuedPick?.result.complete(null);
    _queuedPick = null;
  }

  Future<WorkloadMuscle?> _pick(Offset position, Size size) async {
    final channel = _channel;
    final rendered = _rendered;
    if (!mounted ||
        !widget.pickingEnabled ||
        !widget.visible ||
        !_resumed ||
        !widget.controller.paused ||
        _status != CharacterBodyStatus.ready ||
        channel == null ||
        rendered == null ||
        _size != size) {
      return null;
    }
    final operation = _CharacterPick(
      position,
      size,
      ++_pickSerial,
      _generation,
      rendered,
      channel,
    );
    _queuedPick?.result.complete(null);
    _queuedPick = operation;
    unawaited(_drainPicks());
    return operation.result.future;
  }

  Future<void> _drainPicks() async {
    if (_picking) return;
    _picking = true;
    try {
      while (_queuedPick != null && mounted) {
        final operation = _queuedPick!;
        _queuedPick = null;
        operation.result.complete(await _performPick(operation));
      }
    } finally {
      _picking = false;
    }
  }

  Future<WorkloadMuscle?> _performPick(_CharacterPick operation) async {
    final channel = operation.channel;
    final rendered = operation.rendered;
    final serial = operation.serial;
    final generation = operation.generation;
    if (generation != _generation ||
        serial != _pickSerial ||
        rendered.entries.any((e) => _rendered?[e.key] != e.value)) {
      return null;
    }
    final request = <String, Object>{
      'version': _protocol,
      'id': ++_requestId,
      ...rendered,
      'x': operation.position.dx / operation.size.width,
      'y': operation.position.dy / operation.size.height,
    };
    try {
      final result = await channel
          .invokeMethod<Object?>('pick', request)
          .timeout(const Duration(seconds: 2));
      if (!mounted ||
          serial != _pickSerial ||
          generation != _generation ||
          channel != _channel ||
          result is! Map ||
          result['id'] != request['id'] ||
          rendered.entries.any((e) => result[e.key] != e.value) ||
          _rendered?.entries.any((e) => rendered[e.key] != e.value) != false) {
        return null;
      }
      for (final region in WorkloadMuscle.values) {
        if (region.name == result['region']) return region;
      }
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    } on TimeoutException {
      return null;
    }
    return null;
  }

  bool get _android => Platform.isAndroid || CharacterBody.debugForceAndroid;
  bool get _ios => Platform.isIOS || CharacterBody.debugForceIos;
  bool get _supported => !kIsWeb && (_android || _ios);

  static const _viewType = 'dev.animusstudio.alkion/character-body';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _resumed =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    _retryGeneration = widget.controller._retry;
    widget.controller.addListener(_controllerChanged);
    widget.controller._pick = _pick;
    if (!_supported) {
      _status = CharacterBodyStatus.unavailable;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onStatus?.call(_status);
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final settle = SettleScope.maybeOf(context);
    if (identical(settle, _settle)) return;
    _settle?.removeListener(_settleChanged);
    _settle = settle?..addListener(_settleChanged);
    _settleChanged();
  }

  /// The clock notifies in every frame of a settle; only its end releases.
  void _settleChanged() {
    if (!_settleHeld || (_settle?.moving ?? false)) return;
    _settleHeld = false;
    if (_pending && mounted) _scheduleFlush();
  }

  @override
  void didUpdateWidget(CharacterBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_controllerChanged);
      oldWidget.controller._pick = null;
      widget.controller.addListener(_controllerChanged);
      widget.controller._pick = _pick;
    }
    _invalidatePick();
    _send();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _invalidatePick();
    _resumed = state == AppLifecycleState.resumed;
    _send();
  }

  void _controllerChanged() {
    _invalidatePick();
    if (_supported && widget.controller._retry != _retryGeneration) {
      // Recreate the native view too: retry recovers a lost WebView process,
      // not just a lost WebGL context. Counts and caller state stay native.
      _channel?.setMethodCallHandler(null);
      _channel = null;
      _resetSends();
      setState(() {
        _retryGeneration = widget.controller._retry;
        _status = CharacterBodyStatus.loading;
      });
      widget.onStatus?.call(CharacterBodyStatus.loading);
    }
    _send();
  }

  List<int> _rgb(Color color) => [
    (color.r * 255).round(),
    (color.g * 255).round(),
    (color.b * 255).round(),
  ];

  Map<String, Object> _display() => {
    'version': _protocol,
    'style': widget.style.name,
    'scores': {
      for (final muscle in WorkloadMuscle.values)
        muscle.name: _score(widget.scores[muscle]),
    },
    'neutral': _rgb(widget.neutral),
    'accent': _rgb(widget.accent),
    'background': _rgb(widget.background),
    'theme': widget.brightness.name,
    'visible': widget.visible && _resumed,
    'reduced': widget.reducedMotion,
    'compact': widget.compact,
    'paused': widget.controller.paused,
    'yaw': widget.controller.yaw,
    'turn': widget.controller._turn,
    'command': widget.controller._command,
    'revision': widget.controller._revision,
    'retry': widget.controller._retry,
    'view': {
      'zoom': widget.controller.zoom,
      'x': widget.controller.pan.dx,
      'y': widget.controller.pan.dy,
      'pitch': widget.controller.pitch,
    },
    if (widget.pickingEnabled)
      'interaction': {
        'enabled': true,
        'selected': widget.selectedRegion?.name,
        'generation': _generation,
      },
  };

  double _score(double? value) =>
      value != null && value.isFinite ? value.clamp(0.0, 1.0) : 0.0;

  // Coalesce rebuild/drag updates; never queue an unbounded stream of JS work.
  void _send() {
    _pending = true;
    if (_channel == null || !mounted) return;
    _scheduleFlush();
  }

  void _scheduleFlush() {
    if (_inFlight >= _maxInFlight) return;
    if (!_resumed || !widget.visible) {
      // Hidden or backgrounded surfaces may get no frames: deliver now, even
      // with a frame flush pending, so a pause or hide always arrives.
      if (_immediateFlush) return;
      _immediateFlush = true;
      scheduleMicrotask(() {
        _immediateFlush = false;
        _flush();
      });
      return;
    }
    if (_frameFlush) return;
    _frameFlush = true;
    // After this frame's input, animation and build, so a gesture or inertia
    // step applied in the frame leaves in the same frame.
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _frameFlush = false;
      _flush();
    });
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  void _flush() {
    final channel = _channel;
    if (!_pending || channel == null || !mounted || _inFlight >= _maxInFlight) {
      return;
    }
    // The native update costs the frames of a tab settle, so it waits for
    // the settle's end. A hidden or backgrounded body may get no frames:
    // its message never waits.
    if (_resumed && widget.visible && (_settle?.moving ?? false)) {
      _settleHeld = true;
      return;
    }
    _pending = false;
    _inFlight++;
    final generation = _channelGeneration;
    channel
        .invokeMethod<void>('display', _display())
        .then<void>(
          (_) {},
          onError: (Object error) {
            if (!mounted || generation != _channelGeneration) return;
            if (error is MissingPluginException) {
              _setStatus(CharacterBodyStatus.unavailable);
            } else {
              _setStatus(CharacterBodyStatus.error);
            }
          },
        )
        .whenComplete(() {
          // A replaced channel's late acknowledgements free nothing new.
          if (generation != _channelGeneration) return;
          _inFlight--;
          if (_pending && mounted) _scheduleFlush();
        });
  }

  void _resetSends() {
    _channelGeneration++;
    _inFlight = 0;
  }

  void _setStatus(CharacterBodyStatus status) {
    if (!mounted || status == _status) return;
    if (status != CharacterBodyStatus.ready) {
      _rendered = null;
      _pickSerial++;
    }
    setState(() => _status = status);
    widget.onStatus?.call(status);
  }

  void _created(int id) {
    if (!mounted) return;
    _invalidatePick();
    _resetSends();
    _channel = MethodChannel('$_viewType/$id');
    _channel!.setMethodCallHandler((call) async {
      if (!mounted || call.method != 'status' || call.arguments is! Map) return;
      final event = call.arguments as Map;
      if (event['version'] != _protocol) return;
      if (widget.pickingEnabled && event['generation'] == _generation) {
        const keys = ['generation', 'frame', 'load', 'layout'];
        if (keys.every(
          (key) => event[key] is int && (event[key] as int) >= 0,
        )) {
          _rendered = {for (final key in keys) key: event[key] as int};
        }
      }
      if (event['intro'] == true && !_introReported) {
        _introReported = true;
        widget.onIntroStarted?.call();
      }
      final yaw = event['yaw'];
      if (yaw is num) {
        // Acknowledgments belong to the exact absolute anchor and cumulative
        // turn. A delayed intro report cannot overwrite a newer gesture.
        widget.controller.acknowledgeRenderedYaw(
          yaw: yaw.toDouble(),
          command: event['command'],
          turn: event['turn'],
          revision: event['revision'],
        );
      }
      for (final status in CharacterBodyStatus.values) {
        if (status.name == event['status']) _setStatus(status);
      }
    });
    _send();
  }

  /// [faint] is as good as unseen, but still painted: at 0 it would not be.
  Widget _figure(
    BuildContext context, {
    required Widget view,
    bool faint = false,
  }) => ExcludeSemantics(
    child: IgnorePointer(
      child: AnimatedOpacity(
        opacity: switch (_status) {
          CharacterBodyStatus.error || CharacterBodyStatus.unavailable => .65,
          _ => faint ? .02 : 1,
        },
        duration: widget.reducedMotion
            ? Duration.zero
            : Motion.of(context, Motion.base),
        curve: Motion.bodyFadeCurve,
        child: view,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final size = constraints.biggest;
      if (_size != size) {
        _size = size;
        _invalidatePick();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _send();
        });
      }
      return Stack(
        fit: StackFit.expand,
        children: [
          // The native view is see-through: on the page the waves show behind
          // the figure, any other surface needs its own colour there.
          if (_supported)
            ColoredBox(
              color: widget.background == context.tokens.bg
                  ? Colors.transparent
                  : widget.background,
            ),
          // iOS draws the figure's page only while its view is on screen, and
          // the reveal leaves out what it covers. So there the view lies
          // below it and fades in under the skeleton once it is ready.
          if (_supported && !_android)
            _figure(
              context,
              faint: _status == CharacterBodyStatus.loading,
              view: UiKitView(
                key: ValueKey(_retryGeneration),
                viewType: _viewType,
                onPlatformViewCreated: _created,
                layoutDirection: TextDirection.ltr,
              ),
            ),
          if (_supported)
            // The native view has no fill of its own. It loads hidden behind
            // a feathered glyph box over the whole canvas, which then
            // dissolves away; hybrid composition keeps this Flutter overlay
            // above the platform view.
            GlyphReveal(
              loading: _status == CharacterBodyStatus.loading,
              shape: GlyphRevealShape.wave,
              highlight: widget.neutral,
              // The key predates the plain box; other tests find it by name.
              skeleton: GlyphSkeleton.box(
                key: const Key('character-body-loading-silhouette'),
                active: widget.visible && !widget.reducedMotion,
                ink: widget.neutral.withValues(alpha: .7),
                highlight: widget.neutral,
              ),
              child: _android
                  ? _figure(
                      context,
                      view: AndroidView(
                        key: ValueKey(_retryGeneration),
                        viewType: _viewType,
                        onPlatformViewCreated: _created,
                        layoutDirection: TextDirection.ltr,
                      ),
                    )
                  : const SizedBox.expand(),
            ),
          // The skeleton shows loading; the caller's label is spoken only.
          if (_status == CharacterBodyStatus.loading && widget.fallback != null)
            Positioned(
              bottom: 8,
              left: 0,
              right: 0,
              child: Opacity(
                opacity: 0,
                alwaysIncludeSemantics: true,
                child: widget.fallback!,
              ),
            ),
          if (_status != CharacterBodyStatus.loading &&
              _status != CharacterBodyStatus.ready &&
              widget.fallback != null)
            widget.fallback!,
        ],
      );
    },
  );

  @override
  void dispose() {
    _settle?.removeListener(_settleChanged);
    _settle = null;
    _invalidatePick();
    widget.controller._pick = null;
    widget.controller.removeListener(_controllerChanged);
    WidgetsBinding.instance.removeObserver(this);
    _channel?.setMethodCallHandler(null);
    _channel = null;
    _resetSends();
    super.dispose();
  }
}
