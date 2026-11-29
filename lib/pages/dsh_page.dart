import 'dart:async';
import 'dart:math' as math;
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/services.dart';

import '../model/service_status.dart';
import '../container/container_runner.dart';
import '../container/dsh_service.dart';
import '../container/engine_service.dart';
import '../container/runtime_env.dart';
import '../service/manager.dart';
import '../store.dart';
import '../util/error_hints.dart';
import '../util/log_archive.dart';
import '../util/perm.dart';
import '../util/mask.dart';
import 'task_dialog.dart';
import 'package:url_launcher/url_launcher.dart';

import 'pty_terminal_page.dart';
import 'chat_page.dart';
import '../runner.dart';
import '../theme.dart';

/// 鲸坞页：软件的主角页
class DshPage extends StatefulWidget {
  final Runner runner;
  final VoidCallback onOpenWorkbench;
  final VoidCallback onOpenResources;
  const DshPage({
    super.key,
    required this.runner,
    required this.onOpenWorkbench,
    required this.onOpenResources,
  });

  @override
  State<DshPage> createState() => _DshPageState();
}

/// 正在执行的任务类型：引擎状态与「有没有任务在跑」必须分开，
/// 否则刷新回来的旧状态会把「启动中」冲回「未启动」或者反过来
enum _TaskKind { none, deploy, start, stop, build, other }

class _DshPageState extends State<DshPage> {
  _TaskKind _task = _TaskKind.none;

  /// 引擎是否在运行：唯一判据，由任务结果、宿主侧标记与运行环境状态三者择优更新
  bool _engineRunning = false;

  /// 引擎阶段（事件驱动，不轮询）：界面据此渲染卡片与按钮
  EnginePhase _phase = EnginePhase.unknown;

  /// 用户点了「中止」
  bool _aborted = false;

  /// 中止前的启动已用时间，用于「已中止」弹窗
  Duration _abortElapsed = Duration.zero;

  /// 附加服务（QQ / AstrBot）状态：直接读 app-runtime 下的状态标记，不跑脚本
  List<ServiceStatus> _extras = [];
  bool _loading = true;
  bool _busy = false;
  String _busyText = '';
  bool _deployed = false;

  /// 是否曾经启动过：没启动过显示「未启动」，启动过再停才显示「已停止」
  bool _everStarted = false;

  /// 搭建状态：只读 Store 里的持久化标志，启动时不再现算环境。
  /// 只有搭建流程跑完且自检通过才写入「已搭建」，因此它一旦为真就代表环境能跑
  bool _checking = true;
  bool _built = false;

  /// 正在执行的任务：最近一行输出与起始时间，用于在卡片上覆盖式显示进度
  String _taskLine = '';

  /// 上次启动用的端口（进程停了也要能显示，所以单独存一份）
  int _lastPort = 0;
  DateTime? _taskStart;
  Timer? _taskTicker;

  // 首次启动自动铺运行环境的进度
  bool _initRunning = false;
  String _initStatus = '';
  String? _initError;
  DateTime? _initStart;
  Timer? _initTicker;

  /// 单飞锁：整条「确认 → 搭建 → 自检 → 结果弹窗」只允许一个实例
  ///
  /// 入口有三处（页面初始化、重建、结果弹窗重试），此前仅用 _initRunning 防重，
  /// 而它在等待确认弹窗时仍为 false，于是第二次调用会绕过确认直接开跑
  Future<void>? _initFuture;

  /// 当前是否有弹窗在显示：确认框与结果框共用一个闸，
  /// 任何一方在显示时另一方都要等，避免两层遮罩叠出「背景更黑」。
  ///
  /// 用静态字段：弹窗路由挂在 Navigator 上，不随页面 State 销毁；
  /// 页面若被重建，实例字段会归零，于是旧弹窗还在、新 State 又弹一个
  static bool _dialogOpen = false;

  /// 启动时的自动确认只做一次：此后再要开始搭建，只能走卡片上的入口
  static bool _launchPrompted = false;

  /// 当前活着的页面实例：确认框可能属于一个已被重建的旧页面，
  /// 点「开始搭建」要把展开动作交给活着的那个页面接续
  static _DshPageState? _live;

  /// 本页面是否需要跳过确认直接接续展开（由上一个页面交接过来）
  bool _resumePending = false;

  /// 运行时更新流程的单飞锁（页面初始化两次时只跑一份，避免双份 ensure 互相踩）

  /// 本次启动是否已经问过「要不要更新运行环境」（每次冷启动只问一次）
  static bool _updatePrompted = false;

  /// 用户选了「暂不更新」：卡片上留一个入口

  /// 本页面是否需要跳过确认直接接续更新（由上一个页面交接过来）
  bool _resumeUpdate = false;

  Timer? _timer;

  @override
  void initState() {
    super.initState();
    RuntimeEnv.instance.trace(
      'DshPage initState（hash=${identityHashCode(this)}）',
    );
    // 更新状态是全局的说法，不是某个页面实例的：页面重建后第一帧就正确
    RuntimeEnv.updateDeclined.addListener(_onUpdateState);
    RuntimeEnv.updateRunning.addListener(_onUpdateState);
    // 更新是本进程内的一次长动作：重建出来的页面第一帧就要显示进度，
    // 而不是等用户切走再切回来才看到卡片
    if (RuntimeEnv.updateRunning.value) {
      _busy = true;
      _busyText = '正在更新运行环境';
      _taskStart = DateTime.now();
      _task = _TaskKind.other;
    }
    _live = this;
    ServiceManager.instance.init().then((_) {
      if (mounted) setState(() {});
    });
    ServiceManager.instance.tick.addListener(_onServiceTick);
    EngineService.instance.phase
      ..removeListener(_onPhase)
      ..addListener(_onPhase);
    EngineService.instance.onUnexpectedExit = _onEngineExit;
    _phase = EngineService.instance.phase.value;
    _reload();
    _autoInit(fromLaunch: true);
  }

  /// 更新运行环境前先问用户：更新必须经用户确认，不能静默偷跑
  Future<bool> _confirmUpdate() async {
    if (_updatePrompted) return false;
    _updatePrompted = true;
    if (_dialogOpen) return false;
    _dialogOpen = true;
    try {
      final envDiff = RuntimeEnv.launchVerdict == 'envdiff';
      final r = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: Text(envDiff ? '检测到环境差异' : '检测到版本更新'),
          content: Text(
            (envDiff ? '当前运行环境与随包版本不一致，需重新铺设。' : '当前运行环境有新版本可用。') +
                '约需 1-3 分钟，占用约 1 GB 空间，期间请保持应用在前台。',
            style: const TextStyle(fontSize: 13, height: 1.5),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(envDiff ? '稍后处理' : '暂不更新'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(envDiff ? '立即修复' : '现在更新'),
            ),
          ],
        ),
      );
      return r ?? false;
    } finally {
      _dialogOpen = false;
    }
  }

  /// 用户从卡片上点「更新」：跳过确认（已经问过），直接走更新流程
  Future<void> _manualUpdate() async {
    if (RuntimeEnv.updateRunning.value) return;
    RuntimeEnv.updateRunning.value = true;
    RuntimeEnv.updateDeclined.value = false;
    try {
      await _updateRuntime();
    } finally {
      RuntimeEnv.updateRunning.value = false;
    }
  }

  /// 服务（附加内容）状态变化：刷新卡片
  void _onServiceTick() {
    if (mounted) setState(() {});
  }

  /// 引擎阶段变化：只改状态与按钮，不做任何查询
  void _onPhase() {
    final p = EngineService.instance.phase.value;
    if (!mounted) return;
    if (p == _phase) return;
    setState(() {
      _phase = p;
      _engineRunning = p == EnginePhase.running;
    });
  }

  /// 引擎意外退出（被系统杀、自己崩）：退出码事件直达界面
  void _onEngineExit(int code) {
    if (!mounted) return;
    setState(() => _engineRunning = false);
    _toast('引擎已意外结束（状态 $code）');
    _showEngineExit(code);
  }

  void _onUpdateState() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    RuntimeEnv.updateDeclined.removeListener(_onUpdateState);
    RuntimeEnv.updateRunning.removeListener(_onUpdateState);
    if (identical(_live, this)) _live = null;
    _timer?.cancel();
    _initTicker?.cancel();
    _taskTicker?.cancel();
    EngineService.instance.phase.removeListener(_onPhase);
    ServiceManager.instance.tick.removeListener(_onServiceTick);
    super.dispose();
  }

  Future<void> _reload() async {
    // 只读记号与文件存在性：引擎状态由 EngineService 的事件流负责，
    // 这里不查进程、不跑脚本（status.sh 只在真正需要时由其他页调用）
    var built = false;
    var deployed = false;
    final extras = <ServiceStatus>[];
    try {
      built = await Store.runtimeBuilt();
      deployed = await RuntimeEnv.instance.deployed();
      final dir = await RuntimeEnv.instance.scriptsPath();
      final home = await RuntimeEnv.instance.homePath();
      Future<String> mark(String name) async {
        final f = File('$dir/$name');
        if (!await f.exists()) return '';
        try {
          return (await f.readAsString()).trim();
        } catch (_) {
          return '';
        }
      }

      // QQ 接入：装没装、叫什么名字都从服务清单来，不在界面里写死分支
      final qqManifest = ServiceManager.instance.byId('qq');
      if (qqManifest != null) {
        var qqInstalled = false;
        for (final d in qqManifest.detect) {
          final rel = d['path'] ?? '';
          if (rel.isEmpty) continue;
          final type = d['type'] ?? 'dir';
          final exists = type == 'file'
              ? await File('$home/$rel').exists()
              : await Directory('$home/$rel').exists();
          if (exists) {
            qqInstalled = true;
            break;
          }
        }
        // 远程协议端（选项页配了地址）也算已接入：卡片上给个入口
        final remoteConfigured = (await Store.qqWs()).trim().isNotEmpty;
        if (qqInstalled || remoteConfigured) {
          final provider = await mark('.qq_provider');
          final state = await mark('.qq_state');
          final mapped = qqManifest.providerNames[provider];
          extras.add(
            ServiceStatus(
              id: 'qq',
              name: remoteConfigured && !qqInstalled
                  ? 'QQ 接入（远程）'
                  : (mapped ?? 'QQ 协议端'),
              installed: true,
              running: state == 'running',
              pid: 0,
              rss: 0,
              ports: const [],
              size: 0,
              marker: remoteConfigured && state.isEmpty ? 'remote' : state,
            ),
          );
        }
      }
      // AI 服务：llama.cpp（清单驱动；运行阶段由 ServiceManager 事件决定）
      // webui_port 落在 $HOME/.whaledock（dsh.json 的 state.dir），不在脚本目录
      final portRaw = (await RuntimeEnv.instance.marker('webui_port')).trim();
      _lastPort = int.tryParse(portRaw) ?? 0;
      final llamaState = await mark('.ai_llama_state');
      if (llamaState.isNotEmpty) {
        extras.add(
          ServiceStatus(
            id: 'llama',
            name: 'llama.cpp',
            installed: true,
            running:
                ServiceManager.instance.phaseOf('llama') ==
                ServicePhase.running,
            pid: 0,
            rss: 0,
            ports: const [],
            size: 0,
            marker: llamaState,
          ),
        );
      }
      // AstrBot：安装检测同样走清单里的 detect 规则
      final astManifest = ServiceManager.instance.byId('astrbot');
      if (astManifest != null) {
        var astInstalled = astManifest.detect.isEmpty;
        for (final d in astManifest.detect) {
          final rel = d['path'] ?? '';
          if (rel.isEmpty) continue;
          final type = d['type'] ?? 'file';
          final exists = type == 'dir'
              ? await Directory('$home/$rel').exists()
              : await File('$home/$rel').exists();
          if (exists) {
            astInstalled = true;
            break;
          }
        }
        if (astInstalled) {
          final state = await mark('.astrbot_state');
          extras.add(
            ServiceStatus(
              id: 'astrbot',
              name: astManifest.name,
              installed: true,
              running: state == 'running',
              pid: 0,
              rss: 0,
              ports: const [],
              size: 0,
              marker: state,
            ),
          );
        }
      }
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _built = built;
      _deployed = deployed;
      _extras = extras;
      _phase = EngineService.instance.phase.value;
      _engineRunning = _phase == EnginePhase.running;
      _checking = false;
      _loading = false;
    });
  }

  /// 第一次打开时展开随包的运行环境，用户什么都不用做
  ///
  /// 单飞锁保证整条「确认 → 展开 → 自检 → 结果弹窗」只允许一个实例；
  /// 入口有页面初始化与卡片上的「搭建运行环境」两处，加上结果框里的重试循环，
  /// 没有它会并发叠出第二个弹窗
  Future<void> _autoInit({bool fromLaunch = false}) {
    final inflight = _initFuture;
    if (inflight != null) {
      RuntimeEnv.instance.trace(
        '搭建已在执行中，忽略本次触发'
        '（fromLaunch=$fromLaunch）',
      );
      return inflight;
    }
    RuntimeEnv.instance.trace('开始搭建流程（fromLaunch=$fromLaunch）');
    final f = _initFlow(fromLaunch);
    _initFuture = f;
    return f.whenComplete(() {
      if (identical(_initFuture, f)) _initFuture = null;
    });
  }

  /// 搭建主流程：先只读持久化状态，没搭建才确认并开始
  Future<void> _initFlow(bool fromLaunch) async {
    if (await Store.runtimeBuilt()) {
      if (!mounted) return;
      setState(() => _built = true);
      // 更新只在开屏检测（updateNeeded 读记号 + 验补丁），这里只负责「问用户」：
      // 需要更新 → 弹窗确认 → 确认后才跑更新流程；暂不 → 卡片留入口
      final need = await RuntimeEnv.instance.updateNeeded();
      RuntimeEnv.updatePending = need;
      if (!need) return;
      if (!mounted || RuntimeEnv.updateRunning.value) return;
      // 上一个页面已经问过、用户点了「现在更新」：这里直接接续，不再问第二遍
      if (_resumeUpdate) {
        _resumeUpdate = false;
        RuntimeEnv.updateRunning.value = true;
        try {
          await _updateRuntime();
        } finally {
          RuntimeEnv.updateRunning.value = false;
        }
        return;
      }
      final ok = await _confirmUpdate();
      if (!mounted) {
        // 弹窗属于一个已被重建的旧页面：点「现在更新」的动作不能跟着页面消失，
        // 否则用户点了没反应、顶部也没有卡片（真机踩过，与当初「点开始搭建没反应」同一类）
        if (ok) {
          final live = _live;
          if (live != null && live != this && live.mounted) {
            live._resumeUpdate = true;
            live._autoInit();
            RuntimeEnv.instance.trace('确认后旧页面已卸载，交由新页面接续更新');
          }
        }
        return;
      }
      if (!ok) {
        RuntimeEnv.updateDeclined.value = true;
        return;
      }
      RuntimeEnv.updateRunning.value = true;
      try {
        await _updateRuntime();
      } finally {
        RuntimeEnv.updateRunning.value = false;
      }
      return;
    }
    // 只有确认弹窗之后的正常搭建流程走到这里
    if (!mounted) return;
    // 从上一个页面交接过来的（用户已确认过）：不再弹窗，直接展开
    final resume = _resumePending;
    _resumePending = false;
    if (!resume) {
      // 尚未搭建：每次冷启动都要先让用户知情再开始，没有「问过一次就不再问」这回事
      if (!await _confirmBuild(fromLaunch: fromLaunch)) return;
    }
    if (!mounted) {
      // 确认框属于一个已被重建的旧页面，用户已经点过「开始搭建」：
      // 把展开动作交给当前活着的页面，免得再点第二次
      final live = _live;
      if (live != null && live != this && live.mounted) {
        live._resumePending = true;
        live._autoInit();
        RuntimeEnv.instance.trace('确认后旧页面已卸载，交由新页面接续搭建');
      }
      return;
    }
    // 结果框上点「重试」不再重复确认：用户已经确认过要搭建
    for (var i = 0; i < 3; i++) {
      final retry = await _buildOnce();
      if (!retry || !mounted) return;
    }
  }

  /// 运行时更新流程（rev 变化时重铺）：单飞由 _updateRunning 保证
  ///
  /// 更新再快也要给用户一个窗口期：进度卡至少停留 1 秒，结束后用弹窗说明
  /// 「已完成」——一闪而过会让人怀疑到底有没有更新
  Future<void> _updateRuntime() async {
    if (!mounted) return;
    final started = DateTime.now();
    _startTicker('正在更新运行环境');
    // 先停掉旧引擎：不然后面重铺完它还带着旧运行时继续跑
    await RuntimeEnv.instance.run(
      'cd "\$FILES_DIR/app-runtime" && bash stop.sh',
      timeout: const Duration(seconds: 90),
    );
    if (!mounted) return;
    var ok = false;
    for (var i = 0; i < 3; i++) {
      final r = await RuntimeEnv.instance.ensure(onStatus: _setInitStatus);
      if (!mounted) return;
      if (r.ok) {
        ok = true;
        break;
      }
      _finishBuild(false, '运行环境更新失败', error: r.log);
      final retry = await _showBuildResult(false, r.log);
      if (!retry || !mounted) break;
    }
    // 窗口期：不足 1 秒就补到 1 秒，让人看得见「确实走完了」
    final spent = DateTime.now().difference(started);
    if (spent < const Duration(seconds: 1)) {
      await Future<void>.delayed(const Duration(seconds: 1) - spent);
      if (!mounted) return;
    }
    if (!mounted) return;
    _finishBuild(ok, ok ? '运行环境已更新' : '运行环境更新未完成');
    _reload();
    if (ok) {
      // 更新成功后清掉「待更新」状态，卡片不再显示更新入口
      RuntimeEnv.updatePending = false;
      RuntimeEnv.updateDeclined.value = false;
      await _showUpdateDone();
    }
  }

  /// 更新完成：需要用户点一下的确认框，不是一闪而过的 toast
  Future<void> _showUpdateDone() async {
    if (!mounted) return;
    _dialogOpen = true;
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: const Text('运行环境已更新'),
          content: const Text(
            '运行环境已更新到当前版本，可以正常启动引擎',
            style: TextStyle(fontSize: 13, height: 1.5),
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('知道了'),
            ),
          ],
        ),
      );
    } finally {
      _dialogOpen = false;
    }
  }

  /// 一次完整的展开与自检，返回 true 表示用户在结果弹窗上要求重试
  ///
  /// 展开与自检的结果决定「已搭建」状态，任何一步失败都要走到结果框，
  /// 不允许静默返回——「点了没反应」正源于此前的早退路径。展开过程抛出的
  /// 异常同样按失败处理，否则进度卡会停在「正在展开」而永远没有结果
  Future<bool> _buildOnce() async {
    if (!mounted) return false;
    // 先点亮进度卡，保证点「开始搭建」后立刻有可见反馈；再让出一帧，
    // 确保进度卡真的画出来后才进入耗时的展开步骤
    _startTicker('正在展开运行环境');
    await Future<void>.delayed(const Duration(milliseconds: 150));
    RuntimeEnv.instance.trace('进度卡已置位，开始展开运行环境');
    try {
      final r = await RuntimeEnv.instance.ensure(onStatus: _setInitStatus);
      if (!mounted) return false;
      RuntimeEnv.instance.trace(r.ok ? '展开完成' : '展开失败');
      if (!r.ok) {
        await LogArchive.save('engine', 'build', r.log);
        await LogArchive.prune();
        await Store.setRuntimeBuilt(false);
        _finishBuild(false, '运行环境搭建失败', error: r.log);
        final retry = await _showBuildResult(false, r.log);
        await _reload();
        return retry;
      }
      // 自检放在搭建流程最后：通过才写「已搭建」，保证状态不会误报
      _setInitStatus('正在检查运行环境');
      final chk = await RuntimeEnv.instance.selfCheck();
      if (!mounted) return false;
      RuntimeEnv.instance.trace(chk.ok ? '自检通过' : '自检失败');
      if (!chk.ok) {
        await Store.setRuntimeBuilt(false);
        _finishBuild(false, '运行环境未就绪', error: chk.output);
        final retry = await _showBuildResult(false, chk.output);
        await _reload();
        return retry;
      }
      await Store.setRuntimeBuilt(true);
      if (!mounted) return false;
      RuntimeEnv.instance.trace('已写入已搭建状态');
      setState(() => _built = true);
      _finishBuild(true, '运行环境已就绪');
      // 先弹结果再刷新，用户不会觉得「进度条早就跑完了却迟迟不提示」
      final retry = await _showBuildResult(true, '');
      await _reload();
      return retry;
    } catch (e) {
      if (!mounted) return false;
      await Store.setRuntimeBuilt(false);
      _finishBuild(false, '运行环境搭建失败', error: '$e');
      final retry = await _showBuildResult(false, '$e');
      await _reload();
      return retry;
    }
  }

  void _setInitStatus(String s) {
    if (!mounted) return;
    setState(() => _initStatus = s);
  }

  void _startTicker(String status) {
    _initTicker?.cancel();
    setState(() {
      _initRunning = true;
      _initError = null;
      _initStatus = status;
      _initStart = DateTime.now();
    });
    _initTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {});
    });
  }

  /// 收尾：停掉计时器、收起进度、按结果决定卡片上留什么
  void _finishBuild(bool ok, String status, {String? error}) {
    _initTicker?.cancel();
    setState(() {
      _initRunning = false;
      _initStatus = status;
      _initError = error;
    });
  }

  /// 首次搭建前的确认：说明耗时与占用，用户确认后才开始
  ///
  /// 返回 false 表示用户选择暂不搭建，或已有一个确认弹窗正在显示：并发路径
  /// 不得再叠一个弹窗，这是「弹窗出现两次」的直接成因
  Future<bool> _confirmBuild({bool fromLaunch = false}) async {
    if (_dialogOpen) {
      RuntimeEnv.instance.trace('已有弹窗在显示，跳过本次确认（fromLaunch=$fromLaunch）');
      return false;
    }
    // 启动时的自动确认只弹一次：重复触发不再叠加，重开入口在卡片上
    if (fromLaunch) {
      if (_launchPrompted) {
        RuntimeEnv.instance.trace('启动确认已弹过，跳过');
        return false;
      }
      _launchPrompted = true;
    }
    RuntimeEnv.instance.trace('弹出搭建确认（fromLaunch=$fromLaunch）');
    _dialogOpen = true;
    try {
      return await _showConfirm();
    } finally {
      _dialogOpen = false;
    }
  }

  /// 首次搭建前的确认：只说要用多少空间、大约多久，不讲环境内容
  Future<bool> _showConfirm() async {
    final r = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('需要展开运行环境'),
        content: const Text(
          '展开运行环境约需 1-3 分钟，占用约 1GB 存储空间，过程中请保持应用在前台',
          style: TextStyle(fontSize: 13, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('暂不搭建'),
          ),
          FilledButton(
            onPressed: () {
              // 先让页面进入「展开中」再关窗：这样弹窗收起的同一帧里
              // 进度卡已经在页面上了，不会出现「点了没反应」的空档
              if (mounted) {
                setState(() {
                  _initRunning = true;
                  _initError = null;
                  _initStatus = '正在展开运行环境';
                  _initStart = DateTime.now();
                });
              }
              Navigator.of(ctx).pop(true);
            },
            child: const Text('开始搭建'),
          ),
        ],
      ),
    );
    RuntimeEnv.instance.trace('确认框结果：${r == true ? '开始搭建' : '暂不搭建'}');
    return r ?? false;
  }

  /// 搭建结束的结果提示：成功不展开日志，失败提供详情与重试
  ///
  /// 返回 true 表示用户要求重试。结果框是这条流程的唯一出口，只有按钮能关闭它
  Future<bool> _showBuildResult(bool ok, String log) async {
    if (!mounted) return false;
    _dialogOpen = true;
    try {
      return await _showBuildResultDialog(ok, log);
    } finally {
      _dialogOpen = false;
    }
  }

  Future<bool> _showBuildResultDialog(bool ok, String log) async {
    final retry = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Row(
            children: [
              Icon(
                ok ? Icons.check_circle : Icons.error,
                color: ok ? WhaleColors.ok : WhaleColors.danger,
              ),
              const SizedBox(width: 8),
              Expanded(child: Text(ok ? '运行环境已就绪' : '运行环境搭建失败')),
            ],
          ),
          content: SizedBox(
            width: double.maxFinite,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  ok ? '可以开始部署 DSH 引擎' : '可查看详情定位原因，或重试一次',
                  style: TextStyle(fontSize: 13, color: WhaleColors.textGrey),
                ),
                if (!ok && log.trim().isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Container(
                    height: 160,
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0F172A),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: SingleChildScrollView(
                      child: SelectableText(
                        log,
                        style: const TextStyle(
                          fontSize: 11,
                          fontFamily: 'monospace',
                          height: 1.4,
                          color: Color(0xFFE2E8F0),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            if (!ok && log.trim().isNotEmpty)
              TextButton.icon(
                onPressed: () async {
                  await Clipboard.setData(
                    ClipboardData(text: maskSecrets(log)),
                  );
                  setLocal(() {});
                  if (mounted) _toast('已复制日志');
                },
                icon: const Icon(Icons.copy, size: 16),
                label: const Text('复制日志'),
              ),
            if (!ok)
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('重试'),
              ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('知道了'),
            ),
          ],
        ),
      ),
    );
    if (retry != true && ok) await _reload();
    return retry ?? false;
  }

  /// 改默认端口：写入 Store 与 .whaledock/port，下次启动从该端口起（被占自动顺延）
  /// 打开原生对话页：直接连本机引擎，不经过工作台的 WebView
  void _openChat() {
    Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => const ChatPage()));
  }

  Future<void> _editDefaultPort() async {
    final current = await Store.defaultPort();
    if (!mounted) return;
    final controller = TextEditingController(text: '$current');
    final v = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('默认端口'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: controller,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(hintText: '3081'),
            ),
            const SizedBox(height: 8),
            Text(
              '范围 1024-65535；被占用时从该端口起自动顺延，卡片与工作台显示实际端口',
              style: TextStyle(fontSize: 11, color: WhaleColors.textGrey),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              final n = int.tryParse(controller.text.trim());
              if (n == null || n < 1024 || n > 65535) {
                ScaffoldMessenger.of(ctx)
                  ..removeCurrentSnackBar()
                  ..showSnackBar(
                    const SnackBar(
                      content: Text('端口需在 1024-65535 之间'),
                      duration: Duration(milliseconds: 1400),
                      behavior: SnackBarBehavior.floating,
                    ),
                  );
                return;
              }
              Navigator.pop(ctx, n);
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (v == null) return;
    await Store.setDefaultPort(v);
    try {
      await RuntimeEnv.instance.writeMarker('port', '$v');
    } catch (_) {}
    if (!mounted) return;
    _toast('已保存，下次启动生效');
  }

  /// 部署前检查 API Key：未配置时提示到「选项 → 账户」填写
  Future<void> _deployWithKeyCheck() async {
    // 没搭建运行环境时部署命令无从执行：直接给一句提示，
    // 而不是先跑一遍日志框再报「运行环境尚未就绪」
    if (_checking) await _reload();
    if (!mounted) return;
    if (!_built) {
      _toast('请先搭建运行环境，再部署 DSH 引擎');
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    final key = (prefs.getString('deepseek_api_key') ?? '').trim();
    if (key.isEmpty && mounted) {
      ScaffoldMessenger.of(context)
        ..removeCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('尚未配置 API Key，可在「选项 → 账户」填写，否则部署后无法对话'),
            duration: Duration(milliseconds: 2600),
            behavior: SnackBarBehavior.floating,
          ),
        );
    }
    await _runTask('部署 DSH', widget.runner.deploy, kind: _TaskKind.deploy);
    if (!mounted) return;
    // 标记写完就立刻反映到卡片，不再等下一轮 status()：部署是秒级完成的，
    // 等一次运行环境内查询既慢又可能取不到结果
    if (await RuntimeEnv.instance.deployed() && mounted) {
      setState(() => _deployed = true);
    }
  }

  Future<void> _runTask(
    String title,
    Future<TaskResult> Function() action, {
    _TaskKind kind = _TaskKind.other,
  }) async {
    if (_busy) return;
    _aborted = false;
    // 长任务期间挂前台服务：切后台也能跑完，通知栏有「正在工作」
    // 起不来说明系统不允许（如 Android 12+ 后台限制），提示一次，任务照常跑
    Perm.startWork(title).then((ok) {
      if (!ok && mounted) _toast('后台保活未生效，切到后台可能被系统暂停');
    });
    setState(() {
      _busy = true;
      _busyText = title;
      _taskLine = '';
      _taskStart = DateTime.now();
      _task = kind;
    });
    // 卡片上只显示最近一行输出，完整输出留给结果框
    _taskTicker?.cancel();
    _taskTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
    RealRunner.onLog = (chunk) {
      final lines = chunk
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty);
      if (lines.isEmpty) return;
      final last = lines.last;
      if (!mounted) return;
      if (last == _taskLine) return;
      setState(() => _taskLine = last);
    };
    // 动作本身抛异常时也要收尾，否则界面会一直停在「正在执行」且无法再发起任务
    var result = TaskResult(ok: false, title: '$title 失败', message: '任务未执行完成');
    try {
      result = await action();
    } catch (e) {
      result = TaskResult(
        ok: false,
        title: '$title 失败',
        message: '执行过程出现异常，可重试一次',
        log: '$e',
      );
    } finally {
      RealRunner.onLog = null;
    }
    // 无论页面是否还在（用户可能已切走/销毁），前台服务和常驻通知都必须在任务结束时撤掉，
    // 否则会永久泄漏在通知栏并持续耗电
    Perm.stopWork();
    Perm.notifyDone('鲸鲸已工作完毕', result.ok ? '$title 完成' : '$title 失败');
    if (!mounted) return;
    _taskTicker?.cancel();
    final elapsed = _taskStart == null
        ? Duration.zero
        : DateTime.now().difference(_taskStart!);
    final wasAborted = _aborted;
    if (wasAborted) {
      _abortElapsed = elapsed;
      result = TaskResult(
        ok: false,
        title: '$title已中止',
        message: '已运行 ${_fmtDuration(elapsed)}，引擎已回到未启动',
        log: result.log,
      );
    }
    setState(() {
      _busy = false;
      _busyText = '';
      _taskLine = '';
      _taskStart = null;
      _task = _TaskKind.none;
    });
    // 先弹结果再刷新：刷新要走运行环境查询，放在弹窗之前会让人以为「执行完卡住了」
    await TaskResultDialog.show(
      context,
      result,
      onRetry: () => _runTask(title, action),
    );
    if (!mounted) return;
    // 弹窗关闭后刷新：部署刚完成时 status.sh 可能还没反映出最新状态
    await _reload();
    if (!mounted) return;
    // 状态查询本身可能失败，部署成功时按宿主侧标记立即点亮「启动」
    if (title.contains('部署') &&
        await RuntimeEnv.instance.deployed() &&
        mounted) {
      setState(() => _deployed = true);
    }
  }

  /// 启动引擎：应用直接持有引擎进程（见 EngineService），状态由事件驱动
  ///
  /// 点下去同一帧就是「启动中」+「中止」；成功 = 解析到 token 才写「运行中」，
  /// 失败 = 退出码/超时 → 30 行日志框 + 复制完整日志
  Future<void> _startEngine() async {
    if (_busy) return;
    if (EngineService.instance.phase.value == EnginePhase.starting) return;
    // 点击后先置灰 250ms（窗口期内点按钮无反馈），再切到「启动中」
    setState(() => _busy = true);
    await Future<void>.delayed(const Duration(milliseconds: 250));
    if (!mounted) return;
    setState(() => _busy = false);
    final r = await EngineService.instance.start();
    if (!mounted) return;
    if (!r.ok) {
      if (r.aborted) {
        _toast('已中止');
      } else {
        await _showEngineFailure(r);
      }
    }
    await _reload();
  }

  /// 停止引擎：界面下一帧就回「未启动」，后台负责 100% 停死
  Future<void> _stopEngine() async {
    // 停止会中断正在跑的对话：先确认一次，避免误触
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('停止 DSH 引擎'),
        content: const Text(
          '停止后正在进行的对话会中断，需要重新启动才能继续。',
          style: TextStyle(fontSize: 13, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('停止'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    if (_busy) return;
    setState(() => _busy = true);
    await Future<void>.delayed(const Duration(milliseconds: 250));
    if (!mounted) return;
    setState(() {
      _busy = false;
      _phase = EnginePhase.stopped;
      _engineRunning = false;
    });
    final r = await EngineService.instance.stop();
    if (!mounted) return;
    if (!r.ok) _toast(r.error.isEmpty ? '停止失败' : r.error);
    await _reload();
  }

  /// 启动中点「中止」：与停止同一条路
  Future<void> _abortEngine() => _stopEngine();

  /// 启动失败：错误摘要 + 末尾 30 行日志（固定高度可滚动）+ 复制完整日志
  Future<void> _showEngineFailure(EngineResult r) async {
    final tail = await EngineService.instance.tailLines(30);
    if (!mounted) return;
    _dialogOpen = true;
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => _EngineLogDialog(
          title: '引擎启动失败',
          message: r.error.isEmpty ? '可重试一次' : r.error,
          hint: humanHint(tail),
          tail: tail,
          copyAll: () => EngineService.instance.fullLog(),
        ),
      );
    } finally {
      _dialogOpen = false;
    }
  }

  /// 引擎意外退出（被系统杀/自己崩）：同一套日志框，提示已经由 toast 给出
  Future<void> _showEngineExit(int code) async {
    final tail = await EngineService.instance.tailLines(30);
    if (!mounted) return;
    _dialogOpen = true;
    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => _EngineLogDialog(
          title: '引擎已意外结束',
          message: '退出状态 $code（137 表示被系统结束）。需要时可重新启动',
          hint: humanHint(tail),
          tail: tail,
          copyAll: () => EngineService.instance.fullLog(),
        ),
      );
    } finally {
      _dialogOpen = false;
    }
  }

  String _fmtDuration(Duration d) {
    final s = d.inSeconds;
    return s < 60 ? '$s 秒' : '${s ~/ 60} 分 ${s % 60} 秒';
  }

  /// 任务已用时间：显示在卡片上，让长时间步骤看起来没有卡死
  String get _taskElapsedText {
    final st = _taskStart;
    if (!_busy || st == null) return '';
    final s = DateTime.now().difference(st).inSeconds;
    return s < 60 ? '$s 秒' : '${s ~/ 60} 分 ${s % 60} 秒';
  }

  @override
  Widget build(BuildContext context) {
    // 已部署：宿主侧记号（运行环境树里有 dsh 入口）
    final installed = _deployed;
    // 唯一判据：EngineService 的事件流
    final running = _engineRunning;
    final extras = _extras;

    return Stack(
      children: [
        ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            // 标题区：右上角三横条，把资源、终端这些收进去，页面只留主线
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '鲸坞',
                        style: TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      SizedBox(height: 4),
                      Text(
                        '把鲸鲸和她的伙伴们放进一个坞里',
                        style: TextStyle(
                          fontSize: 13,
                          color: WhaleColors.textGrey,
                        ),
                      ),
                    ],
                  ),
                ),
                _MenuButton(
                  onResources: widget.onOpenResources,
                  onTerminal: () => _showTerminalHint(context),
                ),
              ],
            ),
            const SizedBox(height: 20),

            if (_showBuildEntry) ...[
              _buildEntryCard(),
              const SizedBox(height: 12),
            ],
            if (_showUpdateEntry) ...[
              _updateEntryCard(),
              const SizedBox(height: 12),
            ],
            if (_showInitCard) ...[_initCard(), const SizedBox(height: 12)],

            _HeroCard(
              installed: installed,
              running: running,
              version: _deployed ? RuntimeEnv.dshVersion : '',
              loading: _loading,
              busy: _busy,
              busyText: _busyText,
              taskLine: _taskLine,
              elapsed: _taskElapsedText,
              port: EngineService.instance.port,
              lastPort: _lastPort,
              onDeploy: _deployWithKeyCheck,
              onStart: _startEngine,
              onStop: _stopEngine,
              starting: _phase == EnginePhase.starting,
              onAbort: _abortEngine,
              onWorkbench: widget.onOpenWorkbench,
              onChat: _openChat,
              onEditPort: _editDefaultPort,
            ),

            if (extras.isNotEmpty) ...[
              const SizedBox(height: 20),
              const Text(
                '附加服务',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              for (final s in extras)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _ServiceTile(
                    status: s,
                    onToggle: () => _toggleService(s),
                    onOpenWebUi: () => _openServiceWebUi(s),
                  ),
                ),
            ],
            // 底部留白：避免最后一张卡片被右下角的鲸鲸压住
            const SizedBox(height: 72),
          ],
        ),
        // 常驻鲸鲸：自己管位置（可拖拽 + 吸附）
      ],
    );
  }

  Future<void> _toggleService(ServiceStatus s) async {
    if (_busy) return;
    // AI 服务（清单驱动）：交给统一的服务运行时，应用直接 spawn 并持句柄
    if (s.id == 'llama') {
      final m = ServiceManager.instance.byId('llama');
      if (m == null) return;
      setState(() => _busy = true);
      await Future<void>.delayed(const Duration(milliseconds: 250));
      if (!mounted) return;
      ServiceResult r;
      if (s.running) {
        r = await ServiceManager.instance.stop(m);
      } else {
        r = await ServiceManager.instance.start(m);
      }
      if (!mounted) return;
      setState(() => _busy = false);
      await _reload();
      if (!mounted) return;
      if (!r.ok) {
        await TaskResultDialog.show(
          context,
          TaskResult(
            ok: false,
            title: '${m.name} ${s.running ? '停止' : '启动'}失败',
            message: r.error.isEmpty ? '详见下方日志' : r.error,
            log: await LogArchive.tail(r.logPath, maxBytes: 60000),
          ),
        );
      } else {
        _toast('${m.name} 已${s.running ? '停止' : '启动'}');
      }
      return;
    }
    final script = s.id == 'qq'
        ? 'qqbot.sh'
        : (s.id == 'astrbot'
              ? 'astrbot.sh'
              : (s.id == 'llama' ? 'llama.sh' : 'start.sh'));
    final action = s.running ? 'stop' : 'start';
    final engine = await Store.engine();
    final gh = await Store.ghProxy();
    final env = gh.isEmpty ? '' : 'WHALEDOCK_GH_PROXY=$gh ';
    final extra = s.id == 'qq' ? 'WHALEDOCK_QQ_PROVIDER=$engine ' : '';
    await _runTask('${s.running ? '停止' : '启动'} ${s.name}', () async {
      final r = await ContainerRunner.instance.run(
        '${env}${extra}cd \$FILES_DIR/app-runtime && bash $script $action',
        timeout: const Duration(minutes: 10),
        onChunk: RealRunner.onLog,
      );
      final failed = !r.ok || r.output.contains('[失败]');
      if (!failed) {
        EngineService.instance.envTick.value++;
        await _reload();
      }
      await LogArchive.save(s.id, s.running ? 'stop' : 'start', r.output);
      await LogArchive.prune();
      return TaskResult(
        ok: !failed,
        title: failed
            ? '${s.name} ${s.running ? '停止' : '启动'}失败'
            : '${s.name} 已${s.running ? '停止' : '启动'}',
        message: failed ? '详见下方日志' : '完成',
        log: r.output,
      );
    });
  }

  /// 附加服务的 WebUI：NapCat 6099、SnowLuma 5099、AstrBot 6185
  Future<void> _openServiceWebUi(ServiceStatus s) async {
    int port = 0;
    if (s.id == 'qq') {
      final engine = await Store.engine();
      port = engine == 'napcat' ? 6099 : (engine == 'snowluma' ? 5099 : 0);
    } else if (s.id == 'astrbot') {
      port = 6185;
    } else if (s.id == 'llama') {
      // 状态文件在 app-runtime（不是 .whaledock 记号目录）
      final dir = await RuntimeEnv.instance.scriptsPath();
      final f = File('$dir/.ai_llama_port');
      final p = await f.exists() ? (await f.readAsString()).trim() : '';
      port = int.tryParse(p) ?? 31710;
    }
    if (port == 0) {
      _toast('该协议端不提供 WebUI，登录方式见日志');
      return;
    }
    final url = 'http://127.0.0.1:$port/';
    await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  }

  void _toast(String msg) {
    final m = ScaffoldMessenger.of(context);
    m.removeCurrentSnackBar();
    m.showSnackBar(
      SnackBar(
        content: Text(msg),
        duration: const Duration(milliseconds: 1400),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _runSmokeTest(BuildContext context) async {
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const AlertDialog(
        title: Text('运行环境自检'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            LinearProgressIndicator(minHeight: 4),
            SizedBox(height: 12),
            Text('正在自检运行环境', style: TextStyle(fontSize: 12)),
          ],
        ),
      ),
    );
    final result = await RuntimeEnv.instance.selfCheck();
    final ready = await RuntimeEnv.instance.ready();
    final traceLog = await RuntimeEnv.instance.initLogTail();
    if (!context.mounted) return;
    Navigator.of(context).pop();
    final report = traceLog.isEmpty
        ? result.output
        : '${result.output}\n\n== 展开追踪（init.log 末尾）==\n$traceLog';
    await showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        title: Row(
          children: [
            Icon(
              result.ok ? Icons.check_circle : Icons.error,
              color: result.ok ? WhaleColors.ok : WhaleColors.danger,
            ),
            const SizedBox(width: 8),
            Text(result.ok ? (ready ? '运行环境就绪' : '前缀可用，运行时未展开') : '运行环境不可用'),
          ],
        ),
        content: SizedBox(
          height: 200,
          child: SingleChildScrollView(
            child: SelectableText(
              report,
              style: const TextStyle(
                fontSize: 11,
                fontFamily: 'monospace',
                height: 1.5,
              ),
            ),
          ),
        ),
        actions: [
          TextButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: maskSecrets(report)));
              if (!context.mounted) return;
              ScaffoldMessenger.of(context)
                ..removeCurrentSnackBar()
                ..showSnackBar(
                  const SnackBar(
                    content: Text('已复制自检报告'),
                    duration: Duration(milliseconds: 1200),
                    behavior: SnackBarBehavior.floating,
                  ),
                );
            },
            icon: const Icon(Icons.copy, size: 16),
            label: const Text('复制报告'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  /// 已经跑了多久，让用户知道它没卡死
  String _elapsedText() {
    final st = _initStart;
    if (!_initRunning || st == null) return '';
    final s = DateTime.now().difference(st).inSeconds;
    if (s < 60) return '（$s 秒）';
    return '（${s ~/ 60} 分 ${s % 60} 秒）';
  }

  /// 状态卡的显示条件
  ///
  /// 只在「正在干活」或「已有结论」时出现。此前把「运行环境未就绪」也算进来，
  /// 结果确认弹窗还开着、进度条就已经挂在后面；选「暂不搭建」之后更是永远挂着
  bool get _showInitCard => _initRunning || _initError != null;

  /// 运行环境需要更新、用户选了「暂不更新」时的入口卡
  Widget _updateEntryCard() {
    return Material(
      color: WhaleColors.blue.withOpacity(0.08),
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
        child: Row(
          children: [
            Icon(Icons.system_update_alt, size: 18, color: WhaleColors.blue),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '运行环境有新版本可用',
                style: TextStyle(fontSize: 12, color: WhaleColors.textGrey),
              ),
            ),
            TextButton(
              onPressed: _manualUpdate,
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                minimumSize: const Size(0, 28),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: const Text('更新', style: TextStyle(fontSize: 12)),
            ),
          ],
        ),
      ),
    );
  }

  /// 未搭建时的入口卡：选了「暂不搭建」以后，这里是唯一的重新开始入口
  bool get _showBuildEntry =>
      !_checking &&
      !_built &&
      !_initRunning &&
      _initError == null &&
      !_dialogOpen;

  /// 更新入口卡：需要更新、用户暂不、且没有别的卡片占位
  bool get _showUpdateEntry =>
      _built &&
      RuntimeEnv.updateDeclined.value &&
      !RuntimeEnv.updateRunning.value &&
      !_initRunning &&
      !_dialogOpen;

  /// 未搭建时的入口卡：说明当前状态并给出一个明确的开始入口
  Widget _buildEntryCard() {
    return Material(
      color: WhaleColors.blue.withOpacity(0.08),
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
        child: Row(
          children: [
            Icon(Icons.inventory_2_outlined, size: 18, color: WhaleColors.blue),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '运行环境尚未搭建，搭建完成后才能部署 DSH 引擎',
                style: TextStyle(fontSize: 12, color: WhaleColors.textGrey),
              ),
            ),
            TextButton(
              onPressed: _autoInit,
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                minimumSize: const Size(0, 28),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: const Text('搭建运行环境', style: TextStyle(fontSize: 12)),
            ),
          ],
        ),
      ),
    );
  }

  /// 铺运行环境的状态卡：跑着显示进度，失败给重试
  Widget _initCard() {
    final err = _initError;
    final color = err == null ? WhaleColors.blue : WhaleColors.danger;
    final title = '$_initStatus${err == null ? _elapsedText() : ''}';
    // 失败时的提示只给可执行的操作，不讲环境内容
    final hint = '重试无效时可在「选项 → 日志」查看完整日志';
    return Material(
      color: color.withOpacity(0.08),
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  err == null ? Icons.auto_awesome : Icons.error_outline,
                  size: 18,
                  color: color,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(fontSize: 12, color: color),
                  ),
                ),
                if (err != null)
                  TextButton(
                    onPressed: _autoInit,
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(0, 28),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: const Text('重试'),
                  ),
              ],
            ),
            if (err == null) ...[
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: const LinearProgressIndicator(minHeight: 3),
              ),
              const SizedBox(height: 8),
              Text(
                '首次启动搭建运行环境中，完成后不再重复',
                style: TextStyle(fontSize: 11, color: WhaleColors.textGrey),
              ),
            ] else
              Row(
                children: [
                  Expanded(
                    child: Text(
                      hint,
                      style: TextStyle(
                        fontSize: 11,
                        color: WhaleColors.textGrey,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => _runSmokeTest(context),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(0, 28),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: const Text('看详情'),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  void _showTerminalHint(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            PtyTerminalPage(onBack: () => Navigator.of(context).pop()),
      ),
    );
  }
}

class _HeroCard extends StatelessWidget {
  final String version;
  final bool installed;
  final bool running;
  final bool loading;
  final bool busy;
  final String busyText;

  /// 任务最近一行输出与已用时间，卡片上覆盖式显示
  final String taskLine;
  final String elapsed;

  /// 正在启动：按钮显示「中止」
  final bool starting;
  final VoidCallback onAbort;

  /// 引擎实际端口（由启动事件写入，停止后为 0）
  final int port;

  /// 上次用过的端口：停止后仍要显示，取的是记号里的值
  final int lastPort;
  final VoidCallback onDeploy;
  final VoidCallback onStart;
  final VoidCallback onStop;
  final VoidCallback onWorkbench;

  /// 打开原生对话页
  final VoidCallback onChat;

  /// 改默认端口（卡片右上角入口）
  final VoidCallback onEditPort;

  const _HeroCard({
    required this.version,
    required this.installed,
    required this.running,
    required this.loading,
    required this.busy,
    required this.busyText,
    required this.taskLine,
    required this.elapsed,
    required this.starting,
    required this.onAbort,
    required this.port,
    required this.lastPort,
    required this.onDeploy,
    required this.onStart,
    required this.onStop,
    required this.onWorkbench,
    required this.onChat,
    required this.onEditPort,
  });

  @override
  Widget build(BuildContext context) {
    // 「未启动」与「已停止」不是同一件事：从未成功启动过就不能说「已停止」
    // 三态：未启动（灰）/ 启动中（黄）/ 运行中（绿）；「未启动」涵盖「已停止」
    const dotGrey = Color(0xFFB8C4D9);
    const dotAmber = Color(0xFFFFD54F);
    const dotGreen = Color(0xFF7CFFB2);
    final Color dotColor;
    final String label;
    if (loading) {
      dotColor = dotGrey;
      label = '读取中';
    } else if (!installed) {
      dotColor = dotGrey;
      label = '未部署';
    } else if (starting) {
      dotColor = dotAmber;
      label = '启动中';
    } else if (running) {
      dotColor = dotGreen;
      label = '运行中';
    } else {
      dotColor = dotGrey;
      label = '未启动';
    }

    // 端口全状态可读：运行中用实时端口，停着用上次端口
    final String portText = port > 0
        ? '$port'
        : (lastPort > 0 ? '$lastPort' : '');

    // 定高 + 预留进度条槽位：卡片高度不随状态/文案变化而拉伸
    const double cardH = 204;
    // 右下角鲸鲸占的宽度（92 图标 + 8 间隙）：进度条与文案都要在它左边结束，
    // 之前写 76 小于图标宽度，仍然会压上去
    const double kWhaleReserve = 0;
    const double slotsH = 30; // 进度条 + 一行任务文案的固定占位
    return Container(
      height: cardH,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        // 主色仍是 DeepSeek 蓝；层次由「背景等高线 + 渐变」共同提供
        gradient: const LinearGradient(
          colors: [Color(0xFF7E96FF), Color(0xFF5A76FE), Color(0xFF3F5AE8)],
          stops: [0.0, 0.52, 1.0],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        border: Border.all(color: Colors.white.withOpacity(0.16)),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF4D6BFE).withOpacity(0.28),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: Stack(
          children: [
            // 动态等高线背景：运行中流动、停止时静止（静止图样仍保留层次）
            Positioned.fill(child: _CardContours(active: running || starting)),
            Padding(
              // 内容整体上移 2px，视觉重心更靠上
              padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.waves, color: Colors.white, size: 20),
                      const SizedBox(width: 8),
                      Text(
                        'DSH',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.5,
                        ),
                      ),
                      const Spacer(),
                      // 端口全状态显示：只写数字。停着的时候用上次的端口（记号里留着），
                      // 不能因为 EngineService.port 归零就不显示
                      if (portText.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(right: 2),
                          child: Text(
                            portText,
                            style: TextStyle(
                              color: Colors.white.withOpacity(0.75),
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 0.5,
                            ),
                          ),
                        ),
                      IconButton(
                        onPressed: onEditPort,
                        icon: const Icon(
                          Icons.settings_ethernet,
                          color: Colors.white70,
                          size: 18,
                        ),
                        tooltip: '默认端口',
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 26,
                          minHeight: 26,
                        ),
                      ),
                      if (busy)
                        const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            valueColor: AlwaysStoppedAnimation(Colors.white),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white.withOpacity(0.18),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            AnimatedContainer(
                              duration: const Duration(milliseconds: 240),
                              curve: Curves.easeOut,
                              width: 12,
                              height: 12,
                              decoration: BoxDecoration(
                                color: dotColor,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 7),
                            AnimatedSwitcher(
                              duration: const Duration(milliseconds: 240),
                              transitionBuilder: (child, anim) =>
                                  FadeTransition(
                                    opacity: anim,
                                    child: SlideTransition(
                                      position: Tween<Offset>(
                                        begin: const Offset(0, 0.25),
                                        end: Offset.zero,
                                      ).animate(anim),
                                      child: child,
                                    ),
                                  ),
                              child: Text(
                                label,
                                key: ValueKey(label),
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (version.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        Text(
                          version,
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ],
                  ),
                  const Spacer(),
                  // 进度条槽位：高度固定；右侧留出鲸鲸的位置，
                  // 所以它不是铺满整行，而是到鲸鲸左边界为止
                  Padding(
                    padding: const EdgeInsets.only(right: kWhaleReserve),
                    child: SizedBox(
                      height: slotsH,
                      child: (starting || busy)
                          ? Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(3),
                                  child: LinearProgressIndicator(
                                    minHeight: 3,
                                    backgroundColor: Colors.white24,
                                    valueColor: const AlwaysStoppedAnimation(
                                      Colors.white,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  taskLine.isNotEmpty
                                      ? taskLine
                                      : (busy
                                            ? '$busyText${elapsed.isEmpty ? '' : ' · $elapsed'}'
                                            : '正在启动'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white70,
                                    fontSize: 10.5,
                                  ),
                                ),
                              ],
                            )
                          : null,
                    ),
                  ),
                  Row(
                    children: [
                      // 主按钮收窄，固定宽度：不再整行铺满，和右侧按钮互不挤压
                      SizedBox(
                        width: 104,
                        child: FilledButton(
                          onPressed: loading || busy
                              ? null
                              : (starting
                                    ? onAbort
                                    : (running
                                          ? onStop
                                          : (installed ? onStart : onDeploy))),
                          style: FilledButton.styleFrom(
                            backgroundColor: Colors.white,
                            foregroundColor: starting
                                ? WhaleColors.danger
                                : const Color(0xFF3F5AE8),
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 220),
                            transitionBuilder: (child, anim) => FadeTransition(
                              opacity: anim,
                              child: ScaleTransition(scale: anim, child: child),
                            ),
                            child: Row(
                              key: ValueKey(
                                '$loading-$starting-$running-$installed',
                              ),
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  loading
                                      ? Icons.hourglass_empty
                                      : (starting
                                            ? Icons.close_rounded
                                            : (running
                                                  ? Icons.stop_rounded
                                                  : (installed
                                                        ? Icons.play_arrow
                                                        : Icons
                                                              .cloud_download_outlined))),
                                  size: 18,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  loading
                                      ? '读取中'
                                      : (starting
                                            ? '中止'
                                            : (running
                                                  ? '停止'
                                                  : (installed ? '启动' : '部署'))),
                                  style: const TextStyle(fontSize: 13),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      if (running) ...[
                        const SizedBox(width: 8),
                        OutlinedButton(
                          onPressed: onChat,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white,
                            side: const BorderSide(color: Colors.white54),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          child: const Text(
                            '对话',
                            style: TextStyle(fontSize: 13),
                          ),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton(
                          onPressed: onWorkbench,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white,
                            side: const BorderSide(color: Colors.white54),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          child: const Text(
                            '去工作台',
                            style: TextStyle(fontSize: 13),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CircleAction extends StatelessWidget {
  final bool busy;
  final bool installed;
  final bool running;
  final VoidCallback onDeploy;
  final VoidCallback onStart;
  final VoidCallback onStop;

  const _CircleAction({
    required this.busy,
    required this.installed,
    required this.running,
    required this.onDeploy,
    required this.onStart,
    required this.onStop,
  });

  @override
  Widget build(BuildContext context) {
    if (busy) {
      return const SizedBox(
        width: 36,
        height: 36,
        child: Padding(
          padding: EdgeInsets.all(9),
          child: CircularProgressIndicator(
            strokeWidth: 2,
            valueColor: AlwaysStoppedAnimation(Colors.white),
          ),
        ),
      );
    }
    final label = !installed ? '部署' : (running ? '停止' : '启动');
    final icon = !installed
        ? Icons.cloud_download_outlined
        : (running ? Icons.stop_rounded : Icons.play_arrow_rounded);
    return Material(
      color: WhaleColors.surface,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: !installed ? onDeploy : (running ? onStop : onStart),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: WhaleColors.blue, size: 18),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  color: WhaleColors.blue,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EntryRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  const _EntryRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: WhaleColors.surface,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Icon(icon, color: WhaleColors.blue, size: 20),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 11,
                        color: WhaleColors.textGrey,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right, color: WhaleColors.textGrey, size: 18),
            ],
          ),
        ),
      ),
    );
  }
}

class _ServiceTile extends StatelessWidget {
  final ServiceStatus status;
  final VoidCallback? onToggle;
  final VoidCallback? onOpenWebUi;
  const _ServiceTile({required this.status, this.onToggle, this.onOpenWebUi});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: WhaleColors.surface,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Icon(Icons.extension_outlined, color: WhaleColors.blue, size: 20),
            const SizedBox(width: 12),
            Expanded(
              child: Text(status.name, style: const TextStyle(fontSize: 14)),
            ),
            // 附加服务同样只说「未启动」：已停与从没启动过对用户是同一件事
            Text(
              status.running ? '运行中' : '未启动',
              style: TextStyle(
                fontSize: 12,
                color: status.running ? WhaleColors.ok : WhaleColors.textGrey,
              ),
            ),
            const SizedBox(width: 4),
            if (status.running)
              IconButton(
                icon: Icon(Icons.language, size: 18, color: WhaleColors.blue),
                tooltip: '打开 WebUI',
                onPressed: onOpenWebUi,
              ),
            TextButton(
              onPressed: onToggle,
              child: Text(status.running ? '停止' : '启动'),
            ),
          ],
        ),
      ),
    );
  }
}

/// 右上角三横条：资源、终端收在这里
class _MenuButton extends StatelessWidget {
  final VoidCallback onResources;
  final VoidCallback onTerminal;
  const _MenuButton({required this.onResources, required this.onTerminal});

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<int>(
      tooltip: '更多',
      offset: const Offset(0, 44),
      color: WhaleColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      icon: Icon(Icons.menu, size: 24, color: WhaleColors.textGrey),
      onSelected: (v) {
        if (v == 1) onResources();
        if (v == 2) onTerminal();
      },
      itemBuilder: (_) => const [
        PopupMenuItem<int>(
          value: 1,
          child: _MenuLine(icon: Icons.widgets_outlined, label: '资源'),
        ),
        PopupMenuItem<int>(
          value: 2,
          child: _MenuLine(icon: Icons.terminal, label: '终端'),
        ),
      ],
    );
  }
}

class _MenuLine extends StatelessWidget {
  final IconData icon;
  final String label;
  const _MenuLine({required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 18, color: WhaleColors.textGrey),
        const SizedBox(width: 10),
        Text(label, style: const TextStyle(fontSize: 14)),
      ],
    );
  }
}

/// 引擎日志弹窗：固定高度日志框（末尾 30 行，可滚动）+ 复制完整日志
///
/// 复制按钮给的是整份日志文件，不是弹窗里的这 30 行——排查问题要原文
class _EngineLogDialog extends StatefulWidget {
  final String title;
  final String message;
  final String hint;
  final String tail;
  final Future<String> Function() copyAll;

  const _EngineLogDialog({
    required this.title,
    required this.message,
    required this.hint,
    required this.tail,
    required this.copyAll,
  });

  @override
  State<_EngineLogDialog> createState() => _EngineLogDialogState();
}

class _EngineLogDialogState extends State<_EngineLogDialog> {
  bool _copied = false;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Row(
        children: [
          Icon(Icons.error_outline, color: WhaleColors.danger),
          const SizedBox(width: 8),
          Expanded(child: Text(widget.title)),
        ],
      ),
      content: SizedBox(
        width: double.maxFinite,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.message,
              style: TextStyle(fontSize: 12, color: WhaleColors.textGrey),
            ),
            if (widget.hint.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                widget.hint,
                style: TextStyle(
                  fontSize: 12,
                  color: WhaleColors.warn,
                  height: 1.4,
                ),
              ),
            ],
            const SizedBox(height: 10),
            Container(
              height: 200,
              width: double.maxFinite,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: const Color(0xFF0F172A),
                borderRadius: BorderRadius.circular(8),
              ),
              child: widget.tail.trim().isEmpty
                  ? const Text(
                      '（没有日志输出）',
                      style: TextStyle(fontSize: 11, color: Color(0xFF94A3B8)),
                    )
                  : SingleChildScrollView(
                      child: SelectableText(
                        widget.tail,
                        style: const TextStyle(
                          fontSize: 10,
                          fontFamily: 'monospace',
                          height: 1.4,
                          color: Color(0xFFE2E8F0),
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton.icon(
          onPressed: () async {
            final text = await widget.copyAll();
            await Clipboard.setData(ClipboardData(text: maskSecrets(text)));
            if (!mounted) return;
            setState(() => _copied = true);
            ScaffoldMessenger.of(context)
              ..removeCurrentSnackBar()
              ..showSnackBar(
                const SnackBar(
                  content: Text('已复制完整日志（密钥已打码）'),
                  duration: Duration(milliseconds: 1400),
                  behavior: SnackBarBehavior.floating,
                ),
              );
          },
          icon: Icon(_copied ? Icons.check : Icons.copy, size: 16),
          label: Text(_copied ? '已复制' : '复制全部日志'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('知道了'),
        ),
      ],
    );
  }
}

/// 卡片背景的等高线：缓慢横向流动，运行中才动
///
/// 静态时它也是一层淡纹，避免「纯色块显得素」；运行中相位持续推进，
/// 但幅度小、周期 8 秒，不抢内容注意力
class _CardContours extends StatefulWidget {
  final bool active;
  const _CardContours({required this.active});

  @override
  State<_CardContours> createState() => _CardContoursState();
}

class _CardContoursState extends State<_CardContours>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 8),
  );

  @override
  void initState() {
    super.initState();
    if (widget.active) _c.repeat();
  }

  @override
  void didUpdateWidget(covariant _CardContours old) {
    super.didUpdateWidget(old);
    if (widget.active && !_c.isAnimating) {
      _c.repeat();
    } else if (!widget.active && _c.isAnimating) {
      _c.stop();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) =>
          CustomPaint(painter: _ContourPainter(phase: _c.value)),
    );
  }
}

class _ContourPainter extends CustomPainter {
  final double phase;
  _ContourPainter({required this.phase});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white.withOpacity(0.14)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1
      ..isAntiAlias = true;
    for (var i = 0; i < 5; i++) {
      final baseY = size.height * (0.62 + i * 0.075);
      final path = Path()..moveTo(-size.width * 0.1, baseY);
      final amp = size.height * 0.035;
      for (
        var x = -size.width * 0.1;
        x < size.width * 1.1;
        x += size.width * 0.25
      ) {
        final t = (x / size.width + phase) * 2 * 3.1415926 + i * 0.6;
        path.quadraticBezierTo(
          x + size.width * 0.125,
          baseY + amp * math.sin(t),
          x + size.width * 0.25,
          baseY,
        );
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _ContourPainter old) => old.phase != phase;
}
