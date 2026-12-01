import 'dart:async';

import 'package:flutter/material.dart';

import '../chat/dsh_connection.dart';
import '../service/manager.dart';
import '../store.dart';
import '../theme.dart';
import '../widgets/workspace_image.dart';
import '../theme/tokens.dart';

/// 工作区文件：浏览当前会话工作区里的目录与文件，可看文本内容
///
/// 引擎按会话身份授权路径（workspaceFileScopeId 就是会话号），
/// 相对路径以工作区根为准；这里不做写入，只读浏览。
class WorkspaceFilesPage extends StatefulWidget {
  /// 选择模式：点文件时把相对路径回传给调用方，而不是预览
  final bool pickMode;

  /// 初始相对路径；产出的文件用 'generated' 直接进生成目录
  final String initialPath;

  const WorkspaceFilesPage({
    super.key,
    this.pickMode = false,
    this.initialPath = '',
  });

  @override
  State<WorkspaceFilesPage> createState() => _WorkspaceFilesPageState();
}

class _Entry {
  final String name;
  final bool dir;
  final int size;

  const _Entry({required this.name, required this.dir, required this.size});
}

class _WorkspaceFilesPageState extends State<WorkspaceFilesPage> {
  DshConnection? _conn;
  late final List<String> _stack = [widget.initialPath];
  List<_Entry> _entries = [];
  bool _loading = true;
  String _error = '';
  String _sessionId = '';

  String get _path => _stack.last;

  @override
  void initState() {
    super.initState();
    _open();
  }

  @override
  void dispose() {
    super.dispose();
  }

  Future<void> _open() async {
    _sessionId = await Store.lastSessionId();
    if (!mounted) return;
    if (_sessionId.isEmpty) {
      setState(() {
        _loading = false;
        _error = '还没有打开过会话，先进入一个对话';
      });
      return;
    }
    final url = ServiceManager.instance.urlOf('dsh');
    if (url.isEmpty) {
      setState(() {
        _loading = false;
        _error = '引擎未运行';
      });
      return;
    }
    try {
      _conn ??= await DshConnection.open(url);
    } catch (e) {
      setState(() {
        _loading = false;
        _error = '连接失败：$e';
      });
      return;
    }
    await _list(_path);
  }

  Future<void> _list(String path) async {
    final conn = _conn;
    if (conn == null) return;
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final r = await conn.call('workspaceFiles/list', {
        'workspaceFileScopeId': _sessionId,
        'path': path.isEmpty ? '.' : path,
      });
      final entries = (r['entries'] as List?) ?? const [];
      final out = <_Entry>[];
      for (final e in entries) {
        if (e is! Map) continue;
        final name = e['name']?.toString() ?? '';
        if (name.isEmpty) continue;
        out.add(
          _Entry(
            name: name,
            dir: e['type']?.toString() == 'directory',
            size: (e['size'] as num?)?.toInt() ?? 0,
          ),
        );
      }
      out.sort((a, b) {
        if (a.dir != b.dir) return a.dir ? -1 : 1;
        return a.name.compareTo(b.name);
      });
      if (!mounted) return;
      setState(() {
        _entries = out;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '读取失败：$e';
      });
    }
  }

  void _into(String dir) {
    final next = _path.isEmpty ? dir : '$_path/$dir';
    _stack.add(next);
    _list(next);
  }

  void _up() {
    if (_stack.length > 1) {
      _stack.removeLast();
      _list(_path);
    } else {
      Navigator.of(context).maybePop();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: WhaleColors.bg,
      appBar: AppBar(
        leading: IconButton(onPressed: _up, icon: const Icon(Icons.arrow_back)),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('工作区文件', style: TextStyle(fontSize: 16)),
            Text(
              _path.isEmpty ? '根目录' : _path,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: WhaleColors.textGrey),
            ),
          ],
        ),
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
      return ListView(
        padding: const EdgeInsets.all(WD.pagePadding),
        children: [
          Text(
            _error,
            style: TextStyle(fontSize: WD.fontAux, color: WhaleColors.textGrey),
          ),
          const SizedBox(height: WD.gap10),
          FilledButton.tonal(onPressed: _open, child: const Text('重试')),
        ],
      );
    }
    if (_entries.isEmpty) {
      return Center(
        child: Text(
          _path == 'generated' ? '还没有产出文件' : '这里是空的',
          style: TextStyle(fontSize: WD.fontAux, color: WhaleColors.textGrey),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(
        WD.pagePadding,
        WD.gap6,
        WD.pagePadding,
        WD.gap18,
      ),
      itemCount: _entries.length,
      separatorBuilder: (_, __) =>
          Divider(height: 1, color: WhaleColors.divider),
      itemBuilder: (_, i) {
        final e = _entries[i];
        return ListTile(
          dense: true,
          leading: Icon(
            e.dir ? Icons.folder_outlined : Icons.description_outlined,
            size: 20,
            color: e.dir ? WhaleColors.blue : WhaleColors.textGrey,
          ),
          title: Text(e.name, style: TextStyle(fontSize: WD.fontBody)),
          trailing: e.dir
              ? Icon(Icons.chevron_right, size: 18, color: WhaleColors.textGrey)
              : Text(
                  _sizeLabel(e.size),
                  style: TextStyle(fontSize: 10, color: WhaleColors.textGrey),
                ),
          onTap: () {
            if (e.dir) {
              _into(e.name);
              return;
            }
            if (widget.pickMode) {
              final rel = _path.isEmpty ? e.name : '$_path/${e.name}';
              Navigator.of(context).pop(rel);
              return;
            }
            _preview(e.name);
          },
        );
      },
    );
  }

  String _sizeLabel(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }

  /// 图片直接预览；文本取 400 行
  Future<void> _preview(String name) async {
    final conn = _conn;
    if (conn == null) return;
    final rel = _path.isEmpty ? name : '$_path/$name';
    final lower = name.toLowerCase();
    final isImage =
        lower.endsWith('.png') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.gif');
    if (isImage) {
      await showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        builder: (ctx) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(WD.pagePadding),
            child: WorkspaceImage(
              path: rel,
              height: 320,
              fetch: (p) async => conn.fetchBytes('workspaceFiles/readBytes', {
                'workspaceFileScopeId': _sessionId,
                'path': p,
                'options': const <String, dynamic>{},
              }),
            ),
          ),
        ),
      );
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(ctx).size.height * 0.8,
          ),
          child: FutureBuilder<Map<String, dynamic>>(
            future: conn.call('workspaceFiles/read', {
              'workspaceFileScopeId': _sessionId,
              'path': rel,
              'range': {'offset': 1, 'limit': 400},
            }),
            builder: (c, snap) {
              if (snap.connectionState != ConnectionState.done) {
                return const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                );
              }
              if (snap.hasError) {
                return Padding(
                  padding: const EdgeInsets.all(WD.pagePadding),
                  child: Text(
                    '无法读取这个文件（可能是二进制）',
                    style: TextStyle(
                      fontSize: WD.fontAux,
                      color: WhaleColors.textGrey,
                    ),
                  ),
                );
              }
              final text = snap.data?['text']?.toString() ?? '';
              final bytes = (snap.data?['bytes'] as num?)?.toInt() ?? 0;
              return ListView(
                padding: const EdgeInsets.fromLTRB(
                  WD.pagePadding,
                  0,
                  WD.pagePadding,
                  WD.gap18,
                ),
                children: [
                  Text(
                    name,
                    style: TextStyle(
                      fontSize: WD.fontStrong,
                      fontWeight: FontWeight.w600,
                      color: WhaleColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${_sizeLabel(bytes)}${snap.data?['truncated'] == true ? ' · 只显示前段' : ''}',
                    style: TextStyle(
                      fontSize: WD.fontAux,
                      color: WhaleColors.textGrey,
                    ),
                  ),
                  const SizedBox(height: WD.gap10),
                  SelectableText(
                    text.isEmpty ? '（空文件）' : text,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.5,
                      fontFamily: 'monospace',
                      color: WhaleColors.textPrimary,
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
