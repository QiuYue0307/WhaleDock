import 'package:flutter/material.dart';

import '../chat/dsh_connection.dart';
import '../container/engine_state.dart';
import '../service/manager.dart';
import '../store.dart';
import '../theme.dart';
import '../theme/tokens.dart';

/// 引擎参数：按命名空间查看与编辑主机设置（子代理、循环、权限等）
///
/// 读 settings/describe，写 settings/mutate；只渲染基础类型字段，
/// 对象型设置显示为只读路径，避免猜错结构把主机配置写坏。
class EngineParamsPage extends StatefulWidget {
  const EngineParamsPage({super.key});

  @override
  State<EngineParamsPage> createState() => _EngineParamsPageState();
}

class _Ns {
  final String ns;
  final Map<String, dynamic> value;

  const _Ns({required this.ns, required this.value});
}

class _EngineParamsPageState extends State<EngineParamsPage> {
  DshConnection? _conn;
  List<_Ns> _items = [];
  bool _loading = true;
  String _error = '';
  bool _saving = false;
  bool _advanced = false;
  bool _autoStart = false;

  static const _show = {
    'subagent',
    'subagent-model-selection-settings',
    'agent-loop',
    'permission',
    'ui-conversation',
  };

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
      // 自启动是本地设置，不依赖引擎：引擎没跑时也要显示真实状态
      _autoStart = await Store.autoStart();
      await _openConn();
      final conn = _conn;
      if (conn == null) return;
      final r = await conn.call('settings/describe', const {});
      final ns = (r['namespaces'] as List?) ?? const [];
      final out = <_Ns>[];
      for (final n in ns) {
        if (n is! Map) continue;
        final name = n['ns']?.toString() ?? '';
        if (!_show.contains(name)) continue;
        final value = n['value'];
        out.add(
          _Ns(
            ns: name,
            value: value is Map<String, dynamic> ? value : <String, dynamic>{},
          ),
        );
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

  /// 把值对象展开成可编辑的叶子路径
  List<({List<String> path, Object? value})> _leaves(
    Map<String, dynamic> v, [
    List<String> prefix = const [],
  ]) {
    final out = <({List<String> path, Object? value})>[];
    for (final e in v.entries) {
      final val = e.value;
      final path = [...prefix, e.key];
      if (val is Map<String, dynamic>) {
        out.addAll(_leaves(val, path));
      } else {
        out.add((path: path, value: val));
      }
    }
    return out;
  }

  Future<void> _edit(_Ns ns, List<String> path, Object? current) async {
    final conn = _conn;
    if (conn == null) return;
    Object? next;
    if (current is bool) {
      final v = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(path.join('.')),
          content: SwitchListTile(
            value: current,
            onChanged: (x) => Navigator.of(ctx).pop(x),
            title: const Text('开启'),
          ),
        ),
      );
      if (v == null) return;
      next = v;
    } else {
      final ctrl = TextEditingController(text: '$current');
      final v = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(path.join('.')),
          content: TextField(controller: ctrl, autofocus: true),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(ctrl.text),
              child: const Text('保存'),
            ),
          ],
        ),
      );
      if (v == null) return;
      next = current is num ? num.tryParse(v) : v;
      if (next == null) return;
    }
    setState(() => _saving = true);
    try {
      await conn.call('settings/mutate', {
        'ns': ns.ns,
        'ops': [
          {'op': 'set', 'path': path, 'value': next},
        ],
      });
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('保存失败：$e')));
    }
  }

  Future<void> _restartEngine() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('重启引擎'),
        content: const Text('会中断正在进行的回复；设置与对话不会丢。'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('重启')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('正在重启引擎…')),
    );
    final done = await EngineStateMachine.instance.restart();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(done ? '引擎已重启' : '重启失败，请查看日志')),
    );
    if (done) await _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: WhaleColors.bg,
      appBar: AppBar(
        title: const Text('高级设置'),
        actions: [
          IconButton(
            tooltip: '重启引擎',
            onPressed: _restartEngine,
            icon: const Icon(Icons.restart_alt, size: 20),
          ),
          IconButton(onPressed: _load, icon: const Icon(Icons.refresh)),
        ],
      ),
      body: Column(
        children: [
          if (_saving) const LinearProgressIndicator(minHeight: 2),
          Expanded(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: _body(),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _autoStartTile() {
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: const Text('引擎自启动'),
      subtitle: Text(
        '打开应用时自动启动引擎',
        style: TextStyle(fontSize: WD.fontAux, color: WhaleColors.textGrey),
      ),
      value: _autoStart,
      onChanged: (v) async {
        setState(() => _autoStart = v);
        await Store.setAutoStart(v);
      },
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
      // 引擎没跑时也要能看到并修改自启动，否则这个开关等于没有入口
      return ListView(
        padding: const EdgeInsets.fromLTRB(
          WD.pagePadding,
          WD.gap6,
          WD.pagePadding,
          WD.gap18,
        ),
        children: [
          _autoStartTile(),
          Divider(height: 1, color: WhaleColors.divider),
          Padding(
            padding: const EdgeInsets.only(top: WD.gap10),
            child: Text(
              '主机参数读取失败：$_error',
              style: TextStyle(
                fontSize: WD.fontAux,
                color: WhaleColors.textGrey,
              ),
            ),
          ),
        ],
      );
    }
    if (!_advanced) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(
          WD.pagePadding,
          WD.gap6,
          WD.pagePadding,
          WD.gap18,
        ),
        children: [
          _autoStartTile(),
          Divider(height: 1, color: WhaleColors.divider),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('显示高级引擎参数'),
            subtitle: Text(
              '给排查问题用；不熟悉的项保持默认',
              style: TextStyle(fontSize: WD.fontAux, color: WhaleColors.textGrey),
            ),
            trailing: const Icon(Icons.chevron_right, size: 18),
            onTap: () => setState(() => _advanced = true),
          ),
        ],
      );
    }
    if (_items.isEmpty) {
      return Center(
        child: Text(
          '主机没有可编辑的参数',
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
      itemCount: _items.length + 2,
      separatorBuilder: (_, __) =>
          Divider(height: 1, color: WhaleColors.divider),
      itemBuilder: (_, i) {
        if (i == 0) {
          return _autoStartTile();
        }
        if (i == 1) {
          return ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('隐藏高级引擎参数'),
            trailing: const Icon(Icons.expand_less, size: 18),
            onTap: () => setState(() => _advanced = false),
          );
        }
        final ns = _items[i - 2];
        final leaves = _leaves(ns.value);
        return ExpansionTile(
          title: Text(ns.ns, style: TextStyle(fontSize: WD.fontBody)),
          subtitle: Text(
            '${leaves.length} 项设置',
            style: TextStyle(fontSize: WD.fontAux, color: WhaleColors.textGrey),
          ),
          children: [
            for (final leaf in leaves)
              ListTile(
                dense: true,
                title: Text(
                  leaf.path.join('.'),
                  style: TextStyle(fontSize: WD.fontAux),
                ),
                trailing: Text(
                  '${leaf.value}',
                  style: TextStyle(
                    fontSize: WD.fontAux,
                    color: WhaleColors.textGrey,
                  ),
                ),
                onTap: () => _edit(ns, leaf.path, leaf.value),
              ),
          ],
        );
      },
    );
  }
}
