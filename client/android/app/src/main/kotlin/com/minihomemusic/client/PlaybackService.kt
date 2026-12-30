package com.minihomemusic.client

import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ServiceInfo
import android.graphics.drawable.Icon
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaMetadata
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager

data class PlaybackNotificationState(
    val active: Boolean = false,
    val title: String = "",
    val artist: String = "",
    val album: String = "",
    val playing: Boolean = false,
    val preparing: Boolean = false,
    val positionSeconds: Double = 0.0,
    val durationSeconds: Double = 0.0,
    val canPrevious: Boolean = true,
    val canNext: Boolean = true,
) {
    companion object {
        fun fromMap(map: Map<*, *>): PlaybackNotificationState {
            fun bool(key: String, fallback: Boolean): Boolean =
                (map[key] as? Boolean) ?: fallback

            fun double(key: String): Double =
                (map[key] as? Number)?.toDouble() ?: 0.0

            return PlaybackNotificationState(
                active = bool("active", false),
                title = map["title"]?.toString() ?: "",
                artist = map["artist"]?.toString() ?: "",
                album = map["album"]?.toString() ?: "",
                playing = bool("playing", false),
                preparing = bool("preparing", false),
                positionSeconds = double("position"),
                durationSeconds = double("duration"),
                canPrevious = bool("can_previous", true),
                canNext = bool("can_next", true),
            )
        }
    }
}

/**
 * Foreground service that keeps audio playback and cache downloads alive while
 * the app is backgrounded or the screen is locked, and publishes Android media
 * controls through both a notification and a MediaSession.
 */
class PlaybackService : Service() {
    companion object {
        private const val CHANNEL_ID = "minihomemusic_playback"
        private const val NOTIFICATION_ID = 4201

        private const val ACTION_TOGGLE = "com.minihomemusic.client.action.TOGGLE"
        private const val ACTION_PREVIOUS = "com.minihomemusic.client.action.PREVIOUS"
        private const val ACTION_NEXT = "com.minihomemusic.client.action.NEXT"
        private const val ACTION_STOP = "com.minihomemusic.client.action.STOP"

        @Volatile
        private var instance: PlaybackService? = null

        @Volatile
        private var pendingState: PlaybackNotificationState? = null

        fun updateState(context: Context, state: PlaybackNotificationState) {
            val applicationContext = context.applicationContext
            if (!state.active) {
                pendingState = null
                val service = instance
                if (service != null) {
                    service.applyState(state)
                } else {
                    applicationContext.stopService(
                        Intent(applicationContext, PlaybackService::class.java),
                    )
                }
                return
            }
            pendingState = state
            val service = instance
            if (service != null) {
                service.applyState(state)
                return
            }
            val intent = Intent(applicationContext, PlaybackService::class.java)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                applicationContext.startForegroundService(intent)
            } else {
                applicationContext.startService(intent)
            }
        }

        fun stop(context: Context) {
            pendingState = null
            val applicationContext = context.applicationContext
            val service = instance
            if (service != null) {
                service.applyState(PlaybackNotificationState(active = false))
            } else {
                applicationContext.stopService(
                    Intent(applicationContext, PlaybackService::class.java),
                )
            }
        }
    }

    private var currentState = PlaybackNotificationState()
    private var foregroundStarted = false
    private var mediaSession: MediaSession? = null
    private var wakeLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null
    private var audioManager: AudioManager? = null
    private var audioFocusRequest: AudioFocusRequest? = null
    private var audioFocusRequested = false
    private var holdsAudioFocus = false
    private var transientFocusLoss = false
    private var noisyReceiverRegistered = false

    private val audioFocusListener = AudioManager.OnAudioFocusChangeListener { focusChange ->
        when (focusChange) {
            AudioManager.AUDIOFOCUS_LOSS -> {
                transientFocusLoss = false
                if (currentState.playing || currentState.preparing) {
                    requestPlayback(false)
                }
            }
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT,
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK -> {
                if (currentState.playing || currentState.preparing) {
                    transientFocusLoss = true
                    requestPlayback(false)
                }
            }
            AudioManager.AUDIOFOCUS_GAIN -> {
                if (transientFocusLoss) {
                    transientFocusLoss = false
                    if (currentState.active && !currentState.playing) {
                        requestPlayback(true)
                    }
                }
            }
        }
    }

    private val noisyReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent?.action != AudioManager.ACTION_AUDIO_BECOMING_NOISY) return
            if (currentState.playing || currentState.preparing) {
                requestPlayback(false)
            }
        }
    }

    override fun onCreate() {
        super.onCreate()
        instance = this
        createNotificationChannel()
        setupMediaSession()
        val pending = pendingState
        if (pending != null && pending.active) {
            applyState(pending)
        } else {
            // A stop can race with startForegroundService(). Always satisfy the
            // startForeground() contract before stopping so Android does not
            // raise ForegroundServiceDidNotStartInTimeException.
            startForegroundCompat(
                buildNotification(PlaybackNotificationState(active = true)),
            )
            foregroundStarted = true
            dismissAndStop()
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val action = intent?.action
        if (action != null) {
            if (foregroundStarted || pendingState?.active == true) {
                handleNotificationAction(action)
            }
            if (!foregroundStarted && pendingState?.active != true) {
                stopSelf(startId)
            }
            return START_NOT_STICKY
        }
        if (pendingState?.active != true) {
            stopSelf(startId)
            return START_NOT_STICKY
        }
        if (!foregroundStarted) {
            pendingState?.let { applyState(it) }
        }
        return START_NOT_STICKY
    }

    private fun handleNotificationAction(action: String) {
        when (action) {
            ACTION_TOGGLE -> requestPlayback(!currentState.playing)
            ACTION_PREVIOUS -> BackgroundPlaybackBridge.sendAction("previous")
            ACTION_NEXT -> BackgroundPlaybackBridge.sendAction("next")
            ACTION_STOP -> BackgroundPlaybackBridge.sendAction("stop")
        }
    }

    private fun requestPlayback(playing: Boolean) {
        if (!currentState.active) return
        val changed = currentState.playing != playing
        if (changed) {
            applyState(
                currentState.copy(
                    playing = playing,
                    preparing = if (playing) currentState.preparing else false,
                ),
            )
        }
        BackgroundPlaybackBridge.sendAction(if (playing) "play" else "pause")
    }

    private fun applyState(state: PlaybackNotificationState) {
        currentState = state
        if (!state.active) {
            dismissAndStop()
            return
        }
        createNotificationChannel()
        updateMediaSession(state)
        val notification = buildNotification(state)
        if (!foregroundStarted) {
            startForegroundCompat(notification)
            foregroundStarted = true
        } else {
            val manager = getSystemService(NotificationManager::class.java)
            manager.notify(NOTIFICATION_ID, notification)
        }
        val keepActive = state.playing || state.preparing
        updateWakeLock(keepActive)
        updateWifiLock(keepActive)
        updateAudioFocus(keepActive)
        updateNoisyReceiver(keepActive)
    }

    private fun startForegroundCompat(notification: Notification) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK,
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(NotificationManager::class.java)
        if (manager.getNotificationChannel(CHANNEL_ID) != null) return
        val channel = NotificationChannel(
            CHANNEL_ID,
            "播放控制",
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = "正在播放的歌曲与播放控制按钮"
            setShowBadge(false)
            setSound(null, null)
            enableVibration(false)
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
        }
        manager.createNotificationChannel(channel)
    }

    private fun setupMediaSession() {
        val session = MediaSession(this, "MiniHomeMusic")
        val attributes = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_MEDIA)
            .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
            .build()
        session.setPlaybackToLocal(attributes)
        session.setFlags(
            MediaSession.FLAG_HANDLES_MEDIA_BUTTONS or
                MediaSession.FLAG_HANDLES_TRANSPORT_CONTROLS,
        )
        session.setSessionActivity(contentPendingIntent())
        session.setCallback(
            object : MediaSession.Callback() {
                override fun onPlay() {
                    requestPlayback(true)
                }

                override fun onPause() {
                    requestPlayback(false)
                }

                override fun onStop() {
                    BackgroundPlaybackBridge.sendAction("stop")
                }

                override fun onSkipToNext() {
                    BackgroundPlaybackBridge.sendAction("next")
                }

                override fun onSkipToPrevious() {
                    BackgroundPlaybackBridge.sendAction("previous")
                }

                override fun onSeekTo(pos: Long) {
                    BackgroundPlaybackBridge.sendAction("seek", pos / 1000.0)
                }
            },
        )
        mediaSession = session
    }

    private fun updateMediaSession(state: PlaybackNotificationState) {
        val session = mediaSession ?: return
        session.isActive = true
        val durationMs = (state.durationSeconds * 1000.0).toLong().coerceAtLeast(0L)
        var positionMs = (state.positionSeconds * 1000.0).toLong().coerceAtLeast(0L)
        if (durationMs > 0L && positionMs > durationMs) positionMs = durationMs
        val playbackState = when {
            state.preparing -> PlaybackState.STATE_BUFFERING
            state.playing -> PlaybackState.STATE_PLAYING
            else -> PlaybackState.STATE_PAUSED
        }
        val speed = if (state.playing && !state.preparing) 1.0f else 0.0f
        var actions =
            PlaybackState.ACTION_PLAY or
                PlaybackState.ACTION_PAUSE or
                PlaybackState.ACTION_PLAY_PAUSE or
                PlaybackState.ACTION_SEEK_TO or
                PlaybackState.ACTION_STOP
        if (state.canNext) {
            actions = actions or PlaybackState.ACTION_SKIP_TO_NEXT
        }
        if (state.canPrevious) {
            actions = actions or PlaybackState.ACTION_SKIP_TO_PREVIOUS
        }
        session.setPlaybackState(
            PlaybackState.Builder()
                .setActions(actions)
                .setState(playbackState, positionMs, speed)
                .setBufferedPosition(positionMs)
                .build(),
        )
        val metadata = MediaMetadata.Builder()
            .putString(MediaMetadata.METADATA_KEY_TITLE, state.title)
            .putString(MediaMetadata.METADATA_KEY_ARTIST, state.artist)
            .putString(MediaMetadata.METADATA_KEY_ALBUM, state.album)
            .apply {
                if (durationMs > 0L) {
                    putLong(MediaMetadata.METADATA_KEY_DURATION, durationMs)
                }
            }
            .build()
        session.setMetadata(metadata)
    }

    private fun buildNotification(state: PlaybackNotificationState): Notification {
        val contentIntent = contentPendingIntent()
        val previousIntent = actionIntent(ACTION_PREVIOUS, 2)
        val toggleIntent = actionIntent(ACTION_TOGGLE, 3)
        val nextIntent = actionIntent(ACTION_NEXT, 4)
        val stopIntent = actionIntent(ACTION_STOP, 5)

        val statusText = when {
            state.preparing -> "正在缓存音频…"
            state.playing -> "正在播放"
            else -> "已暂停"
        }
        val contentText = if (state.artist.isNotBlank()) state.artist else statusText

        val builder = newNotificationBuilder()
            .setSmallIcon(R.drawable.ic_stat_music)
            .setContentTitle(state.title.ifBlank { "MiniHomeMusic" })
            .setContentText(contentText)
            .setSubText(statusText)
            .setContentIntent(contentIntent)
            .setDeleteIntent(stopIntent)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setCategory(Notification.CATEGORY_TRANSPORT)
            .setOngoing(state.playing || state.preparing)

        val actions = mutableListOf<Notification.Action>()
        if (state.canPrevious) {
            actions.add(
                Notification.Action.Builder(
                    Icon.createWithResource(this, android.R.drawable.ic_media_previous),
                    "上一首",
                    previousIntent,
                ).build(),
            )
        }
        actions.add(
            Notification.Action.Builder(
                Icon.createWithResource(
                    this,
                    if (state.playing) {
                        android.R.drawable.ic_media_pause
                    } else {
                        android.R.drawable.ic_media_play
                    },
                ),
                if (state.playing) "暂停" else "播放",
                toggleIntent,
            ).build(),
        )
        if (state.canNext) {
            actions.add(
                Notification.Action.Builder(
                    Icon.createWithResource(this, android.R.drawable.ic_media_next),
                    "下一首",
                    nextIntent,
                ).build(),
            )
        }
        actions.add(
            Notification.Action.Builder(
                Icon.createWithResource(
                    this,
                    android.R.drawable.ic_menu_close_clear_cancel,
                ),
                "停止",
                stopIntent,
            ).build(),
        )
        for (action in actions) {
            builder.addAction(action)
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            builder.setPriority(Notification.PRIORITY_LOW)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            builder.setForegroundServiceBehavior(
                Notification.FOREGROUND_SERVICE_IMMEDIATE,
            )
        }

        val sessionToken = mediaSession?.sessionToken
        if (sessionToken != null) {
            val compactCount = minOf(3, actions.size)
            if (compactCount > 0) {
                builder.setStyle(
                    Notification.MediaStyle()
                        .setMediaSession(sessionToken)
                        .setShowActionsInCompactView(
                            *IntArray(compactCount) { it },
                        ),
                )
            }
        }
        return builder.build()
    }

    private fun contentPendingIntent(): PendingIntent {
        val intent = Intent(this, MainActivity::class.java).apply {
            addFlags(
                Intent.FLAG_ACTIVITY_SINGLE_TOP or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP,
            )
        }
        return PendingIntent.getActivity(
            this,
            1,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or immutableFlag(),
        )
    }

    @Suppress("DEPRECATION")
    private fun newNotificationBuilder(): Notification.Builder {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            Notification.Builder(this)
        }
    }

    private fun actionIntent(action: String, requestCode: Int): PendingIntent {
        val intent = Intent(this, PlaybackService::class.java).apply {
            this.action = action
        }
        return PendingIntent.getService(
            this,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or immutableFlag(),
        )
    }

    private fun immutableFlag(): Int {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_IMMUTABLE
        } else {
            0
        }
    }

    @SuppressLint("WakelockTimeout")
    private fun updateWakeLock(keepAwake: Boolean) {
        try {
            if (keepAwake) {
                if (wakeLock == null) {
                    val powerManager =
                        getSystemService(Context.POWER_SERVICE) as PowerManager
                    wakeLock = powerManager.newWakeLock(
                        PowerManager.PARTIAL_WAKE_LOCK,
                        "MiniHomeMusic:Playback",
                    ).apply { setReferenceCounted(false) }
                }
                if (wakeLock?.isHeld != true) {
                    wakeLock?.acquire()
                }
            } else {
                if (wakeLock?.isHeld == true) {
                    wakeLock?.release()
                }
            }
        } catch (_: Exception) {
            // Playback should continue even when the wake lock is unavailable.
        }
    }

    @Suppress("DEPRECATION")
    private fun updateWifiLock(keepAwake: Boolean) {
        try {
            if (keepAwake) {
                if (wifiLock == null) {
                    val wifiManager =
                        applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
                    wifiLock = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                        wifiManager?.createWifiLock(
                            WifiManager.WIFI_MODE_FULL_HIGH_PERF,
                            "MiniHomeMusic:Playback",
                        )
                    } else {
                        wifiManager?.createWifiLock(
                            WifiManager.WIFI_MODE_FULL,
                            "MiniHomeMusic:Playback",
                        )
                    }?.apply { setReferenceCounted(false) }
                }
                if (wifiLock?.isHeld != true) {
                    wifiLock?.acquire()
                }
            } else {
                if (wifiLock?.isHeld == true) {
                    wifiLock?.release()
                }
            }
        } catch (_: Exception) {
            // Wi-Fi locks are only an optimization for background downloads.
        }
    }

    private fun updateAudioFocus(shouldHold: Boolean) {
        if (shouldHold) {
            if (!audioFocusRequested) {
                holdsAudioFocus = requestAudioFocus()
                audioFocusRequested = holdsAudioFocus
            }
        } else if (audioFocusRequested && !transientFocusLoss) {
            audioFocusRequested = false
            holdsAudioFocus = false
            abandonAudioFocus()
        }
    }

    private fun updateNoisyReceiver(register: Boolean) {
        try {
            if (register && !noisyReceiverRegistered) {
                val filter = IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    registerReceiver(noisyReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
                } else {
                    registerReceiver(noisyReceiver, filter)
                }
                noisyReceiverRegistered = true
            } else if (!register && noisyReceiverRegistered) {
                unregisterReceiver(noisyReceiver)
                noisyReceiverRegistered = false
            }
        } catch (_: Exception) {
            // Ignore receiver registration failures; audio still plays.
        }
    }

    private fun requestAudioFocus(): Boolean {
        val manager = getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return false
        audioManager = manager
        return try {
            val result = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val attributes = AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                    .build()
                val request = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
                    .setAudioAttributes(attributes)
                    .setWillPauseWhenDucked(true)
                    .setOnAudioFocusChangeListener(audioFocusListener)
                    .build()
                audioFocusRequest = request
                manager.requestAudioFocus(request)
            } else {
                @Suppress("DEPRECATION")
                manager.requestAudioFocus(
                    audioFocusListener,
                    AudioManager.STREAM_MUSIC,
                    AudioManager.AUDIOFOCUS_GAIN,
                )
            }
            result == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
        } catch (_: Exception) {
            false
        }
    }

    private fun abandonAudioFocus() {
        val manager = audioManager ?: return
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val request = audioFocusRequest
                if (request != null) {
                    manager.abandonAudioFocusRequest(request)
                }
            } else {
                @Suppress("DEPRECATION")
                manager.abandonAudioFocus(audioFocusListener)
            }
        } catch (_: Exception) {
            // Ignore focus release errors while shutting down.
        }
        audioFocusRequest = null
    }

    private fun dismissAndStop() {
        if (foregroundStarted) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                stopForeground(STOP_FOREGROUND_REMOVE)
            } else {
                @Suppress("DEPRECATION")
                stopForeground(true)
            }
            foregroundStarted = false
        }
        updateWakeLock(false)
        updateWifiLock(false)
        updateNoisyReceiver(false)
        transientFocusLoss = false
        if (audioFocusRequested) {
            audioFocusRequested = false
            holdsAudioFocus = false
            abandonAudioFocus()
        }
        mediaSession?.apply {
            isActive = false
            setPlaybackState(
                PlaybackState.Builder()
                    .setState(PlaybackState.STATE_NONE, 0L, 0f)
                    .build(),
            )
        }
        val manager = getSystemService(NotificationManager::class.java)
        manager.cancel(NOTIFICATION_ID)
        stopSelf()
    }

    override fun onDestroy() {
        updateWakeLock(false)
        updateWifiLock(false)
        updateNoisyReceiver(false)
        transientFocusLoss = false
        if (holdsAudioFocus || audioFocusRequested) {
            audioFocusRequested = false
            holdsAudioFocus = false
            abandonAudioFocus()
        }
        if (foregroundStarted) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                stopForeground(STOP_FOREGROUND_REMOVE)
            } else {
                @Suppress("DEPRECATION")
                stopForeground(true)
            }
            foregroundStarted = false
        }
        val manager = getSystemService(NotificationManager::class.java)
        manager.cancel(NOTIFICATION_ID)
        mediaSession?.release()
        mediaSession = null
        if (instance === this) instance = null
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null
}
