import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import '../design/components/tile_grid.dart';
import '../design/tokens/radius.dart';
import '../design/tokens/spacing.dart';
import '../service/manager.dart';
import '../container/runtime_env.dart';
import '../service/manifest.dart';
import '../store.dart';
import '../theme.dart';
import '../util/share.dart';
import '../version.dart';
import 'accounting_page.dart';
import 'diagnose_page.dart';
import 'help_page.dart';
import 'jobs_page.dart';
import 'logs_page.dart';
import 'phone_control_page.dart';
import 'pty_terminal_page.dart';
import 'resources_page.dart';
import 'schedules_page.dart';
import 'share_page.dart';
import 'skills_page.dart';
import 'workspace_files_page.dart';
import 'workspaces_page.dart';

/// 鲸坞页：附加服务的状态卡片 + 其他全部功能
///
/// 这里不再放 DSH 的启动卡片——引擎已经改成打开应用自动启动，启动按钮是多余的。
/// 附加服务（llama、AstrBot）各自一张卡，按需启停；远程 QQ 只显示连接状态，
/// 配置入口统一在选项页「功能 › QQ 接入」，一页只留一处可点的入口。
/// 全部功能用 `TileGrid`（两列等宽、同行等高，见 `lib/design/components/tile_grid.dart`），
/// 没有服务时不画空卡，直接进功能网格。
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

  /// 已安装的服务（只给装过的出状态卡片）
  List<ServiceManifest> _visibleManifests = [];

  @override
  void initState() {
    super.initState();
    _loadPrefs();
    ServiceManager.instance.tick.addListener(_onTick);
  }

  Future<void> _loadPrefs() async {
    // 先确保服务清单初始化：直接进鲸坞页时 manifests 可能还是空的
    await ServiceManager.instance.init();
    final ws = await Store.qqWs();
    final visible = <ServiceManifest>[];
    for (final m in ServiceManager.instance.manifests) {
      if (m.id == 'dsh' || !m.showCard) continue;
      if (await _installed(m, ws)) visible.add(m);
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

  Future<void> _toggle(ServiceManifest m, bool running) async {
    if (_busy) return;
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

  Future<void> _push(Widget page) async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => page));
  }

  /// 只有装过的服务才出卡片：远程 QQ 看配置，本地服务看清单里的 detect 规则
  Future<bool> _installed(ServiceManifest m, String qqWs) async {
    if (ServiceManager.instance.phaseOf(m.id) == ServicePhase.running)
      return true;
    if (m.runtime == 'remote') return qqWs.isNotEmpty;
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
              AppSpacing.gutter,
              12,
              AppSpacing.gutter,
              24,
            ),
            children: [
              Text(
                '鲸坞',
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w700,
                  color: WhaleColors.textPrimary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '附加服务与全部功能',
                style: TextStyle(
                  fontSize: 11,
                  color: WhaleColors.textGrey,
                ),
              ),
              const SizedBox(height: 16),
              if (_busy)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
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
                      const SizedBox(width: 8),
                      Text(
                        _busyText,
                        style: TextStyle(
                          fontSize: 11,
                          color: WhaleColors.textGrey,
                        ),
                      ),
                    ],
                  ),
                ),
              // 没有已安装的附加服务时不画任何卡片：空壳卡点了没反应，
              // 白白占掉首屏（空横杆卡）。有服务才逐个出状态卡
              for (final m in manifests) ...[
                _serviceCard(m),
                const SizedBox(height: 12),
              ],
              if (manifests.isNotEmpty) const SizedBox(height: 8),
              const SectionTitle('全部功能'),
              TileGrid(
                children: [
                  FeatureCard(
                    icon: Icons.extension_outlined,
                    title: '资源与插件',
                    subtitle: '插件市场、已装插件、镜像',
                    onTap: () => _push(
                      ResourcesPage(
                        onBack: () {
                          Navigator.of(context).pop();
                        },
                      ),
                    ),
                  ),
                  FeatureCard(
                    icon: Icons.terminal,
                    title: '终端',
                    subtitle: '工作区里的 shell',
                    onTap: () => _push(
                      PtyTerminalPage(
                        onBack: () {
                          Navigator.of(context).pop();
                        },
                      ),
                    ),
                  ),
                  FeatureCard(
                    icon: Icons.receipt_long_outlined,
                    title: '账本',
                    subtitle: '按余额观测的消费记录',
                    onTap: () => _push(
                      AccountingPage(
                        onBack: () {
                          Navigator.of(context).pop();
                        },
                      ),
                    ),
                  ),
                  FeatureCard(
                    icon: Icons.auto_awesome,
                    title: '技能',
                    subtitle: '已安装的技能包与说明',
                    onTap: () => _push(const SkillsPage()),
                  ),
                  FeatureCard(
                    icon: Icons.photo_library_outlined,
                    title: '产出的文件',
                    subtitle: '生成目录里的图片与文档',
                    onTap: () => _push(
                      const WorkspaceFilesPage(initialPath: 'generated'),
                    ),
                  ),
                  FeatureCard(
                    icon: Icons.ios_share,
                    title: '分享对话',
                    subtitle: '把当前会话发布成只读链接',
                    onTap: () => _push(const SharePage()),
                  ),
                  FeatureCard(
                    icon: Icons.qr_code_2,
                    title: '分享配置',
                    subtitle: '把外观与行为设置导出为文本',
                    onTap: _shareConfig,
                  ),
                  FeatureCard(
                    icon: Icons.schedule_outlined,
                    title: '自动化任务',
                    subtitle: '定时把指令送进新会话',
                    onTap: () => _push(const SchedulesPage()),
                  ),
                  FeatureCard(
                    icon: Icons.work_outline,
                    title: '工作区',
                    subtitle: '注册目录，并从这里新建会话',
                    onTap: () => _push(const WorkspacesPage()),
                  ),
                  FeatureCard(
                    icon: Icons.folder_open_outlined,
                    title: '工作区文件',
                    subtitle: '浏览当前会话工作区',
                    onTap: () => _push(const WorkspaceFilesPage()),
                  ),
                  FeatureCard(
                    icon: Icons.task_alt_outlined,
                    title: '后台任务',
                    subtitle: '当前会话里挂起的任务',
                    onTap: () => _push(const JobsPage()),
                  ),
                  FeatureCard(
                    icon: Icons.accessible_forward,
                    title: '手机操控',
                    subtitle: '开启无障碍后由引擎读屏与操作',
                    onTap: () => _push(const PhoneControlPage()),
                  ),
                  FeatureCard(
                    icon: Icons.health_and_safety_outlined,
                    title: '诊断与日志',
                    subtitle: '排查问题时看这里',
                    onTap: () => _push(const DiagnosePage()),
                  ),
                  FeatureCard(
                    icon: Icons.menu_book_outlined,
                    title: '使用说明',
                    subtitle: '常用操作与常见情况',
                    onTap: () => _push(const HelpPage()),
                  ),
                ],
              ),
            ],
          ),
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
        ? (_qqWs.isEmpty ? '远程协议端' : '远程协议端 · $_qqWs')
        : (running ? '运行中' : (starting ? '处理中' : '未启动'));
    final port = ServiceManager.instance.portOf(m.id);
    return Material(
      color: WhaleColors.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.tile),
        side: BorderSide(color: WhaleColors.divider),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
        child: Row(
          children: [
            Icon(
              Icons.hub_outlined,
              size: 20,
              color: running ? WhaleColors.ok : WhaleColors.blue,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    m.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: WhaleColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    port > 0 ? '$statusText · $port' : statusText,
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
            // 远程协议端没有本地进程可启停，配置入口统一在选项页，这里只报状态
            if (remote)
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Text(
                  '在选项 · 功能里配置',
                  style: TextStyle(fontSize: 11, color: WhaleColors.textGrey),
                ),
              )
            else
              FilledButton.tonal(
                onPressed: starting ? null : () => _toggle(m, running),
                child: Text(running ? '停止' : '启动'),
              ),
          ],
        ),
      ),
    );
  }
}
