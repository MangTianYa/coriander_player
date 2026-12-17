import 'dart:io';

import 'package:coriander_player/background_provider.dart';
import 'package:coriander_player/component/pixel_ui.dart';
import 'package:coriander_player/component/settings_tile.dart';
import 'package:coriander_player/utils.dart';
import 'package:filepicker_windows/filepicker_windows.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

const _platformChannel = MethodChannel("coriander_player/platform");

/// 设置页中的自定义图片背景控件：选择图片、开关、不透明度、模糊与清除。
class CustomBackgroundControl extends StatelessWidget {
  const CustomBackgroundControl({super.key});

  Future<void> _pickImage() async {
    if (Platform.isAndroid) {
      // 安卓端调用系统图片选择器，由原生侧把图片复制到应用私有目录
      try {
        final path = await _platformChannel
            .invokeMethod<String>("pickImage")
            .timeout(const Duration(minutes: 5));
        if (path == null || path.isEmpty) return;
        await BackgroundProvider.instance.setImagePath(path);
      } on PlatformException catch (err) {
        LOGGER.e("[custom background] pickImage failed: $err");
        showTextOnSnackBar("无法选择图片：${err.message ?? err.code}");
      } catch (err, trace) {
        LOGGER.e("[custom background] pickImage failed: $err",
            stackTrace: trace);
        showTextOnSnackBar("选择图片失败：$err");
      }
      return;
    }

    if (!Platform.isWindows) return;
    final picker = OpenFilePicker();
    picker.title = "选择背景图片";
    picker.filterSpecification = {
      "图片文件": "*.jpg;*.jpeg;*.png;*.bmp;*.webp;*.gif",
      "所有文件": "*.*",
    };
    picker.defaultFilterIndex = 0;

    final file = picker.getFile();
    if (file == null) return;

    await BackgroundProvider.instance.setImagePath(file.path);
  }

  Widget _pixelCard(BuildContext context, Widget child) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(24.0),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20.0, 16.0, 20.0, 16.0),
        child: child,
      ),
    );
  }

  Widget _pixelSliderCard(
    BuildContext context, {
    required String title,
    required String valueLabel,
    required Widget slider,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return _pixelCard(
      context,
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                title,
                style: TextStyle(
                  color: scheme.onSurface,
                  fontSize: 16.0,
                  fontWeight: FontWeight.w500,
                ),
              ),
              Text(
                valueLabel,
                style: TextStyle(
                  color: scheme.onSurfaceVariant,
                  fontSize: 13.0,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4.0),
          slider,
        ],
      ),
    );
  }

  /// 安卓端 Pixel 风格布局：纵向卡片，适配手机窄屏
  Widget _buildPixel(
    BuildContext context,
    BackgroundProvider bg,
    String? fileName,
  ) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _pixelCard(
          context,
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                "自定义背景",
                style: TextStyle(
                  color: scheme.onSurface,
                  fontSize: 16.0,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 2.0),
              Text(
                fileName == null ? "选择一张图片作为播放器背景（仅保存在本机）" : "当前图片：$fileName",
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: scheme.onSurfaceVariant,
                  fontSize: 13.0,
                ),
              ),
              const SizedBox(height: 14.0),
              Wrap(
                spacing: 8.0,
                runSpacing: 8.0,
                children: [
                  FilledButton.icon(
                    onPressed: _pickImage,
                    icon: const Icon(Symbols.image),
                    label: const Text("选择图片"),
                  ),
                  if (bg.hasImage)
                    OutlinedButton(
                      onPressed: () => bg.clearImage(),
                      child: const Text("清除"),
                    ),
                ],
              ),
            ],
          ),
        ),
        if (bg.hasImage) ...[
          const SizedBox(height: 8.0),
          SettingsTile(
            description: "启用自定义背景",
            action: Switch(
              value: bg.isOn,
              onChanged: (value) => bg.setEnabled(value),
            ),
          ),
          const SizedBox(height: 8.0),
          _pixelSliderCard(
            context,
            title: "背景不透明度",
            valueLabel: "${(bg.opacity * 100).round()}%",
            slider: Slider(
              value: bg.opacity,
              min: 0.05,
              max: 1.0,
              onChanged: bg.previewOpacity,
              onChangeEnd: bg.setOpacity,
            ),
          ),
          const SizedBox(height: 8.0),
          _pixelSliderCard(
            context,
            title: "界面不透明度",
            valueLabel: "${(bg.surfaceOpacity * 100).round()}%",
            slider: Slider(
              value: bg.surfaceOpacity,
              min: 0.15,
              max: 1.0,
              onChanged: bg.previewSurfaceOpacity,
              onChangeEnd: bg.setSurfaceOpacity,
            ),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: BackgroundProvider.instance,
      builder: (context, _) {
        final bg = BackgroundProvider.instance;
        final fileName = bg.path?.split(Platform.pathSeparator).last;

        if (isPixelUi) return _buildPixel(context, bg, fileName);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SettingsTile(
              description: "自定义背景",
              subtitle:
                  fileName == null ? "选择一张图片作为播放器背景（仅保存在本机）" : "当前图片：$fileName",
              action: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (bg.hasImage) ...[
                    TextButton(
                      onPressed: () => bg.clearImage(),
                      child: const Text("清除"),
                    ),
                    const SizedBox(width: 8.0),
                  ],
                  FilledButton.icon(
                    onPressed: _pickImage,
                    icon: const Icon(Symbols.image),
                    label: const Text("选择图片"),
                  ),
                ],
              ),
            ),
            if (bg.hasImage) ...[
              const SizedBox(height: 8.0),
              SettingsTile(
                description: "启用自定义背景",
                action: Switch(
                  value: bg.isOn,
                  onChanged: (value) => bg.setEnabled(value),
                ),
              ),
              const SizedBox(height: 8.0),
              SettingsTile(
                description: "背景不透明度",
                subtitle: "${(bg.opacity * 100).round()}%",
                action: SizedBox(
                  width: 220,
                  child: Slider(
                    value: bg.opacity,
                    min: 0.05,
                    max: 1.0,
                    onChanged: bg.previewOpacity,
                    onChangeEnd: bg.setOpacity,
                  ),
                ),
              ),
              const SizedBox(height: 8.0),
              SettingsTile(
                description: "界面不透明度",
                subtitle: "${(bg.surfaceOpacity * 100).round()}%",
                action: SizedBox(
                  width: 220,
                  child: Slider(
                    value: bg.surfaceOpacity,
                    min: 0.15,
                    max: 1.0,
                    onChanged: bg.previewSurfaceOpacity,
                    onChangeEnd: bg.setSurfaceOpacity,
                  ),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

/// 设置页中的「高斯模糊强度」统一调节控件：
/// 一处调节同时控制应用背景、各半透明毛玻璃表面与播放页背景的模糊程度。
class GlassBlurControl extends StatelessWidget {
  const GlassBlurControl({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: BackgroundProvider.instance,
      builder: (context, _) {
        final bg = BackgroundProvider.instance;
        final scheme = Theme.of(context).colorScheme;
        final label = "${bg.glassBlur.round()}";

        if (isPixelUi) {
          return Material(
            color: scheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(24.0),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20.0, 16.0, 20.0, 16.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        "高斯模糊强度",
                        style: TextStyle(
                          color: scheme.onSurface,
                          fontSize: 16.0,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      Text(
                        label,
                        style: TextStyle(
                          color: scheme.onSurfaceVariant,
                          fontSize: 13.0,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2.0),
                  Text(
                    "统一调节应用背景、毛玻璃面板与播放页的高斯模糊程度，0 为关闭模糊",
                    style: TextStyle(
                      color: scheme.onSurfaceVariant,
                      fontSize: 13.0,
                    ),
                  ),
                  Slider(
                    value: bg.glassBlur.clamp(0.0, 60.0),
                    min: 0.0,
                    max: 60.0,
                    divisions: 60,
                    label: label,
                    onChanged: bg.previewGlassBlur,
                    onChangeEnd: bg.setGlassBlur,
                  ),
                ],
              ),
            ),
          );
        }

        return SettingsTile(
          description: "高斯模糊强度",
          subtitle: "统一调节应用背景、毛玻璃面板与播放页的高斯模糊程度，0 为关闭模糊",
          action: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(label),
              const SizedBox(width: 8.0),
              SizedBox(
                width: 220.0,
                child: Slider(
                  value: bg.glassBlur.clamp(0.0, 60.0),
                  min: 0.0,
                  max: 60.0,
                  divisions: 60,
                  label: label,
                  onChanged: bg.previewGlassBlur,
                  onChangeEnd: bg.setGlassBlur,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
