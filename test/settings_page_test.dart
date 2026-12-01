import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:whaledock/pages/engine_params_page.dart';
import 'package:whaledock/pages/settings_page.dart';
import 'package:whaledock/runner.dart';

/// 设置页冒烟：通用组的「引擎参数」入口必须存在，且能打开引擎参数页
///
/// 引擎未运行时引擎参数页只显示「引擎未运行」，所以这条用例不依赖引擎与网络，
/// 只验证入口接线；文件目录走 mock 通道，避免设置页初始化时写彩蛋日志失败。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('whaledock-settings-test');
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('whaledock/native'),
            (call) async {
      if (call.method == 'filesDir') return tempDir.path;
      return null;
    });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('whaledock/native'), null);
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  testWidgets('通用组有「引擎参数」入口，点开进入引擎参数页', (tester) async {
    // 加高视口：设置页六段分组一次全部渲染，滚动位置不影响入口点击
    tester.view.physicalSize = const Size(900, 2200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(home: SettingsPage(runner: FakeRunner())),
    );
    await tester.pumpAndSettle();

    expect(find.text('通用'), findsOneWidget);
    expect(find.text('引擎参数'), findsOneWidget);

    await tester.tap(find.text('引擎参数'));
    await tester.pumpAndSettle();

    expect(find.byType(EngineParamsPage), findsOneWidget);
    // 未运行引擎时给出可读原因，而不是空白页
    expect(find.textContaining('引擎未运行'), findsOneWidget);

    // 收起页面：设置页的余额轮询定时器要随组件销毁一起取消
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
