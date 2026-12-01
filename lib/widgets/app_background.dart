import 'package:flutter/material.dart';

import '../theme.dart';

/// 全局背景：一层极淡的竖向渐变，替代纯色底
///
/// 深色取 dsh-go 的夜面色阶（`ref/dsh-go/app/lib/ui/theme/palette.dart:73-77`
/// 的 `nightTop` / `nightBottom`）：明度 0.23 左右，比纯黑亮一档；
/// 浅色取晨雾蓝的渐变（同文件 `mistTop` / `mistBottom`）。
/// 只在主界面与内嵌页用；二级页保持纯色，避免整屏花。
class AppBackground extends StatelessWidget {
  final Widget child;

  const AppBackground({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final dark = WhaleTheme.isDark;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: WhaleColors.bg,
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: dark
              ? const [Color(0xFF1D222C), Color(0xFF1C1F28), Color(0xFF1B1C23)]
              : const [Color(0xFFEBF1FE), Color(0xFFF3F5FB), Color(0xFFF6F7FC)],
          stops: const [0.0, 0.55, 1.0],
        ),
      ),
      child: child,
    );
  }
}
