import 'dart:io';

import 'package:coriander_player/background_provider.dart';
import 'package:coriander_player/component/responsive_builder.dart';
import 'package:coriander_player/salt_ui.dart';
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

/// title, actions, body
///
/// 提供基本的响应式布局：
///
/// 小屏幕时，折叠第一个组件以外的其他组件。后两个放在同一行；
/// 若 action 总数大于 3，把第二个起倒数第三个为止的组件相继放在下面。
class PageScaffold extends StatelessWidget {
  const PageScaffold({
    super.key,
    required this.title,
    this.subtitle,
    required this.actions,
    required this.body,
  });

  final String title;
  final String? subtitle;
  final List<Widget> actions;
  final Widget body;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return ResponsiveBuilder(builder: (context, screenType) {
      List<Widget> rowChildren;

      if (actions.isEmpty) {
        rowChildren =
            subtitle == null ? [onlyTitle(scheme)] : [withSubtitle(scheme)];
      } else {
        switch (screenType) {
          case ScreenType.small:
            {
              // 小屏幕直接展示前两个操作（如搜索 + 刷新），其余折叠进「更多」菜单
              final directCount = actions.length >= 2 ? 2 : 1;
              final direct = actions.sublist(0, directCount);
              final folded = actions.sublist(directCount);

              final foldedColumn = <Widget>[];
              if (folded.length >= 2) {
                final row = <Widget>[];
                for (int i = folded.length - 1, count = 0;
                    i >= 0 && count < 2;
                    --i, ++count) {
                  if (count == 1) row.add(const SizedBox(width: 8.0));
                  row.add(folded[i]);
                }
                foldedColumn.add(Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: row,
                ));
                for (var i = folded.length - 3; i >= 0; --i) {
                  foldedColumn.add(folded[i]);
                }
              } else {
                foldedColumn.addAll(folded);
              }

              final menuStyle = MenuStyle(
                shape: WidgetStatePropertyAll(
                  RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                  ),
                ),
              );

              rowChildren = [
                subtitle == null ? onlyTitle(scheme) : withSubtitle(scheme),
                const SizedBox(width: 12.0),
                for (int i = 0; i < direct.length; ++i) ...[
                  if (i > 0) const SizedBox(width: 4.0),
                  direct[i],
                ],
                if (foldedColumn.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(left: 8.0),
                    child: MenuAnchor(
                      style: menuStyle,
                      menuChildren: foldedColumn,
                      builder: (_, controller, __) => IconButton.filledTonal(
                        tooltip: "更多",
                        onPressed: () {
                          controller.isOpen
                              ? controller.close()
                              : controller.open();
                        },
                        icon: const Icon(Symbols.more_vert),
                      ),
                    ),
                  ),
              ];
              break;
            }
          case ScreenType.medium:
          case ScreenType.large:
            {
              final maxActionsWidth =
                  (MediaQuery.sizeOf(context).width * 0.65).clamp(240.0, 960.0);
              rowChildren = [
                subtitle == null ? onlyTitle(scheme) : withSubtitle(scheme),
                const SizedBox(width: 16.0),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxActionsWidth),
                  child: Wrap(
                    spacing: 8.0,
                    runSpacing: 8.0,
                    alignment: WrapAlignment.end,
                    children: actions,
                  ),
                ),
              ];
            }
        }
      }

      if (Platform.isAndroid) {
        // 安卓端：页面标题左侧显示圆形菜单按钮，用于打开 Salt Player 风格抽屉
        rowChildren.insert(0, const _DrawerMenuButton());
        rowChildren.insert(1, const SizedBox(width: 8.0));
      }

      return ListenableBuilder(
        listenable: BackgroundProvider.instance,
        builder: (context, _) => ColoredBox(
          color: backgroundAwareColor(scheme.surface),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: 16.0,
              vertical: 4.0,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8.0, 12.0, 8.0, 8.0),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: rowChildren,
                  ),
                ),
                Expanded(child: body),
              ],
            ),
          ),
        ),
      );
    });
  }

  Expanded onlyTitle(ColorScheme scheme) {
    return Expanded(
      child: Text(
        title,
        style: TextStyle(
          fontSize: SaltTokens.titleSize,
          color: scheme.onSurface,
          fontWeight: FontWeight.w600,
        ),
        overflow: TextOverflow.ellipsis,
      ),
    );
  }

  Expanded withSubtitle(ColorScheme scheme) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: SaltTokens.titleSize,
              color: scheme.onSurface,
              fontWeight: FontWeight.w600,
            ),
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 2.0),
          Text(
            subtitle!,
            style: TextStyle(
              fontSize: SaltTokens.subTextSize,
              color: scheme.onSurfaceVariant,
            ),
            overflow: TextOverflow.ellipsis,
          )
        ],
      ),
    );
  }
}

class _DrawerMenuButton extends StatelessWidget {
  const _DrawerMenuButton();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHigh,
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          final scaffold = Scaffold.maybeOf(context);
          if (scaffold != null && scaffold.hasDrawer) scaffold.openDrawer();
        },
        child: SizedBox(
          width: 42.0,
          height: 42.0,
          child: Icon(
            Symbols.menu,
            size: 22.0,
            color: scheme.onSurface,
          ),
        ),
      ),
    );
  }
}
