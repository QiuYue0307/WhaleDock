import 'package:flutter/material.dart';

/// 鲸坞导航图标
///
/// 未选中：三条横向波浪
/// 选中：三条浪一起下沉、最下面那条同时淡出；船坞从下方升上来，
///       坞与浪重叠的部分被坞「吃掉」（独立图层里 clear），没重叠的浪保留
///
/// 船坞几何照真实码头：顶梁 + 三根立桩 + 平台横木 + 两侧斜撑，桩下端伸进水面。
/// 全部用 24 单位制换算，与 `tools/preview.py` 里的 SVG 同源，改一处要同时改另一处。
class DockWaveIcon extends StatefulWidget {
  final bool selected;
  final double size;
  const DockWaveIcon({super.key, required this.selected, this.size = 24});

  @override
  State<DockWaveIcon> createState() => _DockWaveIconState();
}

class _DockWaveIconState extends State<DockWaveIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 460),
  );

  @override
  void initState() {
    super.initState();
    if (widget.selected) _c.value = 1;
  }

  @override
  void didUpdateWidget(covariant DockWaveIcon old) {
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
          painter: DockWavePainter(
            color: widget.selected
                ? const Color(0xFF4D6BFE)
                : const Color(0xFF4B5563),
            t: _c.value,
          ),
        ),
      ),
    );
  }
}

class DockWavePainter extends CustomPainter {
  final Color color;

  /// 0 = 未选中（三条浪）；1 = 选中（浪已让位、坞就位）
  final double t;

  DockWavePainter({required this.color, required this.t});

  @override
  void paint(Canvas canvas, Size size) {
    final u = size.width / 24; // 24 单位制换算
    Offset p(double x, double y) => Offset(x * u, y * u);

    Paint wave(Color c, double alpha) => Paint()
      ..color = c.withOpacity(alpha.clamp(0.0, 1.0))
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5 * u
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;

    Path wavePath(double y) {
      // 一条浪：四个起伏，宽度 18 单位（3 → 21）
      final path = Path()..moveTo(3 * u, y * u);
      const amp = 1.0;
      var x = 3.0;
      var up = true;
      while (x < 21) {
        final nx = (x + 2.2).clamp(3.0, 21.0);
        path.quadraticBezierTo(
            ((x + nx) / 2) * u, (y + (up ? -amp : amp)) * u, nx * u, y * u);
        x = nx;
        up = !up;
      }
      return path;
    }

    // 三条浪：一起下沉；最下面那条淡出
    final sink = 2.6 * t;
    final ys = [15.0, 18.4, 21.8];
    final dockTop = 5.6 + (1 - t) * 9.0; // 坞从下方升起
    final dockBottom = 18.4 + (1 - t) * 9.0;

    canvas.saveLayer(Offset.zero & size, Paint());
    for (var i = 0; i < ys.length; i++) {
      final bottom = i == ys.length - 1;
      final alpha = bottom ? (1 - t) : 1.0;
      if (alpha <= 0.02) continue;
      canvas.drawPath(wavePath(ys[i] + sink), wave(color, alpha));
    }
    // 坞占据的区域：把浪挖掉，形成真正的前后遮挡
    if (t > 0.01) {
      canvas.drawRect(
        Rect.fromLTRB(4.0 * u, dockTop * u, 20.0 * u, dockBottom * u),
        Paint()
          ..blendMode = BlendMode.clear
          ..isAntiAlias = true,
      );
    }
    canvas.restore();

    if (t <= 0.01) return;

    // 船坞：顶梁 + 三桩 + 平台 + 斜撑
    final fill = Paint()..color = color..isAntiAlias = true;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
          Rect.fromLTWH(6.6 * u, dockTop * u, 10.8 * u, 1.1 * u),
          Radius.circular(0.55 * u)),
      fill,
    );
    for (final x in [7.4, 11.42, 15.45]) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
            Rect.fromLTWH(x * u, dockTop * u, 1.15 * u, 9.6 * u),
            Radius.circular(0.57 * u)),
        fill,
      );
    }
    canvas.drawRRect(
      RRect.fromRectAndRadius(
          Rect.fromLTWH(4.6 * u, (dockTop + 7.5) * u, 14.8 * u, 1.3 * u),
          Radius.circular(0.65 * u)),
      fill,
    );
    final brace = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.95 * u
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;
    canvas.drawLine(p(5.4, dockTop + 8.8), p(7.9, dockTop + 12.8), brace);
    canvas.drawLine(p(18.6, dockTop + 8.8), p(16.1, dockTop + 12.8), brace);
  }

  @override
  bool shouldRepaint(covariant DockWavePainter old) =>
      old.color != color || old.t != t;
}

/// 预览用：按给定进度画一帧（走同一套绘制逻辑）
class DockWavePreviewPainter extends CustomPainter {
  final double t;
  DockWavePreviewPainter({required this.t});

  @override
  void paint(Canvas canvas, Size size) {
    DockWavePainter(color: const Color(0xFF4D6BFE), t: t).paint(canvas, size);
  }

  @override
  bool shouldRepaint(covariant DockWavePreviewPainter old) => old.t != t;
}
