import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../theme.dart';
import 'nine_grid_icon.dart';
import 'whale_icon.dart';

/// 导航图标：未选中时为单色深灰，选中时使用彩色 SVG 并播放 520ms 动画
const _idle = Color(0xFF4B5563);
/// 三个导航图标的动画统一时长：太快看不清，太慢显拖沓
const _dur = Duration(milliseconds: 800);

class _SvgIcon extends StatelessWidget {
  final String asset;
  final double size;
  final Color? tint;
  const _SvgIcon({required this.asset, required this.size, this.tint});

  @override
  Widget build(BuildContext context) {
    return SvgPicture.asset(
      asset,
      width: size,
      height: size,
      colorFilter: tint == null ? null : ColorFilter.mode(tint!, BlendMode.srcIn),
    );
  }
}

/// DSH 图标：鲸鱼浮出水面
class WaveWhaleIcon extends StatefulWidget {
  final bool selected;
  final double size;
  const WaveWhaleIcon({super.key, required this.selected, this.size = 24});

  @override
  State<WaveWhaleIcon> createState() => _WaveWhaleIconState();
}

class _WaveWhaleIconState extends State<WaveWhaleIcon>
    with SingleTickerProviderStateMixin {
  // 0 ~ 0.45 波浪下沉 + 上浪淡出；0.35 ~ 1.0 半张鲸鱼浮出
  late final AnimationController _c =
      AnimationController(vsync: this, duration: _dur);

  @override
  void initState() {
    super.initState();
    if (widget.selected) _c.value = 1;
  }

  @override
  void didUpdateWidget(covariant WaveWhaleIcon old) {
    super.didUpdateWidget(old);
    if (widget.selected && !old.selected) _c.forward(from: 0);
    if (!widget.selected && old.selected) _c.value = 0;
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) => CustomPaint(
          painter: _WhaleSeaIconPainter(
            t: Curves.easeOutCubic.transform(_c.value),
            selected: widget.selected,
            color: WhaleColors.blue,
          ),
        ),
      ),
    );
  }
}

/// 鲸坞图标：两道浪 → 一起下沉、上浪淡出 → 半张鲸鱼从水下浮出
///
/// 轮廓照 DeepSeek 图标（圆背、短鳍、上翘的尾叶），颜色用主题蓝。
class _WhaleSeaIconPainter extends CustomPainter {
  final double t;
  final bool selected;
  final Color color;

  _WhaleSeaIconPainter({
    required this.t,
    required this.selected,
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // 未选中：只画两道浪
    // 鲸是大家伙，水面只为呼吸露一点：下沉与浮出都收得很小
    final sink = h * 0.12 * Curves.easeInOutCubic.transform(t);
    final upperFade = (1 - (t / 0.45).clamp(0.0, 1.0)).clamp(0.0, 1.0);

    _wave(canvas, w, h, y: h * 0.58 + sink, amp: h * 0.055,
        paint: Paint()
          ..color = color.withOpacity(0.55 * upperFade)
          ..style = PaintingStyle.stroke
          ..strokeWidth = size.width * 0.075
          ..strokeCap = StrokeCap.round);
    _wave(canvas, w, h, y: h * 0.74 + sink, amp: h * 0.045,
        paint: Paint()
          ..color = color.withOpacity(0.85)
          ..style = PaintingStyle.stroke
          ..strokeWidth = size.width * 0.075
          ..strokeCap = StrokeCap.round);

    if (!selected) return;

    // 鲸鱼浮出：0.35 → 1.0
    final rise = ((t - 0.35) / 0.65).clamp(0.0, 1.0);
    if (rise <= 0) return;
    final lift = (1 - Curves.easeOutCubic.transform(rise)) * h * 0.30;
    canvas.save();
    // 只露水面以上的一半
    canvas.clipRect(Rect.fromLTWH(0, 0, w, h * 0.74 + sink));
    canvas.translate(0, lift);
    _whale(canvas, w, h, rise);
    canvas.restore();
  }

  void _wave(Canvas canvas, double w, double h,
      {required double y, required double amp, required Paint paint}) {
    final p = Path()..moveTo(-w * 0.05, y);
    for (var i = 1; i <= 18; i++) {
      final x = -w * 0.05 + w * 1.1 * i / 18;
      p.lineTo(x, y + (i.isEven ? -amp : amp) * 0.9);
    }
    canvas.drawPath(p, paint);
  }

  /// 半张鲸鱼：圆背 + 短胸鳍 + 上翘尾叶（DeepSeek 图标的轮廓语言）
  void _whale(Canvas canvas, double w, double h, double p) {
    final body = Path()
      // 从左下起笔，沿圆背到右上的尾叶
      ..moveTo(w * 0.10, h * 0.96)
      ..cubicTo(w * 0.08, h * 0.50, w * 0.36, h * 0.30, w * 0.60, h * 0.34)
      ..cubicTo(w * 0.74, h * 0.36, w * 0.84, h * 0.44, w * 0.88, h * 0.50)
      // 尾叶上翘
      ..lineTo(w * 0.99, h * 0.36)
      ..cubicTo(w * 0.96, h * 0.55, w * 0.92, h * 0.68, w * 0.82, h * 0.80)
      // 腹部回到起点
      ..cubicTo(w * 0.66, h * 0.98, w * 0.34, h * 1.04, w * 0.10, h * 0.96)
      ..close();
    canvas.drawPath(
      body,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [color, color.withOpacity(0.78)],
        ).createShader(Rect.fromLTWH(0, 0, w, h)),
    );
    // 眼睛：留一点白点，缩到 22px 也认得出是鲸
    canvas.drawCircle(
      Offset(w * 0.34, h * 0.52),
      w * 0.055,
      Paint()..color = Colors.white.withOpacity(0.92),
    );
  }

  @override
  bool shouldRepaint(covariant _WhaleSeaIconPainter old) =>
      old.t != t || old.selected != selected || old.color != color;
}

/// 工作台图标：九宫格
class GridWorkbenchIcon extends StatefulWidget {
  final bool selected;
  final double size;
  const GridWorkbenchIcon({super.key, required this.selected, this.size = 24});

  @override
  State<GridWorkbenchIcon> createState() => _GridWorkbenchIconState();
}

class _GridWorkbenchIconState extends State<GridWorkbenchIcon>
    with TickerProviderStateMixin {
  /// 入场缩放用的控制器（沿用原来的 520ms）
  late final AnimationController _c =
      AnimationController(vsync: this, duration: _dur);

  /// 顶部三格依次点亮：一格 180ms，三格一轮 540ms，**走一遍就停**。
  /// 之前做成循环播放，看起来像「正在加载」，不符合要求
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: _dur,
  );

  @override
  void initState() {
    super.initState();
    if (widget.selected) {
      _c.value = 1;
      _pulse.forward(from: 0);
    }
  }

  @override
  void didUpdateWidget(covariant GridWorkbenchIcon old) {
    super.didUpdateWidget(old);
    if (widget.selected && !old.selected) {
      _c.forward(from: 0);
      _pulse.forward(from: 0);
    }
    if (!widget.selected && old.selected) {
      _c.value = 0;
      _pulse.stop();
      _pulse.value = 0;
    }
  }

  @override
  void dispose() {
    _c.dispose();
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.selected) {
      return NineGridIcon(size: widget.size, color: _idle, filled: false);
    }
    return AnimatedBuilder(
      animation: Listenable.merge([_c, _pulse]),
      builder: (context, _) {
        final t = Curves.easeOutBack.transform(_c.value.clamp(0.0, 1.0));
        final scale = 1 + 0.06 * (1 - (_c.value - 0.6).abs() * 1.6).clamp(0.0, 1.0);
        // 左上 → 上中 → 右上，依次亮一下，同一时刻只有一格
        final step = (_pulse.value * 3).floor().clamp(0, 2);
        return Transform.scale(
          scale: t <= 0 ? 1 : scale,
          child: NineGridIcon(
            size: widget.size,
            color: WhaleColors.blue,
            filled: true,
            highlight: step,
          ),
        );
      },
    );
  }
}

/// 设置图标：单齿轮；选中时右侧附加一个不小于主齿轮三分之一的小齿轮同步转动
class GearSettingsIcon extends StatefulWidget {
  final bool selected;
  final double size;
  const GearSettingsIcon({super.key, required this.selected, this.size = 24});

  @override
  State<GearSettingsIcon> createState() => _GearSettingsIconState();
}

class _GearSettingsIconState extends State<GearSettingsIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: _dur);

  @override
  void initState() {
    super.initState();
    if (widget.selected) _c.value = 1;
  }

  @override
  void didUpdateWidget(covariant GearSettingsIcon old) {
    super.didUpdateWidget(old);
    if (widget.selected && !old.selected) _c.forward(from: 0);
    if (!widget.selected && old.selected) _c.value = 0;
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final big = widget.size * 0.82;          // 主齿轮不占满整格
    final small = widget.size * 0.42;        // 尺寸不小于主齿轮的三分之一
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) {
        if (!widget.selected) {
          return Transform.scale(
            scale: 1,
            child: _SvgIcon(asset: 'assets/icons/gear.svg', size: big, tint: _idle),
          );
        }
        final t = Curves.easeInOut.transform(_c.value.clamp(0.0, 1.0));
        return SizedBox(
          width: widget.size,
          height: widget.size,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Transform.rotate(
                angle: t * math.pi * 0.5,
                child: _SvgIcon(asset: 'assets/icons/gear.svg', size: big),
              ),
              Positioned(
                right: -widget.size * 0.06,
                bottom: -widget.size * 0.02,
                child: Opacity(
                  opacity: t,
                  child: Transform.rotate(
                    angle: -t * math.pi * 1.2,
                    child: _SvgIcon(asset: 'assets/icons/gear.svg', size: small),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// 预览用：九宫格在「第 n 格亮」时的静态样子（与选中态同一套绘制）
class GridWorkbenchPreview extends StatelessWidget {
  /// null = 都不亮（刚选中瞬间）
  final int? highlight;
  final double size;
  const GridWorkbenchPreview({super.key, this.highlight, this.size = 56});

  @override
  Widget build(BuildContext context) {
    return NineGridIcon(
      size: size,
      color: WhaleColors.blue,
      filled: true,
      highlight: highlight,
    );
  }
}
