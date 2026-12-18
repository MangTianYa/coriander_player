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
}
