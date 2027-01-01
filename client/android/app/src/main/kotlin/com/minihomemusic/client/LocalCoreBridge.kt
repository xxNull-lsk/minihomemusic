package com.minihomemusic.client

import android.content.Context
import android.net.wifi.WifiManager
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Keeps a Wi-Fi multicast lock while the embedded local core is active so
 * Xiaomi MiIO / mDNS device discovery can receive multicast packets on Android.
 */
object LocalCoreBridge {
    private const val CHANNEL = "minihomemusic/local_core"

    @Volatile
    private var multicastLock: WifiManager.MulticastLock? = null

    fun attach(engine: FlutterEngine, context: Context) {
        val appContext = context.applicationContext
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "acquireMulticastLock" -> {
                        try {
                            val wifi = appContext.getSystemService(Context.WIFI_SERVICE)
                                as? WifiManager
                            if (wifi != null && multicastLock == null) {
                                val lock = wifi.createMulticastLock("mhm-local-core")
                                lock.setReferenceCounted(false)
                                lock.acquire()
                                multicastLock = lock
                            }
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("multicast_lock_failed", e.message, null)
                        }
                    }
                    "releaseMulticastLock" -> {
                        try {
                            multicastLock?.let { if (it.isHeld) it.release() }
                            multicastLock = null
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("multicast_unlock_failed", e.message, null)
                        }
                    }
                    "nativeLibraryPath" -> {
                        val path = java.io.File(
                            appContext.applicationInfo.nativeLibraryDir,
                            "libmhmcore.so",
                        ).absolutePath
                        result.success(path)
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
