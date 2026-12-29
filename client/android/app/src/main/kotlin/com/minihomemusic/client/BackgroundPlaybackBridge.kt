package com.minihomemusic.client

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/** Bridges notification / lock-screen media actions with the Flutter app. */
object BackgroundPlaybackBridge {
    private const val CHANNEL_NAME = "minihomemusic/background_playback"

    private var channel: MethodChannel? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    fun attach(flutterEngine: FlutterEngine, context: Context) {
        val applicationContext = context.applicationContext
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
                    else -> result.notImplemented()
                }
            } catch (error: Exception) {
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
