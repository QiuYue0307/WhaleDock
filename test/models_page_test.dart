import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:whaledock/pages/models_page.dart';

void main() {
  testWidgets('模型页没有渠道时引导添加，添加按钮存在', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const MaterialApp(home: ModelsPage()));
    await tester.pumpAndSettle();
    expect(find.text('还没有渠道，先添加一个供应商'), findsOneWidget);
    expect(find.text('添加渠道'), findsOneWidget);
  });

  testWidgets('点添加渠道弹出表单', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const MaterialApp(home: ModelsPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加渠道'));
    await tester.pumpAndSettle();
    expect(find.text('渠道名称'), findsOneWidget);
    expect(find.text('API 地址'), findsOneWidget);
  });
}
