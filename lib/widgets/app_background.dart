import 'package:flutter/material.dart';

import '../theme.dart';

/// 全局背景：很淡的渐变 + 两团光晕，替代纯色底
///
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
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: dark
              ? const [Color(0xFF11151C), Color(0xFF161E2B), Color(0xFF10151F)]
              : const [Color(0xFFF8F9FC), Color(0xFFF0F3F9), Color(0xFFF6F7FA)],
          stops: const [0.0, 0.6, 1.0],
        ),
      ),
      child: Stack(
        children: [
          Positioned.fill(child: child),
        ],
      ),
    );
  }
}

class _Glow extends StatelessWidget {
  final double size;
  final Color color;

  const _Glow({required this.size, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(
          colors: [color, color.withOpacity(0)],
          stops: const [0.0, 1.0],
        ),
      ),
    );
  }
}
