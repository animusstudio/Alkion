import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../theme/motion.dart';

/// Tells the Android host whether the app moves, so it can state the
/// display's highest refresh rate on the Flutter surface while it does and
/// no rate at rest.
///
/// A surface that states no rate lets the system rest the display at a low
/// rate between taps and keep it there for a short motion: a 120 ms tab
/// settle then shows half its frames or fewer.
///
/// The app moves while a pointer is down, so the display is already fast
/// when the tap's motion starts, and while a frame ends with a ticker still
/// scheduled for the next one: animation controllers, folds, scroll flings,
/// sheets, routes, settles and reveals all run on tickers. A muted ticker (a
/// hidden route) schedules nothing and does not count; timers that only
/// request a frame (the ambient canvas, the glyph skeleton, the clocks) do
/// not count either. The app rests once neither has held for [rest], so the
/// rate does not drop between two motions in a row.
///
/// One message per change of state, never one per frame.
class MotionFrameRate {
  MotionFrameRate({
    @visibleForTesting MethodChannel channel = _platform,
    @visibleForTesting this.rest = Motion.slow,
  }) : _channel = channel;

  static const _platform = MethodChannel('dev.animusstudio.alkion/frame-rate');

  /// Starts the app's instance on Android; elsewhere starts nothing and
  /// returns null.
  static MotionFrameRate? install() {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
    return MotionFrameRate()..start();
  }

  final MethodChannel _channel;

  /// How long nothing must move before the app counts as at rest.
  final Duration rest;

  final _pointers = <int>{};
  bool _started = false;
  bool _disposed = false;
  bool _moving = false;
  Timer? _rest;

  /// Whether the host was last told that the app moves.
  bool get moving => _moving;

  /// Watches frames and pointers from now on.
  void start() {
    if (_started || _disposed) return;
    _started = true;
    // A persistent callback runs after the frame's tickers, so a ticker
    // that wants another frame is already scheduled again. It cannot be
    // removed; after [dispose] it does nothing.
    SchedulerBinding.instance.addPersistentFrameCallback(_frame);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_pointer);
  }

  /// Stops watching and tells the host the app rests, if it was moving.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _rest?.cancel();
    _rest = null;
    _pointers.clear();
    if (_started) {
      GestureBinding.instance.pointerRouter.removeGlobalRoute(_pointer);
    }
    if (_moving) _send(false);
  }

  bool get _busy =>
      _pointers.isNotEmpty ||
      SchedulerBinding.instance.transientCallbackCount > 0;

  void _frame(Duration _) {
    if (!_disposed) _update();
  }

  void _pointer(PointerEvent event) {
    if (_disposed) return;
    if (event is PointerDownEvent) {
      _pointers.add(event.pointer);
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      _pointers.remove(event.pointer);
    } else {
      return;
    }
    _update();
  }

  void _update() {
    if (_busy) {
      _rest?.cancel();
      _rest = null;
      if (!_moving) _send(true);
    } else if (_moving) {
      _rest ??= Timer(rest, _rested);
    }
  }

  /// A ticker scheduled since the last frame or a pointer down since then
  /// keeps the rate: the next frame or the pointer's up looks again.
  void _rested() {
    _rest = null;
    if (_disposed || !_moving || _busy) return;
    _send(false);
  }

  void _send(bool moving) {
    _moving = moving;
    // A host without the handler (a test, an older build) changes nothing.
    unawaited(
      _channel
          .invokeMethod<void>('setMoving', moving)
          .then<void>((_) {}, onError: (Object _) {}),
    );
  }
}
