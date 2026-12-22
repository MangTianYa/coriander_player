import 'package:coriander_player/hotkeys_helper.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/playlist.dart';
import 'package:coriander_player/page/uni_page.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/salt_ui.dart';
import 'package:coriander_player/utils.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

class ShufflePlay<T> extends StatelessWidget {
  final List<T> contentList;
  const ShufflePlay({super.key, required this.contentList});

  @override
  Widget build(BuildContext context) {
    return FilledButton.icon(
      onPressed: () => PlayService.instance.playbackService.shuffleAndPlay(
        contentList as List<Audio>,
      ),
      icon: const Icon(Symbols.shuffle),
      label: const Text("随机播放"),
      style: const ButtonStyle(
        fixedSize: WidgetStatePropertyAll(Size.fromHeight(40)),
      ),
    );
  }
}

class SortMethodComboBox<T> extends StatelessWidget {
  final List<T> contentList;
  final List<SortMethodDesc<T>> sortMethods;
  final SortMethodDesc<T> currSortMethod;
  final void Function(SortMethodDesc<T> sortMethod) setSortMethod;
  const SortMethodComboBox({
    super.key,
    required this.sortMethods,
    required this.contentList,
    required this.currSortMethod,
    required this.setSortMethod,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return MenuAnchor(
      style: MenuStyle(
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(SaltTokens.radiusMedium),
          ),
        ),
      ),
      menuChildren: List.generate(
        sortMethods.length,
        (i) => MenuItemButton(
          style: const ButtonStyle(
            padding: WidgetStatePropertyAll(EdgeInsets.all(12)),
          ),
          leadingIcon: Icon(sortMethods[i].icon),
          child: Text(sortMethods[i].name),
          onPressed: () => setSortMethod(sortMethods[i]),
        ),
      ),
      builder: (context, menuController, _) {
        final borderRadius =
            BorderRadius.circular(SaltTokens.radiusMedium);

        return SizedBox(
          height: 40.0,
          child: Material(
            shape: RoundedRectangleBorder(
              borderRadius: borderRadius,
              side: BorderSide(color: scheme.outlineVariant),
            ),
            color: scheme.surfaceContainerHigh,
            child: InkWell(
              hoverColor: scheme.primary.withValues(alpha: 0.08),
              borderRadius: borderRadius,
              onTap: () {
                if (menuController.isOpen) {
                  menuController.close();
                } else {
                  menuController.open();
                }
              },
              child: Padding(
                padding: const EdgeInsets.only(left: 16.0, right: 12.0),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Symbols.sort,
                      size: 20,
                      color: scheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 4.0),
                    Text(
                      currSortMethod.name,
                      style: TextStyle(
                        color: scheme.onSurface,
                        fontSize: SaltTokens.bodySize - 1,
                      ),
                    ),
                    const SizedBox(width: 4.0),
                    Icon(
                      Symbols.arrow_drop_down,
                      size: 20,
                      color: scheme.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class SortOrderSwitch<T> extends StatelessWidget {
  final SortOrder sortOrder;
  final void Function(SortOrder order) setSortOrder;
  const SortOrderSwitch(
      {super.key, required this.sortOrder, required this.setSortOrder});

  @override
  Widget build(BuildContext context) {
    var isAscending = sortOrder == SortOrder.ascending;
    return IconButton.filledTonal(
      tooltip: "切换排序顺序；现在：${isAscending ? "升序" : "降序"}",
      onPressed: () => setSortOrder(
        isAscending ? SortOrder.decending : SortOrder.ascending,
      ),
      icon: Icon(isAscending ? Symbols.arrow_upward : Symbols.arrow_downward),
    );
  }
}

class ContentViewSwitch<T> extends StatelessWidget {
  final ContentView contentView;
  final void Function(ContentView contentView) setContentView;
  const ContentViewSwitch(
      {super.key, required this.contentView, required this.setContentView});

  @override
  Widget build(BuildContext context) {
    var isListView = contentView == ContentView.list;
    return IconButton.filledTonal(
      tooltip: "切换页面视图；现在：${isListView ? "列表" : "表格"}",
      onPressed: () => setContentView(
        isListView ? ContentView.table : ContentView.list,
      ),
      icon: Icon(isListView ? Symbols.list : Symbols.table),
    );
  }
}

class AddAllToPlaylist extends StatelessWidget {
  const AddAllToPlaylist({super.key, required this.multiSelectController});

  final MultiSelectController<Audio> multiSelectController;

  @override
  Widget build(BuildContext context) {
    return MenuAnchor(
      style: MenuStyle(
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(SaltTokens.radiusMedium),
          ),
        ),
      ),
      menuChildren: List.generate(
        PLAYLISTS.length,
        (i) => MenuItemButton(
          style: const ButtonStyle(
            padding: WidgetStatePropertyAll(
              EdgeInsets.symmetric(horizontal: 20),
            ),
          ),
          onPressed: () {
            var addedCount = 0;
            for (var item in multiSelectController.selected) {
              if (!PLAYLISTS[i].audios.containsKey(item.path)) {
                PLAYLISTS[i].audios[item.path] = item;
                addedCount++;
              }
            }
            if (addedCount > 0) {
              savePlaylists();
              showTextOnSnackBar(
                "成功将$addedCount首添加到歌单“${PLAYLISTS[i].name}”",
              );
            } else {
              showTextOnSnackBar("所选歌曲均已存在于歌单“${PLAYLISTS[i].name}”");
            }
            multiSelectController.clear();
            multiSelectController.useMultiSelectView(false);
          },
          child: Text(PLAYLISTS[i].name),
        ),
      ),
      builder: (context, controller, _) => FilledButton.icon(
        onPressed: () {
          if (controller.isOpen) {
            controller.close();
          } else {
            controller.open();
          }
        },
        icon: const Icon(Symbols.add),
        label: const Text("添加到歌单"),
        style: const ButtonStyle(
          fixedSize: WidgetStatePropertyAll(Size.fromHeight(40)),
        ),
      ),
    );
  }
}

class MultiSelectSelectOrClearAll<T> extends StatelessWidget {
  final MultiSelectController<T> multiSelectController;
  final List<T> contentList;

  const MultiSelectSelectOrClearAll(
      {super.key,
      required this.multiSelectController,
      required this.contentList});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: multiSelectController,
      builder: (context, _) => IconButton.filledTonal(
        tooltip: multiSelectController.selected.isEmpty ? "全选" : "取消全选",
        onPressed: () {
          if (multiSelectController.selected.isEmpty) {
            // 搜索过滤时只全选当前可见的条目，而不是被过滤掉的隐藏条目
            multiSelectController.selectAll(
              multiSelectController.visibleItems ?? contentList,
            );
          } else {
            multiSelectController.clear();
          }
        },
        icon: Icon(
          multiSelectController.selected.isEmpty
              ? Symbols.select_all
              : Symbols.clear_all,
        ),
      ),
    );
  }
}

class MultiSelectExit<T> extends StatelessWidget {
  final MultiSelectController<T> multiSelectController;

  const MultiSelectExit({super.key, required this.multiSelectController});

  @override
  Widget build(BuildContext context) {
    return IconButton.filledTonal(
      tooltip: "退出多选视图",
      onPressed: () {
        multiSelectController.useMultiSelectView(false);
        multiSelectController.clear();
      },
      icon: const Icon(Symbols.cancel),
    );
  }
}

/// [UniPage] 操作栏中的搜索栏：胶囊形输入框 + 退出搜索按钮。
///
/// 输入框聚焦时会暂停全局快捷键（空格、Esc 等），避免输入时误触播放控制。
class UniPageSearchBar extends StatefulWidget {
  const UniPageSearchBar({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.hintText,
    required this.onChanged,
    required this.onClose,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String hintText;
  final ValueChanged<String> onChanged;
  final VoidCallback onClose;

  @override
  State<UniPageSearchBar> createState() => _UniPageSearchBarState();
}

class _UniPageSearchBarState extends State<UniPageSearchBar> {
  bool _hasText = false;
  bool _hotkeysPaused = false;

  @override
  void initState() {
    super.initState();
    _hasText = widget.controller.text.isNotEmpty;
    widget.controller.addListener(_handleControllerChanged);
  }

  @override
  void didUpdateWidget(covariant UniPageSearchBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_handleControllerChanged);
      widget.controller.addListener(_handleControllerChanged);
      _hasText = widget.controller.text.isNotEmpty;
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_handleControllerChanged);
    // 输入框仍持有焦点时组件被销毁（例如窗口跨断点缩放导致页面重建），
    // 此时 Focus 不会回调 onFocusChange，需要主动恢复全局快捷键。
    if (_hotkeysPaused) HotkeysHelper.resumeHotKeys();
    super.dispose();
  }

  void _handleControllerChanged() {
    final hasText = widget.controller.text.isNotEmpty;
    if (hasText != _hasText) {
      setState(() {
        _hasText = hasText;
      });
    }
  }

  void _handleFocusChange(bool focused) {
    _hotkeysPaused = focused;
    HotkeysHelper.onFocusChanges(focused);
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final focusNode = widget.focusNode;
    final hintText = widget.hintText;
    final onChanged = widget.onChanged;
    final onClose = widget.onClose;

    final scheme = Theme.of(context).colorScheme;
    final borderRadius = BorderRadius.circular(SaltTokens.radiusMedium);
    final foreground = scheme.onSurface;
    // 小屏时适当收窄输入框，给标题留出空间
    final fieldWidth =
        (MediaQuery.sizeOf(context).width * 0.42).clamp(140.0, 240.0).toDouble();

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: fieldWidth,
          height: 40.0,
          child: Focus(
            onFocusChange: _handleFocusChange,
            child: CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.escape): onClose,
              },
              child: TextField(
                controller: controller,
                focusNode: focusNode,
                autofocus: true,
                onChanged: onChanged,
                textAlignVertical: TextAlignVertical.center,
                cursorColor: scheme.primary,
                style: TextStyle(color: foreground, fontSize: 14.0),
                decoration: InputDecoration(
                  isDense: true,
                  filled: true,
                  fillColor: scheme.surfaceContainerHigh,
                  hintText: hintText,
                  hintStyle: TextStyle(
                    color: scheme.onSurfaceVariant,
                    fontSize: 14.0,
                  ),
                  prefixIcon: Icon(
                    Symbols.search,
                    size: 20.0,
                    color: foreground,
                  ),
                  prefixIconConstraints: const BoxConstraints(
                    minWidth: 40.0,
                    minHeight: 40.0,
                  ),
                  suffixIcon: _hasText
                      ? Tooltip(
                          message: "清除",
                          child: Semantics(
                            button: true,
                            label: "清除",
                            child: Material(
                              type: MaterialType.transparency,
                              child: InkWell(
                                customBorder: const CircleBorder(),
                                onTap: () {
                                  controller.clear();
                                  onChanged("");
                                },
                                child: SizedBox(
                                  width: 32.0,
                                  height: 32.0,
                                  child: Icon(
                                    Symbols.close,
                                    size: 18.0,
                                    color: foreground,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        )
                      : null,
                  suffixIconConstraints: _hasText
                      ? const BoxConstraints(
                          minWidth: 36.0,
                          minHeight: 36.0,
                          maxWidth: 36.0,
                          maxHeight: 36.0,
                        )
                      : null,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 4.0),
                  border: OutlineInputBorder(
                    borderRadius: borderRadius,
                    borderSide: BorderSide.none,
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: borderRadius,
                    borderSide: BorderSide.none,
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: borderRadius,
                    borderSide: BorderSide(color: scheme.primary, width: 1.5),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8.0),
        IconButton.filledTonal(
          tooltip: "退出搜索",
          onPressed: onClose,
          icon: const Icon(Symbols.close),
        ),
      ],
    );
  }
}
