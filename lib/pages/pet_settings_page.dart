import 'package:flutter/material.dart';

import '../store.dart';
import '../util/perm.dart';
import '../widgets/pet_host.dart';
import '../util/overlay_pet.dart';
import '../theme.dart';

/// 宠物设置：显示开关、大小、安静模式
///
/// 三项都是即时生效的外观设置，所以不设「保存」按钮——改完就想看到效果，
/// 多一步确认只会让人以为没生效。真实值以 Store 为准，进页面先读一次。
class PetSettingsPage extends StatefulWidget {
  const PetSettingsPage({super.key});

  @override
  State<PetSettingsPage> createState() => _PetSettingsPageState();
}

class _PetSettingsPageState extends State<PetSettingsPage> {
  /// 与 PetOverlay 约定的大小范围，滑块和 Store 的默认值都落在这里面
  static const double _minSize = 56;
  static const double _maxSize = 120;

  bool _enabled = true;
  double _size = 72;
  bool _quiet = false;
  bool _outside = false;
  String _alias = '老大';
  String _name = 'deepseek';
  bool _avoidKb = true;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final enabled = await Store.petEnabled();
    final size = await Store.petSize();
    final quiet = await Store.petQuiet();
    final outside = await Store.petOverlay();
    final alias = await Store.userAlias();
    final name = await Store.partnerName();
    final avoidKb = await Store.petAvoidKeyboard();
    if (!mounted) return;
    setState(() {
      _enabled = enabled;
      // 越界的旧值按边界显示，Slider 收到范围外的值会直接断言
      _size = size.clamp(_minSize, _maxSize).toDouble();
      _quiet = quiet;
      _outside = outside;
      _alias = alias;
      _name = name;
      _avoidKb = avoidKb;
      _loaded = true;
    });
  }

  Future<void> _setEnabled(bool value) async {
    setState(() => _enabled = value);
    await Store.setPetEnabled(value);
    PetHost.reload.value++;
  }

  Future<void> _editAlias() async {
    final ctrl = TextEditingController(text: _alias);
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('对你的称呼'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: '例如：老大'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (v == null || !mounted) return;
    await Store.setUserAlias(v);
    final saved = await Store.userAlias();
    if (mounted) setState(() => _alias = saved);
  }

  Future<void> _editName() async {
    final ctrl = TextEditingController(text: _name);
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('伙伴名字'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: '默认 deepseek'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (v == null || !mounted) return;
    await Store.setPartnerName(v);
    final saved = await Store.partnerName();
    if (mounted) setState(() => _name = saved);
  }

  Future<void> _setOutside(bool v) async {
    if (v) {
      var granted = await OverlayPet.isGranted();
      if (!granted) {
        await Perm.requestOverlay();
        granted = await OverlayPet.isGranted();
      }
      if (!granted) {
        if (!mounted) return;
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('需要先允许「显示在其他应用上层」')));
        return;
      }
      final ok = await OverlayPet.start();
      if (!mounted) return;
      if (!ok) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('启动失败，请检查悬浮窗权限')));
        return;
      }
      await Store.setPetOverlay(true);
      PetHost.reload.value++;
      setState(() => _outside = true);
    } else {
      await OverlayPet.stop();
      await Store.setPetOverlay(false);
      PetHost.reload.value++;
      if (mounted) setState(() => _outside = false);
    }
  }

  Future<void> _setQuiet(bool value) async {
    setState(() => _quiet = value);
    await Store.setPetQuiet(value);
    PetHost.reload.value++;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: WhaleColors.bg,
      appBar: AppBar(title: const Text('伙伴', style: TextStyle(fontSize: 18))),
      body: _loaded
          ? ListView(
              padding: const EdgeInsets.all(16),
              children: [
                _PetSection(
                  title: '伙伴',
                  children: [
                    SwitchListTile(
                      value: _enabled,
                      onChanged: _setEnabled,
                      contentPadding: const EdgeInsets.fromLTRB(14, 0, 8, 0),
                      secondary: Icon(
                        Icons.visibility_outlined,
                        size: 20,
                        color: WhaleColors.blue,
                      ),
                      title: const Text('显示伙伴', style: TextStyle(fontSize: 14)),
                      subtitle: Text(
                        '关掉后首页右下角不再出现伙伴',
                        style: TextStyle(
                          fontSize: 11,
                          color: WhaleColors.textGrey,
                        ),
                      ),
                    ),
                    _buildSizeRow(),
                    SwitchListTile(
                      value: _outside,
                      onChanged: _setOutside,
                      contentPadding: const EdgeInsets.fromLTRB(14, 0, 8, 0),
                      secondary: Icon(
                        Icons.picture_in_picture_alt_outlined,
                        size: 20,
                        color: WhaleColors.blue,
                      ),
                      title: const Text(
                        '应用外显示',
                        style: TextStyle(fontSize: 14),
                      ),
                      subtitle: Text(
                        '在桌面也看得到伙伴；需要悬浮窗权限',
                        style: TextStyle(
                          fontSize: 11,
                          color: WhaleColors.textGrey,
                        ),
                      ),
                    ),
                    ListTile(
                      contentPadding: const EdgeInsets.fromLTRB(14, 0, 8, 0),
                      leading: Icon(
                        Icons.badge_outlined,
                        size: 20,
                        color: WhaleColors.blue,
                      ),
                      title: const Text('伙伴名字', style: TextStyle(fontSize: 14)),
                      subtitle: Text(
                        '气泡、通知和台词里怎么称呼她',
                        style: TextStyle(
                          fontSize: 11,
                          color: WhaleColors.textGrey,
                        ),
                      ),
                      trailing: Text(
                        _name,
                        style: TextStyle(fontSize: 13, color: WhaleColors.blue),
                      ),
                      onTap: _editName,
                    ),
                    ListTile(
                      contentPadding: const EdgeInsets.fromLTRB(14, 0, 8, 0),
                      leading: Icon(
                        Icons.record_voice_over_outlined,
                        size: 20,
                        color: WhaleColors.blue,
                      ),
                      title: const Text(
                        '对你的称呼',
                        style: TextStyle(fontSize: 14),
                      ),
                      subtitle: Text(
                        '播报和台词里怎么叫你',
                        style: TextStyle(
                          fontSize: 11,
                          color: WhaleColors.textGrey,
                        ),
                      ),
                      trailing: Text(
                        _alias,
                        style: TextStyle(fontSize: 13, color: WhaleColors.blue),
                      ),
                      onTap: _editAlias,
                    ),
                    SwitchListTile(
                      value: _avoidKb,
                      onChanged: (v) async {
                        setState(() => _avoidKb = v);
                        await Store.setPetAvoidKeyboard(v);
                        PetHost.reload.value++;
                      },
                      contentPadding: const EdgeInsets.fromLTRB(14, 0, 8, 0),
                      secondary: Icon(
                        Icons.keyboard_alt_outlined,
                        size: 20,
                        color: WhaleColors.blue,
                      ),
                      title: const Text(
                        '键盘弹出时上移',
                        style: TextStyle(fontSize: 14),
                      ),
                      subtitle: Text(
                        '关闭后挂件保持原位，可能被键盘挡住；被挡住时会冒一句话',
                        style: TextStyle(
                          fontSize: 11,
                          color: WhaleColors.textGrey,
                        ),
                      ),
                    ),
                    SwitchListTile(
                      value: _quiet,
                      onChanged: _setQuiet,
                      contentPadding: const EdgeInsets.fromLTRB(14, 0, 8, 0),
                      secondary: Icon(
                        Icons.volume_off_outlined,
                        size: 20,
                        color: WhaleColors.blue,
                      ),
                      title: const Text('安静模式', style: TextStyle(fontSize: 14)),
                      subtitle: Text(
                        '只做动作，不冒气泡',
                        style: TextStyle(
                          fontSize: 11,
                          color: WhaleColors.textGrey,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                _hint(),
                const SizedBox(height: 24),
              ],
            )
          // 设置项还没读回来时先占个位，避免先闪一遍默认值再跳成真实值
          : Center(
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
    );
  }

  Widget _buildSizeRow() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.open_in_full, size: 20, color: WhaleColors.blue),
              const SizedBox(width: 12),
              const Expanded(child: Text('大小', style: TextStyle(fontSize: 14))),
              Text(
                '${_size.round()}',
                style: TextStyle(fontSize: 13, color: WhaleColors.textGrey),
              ),
            ],
          ),
          // 拖动过程只更新显示，松手才落盘：SharedPreferences 每帧写一次没必要
          Slider(
            value: _size,
            min: _minSize,
            max: _maxSize,
            divisions: (_maxSize - _minSize).round(),
            label: '${_size.round()}',
            onChanged: (value) => setState(() => _size = value),
            onChangeEnd: (value) async {
              await Store.setPetSize(value);
              PetHost.reload.value++;
            },
          ),
        ],
      ),
    );
  }

  Widget _hint() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.touch_app_outlined, size: 15, color: WhaleColors.textGrey),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              '宠物在首页右下角浮动，点按会说话，长按可暂时隐藏',
              style: TextStyle(
                fontSize: 12,
                height: 1.4,
                color: WhaleColors.textGrey,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 分组卡片：标题 + 圆角白底，和现有设置页保持同一种呼吸感
class _PetSection extends StatelessWidget {
  final String title;
  final List<Widget> children;

  const _PetSection({required this.title, required this.children});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 8),
          child: Text(
            title,
            style: TextStyle(
              fontSize: 12,
              color: WhaleColors.textGrey,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        Material(
          color: WhaleColors.surface,
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (var i = 0; i < children.length; i++) ...[
                children[i],
                if (i != children.length - 1)
                  const Divider(height: 1, indent: 16, endIndent: 16),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
