import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/component/pixel_ui.dart';
import 'package:coriander_player/mochi_ui.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:coriander_player/app_paths.dart' as app_paths;

class AlbumTile extends StatelessWidget {
  const AlbumTile({
    super.key,
    required this.album,
  });

  final Album album;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final placeholder = Icon(
      Symbols.broken_image,
      size: 48,
      color: scheme.onSurface,
    );
    return Tooltip(
      message: album.name,
      child: isPixelUi
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: 2.0),
              child: Material(
                color: MochiTokens.groupedCardColor(scheme),
                shape: MochiTokens.continuousShape(18.0),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () =>
                      context.push(app_paths.ALBUM_DETAIL_PAGE, extra: album),
                  child: SizedBox(
                    height: 60.0,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12.0),
                      child: Row(
                        children: [
                          FutureBuilder(
                            future: album.works.isEmpty
                                ? Future.value(null)
                                : album.works.first.cover,
                            builder: (context, snapshot) {
                              if (snapshot.data == null) {
                                return Icon(
                                  Symbols.album,
                                  size: 40,
                                  color: scheme.onSurfaceVariant,
                                );
                              }
                              return ClipRRect(
                                borderRadius: BorderRadius.circular(12.0),
                                child: Image(
                                  image: snapshot.data!,
                                  width: 44.0,
                                  height: 44.0,
                                  fit: BoxFit.cover,
                                  gaplessPlayback: true,
                                  errorBuilder: (_, __, ___) => Icon(
                                    Symbols.album,
                                    size: 40,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              );
                            },
                          ),
                          const SizedBox(width: 12.0),
                          Expanded(
                            child: Text(
                              album.name,
                              softWrap: false,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: scheme.onSurface,
                                fontSize: 15.0,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            )
          : Material(
              color: MochiTokens.groupedCardColor(scheme),
              borderRadius: BorderRadius.circular(16.0),
              clipBehavior: Clip.none,
              child: InkWell(
                borderRadius: BorderRadius.circular(16.0),
                onTap: () =>
                    context.push(app_paths.ALBUM_DETAIL_PAGE, extra: album),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10.0,
                    vertical: 6.0,
                  ),
                  child: Row(
                    children: [
                      if (album.works.isNotEmpty &&
                          album.works.first.hasResolvedCover)
                        (album.works.first.cachedCover == null
                            ? placeholder
                            : ClipRRect(
                                borderRadius: BorderRadius.circular(10.0),
                                child: Image(
                                  image: album.works.first.cachedCover!,
                                  width: 42.0,
                                  height: 42.0,
                                  fit: BoxFit.cover,
                                  gaplessPlayback: true,
                                  errorBuilder: (_, __, ___) => placeholder,
                                ),
                              ))
                      else
                        FutureBuilder(
                          future: album.works.isEmpty
                              ? Future.value(null)
                              : album.works.first.cover,
                          builder: (context, snapshot) {
                            if (snapshot.data == null) {
                              return placeholder;
                            }
                            return ClipRRect(
                              borderRadius: BorderRadius.circular(10.0),
                              child: Image(
                                image: snapshot.data!,
                                width: 42.0,
                                height: 42.0,
                                fit: BoxFit.cover,
                                gaplessPlayback: true,
                                errorBuilder: (_, __, ___) => placeholder,
                              ),
                            );
                          },
                        ),
                      Flexible(
                        child: Padding(
                          padding: const EdgeInsets.only(left: 10.0),
                          child: Text(
                            album.name,
                            softWrap: false,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: scheme.onSurface,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}
