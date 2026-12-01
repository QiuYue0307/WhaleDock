import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'pages/home_shell.dart';
import 'pages/onboarding_page.dart';
import 'pages/splash_page.dart';
import 'container/engine_service.dart';
import 'container/engine_state.dart';
import 'container/runtime_env.dart';
import 'store.dart';
import 'util/app_log.dart';
import 'theme.dart';
import 'widgets/pet_host.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  AppLog.init();
  await _applyOrientation();
  runApp(const WhaleDockApp());
}

/// 屏幕方向：默认竖屏；用户可在选项里选自动/竖屏/横屏
Future<void> _applyOrientation() async {
  final orientation = await Store.screenOrientation();
  final list = switch (orientation) {
    'auto' => DeviceOrientation.values,
    'landscape' => const [
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ],
    _ => const [
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
      ],
  };
  await SystemChrome.setPreferredOrientations(list);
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
    WhaleTheme.accent.addListener(_onTheme);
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
    final accent = await Store.themeAccent();
    WhaleTheme.accent.value = whaleAccentById(accent);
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
    WhaleTheme.accent.removeListener(_onTheme);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = WhaleTheme.isDark;
    return MaterialApp(
      navigatorKey: _navKey,
      // 横屏高度矮：文字缩一档，配合更紧的间距，避免一屏塞不下
      builder: (context, child) {
        final mq = MediaQuery.of(context);
        final landscape = mq.size.width > mq.size.height;
        final content = child ?? const SizedBox.shrink();
        // 横屏整屏按比例缩：布局、间距、字号一起缩，缩完不会全往一边挤
        const scale = 0.6;
        final scaled = landscape
            ? ClipRect(
                child: Transform.scale(
                  scale: scale,
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    width: mq.size.width / scale,
                    height: mq.size.height / scale,
                    child: MediaQuery(
                      data: mq.copyWith(
                        size: Size(
                          mq.size.width / scale,
                          mq.size.height / scale,
                        ),
                        padding: mq.padding / scale,
                        viewInsets: mq.viewInsets / scale,
                      ),
                      child: DefaultTextStyle.merge(
                        style: const TextStyle(
                          decoration: TextDecoration.none,
                        ),
                        child: content,
                      ),
                    ),
                  ),
                ),
              )
            : DefaultTextStyle.merge(
                style: const TextStyle(decoration: TextDecoration.none),
                child: content,
              );
        // 挂件浮在整个应用之上，二级页面也能看到
        final overlayStyle = dark
            ? SystemUiOverlayStyle.light
            : SystemUiOverlayStyle.dark;
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: overlayStyle,
          child: ValueListenableBuilder<bool>(
          valueListenable: PetHost.visible,
          child: scaled,
          builder: (context, visible, child) => visible
              ? DefaultTextStyle.merge(
                  style: const TextStyle(decoration: TextDecoration.none),
                  child: PetHost(navKey: _navKey, child: child!),
                )
              : child!,
          ),
        );
      },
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
      // 首启要完成解压与权限引导，先锁竖屏；设置完成后恢复用户选择
      final built = await Store.runtimeBuilt();
      _onboarding = !await Store.onboarded();
      PetHost.visible.value = false;
      if (_onboarding) {
        await SystemChrome.setPreferredOrientations(const [
          DeviceOrientation.portraitUp,
        ]);
      }
      await RuntimeEnv.instance.ready();
      if (!built) return;
      // 冷启动对账：上次留下的引擎若还活着就清掉，记号与真实状态对齐。
      // 3 秒上限：主界面首帧拿到的必须是确定态，不能闪「启动中」
      try {
        await EngineService.instance.reconcile().timeout(
          const Duration(seconds: 3),
        );
      } catch (_) {}
      AppLog.info('开屏预热完成 built=$built onboarding=$_onboarding');
      if (!_onboarding) unawaited(_autoStartEngine());
    } catch (_) {}
  }

  /// 打开应用自动启动 DSH：默认关（与 dsh-go 对齐），用户可在引擎参数页打开
  ///
  /// 不阻塞开屏：引擎在后台起，进主界面后由对话页按状态显示进度，
  /// 不再为了等引擎把开屏卡到 12 秒。
  Future<void> _autoStartEngine() async {
    try {
      if (!await Store.autoStart()) {
        AppLog.info('自动启动已关闭，跳过');
        return;
      }
      if (!await Store.runtimeBuilt()) return;
      // 连续两次自动启动失败就停手：每次冷启动都试只会刷失败日志
      final fails = await Store.autoStartFails();
      if (fails >= 2) return;
      AppLog.info('开屏自动启动引擎');
      final ok = await EngineStateMachine.instance.ensureReady();
      AppLog.info('开屏自动启动结果 ok=$ok status=${EngineStateMachine.instance.status} msg=${EngineStateMachine.instance.message}');
      await Store.setAutoStartFails(ok ? 0 : fails + 1);
    } catch (_) {}
  }

  void _finishSplash() {
    if (!mounted) return;
    if (!_onboarding) PetHost.visible.value = true;
    setState(() => _splashDone = true);
  }

  void _finishOnboarding() {
    if (!mounted) return;
    PetHost.visible.value = true;
    _applyOrientation();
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
        // 不等引擎：开屏动画结束就进主界面，引擎在后台继续起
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
      child = HomeShell(key: const ValueKey('shell'));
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
