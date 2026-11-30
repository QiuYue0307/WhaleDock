import 'package:flutter/foundation.dart';

/// 宠物状态信号：由对话事件驱动，宠物自己不知道引擎细节
enum PetSignal {
  turnStart,
  streaming,
  toolStart,
  waitingApproval,
  waitingQuestion,
  notice,
  error,
  turnEnd,
}

/// 宠物状态归约（纯函数思路，便于单测）
///
/// 优先级：error > attention（等审批/等回答）> working（工具）> thinking（流式）
/// > notice > idle；短暂状态带过期时间，过期自动回 idle。
class PetMood {
  String state = 'idle';
  DateTime? _until;

  static const _priority = {
    'idle': 1,
    'notice': 2,
    'thinking': 3,
    'working': 4,
    'attention': 5,
    'error': 6,
  };

  void _set(String next, DateTime now, Duration hold) {
    final cur = _priority[state] ?? 1;
    final nxt = _priority[next] ?? 1;
    // 低优先级不能盖掉还没过期的高优先级状态
    if (_until != null && now.isBefore(_until!) && nxt < cur) return;
    state = next;
    _until = now.add(hold);
  }

  void apply(PetSignal signal, DateTime now) {
    tick(now);
    switch (signal) {
      case PetSignal.turnStart:
      case PetSignal.streaming:
        _set('thinking', now, const Duration(seconds: 20));
      case PetSignal.toolStart:
        _set('working', now, const Duration(seconds: 30));
      case PetSignal.waitingApproval:
      case PetSignal.waitingQuestion:
        _set('attention', now, const Duration(seconds: 15));
      case PetSignal.notice:
        _set('notice', now, const Duration(seconds: 3));
      case PetSignal.error:
        _set('error', now, const Duration(seconds: 6));
      case PetSignal.turnEnd:
        // 回合结束无条件回 idle：working 的 30 秒保护不能把结束挡掉
        state = 'idle';
        _until = now.add(const Duration(seconds: 2));
    }
  }

  void tick(DateTime now) {
    if (_until != null && now.isAfter(_until!)) {
      state = 'idle';
      _until = null;
    }
  }
}

/// 全局宠物状态总线：对话控制器发信号，挂件/悬浮窗订阅
class PetMoodBus {
  PetMoodBus._();

  static final PetMood mood = PetMood();

  /// 每次状态可能变化时 +1，供 UI 监听
  static final ValueNotifier<int> tick = ValueNotifier<int>(0);

  /// 触发一次彩蛋动画（rua）
  static final ValueNotifier<int> bonus = ValueNotifier<int>(0);

  static void send(PetSignal signal) {
    mood.apply(signal, DateTime.now());
    tick.value++;
  }

  static void playBonus() => bonus.value++;
}
