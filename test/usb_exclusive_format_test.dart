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
  });
}
