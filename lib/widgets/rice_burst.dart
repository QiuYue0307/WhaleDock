import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';

/// 一粒米：位置/速度（相对碗口），大小、转角与自旋
class _Grain {
  Offset p;
  Offset v;
  double rot;
  final double spin;
  final double size;
  final double aspect;
  bool dead = false;
  _Grain(this.p, this.v, this.rot, this.spin, this.size, this.aspect);
}

/// 彩蛋：米饭从碗口飞散。重力方向跟随手机姿态实时变化。
class RiceBurst extends StatefulWidget {
  final GlobalKey bowlKey;

  /// 实时重力（屏幕坐标，来自加速度计）：初速与方向都按它算
  final ValueListenable<Offset> gravity;
  final VoidCallback onDone;

  const RiceBurst({
    super.key,
    required this.bowlKey,
    required this.gravity,
    required this.onDone,
  });

  @override
  State<RiceBurst> createState() => _RiceBurstState();
}

class _RiceBurstState extends State<RiceBurst>
    with SingleTickerProviderStateMixin {
  static const _duration = 3.2;
  static const _gravityScale = 35.0;

  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3200),
  );

  final List<_Grain> _grains = [];
  Offset _origin = Offset.zero;
  Size _size = Size.zero;
  double _lastT = 0;
  int _tick = 0;

  @override
  void initState() {
    super.initState();
    _c.addListener(_step);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _computeOrigin();
      _spawn();
      _c.forward().whenComplete(() {
        if (mounted) widget.onDone();
      });
    });
  }

  void _computeOrigin() {
    final box = widget.bowlKey.currentContext?.findRenderObject() as RenderBox?;
    final layer = context.findRenderObject() as RenderBox?;
    if (box == null || layer == null) return;
    final g = box.localToGlobal(Offset.zero);
    _size = layer.size;
    _origin = layer.globalToLocal(g) +
        Offset(box.size.width / 2, box.size.height * 0.55);
  }

  void _spawn() {
    var dir = widget.gravity.value;
    if (dir.distance < 1) dir = const Offset(0, 9.8);
    final m = dir.distance;
    final ux = dir.dx / m;
    final uy = dir.dy / m;
    final rnd = math.Random();
    for (var c = 0; c < 8; c++) {
      final speed = (130 + rnd.nextDouble() * 170) * 0.7;
      final jx = (rnd.nextDouble() - 0.5) * 60;
      final jy = (rnd.nextDouble() - 0.5) * 60;
      final cx = (rnd.nextDouble() - 0.5) * 16;
      final cy = (rnd.nextDouble() - 0.5) * 10;
      final n = 4 + rnd.nextInt(4);
      for (var g = 0; g < n; g++) {
        _grains.add(_Grain(
          Offset(cx + (rnd.nextDouble() - 0.5) * 6,
              cy + (rnd.nextDouble() - 0.5) * 4),
          Offset(ux * speed + jx, uy * speed + jy),
          rnd.nextDouble() * math.pi,
          (rnd.nextDouble() - 0.5) * 6,
          (2.6 + math.pow(rnd.nextDouble(), 2) * 5.4).toDouble(),
          1.25 + rnd.nextDouble() * 0.7,
        ));
      }
    }
  }

  void _step() {
    final t = _c.value * _duration;
    var dt = t - _lastT;
    _lastT = t;
    if (dt <= 0) return;
    if (dt > 0.1) dt = 0.1;
    final g = widget.gravity.value * _gravityScale;
    for (final gr in _grains) {
      if (gr.dead) continue;
      gr.v = gr.v + g * dt;
      gr.p = gr.p + gr.v * dt;
      gr.rot += gr.spin * dt;
      final px = _origin.dx + gr.p.dx;
      final py = _origin.dy + gr.p.dy;
      if (px < -60 ||
          px > _size.width + 60 ||
          py < -60 ||
          py > _size.height + 60) {
        gr.dead = true;
      }
    }
    _tick++;
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) => CustomPaint(
        size: _size,
        painter: _RiceBurstPainter(
          grains: _grains,
          origin: _origin,
          tick: _tick,
          fade: 1 - ((_c.value - 0.75) / 0.25).clamp(0.0, 1.0),
        ),
      ),
    );
  }
}

class _RiceBurstPainter extends CustomPainter {
  final List<_Grain> grains;
  final Offset origin;
  final int tick;
  final double fade;

  _RiceBurstPainter({
    required this.grains,
    required this.origin,
    required this.tick,
    this.fade = 1,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final shadow = Paint()
      ..color = const Color(0x1A000000).withOpacity(0.10 * fade)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2);
    final fill = Paint()..color = Colors.white.withOpacity(fade);
    final stroke = Paint()
      ..color = const Color(0xFFA9BEF0).withOpacity(fade)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    for (final g in grains) {
      if (g.dead) continue;
      canvas.save();
      canvas.translate(origin.dx + g.p.dx, origin.dy + g.p.dy);
      canvas.rotate(g.rot);
      final r = Rect.fromCenter(
          center: Offset.zero, width: g.size * g.aspect, height: g.size);
      canvas.drawOval(r.shift(const Offset(0, 1.2)), shadow);
      canvas.drawOval(r, fill);
      canvas.drawOval(r, stroke);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _RiceBurstPainter old) =>
      old.tick != tick || old.fade != fade;
}
