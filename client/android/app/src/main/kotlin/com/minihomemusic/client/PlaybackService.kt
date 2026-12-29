package com.minihomemusic.client

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.drawable.Icon
import android.media.AudioAttributes
import android.media.MediaMetadata
import android.media.session.MediaSession
import android.media.session.PlaybackState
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

    override fun onCreate() {
        super.onCreate()
        instance = this
        createNotificationChannel()
        setupMediaSession()
        val pending = pendingState
        if (pending != null && pending.active) {
            applyState(pending)
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val action = intent?.action
        if (action != null) {
            handleNotificationAction(action)
        } else if (pendingState?.active != true) {
            stopSelf()
            return START_NOT_STICKY
        }
        return START_STICKY
    }

    private fun handleNotificationAction(action: String) {
        when (action) {
            ACTION_TOGGLE -> BackgroundPlaybackBridge.sendAction("toggle")
            ACTION_PREVIOUS -> BackgroundPlaybackBridge.sendAction("previous")
            ACTION_NEXT -> BackgroundPlaybackBridge.sendAction("next")
            ACTION_STOP -> BackgroundPlaybackBridge.sendAction("stop")
        }
    }

    private fun applyState(state: PlaybackNotificationState) {
        currentState = state
        if (!state.active) {
            dismissAndStop()
            return
        }
        createNotificationChannel()
        val notification = buildNotification(state)
        if (!foregroundStarted) {
            startForegroundCompat(notification)
            foregroundStarted = true
        } else {
            val manager = getSystemService(NotificationManager::class.java)
            manager.notify(NOTIFICATION_ID, notification)
        }
        updateMediaSession(state)
        updateWakeLock(state.playing || state.preparing)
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
        session.setCallback(
            object : MediaSession.Callback() {
                override fun onPlay() {
                    BackgroundPlaybackBridge.sendAction("play")
                }

                override fun onPause() {
                    BackgroundPlaybackBridge.sendAction("pause")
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
        val actions =
            PlaybackState.ACTION_PLAY or
                PlaybackState.ACTION_PAUSE or
                PlaybackState.ACTION_PLAY_PAUSE or
                PlaybackState.ACTION_SKIP_TO_NEXT or
                PlaybackState.ACTION_SKIP_TO_PREVIOUS or
                PlaybackState.ACTION_SEEK_TO or
                PlaybackState.ACTION_STOP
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
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or immutableFlag()
        val contentIntent = PendingIntent.getActivity(
            this,
            1,
            Intent(this, MainActivity::class.java).apply {
                addFlags(
                    Intent.FLAG_ACTIVITY_SINGLE_TOP or
                        Intent.FLAG_ACTIVITY_CLEAR_TOP,
                )
            },
            flags,
        )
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
            .addAction(
                Notification.Action.Builder(
                    Icon.createWithResource(this, android.R.drawable.ic_media_previous),
                    "上一首",
                    previousIntent,
                ).build(),
            )
            .addAction(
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
            .addAction(
                Notification.Action.Builder(
                    Icon.createWithResource(this, android.R.drawable.ic_media_next),
                    "下一首",
                    nextIntent,
                ).build(),
            )
            .addAction(
                Notification.Action.Builder(
                    Icon.createWithResource(
                        this,
                        android.R.drawable.ic_menu_close_clear_cancel,
                    ),
                    "停止",
                    stopIntent,
                ).build(),
            )

        val sessionToken = mediaSession?.sessionToken
        if (sessionToken != null) {
            builder.setStyle(
                Notification.MediaStyle()
                    .setMediaSession(sessionToken)
                    .setShowActionsInCompactView(0, 1, 2),
            )
        }
        return builder.build()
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
        if (keepAwake) {
            if (wakeLock == null) {
                val powerManager = getSystemService(Context.POWER_SERVICE) as PowerManager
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
        mediaSession?.release()
        mediaSession = null
        if (instance === this) instance = null
        foregroundStarted = false
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null
}
