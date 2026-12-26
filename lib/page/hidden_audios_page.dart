import 'dart:io';

import 'package:coriander_player/app_paths.dart' as app_paths;
import 'package:coriander_player/background_provider.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/library_refresh.dart'
    show libraryRefreshTick;
import 'package:coriander_player/mochi_ui.dart';
import 'package:coriander_player/utils.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';

/// 「已隐藏音乐」页面：列出所有被隐藏的歌曲，可逐首取消隐藏。
class HiddenAudiosPage extends StatelessWidget {
  const HiddenAudiosPage({super.key});

  Future<void> _unhide(BuildContext context, Audio audio) async {
    await AudioLibrary.instance.unhideAudio(audio);
    libraryRefreshTick.value++;
    showTextOnSnackBar("已取消隐藏“${audio.title}”");
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: BackgroundProvider.instance,
      builder: (context, _) => ValueListenableBuilder<int>(
        valueListenable: libraryRefreshTick,
        builder: (context, _, __) {
          final hidden = List<Audio>.from(AudioLibrary.instance.hiddenAudios);
          return ColoredBox(
            color: backgroundAwareColor(scheme.surface),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16.0, 8.0, 16.0, 4.0),
                  child: Row(
                    children: [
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
                      Expanded(
                        child: Text(
                          "已隐藏音乐",
                          style: TextStyle(
                            color: scheme.onSurface,
                            fontSize: 22.0,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (hidden.isNotEmpty)
                        Text(
                          "${hidden.length} 首",
                          style: TextStyle(
                            color: scheme.onSurfaceVariant,
                            fontSize: 13.0,
                          ),
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: hidden.isEmpty
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Symbols.visibility_off,
                                size: 48.0,
                                color: scheme.onSurfaceVariant
                                    .withValues(alpha: 0.6),
                              ),
                              const SizedBox(height: 12.0),
                              Text(
                                "暂无已隐藏的音乐",
                                style: TextStyle(
                                  color: scheme.onSurfaceVariant,
                                  fontSize: 15.0,
                                ),
                              ),
                            ],
                          ),
                        )
                      : ListView.separated(
                          padding: EdgeInsets.fromLTRB(
                            16.0,
                            8.0,
                            16.0,
                            Platform.isAndroid
                                ? 168.0 + MediaQuery.paddingOf(context).bottom
                                : 48.0,
                          ),
                          itemCount: hidden.length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(height: 8.0),
                          itemBuilder: (context, i) => _HiddenAudioTile(
                            audio: hidden[i],
                            onUnhide: () => _unhide(context, hidden[i]),
                          ),
                        ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _HiddenAudioTile extends StatelessWidget {
  const _HiddenAudioTile({required this.audio, required this.onUnhide});

  final Audio audio;
  final VoidCallback onUnhide;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(MochiTokens.radiusMedium),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12.0, 10.0, 8.0, 10.0),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10.0),
              child: SizedBox(
                width: 48.0,
                height: 48.0,
                child: FutureBuilder(
                  future: audio.mediumCover,
                  builder: (context, snapshot) {
                    final image = snapshot.data;
                    if (image == null) {
                      return ColoredBox(
                        color: scheme.onSurface.withValues(alpha: 0.08),
                        child: Icon(
                          Symbols.music_note,
                          color: scheme.onSurfaceVariant,
                          size: 24.0,
                        ),
                      );
                    }
                    return Image(
                      image: image,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                      errorBuilder: (_, __, ___) => ColoredBox(
                        color: scheme.onSurface.withValues(alpha: 0.08),
                        child: Icon(
                          Symbols.music_note,
                          color: scheme.onSurfaceVariant,
                          size: 24.0,
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
            const SizedBox(width: 12.0),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    audio.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: scheme.onSurface,
                      fontSize: 15.0,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 3.0),
                  Text(
                    "${audio.artist} - ${audio.album}",
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: scheme.onSurfaceVariant,
                      fontSize: 12.5,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6.0),
            TextButton(
              onPressed: onUnhide,
              style: TextButton.styleFrom(
                foregroundColor: scheme.primary,
                padding: const EdgeInsets.symmetric(horizontal: 10.0),
                minimumSize: const Size(0, 36.0),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: const Text(
                "取消隐藏",
                style: TextStyle(fontSize: 13.0, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
