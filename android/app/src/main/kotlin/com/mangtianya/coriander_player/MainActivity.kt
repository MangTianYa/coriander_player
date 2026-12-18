package com.mangtianya.coriander_player

import android.Manifest
import android.app.Activity
import android.app.PendingIntent
import android.content.Intent
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.graphics.Color
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.DocumentsContract
import android.provider.Settings
import android.view.Surface
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import android.view.ViewGroup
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

class MainActivity : FlutterFragmentActivity() {
    private val channelName = "coriander_player/platform"
    private val pendingPermissionResults = mutableListOf<MethodChannel.Result>()
    private var pendingPickResult: MethodChannel.Result? = null
    private var pendingPickImageResult: MethodChannel.Result? = null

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

    override fun onDestroy() {
        MediaPlaybackService.clear(applicationContext)
        MediaPlaybackService.attach(applicationContext, null)
        // 先销毁 FlutterEngine（终止 Dart isolate），再释放进程级全局的 BASS 资源，
        // 避免 Dart 侧在 BASS 释放期间并发调用原生接口。
        super.onDestroy()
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
