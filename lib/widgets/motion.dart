import 'dart:async';

import 'package:flutter/material.dart';

import '../theme/motion.dart';

/// 首次出现：淡入 + 上移，逐项错开；系统关动画时直接显示
class AppearOnce extends StatefulWidget {
  final Widget child;
  final int index;
  final Duration base;

  const AppearOnce({
    super.key,
    required this.child,
    this.index = 0,
    this.base = AppMotion.standard,
  });

  @override
  State<AppearOnce> createState() => _AppearOnceState();
}

class _AppearOnceState extends State<AppearOnce> {
  bool _shown = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    final delay = Duration(milliseconds: (widget.index.clamp(0, 12)) * 24);
    _timer = Timer(delay, () {
      if (mounted) setState(() => _shown = true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final d = AppMotion.of(context, widget.base);
    if (d == Duration.zero) return widget.child;
    return AnimatedOpacity(
      opacity: _shown ? 1 : 0,
      duration: d,
      curve: AppMotion.enter,
      child: AnimatedSlide(
        offset: _shown ? Offset.zero : const Offset(0, 0.03),
        duration: d,
        curve: AppMotion.spring,
        child: widget.child,
      ),
    );
  }
}

/// 可按压的卡片/按钮：按下缩到 0.97，松手回弹；系统关动画时不动
class Pressable extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;

  const Pressable({super.key, required this.child, this.onTap});

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final d = AppMotion.of(context, AppMotion.press);
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTapDown: (_) => setState(() => _down = true),
      onTapCancel: () => setState(() => _down = false),
      onTapUp: (_) => setState(() => _down = false),
      onTap: widget.onTap,
      child: AnimatedScale(
        scale: _down ? 0.97 : 1,
        duration: d,
        curve: AppMotion.enter,
        child: widget.child,
      ),
    );
  }
}
