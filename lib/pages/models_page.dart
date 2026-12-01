import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/chat_controller.dart' show ModelOption;
import '../chat/chat_parse.dart' show parseModelCatalog;
import '../chat/dsh_connection.dart';
import '../design/components/tile_grid.dart';
import '../design/tokens/radius.dart';
import '../design/tokens/spacing.dart';
import '../model/provider_account.dart';
import '../model/provider_balance.dart';
import '../service/manager.dart';
import '../theme.dart';

/// 模型与渠道：供应商账户 → 可用的模型 → 选一个默认模型
///
/// 这里不再生成/预览路由 JSON；账户就是 DSH 的渠道，选中模型保存在本机，
/// 引擎重启后由 DSH 从设置里读取（后续接 settings/mutate）。
/// 只管模型；登录 DSH、Key 与余额在「DSH 账户」页，两页不重叠。
class ModelsPage extends StatefulWidget {
  const ModelsPage({super.key});

  @override
  State<ModelsPage> createState() => _ModelsPageState();
}

class _ModelsPageState extends State<ModelsPage> {
  final _accounts = <ProviderAccount>[];
  final _models = <String, List<String>>{};
  final _engineModels = <ModelOption>[];
  bool _engineLoading = false;
  final _loading = <String>{};
  String _defaultRoute = '';
  String _defaultModel = '';

  @override
  void initState() {
    super.initState();
    _load();
    _loadEngineModels();
  }

  /// 引擎已经接入了哪些模型：默认模型应直接从这里选，不逼用户再加渠道
  Future<void> _loadEngineModels() async {
    final url = ServiceManager.instance.urlOf('dsh');
    if (url.isEmpty) return;
    setState(() => _engineLoading = true);
    DshConnection? conn;
    try {
      conn = await DshConnection.open(url);
      final r = await conn.call('session/modelCatalog', <String, dynamic>{});
      final parsed = parseModelCatalog(r);
      if (!mounted) return;
      setState(() => _engineModels
        ..clear()
        ..addAll(parsed));
    } catch (_) {
      // 引擎没起或没模型时保持空，不打扰用户
    } finally {
      conn?.close();
      if (mounted) setState(() => _engineLoading = false);
    }
  }

  Future<void> _pickEngineDefault(ModelOption m) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('default_route', m.providerName);
    await prefs.setString('default_provider', m.provider);
    await prefs.setString('default_model', m.model);
    if (!mounted) return;
    setState(() {
      _defaultModel = m.model;
      _defaultRoute = m.providerName;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('默认模型：${m.name}（新会话生效）')),
    );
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
    await prefs.setString('default_provider', a.provider);
    await prefs.setString('default_model', model);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('默认模型：$model（新会话生效）')),
    );
  }

  Future<void> _removeAccount(ProviderAccount a) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('移除渠道'),
        content: SizedBox(
          width: 320,
          child: Text('移除「${a.name}」？本机保存的 Key 也会删除。'),
        ),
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
    // 默认模型指向已移除渠道时，不能留下一条看不见的默认行
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getString('default_route') == a.name) {
      await prefs.remove('default_route');
      await prefs.remove('default_provider');
      await prefs.remove('default_model');
    }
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
        // 固定宽度：不同长度的供应商名与地址不再把弹窗撑宽或收窄
        content: SizedBox(
          width: 320,
          child: StatefulBuilder(
            builder: (ctx, setD) => SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<ProviderPreset>(
                    value: preset,
                    isExpanded: true,
                    items: [
                      for (final p in kProviderPresets)
                        DropdownMenuItem(
                          value: p,
                          child: Text(
                            p.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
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
                    obscureText: true,
                    decoration: const InputDecoration(labelText: 'API Key'),
                  ),
                ],
              ),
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
    if (keyCtrl.text.trim().isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先填写 API Key')),
      );
      return;
    }
    if (urlCtrl.text.trim().isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先填写 API 地址')),
      );
      return;
    }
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
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.gutter,
              8,
              AppSpacing.gutter,
              24,
            ),
            children: [
          Text(
            '渠道是供应商的 API 地址与 Key；从渠道读取可用模型，选一个作为默认模型。'
            '登录 DSH 与余额在「DSH 账户」页。',
            style: TextStyle(
              fontSize: 12,
              height: 1.65,
              color: WhaleColors.textGrey,
            ),
          ),
          const SizedBox(height: 20),
          const SectionTitle('默认模型'),
          _card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
              child: Row(
                children: [
                  Icon(Icons.star_outline, size: 20, color: WhaleColors.blue),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _defaultModel.isEmpty ? '未选择' : _defaultModel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15,
                            color: _defaultModel.isEmpty
                                ? WhaleColors.textGrey
                                : WhaleColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _defaultModel.isEmpty
                              ? '在下面渠道的模型列表里点一个'
                              : '渠道：${_defaultRoute.isEmpty ? '—' : _defaultRoute}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            color: WhaleColors.textGrey,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_engineLoading || _engineModels.isNotEmpty) ...[
            const SizedBox(height: 16),
            const SectionTitle('引擎已接入'),
            _card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: _engineLoading
                    ? Row(children: [
                        const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2)),
                        const SizedBox(width: 8),
                        Text('正在读取引擎模型…',
                            style: TextStyle(
                                fontSize: 11, color: WhaleColors.textGrey)),
                      ])
                    : Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final m in _engineModels)
                            ChoiceChip(
                              label: Text(m.name,
                                  style: const TextStyle(fontSize: 12)),
                              selected: _defaultModel == m.model,
                              onSelected: (_) => _pickEngineDefault(m),
                            ),
                        ],
                      ),
              ),
            ),
          ],
          const SizedBox(height: 24),
          const SectionTitle('渠道'),
          if (_accounts.isEmpty)
            _card(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
                child: Column(
                  children: [
                    Icon(
                      Icons.hub_outlined,
                      size: 30,
                      color: WhaleColors.textGrey,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      '还没有渠道',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: WhaleColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '添加一个供应商的 API 地址与 Key，就能读取它的模型',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 11,
                        height: 1.5,
                        color: WhaleColors.textGrey,
                      ),
                    ),
                    const SizedBox(height: 14),
                    FilledButton.icon(
                      onPressed: _addChannel,
                      icon: const Icon(Icons.add, size: 18),
                      label: const Text('添加渠道'),
                    ),
                  ],
                ),
              ),
            )
          else ...[
            for (final a in _accounts) _channelCard(a),
            const SizedBox(height: 4),
            OutlinedButton.icon(
              onPressed: _addChannel,
              icon: const Icon(Icons.add, size: 18),
              label: const Text('添加渠道'),
            ),
          ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _channelCard(ProviderAccount a) {
    final models = _models[a.id] ?? const <String>[];
    final busy = _loading.contains(a.id);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.tileGap),
      child: _card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      a.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: WhaleColors.textPrimary,
                      ),
                    ),
                  ),
                  if (busy)
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 12),
                      child: SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  else
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: '刷新模型',
                      onPressed: () => _fetchModels(a),
                      icon: Icon(
                        Icons.refresh,
                        size: 17,
                        color: WhaleColors.textGrey,
                      ),
                    ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: '移除渠道',
                    onPressed: () => _removeAccount(a),
                    icon: Icon(
                      Icons.delete_outline,
                      size: 17,
                      color: WhaleColors.danger,
                    ),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Text(
                  '${a.provider} · ${a.baseUrl}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: WhaleColors.textGrey),
                ),
              ),
              const SizedBox(height: 10),
              if (busy && models.isEmpty)
                Text(
                  '正在读取模型…',
                  style: TextStyle(fontSize: 11, color: WhaleColors.textGrey),
                )
              else if (models.isEmpty)
                Text(
                  '没有读取到模型列表，可检查 Key 与地址',
                  style: TextStyle(fontSize: 11, color: WhaleColors.textGrey),
                )
              else
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final m in models) _modelChip(a, m),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// 模型标签：定宽上限 + 单行省略，长模型名不会把卡片撑宽
  Widget _modelChip(ProviderAccount a, String model) {
    final selected = _defaultModel == model;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 180),
      child: GestureDetector(
        onTap: () => _pickDefault(a, model),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: selected
                ? WhaleColors.blue.withOpacity(0.16)
                : WhaleColors.bg,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: selected ? WhaleColors.blue : WhaleColors.divider,
            ),
          ),
          child: Text(
            model,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              color: selected ? WhaleColors.blue : WhaleColors.textPrimary,
            ),
          ),
        ),
      ),
    );
  }

  Widget _card({required Widget child}) {
    return Material(
      color: WhaleColors.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.tile),
        side: BorderSide(color: WhaleColors.divider),
      ),
      child: child,
    );
  }
}
