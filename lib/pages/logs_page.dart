import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../container/runtime_env.dart';
import '../theme.dart';
import '../util/log_archive.dart';
import '../util/mask.dart';

/// 服务显示名：只显示装了的服务
const Map<String, String> kLogServices = {
  'dsh': 'DSH 引擎',
  'engine': 'DSH 引擎',
  'deploy': '部署',
  'qq': 'QQ 协议端',
  'astrbot': 'AstrBot',
  'llama': 'llama.cpp',
  'system': '应用与系统',
};

/// 服务排序：更基层的靠前（引擎 → 部署 → 附加服务 → 系统）
/// 只决定服务在列表里的先后，不决定可不可见：盘上有日志就列出来
const List<String> kLogServiceOrderHint = [
  'dsh',
  'engine',
  'deploy',
  'qq',
  'astrbot',
  'llama',
  'system',
];

String fmtBytes(int n) {
  if (n > 1 << 20) return '${(n / (1 << 20)).toStringAsFixed(1)} MB';
  if (n > 1 << 10) return '${(n / (1 << 10)).toStringAsFixed(0)} KB';
  return '$n B';
}

/// 操作显示名
const Map<String, String> kLogActions = {
  'start': '启动',
  'stop': '停止',
  'build': '搭建',
  'deploy': '部署',
  'install': '安装',
  'update': '更新',
  'diagnose': '诊断',
  'app': '应用',
  'other': '其他',
};

/// 日志：服务分类 → 按时间排列的条目 → 点开看完整内容
class LogsPage extends StatefulWidget {
  const LogsPage({super.key});

  @override
  State<LogsPage> createState() => _LogsPageState();
}

class _LogsPageState extends State<LogsPage> {
  bool _loading = true;
  bool _deployed = false;
  List<LogEntry> _all = const [];
  String _service = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    await LogArchive.prune();
    final list = await LogArchive.list();
    var deployed = false;
    try {
      deployed = await RuntimeEnv.instance.deployed();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _loading = false;
      _deployed = deployed;
      _all = list;
    });
    final services = _serviceList;
    if (services.isNotEmpty && !services.contains(_service)) {
      // 默认落在「真的有内容」的服务：引擎日志优先，其次系统/应用日志
      String? pick;
      for (final preferred in const ['dsh', 'engine', 'deploy', 'system']) {
        if (services.contains(preferred) &&
            _all.any((e) => e.service == preferred)) {
          pick = preferred;
          break;
        }
      }
      _service = pick ?? services.first;
      if (mounted) setState(() {});
    }
  }

  /// 只列有日志的服务：白名单只决定顺序与显示名，不决定可见性
  ///
  /// 以前是「不在白名单里就永远看不到」，服务改名（engine → dsh）时整批日志
  /// 就凭空消失了。现在盘上有日志就列出来，名字认不出就用原始 id
  List<String> get _serviceList {
    final out = <String>[];
    for (final s in kLogServiceOrderHint) {
      // 旧 engine 名和 dsh 是同一服务的前后名字：有 dsh 时不再单列旧名
      if (s == 'engine' && out.contains('dsh')) continue;
      if (s == 'dsh' || s == 'engine' || s == 'deploy') {
        if (_deployed || _all.any((e) => e.service == s)) out.add(s);
      } else if (_all.any((e) => e.service == s)) {
        out.add(s);
      }
    }
    for (final e in _all) {
      if (!out.contains(e.service)) out.add(e.service);
    }
    return out;
  }

  List<LogEntry> get _entries =>
      _all.where((e) => e.service == _service).toList();

  String _fmtTime(DateTime t) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)} '
        '${two(t.hour)}:${two(t.minute)}';
  }

  IconData _actionIcon(String a) => switch (a) {
        'start' => Icons.play_arrow_rounded,
        'stop' => Icons.stop_rounded,
        'build' => Icons.construction,
        'deploy' => Icons.cloud_download_outlined,
        'install' => Icons.add_box_outlined,
        'update' => Icons.system_update_alt,
        'diagnose' => Icons.health_and_safety_outlined,
        _ => Icons.description_outlined,
      };

  @override
  Widget build(BuildContext context) {
    final services = _serviceList;
    final entries = _entries;
    return Scaffold(
      backgroundColor: WhaleColors.bg,
      appBar: AppBar(
        title: const Text('日志', style: TextStyle(fontSize: 18)),
      ),
      body: _loading
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2)),
                  SizedBox(height: 10),
                  Text('正在读取日志…',
                      style: TextStyle(fontSize: 11, color: WhaleColors.textGrey)),
                ],
              ),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 服务分类：只列装了的，基层的靠前
                SizedBox(
                  height: 40,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    children: [
                      for (final s in services)
                        Padding(
                          padding: const EdgeInsets.only(right: 8, top: 6),
                          child: ChoiceChip(
                            label: Text(kLogServices[s] ?? s,
                                style: const TextStyle(fontSize: 12)),
                            selected: _service == s,
                            onSelected: (_) =>
                                setState(() => _service = s),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 4),
                // 按时间排列的条目：点开进下一级看全文
                Expanded(
                  child: entries.isEmpty
                      ? Center(
                          child: Text(
                            _deployed || services.isNotEmpty
                                ? '还没有「${kLogServices[_service] ?? _service}」的日志'
                                : '还没有日志',
                            style: TextStyle(
                                fontSize: 12,
                                color: WhaleColors.textGrey),
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
                          itemCount: entries.length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(height: 6),
                          itemBuilder: (context, i) {
                            final e = entries[i];
                            return Material(
                              color: WhaleColors.surface,
                              borderRadius: BorderRadius.circular(10),
                              child: ListTile(
                                dense: true,
                                shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10)),
                                leading: Icon(_actionIcon(e.action),
                                    size: 20, color: WhaleColors.blue),
                                title: Text(
                                  '${kLogActions[e.action] ?? e.action} · '
                                  '${_fmtTime(e.time)}',
                                  style: const TextStyle(fontSize: 13),
                                ),
                                subtitle: Text(fmtBytes(e.bytes),
                                    style: TextStyle(
                                        fontSize: 11,
                                        color: WhaleColors.textGrey)),
                                trailing: Icon(Icons.chevron_right,
                                    size: 18, color: WhaleColors.textGrey),
                                onTap: () => Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) => _LogDetailPage(
                                      entry: e,
                                      actionName: kLogActions[e.action] ??
                                          e.action,
                                      serviceName: kLogServices[e.service] ??
                                          e.service,
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
    );
  }
}

/// 单条日志的详情页：完整内容 + 复制/导出
class _LogDetailPage extends StatefulWidget {
  final LogEntry entry;
  final String actionName;
  final String serviceName;
  const _LogDetailPage({
    required this.entry,
    required this.actionName,
    required this.serviceName,
  });

  @override
  State<_LogDetailPage> createState() => _LogDetailPageState();
}

class _LogDetailPageState extends State<_LogDetailPage> {
  String _content = '';
  bool _loading = true;
  String _exporting = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final text =
        await LogArchive.tail(widget.entry.path, maxBytes: 300000);
    if (!mounted) return;
    setState(() {
      _content = text;
      _loading = false;
    });
  }

  void _toast(String msg) {
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(msg, style: const TextStyle(fontSize: 12)),
        duration: const Duration(milliseconds: 1600),
        behavior: SnackBarBehavior.floating,
      ));
  }

  Future<void> _copy() async {
    if (_content.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: maskSecrets(_content)));
    if (!mounted) return;
    _toast('已复制完整日志（密钥已打码）');
  }

  Future<void> _export() async {
    if (_content.isEmpty) return;
    const channel = MethodChannel('whaledock/native');
    String ext = '';
    try {
      ext = await channel.invokeMethod<String>('externalFilesDir') ?? '';
    } catch (_) {}
    if (ext.isEmpty) {
      _toast('无法获取导出目录');
      return;
    }
    setState(() => _exporting = '导出中');
    try {
      final dir = Directory('$ext/exports');
      await dir.create(recursive: true);
      final name =
          '${widget.entry.service}-${widget.entry.action}-${DateTime.now().millisecondsSinceEpoch}.log';
      final f = File('${dir.path}/$name');
      await f.writeAsString(maskSecrets(_content), flush: true);
      if (!mounted) return;
      _toast('已导出：${f.path}');
    } catch (e) {
      if (!mounted) return;
      _toast('导出失败：$e');
    } finally {
      if (mounted) setState(() => _exporting = '');
    }
  }

  String _fmtTime(DateTime t) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)} '
        '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: WhaleColors.bg,
      appBar: AppBar(
        title: Text(
          '${widget.serviceName} · ${widget.actionName}',
          style: const TextStyle(fontSize: 16),
        ),
      ),
      body: _loading
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2)),
                  SizedBox(height: 10),
                  Text('正在读取日志内容…',
                      style: TextStyle(fontSize: 11, color: WhaleColors.textGrey)),
                ],
              ),
            )
          : Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
              child: Column(
                children: [
                  Row(
                    children: [
                      Text(
                          '${widget.entry.service} · ${widget.entry.action} · '
                          '${_fmtTime(widget.entry.time)} · '
                          '${fmtBytes(widget.entry.bytes)}',
                          style: TextStyle(
                              fontSize: 11, color: WhaleColors.textGrey)),
                      const Spacer(),
                      Text(widget.entry.path.split('/').last,
                          style: TextStyle(
                              fontSize: 11, color: WhaleColors.textGrey)),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Expanded(
                    child: Container(
                      width: double.maxFinite,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0F172A),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: _content.trim().isEmpty
                          ? Center(
                              child: Text('（日志为空）',
                                  style: TextStyle(
                                      fontSize: 12,
                                      color:
                                          const Color(0xFF94A3B8)
                                              .withOpacity(0.9))),
                            )
                          : Scrollbar(
                              child: SingleChildScrollView(
                                child: SelectableText(
                                  maskSecrets(_content),
                                  style: const TextStyle(
                                    color: Color(0xFFD7E1F5),
                                    fontSize: 10,
                                    height: 1.45,
                                    fontFamily: 'monospace',
                                  ),
                                ),
                              ),
                            ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _content.isEmpty ? null : _copy,
                          icon: const Icon(Icons.copy, size: 16),
                          label: const Text('复制全部',
                              style: TextStyle(fontSize: 12)),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _content.isEmpty ? null : _export,
                          icon: Icon(
                              _exporting.isEmpty
                                  ? Icons.file_download_outlined
                                  : Icons.hourglass_empty,
                              size: 16),
                          label: Text(_exporting.isEmpty ? '导出' : '导出中',
                              style: const TextStyle(fontSize: 12)),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
    );
  }
}
