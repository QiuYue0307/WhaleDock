import 'package:flutter/material.dart';

import '../util/app_update.dart';
import 'help_page.dart';
import '../version.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme.dart';

class AboutPage extends StatelessWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: WhaleColors.bg,
      appBar: AppBar(title: const Text('关于', style: TextStyle(fontSize: 18))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Center(
            child: Column(
              children: [
                const SizedBox(height: 24),
                Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    color: WhaleColors.blue,
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(18),
                    child: Image.asset(
                      'assets/app_icon.png',
                      width: 72,
                      height: 72,
                      fit: BoxFit.cover,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                const Text(
                  '鲸坞',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                Text(
                  '把鲸鲸和她的伙伴们放进一个坞里',
                  style: TextStyle(fontSize: 12, color: WhaleColors.textGrey),
                ),
                const SizedBox(height: 6),
                Text(
                  'v$kAppVersion',
                  style: TextStyle(fontSize: 11, color: WhaleColors.textGrey),
                ),
                const SizedBox(height: 24),
              ],
            ),
          ),
          _card([
            InkWell(
              onTap: () => Navigator.of(
                context,
              ).push(MaterialPageRoute<void>(builder: (_) => const HelpPage())),
              child: _item(
                icon: Icons.menu_book_outlined,
                title: '使用说明',
                subtitle: '常用操作、后台行为与常见情况',
              ),
            ),
            _item(
              icon: Icons.update,
              title: '版本',
              subtitle: kAppBuild > 0
                  ? 'v$kAppVersion · build $kAppBuild'
                  : 'v$kAppVersion',
            ),
            const _UpdateTile(),
            _item(
              icon: Icons.code,
              title: '开源说明',
              subtitle:
                  '鲸坞以 AGPL-3.0 许可开源，源码在 github.com/QiuYue0307/WhaleDock。'
                  '运行环境来自 Termux 官方的 aarch64 包（bash、node、tar、zstd 等），'
                  '各包保留原许可；DSH 运行时为 dsh@0.2.2-rc.5 及其依赖树，主体为 MIT；'
                  '鲸鱼娘形象与预设文案参考 MeteorNOX 的开源挂件项目（MIT）；'
                  '界面图标为 Material Icons（Apache-2.0），应用图标由 Recraft 生成后手工调整。'
                  '完整许可与第三方素材清单随安装包分发。',
            ),
            _item(
              icon: Icons.privacy_tip_outlined,
              title: '隐私',
              subtitle:
                  '配置、日志、模型与工作区都存放在应用私有目录，不向任何服务器上传；'
                  '只有你自己配置的模型接口会收到请求。卸载应用会一并删除这些数据。',
            ),
          ]),
          const SizedBox(height: 12),
          _card([
            InkWell(
              onTap: () => launchUrl(
                Uri.parse('https://afdian.com/a/WhaleDock'),
                mode: LaunchMode.externalApplication,
              ),
              child: _item(
                icon: Icons.rice_bowl,
                title: '给作者的鲸鲸买饭',
                subtitle: '赞助与支持',
              ),
            ),
            InkWell(
              onTap: () => launchUrl(
                Uri.parse('https://github.com/QiuYue0307/WhaleDock'),
                mode: LaunchMode.externalApplication,
              ),
              child: _item(
                icon: Icons.terminal,
                title: '项目仓库',
                subtitle: '源码与构建记录',
              ),
            ),
            InkWell(
              onTap: () => launchUrl(
                Uri.parse('mailto:3435716973@qq.com?subject=鲸坞反馈'),
                mode: LaunchMode.externalApplication,
              ),
              child: _item(
                icon: Icons.mail_outline,
                title: '反馈邮箱',
                subtitle: '3435716973@qq.com',
              ),
            ),
          ]),
        ],
      ),
    );
  }

  Widget _card(List<Widget> children) {
    return Container(
      decoration: BoxDecoration(
        color: WhaleColors.surface,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        children: [
          for (var i = 0; i < children.length; i++) ...[
            children[i],
            if (i != children.length - 1)
              const Divider(height: 1, indent: 52, endIndent: 12),
          ],
        ],
      ),
    );
  }

  Widget _item({
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return ListTile(
      leading: Icon(icon, size: 20, color: WhaleColors.blue),
      title: Text(title, style: const TextStyle(fontSize: 14)),
      subtitle: Text(
        subtitle,
        style: TextStyle(fontSize: 11, color: WhaleColors.textGrey),
      ),
    );
  }
}

/// 「检查更新」：读 GitHub Releases 最新构建号，比本地大就给出下载入口
class _UpdateTile extends StatefulWidget {
  const _UpdateTile();

  @override
  State<_UpdateTile> createState() => _UpdateTileState();
}

class _UpdateTileState extends State<_UpdateTile> {
  bool _busy = false;
  String _hint = '';

  Future<void> _check() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _hint = '';
    });
    final update = await UpdateCheck.latest();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _hint = update == null ? '已是最新构建' : '发现新构建 ${update.tag}';
    });
    if (update == null) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('发现新构建'),
        content: SingleChildScrollView(
          child: Text(
            '${update.tag}（当前 ${kAppVersion.isEmpty ? '' : 'v$kAppVersion'}）\n\n'
            '${update.notes.isEmpty ? '点「下载」到浏览器获取安装包。' : update.notes}',
            style: const TextStyle(fontSize: 12, height: 1.5),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('稍后'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              launchUrl(
                Uri.parse(update.apkUrl),
                mode: LaunchMode.externalApplication,
              );
            },
            child: const Text('下载'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: _busy ? null : _check,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Icon(Icons.system_update_alt, size: 20, color: WhaleColors.blue),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('检查更新', style: TextStyle(fontSize: 14)),
                  if (_hint.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        _hint,
                        style: TextStyle(
                          fontSize: 11,
                          color: WhaleColors.textGrey,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (_busy)
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              Icon(Icons.chevron_right, size: 18, color: WhaleColors.textGrey),
          ],
        ),
      ),
    );
  }
}
