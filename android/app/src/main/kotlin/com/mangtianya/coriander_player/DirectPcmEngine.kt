package com.mangtianya.coriander_player

import android.annotation.SuppressLint
import android.content.Context
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRouting
import android.media.AudioTrack
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.util.Log
import java.util.concurrent.TimeUnit
import java.util.concurrent.locks.ReentrantLock

/**
 * Android 高清直出（Direct PCM）原生输出引擎。
 *
 * 架构与 USB 独占对称：
 * - BASS 只负责将任意格式（FLAC/APE/WV/ALAC/DSD/MP3/网络流）解码为 Float32 PCM；
 * - 本引擎默认以音源原始采样率 + 高精度位深（优先 PCM_24BIT_PACKED / PCM_32BIT / PCM_FLOAT）
 *   向系统 AudioPolicy 请求 AudioTrack 输出（PERFORMANCE_MODE_NONE，避免被强行拉入 FastMixer），
 *   并在 API 29+/33+ 主动探测系统是否支持 direct_pcm 直出；
 * - 实际是否命中 DirectOutputThread 及最终采样率由 Android 系统决定，不支持时优雅降级编码，
 *   并把系统真实分配的参数与路由设备实时同步回 C 原子状态供 Dart 界面展示。
 */
object DirectPcmEngine {
    private const val TAG = "CorianderDirectPcm"

    private const val ENC_UNKNOWN = 0
    private const val ENC_PCM_16 = 1
    private const val ENC_PCM_24 = 2
    private const val ENC_PCM_32 = 3
    private const val ENC_PCM_FLOAT = 4

    private const val OK = 0
    private const val ERR_UNAVAILABLE = -1
    private const val ERR_INVALID_FORMAT = -2
    private const val ERR_OPEN_FAILED = -3
    private const val ERR_NOT_OPEN = -4
    private const val ERR_SEEK_FAILED = -5
    private const val ERR_DEAD_OBJECT = -6 // AudioTrack.ERROR_DEAD_OBJECT (API 24)

    private val lifecycleLock = Any()
    private val cmdLock = ReentrantLock()
    private val cmdCond = cmdLock.newCondition()

    @Volatile
    private var nativeReady = false

    @Volatile
    private var opened = false

    @Volatile
    private var running = false

    @Volatile
    private var started = false

    @Volatile
    private var paused = true

    @Volatile
    private var drained = false

    @Volatile
    private var activeTrack: AudioTrack? = null

    private var workerThread: Thread? = null
    private var routingListener: Any? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    // 当前打开会话参数
    private var curChannel: Int = 0
    private var curSourceRate: Int = 0
    private var curRate: Int = 0
    private var curChannels: Int = 2
    private var curBits: Int = 16
    private var curEncCode: Int = ENC_UNKNOWN
    private var curAndroidEnc: Int = AudioFormat.ENCODING_PCM_16BIT
    private var curBytesPerSample: Int = 2
    private var curIsDirect: Boolean = false
    private var curDeviceName: String = ""
    private var curSessionId: Int = 0
    private var curBufferMs: Int = 0
    private var curBufferCapacityFrames: Long = 0L
    private var routingRev: Int = 0

    private const val CMD_NONE = 0
    private const val CMD_SEEK = 1
    private const val CMD_SET_CHANNEL = 2

    // 同步控制命令（由播放线程执行并应答，保证 BASS 解码句柄单线程独占访问）
    private var cmdType: Int = CMD_NONE
    private var cmdChannelArg: Int = 0
    private var cmdSeekArg: Double = 0.0
    private var cmdResult: Int = OK
    private var cmdSeq: Int = 0
    private var cmdAckSeq: Int = 0

    private data class Candidate(
        val androidEncoding: Int,
        val encCode: Int,
        val bits: Int,
        val bytesPerSample: Int,
    )

    private external fun nativeRegisterClass(): Int

    private external fun nativeUpdateState(
        started: Int,
        drained: Int,
        rate: Int,
        sourceRate: Int,
        channels: Int,
        bits: Int,
        encoding: Int,
        isDirect: Int,
        routingRev: Int,
        sessionId: Int,
        bufferMs: Int,
        deviceName: String?,
    )

    private external fun nativeUpdateBufferMs(bufferMs: Int)

    private external fun nativeBassDecode(
        channel: Int,
        outBytes: ByteArray,
        encoding: Int,
        channels: Int,
        maxFrames: Int,
    ): Int

    private external fun nativeBassDecodeFloat(
        channel: Int,
        outFloats: FloatArray,
        channels: Int,
        maxFrames: Int,
    ): Int

    private external fun nativeBassSeek(channel: Int, seconds: Double): Int

    fun ensureNativeInit(@Suppress("UNUSED_PARAMETER") context: Context) {
        if (nativeReady) return
        synchronized(lifecycleLock) {
            if (nativeReady) return
            try {
                System.loadLibrary("coriander_usb")
                val r = nativeRegisterClass()
                nativeReady = (r == 0)
                if (!nativeReady) {
                    Log.w(TAG, "nativeRegisterClass returned $r")
                }
            } catch (e: Throwable) {
                Log.w(TAG, "load coriander_usb for DirectPcm failed: ${e.message}")
            }
            Unit
        }
    }

    private fun pushState() {
        if (!nativeReady) return
        try {
            nativeUpdateState(
                if (opened && started && !paused) 1 else 0,
                if (drained) 1 else 0,
                curRate,
                curSourceRate,
                curChannels,
                curBits,
                curEncCode,
                if (curIsDirect) 1 else 0,
                routingRev,
                curSessionId,
                curBufferMs,
                curDeviceName,
            )
        } catch (_: Throwable) {
        }
    }

    private fun buildAudioAttributes(): AudioAttributes {
        return AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_MEDIA)
            .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
            .build()
    }

    @SuppressLint("NewApi")
    private fun buildCandidates(sourceBits: Int): List<Candidate> {
        val pcm16 = Candidate(AudioFormat.ENCODING_PCM_16BIT, ENC_PCM_16, 16, 2)
        val pcmFloat = Candidate(AudioFormat.ENCODING_PCM_FLOAT, ENC_PCM_FLOAT, 32, 4)
        val list = mutableListOf<Candidate>()
        val pcm24 = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            Candidate(AudioFormat.ENCODING_PCM_24BIT_PACKED, ENC_PCM_24, 24, 3)
        } else null
        val pcm32 = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            Candidate(AudioFormat.ENCODING_PCM_32BIT, ENC_PCM_32, 32, 4)
        } else null

        // 优先尝试 32 位浮点 PCM（API 21+ 全版本原生支持，与 BASS 32-bit Float
        // 解码输出零量化直连，可无损承载 16/24/32 位音源并保留响度平衡动态余量）；
        // 若 HAL 仅对整型编码开放 direct_pcm，Pass 1 会按序自动匹配 24/32/16 位整型。
        list.add(pcmFloat)
        if (sourceBits >= 32) {
            if (pcm32 != null) list.add(pcm32)
            if (pcm24 != null) list.add(pcm24)
            list.add(pcm16)
        } else if (sourceBits >= 24) {
            if (pcm24 != null) list.add(pcm24)
            if (pcm32 != null) list.add(pcm32)
            list.add(pcm16)
        } else {
            if (pcm24 != null) list.add(pcm24)
            if (pcm32 != null) list.add(pcm32)
            list.add(pcm16)
        }
        return list
    }

    @SuppressLint("NewApi")
    private fun isFormatDirectSupported(format: AudioFormat, attrs: AudioAttributes): Boolean {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                val support = AudioManager.getDirectPlaybackSupport(format, attrs)
                support != AudioManager.DIRECT_PLAYBACK_NOT_SUPPORTED
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                @Suppress("DEPRECATION")
                AudioTrack.isDirectPlaybackSupported(format, attrs)
            } else {
                false
            }
        } catch (_: Throwable) {
            false
        }
    }

    @SuppressLint("NewApi")
    private fun tryBuildTrack(
        rate: Int,
        channelMask: Int,
        channels: Int,
        candidate: Candidate,
        attrs: AudioAttributes,
    ): AudioTrack? {
        val format = try {
            AudioFormat.Builder()
                .setSampleRate(rate)
                .setChannelMask(channelMask)
                .setEncoding(candidate.androidEncoding)
                .build()
        } catch (_: Throwable) {
            return null
        }

        val minBuf = try {
            AudioTrack.getMinBufferSize(rate, channelMask, candidate.androidEncoding)
        } catch (_: Throwable) {
            return null
        }
        if (minBuf <= 0) return null

        val frameBytes = channels * candidate.bytesPerSample
        val targetBytes = ((rate.toLong() * 120L) / 1000L * frameBytes.toLong())
            .coerceAtMost(2L * 1024L * 1024L)
            .toInt()
        val rawSize = maxOf(minBuf * 2, targetBytes)
        val bufSize = ((rawSize + frameBytes - 1) / frameBytes) * frameBytes

        val track = try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                val builder = AudioTrack.Builder()
                    .setAudioAttributes(attrs)
                    .setAudioFormat(format)
                    .setTransferMode(AudioTrack.MODE_STREAM)
                    .setBufferSizeInBytes(bufSize)
                // 关键：显式使用 PERFORMANCE_MODE_NONE，避免被系统强行拉入 FastMixer 重采样，
                // 让 AudioPolicy 优先分配 direct_pcm / DirectOutputThread。
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    builder.setPerformanceMode(AudioTrack.PERFORMANCE_MODE_NONE)
                }
                builder.build()
            } else {
                @Suppress("DEPRECATION")
                AudioTrack(
                    attrs,
                    format,
                    bufSize,
                    AudioTrack.MODE_STREAM,
                    AudioManager.AUDIO_SESSION_ID_GENERATE,
                )
            }
        } catch (e: Throwable) {
            Log.w(TAG, "build AudioTrack(${rate}Hz, enc=${candidate.encCode}) failed: ${e.message}")
            return null
        }

        if (track.state != AudioTrack.STATE_INITIALIZED) {
            try {
                track.release()
            } catch (_: Throwable) {
            }
            return null
        }
        return track
    }

    @SuppressLint("NewApi")
    private fun readRoutedDeviceName(track: AudioTrack): String {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return ""
        return try {
            val dev = track.routedDevice ?: return ""
            val name = dev.productName?.toString()?.trim() ?: ""
            if (name.isNotEmpty()) name else deviceTypeLabel(dev.type)
        } catch (_: Throwable) {
            ""
        }
    }

    @SuppressLint("NewApi")
    private fun deviceTypeLabel(type: Int): String {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return ""
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            type == AudioDeviceInfo.TYPE_USB_HEADSET
        ) {
            return "USB 音频设备"
        }
        return when (type) {
            AudioDeviceInfo.TYPE_BUILTIN_SPEAKER -> "内置扬声器"
            AudioDeviceInfo.TYPE_WIRED_HEADSET,
            AudioDeviceInfo.TYPE_WIRED_HEADPHONES -> "有线耳机"
            AudioDeviceInfo.TYPE_BLUETOOTH_A2DP -> "蓝牙音频"
            AudioDeviceInfo.TYPE_USB_DEVICE -> "USB 音频设备"
            else -> ""
        }
    }

    @SuppressLint("NewApi")
    private fun closeLocked() {
        if (!opened) return
        val track = activeTrack
        val thread = workerThread

        running = false
        started = false
        paused = true
        cmdLock.lock()
        try {
            cmdCond.signalAll()
        } finally {
            cmdLock.unlock()
        }
        // 立刻 pause + flush 以解除音频线程中可能阻塞的 AudioTrack.write
        if (track != null) {
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                    (routingListener as? AudioRouting.OnRoutingChangedListener)?.let {
                        track.removeOnRoutingChangedListener(it)
                    }
                }
            } catch (_: Throwable) {
            }
            routingListener = null
            try {
                track.pause()
            } catch (_: Throwable) {
            }
            try {
                track.flush()
            } catch (_: Throwable) {
            }
        }

        if (thread != null) {
            try {
                thread.join(2000)
            } catch (_: Throwable) {
            }
        }
        workerThread = null

        if (track != null) {
            try {
                track.release()
            } catch (_: Throwable) {
            }
        }
        activeTrack = null
        opened = false
        drained = false
        curChannel = 0
        curRate = 0
        curSourceRate = 0
        curChannels = 0
        curBits = 0
        curEncCode = ENC_UNKNOWN
        curIsDirect = false
        curDeviceName = ""
        curSessionId = 0
        curBufferMs = 0
        curBufferCapacityFrames = 0L
        pushState()
    }

    @JvmStatic
    @SuppressLint("NewApi")
    fun open(srcRate: Int, srcChans: Int, srcBits: Int, bassChannel: Int): Int {
        synchronized(lifecycleLock) {
            if (opened) closeLocked()
            if (srcRate <= 0 || srcChans <= 0 || srcChans > 2 || bassChannel == 0) {
                return ERR_INVALID_FORMAT
            }
            val channelMask = if (srcChans == 1) {
                AudioFormat.CHANNEL_OUT_MONO
            } else {
                AudioFormat.CHANNEL_OUT_STEREO
            }
            val attrs = buildAudioAttributes()
            val candidates = buildCandidates(srcBits)

            var chosenTrack: AudioTrack? = null
            var chosenCand: Candidate? = null
            var chosenDirect = false

            // Pass 1：优先选择系统明确支持 direct_pcm（DirectOutputThread）的高精度编码
            for (cand in candidates) {
                val fmt = try {
                    AudioFormat.Builder()
                        .setSampleRate(srcRate)
                        .setChannelMask(channelMask)
                        .setEncoding(cand.androidEncoding)
                        .build()
                } catch (_: Throwable) {
                    continue
                }
                if (!isFormatDirectSupported(fmt, attrs)) continue
                val t = tryBuildTrack(srcRate, channelMask, srcChans, cand, attrs)
                if (t != null) {
                    chosenTrack = t
                    chosenCand = cand
                    chosenDirect = true
                    break
                }
            }

            // Pass 2：若当前输出设备未声明 direct_pcm（如外放喇叭/部分蓝牙），
            // 仍默认以音源原始采样率创建 AudioTrack，由系统音频策略决定实际输出采样率与路径。
            if (chosenTrack == null) {
                for (cand in candidates) {
                    val t = tryBuildTrack(srcRate, channelMask, srcChans, cand, attrs)
                    if (t != null) {
                        chosenTrack = t
                        chosenCand = cand
                        val actualFmt = try {
                            AudioFormat.Builder()
                                .setSampleRate(t.sampleRate)
                                .setChannelMask(channelMask)
                                .setEncoding(cand.androidEncoding)
                                .build()
                        } catch (_: Throwable) {
                            null
                        }
                        chosenDirect = actualFmt != null && isFormatDirectSupported(actualFmt, attrs)
                        break
                    }
                }
            }

            val track = chosenTrack ?: return ERR_OPEN_FAILED
            val cand = chosenCand ?: return ERR_OPEN_FAILED

            // 防止异常 ROM 强行创建出与源采样率不同的 AudioTrack 导致播放变速；
            // 若系统拒绝源采样率则返回失败，由 Dart 自动回退到 BASS 共享输出重采样。
            val actualRate = track.sampleRate
            if (actualRate != srcRate) {
                Log.w(TAG, "AudioTrack rate mismatch: requested=$srcRate actual=$actualRate")
                try {
                    track.release()
                } catch (_: Throwable) {
                }
                return ERR_OPEN_FAILED
            }

            activeTrack = track
            curChannel = bassChannel
            curSourceRate = srcRate
            curRate = actualRate
            curChannels = srcChans
            curBits = cand.bits
            curEncCode = cand.encCode
            curAndroidEnc = cand.androidEncoding
            curBytesPerSample = cand.bytesPerSample
            curIsDirect = chosenDirect
            curDeviceName = readRoutedDeviceName(track)
            curSessionId = try {
                track.audioSessionId
            } catch (_: Throwable) {
                0
            }
            val capFrames = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                try {
                    track.bufferSizeInFrames.toLong()
                } catch (_: Throwable) {
                    0L
                }
            } else {
                0L
            }
            curBufferCapacityFrames = capFrames
            curBufferMs = if (capFrames > 0L && actualRate > 0) {
                ((capFrames * 1000L) / actualRate.toLong()).toInt()
            } else {
                0
            }
            opened = true
            running = true
            started = false
            paused = true
            drained = false

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                val listener = object : AudioRouting.OnRoutingChangedListener {
                    override fun onRoutingChanged(router: AudioRouting?) {
                        val t = router as? AudioTrack ?: return
                        if (t !== activeTrack) return
                        val newName = readRoutedDeviceName(t)
                        val fmt = try {
                            AudioFormat.Builder()
                                .setSampleRate(curRate)
                                .setChannelMask(channelMask)
                                .setEncoding(curAndroidEnc)
                                .build()
                        } catch (_: Throwable) {
                            null
                        }
                        val newDirect = fmt != null && isFormatDirectSupported(fmt, attrs)
                        if (newName != curDeviceName || newDirect != curIsDirect) {
                            curDeviceName = newName
                            curIsDirect = newDirect
                            routingRev++
                            pushState()
                        }
                    }
                }
                routingListener = listener
                try {
                    track.addOnRoutingChangedListener(listener, mainHandler)
                } catch (_: Throwable) {
                }
            }

            pushState()

            val t = Thread({ audioLoop(track) }, "CorianderDirectPcm")
            workerThread = t
            t.start()

            Log.i(
                TAG,
                "opened DirectPCM ${curRate}Hz/${curChannels}ch/${curBits}bit " +
                    "enc=${curEncCode} direct=$curIsDirect device=$curDeviceName"
            )
            return OK
        }
    }

    @JvmStatic
    fun start(): Int {
        synchronized(lifecycleLock) {
            if (!opened) return ERR_NOT_OPEN
            val track = activeTrack ?: return ERR_NOT_OPEN
            paused = false
            started = true
            drained = false
            try {
                track.play()
            } catch (e: Throwable) {
                Log.w(TAG, "AudioTrack.play failed: ${e.message}")
                return ERR_OPEN_FAILED
            }
            if (curDeviceName.isEmpty()) {
                val dev = readRoutedDeviceName(track)
                if (dev.isNotEmpty()) curDeviceName = dev
            }
            cmdLock.lock()
            try {
                cmdCond.signalAll()
            } finally {
                cmdLock.unlock()
            }
            pushState()
            return OK
        }
    }

    @JvmStatic
    fun pause(): Int {
        synchronized(lifecycleLock) {
            if (!opened) return ERR_NOT_OPEN
            val track = activeTrack ?: return ERR_NOT_OPEN
            paused = true
            try {
                track.pause()
            } catch (e: Throwable) {
                Log.w(TAG, "AudioTrack.pause failed: ${e.message}")
            }
            cmdLock.lock()
            try {
                cmdCond.signalAll()
            } finally {
                cmdLock.unlock()
            }
            pushState()
            return OK
        }
    }

    private fun runSyncCommandLocked(type: Int, chArg: Int, seekArg: Double): Int {
        if (!opened) return ERR_NOT_OPEN
        val track = activeTrack
        // 立刻暂停并清空硬件缓冲，既消除旧音尾音，又瞬间唤醒阻塞中的 AudioTrack.write
        if (track != null) {
            try {
                track.pause()
            } catch (_: Throwable) {
            }
            try {
                track.flush()
            } catch (_: Throwable) {
            }
        }
        val targetSeq: Int
        cmdLock.lock()
        try {
            cmdType = type
            cmdChannelArg = chArg
            cmdSeekArg = seekArg
            cmdSeq++
            targetSeq = cmdSeq
            cmdCond.signalAll()
            val deadline = System.currentTimeMillis() + 2000L
            while (running && cmdAckSeq < targetSeq) {
                val rem = deadline - System.currentTimeMillis()
                if (rem <= 0L) break
                try {
                    cmdCond.await(rem, TimeUnit.MILLISECONDS)
                } catch (_: InterruptedException) {
                    break
                }
            }
            return cmdResult
        } finally {
            cmdLock.unlock()
        }
    }

    @JvmStatic
    fun seek(seconds: Double): Int {
        synchronized(lifecycleLock) {
            if (!opened) return ERR_NOT_OPEN
            if (seconds.isNaN() || seconds.isInfinite() || seconds < 0.0) {
                return ERR_INVALID_FORMAT
            }
            return runSyncCommandLocked(CMD_SEEK, 0, seconds)
        }
    }

    @JvmStatic
    fun setChannel(bassChannel: Int): Int {
        synchronized(lifecycleLock) {
            if (!opened) return ERR_NOT_OPEN
            return runSyncCommandLocked(CMD_SET_CHANNEL, bassChannel, 0.0)
        }
    }

    @JvmStatic
    fun close() {
        synchronized(lifecycleLock) {
            closeLocked()
        }
    }

    @SuppressLint("NewApi")
    private fun audioLoop(track: AudioTrack) {
        try {
            Process.setThreadPriority(Process.THREAD_PRIORITY_URGENT_AUDIO)
        } catch (_: Throwable) {
        }

        val channels = curChannels
        val encCode = curEncCode
        val bytesPerSample = curBytesPerSample
        val frameBytes = channels * bytesPerSample
        val rate = curRate
        // 每次拉取约 20ms 音频，兼顾低 CPU 占用与极速切歌/seek 响应
        val chunkFrames = (rate / 50).coerceIn(256, 8192)
        val isFloatEnc = (encCode == ENC_PCM_FLOAT)
        val outBuf = if (isFloatEnc) ByteArray(0) else ByteArray(chunkFrames * frameBytes)
        val outFloats = if (isFloatEnc) FloatArray(chunkFrames * channels) else FloatArray(0)

        var eof = false
        var framesWritten: Long = 0L
        var drainDeadlineMs: Long = 0L
        var lastBufReportMs: Long = 0L
        val capFrames = curBufferCapacityFrames

        while (running) {
            // 1. 优先响应同步控制命令（seek / setChannel）
            var handledCmd = false
            cmdLock.lock()
            try {
                if (cmdSeq > cmdAckSeq) {
                    val type = cmdType
                    val chArg = cmdChannelArg
                    val seekArg = cmdSeekArg
                    cmdType = CMD_NONE
                    var res = OK
                    if (type == CMD_SEEK) {
                        val ch = curChannel
                        res = if (ch != 0) nativeBassSeek(ch, seekArg) else ERR_NOT_OPEN
                        if (res == OK) {
                            eof = false
                            drained = false
                            framesWritten = 0L
                            drainDeadlineMs = 0L
                            if (!paused && started) {
                                try {
                                    track.play()
                                } catch (_: Throwable) {
                                }
                            }
                            pushState()
                        }
                    } else if (type == CMD_SET_CHANNEL) {
                        curChannel = chArg
                        eof = false
                        drained = false
                        framesWritten = 0L
                        drainDeadlineMs = 0L
                        if (chArg != 0 && !paused && started) {
                            try {
                                track.play()
                            } catch (_: Throwable) {
                            }
                        }
                        pushState()
                    }
                    cmdResult = res
                    cmdAckSeq = cmdSeq
                    cmdCond.signalAll()
                    handledCmd = true
                }
            } finally {
                cmdLock.unlock()
            }
            if (handledCmd) continue

            // 2. 暂停或无解码通道时休眠等待唤醒
            val ch = curChannel
            if (paused || !started || ch == 0) {
                cmdLock.lock()
                try {
                    if (running && cmdSeq == cmdAckSeq && (paused || !started || curChannel == 0)) {
                        try {
                            cmdCond.await(50, TimeUnit.MILLISECONDS)
                        } catch (_: InterruptedException) {
                        }
                    }
                } finally {
                    cmdLock.unlock()
                }
                continue
            }

            // 3. EOF 后等待硬件缓冲区平稳排空，再通知 Dart 切下一曲
            if (eof) {
                if (!drained) {
                    val head = track.playbackHeadPosition.toLong() and 0xFFFFFFFFL
                    val now = System.currentTimeMillis()
                    if (drainDeadlineMs == 0L) {
                        val remFrames = (framesWritten - head).coerceIn(0L, rate.toLong())
                        val remMs = (remFrames * 1000L) / rate.toLong()
                        drainDeadlineMs = now + remMs.coerceAtMost(280L) + 60L
                    }
                    if (head >= framesWritten || now >= drainDeadlineMs) {
                        drained = true
                        pushState()
                    }
                }
                cmdLock.lock()
                try {
                    if (running && cmdSeq == cmdAckSeq) {
                        try {
                            cmdCond.await(20, TimeUnit.MILLISECONDS)
                        } catch (_: InterruptedException) {
                        }
                    }
                } finally {
                    cmdLock.unlock()
                }
                continue
            }

            // 4. 从 BASS 拉取 Float PCM 并在 C 层无分配打包为目标编码
            if (isFloatEnc) {
                val gotFloats = nativeBassDecodeFloat(ch, outFloats, channels, chunkFrames)
                if (gotFloats < 0) {
                    eof = true
                    drainDeadlineMs = 0L
                    continue
                }
                if (gotFloats == 0) {
                    cmdLock.lock()
                    try {
                        if (running && cmdSeq == cmdAckSeq) {
                            try {
                                cmdCond.await(10, TimeUnit.MILLISECONDS)
                            } catch (_: InterruptedException) {
                            }
                        }
                    } finally {
                        cmdLock.unlock()
                    }
                    continue
                }

                // 5a. 32 位浮点 PCM 必须走 AudioTrack.write(float[], ...)（API 21+）
                var fOffset = 0
                while (fOffset < gotFloats && running && !paused && cmdSeq == cmdAckSeq) {
                    val written = try {
                        track.write(
                            outFloats,
                            fOffset,
                            gotFloats - fOffset,
                            AudioTrack.WRITE_BLOCKING,
                        )
                    } catch (_: Throwable) {
                        -1
                    }
                    if (written <= 0) {
                        if (written == ERR_DEAD_OBJECT) {
                            routingRev++
                            pushState()
                            cmdLock.lock()
                            try {
                                if (running && cmdSeq == cmdAckSeq) {
                                    try {
                                        cmdCond.await(50, TimeUnit.MILLISECONDS)
                                    } catch (_: InterruptedException) {
                                    }
                                }
                            } finally {
                                cmdLock.unlock()
                            }
                        }
                        break
                    }
                    fOffset += written
                    framesWritten += (written / channels).toLong()
                }
            } else {
                val gotBytes = nativeBassDecode(ch, outBuf, encCode, channels, chunkFrames)
                if (gotBytes < 0) {
                    eof = true
                    drainDeadlineMs = 0L
                    continue
                }
                if (gotBytes == 0) {
                    // 网络流暂时缓冲中，短暂休眠避免空转
                    cmdLock.lock()
                    try {
                        if (running && cmdSeq == cmdAckSeq) {
                            try {
                                cmdCond.await(10, TimeUnit.MILLISECONDS)
                            } catch (_: InterruptedException) {
                            }
                        }
                    } finally {
                        cmdLock.unlock()
                    }
                    continue
                }

                // 5b. 整型 PCM（16/24/32-bit）写入 AudioTrack
                var offset = 0
                while (offset < gotBytes && running && !paused && cmdSeq == cmdAckSeq) {
                    val written = try {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                            track.write(outBuf, offset, gotBytes - offset, AudioTrack.WRITE_BLOCKING)
                        } else {
                            track.write(outBuf, offset, gotBytes - offset)
                        }
                    } catch (_: Throwable) {
                        -1
                    }
                    if (written <= 0) {
                        if (written == ERR_DEAD_OBJECT) {
                            routingRev++
                            pushState()
                            cmdLock.lock()
                            try {
                                if (running && cmdSeq == cmdAckSeq) {
                                    try {
                                        cmdCond.await(50, TimeUnit.MILLISECONDS)
                                    } catch (_: InterruptedException) {
                                    }
                                }
                            } finally {
                                cmdLock.unlock()
                            }
                        }
                        break
                    }
                    offset += written
                    framesWritten += (written / frameBytes).toLong()
                }
            }
            if (rate > 0) {
                val nowMs = System.currentTimeMillis()
                if (nowMs - lastBufReportMs >= 200L) {
                    lastBufReportMs = nowMs
                    val head = track.playbackHeadPosition.toLong() and 0xFFFFFFFFL
                    val maxF = if (capFrames > 0L) capFrames else rate.toLong()
                    val bufferedF = (framesWritten - head).coerceIn(0L, maxF)
                    val ms = ((bufferedF * 1000L) / rate.toLong()).toInt()
                    curBufferMs = ms
                    if (nativeReady) {
                        try {
                            nativeUpdateBufferMs(ms)
                        } catch (_: Throwable) {
                        }
                    }
                }
            }
            if (curDeviceName.isEmpty() && framesWritten > 0L) {
                val dev = readRoutedDeviceName(track)
                if (dev.isNotEmpty()) {
                    curDeviceName = dev
                    pushState()
                }
            }
        }
    }
}
