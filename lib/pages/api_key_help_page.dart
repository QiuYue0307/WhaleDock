import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme.dart';

/// 获取 API Key 的说明页：一步一步讲清楚去哪儿点
///
/// 做成二级页而不是弹窗：步骤要能停下来照着做，弹窗一半就被误关。
/// 具体平台链接跟着账户走，默认给 DeepSeek 的入口。
class ApiKeyHelpPage extends StatelessWidget {
  final String platformName;
  final String consoleUrl;

  const ApiKeyHelpPage({
    super.key,
    this.platformName = 'DeepSeek',
    this.consoleUrl = 'https://platform.deepseek.com/api_keys',
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: WhaleColors.bg,
      appBar: AppBar(title: const Text('获取 API Key')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          Text(
            '在 $platformName 开放平台创建一个 API Key，把 key 粘贴回鲸坞即可',
            style: TextStyle(fontSize: 12, color: WhaleColors.textGrey),
          ),
          const SizedBox(height: 14),
          _step(
            '1',
            '打开开放平台',
            '用浏览器打开 ${platformName} 开放平台（也可以点下方按钮直接跳转）',
          ),
          _step('2', '登录账号',
              '用你自己的账号登录；鲸坞不会拿到你的账号密码，只保存你填的 key'),
          _step('3', '创建 API Key',
              '在「API Keys / 密钥管理」里新建，名称随便写，例如 whale'),
          _step('4', '复制并回到鲸坞',
              '创建后完整复制一次（多数平台之后不再显示完整 key），粘贴到账户卡的输入框并保存'),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: WhaleColors.surface,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('关于计费',
                    style:
                        TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                SizedBox(height: 4),
                Text(
                  'API Key 按使用量计费，费用由你在平台的账户结算；'
                  '鲸坞只查询余额与发起你要求的请求，不代收费用。',
                  style: TextStyle(
                      fontSize: 11, height: 1.6, color: WhaleColors.textGrey),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: () => launchUrl(Uri.parse(consoleUrl),
                mode: LaunchMode.externalApplication),
            icon: const Icon(Icons.open_in_new, size: 16),
            label: Text('打开 $platformName 开放平台',
                style: const TextStyle(fontSize: 13)),
          ),
        ],
      ),
    );
  }

  Widget _step(String index, String title, String body) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 22,
            height: 22,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: WhaleColors.blue.withOpacity(0.12),
              shape: BoxShape.circle,
            ),
            child: Text(index,
                style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: WhaleColors.blue)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(body,
                    style: TextStyle(
                        fontSize: 11,
                        height: 1.6,
                        color: WhaleColors.textGrey)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
