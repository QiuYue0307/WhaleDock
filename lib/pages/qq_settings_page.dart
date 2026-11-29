import 'dart:io';

import 'package:flutter/material.dart';

import '../store.dart';
import '../theme.dart';
import '../theme/tokens.dart';

/// QQ 接入设置
///
/// 当前只做**远程协议端**：NapCat / LLBot / Lagrange 跑在电脑或服务器上，
/// 鲸坞填它的 OneBot 正反向 WebSocket 地址去连。本机跑协议端要 Linux QQ
/// 与 glibc 环境，Termux 前缀跑不了，留到后续的可选运行环境再做。
class QqSettingsPage extends StatefulWidget {
  const QqSettingsPage({super.key});

  @override
  State<QqSettingsPage> createState() => _QqSettingsPageState();
}

class _QqSettingsPageState extends State<QqSettingsPage> {
  final TextEditingController _ws = TextEditingController();
  final TextEditingController _token = TextEditingController();

  bool _loading = true;
  bool _testing = false;
  String _testResult = '';
  bool _testOk = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final ws = await Store.qqWs();
    final token = await Store.qqToken();
    if (!mounted) return;
    setState(() {
      _ws.text = ws;
      _token.text = token;
      _loading = false;
    });
  }

  Future<void> _save() async {
    await Store.setQqMode('remote');
    await Store.setQqWs(_ws.text);
    await Store.setQqToken(_token.text);
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('已保存')));
  }

  /// 只测「地址能不能连上」，不替对方完成 OneBot 握手：
  /// 握手要对方回 HTTP 426 或 WS upgrade，属于代理端的事，这里先排除打错字
  Future<void> _test() async {
    final raw = _ws.text.trim();
    if (raw.isEmpty) {
      setState(() {
        _testOk = false;
        _testResult = '请填写地址，例如 ws://192.168.1.10:3001';
      });
      return;
    }
    setState(() {
      _testing = true;
      _testResult = '';
    });
    var host = '';
    var port = 0;
    try {
      final uri = Uri.parse(
        raw.replaceFirst('ws://', 'http://').replaceFirst('wss://', 'https://'),
      );
      host = uri.host;
      port = uri.hasPort ? uri.port : (raw.startsWith('wss://') ? 443 : 3001);
    } catch (_) {
      setState(() {
        _testing = false;
        _testOk = false;
        _testResult = '地址格式无法识别';
      });
      return;
    }
    if (host.isEmpty) {
      setState(() {
        _testing = false;
        _testOk = false;
        _testResult = '地址缺少主机名';
      });
      return;
    }
    try {
      final socket = await Socket.connect(
        host,
        port,
        timeout: const Duration(seconds: 4),
      );
      socket.destroy();
      if (!mounted) return;
      setState(() {
        _testing = false;
        _testOk = true;
        _testResult = '能连上 $host:$port';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _testing = false;
        _testOk = false;
        _testResult = '连不上：$e';
      });
    }
  }

  @override
  void dispose() {
    _ws.dispose();
    _token.dispose();
    super.dispose();
  }

  InputDecoration _dec(String hint) => InputDecoration(
    hintText: hint,
    isDense: true,
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(WD.buttonRadius),
      borderSide: BorderSide(color: WhaleColors.divider),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: WhaleColors.bg,
      appBar: AppBar(title: const Text('QQ 接入')),
      body: _loading
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
          : ListView(
              padding: const EdgeInsets.all(WD.pagePadding),
              children: [
                Text(
                  '连接远程协议端',
                  style: TextStyle(
                    fontSize: WD.fontStrong,
                    fontWeight: FontWeight.w600,
                    color: WhaleColors.textPrimary,
                  ),
                ),
                const SizedBox(height: WD.gap8),
                Text(
                  '在电脑或服务器上跑 NapCat / LLBot 之类的 OneBot 实现，'
                  '把它的 WebSocket 地址填在这里。手机端不再跑 Linux QQ，'
                  '因此也没有 glibc 与体积的负担。',
                  style: TextStyle(
                    fontSize: WD.fontAux,
                    height: 1.6,
                    color: WhaleColors.textGrey,
                  ),
                ),
                const SizedBox(height: WD.gap24),
                Text(
                  'WebSocket 地址',
                  style: TextStyle(
                    fontSize: WD.fontAux,
                    color: WhaleColors.textGrey,
                  ),
                ),
                const SizedBox(height: WD.gap8),
                TextField(
                  controller: _ws,
                  keyboardType: TextInputType.url,
                  decoration: _dec('ws://192.168.1.10:3001'),
                ),
                const SizedBox(height: WD.gap16),
                Text(
                  '访问令牌（可选）',
                  style: TextStyle(
                    fontSize: WD.fontAux,
                    color: WhaleColors.textGrey,
                  ),
                ),
                const SizedBox(height: WD.gap8),
                TextField(
                  controller: _token,
                  obscureText: true,
                  decoration: _dec('对方配置的 token'),
                ),
                const SizedBox(height: WD.gap16),
                Row(
                  children: [
                    OutlinedButton(
                      onPressed: _testing ? null : _test,
                      child: Text(_testing ? '测试中' : '测试连接'),
                    ),
                    const SizedBox(width: WD.gap12),
                    FilledButton(onPressed: _save, child: const Text('保存')),
                  ],
                ),
                if (_testResult.isNotEmpty) ...[
                  const SizedBox(height: WD.gap12),
                  Row(
                    children: [
                      Icon(
                        _testOk
                            ? Icons.check_circle_outline
                            : Icons.error_outline,
                        size: 16,
                        color: _testOk ? WhaleColors.ok : WhaleColors.danger,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          _testResult,
                          style: TextStyle(
                            fontSize: WD.fontAux,
                            color: _testOk
                                ? WhaleColors.textGrey
                                : WhaleColors.danger,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: WD.gap24),
                Text(
                  '本机跑协议端：需要 Linux QQ 与 glibc 环境，Termux 前缀跑不了，'
                  '计划放到后续的可选运行环境。',
                  style: TextStyle(
                    fontSize: WD.fontAux,
                    height: 1.6,
                    color: WhaleColors.textGrey,
                  ),
                ),
              ],
            ),
    );
  }
}
