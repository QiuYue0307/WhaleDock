import 'dart:ui';

/// 原始色板：唯一允许出现十六进制颜色值的地方
///
/// 页面与组件必须通过语义色（theme 层的 WhaleColors / AppColors）取色，
/// 不允许直接引用这里的常量。
///
/// 深色取自 dsh-go 的「深海石板」（`ref/dsh-go/app/lib/ui/theme/palette.dart:73-90`
/// 与 `ui/theme/semantic_colors.dart:273-340`）：页面 0.23–0.25 明度，卡片比页面
/// 亮一档，卡片再往上是弹层；不用纯黑，也不用纯白。
abstract final class AppPalette {
  // ══ 深色：深海石板 ═══════════════════════════════════════
  /// 页面底（dsh-go `night`）
  static const darkBg = Color(0xFF1C1F28);

  /// 卡片面（dsh-go `nightLow`）
  static const darkSurface = Color(0xFF232730);

  /// 弹层 / 菜单 / 底部弹层（dsh-go `nightContainer` 附近）
  static const darkSurfaceHigh = Color(0xFF2D323C);

  /// 分隔线与卡片描边（dsh-go `ruleDark`）
  static const darkBorder = Color(0xFF343841);

  /// 主文字（dsh-go `paper`，对页面底 ≥ 10.5）
  static const darkText = Color(0xFFE6E9F0);

  /// 次级文字（dsh-go `paperMuted`）
  static const darkTextSecondary = Color(0xFFB6BBC5);

  // ══ 浅色：晨雾蓝纸面 ═════════════════════════════════════
  static const lightBg = Color(0xFFF6F7FA);
  static const lightSurface = Color(0xFFFFFFFF);
  static const lightBorder = Color(0xFFE1E6EF);
  static const lightText = Color(0xFF1F2430);

  /// 次级文字（dsh-go `inkMuted`，对暖白 ≥ 6）
  static const lightTextSecondary = Color(0xFF4F5562);

  // ══ 语义状态色 ═══════════════════════════════════════════
  static const okDark = Color(0xFF3DD68C);
  static const okLight = Color(0xFF22A06B);
  static const warnDark = Color(0xFFF0B44C);
  static const warnLight = Color(0xFFE8A33D);
  static const dangerDark = Color(0xFFE69089);
  static const dangerLight = Color(0xFFA54743);
}
