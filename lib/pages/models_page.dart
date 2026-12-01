import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../model/provider_account.dart';
import '../model/provider_balance.dart';
import '../theme.dart';
import '../design/tokens/radius.dart';
import '../theme/tokens.dart';
import '../widgets/motion.dart';

/// 模型与渠道：供应商账户 → 可用的模型 → 选一个默认模型
///
/// 这里不再生成/预览路由 JSON；账户就是 DSH 的渠道，选中模型保存在本机，
/// 引擎重启后由 DSH 从设置里读取（后续接 settings/mutate）。
class ModelsPage extends StatefulWidget {
  const ModelsPage({super.key});

  @override
  State<ModelsPage> createState() => _ModelsPageState();
}

class _ModelsPageState extends State<ModelsPage> {
  final _accounts = <ProviderAccount>[];
  final _models = <String, List<String>>{};
  final _loading = <String>{};
  String _defaultRoute = '';
  String _defaultModel = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    _defaultRoute = prefs.getString('default_route') ?? '';
    _defaultModel = prefs.getString('default_model') ?? '';
    final list = await AccountStore.load();
    if (!mounted) return;
    setState(() {
      _accounts
        ..clear()
        ..addAll(list);
    });
    for (final a in list) {
      _fetchModels(a);
    }
  }

  Future<void> _fetchModels(ProviderAccount a) async {
    if (_loading.contains(a.id)) return;
    setState(() => _loading.add(a.id));
    final list = await fetchProviderModels(a);
    if (!mounted) return;
    setState(() {
      _loading.remove(a.id);
      if (list.isNotEmpty) _models[a.id] = list;
    });
  }

  Future<void> _pickDefault(ProviderAccount a, String model) async {
    setState(() {
      _defaultRoute = a.name;
      _defaultModel = model;
    });
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('default_route', a.name);
    await prefs.setString('default_model', model);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('默认模型：$model（重启引擎后生效）')),
    );
  }

  Future<void> _removeAccount(ProviderAccount a) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('移除渠道'),
        content: Text('移除「${a.name}」？本机保存的 Key 也会删除。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('移除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final list = await AccountStore.load();
    list.removeWhere((x) => x.id == a.id);
    await AccountStore.save(list);
    if (!mounted) return;
    setState(() {
      _accounts.removeWhere((x) => x.id == a.id);
      _models.remove(a.id);
    });
  }

  Future<void> _addChannel() async {
    var preset = kProviderPresets.first;
    final nameCtrl = TextEditingController(text: preset.name);
    final urlCtrl = TextEditingController(text: preset.baseUrl);
    final keyCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('添加渠道'),
        content: StatefulBuilder(
          builder: (ctx, setD) => SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<ProviderPreset>(
                  value: preset,
                  items: [
                    for (final p in kProviderPresets)
                      DropdownMenuItem(value: p, child: Text(p.name)),
                  ],
                  onChanged: (v) {
                    if (v == null) return;
                    setD(() {
                      preset = v;
                      nameCtrl.text = v.name;
                      urlCtrl.text = v.baseUrl;
                    });
                  },
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(labelText: '渠道名称'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: urlCtrl,
                  decoration: const InputDecoration(labelText: 'API 地址'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: keyCtrl,
                  decoration: const InputDecoration(labelText: 'API Key'),
                ),
              ],
            ),
          ),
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
    if (ok != true) return;
    final list = await AccountStore.load();
    final acct = ProviderAccount(
      id: 'a${DateTime.now().millisecondsSinceEpoch}',
      name: nameCtrl.text.trim().isEmpty ? preset.name : nameCtrl.text.trim(),
      provider: preset.name,
      baseUrl: urlCtrl.text.trim(),
      apiKey: keyCtrl.text.trim(),
      createdAt: DateTime.now().millisecondsSinceEpoch,
    );
    list.add(acct);
    await AccountStore.save(list);
    if (!mounted) return;
    setState(() => _accounts.add(acct));
    await _fetchModels(acct);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: WhaleColors.bg,
      appBar: AppBar(
        title: const Text('模型'),
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          Text(
            _defaultModel.isEmpty
                ? '添加渠道后选择默认模型'
                : '默认模型：$_defaultModel${_defaultRoute.isEmpty ? '' : '（$_defaultRoute）'}',
            style: TextStyle(fontSize: 12, color: WhaleColors.textGrey),
          ),
          const SizedBox(height: 12),
          for (var i = 0; i < _accounts.length; i++)
            AppearOnce(
              index: i,
              child: _channelCard(_accounts[i]),
            ),
          if (_accounts.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Text(
                '还没有渠道，先添加一个供应商',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: WhaleColors.textGrey),
              ),
            ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _addChannel,
            icon: const Icon(Icons.add, size: 18),
            label: const Text('添加渠道'),
          ),
        ],
      ),
    );
  }

  Widget _channelCard(ProviderAccount a) {
    final models = _models[a.id] ?? const <String>[];
    final busy = _loading.contains(a.id);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: WhaleColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: Border.all(color: WhaleColors.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  a.name,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: WhaleColors.textPrimary,
                  ),
                ),
              ),
              if (busy)
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: '刷新模型',
                  onPressed: () => _fetchModels(a),
                  icon: Icon(Icons.refresh,
                      size: 16, color: WhaleColors.textGrey),
                ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: '移除',
                onPressed: () => _removeAccount(a),
                icon: Icon(Icons.delete_outline,
                    size: 16, color: WhaleColors.danger),
              ),
            ],
          ),
          Text(
            '${a.provider} · ${a.baseUrl}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, color: WhaleColors.textGrey),
          ),
          const SizedBox(height: 8),
          if (busy && models.isEmpty)
            Text('正在读取模型…',
                style: TextStyle(fontSize: 11, color: WhaleColors.textGrey))
          else if (models.isEmpty)
            Text('没有读取到模型列表，可检查 Key 与地址',
                style: TextStyle(fontSize: 11, color: WhaleColors.textGrey))
          else
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final m in models)
                  GestureDetector(
                    onTap: () => _pickDefault(a, m),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: _defaultModel == m
                            ? WhaleColors.blue.withOpacity(0.16)
                            : WhaleColors.bg,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: _defaultModel == m
                              ? WhaleColors.blue
                              : WhaleColors.divider,
                        ),
                      ),
                      child: Text(
                        m,
                        style: TextStyle(
                          fontSize: 11,
                          color: _defaultModel == m
                              ? WhaleColors.blue
                              : WhaleColors.textPrimary,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}
