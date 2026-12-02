import 'package:flutter/material.dart';

import '../container/engine_state.dart';
import '../container/runtime_env.dart';
import '../store.dart';
import '../theme.dart';
import '../theme/tokens.dart';
import 'logs_page.dart';

/// 本机引擎：状态、启动/停止/重启、自启动与版本
///
/// 参考 dsh-go 的引擎页：只给用户看「现在跑没跑、版本、能做什么」，
/// 不把内部命名空间和原始参数铺在设置页里。
class EngineParamsPage extends StatefulWidget {
  const EngineParamsPage({super.key});

  @override
  State<EngineParamsPage> createState() => _EngineParamsPageState();
}

class _EngineParamsPageState extends State<EngineParamsPage> {
  final _machine = EngineStateMachine.instance;
  bool _autoStart = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _machine.addListener(_onState);
    _load();
  }

  @override
  void dispose() {
    _machine.removeListener(_onState);
    super.dispose();
  }

  void _onState() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    final v = await Store.autoStart();
    if (mounted) setState(() => _autoStart = v);
  }

  Future<void> _start() async {
    setState(() => _busy = true);
    final ok = await _machine.ensureReady();
    if (!mounted) return;
    setState(() => _busy = false);
    if (!ok) _toast('启动失败：${_machine.message}');
  }

  Future<void> _stop() async {
    setState(() => _busy = true);
    await _machine.stop();
    if (!mounted) return;
    setState(() => _busy = false);
  }

  Future<void> _restart() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('重启引擎'),
        content: const Text('会中断正在进行的回复；设置与对话不会丢。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('重启'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    final done = await _machine.restart();
    if (!mounted) return;
    setState(() => _busy = false);
    _toast(done ? '引擎已重启' : '重启失败，请查看日志');
  }

  void _toast(String text) {
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  String get _statusText => switch (_machine.status) {
        EngineStatus.ready => '运行中 · 127.0.0.1:${_machine.port}',
        EngineStatus.starting => '正在启动',
        EngineStatus.stopping => '正在停止',
        EngineStatus.failed => '启动失败',
        EngineStatus.stopped => '已停止',
        _ => '未启动',
      };

  Color get _statusColor => switch (_machine.status) {
        EngineStatus.ready => WhaleColors.ok,
        EngineStatus.starting || EngineStatus.stopping => WhaleColors.warn,
        EngineStatus.failed => WhaleColors.danger,
        _ => WhaleColors.textGrey,
      };

  @override
  Widget build(BuildContext context) {
    final busy = _busy || _machine.isBusy;
    return Scaffold(
      backgroundColor: WhaleColors.bg,
      appBar: AppBar(title: const Text('本机引擎')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          WD.pagePadding,
          WD.gap10,
          WD.pagePadding,
          WD.gap18,
        ),
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
            decoration: BoxDecoration(
              color: WhaleColors.surface,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: WhaleColors.divider),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: WhaleColors.blue.withOpacity(0.12),
                        border: Border.all(
                          color: _statusColor.withOpacity(0.65),
                          width: 2,
                        ),
                      ),
                      child: Icon(Icons.memory, size: 23, color: WhaleColors.blue),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '本机引擎',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: WhaleColors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _statusText,
                            style: TextStyle(
                              fontSize: WD.fontAux,
                              color: _statusColor,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (busy)
                      const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    _meta('DSH', 'v${RuntimeEnv.dshVersion}'),
                    const SizedBox(width: 28),
                    _meta('端口', '${_machine.port}'),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    if (_machine.status != EngineStatus.ready)
                      Expanded(
                        child: _action(
                          icon: Icons.play_arrow,
                          label: '启动',
                          onTap: busy ? null : _start,
                        ),
                      ),
                    if (_machine.status == EngineStatus.ready)
                      Expanded(
                        child: _action(
                          icon: Icons.stop,
                          label: '停止',
                          onTap: busy ? null : _stop,
                        ),
                      ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _action(
                        icon: Icons.restart_alt,
                        label: '重启',
                        onTap: busy ? null : _restart,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          _sectionTitle('启动'),
          _card(
            child: SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 14),
              title: const Text('打开 App 时自动启动'),
              value: _autoStart,
              onChanged: (v) async {
                setState(() => _autoStart = v);
                await Store.setAutoStart(v);
              },
            ),
          ),
          const SizedBox(height: 18),
          _sectionTitle('更多'),
          _card(
            child: Column(
              children: [
                ListTile(
                  leading: Icon(Icons.description_outlined,
                      size: 20, color: WhaleColors.textGrey),
                  title: const Text('引擎日志'),
                  trailing: const Icon(Icons.chevron_right, size: 18),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(builder: (_) => const LogsPage()),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _meta(String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: WhaleColors.textPrimary,
          ),
        ),
        Text(
          label,
          style: TextStyle(fontSize: 10, color: WhaleColors.textGrey),
        ),
      ],
    );
  }

  Widget _action({
    required IconData icon,
    required String label,
    VoidCallback? onTap,
  }) {
    return OutlinedButton.icon(
      onPressed: onTap,
      icon: Icon(icon, size: 18),
      label: Text(label, style: const TextStyle(fontSize: 13)),
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 42),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
      ),
    );
  }

  Widget _sectionTitle(String text) => Padding(
        padding: const EdgeInsets.only(left: 4, bottom: 6),
        child: Text(
          text,
          style: TextStyle(
            fontSize: WD.fontAux,
            fontWeight: FontWeight.w600,
            color: WhaleColors.textGrey,
          ),
        ),
      );

  Widget _card({required Widget child}) => Container(
        decoration: BoxDecoration(
          color: WhaleColors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: WhaleColors.divider),
        ),
        child: child,
      );
}
