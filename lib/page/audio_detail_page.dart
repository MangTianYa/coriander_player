import 'dart:io';

import 'package:coriander_player/app_paths.dart' as app_paths;
import 'package:coriander_player/background_provider.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/jellyfin/jellyfin_source.dart';
import 'package:coriander_player/mochi_ui.dart';
import 'package:coriander_player/play_service/loudness_service.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/src/rust/api/utils.dart';
import 'package:coriander_player/utils.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:path/path.dart' as p;

/// Mochi Material 3 Expressive 歌曲详细信息页（Windows / Android 统一设计语言）。
///
/// 采用 28dp G2 连续圆角 Hero 曲目卡片 + 26dp 分组卡片（关联曲库 / 音频规格 /
/// 响度信息 / 文件与来源），并自动适配：
/// - 独立路由（`AUDIO_DETAIL_PAGE`）与播放页模糊封面叠加模式（`transparentBackground`）
/// - 桌面宽屏居中布局与移动端紧凑纵向布局
/// - 自定义壁纸与界面不透明度设置
class AudioDetailPage extends StatefulWidget {
  const AudioDetailPage({
    super.key,
    required this.audio,
    this.transparentBackground = false,
  });

  final Audio audio;

  /// 是否强制使用透明背景：用于叠加在播放页的模糊封面背景之上，
  /// 避免页面自身底色遮住背景或启用自定义背景时透出全局壁纸。
  final bool transparentBackground;

  @override
  State<AudioDetailPage> createState() => _AudioDetailPageState();
}

class _AudioDetailPageState extends State<AudioDetailPage> {
  Future<int?>? _fileSizeFuture;

  @override
  void initState() {
    super.initState();
    _initFileSize();
  }

  @override
  void didUpdateWidget(covariant AudioDetailPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.audio.path != widget.audio.path) {
      _initFileSize();
    }
  }

  void _initFileSize() {
    if (widget.audio.source == AudioSourceType.jellyfin) {
      _fileSizeFuture = null;
      return;
    }
    _fileSizeFuture = _readFileSize(widget.audio.path);
  }

  static Future<int?> _readFileSize(String filePath) async {
    try {
      final stat = await File(filePath).stat();
      if (stat.type == FileSystemEntityType.notFound) return null;
      return stat.size;
    } catch (_) {
      return null;
    }
  }

  static String _formatSampleRate(int? sampleRate) {
    if (sampleRate == null || sampleRate <= 0) return "未知";
    if (sampleRate >= 1000000) {
      final mhz = sampleRate / 1000000.0;
      return "${mhz.toStringAsFixed(2)} MHz";
    }
    if (sampleRate >= 1000) {
      final khz = sampleRate / 1000.0;
      final formatted =
          sampleRate % 1000 == 0 ? khz.toStringAsFixed(0) : khz.toStringAsFixed(1);
      return "$formatted kHz";
    }
    return "$sampleRate Hz";
  }

  static String _formatBitrate(int? bitrate) {
    if (bitrate == null || bitrate <= 0) return "未知";
    return "$bitrate kbps";
  }

  static String _formatFileSize(int bytes) {
    if (bytes < 1024) return "$bytes B";
    if (bytes < 1024 * 1024) return "${(bytes / 1024).toStringAsFixed(1)} KB";
    if (bytes < 1024 * 1024 * 1024) {
      return "${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB";
    }
    return "${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB";
  }

  static String _formatTimestamp(int epochSeconds) {
    if (epochSeconds <= 0) return "未知";
    final dt = DateTime.fromMillisecondsSinceEpoch(epochSeconds * 1000);
    String two(int v) => v.toString().padLeft(2, '0');
    return "${dt.year}-${two(dt.month)}-${two(dt.day)} "
        "${two(dt.hour)}:${two(dt.minute)}:${two(dt.second)}";
  }

  static String _formatAudioFormat(Audio audio) {
    if (audio.source == AudioSourceType.jellyfin) {
      return "Jellyfin 流媒体";
    }
    final ext = p.extension(audio.path).replaceFirst('.', '').trim();
    if (ext.isEmpty) return "未知";
    return ext.toUpperCase();
  }

  void _playThisTrack() {
    final audio = widget.audio;
    final lib = AudioLibrary.instance.audioCollection;
    final idx = lib.indexWhere((a) => a.path == audio.path);
    if (idx >= 0) {
      PlayService.instance.playbackService.play(idx, lib);
    } else {
      PlayService.instance.playbackService.play(0, [audio]);
    }
    showQuickToast(context, "开始播放“${audio.title}”");
  }

  void _addToNext() {
    PlayService.instance.playbackService.addToNext(widget.audio);
    showQuickToast(context, "已添加为下一首播放");
  }

  void _openCollectionDetail(String path, Object extra) {
    // 若当前处于播放页之上的根路由（NowPlayingDetailPage），必须使用 context.go
    // 关闭播放页并切入主壳对应分支；若直接使用 context.push 会把分支路由压到
    // 播放页下层或产生空屏。普通曲库入口进入时仍使用 context.push 保留返回栈。
    if (widget.transparentBackground) {
      context.go(path, extra: extra);
    } else {
      context.push(path, extra: extra);
    }
  }

  Future<void> _copyText(String text, String label) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    showQuickToast(context, "已复制$label");
  }

  @override
  Widget build(BuildContext context) {
    final audio = widget.audio;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final isAndroid = Platform.isAndroid;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    final isJellyfin = audio.source == AudioSourceType.jellyfin;
    final artistCollection = isJellyfin
        ? JellyfinSource.instance.artistCollection
        : AudioLibrary.instance.artistCollection;
    final albumCollection = isJellyfin
        ? JellyfinSource.instance.albumCollection
        : AudioLibrary.instance.albumCollection;

    final artists = <Artist>[
      for (final name in audio.splitedArtists)
        if (artistCollection[name] != null) artistCollection[name]!,
    ];
    final album = albumCollection[audio.album];

    // 播放页模糊封面之上使用柔光半透明卡片；常规页面使用 Mochi 分组卡片色（自动随壁纸不透明度联动）
    final Color? sectionColor = widget.transparentBackground
        ? (isDark
            ? Colors.white.withValues(alpha: 0.11)
            : Colors.white.withValues(alpha: 0.66))
        : null;

    final durationText =
        Duration(milliseconds: (audio.duration * 1000).toInt()).toStringHMMSS();
    final formatText = _formatAudioFormat(audio);
    final sampleRateText = _formatSampleRate(audio.sampleRate);
    final bitrateText = _formatBitrate(audio.bitrate);

    return ListenableBuilder(
      listenable: BackgroundProvider.instance,
      builder: (context, _) => Material(
        color: widget.transparentBackground
            ? Colors.transparent
            : backgroundAwareColor(scheme.surface),
        child: SafeArea(
          top: isAndroid,
          bottom: false,
          child: CustomScrollView(
            slivers: [
              // 顶部标题栏：安卓显示返回按钮 + 标题；桌面常规模式对齐 PageScaffold 大标题
              if (isAndroid || !widget.transparentBackground)
                SliverToBoxAdapter(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 920.0),
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          16.0,
                          isAndroid ? 10.0 : 12.0,
                          16.0,
                          8.0,
                        ),
                        child: Row(
                          children: [
                            if (isAndroid) ...[
                              const MochiBackButton(),
                              const SizedBox(width: 8.0),
                            ],
                            Expanded(
                              child: Text(
                                "详细信息",
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: scheme.onSurface,
                                  fontSize: isAndroid ? 22.0 : 26.0,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.3,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),

              SliverToBoxAdapter(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 920.0),
                    child: Padding(
                      padding: EdgeInsets.only(
                        top: 4.0,
                        bottom: isAndroid ? 168.0 + bottomInset : 48.0,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // 1. Hero 曲目卡片
                          _HeroTrackCard(
                            audio: audio,
                            formatText: formatText,
                            sampleRateText: sampleRateText,
                            bitrateText: bitrateText,
                            durationText: durationText,
                            fileSizeFuture: _fileSizeFuture,
                            cardColor: sectionColor,
                            onPlay: _playThisTrack,
                            onAddToNext: _addToNext,
                          ),

                          // 2. 关联曲库（艺术家 / 专辑）
                          const MochiSectionHeader(title: "关联曲库"),
                          MochiSection(
                            color: sectionColor,
                            padding: EdgeInsets.zero,
                            showDividers: true,
                            dividerIndent: 58.0,
                            children: [
                              if (artists.isNotEmpty)
                                for (final artist in artists)
                                  _LinkRow(
                                    icon: Symbols.artist,
                                    iconBg: const Color(0xFF4F46E5),
                                    label: "艺术家",
                                    title: artist.name,
                                    subtitle:
                                        "${artist.works.length} 首歌曲 · ${artist.albumsMap.length} 张专辑",
                                    onTap: () => _openCollectionDetail(
                                      app_paths.ARTIST_DETAIL_PAGE,
                                      artist,
                                    ),
                                  )
                              else
                                _LinkRow(
                                  icon: Symbols.artist,
                                  iconBg: const Color(0xFF4F46E5),
                                  label: "艺术家",
                                  title:
                                      audio.artist.isEmpty ? "未知" : audio.artist,
                                ),
                              if (album != null)
                                _LinkRow(
                                  icon: Symbols.album,
                                  iconBg: const Color(0xFFD97706),
                                  label: "专辑",
                                  title: album.name,
                                  subtitle: "${album.works.length} 首歌曲",
                                  onTap: () => _openCollectionDetail(
                                    app_paths.ALBUM_DETAIL_PAGE,
                                    album,
                                  ),
                                )
                              else
                                _LinkRow(
                                  icon: Symbols.album,
                                  iconBg: const Color(0xFFD97706),
                                  label: "专辑",
                                  title:
                                      audio.album.isEmpty ? "未知" : audio.album,
                                ),
                            ],
                          ),

                          // 3. 音频规格
                          const MochiSectionHeader(title: "音频规格"),
                          MochiSection(
                            color: sectionColor,
                            padding: EdgeInsets.zero,
                            showDividers: true,
                            dividerIndent: 52.0,
                            children: [
                              _SpecRow(
                                icon: Symbols.audio_file,
                                label: "音频格式",
                                value: formatText,
                              ),
                              _SpecRow(
                                icon: Symbols.graphic_eq,
                                label: "采样率",
                                value: sampleRateText,
                              ),
                              _SpecRow(
                                icon: Symbols.speed,
                                label: "码率",
                                value: bitrateText,
                              ),
                              _SpecRow(
                                icon: Symbols.schedule,
                                label: "时长",
                                value: durationText,
                              ),
                              _SpecRow(
                                icon: Symbols.tag,
                                label: "音轨号",
                                value: audio.track > 0 ? "#${audio.track}" : "未知",
                              ),
                              if (!isJellyfin)
                                FutureBuilder<int?>(
                                  future: _fileSizeFuture,
                                  builder: (context, snap) {
                                    final sizeText = snap.data != null
                                        ? _formatFileSize(snap.data!)
                                        : (snap.connectionState ==
                                                ConnectionState.done
                                            ? "未知"
                                            : "读取中…");
                                    return _SpecRow(
                                      icon: Symbols.hard_drive,
                                      label: "文件大小",
                                      value: sizeText,
                                    );
                                  },
                                ),
                            ],
                          ),

                          // 4. 响度信息（存在 ReplayGain 标签时显示）
                          if (LoudnessService.hasReplayGainTag(audio)) ...[
                            const MochiSectionHeader(
                              title: "响度信息（ReplayGain）",
                            ),
                            _ReplayGainSection(
                              audio: audio,
                              sectionColor: sectionColor,
                            ),
                          ],

                          // 5. 文件与来源
                          const MochiSectionHeader(title: "文件与来源"),
                          MochiSection(
                            color: sectionColor,
                            padding: EdgeInsets.zero,
                            showDividers: true,
                            dividerIndent: 52.0,
                            children: [
                              if (isJellyfin) ...[
                                _SpecRow(
                                  icon: Symbols.cloud,
                                  label: "媒体来源",
                                  value:
                                      "Jellyfin${JellyfinSource.instance.serverName == null ? "" : "（${JellyfinSource.instance.serverName}）"}",
                                ),
                                _PathActionRow(
                                  icon: Symbols.fingerprint,
                                  label: "曲目 ID",
                                  value: audio.sourceId ?? "未知",
                                  actions: [
                                    if (audio.sourceId != null)
                                      FilledButton.tonalIcon(
                                        onPressed: () => _copyText(
                                          audio.sourceId!,
                                          "曲目 ID",
                                        ),
                                        icon: const Icon(
                                          Symbols.content_copy,
                                          size: 16.0,
                                        ),
                                        label: const Text("复制 ID"),
                                      ),
                                  ],
                                ),
                              ] else ...[
                                _PathActionRow(
                                  icon: Symbols.folder_open,
                                  label: "文件路径",
                                  value: audio.path,
                                  actions: [
                                    FilledButton.tonalIcon(
                                      onPressed: () =>
                                          _copyText(audio.path, "文件路径"),
                                      icon: const Icon(
                                        Symbols.content_copy,
                                        size: 16.0,
                                      ),
                                      label: const Text("复制路径"),
                                    ),
                                    if (!isAndroid)
                                      FilledButton.tonalIcon(
                                        onPressed: () async {
                                          final result = await showInExplorer(
                                            path: audio.path,
                                          );
                                          if (!result && context.mounted) {
                                            showTextOnSnackBar("打开失败");
                                          }
                                        },
                                        icon: const Icon(
                                          Symbols.open_in_new,
                                          size: 16.0,
                                        ),
                                        label: const Text("在资源管理器中显示"),
                                      ),
                                  ],
                                ),
                                _SpecRow(
                                  icon: Symbols.edit_calendar,
                                  label: "修改时间",
                                  value: _formatTimestamp(audio.modified),
                                ),
                                _SpecRow(
                                  icon: Symbols.calendar_add_on,
                                  label: "创建时间",
                                  value: _formatTimestamp(audio.created),
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HeroTrackCard extends StatelessWidget {
  const _HeroTrackCard({
    required this.audio,
    required this.formatText,
    required this.sampleRateText,
    required this.bitrateText,
    required this.durationText,
    required this.fileSizeFuture,
    required this.cardColor,
    required this.onPlay,
    required this.onAddToNext,
  });

  final Audio audio;
  final String formatText;
  final String sampleRateText;
  final String bitrateText;
  final String durationText;
  final Future<int?>? fileSizeFuture;
  final Color? cardColor;
  final VoidCallback onPlay;
  final VoidCallback onAddToNext;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return MochiSection(
      color: cardColor,
      radius: MochiTokens.cardCorner,
      padding: const EdgeInsets.all(20.0),
      margin: const EdgeInsets.fromLTRB(16.0, 4.0, 16.0, 8.0),
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 520.0;
            final coverSize = wide ? 148.0 : 96.0;
            final coverCorner = wide ? 22.0 : 18.0;

            final coverWidget = Container(
              width: coverSize,
              height: coverSize,
              decoration: ShapeDecoration(
                color: scheme.secondaryContainer,
                shape: MochiTokens.continuousShape(coverCorner),
                shadows: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.32 : 0.10),
                    blurRadius: 18.0,
                    offset: const Offset(0.0, 6.0),
                  ),
                ],
              ),
              clipBehavior: Clip.antiAlias,
              child: FutureBuilder<ImageProvider?>(
                future: audio.mediumCover,
                builder: (context, snapshot) {
                  final image = snapshot.data;
                  if (image == null) {
                    return Center(
                      child: Icon(
                        Symbols.music_note,
                        size: coverSize * 0.42,
                        color: scheme.onSecondaryContainer,
                      ),
                    );
                  }
                  return Image(
                    image: image,
                    width: coverSize,
                    height: coverSize,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => Center(
                      child: Icon(
                        Symbols.music_note,
                        size: coverSize * 0.42,
                        color: scheme.onSecondaryContainer,
                      ),
                    ),
                  );
                },
              ),
            );

            final infoColumn = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  audio.title,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: scheme.onSurface,
                    fontSize: wide ? 22.0 : 19.0,
                    fontWeight: FontWeight.w700,
                    height: 1.25,
                  ),
                ),
                const SizedBox(height: 6.0),
                Text(
                  "${audio.artist.isEmpty ? "未知艺术家" : audio.artist} · "
                  "${audio.album.isEmpty ? "未知专辑" : audio.album}",
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: scheme.onSurfaceVariant,
                    fontSize: wide ? 14.0 : 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 12.0),
                Wrap(
                  spacing: 8.0,
                  runSpacing: 8.0,
                  children: [
                    _SpecPill(label: formatText, emphasized: true),
                    if (sampleRateText != "未知")
                      _SpecPill(label: sampleRateText),
                    if (bitrateText != "未知") _SpecPill(label: bitrateText),
                    _SpecPill(label: durationText),
                    if (fileSizeFuture != null)
                      FutureBuilder<int?>(
                        future: fileSizeFuture,
                        builder: (context, snap) {
                          if (snap.data == null) return const SizedBox.shrink();
                          return _SpecPill(
                            label:
                                _AudioDetailPageState._formatFileSize(snap.data!),
                          );
                        },
                      ),
                  ],
                ),
              ],
            );

            final actionRow = Wrap(
              spacing: 10.0,
              runSpacing: 10.0,
              children: [
                FilledButton.icon(
                  onPressed: onPlay,
                  icon: const Icon(Symbols.play_arrow, size: 18.0),
                  label: const Text("立即播放"),
                ),
                FilledButton.tonalIcon(
                  onPressed: onAddToNext,
                  icon: const Icon(Symbols.playlist_add, size: 18.0),
                  label: const Text("下一首播放"),
                ),
              ],
            );

            if (wide) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  coverWidget,
                  const SizedBox(width: 20.0),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        infoColumn,
                        const SizedBox(height: 16.0),
                        actionRow,
                      ],
                    ),
                  ),
                ],
              );
            }

            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    coverWidget,
                    const SizedBox(width: 16.0),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            audio.title,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: scheme.onSurface,
                              fontSize: 18.5,
                              fontWeight: FontWeight.w700,
                              height: 1.25,
                            ),
                          ),
                          const SizedBox(height: 4.0),
                          Text(
                            audio.artist.isEmpty ? "未知艺术家" : audio.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: scheme.onSurfaceVariant,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2.0),
                          Text(
                            audio.album.isEmpty ? "未知专辑" : audio.album,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: scheme.onSurfaceVariant,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14.0),
                Wrap(
                  spacing: 8.0,
                  runSpacing: 8.0,
                  children: [
                    _SpecPill(label: formatText, emphasized: true),
                    if (sampleRateText != "未知")
                      _SpecPill(label: sampleRateText),
                    if (bitrateText != "未知") _SpecPill(label: bitrateText),
                    _SpecPill(label: durationText),
                    if (fileSizeFuture != null)
                      FutureBuilder<int?>(
                        future: fileSizeFuture,
                        builder: (context, snap) {
                          if (snap.data == null) return const SizedBox.shrink();
                          return _SpecPill(
                            label:
                                _AudioDetailPageState._formatFileSize(snap.data!),
                          );
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 16.0),
                actionRow,
              ],
            );
          },
        ),
      ],
    );
  }
}

class _SpecPill extends StatelessWidget {
  const _SpecPill({
    required this.label,
    this.emphasized = false,
  });

  final String label;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bg = emphasized ? scheme.secondaryContainer : MochiTokens.fill(scheme);
    final fg = emphasized ? scheme.onSecondaryContainer : scheme.onSurface;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10.0, vertical: 5.0),
      decoration: ShapeDecoration(
        color: bg,
        shape: const StadiumBorder(),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: fg,
          fontSize: 12.0,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.2,
        ),
      ),
    );
  }
}

class _LinkRow extends StatelessWidget {
  const _LinkRow({
    required this.icon,
    required this.iconBg,
    required this.label,
    required this.title,
    this.subtitle,
    this.onTap,
  });

  final IconData icon;
  final Color iconBg;
  final String label;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 13.0),
        child: Row(
          children: [
            MochiSettingTileIcon(icon: icon, backgroundColor: iconBg),
            const SizedBox(width: 14.0),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      color: scheme.onSurfaceVariant,
                      fontSize: 12.0,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2.0),
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: scheme.onSurface,
                      fontSize: MochiTokens.bodySize,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (subtitle != null && subtitle!.isNotEmpty) ...[
                    const SizedBox(height: 2.0),
                    Text(
                      subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: scheme.onSurfaceVariant,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (onTap != null) ...[
              const SizedBox(width: 8.0),
              Icon(
                Symbols.chevron_right,
                size: 20.0,
                color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SpecRow extends StatelessWidget {
  const _SpecRow({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 13.0),
      child: Row(
        children: [
          Icon(icon, size: 20.0, color: scheme.primary),
          const SizedBox(width: 14.0),
          Text(
            label,
            style: TextStyle(
              color: scheme.onSurfaceVariant,
              fontSize: MochiTokens.bodySize - 1.0,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(width: 16.0),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.end,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: scheme.onSurface,
                fontSize: MochiTokens.bodySize,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PathActionRow extends StatelessWidget {
  const _PathActionRow({
    required this.icon,
    required this.label,
    required this.value,
    required this.actions,
  });

  final IconData icon;
  final String label;
  final String value;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 14.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 20.0, color: scheme.primary),
              const SizedBox(width: 14.0),
              Text(
                label,
                style: TextStyle(
                  color: scheme.onSurfaceVariant,
                  fontSize: MochiTokens.bodySize - 1.0,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8.0),
          Padding(
            padding: const EdgeInsets.only(left: 34.0),
            child: SelectableText(
              value,
              style: TextStyle(
                color: scheme.onSurface,
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                height: 1.4,
              ),
            ),
          ),
          if (actions.isNotEmpty) ...[
            const SizedBox(height: 12.0),
            Padding(
              padding: const EdgeInsets.only(left: 34.0),
              child: Wrap(
                spacing: 8.0,
                runSpacing: 8.0,
                children: actions,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ReplayGainSection extends StatelessWidget {
  const _ReplayGainSection({
    required this.audio,
    required this.sectionColor,
  });

  final Audio audio;
  final Color? sectionColor;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final gain = LoudnessService.instance.gainDbFor(audio);

    return MochiSection(
      color: sectionColor,
      padding: EdgeInsets.zero,
      showDividers: true,
      dividerIndent: 52.0,
      children: [
        _SpecRow(
          icon: Symbols.equalizer,
          label: "曲目增益",
          value: LoudnessService.formatGainDb(audio.replayGainTrackGain),
        ),
        _SpecRow(
          icon: Symbols.show_chart,
          label: "曲目峰值",
          value: LoudnessService.formatPeak(audio.replayGainTrackPeak),
        ),
        _SpecRow(
          icon: Symbols.album,
          label: "专辑增益",
          value: LoudnessService.formatGainDb(audio.replayGainAlbumGain),
        ),
        _SpecRow(
          icon: Symbols.stacked_line_chart,
          label: "专辑峰值",
          value: LoudnessService.formatPeak(audio.replayGainAlbumPeak),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 12.0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Symbols.tune, size: 20.0, color: scheme.primary),
              const SizedBox(width: 14.0),
              Expanded(
                child: Text(
                  gain == null
                      ? "音量平衡增益：无（缺少增益标签）"
                      : "音量平衡增益：${LoudnessService.formatGainDb(gain)}"
                          "（换算到 -14 LUFS，已做 -1 dBFS 峰值限制）",
                  style: TextStyle(
                    color: scheme.onSurfaceVariant,
                    fontSize: 13.0,
                    fontWeight: FontWeight.w600,
                    height: 1.35,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
