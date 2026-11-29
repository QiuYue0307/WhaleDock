import 'dart:async';

import 'package:flutter/material.dart';

import '../theme.dart';

/// 长任务进度面板：进度条 + 已用时 + 最近一行输出
///
/// 脚本输出 `PROGRESS <0-100>` 行时进度条走确定态；没有该行则走不确定态。
/// 重点是让用户看得见「在动」、知道已经等了多久，而不是干等一个转圈。
class TaskProgressPanel extends StatefulWidget {
  final ValueNotifier<String> log;

  const TaskProgressPanel({super.key, required this.log});

  @override
  State<TaskProgressPanel> createState() => _TaskProgressPanelState();
}

class _TaskProgressPanelState extends State<TaskProgressPanel> {
  Timer? _tick;
  int _secs = 0;
  double? _pct;
  String _last = '';

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _secs++);
    });
    widget.log.addListener(_onData);
    _onData();
  }

  void _onData() {
    double? pct;
    var last = '';
    for (final line in widget.log.value.split('\n')) {
      final t = line.trim();
      if (t.isEmpty) continue;
      final m = RegExp(r'^PROGRESS\s+(\d{1,3})').firstMatch(t);
      if (m != null) {
        pct = int.parse(m.group(1)!).clamp(0, 100) / 100.0;
        continue;
      }
      last = t;
    }
    if (mounted) {
      setState(() {
        _pct = pct;
        _last = last;
      });
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    widget.log.removeListener(_onData);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pct = _pct;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: pct,
            minHeight: 5,
            backgroundColor: WhaleColors.blue.withOpacity(0.12),
            color: WhaleColors.blue,
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Text(
              pct == null ? '正在执行' : '${(pct * 100).round()}%',
              style: TextStyle(fontSize: 11, color: WhaleColors.textGrey),
            ),
            const Spacer(),
            Text('已用 ${_secs ~/ 60}:${(_secs % 60).toString().padLeft(2, '0')}',
                style: TextStyle(fontSize: 11, color: WhaleColors.textGrey)),
          ],
        ),
        if (_last.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(_last,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 10.5, color: WhaleColors.textGrey)),
        ],
      ],
    );
  }
}
