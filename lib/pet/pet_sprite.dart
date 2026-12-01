import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/motion.dart';

import 'pet_mood.dart';
import 'pet_pack.dart';

/// 精灵播放器：读素材包、按帧时长播放、跟随宠物状态切换
///
/// 素材是透明 PNG 单帧序列；以后换成 sprite sheet 只需改 [PetAnimation] 的
/// 取图方式，这里的状态机与播放逻辑不变。
class PetSprite extends StatefulWidget {
  final double height;

  const PetSprite({super.key, required this.height});

  @override
  State<PetSprite> createState() => _PetSpriteState();
}

class _PetSpriteState extends State<PetSprite> {
  PetPack? _pack;
  PetAnimation? _anim;
  String _animName = 'idle';
  int _frame = 0;
  int _elapsedMs = 0;
  bool _bonus = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    PetMoodBus.tick.addListener(_onMood);
    PetMoodBus.bonus.addListener(_onBonus);
    _load();
  }

  Future<void> _load() async {
    try {
      final raw = await rootBundle.loadString('assets/pet2/pack.json');
      final pack = PetPack.parse(raw);
      if (!mounted) return;
      setState(() {
        _pack = pack;
        _anim = pack.animationFor(PetMoodBus.mood.state) ??
            pack.animations['idle'];
        _animName = _packStateName(pack, PetMoodBus.mood.state);
        _frame = 0;
        _elapsedMs = 0;
      });
      _startTimer();
    } catch (_) {
      // 素材包缺失时不阻塞挂件：保留占位
    }
  }

  String _packStateName(PetPack pack, String state) =>
      pack.states[state] ?? state;

  void _startTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(milliseconds: 50), (_) {
      final now = DateTime.now();
      PetMoodBus.mood.tick(now);
      if (!mounted || _anim == null) return;
      final anim = _anim!;
      if (anim.assets.isEmpty) return;
      _elapsedMs += 50;
      final dur = anim.durations[_frame.clamp(0, anim.durations.length - 1)];
      if (_elapsedMs >= dur) {
        _elapsedMs = 0;
        var next = _frame + 1;
        if (next >= anim.assets.length) {
          if (_bonus) {
            _bonus = false;
            _applyState(PetMoodBus.mood.state);
            return;
          }
          next = anim.loop ? 0 : anim.assets.length - 1;
        }
        setState(() => _frame = next);
      }
    });
  }

  void _applyState(String state) {
    final pack = _pack;
    if (pack == null) return;
    final anim = pack.animationFor(state);
    if (anim == null || anim.assets.isEmpty) return;
    setState(() {
      _animName = _packStateName(pack, state);
      _anim = anim;
      _frame = 0;
      _elapsedMs = 0;
    });
  }

  void _onMood() {
    if (_bonus) return;
    _applyState(PetMoodBus.mood.state);
  }

  void _onBonus() {
    final pack = _pack;
    final bonus = pack?.animations['bonus'];
    if (bonus == null || bonus.assets.isEmpty) return;
    setState(() {
      _bonus = true;
      _anim = bonus;
      _animName = 'bonus';
      _frame = 0;
      _elapsedMs = 0;
    });
  }

  @override
  void dispose() {
    PetMoodBus.tick.removeListener(_onMood);
    PetMoodBus.bonus.removeListener(_onBonus);
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final anim = _anim;
    final pack = _pack;
    if (anim == null || anim.assets.isEmpty || pack == null) {
      return Container(
        width: widget.height * (pack?.canvasW ?? 384) / (pack?.canvasH ?? 576),
        height: widget.height,
        color: const Color(0x00000000),
      );
    }
    final asset = anim.assets[_frame.clamp(0, anim.assets.length - 1)];
    final width = widget.height * pack.canvasW / pack.canvasH;
    return AnimatedSwitcher(
      duration: AppMotion.of(context, AppMotion.fast),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      child: Image.asset(
        asset,
        key: ValueKey('$_animName-$asset'),
        width: width,
        height: widget.height,
        fit: BoxFit.contain,
        gaplessPlayback: true,
        filterQuality:
            pack.pixelArt ? FilterQuality.none : FilterQuality.medium,
        errorBuilder: (context, error, stackTrace) => Container(
          width: width,
          height: widget.height,
          color: const Color(0xFFE8EEFF),
          alignment: Alignment.center,
          child: Icon(
            Icons.pets,
            size: widget.height * 0.3,
            color: const Color(0xFF9AA6C4),
          ),
        ),
      ),
    );
  }
}
