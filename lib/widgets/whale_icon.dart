import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme.dart';

/// 鲸坞图标：纯代码画的鲸鱼露头 + 水波，任意尺寸都清晰
class WhaleIcon extends StatelessWidget {
  final double size;
  final Color color;
  final bool filled;
  const WhaleIcon({
    super.key,
    this.size = 24,
    this.color = const Color(0xFF4D6BFE),
    this.filled = true,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _WhalePainter(color: color, filled: filled)),
    );
  }
}

class _WhalePainter extends CustomPainter {
  final Color color;
  final bool filled;
  _WhalePainter({required this.color, required this.filled});

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final fill = Paint()
      ..color = color
      ..isAntiAlias = true;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.085
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;
    final pen = filled ? fill : stroke;

    // 身体：一个压扁的椭圆，谁看都是鲸鱼的轮廓
    final body = Rect.fromLTWH(w * 0.08, h * 0.28, w * 0.60, h * 0.44);
    canvas.drawOval(body, pen);

    // 尾巴：两片尾叶，从身体右侧分开
    final tail = Path()
      ..moveTo(w * 0.64, h * 0.42)
      ..lineTo(w * 0.92, h * 0.26)
      ..lineTo(w * 0.84, h * 0.50)
      ..lineTo(w * 0.92, h * 0.74)
      ..lineTo(w * 0.64, h * 0.58)
      ..close();
    canvas.drawPath(tail, pen);

    // 眼睛：只有实心版才点，不然小尺寸会糊
    if (filled) {
      canvas.drawCircle(
        Offset(w * 0.24, h * 0.45),
        w * 0.048,
        Paint()..color = Colors.white,
      );
    }

    // 一道水波，托住鲸鱼
    final wave = Path()
      ..moveTo(w * 0.06, h * 0.84)
      ..quadraticBezierTo(w * 0.30, h * 0.74, w * 0.52, h * 0.84)
      ..quadraticBezierTo(w * 0.74, h * 0.94, w * 0.94, h * 0.84);
    canvas.drawPath(wave, filled ? fill : stroke);
  }

  @override
  bool shouldRepaint(covariant _WhalePainter old) =>
      old.color != color || old.filled != filled;
}

/// 导航用的鲸坞图标：未选中灰色描边，选中蓝色实心
class WhaleNavIcon extends StatelessWidget {
  final bool selected;
  final double size;
  const WhaleNavIcon({super.key, required this.selected, this.size = 24});

  @override
  Widget build(BuildContext context) {
    return WhaleIcon(
      size: size,
      filled: selected,
      color: selected ? WhaleColors.blue : const Color(0xFF4B5563),
    );
  }
}

/// 余额卡片的米饭：碗 + 饭量随余额变化
class RiceBowl extends StatelessWidget {
  final double fill; // 0..1
  final double size;
  const RiceBowl({super.key, required this.fill, this.size = 44});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _RicePainter(fill.clamp(0.02, 1.0))),
    );
  }
}

class _RicePainter extends CustomPainter {
  final double fill;
  _RicePainter(this.fill);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // 碗
    final bowlTop = h * 0.55;
    final bowl = Path()
      ..moveTo(w * 0.12, bowlTop)
      ..lineTo(w * 0.88, bowlTop)
      ..quadraticBezierTo(w * 0.84, h * 0.95, w * 0.5, h * 0.98)
      ..quadraticBezierTo(w * 0.16, h * 0.95, w * 0.12, bowlTop)
      ..close();
    canvas.drawPath(bowl, Paint()..color = const Color(0xFF2F49D1));

    // 饭：从碗口往上堆，fill 越高越满
    final riceH = h * 0.42 * fill;
    final rice = Path()
      ..moveTo(w * 0.14, bowlTop)
      ..lineTo(w * 0.86, bowlTop)
      ..quadraticBezierTo(
          w * 0.62, bowlTop - riceH * 1.5, w * 0.5, bowlTop - riceH)
      ..quadraticBezierTo(w * 0.38, bowlTop - riceH * 1.5, w * 0.14, bowlTop)
      ..close();
    canvas.drawPath(rice, Paint()..color = const Color(0xFFFFFDF2));
    canvas.drawPath(
      rice,
      Paint()
        ..color = const Color(0xFF8FA9E8)
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.045,
    );

    // 两粒小饭点，别太素
    final dot = Paint()..color = const Color(0xFFCBB98A);
    canvas.drawCircle(Offset(w * 0.42, bowlTop - riceH * 0.55), w * 0.035, dot);
    canvas.drawCircle(Offset(w * 0.58, bowlTop - riceH * 0.75), w * 0.03, dot);
  }

  @override
  bool shouldRepaint(covariant _RicePainter old) => old.fill != fill;
}

/// 余额卡片的背景：淡蓝海面 + 两层波浪
class OceanWavesPainter extends CustomPainter {
  /// 波浪相位（弧度）：由卡片自己的动画驱动，浪才会动
  final double phase;

  /// 起伏强度 0~1：摇手机时浪更大
  final double surge;

  /// 深色模式用深海蓝底，浅色模式用淡蓝到白：
  /// 底色不跟着主题走的话，深色模式里亮字压在亮底上就看不清了
  final bool dark;

  const OceanWavesPainter({this.phase = 0, this.surge = 0, this.dark = false});

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    final rect = Rect.fromLTWH(0, 0, w, h);
    // 三层底色：上浅下深，水面有体积；深色模式保持深海到近黑
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          stops: const [0, 0.55, 1],
          colors: dark
              ? const [Color(0xFF162943), Color(0xFF0E1C30), Color(0xFF08111D)]
              : const [Color(0xFFF2F7FF), Color(0xFFDCEBFF), Color(0xFFC5DDFF)],
        ).createShader(rect),
    );

    // 右上柔光：让浅色不糊成一块，也给数字一点“水面上方”的纵深
    canvas.drawCircle(
      Offset(w * 0.82, h * 0.16),
      w * 0.72,
      Paint()
        ..shader = RadialGradient(
          colors: dark
              ? const [Color(0x332E5D93), Color(0x00000000)]
              : const [Color(0x99FFFFFF), Color(0x00FFFFFF)],
        ).createShader(Rect.fromCircle(
          center: Offset(w * 0.82, h * 0.16),
          radius: w * 0.72,
        )),
    );

    // 底部压暗：浪花下沿更深，卡片不会像一张平白纸
    canvas.drawRect(
      Rect.fromLTWH(0, h * 0.52, w, h * 0.48),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: dark
              ? const [Color(0x00000000), Color(0x4D000000)]
              : const [Color(0x00000000), Color(0x14204A8A)],
        ).createShader(Rect.fromLTWH(0, h * 0.52, w, h * 0.48)),
    );

    // 三层波浪：后层淡、前层深，浪头更有层次
    void wave(double baseY, double amp, double cycles, Color color) {
      final p = Path()..moveTo(0, baseY);
      for (var x = 0.0; x <= w; x += w / 40) {
        p.lineTo(
            x,
            baseY +
                math.sin((x / w) * math.pi * cycles + phase) *
                    amp *
                    (1 + surge * 0.8));
      }
      p.lineTo(w, h);
      p.lineTo(0, h);
      p.close();
      canvas.drawPath(p, Paint()..color = color);
    }

    wave(h * 0.50, h * 0.030, 2.4,
        dark ? const Color(0x224D8BFE) : const Color(0x1F6E8FFF));
    wave(h * 0.62, h * 0.035, 3.0,
        dark ? const Color(0x334D8BFE) : const Color(0x2E4D6BFE));
    wave(h * 0.78, h * 0.026, 3.6,
        dark ? const Color(0x264D8BFE) : const Color(0x1F4D6BFE));
  }

  @override
  bool shouldRepaint(covariant OceanWavesPainter old) =>
      old.phase != phase || old.surge != surge || old.dark != dark;
}
