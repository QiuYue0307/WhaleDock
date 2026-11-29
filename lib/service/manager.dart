import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../container/container_runner.dart';
import '../container/runtime_env.dart';
import '../util/log_archive.dart';
import 'manifest.dart';

enum ServicePhase { unknown, stopped, starting, running, stopping }

class ServiceResult {
  final bool ok;
  final int code;
  final String logPath;
  final String error;

  /// 是否由用户主动停止/中止（与「超时、崩溃」区分开，界面据此决定弹不弹日志框）
  final bool aborted;

  /// 是否复用了上一次遗留的进程（此时没有本次启动日志，不能拿它做启动自证）
  final bool adopted;
  const ServiceResult({
    required this.ok,
    this.code = 0,
    this.logPath = '',
    this.error = '',
    this.aborted = false,
    this.adopted = false,
  });
}

/// 统一的服务运行时：安装 / 启动 / 停止 / 状态，全部按清单驱动
///
/// - start 由应用直接 spawn 进程并持有句柄：stdout 实时日志、exitCode 事件、
///   就绪探测（http/tcp/token），超时或失败都给完整日志
/// - stop 下一帧先由界面置为未启动，这里结束挂起的启动等待、TERM→KILL，
///   并确认进程真的没了
/// - status 只读记号文件，毫秒级
/// - 加一个服务 = 一份 assets/services/<id>.json，不改这里，也不改界面
class ServiceManager {
  ServiceManager._();
  static final ServiceManager instance = ServiceManager._();

  final ValueNotifier<int> tick = ValueNotifier<int>(0);
  final List<ServiceManifest> manifests = [];
  final Map<String, ServicePhase> phase = {};
  final Map<String, Process> _procs = {};
  final Map<String, String> _logPaths = {};
  final Map<String, int> _ports = {};
  final Map<String, String> _urls = {};
  final Map<String, Completer<ServiceResult>> _pending = {};
  final Map<String, bool> _userStop = {};
  bool _inited = false;

  /// 进程在「运行中」之后自己退出（被系统杀、崩溃）时回调
  void Function(String id, int code)? onUnexpectedExit;

  ServicePhase phaseOf(String id) => phase[id] ?? ServicePhase.unknown;
  int portOf(String id) => _ports[id] ?? 0;
  String urlOf(String id) => _urls[id] ?? '';
  String logPathOf(String id) => _logPaths[id] ?? '';

  ServiceManifest? byId(String id) {
    for (final m in manifests) {
      if (m.id == id) return m;
    }
    return null;
  }

  Future<void>? _initFuture;

  /// 单飞：清单加载是异步的，`_inited` 在 await 之前置位会让并发调用者
  /// 拿到空清单，界面就报「服务清单缺失」
  Future<void> init() => _initFuture ??= _doInit();

  Future<void> _doInit() async {
    if (_inited) return;
    manifests.addAll(await ServiceManifest.loadAll());
    _inited = true;
    for (final m in manifests) {
      phase[m.id] = ServicePhase.unknown;
    }
    await reconcile();
  }

  /// 冷启动对账：记号说运行中但进程没了 → 改成未启动
  Future<void> reconcile() async {
    for (final m in manifests) {
      // 启动/停止进行中的服务不参与对账：否则刚置的 starting/running 会被
      // 覆盖成 stopped，互斥闸失效，能再起出第二个引擎
      final ph = phase[m.id];
      if (ph == ServicePhase.starting || ph == ServicePhase.stopping) continue;
      final state = await _readMarker(m, m.marker);
      bool busy() =>
          phase[m.id] == ServicePhase.starting ||
          phase[m.id] == ServicePhase.stopping;
      if (state == 'running') {
        final pid = await _readMarker(m, _pidName(m));
        if (busy()) continue;
        if (pid.isEmpty || !await _alive(pid)) {
          if (busy()) continue;
          await _writeMarker(m, m.marker, 'stopped');
          await _writeMarker(m, m.urlFile, '');
          _urls[m.id] = '';
          phase[m.id] = ServicePhase.stopped;
        } else {
          final port = await _readMarker(m, m.portFile);
          final p = int.tryParse(port) ?? 0;
          // 进程还在但端口不通 = 引擎其实已经半死（被 OOM 后 pid 复用等）：
          // 不能显示「运行中」，否则工作台连不上、状态卡说谎
          final reachable = p > 0 && await _portAlive(p);
          if (busy()) continue;
          if (!reachable) {
            await _writeMarker(m, m.marker, 'stopped');
            await _writeMarker(m, m.urlFile, '');
            _urls[m.id] = '';
            phase[m.id] = ServicePhase.stopped;
          } else {
            phase[m.id] = ServicePhase.running;
            _ports[m.id] = p;
            _urls[m.id] = await _readMarker(m, m.urlFile);
          }
        }
      } else {
        if (!busy()) phase[m.id] = ServicePhase.stopped;
      }
    }
    _bump();
  }

  // ---------- 安装 ----------
  Future<ServiceResult> install(ServiceManifest m) async {
    final logPath = await LogArchive.create(m.id, 'install');
    final r = await ContainerRunner.instance.run(
      'cd "\$FILES_DIR/app-runtime" && bash ${m.installScript} ${m.installArgs.join(' ')}',
      timeout: const Duration(minutes: 60),
      onChunk: (s) => LogArchive.append(logPath, s),
    );
    final st = await _readMarker(m, m.marker);
    final ok = r.ok && st.isNotEmpty && st != 'failed';
    if (!ok) {
      await LogArchive.append(logPath, '\n>>> 安装失败（退出码 ${r.code}）\n');
    }
    LogArchive.prune();
    _bump();
    return ServiceResult(
      ok: ok,
      code: r.code,
      logPath: logPath,
      error: ok ? '' : '安装失败，详见日志',
    );
  }

  // ---------- 启动 ----------
  Future<ServiceResult> start(ServiceManifest m) {
    final p = phase[m.id];
    if (p == ServicePhase.starting) {
      return Future.value(const ServiceResult(ok: false, error: '正在启动'));
    }
    if (p == ServicePhase.running) {
      return Future.value(const ServiceResult(ok: true));
    }
    if (p == ServicePhase.stopping) {
      return Future.value(const ServiceResult(ok: false, error: '正在停止'));
    }
    return _startInner(m);
  }

  Future<ServiceResult> _startInner(ServiceManifest m) async {
    final env = RuntimeEnv.instance;
    phase[m.id] = ServicePhase.starting;
    _userStop[m.id] = false;
    _bump();

    // 已安装判定：记号存在且不是 failed（由别处负责部署的服务不查）
    if (m.requireInstalled) {
      final st = await _readMarker(m, m.marker);
      if (st.isEmpty || st == 'failed') {
        phase[m.id] = ServicePhase.stopped;
        _bump();
        return const ServiceResult(ok: false, error: '还没安装，请先到资源页安装');
      }
    }

    // 残留清理：pid 记号里若还有活进程，先停干净再起新的。
    // 停不干净就明确失败——宁可不起，也不留两个（脚本自己也会拒绝二次启动）
    if (!await _settleResidue(m)) {
      phase[m.id] = ServicePhase.stopped;
      await _writeMarker(m, m.marker, 'stopped');
      _bump();
      return ServiceResult(ok: false, error: '旧进程未能停止，请重试');
    }

    final logPath = await LogArchive.create(m.id, 'start');
    _logPaths[m.id] = logPath;
    await LogArchive.append(
        logPath, '>>> 启动 ${m.name} ${DateTime.now().toIso8601String()}\n');

    final home = await env.homePath();
    final files = await env.filesPath();
    final prefix = await env.prefixPath();
    final scripts = await env.scriptsPath();
    final port = m.portBase > 0 ? await _freePort(m.portBase, m.portAuto) : 0;
    _ports[m.id] = port;

    String expand(String s) => s
        .replaceAll(r'$PREFIX', prefix)
        .replaceAll(r'$HOME', home)
        .replaceAll(r'$FILES', files)
        .replaceAll(r'$SCRIPTS', scripts)
        .replaceAll(r'$MODELS', '$home/ai/models')
        .replaceAll(r'$PORT', '$port');
    final exec = expand(m.exec);
    final args = m.args.map(expand).toList();

    final environment = await env.execEnv();
    environment['LD_LIBRARY_PATH'] = '$prefix/lib';

    // 前面一串 await（残留清理/端口/读路径/写记号）期间，stop 可能已经跑完：
    // 这时候不能再 spawn，否则「停止后又起来一个引擎」
    if (_userStop[m.id] == true || phase[m.id] == ServicePhase.stopping) {
      phase[m.id] = ServicePhase.stopped;
      _bump();
      return const ServiceResult(ok: false, aborted: true, error: '已中止');
    }

    Process proc;
    try {
      proc = await Process.start(exec, args,
          environment: environment, workingDirectory: home);
    } catch (e) {
      // 不把安装记号写成 failed：failed 会让 requireInstalled 判成「还没安装」，
      // 一次启动失败就把已装好的服务判成未安装（llama 尤其会这样）。
      await _writeMarker(m, m.marker, 'stopped');
      phase[m.id] = ServicePhase.stopped;
      await LogArchive.append(logPath, '无法启动：$e\n');
      _bump();
      return ServiceResult(ok: false, logPath: logPath, error: '无法启动：$e');
    }
    // spawn 也可能挂起：真正起来之后再确认一次没被取消，
    // 否则「点了中止、引擎还是起来了」这个窗口依然存在
    if (_userStop[m.id] == true || phase[m.id] == ServicePhase.stopping ||
        phase[m.id] == ServicePhase.stopped) {
      try {
        proc.kill(ProcessSignal.sigkill);
      } catch (_) {}
      await LogArchive.append(logPath, '启动期间被中止，已结束进程\n');
      phase[m.id] = ServicePhase.stopped;
      _bump();
      return const ServiceResult(ok: false, aborted: true, error: '已中止');
    }
    _procs[m.id] = proc;
    await _writeMarker(m, _pidName(m), '${proc.pid}');
    await _writeMarker(m, m.marker, 'starting');

    final done = Completer<ServiceResult>();
    _pending[m.id] = done;
    void finish(ServiceResult r) {
      if (!done.isCompleted) done.complete(r);
    }

    // 就绪判定要能看见 stdout 里的地址（token 型），日志也要落盘：
    // 同一个流只订阅一次，两件事都在这一个回调里做
    final tail = StringBuffer();
    void onChunk(String s) {
      LogArchive.append(logPath, s);
      if (phase[m.id] == ServicePhase.running) return;
      if (m.readyType != 'token' || m.readyPattern.isEmpty) return;
      tail.write(s);
      final text = tail.toString();
      final match = RegExp(m.readyPattern).firstMatch(text);
      if (match == null) {
        // 只留最近一段：地址那一行可能被拆在两个 chunk 里
        if (tail.length > 8000) {
          tail.clear();
          tail.write(text.substring(text.length - 3000));
        }
        return;
      }
      final hitPort = int.tryParse(match.group(1) ?? '') ?? 0;
      _markReady(m, proc, logPath, hitPort, match.group(0) ?? '', finish);
    }

    proc.stdout.transform(utf8.decoder).listen(onChunk);
    proc.stderr.transform(utf8.decoder).listen(onChunk);

    proc.exitCode.then((code) async {
      if (!identical(_procs[m.id], proc)) return;
      // 退出码 3 = 脚本发现引擎已在运行（僵尸与 pid 复用已在脚本里排除）。
      // 这时不该报「启动失败」：能读到可用地址就接管，读不到才失败
      if (code == 3 && !done.isCompleted) {
        _procs.remove(m.id);
        final url = (await _readMarker(m, m.urlFile)).trim();
        final p = int.tryParse(await _readMarker(m, m.portFile)) ?? 0;
        if (url.isNotEmpty && p > 0 && await _portOpen(p)) {
          _urls[m.id] = url;
          _ports[m.id] = p;
          phase[m.id] = ServicePhase.running;
          await _writeMarker(m, m.marker, 'running');
          _bump();
          finish(ServiceResult(ok: true, logPath: logPath, adopted: true));
          return;
        }
        phase[m.id] = ServicePhase.stopped;
        await _writeMarker(m, m.marker, 'stopped');
        _bump();
        finish(ServiceResult(
            ok: false,
            logPath: logPath,
            error: '已有引擎在运行但读不到地址，请重新启动一次'));
        return;
      }
      _procs.remove(m.id);
      final wasRunning = phase[m.id] == ServicePhase.running;
      phase[m.id] = ServicePhase.stopped;
      await _writeMarker(m, m.marker, 'stopped');
      await _writeMarker(m, m.urlFile, '');
      _urls[m.id] = '';
      _ports[m.id] = 0;
      _bump();
      finish(ServiceResult(
          ok: false, code: code, logPath: logPath, error: '进程已退出（状态 $code）'));
      // 运行中被系统杀掉/自己崩：交给界面提示，与用户主动停止区分开
      if (wasRunning && _userStop[m.id] != true) {
        onUnexpectedExit?.call(m.id, code);
      }
      LogArchive.prune();
    });

    // 就绪探测：token 型只等 stdout，其余轮询 http / tcp
    final deadline =
        DateTime.now().add(Duration(seconds: m.readyTimeoutSec));
    while (m.readyType != 'token' &&
        m.readyType != 'none' &&
        DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 600));
      if (!identical(_procs[m.id], proc) || done.isCompleted) break;
      final ready = await _probe(m.readyType, port, m.readyPath);
      if (ready) {
        _markReady(m, proc, logPath, port, 'http://127.0.0.1:$port/', finish);
        break;
      }
      if (!await _alive('${proc.pid}')) break;
    }
    if (m.readyType == 'none' && !done.isCompleted) {
      _markReady(m, proc, logPath, port, 'http://127.0.0.1:$port/', finish);
    }

    // 超时兜底：等不到就绪就收掉，绝不让「启动中」悬着
    final r = done.isCompleted
        ? await done.future
        : await done.future.timeout(
            Duration(seconds: m.readyTimeoutSec),
            onTimeout: () => ServiceResult(
                ok: false, logPath: logPath, error: '等待就绪超时'),
          );
    if (identical(_pending[m.id], done)) _pending.remove(m.id);

    if (!r.ok && _userStop[m.id] != true) {
      // 超时或自己退出：在这里收干净（用户点停止的收尾归 stop()）
      await _killAndWait(m, proc);
      await _stopScript(m);
      phase[m.id] = ServicePhase.stopped;
      await _writeMarker(m, m.marker, 'stopped');
      await _writeMarker(m, m.urlFile, '');
      _urls[m.id] = '';
      _ports[m.id] = 0;
      _bump();
    }
    return ServiceResult(
      ok: r.ok,
      code: r.code,
      logPath: logPath,
      error: r.error,
      aborted: !r.ok && _userStop[m.id] == true,
    );
  }

  /// 上次留下的进程：还活着就按脚本停掉。返回 false 表示没停干净
  Future<bool> _settleResidue(ServiceManifest m) async {
    try {
      final pid = await _readMarker(m, _pidName(m));
      if (!await _alive(pid)) return true;
      await _stopScript(m);
      return !await _alive(pid);
    } catch (_) {
      return true;
    }
  }

  /// 就绪：一次性写全部记号，并把阶段推到「运行中」
  void _markReady(
    ServiceManifest m,
    Process proc,
    String logPath,
    int port,
    String url,
    void Function(ServiceResult) finish,
  ) {
    if (!identical(_procs[m.id], proc)) return;
    // 正在停止/已被请求停止：就绪回调迟到时不能再把它拉回「运行中」
    if (_userStop[m.id] == true ||
        phase[m.id] == ServicePhase.stopping ||
        phase[m.id] == ServicePhase.stopped) {
      return;
    }
    if (phase[m.id] == ServicePhase.running) return;
    if (port > 0) _ports[m.id] = port;
    _urls[m.id] = url;
    phase[m.id] = ServicePhase.running;
    _writeMarker(m, m.marker, 'running');
    if (port > 0) _writeMarker(m, m.portFile, '$port');
    if (url.isNotEmpty) _writeMarker(m, m.urlFile, url);
    for (final e in m.extraMarkers.entries) {
      _writeMarker(
          m, e.key, e.value.replaceAll(r'$PORT', '${port > 0 ? port : 0}'));
    }
    _bump();
    finish(ServiceResult(ok: true, logPath: logPath));
  }

  Future<bool> _probe(String type, int port, String path) async {
    if (type == 'none') return true;
    if (port <= 0) return false;
    if (type == 'tcp') {
      try {
        final s = await Socket.connect('127.0.0.1', port,
            timeout: const Duration(seconds: 2));
        s.destroy();
        return true;
      } catch (_) {
        return false;
      }
    }
    // http：能收到响应就算就绪（4xx 也算，说明服务已监听）
    HttpClient? c;
    try {
      c = HttpClient()..connectionTimeout = const Duration(seconds: 2);
      final req = await c
          .getUrl(Uri.parse('http://127.0.0.1:$port$path'))
          .timeout(const Duration(seconds: 3));
      final resp = await req.close().timeout(const Duration(seconds: 3));
      final code = resp.statusCode;
      await resp.drain<void>();
      // 2xx = 真正就绪；4xx = 服务在但该路径不存在（也算起来了）；5xx = 仍在加载
      return code >= 200 && code < 500;
    } catch (_) {
      return false;
    } finally {
      c?.close(force: true);
    }
  }

  /// 端口上是否有人监听
  Future<bool> _portOpen(int port) async {
    try {
      final s = await Socket.connect('127.0.0.1', port,
          timeout: const Duration(milliseconds: 800));
      s.destroy();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<int> _freePort(int base, bool auto) async {
    final limit = auto ? 20 : 1;
    for (var i = 0; i < limit; i++) {
      final p = base + i;
      try {
        final s = await Socket.connect('127.0.0.1', p,
            timeout: const Duration(milliseconds: 300));
        s.destroy();
        // 连得上 = 被占用
      } catch (_) {
        return p;
      }
    }
    return base;
  }

  // ---------- 停止 ----------
  Future<ServiceResult> stop(ServiceManifest m) async {
    // stopping 是真正的闸门：期间 start 被拒绝，避免「停止中又点启动」叠出新引擎
    phase[m.id] = ServicePhase.stopping;
    _userStop[m.id] = true;
    _bump();
    // 关键：立刻结束挂起的「启动中」等待。否则它要等就绪或超时，
    // 停止一直排在后面——这正是「快速点中止卡在启动中」的成因
    final pend = _pending.remove(m.id);
    if (pend != null && !pend.isCompleted) {
      pend.complete(const ServiceResult(
          ok: false, code: -1, error: '已中止', aborted: true));
    }
    final pr = _procs[m.id];
    if (pr != null) await _killAndWait(m, pr);
    await _stopScript(m);
    await _writeMarker(m, m.marker, 'stopped');
    await _writeMarker(m, m.urlFile, '');
    _urls[m.id] = '';
    _ports[m.id] = 0;
    _bump();
    final pid = await _readMarker(m, _pidName(m));
    if (pid.isNotEmpty && await _alive(pid)) {
      // 没停干净就别放闸：让用户看到失败并可重试，而不是「说停了其实在跑」
      phase[m.id] = ServicePhase.stopping;
      _bump();
      return ServiceResult(
          ok: false, logPath: _logPaths[m.id] ?? '', error: '进程未能完全停止');
    }
    phase[m.id] = ServicePhase.stopped;
    _bump();
    return ServiceResult(ok: true, logPath: _logPaths[m.id] ?? '');
  }

  /// TERM → 等 3 秒 → KILL → 再等 2 秒
  Future<void> _killAndWait(ServiceManifest m, Process proc) async {
    final exited = proc.exitCode;
    try {
      proc.kill(ProcessSignal.sigterm);
    } catch (_) {}
    try {
      await exited.timeout(const Duration(seconds: 3));
    } catch (_) {
      try {
        proc.kill(ProcessSignal.sigkill);
      } catch (_) {}
      try {
        await exited.timeout(const Duration(seconds: 2));
      } catch (_) {}
    }
    if (identical(_procs[m.id], proc)) _procs.remove(m.id);
  }

  Future<void> _stopScript(ServiceManifest m) async {
    if (m.stopScript.isEmpty) return;
    try {
      await ContainerRunner.instance.run(
        'cd "\$FILES_DIR/app-runtime" && bash ${m.stopScript} ${m.stopArgs.join(' ')}',
        timeout: const Duration(seconds: 30),
      );
    } catch (_) {}
  }

  // ---------- 记号 ----------
  String _pidName(ServiceManifest m) =>
      m.pidFile.isNotEmpty ? m.pidFile : '${m.id}.pid';

  /// 记号目录：`app-runtime` 指脚本目录，其余按家目录下的相对路径解析
  Future<String> _markerDir(ServiceManifest m) async {
    final dir = m.stateDir;
    if (dir.isEmpty || dir == 'app-runtime') {
      return RuntimeEnv.instance.scriptsPath();
    }
    final home = await RuntimeEnv.instance.homePath();
    final abs = dir.startsWith('/') ? dir : '$home/$dir';
    try {
      await Directory(abs).create(recursive: true);
    } catch (_) {}
    return abs;
  }

  Future<String> _readMarker(ServiceManifest m, String name) async {
    if (name.isEmpty) return '';
    try {
      final f = File('${await _markerDir(m)}/$name');
      if (!await f.exists()) return '';
      return (await f.readAsString()).trim();
    } catch (_) {
      return '';
    }
  }

  Future<void> _writeMarker(ServiceManifest m, String name, String value) async {
    if (name.isEmpty) return;
    try {
      final f = File('${await _markerDir(m)}/$name');
      await f.writeAsString(value, flush: true);
    } catch (_) {}
  }

  /// 端口是否真的在监听（连一下即断）：修「进程在但端口没起来」的误判
  Future<bool> _portAlive(int port) async {
    try {
      final sock = await Socket.connect('127.0.0.1', port,
          timeout: const Duration(milliseconds: 800));
      sock.destroy();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 进程还活着吗：僵尸（Z）不算——它已被内核回收，端口也已释放
  Future<bool> _alive(String pid) async {
    if (pid.isEmpty) return false;
    try {
      final f = File('/proc/$pid/stat');
      if (!await f.exists()) return false;
      final line = await f.readAsString();
      final i = line.indexOf(')');
      if (i < 0) return false;
      final rest = line.substring(i + 1).trim();
      if (rest.isEmpty) return false;
      return rest.split(' ').first != 'Z';
    } catch (_) {
      return false;
    }
  }

  void _bump() => tick.value++;
}
