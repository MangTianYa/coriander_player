package com.mangtianya.coriander_player

import android.Manifest
import android.app.Activity
import android.app.PendingIntent
import android.content.ContentUris
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.database.ContentObserver
import android.graphics.Color
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.Settings
import android.view.Surface
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import android.view.ViewGroup
import androidx.activity.result.IntentSenderRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import androidx.core.view.WindowCompat
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.WeakHashMap
import kotlin.math.roundToInt

class MainActivity : FlutterFragmentActivity() {
    private val channelName = "coriander_player/platform"
    private val volumeChannelName = "coriander_player/volume"
    private var volumeChannel: MethodChannel? = null
    private var volumeObserver: ContentObserver? = null
    private val audioOutputChannelName = "coriander_player/audio_output"
    private var audioOutputChannel: MethodChannel? = null

    /// 最近一次上报给 Dart 的系统媒体音量（0–1），用于去重：
    /// 只有 STREAM_MUSIC 实际变化才推送，忽略其它系统设置变更引起的回调。
    private var lastEmittedVolumeFraction: Double = -1.0

    /// 最近一次由本应用写入的系统媒体音量（0–1）；监听回调遇到同值视为回声忽略，
    /// 避免「应用滑块 → 系统音量 → 回调 → 应用音量」来回抖动。
    private var programmaticVolumeFraction: Double = -1.0
    private val pendingPermissionResults = mutableListOf<MethodChannel.Result>()
    private var pendingPickResult: MethodChannel.Result? = null
    private var pendingPickImageResult: MethodChannel.Result? = null
    private var pendingDeleteResult: MethodChannel.Result? = null

    companion object {
        private const val REQUEST_AUDIO_PERMISSION = 1001
        private const val MAX_BACKGROUND_BYTES = 20L * 1024L * 1024L
    }

    /// 文件夹选择器（Activity Result API，替代已弃用的 startActivityForResult）
    private val pickFolderLauncher = registerForActivityResult(
        ActivityResultContracts.StartActivityForResult()
    ) { result ->
        val pending = pendingPickResult ?: return@registerForActivityResult
        pendingPickResult = null
        handlePickFolderResult(pending, result.resultCode, result.data)
    }

    /// 图片选择器（Activity Result API）
    private val pickImageLauncher = registerForActivityResult(
        ActivityResultContracts.StartActivityForResult()
    ) { result ->
        val pending = pendingPickImageResult ?: return@registerForActivityResult
        pendingPickImageResult = null
        handlePickImageResult(pending, result.resultCode, result.data)
    }

    /// 系统媒体删除确认（Android 11+ 删除共享存储中的音频文件需要用户授权）
    private val deleteAudioLauncher = registerForActivityResult(
        ActivityResultContracts.StartIntentSenderForResult()
    ) { result ->
        val pending = pendingDeleteResult ?: return@registerForActivityResult
        pendingDeleteResult = null
        if (result.resultCode == Activity.RESULT_OK) {
            pending.success("deleted")
        } else {
            pending.success("cancelled")
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        // 提前通过 JNI 加载 libbass.so（触发其 JNI_OnLoad 拿到 JavaVM）。
        // BASS 的 AudioTrack 输出后端与部分基于 Java 的解码能力需要 JavaVM；
        // 随后 Dart 侧 DynamicLibrary.open("libbass.so") 会复用已加载的同一个库。
        try {
            Class.forName("com.un4seen.bass.BASS")
        } catch (e: Throwable) {
            android.util.Log.w("CorianderPlayer", "preload libbass failed: ${e.message}")
        }
        super.onCreate(savedInstanceState)
        // 沉浸式边到边（edge-to-edge）：内容延伸到状态栏与手势导航栏（小白条）下方，
        // 系统栏完全透明并关闭对比度遮罩，由 Flutter 侧按 SafeArea 留白。
        try {
            WindowCompat.setDecorFitsSystemWindows(window, false)
            window.statusBarColor = Color.TRANSPARENT
            window.navigationBarColor = Color.TRANSPARENT
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                window.isStatusBarContrastEnforced = false
                window.isNavigationBarContrastEnforced = false
            }
        } catch (e: Throwable) {
            android.util.Log.w("CorianderPlayer", "edge-to-edge setup failed: ${e.message}")
        }
        requestHighRefreshRate()
    }

    override fun onResume() {
        super.onResume()
        // 部分系统在退到后台 / 锁屏后会重置窗口帧率，回到前台时重新申请最高刷新率
        requestHighRefreshRate()
    }

    /// 向系统申请以屏幕支持的最高刷新率渲染（例如 120Hz）。
    /// Android 15+ 默认按 60Hz 限制未主动申请的普通应用：
    /// 1. 窗口属性 preferredDisplayModeId 选择最高刷新率显示模式；
    /// 2. 对 Flutter 的 SurfaceView 直接调用 Surface.setFrameRate 声明帧率，
    ///    否则系统会把该图层的帧率覆盖回 60Hz。
    private fun requestHighRefreshRate() {
        try {
            val display = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                display
            } else {
                @Suppress("DEPRECATION")
                windowManager.defaultDisplay
            } ?: return
            val bestMode = display.supportedModes.maxByOrNull { it.refreshRate } ?: return
            val maxRate = bestMode.refreshRate
            if (maxRate <= 0f) return
            highRefreshRate = maxRate
            val attrs = window.attributes
            if (attrs.preferredDisplayModeId != bestMode.modeId) {
                attrs.preferredDisplayModeId = bestMode.modeId
                window.attributes = attrs
            }
            window.decorView.post { applySurfaceFrameRate(window.decorView) }
        } catch (e: Throwable) {
            android.util.Log.w("CorianderPlayer", "request high refresh rate failed: ${e.message}")
        }
    }

    private var highRefreshRate = 0f
    private val frameRateSurfaces = WeakHashMap<SurfaceView, Unit>()

    private fun applySurfaceFrameRate(view: View) {
        if (view is SurfaceView) {
            applySurfaceFrameRate(view.holder.surface)
            if (!frameRateSurfaces.containsKey(view)) {
                frameRateSurfaces[view] = Unit
                view.holder.addCallback(object : SurfaceHolder.Callback {
                    override fun surfaceCreated(holder: SurfaceHolder) {
                        applySurfaceFrameRate(holder.surface)
                    }

                    override fun surfaceChanged(
                        holder: SurfaceHolder,
                        format: Int,
                        width: Int,
                        height: Int
                    ) = Unit

                    override fun surfaceDestroyed(holder: SurfaceHolder) = Unit
                })
            }
        }
        if (view is ViewGroup) {
            for (i in 0 until view.childCount) {
                applySurfaceFrameRate(view.getChildAt(i))
            }
        }
    }

    private fun applySurfaceFrameRate(surface: Surface?) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return
        val rate = highRefreshRate
        if (rate <= 0f || surface == null || !surface.isValid) return
        try {
            surface.setFrameRate(rate, Surface.FRAME_RATE_COMPATIBILITY_DEFAULT)
        } catch (e: Throwable) {
            android.util.Log.w("CorianderPlayer", "set surface frame rate failed: ${e.message}")
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
        // 供媒体会话 / 前台服务回调 Dart 侧（播放、暂停、切歌等）
        MediaPlaybackService.attach(applicationContext, ch)
        // USB 独占输出（位完美）：枚举 / 权限 / claim 接口 / fd / 设备事件
        UsbExclusiveBridge.attach(
            applicationContext,
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "coriander_player/usb")
        )
        // 系统媒体音量（STREAM_MUSIC）：供独占模式数字音量与手机音量键双向同步
        setupSystemVolumeChannel(flutterEngine)
        // 共享输出设备信息：供非独占直通输出按源采样率请求系统 direct 输出
        setupAudioOutputChannel(flutterEngine)
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "requestAudioPermission" -> requestAudioPermission(result)
                "hasAudioPermission" -> result.success(hasAudioPermission())
                "getSystemAccentColor" -> result.success(getSystemAccentColor())
                "pickFolder" -> pickFolder(result)
                "pickImage" -> pickImage(result)
                "installApk" -> installApk(result, call.argument<String>("path"))
                "canInstallPackages" -> result.success(canInstallPackages())
                "requestInstallPermission" -> {
                    requestInstallPermission()
                    result.success(null)
                }
                "openUrl" -> openUrl(result, call.argument<String>("uri"))
                "shareAudio" -> shareAudio(
                    result,
                    call.argument<String>("path"),
                    call.argument<String>("title")
                )
                "deleteAudio" -> deleteAudio(result, call.argument<String>("path"))
                "moveTaskToBack" -> {
                    moveTaskToBack(true)
                    result.success(null)
                }
                "openAppSettings" -> {
                    openAppSettings()
                    result.success(null)
                }
                "updateMediaMetadata" -> {
                    val title = call.argument<String>("title") ?: ""
                    val artist = call.argument<String>("artist") ?: ""
                    val album = call.argument<String>("album") ?: ""
                    val durationMs = (call.argument<Number>("durationMs") ?: 0).toLong()
                    MediaPlaybackService.updateMetadata(
                        applicationContext, title, artist, album, durationMs
                    )
                    result.success(null)
                }
                "updateMediaArtwork" -> {
                    val bytes = call.argument<ByteArray>("bytes")
                    MediaPlaybackService.updateArtwork(applicationContext, bytes)
                    result.success(null)
                }
                "updateMediaState" -> {
                    val playing = call.argument<Boolean>("playing") ?: false
                    val positionMs = (call.argument<Number>("positionMs") ?: 0).toLong()
                    val durationMs = (call.argument<Number>("durationMs") ?: 0).toLong()
                    MediaPlaybackService.updateState(
                        applicationContext, playing, positionMs, durationMs
                    )
                    result.success(null)
                }
                "clearMedia" -> {
                    MediaPlaybackService.clear(applicationContext)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    /// 系统媒体音量桥：读取 / 设置 STREAM_MUSIC 音量并监听音量键变化。
    ///
    /// 独占模式下 USB DAC 绕过系统音频栈，手机音量键只改系统媒体音量；
    /// Dart 侧在「独占 + 数字音量」时把两者双向同步，使音量键直接调节数字音量。
    private fun musicVolumeSnapshot(am: AudioManager): Map<String, Any> {
        val max = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1)
        val cur = am.getStreamVolume(AudioManager.STREAM_MUSIC).coerceIn(0, max)
        return mapOf(
            "index" to cur,
            "max" to max,
            "fraction" to cur.toDouble() / max,
        )
    }

    private fun setupSystemVolumeChannel(flutterEngine: FlutterEngine) {
        val am = getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, volumeChannelName)
        volumeChannel = ch
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "getVolume" -> result.success(musicVolumeSnapshot(am))
                "setVolume" -> {
                    val fraction = (call.argument<Number>("fraction") ?: 0.0).toDouble()
                    val max = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1)
                    val target = (fraction.coerceIn(0.0, 1.0) * max)
                        .roundToInt().coerceIn(0, max)
                    try {
                        if (am.getStreamVolume(AudioManager.STREAM_MUSIC) != target) {
                            am.setStreamVolume(AudioManager.STREAM_MUSIC, target, 0)
                        }
                        val snap = musicVolumeSnapshot(am)
                        val actual = (snap["fraction"] as Number).toDouble()
                        programmaticVolumeFraction = actual
                        lastEmittedVolumeFraction = actual
                        result.success(snap)
                    } catch (e: Throwable) {
                        result.error("set_volume_failed", e.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }
        val observer = object : ContentObserver(Handler(Looper.getMainLooper())) {
            override fun onChange(selfChange: Boolean) {
                val snap = musicVolumeSnapshot(am)
                val frac = (snap["fraction"] as Number).toDouble()
                // 本应用写入引起的回声：忽略
                if (programmaticVolumeFraction >= 0.0 &&
                    kotlin.math.abs(frac - programmaticVolumeFraction) < 1e-6
                ) {
                    return
                }
                programmaticVolumeFraction = -1.0
                // 非 STREAM_MUSIC 的系统设置变更：忽略
                if (kotlin.math.abs(frac - lastEmittedVolumeFraction) < 1e-6) return
                lastEmittedVolumeFraction = frac
                volumeChannel?.invokeMethod("volumeChanged", snap)
            }
        }
        try {
            applicationContext.contentResolver.registerContentObserver(
                Settings.System.CONTENT_URI, true, observer
            )
            volumeObserver = observer
        } catch (e: Throwable) {
            android.util.Log.w(
                "CorianderPlayer", "register volume observer failed: ${e.message}"
            )
        }
    }

    /// 共享输出设备信息桥：主混音器采样率 + USB 输出设备支持的采样率。
    ///
    /// 非独占模式下 Dart 侧据此让 BASS 以「源采样率 / 整数倍高采样率」请求输出；
    /// 请求高于 48 kHz 时系统 AudioPolicy 会选择 direct_pcm 输出（DirectOutputThread），
    /// 从而避免 AudioFlinger MixerThread 的重采样。
    private fun setupAudioOutputChannel(flutterEngine: FlutterEngine) {
        val am = getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, audioOutputChannelName)
        audioOutputChannel = ch
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "getInfo" -> result.success(audioOutputInfo(am))
                else -> result.notImplemented()
            }
        }
    }

    private fun audioOutputInfo(am: AudioManager): Map<String, Any> {
        val mixRate = am.getProperty(AudioManager.PROPERTY_OUTPUT_SAMPLE_RATE)
            ?.toIntOrNull() ?: 48000
        var usbConnected = false
        var usbName = ""
        var usbRates: List<Int> = emptyList()
        try {
            val devices = am.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
            val usb = devices.firstOrNull {
                it.type == AudioDeviceInfo.TYPE_USB_DEVICE ||
                    (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                        it.type == AudioDeviceInfo.TYPE_USB_HEADSET)
            }
            if (usb != null) {
                usbConnected = true
                usbName = usb.productName?.toString() ?: ""
                usbRates = usb.sampleRates.toList().sorted()
            }
        } catch (e: Throwable) {
            android.util.Log.w("CorianderPlayer", "query audio output failed: ${e.message}")
        }
        return mapOf(
            "mixRate" to mixRate,
            "usbConnected" to usbConnected,
            "usbName" to usbName,
            "usbRates" to usbRates,
        )
    }

    override fun onDestroy() {
        MediaPlaybackService.clear(applicationContext)
        MediaPlaybackService.attach(applicationContext, null)
        audioOutputChannel?.setMethodCallHandler(null)
        audioOutputChannel = null
        volumeChannel?.setMethodCallHandler(null)
        volumeChannel = null
        volumeObserver?.let {
            try {
                applicationContext.contentResolver.unregisterContentObserver(it)
            } catch (_: Throwable) {
            }
        }
        volumeObserver = null
        // 先销毁 FlutterEngine（终止 Dart isolate），再释放进程级全局的 BASS 资源，
        // 避免 Dart 侧在 BASS 释放期间并发调用原生接口。
        super.onDestroy()
        // USB 独占：先停 native 等时引擎线程并释放接口，再释放进程级全局 BASS 资源
        try {
            UsbExclusiveBridge.shutdown()
        } catch (e: Throwable) {
            android.util.Log.w("CorianderPlayer", "usb shutdown failed: ${e.message}")
        }
        // Flutter 引擎销毁不会释放 BASS 的输出设备与解码流。若只暂停不释放，
        // 旧流会残留在同一进程的 libbass 中：重新打开应用时新引擎的 BASS_Init
        // 会返回 BASS_ERROR_ALREADY 并复用旧输出设备，新旧流同时混音，表现为
        // 「幽灵播放 / 暂停无效 / 两个声音一起播放」。
        // 因此 Activity 销毁时无条件释放 BASS 全部流并关闭输出设备。
        try {
            com.un4seen.bass.BASS.BASS_Free()
        } catch (e: Throwable) {
            android.util.Log.w("CorianderPlayer", "free bass on destroy failed: ${e.message}")
        }
    }

    private fun audioPermissionName(): String {
        return if (Build.VERSION.SDK_INT >= 33) {
            Manifest.permission.READ_MEDIA_AUDIO
        } else {
            Manifest.permission.READ_EXTERNAL_STORAGE
        }
    }

    private fun hasAudioPermission(): Boolean {
        return ContextCompat.checkSelfPermission(this, audioPermissionName()) ==
            PackageManager.PERMISSION_GRANTED
    }

    /// 读取 Android 12+ 的动态取色（Monet）系统主题色，用作 Material You 的种子色。
    /// 取 system_accent1_500（系统主色调的中间色），不可用时返回 null。
    private fun getSystemAccentColor(): Int? {
        if (Build.VERSION.SDK_INT < 31) return null
        return try {
            val id = resources.getIdentifier("system_accent1_500", "color", "android")
            if (id == 0) null else ContextCompat.getColor(this, id)
        } catch (_: Throwable) {
            null
        }
    }

    /// 申请读取本地音频的权限：
    /// Android 13+ 使用 READ_MEDIA_AUDIO（同时申请通知权限以便显示媒体控制通知），
    /// 旧版本使用 READ_EXTERNAL_STORAGE。
    /// 异步返回是否已获得音频读取权限（用户处理完系统弹窗后回调）。
    private fun requestAudioPermission(result: MethodChannel.Result) {
        val permissions = mutableListOf<String>()
        if (!hasAudioPermission()) permissions.add(audioPermissionName())
        if (Build.VERSION.SDK_INT >= 33 &&
            ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.POST_NOTIFICATIONS
            ) != PackageManager.PERMISSION_GRANTED
        ) {
            permissions.add(Manifest.permission.POST_NOTIFICATIONS)
        }
        if (permissions.isEmpty()) {
            result.success(true)
            return
        }
        // 已有系统权限弹窗在进行时复用同一次申请：等待弹窗结果的所有调用方
        // 在 onRequestPermissionsResult 中一起完成，避免并发调用收到 busy 错误。
        pendingPermissionResults.add(result)
        if (pendingPermissionResults.size > 1) return
        try {
            ActivityCompat.requestPermissions(
                this,
                permissions.toTypedArray(),
                REQUEST_AUDIO_PERMISSION
            )
        } catch (e: Throwable) {
            val pending = pendingPermissionResults.toList()
            pendingPermissionResults.clear()
            pending.forEach { it.error("unavailable", e.message ?: "无法申请权限", null) }
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQUEST_AUDIO_PERMISSION) {
            val pending = pendingPermissionResults.toList()
            pendingPermissionResults.clear()
            val granted = hasAudioPermission()
            pending.forEach { it.success(granted) }
        }
    }

    /// 跳转到本应用的系统设置页（用户永久拒绝权限后手动开启）
    private fun openAppSettings() {
        try {
            val intent = Intent(
                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Uri.fromParts("package", packageName, null)
            )
            startActivity(intent)
        } catch (e: Throwable) {
            android.util.Log.w("CorianderPlayer", "open app settings failed: ${e.message}")
        }
    }

    /// 覆盖安装下载好的 APK（用于应用内检查更新）。
    /// 先把 APK 复制到应用 cacheDir/update 下，再通过 PackageInstaller 会话提交安装：
    /// 系统弹出确认界面后由用户点击更新，安装成功由 InstallResultReceiver 自动重新打开应用；
    /// 若 PackageInstaller 不可用则回退为 FileProvider + ACTION_VIEW 交给系统安装程序。
    private fun installApk(result: MethodChannel.Result, path: String?) {
        if (path.isNullOrEmpty()) {
            result.error("invalid", "安装包路径为空", null)
            return
        }
        if (!canInstallPackages()) {
            // 未授予「安装未知应用」权限：跳转到系统授权页，由用户开启后重试
            requestInstallPermission()
            result.error("permission", "请允许本应用安装未知应用后重试", null)
            return
        }
        Thread {
            try {
                val src = File(path)
                if (!src.exists() || !src.isFile) throw IOException("安装包文件不存在")
                val updateDir = File(cacheDir, "update").apply { mkdirs() }
                val apk = File(updateDir, "coriander_update.apk")
                if (src.canonicalPath != apk.canonicalPath) {
                    src.inputStream().use { ins ->
                        apk.outputStream().use { outs -> ins.copyTo(outs) }
                    }
                }
                runOnUiThread {
                    try {
                        commitInstallSession(apk)
                        result.success(true)
                    } catch (e: Throwable) {
                        android.util.Log.w(
                            "CorianderPlayer",
                            "PackageInstaller failed, fallback to ACTION_VIEW: ${e.message}"
                        )
                        try {
                            startLegacyInstall(apk)
                            result.success(true)
                        } catch (e2: Throwable) {
                            android.util.Log.e("CorianderPlayer", "installApk failed: ${e2.message}")
                            result.error("install_failed", e2.message ?: "无法启动安装程序", null)
                        }
                    }
                }
            } catch (e: Throwable) {
                android.util.Log.e("CorianderPlayer", "installApk failed: ${e.message}")
                runOnUiThread {
                    result.error("install_failed", e.message ?: "无法启动安装程序", null)
                }
            }
        }.start()
    }

    /// 通过 PackageInstaller 会话覆盖安装（保留应用数据）。
    /// 安装结果通过 PendingIntent 广播给 InstallResultReceiver：
    /// STATUS_PENDING_USER_ACTION 时启动系统确认界面，STATUS_SUCCESS 时自动重新打开应用。
    private fun commitInstallSession(apk: File) {
        val installer = packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(
            PackageInstaller.SessionParams.MODE_FULL_INSTALL
        ).apply {
            setSize(apk.length())
        }
        val sessionId = installer.createSession(params)
        try {
            installer.openSession(sessionId).use { session ->
                apk.inputStream().use { ins ->
                    session.openWrite("base.apk", 0, apk.length()).use { outs ->
                        ins.copyTo(outs)
                        session.fsync(outs)
                    }
                }
                val callback = Intent(this, InstallResultReceiver::class.java).apply {
                    action = InstallResultReceiver.ACTION_INSTALL_RESULT
                    setPackage(packageName)
                }
                val flags = PendingIntent.FLAG_UPDATE_CURRENT or
                    (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        PendingIntent.FLAG_MUTABLE
                    } else {
                        0
                    })
                val pending = PendingIntent.getBroadcast(this, sessionId, callback, flags)
                session.commit(pending.intentSender)
            }
        } catch (e: Throwable) {
            try {
                installer.abandonSession(sessionId)
            } catch (_: Throwable) {
            }
            throw e
        }
    }

    /// 兜底安装方式：通过 FileProvider 把 APK 交给系统安装程序（不自动重新打开应用）。
    private fun startLegacyInstall(apk: File) {
        val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", apk)
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            clipData = android.content.ClipData.newRawUri("", uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        startActivity(intent)
    }

    /// 是否已允许安装未知来源应用（Android 8.0 以下默认允许）。
    private fun canInstallPackages(): Boolean {
        return Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
            packageManager.canRequestPackageInstalls()
    }

    /// 跳转到「安装未知应用」授权页。
    private fun requestInstallPermission() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        try {
            startActivity(
                Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:$packageName")
                ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            )
        } catch (e: Throwable) {
            android.util.Log.w("CorianderPlayer", "open install permission settings failed: ${e.message}")
        }
    }

    /// 使用系统浏览器 / 默认应用打开链接（更新说明链接、项目主页等）。
    private fun openUrl(result: MethodChannel.Result, uri: String?) {
        if (uri.isNullOrBlank()) {
            result.error("invalid", "链接为空", null)
            return
        }
        try {
            val intent = Intent(Intent.ACTION_VIEW, Uri.parse(uri))
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            startActivity(intent)
            result.success(true)
        } catch (e: Throwable) {
            android.util.Log.w("CorianderPlayer", "openUrl failed: ${e.message}")
            result.error("open_failed", e.message ?: "无法打开链接", null)
        }
    }

    /// 永久删除本地音频文件。
    ///
    /// Android 11+ 对共享存储中的媒体文件删除需要用户授权：优先通过 MediaStore
    /// 直接删除（应用拥有写权限时立即成功），否则拉起系统确认对话框；
    /// 返回 "deleted" / "cancelled" / 错误。
    private fun deleteAudio(result: MethodChannel.Result, path: String?) {
        if (path.isNullOrBlank()) {
            result.error("invalid", "文件路径为空", null)
            return
        }
        val file = File(path)
        if (!file.exists()) {
            // 文件已不存在：视作已删除，交由 Dart 侧从曲库移除记录
            result.success("deleted")
            return
        }
        if (pendingDeleteResult != null) {
            result.error("busy", "正在等待删除确认", null)
            return
        }
        val uri: Uri? = try {
            val collection = MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
            contentResolver.query(
                collection,
                arrayOf(MediaStore.Audio.Media._ID),
                "${MediaStore.Audio.Media.DATA} = ?",
                arrayOf(file.absolutePath),
                null
            )?.use { cursor ->
                if (cursor.moveToFirst()) {
                    ContentUris.withAppendedId(collection, cursor.getLong(0))
                } else {
                    null
                }
            }
        } catch (e: Throwable) {
            null
        }

        if (uri != null) {
            // 先尝试直接删除（应用有权限时会立即成功，无需弹窗）
            try {
                val deleted = contentResolver.delete(uri, null, null)
                if (deleted > 0) {
                    result.success("deleted")
                    return
                }
            } catch (e: SecurityException) {
                // 需要用户确认，继续走系统确认流程
            } catch (e: Throwable) {
                android.util.Log.w("CorianderPlayer", "deleteAudio direct failed: ${e.message}")
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                try {
                    val pendingIntent =
                        MediaStore.createDeleteRequest(contentResolver, listOf(uri))
                    pendingDeleteResult = result
                    deleteAudioLauncher.launch(
                        IntentSenderRequest.Builder(pendingIntent.intentSender).build()
                    )
                    return
                } catch (e: Throwable) {
                    android.util.Log.w("CorianderPlayer", "createDeleteRequest failed: ${e.message}")
                }
            }
        }

        // 回退：直接删除文件（应用私有目录 / 旧系统）
        try {
            val deleted = file.delete()
            if (deleted || !file.exists()) {
                result.success("deleted")
            } else {
                result.error("delete_failed", "无法删除文件（没有写入权限）", null)
            }
        } catch (e: Throwable) {
            android.util.Log.w("CorianderPlayer", "deleteAudio fallback failed: ${e.message}")
            result.error("delete_failed", e.message ?: "删除失败", null)
        }
    }

    /// 分享本地音频文件：复制到 cache/share 后经 FileProvider 授权给系统分享面板。
    private fun shareAudio(result: MethodChannel.Result, path: String?, title: String?) {
        if (path.isNullOrBlank()) {
            result.error("invalid", "文件路径为空", null)
            return
        }
        val src = File(path)
        if (!src.exists() || !src.isFile) {
            result.error("not_found", "文件不存在", null)
            return
        }
        Thread {
            try {
                val shareDir = File(cacheDir, "share")
                if (!shareDir.exists()) shareDir.mkdirs()
                val dst = File(shareDir, src.name)
                if (!dst.exists() || dst.length() != src.length()) {
                    src.inputStream().use { input ->
                        dst.outputStream().use { output -> input.copyTo(output) }
                    }
                }
                val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", dst)
                val mime = when (src.extension.lowercase()) {
                    "mp3" -> "audio/mpeg"
                    "flac" -> "audio/flac"
                    "wav" -> "audio/wav"
                    "m4a" -> "audio/mp4"
                    "aac" -> "audio/aac"
                    "ogg" -> "audio/ogg"
                    "opus" -> "audio/opus"
                    "ape" -> "audio/ape"
                    "wma" -> "audio/x-ms-wma"
                    else -> "audio/*"
                }
                runOnUiThread {
                    try {
                        val send = Intent(Intent.ACTION_SEND).apply {
                            type = mime
                            putExtra(Intent.EXTRA_STREAM, uri)
                            if (!title.isNullOrBlank()) putExtra(Intent.EXTRA_SUBJECT, title)
                            clipData = android.content.ClipData.newUri(contentResolver, "audio", uri)
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }
                        val chooser = Intent.createChooser(send, "分享歌曲").apply {
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(chooser)
                        result.success(true)
                    } catch (e: Throwable) {
                        android.util.Log.w("CorianderPlayer", "shareAudio launch failed: ${e.message}")
                        result.error("share_failed", e.message ?: "无法打开分享面板", null)
                    }
                }
            } catch (e: Throwable) {
                android.util.Log.w("CorianderPlayer", "shareAudio failed: ${e.message}")
                runOnUiThread {
                    result.error("share_failed", e.message ?: "分享失败", null)
                }
            }
        }.start()
    }

    /// 打开安卓原生文件夹选择器（Storage Access Framework）。
    private fun pickFolder(result: MethodChannel.Result) {
        if (pendingPickResult != null) {
            result.error("busy", "文件夹选择器已打开", null)
            return
        }
        pendingPickResult = result

        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
            )
            // 尽量把选择器打开在「音乐」目录
            try {
                val initial = DocumentsContract.buildDocumentUri(
                    "com.android.externalstorage.documents",
                    "primary:Music"
                )
                putExtra("android.provider.extra.INITIAL_URI", initial)
            } catch (_: Throwable) {
            }
        }

        try {
            pickFolderLauncher.launch(intent)
        } catch (e: Throwable) {
            pendingPickResult = null
            result.error("unavailable", e.message ?: "无法打开文件夹选择器", null)
        }
    }

    /// 打开系统图片选择器，并把选中的图片复制到应用私有目录，
    /// 返回复制后的绝对路径（无需持久化 URI 权限，重启后仍可用）。
    private fun pickImage(result: MethodChannel.Result) {
        if (pendingPickImageResult != null) {
            result.error("busy", "图片选择器已打开", null)
            return
        }
        pendingPickImageResult = result

        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "image/*"
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }

        try {
            pickImageLauncher.launch(intent)
        } catch (e: Throwable) {
            pendingPickImageResult = null
            result.error("unavailable", e.message ?: "无法打开图片选择器", null)
        }
    }

    private fun handlePickImageResult(
        result: MethodChannel.Result,
        resultCode: Int,
        data: Intent?
    ) {
        val imageUri: Uri? = data?.data
        if (resultCode != Activity.RESULT_OK || imageUri == null) {
            result.success(null)
            return
        }
        // 图片可能来自云盘等较慢的 ContentProvider，复制放到后台线程，避免阻塞主线程。
        Thread {
            try {
                val path = importBackgroundImage(imageUri)
                runOnUiThread { result.success(path) }
            } catch (e: Throwable) {
                android.util.Log.e("CorianderPlayer", "import background failed: ${e.message}")
                runOnUiThread {
                    result.error("copy_failed", e.message ?: "无法读取所选图片", null)
                }
            }
        }.start()
    }

    /// 把选中的图片复制到 app_flutter/coriander_player/custom_background.<ext>。
    /// 先完整写入临时文件，再用它替换目标文件；新文件就绪后才清理其它扩展名的旧背景，
    /// 避免复制或替换失败时丢失原背景。
    private fun importBackgroundImage(uri: Uri): String {
        val appFlutterDir = getDir("flutter", MODE_PRIVATE)
        val dataDir = File(appFlutterDir, "coriander_player").apply { mkdirs() }
        val ext = when (contentResolver.getType(uri)) {
            "image/png" -> "png"
            "image/webp" -> "webp"
            "image/gif" -> "gif"
            "image/bmp" -> "bmp"
            "image/heic", "image/heif" -> "heic"
            else -> "jpg"
        }
        val tmpFile = File(dataDir, "custom_background.tmp")
        val outFile = File(dataDir, "custom_background.$ext")
        val input = contentResolver.openInputStream(uri)
            ?: throw IOException("无法读取所选图片")
        var total = 0L
        try {
            input.use { ins ->
                tmpFile.outputStream().use { outs ->
                    val buffer = ByteArray(64 * 1024)
                    while (true) {
                        val read = ins.read(buffer)
                        if (read < 0) break
                        total += read
                        if (total > MAX_BACKGROUND_BYTES) {
                            throw IOException("图片过大（超过 20 MB），请选择较小的图片")
                        }
                        outs.write(buffer, 0, read)
                    }
                }
            }
            if (total <= 0L) throw IOException("所选图片为空文件")

            // 新图片已完整写入临时文件，先替换目标文件（同目录 rename 原子覆盖），
            // 失败再回退为覆盖复制；成功后才删除其它旧背景文件。
            if (!tmpFile.renameTo(outFile)) {
                tmpFile.copyTo(outFile, overwrite = true)
                tmpFile.delete()
            }
            if (!outFile.exists() || outFile.length() <= 0L) {
                throw IOException("保存图片失败")
            }
            dataDir.listFiles()?.forEach {
                if (it.isFile &&
                    it.name.startsWith("custom_background.") &&
                    it.name != outFile.name &&
                    it.name != tmpFile.name
                ) {
                    it.delete()
                }
            }
            return outFile.absolutePath
        } catch (e: Throwable) {
            tmpFile.delete()
            if (e is IOException) throw e
            throw IOException(e.message ?: "保存图片失败", e)
        }
    }

    private fun handlePickFolderResult(
        result: MethodChannel.Result,
        resultCode: Int,
        data: Intent?
    ) {
        val uri: Uri? = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null)
            return
        }
        val path = resolveTreeUriToPath(uri)
        result.success(
            mapOf(
                "uri" to uri.toString(),
                "path" to path
            )
        )
    }

    /// 将 SAF 的 tree URI 解析为设备上的真实文件系统路径。
    /// 例如 content://com.android.externalstorage.documents/tree/primary%3AMusic%2FMusic
    /// -> /storage/emulated/0/Music/Music
    private fun resolveTreeUriToPath(uri: Uri): String? {
        return try {
            if (!DocumentsContract.isTreeUri(uri)) return null
            val treeId = DocumentsContract.getTreeDocumentId(uri)
            // 部分提供方（如下载管理器）返回 raw:/storage/emulated/0/... 形式
            if (treeId.startsWith("raw:")) {
                val rawPath = treeId.removePrefix("raw:")
                return if (rawPath.startsWith("/") && File(rawPath).exists()) {
                    rawPath
                } else {
                    null
                }
            }
            val split = treeId.split(":", limit = 2)
            val volume = split[0]
            val relative = if (split.size > 1) split[1] else ""
            val base = if (volume.equals("primary", ignoreCase = true)) {
                // 注意：getExternalFilesDir 位于 /storage/emulated/0/Android/data/<pkg>/files，
                // 不能直接取 parentFile 作为主存储根目录，否则解析结果会落到应用私有目录。
                // 使用 getExternalStorageDirectory 可自动适配多用户（/storage/emulated/<userId>）。
                Environment.getExternalStorageDirectory()?.absolutePath ?: return null
            } else {
                "/storage/$volume"
            }
            val full = if (relative.isEmpty()) base else "$base/$relative"
            val normalized = File(full).absolutePath
            if (File(normalized).exists()) normalized else null
        } catch (_: Throwable) {
            null
        }
    }
}
