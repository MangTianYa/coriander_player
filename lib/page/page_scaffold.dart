import 'dart:io';

import 'package:coriander_player/app_paths.dart' as app_paths;
import 'package:coriander_player/background_provider.dart';
import 'package:coriander_player/component/responsive_builder.dart';
import 'package:coriander_player/mochi_ui.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';

/// Mochi Material 3 Expressive 通用页面骨架：
/// 顶部大标题 + 副标题 + 胶囊操作按钮区 + 主体内容区。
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
    final canPop = Navigator.maybeOf(context)?.canPop() ?? false;
    final currentPath = GoRouter.maybeOf(context)
            ?.routerDelegate
            .currentConfiguration
            .uri
            .path ??
        '';
    const hubSubPaths = {
      app_paths.ARTISTS_PAGE,
      app_paths.FOLDERS_PAGE,
      app_paths.JELLYFIN_PAGE,
      app_paths.HIDDEN_AUDIOS_PAGE,
    };
    final isHubSubPage = hubSubPaths.contains(currentPath);
    final showAndroidBack = Platform.isAndroid && (canPop || isHubSubPage);

    return ResponsiveBuilder(builder: (context, screenType) {
      List<Widget> rowChildren;

      if (actions.isEmpty) {
        rowChildren =
            subtitle == null ? [_onlyTitle(scheme)] : [_withSubtitle(scheme)];
      } else {
        switch (screenType) {
          case ScreenType.small:
            {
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

              rowChildren = [
                subtitle == null ? _onlyTitle(scheme) : _withSubtitle(scheme),
                const SizedBox(width: 12.0),
                for (int i = 0; i < direct.length; ++i) ...[
                  if (i > 0) const SizedBox(width: 6.0),
                  direct[i],
                ],
                if (foldedColumn.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(left: 6.0),
                    child: MenuAnchor(
                      menuChildren: foldedColumn,
                      builder: (_, controller, __) => MochiIconButton(
                        tooltip: "更多",
                        icon: Symbols.more_vert,
                        size: 40.0,
                        iconSize: 20.0,
                        onPressed: () {
                          controller.isOpen
                              ? controller.close()
                              : controller.open();
                        },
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
                subtitle == null ? _onlyTitle(scheme) : _withSubtitle(scheme),
                const SizedBox(width: 16.0),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxActionsWidth),
                  child: Wrap(
                    spacing: 8.0,
                    runSpacing: 8.0,
                    alignment: WrapAlignment.end,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: actions,
                  ),
                ),
              ];
            }
        }
      }

      if (showAndroidBack) {
        rowChildren = [
          MochiBackButton(
            onTap: () {
              final nav = Navigator.maybeOf(context);
              if (nav != null && nav.canPop()) {
                nav.pop();
              } else {
                context.go(app_paths.AUDIOS_PAGE);
              }
            },
          ),
          const SizedBox(width: 12.0),
          ...rowChildren,
        ];
      }

      return ListenableBuilder(
        listenable: BackgroundProvider.instance,
        builder: (context, _) => ColoredBox(
          color: backgroundAwareColor(scheme.surface),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: Platform.isAndroid ? 16.0 : 12.0,
              vertical: 4.0,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    4.0,
                    Platform.isAndroid ? 14.0 : 12.0,
                    4.0,
                    10.0,
                  ),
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

  Expanded _onlyTitle(ColorScheme scheme) {
    return Expanded(
      child: Text(
        title,
        style: TextStyle(
          fontSize: MochiTokens.titleSize,
          color: scheme.onSurface,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.3,
        ),
        overflow: TextOverflow.ellipsis,
      ),
    );
  }

  Expanded _withSubtitle(ColorScheme scheme) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: MochiTokens.titleSize,
              color: scheme.onSurface,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.3,
            ),
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 2.0),
          Text(
            subtitle!,
            style: TextStyle(
              fontSize: MochiTokens.subTextSize,
              color: scheme.onSurfaceVariant,
              fontWeight: FontWeight.w500,
            ),
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}
