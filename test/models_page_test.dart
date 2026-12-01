import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:whaledock/pages/models_page.dart';

void main() {
  testWidgets('模型页没有渠道时给出说明、空态与添加入口', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const MaterialApp(home: ModelsPage()));
    await tester.pumpAndSettle();
    // 页面不再只有一行文字：说明 + 默认模型卡 + 渠道空态 + 添加入口
    expect(find.text('默认模型'), findsOneWidget);
    expect(find.text('渠道'), findsOneWidget);
    expect(find.text('还没有渠道'), findsOneWidget);
    expect(find.text('添加渠道'), findsOneWidget);
  });

  testWidgets('点添加渠道弹出固定宽度的表单', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const MaterialApp(home: ModelsPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加渠道'));
    await tester.pumpAndSettle();
    expect(find.text('渠道名称'), findsOneWidget);
    expect(find.text('API 地址'), findsOneWidget);
    // 弹窗内容固定 320 宽：换模型/换供应商不会改变弹窗宽度
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byWidgetPredicate(
          (w) => w is SizedBox && w.width == 320,
        ),
      ),
      findsOneWidget,
    );
  });
}
