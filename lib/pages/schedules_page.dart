import 'dart:async';

import 'package:flutter/material.dart';

import '../chat/dsh_connection.dart';
import '../service/manager.dart';
import '../theme.dart';
import '../theme/tokens.dart';

/// 自动化任务：按时间把一条指令送进新会话，可立即运行一次
///
/// 任务在主机侧持久化，App 关掉也照样触发；这里只做查看、新建与运行。
class SchedulesPage extends StatefulWidget {
  const SchedulesPage({super.key});

  @override
  State<SchedulesPage> createState() => _SchedulesPageState();
}

class _Task {
  final String id;
  final String kind;
  final String title;
  final String prompt;
  final String status;
  final String scheduledAt;

  const _Task({
    required this.id,
    required this.kind,
    required this.title,
    required this.prompt,
    required this.status,
    required this.scheduledAt,
  });
}

class _SchedulesPageState extends State<SchedulesPage> {
  DshConnection? _conn;
  List<_Task> _tasks = [];
  final Map<String, DateTime> _lastRun = {};
  bool _loading = true;
  String _error = '';
  String _busy = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<DshConnection?> _open() async {
    if (_conn != null) return _conn;
    final url = ServiceManager.instance.urlOf('dsh');
    if (url.isEmpty) {
      setState(() {
        _loading = false;
        _error = '引擎未运行';
      });
      return null;
    }
    try {
      _conn = await DshConnection.open(url);
      return _conn;
    } catch (e) {
      setState(() {
        _loading = false;
        _error = '连接失败：$e';
      });
      return null;
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = '';
    });
    final conn = await _open();
    if (conn == null) return;
    try {
      final raw = await conn.callRaw('schedule/catalog', <String, dynamic>{});
      final list = raw is List ? raw : const [];
      final out = <_Task>[];
      for (final t in list) {
        if (t is! Map) continue;
        final id = t['id']?.toString() ?? '';
        if (id.isEmpty) continue;
        out.add(
          _Task(
            id: id,
            kind: t['kind']?.toString() ?? '',
            title: t['title']?.toString() ?? id,
            prompt: t['prompt']?.toString() ?? '',
            status: t['status']?.toString() ?? '',
            scheduledAt: t['scheduledAt']?.toString() ?? '',
          ),
        );
      }
      out.sort((a, b) => a.scheduledAt.compareTo(b.scheduledAt));
      if (!mounted) return;
      setState(() {
        _tasks = out;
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

  Future<void> _runNow(_Task t) async {
    final conn = await _open();
    if (conn == null) return;
    setState(() => _busy = t.id);
    try {
      await conn.call('schedule/run', {
        'request': {'id': t.id},
      });
      if (!mounted) return;
      setState(() => _lastRun[t.id] = DateTime.now());
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已投递，稍后在新会话里执行；可在会话列表查看结果')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('运行失败：$e')));
    } finally {
      if (mounted) setState(() => _busy = '');
    }
  }

  Future<void> _create() async {
    final title = TextEditingController();
    final prompt = TextEditingController();
    final timeCtrl = TextEditingController(text: '09:00');
    var mode = 'daily';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Text('新建自动化任务'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: title,
                  decoration: const InputDecoration(labelText: '名称'),
                ),
                TextField(
                  controller: prompt,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: '每次要执行的指令',
                    hintText: '例如：整理今天的待办并汇报',
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        value: mode,
                        decoration: const InputDecoration(labelText: '触发方式'),
                        items: const [
                          DropdownMenuItem(value: 'daily', child: Text('每天')),
                          DropdownMenuItem(value: 'after', child: Text('稍后一次')),
                        ],
                        onChanged: (v) => setD(() => mode = v ?? 'daily'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    SizedBox(
                      width: 96,
                      child: TextField(
                        controller: timeCtrl,
                        decoration: InputDecoration(
                          labelText: mode == 'daily' ? '时间' : '分钟',
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('创建'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final t = title.text.trim();
    final p = prompt.text.trim();
    if (t.isEmpty || p.isEmpty) return;
    Map<String, dynamic> timing;
    if (mode == 'after') {
      final minutes = int.tryParse(timeCtrl.text.trim()) ?? 30;
      timing = {
        'kind': 'after',
        'after_seconds': minutes.clamp(1, 100000) * 60,
      };
    } else {
      final parts = timeCtrl.text.trim().split(':');
      final hh = (int.tryParse(parts.first) ?? 9).clamp(0, 23);
      final mm = parts.length > 1
          ? (int.tryParse(parts[1]) ?? 0).clamp(0, 59)
          : 0;
      final hhStr = hh.toString().padLeft(2, '0');
      final mmStr = mm.toString().padLeft(2, '0');
      timing = {
        'kind': 'daily',
        'daily': {'time': '$hhStr:$mmStr:00', 'time_zone': 'Asia/Shanghai'},
      };
    }
    final conn = await _open();
    if (conn == null) return;
    setState(() => _busy = 'create');
    try {
      final created = await conn.call('schedule/create', {
        'request': {
          'title': t,
          'prompt': p,
          'timing': timing,
          'target': {'kind': 'new_once'},
        },
      });
      final createdId = created['id']?.toString() ?? '';
      if (createdId.isEmpty) {
        throw StateError('主机没有返回任务 id');
      }
      if (!mounted) return;
      await Future<void>.delayed(const Duration(milliseconds: 250));
      await _load();
      if (mounted && _tasks.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('任务已创建，但列表没有刷新；请点右上角刷新重试'),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('创建失败：$e')));
    } finally {
      if (mounted) setState(() => _busy = '');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: WhaleColors.bg,
      appBar: AppBar(
        title: const Text('自动化任务'),
        actions: [
          IconButton(onPressed: _load, icon: const Icon(Icons.refresh)),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: _create,
        child: const Icon(Icons.add),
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
          FilledButton.tonal(onPressed: _load, child: const Text('重试')),
        ],
      );
    }
    if (_tasks.isEmpty) {
      return Center(
        child: Text(
          '还没有自动化任务，点右下角 + 新建',
          style: TextStyle(fontSize: WD.fontAux, color: WhaleColors.textGrey),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(
        WD.pagePadding,
        WD.gap6,
        WD.pagePadding,
        WD.gap18 + 56,
      ),
      itemCount: _tasks.length,
      separatorBuilder: (_, __) =>
          Divider(height: 1, color: WhaleColors.divider),
      itemBuilder: (_, i) {
        final t = _tasks[i];
        return ListTile(
          dense: true,
          onTap: () => _taskMenu(t),
          onLongPress: () => _taskMenu(t),
          leading: Icon(
            t.status == 'active' ? Icons.alarm_on : Icons.alarm,
            size: 20,
            color: t.status == 'active'
                ? WhaleColors.blue
                : WhaleColors.textGrey,
          ),
          title: Text(t.title, style: TextStyle(fontSize: WD.fontBody)),
          subtitle: Text(
            '${_kindLabel(t.kind)} · ${_when(t.scheduledAt)}'
            '${t.status.isEmpty ? '' : ' · ${t.status}'}'
            '${_lastRun[t.id] == null ? '' : ' · 上次投递 ${_hm(_lastRun[t.id]!)}'}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: WD.fontAux, color: WhaleColors.textGrey),
          ),
          trailing: _busy == t.id
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextButton(
                      onPressed: () => _runNow(t),
                      child: const Text('运行一次'),
                    ),
                    IconButton(
                      tooltip: '编辑、历史、删除',
                      onPressed: () => _taskMenu(t),
                      icon: const Icon(Icons.more_vert, size: 18),
                    ),
                  ],
                ),
        );
      },
    );
  }

  Future<void> _taskMenu(_Task t) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('编辑名称与指令'),
              onTap: () => Navigator.of(ctx).pop('edit'),
            ),
            ListTile(
              leading: const Icon(Icons.history),
              title: const Text('运行历史'),
              onTap: () => Navigator.of(ctx).pop('history'),
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline),
              title: const Text('删除任务'),
              onTap: () => Navigator.of(ctx).pop('delete'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'edit') {
      await _edit(t);
    } else if (action == 'history') {
      await _history(t);
    } else if (action == 'delete') {
      await _delete(t);
    }
  }

  Future<DshConnection?> _requireConn() async {
    final conn = await _open();
    return conn;
  }

  Future<void> _edit(_Task t) async {
    final title = TextEditingController(text: t.title);
    final prompt = TextEditingController(text: t.prompt);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('编辑任务'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: title,
              decoration: const InputDecoration(labelText: '名称'),
            ),
            TextField(
              controller: prompt,
              maxLines: 4,
              decoration: const InputDecoration(labelText: '指令'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final conn = await _requireConn();
    if (conn == null) return;
    setState(() => _busy = t.id);
    try {
      await conn.call('schedule/edit', {
        'request': {
          'id': t.id,
          'action': 'update',
          'patch': {'title': title.text.trim(), 'prompt': prompt.text.trim()},
        },
      });
      if (!mounted) return;
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('保存失败：$e')));
    } finally {
      if (mounted) setState(() => _busy = '');
    }
  }

  Future<void> _delete(_Task t) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除任务'),
        content: Text('删除「${t.title}」后不会再触发，运行记录一并删除'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final conn = await _requireConn();
    if (conn == null) return;
    setState(() => _busy = t.id);
    try {
      await conn.call('schedule/edit', {
        'request': {'id': t.id, 'action': 'delete'},
      });
      if (!mounted) return;
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('删除失败：$e')));
    } finally {
      if (mounted) setState(() => _busy = '');
    }
  }

  Future<void> _history(_Task t) async {
    final conn = await _requireConn();
    if (conn == null) return;
    List<Map<String, dynamic>> rows = [];
    String err = '';
    try {
      final raw = await conn.callRaw('schedule/history', {
        'request': {'id': t.id, 'limit': 20},
      });
      final list = raw is List
          ? raw
          : (raw is Map ? (raw['items'] as List? ?? const []) : const []);
      rows = [
        for (final r in list)
          if (r is Map) Map<String, dynamic>.from(r),
      ];
    } catch (e) {
      err = '$e';
    }
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                WD.pagePadding,
                0,
                WD.pagePadding,
                WD.gap6,
              ),
              child: Text(
                '运行历史',
                style: TextStyle(
                  fontSize: WD.fontStrong,
                  fontWeight: FontWeight.w600,
                  color: WhaleColors.textPrimary,
                ),
              ),
            ),
            if (err.isNotEmpty)
              Padding(
                padding: const EdgeInsets.all(WD.pagePadding),
                child: Text(
                  '读取失败：$err',
                  style: TextStyle(
                    fontSize: WD.fontAux,
                    color: WhaleColors.textGrey,
                  ),
                ),
              )
            else if (rows.isEmpty)
              Padding(
                padding: const EdgeInsets.all(WD.pagePadding),
                child: Text(
                  '还没有运行记录',
                  style: TextStyle(
                    fontSize: WD.fontAux,
                    color: WhaleColors.textGrey,
                  ),
                ),
              )
            else
              for (final r in rows)
                ListTile(
                  dense: true,
                  leading: Icon(
                    Icons.check_circle_outline,
                    size: 18,
                    color: WhaleColors.ok,
                  ),
                  title: Text(
                    _when(
                      r['deliveredAt']?.toString() ??
                          r['scheduledAt']?.toString() ??
                          '',
                    ),
                    style: TextStyle(fontSize: WD.fontBody),
                  ),
                  subtitle: Text(
                    '会话 ${(r['targetSessionId']?.toString() ?? '').isEmpty ? '未知' : r['targetSessionId'].toString()}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: WD.fontAux,
                      color: WhaleColors.textGrey,
                    ),
                  ),
                ),
          ],
        ),
      ),
    );
  }

  String _hm(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  String _kindLabel(String kind) {
    return switch (kind) {
      'after' => '稍后一次',
      'at' => '指定时间',
      'every' => '固定间隔',
      'daily' => '每天',
      'weekly' => '每周',
      'cron' => 'Cron',
      'rrule' => '规则',
      _ => kind,
    };
  }

  String _when(String iso) {
    if (iso.isEmpty) return '时间未知';
    final t = DateTime.tryParse(iso)?.toLocal();
    if (t == null) return iso;
    final hh = t.hour.toString().padLeft(2, '0');
    final mm = t.minute.toString().padLeft(2, '0');
    return '${t.month}/${t.day} $hh:$mm';
  }
}
