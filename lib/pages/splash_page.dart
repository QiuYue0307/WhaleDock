import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../container/engine_service.dart';
import '../container/runtime_env.dart';
import '../theme.dart';
import '../theme/tokens.dart';

/// 开屏动画（横屏优先）
///
/// 横屏时左边图标、右边标题与状态；竖屏兜底仍是上下排。
/// 动画不再固定 1.7 秒：留出时间让引擎在后台起来，最少 2.4 秒，
/// 引擎就绪或超过上限就走；任何时刻点一下都能跳过。
class SplashPage extends StatefulWidget {
  final VoidCallback onDone;

  /// 引擎就绪的等待（自动启动时才有）；为 null 表示不等
  final Future<void>? wait;

  const SplashPage({super.key, required this.onDone, this.wait});

  @override
  State<SplashPage> createState() => _SplashPageState();
}

class _SplashPageState extends State<SplashPage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
  );

  static const _steps = <String>['正在检测运行环境', '正在校验资源差异', '正在读取配置', '正在启动引擎'];
  int _step = 0;
  Timer? _stepTimer;
  bool _detected = false;
  bool _finished = false;
  bool _leaving = false;
  DateTime _startedAt = DateTime.now();

  @override
  void initState() {
    super.initState();
    _startedAt = DateTime.now();
    _stepTimer = Timer.periodic(const Duration(milliseconds: 800), (_) {
      if (!mounted) return;
      if (_step < _steps.length - 1) setState(() => _step++);
    });
    _detect();
    _c.forward().whenComplete(_finish);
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
      RuntimeEnv.launchVerdict = 'none';
    } finally {
      _detected = true;
    }
  }

  /// 动画播完后再等两件事：检测收尾、引擎就绪（有的话）。
  /// 总上限 18 秒：引擎起不来也不能把用户锁在开屏里。
  Future<void> _finish() async {
    final began = DateTime.now();
    while (!_detected &&
        DateTime.now().difference(began) < const Duration(seconds: 8)) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    final wait = widget.wait;
    if (wait != null) {
      final left =
          const Duration(seconds: 18) - DateTime.now().difference(_startedAt);
      if (left > Duration.zero) {
        try {
          await wait.timeout(left);
        } catch (_) {
          // 引擎没在时限内起来：开屏照常结束，首页会显示真实状态
        }
      }
    }
    if (mounted) _leave();
  }

  Future<void> _leave() async {
    if (_finished) return;
    if (mounted) setState(() => _leaving = true);
    // 留一帧让淡出动画跑完再切，避免直接硬切出一帧黑
    await Future<void>.delayed(const Duration(milliseconds: 180));
    if (_finished) return;
    _finished = true;
    widget.onDone();
  }

  @override
  void dispose() {
    _stepTimer?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      // 开屏任何时候点一下都能跳过：等引擎不该成为硬性等待
      onTap: _leave,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final landscape = constraints.maxWidth > constraints.maxHeight;
          return Scaffold(
            backgroundColor: WhaleColors.bg,
            body: AnimatedBuilder(
              animation: _c,
              builder: (context, _) => _buildBody(constraints, landscape),
            ),
          );
        },
      ),
    );
  }

  Widget _buildBody(BoxConstraints constraints, bool landscape) {
    final t = _c.value;
    final iconAnim = CurvedAnimation(
      parent: _c,
      curve: const Interval(0.0, 0.42, curve: Curves.easeOutCubic),
    );
    final textAnim = CurvedAnimation(
      parent: _c,
      curve: const Interval(0.20, 0.62, curve: Curves.easeOutCubic),
    );
    final bob = math.sin(t * math.pi * 2 / 0.92) * 4;

    final icon = Transform.translate(
      offset: Offset(0, bob),
      child: Opacity(
        opacity: iconAnim.value,
        child: Transform.scale(
          scale: 0.9 + 0.1 * iconAnim.value,
          child: ClipOval(
            child: Image.asset(
              'assets/app_icon.png',
              width: landscape ? 132 : 148,
              height: landscape ? 132 : 148,
              filterQuality: FilterQuality.medium,
            ),
          ),
        ),
      ),
    );

    final textBlockLarge = Opacity(
      opacity: textAnim.value,
      child: Transform.translate(
        offset: Offset(0, 10 * (1 - textAnim.value)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '鲸坞',
              style: TextStyle(
                fontSize: 40,
                fontWeight: FontWeight.w700,
                letterSpacing: 5,
                color: WhaleColors.textPrimary,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              '把鲸鲸和她的伙伴们放进一个坞里',
              style: TextStyle(fontSize: 16, color: WhaleColors.textGrey),
            ),
            const SizedBox(height: 24),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 260),
              child: Text(
                _detected ? '点按跳过' : _steps[_step],
                key: ValueKey(_detected ? -1 : _step),
                style: TextStyle(
                  fontSize: 12,
                  color: WhaleColors.textGrey.withOpacity(0.75),
                ),
              ),
            ),
          ],
        ),
      ),
    );

    final textBlock = Opacity(
      opacity: textAnim.value,
      child: Transform.translate(
        offset: Offset(0, 8 * (1 - textAnim.value)),
        child: Column(
          crossAxisAlignment: landscape
              ? CrossAxisAlignment.start
              : CrossAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '鲸坞',
              style: TextStyle(
                fontSize: landscape ? 26 : 23,
                fontWeight: FontWeight.w700,
                letterSpacing: 3,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '把鲸鲸和她的伙伴们放进一个坞里',
              style: TextStyle(
                fontSize: WD.fontAux,
                color: WhaleColors.textGrey,
              ),
            ),
            const SizedBox(height: 18),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 260),
              child: Text(
                _detected ? '点按跳过' : _steps[_step],
                key: ValueKey(_detected ? -1 : _step),
                style: TextStyle(
                  fontSize: 10,
                  color: WhaleColors.textGrey.withOpacity(0.65),
                ),
              ),
            ),
          ],
        ),
      ),
    );

    return AnimatedOpacity(
      opacity: _leaving ? 0 : (0.3 + 0.7 * t.clamp(0.0, 1.0)),
      duration: const Duration(milliseconds: 160),
      child: Container(
        constraints: const BoxConstraints.expand(),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: landscape ? Alignment.topLeft : Alignment.topCenter,
            end: landscape ? Alignment.bottomRight : Alignment.bottomCenter,
            colors: [
              const Color(0xFFF7FAFF),
              WhaleColors.bg,
              const Color(0xFFDCE7FF),
            ],
            stops: const [0.0, 0.55, 1.0],
          ),
        ),
        child: Stack(
          children: [
            Positioned.fill(
              child: CustomPaint(painter: _WaterPainter(progress: t)),
            ),
            ..._bubbles(t),
            if (landscape)
              // 横屏：鲸鲸贴右边，文本在左边；开屏文字比别的页面大一号
              Positioned(
                right: -constraints.maxWidth * 0.02,
                bottom: -constraints.maxHeight * 0.06,
                child: Opacity(
                  opacity: textAnim.value,
                  child: Image.asset(
                    'assets/splash_jingjing.png',
                    height: constraints.maxHeight * 0.96,
                    fit: BoxFit.contain,
                  ),
                ),
              ),
            Positioned.fill(
              child: landscape
                  ? Align(
                      alignment: Alignment.centerLeft,
                      child: Padding(
                        padding: EdgeInsets.only(
                          left: constraints.maxWidth * 0.1,
                        ),
                        child: textBlockLarge,
                      ),
                    )
                  : Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [icon, const SizedBox(height: 20), textBlock],
                    ),
            ),
          ],
        ),
      ),
    );
  }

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
      final rise = 1 - math.pow(1 - p, 2).toDouble();
      out.add(
        Positioned(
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
        ),
      );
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
