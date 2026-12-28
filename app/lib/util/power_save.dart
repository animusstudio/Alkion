import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Whether Android's battery saver or iOS' Low Power Mode is on. It is asked at the start and each
/// time the app comes back to the front, which covers the switch in the
/// system's own panels; no permission is involved. Elsewhere, and where the
/// host does not answer, it stays off.
abstract final class PowerSave {
  static const _platform = MethodChannel('dev.animusstudio.alkion/power-save');

  static final on = ValueNotifier<bool>(false);

  static AppLifecycleListener? _listener;

  static void install() {
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS)) {
      return;
    }
    _listener ??= AppLifecycleListener(onResume: _read);
    _read();
  }

  static Future<void> _read() async {
    try {
      on.value = await _platform.invokeMethod<bool>('isOn') ?? false;
    } on PlatformException {
      on.value = false;
    } on MissingPluginException {
      on.value = false;
    }
  }
}
