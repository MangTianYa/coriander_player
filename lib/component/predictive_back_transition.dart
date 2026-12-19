import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// 系统预测性返回手势是否正在进行。
///
/// 供主界面的「向右滑动打开侧边栏」手势避让：安卓 14+ 开启预测性返回后，
/// 从屏幕边缘右滑会先触发系统返回手势（页面跟随手指退出），如果此时侧边栏
/// 手势也同时触发，两个动画会叠加冲突。手势开始时置为 true，取消/完成/销毁
/// 时复位。
final ValueNotifier<bool> predictiveBackInProgress = ValueNotifier(false);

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
  bool _handlingGesture = false;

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
    if (_handlingGesture) {
      _handlingGesture = false;
      predictiveBackInProgress.value = false;
    }
    super.dispose();
  }

  /// 仅当前路由且允许 pop 手势时才接管预测性返回。
  bool get _isEnabled {
    final route = _route;
    return route != null && route.isCurrent && route.popGestureEnabled;
  }

  void _endGesture() {
    if (!_handlingGesture) return;
    _handlingGesture = false;
    predictiveBackInProgress.value = false;
  }

  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) {
    // 按键触发的返回不是手势，交给正常返回流程处理
    if (backEvent.isButtonEvent || !_isEnabled) return false;
    // 手势进度 0→1 表示手指从屏幕边缘向内滑动；
    // 路由动画进度 1→0 表示页面从完全显示到退出，两者互补。
    _route!.handleStartBackGesture(progress: 1.0 - backEvent.progress);
    _handlingGesture = true;
    predictiveBackInProgress.value = true;
    return true;
  }

  @override
  void handleUpdateBackGestureProgress(PredictiveBackEvent backEvent) {
    if (!_handlingGesture) return;
    _route?.handleUpdateBackGestureProgress(
      progress: 1.0 - backEvent.progress,
    );
  }

  @override
  void handleCancelBackGesture() {
    if (!_handlingGesture) return;
    _route?.handleCancelBackGesture();
    _endGesture();
  }

  @override
  void handleCommitBackGesture() {
    if (!_handlingGesture) return;
    // 提交后路由开始退出动画并在结束后销毁；保持标记直到 dispose 复位，
    // 避免退出动画期间侧边栏手势再次触发。
    _route?.handleCommitBackGesture();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
