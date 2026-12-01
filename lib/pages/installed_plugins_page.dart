import 'package:flutter/material.dart';

import '../container/container_runner.dart';
import '../theme.dart';

/// 已安装插件：读取 plugins.sh list 的输出
class InstalledPluginsPage extends StatefulWidget {
  /// true：作为选项卡内容嵌入（不要自己的 Scaffold/AppBar）
  final bool embedded;
  const InstalledPluginsPage({super.key, this.embedded = false});

  @override
  State<InstalledPluginsPage> createState() => _InstalledPluginsPageState();
}

class _InstalledPluginsPageState extends State<InstalledPluginsPage> {
  bool _loading = true;
  String _log = '';
  final _items = <Map<String, String>>[];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final r = await ContainerRunner.instance.run(
      'cd \$FILES_DIR/app-runtime && bash plugins.sh list 2>&1',
      timeout: const Duration(minutes: 2),
    );
    _items.clear();
    for (final line in r.output.split('\n')) {
      final cols = line.split('\t');
      if (cols.length >= 3 && cols[0].isNotEmpty && !line.contains('__ERROR__')) {
        _items.add({
          'name': cols[0],
          'version': cols[1],
          'enabled': cols[2],
          'desc': cols.length > 3 ? cols[3] : '',
        });
      }
    }
    if (!mounted) return;
    setState(() {
      _loading = false;
      _log = r.output.trim();
    });
  }

  Future<void> _remove(String name) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('移除 $name'),
        content: const Text('将从当前 profile 中移除该插件', style: TextStyle(fontSize: 13)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('移除')),
        ],
      ),
    );
    if (yes != true) return;
    await ContainerRunner.instance.run(
      'cd \$FILES_DIR/app-runtime && bash plugins.sh remove $name',
      timeout: const Duration(minutes: 5),
    );
    _load();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.embedded) return _body();
    return Scaffold(
      backgroundColor: WhaleColors.bg,
      appBar: AppBar(
        title: const Text('已安装插件', style: TextStyle(fontSize: 18)),
      ),
      body: _body(),
    );
  }

  Widget _body() {
    return _loading
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2)),
                  SizedBox(height: 10),
                  Text('正在读取已安装插件…',
                      style: TextStyle(fontSize: 11, color: WhaleColors.textGrey)),
                ],
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                    _items.isEmpty
                        ? '还没有安装插件'
                        : '共 ${_items.length} 个第三方插件',
                    style: TextStyle(fontSize: 12, color: WhaleColors.textGrey)),
                const SizedBox(height: 8),
                for (final it in _items)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Material(
                      color: WhaleColors.surface,
                      borderRadius: BorderRadius.circular(12),
                      child: ListTile(
                        leading: Icon(
                          it['enabled'] == '1'
                              ? Icons.extension
                              : Icons.extension_outlined,
                          color: it['enabled'] == '1'
                              ? WhaleColors.blue
                              : WhaleColors.textGrey,
                        ),
                        title: Text(it['name']!, style: const TextStyle(fontSize: 13)),
                        subtitle: Text(
                          'v${it['version']} · ${it['enabled'] == '1' ? '已启用' : '已安装未启用'}'
                          '${it['desc']!.isEmpty ? '' : ' · ${it['desc']}'}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 11, color: WhaleColors.textGrey),
                        ),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline, size: 18),
                          onPressed: () => _remove(it['name']!),
                        ),
                      ),
                    ),
                  ),
                if (_items.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _log.isEmpty
                              ? '去插件市场搜索并安装一个，装好后会出现在这里'
                              : _log,
                          style: TextStyle(
                              fontSize: 11, color: WhaleColors.textGrey),
                        ),
                        if (_log.isNotEmpty)
                          const SizedBox(height: 6),
                      ],
                    ),
                  ),
              ],
            );
  }
}
