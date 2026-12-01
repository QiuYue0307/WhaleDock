/// 间距标尺：页面只从这里取
///
/// 取 dsh-go 的真实几何（`ref/dsh-go/app/lib/ui/theme/shapes.dart:62` 的
/// `AppSpace` 与 `ui/common/tile_grid.dart:98-100` 的 `FeatureCard`）：
/// 页面左右留白 16，磁贴间距 12，磁贴内边距 14，磁贴最小高度 112。
abstract final class AppSpacing {
  static const x1 = 2.0;
  static const x2 = 4.0;
  static const x3 = 6.0;
  static const x4 = 8.0;
  static const x5 = 10.0;
  static const x6 = 12.0;
  static const x8 = 16.0;
  static const x10 = 20.0;
  static const x12 = 24.0;

  /// 页面左右留白（dsh-go `AppSpace.gutter`）
  static const gutter = 16.0;

  static const page = 12.0;
  static const card = 12.0;
  static const section = 16.0;

  // ── 磁贴（设置页 / 鲸坞页的功能卡） ──────────────────────────
  /// 磁贴之间、以及组的上下间距
  static const tileGap = 12.0;

  /// 磁贴四周内边距（dsh-go `FeatureCard.padding`）
  static const tilePadding = 14.0;

  /// 磁贴最小高度：单行标题与两行标题的卡在这种高度下比例一致
  static const tileMinHeight = 112.0;

  /// 磁贴图形槽边长（圆底）
  static const tileGlyph = 36.0;

  /// 图形槽里的图标
  static const tileGlyphIcon = 19.0;
}
