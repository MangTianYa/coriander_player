// ignore_for_file: camel_case_types

import 'package:coriander_player/background_provider.dart';
import 'package:coriander_player/component/mini_now_playing.dart';
import 'package:coriander_player/component/responsive_builder.dart';
import 'package:coriander_player/component/side_nav.dart';
import 'package:coriander_player/component/title_bar.dart';
import 'package:flutter/material.dart';

class AppShell extends StatelessWidget {
  const AppShell({super.key, required this.page});

  final Widget page;

  @override
  Widget build(BuildContext context) {
    return ResponsiveBuilder(
      builder: (context, screenType) {
        switch (screenType) {
          case ScreenType.small:
            return _AppShell_Small(page: page);
          case ScreenType.medium:
          case ScreenType.large:
            return _AppShell_Large(page: page);
        }
      },
    );
  }
}

class _AppShell_Small extends StatelessWidget {
  const _AppShell_Small({required this.page});

  final Widget page;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: BackgroundProvider.instance,
      builder: (context, _) {
        final bgActive = BackgroundProvider.instance.isActive;
        final surfaceColor = backgroundAwareColor(scheme.surface);
        return Scaffold(
          backgroundColor: bgActive ? Colors.transparent : scheme.surface,
          appBar: PreferredSize(
            preferredSize: const Size.fromHeight(48.0),
            child: ColoredBox(
              color: bgActive ? surfaceColor : Colors.transparent,
              child: const TitleBar(),
            ),
          ),
          drawer: const SideNav(),
          body: Column(
            children: [
              Expanded(child: page),
              const MiniNowPlaying(),
            ],
          ),
        );
      },
    );
  }
}

class _AppShell_Large extends StatelessWidget {
  const _AppShell_Large({required this.page});

  final Widget page;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: BackgroundProvider.instance,
      builder: (context, _) {
        final bgActive = BackgroundProvider.instance.isActive;
        final surfaceColor = backgroundAwareColor(scheme.surface);
        return Scaffold(
          backgroundColor: bgActive ? Colors.transparent : scheme.surface,
          appBar: PreferredSize(
            preferredSize: const Size.fromHeight(48.0),
            child: ColoredBox(
              color: bgActive ? surfaceColor : Colors.transparent,
              child: const TitleBar(),
            ),
          ),
          body: Column(
            children: [
              Expanded(
                child: Row(
                  children: [
                    const SideNav(),
                    Expanded(child: ClipRect(child: page)),
                  ],
                ),
              ),
              const MiniNowPlaying(),
            ],
          ),
        );
      },
    );
  }
}
