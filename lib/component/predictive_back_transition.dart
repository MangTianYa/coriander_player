import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// 系统预测性返回手势是否正在进行。
///
/// 供主界面的「向右滑动打开侧边栏」手势避让：安卓 14+ 开启预测性返回后，
/// 从屏幕边缘右滑会先触发系统返回手势（页面跟随手指退出），如果此时侧边栏
/// 手势也同时触发，两个动画会叠加冲突。手势开始时置为 true，取消/完成/销毁
/// 时复位。
final ValueNotifier<bool> predictiveBackInProgress = ValueNotifier(false);

/// 正在进行的预测性返回手势标记集合（每个手势实例持有一个 token）。
///
/// 使用集合而不是覆盖写同一个 bool：连续返回时旧路由的退出动画结束 / dispose
/// 只会移除自己的 token，不会把新一次手势的标记误清零；只有集合为空时
/// [predictiveBackInProgress] 才复位为 false。
final Set<Object> _activePredictiveBackGestures = <Object>{};

void _syncPredictiveBackInProgress() {
  predictiveBackInProgress.value = _activePredictiveBackGestures.isNotEmpty;
}

/// 为自定义路由过渡接入 Android 预测性返回手势（Predictive Back）。
///
/// Android 14+ 上，当 `AndroidManifest.xml` 中开启
/// `android:enableOnBackInvokedCallback="true"` 时，Flutter 引擎会通过
/// `SystemChannels.backGesture` 持续回传返回手势的进度事件，并分发给
/// [WidgetsBindingObserver.handleStartBackGesture] /
/// [WidgetsBindingObserver.handleUpdateBackGestureProgress] /
/// [WidgetsBindingObserver.handleCommitBackGesture] /
/// [WidgetsBindingObserver.handleCancelBackGesture]。
///
/// Flutter 自带的 [PredictiveBackPageTransitionsBuilder] 只作用于
/// `PageTransitionsTheme`（标准 MaterialPageRoute）；本项目使用 go_router 的
/// `CustomTransitionPage` 自定义页面过渡，因此用本组件包裹路由的过渡子树：
/// - 手势开始时调用 `route.handleStartBackGesture`，把手势进度（0→1）映射为
///   路由动画进度（1→0），页面过渡随手指实时跟随；
/// - 手势移动时持续更新路由动画进度；
/// - 手势取消时页面回弹复原，松手完成时走正常 pop 动画。
///
/// 参考 Flutter 框架实现：`PredictiveBackPageTransitionsBuilder`
/// （packages/flutter/lib/src/material/predictive_back_page_transitions_builder.dart）。
class PredictiveBackTransition extends StatefulWidget {
  const PredictiveBackTransition({super.key, required this.child});

  final Widget child;

  @override
  State<PredictiveBackTransition> createState() =>
      _PredictiveBackTransitionState();
}

class _PredictiveBackTransitionState extends State<PredictiveBackTransition>
    with WidgetsBindingObserver {
  PageRoute<dynamic>? _route;

  /// 本实例当前进行中的手势 token（提交前有效）。
  Object? _gestureToken;

  /// 本实例持有、尚未释放的全部 token（含已提交、等待退出动画结束的）。
  final Set<Object> _ownedTokens = <Object>{};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    _route = route is PageRoute ? route : null;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    // 路由销毁（退出动画结束 / 被移除）时兜底释放本实例持有的所有标记；
    // 只移除自己的 token，不影响其它路由上正在进行的手势。
    _gestureToken = null;
    if (_ownedTokens.isNotEmpty) {
      for (final token in _ownedTokens) {
        _activePredictiveBackGestures.remove(token);
      }
      _ownedTokens.clear();
      _syncPredictiveBackInProgress();
    }
    super.dispose();
  }

  /// 仅当前路由且允许 pop 手势，并且外层宿主路由同样位于栈顶、没有待处理的
  /// 局部历史记录（如已打开的侧边抽屉）时才接管预测性返回。
  bool get _isEnabled {
    final route = _route;
    if (route == null || !route.isCurrent || !route.popGestureEnabled) {
      return false;
    }
    // ShellRoute 内层 Navigator 中的页面：若根 Navigator 上压着播放页 / 弹窗，
    // 或 ShellRoute 所在路由注册了 LocalHistoryEntry（侧边抽屉已打开），
    // 返回手势应由外层处理，内层页面不能抢先截获。
    NavigatorState? navigator = route.navigator;
    ModalRoute<dynamic>? outer =
        navigator == null ? null : ModalRoute.of(navigator.context);
    while (outer != null) {
      if (!outer.isCurrent || outer.willHandlePopInternally) return false;
      navigator = outer.navigator;
      outer = navigator == null ? null : ModalRoute.of(navigator.context);
    }
    return true;
  }

  /// 手势进度 0→1 表示手指从屏幕边缘向内滑动；路由动画进度 1→0 表示页面
  /// 从完全显示到退出，两者互补。夹紧到 [0, 1] 防止个别系统版本回传越界值。
  double _routeProgress(PredictiveBackEvent backEvent) =>
      (1.0 - backEvent.progress).clamp(0.0, 1.0);

  void _beginGesture() {
    final token = Object();
    _gestureToken = token;
    _ownedTokens.add(token);
    _activePredictiveBackGestures.add(token);
    _syncPredictiveBackInProgress();
  }

  void _releaseToken(Object token) {
    _ownedTokens.remove(token);
    if (_activePredictiveBackGestures.remove(token)) {
      _syncPredictiveBackInProgress();
    }
  }

  /// 取消 / 放弃当前进行中的手势：立即释放其标记。
  void _endGesture() {
    final token = _gestureToken;
    if (token == null) return;
    _gestureToken = null;
    _releaseToken(token);
  }

  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) {
    // 按键触发的返回不是手势，交给正常返回流程处理
    if (backEvent.isButtonEvent || !_isEnabled) return false;
    // 异常路径下若本实例还残留未提交的手势，先释放再开启新的
    _endGesture();
    _route!.handleStartBackGesture(progress: _routeProgress(backEvent));
    _beginGesture();
    return true;
  }

  @override
  void handleUpdateBackGestureProgress(PredictiveBackEvent backEvent) {
    if (_gestureToken == null) return;
    _route?.handleUpdateBackGestureProgress(
      progress: _routeProgress(backEvent),
    );
  }

  @override
  void handleCancelBackGesture() {
    if (_gestureToken == null) return;
    _route?.handleCancelBackGesture();
    _endGesture();
  }

  @override
  void handleCommitBackGesture() {
    final token = _gestureToken;
    if (token == null) return;
    // 提交后不再响应 update / cancel；标记保留到路由退出动画结束（动画状态
    // 变为 dismissed）或路由销毁时再释放，避免退出动画期间侧边栏手势再次触发。
    _gestureToken = null;
    final route = _route;
    final animation = route?.animation;

    late final void Function() release;
    void onStatus(AnimationStatus status) {
      if (status == AnimationStatus.dismissed) release();
    }

    release = () {
      animation?.removeStatusListener(onStatus);
      _releaseToken(token);
    };

    animation?.addStatusListener(onStatus);
    route?.handleCommitBackGesture();

    // PopScope(canPop: false) 等拦截 pop 时路由不会退出、也不会销毁，
    // dispose 永不执行；下一帧检查，若路由仍在栈顶且没有进入退出动画，
    // 立即释放标记，避免 predictiveBackInProgress 永久卡在 true。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return; // 已销毁：dispose 已释放
      final current = _route;
      if (current == null) {
        release();
        return;
      }
      final exiting = !current.isCurrent ||
          current.animation?.status == AnimationStatus.reverse;
      if (!exiting) release();
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
