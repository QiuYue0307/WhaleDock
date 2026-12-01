import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../container/container_runner.dart';
import '../container/engine_daemon.dart';
import '../container/engine_service.dart';
import '../container/runtime_env.dart';
import '../theme.dart';
import 'logs_page.dart';

/// 诊断：执行容器内的 diagnose.sh，只给「能不能干活」的结论
///
/// 这里只保留检查项：端口只报被占用的、空闲端口不再逐条列出；
/// 日志导出/追踪/清理等按钮都归到「日志」与「存储」页——那里才是它们该在的地方。
/// 引擎日志不再单独占一个入口，从本页右上角进入「日志」页即可。
class DiagnosePage extends StatefulWidget {
  const DiagnosePage({super.key});

  @override
  State<DiagnosePage> createState() => _DiagnosePageState();
}

class _DiagItem {
  final String status;
  final String label;
  final String detail;
  _DiagItem(this.status, this.label, this.detail);
}

class _DiagnosePageState extends State<DiagnosePage> {
  bool _loading = true;
  List<_DiagItem> _items = [];
  String _err = '';

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    setState(() {
      _loading = true;
      _err = '';
    });
    final r = await ContainerRunner.instance.run(
      'cd \$FILES_DIR/app-runtime && WHALEDOCK_SKIP_NET=0 bash diagnose.sh',
      timeout: const Duration(minutes: 2),
    );
    final items = <_DiagItem>[];
    for (final line in r.output.split('\n')) {
      if (!line.startsWith('CHECK ')) continue;
      final kv = <String, String>{};
      for (final m in RegExp(r'(\w+)=(\S+)').allMatches(line)) {
        kv[m.group(1)!] = m.group(2)!;
      }
      final detail = RegExp(r'detail=(.*)$').firstMatch(line)?.group(1) ?? '';
      items.add(_DiagItem(kv['status'] ?? 'warn', kv['label'] ?? '', detail));
    }
    // 引擎运行方式与上次启动耗时：脚本里拿不到，由应用侧补两条
    try {
      final state = (await RuntimeEnv.instance.marker('dsh_state')).trim();
      items.insert(
        0,
        _DiagItem(
          state == 'running' ? 'ok' : 'warn',
          '引擎运行方式',
          '${EngineDaemon.enabled ? '前台服务（可跨界面重连）' : '应用子进程'}'
              ' · 状态 ${state.isEmpty ? '未知' : state}',
        ),
      );
      items.insert(
        1,
        _DiagItem(
          EngineService.lastStartMs > 0 ? 'ok' : 'warn',
          '上次启动耗时',
          EngineService.lastStartMs > 0
              ? '${EngineService.lastStartMs} ms'
              : '本次运行尚未启动过引擎',
        ),
      );
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _loading = false;
      _items = items;
      _err = items.isEmpty ? r.output.trim() : '';
    });
  }

  Widget _row(_DiagItem it) {
    final color = it.status == 'ok'
        ? WhaleColors.ok
        : (it.status == 'fail' ? WhaleColors.danger : WhaleColors.warn);
    final icon = it.status == 'ok'
        ? Icons.check_circle_outline
        : (it.status == 'fail' ? Icons.error_outline : Icons.warning_amber);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(it.label, style: const TextStyle(fontSize: 14)),
                if (it.detail.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    it.detail,
                    style: TextStyle(fontSize: 11, color: WhaleColors.textGrey),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final okN = _items.where((e) => e.status == 'ok').length;
    final warnN = _items.where((e) => e.status == 'warn').length;
    final failN = _items.where((e) => e.status == 'fail').length;

    return Scaffold(
      backgroundColor: WhaleColors.bg,
      appBar: AppBar(
        title: const Text('诊断', style: TextStyle(fontSize: 18)),
        actions: [
          // 引擎日志的完整入口：诊断页给结论，原始输出在日志页
          IconButton(
            tooltip: '引擎日志',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const LogsPage()),
            ),
            icon: const Icon(Icons.description_outlined, size: 20),
          ),
          // 体检结果会随环境变化：修完配置不必退出重进
          IconButton(
            tooltip: '复制体检结果',
            onPressed: _items.isEmpty
                ? null
                : () async {
                    final b = StringBuffer();
                    for (final it in _items) {
                      b.writeln('[${it.status}] ${it.label}: ${it.detail}');
                    }
                    await Clipboard.setData(ClipboardData(text: b.toString()));
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('体检结果已复制')),
                    );
                  },
            icon: const Icon(Icons.copy_all_outlined, size: 20),
          ),
          IconButton(
            tooltip: '重新体检',
            onPressed: _loading ? null : _run,
            icon: const Icon(Icons.refresh, size: 20),
          ),
        ],
      ),
      body: _loading
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2.2),
                  ),
                  SizedBox(height: 10),
                  Text(
                    '正在体检…',
                    style: TextStyle(fontSize: 11, color: WhaleColors.textGrey),
                  ),
                ],
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  '检查引擎、运行环境与权限，结论是「能不能干活」。'
                  '有异常时先看这里，再点右上角进日志看原始输出。',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.6,
                    color: WhaleColors.textGrey,
                  ),
                ),
                const SizedBox(height: 12),
                if (_items.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Material(
                      color: WhaleColors.surface,
                      borderRadius: BorderRadius.circular(12),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        child: Row(
                          children: [
                            Text(
                              '正常 $okN',
                              style: TextStyle(
                                fontSize: 13,
                                color: WhaleColors.ok,
                              ),
                            ),
                            const SizedBox(width: 14),
                            Text(
                              '注意 $warnN',
                              style: TextStyle(
                                fontSize: 13,
                                color: WhaleColors.warn,
                              ),
                            ),
                            const SizedBox(width: 14),
                            Text(
                              '异常 $failN',
                              style: TextStyle(
                                fontSize: 13,
                                color: WhaleColors.danger,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                if (_err.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: WhaleColors.surface,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: SelectableText(
                      _err,
                      style: const TextStyle(
                        fontSize: 12,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ),
                if (_items.isNotEmpty)
                  Material(
                    color: WhaleColors.surface,
                    borderRadius: BorderRadius.circular(12),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      children: [
                        for (var i = 0; i < _items.length; i++) ...[
                          _row(_items[i]),
                          if (i != _items.length - 1)
                            const Divider(height: 1, indent: 52, endIndent: 12),
                        ],
                      ],
                    ),
                  ),
              ],
            ),
    );
  }
}
