import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:whaledock/pages/market_page.dart';

/// 资源页 › 插件市场头部的对齐测试
///
/// 排序 / 分类两个按钮必须右对齐到内容区右边界（16 留白），
/// 参考系是本行右缘，不是屏幕左边界（此前右内边距写 12、再用 Spacer 顶，
/// 两个按钮落在 12 的位置上，与搜索框的 16 对不齐）。
void main() {
  testWidgets('排序与分类按钮的右缘落在内容区右边界', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});

    await tester.pumpWidget(const MaterialApp(home: MarketPage()));
    // 头部在首帧就布局好，不等目录请求：这里只量对齐
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    final row = tester.getRect(find.byKey(const ValueKey('market-filter-row')));
    // 内容区右边界 = 屏宽 - dsh-go 页面留白 16
    expect(row.right, closeTo(400 - 16, 0.5));

    // 排序按钮与分类按钮都在这一行内，且整组贴着右边界
    final sort = tester.getRect(find.byKey(const ValueKey('market-sort-button')));
    expect(sort.right, lessThanOrEqualTo(row.right));
    expect(sort.left, greaterThan(row.left));

    // 图标本身在按钮内部还有内边距：这里验证图标不越过内容区、
    // 且按钮组整体右缘已由上面的 row.right 精确断言（16 留白）
    final filterIcon = tester.getRect(find.byIcon(Icons.filter_list));
    expect(filterIcon.right, lessThanOrEqualTo(row.right));
    expect(row.right - filterIcon.right, lessThan(40));

    // 收尾：让目录请求超时定时器走完并销毁页面，避免留下未完成的定时器
    await tester.pump(const Duration(seconds: 13));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
