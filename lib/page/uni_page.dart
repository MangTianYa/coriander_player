import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/component/pixel_ui.dart';
import 'package:coriander_player/page/uni_page_components.dart';
import 'package:coriander_player/salt_ui.dart';
import 'package:coriander_player/page/page_scaffold.dart';
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

typedef ContentBuilder<T> = Widget Function(BuildContext context, T item,
    int index, MultiSelectController<T>? multiSelectController);

typedef SortMethod<T> = void Function(List<T> list, SortOrder order);

class SortMethodDesc<T> {
  IconData icon;
  String name;
  SortMethod<T> method;

  SortMethodDesc({
    required this.icon,
    required this.name,
    required this.method,
  });
}

enum SortOrder {
  ascending,
  decending;

  static SortOrder? fromString(String sortOrder) {
    for (var value in SortOrder.values) {
      if (value.name == sortOrder) return value;
    }
    return null;
  }
}

enum ContentView {
  list,
  table;

  static ContentView? fromString(String contentView) {
    for (var value in ContentView.values) {
      if (value.name == contentView) return value;
    }
    return null;
  }
}

final gridDelegate = SliverGridDelegateWithMaxCrossAxisExtent(
  maxCrossAxisExtent: 300,
  mainAxisExtent: SaltTokens.twoLineItemHeight,
  mainAxisSpacing: 8.0,
  crossAxisSpacing: 8.0,
);

class MultiSelectController<T> extends ChangeNotifier {
  final Set<T> selected = {};
  bool enableMultiSelectView = false;

  /// 当前页面上实际展示的条目。搜索过滤时为过滤后的结果，未过滤时为 `null`
  /// （此时应使用页面的完整列表）。由 [UniPage] 维护，供“全选”等操作使用。
  List<T>? visibleItems;

  void useMultiSelectView(bool multiSelectView) {
    enableMultiSelectView = multiSelectView;
    notifyListeners();
  }

  void select(T item) {
    selected.add(item);
    notifyListeners();
  }

  void unselect(T item) {
    selected.remove(item);
    notifyListeners();
  }

  void clear() {
    selected.clear();
    notifyListeners();
  }

  void selectAll(Iterable<T> items) {
    selected.addAll(items);
    notifyListeners();
  }
}

/// `AudiosPage`, `ArtistsPage`, `AlbumsPage`, `FoldersPage`, `FolderDetailPage` 页面的主要组件，
/// 提供随机播放以及更改排序方式、排序顺序、内容视图的支持。
///
/// `enableShufflePlay` 只能在 `T` 是 `Audio` 时为 `ture`
///
/// `enableSortMethod` 为 `true` 时，`sortMethods` 不可为空且必须包含一个 `SortMethodDesc`
///
/// `defaultContentView` 表示默认的内容视图。如果设置为 `ContentView.list`，就以单行列表视图展示内容；
/// 如果是 `ContentView.table`，就以最大 300 * 64 的子组件以 8 为间距组成的表格展示内容。
///
/// `multiSelectController` 可以使页面进入多选状态。如果它不为空，则 `multiSelectViewActions` 也不可为空
///
/// `enableSearch` 为 `true` 且提供了 `searchPredicate` 时，操作栏会显示搜索按钮；
/// 点击后操作栏变为搜索框，列表按 `searchPredicate` 实时过滤。
class UniPage<T> extends StatefulWidget {
  const UniPage({
    super.key,
    required this.pref,
    required this.title,
    this.subtitle,
    required this.contentList,
    required this.contentBuilder,
    this.primaryAction,
    required this.enableShufflePlay,
    required this.enableSortMethod,
    required this.enableSortOrder,
    required this.enableContentViewSwitch,
    this.enableSearch = false,
    this.searchHintText = "搜索",
    this.searchPredicate,
    this.searchResultSubtitle,
    this.onRefresh,
    this.refreshing = false,
    this.sortMethods,
    this.locateTo,
    this.multiSelectController,
    this.multiSelectViewActions,
    this.header,
    this.floatingActionButton,
    this.emptyState,
  });

  final PagePreference pref;

  final String title;
  final String? subtitle;

  final List<T> contentList;
  final ContentBuilder<T> contentBuilder;

  final Widget? primaryAction;

  final bool enableShufflePlay;
  final bool enableSortMethod;
  final bool enableSortOrder;
  final bool enableContentViewSwitch;

  /// 是否在操作栏提供搜索功能，需要同时提供 [searchPredicate]
  final bool enableSearch;

  /// 搜索框的提示文本，同时用作搜索按钮的 tooltip
  final String searchHintText;

  /// 判断 [item] 是否匹配搜索词；[query] 已去除首尾空白并转为小写
  final bool Function(T item, String query)? searchPredicate;

  /// 搜索时展示的副标题，参数依次为匹配数量和总数量；为空时显示 "匹配数量 / 总数量"
  final String Function(int matched, int total)? searchResultSubtitle;

  /// 提供时在操作栏显示刷新按钮，点击重新读取音乐文件并刷新列表。
  final Future<void> Function()? onRefresh;

  /// 刷新进行中（按钮显示进度并禁用点击）。
  final bool refreshing;

  final List<SortMethodDesc<T>>? sortMethods;

  final T? locateTo;

  final MultiSelectController<T>? multiSelectController;
  final List<Widget>? multiSelectViewActions;

  /// Pixel 风格下显示在列表顶部的组件（如 At a Glance 速览微件）。
  /// 仅 Android 端且高度足够时显示，非 Android 端忽略。
  final Widget? header;

  /// Pixel 风格下的悬浮操作按钮（FAB）。仅 Android 端显示。
  final Widget? floatingActionButton;

  /// 列表本身为空（未进行搜索过滤）时显示的空状态组件；为空时保持空白。
  final Widget? emptyState;

  @override
  State<UniPage<T>> createState() => _UniPageState<T>();
}

class _UniPageState<T> extends State<UniPage<T>> {
  late SortMethodDesc<T>? currSortMethod =
      widget.sortMethods?[widget.pref.sortMethod];
  late SortOrder currSortOrder = widget.pref.sortOrder;
  late ContentView currContentView = widget.pref.contentView;
  late ScrollController scrollController = ScrollController();

  final TextEditingController searchController = TextEditingController();
  final FocusNode searchFocusNode = FocusNode();
  bool searching = false;
  String searchQuery = "";

  bool get searchEnabled =>
      widget.enableSearch && widget.searchPredicate != null;

  @override
  void initState() {
    super.initState();
    currSortMethod?.method(widget.contentList, currSortOrder);
    if (widget.locateTo == null) return;

    int targetAt = widget.contentList.indexOf(widget.locateTo as T);
    if (targetAt < 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !scrollController.hasClients) return;
      final maxExtent = scrollController.position.maxScrollExtent;
      if (currContentView == ContentView.list) {
        scrollController.jumpTo((targetAt * 64.0).clamp(0.0, maxExtent));
      } else {
        final renderObject = context.findRenderObject();
        if (renderObject is RenderBox) {
          final width = (renderObject.size.width - 32.0).clamp(1.0, double.infinity);
          final crossAxisCount = (width / 300.0).ceil().clamp(1, 100);
          final offset = ((targetAt ~/ crossAxisCount) * (64.0 + 8.0))
              .clamp(0.0, maxExtent)
              .toDouble();
          scrollController.jumpTo(offset);
        }
      }
    });
  }

  @override
  void didUpdateWidget(covariant UniPage<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    currSortMethod?.method(widget.contentList, currSortOrder);
  }

  @override
  void dispose() {
    scrollController.dispose();
    searchController.dispose();
    searchFocusNode.dispose();
    super.dispose();
  }

  void startSearch() {
    setState(() {
      searching = true;
    });
  }

  void exitSearch() {
    searchController.clear();
    searchFocusNode.unfocus();
    setState(() {
      searching = false;
      searchQuery = "";
    });
  }

  void updateSearchQuery(String query) {
    setState(() {
      searchQuery = query.trim().toLowerCase();
    });
    if (scrollController.hasClients) {
      scrollController.jumpTo(0);
    }
  }

  /// 处于搜索过滤状态时，返回匹配项在 [UniPage.contentList] 中的原始下标；
  /// 未过滤时返回 `null`，列表直接按 [UniPage.contentList] 渲染。
  ///
  /// 保留原始下标是为了让列表项仍能拿到正确的 audioIndex 与播放列表。
  List<int>? get _filteredIndices {
    final predicate = widget.searchPredicate;
    if (!searching || searchQuery.isEmpty || predicate == null) return null;
    return [
      for (int i = 0; i < widget.contentList.length; ++i)
        if (predicate(widget.contentList[i], searchQuery)) i,
    ];
  }

  void setSortMethod(SortMethodDesc<T> sortMethod) {
    setState(() {
      currSortMethod = sortMethod;
      widget.pref.sortMethod = widget.sortMethods?.indexOf(sortMethod) ?? 0;
      currSortMethod?.method(widget.contentList, currSortOrder);
    });
    AppPreference.instance.save();
  }

  void setSortOrder(SortOrder sortOrder) {
    setState(() {
      currSortOrder = sortOrder;
      widget.pref.sortOrder = sortOrder;
      currSortMethod?.method(widget.contentList, currSortOrder);
    });
    AppPreference.instance.save();
  }

  void setContentView(ContentView contentView) {
    setState(() {
      currContentView = contentView;
      widget.pref.contentView = contentView;
    });
    AppPreference.instance.save();
  }

  @override
  Widget build(BuildContext context) {
    final List<Widget> actions = [];
    if (widget.primaryAction != null) {
      actions.add(widget.primaryAction!);
    }
    if (widget.enableShufflePlay) {
      actions.add(ShufflePlay<T>(contentList: widget.contentList));
    }
    if (searchEnabled) {
      actions.add(IconButton.filledTonal(
        tooltip: widget.searchHintText,
        onPressed: startSearch,
        icon: const Icon(Symbols.search),
      ));
    }
    if (widget.onRefresh != null) {
      actions.add(IconButton.filledTonal(
        tooltip: "刷新音乐库",
        onPressed: widget.refreshing ? null : () => widget.onRefresh!(),
        icon: widget.refreshing
            ? const SizedBox(
                width: 18.0,
                height: 18.0,
                child: CircularProgressIndicator(strokeWidth: 2.0),
              )
            : const Icon(Symbols.refresh),
      ));
    }
    if (widget.enableSortMethod) {
      actions.add(SortMethodComboBox<T>(
        sortMethods: widget.sortMethods!,
        contentList: widget.contentList,
        currSortMethod: currSortMethod!,
        setSortMethod: setSortMethod,
      ));
    }
    if (widget.enableSortOrder) {
      actions.add(SortOrderSwitch<T>(
        sortOrder: currSortOrder,
        setSortOrder: setSortOrder,
      ));
    }
    if (widget.enableContentViewSwitch) {
      actions.add(ContentViewSwitch<T>(
        contentView: currContentView,
        setContentView: setContentView,
      ));
    }

    if (searching) {
      actions
        ..clear()
        ..add(UniPageSearchBar(
          controller: searchController,
          focusNode: searchFocusNode,
          hintText: widget.searchHintText,
          onChanged: updateSearchQuery,
          onClose: exitSearch,
        ));
    }

    final indices = _filteredIndices;
    if (widget.multiSelectController != null) {
      widget.multiSelectController!.visibleItems = indices == null
          ? null
          : [for (final i in indices) widget.contentList[i]];
    }

    String? subtitle = widget.subtitle;
    if (indices != null) {
      final total = widget.contentList.length;
      subtitle = widget.searchResultSubtitle?.call(indices.length, total) ??
          "${indices.length} / $total";
    }

    return widget.multiSelectController == null
        ? result(null, actions, indices, subtitle)
        : ListenableBuilder(
            listenable: widget.multiSelectController!,
            builder: (context, _) => result(
              widget.multiSelectController!,
              actions,
              indices,
              subtitle,
            ),
          );
  }

  Widget result(
    MultiSelectController<T>? multiSelectController,
    List<Widget> actions,
    List<int>? indices,
    String? subtitle,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final searchEmpty = indices != null && indices.isEmpty;
    final listEmpty =
        indices == null && widget.contentList.isEmpty && widget.emptyState != null;
    final showEmptyState = searchEmpty || listEmpty;
    final itemCount = indices?.length ?? widget.contentList.length;
    final pixel = isPixelUi;
    final multiSelecting =
        multiSelectController?.enableMultiSelectView ?? false;
    // 横屏（高度较小）时不显示顶部速览卡片，避免挤压列表
    final showHeader = pixel &&
        widget.header != null &&
        MediaQuery.sizeOf(context).height >= 520.0 &&
        !multiSelecting;
    final showFab =
        pixel && widget.floatingActionButton != null && !multiSelecting;

    final Widget listBody = showEmptyState
        ? (searchEmpty
            ? Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Symbols.search,
                      size: 48.0,
                      color: scheme.onSurfaceVariant,
                    ),
                    const SizedBox(height: 8.0),
                    Text(
                      "没有找到匹配的内容",
                      style: TextStyle(color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              )
            : widget.emptyState!)
        : switch (currContentView) {
            ContentView.list => ListView.builder(
                controller: scrollController,
                padding: EdgeInsets.only(bottom: showFab ? 112.0 : 96.0),
                itemCount: itemCount,
                itemExtent: SaltTokens.twoLineItemHeight,
                itemBuilder: (context, i) {
                  final index = indices?[i] ?? i;
                  return widget.contentBuilder(
                    context,
                    widget.contentList[index],
                    index,
                    multiSelectController,
                  );
                },
              ),
            ContentView.table => GridView.builder(
                controller: scrollController,
                padding: EdgeInsets.only(bottom: showFab ? 112.0 : 96.0),
                gridDelegate: gridDelegate,
                itemCount: itemCount,
                itemBuilder: (context, i) {
                  final index = indices?[i] ?? i;
                  return widget.contentBuilder(
                    context,
                    widget.contentList[index],
                    index,
                    multiSelectController,
                  );
                },
              ),
          };

    return PageScaffold(
      title: widget.title,
      subtitle: subtitle,
      actions: multiSelectController == null
          ? actions
          : multiSelectController.enableMultiSelectView
              ? widget.multiSelectViewActions!
              : actions,
      body: Material(
        type: MaterialType.transparency,
        child: Stack(
          children: [
            Column(
              children: [
                if (showHeader)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12.0),
                    child: widget.header!,
                  ),
                Expanded(
                  // 列表 / 表格视图切换动画：淡入并轻微上移
                  child: TweenAnimationBuilder<double>(
                    key: ValueKey(currContentView),
                    tween: Tween(begin: 0.0, end: 1.0),
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOut,
                    builder: (context, value, child) => Opacity(
                      opacity: value,
                      child: Transform.translate(
                        offset: Offset(0.0, (1.0 - value) * 10.0),
                        child: child,
                      ),
                    ),
                    child: listBody,
                  ),
                ),
              ],
            ),
            if (showFab)
              Positioned(
                right: 0.0,
                bottom: 8.0,
                child: widget.floatingActionButton!,
              ),
          ],
        ),
      ),
    );
  }
}
