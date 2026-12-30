import 'dart:io';

import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/app_settings.dart';
import 'package:coriander_player/component/audio_tile.dart';
import 'package:coriander_player/component/pixel_ui.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/src/rust/api/tag_reader.dart';
import 'package:coriander_player/utils.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/page/audios_page_android.dart';
import 'package:coriander_player/page/uni_page.dart';
import 'package:coriander_player/page/uni_page_components.dart';
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

/// 每首乐曲的小写检索串缓存（标题、艺术家、专辑），避免每次按键都对全库重复
/// `toLowerCase`。以 [Audio] 实例为键，字段用换行分隔，防止跨字段误匹配。
/// 注意：若以后支持原地修改乐曲的标签字段，需要同步失效该缓存。
final _searchTextCache = Expando<String>("audioSearchText");

String _searchTextOf(Audio audio) => _searchTextCache[audio] ??=
    "${audio.title}\n${audio.artist}\n${audio.album}".toLowerCase();

/// 桌面顶栏点击搜索胶囊时，直接激活歌曲页内联搜索，不跳转独立搜索页。
final ValueNotifier<int> _audiosInlineSearchTick = ValueNotifier<int>(0);

void requestAudiosInlineSearch() {
  _audiosInlineSearchTick.value++;
}

class AudiosPage extends StatefulWidget {
  final Audio? locateTo;
  const AudiosPage({super.key, this.locateTo});

  @override
  State<AudiosPage> createState() => _AudiosPageState();
}

class _AudiosPageState extends State<AudiosPage> {
  bool _refreshing = false;
  final multiSelectController = MultiSelectController<Audio>();
  List<Audio> _contentList = const [];
  List<Audio>? _sourceRef;
  int _sourceLen = -1;

  void _syncContentList({bool force = false}) {
    final src = AudioLibrary.instance.audioCollection;
    if (!force && identical(_sourceRef, src) && _sourceLen == src.length) {
      return;
    }
    _sourceRef = src;
    _sourceLen = src.length;
    _contentList = List<Audio>.from(src);
  }

  @override
  void initState() {
    super.initState();
    _syncContentList(force: true);
  }

  @override
  void dispose() {
    multiSelectController.dispose();
    super.dispose();
  }

  /// 重新读取音乐文件：更新索引（重新扫描新增 / 修改的音乐标签）并重新载入曲库。
  Future<void> _refreshLibrary() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      final supportPath = (await getAppDataDir()).path;
      await for (final action in updateIndex(indexPath: supportPath)) {
        LOGGER.i("[update index] ${action.progress}: ${action.message}");
      }
      await AudioLibrary.initFromIndex();
      PlayService.instance.playbackService.startBalanceScan();
      if (!mounted) return;
      setState(() {
        _syncContentList(force: true);
      });
      showTextOnSnackBar(
        "音乐库已刷新：${AudioLibrary.instance.audioCollection.length} 首乐曲",
      );
    } catch (err, trace) {
      LOGGER.e("[refresh library] $err", stackTrace: trace);
      if (mounted) showTextOnSnackBar("刷新失败：$err");
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // 安卓端使用 Mochi Material 3 Expressive 歌曲列表页
    if (Platform.isAndroid) {
      return MochiAudiosPage(
        locateTo: widget.locateTo,
        onRefresh: _refreshLibrary,
        refreshing: _refreshing,
      );
    }
    _syncContentList();
    final contentList = _contentList;
    return UniPage<Audio>(
      pref: AppPreference.instance.audiosPagePref,
      title: "音乐",
      subtitle: "${contentList.length} 首乐曲",
      contentList: contentList,
      contentBuilder: (context, item, i, multiSelectController) => AudioTile(
        audioIndex: i,
        playlist: contentList,
        focus: item == widget.locateTo,
        multiSelectController: multiSelectController,
      ),
      enableShufflePlay: !isPixelUi,
      enableSortMethod: true,
      enableSortOrder: true,
      enableContentViewSwitch: true,
      enableSearch: true,
      showSearchButton: false,
      searchHintText: "搜索歌曲",
      searchPredicate: (audio, query) => _searchTextOf(audio).contains(query),
      searchResultSubtitle: (matched, total) => "$matched / $total 首乐曲",
      searchTrigger: _audiosInlineSearchTick,
      onRefresh: _refreshLibrary,
      refreshing: _refreshing,
      locateTo: widget.locateTo,
      floatingActionButton: isPixelUi
          ? FloatingActionButton.extended(
              tooltip: "随机播放",
              onPressed: () => PlayService.instance.playbackService
                  .shuffleAndPlay(contentList),
              icon: const Icon(Symbols.shuffle),
              label: const Text("随机播放"),
            )
          : null,
      multiSelectController: multiSelectController,
      multiSelectViewActions: [
        AddAllToPlaylist(multiSelectController: multiSelectController),
        MultiSelectSelectOrClearAll(
          multiSelectController: multiSelectController,
          contentList: contentList,
        ),
        MultiSelectExit(multiSelectController: multiSelectController),
      ],
      sortMethods: [
        SortMethodDesc(
          icon: Symbols.title,
          name: "标题",
          method: (list, order) {
            switch (order) {
              case SortOrder.ascending:
                list.sort((a, b) => a.title.localeCompareTo(b.title));
                break;
              case SortOrder.decending:
                list.sort((a, b) => b.title.localeCompareTo(a.title));
                break;
            }
          },
        ),
        SortMethodDesc(
          icon: Symbols.artist,
          name: "艺术家",
          method: (list, order) {
            switch (order) {
              case SortOrder.ascending:
                list.sort((a, b) => a.artist.localeCompareTo(b.artist));
                break;
              case SortOrder.decending:
                list.sort((a, b) => b.artist.localeCompareTo(a.artist));
                break;
            }
          },
        ),
        SortMethodDesc(
          icon: Symbols.album,
          name: "专辑",
          method: (list, order) {
            switch (order) {
              case SortOrder.ascending:
                list.sort((a, b) => a.album.localeCompareTo(b.album));
                break;
              case SortOrder.decending:
                list.sort((a, b) => b.album.localeCompareTo(a.album));
                break;
            }
          },
        ),
        SortMethodDesc(
          icon: Symbols.add,
          name: "创建时间",
          method: (list, order) {
            switch (order) {
              case SortOrder.ascending:
                list.sort((a, b) => a.created.compareTo(b.created));
                break;
              case SortOrder.decending:
                list.sort((a, b) => b.created.compareTo(a.created));
                break;
            }
          },
        ),
        SortMethodDesc(
          icon: Symbols.edit,
          name: "修改时间",
          method: (list, order) {
            switch (order) {
              case SortOrder.ascending:
                list.sort((a, b) => a.modified.compareTo(b.modified));
                break;
              case SortOrder.decending:
                list.sort((a, b) => b.modified.compareTo(a.modified));
                break;
            }
          },
        ),
        SortMethodDesc(
          icon: Symbols.storage,
          name: "大小",
          method: (list, order) {
            switch (order) {
              case SortOrder.ascending:
                list.sort((a, b) {
                  final cmp = a.fileSizeBytes.compareTo(b.fileSizeBytes);
                  return cmp != 0 ? cmp : a.title.localeCompareTo(b.title);
                });
                break;
              case SortOrder.decending:
                list.sort((a, b) {
                  final cmp = b.fileSizeBytes.compareTo(a.fileSizeBytes);
                  return cmp != 0 ? cmp : a.title.localeCompareTo(b.title);
                });
                break;
            }
          },
        ),
      ],
    );
  }
}
