import 'package:flutter/material.dart';

import '../theme.dart';
import '../theme/tokens.dart';
import '../widgets/permission_section.dart';
import 'access_walk_page.dart';

/// 系统权限：与首次引导共用同一套权限流程
///
/// 点哪一项就申请哪一项；有系统申请框的直接弹框，申请回来自动复检并打绿勾。
/// 这里只补充「这些权限用在哪里」的说明。
class PermissionPage extends StatelessWidget {
  const PermissionPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: WhaleColors.bg,
      appBar: AppBar(title: const Text('系统权限')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          WD.pagePadding,
          WD.gap10,
          WD.pagePadding,
          WD.gap18,
        ),
        children: [
          Text(
            '各项功能用到的系统权限；点按某一项时才会向系统申请',
            style: TextStyle(fontSize: WD.fontAux, color: WhaleColors.textGrey),
          ),
          const SizedBox(height: WD.gap10),
          FilledButton.tonal(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) =>
                    AccessWalkPage(onDone: () => Navigator.of(context).pop()),
              ),
            ),
            child: const Text('逐项设置权限'),
          ),
          const SizedBox(height: WD.gap10),
          const PermissionSection(),
        ],
      ),
    );
  }
}
