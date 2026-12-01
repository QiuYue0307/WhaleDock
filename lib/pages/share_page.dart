import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../chat/dsh_connection.dart';
import '../container/container_runner.dart';
import '../container/engine_state.dart';
import '../service/manager.dart';
import '../store.dart';
import '../theme.dart';
import '../theme/tokens.dart';
import '../util/share.dart';

/// 分享对话：把当前会话发布成只读链接
///
/// 分享能力由主机侧插件提供；主机没启用插件时给出启用入口，
/// 启用后需要重启引擎让插件生效。
class SharePage extends StatefulWidget {
  const SharePage({super.key});

  @override
  State<SharePage> createState() => _SharePageState();
}

class _SharePageState extends State<SharePage> {
  bool _busy = false;
  String _error = '';
  String _link = '';
  bool _needEnable = false;
  String _enableLog = '';

  Future<DshConnection?> _conn() async {
    final url = ServiceManager.instance.urlOf('dsh');
    if (url.isEmpty) {
      setState(() => _error = '引擎未运行');
      return null;
    }
    try {
      return await DshConnection.open(url);
    } catch (e) {
      setState(() => _error = '连接失败：$e');
      return null;
    }
  }

  Future<void> _create() async {
    final sid = await Store.lastSessionId();
    if (!mounted) return;
    if (sid.isEmpty) {
      setState(() => _error = '还没有打开过会话，先在对话页发一条消息');
      return;
    }
    setState(() {
      _busy = true;
      _error = '';
      _link = '';
      _needEnable = false;
    });
    final conn = await _conn();
    if (conn == null) {
      setState(() => _busy = false);
      return;
    }
    try {
      final r = await conn.callRaw('liveshareShares/create', {
        'request': {
          'sessionId': sid,
          'accessMode': 'open',
          'sessionMode': 'view',
          'ttlMinutes': 1440,
        },
      });
      final link = r is Map ? (r['link']?.toString() ?? '') : '';
      if (link.isEmpty) {
        throw StateError('主机没有返回链接');
      }
      setState(() {
        _link = link;
        _busy = false;
      });
    } catch (e) {
      final raw = e.toString().replaceFirst('Bad state: ', '');
      final notEnabled = raw.contains('404') ||
          raw.toLowerCase().contains('not found') ||
          raw.contains('invocation-unavailable');
      setState(() {
        _busy = false;
        _error = notEnabled
            ? '当前主机还没有启用分享服务'
            : '生成失败：$raw';
        _needEnable = notEnabled;
      });
    }
  }

  /// 启用主机侧的分享插件；装好后需要重启引擎
  Future<void> _enablePlugin() async {
    setState(() {
      _busy = true;
      _error = '';
      _enableLog = '';
    });
    final r = await ContainerRunner.instance.run(
      'cd \$FILES_DIR/app-runtime && bash plugins.sh add @deepseek-ai/dsh-experimental-liveshare@0.2.2-rc.5',
      timeout: const Duration(minutes: 5),
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _enableLog =
          '${r.code == 0 ? '安装完成' : '安装失败'}（退出码 ${r.code}）\n${r.output.trim()}';
    });
    if (r.code == 0) {
      // 插件装完要重启引擎才会加载
      await EngineStateMachine.instance.restart();
      if (!mounted) return;
      setState(() => _enableLog = '$_enableLog\n引擎已重启，可再次生成链接');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: WhaleColors.bg,
      appBar: AppBar(title: const Text('分享对话')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(
              WD.pagePadding,
              WD.gap12,
              WD.pagePadding,
              WD.gap18,
            ),
            children: [
              Text(
                '把当前会话发布成只读链接，拿到链接的人可以在浏览器里回放这段对话',
                style: TextStyle(
                  fontSize: WD.fontAux,
                  height: 1.6,
                  color: WhaleColors.textGrey,
                ),
              ),
              const SizedBox(height: WD.gap12),
              FilledButton(
                onPressed: _busy ? null : _create,
                child: Text(_busy ? '处理中' : '生成分享链接'),
              ),
              if (_link.isNotEmpty) ...[
                const SizedBox(height: WD.gap12),
                SelectableText(
                  _link,
                  style: TextStyle(
                    fontSize: WD.fontAux,
                    color: WhaleColors.textPrimary,
                  ),
                ),
                const SizedBox(height: WD.gap6),
                Row(
                  children: [
                    TextButton.icon(
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: _link));
                        ScaffoldMessenger.of(
                          context,
                        ).showSnackBar(const SnackBar(content: Text('链接已复制')));
                      },
                      icon: const Icon(Icons.copy, size: 16),
                      label: const Text('复制'),
                    ),
                    TextButton.icon(
                      onPressed: () => Share.text(_link),
                      icon: const Icon(Icons.ios_share, size: 16),
                      label: const Text('分享'),
                    ),
                    TextButton.icon(
                      onPressed: () => launchUrl(
                        Uri.parse(_link),
                        mode: LaunchMode.externalApplication,
                      ),
                      icon: const Icon(Icons.open_in_browser, size: 16),
                      label: const Text('在浏览器打开'),
                    ),
                  ],
                ),
              ],
              if (_error.isNotEmpty) ...[
                const SizedBox(height: WD.gap10),
                Text(
                  _error,
                  style: TextStyle(
                    fontSize: WD.fontAux,
                    color: WhaleColors.danger,
                  ),
                ),
              ],
              if (_needEnable) ...[
                const SizedBox(height: WD.gap10),
                Text(
                  '当前主机没有启用分享服务，启用后会下载并重启引擎',
                  style: TextStyle(
                    fontSize: WD.fontAux,
                    color: WhaleColors.textGrey,
                  ),
                ),
                const SizedBox(height: WD.gap6),
                FilledButton.tonal(
                  onPressed: _busy ? null : _enablePlugin,
                  child: const Text('启用分享服务'),
                ),
              ],
              if (_enableLog.isNotEmpty) ...[
                const SizedBox(height: WD.gap10),
                SelectableText(
                  _enableLog,
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.5,
                    color: WhaleColors.textGrey,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
