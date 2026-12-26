import 'dart:io';

import 'package:coriander_player/mochi_ui.dart';
import 'package:flutter/material.dart';

/// Mochi Material 3 Expressive 设置项：可选 28dp 彩色图标块 + 标题/副标题 + 右侧控件。
class SettingsTile extends StatelessWidget {
  const SettingsTile({
    super.key,
    required this.description,
    required this.action,
    this.subtitle,
    this.leading,
  });

  final String description;
  final String? subtitle;
  final Widget action;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final android = Platform.isAndroid;

    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: android ? 56.0 : 48.0),
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: android ? 12.0 : 10.0),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            if (leading != null) ...[
              leading!,
              const SizedBox(width: 14.0),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    description,
                    style: TextStyle(
                      color: scheme.onSurface,
                      fontSize: MochiTokens.bodySize,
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
                          fontSize: MochiTokens.subTextSize,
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
