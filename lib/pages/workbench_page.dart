import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../container/container_runner.dart';
import '../container/engine_service.dart';
import '../container/runtime_env.dart';
import '../store.dart';
import '../theme.dart';
import '../widgets/zoom_sheet.dart';

const String _state = r'$HOME/.whaledock';
const String _rt = r'$FILES_DIR/app-runtime';

/// 工作台的一个页面：DSH 引擎与各附加服务各占一个标签
class WbTab {
  final String id;
  final String name;
  String url;
  WebViewController? controller;
  String error = '';
  bool loading = false;

  /// 标签上的状态点：运行中绿、启动中黄、异常红
  String phase = 'running';

  WbTab({required this.id, required this.name, required this.url});
}

/// 工作台：以标签页形式承载 DSH 与各附加服务的 WebUI
///
/// 用户加这个软件的主要动机是不用浏览器，因此按「浏览器窗口」的思路组织：
/// 顶部一行标签、右上角菜单提供刷新与全屏、整页可缩放，服务停止时对应标签自动收起
class WorkbenchPage extends StatefulWidget {
  /// 每次切回工作台时递增，用于触发重新连接
  final int refreshTick;

  /// 空态下「前往鲸坞」按钮的回调
  final VoidCallback? onGoHome;

  /// 进入/退出全屏时通知外层隐藏底部导航
  final ValueChanged<bool>? onFullscreenChanged;

  const WorkbenchPage({
    super.key,
    this.refreshTick = 0,
    this.onGoHome,
    this.onFullscreenChanged,
  });

  @override
  State<WorkbenchPage> createState() => WorkbenchPageState();
}

class WorkbenchPageState extends State<WorkbenchPage> {
  final List<WbTab> _tabs = [];
  int _index = 0;
  bool _booting = true;
  double _zoom = 0.75;
  bool _fullscreen = false;

  /// 全屏时标题栏是否展开（覆盖层，不占布局）
  bool _showTopBar = false;

  /// 全屏方向
  String _orient = 'auto';

  /// 引擎/服务状态变化时刷新：事件驱动，不再每 5 秒查一遍
  bool _reloading = false;

  @override
  void initState() {
    super.initState();
    EngineService.instance.envTick.addListener(_onEnvChange);
    _reload();
  }

  /// 工作台是否还有可显示的页面（没有的话返回应回首页，而不是毫无反应）
  bool get hasTabs => _tabs.isNotEmpty;

  /// 返回键先作用在当前网页上：网页能后退就后退（登录页 → 上一页），
  /// 退到工作台主页（http://127.0.0.1:PORT）时返回 false，交回上层处理
  Future<bool> handleBack() async {
    if (_tabs.isEmpty) return false;
    final i = _index.clamp(0, _tabs.length - 1);
    final c = _tabs[i].controller;
    if (c == null) return false;
    try {
      if (await c.canGoBack()) {
        await c.goBack();
        return true;
      }
    } catch (_) {}
    return false;
  }

  /// 引擎启停/服务开关后刷新标签，平时不做任何查询
  void _onEnvChange() {
    if (!_booting && !_reloading) _reload();
  }

  @override
  void didUpdateWidget(covariant WorkbenchPage old) {
    super.didUpdateWidget(old);
    if (old.refreshTick != widget.refreshTick) _reload();
  }

  @override
  void dispose() {
    EngineService.instance.envTick.removeListener(_onEnvChange);
    if (_fullscreen) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      SystemChrome.setPreferredOrientations(const []);
    }
    super.dispose();
  }

  bool _reloadPending = false;

  /// 发现当前可打开的页面：引擎与附加服务各自的状态标记决定
  ///
  /// 重入不再直接丢弃：首屏 reload 要串行读多个记号（秒级），期间引擎启停的
  /// envTick 若被吞掉，标签就停在旧状态。这里记 pending，跑完再补一轮。
  Future<void> _reload() async {
    if (_reloading) {
      _reloadPending = true;
      return;
    }
    _reloading = true;
    try {
      do {
        _reloadPending = false;
        await _reloadInner();
      } while (_reloadPending && mounted);
    } finally {
      _reloading = false;
    }
  }

  Future<void> _reloadInner() async {
    _zoom = await Store.workbenchZoom();
    _orient = await Store.workbenchOrientation();
    if (!await RuntimeEnv.instance.ready()) {
      if (!mounted) return;
      setState(() {
        _tabs.clear();
        _booting = false;
      });
      return;
    }

    final found = <WbTab>[];

    // DSH 引擎：地址以运行环境内写入的文件为准，端口变化后旧地址不可用。
    // pid 文件是停止时会被删掉的判据——引擎停了标签就不再出现，页面随之关闭
    final pid = (await ContainerRunner.instance.readFile('$_state/dsh.pid')).trim();
    final url = await ContainerRunner.instance.readFile('$_state/webui_url');
    // 只认 webui_url：停止时它会被清空，而 webui_port 是保留给卡片显示的「上次端口」。
    // 之前拿端口兜底生成地址，引擎停了标签还会被重建，留下一个 ERR_CONNECTION_REFUSED
    if (pid.isNotEmpty && url.isNotEmpty) {
      found.add(WbTab(id: 'dsh', name: 'DSH', url: url));
    }

    // 附加服务：装了才给标签
    final qqState = await ContainerRunner.instance.readFile('$_rt/.qq_state');
    if (qqState.isNotEmpty) {
      final provider =
          (await ContainerRunner.instance.readFile('$_rt/.qq_provider')).trim();
      final port = provider == 'snowluma'
          ? 5099
          : (provider == 'napcat' ? 6099 : 0);
      final label = provider == 'snowluma'
          ? 'SnowLuma'
          : (provider == 'napcat' ? 'NapCat' : 'QQ');
      if (port > 0) {
        found.add(WbTab(id: 'qq', name: label, url: 'http://127.0.0.1:$port/'));
      }
    }
    // AI 服务：llama.cpp 运行中才给标签（自带 WebUI，直接聊天）
    final llamaState =
        await ContainerRunner.instance.readFile('$_rt/.ai_llama_state');
    if (llamaState.trim() == 'running') {
      final port =
          (await ContainerRunner.instance.readFile('$_rt/.ai_llama_port')).trim();
      if (port.isNotEmpty) {
        found.add(WbTab(
            id: 'llama', name: 'llama.cpp', url: 'http://127.0.0.1:$port/'));
      }
    }
    final astState =
        await ContainerRunner.instance.readFile('$_rt/.astrbot_state');
    if (astState.isNotEmpty) {
      found
          .add(WbTab(id: 'astrbot', name: 'AstrBot', url: 'http://127.0.0.1:6185/'));
    }

    if (!mounted) return;
    // 先把每个标签上次记住的地址合并进来，再做「能否复用」的判断——
    // 否则用户手改的地址永远和文件里的不一致，每次都重建 controller、丢登录态
    final prefs = await SharedPreferences.getInstance();
    for (final t in found) {
      final saved = prefs.getString('wb_url_${t.id}');
      if (saved != null && saved.isNotEmpty && saved != t.url) {
        t.url = saved;
      }
    }
    // 复用：地址没变就保留整个旧 WbTab 对象——导航回调闭包绑定的是对象本身，
    // 若只把 controller 抄到新对象上，回调仍写旧对象，错误/loading 永远丢失
    final reused = <WbTab>[];
    for (final t in found) {
      WbTab? old;
      for (final o in _tabs) {
        if (o.id == t.id && o.url == t.url) {
          old = o;
          break;
        }
      }
      reused.add(old ?? t);
    }
    // 新出现的标签（服务刚启动）：自动切过去，用户不用自己找
    final before = _tabs.map((t) => t.id).toSet();
    final fresh = reused.indexWhere((t) => !before.contains(t.id));
    setState(() {
      _tabs
        ..clear()
        ..addAll(reused);
      _booting = false;
      if (fresh >= 0) {
        _index = fresh;
      } else if (_index >= _tabs.length) {
        _index = _tabs.isEmpty ? 0 : _tabs.length - 1;
      }
    });
    for (final t in _tabs) {
      if (t.controller == null) await _open(t);
    }
  }

  Future<void> _open(WbTab tab) async {
    final controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.white)
      ..setNavigationDelegate(NavigationDelegate(
        onPageStarted: (_) {
          tab.error = '';
          if (mounted) setState(() => tab.loading = true);
        },
        onWebResourceError: (e) {
          if (!mounted) return;
          setState(() {
            tab.error = e.description;
            tab.loading = false;
          });
        },
        onPageFinished: (_) async {
          if (!mounted) return;
          setState(() {
            tab.error = '';
            tab.loading = false;
          });
          await _applyZoom(tab);
        },
      ));
    // 双指放大在 WebView 层直接关掉：viewport 注入是第二道闸，但 DSH 的
    // SPA 加载后可能重设自己的 viewport，两道闸一起才稳。enableZoom 只在
    // Android 控制器上存在，其余平台走页内 viewport
    try {
      final platform = controller.platform;
      // ignore: avoid_dynamic_calls
      await (platform as dynamic).enableZoom(false);
    } catch (_) {}
    tab.controller = controller;
    if (mounted) setState(() => tab.loading = true);
    await controller.loadRequest(Uri.parse(tab.url));
  }

  /// 缩放通过改写 viewport 实现：WebView 不暴露缩放接口，
  /// 改 meta viewport 后整页按比例渲染，字体与控件一起缩放
  ///
  /// 同时把缩放上限钉死在当前比例、并关闭用户缩放：页面里双指捏合会把
  /// 布局撑乱，而真正的缩放入口是菜单里的滑杆，两者不该并存
  Future<void> _applyZoom(WbTab tab) async {
    final c = tab.controller;
    if (c == null) return;
    // viewport 一旦被页面自己重建（SPA 常见）缩放与禁放大都会失效，
    // 所以除了当场改写，还挂一个 MutationObserver 持续把内容压回去
    final js = '''
(function(){
  var want = 'width=device-width, initial-scale=$_zoom, maximum-scale=$_zoom, user-scalable=no';
  function apply(){
    var m = document.querySelector('meta[name=viewport]');
    if (!m) { m = document.createElement('meta'); m.name = 'viewport';
              document.head.appendChild(m); }
    if (m.getAttribute('content') !== want) m.setAttribute('content', want);
  }
  apply();
  if (!window.__whaleZoomWatch) {
    window.__whaleZoomWatch = new MutationObserver(apply);
    window.__whaleZoomWatch.observe(document.head,
      {childList: true, subtree: true, attributes: true, attributeFilter: ['content']});
  }
})();
''';
    try {
      await c.runJavaScript(js);
    } catch (_) {}
  }

  WbTab? get _current =>
      (_index >= 0 && _index < _tabs.length) ? _tabs[_index] : null;

  Future<void> _editUrl(WbTab tab) async {
    final c = TextEditingController(text: tab.url);
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${tab.name} 地址'),
        content: TextField(
          controller: c,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(hintText: 'http://127.0.0.1:3081/'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, c.text.trim()),
            child: const Text('连接'),
          ),
        ],
      ),
    );
    if (v == null || v.isEmpty) return;
    setState(() => tab.url = v);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('wb_url_${tab.id}', v);
    await _open(tab);
  }

  Future<void> _setZoom(double v) async {
    setState(() => _zoom = v);
    await Store.setWorkbenchZoom(v);
    final t = _current;
    if (t != null) await _applyZoom(t);
  }

  /// 缩放：从底部弹出选项条，与「选项 - 工作台设置」同一套样式
  Future<void> _showZoom() async {
    await showZoomSheet(
      context,
      initial: _zoom,
      onCommit: _setZoom,
    );
  }

  Future<void> _toggleFullscreen() async {
    final next = !_fullscreen;
    setState(() => _fullscreen = next);
    widget.onFullscreenChanged?.call(next);
    if (next) {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      await _applyOrientation();
    } else {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      await SystemChrome.setPreferredOrientations(const []);
      if (mounted) setState(() => _showTopBar = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_booting) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2)),
            SizedBox(height: 10),
            Text('正在连接工作台…',
                style: TextStyle(fontSize: 11, color: WhaleColors.textGrey)),
          ],
        ),
      );
    }
    final tab = _current;
    if (tab == null) return _emptyView();

    return Stack(
      children: [
        Column(
          children: [
            // 全屏时标题栏不占位，改为覆盖层，避免挤压网页
            if (!_fullscreen) _topBar(),
            if (tab.error.isNotEmpty) _errorBar(tab),
            Expanded(
              // 切标签给一个极短的淡入：不打断阅读，但能看出「换了一个」
              child: TweenAnimationBuilder<double>(
                key: ValueKey('wb-$_index'),
                tween: Tween<double>(begin: 0.35, end: 1),
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                builder: (context, v, child) =>
                    Opacity(opacity: v, child: child),
                child: IndexedStack(
                  index: _index,
                  children: [
                    for (final t in _tabs)
                      t.controller == null
                          ? const Center(child: CircularProgressIndicator())
                          : WebViewWidget(controller: t.controller!),
                  ],
                ),
              ),
            ),
          ],
        ),
        if (_fullscreen) ...[
          Positioned(
            right: 10,
            top: 10,
            child: _circleMenu(),
          ),
          if (_showTopBar) ...[
            Positioned.fill(
              child: GestureDetector(
                onTap: () => setState(() => _showTopBar = false),
                child: Container(color: Colors.black54),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: Material(
                color: WhaleColors.surface,
                elevation: 3,
                child: SafeArea(bottom: false, child: _topBar()),
              ),
            ),
          ],
        ],
      ],
    );
  }

  Widget _topBar() {
    return Container(
      height: 42,
      color: WhaleColors.surface,
      child: Row(
        children: [
          if (_fullscreen)
            IconButton(
              onPressed: _toggleFullscreen,
              icon: const Icon(Icons.arrow_back, size: 18),
              tooltip: '退出全屏',
              visualDensity: VisualDensity.compact,
            ),
          Expanded(
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              itemCount: _tabs.length,
              separatorBuilder: (_, __) => const SizedBox(width: 6),
              itemBuilder: (_, i) {
                final t = _tabs[i];
                final active = i == _index;
                return GestureDetector(
                  // 点当前标签可改地址，点其它标签则切换
                  onTap: () => active ? _editUrl(t) : setState(() => _index = i),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: active
                          ? WhaleColors.blue.withOpacity(0.14)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: active
                            ? WhaleColors.blue.withOpacity(0.4)
                            : const Color(0xFFE2E8F0),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // 状态点：看一眼就知道这个标签的服务是不是在跑
                        Container(
                          width: 6,
                          height: 6,
                          margin: const EdgeInsets.only(right: 5),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: t.error.isNotEmpty
                                ? WhaleColors.danger
                                : (t.loading
                                    ? const Color(0xFFD8A657)
                                    : const Color(0xFF4CAF50)),
                          ),
                        ),
                        Text(
                          t.name,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight:
                                active ? FontWeight.w600 : FontWeight.w400,
                            color:
                                active ? WhaleColors.blue : WhaleColors.textGrey,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          PopupMenuButton<String>(
            icon: const Icon(Icons.menu, size: 20),
            tooltip: '菜单',
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            onSelected: _onMenu,
            itemBuilder: (_) => _menuItems(),
          ),
        ],
      ),
    );
  }

  /// 全屏时右上角的圆形按钮：点一下唤出标题栏，再点收起
  Widget _circleMenu() {
    return Material(
      color: Colors.black.withOpacity(0.45),
      shape: const CircleBorder(),
      child: IconButton(
        onPressed: () => setState(() => _showTopBar = !_showTopBar),
        icon: Icon(Icons.menu, color: WhaleColors.surface, size: 20),
        tooltip: '菜单',
        visualDensity: VisualDensity.compact,
      ),
    );
  }

  /// 菜单项：按任务类型分发
  void _onMenu(String v) {
    switch (v) {
      case 'refresh':
        final t = _current;
        if (t != null) {
          t.controller?.reload();
          _applyZoom(t);
        }
      case 'fullscreen':
        _toggleFullscreen();
      case 'zoom':
        _showZoom();
      case 'orient':
        _showOrientation();
    }
  }

  List<PopupMenuEntry<String>> _menuItems() => [
        const PopupMenuItem(
          value: 'refresh',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.refresh, size: 20),
            title: Text('刷新'),
          ),
        ),
        const PopupMenuItem(
          value: 'fullscreen',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.fullscreen, size: 20),
            title: Text('全屏'),
          ),
        ),
        const PopupMenuItem(
          value: 'zoom',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.zoom_in, size: 20),
            title: Text('缩放'),
          ),
        ),
        // 方向只在全屏下有意义：不全屏改了也不生效，干脆不显示
        if (_fullscreen)
          const PopupMenuItem(
            value: 'orient',
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.screen_rotation_alt, size: 20),
              title: Text('方向'),
            ),
          ),
      ];

  /// 方向：与缩放同宽的底部选项条，一排三个
  Future<void> _showOrientation() async {
    await showOrientationSheet(
      context,
      initial: _orient,
      onPick: (v) async {
        setState(() => _orient = v);
        await Store.setWorkbenchOrientation(v);
        if (_fullscreen) await _applyOrientation();
      },
    );
  }

  /// 全屏方向落到实处：仅在非自动时锁定
  Future<void> _applyOrientation() async {
    await SystemChrome.setPreferredOrientations(switch (_orient) {
      'portrait' => const [
          DeviceOrientation.portraitUp,
          DeviceOrientation.portraitDown
        ],
      'landscape' => const [
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight
        ],
      _ => const [],
    });
  }

  Widget _errorBar(WbTab tab) {
    return Container(
      width: double.infinity,
      color: WhaleColors.warn.withOpacity(0.12),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(
        children: [
          Icon(Icons.warning_amber, size: 16, color: WhaleColors.warn),
          const SizedBox(width: 6),
          Expanded(
            child: Text('加载失败：${tab.error}',
                style: TextStyle(fontSize: 11, color: WhaleColors.warn)),
          ),
          TextButton(
            onPressed: () => tab.controller?.reload(),
            child: const Text('重试'),
          ),
        ],
      ),
    );
  }

  Widget _emptyView() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.chat_bubble_outline,
                size: 48, color: WhaleColors.blue.withOpacity(0.5)),
            const SizedBox(height: 16),
            const Text('工作台尚未就绪',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Text('在「鲸坞」启动 DSH 引擎后，此处显示对话界面',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: WhaleColors.textGrey)),
            const SizedBox(height: 16),
            if (widget.onGoHome != null) ...[
              FilledButton.icon(
                onPressed: widget.onGoHome,
                icon: const Icon(Icons.sailing, size: 18),
                label: const Text('前往鲸坞启动'),
              ),
              const SizedBox(height: 8),
            ],
            OutlinedButton.icon(
              onPressed: _reload,
              icon: const Icon(Icons.refresh, size: 18),
              label: const Text('重新连接'),
            ),
          ],
        ),
      ),
    );
  }
}
