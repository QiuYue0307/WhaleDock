import 'package:flutter/material.dart';

import '../container/runtime_env.dart';
import '../store.dart';
import '../theme.dart';
import '../theme/tokens.dart';
import '../util/perm.dart';

/// 首次启动引导
///
/// 一进来先让用户按需授权（通知/电池），同时把耗时的运行环境搭建放到后台跑，
/// 并一直有文字说明在做什么：用户不需要盯进度条，但任何时候都知道当前进度。
/// 搭建完成才提示可以进入。
class OnboardingPage extends StatefulWidget {
  final VoidCallback onDone;

  const OnboardingPage({super.key, required this.onDone});

  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends State<OnboardingPage>
    with WidgetsBindingObserver {
  bool _notify = false;
  bool _battery = false;
  bool _overlay = false;
  bool _built = false;
  bool _ready = false;
  bool _busy = false;
  String _status = '';
  String _error = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 一进来就开始搭建：用户还在看权限说明时，运行环境已经在后台展开，
    // 搭好就能直接进，不用再等一次
    _refresh().then((_) {
      if (!mounted) return;
      if (!_ready) _build();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// 从系统设置页回来时重读一遍权限：用户可能刚在那边允许过
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    final notify = await Perm.notifyGranted();
    final battery = await Perm.batteryExempt();
    final overlay = await Perm.overlayGranted();
    final built = await Store.runtimeBuilt();
    final ready = await RuntimeEnv.instance.ready();
    if (!mounted) return;
    setState(() {
      _notify = notify;
      _battery = battery;
      _overlay = overlay;
      _built = built;
      _ready = ready;
    });
  }

  Future<void> _askNotify() async {
    await Perm.requestNotify();
    await _refresh();
  }

  /// 搭建顺序与首页卡片一致：展开 → 自检 → 写「已搭建」标记
  /// 标记只在自检通过后写，避免环境实际没跑起来却显示已就绪
  Future<void> _build() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = '';
      _status = '正在展开运行环境';
    });
    // 前台服务 + 通知栏常驻：切走应用也能看到「正在搭建」，不会被系统当成空闲杀掉
    await Perm.startWork('正在搭建运行环境');
    try {
      final r = await RuntimeEnv.instance.ensure(
        onStatus: (s) {
          if (!mounted) return;
          setState(() => _status = s);
        },
      );
      if (!r.ok) {
        await Store.setRuntimeBuilt(false);
        if (!mounted) return;
        setState(() {
          _busy = false;
          _error = r.log;
        });
        return;
      }
      if (!mounted) return;
      setState(() => _status = '正在检查运行环境');
      final chk = await RuntimeEnv.instance.selfCheck();
      if (!chk.ok) {
        await Store.setRuntimeBuilt(false);
        if (!mounted) return;
        setState(() {
          _busy = false;
          _error = chk.output;
        });
        return;
      }
      await Store.setRuntimeBuilt(true);
      final ready = await RuntimeEnv.instance.ready();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _built = true;
        _ready = ready;
        _status = '运行环境已就绪';
      });
    } catch (e) {
      await Store.setRuntimeBuilt(false);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = '$e';
      });
    } finally {
      await Perm.stopWork();
    }
  }

  Future<void> _enter() async {
    await Store.setOnboarded(true);
    widget.onDone();
  }

  Future<void> _skip() async {
    await Store.setOnboarded(true);
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    final canEnter = _built && _ready && !_busy;
    return Scaffold(
      backgroundColor: WhaleColors.bg,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            WD.pagePadding,
            WD.gap24,
            WD.pagePadding,
            WD.gap24,
          ),
          children: [
            const SizedBox(height: WD.gap8),
            Center(
              child: ClipOval(
                child: Image.asset(
                  'assets/app_icon.png',
                  width: 96,
                  height: 96,
                  filterQuality: FilterQuality.medium,
                ),
              ),
            ),
            const SizedBox(height: WD.gap16),
            Text(
              '欢迎来到鲸坞',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: WD.fontTitle,
                fontWeight: FontWeight.w700,
                letterSpacing: 1,
                color: WhaleColors.textPrimary,
              ),
            ),
            const SizedBox(height: WD.gap8),
            Text(
              '把 DSH 和它的伙伴们收进一个坞里',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: WD.fontAux,
                color: WhaleColors.textGrey,
              ),
            ),
            const SizedBox(height: WD.gap24),
            _card(
              title: '权限',
              children: [
                _permissionRow(
                  icon: Icons.notifications_none,
                  title: '通知',
                  subtitle: _notify ? '已允许：任务完成与出错时能通知' : '允许后，搭建完成、引擎退出时能收到提醒',
                  done: _notify,
                  actionLabel: _notify ? '已允许' : '允许',
                  onTap: _notify ? Perm.openNotificationSettings : _askNotify,
                ),
                Divider(height: 1, color: WhaleColors.divider),
                _permissionRow(
                  icon: Icons.battery_saver_outlined,
                  title: '电池优化豁免',
                  subtitle: _battery
                      ? '已豁免：引擎可在后台持续运行'
                      : '只针对鲸坞的系统确认框，允许后引擎不会被系统回收',
                  done: _battery,
                  actionLabel: _battery ? '已豁免' : '去允许',
                  onTap: Perm.requestBatteryExempt,
                ),
                Divider(height: 1, color: WhaleColors.divider),
                _permissionRow(
                  icon: Icons.picture_in_picture_alt_outlined,
                  title: '显示在其他应用上层',
                  subtitle: _overlay
                      ? '已允许：宠物可浮在桌面上'
                      : '宠物在 App 外显示时需要；不开启也能正常使用',
                  done: _overlay,
                  actionLabel: _overlay ? '已允许' : '去允许',
                  onTap: Perm.requestOverlay,
                ),
                Divider(height: 1, color: WhaleColors.divider),
                _permissionRow(
                  icon: Icons.settings_outlined,
                  title: '后台运行说明',
                  subtitle: '厂商省电策略会杀进程，可在应用详情里单独放宽',
                  done: false,
                  actionLabel: '应用详情',
                  onTap: Perm.openAppSettings,
                ),
              ],
            ),
            const SizedBox(height: WD.cardGap),
            _card(
              title: '运行环境',
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            canEnter
                                ? Icons.check_circle_outline
                                : Icons.cloud_download_outlined,
                            size: 20,
                            color: canEnter ? WhaleColors.ok : WhaleColors.blue,
                          ),
                          const SizedBox(width: WD.gap8),
                          Expanded(
                            child: Text(
                              canEnter
                                  ? '已就绪，可以进入了'
                                  : (_busy
                                        ? (_status.isEmpty ? '正在搭建' : _status)
                                        : '首次启动需展开运行环境，约 1 至 3 分钟'),
                              style: TextStyle(
                                fontSize: WD.fontBody,
                                color: WhaleColors.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (_busy) ...[
                        const SizedBox(height: WD.gap12),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(WD.buttonRadius),
                          child: LinearProgressIndicator(
                            minHeight: 4,
                            backgroundColor: WhaleColors.divider,
                            color: WhaleColors.blue,
                          ),
                        ),
                        const SizedBox(height: WD.gap8),
                        Text(
                          '搭建期间可继续浏览其他页面',
                          style: TextStyle(
                            fontSize: WD.fontAux,
                            color: WhaleColors.textGrey,
                          ),
                        ),
                      ],
                      if (_error.isNotEmpty) ...[
                        const SizedBox(height: WD.gap8),
                        Text(
                          '搭建没成功：$_error',
                          maxLines: 4,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: WD.fontAux,
                            color: WhaleColors.danger,
                          ),
                        ),
                      ],
                      const SizedBox(height: WD.gap12),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: canEnter
                              ? _enter
                              : (_busy ? null : _build),
                          child: Text(
                            canEnter ? '进入鲸坞' : (_busy ? '正在搭建' : '重新搭建'),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: WD.gap16),
            Center(
              child: TextButton(
                onPressed: _busy ? null : _skip,
                child: Text(
                  canEnter ? '以后再说' : '跳过，稍后在鲸坞页搭建',
                  style: TextStyle(
                    fontSize: WD.fontAux,
                    color: WhaleColors.textGrey,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _card({required String title, required List<Widget> children}) {
    return Container(
      decoration: BoxDecoration(
        color: WhaleColors.surface,
        borderRadius: BorderRadius.circular(WD.cardRadius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 6),
            child: Text(
              title,
              style: TextStyle(
                fontSize: WD.fontAux,
                fontWeight: FontWeight.w600,
                color: WhaleColors.textGrey,
                letterSpacing: 1,
              ),
            ),
          ),
          ...children,
        ],
      ),
    );
  }

  Widget _permissionRow({
    required IconData icon,
    required String title,
    required String subtitle,
    required bool done,
    required String actionLabel,
    VoidCallback? onTap,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Row(
        children: [
          Icon(icon, size: 20, color: WhaleColors.blue),
          const SizedBox(width: WD.gap12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: WD.fontBody,
                    fontWeight: FontWeight.w600,
                    color: WhaleColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: WD.fontAux,
                    color: WhaleColors.textGrey,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: WD.gap8),
          TextButton(
            onPressed: onTap,
            child: Text(
              done ? '已完成' : actionLabel,
              style: TextStyle(
                fontSize: WD.fontAux,
                color: done ? WhaleColors.ok : WhaleColors.blue,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
