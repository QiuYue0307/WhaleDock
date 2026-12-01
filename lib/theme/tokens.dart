import 'package:flutter/animation.dart';

import 'motion.dart';

/// 版式令牌：间距、圆角、动效时长集中在这里
///
/// 页面里散写数字会让密度逐渐失控（首页卡片越堆越密就是这么来的）。
/// 新页面一律引用这里的令牌；老页面改造时顺带替换。
class WD {
  const WD._();

  // 间距
  // 名字与值必须一致：历史页面按这套密度排版，量值时不会再猜错
  static const double gap3 = 3;
  static const double gap6 = 6;
  static const double gap10 = 10;
  static const double gap12 = 12;
  static const double gap18 = 18;

  /// 卡片之间的间距：比服务列表更松，避免一眼看着像挤在一起
  static const double cardGap = 10;
  static const double pagePadding = 12;

  // 圆角
  static const double cardRadius = 14;
  static const double buttonRadius = 10;
  static const double bubbleRadius = 12;

  // 动效：按压 90 / 快 160 / 标准 240 / 折叠 280 / 胶囊 340，统一 easeOutCubic
  static const Duration pressMs = AppMotion.press;
  static const Duration fastMs = AppMotion.fast;
  static const Duration switchMs = AppMotion.standard;
  static const Duration stdMs = AppMotion.standard;
  static const Duration expandMs = AppMotion.standard;
  static const Duration foldMs = AppMotion.fold;
  static const Duration capsuleMs = AppMotion.capsule;
  static const Duration bubbleMs = AppMotion.fast;
  static const Curve switchCurve = AppMotion.enter;

  // 字号
  static const double fontAux = 11;
  static const double fontBody = 13;
  static const double fontStrong = 15;
  static const double fontTitle = 18;
  static const double fontNumber = 22;

  /// 首屏卡片上限：超过就该收进二级页或合并
  static const int maxCardsFirstScreen = 5;
}
