import 'dart:io';

import 'dart:async';
import 'dart:math';

import 'package:coriander_player/lyric/lrc.dart';
import 'package:coriander_player/lyric/lyric.dart';
import 'package:coriander_player/page/now_playing_page/component/lyric_view_controls.dart';
import 'package:coriander_player/page/now_playing_page/component/lyric_view_tile.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

bool ALWAYS_SHOW_LYRIC_VIEW_CONTROLS = false;

class VerticalLyricView extends StatefulWidget {
  const VerticalLyricView({super.key});

  @override
  State<VerticalLyricView> createState() => _VerticalLyricViewState();
}

class _VerticalLyricViewState extends State<VerticalLyricView> {
  bool isHovering = false;
  final lyricViewController = LyricViewController();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    const loadingWidget = Center(
      child: SizedBox(
        width: 24,
        height: 24,
        child: CircularProgressIndicator(),
      ),
    );

    return MouseRegion(
      onEnter: (_) {
        setState(() {
          isHovering = true;
        });
      },
      onExit: (_) {
        setState(() {
          isHovering = false;
        });
      },
      child: Material(
        type: MaterialType.transparency,
        child: ScrollConfiguration(
          behavior: const ScrollBehavior().copyWith(scrollbars: false),
          child: ChangeNotifierProvider.value(
            value: lyricViewController,
            child: ListenableBuilder(
              listenable: PlayService.instance.lyricService,
              builder: (context, _) => FutureBuilder(
                future: PlayService.instance.lyricService.currLyricFuture,
                builder: (context, snapshot) {
                  final lyricNullable = snapshot.data;
                  final noLyricWidget = Center(
                    child: Text(
                      "无歌词",
                      style: TextStyle(
                        fontSize: 22,
                        color: scheme.onSecondaryContainer,
                      ),
                    ),
                  );

                  return Stack(
                    children: [
                      // 安卓端歌词区域底部留出空间，避免歌词文字贴近 / 压住左下角
                      // 的来源徽标与下方进度条
                      Padding(
                        padding: EdgeInsets.only(
                          bottom: Platform.isAndroid ? 46.0 : 0.0,
                        ),
                        child: switch (snapshot.connectionState) {
                          ConnectionState.none => loadingWidget,
                          ConnectionState.waiting => loadingWidget,
                          ConnectionState.active => loadingWidget,
                          ConnectionState.done => lyricNullable == null
                              ? noLyricWidget
                              : _VerticalLyricScrollView(lyric: lyricNullable),
                        },
                      ),
                      // 安卓端歌词页左下角展示歌词来源徽标（词 EMBEDDED / ONLINE）
                      if (Platform.isAndroid &&
                          snapshot.connectionState == ConnectionState.done &&
                          lyricNullable != null)
                        Positioned(
                          left: 24.0,
                          bottom: 6.0,
                          child: _LyricSourceBadge(lyric: lyricNullable),
                        ),
                      if (isHovering || ALWAYS_SHOW_LYRIC_VIEW_CONTROLS)
                        const Align(
                          alignment: Alignment.bottomRight,
                          child: LyricViewControls(),
                        )
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

final LYRIC_VIEW_KEY = GlobalKey();

class _VerticalLyricScrollView extends StatefulWidget {
  const _VerticalLyricScrollView({required this.lyric});

  final Lyric lyric;

  @override
  State<_VerticalLyricScrollView> createState() =>
      _VerticalLyricScrollViewState();
}

class _VerticalLyricScrollViewState extends State<_VerticalLyricScrollView> {
  final playbackService = PlayService.instance.playbackService;
  final lyricService = PlayService.instance.lyricService;
  late StreamSubscription lyricLineStreamSubscription;
  final scrollController = ScrollController();

  List<LyricViewTile> lyricTiles = [
    LyricViewTile(line: LrcLine.defaultLine, opacity: 1.0)
  ];

  /// 每行歌词一个固定 key，保证主行切换时各行的 State（间奏/透明度动画）不被重建
  late List<GlobalKey> lyricTileKeys;

  /// 当前主行下标，用于滚动定位到当前歌词
  int currentMainLine = 0;

  @override
  void initState() {
    super.initState();
    lyricTileKeys = List.generate(widget.lyric.lines.length, (_) => GlobalKey());
    _initLyricView();
    lyricLineStreamSubscription =
        lyricService.lyricLineStream.listen(_updateNextLyricLine);
  }

  @override
  void didUpdateWidget(covariant _VerticalLyricScrollView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.lyric != widget.lyric) {
      lyricTileKeys =
          List.generate(widget.lyric.lines.length, (_) => GlobalKey());
      _initLyricView();
    }
  }

  /// 加载当前歌词页面，获取并滚动到当前歌词行的位置
  void _initLyricView() {
    final next = widget.lyric.lines.indexWhere(
      (element) =>
          element.start.inMilliseconds / 1000 > playbackService.position,
    );
    int nextLyricLine = next == -1 ? widget.lyric.lines.length : next;
    currentMainLine = max(nextLyricLine - 1, 0);
    lyricTiles = _generateLyricTiles(currentMainLine);

    WidgetsBinding.instance.addPostFrameCallback((timeStamp) {
      _scrollToCurrentLyric();
    });
  }

  void _scrollToCurrentLyric() {
    if (currentMainLine >= lyricTileKeys.length) return;
    final targetContext = lyricTileKeys[currentMainLine].currentContext;
    if (targetContext == null) return;

    /// scroll to curr lyric line
    if (targetContext.mounted) {
      Scrollable.ensureVisible(
        targetContext,
        alignment: 0.25,
        duration: const Duration(milliseconds: 300),
        curve: Curves.fastOutSlowIn,
      );
    }
  }

  void _seekToLyricLine(int i) {
    playbackService.seek(widget.lyric.lines[i].start.inMilliseconds / 1000);
    setState(() {
      currentMainLine = i;
      lyricTiles = _generateLyricTiles(i);
    });
  }

  /// 当前歌词行100%不透明度，其他歌词行38%透明度（保证在毛玻璃背景上可读）
  /// 把[lyricTileKeys]绑在当前歌词行上
  List<LyricViewTile> _generateLyricTiles(int mainLine) {
    return List.generate(
      widget.lyric.lines.length,
      (i) {
        double opacity = 1.0;
        if ((mainLine >= 1 && i <= mainLine - 1) ||
            (mainLine < widget.lyric.lines.length - 1 && i >= mainLine + 1)) {
          opacity = 0.38;
        }
        return LyricViewTile(
          key: lyricTileKeys[i],
          line: widget.lyric.lines[i],
          opacity: opacity,
          onTap: () => _seekToLyricLine(i),
        );
      },
    );
  }

  void _updateNextLyricLine(int lyricLine) {
    currentMainLine = lyricLine;
    lyricTiles = _generateLyricTiles(lyricLine);
    setState(() {});

    WidgetsBinding.instance.addPostFrameCallback((timeStamp) {
      _scrollToCurrentLyric();
    });
  }

  @override
  Widget build(BuildContext context) {
    return CustomScrollView(
      key: LYRIC_VIEW_KEY,
      controller: scrollController,
      slivers: [
        const SliverFillRemaining(),
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: lyricTiles,
          ),
        ),
        const SliverFillRemaining(),
      ],
    );
  }

  @override
  void dispose() {
    super.dispose();
    lyricLineStreamSubscription.cancel();
    scrollController.dispose();
  }
}


/// 歌词来源徽标：方框「词」+ 大写来源（EMBEDDED / ONLINE）。
class _LyricSourceBadge extends StatelessWidget {
  const _LyricSourceBadge({required this.lyric});

  final Lyric lyric;

  String get _label {
    if (lyric is Lrc) {
      return (lyric as Lrc).source == LrcSource.local ? "EMBEDDED" : "ONLINE";
    }
    return "ONLINE";
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = scheme.onSecondaryContainer.withValues(alpha: 0.85);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 18.0,
          height: 18.0,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(4.0),
            border: Border.all(color: color, width: 1.2),
          ),
          child: Text(
            "词",
            style: TextStyle(
              color: color,
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              height: 1.0,
            ),
          ),
        ),
        const SizedBox(width: 6.0),
        Text(
          _label,
          style: TextStyle(
            color: color,
            fontSize: 11.0,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.1,
          ),
        ),
      ],
    );
  }
}
