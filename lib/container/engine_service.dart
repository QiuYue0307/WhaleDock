import 'dart:io';

import 'package:flutter/foundation.dart';

import 'engine_daemon.dart';
import 'runtime_env.dart';
import '../util/app_log.dart';
import '../util/log_archive.dart';
import '../store.dart';
import '../service/manager.dart';
import '../service/manifest.dart';

/// 引擎所处阶段：由事件驱动，不靠轮询
enum EnginePhase { unknown, starting, running, stopped }

/// 一次启停的结果
class EngineResult {
  final bool ok;
  final bool aborted;
  final int code;

  /// 本次启动的完整日志文件（失败弹窗复制全文用）
  final String logPath;
  final String error;

  const EngineResult({
    required this.ok,
    this.aborted = false,
    this.code = 0,
    this.logPath = '',
    this.error = '',
  });
}

/// DSH 引擎的生命周期：ServiceManager 的一个薄壳
///
/// 启停、就绪判定、进程持有、记号写入都在 `ServiceManager`（由
/// `assets/services/dsh.json` 驱动），这里只做两件 DSH 特有的事：
/// - **就绪 = 从 stdout 认出带 token 的地址**（0.2.x 的硬栅栏，直接访问根路径是 401）
/// - 把 `ServicePhase` 翻成界面一直在用的 `EnginePhase`
///
/// 界面（首页卡片、工作台）保持原有 API 不变：phase / envTick / start / stop /
/// abort / port / tailLines / fullLog。
class EngineService {
  EngineService._() {
    ServiceManager.instance.tick.addListener(_onTick);
    ServiceManager.instance.onUnexpectedExit = _onUnexpectedExit;
  }
  static final EngineService instance = EngineService._();

  static const id = 'dsh';

  /// 阶段变化：界面据此渲染「未启动 / 启动中 / 运行中」
  final ValueNotifier<EnginePhase> phase = ValueNotifier<EnginePhase>(
    EnginePhase.unknown,
  );

  /// 工作台/附加服务状态变化时递增，相关页面监听它刷新
  final ValueNotifier<int> envTick = ValueNotifier<int>(0);

  /// 引擎意外退出（非用户主动停止）时回调，参数是退出码
  void Function(int code)? onUnexpectedExit;


  /// 上一次成功启动的耗时（毫秒），诊断页可读
  static int lastStartMs = 0;

  /// 兼容层模式：native（link 可用）/ rename（已接管）/ 空（没挂上）
  String _linkMode = '';
  String get linkMode => _linkMode;

  ServiceManifest? get _manifest => ServiceManager.instance.byId(id);

  String get url => ServiceManager.instance.urlOf(id);
  int get port => ServiceManager.instance.portOf(id);

  /// 服务模式下引擎的 stdout 由 Service 写进固定文件，直接读它
  String _daemonLogPath = '';

  String get logPath => _daemonLogPath.isNotEmpty
      ? _daemonLogPath
      : ServiceManager.instance.logPathOf(id);

  Future<void> _ensureDaemonLogPath() async {
    if (!EngineDaemon.enabled || _daemonLogPath.isNotEmpty) return;
    try {
      final home = await RuntimeEnv.instance.homePath();
      _daemonLogPath = '$home/.dsh/ohwhale-web.log';
    } catch (_) {}
  }

  /// 服务表初始化（清单 + 冷启动对账）；重复调用无副作用
  Future<void> _ensureInit() async {
    await ServiceManager.instance.init();
    _syncPhase();
  }

  /// 冷启动对账：读记号 + /proc，不跑脚本
  ///
  /// 记号说运行中但进程已死（被系统杀）→ 改回未启动；
  /// 进程真的还活着（罕见）→ 按脚本停掉，绝不留「显示运行中、实际没进程」
  Future<void> reconcile() async {
    await _ensureInit();
    // 不在这里静默覆盖脚本：脚本差异由「开屏检测 + 用户确认」走更新流程，
    // 静默替换会让「显示与实际」对不上（用户以为没更新，环境却悄悄变了）
    await ServiceManager.instance.reconcile();
    _syncPhase();
    if (phase.value == EnginePhase.unknown) phase.value = EnginePhase.stopped;
  }

  /// 启动：返回时要么已运行，要么失败（附日志路径）
  Future<EngineResult> start() async {
    await _ensureInit();
    final m = _manifest;
    if (m == null) {
      return const EngineResult(ok: false, error: '服务清单缺失，请重新安装应用');
    }
    final startedAt = DateTime.now();
    final stopwatch = Stopwatch()..start();
    // 安卓上引擎由前台 Service 持有：App 关掉后它还活着，下次打开只做重连
    if (EngineDaemon.enabled) {
      return _startViaDaemon(startedAt, stopwatch);
    }
    final r = await ServiceManager.instance.start(m);
    _syncPhase();
    // 复用上次遗留的进程时没有本次启动日志，跳过兼容层自证（那是上一次启动时验过的）
    if (r.ok && !r.adopted) {
      final problem = await _verifyLinkGuard(since: startedAt);
      if (problem.isNotEmpty) {
        // 兼容层没生效就停下来：继续跑下去，用户会在几轮对话后才撞上保存失败
        await ServiceManager.instance.stop(m);
        phase.value = EnginePhase.stopped;
        return EngineResult(
          ok: false,
          logPath: r.logPath,
          error: friendlyError(problem),
        );
      }
    }
    // 启动耗时打点：诊断页与日志里能看出是「引擎慢」还是「应用侧等太久」
    if (r.ok) {
      lastStartMs = stopwatch.elapsedMilliseconds;
      RuntimeEnv.instance.trace('引擎启动耗时 ${lastStartMs}ms（含就绪与自证）');
    }
    return EngineResult(
      ok: r.ok,
      aborted: r.aborted,
      code: r.code,
      logPath: r.logPath,
      error: r.error,
    );
  }

  /// 把底层错误翻成用户能照着做的说法
  ///
  /// 原始错误（脚本退出码、Node 报错）留给日志，界面只给「下一步做什么」。
  static String friendlyError(String raw) {
    final t = raw.toLowerCase();
    if (t.contains('40 秒') || t.contains('timeout') || t.contains('超时')) {
      return '引擎启动超时。可到日志页查看启动输出，或重新展开运行环境后再试';
    }
    if (t.contains('运行时缺失') ||
        t.contains('missing') ||
        t.contains('not found')) {
      return '运行环境不完整。请到鲸坞页的「引擎与运行环境」重新展开';
    }
    if (t.contains('eacces') || t.contains('permission denied')) {
      return '运行环境权限异常。请重新展开运行环境';
    }
    if (t.contains('api key') ||
        t.contains('credential') ||
        t.contains('401')) {
      return '模型凭证不可用。请先在设置里填写 API Key';
    }
    if (t.contains('port') || t.contains('端口')) {
      return '端口被占用。可改默认端口后重试';
    }
    return raw.isEmpty ? '引擎启动失败，可到日志页查看详情' : raw;
  }

  /// 服务模式启动：叫起前台 Service，然后靠标记等它就绪
  Future<EngineResult> _startViaDaemon(
    DateTime startedAt,
    Stopwatch stopwatch,
  ) async {
    // 先对账：标记可能停留在上一次的 running，但进程/端口已经没了
    await ServiceManager.instance.reconcile();
    _syncPhase();
    final before = (await RuntimeEnv.instance.marker('dsh_state')).trim();
    final warm = before == 'running' && phase.value == EnginePhase.running;
    AppLog.info('引擎服务启动前标记=$before 阶段=${phase.value} 热启动=$warm');
    try {
      await EngineDaemon.start();
    } catch (e) {
      return EngineResult(ok: false, error: friendlyError('无法启动引擎服务：$e'));
    }
    final waitStart = DateTime.now();
    final ready = await _waitDaemonReady(
      Duration(seconds: warm ? 5 : 40),
    );
    AppLog.info('等待引擎就绪 ready=$ready 耗时=${DateTime.now().difference(waitStart).inMilliseconds}ms');
    if (!ready) {
      // 超时就让它停下来，别留一个半开状态
      try {
        await EngineDaemon.stop();
      } catch (_) {}
      return EngineResult(
        ok: false,
        error: warm
            ? '引擎服务状态与预期不一致，请重试或看日志'
            : '引擎在 40 秒内没有就绪，可到日志页查看启动输出',
      );
    }
    await ServiceManager.instance.reconcile();
    _syncPhase();
    if (phase.value != EnginePhase.running || url.isEmpty) {
      // 标记 running 但端口/进程校验不过：不要向上报成功
      AppLog.info('引擎启动后校验失败 phase=${phase.value} url=${url.isEmpty ? '空' : '有'}');
      try {
        await EngineDaemon.stop();
      } catch (_) {}
      return const EngineResult(
        ok: false,
        error: '引擎进程未就绪（端口探测失败），请到日志页查看启动输出',
      );
    }
    await _ensureDaemonLogPath();
    // 热启动/接管：兼容层是上一次启动验过的，不再重复读大日志
    final problem = warm ? '' : await _verifyLinkGuard(since: startedAt);
    if (problem.isNotEmpty) {
      try {
        await EngineDaemon.stop();
      } catch (_) {}
      phase.value = EnginePhase.stopped;
      return EngineResult(ok: false, error: friendlyError(problem));
    }
    lastStartMs = stopwatch.elapsedMilliseconds;
    await Store.setAutoStartFails(0);
    AppLog.info('引擎启动完成 耗时 ${lastStartMs}ms 热启动=$warm');
    RuntimeEnv.instance.trace('引擎启动耗时 ${lastStartMs}ms（服务模式）');
    return EngineResult(ok: true, logPath: logPath);
  }

  /// 等 Service 侧把 dsh_state 写成 running
  ///
  /// 引擎在另一个进程里，Dart 拿不到它的句柄，只能读标记；
  /// 失败态（failed/missing）直接返回，不必傻等满 40 秒。
  Future<bool> _waitDaemonReady(Duration timeout) async {
    final deadline = DateTime.now().add(timeout);
    var last = '';
    while (DateTime.now().isBefore(deadline)) {
      final state = (await RuntimeEnv.instance.marker('dsh_state')).trim();
      if (state != last) {
        last = state;
        AppLog.info('引擎标记=$state');
      }
      if (state == 'running') return true;
      if (state == 'failed' || state == 'missing') return false;
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    return false;
  }

  /// 启动后核对「会话发布的兼容层」是否真的生效
  ///
  /// 判据用引擎自己打的 banner（含探测出的模式），不看我们写没写标记：
  /// 标记可能是上一次留下的，只有引擎现场自证才算数。
  /// 返回空串 = 没问题，否则返回给用户看的一句话。
  Future<String> _verifyLinkGuard({DateTime? since}) async {
    // 优先读兼容层自己写的标记：比等日志落盘快，也不用解析 banner。
    // 标记可能是上一次留下的，用修改时间判断新鲜度，旧标记不算数。
    try {
      final home = await RuntimeEnv.instance.homePath();
      final markerFile = File('$home/.whaledock/link_guard');
      for (var i = 0; i < 3; i++) {
        try {
          final st = await markerFile.stat();
          if (st.type != FileSystemEntityType.notFound) {
            final fresh = since == null || st.modified.isAfter(since);
            if (fresh) {
              final mode = (await markerFile.readAsString()).trim();
              if (mode.isNotEmpty) {
                _linkMode = mode;
                return (mode.startsWith('error') ||
                        mode.startsWith('unavailable'))
                    ? '运行环境异常（$mode），请到首页重新展开运行环境'
                    : '';
              }
            }
          }
        } catch (_) {}
        await Future<void>.delayed(const Duration(milliseconds: 120));
      }
    } catch (_) {}
    // 兜底：读引擎日志里的 banner
    RegExpMatch? hit;
    for (var i = 0; i < 3 && hit == null; i++) {
      final log = await fullLog();
      hit = RegExp(r'link 兜底：mode=(\S+)').firstMatch(log);
      if (hit == null) {
        // 只补两次短等待：日志落盘通常是毫秒级，等太久会白白拖慢启动
        await Future<void>.delayed(const Duration(milliseconds: 180));
      }
    }
    if (hit == null) {
      return '运行环境缺少兼容层，请到首页重新展开运行环境';
    }
    final mode = hit.group(1) ?? '';
    _linkMode = mode;
    if (mode.startsWith('error') || mode.startsWith('unavailable')) {
      return '运行环境异常（$mode），请到首页重新展开运行环境';
    }
    return '';
  }

  /// 停止：界面下一帧就变「未启动」，这里负责 100% 停下来
  Future<EngineResult> stop() async {
    await _ensureInit();
    phase.value = EnginePhase.stopped;
    if (EngineDaemon.enabled) {
      try {
        await EngineDaemon.stop();
      } catch (e) {
        return EngineResult(ok: false, error: '停止引擎服务失败：$e');
      }
      // 等标记落定，界面与工作台都按它判断
      for (var i = 0; i < 20; i++) {
        final state = (await RuntimeEnv.instance.marker('dsh_state')).trim();
        if (state == 'stopped' || state == 'exited' || state.isEmpty) break;
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }
      phase.value = EnginePhase.stopped;
      envTick.value++;
      return const EngineResult(ok: true);
    }
    final m = _manifest;
    if (m == null) {
      return const EngineResult(ok: false, error: '服务清单缺失，请重新安装应用');
    }
    final r = await ServiceManager.instance.stop(m);
    phase.value = EnginePhase.stopped;
    envTick.value++;
    return EngineResult(
      ok: r.ok,
      code: r.code,
      logPath: r.logPath,
      error: r.error,
    );
  }

  /// 中止（启动中点的那颗按钮）：语义与停止相同，只是文案不同
  Future<EngineResult> abort() => stop();

  /// 最近 [lines] 行（失败弹窗只显示这么多，复制走完整日志文件）
  Future<String> tailLines(int lines) async {
    await _ensureDaemonLogPath();
    final text = await fullLog();
    if (text.isEmpty) return '';
    final all = text.split('\n');
    if (all.length <= lines) return text;
    return all.sublist(all.length - lines).join('\n');
  }

  Future<String> fullLog() async {
    await _ensureDaemonLogPath();
    final path = logPath;
    if (path.isEmpty) return '';
    return LogArchive.tail(path, maxBytes: 1000000);
  }

  void _onTick() {
    _syncPhase();
    envTick.value++;
  }

  void _syncPhase() {
    final p = ServiceManager.instance.phaseOf(id);
    final next = switch (p) {
      ServicePhase.running => EnginePhase.running,
      ServicePhase.starting || ServicePhase.stopping => EnginePhase.starting,
      ServicePhase.stopped => EnginePhase.stopped,
      ServicePhase.unknown => phase.value,
    };
    if (next != phase.value) phase.value = next;
  }

  void _onUnexpectedExit(String serviceId, int code) {
    if (serviceId != id) return;
    _syncPhase();
    onUnexpectedExit?.call(code);
  }
}
