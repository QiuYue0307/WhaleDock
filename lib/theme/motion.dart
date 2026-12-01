import 'package:flutter/material.dart';

import '../design/tokens/motion.dart';

/// 动效统一入口：时长、曲线、系统关闭动画时的降级
///
/// 页面里不要直接写 Duration；统一从这里取，系统开启「关闭动画」时全部归零。
class AppMotion {
  const AppMotion._();

  static const Duration press = MotionTokens.press;
  static const Duration fast = MotionTokens.fast;
  static const Duration standard = MotionTokens.standard;
  static const Duration fold = MotionTokens.standard;
  static const Duration capsule = MotionTokens.slow;

  static const Curve enter = MotionTokens.enter;
  static const Curve exit = MotionTokens.exit;
  static const Curve collapse = MotionTokens.enter;

  /// 轻微 overshoot 的弹簧感，用于按压回弹/卡片落位
  static const Curve spring = MotionTokens.spring;

  /// 系统关闭动画时返回 0；其余情况返回基准时长
  static Duration of(BuildContext? context, Duration base) {
    if (context == null) return base;
    final disabled = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    return disabled ? Duration.zero : base;
  }
}
