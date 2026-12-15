// ignore_for_file: constant_identifier_names, non_constant_identifier_names
import 'dart:ffi' as ffi;

import 'bass.dart';

/// BASS_Mixer_StreamCreate 标志：忽略扬声器排列（避免 5.1/7.1 声道交换）。
const int BASS_MIXER_NOSPEAKER = 0x4000;

/// BASS_Mixer_StreamAddChannel 标志：混音处理限制在源可用数据范围内。
const int BASS_MIXER_CHAN_LIMIT = 0x4000;

/// BASS_Mixer_StreamAddChannel 标志：源声道数多于混音输出时自动下混。
const int BASS_MIXER_CHAN_DOWNMIX = 0x400000;

/// BASSMIX 插件的最小 dart:ffi 绑定。
///
/// 仅用于 WASAPI 独占模式：把解码通道接入混音流，在设备不支持源采样率时
/// 由 BASSMIX 重采样到设备支持的格式（例如 44.1kHz → 48kHz）。
class BassMix {
  final ffi.Pointer<T> Function<T extends ffi.NativeType>(String symbolName)
      _lookup;

  BassMix(ffi.DynamicLibrary dynamicLibrary)
      : _lookup = dynamicLibrary.lookup;

  int BASS_Mixer_StreamCreate(
    int freq,
    int chans,
    int flags,
  ) {
    return _BASS_Mixer_StreamCreate(freq, chans, flags);
  }

  late final _BASS_Mixer_StreamCreatePtr = _lookup<
      ffi.NativeFunction<
          HSTREAM Function(DWORD, DWORD, DWORD)>>('BASS_Mixer_StreamCreate');
  late final _BASS_Mixer_StreamCreate = _BASS_Mixer_StreamCreatePtr.asFunction<
      int Function(int, int, int)>();

  int BASS_Mixer_StreamAddChannel(
    int handle,
    int channel,
    int flags,
  ) {
    return _BASS_Mixer_StreamAddChannel(handle, channel, flags);
  }

  late final _BASS_Mixer_StreamAddChannelPtr = _lookup<
          ffi.NativeFunction<BOOL Function(HSTREAM, DWORD, DWORD)>>(
      'BASS_Mixer_StreamAddChannel');
  late final _BASS_Mixer_StreamAddChannel = _BASS_Mixer_StreamAddChannelPtr
      .asFunction<int Function(int, int, int)>();
}
