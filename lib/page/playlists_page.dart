import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/component/pixel_ui.dart';
import 'package:coriander_player/mochi_ui.dart';
import 'package:coriander_player/utils.dart';
import 'package:coriander_player/hotkeys_helper.dart';
import 'package:coriander_player/page/uni_page.dart';
import 'package:coriander_player/library/playlist.dart';
import 'package:coriander_player/app_paths.dart' as app_paths;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';

class PlaylistsPage extends StatefulWidget {
  const PlaylistsPage({super.key});

  @override
  State<PlaylistsPage> createState() => _PlaylistsPageState();
}

class _PlaylistsPageState extends State<PlaylistsPage> {
  Future<void> newPlaylist(BuildContext context) async {
    final name = await showDialog<String>(
      context: context,
      builder: (context) => const _PlaylistNameDialog(
        title: "新建歌单",
        labelText: "歌单名称",
        confirmLabel: "创建",
      ),
    );
    final trimmed = name?.trim() ?? "";
    if (trimmed.isEmpty || !mounted) return;
    setState(() {
      PLAYLISTS.add(Playlist(trimmed, {}));
    });
    await savePlaylists();
  }

  Future<void> editPlaylist(
    BuildContext context,
    Playlist playlist,
  ) async {
    final name = await showDialog<String>(
      context: context,
      builder: (context) => _PlaylistNameDialog(
        title: "修改歌单",
        labelText: "新歌单名称",
        confirmLabel: "保存",
        initialName: playlist.name,
      ),
    );
    final trimmed = name?.trim() ?? "";
    if (trimmed.isEmpty || !mounted) return;
    setState(() {
      playlist.name = trimmed;
    });
    await savePlaylists();
  }

  Future<void> _deletePlaylist(Playlist playlist) async {
    setState(() {
      PLAYLISTS.remove(playlist);
    });
    await savePlaylists();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return ValueListenableBuilder<int>(
      valueListenable: playlistsRevision,
      builder: (context, _, __) => UniPage<Playlist>(
      pref: AppPreference.instance.playlistsPagePref,
      title: "歌单",
      subtitle: "${PLAYLISTS.length} 个歌单",
      contentList: PLAYLISTS,
      contentBuilder: (context, item, i, multiSelectController) {
        final playlist = PLAYLISTS[i];
        if (!isPixelUi) {
          return ListTile(
            title: Text(
              playlist.name,
              softWrap: false,
              maxLines: 1,
            ),
            subtitle: Text(
              "${playlist.audios.length}首乐曲",
              softWrap: false,
              maxLines: 1,
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: "编辑",
                  onPressed: () => editPlaylist(context, playlist),
                  icon: const Icon(Symbols.edit),
                ),
                const SizedBox(width: 8.0),
                IconButton(
                  tooltip: "删除",
                  onPressed: () => _deletePlaylist(playlist),
                  color: scheme.error,
                  icon: const Icon(Symbols.delete),
                ),
              ],
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8.0),
            ),
            onTap: () => context.push(
              app_paths.PLAYLIST_DETAIL_PAGE,
              extra: playlist,
            ),
          );
        }

        // Mochi 风格：20dp G2 连续圆角卡片
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 2.0),
          child: Material(
            color: MochiTokens.groupedCardColor(scheme),
            shape: MochiTokens.continuousShape(20.0),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => context.push(
                app_paths.PLAYLIST_DETAIL_PAGE,
                extra: playlist,
              ),
              child: SizedBox(
                height: 60.0,
                child: Padding(
                  padding: const EdgeInsets.only(left: 12.0, right: 4.0),
                  child: Row(
                    children: [
                      Container(
                        width: 40.0,
                        height: 40.0,
                        decoration: BoxDecoration(
                          color: scheme.primaryContainer,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Symbols.queue_music,
                          size: 22.0,
                          fill: 1,
                          color: scheme.onPrimaryContainer,
                        ),
                      ),
                      const SizedBox(width: 12.0),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              playlist.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: scheme.onSurface,
                                fontSize: 15.0,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            const SizedBox(height: 2.0),
                            Text(
                              "${playlist.audios.length} 首乐曲",
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: scheme.onSurfaceVariant,
                                fontSize: 12.0,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: "编辑",
                        onPressed: () => editPlaylist(context, playlist),
                        icon: const Icon(Symbols.edit),
                      ),
                      IconButton(
                        tooltip: "删除",
                        onPressed: () => _deletePlaylist(playlist),
                        color: scheme.error,
                        icon: const Icon(Symbols.delete),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
      primaryAction: isPixelUi
          ? null
          : FilledButton.icon(
              onPressed: () => newPlaylist(context),
              icon: const Icon(Symbols.add),
              label: const Text("新建歌单"),
              style: const ButtonStyle(
                fixedSize: WidgetStatePropertyAll(Size.fromHeight(40)),
              ),
            ),
      floatingActionButton: (isPixelUi && PLAYLISTS.isNotEmpty)
          ? FloatingActionButton.extended(
              tooltip: "新建歌单",
              onPressed: () => newPlaylist(context),
              icon: const Icon(Symbols.add),
              label: const Text("新建歌单"),
            )
          : null,
      emptyState: Padding(
        padding: EdgeInsets.only(
          bottom: isPixelUi ? (148.0 + MediaQuery.paddingOf(context).bottom) : 0.0,
        ),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Symbols.playlist_add,
                size: 52.0,
                color: scheme.onSurfaceVariant.withValues(alpha: 0.72),
              ),
              const SizedBox(height: 10.0),
              Text(
                "还没有歌单",
                style: TextStyle(
                  color: scheme.onSurface,
                  fontSize: 16.0,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4.0),
              Text(
                "创建歌单来整理你喜欢的曲目",
                style: TextStyle(
                  color: scheme.onSurfaceVariant,
                  fontSize: 13.0,
                ),
              ),
              const SizedBox(height: 18.0),
              FilledButton.icon(
                onPressed: () => newPlaylist(context),
                icon: const Icon(Symbols.add, size: 19.0),
                label: const Text("新建歌单"),
              ),
            ],
          ),
        ),
      ),
      enableShufflePlay: false,
      enableSortMethod: true,
      enableSortOrder: true,
      enableContentViewSwitch: true,
      sortMethods: [
        SortMethodDesc(
          icon: Symbols.title,
          name: "名称",
          method: (list, order) {
            switch (order) {
              case SortOrder.ascending:
                list.sort((a, b) => a.name.localeCompareTo(b.name));
                break;
              case SortOrder.decending:
                list.sort((a, b) => b.name.localeCompareTo(a.name));
                break;
            }
          },
        ),
        SortMethodDesc(
          icon: Symbols.music_note,
          name: "歌曲数量",
          method: (list, order) {
            switch (order) {
              case SortOrder.ascending:
                list.sort((a, b) => a.audios.length.compareTo(b.audios.length));
                break;
              case SortOrder.decending:
                list.sort((a, b) => b.audios.length.compareTo(a.audios.length));
                break;
            }
          },
        ),
      ],
    ),
    );
  }
}

class _PlaylistNameDialog extends StatefulWidget {
  const _PlaylistNameDialog({
    required this.title,
    required this.labelText,
    required this.confirmLabel,
    this.initialName = "",
  });

  final String title;
  final String labelText;
  final String confirmLabel;
  final String initialName;

  @override
  State<_PlaylistNameDialog> createState() => _PlaylistNameDialogState();
}

class _PlaylistNameDialogState extends State<_PlaylistNameDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialName,
  );
  bool _hotkeysPaused = false;

  @override
  void dispose() {
    if (_hotkeysPaused) HotkeysHelper.resumeHotKeys();
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final trimmed = _controller.text.trim();
    if (trimmed.isEmpty) return;
    Navigator.pop(context, trimmed);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 24.0),
      shape: MochiTokens.continuousShape(MochiTokens.cardCorner),
      child: SizedBox(
        width: 350.0,
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 16.0),
                child: Text(
                  widget.title,
                  style: TextStyle(
                    color: scheme.onSurface,
                    fontSize: 18.0,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              Focus(
                onFocusChange: (focused) {
                  _hotkeysPaused = focused;
                  HotkeysHelper.onFocusChanges(focused);
                },
                child: TextField(
                  autofocus: true,
                  controller: _controller,
                  onSubmitted: (_) => _submit(),
                  decoration: InputDecoration(
                    labelText: widget.labelText,
                    border: isPixelUi ? null : const OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(height: 16.0),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text("取消"),
                  ),
                  const SizedBox(width: 8.0),
                  ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _controller,
                    builder: (context, value, _) => TextButton(
                      onPressed: value.text.trim().isEmpty ? null : _submit,
                      child: Text(widget.confirmLabel),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
