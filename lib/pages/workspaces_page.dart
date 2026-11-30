import 'package:flutter/material.dart';

import '../chat/dsh_connection.dart';
import '../service/manager.dart';
import '../theme.dart';
import '../theme/tokens.dart';
import '../util/dir_picker.dart';
import 'chat_page.dart';

/// 工作区：列出主机注册的目录，可新建并从这里开新会话
///
/// 工作区的实际内容由引擎按目录授权；这里只做注册与入口，
/// 选目录走系统文件树选择器，不需要存储权限。
class WorkspacesPage extends StatefulWidget {
  const WorkspacesPage({super.key});

  @override
  State<WorkspacesPage> createState() => _WorkspacesPageState();
}

class _Workspace {
  final String id;
  final String path;

  const _Workspace({required this.id, required this.path});
}

class _WorkspacesPageState extends State<WorkspacesPage> {
  DshConnection? _conn;
  List<_Workspace> _items = [];
  bool _loading = true;
  String _error = '';
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _openConn() async {
    if (_conn != null) return;
    final url = ServiceManager.instance.urlOf('dsh');
    if (url.isEmpty) {
      setState(() {
        _loading = false;
        _error = '引擎未运行';
      });
      return;
    }
    _conn = await DshConnection.open(url);
  }

  Future<void> _load() async {
    try {
      await _openConn();
      final conn = _conn;
      if (conn == null) return;
      // 基线帧给出全部工作区；只取一次
      final frame = await conn
          .stream('workspace/follow', const {})
          .first
          .timeout(const Duration(seconds: 8));
      final value = frame['value'];
      final items = value is Map ? value['items'] : null;
      final out = <_Workspace>[];
      if (items is List) {
        for (final it in items) {
          if (it is! Map) continue;
          final id = it['id']?.toString() ?? '';
          final path = it['path']?.toString() ?? it['cwd']?.toString() ?? '';
          if (id.isEmpty) continue;
          out.add(_Workspace(id: id, path: path));
        }
      }
      if (!mounted) return;
      setState(() {
        _items = out;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$e';
      });
    }
  }

  Future<void> _create() async {
    if (_busy) return;
    final dir = await DirPicker.pick();
    if (!mounted || dir == null || dir.isEmpty) return;
    if (_items.any((w) => w.path == dir)) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('这个目录已经是工作区')));
      return;
    }
    final conn = _conn;
    if (conn == null) return;
    setState(() => _busy = true);
    try {
      await conn.call('workspace/create', {
        'request': {'path': dir},
      });
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('添加失败：$e')));
    }
  }

  Future<void> _newChat(_Workspace w) async {
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(builder: (_) => ChatPage(cwd: w.path)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: WhaleColors.bg,
      appBar: AppBar(
        title: const Text('工作区'),
        actions: [
          IconButton(
            onPressed: _create,
            icon: const Icon(Icons.create_new_folder_outlined),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: _body(),
        ),
      ),
    );
  }

  Widget _body() {
    if (_loading) {
      return const Center(
        child: SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    if (_error.isNotEmpty) {
      return Padding(
        padding: const EdgeInsets.all(WD.pagePadding),
        child: Text(
          '读取失败：$_error',
          style: TextStyle(fontSize: WD.fontAux, color: WhaleColors.textGrey),
        ),
      );
    }
    if (_items.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.work_outline, size: 28, color: WhaleColors.textGrey),
            const SizedBox(height: WD.gap8),
            Text(
              '还没有工作区，点右上角添加目录',
              style: TextStyle(
                fontSize: WD.fontAux,
                color: WhaleColors.textGrey,
              ),
            ),
          ],
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(
        WD.pagePadding,
        WD.gap8,
        WD.pagePadding,
        WD.gap24,
      ),
      itemCount: _items.length,
      separatorBuilder: (_, __) =>
          Divider(height: 1, color: WhaleColors.divider),
      itemBuilder: (_, i) {
        final w = _items[i];
        return ListTile(
          dense: true,
          leading: Icon(Icons.folder_outlined, color: WhaleColors.blue),
          title: Text(
            w.path.isEmpty ? w.id : w.path,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: WD.fontBody),
          ),
          trailing: const Text(
            '新会话',
            style: TextStyle(fontSize: 11, color: WhaleColors.blue),
          ),
          onTap: () => _newChat(w),
        );
      },
    );
  }
}
