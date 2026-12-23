import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/play_service/signal_path.dart';
import 'package:coriander_player/src/bass/bass.dart' as bass_const;
import 'package:coriander_player/src/bass/bass_player.dart';
import 'package:coriander_player/src/bass/direct_pcm.dart';
import 'package:coriander_player/src/bass/usb_exclusive_format.dart';
import 'package:flutter_test/flutter_test.dart';

Audio _makeAudio({
  String title = "Track",
  String path = "/storage/emulated/0/Music/test.flac",
  int? sampleRate = 96000,
  int? bitrate = 2948,
  AudioSourceType source = AudioSourceType.local,
}) {
  return Audio(
    title,
    "Artist",
    "Album",
    1,
    240,
    bitrate,
    sampleRate,
    path,
    0,
    0,
    null,
    source: source,
    sourceId: source == AudioSourceType.jellyfin ? "item-1" : null,
  );
}

void main() {
  group("resolveAudioCodecLabel", () {
    test("maps BASS ctypes accurately", () {
      expect(resolveAudioCodecLabel(ctype: 0x10900), "FLAC");
      expect(resolveAudioCodecLabel(ctype: bass_const.BASS_CTYPE_STREAM_DSD), "DSD");
      expect(resolveAudioCodecLabel(ctype: 0x10E00), "ALAC");
      expect(resolveAudioCodecLabel(ctype: 0x10005), "MP3");
      expect(resolveAudioCodecLabel(ctype: 0x40001), "WAV");
    });

    test("falls back to file extension when ctype is unknown", () {
      expect(
        resolveAudioCodecLabel(path: "/music/song.flac"),
        "FLAC",
      );
      expect(
        resolveAudioCodecLabel(path: "/music/song.dsf"),
        "DSD",
      );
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
    });

    test("Android Direct PCM hit reports direct bit-perfect path", () {
      final audio = _makeAudio(
        path: "/storage/emulated/0/Music/hi_res.flac",
        sampleRate: 96000,
        bitrate: 2948,
      );
      final snap = buildSignalPathSnapshot(
        isAndroid: true,
        nowPlaying: audio,
        sourceFormat: const BassSourceFormat(
          freq: 96000,
          chans: 2,
          origBits: 24,
          ctype: 0x10900,
        ),
        streamLoaded: true,
        exclusiveMode: false,
        androidOutput: AndroidAudioOutput.direct,
        usbStatus: null,
        usbUsesDigitalVolume: false,
        usbExclusiveOpened: false,
        directPcmStatus: const DirectPcmStatus(
          rate: 96000,
          sourceRate: 96000,
          channels: 2,
          bitDepth: 24,
          encoding: kDirectPcmEncPcm24,
          isDirect: true,
          deviceName: "USB DAC",
        ),
        directPcmTrackFallback: false,
        sharedOutputRate: 96000,
        sharedMixRate: 48000,
        sharedOutputDeviceName: "USB DAC",
        wasapiOutputRate: 0,
        wasapiOutputChannels: 0,
        volumeBalanceEnabled: false,
        volumeBalanceBypassed: false,
        balanceGainDb: null,
        volumeDsp: 1.0,
        duckGain: 1.0,
      );

      expect(snap.hasSource, isTrue);
      expect(snap.sourceCodec, "FLAC");
      expect(snap.sourceSampleRateLabel, "96 kHz");
      expect(snap.sourceBitDepthLabel, "24 bit");
      expect(snap.sourceBitrateLabel, "2948 kbps");
      expect(snap.isBitPerfect, isTrue);
      expect(snap.dspActive, isFalse);
      expect(snap.outputName, "Direct PCM（直出）");
      expect(snap.outputSampleRateLabel, "96 kHz");
      expect(snap.outputChannelsLabel, "2 (立体声)");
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
      );

      expect(snap.isDsd, isTrue);
      expect(snap.sourceCodec, "DSD128");
      expect(snap.isBitPerfect, isTrue);
      expect(snap.dspActive, isFalse);
      expect(snap.outputCardBadge, "Native DSD");
      expect(snap.outputName, "USB 独占 · Fiio KA13");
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
      expect(snap.dspCardSubtitle, contains("重采样"));
    });
  });
}
