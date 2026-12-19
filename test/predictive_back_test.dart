import 'package:coriander_player/component/predictive_back_transition.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

void main() {
  testWidgets('PredictiveBackTransition drives custom route animation',
      (tester) async {
    final router = GoRouter(
      initialLocation: '/a',
      routes: [
        GoRoute(
          path: '/a',
          pageBuilder: (context, state) => CustomTransitionPage(
            transitionsBuilder:
                (context, animation, secondaryAnimation, child) =>
                    PredictiveBackTransition(
              child: SlideTransition(
                position: Tween(begin: const Offset(0, 0.1), end: Offset.zero)
                    .animate(CurvedAnimation(
                        parent: animation, curve: Curves.linear)),
                child: child,
              ),
            ),
            child: const Scaffold(body: Text('page a')),
          ),
          routes: [
            GoRoute(
              path: 'b',
              pageBuilder: (context, state) => CustomTransitionPage(
                transitionsBuilder:
                    (context, animation, secondaryAnimation, child) =>
                        PredictiveBackTransition(
                  child: SlideTransition(
                    position:
                        Tween(begin: const Offset(0, 0.1), end: Offset.zero)
                            .animate(CurvedAnimation(
                                parent: animation, curve: Curves.linear)),
                    child: child,
                  ),
                ),
                child: const Scaffold(body: Text('page b')),
              ),
            ),
          ],
        ),
      ],
    );

    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    expect(find.text('page a'), findsOneWidget);

    router.push('/a/b');
    await tester.pumpAndSettle();
    expect(find.text('page b'), findsOneWidget);

    Future<void> send(String method, Map<String, dynamic> args) async {
      final message = const StandardMethodCodec()
          .encodeMethodCall(MethodCall(method, args));
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage('flutter/backgesture', message, (_) {});
      await tester.pump();
    }

    // Start gesture: page b at full position
    await send('startBackGesture', <String, dynamic>{
      'touchOffset': <double>[5.0, 300.0],
      'progress': 0.0,
      'swipeEdge': 0,
    });
    final startOffset = tester.getTopLeft(find.text('page b'));

    // Drag to 50%: page b should follow the gesture (slide down)
    await send('updateBackGestureProgress', <String, dynamic>{
      'x': 200.0,
      'y': 300.0,
      'progress': 0.5,
      'swipeEdge': 0,
    });
    await tester.pump();
    final midOffset = tester.getTopLeft(find.text('page b'));
    expect(midOffset.dy, greaterThan(startOffset.dy));

    // Cancel: page b should animate back and remain
    await send('cancelBackGesture', <String, dynamic>{});
    await tester.pumpAndSettle();
    expect(find.text('page b'), findsOneWidget);
    expect(find.text('page a'), findsNothing);
    expect(tester.getTopLeft(find.text('page b')).dy, startOffset.dy);

    // Commit: page should pop back to page a
    await send('startBackGesture', <String, dynamic>{
      'touchOffset': <double>[5.0, 300.0],
      'progress': 0.0,
      'swipeEdge': 0,
    });
    await send('updateBackGestureProgress', <String, dynamic>{
      'x': 500.0,
      'y': 300.0,
      'progress': 1.0,
      'swipeEdge': 0,
    });
    await send('commitBackGesture', <String, dynamic>{});
    await tester.pumpAndSettle();
    expect(find.text('page a'), findsOneWidget);
    expect(find.text('page b'), findsNothing);
  });

  testWidgets(
      'predictive back flag stays set until pop exit completes and resets on cancel',
      (tester) async {
    CustomTransitionPage<void> page(String label) => CustomTransitionPage(
          transitionsBuilder:
              (context, animation, secondaryAnimation, child) =>
                  PredictiveBackTransition(
            child: SlideTransition(
              position: Tween(begin: const Offset(0, 1), end: Offset.zero)
                  .animate(CurvedAnimation(
                      parent: animation, curve: Curves.linear)),
              child: child,
            ),
          ),
          child: Scaffold(body: Text(label)),
        );

    final router = GoRouter(
      initialLocation: '/a',
      routes: [
        GoRoute(
          path: '/a',
          pageBuilder: (context, state) => page('page a'),
          routes: [
            GoRoute(
              path: 'b',
              pageBuilder: (context, state) => page('page b'),
            ),
            GoRoute(
              path: 'c',
              pageBuilder: (context, state) => page('page c'),
            ),
          ],
        ),
      ],
    );

    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();

    router.push('/a/b');
    await tester.pumpAndSettle();
    router.push('/a/c');
    await tester.pumpAndSettle();
    expect(find.text('page c'), findsOneWidget);

    Future<void> send(String method, Map<String, dynamic> args) async {
      final message = const StandardMethodCodec()
          .encodeMethodCall(MethodCall(method, args));
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage('flutter/backgesture', message, (_) {});
      await tester.pump();
    }

    expect(predictiveBackInProgress.value, isFalse);

    // 在 page c 提交预测性返回，退出动画进行中
    await send('startBackGesture', <String, dynamic>{
      'touchOffset': <double>[5.0, 300.0],
      'progress': 0.0,
      'swipeEdge': 0,
    });
    await send('updateBackGestureProgress', <String, dynamic>{
      'x': 200.0,
      'y': 300.0,
      'progress': 0.5,
      'swipeEdge': 0,
    });
    expect(predictiveBackInProgress.value, isTrue);
    await send('commitBackGesture', <String, dynamic>{});
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('page c'), findsOneWidget);
    expect(predictiveBackInProgress.value, isTrue);

    // 等 page c 退出动画结束：页面销毁后标记才复位
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('page c'), findsNothing);
    expect(predictiveBackInProgress.value, isFalse);

    // 再次推入 page c，验证取消手势时标记立即释放
    router.push('/a/c');
    await tester.pumpAndSettle();
    await send('startBackGesture', <String, dynamic>{
      'touchOffset': <double>[5.0, 300.0],
      'progress': 0.0,
      'swipeEdge': 0,
    });
    await send('updateBackGestureProgress', <String, dynamic>{
      'x': 200.0,
      'y': 300.0,
      'progress': 0.5,
      'swipeEdge': 0,
    });
    expect(predictiveBackInProgress.value, isTrue);
    await send('cancelBackGesture', <String, dynamic>{});
    expect(predictiveBackInProgress.value, isFalse);
    await tester.pumpAndSettle();
    expect(find.text('page c'), findsOneWidget);
  });

  testWidgets(
      'inner route yields predictive back to the outer pushed route',
      (tester) async {
    final rootNavKey = GlobalKey<NavigatorState>();
    final innerNavKey = GlobalKey<NavigatorState>();

    MaterialPageRoute<void> innerPage(String label) => MaterialPageRoute<void>(
          builder: (_) => PredictiveBackTransition(
            child: Scaffold(body: Text(label)),
          ),
        );

    final rootRoute = MaterialPageRoute<void>(
      builder: (_) => PredictiveBackTransition(
        child: Navigator(
          key: innerNavKey,
          onGenerateInitialRoutes: (_, __) => [
            innerPage('inner 1'),
            innerPage('inner 2'),
          ],
          onGenerateRoute: (settings) => innerPage('inner 1'),
        ),
      ),
    );

    await tester.pumpWidget(MaterialApp(
      navigatorKey: rootNavKey,
      home: const SizedBox.shrink(),
    ));
    // 用自定义首路由替换 home 路由，承载内层 Navigator
    rootNavKey.currentState!.pushAndRemoveUntil(rootRoute, (_) => false);
    await tester.pumpAndSettle();
    expect(find.text('inner 2'), findsOneWidget);

    // 根 Navigator 上压入播放页 / 弹窗类页面
    rootNavKey.currentState!.push(MaterialPageRoute<void>(
      builder: (_) => const PredictiveBackTransition(
        child: Scaffold(body: Text('root pushed')),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('root pushed'), findsOneWidget);

    Future<void> send(String method, Map<String, dynamic> args) async {
      final message = const StandardMethodCodec()
          .encodeMethodCall(MethodCall(method, args));
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage('flutter/backgesture', message, (_) {});
      await tester.pump();
    }

    await send('startBackGesture', <String, dynamic>{
      'touchOffset': <double>[5.0, 300.0],
      'progress': 0.0,
      'swipeEdge': 0,
    });
    await send('updateBackGestureProgress', <String, dynamic>{
      'x': 200.0,
      'y': 300.0,
      'progress': 0.5,
      'swipeEdge': 0,
    });
    await send('commitBackGesture', <String, dynamic>{});
    await tester.pumpAndSettle();

    // 被弹出的是根 Navigator 上的前景页面，内层页面保持不变
    expect(find.text('root pushed'), findsNothing);
    expect(find.text('inner 2'), findsOneWidget);
    expect(find.text('inner 1'), findsNothing);
    expect(predictiveBackInProgress.value, isFalse);
  });
}
