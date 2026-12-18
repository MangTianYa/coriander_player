import 'dart:io';

import 'package:coriander_player/salt_ui.dart';
import 'package:flutter/material.dart';

/// SaltUI 风格设置项：左侧标题 + 12px 次要说明，右侧为操作控件。
///
/// 由外层 [SaltSection] 提供分组圆角卡片背景，本组件只负责行内容与最小高度。
class SettingsTile extends StatelessWidget {
  const SettingsTile({
    super.key,
    required this.description,
    required this.action,
    this.subtitle,
  });

  final String description;
  final String? subtitle;
  final Widget action;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final android = Platform.isAndroid;

    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: android ? 56.0 : 44.0),
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: android ? 12.0 : 10.0),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    description,
                    style: TextStyle(
                      color: scheme.onSurface,
                      fontSize: SaltTokens.bodySize,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  if (subtitle != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 2.0),
                      child: Text(
                        subtitle!,
                        style: TextStyle(
                          color: scheme.onSurfaceVariant,
                          fontSize: SaltTokens.subTextSize,
                          height: 1.35,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 12.0),
            action,
          ],
        ),
      ),
    );
  }
}
