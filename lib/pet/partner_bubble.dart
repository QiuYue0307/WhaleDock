import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/painting.dart';

import '../theme.dart';
import '../theme/tokens.dart';

/// 气泡触发来源：同一套气泡组件，不同来源只决定文本池与语义
enum PartnerBubbleKind { click, egg, broadcast, keyboard }

/// 一颗气泡的定位结果
class PartnerBubbleSpot {
  final double left;
  final double top;
  final Alignment origin;

  const PartnerBubbleSpot(this.left, this.top, this.origin);
}

/// 把气泡放在伙伴周围：先测量实际尺寸，再在上下左右四个候选里，
/// 选不越界且离伙伴最近的位置；都放不下时 clamp 到安全区。
///
/// 这是唯一的气泡定位实现，点击/彩蛋/播报/键盘提示共用。
PartnerBubbleSpot placePartnerBubble({
  required Rect anchor,
  required Size bubble,
  required Rect safe,
  double gap = 8,
}) {
  final candidates = <(Rect, Alignment)>[
    (
      Rect.fromLTWH(
        anchor.center.dx - bubble.width / 2,
        anchor.top - gap - bubble.height,
        bubble.width,
        bubble.height,
      ),
      Alignment.bottomCenter,
    ),
    (
      Rect.fromLTWH(
        anchor.right + gap,
        anchor.center.dy - bubble.height / 2,
        bubble.width,
        bubble.height,
      ),
      Alignment.centerLeft,
    ),
    (
      Rect.fromLTWH(
        anchor.left - gap - bubble.width,
        anchor.center.dy - bubble.height / 2,
        bubble.width,
        bubble.height,
      ),
      Alignment.centerRight,
    ),
    (
      Rect.fromLTWH(
        anchor.center.dx - bubble.width / 2,
        anchor.bottom + gap,
        bubble.width,
        bubble.height,
      ),
      Alignment.topCenter,
    ),
  ];
  bool fits(Rect r) =>
      r.left >= safe.left &&
      r.top >= safe.top &&
      r.right <= safe.right &&
      r.bottom <= safe.bottom;
  final fitting = candidates.where((c) => fits(c.$1)).toList();
  if (fitting.isNotEmpty) {
    final anchorCenter = anchor.center;
    fitting.sort((a, b) {
      final da = (a.$1.center - anchorCenter).distanceSquared;
      final db = (b.$1.center - anchorCenter).distanceSquared;
      return da.compareTo(db);
    });
    final best = fitting.first.$1;
    return PartnerBubbleSpot(best.left, best.top, fitting.first.$2);
  }
  // 都放不下：取溢出最少的方向，再 clamp
  Rect? best;
  Alignment origin = Alignment.bottomCenter;
  var leastOverflow = double.infinity;
  for (final c in candidates) {
    final r = c.$1;
    final overflow = math.max(0.0, safe.left - r.left) +
        math.max(0.0, r.right - safe.right) +
        math.max(0.0, safe.top - r.top) +
        math.max(0.0, r.bottom - safe.bottom);
    if (overflow < leastOverflow) {
      leastOverflow = overflow;
      best = r;
      origin = c.$2;
    }
  }
  final r = best!;
  return PartnerBubbleSpot(
    (r.left).clamp(safe.left, math.max(safe.left, safe.right - bubble.width)),
    (r.top).clamp(safe.top, math.max(safe.top, safe.bottom - bubble.height)),
    origin,
  );
}

/// 渲染一颗气泡；返回 Positioned，由宿主的 Stack 承载
Widget buildPartnerBubble({
  required BuildContext context,
  required String text,
  required PartnerBubbleKind kind,
  required Rect anchor,
  required Rect safe,
}) {
  const maxWidth = 220.0;
  const padH = 12.0;
  const padV = 8.0;
  final style = TextStyle(
    fontSize: 12,
    height: 1.4,
    fontWeight: FontWeight.w400,
    color: WhaleColors.textPrimary,
    decoration: TextDecoration.none,
  );
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
    maxLines: 2,
    ellipsis: '…',
    textScaler: MediaQuery.textScalerOf(context),
  )..layout(maxWidth: maxWidth - padH * 2);
  final bubble = Size(
    math.min(maxWidth, painter.width + padH * 2),
    painter.height + padV * 2,
  );
  final spot = placePartnerBubble(
    anchor: anchor,
    bubble: bubble,
    safe: safe,
  );
  final reduceMotion = MediaQuery.disableAnimationsOf(context);
  return Positioned(
    left: spot.left,
    top: spot.top,
    child: IgnorePointer(
      child: TweenAnimationBuilder<double>(
        key: ValueKey('$kind-$text'),
        tween: Tween<double>(begin: reduceMotion ? 1 : 0, end: 1),
        duration: Duration(milliseconds: reduceMotion ? 0 : 180),
        curve: Curves.easeOutCubic,
        builder: (context, t, child) => Opacity(
          opacity: t.clamp(0.0, 1.0),
          child: Transform.scale(
            scale: reduceMotion ? 1 : 0.94 + 0.06 * t,
            alignment: spot.origin,
            child: child,
          ),
        ),
        child: Semantics(
          container: true,
          liveRegion: true,
          label: text,
          excludeSemantics: true,
          child: Container(
            constraints: const BoxConstraints(maxWidth: maxWidth),
            padding: const EdgeInsets.symmetric(horizontal: padH, vertical: padV),
            decoration: BoxDecoration(
              color: WhaleColors.surface,
              borderRadius: BorderRadius.circular(WD.buttonRadius + 2),
              border: Border.all(color: WhaleColors.divider),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x1A000000),
                  blurRadius: 10,
                  offset: Offset(0, 3),
                ),
              ],
            ),
            child: Text(text, maxLines: 2, overflow: TextOverflow.ellipsis, style: style),
          ),
        ),
      ),
    ),
  );
}
