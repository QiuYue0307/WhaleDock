import 'dart:ui';

/// 原始色板：唯一允许出现十六进制颜色值的地方
///
/// 页面与组件必须通过语义色（theme 层的 WhaleColors / AppColors）取色，
/// 不允许直接引用这里的常量。
abstract final class AppPalette {
  // 深色：深灰而非纯黑
  static const darkBg = Color(0xFF11151C);
  static const darkSurface = Color(0xFF1A202B);
  static const darkSurfaceHigh = Color(0xFF222A38);
  static const darkBorder = Color(0xFF303A4C);
  static const darkText = Color(0xFFE7EBF2);
  static const darkTextSecondary = Color(0xFF9AA6B8);

  // 浅色：暖白
  static const lightBg = Color(0xFFF6F7FA);
  static const lightSurface = Color(0xFFFFFFFF);
  static const lightBorder = Color(0xFFE1E6EF);
  static const lightText = Color(0xFF1F2430);
  static const lightTextSecondary = Color(0xFF6B7280);

  // 语义状态色
  static const okDark = Color(0xFF3DD68C);
  static const okLight = Color(0xFF22A06B);
  static const warnDark = Color(0xFFF0B44C);
  static const warnLight = Color(0xFFE8A33D);
  static const dangerDark = Color(0xFFFF7A75);
  static const dangerLight = Color(0xFFD9534F);
}
