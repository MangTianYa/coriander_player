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

const _platformChannel = MethodChannel("coriander_player/platform");

/// 使用系统默认方式打开外部链接。
/// 安卓端走原生 Intent.ACTION_VIEW；Linux 优先走 Rust xdg-open，失败回退 GTK 平台通道。
Future<void> openExternalUrl(String url) async {
  if (Platform.isAndroid) {
    try {
      await _platformChannel.invokeMethod("openUrl", {"uri": url});
    } catch (err, trace) {
      LOGGER.w("[openUrl] $err", stackTrace: trace);
    }
    return;
  }
  if (Platform.isLinux) {
    final opened = await launchInBrowser(uri: url);
    if (!opened) {
      try {
        await _platformChannel.invokeMethod("openUrl", {"uri": url});
      } catch (err, trace) {
        LOGGER.w("[openUrl] linux fallback $err", stackTrace: trace);
      }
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

/// 从 Release 资产中挑选 Linux 安装包（优先 `.AppImage` → `.deb` → `linux` `.tar.gz`）。
ReleaseAsset? pickLinuxAsset(Release release) {
  final assets = release.assets ?? const <ReleaseAsset>[];
  ReleaseAsset? appImage;
  ReleaseAsset? deb;
  ReleaseAsset? tarball;
  for (final asset in assets) {
    final name = (asset.name ?? "").toLowerCase();
    if (name.contains("debug")) continue;
    if (name.endsWith(".appimage")) {
      appImage ??= asset;
    } else if (name.endsWith(".deb")) {
      deb ??= asset;
    } else if (name.contains("linux") &&
        (name.endsWith(".tar.gz") || name.endsWith(".tgz"))) {
      tarball ??= asset;
    }
  }
  return appImage ?? deb ?? tarball;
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

class _NewestUpdateViewState extends State<NewestUpdateView> {
  bool _busy = false;
  double? _progress;
  String? _status;
  String? _error;
  int _received = 0;
  int? _total;

  Release get release => widget.release;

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

  /// 安卓端：用系统浏览器打开 APK 下载直链，由浏览器下载、用户在通知栏点击安装。
  ///
  /// 应用自身不再下载也不安装 APK、不申请 REQUEST_INSTALL_PACKAGES：应用内下载并
  /// 调起安装器属于 Play Protect 重点打击的「应用内安装器」特征，侧载包容易被
  /// 误判为有害应用；交给浏览器后下载与安装均由浏览器 / 系统文件管理器完成。
  Future<bool> _openApkInBrowser(String url) async {
    try {
      final ok =
          await _platformChannel.invokeMethod<bool>("openUrl", {"uri": url});
      return ok == true;
    } catch (err, trace) {
      LOGGER.w("[openUrl] $err", stackTrace: trace);
      return false;
    }
  }

  Future<void> _downloadAndInstall() async {
    if (_busy) return;
    final isAndroid = Platform.isAndroid;
    final isLinux = Platform.isLinux;
    final asset = isAndroid
        ? pickApkAsset(release)
        : isLinux
            ? pickLinuxAsset(release)
            : pickInstallerAsset(release);
    final url = asset?.browserDownloadUrl;
    if (asset == null || url == null || url.isEmpty) {
      setState(() {
        _error = isAndroid
            ? "该版本未找到安卓安装包"
            : isLinux
                ? "该版本未找到 Linux 安装包"
                : "该版本未找到 Windows 安装包";
      });
      return;
    }

    if (isLinux) {
      await openExternalUrl(url);
      if (!mounted) return;
      setState(() {
        _error = null;
        _status = "已在系统浏览器中打开 Linux 安装包下载链接。下载完成后解压或安装即可覆盖升级。";
      });
      return;
    }

    if (isAndroid) {
      final opened = await _openApkInBrowser(url);
      if (!mounted) return;
      setState(() {
        if (opened) {
          _error = null;
          _status = "已在浏览器中打开安装包下载链接。下载完成后点击通知栏里的文件即可安装"
              "（覆盖安装不会丢失数据）；若浏览器未自动开始下载，请在下载页手动点击下载。";
        } else {
          _status = null;
          _error = "无法打开系统浏览器，请手动访问项目主页下载安卓安装包：${AppSettings.projectUrl}";
        }
      });
      return;
    }

    final fileName = path.basename(asset.name ?? "coriander_player-setup.exe");

    setState(() {
      _busy = true;
      _progress = 0.0;
      _received = 0;
      _total = asset.size;
      _error = null;
      _status = "正在下载安装包…";
    });

    try {
      final installerPath = await downloadInstaller(
        url: url,
        fileName: fileName,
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
                        label: Text(_busy
                            ? "下载中…"
                            : (Platform.isAndroid || Platform.isLinux
                                ? "前往下载"
                                : "获取更新")),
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
