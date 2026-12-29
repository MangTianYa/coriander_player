import 'package:coriander_player/play_service/signal_path.dart';
import 'package:coriander_player/src/bass/bass.dart' as bass_const;
import 'package:coriander_player/src/bass/bass_player.dart';
import 'package:coriander_player/src/bass/direct_pcm.dart';
import 'package:coriander_player/src/bass/usb_exclusive_format.dart';
import 'package:flutter_test/flutter_test.dart';

SignalPathTrackInfo _makeAudio({
  String title = "Track",
  String path = "/storage/emulated/0/Music/test.flac",
  int? sampleRate = 96000,
  int? bitrate = 2948,
  bool isRemote = false,
}) {
  return SignalPathTrackInfo(
    title: title,
    path: path,
    isRemote: isRemote,
    sampleRate: sampleRate,
    bitrate: bitrate,
  );
}

String? _fieldValue(List<SignalPathField> fields, String label) {
  for (final f in fields) {
    if (f.label == label) return f.value;
  }
  return null;
}

void main() {
  group("resolveAudioCodecLabel", () {
    test("maps BASS ctypes accurately", () {
      expect(resolveAudioCodecLabel(ctype: 0x10900), "FLAC");
      expect(
          resolveAudioCodecLabel(ctype: bass_const.BASS_CTYPE_STREAM_DSD), "DSD");
      expect(resolveAudioCodecLabel(ctype: 0x10E00), "ALAC");
      expect(resolveAudioCodecLabel(ctype: 0x10005), "MP3");
      expect(resolveAudioCodecLabel(ctype: 0x40001), "WAV");
    });

    test("falls back to file extension when ctype is unknown", () {
      expect(resolveAudioCodecLabel(path: "/music/song.flac"), "FLAC");
      expect(resolveAudioCodecLabel(path: "/music/song.dsf"), "DSD");
      expect(
        resolveAudioCodecLabel(path: "jellyfin://abc", isRemote: true),
        "网络流",
      );
    });
  });

  group("buildSignalPathSnapshot", () {
    test("idle state shows unavailable output and unknown bit depth", () {
      final snap = buildSignalPathSnapshot(
        isAndroid: true,
        nowPlaying: null,
        sourceFormat: null,
        streamLoaded: false,
        exclusiveMode: false,
        androidOutput: AndroidAudioOutput.direct,
        usbStatus: null,
        usbUsesDigitalVolume: false,
        usbExclusiveOpened: false,
        directPcmStatus: null,
        directPcmTrackFallback: false,
        sharedOutputRate: 0,
        sharedMixRate: 48000,
        sharedOutputDeviceName: "",
        wasapiOutputRate: 0,
        wasapiOutputChannels: 0,
        volumeBalanceEnabled: false,
        volumeBalanceBypassed: false,
        balanceGainDb: null,
        volumeDsp: 1.0,
        duckGain: 1.0,
      );

      expect(snap.hasSource, isFalse);
      expect(snap.outputAvailable, isFalse);
      expect(snap.outputName, "输出不可用");
      expect(snap.sourceBitDepthLabel, "位深未知");
      expect(snap.engineFields, isNotEmpty);
      expect(snap.streamFields, isNotEmpty);
      expect(snap.resampleFields, isNotEmpty);
    });

    test("Android Direct PCM 32-bit float populates all 6 stages accurately", () {
      final audio = _makeAudio(
        path: "/storage/emulated/0/Music/saewool.flac",
        sampleRate: 48000,
        bitrate: 1683,
      );
      final snap = buildSignalPathSnapshot(
        isAndroid: true,
        nowPlaying: audio,
        sourceFormat: const BassSourceFormat(
          freq: 48000,
          chans: 2,
          origBits: 24,
          ctype: 0x10900,
          streamBitrateKbps: 1698,
        ),
        streamLoaded: true,
        exclusiveMode: false,
        androidOutput: AndroidAudioOutput.direct,
        usbStatus: null,
        usbUsesDigitalVolume: false,
        usbExclusiveOpened: false,
        directPcmStatus: const DirectPcmStatus(
          rate: 48000,
          sourceRate: 48000,
          channels: 2,
          bitDepth: 32,
          encoding: kDirectPcmEncPcmFloat,
          isDirect: true,
          deviceName: "USB DAC",
          sessionId: 7273,
          bufferMs: 152,
        ),
        directPcmTrackFallback: false,
        sharedOutputRate: 48000,
        sharedMixRate: 48000,
        sharedOutputDeviceName: "USB DAC",
        wasapiOutputRate: 0,
        wasapiOutputChannels: 0,
        volumeBalanceEnabled: false,
        volumeBalanceBypassed: false,
        balanceGainDb: null,
        volumeDsp: 1.0,
        duckGain: 1.0,
        bassVersion: "2.4.17",
        appVersion: "1.6.54",
      );

      expect(snap.hasSource, isTrue);
      expect(snap.sourceCodec, "FLAC");
      expect(snap.sourceSampleRateLabel, "48 kHz");
      expect(snap.sourceBitDepthLabel, "24 位");
      expect(snap.sourceBitrateLabel, "1683 kbps");
      expect(snap.isBitPerfect, isTrue);
      expect(snap.dspActive, isFalse);
      expect(snap.outputIconKind, SignalPathOutputIconKind.directPcm);
      expect(snap.dspHeaderSubtitle, "Original Sound");

      // BASS CORE stage
      expect(_fieldValue(snap.engineFields, "当前版本"), "BASS 2.4.17 · v1.6.54");
      expect(_fieldValue(snap.engineFields, "解码器"), "BASSFLAC 解码器");
      expect(_fieldValue(snap.engineFields, "音频会话"), "7273");
      expect(_fieldValue(snap.engineFields, "解码格式"), "32 位浮点 PCM");
      expect(_fieldValue(snap.engineFields, "DSP 浮点处理"), "已禁用");

      // Stream & Resample stages
      expect(_fieldValue(snap.streamFields, "比特率"), "1698 kbps");
      expect(_fieldValue(snap.streamFields, "通道数"), "2 声道");
      expect(_fieldValue(snap.resampleFields, "插值算法"), "—");

      // Output stage
      expect(_fieldValue(snap.outputFields, "音频输出模式"), "Direct PCM");
      expect(_fieldValue(snap.outputFields, "缓冲区水位"), "152 ms");
      expect(_fieldValue(snap.outputFields, "请求输出标志"), "DIRECT");
      expect(_fieldValue(snap.outputFields, "输出格式"), "32 位浮点 PCM");
      expect(_fieldValue(snap.outputFields, "输出标志"), "DIRECT");
    });

    test("Android USB Exclusive Native DSD128 passthrough", () {
      final audio = _makeAudio(
        path: "/storage/emulated/0/Music/album.dsf",
        sampleRate: 352800,
        bitrate: 11289,
      );
      final snap = buildSignalPathSnapshot(
        isAndroid: true,
        nowPlaying: audio,
        sourceFormat: const BassSourceFormat(
          freq: 705600,
          chans: 2,
          origBits: 1,
          ctype: bass_const.BASS_CTYPE_STREAM_DSD,
          dsdBitRate: 5644800,
          isDsdRaw: true,
        ),
        streamLoaded: true,
        exclusiveMode: true,
        androidOutput: AndroidAudioOutput.direct,
        usbStatus: const UsbExclusiveStatus(
          rate: 176400,
          channels: 2,
          bitDepth: 32,
          dacName: "Fiio KA13",
          hasHwVolume: true,
          dsdWireMode: kUsbDsdWireNative,
          dsdMultiple: 128,
        ),
        usbUsesDigitalVolume: false,
        usbExclusiveOpened: true,
        directPcmStatus: null,
        directPcmTrackFallback: false,
        sharedOutputRate: 0,
        sharedMixRate: 48000,
        sharedOutputDeviceName: "",
        wasapiOutputRate: 0,
        wasapiOutputChannels: 0,
        volumeBalanceEnabled: true,
        volumeBalanceBypassed: true,
        balanceGainDb: null,
        volumeDsp: 0.7,
        duckGain: 1.0,
        usbBufferedMs: 118,
        usbDsdMode: UsbDsdMode.native,
      );

      expect(snap.isDsd, isTrue);
      expect(snap.sourceCodec, "DSD128");
      expect(snap.isBitPerfect, isTrue);
      expect(snap.dspActive, isFalse);
      expect(snap.outputCardBadge, "Native DSD");
      expect(snap.outputIconKind, SignalPathOutputIconKind.dsd);
      expect(_fieldValue(snap.outputFields, "缓冲区水位"), "118 ms");
      expect(_fieldValue(snap.outputFields, "输出标志"), "NATIVE DSD");
    });

    test("USB Exclusive digital volume + ReplayGain marks DSP active", () {
      final audio = _makeAudio(
        path: "/storage/emulated/0/Music/song.flac",
        sampleRate: 44100,
        bitrate: 920,
      );
      final snap = buildSignalPathSnapshot(
        isAndroid: true,
        nowPlaying: audio,
        sourceFormat: const BassSourceFormat(
          freq: 44100,
          chans: 2,
          origBits: 16,
          ctype: 0x10900,
        ),
        streamLoaded: true,
        exclusiveMode: true,
        androidOutput: AndroidAudioOutput.aaudio,
        usbStatus: const UsbExclusiveStatus(
          rate: 44100,
          channels: 2,
          bitDepth: 16,
          dacName: "Apple Dongle",
          hasHwVolume: false,
        ),
        usbUsesDigitalVolume: true,
        usbExclusiveOpened: true,
        directPcmStatus: null,
        directPcmTrackFallback: false,
        sharedOutputRate: 0,
        sharedMixRate: 48000,
        sharedOutputDeviceName: "",
        wasapiOutputRate: 0,
        wasapiOutputChannels: 0,
        volumeBalanceEnabled: true,
        volumeBalanceBypassed: false,
        balanceGainDb: -2.5,
        volumeDsp: 0.65,
        duckGain: 1.0,
      );

      expect(snap.dspActive, isTrue);
      expect(snap.isBitPerfect, isFalse);
      expect(snap.dspCardSubtitle, contains("音量平衡 -2.5 dB"));
      expect(snap.dspCardSubtitle, contains("数字音量 65%"));
      expect(_fieldValue(snap.engineFields, "DSP 浮点处理"), "已启用");
    });

    test("Windows WASAPI exclusive reports resampled output rate", () {
      final audio = _makeAudio(
        path: r"C:\Music\track.mp3",
        sampleRate: 44100,
        bitrate: 320,
      );
      final snap = buildSignalPathSnapshot(
        isAndroid: false,
        nowPlaying: audio,
        sourceFormat: const BassSourceFormat(
          freq: 44100,
          chans: 2,
          origBits: 0,
          ctype: 0x10005,
        ),
        streamLoaded: true,
        exclusiveMode: true,
        androidOutput: AndroidAudioOutput.aaudio,
        usbStatus: null,
        usbUsesDigitalVolume: false,
        usbExclusiveOpened: false,
        directPcmStatus: null,
        directPcmTrackFallback: false,
        sharedOutputRate: 0,
        sharedMixRate: 48000,
        sharedOutputDeviceName: "",
        wasapiOutputRate: 48000,
        wasapiOutputChannels: 2,
        volumeBalanceEnabled: false,
        volumeBalanceBypassed: false,
        balanceGainDb: null,
        volumeDsp: 1.0,
        duckGain: 1.0,
      );

      expect(snap.sourceCodec, "MP3");
      expect(snap.sourceBitDepthLabel, "位深未知");
      expect(snap.outputName, "WASAPI 独占");
      expect(snap.outputSampleRateLabel, "48 kHz");
      expect(snap.dspActive, isTrue);
      expect(_fieldValue(snap.resampleFields, "插值算法"), "BASSMIX 线性重采样");
    });

    test("Windows shared mode reflects actual mixer resampling and device", () {
      final audio = _makeAudio(
        path: r"C:\Music\001. Avid.flac",
        sampleRate: 96000,
        bitrate: 3172,
      );
      final snap = buildSignalPathSnapshot(
        isAndroid: false,
        nowPlaying: audio,
        sourceFormat: const BassSourceFormat(
          freq: 96000,
          chans: 2,
          origBits: 24,
          ctype: 0x10900,
          streamBitrateKbps: 3172,
        ),
        streamLoaded: true,
        exclusiveMode: false,
        androidOutput: AndroidAudioOutput.aaudio,
        usbStatus: null,
        usbUsesDigitalVolume: false,
        usbExclusiveOpened: false,
        directPcmStatus: null,
        directPcmTrackFallback: false,
        sharedOutputRate: 0,
        sharedMixRate: 48000,
        sharedOutputDeviceName: "",
        wasapiOutputRate: 0,
        wasapiOutputChannels: 0,
        volumeBalanceEnabled: false,
        volumeBalanceBypassed: false,
        balanceGainDb: null,
        volumeDsp: 1.0,
        duckGain: 1.0,
        windowsOutputRate: 48000,
        windowsOutputChannels: 2,
        windowsBufferMs: 25,
        windowsDeviceName: "Speakers (Realtek(R) Audio)",
      );

      expect(snap.sourceSampleRateLabel, "96 kHz");
      expect(snap.outputSampleRateLabel, "48 kHz");
      expect(_fieldValue(snap.resampleFields, "混音器"), "96 kHz");
      expect(_fieldValue(snap.resampleFields, "输出"), "48 kHz");
      expect(_fieldValue(snap.resampleFields, "插值算法"), "Windows 共享混音器重采样");
      expect(_fieldValue(snap.outputFields, "缓冲区水位"), "25 ms");
      expect(_fieldValue(snap.outputFields, "输出设备"), "Speakers (Realtek(R) Audio)");
    });

    test("handles 32-bit float source origres flag cleanly", () {
      final audio = _makeAudio(
        path: r"C:\Music\master.wav",
        sampleRate: 96000,
        bitrate: 6144,
      );
      final snap = buildSignalPathSnapshot(
        isAndroid: false,
        nowPlaying: audio,
        sourceFormat: const BassSourceFormat(
          freq: 96000,
          chans: 2,
          origBits: 32,
          origFloat: true,
          ctype: 0x40001,
        ),
        streamLoaded: true,
        exclusiveMode: true,
        androidOutput: AndroidAudioOutput.aaudio,
        usbStatus: null,
        usbUsesDigitalVolume: false,
        usbExclusiveOpened: false,
        directPcmStatus: null,
        directPcmTrackFallback: false,
        sharedOutputRate: 0,
        sharedMixRate: 48000,
        sharedOutputDeviceName: "",
        wasapiOutputRate: 96000,
        wasapiOutputChannels: 2,
        volumeBalanceEnabled: false,
        volumeBalanceBypassed: false,
        balanceGainDb: null,
        volumeDsp: 1.0,
        duckGain: 1.0,
        windowsOutputRate: 96000,
        windowsOutputChannels: 2,
        windowsWasapiFormat: 3, // 24-bit int
        windowsBufferMs: 50,
        windowsDeviceName: "USB DAC",
      );

      expect(snap.sourceBitDepthLabel, "32 位浮点");
      expect(_fieldValue(snap.outputFields, "输出格式"), "24 位整型 PCM");
      expect(_fieldValue(snap.outputFields, "缓冲区水位"), "50 ms");
    });

    test("Linux PipeWire shared mode reports device and resampling", () {
      final audio = _makeAudio(
        path: "/home/user/Music/hi_res.flac",
        sampleRate: 96000,
        bitrate: 3200,
      );
      final snap = buildSignalPathSnapshot(
        isAndroid: false,
        isLinux: true,
        nowPlaying: audio,
        sourceFormat: const BassSourceFormat(
          freq: 96000,
          chans: 2,
          origBits: 24,
          ctype: 0x10900,
        ),
        streamLoaded: true,
        exclusiveMode: false,
        androidOutput: AndroidAudioOutput.aaudio,
        usbStatus: null,
        usbUsesDigitalVolume: false,
        usbExclusiveOpened: false,
        directPcmStatus: null,
        directPcmTrackFallback: false,
        sharedOutputRate: 0,
        sharedMixRate: 48000,
        sharedOutputDeviceName: "",
        wasapiOutputRate: 0,
        wasapiOutputChannels: 0,
        volumeBalanceEnabled: false,
        volumeBalanceBypassed: false,
        balanceGainDb: null,
        volumeDsp: 1.0,
        duckGain: 1.0,
        linuxOutputRate: 48000,
        linuxOutputChannels: 2,
        linuxBufferMs: 20,
        linuxDeviceName: "PipeWire Sound Server",
        linuxDriver: "default",
      );

      expect(snap.outputName, "Linux 共享输出 (PipeWire)");
      expect(snap.outputCardBadge, "PipeWire");
      expect(snap.outputSampleRateLabel, "48 kHz");
      expect(snap.isBitPerfect, isFalse);
      expect(_fieldValue(snap.resampleFields, "插值算法"), "PipeWire 混音器重采样");
      expect(_fieldValue(snap.outputFields, "缓冲区水位"), "20 ms");
    });

    test("Linux ALSA hardware direct mode marks bit-perfect when untouched", () {
      final audio = _makeAudio(
        path: "/home/user/Music/master.flac",
        sampleRate: 96000,
        bitrate: 3200,
      );
      final snap = buildSignalPathSnapshot(
        isAndroid: false,
        isLinux: true,
        nowPlaying: audio,
        sourceFormat: const BassSourceFormat(
          freq: 96000,
          chans: 2,
          origBits: 24,
          ctype: 0x10900,
        ),
        streamLoaded: true,
        exclusiveMode: true,
        androidOutput: AndroidAudioOutput.aaudio,
        usbStatus: null,
        usbUsesDigitalVolume: false,
        usbExclusiveOpened: false,
        directPcmStatus: null,
        directPcmTrackFallback: false,
        sharedOutputRate: 0,
        sharedMixRate: 48000,
        sharedOutputDeviceName: "",
        wasapiOutputRate: 0,
        wasapiOutputChannels: 0,
        volumeBalanceEnabled: false,
        volumeBalanceBypassed: false,
        balanceGainDb: null,
        volumeDsp: 1.0,
        duckGain: 1.0,
        linuxOutputRate: 96000,
        linuxOutputChannels: 2,
        linuxBufferMs: 12,
        linuxDeviceName: "USB Audio DAC",
        linuxDriver: "hw:1,0",
        linuxAlsaExclusive: true,
      );

      expect(snap.outputName, "ALSA 硬件直通");
      expect(snap.isBitPerfect, isTrue);
      expect(snap.outputCardBadge, "位完美");
      expect(snap.dspActive, isFalse);
      expect(_fieldValue(snap.outputFields, "输出设备"), "USB Audio DAC");
    });

    test("Linux generic Default device uses detected PipeWire soundServer", () {
      final audio = _makeAudio(
        path: "/home/user/Music/song.flac",
        sampleRate: 44100,
        bitrate: 900,
      );
      final snap = buildSignalPathSnapshot(
        isAndroid: false,
        isLinux: true,
        nowPlaying: audio,
        sourceFormat: const BassSourceFormat(
          freq: 44100,
          chans: 2,
          origBits: 16,
          ctype: 0x10900,
        ),
        streamLoaded: true,
        exclusiveMode: false,
        androidOutput: AndroidAudioOutput.aaudio,
        usbStatus: null,
        usbUsesDigitalVolume: false,
        usbExclusiveOpened: false,
        directPcmStatus: null,
        directPcmTrackFallback: false,
        sharedOutputRate: 0,
        sharedMixRate: 48000,
        sharedOutputDeviceName: "",
        wasapiOutputRate: 0,
        wasapiOutputChannels: 0,
        volumeBalanceEnabled: false,
        volumeBalanceBypassed: false,
        balanceGainDb: null,
        volumeDsp: 1.0,
        duckGain: 1.0,
        linuxOutputRate: 48000,
        linuxOutputChannels: 2,
        linuxBufferMs: 32,
        linuxDeviceName: "Default",
        linuxDriver: "default",
        linuxSoundServer: "PipeWire",
      );

      expect(snap.outputName, "Linux 共享输出 (PipeWire)");
      expect(snap.outputCardBadge, "PipeWire");
      expect(_fieldValue(snap.outputFields, "输出设备"), "PipeWire 默认设备");
      expect(_fieldValue(snap.resampleFields, "插值算法"), "PipeWire 混音器重采样");
    });

    test("selectLinuxAlsaDevice honors preference and prefers USB DAC in auto",
        () {
      const devices = [
        LinuxAudioDevice(
          index: 1,
          name: "Default",
          driver: "default",
          isDefault: true,
          isAlsaHardware: false,
        ),
        LinuxAudioDevice(
          index: 2,
          name: "HDA Intel PCH: ALC3254 Analog",
          driver: "hw:0,0",
          isDefault: false,
          isAlsaHardware: true,
        ),
        LinuxAudioDevice(
          index: 3,
          name: "HDA NVidia: HDMI 0",
          driver: "hw:1,3",
          isDefault: false,
          isAlsaHardware: true,
        ),
        LinuxAudioDevice(
          index: 10,
          name: "AB13X USB Audio: USB Audio",
          driver: "hw:2,0",
          isDefault: false,
          isAlsaHardware: true,
        ),
      ];

      // Auto prefers USB DAC
      expect(selectLinuxAlsaDevice(devices)?.driver, "hw:2,0");
      // Explicit preference overrides auto
      expect(
        selectLinuxAlsaDevice(devices, preferredDriver: "hw:1,3")?.driver,
        "hw:1,3",
      );
      // Without USB DAC, auto prefers analog over HDMI
      expect(
        selectLinuxAlsaDevice(devices.sublist(0, 3))?.driver,
        "hw:0,0",
      );
      // Only HDMI left -> picks HDMI
      expect(
        selectLinuxAlsaDevice([devices[0], devices[2]])?.driver,
        "hw:1,3",
      );
      // No hardware devices -> null
      expect(selectLinuxAlsaDevice([devices[0]]), isNull);
    });

    test("detectLinuxSoundServer detects PipeWire, PulseAudio, and ALSA", () {
      expect(
        detectLinuxSoundServer(
          xdgRuntimeDir: "/run/user/1000",
          pathExists: (p) => p == "/run/user/1000/pipewire-0",
        ),
        "PipeWire",
      );
      expect(
        detectLinuxSoundServer(
          xdgRuntimeDir: "/run/user/1000",
          pathExists: (p) => p == "/run/user/1000/pulse/native",
        ),
        "PulseAudio",
      );
      expect(
        detectLinuxSoundServer(
          xdgRuntimeDir: "/run/user/1000",
          pathExists: (_) => false,
        ),
        "ALSA",
      );
    });
  });
}
