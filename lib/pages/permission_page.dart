import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme.dart';
import '../util/perm.dart';

/// 权限与后台：把「为什么要这些权限、去哪儿开」集中说清楚
///
/// 这一页只做两件事：让用户明白代价，给出一步到位的入口。
/// 不申请用不到的权限（外部存储就不需要：文件都在应用私有目录，导出走系统选择器）。
class PermissionPage extends StatefulWidget {
  const PermissionPage({super.key});

  @override
  State<PermissionPage> createState() => _PermissionPageState();
}

class _PermissionPageState extends State<PermissionPage> {
  bool _notify = false;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    Perm.notifyGranted().then((v) {
      if (mounted) {
        setState(() {
          _notify = v;
          _loaded = true;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: WhaleColors.bg,
      appBar: AppBar(title: const Text('权限与后台')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          Text(
            '这些设置只为了让引擎在后台继续工作，不涉及其它数据',
            style: TextStyle(fontSize: 11, color: WhaleColors.textGrey),
          ),
          const SizedBox(height: 12),
          _card([
            SwitchListTile(
              value: _notify,
              onChanged: _loaded
                  ? (v) async {
                      if (v) {
                        await Perm.requestNotify();
                        final ok = await Perm.notifyGranted();
                        if (mounted) setState(() => _notify = ok);
                        if (!ok) Perm.openAppSettings();
                      } else {
                        Perm.openAppSettings();
                      }
                    }
                  : null,
              title: const Text('通知', style: TextStyle(fontSize: 14)),
              subtitle: Text('任务完成后提示「鲸鲸已工作完毕」',
                  style: TextStyle(fontSize: 11, color: WhaleColors.textGrey)),
              dense: true,
            ),
            const Divider(height: 1, indent: 16, endIndent: 16),
            ListTile(
              dense: true,
              title: const Text('电池优化白名单', style: TextStyle(fontSize: 14)),
              subtitle: Text('系统省电策略会结束后台进程，加入白名单可减少中断',
                  style: TextStyle(fontSize: 11, color: WhaleColors.textGrey)),
              trailing: const Icon(Icons.chevron_right, size: 18),
              onTap: Perm.openBatterySettings,
            ),
            const Divider(height: 1, indent: 16, endIndent: 16),
            ListTile(
              dense: true,
              title: const Text('应用设置', style: TextStyle(fontSize: 14)),
              subtitle: Text('查看系统里本应用的全部权限',
                  style: TextStyle(fontSize: 11, color: WhaleColors.textGrey)),
              trailing: const Icon(Icons.chevron_right, size: 18),
              onTap: Perm.openAppSettings,
            ),
          ]),
          const SizedBox(height: 16),
          const Text('为什么会用到', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Text(
            '前台服务：引擎在工作台之外继续运行时，系统要求有一条可见通知，'
            '这是 Android 的硬性规定，不是应用想驻留后台\n'
            '通知：任务结束时告诉你一声，关掉也不影响任务本身\n'
            '网络：模型调用与资源下载\n'
            '不使用外部存储：配置、日志、工作区都在应用私有目录，导出时由系统选择保存位置',
            style: TextStyle(fontSize: 11, height: 1.7, color: WhaleColors.textGrey),
          ),
        ],
      ),
    );
  }

  Widget _card(List<Widget> children) => Container(
        decoration: BoxDecoration(
          color: WhaleColors.surface,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(children: children),
      );
}

/// 保留一个可复用的通道常量，避免各处硬编码字符串
const MethodChannel permChannel = MethodChannel('whaledock/perm');
