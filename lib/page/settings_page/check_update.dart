import 'dart:io';
import 'package:coriander_player/component/settings_tile.dart';

import 'package:coriander_player/app_exit.dart';
import 'package:coriander_player/app_settings.dart';
import 'package:coriander_player/src/rust/api/utils.dart';
import 'package:coriander_player/utils.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:github/github.dart';
import 'package:http/http.dart' as http;
import 'package:material_symbols_icons/symbols.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

const _platformChannel = MethodChannel("coriander_player/platform");

/// 使用系统默认方式打开外部链接。
/// 安卓端走原生 Intent.ACTION_VIEW（Rust 的 launchInBrowser 仅支持 Windows）。
Future<void> openExternalUrl(String url) async {
  if (Platform.isAndroid) {
    try {
      await _platformChannel.invokeMethod("openUrl", {"uri": url});
    } catch (err, trace) {
      LOGGER.w("[openUrl] $err", stackTrace: trace);
    }
    return;
  }
  await launchInBrowser(uri: url);
}

/// 解析版本号（忽略 v/V 前缀与后缀），例如 "v1.6.4" -> [1, 6, 4]。
List<int> parseVersion(String? version) {
  if (version == null) return const [];
  final cleaned = version.trim().replaceFirst(RegExp(r'^[vV]'), '');
  final match = RegExp(r'\d+(\.\d+)*').firstMatch(cleaned);
  if (match == null) return const [];
  return match.group(0)!.split('.').map(int.parse).toList();
}

/// 比较两个版本号：a > b 返回正数，a < b 返回负数，相等返回 0。
int compareVersions(String? a, String? b) {
  final pa = parseVersion(a);
  final pb = parseVersion(b);
  final len = pa.length > pb.length ? pa.length : pb.length;
  for (var i = 0; i < len; i++) {
    final va = i < pa.length ? pa[i] : 0;
    final vb = i < pb.length ? pb[i] : 0;
    if (va != vb) return va - vb;
  }
  return 0;
}

/// 从 Release 资产中挑选 Windows 安装包（优先 *-setup.exe）。
ReleaseAsset? pickInstallerAsset(Release release) {
  final assets = release.assets ?? const <ReleaseAsset>[];
  for (final asset in assets) {
    final name = (asset.name ?? "").toLowerCase();
    if (name.endsWith("-setup.exe")) return asset;
  }
  for (final asset in assets) {
    final name = (asset.name ?? "").toLowerCase();
    if (name.contains("setup") && name.endsWith(".exe")) return asset;
  }
  return null;
}

/// 从 Release 资产中挑选安卓安装包（.apk，优先名称含 android / arm64 的资产）。
ReleaseAsset? pickApkAsset(Release release) {
  final assets = release.assets ?? const <ReleaseAsset>[];
  ReleaseAsset? androidFallback;
  ReleaseAsset? fallback;
  for (final asset in assets) {
    final name = (asset.name ?? "").toLowerCase();
    if (!name.endsWith(".apk")) continue;
    // 跳过调试包：debug 签名无法覆盖正式版安装，且体积更大
    if (name.contains("debug")) continue;
    fallback ??= asset;
    if (name.contains("android") || name.contains("arm64")) {
      if (name.contains("release")) return asset;
      androidFallback ??= asset;
    }
  }
  return androidFallback ?? fallback;
}

/// 构造 Inno Setup 覆盖安装参数：静默安装、自动关闭占用文件的旧应用。
/// 若当前程序安装在用户目录（如 %LOCALAPPDATA%\Programs），追加 /CURRENTUSER。
List<String> buildInstallerArgs(String executablePath) {
  final args = <String>[
    "/VERYSILENT",
    "/SUPPRESSMSGBOXES",
    "/NORESTART",
    "/CLOSEAPPLICATIONS",
    "/RESTARTAPPLICATIONS",
  ];
  final normalized = executablePath.replaceAll("/", "\\").toLowerCase();
  final localAppData = Platform.environment["LOCALAPPDATA"];
  if (localAppData != null && localAppData.isNotEmpty) {
    final prefix = "${localAppData.replaceAll("/", "\\").toLowerCase()}\\";
    if (normalized.startsWith(prefix)) {
      args.add("/CURRENTUSER");
    }
  }
  return args;
}

/// 下载安装包到临时目录，返回本地文件路径。
Future<String> downloadInstaller({
  required String url,
  required String fileName,
  void Function(int received, int? total)? onProgress,
  Directory? directory,
  bool reuseExisting = false,
}) async {
  final dir = directory ??
      Directory(
          path.join(Directory.systemTemp.path, "coriander_player_update"));
  if (!await dir.exists()) {
    await dir.create(recursive: true);
  }
  final dest = File(path.join(dir.path, fileName));
  if (await dest.exists()) {
    // 之前已完整下载过（例如去系统设置授权「安装未知应用」后重试）时直接复用，
    // 避免重复下载整个安装包。
    if (reuseExisting && await dest.length() > 0) return dest.path;
    await dest.delete();
  }

  final client = http.Client();
  IOSink? sink;
  try {
    final request = http.Request("GET", Uri.parse(url));
    final response = await client.send(request);
    if (response.statusCode != 200) {
      throw HttpException("下载失败：HTTP ${response.statusCode}");
    }
    final total = response.contentLength;
    sink = dest.openWrite();
    var received = 0;
    await for (final chunk in response.stream) {
      sink.add(chunk);
      received += chunk.length;
      onProgress?.call(received, total);
    }
    await sink.flush();
    await sink.close();
    sink = null;
    if (received <= 0) {
      throw const HttpException("下载失败：安装包为空");
    }
    return dest.path;
  } catch (err) {
    try {
      await sink?.close();
    } catch (_) {}
    try {
      if (await dest.exists()) await dest.delete();
    } catch (_) {}
    rethrow;
  } finally {
    client.close();
  }
}

class CheckForUpdate extends StatefulWidget {
  const CheckForUpdate({super.key});

  @override
  State<CheckForUpdate> createState() => _CheckForUpdateState();
}

class _CheckForUpdateState extends State<CheckForUpdate> {
  bool isChecking = false;
  @override
  Widget build(BuildContext context) {
    return SettingsTile(
      description: "检查更新",
      subtitle: "当前版本：${AppSettings.version}",
      action: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          FilledButton.icon(
            icon: const Icon(Symbols.update),
            label: const Text("检查更新"),
            onPressed: isChecking
                ? null
                : () async {
                setState(() {
                  isChecking = true;
                });

                try {
                  final releases = await AppSettings.github.repositories
                      .listReleases(
                        RepositorySlug(
                          AppSettings.projectOwner,
                          AppSettings.projectRepo,
                        ),
                      )
                      .toList();
                  if (releases.isEmpty) {
                    if (context.mounted) {
                      showTextOnSnackBar("暂无发布版本");
                    }
                  } else {
                    Release? newest;
                    for (final release in releases) {
                      if (newest == null ||
                          compareVersions(release.tagName, newest.tagName) >
                              0) {
                        newest = release;
                      }
                    }
                    if (compareVersions(newest!.tagName, AppSettings.version) >
                        0) {
                      if (context.mounted) {
                        showDialog(
                          context: context,
                          barrierDismissible: false,
                          builder: (context) =>
                              NewestUpdateView(release: newest!),
                        );
                      }
                    } else {
                      if (context.mounted) {
                        showTextOnSnackBar("当前已是最新版本");
                      }
                    }
                  }
                } catch (err, trace) {
                  LOGGER.e(err, stackTrace: trace);
                  if (context.mounted) {
                    showTextOnSnackBar("网络异常，请稍后重试");
                  }
                } finally {
                  if (mounted) {
                    setState(() {
                      isChecking = false;
                    });
                  }
                }
              },
      ),
          if (isChecking)
            const Padding(
              padding: EdgeInsets.only(left: 12.0),
              child: SizedBox(
                width: 16.0,
                height: 16.0,
                child: CircularProgressIndicator(strokeWidth: 2.0),
              ),
            ),
        ],
      ),
    );
  }
}

class NewestUpdateView extends StatefulWidget {
  const NewestUpdateView({
    super.key,
    required this.release,
  });

  final Release release;

  @override
  State<NewestUpdateView> createState() => _NewestUpdateViewState();
}

class _NewestUpdateViewState extends State<NewestUpdateView>
    with WidgetsBindingObserver {
  bool _busy = false;
  double? _progress;
  String? _status;
  String? _error;
  int _received = 0;
  int? _total;

  /// 是否因缺少「安装未知应用」权限跳到了系统授权页；返回应用后若已授权则自动继续。
  bool _awaitingInstallPermission = false;

  Release get release => widget.release;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    if (!_awaitingInstallPermission || _busy) return;
    _awaitingInstallPermission = false;
    _resumeAfterInstallPermission();
  }

  /// 从「安装未知应用」授权页返回后：若已授权则自动继续下载并覆盖安装。
  Future<void> _resumeAfterInstallPermission() async {
    try {
      final allowed =
          await _platformChannel.invokeMethod<bool>("canInstallPackages");
      if (allowed != true) {
        if (mounted) {
          setState(() {
            _error = "尚未允许「安装未知应用」，请授权后点击「获取更新」重试";
          });
        }
        return;
      }
    } catch (_) {
      // 无法确认权限时直接继续，由 installApk 阶段兜底
    }
    if (!mounted || _busy) return;
    setState(() {
      _error = null;
    });
    await _downloadAndInstall();
  }

  String _formatDate(DateTime? date) {
    if (date == null) return "";
    final local = date.toLocal();
    String two(int n) => n.toString().padLeft(2, "0");
    return "${local.year}-${two(local.month)}-${two(local.day)}";
  }

  String _formatBytes(int bytes) {
    if (bytes >= 1024 * 1024) {
      return "${(bytes / 1024 / 1024).toStringAsFixed(1)} MB";
    }
    if (bytes >= 1024) {
      return "${(bytes / 1024).toStringAsFixed(1)} KB";
    }
    return "$bytes B";
  }

  Future<void> _downloadAndInstall() async {
    if (_busy) return;
    _awaitingInstallPermission = false;
    final isAndroid = Platform.isAndroid;
    final asset =
        isAndroid ? pickApkAsset(release) : pickInstallerAsset(release);
    final url = asset?.browserDownloadUrl;
    if (asset == null || url == null || url.isEmpty) {
      setState(() {
        _error = isAndroid ? "该版本未找到安卓安装包" : "该版本未找到 Windows 安装包";
      });
      return;
    }

    final fileName = path.basename(
      asset.name ??
          (isAndroid
              ? "coriander_player-update.apk"
              : "coriander_player-setup.exe"),
    );

    if (isAndroid) {
      // 下载前先确认「安装未知应用」权限，避免下载完整个 APK 才发现无法安装
      try {
        final allowed = await _platformChannel
            .invokeMethod<bool>("canInstallPackages");
        if (allowed == false) {
          _awaitingInstallPermission = true;
          await _platformChannel.invokeMethod("requestInstallPermission");
          if (!mounted) return;
          setState(() {
            _error = "请在系统设置中允许本应用「安装未知应用」，授权后返回将自动开始下载并安装";
          });
          return;
        }
      } on PlatformException catch (_) {
        // 通道不可用时交由 installApk 阶段的权限检查兜底
      } catch (_) {}
    }

    setState(() {
      _busy = true;
      _progress = 0.0;
      _received = 0;
      _total = asset.size;
      _error = null;
      _status = "正在下载安装包…";
    });

    try {
      Directory? downloadDir;
      if (isAndroid) {
        // 安卓：下载到应用缓存目录，随后由原生层复制到 cacheDir/update 并经 FileProvider 交给系统安装程序
        final tempDir = await getTemporaryDirectory();
        downloadDir =
            Directory(path.join(tempDir.path, "coriander_player_update"));
      }
      final installerPath = await downloadInstaller(
        url: url,
        fileName: fileName,
        directory: downloadDir,
        reuseExisting: isAndroid,
        onProgress: (received, total) {
          if (!mounted) return;
          setState(() {
            _received = received;
            _total = total ?? asset.size ?? _total;
            _progress =
                (_total != null && _total! > 0) ? received / _total! : null;
          });
        },
      );
      if (!mounted) return;
      setState(() {
        _status = "下载完成，正在启动安装程序…";
        _progress = 1.0;
      });

      if (isAndroid) {
        try {
          await _platformChannel.invokeMethod("installApk", {
            "path": installerPath,
          });
          if (!mounted) return;
          setState(() {
            _busy = false;
            _status = "已打开系统安装程序，请点击「更新」完成覆盖安装，安装完成后将自动打开应用";
          });
        } on PlatformException catch (err) {
          if (!mounted) return;
          setState(() {
            _busy = false;
            _status = null;
            _error = err.code == "permission"
                ? "请在系统设置中允许本应用「安装未知应用」后重试"
                : (err.message ?? "无法启动安装程序");
          });
        }
        return;
      }

      // 启动静默覆盖安装；安装完成后由安装程序重新启动应用
      await Process.start(
        installerPath,
        buildInstallerArgs(Platform.resolvedExecutable),
        mode: ProcessStartMode.detached,
      );
      // 退出当前应用，避免占用安装目录中的文件
      await exitApplication();
    } catch (err, trace) {
      LOGGER.e("[update] download/install failed: $err", stackTrace: trace);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = "更新失败：$err";
        _status = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final title = (release.name?.trim().isNotEmpty ?? false)
        ? release.name!
        : "新版本 ${release.tagName ?? ""}";
    final body =
        (release.body?.trim().isNotEmpty ?? false) ? release.body! : "暂无更新说明";

    return PopScope(
      canPop: !_busy,
      child: Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: SizedBox(
          width: 560,
          height: 420,
          child: Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(bottom: 16.0),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          style: TextStyle(
                            color: scheme.onSurface,
                            fontSize: 18.0,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      const SizedBox(width: 16.0),
                      Text(
                        "${release.tagName}\n${_formatDate(release.publishedAt)}",
                        textAlign: TextAlign.end,
                        style: TextStyle(color: scheme.onSurface),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Markdown(
                    data: body,
                    onTapLink: (text, href, title) {
                      if (href != null) {
                        openExternalUrl(href);
                      }
                    },
                    padding: EdgeInsets.zero,
                    styleSheet: MarkdownStyleSheet.fromTheme(Theme.of(context)),
                  ),
                ),
                if (_status != null || _error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12.0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (_status != null)
                          Text(
                            _status!,
                            style: TextStyle(
                              fontSize: 13.0,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        if (_busy) ...[
                          const SizedBox(height: 6.0),
                          LinearProgressIndicator(
                            value: _progress,
                            borderRadius: BorderRadius.circular(2.0),
                          ),
                          const SizedBox(height: 4.0),
                          Text(
                            "${_formatBytes(_received)} / "
                            "${_total != null && _total! > 0 ? _formatBytes(_total!) : "未知大小"}",
                            style: TextStyle(
                              fontSize: 12.0,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                        if (_error != null)
                          Text(
                            _error!,
                            style: TextStyle(
                              fontSize: 13.0,
                              color: scheme.error,
                            ),
                          ),
                      ],
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.only(top: 16.0),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () {
                                openExternalUrl(AppSettings.projectUrl);
                              },
                        child: const Text("项目主页"),
                      ),
                      const SizedBox(width: 8.0),
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () {
                                Navigator.pop(context);
                              },
                        child: const Text("取消"),
                      ),
                      const SizedBox(width: 8.0),
                      TextButton.icon(
                        onPressed: _busy ? null : _downloadAndInstall,
                        icon: const Icon(Symbols.download),
                        label: Text(_busy ? "下载中…" : "获取更新"),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
