import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../container/container_runner.dart';
import '../service/manager.dart';
import '../store.dart';
import '../model/mirrors.dart';
import 'installed_plugins_page.dart';
import 'market_page.dart';
import 'sources_page.dart';
import '../theme.dart';
import '../widgets/task_progress.dart';
import '../util/log_archive.dart';

/// 资源页：仅负责下载与安装，启停操作在「鲸坞」首页
class ResourcesPage extends StatefulWidget {
  final VoidCallback onBack;
  const ResourcesPage({super.key, required this.onBack});

  @override
  State<ResourcesPage> createState() => _ResourcesPageState();
}

class _ResourcesPageState extends State<ResourcesPage> {
  String _mirror = '';
  String _engine = 'lagrange';
  String _npm = '';
  bool _testing = false;
  bool _testingNpm = false;
  final Map<String, int?> _speed = {};
  final Map<String, int?> _npmSpeed = {};

  @override
  void initState() {
    super.initState();
    Store.ghProxy().then((v) {
      if (mounted) setState(() => _mirror = v);
    });
    Store.engine().then((v) {
      if (mounted) setState(() => _engine = v);
    });
    Store.npmRegistry().then((v) {
      if (mounted) setState(() => _npm = v);
    });
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        backgroundColor: WhaleColors.bg,
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: widget.onBack,
          ),
          title: const Text('资源', style: TextStyle(fontSize: 18)),
          actions: [
            // 下载源放在与标题同高的右上角：它是「配一次就不动」的东西，
            // 不该占一个选项卡的位置
            IconButton(
              tooltip: '下载源',
              icon: const Icon(Icons.download_outlined),
              onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => const SourcesPage())),
            ),
          ],
          bottom: const TabBar(
            labelStyle: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            unselectedLabelStyle: TextStyle(fontSize: 13),
            tabs: [
              Tab(text: '插件市场'),
              Tab(text: '已安装插件'),
              Tab(text: '其他'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            const MarketPage(embedded: true),
            const InstalledPluginsPage(embedded: true),
            _otherTab(context),
          ],
        ),
      ),
    );
  }

  /// 第三个选项卡：AI 服务、附加框架、QQ 协议端
  ///
  /// DSH 插件与 DSH 本身关系最近，所以在第一、二个选项卡；
  /// 协议端与框架属于附加内容，放这里
  /// 通用安装：只按清单里的 install 脚本跑，不写死任何服务名
  Future<void> _installManifest(BuildContext context, dynamic m) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('安装 ${m.name}'),
        content: Text(
          '${m.sizeHint.isEmpty ? '' : '${m.sizeHint}，'}安装过程需要联网。',
          style: const TextStyle(fontSize: 13, height: 1.5),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('开始安装')),
        ],
      ),
    );
    if (ok != true) return;
    final args = (m.installArgs as List).join(' ');
    await _runWithLog(
      context,
      title: '安装 ${m.name}',
      cmd: 'cd \$FILES_DIR/app-runtime && bash ${m.installScript} $args',
      timeout: const Duration(minutes: 60),
    );
  }

  Widget _otherTab(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        Text('安装完成后在「鲸坞」首页使用卡片按钮启停',
            style: TextStyle(fontSize: 11, color: WhaleColors.textGrey)),
        const SizedBox(height: 14),
        _sectionTitle('AI 服务'),
        _card(Column(children: [
          _link(
            icon: Icons.memory_outlined,
            title: 'llama.cpp',
            subtitle: '本地模型推理服务，自带聊天界面；装好后在首页启动，工作台直接对话',
            onTap: () => _installLlama(context),
          ),
          // 清单里新增的服务自动出现在这里：加服务只改 json，不改代码
          for (final m in ServiceManager.instance.manifests.where(
              (m) => m.category == 'ai' && m.id != 'llama'))
            _link(
              icon: Icons.add_circle_outline,
              title: m.name,
              subtitle: m.sizeHint.isEmpty ? '按服务清单安装' : m.sizeHint,
              onTap: () => _installManifest(context, m),
            ),
        ])),
        const SizedBox(height: 18),
        _sectionTitle('附加框架'),
        _card(_link(
          icon: Icons.smart_toy_outlined,
          title: 'AstrBot',
          subtitle: '聊天机器人框架，安装后在工作台单独开一个页面',
          onTap: () => _installAstrBot(context),
        )),
        const SizedBox(height: 18),
        _sectionTitle('QQ 协议端'),
        _card(Column(children: [
          for (final e in kEngines) ...[
            _link(
              icon: Icons.forum_outlined,
              title: e.name,
              subtitle: e.status == 'archived'
                  ? '已停止维护'
                  : (e.status == 'private' ? '上游私有' : e.summary),
              onTap: () => _installEngine(context, e),
            ),
            if (e != kEngines.last)
              const Divider(height: 1, indent: 52, endIndent: 12),
          ],
        ])),
      ],
    );
  }

  Widget _sectionTitle(String s) => Padding(
        padding: const EdgeInsets.only(left: 4, bottom: 8),
        child: Text(s,
            style: TextStyle(
                fontSize: 12,
                color: WhaleColors.textGrey,
                fontWeight: FontWeight.w600)),
      );

  /// 三列紧凑格子
  Widget _grid(List<Widget> children) {
    return LayoutBuilder(builder: (context, c) {
      const gap = 8.0;
      final w = (c.maxWidth - gap * 2) / 3;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final child in children) SizedBox(width: w, child: child),
        ],
      );
    });
  }

  Widget _mirrorBlock(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _grid([
          for (final m in kMirrors)
            _Tile(
              title: m.label,
              sub: _speedLabel(m.label),
              selected: _mirror == m.value,
              onTap: () async {
                await Store.setGhProxy(m.value);
                if (!mounted) return;
                setState(() => _mirror = m.value);
                _toast(context, '已切换至 ${m.label}');
              },
            ),
        ]),
        const SizedBox(height: 10),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            OutlinedButton.icon(
              onPressed: _testing ? null : () => _testAll(context),
              icon: _testing
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.speed, size: 16),
              label: Text(_testing ? '测速中…' : '逐个测速'),
            ),
            const SizedBox(width: 8),
            if (_testing)
              Text('正在逐个测速',
                  style: TextStyle(fontSize: 11, color: WhaleColors.textGrey)),
          ],
        ),
      ],
    );
  }

  String _speedLabel(String label) {
    if (!_speed.containsKey(label)) return '';
    final ms = _speed[label];
    if (ms == null) return '不可用';
    return '${ms}ms';
  }

  Future<int?> _ping(String base) async {
    const path =
        'https://raw.githubusercontent.com/octocat/Hello-World/master/README';
    final url = base.isEmpty ? path : '$base/$path';
    final sw = Stopwatch()..start();
    try {
      final r = await http
          .get(Uri.parse(url))
          .timeout(const Duration(seconds: 6));
      if (r.statusCode != 200) return null;
      sw.stop();
      return sw.elapsedMilliseconds;
    } catch (_) {
      return null;
    }
  }

  Future<void> _testAll(BuildContext context) async {
    setState(() => _testing = true);
    String bestLabel = '';
    String bestValue = '';
    var bestMs = 1 << 30;
    for (final m in kMirrors) {
      final ms = await _ping(m.value);
      if (!mounted) return;
      setState(() => _speed[m.label] = ms);
      if (ms != null && ms < bestMs) {
        bestMs = ms;
        bestLabel = m.label;
        bestValue = m.value;
      }
    }
    if (!mounted) return;
    setState(() => _testing = false);
    if (bestLabel.isNotEmpty) {
      await Store.setGhProxy(bestValue);
      if (!mounted) return;
      setState(() => _mirror = bestValue);
      _toast(context, '已切换至最快的 $bestLabel（${bestMs}ms）');
    } else {
      _toast(context, '所有镜像均不可达，请检查网络连接');
    }
  }

  Widget _npmBlock(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.only(left: 4, bottom: 8),
          child: Text('DSH 依赖的下载源，国内源通常速度更快',
              style: TextStyle(fontSize: 11, color: WhaleColors.textGrey)),
        ),
        _grid([
          for (final m in kNpmRegistries)
            _Tile(
              title: m.label,
              sub: _npmSpeedLabel(m.label),
              selected: _npm == m.value ||
                  (_npm.isEmpty && m.value == kNpmRegistries.first.value),
              onTap: () async {
                await Store.setNpmRegistry(m.value);
                if (!mounted) return;
                setState(() => _npm = m.value);
                _toast(context, '依赖源已切换至 ${m.label}');
              },
            ),
        ]),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: _testingNpm ? null : () => _testNpmAll(context),
          icon: _testingNpm
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.speed, size: 16),
          label: Text(_testingNpm ? '测速中…' : '自动选最快'),
        ),
      ],
    );
  }

  String _npmSpeedLabel(String label) {
    if (!_npmSpeed.containsKey(label)) return '';
    final ms = _npmSpeed[label];
    return ms == null ? '不可用' : '${ms}ms';
  }

  Future<int?> _pingNpm(String base) async {
    final urls = [
      '$base/-/ping',
      '$base/@deepseek-ai/dsh',
    ];
    for (final u in urls) {
      final sw = Stopwatch()..start();
      try {
        final r = await http.get(Uri.parse(u)).timeout(const Duration(seconds: 6));
        if (r.statusCode == 200) {
          sw.stop();
          return sw.elapsedMilliseconds;
        }
      } catch (_) {}
    }
    return null;
  }

  Future<void> _testNpmAll(BuildContext context) async {
    setState(() => _testingNpm = true);
    var bestLabel = '';
    var bestValue = '';
    var bestMs = 1 << 30;
    for (final m in kNpmRegistries) {
      final ms = await _pingNpm(m.value);
      if (!mounted) return;
      setState(() => _npmSpeed[m.label] = ms);
      if (ms != null && ms < bestMs) {
        bestMs = ms;
        bestLabel = m.label;
        bestValue = m.value;
      }
    }
    if (!mounted) return;
    setState(() => _testingNpm = false);
    if (bestLabel.isEmpty) {
      _toast(context, '所有源均不可达，请检查网络连接');
      return;
    }
    await Store.setNpmRegistry(bestValue);
    if (!mounted) return;
    setState(() => _npm = bestValue);
    _toast(context, '最快的是 $bestLabel（${bestMs}ms）');
  }

  Widget _link({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Icon(icon, size: 20, color: WhaleColors.blue),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontSize: 14)),
                  const SizedBox(height: 2),
                  Text(subtitle,
                      style: TextStyle(
                          fontSize: 11, color: WhaleColors.textGrey)),
                ],
              ),
            ),
            Icon(Icons.chevron_right,
                size: 18, color: WhaleColors.textGrey),
          ],
        ),
      ),
    );
  }

  Widget _card(Widget child) => Material(
        color: WhaleColors.surface,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: child,
      );

  void _toast(BuildContext context, String msg) {
    final m = ScaffoldMessenger.of(context);
    m.removeCurrentSnackBar();
    m.showSnackBar(SnackBar(
      content: Text(msg),
      duration: const Duration(milliseconds: 1400),
      behavior: SnackBarBehavior.floating,
    ));
  }

  // ---------- 安装 ----------

  Future<void> _installEngine(BuildContext context, ProtocolEngine e) async {
    if (e.status == 'private') {
      _toast(context, '${e.name} 上游已转为私有，当前无法安装');
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('安装 ${e.name}'),
        content: Text(
          e.needsQQ
              ? '该协议端需要 QQ 客户端，请先将 Linux QQ 安装包导入运行环境再继续'
              : '无需 QQ 客户端，将直接下载安装',
          style: const TextStyle(fontSize: 13),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('开始安装')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    await Store.setEngine(e.id);
    if (!mounted) return;
    setState(() => _engine = e.id);
    await _runWithLog(
      context,
      title: '安装 ${e.name}',
      cmd:
          'cd \$FILES_DIR/app-runtime && WHALEDOCK_QQ_PROVIDER=${e.id} bash qqbot.sh install',
      timeout: const Duration(minutes: 20),
    );
  }

  Future<void> _installLlama(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('安装 llama.cpp'),
        content: const Text(
            '将从 Termux 官方仓库安装推理程序，并下载一个默认小模型（约 1GB，'
            '首次较慢；国内可用「设置 → 网络 → 代理地址」有代理时更快）',
            style: TextStyle(fontSize: 13, height: 1.5)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('开始安装')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    await _runWithLog(
      context,
      title: '安装 llama.cpp',
      cmd: 'cd \$FILES_DIR/app-runtime && bash llama.sh install',
      timeout: const Duration(minutes: 60),
    );
  }

  Future<void> _installAstrBot(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('安装 AstrBot'),
        content: const Text('将克隆仓库并同步依赖，首次执行耗时较长',
            style: TextStyle(fontSize: 13)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('开始安装')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    await _runWithLog(
      context,
      title: '安装 AstrBot',
      cmd: 'cd \$FILES_DIR/app-runtime && bash astrbot.sh install',
      timeout: const Duration(minutes: 30),
    );
  }

  /// 执行过程中持续输出日志，结束后展示结果
  Future<void> _runWithLog(
    BuildContext context, {
    required String title,
    required String cmd,
    required Duration timeout,
  }) async {
    final notifier = ValueNotifier<String>('');
    var closedByUser = false;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dlgCtx) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          height: 210,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TaskProgressPanel(log: notifier),
              const SizedBox(height: 8),
              Expanded(
                child: ValueListenableBuilder<String>(
                  valueListenable: notifier,
                  builder: (context, v, _) => SingleChildScrollView(
                    child: Text(v.isEmpty ? '准备中…' : v,
                        style: const TextStyle(
                            fontSize: 10.5,
                            fontFamily: 'monospace',
                            height: 1.45)),
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              closedByUser = true;
              ContainerRunner.instance.cancel();
              Navigator.of(dlgCtx).pop();
            },
            child: const Text('取消'),
          ),
        ],
      ),
    );
    final r = await ContainerRunner.instance.run(cmd,
        timeout: timeout, onChunk: (c) => notifier.value += c);
    // 安装结果归档：失败也要能去日志页拿到完整输出（之前全无，排障只能重装）
    try {
      await LogArchive.save('engine', 'install', r.output);
      await LogArchive.prune();
    } catch (_) {}
    if (!context.mounted) return;
    // 用户主动取消：不算失败，也不再弹结果框
    if (closedByUser) {
      if (context.mounted) _toast(context, '已取消');
      return;
    }
    Navigator.of(context).pop();
    final done = r.ok && !r.output.contains('[失败]');
    await showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(done ? '$title 完成' : '$title 失败'),
        content: SizedBox(
          height: 200,
          child: SingleChildScrollView(
            child: SelectableText(
              r.output.length > 6000
                  ? r.output.substring(r.output.length - 6000)
                  : r.output,
              style: const TextStyle(
                  fontSize: 10.5, fontFamily: 'monospace', height: 1.45),
            ),
          ),
        ),
        actions: [
          if (done)
            TextButton(
              onPressed: () {
                Navigator.of(context).pop();
                widget.onBack();
              },
              child: const Text('返回鲸坞'),
            ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }
}

/// 紧凑方格按钮：标题 + 一行小字
class _Tile extends StatelessWidget {
  final String title;
  final String sub;
  final bool selected;
  final bool dim;
  final VoidCallback onTap;
  const _Tile({
    required this.title,
    required this.sub,
    required this.onTap,
    this.selected = false,
    this.dim = false,
  });

  @override
  Widget build(BuildContext context) {
    final fg = dim ? WhaleColors.textGrey : WhaleColors.blue;
    return Material(
      color: selected ? WhaleColors.blue.withOpacity(0.10) : Colors.white,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          height: 62,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? WhaleColors.blue : Colors.transparent,
              width: 1.2,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: selected ? WhaleColors.blue : Colors.black87),
              ),
              if (sub.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  sub,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 10, color: fg.withOpacity(0.8)),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
