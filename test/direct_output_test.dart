import 'package:coriander_player/play_service/audio_output_bridge.dart';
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
}
