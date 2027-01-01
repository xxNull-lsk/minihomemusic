package com.minihomemusic.client

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor

class MainActivity : FlutterActivity() {
    override fun provideFlutterEngine(context: Context): FlutterEngine? {
        return PlaybackFlutterEngine.get(context)
    }

    override fun shouldDestroyEngineWithHost(): Boolean = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        BackgroundPlaybackBridge.attach(flutterEngine, this)
        ClientLogsBridge.attach(flutterEngine, applicationContext)
        LocalCoreBridge.attach(flutterEngine, applicationContext)
    }

    /**
     * Requests the Android 13+ notification permission when the UI is actually
     * visible. Returns "granted", "requested" or "denied" so Dart can warn the
     * user when notification / lock-screen controls cannot be displayed.
     */
    fun requestNotificationPermissionIfNeeded(): String {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return "granted"
        if (
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
                PackageManager.PERMISSION_GRANTED
        ) {
            lastPermissionResult = "granted"
            return "granted"
        }
        if (notificationPermissionRequested) {
            return lastPermissionResult
        }
        notificationPermissionRequested = true
        lastPermissionResult = "requested"
        requestPermissions(
            arrayOf(Manifest.permission.POST_NOTIFICATIONS),
            NOTIFICATION_PERMISSION_REQUEST,
        )
        return "requested"
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != NOTIFICATION_PERMISSION_REQUEST) return
        val granted = grantResults.isNotEmpty() &&
            grantResults[0] == PackageManager.PERMISSION_GRANTED
        lastPermissionResult = if (granted) "granted" else "denied"
        notificationPermissionRequested = true
    }

    companion object {
        private const val NOTIFICATION_PERMISSION_REQUEST = 4201

        @Volatile
        private var notificationPermissionRequested = false

        @Volatile
        private var lastPermissionResult = "denied"
    }
}

/**
 * Application-scoped FlutterEngine so playback and the Dart isolate keep
 * running if Android destroys MainActivity (for example under memory pressure
 * or after the task is removed from recents). Recreating MainActivity attaches
 * to the same engine and Dart state.
 */
private object PlaybackFlutterEngine {
    @Volatile
    private var engine: FlutterEngine? = null

    fun get(context: Context): FlutterEngine {
        engine?.let { return it }
        synchronized(this) {
            engine?.let { return it }
            val applicationContext = context.applicationContext
            val created = FlutterEngine(applicationContext)
            created.dartExecutor.executeDartEntrypoint(
                DartExecutor.DartEntrypoint.createDefault(),
            )
            engine = created
            return created
        }
    }
}
