import 'dart:async';

import 'package:flutter/material.dart';

import '../chat/dsh_connection.dart';
import '../service/manager.dart';
import '../store.dart';
import '../theme.dart';
import '../theme/tokens.dart';

/// 后台任务：当前会话里引擎挂起的任务，可查看状态并停止
///
/// DSH 的后台任务按会话可见性划分；这里跟着「最近打开的会话」走，
/// 任务列表直接订阅 job/list，不用轮询。
class JobsPage extends StatefulWidget {
  const JobsPage({super.key});

  @override
  State<JobsPage> createState() => _JobsPageState();
}

class _JobRow {
  final String id;
  final String kind;
  final String label;
  final String status;

  const _JobRow({
    required this.id,
    required this.kind,
    required this.label,
    required this.status,
  });

  bool get running => status == 'running' || status == 'stopping';
}

class _JobsPageState extends State<JobsPage> {
  DshConnection? _conn;
  StreamSubscription<Map<String, dynamic>>? _sub;
  final List<_JobRow> _jobs = [];
  String _error = '';
  bool _loading = true;
  String _sessionId = '';

  @override
  void initState() {
    super.initState();
    _open();
  }

  @override
  void dispose() {
    _sub?.cancel();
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
    try {
      final url = ServiceManager.instance.urlOf('dsh');
      if (url.isEmpty) {
        setState(() {
          _loading = false;
          _error = '引擎未运行';
        });
        return;
      }
      final conn = _conn ??= await DshConnection.open(url);
      await _sub?.cancel();
      _sub = conn
          .stream('job/list', {
            'request': {'sessionId': _sessionId},
          })
          .listen(
            _onFrame,
            onError: (Object e) {
              if (!mounted) return;
              setState(() {
                _loading = false;
                _error = '读取失败：$e';
              });
            },
          );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '读取失败：$e';
      });
    }
  }

  void _onFrame(Map<String, dynamic> frame) {
    final type = frame['type']?.toString() ?? '';
    if (type != 'rows' && type != 'baseline') return;
    final jobs = frame['jobs'];
    if (jobs is! List) return;
    final out = <_JobRow>[];
    for (final j in jobs) {
      if (j is! Map) continue;
      final id = j['id']?.toString() ?? '';
      if (id.isEmpty) continue;
      out.add(
        _JobRow(
          id: id,
          kind: j['kind']?.toString() ?? '',
          label: j['label']?.toString() ?? id,
          status: j['status']?.toString() ?? '',
        ),
      );
    }
    if (!mounted) return;
    setState(() {
      _jobs
        ..clear()
        ..addAll(out);
      _loading = false;
      _error = '';
    });
  }

  /// 任务输出：订阅 job/follow，按帧追加
  Future<void> _showOutput(_JobRow job) async {
    final conn = _conn;
    if (conn == null) return;
    final buffer = StringBuffer();
    StreamSubscription<Map<String, dynamic>>? sub;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) {
          sub ??= conn
              .stream('job/follow', {
                'request': {'sessionId': _sessionId, 'jobId': job.id},
              })
              .listen((frame) {
                final type = frame['type']?.toString() ?? '';
                if (type == 'output') {
                  final chunks = (frame['chunks'] as List?) ?? const [];
                  for (final c in chunks) {
                    if (c is Map) {
                      final text =
                          c['text']?.toString() ?? c['data']?.toString() ?? '';
                      if (text.isNotEmpty) buffer.write(text);
                    }
                  }
                  setD(() {});
                } else if (type == 'status') {
                  setD(() {});
                }
              }, onError: (_) {});
          return SafeArea(
            child: SizedBox(
              height: MediaQuery.of(ctx).size.height * 0.7,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      WD.pagePadding,
                      0,
                      WD.pagePadding,
                      WD.gap8,
                    ),
                    child: Text(
                      job.label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: WD.fontStrong,
                        fontWeight: FontWeight.w600,
                        color: WhaleColors.textPrimary,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Container(
                      margin: const EdgeInsets.symmetric(
                        horizontal: WD.pagePadding,
                      ),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: WhaleColors.bg,
                        borderRadius: BorderRadius.circular(WD.cardRadius),
                        border: Border.all(color: WhaleColors.divider),
                      ),
                      child: ListView(
                        children: [
                          SelectableText(
                            buffer.isEmpty ? '等待输出…' : buffer.toString(),
                            style: TextStyle(
                              fontSize: 11,
                              height: 1.5,
                              fontFamily: 'monospace',
                              color: WhaleColors.textPrimary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: WD.gap8),
                ],
              ),
            ),
          );
        },
      ),
    );
    await sub?.cancel();
  }

  Future<void> _kill(_JobRow job) async {
    final conn = _conn;
    if (conn == null) return;
    try {
      await conn.call('job/kill', {
        'request': {'sessionId': _sessionId, 'jobId': job.id},
      });
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('已停止该任务')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('停止失败：$e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: WhaleColors.bg,
      appBar: AppBar(title: const Text('后台任务')),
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
          const SizedBox(height: WD.gap12),
          FilledButton.tonal(onPressed: _open, child: const Text('重试')),
        ],
      );
    }
    if (_jobs.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.task_alt_outlined,
              size: 28,
              color: WhaleColors.textGrey,
            ),
            const SizedBox(height: WD.gap8),
            Text(
              '没有后台任务',
              style: TextStyle(
                fontSize: WD.fontAux,
                color: WhaleColors.textGrey,
              ),
            ),
          ],
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        WD.pagePadding,
        WD.gap8,
        WD.pagePadding,
        WD.gap24,
      ),
      children: [
        for (final j in _jobs)
          Container(
            margin: const EdgeInsets.only(bottom: WD.gap8),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: WhaleColors.surface,
              borderRadius: BorderRadius.circular(WD.cardRadius),
            ),
            child: InkWell(
              borderRadius: BorderRadius.circular(WD.cardRadius),
              onTap: () => _showOutput(j),
              child: Row(
                children: [
                  Icon(
                    j.running
                        ? Icons.play_circle_outline
                        : Icons.check_circle_outline,
                    size: 18,
                    color: j.running ? WhaleColors.blue : WhaleColors.textGrey,
                  ),
                  const SizedBox(width: WD.gap12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          j.label,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: WD.fontBody,
                            color: WhaleColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${j.kind} · ${j.status}',
                          style: TextStyle(
                            fontSize: WD.fontAux,
                            color: WhaleColors.textGrey,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (j.running)
                    TextButton(
                      onPressed: () => _kill(j),
                      child: const Text('停止'),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
