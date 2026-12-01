import 'package:flutter/animation.dart';

/// 动效 token：页面与组件只从这里取时长/曲线
abstract final class MotionTokens {
  static const press = Duration(milliseconds: 90);
  static const fast = Duration(milliseconds: 160);
  static const standard = Duration(milliseconds: 240);
  static const page = Duration(milliseconds: 300);
  static const slow = Duration(milliseconds: 480);

  static const enter = Curves.easeOutCubic;
  static const exit = Curves.easeInCubic;
  static const spring = Curves.easeOutBack;
}
