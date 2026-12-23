package dev.animusstudio.alkion

import android.app.Activity
import android.view.WindowManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Keeps the screen on while Dart asks for it (`lib/util/keep_screen_on.dart`).
 * The engine outlives each Activity, so the wanted state is kept here and set
 * on every newly attached window; a detached Activity is left alone.
 */
internal class KeepScreenOn(messenger: BinaryMessenger) {
    private var host: Activity? = null
    private var on = false

    init {
        // Channel calls arrive on the UI thread, where window flags belong.
        MethodChannel(messenger, "dev.animusstudio.alkion/keep-screen-on").setMethodCallHandler { call, result ->
            val wanted = call.arguments as? Boolean
            if (call.method == "setOn" && wanted != null) {
                on = wanted
                apply()
                result.success(null)
            } else {
                result.notImplemented()
            }
        }
    }

    fun attach(activity: Activity) {
        host = activity
        apply()
    }

    fun detach(activity: Activity) {
        if (host === activity) host = null
    }

    private fun apply() {
        val window = host?.window ?: return
        if (on) {
            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        } else {
            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
    }
}
