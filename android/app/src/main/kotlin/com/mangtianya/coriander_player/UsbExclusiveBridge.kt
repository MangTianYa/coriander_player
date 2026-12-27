package com.mangtianya.coriander_player

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.hardware.usb.UsbConstants
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbDeviceConnection
import android.hardware.usb.UsbInterface
import android.hardware.usb.UsbManager
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.media.AudioMixerAttributes
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.atomic.AtomicBoolean

/// USB 独占输出（位完美）的 Kotlin 桥接层。
///
/// 职责边界：
/// - 枚举 USB DAC（含 AUDIO 类接口的设备）、申请 USB 权限（PendingIntent 广播）；
/// - `openDevice` 后对音频接口 `claimInterface(force = true)` 解绑内核 `snd-usb-audio`；
/// - 把 `UsbDeviceConnection.fileDescriptor` 交给 Dart → native（usbfs 等时 URB 直发）；
/// - 释放顺序：先 `nativeCloseUsb()` 停 native 线程，再 `releaseInterface` + `connection.close()`；
/// - 通过 `usbEvent` 向 Dart 推送设备接入 / 拔出事件。
///
/// 所有设备状态变更都在 [lock] 内进行；通道回调结果统一切回主线程返回。
object UsbExclusiveBridge {
    private const val TAG = "CorianderUsb"
    private const val ACTION_USB_PERMISSION = "com.mangtianya.coriander_player.USB_PERMISSION"
    private const val PERMISSION_TIMEOUT_MS = 30_000L

    // UsbConstants 未提供 UAC 子类常量
    private const val AUDIO_SUBCLASS_CONTROL = 1
    private const val AUDIO_SUBCLASS_STREAMING = 2

    private val mainHandler = Handler(Looper.getMainLooper())
    private val lock = Any()

    private var appContext: Context? = null
    private var channel: MethodChannel? = null
    private var usbManager: UsbManager? = null
    private var receiverRegistered = false

    private val nativeLoaded = AtomicBoolean(false)
    private var nativeLoadAttempted = false

    private var connection: UsbDeviceConnection? = null
    private var openedDevice: UsbDevice? = null
    private val claimedInterfaces = mutableListOf<UsbInterface>()

    private data class PendingOpen(val deviceId: Int?, val result: MethodChannel.Result)
    private val pendingOpens = mutableListOf<PendingOpen>()
    private var requestingPermissionDeviceId: Int? = null
    private var permissionTimeout: Runnable? = null

    private external fun nativeCloseUsb()
    private external fun nativeReattachKernelDriver(fd: Int, ifaceIds: IntArray): Int

    private val usbReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            val action = intent?.action ?: return
            when (action) {
                ACTION_USB_PERMISSION -> handlePermissionResult(intent)
                UsbManager.ACTION_USB_DEVICE_ATTACHED -> {
                    val device = deviceFromIntent(intent) ?: return
                    if (isAudioDevice(device)) emitEvent("attached", device)
                }
                UsbManager.ACTION_USB_DEVICE_DETACHED -> {
                    val device = deviceFromIntent(intent) ?: return
                    if (isAudioDevice(device)) emitEvent("detached", device)
                }
            }
        }
    }

    /// 注册 USB 通道并监听 USB 设备接入 / 拔出。可重复调用（引擎重建时先清理旧注册）。
    fun attach(context: Context, channel: MethodChannel) {
        ensureNativeLoaded()
        unregisterReceiverLocked()
        val app = context.applicationContext
        appContext = app
        usbManager = app.getSystemService(Context.USB_SERVICE) as? UsbManager
        this.channel = channel
        registerReceiverLocked(app)
        channel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "listDevices" -> result.success(listDevices())
                    "ensureOpen" -> ensureOpen(parseDeviceId(call.argument<Any>("deviceId")), result)
                    "release" -> releaseAsync(result)
                    "status" -> result.success(statusMap())
                    "probeBitPerfect" -> result.success(
                        probeBitPerfect(parseDeviceId(call.argument<Any>("deviceId")))
                    )
                    else -> result.notImplemented()
                }
            } catch (e: Throwable) {
                Log.e(TAG, "channel ${call.method} failed: ${e.message}", e)
                result.success(mapOf("ok" to false, "error" to "internal_error"))
            }
        }
    }

    /// Activity 销毁时调用（先于 Java `BASS_Free`）：停 native 线程、释放接口、注销广播。
    fun shutdown() {
        cancelPermissionTimeout()
        val pending: List<PendingOpen>
        synchronized(lock) {
            pending = pendingOpens.toList()
            pendingOpens.clear()
            requestingPermissionDeviceId = null
        }
        for (p in pending) {
            try {
                p.result.success(mapOf("ok" to false, "error" to "shutdown"))
            } catch (_: Throwable) {
            }
        }
        closeNative()
        synchronized(lock) { releaseDeviceLocked() }
        unregisterReceiverLocked()
        try {
            channel?.setMethodCallHandler(null)
        } catch (_: Throwable) {
        }
        channel = null
    }

    // ---------------------------------------------------------------------
    // 通道方法实现
    // ---------------------------------------------------------------------

    private fun listDevices(): List<Map<String, Any?>> {
        val manager = usbManager ?: return emptyList()
        return try {
            manager.deviceList.values
                .filter { isAudioDevice(it) }
                .map { device ->
                    mapOf(
                        "id" to device.deviceId,
                        "name" to deviceName(device),
                        "vid" to device.vendorId,
                        "pid" to device.productId,
                        "hasPermission" to manager.hasPermission(device)
                    )
                }
        } catch (e: Throwable) {
            Log.w(TAG, "listDevices failed: ${e.message}")
            emptyList()
        }
    }

    private fun ensureOpen(deviceId: Int?, result: MethodChannel.Result) {
        val device = findAudioDevice(deviceId)
        if (device == null) {
            result.success(errMap("no_device"))
            return
        }
        synchronized(lock) {
            val conn = connection
            if (conn != null && openedDevice?.deviceId == device.deviceId) {
                val fd = try {
                    conn.fileDescriptor
                } catch (_: Throwable) {
                    -1
                }
                if (fd >= 0) {
                    result.success(openResult(openedDevice!!, fd))
                    return
                }
            }
        }
        val manager = usbManager
        if (manager == null) {
            result.success(errMap("no_service"))
            return
        }
        val hasPermission = try {
            manager.hasPermission(device)
        } catch (_: Throwable) {
            false
        }
        if (hasPermission) {
            openDeviceAsync(device, result)
            return
        }
        val ctx = appContext
        if (ctx == null) {
            result.success(errMap("no_context"))
            return
        }
        val alreadyWaitingSameDevice: Boolean
        synchronized(lock) {
            alreadyWaitingSameDevice =
                pendingOpens.isNotEmpty() && requestingPermissionDeviceId == device.deviceId
            pendingOpens.add(PendingOpen(device.deviceId, result))
            if (!alreadyWaitingSameDevice) {
                requestingPermissionDeviceId = device.deviceId
            }
        }
        if (alreadyWaitingSameDevice) return
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or
            (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                PendingIntent.FLAG_MUTABLE
            } else {
                0
            })
        val intent = Intent(ACTION_USB_PERMISSION).setPackage(ctx.packageName)
        val pendingIntent = PendingIntent.getBroadcast(ctx, device.deviceId, intent, flags)
        try {
            manager.requestPermission(device, pendingIntent)
            schedulePermissionTimeout()
        } catch (e: Throwable) {
            Log.w(TAG, "requestPermission failed: ${e.message}")
            val pending: List<PendingOpen>
            synchronized(lock) {
                pending = pendingOpens.filter { it.deviceId == device.deviceId }
                pendingOpens.removeAll { it.deviceId == device.deviceId }
                if (requestingPermissionDeviceId == device.deviceId) {
                    requestingPermissionDeviceId = null
                }
            }
            for (p in pending) p.result.success(errMap("permission_request_failed"))
        }
    }

    private fun releaseAsync(result: MethodChannel.Result) {
        Thread {
            closeNative()
            val reattachMode = synchronized(lock) { releaseDeviceLocked() }
            // 给 Linux 内核 snd-usb-audio 驱动与 Android ALSA/PAL 重建
            // /proc/asound/cardX/stream0 留出就绪窗口，防止立即播放时 HAL 报 -38/-22 无声
            if (reattachMode > 0) {
                try {
                    Thread.sleep(if (reattachMode == 2) 450L else 180L)
                } catch (_: InterruptedException) {
                }
            }
            mainHandler.post {
                try {
                    result.success(null)
                } catch (_: Throwable) {
                }
            }
        }.start()
    }

    private fun statusMap(): Map<String, Any?> {
        val manager = usbManager
        val devices = try {
            manager?.deviceList?.values?.filter { isAudioDevice(it) } ?: emptyList()
        } catch (_: Throwable) {
            emptyList()
        }
        val dev = synchronized(lock) { openedDevice } ?: devices.firstOrNull()
        val hasPermission = try {
            devices.any { manager?.hasPermission(it) == true }
        } catch (_: Throwable) {
            false
        }
        return mapOf(
            "connected" to devices.isNotEmpty(),
            "hasPermission" to hasPermission,
            "open" to (synchronized(lock) { connection } != null),
            "name" to (dev?.let { deviceName(it) } ?: ""),
            "vid" to (dev?.vendorId ?: 0),
            "pid" to (dev?.productId ?: 0),
            "deviceCount" to devices.size
        )
    }

    /// 方案 A 探测（可选）：系统层面支持位完美混音属性的格式列表（Android 14+）。
    private fun probeBitPerfect(deviceId: Int?): List<Map<String, Any?>> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE) return emptyList()
        val device = findAudioDevice(deviceId) ?: return emptyList()
        val ctx = appContext ?: return emptyList()
        val am = ctx.getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return emptyList()
        return try {
            val usbOutputs = am.getDevices(AudioManager.GET_DEVICES_OUTPUTS).filter {
                it.type == AudioDeviceInfo.TYPE_USB_DEVICE ||
                    it.type == AudioDeviceInfo.TYPE_USB_HEADSET
            }
            val name = deviceName(device)
            val info = usbOutputs.firstOrNull { it.productName?.toString() == name }
                ?: usbOutputs.firstOrNull()
                ?: return emptyList()
            am.getSupportedMixerAttributes(info)
                .filter {
                    it.mixerBehavior == AudioMixerAttributes.MIXER_BEHAVIOR_BIT_PERFECT
                }
                .map { attrs ->
                    mapOf(
                        "encoding" to attrs.format.encoding,
                        "sampleRate" to attrs.format.sampleRate,
                        "channelMask" to attrs.format.channelMask
                    )
                }
        } catch (e: Throwable) {
            Log.w(TAG, "probeBitPerfect failed: ${e.message}")
            emptyList()
        }
    }

    // ---------------------------------------------------------------------
    // 权限 / 打开 / 释放
    // ---------------------------------------------------------------------

    private fun handlePermissionResult(intent: Intent) {
        val granted = intent.getBooleanExtra(UsbManager.EXTRA_PERMISSION_GRANTED, false)
        val extraDevice = deviceFromIntent(intent)
        cancelPermissionTimeout()
        val pending: List<PendingOpen>
        synchronized(lock) {
            if (extraDevice != null) {
                pending = pendingOpens.filter { it.deviceId == null || it.deviceId == extraDevice.deviceId }
                pendingOpens.removeAll { it.deviceId == null || it.deviceId == extraDevice.deviceId }
                if (requestingPermissionDeviceId == extraDevice.deviceId) {
                    requestingPermissionDeviceId = null
                }
            } else {
                pending = pendingOpens.toList()
                pendingOpens.clear()
                requestingPermissionDeviceId = null
            }
        }
        if (pending.isEmpty()) return
        if (!granted) {
            for (p in pending) p.result.success(errMap("permission_denied"))
            return
        }
        // openDevice / claimInterface 是 binder 调用，放到工作线程避免卡主线程
        Thread {
            val results = mutableListOf<Pair<MethodChannel.Result, Map<String, Any?>>>()
            for (p in pending) {
                val target = findAudioDevice(p.deviceId) ?: extraDevice
                val res = if (target == null) {
                    errMap("no_device")
                } else {
                    synchronized(lock) { openDeviceLocked(target) }
                }
                results.add(p.result to res)
            }
            mainHandler.post {
                for ((res, map) in results) {
                    try {
                        res.success(map)
                    } catch (_: Throwable) {
                    }
                }
            }
        }.start()
    }

    private fun openDeviceAsync(device: UsbDevice, result: MethodChannel.Result) {
        Thread {
            val res = synchronized(lock) { openDeviceLocked(device) }
            mainHandler.post {
                try {
                    result.success(res)
                } catch (_: Throwable) {
                }
            }
        }.start()
    }

    /// 打开设备并强制接管音频接口（调用方需持有 [lock]）。
    private fun openDeviceLocked(device: UsbDevice): Map<String, Any?> {
        val manager = usbManager ?: return errMap("no_service")
        if (connection != null) {
            if (openedDevice?.deviceId == device.deviceId) {
                val fd = try {
                    connection!!.fileDescriptor
                } catch (_: Throwable) {
                    -1
                }
                if (fd >= 0) return openResult(device, fd)
            }
            // 换设备：先关闭 native 线程再释放旧设备，避免 I/O 线程操作已关闭 fd
            closeNative()
            releaseDeviceLocked()
        }
        val conn = try {
            manager.openDevice(device)
        } catch (e: Throwable) {
            Log.w(TAG, "openDevice failed: ${e.message}")
            null
        } ?: return errMap("open_failed")

        // Android 的 UsbDevice.getInterface() 会把同一接口的各个 alt setting
        // 作为独立条目返回；这里只取每个接口 id 的 alt 0 声明一次。
        val seenIds = mutableSetOf<Int>()
        val audioIfaces = (0 until device.interfaceCount)
            .map { device.getInterface(it) }
            .filter {
                it.interfaceClass == UsbConstants.USB_CLASS_AUDIO &&
                    it.alternateSetting == 0 &&
                    seenIds.add(it.id)
            }
            .sortedBy { if (it.interfaceSubclass == AUDIO_SUBCLASS_CONTROL) 0 else 1 }
        if (audioIfaces.isEmpty()) {
            try {
                conn.close()
            } catch (_: Throwable) {
            }
            return errMap("no_audio_interface")
        }

        val claimed = mutableListOf<UsbInterface>()
        var acClaimed = false
        var asClaimed = 0
        for (iface in audioIfaces) {
            val ok = try {
                conn.claimInterface(iface, true)
            } catch (e: Throwable) {
                Log.w(TAG, "claimInterface(${iface.id}) threw: ${e.message}")
                false
            }
            if (ok) {
                claimed.add(iface)
                if (iface.interfaceSubclass == AUDIO_SUBCLASS_CONTROL) acClaimed = true
                if (iface.interfaceSubclass == AUDIO_SUBCLASS_STREAMING) asClaimed++
            } else {
                Log.w(
                    TAG,
                    "claimInterface failed: id=${iface.id} class=${iface.interfaceClass} " +
                        "subclass=${iface.interfaceSubclass} alt=${iface.alternateSetting}"
                )
            }
        }
        if (!acClaimed || asClaimed == 0) {
            for (iface in claimed) {
                try {
                    conn.releaseInterface(iface)
                } catch (_: Throwable) {
                }
            }
            try {
                conn.close()
            } catch (_: Throwable) {
            }
            return errMap("claim_failed")
        }
        val fd = try {
            conn.fileDescriptor
        } catch (_: Throwable) {
            -1
        }
        if (fd < 0) {
            for (iface in claimed) {
                try {
                    conn.releaseInterface(iface)
                } catch (_: Throwable) {
                }
            }
            try {
                conn.close()
            } catch (_: Throwable) {
            }
            return errMap("no_fd")
        }
        connection = conn
        openedDevice = device
        claimedInterfaces.clear()
        claimedInterfaces.addAll(claimed)
        return openResult(device, fd)
    }

    /// 释放接口、重新绑定内核 snd-usb-audio 驱动并关闭连接（调用方需持有 [lock]）。
    /// 返回值：1 = USBDEVFS_CONNECT 成功，2 = USBDEVFS_RESET 回退成功，0 = 无需/未确认。
    private fun releaseDeviceLocked(): Int {
        val conn = connection
        connection = null
        openedDevice = null
        val ifaces = claimedInterfaces.toList()
        claimedInterfaces.clear()
        if (conn == null) return 0
        val fd = try {
            conn.fileDescriptor
        } catch (_: Throwable) {
            -1
        }
        val ifaceIds = IntArray(ifaces.size) { ifaces[it].id }
        // 按逆序释放接口：先释放所有 Audio Streaming (AS)，最后释放 Audio Control (AC)。
        // 部分内核/HAL 在 releaseInterface(AC) 时会同步触发 snd-usb-audio 重绑；若此时
        // AS 仍被 usbfs 占用，驱动只能建出 controlC1 而漏建 pcmC1D0p / stream0，导致无声。
        for (iface in ifaces.asReversed()) {
            try {
                conn.releaseInterface(iface)
            } catch (_: Throwable) {
            }
        }
        var reattachMode = 0
        if (fd >= 0 && ifaceIds.isNotEmpty()) {
            reattachMode = reattachKernelDriverNative(fd, ifaceIds)
        }
        try {
            conn.close()
        } catch (_: Throwable) {
        }
        return reattachMode
    }

    private fun schedulePermissionTimeout() {
        cancelPermissionTimeout()
        val runnable = Runnable {
            val pending: List<PendingOpen>
            synchronized(lock) {
                pending = pendingOpens.toList()
                pendingOpens.clear()
                requestingPermissionDeviceId = null
            }
            for (p in pending) {
                try {
                    p.result.success(errMap("permission_timeout"))
                } catch (_: Throwable) {
                }
            }
        }
        permissionTimeout = runnable
        mainHandler.postDelayed(runnable, PERMISSION_TIMEOUT_MS)
    }

    private fun cancelPermissionTimeout() {
        permissionTimeout?.let { mainHandler.removeCallbacks(it) }
        permissionTimeout = null
    }

    // ---------------------------------------------------------------------
    // 广播 / 事件 / 工具
    // ---------------------------------------------------------------------

    private fun registerReceiverLocked(ctx: Context) {
        if (receiverRegistered) return
        val filter = IntentFilter().apply {
            addAction(ACTION_USB_PERMISSION)
            addAction(UsbManager.ACTION_USB_DEVICE_ATTACHED)
            addAction(UsbManager.ACTION_USB_DEVICE_DETACHED)
        }
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                ctx.registerReceiver(usbReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                ctx.registerReceiver(usbReceiver, filter)
            }
            receiverRegistered = true
        } catch (e: Throwable) {
            Log.w(TAG, "registerReceiver failed: ${e.message}")
        }
    }

    private fun unregisterReceiverLocked() {
        val ctx = appContext ?: return
        if (!receiverRegistered) return
        try {
            ctx.unregisterReceiver(usbReceiver)
        } catch (_: Throwable) {
        }
        receiverRegistered = false
    }

    private fun emitEvent(type: String, device: UsbDevice) {
        val ch = channel ?: return
        try {
            ch.invokeMethod(
                "usbEvent",
                mapOf("type" to type, "device" to deviceMap(device))
            )
        } catch (e: Throwable) {
            Log.w(TAG, "emitEvent($type) failed: ${e.message}")
        }
    }

    private fun deviceMap(device: UsbDevice): Map<String, Any?> = mapOf(
        "id" to device.deviceId,
        "name" to deviceName(device),
        "vid" to device.vendorId,
        "pid" to device.productId,
        "hasPermission" to (usbManager?.hasPermission(device) ?: false)
    )

    private fun openResult(device: UsbDevice, fd: Int): Map<String, Any?> = mapOf(
        "ok" to true,
        "fd" to fd,
        "name" to deviceName(device),
        "vid" to device.vendorId,
        "pid" to device.productId,
        "deviceId" to device.deviceId
    )

    private fun errMap(code: String): Map<String, Any?> = mapOf("ok" to false, "error" to code)

    private fun isAudioDevice(device: UsbDevice): Boolean {
        return try {
            for (i in 0 until device.interfaceCount) {
                if (device.getInterface(i).interfaceClass == UsbConstants.USB_CLASS_AUDIO) {
                    return true
                }
            }
            false
        } catch (_: Throwable) {
            false
        }
    }

    private fun deviceName(device: UsbDevice): String {
        val product = try {
            device.productName
        } catch (_: Throwable) {
            null
        }
        if (!product.isNullOrBlank()) return product
        return try {
            device.deviceName
        } catch (_: Throwable) {
            "USB DAC"
        }
    }

    private fun audioDevices(): List<UsbDevice> {
        return try {
            usbManager?.deviceList?.values?.filter { isAudioDevice(it) } ?: emptyList()
        } catch (_: Throwable) {
            emptyList()
        }
    }

    private fun findAudioDevice(deviceId: Int?): UsbDevice? {
        val devices = audioDevices()
        if (devices.isEmpty()) return null
        if (deviceId != null) {
            return devices.firstOrNull { it.deviceId == deviceId }
        }
        val manager = usbManager
        return devices.firstOrNull { manager?.hasPermission(it) == true } ?: devices.first()
    }

    private fun parseDeviceId(value: Any?): Int? {
        return when (value) {
            is Int -> value
            is Long -> value.toInt()
            is Number -> value.toInt()
            is String -> value.toIntOrNull()
            else -> null
        }
    }

    private fun deviceFromIntent(intent: Intent): UsbDevice? {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                intent.getParcelableExtra(UsbManager.EXTRA_DEVICE, UsbDevice::class.java)
            } else {
                @Suppress("DEPRECATION")
                intent.getParcelableExtra(UsbManager.EXTRA_DEVICE)
            }
        } catch (_: Throwable) {
            null
        }
    }

    private fun ensureNativeLoaded() {
        if (nativeLoadAttempted) return
        nativeLoadAttempted = true
        try {
            System.loadLibrary("coriander_usb")
            nativeLoaded.set(true)
        } catch (e: Throwable) {
            Log.w(TAG, "load libcoriander_usb failed: ${e.message}")
        }
    }

    private fun closeNative() {
        if (!nativeLoaded.get()) return
        try {
            nativeCloseUsb()
        } catch (e: Throwable) {
            Log.w(TAG, "nativeCloseUsb failed: ${e.message}")
        }
    }

    private fun reattachKernelDriverNative(fd: Int, ifaceIds: IntArray): Int {
        ensureNativeLoaded()
        if (!nativeLoaded.get()) return 0
        return try {
            nativeReattachKernelDriver(fd, ifaceIds)
        } catch (e: Throwable) {
            Log.w(TAG, "nativeReattachKernelDriver failed: ${e.message}")
            0
        }
    }
}
