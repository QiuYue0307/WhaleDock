import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme.dart';
import '../widgets/whale_quips.dart';
import 'pet_sound.dart';
import 'pet_sprite.dart';

/// 首页右下角浮动的鲸鲸
///
/// 组件只负责「表现」：呼吸、戳一下弹跳、冒气泡、长按交给父级。开关、大小、
/// 安静模式都由父级读 Store 后当参数传进来——组件不碰存储，就不需要知道设置
/// 页长什么样，挪到别的页面也能直接用。
class PetOverlay extends StatefulWidget {
  /// 外部播报：设置一句话后挂件冒气泡，几秒后自动收起
  static final ValueNotifier<String?> broadcast = ValueNotifier<String?>(null);

  static void say(String text) => broadcast.value = text;

  /// 宠物显示边长（逻辑像素），建议 56~120
  final double size;

  /// 安静模式：只做动作、不冒气泡
  final bool quiet;

  /// 长按回调（父级用来弹菜单/隐藏）
  final VoidCallback? onLongPress;

  /// 点击说话交给宿主统一气泡；为空时保留组件内气泡（独立预览用）
  final void Function(String text)? onTalk;

  /// 宿主统一气泡时，组件不再自己监听播报/显示普通气泡
  final bool externalBubbles;

  const PetOverlay({
    super.key,
    required this.size,
    this.quiet = false,
    this.onLongPress,
    this.onTalk,
    this.externalBubbles = false,
  });

  @override
  State<PetOverlay> createState() => _PetOverlayState();
}

class _PetOverlayState extends State<PetOverlay> with TickerProviderStateMixin {
  /// 待机呼吸：半个周期 1.5 秒，往返一次正好 3 秒
  late final AnimationController _breath;
  late final Animation<double> _breathScale;

  /// 点击弹跳：200ms 一次，先弹大再回弹，不回弹到位就像被按扁了
  late final AnimationController _pop;
  late final Animation<double> _popScale;

  /// 内置台词：短、带点懒散，和鲸鲸「吃白饭的大肥鱼」人设一致
  static const List<String> _lines = [
    '在的',
    '摸鱼中',
    '白饭还没到',
    '戳我干嘛',
    '让我缓缓',
    '今天也不想上班',
    '别急，慢慢来',
    '本鲸听着呢',
  ];

  static final math.Random _rand = math.Random();

  String _line = '';
  bool _bubbleVisible = false;
  bool _rua = false;
  // rua 彩蛋：帧序列直接取 pet2 素材包的 bonus_1..4，时长与 pack.json 一致，
  // 播完停在最后一帧再收起气泡——不再单独维护一份 GIF 素材
  static const List<int> _ruaFrameMs = [200, 260, 260, 1000];
  int _ruaFrame = 0;
  int _ruaElapsed = 0;
  Timer? _ruaTimer;
  int _pokeCount = 0;
  DateTime _lastPokeAt = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _hideTimer;
  String? _lastLine;

  /// 气泡向哪边展开：宠物在屏幕右半边时往左展开，反之往右
  /// 默认按首页「右下角」的摆法往左展开，首帧就是对的
  bool _extendLeft = true;

  /// 气泡在展开方向上实际可用的宽度，点的时候按宠物真实位置量出来
  /// 拿不到时就退回「屏宽减两侧边距」，宁可窄一点也不让气泡顶出屏幕
  double? _room;

  @override
  void initState() {
    super.initState();
    if (!widget.externalBubbles) PetOverlay.broadcast.addListener(_onBroadcast);
    _breath = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1500),
    )..repeat(reverse: true);
    _breathScale = Tween<double>(
      begin: 1.0,
      end: 1.03,
    ).animate(CurvedAnimation(parent: _breath, curve: Curves.easeInOut));
    _pop = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
    );
    _popScale = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween<double>(
          begin: 1,
          end: 1.10,
        ).chain(CurveTween(curve: Curves.easeOutCubic)),
        weight: 40,
      ),
      TweenSequenceItem(
        tween: Tween<double>(
          begin: 1.10,
          end: 0.97,
        ).chain(CurveTween(curve: Curves.easeInOut)),
        weight: 30,
      ),
      TweenSequenceItem(
        tween: Tween<double>(
          begin: 0.97,
          end: 1,
        ).chain(CurveTween(curve: Curves.easeOutCubic)),
        weight: 30,
      ),
    ]).animate(_pop);
  }

  @override
  void didUpdateWidget(covariant PetOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 中途打开安静模式，就别把已经冒出来的气泡继续留在屏幕上
    if (widget.quiet && !oldWidget.quiet) _dismissBubble();
  }

  /// 外部播报：直接复用气泡，忽略安静模式（播报是信息，不是闲聊）
  void _onBroadcast() {
    final text = PetOverlay.broadcast.value;
    if (text == null || text.isEmpty) return;
    PetOverlay.broadcast.value = null;
    if (!mounted) return;
    _hideTimer?.cancel();
    // 播报优先：彩蛋播到一半也让位给信息
    _ruaTimer?.cancel();
    setState(() {
      _rua = false;
      _line = text;
      _bubbleVisible = true;
    });
    _hideTimer = Timer(const Duration(seconds: 5), () {
      if (mounted) setState(() => _bubbleVisible = false);
    });
  }

  @override
  void dispose() {
    if (!widget.externalBubbles) PetOverlay.broadcast.removeListener(_onBroadcast);
    _hideTimer?.cancel();
    _ruaTimer?.cancel();
    _breath.dispose();
    _pop.dispose();
    super.dispose();
  }

  void _handleTap() {
    // 先弹跳：安静模式下也要有「摸到了」的反馈
    _pop.forward(from: 0);
    PetSound.poke();
    final now = DateTime.now();
    if (now.difference(_lastPokeAt).inSeconds > 8) _pokeCount = 0;
    _lastPokeAt = now;
    _pokeCount++;
    if (_pokeCount >= 4) {
      _pokeCount = 0;
      _showRua();
      return;
    }
    if (widget.quiet) return;
    if (widget.onTalk != null) {
      widget.onTalk!(WhaleQuips.pick());
      return;
    }
    final geometry = _measureBubble();
    _hideTimer?.cancel();
    _ruaTimer?.cancel();
    setState(() {
      _rua = false;
      _line = _pickLine();
      _bubbleVisible = true;
      if (geometry != null) {
        _extendLeft = geometry.extendLeft;
        _room = geometry.room;
      }
    });
    _hideTimer = Timer(const Duration(milliseconds: 3500), () {
      if (mounted) setState(() => _bubbleVisible = false);
    });
  }

  /// 连点 4 次：冒一段 bonus 帧序列彩蛋
  void _showRua() {
    _hideTimer?.cancel();
    _ruaTimer?.cancel();
    final geometry = _measureBubble();
    setState(() {
      _rua = true;
      _ruaFrame = 0;
      _ruaElapsed = 0;
      _bubbleVisible = true;
      if (geometry != null) {
        _extendLeft = geometry.extendLeft;
        _room = geometry.room;
      }
    });
    // 按 60ms 一拍推进帧号：总时长正好等于四帧时长之和，最后一帧多停一会
    _ruaTimer = Timer.periodic(const Duration(milliseconds: 60), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      _ruaElapsed += 60;
      var acc = 0;
      var frame = _ruaFrameMs.length - 1;
      for (var i = 0; i < _ruaFrameMs.length; i++) {
        acc += _ruaFrameMs[i];
        if (_ruaElapsed < acc) {
          frame = i;
          break;
        }
      }
      if (frame != _ruaFrame) setState(() => _ruaFrame = frame);
    });
    final total = _ruaFrameMs.fold<int>(0, (a, b) => a + b);
    _hideTimer = Timer(Duration(milliseconds: total + 800), () {
      _ruaTimer?.cancel();
      if (mounted) {
        setState(() {
          _bubbleVisible = false;
          _rua = false;
        });
      }
    });
  }

  /// 量出宠物在屏幕上的位置：决定气泡往哪边展开、能有多宽
  ({bool extendLeft, double room})? _measureBubble() {
    final object = context.findRenderObject();
    if (object is! RenderBox || !object.hasSize) return null;
    final origin = object.localToGlobal(Offset.zero);
    final screenWidth = MediaQuery.sizeOf(context).width;
    final extendLeft = origin.dx + object.size.width / 2 > screenWidth / 2;
    // 两侧各留 12 的余量，气泡贴边但不顶到屏幕边
    final room = extendLeft
        ? origin.dx + object.size.width - 12
        : screenWidth - origin.dx - 12;
    return (extendLeft: extendLeft, room: room);
  }

  void _dismissBubble() {
    _hideTimer?.cancel();
    _hideTimer = null;
    // 彩蛋中途被外部播报/安静模式打断时，帧序列也要一起停，别留个空转的定时器
    _ruaTimer?.cancel();
    _ruaTimer = null;
    if (!_bubbleVisible) return;
    setState(() {
      _bubbleVisible = false;
      _rua = false;
    });
  }

  /// 按时间给一句问候：一半概率走固定台词，一半走问候
  String _timeGreeting() {
    final h = DateTime.now().hour;
    if (h < 5) return '这个点还不睡';
    if (h < 9) return '早';
    if (h < 13) return '中午好';
    if (h < 19) return '下午好';
    if (h < 23) return '晚上好';
    return '快睡了';
  }

  String _pickLine() {
    if (_rand.nextInt(2) == 0) {
      final g = _timeGreeting();
      if (g != _lastLine) {
        _lastLine = g;
        return g;
      }
    }
    final pool = _lines.where((line) => line != _lastLine).toList();
    final next = pool[_rand.nextInt(pool.length)];
    _lastLine = next;
    return next;
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: widget.size,
      height: widget.size,
      // 气泡画在宠物上方，超出自身范围也要能看见
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(child: _buildPet()),
          _buildBubble(context),
        ],
      ),
    );
  }

  Widget _buildPet() {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _handleTap,
      onLongPress: widget.onLongPress,
      child: AnimatedBuilder(
        animation: Listenable.merge(<Listenable>[_breath, _pop]),
        builder: (context, child) {
          // 呼吸和弹跳是两回事，乘在一起才不会互相覆盖
          final scale = _breathScale.value * _popScale.value;
          return Transform.scale(scale: scale, child: child);
        },
        child: Align(
          alignment: Alignment.bottomCenter,
          child: PetSprite(height: widget.size * 1.45),
        ),
      ),
    );
  }

  Widget _buildBubble(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final room = _room ?? screenWidth - 32;
    // 上限 220：再宽就不像宠物说话，倒像弹了个对话框
    final maxWidth = math.min(220.0, math.max(40.0, room));
    return Positioned(
      bottom: widget.size + 6,
      left: _extendLeft ? null : 0,
      right: _extendLeft ? 0 : null,
      // 只锚宠物的一条边：宠物在屏幕右侧时把气泡右边贴住宠物右边，气泡往
      // 屏幕里长，不会被右边缘切掉；宽度再被 ConstrainedBox 按量出来的
      // 可用空间卡住，所以窄屏、贴边摆放都不会顶出屏幕
      child: IgnorePointer(
        child: AnimatedOpacity(
          opacity: _bubbleVisible ? 1 : 0,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          child: AnimatedScale(
            scale: _bubbleVisible ? 1 : 0.94,
            alignment: _extendLeft
                ? Alignment.bottomRight
                : Alignment.bottomLeft,
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            // 宽度跟着文字走，最多两行；长句子省略，不靠撑宽气泡解决
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxWidth),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: WhaleColors.surface,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: WhaleColors.divider),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x14000000),
                      blurRadius: 8,
                      offset: Offset(0, 2),
                    ),
                  ],
                ),
                child: _rua
                    ? ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        // 与 PetSprite 的帧播放一致：每帧一张 Image.asset，
                        // 用 AnimatedSwitcher 做短交叉淡入，播完停在最后一帧
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 120),
                          switchInCurve: Curves.easeOutCubic,
                          switchOutCurve: Curves.easeInCubic,
                          child: Image.asset(
                            'assets/pet2/bonus_${_ruaFrame + 1}.png',
                            key: ValueKey<int>(_ruaFrame),
                            height: 96,
                            fit: BoxFit.contain,
                            errorBuilder: (_, __, ___) =>
                                const SizedBox.shrink(),
                          ),
                        ),
                      )
                    : Text(
                        _line,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.35,
                          fontWeight: FontWeight.w400,
                          color: WhaleColors.textPrimary,
                          decoration: TextDecoration.none,
                        ),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
