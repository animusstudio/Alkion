package dev.animusstudio.alkion

import android.app.Activity
import android.os.Build
import android.view.Surface
import android.view.View
import android.view.ViewGroup
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterSurfaceView
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * States the display's highest refresh rate on the Flutter surface while Dart
 * reports that the app moves, and no rate at rest (`lib/util/motion_frame_rate.dart`).
 * The embedding offers no way to state a rate, so the vote goes on the
 * surface itself. Below API 30, or without a valid surface, it does nothing.
 */
internal class MotionFrameRate(messenger: BinaryMessenger) {
    private var host: Activity? = null

    init {
        MethodChannel(messenger, "dev.animusstudio.alkion/frame-rate").setMethodCallHandler { call, result ->
            val moving = call.arguments as? Boolean
            if (call.method == "setMoving" && moving != null) {
                apply(moving)
                result.success(null)
            } else {
                result.notImplemented()
            }
        }
    }

    fun attach(activity: Activity) {
        host = activity
    }

    fun detach(activity: Activity) {
        if (host === activity) host = null
    }

    private fun apply(moving: Boolean) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return
        val activity = host ?: return
        val view = activity.findViewById<View>(FlutterActivity.FLUTTER_VIEW_ID) ?: return
        val surface = flutterSurface(view)?.holder?.surface ?: return
        if (!surface.isValid) return
        var rate = 0f
        if (moving) {
            // The fastest mode at the current resolution: a vote for another
            // resolution's rate would not be met seamlessly.
            val display = activity.display ?: return
            val current = display.mode
            rate = display.supportedModes
                .filter { it.physicalWidth == current.physicalWidth && it.physicalHeight == current.physicalHeight }
                .maxOfOrNull { it.refreshRate } ?: current.refreshRate
        }
        try {
            // The two-argument form changes the rate only where seamless.
            surface.setFrameRate(rate, Surface.FRAME_RATE_COMPATIBILITY_DEFAULT)
        } catch (_: RuntimeException) {
            // Released between the check and the call: the next surface starts
            // with no vote, which is the resting state.
        }
    }

    private fun flutterSurface(view: View): FlutterSurfaceView? {
        if (view is FlutterSurfaceView) return view
        if (view is ViewGroup) {
            for (i in 0 until view.childCount) {
                flutterSurface(view.getChildAt(i))?.let { return it }
            }
        }
        return null
    }
}
