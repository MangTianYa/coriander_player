import 'dart:io';
import 'dart:ui' as ui;

import 'package:coriander_player/app_paths.dart' as app_paths;
import 'package:coriander_player/component/android_drawer.dart'
    show saltLibraryRefreshTick;
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/playlist.dart';
import 'package:coriander_player/page/salt_audio_actions_page.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/utils.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';

const _platformChannel = MethodChannel("coriander_player/platform");

/// 打开安卓播放页「更多」菜单（Salt Player 风格底部面板）。
Future<void> showNowPlayingMorePage(BuildContext context, Audio audio) {
  return context.push(app_paths.NOW_PLAYING_MORE_PAGE, extra: audio);
}

/// 通过系统分享面板分享本地歌曲文件。
Future<void> _shareAudio(Audio audio) async {
  if (!Platform.isAndroid) return;
  if (audio.isRemote) {
    showTextOnSnackBar("暂不支持分享远程歌曲");
    return;
  }
  try {
    final ok = await _platformChannel.invokeMethod<bool>(
      "shareAudio",
      {"path": audio.path, "title": audio.title},
    );
    if (ok != true) showTextOnSnackBar("分享失败");
  } catch (err) {
    showTextOnSnackBar("分享失败：$err");
  }
}

/// 播放页「更多」菜单页面：透明背景 + 底部圆角面板（由路由提供淡入 + 上滑动画）。
class NowPlayingMorePage extends StatefulWidget {
  const NowPlayingMorePage({super.key, required this.audio});

  final Audio audio;

  @override
  State<NowPlayingMorePage> createState() => _NowPlayingMorePageState();
}

class _NowPlayingMorePageState extends State<NowPlayingMorePage> {
  Audio get audio => widget.audio;

  void _close() {
    if (mounted && context.canPop()) context.pop();
  }

  Future<void> _addToPlaylist() async {
    final playlist = await pushSaltPage<Playlist>(
      context,
      SaltAddToPlaylistPage(audio: audio),
    );
    if (playlist == null || !mounted) return;
    if (playlist.audios.containsKey(audio.path)) {
      showTextOnSnackBar("歌曲“${audio.title}”已存在");
      return;
    }
    playlist.audios[audio.path] = audio;
    await savePlaylists();
    if (!mounted) return;
    showTextOnSnackBar("成功将“${audio.title}”添加到歌单“${playlist.name}”");
    _close();
  }

  void _nextPlay() {
    PlayService.instance.playbackService.addToNext(audio);
    showTextOnSnackBar("已添加为下一首播放");
    _close();
  }

  Future<void> _share() async {
    _close();
    await _shareAudio(audio);
  }

  void _details() {
    final router = GoRouter.of(context);
    // 先关闭底部面板，下一帧再打开歌曲信息页（挂在播放页路由下的子页面，
    // 直接覆盖在播放页之上，返回时回到播放页而不是面板）。
    _close();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      router.push(app_paths.NOW_PLAYING_DETAIL_PAGE, extra: audio);
    });
  }

  Future<void> _hide() async {
    if (audio.isRemote) {
      showTextOnSnackBar("暂不支持隐藏远程歌曲");
      return;
    }
    await AudioLibrary.instance.hideAudio(audio);
    saltLibraryRefreshTick.value++;
    if (!mounted) return;
    showTextOnSnackBar("已隐藏歌曲“${audio.title}”");
    _close();
  }

  Future<void> _deleteForever() async {
    if (audio.isRemote) {
      showTextOnSnackBar("暂不支持永久删除远程歌曲");
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text("永久删除歌曲"),
        content: Text(
          "将从设备中永久删除“${audio.title}”的文件，此操作无法撤销。",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text("取消"),
          ),
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(dialogContext).colorScheme.error,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text("永久删除"),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    String? deleteResult;
    try {
      deleteResult = await _platformChannel.invokeMethod<String>(
        "deleteAudio",
        {"path": audio.path},
      );
    } catch (err) {
      // 原生删除接口不可用时回退到 Dart 直接删除
      try {
        final file = File(audio.path);
        if (await file.exists()) await file.delete();
        deleteResult = "deleted";
      } catch (e) {
        if (mounted) showTextOnSnackBar("删除失败：$e");
        return;
      }
    }
    if (!mounted) return;
    if (deleteResult != "deleted") {
      showTextOnSnackBar(deleteResult == "cancelled" ? "已取消删除" : "删除失败");
      return;
    }

    await AudioLibrary.instance.hideDeletedAudio(audio);
    for (final playlist in PLAYLISTS) {
      playlist.audios.remove(audio.path);
    }
    await savePlaylists();
    saltLibraryRefreshTick.value++;

    final playbackService = PlayService.instance.playbackService;
    if (playbackService.nowPlaying?.path == audio.path) {
      if (playbackService.playlist.value.length > 1) {
        playbackService.nextAudio();
      } else {
        playbackService.pause();
      }
    }
    if (!mounted) return;
    showTextOnSnackBar("已永久删除“${audio.title}”");
    _close();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.88;

    // 底部面板采用与侧边抽屉一致的毛玻璃效果：对下方播放页做高斯模糊，
    // 再叠加浅半透明染色（深浅色各一套），不再使用不透明纯黑底色。
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Align(
        alignment: Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: ClipRRect(
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(28.0),
            ),
            child: BackdropFilter(
              filter: ui.ImageFilter.blur(sigmaX: 32.0, sigmaY: 32.0),
              child: ColoredBox(
                color: dark
                    ? const Color(0xFF141414).withValues(alpha: 0.50)
                    : const Color(0xFFF3F3F3).withValues(alpha: 0.60),
                child: Material(
                  type: MaterialType.transparency,
                  child: SafeArea(
                    top: false,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const SizedBox(height: 10.0),
                        Container(
                          width: 36.0,
                          height: 4.0,
                          decoration: BoxDecoration(
                            color: scheme.onSurface.withValues(alpha: 0.28),
                            borderRadius: BorderRadius.circular(2.0),
                          ),
                        ),
                        Padding(
                          padding:
                              const EdgeInsets.fromLTRB(20.0, 10.0, 14.0, 6.0),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  audio.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: scheme.onSurface,
                                    fontSize: 22.0,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8.0),
                              _CloseButton(onTap: _close),
                            ],
                          ),
                        ),
                        Padding(
                          padding:
                              const EdgeInsets.fromLTRB(16.0, 6.0, 16.0, 10.0),
                          child: _TrackInfoCard(audio: audio),
                        ),
                        Flexible(
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.fromLTRB(
                                16.0, 0.0, 16.0, 16.0),
                            // 使用 Material 承载列表底色，InkWell 水波纹绘制在
                            // 底色之上并按圆角裁剪，避免水波纹变成方块或被底色遮挡。
                            child: Material(
                              color: scheme.onSurface.withValues(alpha: 0.055),
                              borderRadius: BorderRadius.circular(20.0),
                              clipBehavior: Clip.antiAlias,
                              child: Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 4.0),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    _MoreTile(
                                      icon: Symbols.playlist_add,
                                      color: const Color(0xFF4D9FFF),
                                      title: "添加到歌单",
                                      onTap: _addToPlaylist,
                                    ),
                                    _MoreTile(
                                      icon: Symbols.playlist_play,
                                      color: const Color(0xFF4D9FFF),
                                      title: "下一首播放",
                                      onTap: _nextPlay,
                                    ),
                                    _MoreTile(
                                      icon: Symbols.share,
                                      color: const Color(0xFF8B7CFF),
                                      title: "分享",
                                      onTap: _share,
                                    ),
                                    _MoreTile(
                                      icon: Symbols.info,
                                      color: scheme.onSurfaceVariant,
                                      title: "歌曲信息",
                                      onTap: _details,
                                    ),
                                    _MoreTile(
                                      icon: Symbols.visibility_off,
                                      color: const Color(0xFF3DDC84),
                                      title: "隐藏歌曲",
                                      onTap: _hide,
                                    ),
                                    _MoreTile(
                                      icon: Symbols.delete,
                                      color: const Color(0xFFF25C5C),
                                      title: "永久删除",
                                      onTap: _deleteForever,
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
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CloseButton extends StatelessWidget {
  const _CloseButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.onSurface.withValues(alpha: 0.08),
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          width: 40.0,
          height: 40.0,
          child: Icon(Symbols.close, size: 22.0, color: scheme.onSurface),
        ),
      ),
    );
  }
}

class _TrackInfoCard extends StatelessWidget {
  const _TrackInfoCard({required this.audio});

  final Audio audio;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(10.0),
      decoration: BoxDecoration(
        color: scheme.onSurface.withValues(alpha: 0.055),
        borderRadius: BorderRadius.circular(18.0),
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12.0),
            child: SizedBox(
              width: 54.0,
              height: 54.0,
              child: FutureBuilder(
                future: audio.mediumCover,
                builder: (context, snapshot) {
                  final image = snapshot.data;
                  if (image == null) {
                    return ColoredBox(
                      color: scheme.onSurface.withValues(alpha: 0.08),
                      child: Icon(
                        Symbols.music_note,
                        color: scheme.onSurfaceVariant,
                        size: 26.0,
                      ),
                    );
                  }
                  return Image(
                    image: image,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    errorBuilder: (_, __, ___) => ColoredBox(
                      color: scheme.onSurface.withValues(alpha: 0.08),
                      child: Icon(
                        Symbols.music_note,
                        color: scheme.onSurfaceVariant,
                        size: 26.0,
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          const SizedBox(width: 12.0),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  audio.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: scheme.onSurface,
                    fontSize: 16.0,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3.0),
                Text(
                  "${audio.artist} - ${audio.album}",
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: scheme.onSurfaceVariant,
                    fontSize: 13.0,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MoreTile extends StatefulWidget {
  const _MoreTile({
    required this.icon,
    required this.color,
    required this.title,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final String title;
  final VoidCallback onTap;

  @override
  State<_MoreTile> createState() => _MoreTileState();
}

class _MoreTileState extends State<_MoreTile> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AnimatedScale(
      scale: _pressed ? 0.985 : 1.0,
      duration: const Duration(milliseconds: 90),
      curve: Curves.easeOut,
      child: InkWell(
        onTap: widget.onTap,
        onHighlightChanged: (pressed) {
          if (_pressed != pressed) setState(() => _pressed = pressed);
        },
        child: SizedBox(
          height: 58.0,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16.0),
            child: Row(
              children: [
                Icon(widget.icon, size: 24.0, color: widget.color),
                const SizedBox(width: 16.0),
                Expanded(
                  child: Text(
                    widget.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: scheme.onSurface,
                      fontSize: 16.0,
                      fontWeight: FontWeight.w500,
                    ),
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
