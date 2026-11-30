import 'package:flutter/animation.dart';

/// 版式令牌：间距、圆角、动效时长集中在这里
///
/// 页面里散写数字会让密度逐渐失控（首页卡片越堆越密就是这么来的）。
/// 新页面一律引用这里的令牌；老页面改造时顺带替换。
class WD {
  const WD._();

  // 间距
  static const double gap4 = 3;
  static const double gap8 = 6;
  static const double gap12 = 10;
  static const double gap16 = 12;
  static const double gap24 = 18;

  /// 卡片之间的间距：比服务列表更松，避免一眼看着像挤在一起
  static const double cardGap = 10;
  static const double pagePadding = 12;

  // 圆角
  static const double cardRadius = 14;
  static const double buttonRadius = 10;
  static const double bubbleRadius = 12;

  // 动效：按压 90 / 快 160 / 标准 240 / 折叠 280 / 胶囊 340，统一 easeOutCubic
  static const Duration pressMs = Duration(milliseconds: 90);
  static const Duration fastMs = Duration(milliseconds: 160);
  static const Duration switchMs = Duration(milliseconds: 220);
  static const Duration stdMs = Duration(milliseconds: 240);
  static const Duration expandMs = Duration(milliseconds: 260);
  static const Duration foldMs = Duration(milliseconds: 280);
  static const Duration capsuleMs = Duration(milliseconds: 340);
  static const Duration bubbleMs = Duration(milliseconds: 200);
  static const Curve switchCurve = Curves.easeOutCubic;

  // 字号
  static const double fontAux = 11;
  static const double fontBody = 13;
  static const double fontStrong = 15;
  static const double fontTitle = 18;
  static const double fontNumber = 22;

  /// 首屏卡片上限：超过就该收进二级页或合并
  static const int maxCardsFirstScreen = 5;
}
