import 'package:coriander_player/app_paths.dart' as app_paths;
import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/component/android_drawer.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/playlist.dart';
import 'package:coriander_player/page/uni_page.dart' show SortOrder;
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/salt_ui.dart';
import 'package:coriander_player/utils.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';

/// Salt Player 风格的安卓歌曲列表页：
/// 顶部圆形菜单/搜索按钮 + 「随机播放 + 数量 / 排序 / 刷新」工具行 +
/// 带音质徽标的歌曲行（右侧 + 与 ⋮）+ 右侧字母索引条 + 右下角定位按钮。
class SaltAudiosPage extends StatefulWidget {
  const SaltAudiosPage({
    super.key,
    this.locateTo,
    this.onRefresh,
    this.refreshing = false,
  });

  final Audio? locateTo;
  final Future<void> Function()? onRefresh;
  final bool refreshing;

  @override
  State<SaltAudiosPage> createState() => _SaltAudiosPageState();
}

class _SaltAudiosPageState extends State<SaltAudiosPage> {
  static const double _rowHeight = 68.0;
  static const double _railItemHeight = 14.0;

  final _scrollController = ScrollController();
  final _searchController = TextEditingController();
  final _searchFocus = FocusNode();

  List<Audio> _list = [];
  Map<String, int> _letterStarts = {};
  List<String> _railLetters = [];
  bool _searching = false;
  String _query = '';

  late int _sortMethod = AppPreference.instance.audiosPagePref.sortMethod;
  late SortOrder _sortOrder = AppPreference.instance.audiosPagePref.sortOrder;

  static const _sortOptions = [
    (icon: Symbols.sort_by_alpha, name: "标题"),
    (icon: Symbols.artist, name: "艺术家"),
    (icon: Symbols.album, name: "专辑"),
    (icon: Symbols.calendar_month, name: "创建时间"),
    (icon: Symbols.schedule, name: "修改时间"),
  ];

  @override
  void initState() {
    super.initState();
    saltLibraryRefreshTick.addListener(_onLibraryRefreshed);
    _rebuild();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = widget.locateTo;
      if (target != null) _scrollToAudio(target);
    });
  }

  void _onLibraryRefreshed() {
    if (!mounted) return;
    setState(_rebuild);
  }

  @override
  void didUpdateWidget(covariant SaltAudiosPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.locateTo != widget.locateTo && widget.locateTo != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scrollToAudio(widget.locateTo!);
      });
    }
  }

  @override
  void dispose() {
    saltLibraryRefreshTick.removeListener(_onLibraryRefreshed);
    _scrollController.dispose();
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _rebuild() {
    final all = List<Audio>.from(AudioLibrary.instance.audioCollection);
    switch (_sortMethod) {
      case 1:
        all.sort((a, b) => a.artist.localeCompareTo(b.artist));
        break;
      case 2:
        all.sort((a, b) => a.album.localeCompareTo(b.album));
        break;
      case 3:
        all.sort((a, b) => a.created.compareTo(b.created));
        break;
      case 4:
        all.sort((a, b) => a.modified.compareTo(b.modified));
        break;
      default:
        all.sort((a, b) => a.title.localeCompareTo(b.title));
    }
    if (_sortOrder == SortOrder.decending) {
      // 降序反转，但保持按首字母索引的稳定性
      final reversed = List<Audio>.from(all.reversed);
      all
        ..clear()
        ..addAll(reversed);
    }
    final query = _query.trim().toLowerCase();
    _list = (query.isEmpty || !_searching)
        ? all
        : all
            .where((a) =>
                "${a.title}\n${a.artist}\n${a.album}".toLowerCase().contains(query))
            .toList();

    // 字母索引：按标题首字符分组（非 A-Z 归入 #）
    _letterStarts = {};
    _railLetters = [];
    for (var i = 0; i < _list.length; i++) {
      final title = _list[i].title.trim();
      String letter = '#';
      if (title.isNotEmpty) {
        final c = title.substring(0, 1).toUpperCase();
        if (c.codeUnitAt(0) >= 65 && c.codeUnitAt(0) <= 90) letter = c;
      }
      _letterStarts.putIfAbsent(letter, () => i);
    }
    final letters = _letterStarts.keys.toList();
    letters.sort((a, b) {
      if (a == '#') return 1;
      if (b == '#') return -1;
      return a.compareTo(b);
    });
    _railLetters = letters;
  }

  void _setSort(int method) {
    setState(() {
      _sortMethod = method;
      AppPreference.instance.audiosPagePref.sortMethod = method;
      AppPreference.instance.save();
      _rebuild();
    });
  }

  void _toggleSortOrder() {
    setState(() {
      _sortOrder = _sortOrder == SortOrder.ascending
          ? SortOrder.decending
          : SortOrder.ascending;
      AppPreference.instance.audiosPagePref.sortOrder = _sortOrder;
      AppPreference.instance.save();
      _rebuild();
    });
  }

  void _scrollToIndex(int index) {
    if (!_scrollController.hasClients || index < 0) return;
    final target = (index * _rowHeight - 120.0)
        .clamp(0.0, _scrollController.position.maxScrollExtent)
        .toDouble();
    _scrollController.animateTo(
      target,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
  }

  void _scrollToAudio(Audio audio) {
    final idx = _list.indexWhere((a) => a.path == audio.path);
    if (idx >= 0) _scrollToIndex(idx);
  }

  void _jumpToLetter(String letter) {
    final index = _letterStarts[letter];
    if (index == null || !_scrollController.hasClients) return;
    final target = (index * _rowHeight)
        .clamp(0.0, _scrollController.position.maxScrollExtent)
        .toDouble();
    _scrollController.jumpTo(target);
  }

  void _openSearch() {
    setState(() {
      _searching = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _searchFocus.requestFocus();
    });
  }

  void _closeSearch() {
    _searchController.clear();
    _searchFocus.unfocus();
    setState(() {
      _searching = false;
      _query = '';
      _rebuild();
    });
  }

  void _showActions(BuildContext context, Audio audio) {
    final scheme = Theme.of(context).colorScheme;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) {
        Widget item(IconData icon, String text, VoidCallback onTap) =>
            ListTile(
              leading: Icon(icon, color: scheme.onSurfaceVariant),
              title: Text(text),
              onTap: onTap,
            );
        return SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(bottom: 12.0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(24.0, 0.0, 24.0, 8.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        audio.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: scheme.onSurface,
                          fontSize: 18.0,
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
                item(Symbols.plus_one, "下一首播放", () {
                  Navigator.pop(sheetContext);
                  PlayService.instance.playbackService.addToNext(audio);
                  showTextOnSnackBar("已添加为下一首播放");
                }),
                item(Symbols.queue_music, "添加到歌单", () {
                  Navigator.pop(sheetContext);
                  _showAddToPlaylist(context, audio);
                }),
                item(Symbols.album, "查看专辑", () {
                  Navigator.pop(sheetContext);
                  final album =
                      AudioLibrary.instance.albumCollection[audio.album];
                  if (album == null) {
                    showTextOnSnackBar("本地音乐库中没有该专辑");
                    return;
                  }
                  context.push(app_paths.ALBUM_DETAIL_PAGE, extra: album);
                }),
                item(Symbols.artist, "查看艺术家", () {
                  Navigator.pop(sheetContext);
                  final names = audio.splitedArtists;
                  final artist = names.isEmpty
                      ? null
                      : AudioLibrary.instance.artistCollection[names.first];
                  if (artist == null) {
                    showTextOnSnackBar("本地音乐库中没有该艺术家");
                    return;
                  }
                  context.push(app_paths.ARTIST_DETAIL_PAGE, extra: artist);
                }),
                item(Symbols.info, "详细信息", () {
                  Navigator.pop(sheetContext);
                  context.push(app_paths.AUDIO_DETAIL_PAGE, extra: audio);
                }),
              ],
            ),
          ),
        );
      },
    );
  }

  void _showAddToPlaylist(BuildContext context, Audio audio) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) {
        return SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(bottom: 12.0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(24.0, 0.0, 24.0, 8.0),
                  child: Text(
                    "添加到歌单",
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurface,
                      fontSize: 18.0,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (PLAYLISTS.isEmpty)
                  const ListTile(title: Text("还没有歌单，请先在歌单页创建"))
                else
                  for (final playlist in PLAYLISTS)
                    ListTile(
                      leading: const Icon(Symbols.queue_music),
                      title: Text(
                        playlist.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: () {
                        Navigator.pop(sheetContext);
                        if (playlist.audios.containsKey(audio.path)) {
                          showTextOnSnackBar("歌曲“${audio.title}”已存在");
                          return;
                        }
                        playlist.audios[audio.path] = audio;
                        showTextOnSnackBar(
                          "成功将“${audio.title}”添加到歌单“${playlist.name}”",
                        );
                      },
                    ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final playbackService = PlayService.instance.playbackService;

    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16.0, 8.0, 16.0, 2.0),
            child: _searching ? _buildSearchRow(scheme) : _buildTitleRow(scheme),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12.0, 0.0, 8.0, 2.0),
            child: _buildToolbar(scheme),
          ),
          Expanded(
            child: ListenableBuilder(
              listenable: playbackService,
              builder: (context, _) {
                final nowPath = playbackService.nowPlaying?.path;
                return Stack(
                  children: [
                    if (_list.isEmpty)
                      Center(
                        child: Text(
                          _searching && _query.trim().isNotEmpty
                              ? "没有找到匹配的内容"
                              : "音乐库为空",
                          style: TextStyle(color: scheme.onSurfaceVariant),
                        ),
                      )
                    else
                      ListView.builder(
                        controller: _scrollController,
                        padding: const EdgeInsets.only(top: 4.0, bottom: 96.0),
                        itemExtent: _rowHeight,
                        itemCount: _list.length,
                        itemBuilder: (context, i) {
                          final audio = _list[i];
                          return _SaltAudioRow(
                            audio: audio,
                            playing: audio.path == nowPath,
                            onTap: () =>
                                playbackService.play(i, _list),
                            onLongPress: () => _showActions(context, audio),
                            onMore: () => _showActions(context, audio),
                            onAddNext: () {
                              playbackService.addToNext(audio);
                              showTextOnSnackBar("已添加为下一首播放");
                            },
                          );
                        },
                      ),
                    // 右侧字母索引条
                    if (_railLetters.length > 1)
                      Positioned(
                        right: 2.0,
                        top: 0.0,
                        bottom: 0.0,
                        child: Center(
                          child: _buildIndexRail(scheme),
                        ),
                      ),
                    // 右下角定位当前播放歌曲
                    Positioned(
                      right: 16.0,
                      bottom: 16.0,
                      child: Material(
                        color: scheme.surfaceContainerHigh,
                        shape: const CircleBorder(),
                        elevation: 0,
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () {
                            final playing = playbackService.nowPlaying;
                            if (playing == null) {
                              showTextOnSnackBar("当前没有正在播放的歌曲");
                              return;
                            }
                            _scrollToAudio(playing);
                          },
                          child: SizedBox(
                            width: 44.0,
                            height: 44.0,
                            child: Icon(
                              Symbols.gps_fixed,
                              size: 22.0,
                              color: scheme.onSurface,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTitleRow(ColorScheme scheme) {
    return Row(
      children: [
        _CircleButton(
          icon: Symbols.menu,
          tooltip: "打开导航栏",
          onTap: () {
            final scaffold = Scaffold.maybeOf(context);
            if (scaffold != null && scaffold.hasDrawer) scaffold.openDrawer();
          },
        ),
        const SizedBox(width: 14.0),
        Expanded(
          child: Text(
            "歌曲",
            style: TextStyle(
              color: scheme.onSurface,
              fontSize: 22.0,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        _CircleButton(
          icon: Symbols.search,
          tooltip: "搜索歌曲",
          onTap: _openSearch,
        ),
      ],
    );
  }

  Widget _buildSearchRow(ColorScheme scheme) {
    return Row(
      children: [
        Expanded(
          child: SizedBox(
            height: 44.0,
            child: TextField(
              controller: _searchController,
              focusNode: _searchFocus,
              onChanged: (value) {
                setState(() {
                  _query = value;
                  _rebuild();
                });
              },
              textAlignVertical: TextAlignVertical.center,
              cursorColor: scheme.primary,
              style: TextStyle(color: scheme.onSurface, fontSize: 15.0),
              decoration: InputDecoration(
                isDense: true,
                filled: true,
                fillColor: scheme.surfaceContainerHigh,
                hintText: "搜索歌曲",
                hintStyle:
                    TextStyle(color: scheme.onSurfaceVariant, fontSize: 15.0),
                prefixIcon: Icon(
                  Symbols.search,
                  size: 20.0,
                  color: scheme.onSurfaceVariant,
                ),
                prefixIconConstraints: const BoxConstraints(
                  minWidth: 40.0,
                  minHeight: 44.0,
                ),
                suffixIcon: _query.isEmpty
                    ? null
                    : GestureDetector(
                        onTap: () {
                          _searchController.clear();
                          setState(() {
                            _query = '';
                            _rebuild();
                          });
                        },
                        child: Icon(
                          Symbols.close,
                          size: 18.0,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                contentPadding: const EdgeInsets.symmetric(horizontal: 4.0),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(22.0),
                  borderSide: BorderSide.none,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(22.0),
                  borderSide: BorderSide.none,
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(22.0),
                  borderSide: BorderSide(color: scheme.primary, width: 1.5),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8.0),
        _CircleButton(
          icon: Symbols.close,
          tooltip: "退出搜索",
          onTap: _closeSearch,
        ),
      ],
    );
  }

  Widget _buildToolbar(ColorScheme scheme) {
    final count = _list.length;
    return Row(
      children: [
        InkWell(
          borderRadius: BorderRadius.circular(SaltTokens.radiusSmall),
          onTap: () => PlayService.instance.playbackService
              .shuffleAndPlay(List<Audio>.from(_list)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 8.0),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Symbols.shuffle, size: 22.0, color: scheme.onSurface),
                const SizedBox(width: 8.0),
                Text(
                  "$count",
                  style: TextStyle(
                    color: scheme.onSurface,
                    fontSize: 15.0,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
        const Spacer(),
        // 刷新音乐库
        IconButton(
          tooltip: "刷新音乐库",
          onPressed: widget.refreshing ? null : widget.onRefresh,
          icon: widget.refreshing
              ? SizedBox(
                  width: 18.0,
                  height: 18.0,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.0,
                    color: scheme.onSurfaceVariant,
                  ),
                )
              : Icon(Symbols.refresh, size: 22.0),
          color: scheme.onSurfaceVariant,
        ),
        // 排序方式
        PopupMenuButton<int>(
          tooltip: "排序方式",
          initialValue: _sortMethod,
          onSelected: _setSort,
          color: scheme.surfaceContainerHigh,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(SaltTokens.radiusMedium),
          ),
          itemBuilder: (context) => [
            for (var i = 0; i < _sortOptions.length; i++)
              PopupMenuItem<int>(
                value: i,
                child: Row(
                  children: [
                    Icon(
                      _sortOptions[i].icon,
                      size: 20.0,
                      color: i == _sortMethod
                          ? scheme.primary
                          : scheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 10.0),
                    Text(
                      _sortOptions[i].name,
                      style: TextStyle(
                        color: i == _sortMethod
                            ? scheme.primary
                            : scheme.onSurface,
                      ),
                    ),
                  ],
                ),
              ),
          ],
          child: Padding(
            padding: const EdgeInsets.all(8.0),
            child: Icon(
              _sortOptions[_sortMethod.clamp(0, _sortOptions.length - 1)].icon,
              size: 22.0,
              color: scheme.onSurface,
            ),
          ),
        ),
        // 升序 / 降序
        IconButton(
          tooltip: _sortOrder == SortOrder.ascending ? "升序" : "降序",
          onPressed: _toggleSortOrder,
          icon: Icon(
            _sortOrder == SortOrder.ascending
                ? Symbols.arrow_downward
                : Symbols.arrow_upward,
            size: 22.0,
          ),
          color: scheme.onSurface,
        ),
        // 列表 / 表格视图切换
        IconButton(
          tooltip: "切换视图",
          onPressed: () {},
          icon: Icon(Symbols.view_list, size: 22.0),
          color: scheme.onSurface,
        ),
      ],
    );
  }

  Widget _buildIndexRail(ColorScheme scheme) {
    final totalHeight = _railLetters.length * _railItemHeight;
    void handle(Offset local) {
      final idx = (local.dy / _railItemHeight).floor();
      if (idx < 0 || idx >= _railLetters.length) return;
      _jumpToLetter(_railLetters[idx]);
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (d) => handle(d.localPosition),
      onVerticalDragUpdate: (d) => handle(d.localPosition),
      child: SizedBox(
        width: 20.0,
        height: totalHeight,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final letter in _railLetters)
              SizedBox(
                height: _railItemHeight,
                width: 20.0,
                child: Center(
                  child: Text(
                    letter,
                    style: TextStyle(
                      fontSize: 9.0,
                      fontWeight: FontWeight.w600,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
          ],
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

class _SaltAudioRow extends StatelessWidget {
  const _SaltAudioRow({
    required this.audio,
    required this.playing,
    required this.onTap,
    required this.onLongPress,
    required this.onMore,
    required this.onAddNext,
  });

  final Audio audio;
  final bool playing;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onMore;
  final VoidCallback onAddNext;

  static const _lossless = {
    'flac',
    'wav',
    'ape',
    'wv',
    'dsf',
    'dff',
    'aiff',
    'aif',
    'alac',
    'tak',
  };

  String? _badgeText() {
    if (audio.isRemote) return null;
    final dot = audio.path.lastIndexOf('.');
    final ext = dot >= 0 ? audio.path.substring(dot + 1).toLowerCase() : '';
    if (_lossless.contains(ext)) return "无损";
    if (audio.bitrate != null) return "${audio.bitrate}k";
    if (audio.sampleRate != null) {
      return "${(audio.sampleRate! / 1000).round()}kHz";
    }
    return null;
  }

  bool get _isLosslessBadge => _badgeText() == "无损";

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final titleColor = playing ? scheme.primary : scheme.onSurface;
    final badge = _badgeText();
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16.0),
          child: Row(
            children: [
              _Cover(audio: audio),
              const SizedBox(width: 12.0),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      audio.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: titleColor,
                        fontSize: 16.0,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 3.0),
                    Row(
                      children: [
                        if (badge != null) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4.0,
                              vertical: 1.0,
                            ),
                            decoration: BoxDecoration(
                              color: _isLosslessBadge
                                  ? const Color(0xFFF2B01E)
                                  : const Color(0xFF2F80ED),
                              borderRadius: BorderRadius.circular(3.0),
                            ),
                            child: Text(
                              badge,
                              style: TextStyle(
                                color: _isLosslessBadge
                                    ? const Color(0xFF231A00)
                                    : Colors.white,
                                fontSize: 9.0,
                                fontWeight: FontWeight.w700,
                                height: 1.2,
                              ),
                            ),
                          ),
                          const SizedBox(width: 5.0),
                        ],
                        Expanded(
                          child: Text(
                            "${audio.artist} - ${audio.album}",
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: scheme.onSurfaceVariant,
                              fontSize: 12.0,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 4.0),
              // 下一首播放
              InkResponse(
                radius: 20.0,
                onTap: onAddNext,
                child: Container(
                  width: 26.0,
                  height: 26.0,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: scheme.onSurfaceVariant.withValues(alpha: 0.55),
                      width: 1.2,
                    ),
                  ),
                  child: Icon(
                    Symbols.add,
                    size: 16.0,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              IconButton(
                tooltip: "更多",
                onPressed: onMore,
                icon: const Icon(Symbols.more_vert, size: 20.0),
                color: scheme.onSurfaceVariant,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 34.0,
                  height: 40.0,
                ),
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Cover extends StatelessWidget {
  const _Cover({required this.audio});
  final Audio audio;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final placeholder = Container(
      width: 52.0,
      height: 52.0,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(10.0),
      ),
      child: Icon(Symbols.music_note, size: 22.0, color: scheme.onSurfaceVariant),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(10.0),
      child: FutureBuilder(
        future: audio.cover,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done ||
              snapshot.data == null) {
            return placeholder;
          }
          return Image(
            image: snapshot.data!,
            width: 52.0,
            height: 52.0,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => placeholder,
          );
        },
      ),
    );
  }
}
