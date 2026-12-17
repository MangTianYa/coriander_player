import 'package:coriander_player/component/pixel_ui.dart';
import 'package:flutter/material.dart';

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
    final pixel = isPixelUi;
    final content = Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                description,
                style: pixel
                    ? TextStyle(
                        color: scheme.onSurface,
                        fontSize: 16.0,
                        fontWeight: FontWeight.w500,
                      )
                    : TextStyle(color: scheme.onSurface, fontSize: 18.0),
              ),
              if (subtitle != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2.0),
                  child: Text(
                    subtitle!,
                    style: TextStyle(
                      color: scheme.onSurfaceVariant,
                      fontSize: pixel ? 13.0 : 12.0,
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(width: 12.0),
        action,
      ],
    );

    if (!pixel) return content;

    // Pixel 风格：大圆角设置卡片
    return Material(
      color: scheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(24.0),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20.0, 16.0, 16.0, 16.0),
        child: content,
      ),
    );
  }
}
