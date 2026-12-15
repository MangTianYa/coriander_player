import 'package:coriander_player/app_settings.dart';
import 'package:coriander_player/src/rust/api/utils.dart';
import 'package:coriander_player/utils.dart';
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:github/github.dart';
import 'package:material_symbols_icons/symbols.dart';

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

class CheckForUpdate extends StatefulWidget {
  const CheckForUpdate({super.key});

  @override
  State<CheckForUpdate> createState() => _CheckForUpdateState();
}

class _CheckForUpdateState extends State<CheckForUpdate> {
  bool isChecking = false;
  @override
  Widget build(BuildContext context) {
    return Row(children: [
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
      const Padding(
        padding: EdgeInsets.symmetric(horizontal: 8.0),
        child: Text("当前版本：${AppSettings.version}"),
      ),
      if (isChecking)
        const Padding(
          padding: EdgeInsets.only(left: 16.0),
          child: SizedBox(
            width: 16.0,
            height: 16.0,
            child: CircularProgressIndicator(),
          ),
        ),
    ]);
  }
}

class NewestUpdateView extends StatelessWidget {
  const NewestUpdateView({
    super.key,
    required this.release,
  });

  final Release release;

  String _formatDate(DateTime? date) {
    if (date == null) return "";
    final local = date.toLocal();
    String two(int n) => n.toString().padLeft(2, "0");
    return "${local.year}-${two(local.month)}-${two(local.day)}";
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final title = (release.name?.trim().isNotEmpty ?? false)
        ? release.name!
        : "新版本 ${release.tagName ?? ""}";
    final body =
        (release.body?.trim().isNotEmpty ?? false) ? release.body! : "暂无更新说明";

    return Dialog(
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
                      launchInBrowser(uri: href);
                    }
                  },
                  padding: EdgeInsets.zero,
                  styleSheet: MarkdownStyleSheet.fromTheme(Theme.of(context)),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 16.0),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () {
                        launchInBrowser(uri: AppSettings.projectUrl);
                      },
                      child: const Text("项目主页"),
                    ),
                    const SizedBox(width: 8.0),
                    TextButton(
                      onPressed: () {
                        Navigator.pop(context);
                      },
                      child: const Text("取消"),
                    ),
                    const SizedBox(width: 8.0),
                    TextButton.icon(
                      onPressed: () {
                        if (release.htmlUrl != null) {
                          launchInBrowser(uri: release.htmlUrl!);
                        } else {
                          launchInBrowser(uri: AppSettings.projectReleasesUrl);
                        }
                        Navigator.pop(context);
                      },
                      icon: const Icon(Symbols.arrow_outward),
                      label: const Text("获取更新"),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
