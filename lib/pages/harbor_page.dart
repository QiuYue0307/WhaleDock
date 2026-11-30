import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import '../container/dsh_service.dart';
import '../container/engine_service.dart';
import '../service/manager.dart';
import '../container/runtime_env.dart';
import '../service/manifest.dart';
import '../store.dart';
import '../theme.dart';
import '../theme/tokens.dart';
import '../util/share.dart';
import '../version.dart';
import 'about_page.dart';
import 'accounting_page.dart';
import 'backup_page.dart';
import 'diagnose_page.dart';
import 'dsh_page.dart';
import 'engine_params_page.dart';
import 'logs_page.dart';
import 'onboarding_page.dart';
import 'help_page.dart';
import 'jobs_page.dart';
import 'schedules_page.dart';
import 'share_page.dart';
import 'skills_page.dart';
import 'workspace_files_page.dart';
import 'workspaces_page.dart';
import 'permission_page.dart';
import 'phone_control_page.dart';
import 'pet_settings_page.dart';
import 'pty_terminal_page.dart';
import 'qq_settings_page.dart';
import 'resources_page.dart';
import 'speech_settings_page.dart';
import 'storage_page.dart';
import 'workbench_page.dart';

/// 鲸坞页：附加服务的启动卡片 + 其他全部功能
///
/// 这里不再放 DSH 的启动卡片——引擎已经改成打开应用自动启动，启动按钮是多余的。
/// 附加服务（llama、AstrBot、QQ 接入）仍然各自一张卡，按需启停。
class HarborPage extends StatefulWidget {
  const HarborPage({super.key});

  @override
  State<HarborPage> createState() => _HarborPageState();
}

class _HarborPageState extends State<HarborPage> {
  bool _busy = false;
  String _busyText = '';

  /// 远程 QQ 是否配过地址：配过才在附加服务里给它一张卡
  String _qqWs = '';

  /// 已安装的服务（只给装过的出启动卡片）
  List<ServiceManifest> _visibleManifests = [];

  @override
  void initState() {
    super.initState();
    _loadPrefs();
    ServiceManager.instance.tick.addListener(_onTick);
  }

  Future<void> _loadPrefs() async {
    final ws = await Store.qqWs();
    final visible = <ServiceManifest>[];
    for (final m in ServiceManager.instance.manifests) {
      if (m.id == 'dsh' || !m.showCard) continue;
      if (await _installed(m)) visible.add(m);
    }
    if (!mounted) return;
    setState(() {
      _qqWs = ws.trim();
      _visibleManifests = visible;
    });
  }

  void _onTick() {
    if (mounted) _loadPrefs();
  }

  @override
  void dispose() {
    ServiceManager.instance.tick.removeListener(_onTick);
    super.dispose();
  }

  Future<void> _toggle(ServiceManifest m, bool running, bool remote) async {
    if (_busy) return;
    if (remote) {
      // 远程协议端没有本地进程，卡片点开去配置/测试
      await Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => const QqSettingsPage()));
      await _loadPrefs();
      return;
    }
    setState(() {
      _busy = true;
      _busyText = running ? '正在停止 ${m.name}' : '正在启动 ${m.name}';
    });
    final r = running
        ? await ServiceManager.instance.stop(m)
        : await ServiceManager.instance.start(m);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!r.ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${m.name} ${running ? '停止' : '启动'}失败'),
          action: SnackBarAction(
            label: '看日志',
            onPressed: () => Navigator.of(
              context,
            ).push(MaterialPageRoute<void>(builder: (_) => const LogsPage())),
          ),
        ),
      );
    }
  }

  Future<void> _openWorkbench() async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => const WorkbenchPage()));
  }

  Future<void> _push(Widget page) async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => page));
  }

  @override
  Widget build(BuildContext context) {
    final manifests = _visibleManifests;
    return ListenableBuilder(
      listenable: ServiceManager.instance.tick,
      // 横屏下内容居中限宽：一行拉太长难读，居中后像一本翻开的册子
      builder: (context, _) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(
              WD.pagePadding,
              WD.gap12,
              WD.pagePadding,
              WD.gap24,
            ),
            children: [
              Text(
                '鲸坞',
                style: TextStyle(
                  fontSize: WD.fontTitle,
                  fontWeight: FontWeight.w700,
                  color: WhaleColors.textPrimary,
                ),
              ),
              const SizedBox(height: WD.gap4),
              Text(
                '附加服务与全部功能',
                style: TextStyle(
                  fontSize: WD.fontAux,
                  color: WhaleColors.textGrey,
                ),
              ),
              const SizedBox(height: WD.gap16),
              _engineCard(),
              const SizedBox(height: WD.cardGap),
              if (_busy)
                Padding(
                  padding: const EdgeInsets.only(bottom: WD.gap12),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: WhaleColors.blue,
                        ),
                      ),
                      const SizedBox(width: WD.gap8),
                      Text(
                        _busyText,
                        style: TextStyle(
                          fontSize: WD.fontAux,
                          color: WhaleColors.textGrey,
                        ),
                      ),
                    ],
                  ),
                ),
              if (manifests.isEmpty && _qqWs.isEmpty)
                _card(
                  child: Text(
                    '附加服务安装后显示于此',
                    style: TextStyle(
                      fontSize: WD.fontAux,
                      color: WhaleColors.textGrey,
                    ),
                  ),
                )
              else
                for (final m in manifests) ...[
                  _serviceCard(m),
                  const SizedBox(height: WD.cardGap),
                ],
              if (_qqWs.isNotEmpty) ...[
                _remoteQqCard(),
                const SizedBox(height: WD.cardGap),
              ],
              const SizedBox(height: WD.gap8),
              Text(
                '全部功能',
                style: TextStyle(
                  fontSize: WD.fontAux,
                  fontWeight: FontWeight.w600,
                  color: WhaleColors.textGrey,
                ),
              ),
              const SizedBox(height: WD.gap8),
              _card(
                child: Column(
                  children: [
                    _row(
                      Icons.settings_suggest_outlined,
                      '引擎与运行环境',
                      '部署、日志、端口与自检',
                      () {
                        _push(
                          DshPage(
                            runner: RealRunner(),
                            onOpenWorkbench: _openWorkbench,
                            onOpenResources: () => _push(
                              ResourcesPage(
                                onBack: () {
                                  Navigator.of(context).pop();
                                },
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                    _divider(),
                    _row(
                      Icons.extension_outlined,
                      '资源与插件',
                      '插件市场、已装插件、镜像',
                      () => _push(
                        ResourcesPage(
                          onBack: () {
                            Navigator.of(context).pop();
                          },
                        ),
                      ),
                    ),
                    _divider(),
                    _row(
                      Icons.desktop_windows_outlined,
                      '网页工作台',
                      '内嵌 DSH 网页版',
                      _openWorkbench,
                    ),
                    _divider(),
                    _row(
                      Icons.terminal,
                      '终端',
                      '工作区里的 shell',
                      () => _push(
                        PtyTerminalPage(
                          onBack: () {
                            Navigator.of(context).pop();
                          },
                        ),
                      ),
                    ),
                    _divider(),
                    _row(
                      Icons.receipt_long_outlined,
                      '账本',
                      '按余额观测的消费记录',
                      () => _push(
                        AccountingPage(
                          onBack: () {
                            Navigator.of(context).pop();
                          },
                        ),
                      ),
                    ),
                    _divider(),
                    _row(
                      Icons.pets_outlined,
                      '宠物',
                      '浮在首页的小鲸鲸',
                      () => _push(const PetSettingsPage()),
                    ),
                    _divider(),
                    _row(
                      Icons.record_voice_over_outlined,
                      '语音',
                      '朗读与语速',
                      () => _push(const SpeechSettingsPage()),
                    ),
                    _divider(),
                    _row(
                      Icons.forum_outlined,
                      'QQ 接入',
                      '连接远程 OneBot',
                      () async {
                        await _push(const QqSettingsPage());
                        await _loadPrefs();
                      },
                    ),
                    _divider(),
                    _row(
                      Icons.inventory_2_outlined,
                      '存储与备份',
                      '占用、清理、导入导出',
                      () => _push(const StoragePage()),
                    ),
                    _divider(),
                    _row(
                      Icons.tune,
                      '引擎参数',
                      '子代理、循环与权限设置',
                      () => _push(const EngineParamsPage()),
                    ),
                    _divider(),
                    _row(
                      Icons.auto_awesome,
                      '技能',
                      '已安装的技能包与说明',
                      () => _push(const SkillsPage()),
                    ),
                    _divider(),
                    _row(
                      Icons.photo_library_outlined,
                      '产出的文件',
                      '生成目录里的图片与文档',
                      () => _push(
                        const WorkspaceFilesPage(initialPath: 'generated'),
                      ),
                    ),
                    _divider(),
                    _row(
                      Icons.ios_share,
                      '分享对话',
                      '把当前会话发布成只读链接',
                      () => _push(const SharePage()),
                    ),
                    _divider(),
                    _row(
                      Icons.qr_code_2,
                      '分享配置',
                      '把外观与行为设置导出为文本',
                      _shareConfig,
                    ),
                    _divider(),
                    _row(
                      Icons.schedule_outlined,
                      '自动化任务',
                      '定时把指令送进新会话',
                      () => _push(const SchedulesPage()),
                    ),
                    _divider(),
                    _row(
                      Icons.work_outline,
                      '工作区',
                      '注册目录，并从这里新建会话',
                      () => _push(const WorkspacesPage()),
                    ),
                    _divider(),
                    _row(
                      Icons.folder_open_outlined,
                      '工作区文件',
                      '浏览当前会话工作区',
                      () => _push(const WorkspaceFilesPage()),
                    ),
                    _divider(),
                    _row(
                      Icons.task_alt_outlined,
                      '后台任务',
                      '当前会话里挂起的任务',
                      () => _push(const JobsPage()),
                    ),
                    _divider(),
                    _row(
                      Icons.accessible_forward,
                      '手机操控',
                      '开启无障碍后由引擎读屏与操作',
                      () => _push(const PhoneControlPage()),
                    ),
                    _divider(),
                    _row(
                      Icons.verified_user_outlined,
                      '系统权限',
                      '通知、电池、悬浮窗、自启动、无障碍',
                      () => _push(const PermissionPage()),
                    ),
                    _divider(),
                    _row(
                      Icons.subject_outlined,
                      '引擎日志',
                      'DSH 启动与运行输出',
                      () => _push(const LogsPage()),
                    ),
                    _divider(),
                    _row(
                      Icons.health_and_safety_outlined,
                      '诊断与日志',
                      '排查问题时看这里',
                      () => _push(const DiagnosePage()),
                    ),
                    _divider(),
                    _row(
                      Icons.menu_book_outlined,
                      '使用说明',
                      '常用操作与常见情况',
                      () => _push(const HelpPage()),
                    ),
                    _divider(),
                    _row(
                      Icons.auto_awesome_outlined,
                      '新手引导',
                      '重看权限与搭建说明',
                      () => _push(
                        OnboardingPage(
                          onDone: () => Navigator.of(context).pop(),
                        ),
                      ),
                    ),
                    _divider(),
                    _row(
                      Icons.info_outline,
                      '关于',
                      '版本、许可与致谢',
                      () => _push(const AboutPage()),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 只有装过的服务才出卡片：远程 QQ 看配置，本地服务看清单里的 detect 规则
  Future<bool> _installed(ServiceManifest m) async {
    if (ServiceManager.instance.phaseOf(m.id) == ServicePhase.running)
      return true;
    if (m.runtime == 'remote') return _qqWs.isNotEmpty;
    final home = await RuntimeEnv.instance.homePath();
    for (final d in m.detect) {
      final rel = d['path'] ?? '';
      if (rel.isEmpty) continue;
      final exists = (d['type'] ?? 'dir') == 'file'
          ? await File('$home/$rel').exists()
          : await Directory('$home/$rel').exists();
      if (exists) return true;
    }
    return false;
  }

  /// 引擎卡：DSH 不放附加服务列表里，但状态与启停要一眼可见
  Widget _engineCard() {
    final phase = ServiceManager.instance.phaseOf('dsh');
    final running = phase == ServicePhase.running;
    final busy =
        phase == ServicePhase.starting || phase == ServicePhase.stopping;
    final statusText = switch (phase) {
      ServicePhase.running => '运行中',
      ServicePhase.starting => '启动中',
      ServicePhase.stopping => '停止中',
      _ => '未启动',
    };
    final port = ServiceManager.instance.portOf('dsh');
    return _card(
      child: Row(
        children: [
          Icon(
            Icons.dns_outlined,
            size: 20,
            color: running ? WhaleColors.ok : WhaleColors.blue,
          ),
          const SizedBox(width: WD.gap12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'DSH 引擎',
                  style: TextStyle(
                    fontSize: WD.fontBody,
                    fontWeight: FontWeight.w600,
                    color: WhaleColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  port > 0 ? '$statusText · $port' : statusText,
                  style: TextStyle(
                    fontSize: WD.fontAux,
                    color: WhaleColors.textGrey,
                  ),
                ),
              ],
            ),
          ),
          if (running)
            TextButton(onPressed: _openWorkbench, child: const Text('打开')),
          FilledButton.tonal(
            onPressed: busy ? null : () => _toggleEngine(running),
            child: Text(running ? '停止' : '启动'),
          ),
        ],
      ),
    );
  }

  /// 分享配置：只导外观与行为设置，不含钥匙、令牌
  Future<void> _shareConfig() async {
    final alias = await Store.userAlias();
    final petSize = await Store.petSize();
    final petQuiet = await Store.petQuiet();
    final petSnap = await Store.petSnap();
    final petAvoid = await Store.petAvoidKeyboard();
    final notifyReply = await Store.notifyReply();
    final autoStart = await Store.autoStart();
    final landscape = await Store.landscapeOnly();
    final payload = <String, dynamic>{
      'app': 'whaledock',
      'version': kAppVersion,
      'alias': alias,
      'accent': WhaleTheme.accent.value.id,
      'themeMode': WhaleTheme.mode.value.name,
      'petSize': petSize,
      'petQuiet': petQuiet,
      'petSnap': petSnap,
      'petAvoidKeyboard': petAvoid,
      'notifyReply': notifyReply,
      'autoStart': autoStart,
      'landscapeOnly': landscape,
    };
    await Share.text('鲸坞配置\n${jsonEncode(payload)}');
  }

  Future<void> _toggleEngine(bool running) async {
    if (running) {
      await EngineService.instance.stop();
      return;
    }
    final r = await EngineService.instance.start();
    if (!mounted || r.ok) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(r.error),
        action: SnackBarAction(
          label: '看日志',
          onPressed: () => Navigator.of(
            context,
          ).push(MaterialPageRoute<void>(builder: (_) => const LogsPage())),
        ),
      ),
    );
  }

  Widget _serviceCard(ServiceManifest m) {
    final phase = ServiceManager.instance.phaseOf(m.id);
    final running = phase == ServicePhase.running;
    final starting =
        phase == ServicePhase.starting || phase == ServicePhase.stopping;
    final remote = m.runtime == 'remote';
    final statusText = remote
        ? '远程（已配置地址）'
        : (running ? '运行中' : (starting ? '处理中' : '未启动'));
    final port = ServiceManager.instance.portOf(m.id);
    return _card(
      child: Row(
        children: [
          Icon(
            Icons.hub_outlined,
            size: 20,
            color: running ? WhaleColors.ok : WhaleColors.blue,
          ),
          const SizedBox(width: WD.gap12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  m.name,
                  style: TextStyle(
                    fontSize: WD.fontBody,
                    fontWeight: FontWeight.w600,
                    color: WhaleColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  port > 0 ? '$statusText · $port' : statusText,
                  style: TextStyle(
                    fontSize: WD.fontAux,
                    color: WhaleColors.textGrey,
                  ),
                ),
              ],
            ),
          ),
          if (running && m.webui)
            TextButton(onPressed: _openWorkbench, child: const Text('打开')),
          FilledButton.tonal(
            onPressed: starting ? null : () => _toggle(m, running, remote),
            child: Text(remote ? '配置' : (running ? '停止' : '启动')),
          ),
        ],
      ),
    );
  }

  Widget _remoteQqCard() {
    return _card(
      child: Row(
        children: [
          Icon(Icons.forum_outlined, size: 20, color: WhaleColors.blue),
          const SizedBox(width: WD.gap12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'QQ 接入（远程）',
                  style: TextStyle(
                    fontSize: WD.fontBody,
                    fontWeight: FontWeight.w600,
                    color: WhaleColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _qqWs,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: WD.fontAux,
                    color: WhaleColors.textGrey,
                  ),
                ),
              ],
            ),
          ),
          FilledButton.tonal(
            onPressed: () async {
              await _push(const QqSettingsPage());
              await _loadPrefs();
            },
            child: const Text('配置'),
          ),
        ],
      ),
    );
  }

  Widget _card({required Widget child}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(WD.gap12),
      decoration: BoxDecoration(
        color: WhaleColors.surface,
        borderRadius: BorderRadius.circular(WD.cardRadius),
      ),
      child: child,
    );
  }

  Widget _divider() => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Divider(height: 1, color: WhaleColors.divider),
  );

  Widget _row(
    IconData icon,
    String title,
    String subtitle,
    VoidCallback onTap,
  ) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: WD.gap12),
        child: Row(
          children: [
            Icon(icon, size: 20, color: WhaleColors.blue),
            const SizedBox(width: WD.gap12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: WD.fontBody,
                      color: WhaleColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: WD.fontAux,
                      color: WhaleColors.textGrey,
                    ),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right, size: 18, color: WhaleColors.textGrey),
          ],
        ),
      ),
    );
  }
}
