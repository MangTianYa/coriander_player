// 使用 BASS 解码通道 + EBU R128 (BS.1770) 算法测量音频的积分响度与采样峰值。
//
// 该文件只在后台 isolate 中调用（见 loudness_service.dart），不依赖 Flutter，
// 通过绝对路径加载可执行文件目录下的 BASS\bass.dll。BASS 的插件（flac/ape/dsd 等）
// 由主线程的 BassPlayer 在启动时加载，插件句柄是进程级的，因此这里可直接解码。
// ignore_for_file: constant_identifier_names

import 'dart:ffi' as ffi;
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:ffi/ffi.dart' as pffi;

typedef _DWORD = ffi.Uint32;

/// 只声明我们需要的字段（freq/chans/... 共 32 字节）。
///
/// 注意：BASS_CHANNELINFO 末尾还有一个 `const char *filename`（8 字节），
/// 因此实际分配的内存必须 >= 40 字节（这里分配 64 字节），否则会被越界写入。
/// 不要把 `Pointer<Char> filename` 字段放进 Dart 结构体：在 AOT 下写入该
/// 指针字段会触发堆损坏（0xC0000374），仅声明前 8 个 DWORD 并额外留出空间即可。
final class _BassChannelInfo extends ffi.Struct {
  @ffi.Uint32()
  external int freq;

  @ffi.Uint32()
  external int chans;

  @ffi.Uint32()
  external int flags;

  @ffi.Uint32()
  external int ctype;

  @ffi.Uint32()
  external int origres;

  @ffi.Uint32()
  external int plugin;

  @ffi.Uint32()
  external int sample;

  @ffi.Uint32()
  external int stream;
}

typedef _CreateFileC = _DWORD Function(
    ffi.Int, ffi.Pointer<ffi.Void>, ffi.Uint64, ffi.Uint64, _DWORD);
typedef _CreateFileD = int Function(int, ffi.Pointer<ffi.Void>, int, int, int);
typedef _GetDataC = _DWORD Function(_DWORD, ffi.Pointer<ffi.Void>, _DWORD);
typedef _GetDataD = int Function(int, ffi.Pointer<ffi.Void>, int);
typedef _GetInfoC = ffi.Int Function(_DWORD, ffi.Pointer<_BassChannelInfo>);
typedef _GetInfoD = int Function(int, ffi.Pointer<_BassChannelInfo>);
typedef _StreamFreeC = ffi.Int Function(_DWORD);
typedef _StreamFreeD = int Function(int);

const _BASS_UNICODE = 2147483648;
const _BASS_SAMPLE_FLOAT = 256;
const _BASS_STREAM_DECODE = 2097152;
const _BASS_DATA_FLOAT = 0x40000000;

const _chunkBytes = 1 << 18; // 256KB

class _Biquad {
  final double b0, b1, b2, a1, a2;
  const _Biquad(this.b0, this.b1, this.b2, this.a1, this.a2);
}

class _BiquadState {
  double x1 = 0, x2 = 0, y1 = 0, y2 = 0;

  double process(_Biquad f, double x) {
    final y = f.b0 * x + f.b1 * x1 + f.b2 * x2 - f.a1 * y1 - f.a2 * y2;
    x2 = x1;
    x1 = x;
    y2 = y1;
    y1 = y;
    return y;
  }
}

_Biquad _kWeightingShelf(double fs) {
  const f0 = 1681.974450955533;
  const g = 3.999843853973347;
  const q = 0.7071752369554196;
  final k = math.tan(math.pi * f0 / fs);
  final vh = math.pow(10, g / 20).toDouble();
  final vb = math.pow(vh, 0.4996667741545416).toDouble();
  final a0 = 1 + k / q + k * k;
  return _Biquad(
    (vh + vb * k / q + k * k) / a0,
    2 * (k * k - vh) / a0,
    (vh - vb * k / q + k * k) / a0,
    2 * (k * k - 1) / a0,
    (1 - k / q + k * k) / a0,
  );
}

_Biquad _kWeightingHighPass(double fs) {
  const f0 = 38.13547087602444;
  const q = 0.5003270373238773;
  final k = math.tan(math.pi * f0 / fs);
  final a0 = 1 + k / q + k * k;
  return _Biquad(
    1 / a0,
    -2 / a0,
    1 / a0,
    2 * (k * k - 1) / a0,
    (1 - k / q + k * k) / a0,
  );
}

List<double> _channelWeights(int chans) {
  if (chans == 1) return const [1.0];
  if (chans == 2) return const [1.0, 1.0];
  // BASS 5.1 顺序：FL, FR, FC, LFE, BL, BR；LFE 不计入响度
  if (chans == 6) return const [1.0, 1.0, 1.0, 0.0, 1.41, 1.41];
  return List<double>.filled(chans, 1.0);
}

/// 对 [path] 的音频进行 EBU R128 积分响度与采样峰值测量。
///
/// 返回 `(lufs, peak)`；解码失败、静音或无法得到有效响度时返回 null。
/// 该函数为顶层函数，可安全地通过 [Isolate.run] 在后台 isolate 中执行。
({double lufs, double peak})? analyzeLoudnessInIsolate(
  String path,
  String bassLibPath,
) {
  final lib = ffi.DynamicLibrary.open(bassLibPath);
  final createFile =
      lib.lookupFunction<_CreateFileC, _CreateFileD>('BASS_StreamCreateFile');
  final getData =
      lib.lookupFunction<_GetDataC, _GetDataD>('BASS_ChannelGetData');
  final getInfo =
      lib.lookupFunction<_GetInfoC, _GetInfoD>('BASS_ChannelGetInfo');
  final streamFree =
      lib.lookupFunction<_StreamFreeC, _StreamFreeD>('BASS_StreamFree');

  final bool useUnicode = Platform.isWindows;
  final pathPtr = useUnicode
      ? path.toNativeUtf16().cast<ffi.Void>()
      : path.toNativeUtf8().cast<ffi.Void>();
  final handle = createFile(
    0,
    pathPtr,
    0,
    0,
    (useUnicode ? _BASS_UNICODE : 0) |
        _BASS_SAMPLE_FLOAT |
        _BASS_STREAM_DECODE,
  );
  if (handle == 0) {
    pffi.malloc.free(pathPtr);
    return null;
  }

  // 分配 64 字节（BASS_CHANNELINFO 实际 40 字节，含末尾的 filename 指针）
  final infoRaw = pffi.malloc.allocate<ffi.Uint8>(64);
  final info = infoRaw.cast<_BassChannelInfo>();
  final buf = pffi.malloc.allocate<ffi.Uint8>(_chunkBytes);
  try {
    if (getInfo(handle, info) == 0) return null;
    final freq = info.ref.freq;
    final chans = info.ref.chans;
    if (freq <= 0 || chans <= 0) return null;

    final weights = _channelWeights(chans);
    final shelf = _kWeightingShelf(freq.toDouble());
    final hp = _kWeightingHighPass(freq.toDouble());
    final shelfStates = List.generate(chans, (_) => _BiquadState());
    final hpStates = List.generate(chans, (_) => _BiquadState());

    final hopSize = math.max(1, (freq * 0.1).round());
    final hopEnergy = List<double>.filled(chans, 0);
    final fourHops = List.generate(chans, (_) => List<double>.filled(4, 0));
    final fourPos = List<int>.filled(chans, 0);
    final blocks = <double>[];
    var hopIndex = 0;
    var hopFrames = 0;
    var peak = 0.0;

    final floats = buf.cast<ffi.Float>().asTypedList(_chunkBytes ~/ 4);

    while (true) {
      final n = getData(handle, buf.cast(), _chunkBytes | _BASS_DATA_FLOAT);
      if (n <= 0 || n > _chunkBytes) break;
      final sampleCount = n ~/ 4;
      final frames = sampleCount ~/ chans;
      var idx = 0;
      for (var f = 0; f < frames; f++) {
        for (var c = 0; c < chans; c++) {
          final x = floats[idx++];
          final ax = x.abs();
          if (ax.isFinite && ax > peak) peak = ax;
          final y = hpStates[c].process(hp, shelfStates[c].process(shelf, x));
          hopEnergy[c] += y * y;
        }
        hopFrames++;
        if (hopFrames == hopSize) {
          hopFrames = 0;
          for (var c = 0; c < chans; c++) {
            fourHops[c][fourPos[c]] = hopEnergy[c];
            hopEnergy[c] = 0;
            fourPos[c] = (fourPos[c] + 1) & 3;
          }
          hopIndex++;
          if (hopIndex >= 4) {
            var z = 0.0;
            for (var c = 0; c < chans; c++) {
              var s = 0.0;
              for (var k = 0; k < 4; k++) {
                s += fourHops[c][k];
              }
              z += weights[c] * s / (4 * hopSize);
            }
            if (z.isFinite) blocks.add(z);
          }
        }
      }
    }

    final lufs = _integratedLoudness(blocks);
    if (lufs == null || !lufs.isFinite || !peak.isFinite) return null;
    return (lufs: lufs, peak: peak);
  } finally {
    pffi.malloc.free(infoRaw);
    pffi.malloc.free(buf);
    streamFree(handle);
    pffi.malloc.free(pathPtr);
  }
}

/// BS.1770 门限积分响度：绝对门限 -70 LUFS，相对门限 -10 LU。
/// 没有任何块通过门限（静音）时返回 null。
double? _integratedLoudness(List<double> blocks) {
  if (blocks.isEmpty) return null;
  final absThresh = math.pow(10, (-70.0 + 0.691) / 10).toDouble();
  var sum = 0.0;
  var count = 0;
  for (final z in blocks) {
    if (z > absThresh) {
      sum += z;
      count++;
    }
  }
  if (count == 0) return null;
  final meanAbs = sum / count;
  final relThresh = meanAbs / 10.0;
  var sum2 = 0.0;
  var count2 = 0;
  for (final z in blocks) {
    if (z > absThresh && z > relThresh) {
      sum2 += z;
      count2++;
    }
  }
  if (count2 == 0) return null;
  final lufs = -0.691 + 10 * math.log(sum2 / count2) / math.ln10;
  return lufs;
}
