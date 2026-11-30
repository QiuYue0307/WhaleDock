import 'package:flutter/material.dart';

import '../theme.dart';
import '../theme/tokens.dart';
import '../widgets/permission_section.dart';
import 'access_walk_page.dart';

/// 权限与后台：与首次引导共用同一个权限组件，流程完全一致
///
/// 点哪一项就申请哪一项；有系统申请框的直接弹框，申请回来自动复检并打绿勾。
/// 这里只补充「这些权限用在哪里」的说明。
class PermissionPage extends StatelessWidget {
  const PermissionPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: WhaleColors.bg,
      appBar: AppBar(title: const Text('权限与后台')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          WD.pagePadding,
          WD.gap12,
          WD.pagePadding,
          WD.gap24,
        ),
        children: [
          Text(
            '只申请实际用到的权限；点按某一项时才会向系统申请',
            style: TextStyle(fontSize: WD.fontAux, color: WhaleColors.textGrey),
          ),
          const SizedBox(height: WD.gap12),
          FilledButton.tonal(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) =>
                    AccessWalkPage(onDone: () => Navigator.of(context).pop()),
              ),
            ),
            child: const Text('逐项设置权限'),
          ),
          const SizedBox(height: WD.gap12),
          const PermissionSection(),
          const SizedBox(height: WD.gap16),
          Text(
            '为什么会用到',
            style: TextStyle(
              fontSize: WD.fontAux,
              fontWeight: FontWeight.w600,
              color: WhaleColors.textPrimary,
            ),
          ),
          const SizedBox(height: WD.gap8),
          Text(
            '前台服务：引擎在界面之外继续运行时，系统要求有一条可见通知，'
            '这是 Android 的硬性规定\n'
            '通知：任务结束时给出提示，关掉也不影响任务本身\n'
            '电池优化豁免：部分厂商的省电策略会结束后台进程，豁免后可减少中断\n'
            '悬浮窗：宠物在应用外显示时使用\n'
            '网络：模型调用与资源下载\n'
            '不使用外部存储：配置、日志与工作区都在应用私有目录，导出时由系统选择保存位置',
            style: TextStyle(
              fontSize: WD.fontAux,
              height: 1.7,
              color: WhaleColors.textGrey,
            ),
          ),
        ],
      ),
    );
  }
}
