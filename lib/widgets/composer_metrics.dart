import '../theme/tokens.dart';

/// 输入区加号面板的几何：4 个磁贴一行，等比铺满
///
/// 单独抽成纯函数，便于用测试守住窄屏（360dp）与系统大字号下的布局。
double plusTileWidth(
  double screenWidth, {
  int perRow = 4,
  double padding = WD.pagePadding,
  double gap = WD.gap10,
}) {
  final usable = screenWidth - padding * 2 - gap * (perRow - 1);
  return usable / perRow;
}
