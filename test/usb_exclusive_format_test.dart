import 'package:coriander_player/src/bass/usb_exclusive_format.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('usbExclusiveErrorText', () {
    test('覆盖全部 native 错误码', () {
      expect(usbExclusiveErrorText(kUsbErrNoDevice), "未检测到 USB DAC，请通过 OTG 连接");
      expect(usbExclusiveErrorText(kUsbErrNoPermission), "未获得 USB 设备访问权限");
      expect(usbExclusiveErrorText(kUsbErrOpenFailed), contains("无法打开 USB 设备"));
      expect(usbExclusiveErrorText(kUsbErrClaimFailed), contains("无法接管 USB 音频接口"));
      expect(usbExclusiveErrorText(kUsbErrUnsupportedDevice), contains("UAC 1.0/2.0"));
      expect(usbExclusiveErrorText(kUsbErrUnsupportedFormat), contains("已切换为共享输出"));
      expect(usbExclusiveErrorText(kUsbErrSetRateFailed), "设置 DAC 采样率失败");
      expect(usbExclusiveErrorText(kUsbErrAltSettingFailed), "切换 DAC 音频流格式失败");
      expect(usbExclusiveErrorText(kUsbErrUrbSubmit), "USB 等时传输提交失败");
      expect(usbExclusiveErrorText(kUsbErrDisconnected), "USB DAC 已断开");
      expect(usbExclusiveErrorText(kUsbErrNoMemory), contains("内存不足"));
      expect(usbExclusiveErrorText(kUsbErrBusy), contains("正被其它应用或系统占用"));
      expect(usbExclusiveErrorText(kUsbErrLibUnavailable), "USB 独占原生库不可用");
      expect(usbExclusiveErrorText(kUsbErrNoFd), contains("尚未取得 USB 设备"));
      expect(usbExclusiveErrorText(kUsbOk), "正常");
      expect(usbExclusiveErrorText(-9999), contains("-9999"));
    });

    test('桥接错误码映射到中文提示', () {
      expect(usbBridgeErrorText("no_device"), usbExclusiveErrorText(kUsbErrNoDevice));
      expect(usbBridgeErrorText("permission_denied"),
          usbExclusiveErrorText(kUsbErrNoPermission));
      expect(usbBridgeErrorText("permission_timeout"),
          usbExclusiveErrorText(kUsbErrNoPermission));
      expect(usbBridgeErrorText("open_failed"), usbExclusiveErrorText(kUsbErrOpenFailed));
      expect(usbBridgeErrorText("claim_failed"),
          usbExclusiveErrorText(kUsbErrClaimFailed));
      expect(usbBridgeErrorText("something_else"), contains("something_else"));
    });
  });

  group('usbVolumeFromAppVolume', () {
    test('宽范围 DAC 夹紧在顶部 60 dB 控制窗口，避免低段大面积死区', () {
      // 常见 DAC：-127 dB .. 0 dB（1/256 dB 单位）
      const min = -127 * 256;
      const max = 0;
      expect(usbVolumeFromAppVolume(0.0, min, max), min);
      expect(usbVolumeFromAppVolume(1.0, min, max), max);
      // 顶部 60 dB 窗口的中点为 -30 dB
      expect(usbVolumeFromAppVolume(0.5, min, max), -30 * 256);
      expect(usbVolumeFromAppVolume(-1.0, min, max), min);
      expect(usbVolumeFromAppVolume(2.0, min, max), max);
      expect(usbVolumeFromAppVolume(double.nan, min, max), min);
    });

    test('窄范围 DAC（<= 60 dB）保持全区间线性映射', () {
      const min = -40 * 256;
      const max = 0;
      expect(usbVolumeFromAppVolume(0.5, min, max), -20 * 256);
    });

    test('非法范围返回 null', () {
      expect(usbVolumeFromAppVolume(0.5, 0, 0), isNull);
      expect(usbVolumeFromAppVolume(0.5, 100, 100), isNull);
      expect(usbVolumeFromAppVolume(0.5, 100, 0), isNull);
    });

    test('正增益范围也能正确映射', () {
      expect(usbVolumeFromAppVolume(0.0, -256 * 10, 256 * 6), -2560);
      expect(usbVolumeFromAppVolume(1.0, -256 * 10, 256 * 6), 1536);
    });

    test('usbVolumeToDb 换算', () {
      expect(usbVolumeToDb(-256 * 12), -12.0);
      expect(usbVolumeToDb(0), 0.0);
    });
  });

  group('usbDigitalGainFromVolume', () {
    test('边界值严格精确（0.0 静音，1.0 位完美单位增益）', () {
      expect(usbDigitalGainFromVolume(0.0), 0.0);
      expect(usbDigitalGainFromVolume(-0.5), 0.0);
      expect(usbDigitalGainFromVolume(double.nan), 0.0);
      expect(usbDigitalGainFromVolume(1.0), 1.0);
      expect(usbDigitalGainFromVolume(1.5), 1.0);
    });

    test('感知对数曲线单调递增且中点为 -27 dB', () {
      final low = usbDigitalGainFromVolume(0.1);
      final mid = usbDigitalGainFromVolume(0.5);
      final high = usbDigitalGainFromVolume(0.9);
      expect(low, greaterThan(0.0));
      expect(low, lessThan(mid));
      expect(mid, lessThan(high));
      expect(high, lessThan(1.0));
      // 54 dB 深度下，v = 0.5 对应 -27 dB ≈ 0.04467
      expect(mid, closeTo(0.04467, 0.001));
    });
  });

  group('UsbExclusiveStatus / 文案', () {
    test('采样率显示', () {
      expect(usbRateLabel(48000), "48 kHz");
      expect(usbRateLabel(44100), "44.1 kHz");
      expect(usbRateLabel(96000), "96 kHz");
      expect(usbRateLabel(176400), "176.4 kHz");
      expect(usbRateLabel(0), "");
    });

    test('状态格式化与相等性', () {
      const a = UsbExclusiveStatus(
        rate: 44100,
        channels: 2,
        bitDepth: 24,
        dacName: "USB DAC",
        hasHwVolume: true,
      );
      const b = UsbExclusiveStatus(
        rate: 44100,
        channels: 2,
        bitDepth: 24,
        dacName: "USB DAC",
        hasHwVolume: true,
      );
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a.rateLabel, "44.1 kHz");
      expect(a.formatLabel, "44.1 kHz / 24 bit");
      expect(a.toString(), contains("USB DAC"));
      final c = a.copyWith(bitDepth: 32, hasHwVolume: false);
      expect(c.bitDepth, 32);
      expect(c.hasHwVolume, isFalse);
      expect(c.rate, 44100);
    });

    test('DSD 直通状态文案与相等性', () {
      const dsdStatus = UsbExclusiveStatus(
        rate: 176400,
        channels: 2,
        bitDepth: 32,
        dacName: 'USB DAC',
        hasHwVolume: true,
        dsdWireMode: kUsbDsdWireNative,
        dsdMultiple: 128,
      );
      expect(dsdStatus.isDsdPassthrough, isTrue);
      expect(dsdStatus.rateLabel, 'DSD128');
      expect(dsdStatus.formatLabel, 'DSD128 · Native DSD');
    });
  });

  group('USB 独占 DSD 协商（resolveUsbDsdPlan）', () {
    test('DSD 码率识别与后缀检测', () {
      expect(dsdMultipleFromBitRate(2822400), 64);
      expect(dsdMultipleFromBitRate(5644800), 128);
      expect(dsdMultipleFromBitRate(11289600), 256);
      expect(dsdMultipleFromBitRate(22579200), 512);
      expect(dsdMultipleFromBitRate(192000), 0);
      expect(isDsdFilePath('/music/test.dsf'), isTrue);
      expect(isDsdFilePath('/music/test.DFF'), isTrue);
      expect(isDsdFilePath('/music/test.flac'), isFalse);
    });

    test('DSD → PCM 始终回退 PCM', () {
      final p = resolveUsbDsdPlan(
        mode: UsbDsdMode.pcm,
        sourceDsdBitRate: 2822400,
        targetMultiple: 0,
        dopMaxMultiple: 0,
        nativeMaxMultiple: 0,
      );
      expect(p.isPassthrough, isFalse);
      expect(p.wireMode, kUsbDsdWireNone);
    });

    test('DoP 与 dCS 按 bitRate/16 计算载体采样率并受 DoP 上限约束', () {
      final dop64 = resolveUsbDsdPlan(
        mode: UsbDsdMode.dop,
        sourceDsdBitRate: 2822400,
        targetMultiple: 0,
        dopMaxMultiple: 128,
        nativeMaxMultiple: 0,
      );
      expect(dop64.wireMode, kUsbDsdWireDop);
      expect(dop64.transportRate, 176400);
      expect(dop64.dsdMultiple, 64);

      final dcs128 = resolveUsbDsdPlan(
        mode: UsbDsdMode.dcs,
        sourceDsdBitRate: 5644800,
        targetMultiple: 0,
        dopMaxMultiple: 128,
        nativeMaxMultiple: 0,
      );
      expect(dcs128.wireMode, kUsbDsdWireDcs);
      expect(dcs128.transportRate, 352800);

      final dopOverCap = resolveUsbDsdPlan(
        mode: UsbDsdMode.dop,
        sourceDsdBitRate: 11289600,
        targetMultiple: 0,
        dopMaxMultiple: 128,
        nativeMaxMultiple: 0,
      );
      expect(dopOverCap.isPassthrough, isFalse);
    });

    test('Native DSD 按 bitRate/32 计算时钟，超出上限时优先降级 DoP 再回退 PCM', () {
      final nat256 = resolveUsbDsdPlan(
        mode: UsbDsdMode.native,
        sourceDsdBitRate: 11289600,
        targetMultiple: 0,
        dopMaxMultiple: 128,
        nativeMaxMultiple: 256,
      );
      expect(nat256.wireMode, kUsbDsdWireNative);
      expect(nat256.transportRate, 352800);
      expect(nat256.dsdMultiple, 256);

      // DSD128 超出 Native 上限(64)，但在 DoP 上限(128)内 → 自动降级 DoP
      final natToDop = resolveUsbDsdPlan(
        mode: UsbDsdMode.native,
        sourceDsdBitRate: 5644800,
        targetMultiple: 0,
        dopMaxMultiple: 128,
        nativeMaxMultiple: 64,
      );
      expect(natToDop.wireMode, kUsbDsdWireDop);
      expect(natToDop.transportRate, 352800);

      // 目标 DSD 倍率锁定为 DSD64，但音源为 DSD128 → 回退 PCM
      final mismatch = resolveUsbDsdPlan(
        mode: UsbDsdMode.native,
        sourceDsdBitRate: 5644800,
        targetMultiple: 64,
        dopMaxMultiple: 0,
        nativeMaxMultiple: 0,
      );
      expect(mismatch.isPassthrough, isFalse);
    });
  });
}
