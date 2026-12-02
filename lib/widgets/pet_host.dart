import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../pages/pet_settings_page.dart';
import '../pet/pet_broadcast.dart';
import '../pet/pet_mood.dart';
import '../pet/pet_view.dart';
import '../store.dart';
import '../theme.dart';
import '../theme/tokens.dart';

/// 全局挂件宿主：把鲸鲸浮在整个应用之上，可拖动、可避让键盘
///
/// 放在 MaterialApp.builder 里，叠在 Navigator 之上，所有页面都能看到。
/// 拖动松手是否吸附、键盘弹出是否上移，都按宠物设置里的选项执行；
/// 气泡由宿主自己画，保证不会被键盘遮住。
class PetHost extends StatefulWidget {
  /// 设置页改完挂件参数后 +1，让全局挂件立即生效
  static final ValueNotifier<int> reload = ValueNotifier<int>(0);

  /// 开屏与首次引导期间隐藏挂件，进主界面后再出现
  static final ValueNotifier<bool> visible = ValueNotifier<bool>(true);

  static _PetHostState? _active;

  /// 让现在的鲸鲸冒一句气泡（彩蛋台词交给挂件，不再画在余额卡上）
  static void showBubble(String text, {Duration duration = const Duration(seconds: 5)}) {
    _active?._showBubble(text, duration);
  }

  final Widget child;
  final GlobalKey<NavigatorState> navKey;

  const PetHost({super.key, required this.child, required this.navKey});

  @override
  State<PetHost> createState() => _PetHostState();
}

class _PetHostState extends State<PetHost> {
  static const _petCh = MethodChannel('whaledock/pet_overlay');
  bool _on = true;
  bool _quiet = false;
  bool _avoidKeyboard = true;
  double _size = 72;
  bool _resting = false;

  /// 位置用「可用区域内的偏移」保存，屏幕尺寸变化时不会跑出去
  Offset? _pos;
  double _keyboard = 0;
  String? _bubble;
  Timer? _bubbleTimer;
  Timer? _restTimer;
  bool _kbEggShown = false;

  @override
  void initState() {
    super.initState();
    PetHost._active = this;
    PetHost.reload.addListener(_onReload);
    PetMoodBus.tick.addListener(_pushMood);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    _pushMood();
  }

  void _onReload() => _load();

  /// 把当前宠物状态推给应用外悬浮窗（若在运行）
  void _pushMood() {
    _petCh
        .invokeMethod<bool>('state', {'mood': PetMoodBus.mood.state})
        .catchError((_) => false);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final kb = MediaQuery.of(context).viewInsets.bottom;
    if (kb != _keyboard) {
      _keyboard = kb;
      if (kb > 0) {
        _kbEggShown = false;
      } else {
        _hideBubble();
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _maybeKeyboardEgg();
      });
    }
  }

  @override
  void dispose() {
    if (identical(PetHost._active, this)) PetHost._active = null;
    PetMoodBus.tick.removeListener(_pushMood);
    PetHost.reload.removeListener(_onReload);
    _bubbleTimer?.cancel();
    _restTimer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final on = await Store.petEnabled();
    final size = await Store.petSize();
    final quiet = await Store.petQuiet();
    final avoid = await Store.petAvoidKeyboard();
    final pos = await Store.petPosition();
    if (!mounted) return;
    setState(() {
      _on = on;
      _size = size.clamp(56.0, 120.0);
      _quiet = quiet;
      _avoidKeyboard = avoid;
      final mq = MediaQuery.of(context);
      _pos = pos == null
          ? null
          : Offset(
              pos.x * (mq.size.width - _size - 24) + 12,
              pos.y *
                      (mq.size.height -
                          _size -
                          24 -
                          mq.padding.top -
                          mq.viewInsets.bottom) +
                  mq.padding.top,
            );
    });
  }

  Future<void> _savePos(Offset p) async {
    final mq = MediaQuery.of(context);
    final w = (mq.size.width - _size - 24);
    final h = (mq.size.height - _size - 24 - mq.padding.top);
    if (w <= 0 || h <= 0) return;
    await Store.setPetPosition(
      ((p.dx - 12) / w).clamp(0.0, 1.0),
      ((p.dy - mq.padding.top) / h).clamp(0.0, 1.0),
    );
  }

  /// 键盘挡住挂件时：气泡保证可见，挂件本身可以被挡住
  void _maybeKeyboardEgg() {
    if (_keyboard <= 0 || _kbEggShown || !_on || _resting) return;
    if (_avoidKeyboard) return;
    final mq = MediaQuery.of(context);
    final pos =
        _pos ?? Offset(mq.size.width - _size - 12, mq.size.height - _size - 10);
    final petBottom = pos.dy + _size;
    final keyboardTop = mq.size.height - _keyboard;
    if (petBottom < keyboardTop) return;
    _kbEggShown = true;
    _bubble = PetBroadcast.keyboardBlockedText();
    _bubbleTimer?.cancel();
    _bubbleTimer = Timer(const Duration(seconds: 4), _hideBubble);
    setState(() {});
  }

  void _showBubble(String text, Duration duration) {
    if (!mounted || text.trim().isEmpty) return;
    setState(() => _bubble = text);
    _bubbleTimer?.cancel();
    _bubbleTimer = Timer(duration, _hideBubble);
  }

  void _hideBubble() {
    _bubbleTimer?.cancel();
    if (mounted) setState(() => _bubble = null);
  }

  void _menu() {
    final nav = widget.navKey.currentState;
    if (nav == null) return;
    showModalBottomSheet<void>(
      context: nav.overlay!.context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.pets_outlined),
              title: const Text('宠物设置'),
              onTap: () {
                Navigator.of(ctx).pop();
                nav.push(
                  MaterialPageRoute<void>(
                    builder: (_) => const PetSettingsPage(),
                  ),
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.bedtime_outlined),
              title: const Text('歇一会儿（一小时）'),
              onTap: () {
                Navigator.of(ctx).pop();
                setState(() => _resting = true);
                _restTimer?.cancel();
                _restTimer = Timer(const Duration(hours: 1), () {
                  if (mounted) setState(() => _resting = false);
                });
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_on || _resting) return widget.child;
    final mq = MediaQuery.of(context);
    final maxX = mq.size.width - _size - 12;
    final bottomInset = _avoidKeyboard ? _keyboard : 0.0;
    final maxY = mq.size.height - _size - bottomInset - 8;
    final defaultPos = Offset(mq.size.width - _size - 12, maxY);
    var pos = _pos ?? defaultPos;
    if (_avoidKeyboard && _keyboard > 0) {
      pos = Offset(pos.dx, math.min(pos.dy, maxY).toDouble());
    }
    pos = Offset(
      pos.dx.clamp(12.0, maxX),
      pos.dy.clamp(mq.padding.top + 4, maxY),
    );
    return Stack(
      children: [
        widget.child,
        Positioned(
          left: pos.dx,
          top: pos.dy,
          child: GestureDetector(
            onPanStart: (_) {},
            onPanUpdate: (d) {
              final next = Offset(
                (pos.dx + d.delta.dx).clamp(12.0, maxX),
                (pos.dy + d.delta.dy).clamp(8.0, maxY),
              );
              setState(() => _pos = next);
            },
            onPanEnd: (_) async {
              // 不做吸附：松手位置就是当前位置。
              final settled = _pos ?? pos;
              setState(() => _pos = settled);
              await _savePos(settled);
            },
            child: PetOverlay(size: _size, quiet: _quiet, onLongPress: _menu),
          ),
        ),
        if (_bubble != null)
          _bubbleLayer(context, mq, pos),
      ],
    );
  }
  /// 气泡放在伙伴周围有空间的一侧：先上、再右、再左、再下，全部越界时选最大可用区域。
  Widget _bubbleLayer(BuildContext context, MediaQueryData mq, Offset pos) {
    final safeTop = mq.padding.top + 8;
    final safeBottom =
        mq.size.height - mq.padding.bottom - (_avoidKeyboard ? _keyboard : 0) - 8;
    const gap = 8.0;
    const bh = 64.0;
    final bw = math.min(220.0, mq.size.width - 24);
    double leftFor(double centerX) =>
        (centerX - bw / 2).clamp(12.0, mq.size.width - bw - 12);
    final top = pos.dy - gap - bh;
    double left;
    double topPos;
    Alignment origin;
    if (top >= safeTop) {
      left = leftFor(pos.dx + _size / 2);
      topPos = top;
      origin = Alignment.bottomCenter;
    } else if (pos.dx + _size + gap + bw <= mq.size.width - 12) {
      left = pos.dx + _size + gap;
      topPos = (pos.dy + _size / 2 - bh / 2).clamp(safeTop, safeBottom - bh);
      origin = Alignment.centerLeft;
    } else if (pos.dx - gap - bw >= 12) {
      left = pos.dx - gap - bw;
      topPos = (pos.dy + _size / 2 - bh / 2).clamp(safeTop, safeBottom - bh);
      origin = Alignment.centerRight;
    } else if (pos.dy + _size + gap + bh <= safeBottom) {
      left = leftFor(pos.dx + _size / 2);
      topPos = pos.dy + _size + gap;
      origin = Alignment.topCenter;
    } else {
      left = leftFor(pos.dx + _size / 2);
      topPos = top.clamp(safeTop, safeBottom - bh);
      origin = Alignment.bottomCenter;
    }
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final dot = TweenAnimationBuilder<double>(
      key: ValueKey(_bubble),
      tween: Tween<double>(begin: reduceMotion ? 1 : 0, end: 1),
      duration: Duration(milliseconds: reduceMotion ? 0 : 180),
      curve: Curves.easeOutCubic,
      builder: (context, t, child) => Opacity(
        opacity: t.clamp(0.0, 1.0),
        child: Transform.scale(
          scale: reduceMotion ? 1 : 0.94 + 0.06 * t,
          alignment: origin,
          child: child,
        ),
      ),
      child: Container(
        constraints: BoxConstraints(maxWidth: bw),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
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
        child: Text(
          _bubble!,
          style: TextStyle(
            fontSize: 12,
            height: 1.4,
            fontWeight: FontWeight.w400,
            color: WhaleColors.textPrimary,
          ),
        ),
      ),
    );
    return Positioned(
      left: left,
      top: topPos,
      child: IgnorePointer(child: dot),
    );
  }

}
