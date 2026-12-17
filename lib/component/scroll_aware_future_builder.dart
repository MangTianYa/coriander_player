import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// 在快速滚动时延迟加载封面等昂贵资源，滚动停止后再加载。
///
/// 通过监听所在 Scrollable 的 [ScrollPosition.isScrollingNotifier] 判断滚动状态，
/// 不在 build 中调用 setState，也不逐帧轮询重建。
class ScrollAwareFutureBuilder<T> extends StatefulWidget {
  final Future<T> Function() future;
  final AsyncWidgetBuilder builder;
  final WidgetBuilder? placeholderBuilder;

  const ScrollAwareFutureBuilder({
    super.key,
    required this.future,
    required this.builder,
    this.placeholderBuilder,
  });

  @override
  State<ScrollAwareFutureBuilder<T>> createState() =>
      _ScrollAwareFutureBuilderState<T>();
}

class _ScrollAwareFutureBuilderState<T>
    extends State<ScrollAwareFutureBuilder<T>> {
  Future<T>? _future;
  ValueListenable<bool>? _scrollingNotifier;
  bool _loadScheduled = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final notifier = _findScrollingNotifier();
    if (notifier != _scrollingNotifier) {
      _scrollingNotifier?.removeListener(_onScrollStateChanged);
      _scrollingNotifier = notifier;
      _scrollingNotifier?.addListener(_onScrollStateChanged);
    }
    _maybeCreateFuture();
  }

  ValueListenable<bool>? _findScrollingNotifier() {
    try {
      return Scrollable.maybeOf(context)?.position.isScrollingNotifier;
    } catch (_) {
      return null;
    }
  }

  void _maybeCreateFuture() {
    if (_future != null) return;
    if (_scrollingNotifier?.value == true) return;
    _future = widget.future();
  }

  void _onScrollStateChanged() {
    if (_future != null) return;
    if (_scrollingNotifier?.value == true) return;
    _scheduleLoad();
  }

  void _scheduleLoad() {
    if (_loadScheduled) return;
    _loadScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadScheduled = false;
      if (!mounted || _future != null) return;
      if (_scrollingNotifier?.value == true) return;
      setState(() {
        _future = widget.future();
      });
    });
    // 滚动停止时可能没有新帧，主动请求一帧以触发 post-frame 回调
    WidgetsBinding.instance.scheduleFrame();
  }

  @override
  void dispose() {
    _scrollingNotifier?.removeListener(_onScrollStateChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final future = _future;
    if (future == null) {
      if (_scrollingNotifier == null) {
        // 未找到 Scrollable（异常情况）：兜底直接加载
        _scheduleLoad();
      }
      return widget.placeholderBuilder?.call(context) ??
          const SizedBox.shrink();
    }
    return FutureBuilder<T>(
      future: future,
      builder: widget.builder,
    );
  }
}
