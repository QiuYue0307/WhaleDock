import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../container/sensor_hub.dart';
import '../theme.dart';
import 'whale_icon.dart';

/// 余额卡片：淡蓝海面波浪背景，右下角鲸鱼形象可点击说话
class WaveCard extends StatefulWidget {
  final Widget child;
  final double radius;
  final double riceFill; // 取值 0..1，表示饭量
  final VoidCallback? onTapCharacter;

  /// 彩蛋触发：屏幕倒置或剧烈甩动手机时回调
  ///
  /// 带加速度向量：米饭按倾斜/摇晃方向飞出去（倒置时向上飞），不是从中间炸开
  final void Function(double ax, double ay)? onShake;

  /// 非空时在鲸鱼上方显示对话气泡
  final String? bubbleText;

  /// 鲸鱼形象在卡片内占用的方块边长，气泡与内容都要按它让位
  static const double whaleSize = 96;

  /// 气泡宽度上限：原 216 在窄屏放不下长句，按 125% 放宽到 270
  static const double bubbleMaxWidth = 270;

  /// 是否显示卡片里的鲸鱼形象；宠物已独立后余额卡不再画鲸鲸
  final bool showCharacter;

  const WaveCard({
    super.key,
    required this.child,
    this.radius = 16,
    this.showCharacter = true,
    this.riceFill = 0.5,
    this.onTapCharacter,
    this.onShake,
    this.bubbleText,
  });

  @override
  State<WaveCard> createState() => _WaveCardState();
}

class _WaveCardState extends State<WaveCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _wave = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 9),
  )..repeat();

  /// 陀螺仪给出的浪向偏移与涌动强度；用 ValueNotifier 只重绘波浪，
  /// 不把整张卡片卷进每秒十几次的 setState
  final ValueNotifier<double> _tilt = ValueNotifier(0);
  final ValueNotifier<double> _surge = ValueNotifier(0);

  /// 原生传感器事件流（MainActivity 的 EventChannel）：陀螺仪与加速度计
  StreamSubscription<dynamic>? _sensors;
  DateTime _lastShake = DateTime.fromMillisecondsSinceEpoch(0);

  /// 倒置持续计时：竖屏倒置（y 轴重力）或屏幕朝下（z 轴重力）满 0.9 秒触发一次
  Timer? _invertTimer;

  @override
  void initState() {
    super.initState();
    _watchMotion();
  }

  /// 手机倾斜 → 浪向偏移；晃动 → 浪高变化；倒置/甩动 → 触发彩蛋
  ///
  /// 事件来自 MainActivity 的 EventChannel（whaledock/sensors）：
  /// type=gyro 给倾斜与晃动，type=accel 给倒置与甩动判断
  void _watchMotion() {
    try {
      SensorHub.instance.start();
      _sensors = SensorHub.instance.raw.listen((dynamic event) {
        if (!mounted) return;
        final map = event is Map ? event : null;
        if (map == null) return;
        final type = map['type']?.toString() ?? '';
        final x = (map['x'] as num?)?.toDouble() ?? 0;
        final y = (map['y'] as num?)?.toDouble() ?? 0;
        final z = (map['z'] as num?)?.toDouble() ?? 0;
        if (type == 'gyro') {
          // 只取水平方向的分量：竖屏左右晃时浪跟着倾斜方向走
          final speed = math.sqrt(x * x + y * y).clamp(0.0, 6.0) / 6.0;
          _tilt.value = (_tilt.value * 0.86 + x * 0.14).clamp(-1.4, 1.4);
          _surge.value = (_surge.value * 0.9 + speed * 0.1).clamp(0.0, 1.0);
          SensorHub.instance.tilt.value = _tilt.value;
          SensorHub.instance.surge.value = _surge.value;
        } else if (type == 'accel') {
          final now = DateTime.now();
          // 摇晃过度：合加速度远超重力（约 9.8），超过 24 触发
          final mag = math.sqrt(x * x + y * y + z * z);
          final shaking = mag > 24;
          // 屏幕倒置：竖屏看 y 轴，横屏看 x 轴；屏幕朝下看 z 轴
          // 横屏时重力压在 x 上，|x| 明显大于 |y| 且超过阈值即视为横屏倒置
          final landscapeInverted = x.abs() > 7.0 && x.abs() > y.abs();
          final inverted = y < -7.0 || z < -7.0 || landscapeInverted;
          // 触发判据只认「一次动作」：摇晃是瞬时事件，倒置是持续姿态。
          // 关键修改：解锁之后（_lastShake 时间已过）持续倒置必须能**再次**触发，
          // 所以倒置计时器在冷却到期后重新武装，而不是只在状态跳变时启动
          if (shaking) {
            if (now.difference(_lastShake).inMilliseconds > 600) {
              _lastShake = now;
              widget.onShake?.call(x, y);
            }
          } else if (inverted) {
            // 倒置就触发，不再要"稳定 0.9 秒"，也不再有触发后的冷却：
            // 唯一的锁在设置页（查询之前不能重复触发），这里不许再加门槛
            if (_invertTimer == null) {
              _invertTimer = Timer(const Duration(milliseconds: 250), () {
                _invertTimer = null;
                widget.onShake?.call(x, y);
              });
            }
          } else {
            _invertTimer?.cancel();
            _invertTimer = null;
          }
        }
      }, onError: (_) {});
    } catch (_) {
      // 没有传感器或设备不支持时静默退回静态海浪
    }
  }

  @override
  void dispose() {
    _sensors?.cancel();
    _invertTimer?.cancel();
    _tilt.dispose();
    _surge.dispose();
    _wave.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bubble = widget.bubbleText;
    final child = widget.child;
    final whaleSize = WaveCard.whaleSize;
    return Stack(
      // 气泡绘制在卡片之外：此前被卡片的圆角裁掉，长句看起来像被截断
      clipBehavior: Clip.none,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(widget.radius),
          child: Stack(
            children: [
              Positioned.fill(
                child: AnimatedBuilder(
                  animation: Listenable.merge([_wave, _tilt, _surge]),
                  builder: (_, __) => CustomPaint(
                    painter: OceanWavesPainter(
                      phase: _wave.value * 2 * math.pi + _tilt.value * 0.55,
                      surge: _surge.value,
                      dark: WhaleTheme.isDark,
                    ),
                  ),
                ),
              ),
              // 不画鲸鲸时，右下角放回饭团：只表示余额多少，不带角色
              if (!widget.showCharacter)
                Positioned(
                  right: 6,
                  bottom: 4,
                  child: SizedBox(
                    width: 84,
                    height: 62,
                    child: CustomPaint(
                      painter: _RiceBowlPainter(
                        fill: widget.riceFill,
                        dark: WhaleTheme.isDark,
                      ),
                    ),
                  ),
                ),
              // 右下角鲸鱼形象：可在不需要的角色卡里关掉
              if (widget.showCharacter)
              Positioned(
                right: 2,
                bottom: 2,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.onTapCharacter,
                  child: Image.asset(
                    'assets/whale.png',
                    width: whaleSize,
                    height: whaleSize,
                    fit: BoxFit.contain,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 14, 16),
                child: child,
              ),
            ],
          ),
        ),
        // 气泡挂在鲸鱼左上方：底边压在鲸鱼上沿附近而不是悬在头顶，右边界贴住鲸鱼左侧，
        // 长句向左上方生长，既不越出卡片也不压到底部的时段提示与操作。
        // 用 min 尺寸的 Column 做右对齐：Positioned 已给出确定宽度，气泡仍按内容收缩
        //
        // 气泡层常驻：文字换新时播放入场，文字置空时播放「泡泡破碎」退场后自己卸掉，
        // 覆盖逻辑不变——新句子随时顶掉旧句子
        Positioned(
          left: 10,
          right: whaleSize - 12,
          bottom: whaleSize - 25,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              ConstrainedBox(
                constraints:
                    const BoxConstraints(maxWidth: WaveCard.bubbleMaxWidth),
                child: _BubbleLayer(text: bubble),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 气泡层：接文字换新 → 播放入场；文字置空 → 播放「泡泡破碎」退场后自己卸掉
///
/// 退场做成放大 + 淡出 + 轻微上飘，像气泡破掉；覆盖逻辑不变：新句子随时顶掉旧句子，
/// 最后一次点击的计时到点才消失
class _BubbleLayer extends StatefulWidget {
  final String? text;
  const _BubbleLayer({required this.text});

  @override
  State<_BubbleLayer> createState() => _BubbleLayerState();
}

/// 气泡层：文字完全由父级决定，自己**不保存**文字副本
///
/// 之前这里存了一份 `_text`，只在 didUpdateWidget 里更新。彩蛋触发时页面会重建
/// （米粒层换了 key），旧的子 State 可能还没销毁、新的已挂上，于是同一时刻显示
/// 两层彩蛋台词——用户看到的就是「没点任何地方，连着两句」。
/// 现在文字只在 build 里读父级传入的值，重建多少次都只有一层。
class _BubbleLayerState extends State<_BubbleLayer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  )..value = 1;

  String? _last;

  @override
  void didUpdateWidget(covariant _BubbleLayer old) {
    super.didUpdateWidget(old);
    if (widget.text != _last) {
      _last = widget.text;
      if (widget.text != null) _anim.forward(from: 0);
    }
  }

  @override
  void initState() {
    super.initState();
    _last = widget.text;
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = widget.text;
    if (text == null) return const SizedBox.shrink();
    return FadeTransition(
      opacity: CurvedAnimation(parent: _anim, curve: Curves.easeOut),
      child: ScaleTransition(
        scale: Tween<double>(begin: 0.92, end: 1)
            .animate(CurvedAnimation(parent: _anim, curve: Curves.easeOutBack)),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: WhaleColors.surface,
            borderRadius: BorderRadius.circular(14),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF4D6BFE).withOpacity(0.14),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Text(text, style: const TextStyle(fontSize: 13, height: 1.4)),
        ),
      ),
    );
  }
}

class _PopRingPainter extends CustomPainter {
  final double t; // 0..1
  _PopRingPainter(this.t);

  @override
  void paint(Canvas canvas, Size size) {
    final k = Curves.easeOut.transform(t);
    final r = size.shortestSide * (0.5 + 0.55 * k);
    final opacity = (1 - k).clamp(0.0, 1.0) * 0.5;
    final c = Offset(size.width / 2, size.height / 2);
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = WhaleColors.blue.withOpacity(opacity),
    );
    // 碎开的小圆片：沿圆环方向飞出
    for (var i = 0; i < 6; i++) {
      final a = i * 1.047;
      final d = r * 0.9;
      canvas.drawCircle(
        c + Offset(math.cos(a) * d, math.sin(a) * d),
        1.6,
        Paint()..color = WhaleColors.blue.withOpacity(opacity * 0.7),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _PopRingPainter old) => old.t != t;
}

/// 余额饭团：碗 + 饭量，替代原来的鲸鲸形象
class _RiceBowlPainter extends CustomPainter {
  final double fill;
  final bool dark;
  _RiceBowlPainter({required this.fill, required this.dark});

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final bowl = Rect.fromLTWH(w * 0.1, h * 0.42, w * 0.8, h * 0.5);
    final outline = Paint()
      ..color = (dark ? Colors.white : Colors.black).withOpacity(0.55)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2;
    final path = Path()
      ..moveTo(bowl.left, bowl.top)
      ..lineTo(bowl.right, bowl.top)
      ..quadraticBezierTo(bowl.right, bowl.bottom, bowl.center.dx, bowl.bottom)
      ..quadraticBezierTo(bowl.left, bowl.bottom, bowl.left, bowl.top)
      ..close();
    canvas.drawPath(path, Paint()..color = (dark ? const Color(0xFF20283A) : Colors.white));
    // 米饭：从碗底往上填
    final hh = bowl.height * fill.clamp(0.0, 1.0);
    canvas.save();
    canvas.clipPath(path);
    canvas.drawRect(
      Rect.fromLTWH(bowl.left, bowl.bottom - hh, bowl.width, hh),
      Paint()..color = const Color(0xFFF7F2E4),
    );
    canvas.restore();
    canvas.drawPath(path, outline);
    // 碗沿
    canvas.drawLine(
      Offset(bowl.left, bowl.top),
      Offset(bowl.right, bowl.top),
      outline,
    );
  }

  @override
  bool shouldRepaint(covariant _RiceBowlPainter old) =>
      old.fill != fill || old.dark != dark;
}
