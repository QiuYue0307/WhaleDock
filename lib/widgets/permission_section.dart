import 'package:flutter/material.dart';

import '../store.dart';
import '../theme.dart';
import '../theme/tokens.dart';
import '../util/perm.dart';

/// 权限申请组件（引导页与设置页共用同一套流程）
///
/// 统一规则：
/// 1. 有系统申请框的（通知、悬浮窗、电池豁免）点按直接弹系统框
/// 2. 系统不提供弹框的（应用详情）才跳转到设置页
/// 3. 申请返回后自动复检，已允许的项显示绿色勾
/// 4. 只申请已经用到的权限：应用外显示等功能上线后再加悬浮窗申请
/// 5. 不在启动时自动弹任何权限框，必须由用户点按触发
class PermissionSection extends StatefulWidget {
  /// 是否自带卡片背景；嵌在别处的卡片里时传 false
  final bool card;

  const PermissionSection({super.key, this.card = true});

  @override
  State<PermissionSection> createState() => PermissionSectionState();
}

class PermissionSectionState extends State<PermissionSection>
    with WidgetsBindingObserver {
  bool _notify = false;
  bool _battery = false;
  bool _loaded = false;
  bool _notifyReply = true;
  bool _overlay = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) refresh();
  }

  /// 重新读取已启用的权限状态（从系统页返回、点按申请后都会调）
  Future<void> refresh() async {
    final notify = await Perm.notifyGranted();
    final battery = await Perm.batteryExempt();
    final overlay = await Perm.overlayGranted();
    final notifyReply = await Store.notifyReply();
    if (!mounted) return;
    setState(() {
      _notify = notify;
      _battery = battery;
      _loaded = true;
    });
  }

  Future<void> _askNotify() async {
    await Perm.requestNotify();
    await refresh();
  }

  Future<void> _askBattery() async {
    await Perm.requestBatteryExempt();
    await refresh();
  }

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[
      _row(
        icon: Icons.notifications_none,
        title: '通知',
        granted: _notify,
        grantedText: '已允许：任务完成与出错时通知',
        pendingText: '点按后弹出系统通知授权框',
        onAsk: _askNotify,
        onManage: Perm.openNotificationSettings,
      ),
      _divider(),
      _row(
        icon: Icons.battery_saver_outlined,
        title: '电池优化豁免',
        granted: _battery,
        grantedText: '已豁免：引擎可在后台持续运行',
        pendingText: '点按后弹出只针对鲸坞的系统确认框',
        onAsk: _askBattery,
        onManage: _askBattery,
      ),
      _divider(),
      _row(
        icon: Icons.picture_in_picture_alt_outlined,
        title: '显示在其他应用上层',
        granted: _overlay,
        grantedText: '已允许：宠物可在桌面显示',
        pendingText: '点按后弹出系统悬浮窗授权',
        onAsk: () async {
          await Perm.requestOverlay();
          await refresh();
        },
        onManage: Perm.requestOverlay,
      ),
      _divider(),
      SwitchListTile(
        dense: true,
        value: _notifyReply,
        onChanged: (v) async {
          setState(() => _notifyReply = v);
          await Store.setNotifyReply(v);
        },
        secondary: Icon(
          Icons.notifications_active_outlined,
          size: 20,
          color: WhaleColors.blue,
        ),
        title: Text('后台回复通知', style: TextStyle(fontSize: WD.fontBody)),
        subtitle: Text(
          '应用不在前台时，回复完成后发一条通知',
          style: TextStyle(fontSize: WD.fontAux, color: WhaleColors.textGrey),
        ),
      ),
      _divider(),
      ListTile(
        dense: true,
        leading: Icon(Icons.restart_alt, size: 20, color: WhaleColors.blue),
        title: Text('自启动', style: TextStyle(fontSize: WD.fontBody)),
        subtitle: Text(
          '厂商 ROM 的自启动管理，入口在应用信息里',
          style: TextStyle(fontSize: WD.fontAux, color: WhaleColors.textGrey),
        ),
        trailing: Icon(
          Icons.chevron_right,
          size: 18,
          color: WhaleColors.textGrey,
        ),
        onTap: Perm.openAppSettings,
      ),
      _divider(),
      ListTile(
        dense: true,
        leading: Icon(
          Icons.settings_outlined,
          size: 20,
          color: WhaleColors.blue,
        ),
        title: Text('应用设置', style: TextStyle(fontSize: WD.fontBody)),
        subtitle: Text(
          '系统不提供弹框的项在这里查看全部权限',
          style: TextStyle(fontSize: WD.fontAux, color: WhaleColors.textGrey),
        ),
        trailing: Icon(
          Icons.chevron_right,
          size: 18,
          color: WhaleColors.textGrey,
        ),
        onTap: Perm.openAppSettings,
      ),
    ];
    if (!widget.card) return Column(children: rows);
    return Container(
      decoration: BoxDecoration(
        color: WhaleColors.surface,
        borderRadius: BorderRadius.circular(WD.cardRadius),
      ),
      child: Column(children: rows),
    );
  }

  Widget _row({
    required IconData icon,
    required String title,
    required bool granted,
    required String grantedText,
    required String pendingText,
    required VoidCallback onAsk,
    required VoidCallback onManage,
  }) {
    return ListTile(
      dense: true,
      leading: Icon(
        icon,
        size: 20,
        color: granted ? WhaleColors.ok : WhaleColors.blue,
      ),
      title: Row(
        children: [
          Text(title, style: TextStyle(fontSize: WD.fontBody)),
          if (granted) ...[
            const SizedBox(width: 6),
            Icon(Icons.check_circle, size: 16, color: WhaleColors.ok),
          ],
        ],
      ),
      subtitle: Text(
        granted ? grantedText : pendingText,
        style: TextStyle(fontSize: WD.fontAux, color: WhaleColors.textGrey),
      ),
      trailing: !_loaded
          ? const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : granted
          ? IconButton(
              tooltip: '查看系统设置',
              onPressed: onManage,
              icon: Icon(
                Icons.chevron_right,
                size: 18,
                color: WhaleColors.textGrey,
              ),
            )
          : FilledButton.tonal(
              onPressed: onAsk,
              child: Text('允许', style: TextStyle(fontSize: WD.fontAux)),
            ),
    );
  }

  Widget _divider() => Padding(
    padding: const EdgeInsets.symmetric(horizontal: WD.gap12),
    child: Divider(height: 1, color: WhaleColors.divider),
  );
}
