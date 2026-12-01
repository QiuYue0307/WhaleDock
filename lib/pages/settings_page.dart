import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../design/components/overview_card.dart';
import '../design/components/tile_grid.dart';
import '../design/tokens/spacing.dart';
import '../container/engine_state.dart';
import '../container/runtime_env.dart';
import '../runner.dart';
import '../store.dart';
import '../theme.dart';
import '../version.dart';
import 'account_page.dart';
import 'about_page.dart';
import 'backup_page.dart';
import 'diagnose_page.dart';
import 'engine_params_page.dart';
import 'logs_page.dart';
import 'models_page.dart';
import 'onboarding_page.dart';
import 'permission_page.dart';
import 'pet_settings_page.dart';
import 'qq_settings_page.dart';
import 'speech_settings_page.dart';
import 'storage_page.dart';
import '../widgets/app_background.dart';

/// 选项页：账户、功能、外观、通用、数据、关于
///
/// 结构照 dsh-go 的设置枢纽（`ref/dsh-go/app/lib/ui/settings/settings_screen.dart:135-349`）：
/// 顶部一张账户概览卡，下面按「要做什么」分组；每组是两列等宽磁贴
/// （`TileGrid`，见 `lib/design/components/tile_grid.dart`），
/// 不再有「单张卡片占满整行」的排法。
class SettingsPage extends StatefulWidget {
  /// 保留给调用方：设置页自身不再发起余额查询，账户操作在 DSH 账户页
  final Runner runner;

  /// 当前是否在屏幕上（保留参数，调用方按需更新）
  final bool visible;

  /// 切到选项页时递增（保留参数，账户余额改在账户页里查询）
  final int refreshTick;

  const SettingsPage({
    super.key,
    required this.runner,
    this.refreshTick = 0,
    this.visible = true,
  });

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  // 网络：代理地址（空 = 直连，跟随系统 VPN）
  String _proxy = '';

  /// 屏幕方向：portrait / landscape，默认竖屏
  String _orientation = 'portrait';

  /// 是否已配置 DSH 密钥：决定账户卡的文案（余额在账户页里查）
  String _apiKey = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final proxy = await Store.proxy();
    final orientation = await Store.screenOrientation();
    final key = await Store.apiKey();
    if (!mounted) return;
    setState(() {
      _proxy = proxy;
      _orientation = orientation;
      _apiKey = key;
    });
  }

  Future<void> _push(Widget page) async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => page));
    if (mounted) _load();
  }

  void _toastMsg(String msg) {
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(msg, style: const TextStyle(fontSize: 12)),
          duration: const Duration(milliseconds: 1800),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  /// 代理地址：http://127.0.0.1:7890 这类本地代理；空 = 直连（跟随系统 VPN）
  Future<void> _editProxy() async {
    final ctl = TextEditingController(text: _proxy);
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('网络代理'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: ctl,
              decoration: const InputDecoration(
                hintText: 'http://127.0.0.1:7890',
                isDense: true,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '留空 = 直连（跟随手机 VPN 的系统级分流）。'
              '填了只会让「应用内请求与下载脚本」走这个代理，不改系统设置',
              style: TextStyle(
                fontSize: 11,
                color: WhaleColors.textGrey,
                height: 1.5,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, ''),
            child: const Text('清除'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctl.text.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (v == null || !mounted) return;
    await Store.setProxy(v);
    if (!mounted) return;
    setState(() => _proxy = v);
    _toastMsg(v.isEmpty ? '已改为直连' : '代理已保存：$v');
  }

  /// 重新展开运行环境：先停引擎，清运行时与标记，再进引导页走一遍搭建
  Future<void> _rebuildRuntime() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('重新展开运行环境'),
        content: const Text('会停止引擎并清掉运行时目录，然后重新解压、重新部署。\n'
            '已保存的对话在应用私有目录，不会丢；运行环境需要几分钟重建。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('重新展开'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final nav = Navigator.of(context);
    await EngineStateMachine.instance.stop();
    await RuntimeEnv.instance.reset();
    await Store.setRuntimeBuilt(false);
    if (!mounted) return;
    await nav.push(
      MaterialPageRoute<void>(
        builder: (_) => OnboardingPage(onDone: () => nav.pop()),
      ),
    );
  }

  /// 外观：明暗 + 屏幕方向 + 强调色（同一张二级表单，与整改决定一致）
  Future<void> _pickAppearance() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 6),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('明暗',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              ),
            ),
            for (final m in [
              (WhaleThemeMode.system, '跟随系统'),
              (WhaleThemeMode.light, '浅色'),
              (WhaleThemeMode.dark, '深色'),
            ])
              ListTile(
                dense: true,
                leading: Icon(
                  m.$1 == WhaleTheme.mode.value
                      ? Icons.radio_button_checked
                      : Icons.radio_button_off,
                  size: 20,
                  color: WhaleColors.blue,
                ),
                title: Text(m.$2, style: const TextStyle(fontSize: 14)),
                onTap: () async {
                  WhaleTheme.mode.value = m.$1;
                  await Store.setThemeMode(m.$1.name);
                  if (ctx.mounted) Navigator.of(ctx).pop();
                },
              ),
            const Divider(height: 1),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('屏幕方向',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              ),
            ),
            for (final o in const [
              ('portrait', '竖屏'),
              ('landscape', '横屏'),
            ])
              ListTile(
                dense: true,
                leading: Icon(
                  _orientation == o.$1
                      ? Icons.radio_button_checked
                      : Icons.radio_button_off,
                  size: 20,
                  color: WhaleColors.blue,
                ),
                title: Text(o.$2, style: const TextStyle(fontSize: 14)),
                onTap: () async {
                  await Store.setScreenOrientation(o.$1);
                  await SystemChrome.setPreferredOrientations(switch (o.$1) {
                    'auto' => DeviceOrientation.values,
                    'landscape' => const [
                        DeviceOrientation.landscapeLeft,
                        DeviceOrientation.landscapeRight,
                      ],
                    _ => const [
                        DeviceOrientation.portraitUp,
                        DeviceOrientation.portraitDown,
                      ],
                  });
                  if (ctx.mounted) Navigator.of(ctx).pop();
                },
              ),
            const Divider(height: 1),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 10, 16, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('强调色',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              ),
            ),
            Wrap(
              spacing: 14,
              runSpacing: 10,
              children: [
                for (final a in whaleAccents)
                  GestureDetector(
                    onTap: () async {
                      WhaleTheme.accent.value = a;
                      await Store.setThemeAccent(a.id);
                      if (ctx.mounted) Navigator.of(ctx).pop();
                    },
                    child: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: a.color,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: a.id == WhaleTheme.accent.value.id
                              ? WhaleColors.textPrimary
                              : Colors.transparent,
                          width: 2,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 14),
          ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final content = SafeArea(
      top: true,
      bottom: false,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.gutter,
          8,
          AppSpacing.gutter,
          24,
        ),
        children: [
          Text(
            '选项',
            style: TextStyle(
              fontSize: 26,
              fontWeight: FontWeight.w700,
              color: WhaleColors.textPrimary,
            ),
          ),
          const SizedBox(height: 12),
          // 账户入口只有这一张卡：点进去是 DSH 账户（登录 / Key / 余额），
          // 不再把余额摊在选项页，也不再把「添加账户」指向模型页
          OverviewCard(
            leading: const OverviewGlyph(Icons.account_circle_outlined),
            title: _apiKey.isEmpty ? '登录 DSH' : 'DSH 账户',
            subtitle: _apiKey.isEmpty
                ? '填写 DeepSeek API Key 后即可对话'
                : '已配置密钥，可查看余额与账户',
            onTap: () => _push(const AccountPage()),
          ),
          const SizedBox(height: 24),
          _Section(
            title: 'AI 与模型',
            children: [
              FeatureCard(
                icon: Icons.add_circle_outline,
                title: '添加模型',
                subtitle: '供应商渠道与默认模型',
                onTap: () => _push(const ModelsPage()),
              ),
            ],
          ),
          const SizedBox(height: 24),
          _Section(
            title: '功能',
            children: [
              FeatureCard(
                icon: Icons.pets_outlined,
                title: '宠物',
                subtitle: '浮在应用上的鲸鲸设置',
                onTap: () => _push(const PetSettingsPage()),
              ),
              FeatureCard(
                icon: Icons.record_voice_over_outlined,
                title: '语音',
                subtitle: '朗读与语速',
                onTap: () => _push(const SpeechSettingsPage()),
              ),
              FeatureCard(
                icon: Icons.forum_outlined,
                title: 'QQ 接入',
                subtitle: '连接远程 OneBot',
                onTap: () => _push(const QqSettingsPage()),
              ),
              FeatureCard(
                icon: Icons.verified_user_outlined,
                title: '系统权限',
                subtitle: '各项功能用到的系统权限',
                onTap: () => _push(const PermissionPage()),
              ),
            ],
          ),
          const SizedBox(height: 24),
          _Section(
            title: '外观',
            children: [
              FeatureCard(
                icon: Icons.palette_outlined,
                title: '外观与主题',
                subtitle: switch (WhaleTheme.mode.value) {
                  WhaleThemeMode.light => '浅色',
                  WhaleThemeMode.dark => '深色',
                  WhaleThemeMode.system => '跟随系统',
                },
                onTap: _pickAppearance,
              ),
            ],
          ),
          const SizedBox(height: 24),
          _Section(
            title: '通用',
            children: [
              FeatureCard(
                icon: Icons.lan_outlined,
                title: '代理地址',
                subtitle: _proxy.isEmpty ? '直连（跟随系统 VPN）' : _proxy,
                onTap: _editProxy,
              ),
              FeatureCard(
                icon: Icons.tune,
                title: '引擎参数',
                subtitle: '自启动与引擎主机设置',
                onTap: () => _push(const EngineParamsPage()),
              ),
            ],
          ),
          const SizedBox(height: 24),
          _Section(
            title: '数据',
            children: [
              FeatureCard(
                icon: Icons.health_and_safety_outlined,
                title: '诊断',
                subtitle: '环境检查',
                onTap: () => _push(const DiagnosePage()),
              ),
              FeatureCard(
                icon: Icons.backup_outlined,
                title: '备份恢复',
                subtitle: '配置备份',
                onTap: () => _push(const BackupPage()),
              ),
              FeatureCard(
                icon: Icons.description_outlined,
                title: '日志',
                subtitle: '历史运行日志',
                onTap: () => _push(const LogsPage()),
              ),
              FeatureCard(
                icon: Icons.storage_outlined,
                title: '存储',
                subtitle: '占用与清理',
                onTap: () => _push(const StoragePage()),
              ),
              FeatureCard(
                icon: Icons.replay_circle_filled_outlined,
                title: '重新展开运行环境',
                subtitle: '环境损坏或更新失败时重建',
                onTap: _rebuildRuntime,
              ),
            ],
          ),
          const SizedBox(height: 24),
          _Section(
            title: '关于',
            children: [
              FeatureCard(
                icon: Icons.info_outline,
                title: '关于鲸坞',
                subtitle: '版本与开源说明',
                onTap: () => _push(const AboutPage()),
              ),
            ],
          ),
          const SizedBox(height: 24),
          Center(
            child: Text(
              kAppBuild > 0
                  ? 'v$kAppVersion · build $kAppBuild'
                  : 'v$kAppVersion',
              style: TextStyle(fontSize: 11, color: WhaleColors.textGrey),
            ),
          ),
        ],
      ),
    );
    return AppBackground(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: content,
        ),
      ),
    );
  }
}

/// 一组设置：组标题 + 两列等宽磁贴
class _Section extends StatelessWidget {
  final String title;
  final List<Widget> children;

  const _Section({required this.title, required this.children});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        SectionTitle(title),
        // 单条目分组用整行，多条目才用两列网格，避免半宽卡配空右栏
        if (children.length == 1)
          children.first
        else
          TileGrid(children: children),
      ],
    );
  }
}
