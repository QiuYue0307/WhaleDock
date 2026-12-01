import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../container/dsh_service.dart';
import '../design/components/overview_card.dart';
import '../design/components/tile_grid.dart';
import '../design/tokens/radius.dart';
import '../design/tokens/spacing.dart';
import '../runner.dart';
import '../store.dart';
import '../container/engine_state.dart';
import '../theme.dart';
import 'accounting_page.dart';
import 'api_key_help_page.dart';

/// DSH 账户：登录（填 Key）、账户状态与余额
///
/// 和模型页分开：这里是「登录 DSH」，模型页只负责供应商渠道与默认模型。
/// 结构照 dsh-go 的账号页（`ref/dsh-go/app/lib/ui/account/account_page.dart:115-224`）：
/// 顶部概览卡（登录态）→ 余额卡（查询 / 充值 / 账本）→ API Key 卡（更换 / 获取 / 清除），
/// 不再把余额写在选项页的入口行上。
class AccountPage extends StatefulWidget {
  const AccountPage({super.key});

  @override
  State<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<AccountPage> {
  String _key = '';
  Balance? _balance;
  bool _loading = false;
  String _status = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final key = await Store.apiKey();
    if (!mounted) return;
    setState(() => _key = key);
    if (key.isNotEmpty) {
      // 进页面自动查一次：和选项页的概览卡不同，这里就该看到数字
      await _refresh();
    }
  }

  Future<void> _refresh() async {
    final key = _key.trim();
    if (key.isEmpty || _loading) return;
    setState(() {
      _loading = true;
      _status = '';
    });
    Balance? b;
    try {
      b = await RealRunner().balance(key);
    } catch (_) {
      b = null;
    }
    if (!mounted) return;
    setState(() {
      _loading = false;
      _balance = b;
      _status = b == null ? '余额获取失败，请检查网络或 API Key' : '';
    });
  }

  /// 更换 / 首次填写密钥；固定宽度，避免不同长度的 Key 把弹窗撑开
  Future<void> _editKey() async {
    final ctrl = TextEditingController(text: _key);
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('DeepSeek API Key'),
        content: SizedBox(
          width: 320,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: ctrl,
                obscureText: true,
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: 'sk-...',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                '密钥用于对话与余额查询，只保存在本机',
                style: TextStyle(fontSize: 11, color: WhaleColors.textGrey),
              ),
              const SizedBox(height: 2),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () {
                    Navigator.of(ctx).pop();
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const ApiKeyHelpPage(),
                      ),
                    );
                  },
                  style: TextButton.styleFrom(
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(0, 28),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: const Text('怎么获取 API Key'),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (value == null || !mounted) return;
    await Store.setApiKey(value);
    // 引擎在跑时要把 Key 推给运行环境，否则对话仍报 no API key
    final pushed = await RealRunner.pushApiKey();
    if (!mounted) return;
    setState(() {
      _key = value;
      _balance = null;
      _status = pushed.ok ? '已保存并写入运行环境' : '已保存；运行环境就绪后自动写入';
    });
    // 运行中的引擎不会重读 Key：保存后直接重启，避免用户再遇到 no API key
    if (pushed.ok &&
        (EngineStateMachine.instance.status == EngineStatus.ready ||
            EngineStateMachine.instance.status == EngineStatus.starting)) {
      setState(() => _status = '已保存，正在重启引擎…');
      final ok = await EngineStateMachine.instance.restart();
      if (!mounted) return;
      setState(() => _status = ok ? '已保存，引擎已重启' : '已保存，但引擎重启失败，请到引擎参数重试');
    }
    if (value.isNotEmpty) await _refresh();
  }

  Future<void> _clearKey() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清除 API Key'),
        content: const Text('清除后无法对话，余额也无法查询。密钥只保存在本机，清除不可恢复。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: WhaleColors.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('清除'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await Store.setApiKey('');
    final cleared = await RealRunner.clearApiKey();
    if (!mounted) return;
    setState(() {
      _key = '';
      _balance = null;
      _status = cleared.ok
          ? '已清除本机与运行环境里的密钥；运行中的引擎重启后完全生效'
          : '本机密钥已清除；运行环境清理失败：${cleared.output.split('\n').firstOrNull ?? '未知原因'}';
    });
  }

  Future<void> _openTopUp() async {
    final ok = await launchUrl(
      Uri.parse('https://platform.deepseek.com/top_up'),
      mode: LaunchMode.externalApplication,
    );
    if (!ok && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('未找到可用的浏览器')));
    }
  }

  void _push(Widget page) {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
  }

  @override
  Widget build(BuildContext context) {
    final b = _balance;
    return Scaffold(
      backgroundColor: WhaleColors.bg,
      appBar: AppBar(
        title: const Text('DSH 账户'),
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        actions: [
          IconButton(
            tooltip: '刷新余额',
            onPressed: _loading || _key.isEmpty ? null : _refresh,
            icon: const Icon(Icons.refresh, size: 20),
          ),
        ],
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
          OverviewCard(
            leading: const OverviewGlyph(Icons.account_circle_outlined),
            title: _key.isEmpty ? '未登录' : '已登录 DSH',
            subtitle: _key.isEmpty
                ? '填写 DeepSeek API Key 后即可对话'
                : '密钥已保存在本机，可随时更换',
            onTap: _editKey,
          ),
          const SizedBox(height: 24),
          const SectionTitle('余额'),
          _card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '当前余额',
                        style: TextStyle(
                          fontSize: 11,
                          color: WhaleColors.textGrey,
                        ),
                      ),
                      const SizedBox(height: 4),
                      if (_key.isEmpty)
                        Text(
                          '未登录',
                          style: TextStyle(
                            fontSize: 26,
                            fontWeight: FontWeight.w700,
                            color: WhaleColors.textGrey,
                          ),
                        )
                      else if (b == null)
                        Text(
                          _loading ? '查询中…' : '—',
                          style: TextStyle(
                            fontSize: 26,
                            fontWeight: FontWeight.w700,
                            color: WhaleColors.textGrey,
                          ),
                        )
                      else
                        Text(
                          '¥${b.total}',
                          style: TextStyle(
                            fontSize: 26,
                            fontWeight: FontWeight.w700,
                            color: WhaleColors.textPrimary,
                          ),
                        ),
                      if (b != null && !b.available) ...[
                        const SizedBox(height: 2),
                        Text(
                          '余额不足，充值后可继续使用',
                          style: TextStyle(
                            fontSize: 11,
                            color: WhaleColors.danger,
                          ),
                        ),
                      ],
                      if (_status.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          _status,
                          style: TextStyle(
                            fontSize: 11,
                            color: WhaleColors.textGrey,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
                  child: Row(
                    children: [
                      Expanded(
                        child: FilledButton(
                          onPressed: _loading || _key.isEmpty ? null : _refresh,
                          child: Text(_loading ? '查询中…' : '查询余额'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => _push(
                            AccountingPage(
                              onBack: () => Navigator.of(context).pop(),
                            ),
                          ),
                          child: const Text('账本'),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          const SectionTitle('API Key'),
          _card(
            child: Column(
              children: [
                _KeyRow(
                  icon: Icons.vpn_key_outlined,
                  title: 'DeepSeek API Key',
                  value: _key.isEmpty
                      ? '未填写'
                      : _mask(_key),
                  onTap: _editKey,
                ),
                Divider(height: 1, indent: 52, color: WhaleColors.divider),
                _KeyRow(
                  icon: Icons.help_outline,
                  title: '获取 API Key',
                  subtitle: '打开 DeepSeek 控制台的分步说明',
                  onTap: () => _push(const ApiKeyHelpPage()),
                ),
                if (_key.isNotEmpty) ...[
                  Divider(height: 1, indent: 52, color: WhaleColors.divider),
                  _KeyRow(
                    icon: Icons.delete_outline,
                    title: '清除密钥',
                    danger: true,
                    onTap: _clearKey,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 24),
          const SectionTitle('充值'),
          _card(
            child: _KeyRow(
              icon: Icons.payments_outlined,
              title: '给 DSH 账户充值',
              subtitle: '在 DeepSeek 控制台完成，余额返回本页刷新',
              onTap: _openTopUp,
            ),
          ),
          const SizedBox(height: 16),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              '密钥只保存在本机应用私有目录，对话与余额查询都用它',
              style: TextStyle(
                fontSize: 11,
                height: 1.5,
                color: WhaleColors.textGrey,
              ),
            ),
          ),
            ],
          ),
        ),
      ),
    );
  }

  static String _mask(String key) {
    if (key.length <= 8) return '已填写';
    return '${key.substring(0, 4)}…${key.substring(key.length - 4)}';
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

/// API Key 卡里的一行：图标 + 标题（+ 说明）+ 右值 + 箭头
class _KeyRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final String? value;
  final VoidCallback onTap;
  final bool danger;

  const _KeyRow({
    required this.icon,
    required this.title,
    this.subtitle,
    this.value,
    required this.onTap,
    this.danger = false,
  });

  @override
  Widget build(BuildContext context) {
    final fg = danger ? WhaleColors.danger : WhaleColors.textPrimary;
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 52),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 12, 6),
          child: Row(
            children: [
              Icon(
                icon,
                size: 20,
                color: danger ? WhaleColors.danger : WhaleColors.textGrey,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 15,
                        height: 1.4,
                        color: fg,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 1),
                      Text(
                        subtitle!,
                        style: TextStyle(
                          fontSize: 11,
                          color: WhaleColors.textGrey,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (value != null)
                Text(
                  value!,
                  style: TextStyle(
                    fontSize: 13,
                    color: WhaleColors.textGrey,
                  ),
                ),
              const SizedBox(width: 4),
              Icon(
                Icons.chevron_right,
                size: 20,
                color: WhaleColors.textGrey,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
