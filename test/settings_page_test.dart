import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:whaledock/pages/account_page.dart';
import 'package:whaledock/pages/engine_params_page.dart';
import 'package:whaledock/pages/settings_page.dart';
import 'package:whaledock/runner.dart';

/// 设置页冒烟：账户入口指向 DSH 账户页，「通用 › 引擎参数」入口指向引擎参数页
///
/// 两条路径都不依赖引擎与网络：未填 Key 时账户页不查余额；
/// 引擎未运行时引擎参数页只显示原因。文件目录走 mock 通道。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<void> pumpSettings(WidgetTester tester) async {
    // 加高视口：各分组一次全部渲染，入口点击不受滚动位置影响
    tester.view.physicalSize = const Size(900, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(home: SettingsPage(runner: FakeRunner())),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('设置页账户入口是「登录 DSH」，点开进入 DSH 账户页', (tester) async {
    await pumpSettings(tester);

    expect(find.text('登录 DSH'), findsOneWidget);
    expect(find.text('添加模型'), findsOneWidget);
    // 账户入口不再把余额写在选项页
    expect(find.text('DSH 账户'), findsNothing);

    await tester.tap(find.text('登录 DSH'));
    await tester.pumpAndSettle();

    expect(find.byType(AccountPage), findsOneWidget);
    expect(find.text('DSH 账户'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('通用组有「引擎参数」入口，点开进入引擎参数页', (tester) async {
    await pumpSettings(tester);

    expect(find.text('通用'), findsOneWidget);
    expect(find.text('引擎参数'), findsOneWidget);

    await tester.tap(find.text('引擎参数'));
    await tester.pumpAndSettle();

    expect(find.byType(EngineParamsPage), findsOneWidget);
    expect(find.text('本机引擎'), findsOneWidget);
    expect(find.textContaining('自动启动'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
