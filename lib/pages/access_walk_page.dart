import 'package:flutter/material.dart';

import '../theme.dart';
import '../theme/tokens.dart';
import '../util/perm.dart';
import '../util/phone_control.dart';

/// 逐项权限引导（dsh-go 式）
///
/// 每项一页：为什么需要、当前状态、一个跳转/申请按钮；都可跳过。
/// 除无障碍外，跳过时会弹一次确认并说明不开启的后果——手机操控是敏感权限，
/// 不弹缺点确认，避免用惊吓换授权。
class AccessWalkPage extends StatefulWidget {
  final VoidCallback onDone;

  const AccessWalkPage({super.key, required this.onDone});

  @override
  State<AccessWalkPage> createState() => _AccessWalkPageState();
}

class _Item {
  final String id;
  final IconData icon;
  final String title;
  final String why;
  final String effect;
  final bool sensitive;

  const _Item({
    required this.id,
    required this.icon,
    required this.title,
    required this.why,
    required this.effect,
    this.sensitive = false,
  });
}

class _AccessWalkPageState extends State<AccessWalkPage>
    with WidgetsBindingObserver {
  int _step = 0;
  bool _onSummary = false;
  final Map<String, bool> _done = {};
  bool _skipConfirmed = false;

  static const _items = <_Item>[
    _Item(
      id: 'notify',
      icon: Icons.notifications_none,
      title: '通知',
      why: '任务跑完、需要确认时提醒你',
      effect: '任务结束时没有提醒，出错也只能进应用里才发现',
    ),
    _Item(
      id: 'battery',
      icon: Icons.battery_saver_outlined,
      title: '电池优化',
      why: '切到别的应用时任务照常跑',
      effect: '切到后台一段时间后引擎可能被省电策略杀掉，下次打开要重新启动',
    ),
    _Item(
      id: 'overlay',
      icon: Icons.picture_in_picture_alt_outlined,
      title: '悬浮窗',
      why: '宠物才能出现在别的应用上',
      effect: '鲸鲸只能在鲸坞内部显示，桌面上看不到',
    ),
    _Item(
      id: 'autostart',
      icon: Icons.restart_alt,
      title: '自启动',
      why: '被系统清理后能自己恢复',
      effect: '系统清理进程后不会自动恢复，下次打开是完整的冷启动',
    ),
    _Item(
      id: 'accessibility',
      icon: Icons.accessible_forward,
      title: '无障碍',
      why: '手机操控靠它看屏幕、点按',
      effect: '引擎无法读屏与点按，手机操控不可用',
      sensitive: true,
    ),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refreshAll();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshAll();
  }

  Future<void> _refreshAll() async {
    final notify = await Perm.notifyGranted();
    final battery = await Perm.batteryExempt();
    final overlay = await Perm.overlayGranted();
    final access = await PhoneControl.ready();
    if (!mounted) return;
    setState(() {
      _done['notify'] = notify;
      _done['battery'] = battery;
      _done['overlay'] = overlay;
      _done['accessibility'] = access;
      _done['autostart'] = _done['autostart'] ?? false;
    });
  }

  Future<void> _ask(_Item it) async {
    switch (it.id) {
      case 'notify':
        await Perm.requestNotify();
      case 'battery':
        await Perm.requestBatteryExempt();
      case 'overlay':
        await Perm.requestOverlay();
      case 'autostart':
        await Perm.openAppSettings();
      case 'accessibility':
        await PhoneControl.openSettings();
    }
    await _refreshAll();
    // 已开启就展示一下勾，再自动进入下一项；没有权限的项留在原地
    if (_done[it.id] == true && mounted) {
      await Future<void>.delayed(const Duration(milliseconds: 700));
      if (mounted) await _next();
    }
  }

  Future<void> _next() async {
    if (_step < _items.length - 1) {
      setState(() => _step++);
    } else {
      setState(() => _onSummary = true);
    }
  }

  Future<void> _skip() async {
    final it = _items[_step];
    if (!_skipConfirmed) {
      // 整个引导只弹一次：第一次跳过时说明这一项的后果与补开位置
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('跳过「${it.title}」'),
          content: Text(
            '${it.effect}\n\n随时可在「选项 › 系统权限」补开。',
            style: const TextStyle(height: 1.6),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('去开启'),
            ),
            FilledButton.tonal(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('仍然跳过'),
            ),
          ],
        ),
      );
      if (ok != true) return;
      _skipConfirmed = true;
    }
    await _next();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: WhaleColors.bg,
      appBar: AppBar(
        title: Text(_onSummary ? '系统权限' : '系统权限'),
        leading: IconButton(
          onPressed: () {
            if (_onSummary) {
              setState(() => _onSummary = false);
            } else if (_step > 0) {
              setState(() => _step--);
            } else {
              widget.onDone();
            }
          },
          icon: const Icon(Icons.arrow_back),
        ),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: _onSummary ? _summary() : _page(_items[_step]),
        ),
      ),
    );
  }

  Widget _page(_Item it) {
    final granted = _done[it.id] == true;
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        WD.pagePadding,
        WD.gap16,
        WD.pagePadding,
        WD.gap24,
      ),
      children: [
        Text(
          '各项功能用到的系统权限',
          style: TextStyle(fontSize: WD.fontAux, color: WhaleColors.textGrey),
        ),
        const SizedBox(height: WD.gap12),
        Text(
          '第 ${_step + 1} / ${_items.length} 项',
          style: TextStyle(fontSize: WD.fontAux, color: WhaleColors.textGrey),
        ),
        const SizedBox(height: WD.gap8),
        Row(
          children: [
            for (var i = 0; i < _items.length; i++)
              Expanded(
                child: Container(
                  height: 3,
                  margin: const EdgeInsets.only(right: 4),
                  decoration: BoxDecoration(
                    color: i <= _step ? WhaleColors.blue : WhaleColors.divider,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: WD.gap24),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: WhaleColors.surface,
            borderRadius: BorderRadius.circular(WD.cardRadius),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(it.icon, size: 26, color: WhaleColors.blue),
              const SizedBox(height: WD.gap12),
              Text(
                it.title,
                style: TextStyle(
                  fontSize: WD.fontStrong,
                  fontWeight: FontWeight.w600,
                  color: WhaleColors.textPrimary,
                ),
              ),
              const SizedBox(height: WD.gap8),
              Text(
                it.why,
                style: TextStyle(
                  fontSize: WD.fontAux,
                  height: 1.7,
                  color: WhaleColors.textGrey,
                ),
              ),
              const SizedBox(height: WD.gap16),
              Row(
                children: [
                  Icon(
                    granted ? Icons.check_circle : Icons.radio_button_unchecked,
                    size: 16,
                    color: granted ? WhaleColors.ok : WhaleColors.textGrey,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    granted ? '已开启' : '未开启',
                    style: TextStyle(
                      fontSize: WD.fontAux,
                      color: granted ? WhaleColors.ok : WhaleColors.textGrey,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: WD.gap24),
        FilledButton(
          onPressed: () => _ask(it),
          child: Text(granted ? '查看系统设置' : '去开启'),
        ),
        const SizedBox(height: WD.gap8),
        Row(
          children: [
            TextButton(onPressed: _skip, child: const Text('跳过这项')),
            const Spacer(),
            FilledButton.tonal(
              onPressed: _next,
              child: Text(_step == _items.length - 1 ? '完成' : '下一项'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _summary() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        WD.pagePadding,
        WD.gap16,
        WD.pagePadding,
        WD.gap24,
      ),
      children: [
        Text(
          '这些设置随时可以在「权限与后台」里改',
          style: TextStyle(fontSize: WD.fontAux, color: WhaleColors.textGrey),
        ),
        const SizedBox(height: WD.gap12),
        Container(
          decoration: BoxDecoration(
            color: WhaleColors.surface,
            borderRadius: BorderRadius.circular(WD.cardRadius),
          ),
          child: Column(
            children: [
              for (final it in _items)
                ListTile(
                  dense: true,
                  leading: Icon(
                    it.icon,
                    size: 20,
                    color: _done[it.id] == true
                        ? WhaleColors.ok
                        : WhaleColors.textGrey,
                  ),
                  title: Text(
                    it.title,
                    style: TextStyle(fontSize: WD.fontBody),
                  ),
                  trailing: Icon(
                    _done[it.id] == true
                        ? Icons.check_circle
                        : Icons.chevron_right,
                    size: 18,
                    color: _done[it.id] == true
                        ? WhaleColors.ok
                        : WhaleColors.textGrey,
                  ),
                  onTap: () {
                    setState(() {
                      _onSummary = false;
                      _step = _items.indexOf(it);
                    });
                  },
                ),
            ],
          ),
        ),
        const SizedBox(height: WD.gap24),
        FilledButton(onPressed: widget.onDone, child: const Text('完成')),
      ],
    );
  }
}
