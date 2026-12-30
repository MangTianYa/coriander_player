import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/component/pixel_ui.dart';
import 'package:coriander_player/mochi_ui.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:coriander_player/app_paths.dart' as app_paths;

class ArtistTile extends StatelessWidget {
  const ArtistTile({
    super.key,
    required this.artist,
  });

  final Artist artist;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final placeholder = Icon(
      Symbols.broken_image,
      color: scheme.onSurface,
      size: 48,
    );
    return Tooltip(
      message: artist.name,
      child: isPixelUi
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: 2.0),
              child: Material(
                color: MochiTokens.groupedCardColor(scheme),
                shape: MochiTokens.continuousShape(18.0),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () =>
                      context.push(app_paths.ARTIST_DETAIL_PAGE, extra: artist),
                  child: SizedBox(
                    height: 60.0,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12.0),
                      child: Row(
                        children: [
                          FutureBuilder(
                            future: artist.works.isEmpty
                                ? Future.value(null)
                                : artist.works.first.cover,
                            builder: (context, snapshot) {
                              if (snapshot.data == null) {
                                return Icon(
                                  Symbols.person,
                                  size: 44,
                                  fill: 1,
                                  color: scheme.onSurfaceVariant,
                                );
                              }
                              return ClipOval(
                                child: Image(
                                  image: snapshot.data!,
                                  width: 44.0,
                                  height: 44.0,
                                  errorBuilder: (_, __, ___) => Icon(
                                    Symbols.person,
                                    size: 44,
                                    fill: 1,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              );
                            },
                          ),
                          const SizedBox(width: 12.0),
                          Expanded(
                            child: Text(
                              artist.name,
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
                    context.push(app_paths.ARTIST_DETAIL_PAGE, extra: artist),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10.0,
                    vertical: 6.0,
                  ),
                  child: Row(
                    children: [
                      if (artist.works.isNotEmpty &&
                          artist.works.first.hasResolvedCover)
                        (artist.works.first.cachedCover == null
                            ? placeholder
                            : ClipOval(
                                child: Image(
                                  image: artist.works.first.cachedCover!,
                                  width: 42.0,
                                  height: 42.0,
                                  fit: BoxFit.cover,
                                  gaplessPlayback: true,
                                  errorBuilder: (_, __, ___) => placeholder,
                                ),
                              ))
                      else
                        FutureBuilder(
                          future: artist.works.isEmpty
                              ? Future.value(null)
                              : artist.works.first.cover,
                          builder: (context, snapshot) {
                            if (snapshot.data == null) {
                              return placeholder;
                            }
                            return ClipOval(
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
                            artist.name,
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
