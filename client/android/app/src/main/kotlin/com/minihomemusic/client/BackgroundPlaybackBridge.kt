package com.minihomemusic.client

import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.lang.ref.WeakReference

/** Bridges notification / lock-screen media actions with the Flutter app. */
object BackgroundPlaybackBridge {
    private const val CHANNEL_NAME = "minihomemusic/background_playback"
    private const val TAG = "MiniHomeMusic"

    private var channel: MethodChannel? = null
    private var activity: WeakReference<MainActivity>? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    fun attach(flutterEngine: FlutterEngine, mainActivity: MainActivity) {
        val applicationContext = mainActivity.applicationContext
        activity = WeakReference(mainActivity)
        val methodChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CHANNEL_NAME,
        )
        methodChannel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "update" -> {
                        val arguments = call.arguments as? Map<*, *>
                        if (arguments == null) {
                            result.error("INVALID_ARGS", "Missing playback state", null)
                        } else {
                            PlaybackService.updateState(
                                applicationContext,
                                PlaybackNotificationState.fromMap(arguments),
                            )
                            result.success(null)
                        }
                    }
                    "stop" -> {
                        PlaybackService.stop(applicationContext)
                        result.success(null)
                    }
                    "requestNotificationPermission" -> {
                        val host = activity?.get()
                        if (host == null || host.isFinishing || host.isDestroyed) {
                            result.success("denied")
                        } else {
                            result.success(host.requestNotificationPermissionIfNeeded())
                        }
                    }
                    else -> result.notImplemented()
                }
            } catch (error: Exception) {
                Log.w(TAG, "Background playback bridge call failed: ${call.method}", error)
                result.error("PLAYBACK_BRIDGE_ERROR", error.message, null)
            }
        }
        channel = methodChannel
    }

    fun sendAction(action: String, positionSeconds: Double? = null) {
        mainHandler.post {
            val arguments = HashMap<String, Any>()
            arguments["action"] = action
            if (positionSeconds != null) arguments["position"] = positionSeconds
            channel?.invokeMethod("onAction", arguments)
        }
    }
}
