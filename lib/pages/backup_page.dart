import 'package:flutter/material.dart';

import '../container/container_runner.dart';
import '../util/log_archive.dart';
import '../theme.dart';

/// 备份：导出 / 导入配置
///
/// 备份内容（backup.sh 定义）：DSH 凭证与 profile 配置、QQ 协议端配置、
/// AstrBot 配置、服务状态文件。不含 node_modules 等可重新生成的目录。
/// 导出到手机可访问目录（Android/data/<包名>/files/exports），
/// 导入就是把导出的文件放回该目录后点「导入」。
class BackupPage extends StatefulWidget {
  const BackupPage({super.key});

  @override
  State<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends State<BackupPage> {
  bool _loading = true;
  bool _busy = false;
  String _busyText = '';
  final _items = <Map<String, String>>[];
  final _exports = <String>[];
  bool _withContent = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final r = await ContainerRunner.instance.run(
      'cd \$FILES_DIR/app-runtime && bash backup.sh list 2>/dev/null || true',
      timeout: const Duration(seconds: 60),
    );
    _items.clear();
    for (final line in r.output.split('\n')) {
      if (!line.startsWith('BK ')) continue;
      final kv = <String, String>{};
      for (final m in RegExp(r'(\w+)=(\S+)').allMatches(line)) {
        kv[m.group(1)!] = m.group(2)!;
      }
      _items.add(kv);
    }
    final e = await ContainerRunner.instance.run(
      'mkdir -p "\$WHALE_EXPORT" && ls -1 "\$WHALE_EXPORT"/*.tar.gz 2>/dev/null || true',
      timeout: const Duration(seconds: 20),
    );
    _exports.clear();
    for (final line in e.output.split('\n')) {
      final t = line.trim();
      if (t.endsWith('.tar.gz')) _exports.add(t.split('/').last);
    }
    if (!mounted) return;
    setState(() => _loading = false);
  }

  Future<void> _run(String title, String cmd, String okMsg,
      {String failMsg = '操作失败'}) async {
    setState(() {
      _busy = true;
      _busyText = title;
    });
    final r = await ContainerRunner.instance.run(
      'cd \$FILES_DIR/app-runtime && $cmd',
      timeout: const Duration(minutes: 3),
    );
    if (r.output.isNotEmpty) {
      await LogArchive.save('backup', 'run', r.output);
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (r.ok) {
      _toast(okMsg);
    } else {
      final lines = r.output
          .split('\n')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      final tail = lines.isEmpty ? '' : lines.last;
      _toast(tail.isEmpty ? failMsg : '$failMsg：$tail');
    }
    _load();
  }

  /// 备份文件名只允许字母数字与 . _ -：它会拼进 bash 命令，
  /// 含 shell 元字符的文件名（用户放进 exports 目录的任意 tar）不能通过
  static final _nameRe = RegExp(r'^[A-Za-z0-9._-]+$');

  Future<void> _restore(String name, {bool imported = false}) async {
    if (!_nameRe.hasMatch(name)) {
      _toast('备份文件名不合法，已取消');
      return;
    }
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('导入配置'),
        content: Text('将用 $name 覆盖当前配置（API Key、端口、界面偏好、'
            'DSH 凭证等），此操作不可撤销'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('导入')),
        ],
      ),
    );
    if (yes != true) return;
    if (imported) {
      await _run('正在导入 $name', 'bash backup.sh import "\$WHALE_EXPORT/$name"',
          '已导入：$name');
    } else {
      await _run('正在恢复 $name', 'bash backup.sh restore "$name"',
          '已恢复：$name');
    }
  }

  void _toast(String msg) {
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(msg, style: const TextStyle(fontSize: 12)),
        duration: const Duration(milliseconds: 1800),
        behavior: SnackBarBehavior.floating,
      ));
  }

  String _size(String? bytes) {
    final n = int.tryParse(bytes ?? '0') ?? 0;
    if (n > 1 << 20) return '${(n / (1 << 20)).toStringAsFixed(1)} MB';
    if (n > 1 << 10) return '${(n / (1 << 10)).toStringAsFixed(0)} KB';
    return '$n B';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: WhaleColors.bg,
      appBar: AppBar(
        title: const Text('备份与恢复', style: TextStyle(fontSize: 18)),
      ),
      body: _loading || _busy
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const CircularProgressIndicator(),
                  if (_busy) ...[
                    const SizedBox(height: 12),
                    Text(_busyText,
                        style: TextStyle(
                            fontSize: 12, color: WhaleColors.textGrey)),
                  ],
                ],
              ),
            )
          : ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Text(
                    '备份内容：API Key、端口与界面偏好、DSH 凭证与配置、'
                    '附加内容的配置、服务状态文件。不含运行环境本体',
                    style: TextStyle(fontSize: 11, color: WhaleColors.textGrey),
                  ),
                  const SizedBox(height: 8),
                  // 对话记录与工作区可能很大，默认不带，勾上才进备份
                  CheckboxListTile(
                    value: _withContent,
                    onChanged: (v) => setState(() => _withContent = v ?? false),
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: const Text('连同对话记录与工作区',
                        style: TextStyle(fontSize: 13)),
                    subtitle: const Text('会话文件与工作区目录一起打包，体积可能较大',
                        style: TextStyle(fontSize: 11)),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: () => _run(
                              '正在新建备份',
                              '${_withContent ? 'WHALEDOCK_BACKUP_CONTENT=1 ' : ''}'
                                  'bash backup.sh create manual',
                              '备份已完成'),
                          icon: const Icon(Icons.add, size: 18),
                          label: const Text('新建备份',
                              style: TextStyle(fontSize: 13)),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _exports.isEmpty
                              ? null
                              : () => _openImportList(),
                          icon: const Icon(Icons.file_upload_outlined,
                              size: 18),
                          label: const Text('从手机导入',
                              style: TextStyle(fontSize: 13)),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  const _SectionLabel('本机备份'),
                  if (_items.isEmpty)
                    Padding(
                      padding: EdgeInsets.symmetric(vertical: 8),
                      child: Text('还没有备份',
                          style: TextStyle(
                              fontSize: 12, color: WhaleColors.textGrey)),
                    ),
                  for (final b in _items)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Material(
                        color: WhaleColors.surface,
                        borderRadius: BorderRadius.circular(12),
                        child: ListTile(
                          dense: true,
                          leading: Icon(Icons.inventory_2_outlined,
                              color: WhaleColors.blue, size: 20),
                          title: Text(b['name'] ?? '',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12)),
                          subtitle: Text(
                            '${b['time'] ?? ''} · ${_size(b['size'])}',
                            style: TextStyle(
                                fontSize: 10, color: WhaleColors.textGrey),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              TextButton(
                                onPressed: () {
                                  final n = b['name'] ?? '';
                                  // 名称来自磁盘文件名：拼进 bash 前必须过白名单
                                  if (!_nameRe.hasMatch(n) ||
                                      !n.endsWith('.tar.gz')) {
                                    _toast('备份文件名不合法，已取消导出');
                                    return;
                                  }
                                  _run(
                                      '正在导出 $n',
                                      'bash backup.sh export "$n" "\$WHALE_EXPORT"',
                                      '已导出到手机 exports 目录');
                                },
                                child:
                                    const Text('导出', style: TextStyle(fontSize: 12)),
                              ),
                              TextButton(
                                onPressed: () => _restore(b['name'] ?? ''),
                                child:
                                    const Text('恢复', style: TextStyle(fontSize: 12)),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  const SizedBox(height: 16),
                  const _SectionLabel('手机里的备份文件'),
                  if (_exports.isEmpty)
                    Padding(
                      padding: EdgeInsets.symmetric(vertical: 8),
                      child: Text('导出目录里没有备份文件',
                          style: TextStyle(
                              fontSize: 12, color: WhaleColors.textGrey)),
                    ),
                  for (final name in _exports)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Material(
                        color: WhaleColors.surface,
                        borderRadius: BorderRadius.circular(12),
                        child: ListTile(
                          dense: true,
                          leading: Icon(Icons.smartphone,
                              color: WhaleColors.blue, size: 20),
                          title: Text(name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12)),
                          trailing: TextButton(
                            onPressed: () => _restore(name, imported: true),
                            child:
                                const Text('导入', style: TextStyle(fontSize: 12)),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
    );
  }

  Future<void> _openImportList() async {
    if (_exports.isEmpty) return;
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('选择要导入的备份'),
        children: [
          for (final n in _exports)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, n),
              child: Text(n, style: const TextStyle(fontSize: 12)),
            ),
        ],
      ),
    );
    if (name != null) await _restore(name, imported: true);
  }
}

class _SectionLabel extends StatelessWidget {
  final String text;
  const _SectionLabel(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(text,
          style: TextStyle(
              fontSize: 12,
              color: WhaleColors.textGrey,
              fontWeight: FontWeight.w600)),
    );
  }
}
