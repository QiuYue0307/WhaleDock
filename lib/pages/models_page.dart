import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../container/runtime_env.dart';
import '../model/provider_account.dart';
import '../theme.dart';
import '../util/http.dart';

/// 模型路由：把账户区里的供应商变成 DSH 能吃的路由配置
///
/// DSH 的多提供方适配器（@deepseek-ai/dsh-llm-pi-ai）用一份配置声明
/// displayName / apiKeyEnv / api / baseURL / models，自定义兼容网关无需改代码。
/// 这里按那套字段把账户翻译成路由，并留一份到应用私有目录，供后续写入 DSH 设置。
class ModelsPage extends StatefulWidget {
  const ModelsPage({super.key});

  @override
  State<ModelsPage> createState() => _ModelsPageState();
}

class _ModelsPageState extends State<ModelsPage> {
  final _accounts = <ProviderAccount>[];
  String _preview = '';
  bool _saved = false;
  String _defaultRoute = '';
  final _testing = <String>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    _defaultRoute = prefs.getString('default_route') ?? '';
    final list = await AccountStore.load();
    if (!mounted) return;
    setState(() {
      _accounts
        ..clear()
        ..addAll(list);
      _preview = const JsonEncoder.withIndent('  ').convert(_routesOf(list));
    });
  }

  /// 按 pi-ai 路由的字段生成配置；本地无密钥服务也要给占位凭据，
  /// 否则 OpenAI 兼容实现会拒绝请求（README 明确写过这一点）
  Map<String, dynamic> _routesOf(List<ProviderAccount> list) {
    final routes = <String, dynamic>{};
    for (final a in list) {
      final key = a.name.trim().isEmpty ? a.id : a.name.trim();
      routes[key] = {
        'displayName': a.provider.isEmpty ? key : a.provider,
        'apiKeyEnv': 'WHALEDOCK_ROUTE_${a.id.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '_')}',
        'api': 'openai-completions',
        'baseURL': a.baseUrl,
        'models': const <Map<String, String>>[],
      };
    }
    return {'routes': routes};
  }

  /// 新增一条路由：名称 / 兼容地址 / Key，三者齐了才算一条
  Future<void> _add() async {
    final name = TextEditingController();
    final url = TextEditingController(text: 'https://');
    final key = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('新增路由'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                  controller: name,
                  decoration: const InputDecoration(
                      labelText: '名称', isDense: true)),
              const SizedBox(height: 8),
              TextField(
                  controller: url,
                  decoration: const InputDecoration(
                      labelText: 'OpenAI 兼容地址', isDense: true),
                  keyboardType: TextInputType.url),
              const SizedBox(height: 8),
              TextField(
                  controller: key,
                  obscureText: true,
                  decoration: const InputDecoration(
                      labelText: 'API Key', isDense: true)),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('添加')),
        ],
      ),
    );
    if (ok != true) return;
    final n = name.text.trim();
    final u = url.text.trim();
    if (n.isEmpty || u.isEmpty || u == 'https://') {
      _toast('名称与地址必填');
      return;
    }
    final list = await AccountStore.load();
    list.add(ProviderAccount(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      name: n,
      provider: n,
      baseUrl: u,
      apiKey: key.text.trim(),
      createdAt: DateTime.now().millisecondsSinceEpoch,
    ));
    await AccountStore.save(list);
    await _load();
    _toast('已新增 $n');
  }

  String _routeKey(ProviderAccount a) =>
      a.name.trim().isEmpty ? a.id : a.name.trim();

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(msg),
        duration: const Duration(milliseconds: 1600),
        behavior: SnackBarBehavior.floating,
      ));
  }

  /// 测连通：列模型接口最便宜，成功即说明地址与 Key 都对
  Future<void> _test(ProviderAccount a) async {
    setState(() => _testing.add(a.id));
    final client = await newHttpClient();
    try {
      final base = a.baseUrl.endsWith('/')
          ? a.baseUrl.substring(0, a.baseUrl.length - 1)
          : a.baseUrl;
      final req = await client.getUrl(Uri.parse('$base/models'));
      req.headers.set('Authorization', 'Bearer ${a.apiKey}');
      final resp = await req.close();
      final ok = resp.statusCode == 200;
      _toast(ok ? '${_routeKey(a)}：连接正常' : '${_routeKey(a)}：HTTP ${resp.statusCode}');
    } catch (e) {
      _toast('${_routeKey(a)}：无法连接（$e）');
    } finally {
      client.close(force: true);
      if (mounted) setState(() => _testing.remove(a.id));
    }
  }

  Future<void> _setDefault(ProviderAccount a) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('default_route', _routeKey(a));
    if (!mounted) return;
    setState(() => _defaultRoute = _routeKey(a));
    _toast('默认路由：${_routeKey(a)}');
  }

  Future<void> _remove(ProviderAccount a) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('删除 ${_routeKey(a)}'),
        content: const Text('只删除这一条供应商账户与它的路由，不影响其它账户。',
            style: TextStyle(fontSize: 13, height: 1.5)),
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
    final list = await AccountStore.load();
    list.removeWhere((x) => x.id == a.id);
    await AccountStore.save(list);
    if (_defaultRoute == _routeKey(a)) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('default_route');
      _defaultRoute = '';
    }
    await _load();
    _toast('已删除 ${_routeKey(a)}');
  }

  Future<void> _save() async {
    final f = File(await _routeFile());
    await f.parent.create(recursive: true);
    await f.writeAsString(_preview);
    if (!mounted) return;
    setState(() => _saved = true);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已保存到 ${f.path}')),
    );
  }

  Future<String> _routeFile() async {
    // 与应用内其它记号同一个目录：$HOME/.whaledock
    final home = await RuntimeEnv.instance.homePath();
    return '$home/.whaledock/model_routes.json';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: WhaleColors.bg,
      appBar: AppBar(title: const Text('模型路由')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          Text(
            '账户区里的供应商在这里变成 DSH 的路由配置。'
            '保存后由 DSH 的多提供方适配器读取，切模型等于切路由。',
            style: TextStyle(fontSize: 11, color: WhaleColors.textGrey, height: 1.5),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _add,
              icon: const Icon(Icons.add, size: 16),
              label: const Text('新增路由', style: TextStyle(fontSize: 12)),
            ),
          ),
          const SizedBox(height: 10),
          for (final a in _accounts)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: WhaleColors.surface,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(a.name,
                      style: const TextStyle(
                          fontSize: 14, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text('${a.provider} · ${a.baseUrl}',
                      style: TextStyle(
                          fontSize: 11, color: WhaleColors.textGrey)),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      TextButton(
                        onPressed: () => _test(a),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          minimumSize: const Size(0, 28),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: Text(
                            _testing.contains(a.id) ? '测试中…' : '测连通',
                            style: const TextStyle(fontSize: 12)),
                      ),
                      TextButton(
                        onPressed: () => _setDefault(a),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          minimumSize: const Size(0, 28),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: Text(
                            _defaultRoute == _routeKey(a) ? '默认 · 已设' : '设为默认',
                            style: const TextStyle(fontSize: 12)),
                      ),
                      const Spacer(),
                      TextButton(
                        onPressed: () => _remove(a),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          minimumSize: const Size(0, 28),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          foregroundColor: WhaleColors.danger,
                        ),
                        child: const Text('删除', style: TextStyle(fontSize: 12)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          if (_accounts.isEmpty)
            Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Text('还没有供应商账户，先在选项页添加',
                  style: TextStyle(fontSize: 12, color: WhaleColors.textGrey)),
            ),
          const SizedBox(height: 8),
          const Text('路由配置预览',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFF0F172A),
              borderRadius: BorderRadius.circular(10),
            ),
            child: SelectableText(
              _preview,
              style: const TextStyle(
                  color: Color(0xFFD7E1F5),
                  fontSize: 10,
                  fontFamily: 'monospace',
                  height: 1.45),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: _preview));
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('已复制路由配置')),
                      );
                    }
                  },
                  icon: const Icon(Icons.copy, size: 16),
                  label: const Text('复制', style: TextStyle(fontSize: 12)),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  onPressed: _save,
                  icon: Icon(_saved ? Icons.check : Icons.save_outlined,
                      size: 16),
                  label: Text(_saved ? '已保存' : '保存',
                      style: const TextStyle(fontSize: 12)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
