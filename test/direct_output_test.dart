import 'package:coriander_player/play_service/audio_output_bridge.dart';
import 'package:coriander_player/src/bass/direct_pcm.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('resolveDirectOutputRate', () {
    test('未开启 Direct 或未连接 USB DAC 时返回 0', () {
      expect(
        resolveDirectOutputRate(
          directEnabled: false,
          usbConnected: true,
          sourceFreq: 96000,
          mixRate: 48000,
          usbRates: const [48000, 96000],
        ),
        0,
      );
      expect(
        resolveDirectOutputRate(
          directEnabled: true,
          usbConnected: false,
          sourceFreq: 96000,
          mixRate: 48000,
          usbRates: const [48000, 96000],
        ),
        0,
      );
      expect(
        resolveDirectOutputRate(
          directEnabled: true,
          usbConnected: true,
          sourceFreq: 0,
          mixRate: 48000,
          usbRates: const [48000, 96000],
        ),
        0,
      );
    });

    test('源采样率等于主混音器采样率时返回 0（无需重采样）', () {
      expect(
        resolveDirectOutputRate(
          directEnabled: true,
          usbConnected: true,
          sourceFreq: 48000,
          mixRate: 48000,
          usbRates: const [44100, 48000, 96000],
        ),
        0,
      );
      expect(
        resolveDirectOutputRate(
          directEnabled: true,
          usbConnected: true,
          sourceFreq: 48000,
          mixRate: 48000,
          usbRates: const [],
        ),
        0,
      );
    });

    test('设备采样率列表为空（Android 规范表示支持任意采样率）时放行 <= 192 kHz', () {
      expect(
        resolveDirectOutputRate(
          directEnabled: true,
          usbConnected: true,
          sourceFreq: 44100,
          mixRate: 48000,
          usbRates: const [],
        ),
        44100,
      );
      expect(
        resolveDirectOutputRate(
          directEnabled: true,
          usbConnected: true,
          sourceFreq: 96000,
          mixRate: 48000,
          usbRates: const [],
        ),
        96000,
      );
      expect(
        resolveDirectOutputRate(
          directEnabled: true,
          usbConnected: true,
          sourceFreq: 192000,
          mixRate: 48000,
          usbRates: const [],
        ),
        192000,
      );
      expect(
        resolveDirectOutputRate(
          directEnabled: true,
          usbConnected: true,
          sourceFreq: 384000,
          mixRate: 48000,
          usbRates: const [],
        ),
        0,
      );
    });

    test('设备上报非空采样率列表时支持列表内超高采样率与 <= 192 kHz', () {
      expect(
        resolveDirectOutputRate(
          directEnabled: true,
          usbConnected: true,
          sourceFreq: 44100,
          mixRate: 48000,
          usbRates: const [48000, 96000],
        ),
        44100,
      );
      expect(
        resolveDirectOutputRate(
          directEnabled: true,
          usbConnected: true,
          sourceFreq: 384000,
          mixRate: 48000,
          usbRates: const [48000, 96000],
        ),
        0,
      );
      expect(
        resolveDirectOutputRate(
          directEnabled: true,
          usbConnected: true,
          sourceFreq: 384000,
          mixRate: 48000,
          usbRates: const [48000, 96000, 192000, 384000],
        ),
        384000,
      );
    });
  });

  group('DirectPcmStatus', () {
    test('编码文案与命中直出摘要格式正确', () {
      const s24 = DirectPcmStatus(
        rate: 96000,
        sourceRate: 96000,
        channels: 2,
        bitDepth: 24,
        encoding: kDirectPcmEncPcm24,
        isDirect: true,
        deviceName: 'USB DAC',
      );
      expect(s24.rateLabel, '96 kHz');
      expect(s24.encodingLabel, '24-bit PCM');
      expect(s24.summary, '高清直出 (Direct PCM)：已命中 Direct PCM 直出 · 96 kHz / 24-bit PCM · USB DAC');

      const sFloat = DirectPcmStatus(
        rate: 44100,
        sourceRate: 44100,
        channels: 2,
        bitDepth: 32,
        encoding: kDirectPcmEncPcmFloat,
        isDirect: false,
        deviceName: '',
      );
      expect(sFloat.rateLabel, '44.1 kHz');
      expect(sFloat.encodingLabel, '32-bit Float');
      expect(sFloat.summary, '高清直出 (Direct PCM)：系统托管输出 · 44.1 kHz / 32-bit Float');
    });

    test('相等性与 hashCode 正确比较所有字段', () {
      const a = DirectPcmStatus(
        rate: 192000,
        sourceRate: 192000,
        channels: 2,
        bitDepth: 32,
        encoding: kDirectPcmEncPcm32,
        isDirect: true,
        deviceName: 'Hi-Fi DAC',
      );
      const b = DirectPcmStatus(
        rate: 192000,
        sourceRate: 192000,
        channels: 2,
        bitDepth: 32,
        encoding: kDirectPcmEncPcm32,
        isDirect: true,
        deviceName: 'Hi-Fi DAC',
      );
      const c = DirectPcmStatus(
        rate: 192000,
        sourceRate: 192000,
        channels: 2,
        bitDepth: 32,
        encoding: kDirectPcmEncPcm32,
        isDirect: false,
        deviceName: 'Hi-Fi DAC',
      );
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(c)));
    });
  });
}
