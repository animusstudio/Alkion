import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Tells the Android or iOS host whether to keep the screen on: it asks
/// [_wanted] each time [_changes] notifies and sends only a change. [dispose]
/// turns it off. Elsewhere, and where the host does not answer, nothing
/// happens.
class KeepScreenOn {
  KeepScreenOn(this._changes, this._wanted) {
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS)) {
      return;
    }
    _changes.addListener(_update);
    _update();
  }

  static const _platform = MethodChannel(
    'dev.animusstudio.alkion/keep-screen-on',
  );

  final Listenable _changes;
  final bool Function() _wanted;

  /// What the host was last told; it starts off.
  bool _on = false;

  void _update() => _send(_wanted());

  void _send(bool on) {
    if (on == _on) return;
    _on = on;
    unawaited(_invoke(on));
  }

  Future<void> _invoke(bool on) async {
    try {
      await _platform.invokeMethod<void>('setOn', on);
    } on PlatformException {
      // The screen then keeps the system's own timeout.
    } on MissingPluginException {
      // A host without the handler.
    }
  }

  void dispose() {
    _changes.removeListener(_update);
    _send(false);
  }
}
