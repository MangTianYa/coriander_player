import 'package:coriander_player/app_paths.dart' as app_paths;
import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/component/android_drawer.dart';
import 'package:coriander_player/component/predictive_back_transition.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/page/salt_audio_actions_page.dart';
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

  final _scrollController = ScrollController();
  final _searchController = TextEditingController();
  final _searchFocus = FocusNode();

  List<Audio> _list = [];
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
    (icon: Symbols.storage, name: "大小"),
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
      case 5:
        all.sort((a, b) {
          final cmp = a.fileSizeBytes.compareTo(b.fileSizeBytes);
          return cmp != 0 ? cmp : a.title.localeCompareTo(b.title);
        });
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
            .where((a) => "${a.title}\n${a.artist}\n${a.album}"
                .toLowerCase()
                .contains(query))
            .toList();
  }

  void _setSort(int method) {
    setState(() {
      _sortMethod = method;
      AppPreference.instance.audiosPagePref.sortMethod = method;
      AppPreference.instance.save();
      _rebuild();
    });
  }

  void _setSortOrder(SortOrder order) {
    if (order == _sortOrder) return;
    setState(() {
      _sortOrder = order;
      AppPreference.instance.audiosPagePref.sortOrder = order;
      AppPreference.instance.save();
      _rebuild();
    });
  }

  /// 打开二级菜单：全屏覆盖主页面，收纳刷新、排序方式、排序方向与切换视图。
  /// 使用根导航器推入独立路由，并接入预测性返回手势。
  Future<void> _openMenu(BuildContext context) async {
    final navigator = Navigator.of(context, rootNavigator: true);
    await navigator.push<void>(
      PageRouteBuilder<void>(
        opaque: true,
        transitionDuration: const Duration(milliseconds: 280),
        reverseTransitionDuration: const Duration(milliseconds: 240),
        pageBuilder: (routeContext, animation, secondaryAnimation) {
          return _SaltAudiosMenuPage(
            sortMethod: _sortMethod,
            sortOrder: _sortOrder,
            refreshing: widget.refreshing,
            onRefresh: widget.onRefresh,
            onSelectSort: _setSort,
            onSelectOrder: _setSortOrder,
            onSwitchView: () {},
          );
        },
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

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final playbackService = PlayService.instance.playbackService;

    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16.0, 8.0, 16.0, 6.0),
            child:
                _searching ? _buildSearchRow(scheme) : _buildTitleRow(scheme),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10.0, 6.0, 16.0, 4.0),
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
                        child: _searching && _query.trim().isNotEmpty
                            ? Text(
                                "没有找到匹配的内容",
                                style:
                                    TextStyle(color: scheme.onSurfaceVariant),
                              )
                            : Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Symbols.inventory_2,
                                    size: 64.0,
                                    color: scheme.onSurfaceVariant
                                        .withValues(alpha: 0.45),
                                  ),
                                  const SizedBox(height: 18.0),
                                  FilledButton.icon(
                                    onPressed: () => context.push(
                                      app_paths.SETTINGS_MEDIA_SOURCES_PAGE,
                                    ),
                                    icon: const Icon(Symbols.refresh,
                                        size: 20.0),
                                    label: const Text("扫描音乐"),
                                    style: FilledButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 24.0,
                                        vertical: 12.0,
                                      ),
                                      shape: const StadiumBorder(),
                                    ),
                                  ),
                                ],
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
                            showFileSize: _sortMethod == 5,
                            onTap: () => playbackService.play(i, _list),
                            onLongPress: () =>
                                showSaltAudioActions(context, audio),
                            onMore: () => showSaltAudioActions(context, audio),
                            onAddNext: () {
                              playbackService.addToNext(audio);
                              showTextOnSnackBar("已添加为下一首播放");
                            },
                          );
                        },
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
        // 刷新音乐库 / 排序方式 / 升序降序 / 切换视图收纳进二级菜单
        SaltIconButton(
          tooltip: "菜单",
          icon: Symbols.tune,
          size: 40.0,
          iconSize: 22.0,
          onPressed: () => _openMenu(context),
        ),
      ],
    );
  }
}

/// 歌曲页二级菜单：全屏覆盖主页面，收纳刷新音乐库、切换视图、
/// 排序方式与排序方向；点击功能只在菜单内生效并更新选中态，
/// 不自动返回主页面，由用户通过返回键 / 返回手势 / 左上角返回按钮退出。
class _SaltAudiosMenuPage extends StatefulWidget {
  const _SaltAudiosMenuPage({
    required this.sortMethod,
    required this.sortOrder,
    required this.refreshing,
    required this.onRefresh,
    required this.onSelectSort,
    required this.onSelectOrder,
    required this.onSwitchView,
  });

  final int sortMethod;
  final SortOrder sortOrder;
  final bool refreshing;
  final Future<void> Function()? onRefresh;
  final ValueChanged<int> onSelectSort;
  final ValueChanged<SortOrder> onSelectOrder;
  final VoidCallback onSwitchView;

  @override
  State<_SaltAudiosMenuPage> createState() => _SaltAudiosMenuPageState();
}

class _SaltAudiosMenuPageState extends State<_SaltAudiosMenuPage> {
  late int _sortMethod = widget.sortMethod;
  late SortOrder _sortOrder = widget.sortOrder;
  late bool _refreshing = widget.refreshing;

  void _selectSort(int method) {
    if (method != _sortMethod) {
      setState(() => _sortMethod = method);
    }
    widget.onSelectSort(method);
  }

  void _selectOrder(SortOrder order) {
    if (order != _sortOrder) {
      setState(() => _sortOrder = order);
    }
    widget.onSelectOrder(order);
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      await widget.onRefresh?.call();
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    const options = _SaltAudiosPageState._sortOptions;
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
                      "菜单",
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
                  const _MenuSectionTitle(title: "操作"),
                  SaltSection(
                    children: [
                      _MenuTile(
                        icon: Symbols.refresh,
                        title: "刷新音乐库",
                        onTap: _refreshing ? null : _refresh,
                        trailing: _refreshing
                            ? SizedBox(
                                width: 18.0,
                                height: 18.0,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.0,
                                  color: scheme.onSurfaceVariant,
                                ),
                              )
                            : null,
                      ),
                      _MenuTile(
                        icon: Symbols.view_list,
                        title: "切换视图",
                        onTap: widget.onSwitchView,
                      ),
                    ],
                  ),
                  const _MenuSectionTitle(title: "排序方式"),
                  SaltSection(
                    children: [
                      for (var i = 0; i < options.length; i++)
                        _MenuTile(
                          icon: options[i].icon,
                          title: options[i].name,
                          selected: i == _sortMethod,
                          onTap: () => _selectSort(i),
                        ),
                    ],
                  ),
                  const _MenuSectionTitle(title: "排序方向"),
                  SaltSection(
                    children: [
                      _MenuTile(
                        icon: Symbols.arrow_upward,
                        title: "升序",
                        selected: _sortOrder == SortOrder.ascending,
                        onTap: () => _selectOrder(SortOrder.ascending),
                      ),
                      _MenuTile(
                        icon: Symbols.arrow_downward,
                        title: "降序",
                        selected: _sortOrder == SortOrder.decending,
                        onTap: () => _selectOrder(SortOrder.decending),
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

class _MenuSectionTitle extends StatelessWidget {
  const _MenuSectionTitle({required this.title});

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
          fontSize: SaltTokens.subTextSize,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}

class _MenuTile extends StatelessWidget {
  const _MenuTile({
    required this.icon,
    required this.title,
    this.onTap,
    this.selected = false,
    this.trailing,
  });

  final IconData icon;
  final String title;
  final VoidCallback? onTap;
  final bool selected;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    return InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 52.0),
        decoration: selected
            ? BoxDecoration(
                color: scheme.primary.withValues(alpha: dark ? 0.18 : 0.10),
                borderRadius: BorderRadius.circular(SaltTokens.radiusSmall),
              )
            : null,
        padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 10.0),
        child: Row(
          children: [
            Icon(
              icon,
              size: 22.0,
              color: selected ? scheme.primary : scheme.onSurfaceVariant,
            ),
            const SizedBox(width: 14.0),
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                  color: scheme.onSurface,
                  fontSize: SaltTokens.bodySize,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ),
            if (trailing != null)
              trailing!
            else if (selected)
              Icon(Symbols.check, size: 20.0, color: scheme.primary),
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
    this.showFileSize = false,
    required this.onTap,
    required this.onLongPress,
    required this.onMore,
    required this.onAddNext,
  });

  final Audio audio;
  final bool playing;
  final bool showFileSize;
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
                            showFileSize && audio.fileSizeLabel.isNotEmpty
                                ? "${audio.fileSizeLabel} · ${audio.artist} - ${audio.album}"
                                : "${audio.artist} - ${audio.album}",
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
              const SizedBox(width: 8.0),
              // 下一首播放 / 更多：与播放页一致的精致圆形浅底按钮
              SaltIconButton(
                tooltip: "下一首播放",
                icon: Symbols.add,
                iconSize: 17.0,
                size: 32.0,
                circle: true,
                onPressed: onAddNext,
              ),
              const SizedBox(width: 10.0),
              SaltIconButton(
                tooltip: "更多",
                icon: Symbols.more_vert,
                iconSize: 18.0,
                size: 32.0,
                circle: true,
                onPressed: onMore,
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
      child:
          Icon(Symbols.music_note, size: 22.0, color: scheme.onSurfaceVariant),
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
