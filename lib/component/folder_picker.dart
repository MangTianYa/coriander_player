import 'dart:async';
import 'dart:io';

import 'package:coriander_player/utils.dart';
import 'package:filepicker_windows/filepicker_windows.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const _platformChannel = MethodChannel("coriander_player/platform");

/// 选择音乐文件夹：
/// - Windows：使用系统文件夹选择对话框；
/// - Linux：调用 GTK 原生文件夹选择器（GtkFileChooserNative / XDG Portal）；
/// - 安卓：调用系统原生文件夹选择器（SAF），并把选中的目录解析为真实路径。
Future<String?> pickMusicFolder(BuildContext context) async {
  if (Platform.isLinux) {
    try {
      final path = await _platformChannel
          .invokeMethod<String>("pickFolder")
          .timeout(const Duration(minutes: 5));
      if (path != null && path.isNotEmpty) return path;
      return null;
    } on TimeoutException {
      showTextOnSnackBar("文件夹选择超时，请重试。");
      return null;
    } catch (err, trace) {
      LOGGER.e("[pickFolder] linux native failed: $err", stackTrace: trace);
      showTextOnSnackBar("无法打开文件夹选择器：$err");
      return null;
    }
  }

  if (Platform.isWindows) {
    try {
      final path = await _platformChannel
          .invokeMethod<String>("pickFolder")
          .timeout(const Duration(minutes: 5));
      if (path != null && path.isNotEmpty) return path;
      return null;
    } on MissingPluginException {
      final dirPicker = DirectoryPicker();
      dirPicker.title = "选择文件夹";
      final dir = dirPicker.getDirectory();
      return dir?.path;
    } catch (err, trace) {
      LOGGER.e("[pickFolder] windows native failed: $err", stackTrace: trace);
      showTextOnSnackBar("无法打开文件夹选择器：$err");
      return null;
    }
  }

  if (Platform.isAndroid) {
    try {
      // 先确保已获得音频读取权限（等待系统弹窗结果），否则扫描阶段会失败
      final granted = await _platformChannel
          .invokeMethod<bool>("requestAudioPermission")
          .timeout(const Duration(minutes: 1));
      if (granted != true) {
        if (context.mounted) {
          final goSettings = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text("需要音频读取权限"),
              content: const Text(
                "扫描本地音乐需要「音乐和音频」读取权限，请在系统设置中为本应用开启后重试。",
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text("取消"),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text("去设置"),
                ),
              ],
            ),
          );
          if (goSettings == true) {
            await _platformChannel.invokeMethod("openAppSettings");
          }
        }
        return null;
      }

      final result = await _platformChannel
          .invokeMapMethod<String, dynamic>("pickFolder")
          .timeout(const Duration(minutes: 5));
      if (result == null) return null;

      final path = result["path"] as String?;
      if (path != null && path.isNotEmpty) {
        return path;
      }

      showTextOnSnackBar("无法获取所选文件夹的路径，请选择设备存储中的文件夹。");
      return null;
    } on TimeoutException {
      showTextOnSnackBar("文件夹选择超时，请重试。");
      return null;
    } on PlatformException catch (err) {
      LOGGER.e("[pickFolder] $err");
      showTextOnSnackBar("无法打开文件夹选择器：${err.message ?? err.code}");
      return null;
    } catch (err, trace) {
      LOGGER.e("[pickFolder] $err", stackTrace: trace);
      showTextOnSnackBar("选择文件夹失败：$err");
      return null;
    }
  }

  return null;
}
