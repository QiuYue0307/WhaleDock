import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme.dart';
import '../theme/tokens.dart';

/// 气泡触发来源：同一套气泡组件，不同来源只决定文本池与语义
enum PartnerBubbleKind { click, egg, broadcast, keyboard }

enum _BubbleSide { top, right, left, bottom }

/// 唯一的气泡渲染层。宿主把它放进全屏 Stack；文本变化、伙伴移动、
/// 安全区变化都在这里统一处理，不把定位逻辑散到调用方。
class PartnerBubbleOverlay extends StatefulWidget {
  final String? text;
  final PartnerBubbleKind kind;
  final Rect anchor;
  final Rect safe;

  const PartnerBubbleOverlay({
    super.key,
    required this.text,
    required this.kind,
    required this.anchor,
    required this.safe,
  });

  @override
  State<PartnerBubbleOverlay> createState() => _PartnerBubbleOverlayState();
}

class _PartnerBubbleOverlayState extends State<PartnerBubbleOverlay> {
  static const _gap = 8.0;
  static const _maxWidth = 220.0;
  static const _padH = 12.0;
  static const _padV = 8.0;
  static final _style = TextStyle(
    fontSize: 12,
    height: 1.4,
    fontWeight: FontWeight.w400,
    color: WhaleColors.textPrimary,
    decoration: TextDecoration.none,
  );

  String? _shownText;
  _BubbleSide _side = _BubbleSide.top;
  bool _visible = false;
  Timer? _hideTimer;

  @override
  void initState() {
    super.initState();
    _shownText = widget.text;
    _visible = widget.text != null;
  }

  @override
  void didUpdateWidget(covariant PartnerBubbleOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.text != null && widget.text != _shownText) {
      _hideTimer?.cancel();
      setState(() {
        _shownText = widget.text;
        _visible = true;
      });
    } else if (widget.text == null && _visible) {
      // 不立刻抹掉：先淡出，再卸掉文字，避免硬切
      setState(() => _visible = false);
      _hideTimer?.cancel();
      _hideTimer = Timer(const Duration(milliseconds: 180), () {
        if (mounted) setState(() => _shownText = null);
      });
    }
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    super.dispose();
  }

  Size _measure(BuildContext context, double maxWidth) {
    final painter = TextPainter(
      text: TextSpan(text: _shownText ?? '', style: _style),
      textDirection: TextDirection.ltr,
      maxLines: 2,
      ellipsis: '…',
      textScaler: MediaQuery.textScalerOf(context),
    )..layout(maxWidth: maxWidth - _padH * 2);
    return Size(
      math.min(maxWidth, painter.width + _padH * 2),
      painter.height + _padV * 2,
    );
  }

  Rect _rectFor(_BubbleSide side, Size b, Rect a) {
    return switch (side) {
      _BubbleSide.top => Rect.fromLTWH(
          a.center.dx - b.width / 2,
          a.top - _gap - b.height,
          b.width,
          b.height,
        ),
      _BubbleSide.right => Rect.fromLTWH(
          a.right + _gap,
          a.center.dy - b.height / 2,
          b.width,
          b.height,
        ),
      _BubbleSide.left => Rect.fromLTWH(
          a.left - _gap - b.width,
          a.center.dy - b.height / 2,
          b.width,
          b.height,
        ),
      _BubbleSide.bottom => Rect.fromLTWH(
          a.center.dx - b.width / 2,
          a.bottom + _gap,
          b.width,
          b.height,
        ),
    };
  }

  bool _fits(Rect r, Rect safe) =>
      r.left >= safe.left &&
      r.top >= safe.top &&
      r.right <= safe.right &&
      r.bottom <= safe.bottom;

  /// 先守住上次的方向，放不下再 flip；不因为文字长短重新选边。
  _BubbleSide _chooseSide(Size b, Rect a, Rect safe) {
    final order = <_BubbleSide>[
      _side,
      for (final s in _BubbleSide.values)
        if (s != _side) s,
    ];
    for (final side in order) {
      final r = _rectFor(side, b, a);
      if (_fits(r, safe)) return side;
    }
    return _side;
  }

  @override
  Widget build(BuildContext context) {
    final text = _shownText;
    if (text == null) return const SizedBox.shrink();
    final maxW = math.min(_maxWidth, widget.safe.width - 24);
    final b = _measure(context, maxW);
    _side = _chooseSide(b, widget.anchor, widget.safe);
    var r = _rectFor(_side, b, widget.anchor);
    // 屏幕边缘挤压：先把整个气泡平移回安全区，不换边、不瞬移
    final left = r.left.clamp(
      widget.safe.left,
      math.max(widget.safe.left, widget.safe.right - b.width),
    ).toDouble();
    final top = r.top.clamp(
      widget.safe.top,
      math.max(widget.safe.top, widget.safe.bottom - b.height),
    ).toDouble();
    final origin = switch (_side) {
      _BubbleSide.top => Alignment.bottomCenter,
      _BubbleSide.right => Alignment.centerLeft,
      _BubbleSide.left => Alignment.centerRight,
      _BubbleSide.bottom => Alignment.topCenter,
    };
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final duration = reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 180);
    return AnimatedPositioned(
      duration: duration,
      curve: Curves.easeOutCubic,
      left: left,
      top: top,
      child: IgnorePointer(
        child: AnimatedOpacity(
          opacity: _visible ? 1 : 0,
          duration: reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 160),
          curve: Curves.easeOut,
          child: AnimatedScale(
            scale: _visible ? 1 : 0.96,
            alignment: origin,
            duration: duration,
            curve: Curves.easeOutCubic,
            child: Container(
              constraints: BoxConstraints(maxWidth: maxW),
              padding: const EdgeInsets.symmetric(
                horizontal: _padH,
                vertical: _padV,
              ),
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
              child: AnimatedSwitcher(
                duration: reduceMotion
                    ? Duration.zero
                    : const Duration(milliseconds: 120),
                child: Text(
                  text,
                  key: ValueKey('$text-${widget.kind}'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: _style,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
