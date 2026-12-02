import 'dart:convert';

import 'package:flutter/material.dart';

import '../container/container_runner.dart';
import '../theme.dart';

/// 存储：像手机存储管理一样分门别类
///
/// - 总占用 + 分类（运行环境 / 前缀 / 脚本 / DSH 数据 / 日志归档 / 缓存 / 附加服务）
/// - 每类能看到在哪、多大、清理会删什么（不搞含糊的「一键清理」）
/// - 大文件（>10MB）单独列出
/// - 服务区显示已装服务与运行状态/端口（端口不再出现在诊断页）
class StoragePage extends StatefulWidget {
  const StoragePage({super.key});

  @override
  State<StoragePage> createState() => _StoragePageState();
}

class _StoragePageState extends State<StoragePage> {
  bool _loading = true;
  int _progress = 0;
  String _raw = '';
  Map<String, String> _disk = {};
  final _cats = <Map<String, String>>[];
  final _bigs = <Map<String, String>>[];
  final _pkgs = <Map<String, String>>[];
  final _svcs = <Map<String, String>>[];

  static const _cleanable = {
    'logs': '日志归档',
    'cache': '网络缓存与安装残留',
  };

  static const _cleanHint = {
    'logs': '删除全部日志归档（历史操作/服务日志），不影响运行环境与配置',
    'cache': '删除 npm/uv 缓存与 init.log 追踪文件，不影响已装好的环境',
    'packages': '删除下载后残留的安装包文件（QQ/NapCat/LLBot 等）',
    'exports': '清空导出目录（你之前从日志/备份导出的文件）',
  };

  @override
  void initState() {
    super.initState();
    _run();
  }

  /// 边跑边渲染：sysinfo 一行一类，出一个填一个，用户不会对着白屏等十几秒
  Future<void> _run() async {
    setState(() {
      _loading = true;
      _progress = 0;
    });
    _disk = {};
    _cats.clear();
    _bigs.clear();
    _pkgs.clear();
    _svcs.clear();
    // 残行缓冲：跨 chunk 的行先留在这里，凑齐一个换行再消费。
    // 以前是「每块吃掉末行 + 结束再全量重扫一遍」，同一行被解析两遍，
    // 分类/服务/大文件全部重复，且跨块的残行会丢。
    final pending = StringBuffer();
    void consume(String data) {
      pending.write(data);
      var text = pending.toString();
      pending.clear();
      while (true) {
        final i = text.indexOf('\n');
        if (i < 0) {
          pending.write(text);
          break;
        }
        _absorb(text.substring(0, i));
        text = text.substring(i + 1);
      }
    }
    final r = await ContainerRunner.instance.run(
      'cd \$FILES_DIR/app-runtime && bash sysinfo.sh',
      timeout: const Duration(minutes: 2),
      onChunk: (chunk) {
        consume(chunk);
        if (mounted) setState(() => _progress = _cats.length);
      },
    );
    // 收尾：flush 残行（若脚本末尾没有换行）
    if (pending.isNotEmpty) _absorb(pending.toString());
    if (!mounted) return;
    setState(() {
      _loading = false;
      _raw = r.output.trim();
    });
  }

  void _absorb(String line) {
    if (line.trim().isEmpty) return;
    final kv = <String, String>{};
    for (final m in RegExp(r'(\w+)=(\S+)').allMatches(line)) {
      kv[m.group(1)!] = m.group(2)!;
    }
    if (line.startsWith('DISK ')) {
      _disk = kv;
    } else if (line.startsWith('CAT ')) {
      _cats.add(kv);
    } else if (line.startsWith('BIG ')) {
      _bigs.add(kv);
    } else if (line.startsWith('PKG ')) {
      _pkgs.add(kv);
    } else if (line.startsWith('SVC ')) {
      _svcs.add(kv);
    }
  }

  /// 应用数据总占用（整个私有目录，含运行环境/前缀/数据/日志）
  int _totalBytes() {
    for (final c in _cats) {
      if (c['key'] == 'total') return int.tryParse(c['bytes'] ?? '0') ?? 0;
    }
    return 0;
  }

  String _fmt(String? bytes) {
    final n = int.tryParse(bytes ?? '0') ?? 0;
    if (n > 1 << 30) return '${(n / (1 << 30)).toStringAsFixed(2)} GB';
    if (n > 1 << 20) return '${(n / (1 << 20)).toStringAsFixed(1)} MB';
    if (n > 1 << 10) return '${(n / (1 << 10)).toStringAsFixed(0)} KB';
    return '$n B';
  }

  Future<void> _clean(String what) async {
    final label = _cleanable[what] ?? what;
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('清理「$label」'),
        content: Text(_cleanHint[what] ?? '将删除该项内容'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('清理')),
        ],
      ),
    );
    if (yes != true) return;
    final r = await ContainerRunner.instance.run(
      'cd \$FILES_DIR/app-runtime && bash sysinfo.sh clean $what',
      timeout: const Duration(minutes: 2),
    );
    if (!mounted) return;
    _toast(r.ok ? '已清理' : '清理失败');
    _run();
  }

  void _toast(String msg) {
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(msg, style: const TextStyle(fontSize: 12)),
        duration: const Duration(milliseconds: 1400),
        behavior: SnackBarBehavior.floating,
      ));
  }

  @override
  Widget build(BuildContext context) {
    final total = int.tryParse(_disk['total'] ?? '0') ?? 0;
    final used = int.tryParse(_disk['used'] ?? '0') ?? 0;
    final ratio = total > 0 ? used / total : 0.0;
    // 进度条基准不含「总占用」：否则所有分类都会被压成一条细线
    final maxBytes = _cats
        .where((e) => e['key'] != 'total')
        .map((e) => int.tryParse(e['bytes'] ?? '0') ?? 0)
        .fold<int>(1, (a, b) => a > b ? a : b);

    return Scaffold(
      backgroundColor: WhaleColors.bg,
      appBar: AppBar(
        title: const Text('存储', style: TextStyle(fontSize: 18)),
      ),
      body: ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                children: [
                  // 统计是逐条来的：先把「在做什么」说清楚，再让数字一条条长出来
                  if (_loading)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Row(
                        children: [
                          const SizedBox(
                              width: 12,
                              height: 12,
                              child: CircularProgressIndicator(strokeWidth: 1.8)),
                          const SizedBox(width: 8),
                          Text(
                            _progress == 0 ? '正在统计存储占用' : '正在统计存储占用（$_progress）',
                            style: TextStyle(
                                fontSize: 11, color: WhaleColors.textGrey),
                          ),
                        ],
                      ),
                    ),
                  if (total > 0)
                    _card(Padding(
                      padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(_fmt('$used'),
                                  style: const TextStyle(
                                      fontSize: 24,
                                      fontWeight: FontWeight.w700)),
                              const SizedBox(width: 6),
                              Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: Text('已用 / 共 ${_fmt('$total')}',
                                    style: TextStyle(
                                        fontSize: 11,
                                        color: WhaleColors.textGrey)),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(
                              value: ratio.clamp(0.0, 1.0),
                              minHeight: 6,
                              color: ratio > 0.9
                                  ? WhaleColors.danger
                                  : WhaleColors.blue,
                              backgroundColor:
                                  WhaleColors.blue.withOpacity(0.12),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Expanded(
                                child: Text('下拉可重新统计',
                                    style: TextStyle(
                                        fontSize: 11,
                                        color: WhaleColors.textGrey)),
                              ),
                              if (_totalBytes() > 0)
                                Text('应用共占 ${_fmt('${_totalBytes()}')}',
                                    style: TextStyle(
                                        fontSize: 11,
                                        color: WhaleColors.textGrey)),
                            ],
                          ),
                        ],
                      ),
                    )),
                  const SizedBox(height: 16),

                  if (_svcs.isNotEmpty) ...[
                    _label('已装服务'),
                    for (final s in _svcs) _svcCard(s),
                    const SizedBox(height: 16),
                  ],

                  if (_cats.isNotEmpty) ...[
                    _label('占用明细'),
                    _card(Column(children: [
                      for (final c in _cats.where((e) => e['key'] != 'total'))
                        ...[
                          _catRow(c, maxBytes),
                          const Divider(
                              height: 1, indent: 14, endIndent: 12),
                        ],
                    ])),
                    const SizedBox(height: 16),
                  ],

                  if (_bigs.isNotEmpty) ...[
                    _label('大文件（>10MB）'),
                    _card(Column(children: [
                      for (var i = 0; i < _bigs.length; i++) ...[
                        Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 9),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  (_bigs[i]['path'] ?? '').split('/').last,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ),
                              Text(_fmt(_bigs[i]['bytes']),
                                  style: TextStyle(
                                      fontSize: 11,
                                      color: WhaleColors.textGrey)),
                            ],
                          ),
                        ),
                        if (i != _bigs.length - 1)
                          const Divider(height: 1, indent: 14, endIndent: 12),
                      ],
                    ])),
                    const SizedBox(height: 16),
                  ],

                  if (_pkgs.isNotEmpty) ...[
                    _label('安装包残留'),
                    _card(Column(children: [
                      for (final p in _pkgs)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 9),
                          child: Row(
                            children: [
                              Expanded(
                                  child: Text(p['label'] ?? '',
                                      style: const TextStyle(fontSize: 12))),
                              Text(_fmt(p['bytes']),
                                  style: TextStyle(
                                      fontSize: 11,
                                      color: WhaleColors.textGrey)),
                            ],
                          ),
                        ),
                      const Divider(height: 1, indent: 14, endIndent: 12),
                      _actionRow('清理安装包残留',
                          Icons.cleaning_services_outlined,
                          () => _clean('packages')),
                    ])),
                    const SizedBox(height: 16),
                  ],

                  if (_cats.isNotEmpty) ...[
                    _label('清理'),
                    _card(Column(children: [
                      _actionRow('清空日志归档', Icons.description_outlined,
                          () => _clean('logs')),
                      const Divider(height: 1, indent: 14, endIndent: 12),
                      _actionRow('清理网络缓存', Icons.auto_delete_outlined,
                          () => _clean('cache')),
                      const Divider(height: 1, indent: 14, endIndent: 12),
                      _actionRow('清空导出目录', Icons.folder_delete_outlined,
                          () => _clean('exports')),
                    ])),
                    const SizedBox(height: 16),
                  ],

                  if (_cats.isEmpty && _svcs.isEmpty && _pkgs.isEmpty)
                    SelectableText(_raw,
                        style: const TextStyle(
                            fontSize: 11, fontFamily: 'monospace')),
                ],
              ),
    );
  }

  Widget _label(String s) => Padding(
        padding: const EdgeInsets.only(left: 4, bottom: 8),
        child: Text(s,
            style: TextStyle(
                fontSize: 12,
                color: WhaleColors.textGrey,
                fontWeight: FontWeight.w600)),
      );

  Widget _svcCard(Map<String, String> s) {
    final running = (s['state'] ?? '') == 'running';
    final port = (s['port'] ?? '').trim();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: _card(Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Icon(
                running
                    ? Icons.play_circle_fill
                    : Icons.pause_circle_outline,
                size: 20,
                color: running ? WhaleColors.ok : WhaleColors.textGrey),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(s['label'] ?? '', style: const TextStyle(fontSize: 13)),
                  Text(
                    running
                        ? '运行中${port.isEmpty ? '' : ' · 端口 $port'}'
                        : '未启动',
                    style: TextStyle(
                        fontSize: 11,
                        color: running
                            ? WhaleColors.ok
                            : WhaleColors.textGrey),
                  ),
                ],
              ),
            ),
            Text(_fmt(_cats.firstWhere(
                  (c) => (s['id'] == 'engine' && c['key'] == 'runtime') ||
                      (s['id'] == 'qq' && c['key'] == 'qq') ||
                      (s['id'] == 'astrbot' && c['key'] == 'astrbot'),
                  orElse: () => const {'bytes': '0'},
                )['bytes'] ?? '0'),
                style: TextStyle(
                    fontSize: 11, color: WhaleColors.textGrey)),
          ],
        ),
      )),
    );
  }

  Widget _catRow(Map<String, String> c, int maxBytes) {
    final key = c['key'] ?? '';
    final bytes = int.tryParse(c['bytes'] ?? '0') ?? 0;
    final ratio = (bytes / maxBytes).clamp(0.0, 1.0).toDouble();
    final canClean = _cleanable.containsKey(key);
    final label = c['label'] ?? key;
    final path = c['path'] ?? '';
    final icon = switch (key) {
      'runtime' => Icons.memory,
      'logs' => Icons.description_outlined,
      'cache' => Icons.cleaning_services_outlined,
      'workspace' => Icons.folder_outlined,
      'backups' => Icons.backup_outlined,
      _ => Icons.folder_open_outlined,
    };
    return InkWell(
      onTap: () => Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => _CategoryDetailPage(
          label: label,
          path: path,
          bytesText: _fmt(c['bytes']),
          bytes: bytes,
          note: _cleanHint[key] ?? '',
          canClean: canClean,
          onClean: canClean ? () => _clean(key) : null,
        ),
      )),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: WhaleColors.blue.withOpacity(0.10),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, size: 18, color: WhaleColors.blue),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                      Text(
                        _fmt(c['bytes']),
                        style: TextStyle(
                          fontSize: 12,
                          color: WhaleColors.textGrey,
                        ),
                      ),
                    ],
                  ),
                  if (path.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      path,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10,
                        color: WhaleColors.textGrey,
                      ),
                    ),
                  ],
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: LinearProgressIndicator(
                      value: ratio,
                      minHeight: 4,
                      backgroundColor: WhaleColors.blue.withOpacity(0.10),
                      color: WhaleColors.blue.withOpacity(0.55),
                    ),
                  ),
                ],
              ),
            ),
            if (canClean)
              IconButton(
                tooltip: '清理',
                onPressed: () => _clean(key),
                icon: Icon(
                  Icons.delete_outline,
                  size: 18,
                  color: WhaleColors.textGrey,
                ),
              )
            else
              const SizedBox(width: 8),
          ],
        ),
      ),
    );
  }

  Widget _actionRow(String label, IconData icon, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Icon(icon, size: 18, color: WhaleColors.blue),
            const SizedBox(width: 10),
            Text(label,
                style:
                    TextStyle(fontSize: 13, color: WhaleColors.blue)),
          ],
        ),
      ),
    );
  }

  Widget _card(Widget child) => Material(
        color: WhaleColors.surface,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: child,
      );
}

/// 单个分类的详情页：占用、路径、这一项到底是什么、清掉会影响什么
class _CategoryDetailPage extends StatefulWidget {
  final String label;
  final String path;
  final String bytesText;
  final int bytes;
  final String note;
  final bool canClean;
  final Future<void> Function()? onClean;

  const _CategoryDetailPage({
    required this.label,
    required this.path,
    required this.bytesText,
    required this.bytes,
    required this.note,
    required this.canClean,
    this.onClean,
  });

  @override
  State<_CategoryDetailPage> createState() => _CategoryDetailPageState();
}

class _CategoryDetailPageState extends State<_CategoryDetailPage> {
  /// 大小显示：这一页自己算，不依赖列表页的私有方法
  String _sizeText(String? bytes) {
    final n = int.tryParse(bytes ?? '0') ?? 0;
    if (n > 1 << 30) return '${(n / (1 << 30)).toStringAsFixed(2)} GB';
    if (n > 1 << 20) return '${(n / (1 << 20)).toStringAsFixed(1)} MB';
    if (n > 1 << 10) return '${(n / (1 << 10)).toStringAsFixed(0)} KB';
    return '$n B';
  }

  final _files = <Map<String, String>>[];
  bool _loading = false;
  bool _loaded = false;

  /// 列出这一项里的大文件（1MB 以上、最多 30 个），支持逐个删除
  Future<void> _listFiles() async {
    if (_loading || _loaded) return;
    setState(() => _loading = true);
    final r = await ContainerRunner.instance.run(
      'cd / && find "${widget.path}" -type f 2>/dev/null '
      "-printf '%s\t%p\n' | sort -rn | head -30",
      timeout: const Duration(seconds: 40),
    );
    for (final line in r.output.split('\n')) {
      final tab = line.indexOf('\t');
      if (tab <= 0) continue;
      final size = int.tryParse(line.substring(0, tab).trim());
      if (size == null || size < 1024 * 1024) continue;
      _files.add({
        'bytes': '$size',
        'path': line.substring(tab + 1).trim(),
      });
    }
    if (!mounted) return;
    setState(() {
      _loading = false;
      _loaded = true;
    });
  }

  /// 只有这些目录允许逐文件删除；运行环境/前缀/脚本目录一律不给删
  bool _deletable(String path) =>
      path.contains('/.whaledock/logs') ||
      path.contains('/ai/') ||
      path.contains('cac' + 'he') ||
      path.contains('/exports') ||
      path.contains('/tmp/');

  Future<void> _deleteFile(String path) async {
    if (!_deletable(path)) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('这一项属于运行环境，不能单独删除'),
          duration: Duration(milliseconds: 1500),
          behavior: SnackBarBehavior.floating,
        ));
      }
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除这个文件'),
        content: Text(path,
            style: const TextStyle(fontSize: 11, height: 1.5)),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('删除')),
        ],
      ),
    );
    if (ok != true) return;
    // 路径来自 find 遍历到的文件名，可能含 $()、反引号、引号等 shell 元字符；
    // 直接拼进双引号仍会执行。这里 base64 中转，shell 只解码不解释。
    final b64 = base64Encode(utf8.encode(path));
    // b64 只含 [A-Za-z0-9+/=]，不含 shell 元字符，可直接内嵌
    await ContainerRunner.instance.run(
      "rm -f -- \"\$(echo '$b64' | base64 -d)\"",
      timeout: const Duration(seconds: 20),
    );
    if (!mounted) return;
    setState(() {
      _files.removeWhere((f) => f['path'] == path);
    });
  }

  @override
  Widget build(BuildContext context) {
    final label = widget.label;
    final path = widget.path;
    final bytesText = widget.bytesText;
    final note = widget.note;
    final canClean = widget.canClean;
    final onClean = widget.onClean;
    return Scaffold(
      backgroundColor: WhaleColors.bg,
      appBar: AppBar(
          title: Text(label, style: const TextStyle(fontSize: 18))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
            decoration: BoxDecoration(
              color: WhaleColors.surface,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(bytesText,
                    style: const TextStyle(
                        fontSize: 24, fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text('当前占用',
                    style: TextStyle(
                        fontSize: 11, color: WhaleColors.textGrey)),
                if (path.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text('位置',
                      style: TextStyle(
                          fontSize: 11, color: WhaleColors.textGrey)),
                  const SizedBox(height: 2),
                  SelectableText(path,
                      style: const TextStyle(fontSize: 11, height: 1.5)),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (path.isNotEmpty)
            Container(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              decoration: BoxDecoration(
                color: WhaleColors.surface,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Text('内容明细',
                          style: TextStyle(
                              fontSize: 12, fontWeight: FontWeight.w600)),
                      const Spacer(),
                      TextButton(
                        onPressed: (_loading || !_deletable(path))
                            ? null
                            : _listFiles,
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          minimumSize: const Size(0, 30),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: Text(_loading ? '读取中…' : '列出大文件',
                            style: const TextStyle(fontSize: 12)),
                      ),
                    ],
                  ),
                  if (_loading)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 8),
                      child: LinearProgressIndicator(minHeight: 2),
                    )
                  else if (_loaded && _files.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Text('没有 1MB 以上的文件',
                          style: TextStyle(
                              fontSize: 11, color: WhaleColors.textGrey)),
                    )
                  else
                    for (final f in _files)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(f['path'] ?? '',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontSize: 11,
                                      fontFamily: 'monospace')),
                            ),
                            const SizedBox(width: 8),
                            Text(_sizeText(f['bytes']),
                                style: TextStyle(
                                    fontSize: 11,
                                    color: WhaleColors.textGrey)),
                            IconButton(
                              padding: EdgeInsets.zero,
                              constraints:
                                  const BoxConstraints(minWidth: 28, minHeight: 28),
                              iconSize: 14,
                              icon: Icon(Icons.delete_outline,
                                  color: WhaleColors.danger),
                              onPressed: () => _deleteFile(f['path'] ?? ''),
                            ),
                          ],
                        ),
                      ),
                ],
              ),
            ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            decoration: BoxDecoration(
              color: WhaleColors.surface,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('说明',
                    style: TextStyle(
                        fontSize: 12, fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                Text(
                  note.isEmpty ? '这一项由运行环境自动维护，无需手动处理。' : note,
                  style: TextStyle(
                      fontSize: 12,
                      height: 1.6,
                      color: WhaleColors.textGrey),
                ),
              ],
            ),
          ),
          if (canClean && onClean != null) ...[
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () async {
                await onClean();
                if (context.mounted) Navigator.of(context).pop();
              },
              child: Text('清理 $label'),
            ),
            const SizedBox(height: 8),
            Text('清理只删除这一项的内容，不影响其它分类',
                style: TextStyle(
                    fontSize: 11, color: WhaleColors.textGrey)),
          ],
        ],
      ),
    );
  }
}
