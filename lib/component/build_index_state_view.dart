import 'dart:async';
import 'dart:io';

import 'package:coriander_player/src/rust/api/tag_reader.dart';
import 'package:coriander_player/utils.dart';
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

class BuildIndexStateView extends StatefulWidget {
  const BuildIndexStateView(
      {super.key,
      required this.indexPath,
      required this.folders,
      required this.whenIndexBuilt,
      this.onBack});

  final Directory indexPath;
  final List<String> folders;
  final void Function() whenIndexBuilt;

  /// 扫描失败时显示「返回」按钮时的回调（例如回到文件夹选择界面）。
  final void Function()? onBack;

  @override
  State<BuildIndexStateView> createState() => _BuildIndexStateViewState();
}

class _BuildIndexStateViewState extends State<BuildIndexStateView> {
  late final Stream<IndexActionState> buildIndexStream;
  StreamSubscription? _subscription;
  Object? _error;

  @override
  void initState() {
    super.initState();
    buildIndexStream = buildIndexFromFoldersRecursively(
      folders: widget.folders,
      indexPath: widget.indexPath.path,
    ).asBroadcastStream();

    _subscription = buildIndexStream.listen(
      (action) {
        LOGGER.i("[build index] ${action.progress}: ${action.message}");
      },
      onError: (err, stackTrace) {
        LOGGER.e("[build index] $err", stackTrace: stackTrace);
        if (mounted) {
          setState(() {
            _error = err;
          });
        }
      },
      onDone: () {
        _subscription?.cancel();
        if (_error == null) {
          widget.whenIndexBuilt();
        }
      },
    );
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return StreamBuilder(
      stream: buildIndexStream,
      builder: (context, snapshot) {
        if (_error != null || snapshot.hasError) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Symbols.error, color: scheme.error, size: 32),
                const SizedBox(height: 8.0),
                Text(
                  "扫描失败：${_error ?? snapshot.error}",
                  textAlign: TextAlign.center,
                  style: TextStyle(color: scheme.error),
                ),
                if (widget.onBack != null) ...[
                  const SizedBox(height: 8.0),
                  TextButton(
                    onPressed: widget.onBack,
                    child: const Text("返回"),
                  ),
                ],
              ],
            ),
          );
        }

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            LinearProgressIndicator(
              value: snapshot.data?.progress,
              borderRadius: BorderRadius.circular(2.0),
            ),
            const SizedBox(height: 8.0),
            Text(
              snapshot.data?.message ?? "准备扫描…",
              textAlign: TextAlign.center,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: scheme.onSurface),
            ),
          ],
        );
      },
    );
  }
}
