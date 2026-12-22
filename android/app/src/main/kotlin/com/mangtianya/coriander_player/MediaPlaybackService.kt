package com.mangtianya.coriander_player

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaMetadata
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import io.flutter.plugin.common.MethodChannel

/// 安卓媒体会话 + 前台播放服务：
/// - 向系统注册 MediaSession，提供锁屏 / 通知栏 / 蓝牙耳机等媒体控制；
/// - 通过前台服务（mediaPlayback）保持后台播放不被轻易回收；
/// - 播放期间持有唤醒锁并申请音频焦点，保证熄屏 / 被其他应用抢占后仍能正常播放；
/// - 媒体按键事件通过 MethodChannel 回调 Dart 侧控制 BASS 播放。
class MediaPlaybackService : Service() {
    companion object {
        private const val CHANNEL_ID = "coriander_playback"
        private const val NOTIFICATION_ID = 1001
        private const val ACTION_UPDATE = "com.mangtianya.coriander_player.action.UPDATE"
        private const val ACTION_PREV = "com.mangtianya.coriander_player.action.PREV"
        private const val ACTION_TOGGLE = "com.mangtianya.coriander_player.action.TOGGLE"
        private const val ACTION_NEXT = "com.mangtianya.coriander_player.action.NEXT"
        private const val ACTION_STOP = "com.mangtianya.coriander_player.action.STOP"

        private var channel: MethodChannel? = null
        private var session: MediaSession? = null
        private var running = false

        private var hasTrack = false
        private var isPlaying = false
        private var positionMs = 0L
        private var durationMs = 0L
        private var title = ""
        private var artist = ""
        private var album = ""
        private var artwork: Bitmap? = null

        // 音频焦点与唤醒锁：后台 / 熄屏播放的关键
        private var audioFocusRequest: AudioFocusRequest? = null
        private var hasAudioFocus = false
        private var pausedByFocusLoss = false

        // 本次暂停是否由焦点丢失（LOSS_TRANSIENT）触发、且 Dart 侧尚未回传暂停状态。
        // 用于区分「焦点丢失被动暂停」与「用户主动暂停」：后者不应在 GAIN 时自动恢复播放。
        private var focusPausePending = false
        private var wakeLock: PowerManager.WakeLock? = null
        private var focusListener: AudioManager.OnAudioFocusChangeListener? = null

        // 耳机拔出 / 蓝牙音频断开监听：收到 ACTION_AUDIO_BECOMING_NOISY 时立即暂停，
        // 避免声音突然从扬声器外放。
        private var noisyReceiver: BroadcastReceiver? = null

        // 通知内容缓存：进度更新不需要每秒重建通知（进度由 MediaSession PlaybackState 提供）
        private var lastNotifiedPlaying: Boolean? = null
        private var lastNotifiedTitle = ""
        private var lastNotifiedArtist = ""
        private var lastNotifiedAlbum = ""
        private var batteryOptPromptChecked = false

        // 通知合并：切歌时元数据 / 清空封面 / 新封面几乎同时到达，合并到下一帧只重建一次通知
        private val mainHandler = Handler(Looper.getMainLooper())
        private var pendingNotifyContext: Context? = null
        private val notifyRunnable = Runnable {
            val app = pendingNotifyContext
            pendingNotifyContext = null
            if (app != null && hasTrack) notifyNotification(app)
        }

        fun attach(context: Context, ch: MethodChannel?) {
            channel = ch
            if (ch != null && hasTrack) {
                ensureSession(context.applicationContext)
            }
        }

        /// 更新当前曲目元数据（标题、艺术家、专辑、时长）
        fun updateMetadata(
            context: Context,
            title: String,
            artist: String,
            album: String,
            durationMs: Long
        ) {
            val app = context.applicationContext
            this.title = title
            this.artist = artist
            this.album = album
            this.durationMs = durationMs
            hasTrack = title.isNotEmpty()
            val s = ensureSession(app)
            s.isActive = hasTrack
            s.setMetadata(buildMetadata())
            s.setPlaybackState(buildPlaybackState())
            if (hasTrack) {
                if (running) scheduleNotify(app) else startPlaybackService(app)
            } else {
                stopPlaybackService(app)
            }
        }

        /// 更新当前曲目封面（供系统媒体卡片 / 锁屏 / 通知栏大图显示），bytes 为 null 表示清除
        fun updateArtwork(context: Context, bytes: ByteArray?) {
            val app = context.applicationContext
            artwork = if (bytes != null && bytes.isNotEmpty()) {
                try {
                    BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
                } catch (e: Throwable) {
                    android.util.Log.w("CorianderPlayer", "decode artwork failed: ${e.message}")
                    null
                }
            } else {
                null
            }
            val s = ensureSession(app)
            s.setMetadata(buildMetadata())
            if (hasTrack && running) scheduleNotify(app)
        }

        /// 更新播放状态与进度
        fun updateState(
            context: Context,
            playing: Boolean,
            positionMs: Long,
            durationMs: Long
        ) {
            val app = context.applicationContext
            this.positionMs = positionMs
            if (durationMs > 0) this.durationMs = durationMs
            this.isPlaying = playing
            val s = ensureSession(app)
            s.setPlaybackState(buildPlaybackState())
            if (!hasTrack) {
                stopPlaybackService(app)
                return
            }
            if (playing) {
                pausedByFocusLoss = false
                focusPausePending = false
                acquireWakeLock(app)
                requestAudioFocus(app)
                maybeRequestIgnoreBatteryOptimizations(app)
            } else {
                releaseWakeLock()
                // 只有「因焦点暂时丢失而被动暂停」才保留焦点请求，等待 GAIN 后自动恢复；
                // 用户主动暂停（或其它原因暂停）则彻底清除标记并放弃焦点，
                // 否则稍后收到 AUDIOFOCUS_GAIN 会自动重新播放，表现为「UI 暂停但仍有声音」。
                val pausedForFocusLoss = pausedByFocusLoss && focusPausePending
                focusPausePending = false
                if (!pausedForFocusLoss) {
                    pausedByFocusLoss = false
                    abandonAudioFocus(app)
                }
            }
            if (running) {
                if (notificationNeedsUpdate()) scheduleNotify(app)
            } else {
                startPlaybackService(app)
            }
        }

        /// 清空播放信息并停止前台服务
        fun clear(context: Context) {
            val app = context.applicationContext
            hasTrack = false
            isPlaying = false
            title = ""
            artist = ""
            album = ""
            positionMs = 0L
            durationMs = 0L
            artwork = null
            pausedByFocusLoss = false
            focusPausePending = false
            duckedByFocus = false
            if (remoteVolumeActive) {
                remoteVolumeActive = false
                remoteVolumeProvider = null
                session?.setPlaybackToLocal(audioAttributes())
            }
            mainHandler.removeCallbacks(notifyRunnable)
            pendingNotifyContext = null
            releaseWakeLock()
            abandonAudioFocus(app)
            session?.setPlaybackState(buildPlaybackState())
            session?.setMetadata(null)
            session?.isActive = false
            stopPlaybackService(app)
        }

        private fun startPlaybackService(app: Context) {
            try {
                val intent = Intent(app, MediaPlaybackService::class.java)
                    .setAction(ACTION_UPDATE)
                if (Build.VERSION.SDK_INT >= 26) {
                    app.startForegroundService(intent)
                } else {
                    app.startService(intent)
                }
            } catch (e: Throwable) {
                android.util.Log.w("CorianderPlayer", "start playback service failed: ${e.message}")
            }
        }

        private fun stopPlaybackService(app: Context) {
            try {
                app.stopService(Intent(app, MediaPlaybackService::class.java))
            } catch (_: Throwable) {
            }
        }

        private fun scheduleNotify(app: Context) {
            pendingNotifyContext = app
            mainHandler.removeCallbacks(notifyRunnable)
            mainHandler.postDelayed(notifyRunnable, 16L)
        }

        private fun notifyNotification(app: Context) {
            try {
                val nm = app.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                nm.notify(NOTIFICATION_ID, buildNotification(app))
                markNotified()
            } catch (e: Throwable) {
                android.util.Log.w("CorianderPlayer", "notify playback failed: ${e.message}")
            }
        }

        private fun markNotified() {
            lastNotifiedPlaying = isPlaying
            lastNotifiedTitle = title
            lastNotifiedArtist = artist
            lastNotifiedAlbum = album
        }

        private fun notificationNeedsUpdate(): Boolean {
            return lastNotifiedPlaying != isPlaying ||
                lastNotifiedTitle != title ||
                lastNotifiedArtist != artist ||
                lastNotifiedAlbum != album
        }

        private fun audioAttributes(): AudioAttributes {
            return AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                .build()
        }

        private var duckedByFocus: Boolean = false
        private var remoteVolumeProvider: android.media.VolumeProvider? = null
        private var remoteVolumeActive: Boolean = false

        /// USB 独占硬件音量模式下切换到远程音量控制，使锁屏/后台按机身音量键
        /// 仍可直接步进调节 DAC 硬件音量（无需依赖闲置的 STREAM_MUSIC）。
        fun setRemoteVolumeMode(context: Context, remote: Boolean, fraction: Double) {
            val s = session ?: if (remote) ensureSession(context.applicationContext) else return
            val clamped = fraction.coerceIn(0.0, 1.0)
            val volInt = kotlin.math.round(clamped * 100.0).toInt().coerceIn(0, 100)
            if (remote) {
                val existing = remoteVolumeProvider
                if (remoteVolumeActive && existing != null) {
                    if (existing.currentVolume != volInt) {
                        existing.currentVolume = volInt
                    }
                    return
                }
                val provider = object : android.media.VolumeProvider(
                    android.media.VolumeProvider.VOLUME_CONTROL_ABSOLUTE,
                    100,
                    volInt
                ) {
                    override fun onSetVolumeTo(volume: Int) {
                        val v = volume.coerceIn(0, 100)
                        currentVolume = v
                        mainHandler.post {
                            channel?.invokeMethod(
                                "mediaAction",
                                mapOf("action" to "setVolume", "fraction" to v / 100.0)
                            )
                        }
                    }

                    override fun onAdjustVolume(direction: Int) {
                        val step = when {
                            direction > 0 -> 5
                            direction < 0 -> -5
                            else -> 0
                        }
                        if (step == 0) return
                        val next = (currentVolume + step).coerceIn(0, 100)
                        currentVolume = next
                        mainHandler.post {
                            channel?.invokeMethod(
                                "mediaAction",
                                mapOf("action" to "setVolume", "fraction" to next / 100.0)
                            )
                        }
                    }
                }
                remoteVolumeProvider = provider
                remoteVolumeActive = true
                s.setPlaybackToRemote(provider)
            } else if (remoteVolumeActive) {
                remoteVolumeActive = false
                remoteVolumeProvider = null
                s.setPlaybackToLocal(audioAttributes())
            }
        }

        private fun ensureFocusListener(): AudioManager.OnAudioFocusChangeListener {
            focusListener?.let { return it }
            val listener = object : AudioManager.OnAudioFocusChangeListener {
                override fun onAudioFocusChange(focusChange: Int) {
                    when (focusChange) {
                        AudioManager.AUDIOFOCUS_GAIN -> {
                            hasAudioFocus = true
                            if (duckedByFocus) {
                                duckedByFocus = false
                                sendAction("unduck")
                            }
                            if (pausedByFocusLoss) {
                                pausedByFocusLoss = false
                                focusPausePending = false
                                sendAction("play")
                            }
                        }
                        AudioManager.AUDIOFOCUS_LOSS -> {
                            hasAudioFocus = false
                            duckedByFocus = false
                            pausedByFocusLoss = false
                            focusPausePending = false
                            sendAction("unduck")
                            sendAction("pause")
                        }
                        AudioManager.AUDIOFOCUS_LOSS_TRANSIENT -> {
                            hasAudioFocus = false
                            if (isPlaying) {
                                pausedByFocusLoss = true
                                focusPausePending = true
                                sendAction("pause")
                            }
                        }
                        AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK -> {
                            // 通知音等短暂提示只要求降低音量：共享输出由系统 AudioFlinger 处理，
                            // USB 独占输出绕过了系统音频栈，通知 Dart 侧临时叠加 duck 增益。
                            duckedByFocus = true
                            sendAction("duck")
                        }
                    }
                }
            }
            focusListener = listener
            return listener
        }

        /// 申请音频焦点：Android 12+ 不申请焦点的应用在后台可能被系统静音 / 暂停。
        private fun requestAudioFocus(app: Context) {
            if (hasAudioFocus) return
            val am = app.getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return
            val listener = ensureFocusListener()
            try {
                if (Build.VERSION.SDK_INT >= 26) {
                    // 焦点丢失后旧的 AudioFocusRequest 仍处于注册状态，先释放再重新申请
                    audioFocusRequest?.let { old ->
                        try {
                            am.abandonAudioFocusRequest(old)
                        } catch (_: Throwable) {
                        }
                        audioFocusRequest = null
                    }
                    val req = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
                        .setAudioAttributes(audioAttributes())
                        .setAcceptsDelayedFocusGain(false)
                        // 可 duck 的短暂焦点丢失（通知音等）不暂停播放
                        .setWillPauseWhenDucked(false)
                        .setOnAudioFocusChangeListener(listener, Handler(Looper.getMainLooper()))
                        .build()
                    audioFocusRequest = req
                    hasAudioFocus =
                        am.requestAudioFocus(req) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
                } else {
                    @Suppress("DEPRECATION")
                    hasAudioFocus = am.requestAudioFocus(
                        listener,
                        AudioManager.STREAM_MUSIC,
                        AudioManager.AUDIOFOCUS_GAIN
                    ) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
                }
            } catch (e: Throwable) {
                android.util.Log.w("CorianderPlayer", "request audio focus failed: ${e.message}")
            }
        }

        private fun abandonAudioFocus(app: Context) {
            // 注意：焦点被其他应用抢占（LOSS / LOSS_TRANSIENT）时 hasAudioFocus 已为 false，
            // 但 AudioFocusRequest 仍然注册在系统中，必须无条件释放，否则会一直占着焦点请求。
            val hadRequest = hasAudioFocus || audioFocusRequest != null || focusListener != null
            hasAudioFocus = false
            if (!hadRequest) return
            val am = app.getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return
            try {
                if (Build.VERSION.SDK_INT >= 26) {
                    audioFocusRequest?.let { am.abandonAudioFocusRequest(it) }
                    audioFocusRequest = null
                } else {
                    @Suppress("DEPRECATION")
                    focusListener?.let { am.abandonAudioFocus(it) }
                }
            } catch (e: Throwable) {
                android.util.Log.w("CorianderPlayer", "abandon audio focus failed: ${e.message}")
            }
        }

        /// 播放期间持有 PARTIAL_WAKE_LOCK，避免熄屏进入深度休眠后 Dart 定时器 / 自动切歌被挂起。
        private fun acquireWakeLock(app: Context) {
            try {
                val wl = wakeLock ?: run {
                    val pm = app.getSystemService(Context.POWER_SERVICE) as? PowerManager
                        ?: return
                    pm.newWakeLock(
                        PowerManager.PARTIAL_WAKE_LOCK,
                        "CorianderPlayer:playback"
                    ).apply { setReferenceCounted(false) }.also { wakeLock = it }
                }
                if (!wl.isHeld) wl.acquire()
            } catch (e: Throwable) {
                android.util.Log.w("CorianderPlayer", "acquire wake lock failed: ${e.message}")
            }
        }

        private fun releaseWakeLock() {
            try {
                val wl = wakeLock ?: return
                if (wl.isHeld) wl.release()
            } catch (_: Throwable) {
            }
        }

        /// 首次开始播放时请求加入电池优化白名单（仅提示一次），避免系统在后台回收播放服务。
        private fun maybeRequestIgnoreBatteryOptimizations(app: Context) {
            // 每次 updateState 都会走到这里，检查一次后缓存结果，避免每秒读取 SharedPreferences
            if (batteryOptPromptChecked) return
            batteryOptPromptChecked = true
            try {
                val pm = app.getSystemService(Context.POWER_SERVICE) as? PowerManager ?: return
                if (pm.isIgnoringBatteryOptimizations(app.packageName)) return
                val prefs = app.getSharedPreferences("coriander_player", Context.MODE_PRIVATE)
                if (prefs.getBoolean("battery_opt_prompted", false)) return
                prefs.edit().putBoolean("battery_opt_prompted", true).apply()
                // 不声明 REQUEST_IGNORE_BATTERY_OPTIMIZATIONS（Play Protect 敏感权限）：
                // 改为打开系统「电池优化」列表页，由用户手动将本应用设为「不优化」。
                val intent = Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                app.startActivity(intent)
            } catch (e: Throwable) {
                // 无法弹出直接授权页（如后台启动受限 / 系统无该页面）时忽略
                android.util.Log.w("CorianderPlayer", "request ignore battery opt failed: ${e.message}")
            }
        }

        private fun ensureSession(context: Context): MediaSession {
            session?.let { return it }
            val s = MediaSession(context, "CorianderPlayer")
            s.setPlaybackToLocal(audioAttributes())
            s.setCallback(object : MediaSession.Callback() {
                override fun onPlay() = sendAction("play")
                override fun onPause() = sendAction("pause")
                override fun onSkipToNext() = sendAction("next")
                override fun onSkipToPrevious() = sendAction("prev")
                override fun onStop() = sendAction("pause")
                override fun onSeekTo(pos: Long) {
                    channel?.invokeMethod(
                        "mediaAction",
                        mapOf("action" to "seekTo", "position" to pos)
                    )
                }
            }, Handler(Looper.getMainLooper()))
            s.isActive = true
            // 点击系统媒体卡片（状态栏 / 通知栏 / 锁屏）时打开应用
            try {
                val launchIntent = context.packageManager
                    .getLaunchIntentForPackage(context.packageName)
                    ?.apply {
                        addFlags(
                            Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                        )
                    }
                if (launchIntent != null) {
                    s.setSessionActivity(
                        PendingIntent.getActivity(
                            context,
                            0,
                            launchIntent,
                            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                        )
                    )
                }
            } catch (_: Throwable) {
            }
            session = s
            return s
        }

        private fun sendAction(action: String) {
            try {
                channel?.invokeMethod("mediaAction", action)
            } catch (e: Throwable) {
                android.util.Log.w("CorianderPlayer", "send media action failed: ${e.message}")
            }
        }

        private fun buildMetadata(): MediaMetadata {
            val builder = MediaMetadata.Builder()
                .putString(MediaMetadata.METADATA_KEY_TITLE, title)
                .putString(MediaMetadata.METADATA_KEY_DISPLAY_TITLE, title)
                .putString(MediaMetadata.METADATA_KEY_ARTIST, artist)
                .putString(MediaMetadata.METADATA_KEY_DISPLAY_SUBTITLE, artist)
                .putString(MediaMetadata.METADATA_KEY_ALBUM, album)
                .putString(MediaMetadata.METADATA_KEY_DISPLAY_DESCRIPTION, album)
                .putLong(MediaMetadata.METADATA_KEY_DURATION, durationMs)
            artwork?.let { bmp ->
                builder.putBitmap(MediaMetadata.METADATA_KEY_ALBUM_ART, bmp)
                builder.putBitmap(MediaMetadata.METADATA_KEY_ART, bmp)
                builder.putBitmap(MediaMetadata.METADATA_KEY_DISPLAY_ICON, bmp)
            }
            return builder.build()
        }

        private fun buildPlaybackState(): PlaybackState {
            val state = when {
                !hasTrack -> PlaybackState.STATE_STOPPED
                isPlaying -> PlaybackState.STATE_PLAYING
                else -> PlaybackState.STATE_PAUSED
            }
            return PlaybackState.Builder()
                .setActions(
                    PlaybackState.ACTION_PLAY or
                        PlaybackState.ACTION_PAUSE or
                        PlaybackState.ACTION_PLAY_PAUSE or
                        PlaybackState.ACTION_SKIP_TO_NEXT or
                        PlaybackState.ACTION_SKIP_TO_PREVIOUS or
                        PlaybackState.ACTION_SEEK_TO or
                        PlaybackState.ACTION_STOP
                )
                .setState(
                    state,
                    if (hasTrack) positionMs else 0L,
                    if (isPlaying) 1f else 0f
                )
                .build()
        }

        private fun ensureChannel(context: Context) {
            if (Build.VERSION.SDK_INT < 26) return
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (nm.getNotificationChannel(CHANNEL_ID) == null) {
                val channel = NotificationChannel(
                    CHANNEL_ID,
                    "播放控制",
                    NotificationManager.IMPORTANCE_LOW
                ).apply {
                    description = "正在播放的歌曲与媒体控制按钮"
                    setShowBadge(false)
                }
                nm.createNotificationChannel(channel)
            }
        }

        private fun servicePendingIntent(
            context: Context,
            action: String,
            requestCode: Int
        ): PendingIntent {
            val intent = Intent(context, MediaPlaybackService::class.java)
                .setAction(action)
            return PendingIntent.getService(
                context,
                requestCode,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
        }

        private fun buildNotification(context: Context): Notification {
            ensureChannel(context)
            val s = ensureSession(context)
            val contentIntent = context.packageManager
                .getLaunchIntentForPackage(context.packageName)
                ?.apply {
                    addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                }
                ?.let {
                    PendingIntent.getActivity(
                        context,
                        0,
                        it,
                        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                    )
                }

            val builder = if (Build.VERSION.SDK_INT >= 26) {
                Notification.Builder(context, CHANNEL_ID)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(context)
            }
            builder
                .setSmallIcon(R.drawable.ic_stat_music)
                .setLargeIcon(artwork)
                .setContentTitle(title.ifEmpty { "Coriander Player" })
                .setContentText(
                    when {
                        artist.isNotEmpty() && album.isNotEmpty() -> "$artist - $album"
                        artist.isNotEmpty() -> artist
                        else -> album
                    }
                )
                .setContentIntent(contentIntent)
                .setVisibility(Notification.VISIBILITY_PUBLIC)
                .setOnlyAlertOnce(true)
                .setShowWhen(false)
                .setOngoing(isPlaying)

            if (Build.VERSION.SDK_INT >= 31) {
                builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
            }

            @Suppress("DEPRECATION")
            builder.addAction(
                Notification.Action.Builder(
                    android.R.drawable.ic_media_previous,
                    "上一曲",
                    servicePendingIntent(context, ACTION_PREV, 0)
                ).build()
            )
            @Suppress("DEPRECATION")
            builder.addAction(
                Notification.Action.Builder(
                    if (isPlaying) android.R.drawable.ic_media_pause
                    else android.R.drawable.ic_media_play,
                    if (isPlaying) "暂停" else "播放",
                    servicePendingIntent(context, ACTION_TOGGLE, 1)
                ).build()
            )
            @Suppress("DEPRECATION")
            builder.addAction(
                Notification.Action.Builder(
                    android.R.drawable.ic_media_next,
                    "下一曲",
                    servicePendingIntent(context, ACTION_NEXT, 2)
                ).build()
            )

            val style = Notification.MediaStyle()
                .setMediaSession(s.sessionToken)
                .setShowActionsInCompactView(0, 1, 2)
            builder.setStyle(style)
            return builder.build()
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        running = true
        ensureChannel(this)
        ensureSession(applicationContext)
        registerNoisyReceiver()
    }

    /// 监听耳机拔出 / 蓝牙音频断开：系统在音频输出从耳机切换到扬声器前
    /// 发送 ACTION_AUDIO_BECOMING_NOISY，此时立即暂停播放，防止外放。
    private fun registerNoisyReceiver() {
        if (noisyReceiver != null) return
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                if (intent?.action != AudioManager.ACTION_AUDIO_BECOMING_NOISY) return
                android.util.Log.i("CorianderPlayer", "audio becoming noisy: pause playback")
                // 属于用户/设备被动暂停：清除焦点恢复标记，避免后续 AUDIOFOCUS_GAIN 自动续播
                pausedByFocusLoss = false
                focusPausePending = false
                if (isPlaying) sendAction("pause")
            }
        }
        try {
            val filter = IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY)
            if (Build.VERSION.SDK_INT >= 33) {
                registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                @Suppress("UnspecifiedRegisterReceiverFlag")
                registerReceiver(receiver, filter)
            }
            noisyReceiver = receiver
        } catch (e: Throwable) {
            android.util.Log.w("CorianderPlayer", "register noisy receiver failed: ${e.message}")
            noisyReceiver = null
        }
    }

    private fun unregisterNoisyReceiver() {
        val receiver = noisyReceiver ?: return
        noisyReceiver = null
        try {
            unregisterReceiver(receiver)
        } catch (_: Throwable) {
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_PREV -> sendAction("prev")
            ACTION_TOGGLE -> sendAction("toggle")
            ACTION_NEXT -> sendAction("next")
            ACTION_STOP -> sendAction("stop")
        }
        if (hasTrack) {
            startForeground(NOTIFICATION_ID, buildNotification(this))
            markNotified()
        } else {
            // 若是通过 startForegroundService 启动的（Android 8+），必须在 5 秒内调用
            // startForeground，否则系统会抛 ForegroundServiceDidNotStartInTimeException；
            // 即使此刻曲目已被清空，也先进入前台再立即退出。
            if (Build.VERSION.SDK_INT >= 26) {
                try {
                    startForeground(NOTIFICATION_ID, buildNotification(this))
                } catch (e: Throwable) {
                    android.util.Log.w("CorianderPlayer", "startForeground fallback failed: ${e.message}")
                }
            }
            stopForegroundCompat()
            stopSelf()
        }
        return START_NOT_STICKY
    }

    private fun stopForegroundCompat() {
        if (Build.VERSION.SDK_INT >= 24) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        // 从最近任务划掉应用时继续保持后台播放（与主流音乐播放器一致），
        // 只有用户主动暂停 / 退出应用时才停止服务。
        if (!hasTrack) {
            clear(applicationContext)
            stopSelf()
        }
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        running = false
        pausedByFocusLoss = false
        focusPausePending = false
        unregisterNoisyReceiver()
        mainHandler.removeCallbacks(notifyRunnable)
        pendingNotifyContext = null
        releaseWakeLock()
        abandonAudioFocus(applicationContext)
        stopForegroundCompat()
        session?.isActive = false
        session?.release()
        session = null
        super.onDestroy()
    }
}
