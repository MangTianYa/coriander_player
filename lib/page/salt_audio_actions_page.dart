import 'package:coriander_player/app_paths.dart' as app_paths;
import 'package:coriander_player/component/predictive_back_transition.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/playlist.dart';
import 'package:coriander_player/page/uni_page.dart' show MultiSelectController;
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/salt_ui.dart';
import 'package:coriander_player/utils.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';

/// 歌曲操作菜单项。
enum SaltAudioAction {
  nextPlay,
  addToPlaylist,
  viewAlbum,
  viewArtist,
  details,
  multiSelect,
}

/// 以全屏不透明二级页面覆盖主页面（自底部滑入 + 预测性返回）打开歌曲操作菜单，
/// 执行所选操作后回到主页面。
Future<void> showSaltAudioActions(
  BuildContext context,
  Audio audio, {
  MultiSelectController? multiSelectController,
}) async {
  final action = await pushSaltPage<SaltAudioAction>(
    context,
    SaltAudioActionsPage(
      audio: audio,
      showMultiSelect: multiSelectController != null,
    ),
  );
  if (action == null || !context.mounted) return;

  switch (action) {
    case SaltAudioAction.nextPlay:
      PlayService.instance.playbackService.addToNext(audio);
      showTextOnSnackBar("已添加为下一首播放");
      break;
    case SaltAudioAction.multiSelect:
      multiSelectController?.useMultiSelectView(true);
      multiSelectController?.select(audio);
      break;
    case SaltAudioAction.addToPlaylist:
    case SaltAudioAction.viewAlbum:
    case SaltAudioAction.viewArtist:
    case SaltAudioAction.details:
      // 这些操作已在操作页面内部以转场动画进入目标页面，不会作为返回值返回
      break;
  }
}

Future<T?> pushSaltPage<T>(BuildContext context, Widget page) {
  return Navigator.of(context, rootNavigator: true).push<T>(
    PageRouteBuilder<T>(
      opaque: true,
      transitionDuration: const Duration(milliseconds: 280),
      reverseTransitionDuration: const Duration(milliseconds: 240),
      pageBuilder: (routeContext, animation, secondaryAnimation) => page,
      transitionsBuilder: (context, animation, secondaryAnimation, child) {
        final slide = Tween(
          begin: const Offset(0.0, 1.0),
          end: Offset.zero,
        ).animate(
          CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
            reverseCurve: Curves.easeInCubic,
          ),
        );
        // 接入 Android 预测性返回：返回手势进行时页面随手指下滑，可取消。
        return PredictiveBackTransition(
          child: SlideTransition(position: slide, child: child),
        );
      },
    ),
  );
}

/// 歌曲操作二级页面：全屏覆盖主页面，收纳下一首播放 / 添加到歌单 /
/// 查看专辑 / 查看艺术家 / 详细信息（可选多选）。
class SaltAudioActionsPage extends StatelessWidget {
  const SaltAudioActionsPage({
    super.key,
    required this.audio,
    this.showMultiSelect = false,
  });

  final Audio audio;
  final bool showMultiSelect;

  /// 下一首播放：执行后返回上一级（歌曲列表）。
  void _nextPlay(BuildContext context) {
    PlayService.instance.playbackService.addToNext(audio);
    showTextOnSnackBar("已添加为下一首播放");
    Navigator.of(context).pop(SaltAudioAction.nextPlay);
  }

  /// 添加到歌单：以转场动画进入歌单选择页，选择后添加并逐级返回。
  Future<void> _addToPlaylist(BuildContext context) async {
    final playlist = await pushSaltPage<Playlist>(
      context,
      SaltAddToPlaylistPage(audio: audio),
    );
    if (playlist == null || !context.mounted) return;
    if (playlist.audios.containsKey(audio.path)) {
      showTextOnSnackBar("歌曲“${audio.title}”已存在");
      return;
    }
    playlist.audios[audio.path] = audio;
    await savePlaylists();
    if (!context.mounted) return;
    showTextOnSnackBar("成功将“${audio.title}”添加到歌单“${playlist.name}”");
    Navigator.of(context).maybePop();
  }

  void _pushFromShell(BuildContext context, String location, Object extra) {
    // SaltAudioActionsPage 挂在 rootNavigator 上，位于 ShellRoute 内层 Navigator 之上；
    // 必须先关闭当前全屏动作页，再由 GoRouter 推入详情页，否则目标页会被压在底层不可见。
    final router = GoRouter.of(context);
    Navigator.of(context).pop();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      router.push(location, extra: extra);
    });
  }

  void _viewAlbum(BuildContext context) {
    final album = AudioLibrary.instance.albumCollection[audio.album];
    if (album == null) {
      showTextOnSnackBar("本地音乐库中没有该专辑");
      return;
    }
    _pushFromShell(context, app_paths.ALBUM_DETAIL_PAGE, album);
  }

  void _viewArtist(BuildContext context) {
    final names = audio.splitedArtists;
    final artist = names.isEmpty
        ? null
        : AudioLibrary.instance.artistCollection[names.first];
    if (artist == null) {
      showTextOnSnackBar("本地音乐库中没有该艺术家");
      return;
    }
    _pushFromShell(context, app_paths.ARTIST_DETAIL_PAGE, artist);
  }

  void _viewDetails(BuildContext context) {
    _pushFromShell(context, app_paths.AUDIO_DETAIL_PAGE, audio);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    void select(SaltAudioAction action) => Navigator.of(context).pop(action);

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16.0, 8.0, 16.0, 2.0),
              child: Row(
                children: [
                  _CircleButton(
                    icon: Symbols.arrow_back,
                    tooltip: "返回",
                    onTap: () => Navigator.of(context).pop(),
                  ),
                  const SizedBox(width: 14.0),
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
                            fontSize: 22.0,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2.0),
                        Text(
                          audio.artist,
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
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.only(top: 4.0, bottom: 32.0),
                children: [
                  const _SectionTitle("操作"),
                  SaltSection(
                    children: [
                      _ActionTile(
                        icon: Symbols.plus_one,
                        title: "下一首播放",
                        onTap: () => _nextPlay(context),
                      ),
                      _ActionTile(
                        icon: Symbols.queue_music,
                        title: "添加到歌单",
                        onTap: () => _addToPlaylist(context),
                      ),
                      if (showMultiSelect)
                        _ActionTile(
                          icon: Symbols.select,
                          title: "多选",
                          onTap: () => select(SaltAudioAction.multiSelect),
                        ),
                    ],
                  ),
                  const _SectionTitle("查看"),
                  SaltSection(
                    children: [
                      _ActionTile(
                        icon: Symbols.album,
                        title: "查看专辑",
                        onTap: () => _viewAlbum(context),
                      ),
                      _ActionTile(
                        icon: Symbols.artist,
                        title: "查看艺术家",
                        onTap: () => _viewArtist(context),
                      ),
                      _ActionTile(
                        icon: Symbols.info,
                        title: "详细信息",
                        onTap: () => _viewDetails(context),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 「添加到歌单」二级页面：全屏覆盖主页面，点选歌单后返回所选歌单。
class SaltAddToPlaylistPage extends StatelessWidget {
  const SaltAddToPlaylistPage({super.key, required this.audio});

  final Audio audio;

  Future<void> _createPlaylist(BuildContext context) async {
    final name = await showDialog<String>(
      context: context,
      builder: (context) => const _NewSaltPlaylistDialog(),
    );
    if (name == null || name.trim().isEmpty || !context.mounted) return;
    final playlist = Playlist(name.trim(), {});
    PLAYLISTS.add(playlist);
    await savePlaylists();
    if (!context.mounted) return;
    Navigator.of(context).pop(playlist);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16.0, 8.0, 16.0, 2.0),
              child: Row(
                children: [
                  _CircleButton(
                    icon: Symbols.arrow_back,
                    tooltip: "返回",
                    onTap: () => Navigator.of(context).pop(),
                  ),
                  const SizedBox(width: 14.0),
                  Expanded(
                    child: Text(
                      "添加到歌单",
                      style: TextStyle(
                        color: scheme.onSurface,
                        fontSize: 22.0,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.only(top: 4.0, bottom: 32.0),
                children: [
                  const _SectionTitle("选择歌单"),
                  SaltSection(
                    children: [
                      _ActionTile(
                        icon: Symbols.playlist_add,
                        title: "新建歌单",
                        onTap: () => _createPlaylist(context),
                      ),
                      if (PLAYLISTS.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12.0,
                            vertical: 14.0,
                          ),
                          child: Text(
                            "还没有歌单，点击上方「新建歌单」创建一个",
                            style: TextStyle(color: scheme.onSurfaceVariant),
                          ),
                        )
                      else
                        for (final playlist in PLAYLISTS)
                          _ActionTile(
                            icon: Symbols.queue_music,
                            title: playlist.name,
                            onTap: () => Navigator.of(context).pop(playlist),
                          ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NewSaltPlaylistDialog extends StatefulWidget {
  const _NewSaltPlaylistDialog();

  @override
  State<_NewSaltPlaylistDialog> createState() => _NewSaltPlaylistDialogState();
}

class _NewSaltPlaylistDialogState extends State<_NewSaltPlaylistDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _controller.text.trim();
    if (name.isEmpty) return;
    Navigator.of(context).pop(name);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text("新建歌单"),
      content: TextField(
        controller: _controller,
        autofocus: true,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _submit(),
        decoration: const InputDecoration(hintText: "歌单名称"),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text("取消"),
        ),
        TextButton(
          onPressed: _submit,
          child: const Text("创建"),
        ),
      ],
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20.0, 12.0, 20.0, 0.0),
      child: Text(
        title,
        style: TextStyle(
          color: scheme.onSurfaceVariant,
          fontSize: 12.0,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}

class _ActionTile extends StatefulWidget {
  const _ActionTile({
    required this.icon,
    required this.title,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final VoidCallback onTap;

  @override
  State<_ActionTile> createState() => _ActionTileState();
}

class _ActionTileState extends State<_ActionTile> {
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
        child: Container(
          constraints: const BoxConstraints(minHeight: 52.0),
          padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 10.0),
          child: Row(
            children: [
              Icon(widget.icon, size: 22.0, color: scheme.onSurfaceVariant),
              const SizedBox(width: 14.0),
              Expanded(
                child: Text(
                  widget.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: scheme.onSurface,
                    fontSize: SaltTokens.bodySize,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              Icon(
                Symbols.chevron_right,
                size: 20.0,
                color: scheme.onSurfaceVariant.withValues(alpha: 0.6),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CircleButton extends StatelessWidget {
  const _CircleButton({
    required this.icon,
    required this.onTap,
    this.tooltip,
  });

  final IconData icon;
  final VoidCallback onTap;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip ?? "",
      child: Material(
        color: scheme.surfaceContainerHigh,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: 42.0,
            height: 42.0,
            child: Icon(icon, size: 22.0, color: scheme.onSurface),
          ),
        ),
      ),
    );
  }
}
