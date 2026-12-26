import 'package:coriander_player/app_paths.dart' as app_paths;
import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/library_refresh.dart';
import 'package:coriander_player/mochi_ui.dart';
import 'package:coriander_player/page/audio_actions_sheet.dart';
import 'package:coriander_player/page/uni_page.dart' show SortOrder;
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/utils.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';

/// Mochi Material 3 Expressive 风格安卓歌曲页：
/// 顶部圆钮工具栏（搜索 / 排序胶囊 / 更多曲库 / 扫描刷新）+ 32px 大标题 +
/// 双胶囊主按钮（播放全部 / 随机播放）+ 26dp G2 连续圆角分组列表卡片。
class MochiAudiosPage extends StatefulWidget {
  const MochiAudiosPage({
    super.key,
    this.locateTo,
    this.onRefresh,
    this.refreshing = false,
  });

  final Audio? locateTo;
  final Future<void> Function()? onRefresh;
  final bool refreshing;

  @override
  State<MochiAudiosPage> createState() => _MochiAudiosPageState();
}

class _MochiAudiosPageState extends State<MochiAudiosPage> {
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
    libraryRefreshTick.addListener(_onLibraryRefreshed);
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
  void didUpdateWidget(covariant MochiAudiosPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.locateTo != widget.locateTo && widget.locateTo != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scrollToAudio(widget.locateTo!);
      });
    }
  }

  @override
  void dispose() {
    libraryRefreshTick.removeListener(_onLibraryRefreshed);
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

  void _scrollToIndex(int index) {
    if (!_scrollController.hasClients || index < 0) return;
    final target = (index * _rowHeight + 130.0)
        .clamp(0.0, _scrollController.position.maxScrollExtent)
        .toDouble();
    _scrollController.animateTo(
      target,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
    );
  }

  void _scrollToAudio(Audio audio) {
    final idx = _list.indexWhere((a) => a.path == audio.path);
    if (idx >= 0) _scrollToIndex(idx);
  }

  void _openSearch() {
    setState(() => _searching = true);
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

  Future<void> _openSortSheet() async {
    final scheme = Theme.of(context).colorScheme;
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          return Container(
            decoration: ShapeDecoration(
              color: MochiTokens.sheetSurfaceColor(ctx),
              shape: MochiTokens.topSheetShape(MochiTokens.sheetCorner),
            ),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.only(top: 10.0, bottom: 18.0),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 36.0,
                        height: 4.0,
                        decoration: BoxDecoration(
                          color: scheme.onSurfaceVariant.withValues(alpha: 0.35),
                          borderRadius: BorderRadius.circular(999.0),
                        ),
                      ),
                    ),
                    const MochiSectionHeader(title: "排序方式"),
                    MochiSection(
                      padding: EdgeInsets.zero,
                      showDividers: true,
                      dividerIndent: 52.0,
                      children: [
                        for (int i = 0; i < _sortOptions.length; i++)
                          _SortOptionRow(
                            icon: _sortOptions[i].icon,
                            label: _sortOptions[i].name,
                            selected: i == _sortMethod,
                            onTap: () {
                              _setSort(i);
                              setSheetState(() {});
                            },
                          ),
                      ],
                    ),
                    const MochiSectionHeader(title: "排序方向"),
                    MochiSection(
                      padding: EdgeInsets.zero,
                      showDividers: true,
                      dividerIndent: 52.0,
                      children: [
                        _SortOptionRow(
                          icon: Symbols.arrow_upward,
                          label: "升序",
                          selected: _sortOrder == SortOrder.ascending,
                          onTap: () {
                            _setSortOrder(SortOrder.ascending);
                            setSheetState(() {});
                          },
                        ),
                        _SortOptionRow(
                          icon: Symbols.arrow_downward,
                          label: "降序",
                          selected: _sortOrder == SortOrder.decending,
                          onTap: () {
                            _setSortOrder(SortOrder.decending);
                            setSheetState(() {});
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  /// 曲库更多入口面板：艺术家 / 文件夹 / Jellyfin / 隐藏歌曲 / 定位当前播放 / 媒体来源。
  Future<void> _openLibraryHubSheet() async {
    final scheme = Theme.of(context).colorScheme;
    final parentCtx = context;
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        decoration: ShapeDecoration(
          color: MochiTokens.sheetSurfaceColor(ctx),
          shape: MochiTokens.topSheetShape(MochiTokens.sheetCorner),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.only(top: 10.0, bottom: 18.0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 36.0,
                    height: 4.0,
                    decoration: BoxDecoration(
                      color: scheme.onSurfaceVariant.withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(999.0),
                    ),
                  ),
                ),
                const MochiSectionHeader(title: "浏览曲库"),
                MochiSection(
                  padding: EdgeInsets.zero,
                  showDividers: true,
                  dividerIndent: 56.0,
                  children: [
                    _HubRow(
                      icon: Symbols.artist,
                      color: const Color(0xFF7C3AED),
                      title: "艺术家",
                      onTap: () {
                        Navigator.pop(ctx);
                        parentCtx.push(app_paths.ARTISTS_PAGE);
                      },
                    ),
                    _HubRow(
                      icon: Symbols.folder,
                      color: const Color(0xFF0D9488),
                      title: "文件夹",
                      onTap: () {
                        Navigator.pop(ctx);
                        parentCtx.push(app_paths.FOLDERS_PAGE);
                      },
                    ),
                    _HubRow(
                      icon: Symbols.cloud,
                      color: const Color(0xFF2563EB),
                      title: "Jellyfin 媒体库",
                      onTap: () {
                        Navigator.pop(ctx);
                        parentCtx.push(app_paths.JELLYFIN_PAGE);
                      },
                    ),
                    _HubRow(
                      icon: Symbols.visibility_off,
                      color: const Color(0xFFD97706),
                      title: "已隐藏的歌曲",
                      onTap: () {
                        Navigator.pop(ctx);
                        parentCtx.push(app_paths.HIDDEN_AUDIOS_PAGE);
                      },
                    ),
                  ],
                ),
                const MochiSectionHeader(title: "曲库操作"),
                MochiSection(
                  padding: EdgeInsets.zero,
                  showDividers: true,
                  dividerIndent: 56.0,
                  children: [
                    _HubRow(
                      icon: Symbols.gps_fixed,
                      color: scheme.primary,
                      title: "定位当前播放歌曲",
                      onTap: () {
                        Navigator.pop(ctx);
                        final np = PlayService.instance.playbackService.nowPlaying;
                        if (np == null) {
                          showQuickToast(parentCtx, "当前没有正在播放的歌曲");
                          return;
                        }
                        _scrollToAudio(np);
                      },
                    ),
                    _HubRow(
                      icon: Symbols.library_add,
                      color: const Color(0xFF059669),
                      title: "媒体来源与扫描音乐",
                      onTap: () {
                        Navigator.pop(ctx);
                        parentCtx.push(app_paths.SETTINGS_MEDIA_SOURCES_PAGE);
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final playbackService = PlayService.instance.playbackService;
    final sortLabel =
        _sortOptions[_sortMethod.clamp(0, _sortOptions.length - 1)].name;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return ListenableBuilder(
      listenable: playbackService,
      builder: (context, _) {
        final nowPath = playbackService.nowPlaying?.path;
        return CustomScrollView(
          controller: _scrollController,
          slivers: [
            // 顶部圆形工具栏 + 大标题 + 播放全部 / 随机播放双胶囊
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16.0, 10.0, 16.0, 12.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _searching
                        ? _buildSearchBar(scheme)
                        : _buildTopUtilityRow(scheme, sortLabel),
                    const SizedBox(height: 14.0),
                    Text(
                      "歌曲",
                      style: TextStyle(
                        color: scheme.onSurface,
                        fontSize: 32.0,
                        fontWeight: FontWeight.w700,
                        height: 1.15,
                        letterSpacing: -0.5,
                      ),
                    ),
                    const SizedBox(height: 3.0),
                    Text(
                      "共 ${_list.length} 首 · 本地音乐库",
                      style: TextStyle(
                        color: scheme.onSurfaceVariant,
                        fontSize: 13.0,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 14.0),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: _list.isEmpty
                                ? null
                                : () => playbackService.play(0, _list),
                            icon: const Icon(Symbols.play_arrow,
                                size: 20.0, fill: 1.0),
                            label: const Text("播放全部"),
                            style: FilledButton.styleFrom(
                              minimumSize: const Size.fromHeight(46.0),
                              shape: const StadiumBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10.0),
                        Expanded(
                          child: FilledButton.tonalIcon(
                            onPressed: _list.isEmpty
                                ? null
                                : () => playbackService
                                    .shuffleAndPlay(List<Audio>.from(_list)),
                            icon: const Icon(Symbols.shuffle, size: 19.0),
                            label: const Text("随机播放"),
                            style: FilledButton.styleFrom(
                              minimumSize: const Size.fromHeight(46.0),
                              shape: const StadiumBorder(),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),

            // 歌曲列表（26dp G2 连续圆角分组卡片）
            if (_list.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Padding(
                  padding: EdgeInsets.only(bottom: 140.0 + bottomInset),
                  child: Center(
                    child: _searching && _query.trim().isNotEmpty
                        ? Text(
                            "没有找到匹配的内容",
                            style: TextStyle(color: scheme.onSurfaceVariant),
                          )
                        : Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Symbols.library_music,
                                size: 56.0,
                                color: scheme.onSurfaceVariant
                                    .withValues(alpha: 0.45),
                              ),
                              const SizedBox(height: 16.0),
                              FilledButton.icon(
                                onPressed: () => context.push(
                                  app_paths.SETTINGS_MEDIA_SOURCES_PAGE,
                                ),
                                icon: const Icon(Symbols.refresh, size: 20.0),
                                label: const Text("扫描音乐"),
                              ),
                            ],
                          ),
                  ),
                ),
              )
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  16.0,
                  2.0,
                  16.0,
                  164.0 + bottomInset,
                ),
                sliver: DecoratedSliver(
                  decoration: ShapeDecoration(
                    color: MochiTokens.groupedCardColor(scheme),
                    shape: MochiTokens.continuousShape(
                      MochiTokens.sectionCorner,
                    ),
                  ),
                  sliver: SliverFixedExtentList.builder(
                    itemExtent: _rowHeight + 1.0,
                    itemCount: _list.length,
                    itemBuilder: (context, i) {
                      final audio = _list[i];
                      final isFirst = i == 0;
                      final isLast = i == _list.length - 1;
                      return _MochiAudioRow(
                        audio: audio,
                        playing: audio.path == nowPath,
                        showFileSize: _sortMethod == 5,
                        isFirst: isFirst,
                        isLast: isLast,
                        onTap: () => playbackService.play(i, _list),
                        onLongPress: () => showMochiAudioActions(context, audio),
                        onMore: () => showMochiAudioActions(context, audio),
                      );
                    },
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildTopUtilityRow(ColorScheme scheme, String sortLabel) {
    return Row(
      children: [
        MochiIconButton(
          icon: Symbols.search,
          tooltip: "搜索歌曲",
          size: 40.0,
          iconSize: 20.0,
          onPressed: _openSearch,
        ),
        const SizedBox(width: 8.0),
        MochiIconButton(
          icon: Symbols.sort,
          label: "按$sortLabel",
          tooltip: "排序方式与方向",
          size: 40.0,
          iconSize: 18.0,
          onPressed: _openSortSheet,
        ),
        const Spacer(),
        MochiIconButton(
          icon: Symbols.grid_view,
          tooltip: "更多曲库入口",
          size: 40.0,
          iconSize: 20.0,
          onPressed: _openLibraryHubSheet,
        ),
        const SizedBox(width: 8.0),
        MochiIconButton(
          icon: Symbols.refresh,
          tooltip: "刷新音乐库",
          active: true,
          size: 40.0,
          iconSize: 20.0,
          onPressed: widget.refreshing
              ? null
              : () => widget.onRefresh?.call(),
        ),
      ],
    );
  }

  Widget _buildSearchBar(ColorScheme scheme) {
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
                fillColor: MochiTokens.groupedCardColor(scheme),
                hintText: "搜索歌曲、艺术家或专辑…",
                hintStyle: TextStyle(
                  color: scheme.onSurfaceVariant,
                  fontSize: 14.5,
                ),
                prefixIcon: Icon(
                  Symbols.search,
                  size: 20.0,
                  color: scheme.onSurfaceVariant,
                ),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        icon: Icon(
                          Symbols.close,
                          size: 18.0,
                          color: scheme.onSurfaceVariant,
                        ),
                        onPressed: () {
                          _searchController.clear();
                          setState(() {
                            _query = '';
                            _rebuild();
                          });
                        },
                      ),
                contentPadding: const EdgeInsets.symmetric(horizontal: 12.0),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(999.0),
                  borderSide: BorderSide.none,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(999.0),
                  borderSide: BorderSide.none,
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(999.0),
                  borderSide: BorderSide(color: scheme.primary, width: 1.6),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8.0),
        MochiIconButton(
          icon: Symbols.close,
          tooltip: "退出搜索",
          size: 42.0,
          iconSize: 20.0,
          onPressed: _closeSearch,
        ),
      ],
    );
  }
}

class _MochiAudioRow extends StatelessWidget {
  const _MochiAudioRow({
    required this.audio,
    required this.playing,
    required this.showFileSize,
    required this.isFirst,
    required this.isLast,
    required this.onTap,
    required this.onLongPress,
    required this.onMore,
  });

  final Audio audio;
  final bool playing;
  final bool showFileSize;
  final bool isFirst;
  final bool isLast;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onMore;

  static const _lossless = {
    'flac', 'wav', 'ape', 'wv', 'dsf', 'dff', 'aiff', 'aif', 'alac', 'tak',
  };

  String _ext() {
    final dot = audio.path.lastIndexOf('.');
    if (dot < 0 || dot >= audio.path.length - 1) return '';
    return audio.path.substring(dot + 1).toLowerCase();
  }

  String _formatSize(int bytes) {
    if (bytes <= 0) return "";
    const mb = 1024 * 1024;
    if (bytes >= mb) return "${(bytes / mb).toStringAsFixed(1)} MB";
    return "${(bytes / 1024).toStringAsFixed(0)} KB";
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ext = _ext();
    final isLossless = _lossless.contains(ext);
    final sizeText = showFileSize ? _formatSize(audio.fileSizeBytes) : "";

    final borderRadius = BorderRadius.vertical(
      top: isFirst
          ? const Radius.circular(MochiTokens.sectionCorner)
          : Radius.zero,
      bottom: isLast
          ? const Radius.circular(MochiTokens.sectionCorner)
          : Radius.zero,
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Material(
          color: playing ? scheme.secondaryContainer : Colors.transparent,
          borderRadius: borderRadius,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            onLongPress: onLongPress,
            child: SizedBox(
              height: _MochiAudiosPageState._rowHeight,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14.0, 0.0, 8.0, 0.0),
                child: Row(
                  children: [
                    // 46dp 12dp 圆角封面（使用硬件加速 ClipRRect，保证 120fps 滑动与切页不掉帧）
                    FutureBuilder(
                      future: audio.cover,
                      builder: (ctx, snap) => ClipRRect(
                        borderRadius: BorderRadius.circular(12.0),
                        child: snap.data != null
                            ? Image(
                                image: snap.data!,
                                width: 46.0,
                                height: 46.0,
                                fit: BoxFit.cover,
                                gaplessPlayback: true,
                                errorBuilder: (_, __, ___) =>
                                    _coverPlaceholder(scheme),
                              )
                            : _coverPlaceholder(scheme),
                      ),
                    ),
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
                              color: playing
                                  ? scheme.onSecondaryContainer
                                  : scheme.onSurface,
                              fontSize: 15.0,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 3.0),
                          Row(
                            children: [
                              if (isLossless) ...[
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6.0,
                                    vertical: 1.0,
                                  ),
                                  decoration: BoxDecoration(
                                    color: playing
                                        ? scheme.primary
                                        : MochiTokens.fill(scheme),
                                    borderRadius: BorderRadius.circular(999.0),
                                  ),
                                  child: Text(
                                    ext.toUpperCase(),
                                    style: TextStyle(
                                      color: playing
                                          ? scheme.onPrimary
                                          : scheme.primary,
                                      fontSize: 10.0,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6.0),
                              ],
                              Expanded(
                                child: Text(
                                  sizeText.isNotEmpty
                                      ? "${audio.artist} · $sizeText"
                                      : "${audio.artist} · ${audio.album}",
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: playing
                                        ? scheme.onSecondaryContainer
                                            .withValues(alpha: 0.82)
                                        : scheme.onSurfaceVariant,
                                    fontSize: 12.5,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 4.0),
                    Text(
                      Duration(seconds: audio.duration).toStringHMMSS(),
                      style: TextStyle(
                        color: playing
                            ? scheme.onSecondaryContainer.withValues(alpha: 0.8)
                            : scheme.onSurfaceVariant,
                        fontSize: 12.0,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    IconButton(
                      icon: Icon(
                        Symbols.more_vert,
                        size: 20.0,
                        color: playing
                            ? scheme.onSecondaryContainer
                            : scheme.onSurfaceVariant,
                      ),
                      constraints: const BoxConstraints.tightFor(
                        width: 36.0,
                        height: 36.0,
                      ),
                      padding: EdgeInsets.zero,
                      onPressed: onMore,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (!isLast && !playing)
          Divider(
            height: 1.0,
            thickness: 1.0,
            indent: 72.0,
            color: MochiTokens.dividerColor(scheme),
          ),
      ],
    );
  }

  Widget _coverPlaceholder(ColorScheme scheme) {
    return Container(
      width: 46.0,
      height: 46.0,
      color: scheme.surfaceContainerHigh,
      child: Icon(
        Symbols.music_note,
        size: 20.0,
        color: scheme.onSurfaceVariant,
      ),
    );
  }
}

class _SortOptionRow extends StatelessWidget {
  const _SortOptionRow({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 52.0),
        color: selected
            ? scheme.secondaryContainer.withValues(alpha: 0.55)
            : Colors.transparent,
        padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 10.0),
        child: Row(
          children: [
            Icon(
              icon,
              size: 21.0,
              color: selected ? scheme.primary : scheme.onSurfaceVariant,
            ),
            const SizedBox(width: 14.0),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  color: scheme.onSurface,
                  fontSize: 15.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ),
            if (selected)
              Icon(Symbols.check, size: 20.0, color: scheme.primary),
          ],
        ),
      ),
    );
  }
}

class _HubRow extends StatelessWidget {
  const _HubRow({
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
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 54.0),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 10.0),
          child: Row(
            children: [
              MochiSettingTileIcon(icon: icon, backgroundColor: color),
              const SizedBox(width: 14.0),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    color: scheme.onSurface,
                    fontSize: 15.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              Icon(
                Symbols.chevron_right,
                size: 18.0,
                color: scheme.onSurfaceVariant.withValues(alpha: 0.65),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
