import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'pages/dsh_page.dart';
import 'pages/onboarding_page.dart';
import 'pages/splash_page.dart';
import 'pages/resources_page.dart';
import 'pages/pet_settings_page.dart';
import 'pages/settings_page.dart';
import 'pages/workbench_page.dart';
import 'pet/pet_view.dart';
import 'container/dsh_service.dart';
import 'container/engine_service.dart';
import 'container/runtime_env.dart';
import 'store.dart';
import 'util/perm.dart';
import 'runner.dart';
import 'theme.dart';
import 'widgets/dock_icon.dart';
import 'widgets/nav_icons.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const WhaleDockApp());
}

class WhaleDockApp extends StatefulWidget {
  const WhaleDockApp({super.key});

  @override
  State<WhaleDockApp> createState() => _WhaleDockAppState();
}

class _WhaleDockAppState extends State<WhaleDockApp>
    with WidgetsBindingObserver {
  /// 主题切换时要把已打开的二级页退回根路由：它们的 build 直接读
  /// WhaleColors（不是 Theme.of），不重建就会停在旧配色
  final GlobalKey<NavigatorState> _navKey = GlobalKey<NavigatorState>();
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WhaleTheme.mode.addListener(_onTheme);
    WhaleTheme.systemDark.addListener(_onTheme);
    _loadTheme();
    _syncSystem();
  }

  @override
  void didChangePlatformBrightness() {
    _syncSystem();
  }

  /// 系统亮度只作为「随系统」的输入，不覆盖用户明确选定的浅色/深色
  void _syncSystem() {
    final b = WidgetsBinding.instance.platformDispatcher.platformBrightness;
    WhaleTheme.systemDark.value = b == Brightness.dark;
  }

  Future<void> _loadTheme() async {
    final v = await Store.themeMode();
    WhaleTheme.mode.value = switch (v) {
      'dark' => WhaleThemeMode.dark,
      'light' => WhaleThemeMode.light,
      _ => WhaleThemeMode.system,
    };
  }

  void _onTheme() {
    if (!mounted) return;
    setState(() {});
    // 退回根路由，让二级页按新主题重建（在选项页里点主题，本来就在根路由，无副作用）
    _navKey.currentState?.popUntil((r) => r.isFirst);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    WhaleTheme.mode.removeListener(_onTheme);
    WhaleTheme.systemDark.removeListener(_onTheme);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = WhaleTheme.isDark;
    return MaterialApp(
      navigatorKey: _navKey,
      title: '鲸坞',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(false),
      darkTheme: buildTheme(true),
      themeMode: dark ? ThemeMode.dark : ThemeMode.light,
      home: SplashGate(),
    );
  }
}

/// 启动入口：先播开屏动画，结束后按需进入首次引导或主界面
class SplashGate extends StatefulWidget {
  const SplashGate({super.key});

  @override
  State<SplashGate> createState() => _SplashGateState();
}

class _SplashGateState extends State<SplashGate> {
  bool _splashDone = false;
  bool _onboarding = false;

  @override
  void initState() {
    super.initState();
    _preload();
  }

  /// 开屏期间预热：初始化 Store、探一遍运行环境；已看过引导的话，
  /// 顺手把引擎起起来——这样进主界面时引擎已经在跑，不用再等一次。
  Future<void> _preload() async {
    try {
      final built = await Store.runtimeBuilt();
      _onboarding = !await Store.onboarded();
      await RuntimeEnv.instance.ready();
      if (!built) return;
      // 冷启动对账：上次留下的引擎若还活着就清掉，记号与真实状态对齐。
      // 3 秒上限：主界面首帧拿到的必须是确定态，不能闪「启动中」
      try {
        await EngineService.instance.reconcile().timeout(
          const Duration(seconds: 3),
        );
      } catch (_) {}
      if (!_onboarding) unawaited(_autoStartEngine());
    } catch (_) {}
  }

  /// 打开应用自动启动 DSH：默认开，用户可在选项页关掉
  ///
  /// 失败不弹窗：启动失败的完整说明由首页卡片承担，这里静默重试一次即可，
  /// 免得每次冷启动都糊用户一脸错误框
  Future<void> _autoStartEngine() async {
    try {
      if (!await Store.autoStart()) return;
      if (!await Store.runtimeBuilt()) return;
      final phase = EngineService.instance.phase.value;
      if (phase == EnginePhase.running || phase == EnginePhase.starting) {
        return;
      }
      await EngineService.instance.start();
    } catch (_) {}
  }

  void _finishSplash() {
    if (!mounted) return;
    setState(() => _splashDone = true);
  }

  void _finishOnboarding() {
    if (!mounted) return;
    setState(() => _onboarding = false);
    // 引导页里可能刚搭好环境：直接接上自动启动，用户进去就能用
    unawaited(_autoStartEngine());
  }

  @override
  Widget build(BuildContext context) {
    final Widget child;
    if (!_splashDone) {
      child = SplashPage(
        key: const ValueKey('splash'),
        onDone: () {
          RuntimeEnv.instance.trace('splash 结束，切换到下一屏');
          _finishSplash();
        },
      );
    } else if (_onboarding) {
      child = OnboardingPage(
        key: const ValueKey('onboarding'),
        onDone: _finishOnboarding,
      );
    } else {
      child = Shell(key: const ValueKey('shell'));
    }
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 320),
      switchInCurve: Curves.easeOutCubic,
      // 让新旧界面都铺满可用区域；默认布局会让子组件按自身尺寸居中，
      // 开屏因此只占左上角一小块
      layoutBuilder: (current, previous) => Stack(
        children: [
          for (final w in previous) Positioned.fill(child: w),
          if (current != null) Positioned.fill(child: current),
        ],
      ),
      child: child,
    );
  }
}

class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int _index = 0;
  int _workbenchTick = 0;
  int _settingsTick = 0;

  /// 工作台全屏时隐藏底部导航，把整屏让给网页
  bool _workbenchFullscreen = false;

  // 宠物：显示开关、大小、安静模式；藏起来后 1 小时内不显示（长按菜单触发）
  bool _petOn = true;
  double _petSize = 72;
  bool _petQuiet = false;
  DateTime? _petHiddenUntil;
  Timer? _petTimer;

  // 运行环境可用时使用实际实现，否则退回模拟数据，避免界面空白
  final Runner _runner = RealRunner();

  @override
  void initState() {
    super.initState();
    RuntimeEnv.instance.trace('Shell initState');
    _loadPet();
  }

  Future<void> _loadPet() async {
    final on = await Store.petEnabled();
    final size = await Store.petSize();
    final quiet = await Store.petQuiet();
    if (!mounted) return;
    setState(() {
      _petOn = on;
      _petSize = size;
      _petQuiet = quiet;
    });
  }

  /// 长按宠物：藏 1 小时或者直接进设置
  Future<void> _petMenu() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.visibility_off_outlined),
              title: const Text('藏起来 1 小时'),
              onTap: () {
                Navigator.of(ctx).pop();
                setState(
                  () => _petHiddenUntil = DateTime.now().add(
                    const Duration(hours: 1),
                  ),
                );
                _petTimer?.cancel();
                _petTimer = Timer(const Duration(hours: 1), () {
                  if (mounted) setState(() => _petHiddenUntil = null);
                });
              },
            ),
            ListTile(
              leading: const Icon(Icons.settings_outlined),
              title: const Text('宠物设置'),
              onTap: () {
                Navigator.of(ctx).pop();
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const PetSettingsPage(),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
    if (mounted) await _loadPet();
  }

  @override
  void dispose() {
    _petTimer?.cancel();
    super.dispose();
  }

  void _goTo(int i) {
    if (i == 0) _loadPet();
    setState(() {
      _index = i;
      // 每次进入工作台重新连接，使刚启动的引擎也能接入
      if (i == 1) _workbenchTick++;
      // 进选项页时静默刷新一次余额（省掉每次手动；手动入口在彩蛋之后）
      if (i == 2) _settingsTick++;
    });
  }

  DateTime _lastBack = DateTime.fromMillisecondsSinceEpoch(0);

  /// 返回键要先问工作台的网页能不能后退，所以持有它的 State
  final GlobalKey<WorkbenchPageState> _wbKey = GlobalKey<WorkbenchPageState>();

  Future<void> _handleBack() async {
    // 工作台：返回先作用在网页上（能后退就后退，比如从登录页退回去）
    if (_index == 1) {
      // 工作台里返回只作用在网页上；已经在 DSH 主页（网页退到头）时
      // 什么都不做——不刷新、不切页，避免看工作台时被误触打断
      final wb = _wbKey.currentState;
      final handled = await wb?.handleBack() ?? false;
      if (handled) return;
      // 工作台里一个页面都没有（引擎没起）：返回就当回首页，别让人卡住
      if (wb != null && !wb.hasTabs) {
        setState(() => _index = 0);
      }
      return;
    }
    // 选项页：返回就是回鲸坞页
    if (_index == 2) {
      setState(() => _index = 0);
      return;
    }
    // 已经在首页：连按两次才退出，防止误触把后台掐掉
    final now = DateTime.now();
    if (now.difference(_lastBack) < const Duration(seconds: 2)) {
      // 真正退出。引擎随应用进程退出，这是既定行为
      SystemNavigator.pop();
      return;
    }
    _lastBack = now;
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text('再按一次返回退出'),
          duration: Duration(milliseconds: 1500),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBack();
      },
      child: Scaffold(
        body: SafeArea(
          child: Stack(
            children: [
              IndexedStack(
                index: _index,
                children: [
                  DshPage(
                    runner: _runner,
                    onOpenWorkbench: () => _goTo(1),
                    onOpenResources: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => ResourcesPage(
                            onBack: () => Navigator.of(context).pop(),
                          ),
                        ),
                      );
                    },
                  ),
                  WorkbenchPage(
                    key: _wbKey,
                    refreshTick: _workbenchTick,
                    onGoHome: () => _goTo(0),
                    onFullscreenChanged: (v) =>
                        setState(() => _workbenchFullscreen = v),
                  ),
                  SettingsPage(
                    runner: _runner,
                    refreshTick: _settingsTick,
                    visible: _index == 2,
                  ),
                ],
              ),
              // 宠物浮在内容之上，但不挡输入：只在首页出现，且避开底部导航
              if (_petOn && _petHiddenUntil == null && _index == 0)
                Positioned(
                  right: 12,
                  bottom: 8,
                  child: PetOverlay(
                    size: _petSize,
                    quiet: _petQuiet,
                    onLongPress: _petMenu,
                  ),
                ),
            ],
          ),
        ),
        bottomNavigationBar: (_index == 1 && _workbenchFullscreen)
            ? null
            : NavigationBar(
                selectedIndex: _index,
                onDestinationSelected: _goTo,
                height: 64,
                destinations: [
                  NavigationDestination(
                    icon: const WaveWhaleIcon(selected: false, size: 22),
                    selectedIcon: const WaveWhaleIcon(selected: true, size: 22),
                    label: '鲸坞',
                  ),
                  NavigationDestination(
                    icon: const GridWorkbenchIcon(selected: false, size: 22),
                    selectedIcon: const GridWorkbenchIcon(
                      selected: true,
                      size: 22,
                    ),
                    label: '工作台',
                  ),
                  NavigationDestination(
                    icon: const GearSettingsIcon(selected: false, size: 22),
                    selectedIcon: const GearSettingsIcon(
                      selected: true,
                      size: 22,
                    ),
                    label: '选项',
                  ),
                ],
              ),
      ),
    );
  }
}
