import 'package:flutter/foundation.dart';

import 'runtime_env.dart';
import '../util/log_archive.dart';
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

  bool _userStop = false;

  /// 兼容层模式：native（link 可用）/ rename（已接管）/ 空（没挂上）
  String _linkMode = '';
  String get linkMode => _linkMode;

  ServiceManifest? get _manifest => ServiceManager.instance.byId(id);

  String get url => ServiceManager.instance.urlOf(id);
  int get port => ServiceManager.instance.portOf(id);
  String get logPath => ServiceManager.instance.logPathOf(id);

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
    _userStop = false;
    final r = await ServiceManager.instance.start(m);
    _syncPhase();
    // 复用上次遗留的进程时没有本次启动日志，跳过兼容层自证（那是上一次启动时验过的）
    if (r.ok && !r.adopted) {
      final problem = await _verifyLinkGuard();
      if (problem.isNotEmpty) {
        // 兼容层没生效就停下来：继续跑下去，用户会在几轮对话后才撞上保存失败
        await ServiceManager.instance.stop(m);
        phase.value = EnginePhase.stopped;
        return EngineResult(ok: false, logPath: r.logPath, error: problem);
      }
    }
    return EngineResult(
      ok: r.ok,
      aborted: r.aborted,
      code: r.code,
      logPath: r.logPath,
      error: r.error,
    );
  }

  /// 启动后核对「会话发布的兼容层」是否真的生效
  ///
  /// 判据用引擎自己打的 banner（含探测出的模式），不看我们写没写标记：
  /// 标记可能是上一次留下的，只有引擎现场自证才算数。
  /// 返回空串 = 没问题，否则返回给用户看的一句话。
  Future<String> _verifyLinkGuard() async {
    RegExpMatch? hit;
    // banner 是引擎一启动就打的，但日志落盘是异步的：留三次重试，免得误判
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
    _userStop = true;
    phase.value = EnginePhase.stopped;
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
    final text = await fullLog();
    if (text.isEmpty) return '';
    final all = text.split('\n');
    if (all.length <= lines) return text;
    return all.sublist(all.length - lines).join('\n');
  }

  Future<String> fullLog() async {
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
