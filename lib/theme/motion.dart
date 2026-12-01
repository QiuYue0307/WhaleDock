import 'package:flutter/material.dart';

/// 动效统一入口：时长、曲线、系统关闭动画时的降级
///
/// 页面里不要直接写 Duration；统一从这里取，系统开启「关闭动画」时全部归零。
class AppMotion {
  const AppMotion._();

  static const Duration press = Duration(milliseconds: 90);
  static const Duration fast = Duration(milliseconds: 160);
  static const Duration standard = Duration(milliseconds: 240);
  static const Duration fold = Duration(milliseconds: 280);
  static const Duration capsule = Duration(milliseconds: 340);

  static const Curve enter = Curves.easeOutCubic;
  static const Curve exit = Curves.easeInCubic;
  static const Curve collapse = Curves.easeInOutCubic;

  /// 轻微 overshoot 的弹簧感，用于按压回弹/卡片落位
  static const Curve spring = Curves.easeOutBack;

  /// 系统关闭动画时返回 0；其余情况返回基准时长
  static Duration of(BuildContext? context, Duration base) {
    if (context == null) return base;
    final disabled = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    return disabled ? Duration.zero : base;
  }
}
