import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whaledock/design/components/overview_card.dart';
import 'package:whaledock/design/components/tile_grid.dart';

/// 几何测试：设置页的磁贴与概览卡
///
/// 几何值来自 dsh-go 的 `TileGrid` / `FeatureCard`
/// （`ref/dsh-go/app/lib/ui/common/tile_grid.dart:8-100`）与 `OverviewCard`
/// （`ref/dsh-go/app/lib/ui/common/overview_card.dart:22-30`）。
/// 这里只量布局，不依赖引擎、网络或主题存储。
Widget _host(Widget child) => MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(width: 360, child: child),
        ),
      ),
    );

List<Rect> _cardRects(WidgetTester tester) {
  final finder = find.byType(FeatureCard);
  return [
    for (var i = 0; i < finder.evaluate().length; i++) tester.getRect(finder.at(i)),
  ];
}

void main() {
  testWidgets('两列等宽、同行等高、右缘对齐内容区', (tester) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_host(TileGrid(children: [
      FeatureCard(
        icon: Icons.pets_outlined,
        title: '宠物',
        subtitle: '浮在应用上的鲸鲸设置',
        onTap: () {},
      ),
      FeatureCard(
        icon: Icons.record_voice_over_outlined,
        title: '语音',
        subtitle: '朗读与语速',
        onTap: () {},
      ),
      FeatureCard(
        icon: Icons.forum_outlined,
        title: 'QQ 接入',
        subtitle: '连接远程 OneBot',
        onTap: () {},
      ),
      FeatureCard(
        icon: Icons.verified_user_outlined,
        title: '系统权限',
        subtitle: '各项功能用到的系统权限',
        onTap: () {},
      ),
      FeatureCard(
        icon: Icons.description_outlined,
        title: '日志',
        subtitle: '历史运行日志',
        onTap: () {},
      ),
    ])));
    await tester.pumpAndSettle();

    final grid = tester.getRect(find.byType(TileGrid));
    final rects = _cardRects(tester);
    expect(rects, hasLength(5));

    // 两列等宽：各占 (内容宽 - 列距) / 2，不按内容比例分配
    expect(rects[0].width, closeTo((360 - 12) / 2, 0.5));
    expect(rects[1].width, closeTo(rects[0].width, 0.01));

    // 同一行等高（dsh-go：同一行的磁贴等高，取较高的那块）
    expect(rects[1].height, closeTo(rects[0].height, 0.01));
    expect(rects[3].height, closeTo(rects[2].height, 0.01));

    // 卡片都不矮于 dsh-go 的最小高度
    for (final r in rects) {
      expect(r.height, greaterThanOrEqualTo(FeatureCard.minHeight - 0.01));
    }

    // 左缘贴内容区左边，右缘贴内容区右边：右对齐不参考屏幕左边
    expect(rects[0].left, closeTo(grid.left, 0.01));
    expect(rects[1].right, closeTo(grid.right, 0.01));

    // 列距 12
    expect(rects[1].left - rects[0].right, closeTo(12, 0.01));

    // 最后一行只有一张：保持半宽，绝不拉成整行
    expect(rects[4].width, closeTo(rects[0].width, 0.01));
    expect(rects[4].right, lessThan(grid.right - 1));
  });

  testWidgets('概览卡：图形位 52、文字左缘 82、整卡可点', (tester) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    var tapped = false;
    await tester.pumpWidget(_host(OverviewCard(
      leading: const OverviewGlyph(Icons.account_circle_outlined),
      title: '登录 DSH',
      subtitle: '填写 DeepSeek API Key 后即可对话',
      onTap: () => tapped = true,
    )));
    await tester.pumpAndSettle();

    final card = tester.getRect(find.byType(OverviewCard));
    expect(card.height, closeTo(16 + OverviewCard.avatarSize + 16, 1));

    // 文字相对卡片左缘：16（内边距）+ 52（图形位）+ 14（间距）
    final cardRect = tester.getRect(find.byType(OverviewCard));
    final titleRect = tester.getRect(find.text('登录 DSH'));
    expect(titleRect.left - cardRect.left, closeTo(16 + 52 + 14, 1));

    await tester.tap(find.text('登录 DSH'));
    expect(tapped, isTrue);
  });
}
