import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/hotkeys_helper.dart';
import 'package:coriander_player/page/uni_page.dart';
import 'package:coriander_player/page/uni_page_components.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hotkey_manager/hotkey_manager.dart';

const _audios = ["Alpha", "Beta", "Gamma", "Alpine"];

Widget _buildPage(MultiSelectController<String> multiSelectController) {
  final contentList = List<String>.from(_audios);
  return MaterialApp(
    home: Scaffold(
      body: UniPage<String>(
        pref: PagePreference(0, SortOrder.ascending, ContentView.list),
        title: "音乐",
        subtitle: "${contentList.length} 首乐曲",
        contentList: contentList,
        contentBuilder: (context, item, index, controller) =>
            SizedBox(height: 64.0, child: Text("$item#$index")),
        enableShufflePlay: false,
        enableSortMethod: false,
        enableSortOrder: false,
        enableContentViewSwitch: false,
        enableSearch: true,
        searchHintText: "搜索歌曲",
        searchPredicate: (item, query) => item.toLowerCase().contains(query),
        searchResultSubtitle: (matched, total) => "$matched / $total 首乐曲",
        multiSelectController: multiSelectController,
        multiSelectViewActions: [
          MultiSelectSelectOrClearAll<String>(
            multiSelectController: multiSelectController,
            contentList: contentList,
          ),
          MultiSelectExit<String>(multiSelectController: multiSelectController),
        ],
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const hotkeyChannel =
      MethodChannel('dev.leanflutter.plugins/hotkey_manager');

  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(hotkeyChannel, (call) async => null);
    HotkeysHelper.resetQueueForTest();
    await hotKeyManager.unregisterAll();
    await HotkeysHelper.registerHotKeys();
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(hotkeyChannel, null);
  });

  Future<void> pumpPage(
    WidgetTester tester,
    MultiSelectController<String> controller,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_buildPage(controller));
    await tester.pumpAndSettle();
  }

  Future<void> flushPlatformCalls(WidgetTester tester) async {
    // 热键注销/注册走平台通道，需要让真实事件循环推进一次
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('搜索过滤保留原始下标，支持空状态与清除', (tester) async {
    final controller = MultiSelectController<String>();
    await pumpPage(tester, controller);

    expect(find.text("Alpha#0"), findsOneWidget);
    expect(find.text("Beta#1"), findsOneWidget);

    await tester.tap(find.byTooltip("搜索歌曲"));
    await tester.pumpAndSettle();

    // 搜索不区分大小写
    await tester.enterText(find.byType(TextField), "AL");
    await tester.pumpAndSettle();

    expect(find.text("Alpha#0"), findsOneWidget);
    expect(find.text("Alpine#3"), findsOneWidget);
    expect(find.text("Beta#1"), findsNothing);
    expect(find.text("Gamma#2"), findsNothing);
    expect(find.text("2 / 4 首乐曲"), findsOneWidget);

    // 无匹配结果时显示空状态
    await tester.enterText(find.byType(TextField), "zzz");
    await tester.pumpAndSettle();
    expect(find.text("没有找到匹配的内容"), findsOneWidget);

    // 清除按钮：恢复完整列表与原始副标题
    await tester.tap(find.byTooltip("清除"));
    await tester.pumpAndSettle();
    expect(find.text("Beta#1"), findsOneWidget);
    expect(find.text("Gamma#2"), findsOneWidget);
    expect(find.text("4 首乐曲"), findsOneWidget);
  });

  testWidgets('搜索框聚焦时暂停全局热键，页面销毁后恢复', (tester) async {
    final controller = MultiSelectController<String>();
    await pumpPage(tester, controller);

    expect(hotKeyManager.registeredHotKeyList.length, 4);

    await tester.tap(find.byTooltip("搜索歌曲"));
    await tester.pumpAndSettle();
    await flushPlatformCalls(tester);
    // 自动聚焦后热键被注销
    expect(hotKeyManager.registeredHotKeyList, isEmpty);

    // 模拟窗口跨断点缩放导致页面被销毁重建：热键必须恢复
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    expect(hotKeyManager.registeredHotKeyList.length, 4);
  });

  testWidgets('Esc 退出搜索并恢复全局热键', (tester) async {
    final controller = MultiSelectController<String>();
    await pumpPage(tester, controller);

    await tester.tap(find.byTooltip("搜索歌曲"));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), "al");
    await tester.pumpAndSettle();
    expect(find.text("Beta#1"), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await flushPlatformCalls(tester);

    expect(find.byType(TextField), findsNothing);
    expect(find.text("Beta#1"), findsOneWidget);
    expect(find.text("4 首乐曲"), findsOneWidget);
    expect(hotKeyManager.registeredHotKeyList.length, 4);
  });

  testWidgets('搜索状态下多选全选只选中可见条目', (tester) async {
    final controller = MultiSelectController<String>();
    await pumpPage(tester, controller);

    await tester.tap(find.byTooltip("搜索歌曲"));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), "al");
    await tester.pumpAndSettle();

    controller.useMultiSelectView(true);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip("全选"));
    await tester.pumpAndSettle();
    expect(controller.selected, {"Alpha", "Alpine"});

    await tester.tap(find.byTooltip("取消全选"));
    await tester.pumpAndSettle();
    expect(controller.selected, isEmpty);

    // 退出多选后搜索栏重新出现并自动聚焦，Esc 退出搜索
    await tester.tap(find.byTooltip("退出多选视图"));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text("Beta#1"), findsOneWidget);

    // 未搜索时全选仍然选中完整列表
    controller.useMultiSelectView(true);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip("全选"));
    await tester.pumpAndSettle();
    expect(controller.selected, _audios.toSet());
  });
}
