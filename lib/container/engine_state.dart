import 'package:flutter/foundation.dart';

import 'engine_service.dart';
import '../service/manager.dart';

/// 引擎对外唯一状态：页面只读它，不再各自拼 phase/url 猜
enum EngineStatus { unknown, starting, ready, stopping, stopped, failed }

/// 失败分类：界面按类型给建议，不用解析原始日志
enum EngineFailureKind { permission, credential, timeout, port, missing, unknown }

class EngineFailure {
  final EngineFailureKind kind;
  final String message;

  const EngineFailure(this.kind, this.message);
}

/// 引擎状态机：串行化启动、失败分类、重试计数，所有页面共用
class EngineStateMachine extends ChangeNotifier {
  EngineStateMachine._() {
    EngineService.instance.phase.addListener(_syncFromService);
    _syncFromService();
  }

  static final EngineStateMachine instance = EngineStateMachine._();

  EngineStatus _status = EngineStatus.unknown;
  String _message = '正在连接引擎';
  EngineFailure? _failure;
  DateTime? _changedAt;
  int _attempts = 0;
  Future<bool>? _inflight;

  /// 上一次对外广播的引擎地址：重启后端口/token 会变，即使状态还是 ready
  /// 也要通知监听者（会话树、对话页据此重建连接）
  String _lastUrl = '';

  EngineStatus get status => _status;
  String get message => _message;
  EngineFailure? get failure => _failure;
  DateTime? get changedAt => _changedAt;
  int get attempts => _attempts;
  bool get isReady => _status == EngineStatus.ready;
  bool get isBusy =>
      _status == EngineStatus.starting || _status == EngineStatus.stopping;
  bool get canRetry => _status == EngineStatus.failed;
  String get url => EngineService.instance.url;
  int get port => EngineService.instance.port;

  void _set(EngineStatus s, String message, {EngineFailure? failure}) {
    _status = s;
    _message = message;
    _failure = failure;
    _changedAt = DateTime.now();
    notifyListeners();
  }

  void _syncFromService() {
    if (_status == EngineStatus.starting || _status == EngineStatus.stopping) {
      return;
    }
    switch (EngineService.instance.phase.value) {
      case EnginePhase.running:
        final url = EngineService.instance.url;
        if (url.isNotEmpty) {
          if (_status != EngineStatus.ready || _lastUrl != url) {
            _lastUrl = url;
            _set(EngineStatus.ready, '引擎已就绪');
          }
        }
      case EnginePhase.starting:
        _set(EngineStatus.starting, '正在启动引擎');
      case EnginePhase.stopped:
        if (_status != EngineStatus.failed) {
          _set(EngineStatus.stopped, '引擎未启动');
        }
      case EnginePhase.unknown:
        break;
    }
  }


  /// 幂等的「保证可用」：并发调用会共用同一次启动
  Future<bool> ensureReady() {
    if (_status == EngineStatus.ready && url.isNotEmpty) {
      return Future.value(true);
    }
    final pending = _inflight;
    if (pending != null) return pending;
    final f = _startOnce();
    _inflight = f;
    f.whenComplete(() => _inflight = null);
    return f;
  }

  Future<bool> _startOnce() async {
    _attempts++;
    _set(EngineStatus.starting, '正在启动引擎');
    try {
      final r = await EngineService.instance.start();
      if (r.ok && EngineService.instance.url.isNotEmpty) {
        _lastUrl = EngineService.instance.url;
        _set(EngineStatus.ready, '引擎已就绪');
        return true;
      }
      _fail(r.error.isEmpty ? '引擎启动失败' : r.error);
      return false;
    } catch (e) {
      _fail('引擎启动异常：$e');
      return false;
    }
  }

  void _fail(String raw) {
    _set(
      EngineStatus.failed,
      raw,
      failure: classifyEngineFailure(raw),
    );
  }

  Future<void> stop() async {
    _set(EngineStatus.stopping, '正在停止引擎');
    try {
      await EngineService.instance.stop();
    } finally {
      _set(EngineStatus.stopped, '引擎未启动');
    }
  }

  Future<bool> retry() async {
    _attempts = 0;
    return ensureReady();
  }

  /// 装插件等需要重启：走状态机，不再由页面直接 stop/start
  Future<bool> restart() async {
    await stop();
    return ensureReady();
  }
}

/// 失败分类：给界面建议用，不解析日志细节
EngineFailure classifyEngineFailure(String raw) {
  final t = raw.toLowerCase();
  if (t.contains('权限') || t.contains('permission') || t.contains('eacces')) {
    return EngineFailure(EngineFailureKind.permission, raw);
  }
  if (t.contains('api key') || t.contains('凭证') || t.contains('401')) {
    return EngineFailure(EngineFailureKind.credential, raw);
  }
  if (t.contains('超时') || t.contains('timeout') || t.contains('40 秒')) {
    return EngineFailure(EngineFailureKind.timeout, raw);
  }
  if (t.contains('端口') || t.contains('port')) {
    return EngineFailure(EngineFailureKind.port, raw);
  }
  if (t.contains('missing') || t.contains('运行环境') || t.contains('缺失')) {
    return EngineFailure(EngineFailureKind.missing, raw);
  }
  return EngineFailure(EngineFailureKind.unknown, raw);
}

/// ServiceManager 的状态映射（附加服务用；引擎本体走 EngineStateMachine）
EngineStatus mapServicePhase(ServicePhase phase) => switch (phase) {
      ServicePhase.running => EngineStatus.ready,
      ServicePhase.starting => EngineStatus.starting,
      ServicePhase.stopping => EngineStatus.stopping,
      _ => EngineStatus.stopped,
    };
