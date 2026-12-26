import 'dart:io';

import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/background_provider.dart';
import 'package:coriander_player/mochi_ui.dart';
import 'package:coriander_player/page/uni_page.dart';
import 'package:coriander_player/page/uni_page_components.dart';
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

/// `ArtistDetailPage`, `AlbumDetailPage` 页面的主要组件（Mochi Material 3 Expressive）。
///
/// `P`: 第一内容；`S`: 第二内容（主要）；`T`: 第三内容
///
/// 例如：对于 `ArtistDetailPage` 来说，
/// `P` 是 `Artist` 类，`S` 是 `Audio` 类，`T` 是 `Album` 类
class UniDetailPage<P, S, T> extends StatefulWidget {
  const UniDetailPage({
    super.key,
    required this.pref,
    required this.primaryContent,
    required this.primaryPic,
    required this.backgroundPic,
    required this.picShape,
    required this.title,
    required this.subtitle,
    required this.secondaryContent,
    required this.secondaryContentBuilder,
    required this.tertiaryContentTitle,
    required this.tertiaryContent,
    required this.tertiaryContentBuilder,
    required this.enableShufflePlay,
    required this.enableSortMethod,
    required this.enableSortOrder,
    required this.enableSecondaryContentViewSwitch,
    this.sortMethods,
    this.multiSelectController,
    this.multiSelectViewActions,
  });

  final PagePreference pref;

  final P primaryContent;

  /// 用来展示内容图片，较高清
  final Future<ImageProvider?> primaryPic;

  /// 兼容旧参数（不再使用未裁剪的全局 sigma=100 模糊，统一遵循全局背景与模糊设置）
  final Future<ImageProvider?> backgroundPic;

  final PicShape picShape;

  final String title;
  final String subtitle;

  final List<S> secondaryContent;
  final ContentBuilder<S> secondaryContentBuilder;

  final String tertiaryContentTitle;
  final List<T> tertiaryContent;
  final ContentBuilder<T> tertiaryContentBuilder;

  final bool enableShufflePlay;
  final bool enableSortMethod;
  final bool enableSortOrder;
  final bool enableSecondaryContentViewSwitch;

  final List<SortMethodDesc<S>>? sortMethods;

  final MultiSelectController<S>? multiSelectController;
  final List<Widget>? multiSelectViewActions;

  @override
  State<UniDetailPage<P, S, T>> createState() => _UniDetailPageState<P, S, T>();
}

class _UniDetailPageState<P, S, T> extends State<UniDetailPage<P, S, T>> {
  late SortMethodDesc<S>? currSortMethod =
      widget.sortMethods?[widget.pref.sortMethod];
  late SortOrder currSortOrder = widget.pref.sortOrder;
  late ContentView currContentView = widget.pref.contentView;

  @override
  void initState() {
    super.initState();
    currSortMethod?.method(widget.secondaryContent, currSortOrder);
  }

  @override
  void didUpdateWidget(covariant UniDetailPage<P, S, T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    currSortMethod?.method(widget.secondaryContent, currSortOrder);
  }

  void setSortMethod(SortMethodDesc<S> sortMethod) {
    setState(() {
      currSortMethod = sortMethod;
      widget.pref.sortMethod = widget.sortMethods?.indexOf(sortMethod) ?? 0;
      currSortMethod?.method(widget.secondaryContent, currSortOrder);
    });
    AppPreference.instance.save();
  }

  void setSortOrder(SortOrder sortOrder) {
    setState(() {
      currSortOrder = sortOrder;
      widget.pref.sortOrder = sortOrder;
      currSortMethod?.method(widget.secondaryContent, currSortOrder);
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
    final scheme = Theme.of(context).colorScheme;

    final List<Widget> actions = [];
    if (widget.enableShufflePlay) {
      actions.add(ShufflePlay<S>(contentList: widget.secondaryContent));
    }
    if (widget.enableSortMethod) {
      actions.add(SortMethodComboBox<S>(
        sortMethods: widget.sortMethods!,
        contentList: widget.secondaryContent,
        currSortMethod: currSortMethod!,
        setSortMethod: setSortMethod,
      ));
    }
    if (widget.enableSortOrder) {
      actions.add(SortOrderSwitch<S>(
        sortOrder: currSortOrder,
        setSortOrder: setSortOrder,
      ));
    }
    if (widget.enableSecondaryContentViewSwitch) {
      actions.add(ContentViewSwitch<S>(
        contentView: currContentView,
        setContentView: setContentView,
      ));
    }

    return widget.multiSelectController == null
        ? result(null, actions, scheme)
        : ListenableBuilder(
            listenable: widget.multiSelectController!,
            builder: (context, _) => result(
              widget.multiSelectController!,
              actions,
              scheme,
            ),
          );
  }

  Widget result(
    MultiSelectController<S>? multiSelectController,
    List<Widget> actions,
    ColorScheme scheme,
  ) {
    final isAndroid = Platform.isAndroid;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return ListenableBuilder(
      listenable: BackgroundProvider.instance,
      builder: (context, _) => Material(
        color: backgroundAwareColor(scheme.surface),
        child: SafeArea(
          top: isAndroid,
          bottom: false,
          child: CustomScrollView(
            slivers: [
              if (isAndroid)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(16.0, 10.0, 16.0, 4.0),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: MochiBackButton(),
                    ),
                  ),
                ),

              // Mochi Hero 卡片头（无强制全屏模糊，完全遵循全局壁纸与模糊度设置）
              SliverToBoxAdapter(
                child: _UniDetailPageHeader(
                  pic: widget.primaryPic,
                  picShape: widget.picShape,
                  title: widget.title,
                  subtitle: widget.subtitle,
                  actions: actions,
                  multiSelectController: multiSelectController,
                  multiSelectViewActions: widget.multiSelectViewActions,
                ),
              ),

              const SliverToBoxAdapter(child: SizedBox(height: 8.0)),

              // 曲目列表
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 16.0),
                sliver: switch (currContentView) {
                  ContentView.list => SliverFixedExtentList.builder(
                      itemExtent: isAndroid
                          ? 70.0
                          : MochiTokens.twoLineItemHeight,
                      itemCount: widget.secondaryContent.length,
                      itemBuilder: (context, i) =>
                          widget.secondaryContentBuilder(
                        context,
                        widget.secondaryContent[i],
                        i,
                        multiSelectController,
                      ),
                    ),
                  ContentView.table => SliverGrid.builder(
                      gridDelegate: gridDelegate,
                      itemCount: widget.secondaryContent.length,
                      itemBuilder: (context, i) =>
                          widget.secondaryContentBuilder(
                        context,
                        widget.secondaryContent[i],
                        i,
                        multiSelectController,
                      ),
                    ),
                },
              ),

              // 关联内容（例如艺术家详情页中的专辑、专辑详情页中的艺术家）
              if (widget.tertiaryContent.isNotEmpty) ...[
                SliverToBoxAdapter(
                  child: MochiSectionHeader(
                    title: widget.tertiaryContentTitle,
                    padding: const EdgeInsets.fromLTRB(30.0, 18.0, 24.0, 6.0),
                  ),
                ),
                SliverToBoxAdapter(
                  child: MochiSection(
                    padding: EdgeInsets.zero,
                    showDividers: true,
                    children: [
                      for (int i = 0; i < widget.tertiaryContent.length; i++)
                        widget.tertiaryContentBuilder(
                          context,
                          widget.tertiaryContent[i],
                          i,
                          null,
                        ),
                    ],
                  ),
                ),
              ],

              SliverPadding(
                padding: EdgeInsets.only(
                  bottom: isAndroid ? 168.0 + bottomInset : 48.0,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

enum PicShape { oval, rrect }

class _UniDetailPageHeader extends StatelessWidget {
  const _UniDetailPageHeader({
    required this.pic,
    required this.picShape,
    required this.title,
    required this.subtitle,
    this.multiSelectController,
    required this.actions,
    this.multiSelectViewActions,
  });

  final Future<ImageProvider?> pic;
  final PicShape picShape;
  final String title;
  final String subtitle;
  final MultiSelectController? multiSelectController;
  final List<Widget> actions;
  final List<Widget>? multiSelectViewActions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final effectiveActions = multiSelectController == null
        ? actions
        : (multiSelectController!.enableMultiSelectView
            ? (multiSelectViewActions ?? actions)
            : actions);

    return MochiSection(
      radius: MochiTokens.cardCorner,
      padding: const EdgeInsets.all(20.0),
      margin: const EdgeInsets.fromLTRB(16.0, 10.0, 16.0, 4.0),
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 520.0;
            final coverSize = wide ? 148.0 : 96.0;
            final shape = picShape == PicShape.oval
                ? const CircleBorder()
                : MochiTokens.continuousShape(wide ? 22.0 : 18.0);

            final coverWidget = Container(
              width: coverSize,
              height: coverSize,
              decoration: ShapeDecoration(
                color: scheme.secondaryContainer,
                shape: shape,
                shadows: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.30 : 0.10),
                    blurRadius: 18.0,
                    offset: const Offset(0.0, 6.0),
                  ),
                ],
              ),
              clipBehavior: Clip.antiAlias,
              child: FutureBuilder<ImageProvider?>(
                future: pic,
                builder: (context, snapshot) {
                  final image = snapshot.data;
                  if (image == null) {
                    return Center(
                      child: Icon(
                        picShape == PicShape.oval
                            ? Symbols.artist
                            : Symbols.album,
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
                        picShape == PicShape.oval
                            ? Symbols.artist
                            : Symbols.album,
                        size: coverSize * 0.42,
                        color: scheme.onSecondaryContainer,
                      ),
                    ),
                  );
                },
              ),
            );

            final titleColumn = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: wide ? 24.0 : 20.0,
                    color: scheme.onSurface,
                    fontWeight: FontWeight.w700,
                    height: 1.2,
                  ),
                ),
                const SizedBox(height: 4.0),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    color: scheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            );

            final actionWrap = Wrap(
              spacing: 8.0,
              runSpacing: 8.0,
              children: effectiveActions,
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
                        titleColumn,
                        const SizedBox(height: 14.0),
                        actionWrap,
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
                    Expanded(child: titleColumn),
                  ],
                ),
                const SizedBox(height: 14.0),
                actionWrap,
              ],
            );
          },
        ),
      ],
    );
  }
}
