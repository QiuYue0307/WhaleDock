import 'package:flutter/material.dart';

import '../container/runtime_env.dart';
import '../store.dart';
import '../theme.dart';
import '../theme/tokens.dart';
import '../util/perm.dart';
import '../widgets/permission_section.dart';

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

class _OnboardingPageState extends State<OnboardingPage> {
  bool _built = false;
  bool _ready = false;
  bool _busy = false;
  String _status = '';
  String _error = '';

  @override
  void initState() {
    super.initState();
    // 一进来就开始搭建：用户还在看权限说明时，运行环境已经在后台展开，
    // 搭好就能直接进，不用再等一次
    _refresh().then((_) {
      if (!mounted) return;
      if (!_ready) _build();
    });
  }

  Future<void> _refresh() async {
    final built = await Store.runtimeBuilt();
    final ready = await RuntimeEnv.instance.ready();
    if (!mounted) return;
    setState(() {
      _built = built;
      _ready = ready;
    });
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
    await _requestKeyPermissions();
    await Store.setOnboarded(true);
    widget.onDone();
  }

  Future<void> _skip() async {
    await _requestKeyPermissions();
    // 运行环境没建好时不写「引导已完成」：App 里没有第二个搭建入口，
    // 一旦写了就再也回不到引导，下次打开直接进空壳。下次启动会重新进入引导。
    if (_built) await Store.setOnboarded(true);
    widget.onDone();
  }

  /// 进入主界面前申请两项关键权限：通知与电池优化豁免。
  ///
  /// 通知（Android 13+）不只在设置页里能开：前台服务通知、任务完成提醒都依赖它；
  /// 电池优化豁免决定引擎在后台会不会被系统杀掉。用户拒绝或系统没有弹框都不
  /// 阻塞进入（超时也继续），之后在「系统权限」页随时可以补开。
  Future<void> _requestKeyPermissions() async {
    try {
      if (!await Perm.notifyGranted()) {
        await Perm.requestNotify().timeout(const Duration(seconds: 30));
      }
    } catch (_) {}
    try {
      if (!await Perm.batteryExempt()) {
        await Perm.requestBatteryExempt().timeout(const Duration(seconds: 30));
      }
    } catch (_) {}
  }

  int _step = 0;

  Widget build(BuildContext context) {
    final canEnter = _built && _ready && !_busy;
    return Scaffold(
      backgroundColor: WhaleColors.bg,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              children: [
                _header(),
                Expanded(
                  child: AnimatedSwitcher(
                    duration: WD.stdMs,
                    switchInCurve: WD.switchCurve,
                    child: KeyedSubtree(
                      key: ValueKey(_step),
                      child: _stepBody(canEnter),
                    ),
                  ),
                ),
                _bottomBar(canEnter),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 顶部：图标、标题与三段指示条
  Widget _header() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        WD.pagePadding,
        WD.gap16,
        WD.pagePadding,
        WD.gap8,
      ),
      child: Column(
        children: [
          ClipOval(
            child: Image.asset(
              'assets/app_icon.png',
              width: 72,
              height: 72,
              filterQuality: FilterQuality.medium,
            ),
          ),
          const SizedBox(height: WD.gap12),
          Text(
            '欢迎来到鲸坞',
            style: TextStyle(
              fontSize: WD.fontTitle,
              fontWeight: FontWeight.w700,
              letterSpacing: 1,
              color: WhaleColors.textPrimary,
            ),
          ),
          const SizedBox(height: WD.gap16),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _dot(0, '权限'),
              _line(),
              _dot(1, '运行环境'),
              _line(),
              _dot(2, '完成'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _dot(int index, String label) {
    final active = _step == index;
    final done = _step > index;
    final color = done || active ? WhaleColors.blue : WhaleColors.divider;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(
            color: done ? WhaleColors.ok : color,
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          label,
          style: TextStyle(
            fontSize: 11,
            color: active ? WhaleColors.textPrimary : WhaleColors.textGrey,
            fontWeight: active ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      ],
    );
  }

  Widget _line() => Container(
    width: 40,
    height: 1,
    margin: const EdgeInsets.only(bottom: 16),
    color: WhaleColors.divider,
  );

  Widget _stepBody(bool canEnter) {
    switch (_step) {
      case 0:
        return ListView(
          padding: const EdgeInsets.fromLTRB(
            WD.pagePadding,
            WD.gap8,
            WD.pagePadding,
            WD.gap16,
          ),
          children: [
            Text(
              '这些权限按需申请：点按某一项才会向系统申请，不申请也不影响使用',
              style: TextStyle(
                fontSize: WD.fontAux,
                color: WhaleColors.textGrey,
              ),
            ),
            const SizedBox(height: WD.gap12),
            _card(
              title: '权限',
              children: const [PermissionSection(card: false)],
            ),
          ],
        );
      case 1:
        return ListView(
          padding: const EdgeInsets.fromLTRB(
            WD.pagePadding,
            WD.gap8,
            WD.pagePadding,
            WD.gap16,
          ),
          children: [
            _card(title: '运行环境', children: [_envBlock(canEnter)]),
          ],
        );
      default:
        return ListView(
          padding: const EdgeInsets.fromLTRB(
            WD.pagePadding,
            WD.gap8,
            WD.pagePadding,
            WD.gap16,
          ),
          children: [
            _card(
              title: '完成',
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _readyRow('运行环境', _ready ? '已就绪' : '未搭建'),
                      const SizedBox(height: WD.gap8),
                      Text(
                        _ready
                            ? '可以进入了。进入后引擎会自动启动；引擎没就绪时，可在对话页点「启动引擎」重试。'
                            : '运行环境还没搭好，可返回上一步重试；现在跳过的话，下次打开应用会重新进入引导。',
                        style: TextStyle(
                          fontSize: WD.fontAux,
                          height: 1.6,
                          color: WhaleColors.textGrey,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        );
    }
  }

  Widget _readyRow(String label, String value) {
    return Row(
      children: [
        Icon(Icons.check_circle_outline, size: 18, color: WhaleColors.ok),
        const SizedBox(width: WD.gap8),
        Text(
          '$label：$value',
          style: TextStyle(
            fontSize: WD.fontBody,
            color: WhaleColors.textPrimary,
          ),
        ),
      ],
    );
  }

  /// 运行环境状态块：进度、错误与重试入口
  Widget _envBlock(bool canEnter) {
    return Padding(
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
                      ? '已就绪，可以进入下一步'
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
              style: TextStyle(fontSize: WD.fontAux, color: WhaleColors.danger),
            ),
          ],
        ],
      ),
    );
  }

  /// 底部：上一步 / 下一步（或开始搭建）/ 进入鲸坞
  Widget _bottomBar(bool canEnter) {
    final Widget primary;
    if (_step == 0) {
      primary = FilledButton(
        onPressed: () => setState(() => _step = 1),
        child: const Text('下一步'),
      );
    } else if (_step == 1) {
      primary = FilledButton(
        onPressed: _busy
            ? null
            : (canEnter ? () => setState(() => _step = 2) : _build),
        child: Text(_busy ? '正在搭建' : (canEnter ? '下一步' : '开始搭建')),
      );
    } else {
      primary = FilledButton(onPressed: _enter, child: const Text('进入鲸坞'));
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        WD.pagePadding,
        WD.gap8,
        WD.pagePadding,
        WD.gap16,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              if (_step > 0)
                TextButton(
                  onPressed: () => setState(() => _step -= 1),
                  child: const Text('上一步'),
                ),
              const Spacer(),
              primary,
            ],
          ),
          TextButton(
            onPressed: _busy ? null : _skip,
            child: Text(
              _built ? '跳过' : '跳过，下次启动再搭建',
              style: TextStyle(
                fontSize: WD.fontAux,
                color: WhaleColors.textGrey,
              ),
            ),
          ),
        ],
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
}
