/// 媒体库扫描过滤、文件夹合并去重与文件大小格式化纯逻辑工具。

/// 格式化文件大小（字节 → B / KB / MB / GB）。
String formatFileSize(int bytes) {
  if (bytes <= 0) return "";
  if (bytes < 1024) return "$bytes B";
  if (bytes < 1024 * 1024) {
    return "${(bytes / 1024.0).toStringAsFixed(1)} KB";
  }
  if (bytes < 1024 * 1024 * 1024) {
    return "${(bytes / (1024.0 * 1024.0)).toStringAsFixed(1)} MB";
  }
  return "${(bytes / (1024.0 * 1024.0 * 1024.0)).toStringAsFixed(2)} GB";
}

/// 规范化目录路径（统一斜杠并移除末尾多余分隔符，保留根路径如 `/` 或 `C:/`）。
String normalizeDirPath(String raw) {
  var p = raw.trim().replaceAll('\\', '/');
  while (p.length > 1 && p.endsWith('/')) {
    if (p.length == 3 && p[1] == ':') break; // Windows 盘符根路径 C:/
    p = p.substring(0, p.length - 1);
  }
  return p;
}

/// 判断 [candidatePath] 是否等于 [dirPath] 或位于其子目录下。
bool isPathInsideDir(
  String candidatePath,
  String dirPath, {
  bool caseInsensitive = false,
}) {
  var c = normalizeDirPath(candidatePath);
  var d = normalizeDirPath(dirPath);
  if (d.isEmpty || c.isEmpty) return false;
  if (caseInsensitive) {
    c = c.toLowerCase();
    d = d.toLowerCase();
  }
  if (c == d) return true;
  if (d == '/' || (d.length == 3 && d.endsWith(':/'))) {
    return c.startsWith(d);
  }
  return c.startsWith('$d/');
}

/// 判断一首本地曲目是否应被扫描过滤规则排除。
///
/// 规则：
/// - [skipShortAudio] 开启时排除时长大于 0 且小于 60 秒的音频；
/// - 位于任一 [excludedFolders]（或其子目录）内的文件被排除；
/// - 文件名包含任一 [excludedFilenameKeywords]（不区分大小写）的文件被排除。
bool shouldExcludeAudio({
  required String path,
  required int durationSecs,
  required bool skipShortAudio,
  required List<String> excludedFolders,
  required List<String> excludedFilenameKeywords,
  bool caseInsensitivePaths = false,
}) {
  if (skipShortAudio && durationSecs > 0 && durationSecs < 60) {
    return true;
  }
  for (final dir in excludedFolders) {
    if (dir.trim().isEmpty) continue;
    if (isPathInsideDir(path, dir, caseInsensitive: caseInsensitivePaths)) {
      return true;
    }
  }
  if (excludedFilenameKeywords.isNotEmpty) {
    final normalized = path.replaceAll('\\', '/');
    final slash = normalized.lastIndexOf('/');
    final fileName =
        (slash >= 0 ? normalized.substring(slash + 1) : normalized)
            .toLowerCase();
    for (final rawKw in excludedFilenameKeywords) {
      final kw = rawKw.trim().toLowerCase();
      if (kw.isNotEmpty && fileName.contains(kw)) {
        return true;
      }
    }
  }
  return false;
}

/// 合并「Android 媒体库发现目录」与「自定义文件夹」，剔除被屏蔽目录并折叠父子重叠目录，
/// 避免递归扫描同一子树产生重复曲目。
List<String> mergeScanFolders({
  required List<String> mediaStoreFolders,
  required List<String> customFolders,
  required List<String> excludedFolders,
  required bool useAndroidMediaStore,
  bool caseInsensitivePaths = false,
}) {
  final raw = <String>[
    if (useAndroidMediaStore) ...mediaStoreFolders,
    ...customFolders,
  ];
  final seen = <String>{};
  final candidates = <String>[];
  for (final item in raw) {
    final trimmed = item.trim();
    if (trimmed.isEmpty) continue;
    final norm = normalizeDirPath(trimmed);
    final key = caseInsensitivePaths ? norm.toLowerCase() : norm;
    if (!seen.add(key)) continue;
    var blocked = false;
    for (final ex in excludedFolders) {
      if (ex.trim().isEmpty) continue;
      if (isPathInsideDir(norm, ex, caseInsensitive: caseInsensitivePaths)) {
        blocked = true;
        break;
      }
    }
    if (!blocked) candidates.add(trimmed);
  }

  // 按路径长度升序排序，若某目录已被其祖先目录覆盖则跳过，避免递归扫描重复建索引。
  candidates.sort(
    (a, b) => normalizeDirPath(a).length.compareTo(normalizeDirPath(b).length),
  );
  final result = <String>[];
  for (final dir in candidates) {
    var covered = false;
    for (final ancestor in result) {
      if (isPathInsideDir(dir, ancestor,
          caseInsensitive: caseInsensitivePaths)) {
        covered = true;
        break;
      }
    }
    if (!covered) result.add(dir);
  }
  return result;
}
