import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../runner.dart';
import '../theme.dart';
import '../util/error_hints.dart';
import '../util/mask.dart';

/// 任务进行中的对话框：进度条、实时输出、耗时与停止入口
///
/// 输出不截断，始终追加并自动滚动到底部，避免新输出把旧内容顶掉。
class TaskProgressDialog extends StatefulWidget {
  final String title;
  final String step;
  final ValueListenable<String>? logListenable;
  final VoidCallback? onCancel;

  const TaskProgressDialog({
    super.key,
    required this.title,
    this.step = '',
    this.logListenable,
    this.onCancel,
  });

  /// 显示进度框并返回其路由
  ///
  /// 返回路由而不是 void：任务结束时只能精确关闭自己开的那一个，否则并发路径会
  /// 盲 pop 掉栈顶的其它弹窗（曾表现为部署结果框被秒关）
  static Route<void> show(
    BuildContext context, {
    required String title,
    ValueListenable<String>? logListenable,
    VoidCallback? onCancel,
  }) {
    final route = DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => TaskProgressDialog(
        title: title,
        logListenable: logListenable,
        onCancel: onCancel,
      ),
    );
    Navigator.of(context, rootNavigator: true).push(route);
    return route;
  }

  @override
  State<TaskProgressDialog> createState() => _TaskProgressDialogState();
}

class _TaskProgressDialogState extends State<TaskProgressDialog> {
  final _scroll = ScrollController();
  final _start = DateTime.now();
  Timer? _ticker;
  bool _cancelled = false;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  String get _elapsed {
    final s = DateTime.now().difference(_start).inSeconds;
    if (s < 60) return '$s 秒';
    return '${s ~/ 60} 分 ${s % 60} 秒';
  }

  void _scrollToBottom() {
    if (!_scroll.hasClients) return;
    _scroll.animateTo(
      _scroll.position.maxScrollExtent,
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    final log = widget.logListenable;
    return AlertDialog(
      title: Row(
        children: [
          Expanded(child: Text(widget.title)),
          Text(_elapsed,
              style: TextStyle(
                  fontSize: 12, color: WhaleColors.textGrey)),
        ],
      ),
      content: SizedBox(
        width: double.maxFinite,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const LinearProgressIndicator(minHeight: 4),
            const SizedBox(height: 12),
            if (log == null)
              Text(widget.step.isEmpty ? '正在执行…' : widget.step,
                  style: TextStyle(
                      fontSize: 12, color: WhaleColors.textGrey))
            else
              SizedBox(
                height: 220,
                child: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0F172A),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: ValueListenableBuilder<String>(
                    valueListenable: log,
                    builder: (context, value, _) {
                      // 追加式滚动：保留全部内容，仅把视图滚到底部
                      WidgetsBinding.instance.addPostFrameCallback(
                          (_) => _scrollToBottom());
                      final text = value.trimRight();
                      return Scrollbar(
                        controller: _scroll,
                        thumbVisibility: true,
                        child: SingleChildScrollView(
                          controller: _scroll,
                          child: SelectableText(
                            text.isEmpty ? '正在执行…' : text,
                            style: const TextStyle(
                              fontSize: 11,
                              fontFamily: 'monospace',
                              height: 1.45,
                              color: Color(0xFFE2E8F0),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            if (_cancelled) ...[
              const SizedBox(height: 10),
              Text('正在停止任务…',
                  style: TextStyle(fontSize: 12, color: WhaleColors.danger)),
            ],
          ],
        ),
      ),
      actions: [
        if (log != null)
          TextButton.icon(
            onPressed: () {
              final text = log.value;
              if (text.isEmpty) return;
              Clipboard.setData(ClipboardData(text: maskSecrets(text)));
              ScaffoldMessenger.of(context)
                ..removeCurrentSnackBar()
                ..showSnackBar(const SnackBar(
                  content: Text('已复制任务输出'),
                  duration: Duration(milliseconds: 1200),
                  behavior: SnackBarBehavior.floating,
                ));
            },
            icon: const Icon(Icons.copy, size: 16),
            label: const Text('复制日志'),
          ),
        if (widget.onCancel != null)
          TextButton(
            onPressed: _cancelled
                ? null
                : () {
                    setState(() => _cancelled = true);
                    widget.onCancel!.call();
                  },
            child: Text(_cancelled ? '停止中…' : '停止',
                style: TextStyle(color: WhaleColors.danger)),
          ),
      ],
    );
  }
}

class TaskResultDialog extends StatelessWidget {
  final TaskResult result;
  final VoidCallback? onRetry;
  const TaskResultDialog({super.key, required this.result, this.onRetry});

  static Future<void> show(BuildContext context, TaskResult r,
      {VoidCallback? onRetry}) {
    return showDialog<void>(
      context: context,
      // 结果框只能由按钮关闭：任务结束时被误 pop 过的经历说明误触代价很高
      barrierDismissible: false,
      builder: (_) => TaskResultDialog(result: r, onRetry: onRetry),
    );
  }

  /// 首因提示：只在能翻译成人话时出现
  Widget _hint(String log) {
    final h = humanHint(log);
    if (h.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.lightbulb_outline,
              size: 14, color: WhaleColors.warn),
          const SizedBox(width: 6),
          Expanded(
            child: Text(h,
                style: TextStyle(
                    fontSize: 12, color: WhaleColors.warn, height: 1.4)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ok = result.ok;
    final hasLog = result.log.trim().isNotEmpty;
    return AlertDialog(
      title: Row(
        children: [
          Icon(ok ? Icons.check_circle : Icons.error,
              color: ok ? WhaleColors.ok : WhaleColors.danger),
          const SizedBox(width: 8),
          Expanded(child: Text(result.title)),
        ],
      ),
      // 固定尺寸：内容不随文字长短变化，避免弹窗忽大忽小
      content: SizedBox(
        width: 340,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(result.message,
                style: TextStyle(fontSize: 13, color: WhaleColors.textGrey)),
            if (!ok) _hint(result.log),
            if (!ok && hasLog) ...[
              const SizedBox(height: 12),
              Container(
                height: 220,
                decoration: BoxDecoration(
                  color: const Color(0xFF0F172A),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Scrollbar(
                  thumbVisibility: true,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(10),
                    child: SelectableText(
                      result.log,
                      style: const TextStyle(
                        color: Color(0xFFD7E1F5),
                        fontSize: 11,
                        height: 1.5,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ),
                ),
              ),
            ],
            if (ok && hasLog)
              Padding(
                padding: EdgeInsets.only(top: 10),
                child: Text('如需核对执行过程，可复制日志查看',
                    style: TextStyle(fontSize: 11, color: WhaleColors.textGrey)),
              ),
          ],
        ),
      ),
      actions: [
        // 成功也给复制入口：判断可能出错时，日志是唯一能核对执行过程的依据
        if (hasLog)
          TextButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: maskSecrets(result.log)));
              if (!context.mounted) return;
              ScaffoldMessenger.of(context)
                ..removeCurrentSnackBar()
                ..showSnackBar(const SnackBar(
                  content: Text('日志已复制'),
                  duration: Duration(milliseconds: 1600),
                  behavior: SnackBarBehavior.floating,
                ));
            },
            icon: const Icon(Icons.copy, size: 18),
            label: const Text('复制日志'),
          ),
        if (!ok && onRetry != null)
          TextButton(onPressed: onRetry, child: const Text('重试')),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('确定'),
        ),
      ],
    );
  }
}
