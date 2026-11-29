import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../container/runtime_env.dart';
import '../theme.dart';

/// 开屏动画
///
/// 面向水面的观感：竖向渐变由浅到深，底部有缓慢流动的水波与向外扩散的涟漪，
/// 图标轻微浮动，少量水泡带高光摆动上浮。总时长约 1.7 秒，结束淡出。
class SplashPage extends StatefulWidget {
  final VoidCallback onDone;

  const SplashPage({super.key, required this.onDone});

  @override
  State<SplashPage> createState() => _SplashPageState();
}

class _SplashPageState extends State<SplashPage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1700),
  );

  // 开屏期间把该做的检测一起做掉：动画照常播，检测结果决定主界面第一帧
  static const _steps = <String>[
    '正在检测运行环境',
    '正在校验资源差异',
    '正在读取配置',
  ];
  int _step = 0;
  Timer? _stepTimer;
  bool _detected = false;

  @override
  void initState() {
    super.initState();
    _stepTimer = Timer.periodic(const Duration(milliseconds: 700), (_) {
      if (!mounted) return;
      if (_step < _steps.length - 1) setState(() => _step++);
    });
    _detect();
    _c.forward().whenComplete(() async {
      // 动画播完也要等检测收尾（最多 8 秒），否则主界面可能拿到空结论
      final began = DateTime.now();
      while (!_detected &&
          DateTime.now().difference(began) < const Duration(seconds: 8)) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      if (mounted) widget.onDone();
    });
  }

  Future<void> _detect() async {
    try {
      final env = RuntimeEnv.instance;
      if (await env.deployed()) {
        final need = await env.updateNeeded();
        RuntimeEnv.updatePending = need;
        if (need) {
          final patched = await env.patchApplied();
          RuntimeEnv.launchVerdict = patched ? 'update' : 'envdiff';
        } else {
          RuntimeEnv.launchVerdict = 'none';
        }
      } else {
        RuntimeEnv.updatePending = false;
        RuntimeEnv.launchVerdict = 'none';
      }
      RuntimeEnv.updateChecked = true;
    } catch (_) {
      // 检测失败不阻断启动：主界面按「无更新」处理，卡片上仍可手动重建
      RuntimeEnv.launchVerdict = 'none';
    } finally {
      _detected = true;
    }
  }

  @override
  void dispose() {
    _stepTimer?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final iconAnim = CurvedAnimation(
      parent: _c,
      curve: const Interval(0.0, 0.42, curve: Curves.easeOutCubic),
    );
    final textAnim = CurvedAnimation(
      parent: _c,
      curve: const Interval(0.20, 0.62, curve: Curves.easeOutCubic),
    );
    final exitAnim = CurvedAnimation(
      parent: _c,
      curve: const Interval(0.84, 1.0, curve: Curves.easeInCubic),
    );

    return Scaffold(
      backgroundColor: WhaleColors.bg,
      body: AnimatedBuilder(
        animation: _c,
        builder: (context, _) {
          final t = _c.value;
          // 图标浮动：周期约 2.2 秒，幅度 4px
          final bob = math.sin(t * math.pi * 2 / 0.92) * 4;
          return Opacity(
            opacity: 1 - exitAnim.value,
            child: Container(
              constraints: const BoxConstraints.expand(),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0xFFF7FAFF),
                    WhaleColors.bg,
                    Color(0xFFDCE7FF),
                  ],
                  stops: [0.0, 0.55, 1.0],
                ),
              ),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  // 背景层：涟漪与水波
                  Positioned.fill(
                    child: CustomPaint(
                      painter: _WaterPainter(progress: t),
                    ),
                  ),
                  // 水泡
                  ..._bubbles(t),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Transform.translate(
                        offset: Offset(0, bob),
                        child: Opacity(
                          opacity: iconAnim.value,
                          child: Transform.scale(
                            scale: 0.9 + 0.1 * iconAnim.value,
                            // 应用图标是方图，方形贴在海面上四个角很扎眼。
                            // 不做羽化（羽化只会把图标自带的发光保留下来、更突兀），
                            // 直接裁成圆形：四个角整体消失，和海面融成一块
                            child: ClipOval(
                              child: Image.asset(
                                'assets/app_icon.png',
                                width: 148,
                                height: 148,
                                filterQuality: FilterQuality.medium,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),
                      Opacity(
                        opacity: textAnim.value,
                        child: Transform.translate(
                          offset: Offset(0, 8 * (1 - textAnim.value)),
                          child: Column(
                            children: [
                              const Text(
                                '鲸坞',
                                style: TextStyle(
                                  fontSize: 23,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 3,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                '把鲸鲸和她的伙伴们放进一个坞里',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: WhaleColors.textGrey,
                                ),
                              ),
                              SizedBox(height: 18),
                              // 开屏不闲置：动画播放期间把检测状态说出来
                              AnimatedSwitcher(
                                duration: const Duration(milliseconds: 260),
                                child: Text(
                                  _detected ? '' : _steps[_step],
                                  key: ValueKey(_step),
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: WhaleColors.textGrey
                                        .withOpacity(0.65),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  /// 水泡：少量、带高光、左右摆动、上升速度逐渐变慢
  List<Widget> _bubbles(double t) {
    const specs = [
      (dx: -46.0, size: 9.0, delay: 0.05, drift: 10.0),
      (dx: 40.0, size: 6.0, delay: 0.16, drift: -12.0),
      (dx: -12.0, size: 5.0, delay: 0.28, drift: 8.0),
    ];
    final out = <Widget>[];
    for (final b in specs) {
      final p = ((t - b.delay) / (1 - b.delay)).clamp(0.0, 1.0);
      if (p <= 0 || p >= 1) continue;
      // 上升：先快后慢
      final rise = 1 - math.pow(1 - p, 2).toDouble();
      out.add(Positioned(
        left: null,
        right: null,
        bottom: 90 + rise * 160,
        child: Transform.translate(
          offset: Offset(b.dx + math.sin(p * math.pi * 2) * b.drift, 0),
          child: Opacity(
            opacity: (1 - p) * 0.8,
            child: CustomPaint(
              size: Size(b.size * 2, b.size * 2),
              painter: _BubblePainter(radius: b.size),
            ),
          ),
        ),
      ));
    }
    return out;
  }
}

/// 水泡：半透明圆 + 左上高光
class _BubblePainter extends CustomPainter {
  final double radius;
  _BubblePainter({required this.radius});

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    canvas.drawCircle(
      c,
      radius,
      Paint()..color = WhaleColors.blue.withOpacity(0.14),
    );
    canvas.drawCircle(
      c,
      radius,
      Paint()
        ..color = WhaleColors.blue.withOpacity(0.28)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.9,
    );
    canvas.drawCircle(
      c.translate(-radius * 0.3, -radius * 0.35),
      radius * 0.22,
      Paint()..color = Colors.white.withOpacity(0.85),
    );
  }

  @override
  bool shouldRepaint(covariant _BubblePainter old) => old.radius != radius;
}

/// 背景：底部水波 + 由中心向外扩散的涟漪
class _WaterPainter extends CustomPainter {
  final double progress;
  _WaterPainter({required this.progress});

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // 涟漪：从画面中部偏下一点向外扩散的三圈
    final baseY = h * 0.62;
    for (var i = 0; i < 3; i++) {
      final phase = ((progress + i * 0.33) % 1.0);
      final r = 60 + phase * w * 0.55;
      final opacity = (1 - phase) * 0.16;
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(w / 2, baseY),
          width: r * 2,
          height: r * 0.55,
        ),
        Paint()
          ..color = WhaleColors.blue.withOpacity(opacity)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2,
      );
    }

    // 水波：两层正弦曲线填充底部
    for (var layer = 0; layer < 2; layer++) {
      final amp = 8.0 - layer * 3;
      final offset = h * (0.86 + layer * 0.04);
      final speed = progress * math.pi * 2 * (layer == 0 ? 1.0 : 0.7);
      final path = Path()..moveTo(0, offset);
      for (var x = 0.0; x <= w; x += 8) {
        final y =
            offset + math.sin((x / w) * math.pi * 2 + speed + layer) * amp;
        path.lineTo(x, y);
      }
      path
        ..lineTo(w, h)
        ..lineTo(0, h)
        ..close();
      canvas.drawPath(
        path,
        Paint()..color = WhaleColors.blue.withOpacity(layer == 0 ? 0.07 : 0.05),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _WaterPainter old) => old.progress != progress;
}
