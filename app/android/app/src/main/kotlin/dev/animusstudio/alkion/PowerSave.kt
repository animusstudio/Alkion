package dev.animusstudio.alkion

import android.content.Context
import android.os.PowerManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Tells Dart whether battery saver is on (`lib/util/power_save.dart`). */
internal class PowerSave(context: Context, messenger: BinaryMessenger) {
    init {
        val power = context.getSystemService(Context.POWER_SERVICE) as? PowerManager
        MethodChannel(messenger, "dev.animusstudio.alkion/power-save").setMethodCallHandler { call, result ->
            if (call.method == "isOn") {
                result.success(power?.isPowerSaveMode ?: false)
            } else {
                result.notImplemented()
            }
        }
    }
}
