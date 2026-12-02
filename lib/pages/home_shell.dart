import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../chat/dsh_connection.dart';
import '../chat/session_tree.dart';
import '../chat/session_titles.dart';
import '../container/container_runner.dart';
import '../container/dsh_service.dart';
import '../container/engine_state.dart';
import '../container/runtime_env.dart';
import '../container/sensor_hub.dart';
import '../model/provider_account.dart';
import '../model/provider_balance.dart';
import '../service/manager.dart';
import '../store.dart';
import '../runner.dart';
import '../util/overlay_pet.dart';
import '../widgets/confirm_dialog.dart';
import '../widgets/rice_burst.dart';
import '../widgets/whale_quips.dart';
import '../util/phone_bridge.dart';
import '../util/share.dart';
import '../theme.dart';
import '../theme/tokens.dart';
import '../theme/motion.dart';
import '../widgets/app_background.dart';
import '../widgets/account_section.dart';
import '../widgets/motion.dart';
import 'chat_page.dart';
import 'harbor_page.dart';
import '../widgets/pet_host.dart';
import 'accounting_page.dart';
import 'settings_page.dart';

/// 主页外壳：顶部 DSH / 鲸坞 两页，左侧抽屉放余额、会话树与「选项」
///
/// 布局取舍：导航收进侧栏（竖屏不占常驻空间），打开应用直接进对话，
/// 不再需要「先点启动」这一步。
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final SessionTreeController _tree = SessionTreeController();

  int _tab = 0; // 0 = DSH，1 = 鲸坞
  String _sessionId = '';
  int _chatTick = 0;
  bool _forceNewChat = false;

  String _balance = '';
  final GlobalKey _riceKey = GlobalKey();
  String _currency = 'CNY';
  double? _rollFrom;
  String _apiKey = '';
  List<ProviderAccount> _accounts = [];
  int _acct = 0;
  bool _refreshing = false;
  String _balanceNote = '';

  // 余额卡彩蛋：摇晃/倒置把饭撒了，余额显示归零，点余额查一下才恢复
  bool _poked = false;
  String? _bubble;
  Timer? _bubbleTimer;
  int _eggSeq = 0;
  bool _bursting = false;
  StreamSubscription<dynamic>? _eggSensors;
  final ValueNotifier<Offset> _eggGravity =
      ValueNotifier<Offset>(const Offset(0, 9.8));

  /// 会话搜索词（只在本地过滤）
  String _sessionQuery = '';
  Set<String> _pinned = {};
  Set<String> _archived = {};
  Set<String> _hidden = {};

  // 宠物：显示开关、大小、安静模式；藏起来后 1 小时内不显示

  DateTime _lastBack = DateTime.fromMillisecondsSinceEpoch(0);

  /// 当前会话树连接对应的引擎地址：引擎重启后端口/token 变化，连接要重建
  String _engineUrl = '';

  @override
  void initState() {
    super.initState();
    _restoreOverlay();
    _restorePhoneBridge();
    _tree.addListener(_onTree);
    SessionTitles.instance.addListener(_onTree);
    _loadBalance();
    _loadSessionFlags();
    ServiceManager.instance.tick.addListener(_onServiceTick);
    EngineStateMachine.instance.addListener(_onServiceTick);
  }

  void _onTree() {
    if (mounted) setState(() {});
  }

  void _onServiceTick() {
    if (!mounted) return;
    // 引擎就绪且地址变了（重启/崩溃后重拉）：侧栏的会话树还在用旧连接，
    // 会话列表、重命名、分支、归档会一起失败，必须重建连接
    final machine = EngineStateMachine.instance;
    final url = machine.url;
    if (machine.status == EngineStatus.ready &&
        url.isNotEmpty &&
        url != _engineUrl) {
      _engineUrl = url;
      _tree.resetConnection();
      unawaited(_tree.refresh());
    }
    setState(() {});
  }

  Future<void> _loadSessionFlags() async {
    final pinned = await Store.pinnedSessions();
    final archived = await Store.archivedSessions();
    final hidden = await Store.hiddenSessions();
    if (!mounted) return;
    setState(() {
      _pinned = pinned;
      _archived = archived;
      _hidden = hidden;
    });
  }

  Future<void> _loadBalance() async {
    final accounts = await AccountStore.load();
    final key = await Store.apiKey();
    final cached = await Store.cachedBalance();
    if (!mounted) return;
    setState(() {
      _accounts = accounts;
      _apiKey = key;
      if (_acct >= accounts.length) _acct = 0;
      _balance = cached?.total ?? '';
    });
  }

  /// 刷新余额：DeepSeek / Kimi 有公开接口，其它供应商只显示「已连接」
  Future<void> _refreshBalance() async {
    if (_accounts.isEmpty) {
      if (_apiKey.isEmpty) {
        setState(() => _balanceNote = '先在选项里登录 DSH');
        return;
      }
      setState(() {
        _refreshing = true;
        _balanceNote = '';
      });
      final b = await RealRunner().balance(_apiKey);
      if (!mounted) return;
      if (b == null) {
        setState(() {
          _refreshing = false;
          _balanceNote = '余额获取失败，请检查网络';
        });
        return;
      }
      setState(() {
        _refreshing = false;
        _rollFrom = double.tryParse(_balance.replaceAll(',', ''));
        _balance = b.total;
      });
      await Store.cacheBalance(b.total, b.currency);
      return;
    }
    final acct = _accounts[_acct];
    setState(() {
      _refreshing = true;
      _balanceNote = '';
    });
    try {
      final b = await fetchProviderBalance(acct);
      if (!mounted) return;
      if (b == null) {
        setState(() {
          _refreshing = false;
          _balanceNote = '${acct.name} 已连接（该供应商不提供余额接口）';
        });
        return;
      }
      setState(() {
        _refreshing = false;
        _rollFrom = double.tryParse(_balance.replaceAll(',', ''));
        _balance = b.total;
        _balanceNote = '';
      });
      if (acct.provider.toLowerCase().contains('deepseek')) {
        await Store.cacheBalance(b.total, b.currency);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _refreshing = false;
        _balanceNote = '刷新失败：$e';
      });
    }
  }

  void _openAccounting() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            AccountingPage(onBack: () => Navigator.of(context).pop()),
      ),
    );
  }

  Future<void> _openTopUp() async {
    await launchUrl(
      Uri.parse('https://platform.deepseek.com/top_up'),
      mode: LaunchMode.externalApplication,
    );
  }

  Future<void> _openDrawer() async {
    _scaffoldKey.currentState?.openDrawer();
    await _loadBalance();
    await _tree.refresh();
  }

  Future<void> _openSession(String id) async {
    setState(() {
      _sessionId = id;
      // 打开已有会话必须消费掉“新建”标记，否则 ChatPage 会再次 session/create
      _forceNewChat = false;
      _tab = 0;
      _chatTick++;
    });
    Navigator.of(context).maybePop();
  }

  /// 彩蛋触发：倒置或剧烈摇晃 → 掉饭 + 一句气泡 + 上锁
  void _poke(double ax, double ay) {
    if (_poked) return;
    final line = WhaleQuips.pickEgg();
    setState(() {
      _poked = true;
      _bubble = line;
      _eggGravity.value = Offset(ax, ay);
      _eggSeq++;
      _bursting = true;
    });
    PetHost.showBubble(line);
    _listenEggGravity();
    _bubbleTimer?.cancel();
    _bubbleTimer = Timer(const Duration(seconds: 5), () {
      if (mounted) setState(() => _bubble = null);
    });
  }

  void _listenEggGravity() {
    _eggSensors?.cancel();
    try {
      SensorHub.instance.start();
      _eggSensors = SensorHub.instance.raw.listen((dynamic event) {
        final map = event is Map ? event : null;
        if (map == null || map['type']?.toString() != 'accel') return;
        final x = (map['x'] as num?)?.toDouble() ?? 0;
        final y = (map['y'] as num?)?.toDouble() ?? 0;
        if (x.abs() + y.abs() < 0.5) return;
        _eggGravity.value = Offset(x, y);
      }, onError: (_) {});
    } catch (_) {}
  }

  void _stopEggGravity() {
    _eggSensors?.cancel();
    _eggSensors = null;
  }

  Future<void> _newChat() async {
    setState(() {
      _sessionId = '';
      _forceNewChat = true;
      _tab = 0;
      _chatTick++;
    });
    Navigator.of(context).maybePop();
  }

  Future<void> _push(Widget page) async {
    FocusManager.instance.primaryFocus?.unfocus();
    await Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => page));
    await _loadBalance();
  }

  Future<void> _handleBack() async {
    if (_scaffoldKey.currentState?.isDrawerOpen ?? false) {
      _scaffoldKey.currentState?.closeDrawer();
      return;
    }
    // 鲸坞页按返回先回 DSH（对话是主页），DSH 页连按两次退出
    if (_tab == 1) {
      setState(() => _tab = 0);
      return;
    }
    final now = DateTime.now();
    if (now.difference(_lastBack) < const Duration(seconds: 2)) {
      Navigator.of(context).maybePop();
      return;
    }
    _lastBack = now;
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text('再按一次返回退出'),
          duration: Duration(milliseconds: 1500),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  /// 上次开着应用外显示就静默拉起；没有权限时保持关闭，等用户手动开启
  /// 上次允许引擎调用手机操控就静默恢复桥；无障碍被关掉则跳过
  Future<void> _restorePhoneBridge() async {
    if (!await Store.phoneBridge()) return;
    await PhoneBridge.start();
  }

  Future<void> _restoreOverlay() async {
    if (!await Store.petOverlay()) return;
    if (!await OverlayPet.isGranted()) return;
    await OverlayPet.start();
  }

  @override
  void dispose() {
    _bubbleTimer?.cancel();
    _eggSensors?.cancel();
    _eggGravity.dispose();
    SessionTitles.instance.removeListener(_onTree);
    _tree.removeListener(_onTree);
    ServiceManager.instance.tick.removeListener(_onServiceTick);
    EngineStateMachine.instance.removeListener(_onServiceTick);
    _tree.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBack();
      },
      child: Scaffold(
        key: _scaffoldKey,
        backgroundColor: WhaleColors.bg,
        drawer: _drawer(),
        onDrawerChanged: (open) {
          PetHost.visible.value = !open;
          if (open) _refreshBalance();
        },
        body: AppBackground(
          child: SafeArea(
            child: Stack(
              children: [
                Column(
                  children: [
                    _topBar(),
                    Expanded(
                      child: IndexedStack(
                        index: _tab,
                        children: [
                          ChatPage(
                            key: ValueKey('chat-$_sessionId-$_chatTick'),
                            embedded: true,
                            initialSessionId: _sessionId,
                            forceNew: _forceNewChat,
                          ),
                          const HarborPage(),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _topBar() {
    return Container(
      height: 46,
      padding: const EdgeInsets.symmetric(horizontal: WD.gap6),
      child: Row(
        children: [
          IconButton(
            onPressed: _openDrawer,
            icon: Icon(Icons.menu, color: WhaleColors.textPrimary),
          ),
          const SizedBox(width: WD.gap3),
          _segmented(),
          const Spacer(),
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: _newChat,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: WhaleColors.surface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: WhaleColors.divider),
              ),
              child: Row(
                children: [
                  Icon(Icons.add, size: 16, color: WhaleColors.blue),
                  const SizedBox(width: 4),
                  Text('新对话',
                      style: TextStyle(
                          fontSize: 12, color: WhaleColors.textPrimary)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _segmented() {
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: WhaleColors.surface,
        borderRadius: BorderRadius.circular(WD.buttonRadius + 2),
        border: Border.all(color: WhaleColors.divider),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(WhaleTheme.isDark ? 0.18 : 0.04),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [_seg('DSH', 0), _seg('鲸坞', 1)],
      ),
    );
  }

  Widget _seg(String label, int index) {
    final active = _tab == index;
    return GestureDetector(
      onTap: () => setState(() => _tab = index),
      child: AnimatedContainer(
        duration: WD.switchMs,
        curve: WD.switchCurve,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        decoration: BoxDecoration(
          color: active ? WhaleColors.blue : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: active ? Colors.white : WhaleColors.textGrey,
          ),
        ),
      ),
    );
  }

  Widget _drawer() {
    // 竖屏（高>宽）：侧栏占大半个屏，接近整页导航
    // 横屏（宽>高）：侧栏只占三成多，把横向空间留给内容
    final size = MediaQuery.of(context).size;
    final st = EngineStateMachine.instance.status;
    final (engineText, engineColor) = switch (st) {
      EngineStatus.ready => ('引擎运行中', WhaleColors.ok),
      EngineStatus.starting || EngineStatus.stopping => ('引擎启动中', WhaleColors.warn),
      EngineStatus.failed => ('引擎异常', WhaleColors.danger),
      _ => ('引擎未启动', WhaleColors.textGrey),
    };
    final engineLine = '$engineText · DSH ${RuntimeEnv.dshVersion}';
    final portrait = size.height >= size.width;
    final width = portrait
        ? math.min(size.width * 0.82, 360.0)
        : math.min(size.width * 0.36, 340.0);
    return Drawer(
      width: width,
      backgroundColor: WhaleColors.bg,
      child: SafeArea(
        child: Stack(
          children: [
            Column(
            children: [
              _balanceCard(),
              Divider(height: 1, color: WhaleColors.divider),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  WD.pagePadding,
                  WD.gap6,
                  WD.pagePadding,
                  0,
                ),
                child: TextField(
                  onChanged: (v) => setState(() => _sessionQuery = v.trim()),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: '搜索会话',
                    prefixIcon: Icon(
                      Icons.search,
                      size: 18,
                      color: WhaleColors.textGrey,
                    ),
                    fillColor: WhaleColors.surface,
                    filled: true,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(WD.buttonRadius),
                      borderSide: BorderSide(color: WhaleColors.divider),
                    ),
                  ),
                  style: TextStyle(fontSize: WD.fontAux),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  WD.pagePadding,
                  WD.gap10,
                  WD.gap6,
                  WD.gap3,
                ),
                child: Row(
                  children: [
                    Text(
                      '工作区',
                      style: TextStyle(
                        fontSize: WD.fontAux,
                        fontWeight: FontWeight.w600,
                        color: WhaleColors.textGrey,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: '已归档',
                      onPressed: _showArchived,
                      icon: Icon(Icons.archive_outlined,
                          size: 18, color: WhaleColors.textGrey),
                    ),
                    IconButton(
                      tooltip: '刷新会话',
                      onPressed: _tree.refresh,
                      icon: Icon(
                        Icons.refresh,
                        size: 18,
                        color: WhaleColors.textGrey,
                      ),
                    ),
                  ],
                ),
              ),
              _newChatRow(),
              Expanded(child: _sessionList()),
              Divider(height: 1, color: WhaleColors.divider),
              _drawerCards(),
              Padding(
                padding: const EdgeInsets.only(left: WD.pagePadding, bottom: WD.gap6),
                child: Row(
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: engineColor,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    AnimatedSwitcher(
                      duration: AppMotion.of(context, AppMotion.fast),
                      child: Text(engineLine,
                          key: ValueKey(engineLine),
                          style: TextStyle(
                              fontSize: 10, color: WhaleColors.textGrey)),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: WD.gap6),
            ],
            ),
            if (_bursting)
              Positioned.fill(
                child: IgnorePointer(
                  child: RiceBurst(
                    key: ValueKey(_eggSeq),
                    bowlKey: _riceKey,
                    gravity: _eggGravity,
                    onDone: () {
                      _stopEggGravity();
                      if (mounted) setState(() => _bursting = false);
                    },
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _balanceCard() {
    final hasAcct = _accounts.isNotEmpty;
    final acct = hasAcct ? _accounts[_acct] : null;
    final amt = double.tryParse(_balance.replaceAll(',', ''));
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        WD.pagePadding,
        WD.gap6,
        WD.pagePadding,
        WD.gap3,
      ),
      child: LayoutBuilder(
        builder: (context, c) => AccountSection(
          compact: c.maxWidth < 380,
          riceFill: _riceFill(),
          apiKey: (acct?.apiKey.isNotEmpty ?? false) ? acct!.apiKey : _apiKey,
          balance: _balance.isEmpty
              ? null
              : Balance(
                  available: true,
                  currency: _currency,
                  total: _balance,
                  granted: '0',
                  toppedUp: '0',
                ),
          loading: _refreshing,
          queried: _balance.isNotEmpty,
          failed: _balanceNote.startsWith('刷新失败'),
          rollFrom: _poked ? 0 : _rollFrom,
          rollTo: _poked ? 0 : amt,
          zeroed: _poked,
          riceKey: _riceKey,
          onPoke: _poke,
          bubbleText: null,
          onTapCharacter: () {},
          onOpenAccounting: _openAccounting,
          onEditKey: _editApiKey,
          onEggQuery: () {
            _bubbleTimer?.cancel();
            setState(() {
              _poked = false;
              _bubble = null;
              _bursting = false;
            });
            _stopEggGravity();
            _refreshBalance();
          },
          flashOk: false,
          onOpenPlatform: _openTopUp,
          onTopUp: _openTopUp,
        ),
      ),
    );
  }

  /// 饭量与余额挂钩：钱多饭就满一点，最少留一点底
  double _riceFill() {
    final n = double.tryParse(_balance.replaceAll(',', '')) ?? 0;
    if (n <= 0) return 0.35;
    return (n / 100).clamp(0.15, 1.0);
  }


  /// 摇晃/倒置触发：饭撒掉、余额显示归零，等于一次「不可信状态」提醒

  Widget _newChatRow() {
    return InkWell(
      onTap: _newChat,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: WD.pagePadding,
          vertical: WD.gap6,
        ),
        child: Row(
          children: [
            Icon(Icons.add_comment_outlined, size: 18, color: WhaleColors.blue),
            const SizedBox(width: WD.gap6),
            Text(
              '新对话',
              style: TextStyle(fontSize: WD.fontBody, color: WhaleColors.blue),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sessionList() {
    if (_tree.loading && _tree.sessions.isEmpty) {
      return Center(
        child: SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: WhaleColors.blue,
          ),
        ),
      );
    }
    if (_tree.sessions.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(WD.pagePadding),
        child: Text(
          _tree.hint.isEmpty ? '还没有对话' : _tree.hint,
          style: TextStyle(fontSize: WD.fontAux, color: WhaleColors.textGrey),
        ),
      );
    }
    final now = DateTime.now();
    final q = _sessionQuery.toLowerCase();
    final filtered = _tree.sessions
        .where((x) => !_hidden.contains(x.id) && !_archived.contains(x.id))
        .where((x) =>
            q.isEmpty ||
            x.title.toLowerCase().contains(q) ||
            x.id.toLowerCase().contains(q))
        .toList()
      ..sort((a, b) {
        final pa = _pinned.contains(a.id);
        final pb = _pinned.contains(b.id);
        if (pa != pb) return pa ? -1 : 1;
        final x = a.at?.millisecondsSinceEpoch ?? 0;
        final y = b.at?.millisecondsSinceEpoch ?? 0;
        return y.compareTo(x);
      });
    if (filtered.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(WD.pagePadding),
        child: Text(
          '没有匹配的会话',
          style: TextStyle(fontSize: WD.fontAux, color: WhaleColors.textGrey),
        ),
      );
    }
    final children = <Widget>[];
    String? lastGroup;
    for (final s in filtered) {
      final group = _groupOf(s.at, now);
      if (group != lastGroup) {
        lastGroup = group;
        children.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(
              WD.pagePadding,
              WD.gap6,
              WD.pagePadding,
              2,
            ),
            child: Text(
              group,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: WhaleColors.textGrey.withOpacity(0.8),
              ),
            ),
          ),
        );
      }
      final active = s.id == _sessionId;
      children.add(
        InkWell(
          onTap: () => _openSession(s.id),
          onLongPress: () => _sessionActions(s),
          child: Container(
            margin: const EdgeInsets.symmetric(
              horizontal: WD.gap6,
              vertical: 1,
            ),
            padding: const EdgeInsets.symmetric(
              horizontal: WD.gap6,
              vertical: 8,
            ),
            decoration: BoxDecoration(
              color: active
                  ? WhaleColors.blue.withOpacity(0.10)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(WD.buttonRadius),
            ),
            child: Row(
              children: [
                if (_pinned.contains(s.id))
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: Icon(Icons.push_pin,
                        size: 12, color: WhaleColors.blue),
                  )
                else
                  Icon(
                    Icons.chat_bubble_outline,
                    size: 14,
                    color: active ? WhaleColors.blue : WhaleColors.textGrey,
                  ),
                const SizedBox(width: WD.gap6),
                Expanded(
                  child: Text(
                    SessionTitles.instance.titleOf(s.id) ?? s.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      color: active
                          ? WhaleColors.blue
                          : WhaleColors.textPrimary,
                    ),
                  ),
                ),
                if (s.running)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: Icon(Icons.circle, size: 6, color: WhaleColors.ok),
                  ),
                if (s.at != null)
                  Text(
                    _timeLabel(s.at!),
                    style: TextStyle(fontSize: 10, color: WhaleColors.textGrey),
                  ),
                GestureDetector(
                  onTap: () => _sessionActions(s),
                  child: Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: Icon(Icons.more_vert,
                        size: 16, color: WhaleColors.textGrey),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return ListView(children: children);
  }

  Future<void> _sessionActions(SessionNode s) async {
    final pinned = _pinned.contains(s.id);
    final act = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.push_pin_outlined),
              title: Text(pinned ? '取消置顶' : '置顶'),
              onTap: () => Navigator.of(ctx).pop('pin'),
            ),
            ListTile(
              leading: const Icon(Icons.drive_file_rename_outline),
              title: const Text('重命名'),
              onTap: () => Navigator.of(ctx).pop('rename'),
            ),
            ListTile(
              leading: const Icon(Icons.call_split),
              title: const Text('对话分支'),
              subtitle: const Text('从这段对话复制一个新会话'),
              onTap: () => Navigator.of(ctx).pop('fork'),
            ),
            ListTile(
              leading: const Icon(Icons.archive_outlined),
              title: const Text('归档'),
              onTap: () => Navigator.of(ctx).pop('archive'),
            ),
            ListTile(
              leading: const Icon(Icons.ios_share),
              title: const Text('导出'),
              onTap: () => Navigator.of(ctx).pop('export'),
            ),
            ListTile(
              leading: Icon(Icons.delete_outline, color: WhaleColors.danger),
              title: Text('删除', style: TextStyle(color: WhaleColors.danger)),
              subtitle: const Text('永久删除，不可恢复'),
              onTap: () => Navigator.of(ctx).pop('delete'),
            ),
          ],
        ),
      ),
    );
    if (act == null || !mounted) return;
    switch (act) {
      case 'pin':
        setState(() {
          if (_pinned.contains(s.id)) {
            _pinned.remove(s.id);
          } else {
            _pinned.add(s.id);
          }
        });
        await Store.setPinnedSessions(_pinned);
      case 'rename':
        final ctrl = TextEditingController(text: s.title);
        final name = await showDialog<String>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('重命名对话'),
            content: TextField(controller: ctrl, autofocus: true),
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
        if (name == null || name.isEmpty) return;
        final renamed = await _tree.renameSession(s.id, name);
        if (!mounted || renamed) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('重命名失败，请稍后重试')),
        );
      case 'fork':
        final id = await _tree.forkSession(s.id);
        if (!mounted) return;
        if (id.isEmpty) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('分支失败，稍后重试')),
          );
          return;
        }
        SessionTitles.instance.set(id, '${s.title}(1)');
        _openSession(id);
      case 'archive':
        setState(() => _archived.add(s.id));
        await Store.setArchivedSessions(_archived);
      case 'delete':
        final ok = await showWdConfirm(
          context,
          title: '删除对话',
          message: '永久删除这个会话和它的子会话，不能恢复。'
              '如果只想暂时隐藏，请用「归档」。',
          confirmLabel: '永久删除',
          danger: true,
        );
        if (!ok) return;
        // 1) 先停/归档，保证引擎不再写这个会话
        var archived = false;
        try {
          final url = ServiceManager.instance.urlOf('dsh');
          if (url.isNotEmpty) {
            final conn = await DshConnection.open(url);
            await conn.call('workspace/archiveSession', {
              'request': {'sessionId': s.id, 'stopActivity': true},
            });
            conn.close();
            archived = true;
          }
        } catch (_) {}
        // 2) 删会话目录与投影缓存：内联执行，不依赖运行时脚本是否已更新。
        //    旧运行环境没有 session_delete.sh 时，之前会提示已归档但文件没删。
        var deleted = false;
        final safeId = RegExp(r'^[A-Za-z0-9._-]+$').hasMatch(s.id);
        try {
          if (!safeId) throw const FormatException('session id');
          final id = s.id;
          final cmd = r'''
ID="__ID__"
for base in "$HOME"/.dsh/sessions/*; do
  [ -d "$base" ] || continue
  for d in "$base"/*; do
    [ -d "$d" ] || continue
    n="$(basename "$d")"
    if [ "$n" = "$ID" ] || [ "$n" = "session-$ID" ]; then rm -rf -- "$d"; fi
  done
done
for f in "$HOME"/.dsh/storages/session_projcache/sessions/*.json; do
  [ -f "$f" ] || continue
  n="$(basename "$f" .json)"
  if [ "$n" = "$ID" ] || [ "$n" = "session-$ID" ]; then rm -f -- "$f"; fi
done
echo deleted
'''.replaceFirst('__ID__', id);
          final r = await ContainerRunner.instance.run(
            cmd,
            timeout: const Duration(seconds: 30),
          );
          deleted = r.ok && r.output.contains('deleted');
        } catch (_) {}
        SessionTitles.instance.remove(s.id);
        await _tree.refresh();
        if (!mounted) return;
        setState(() {
          _hidden.remove(s.id);
          _archived.remove(s.id);
          _pinned.remove(s.id);
          if (_sessionId == s.id) {
            _sessionId = '';
            _forceNewChat = true;
            _chatTick++;
          }
        });
        await Store.setHiddenSessions(_hidden);
        await Store.setArchivedSessions(_archived);
        await Store.setPinnedSessions(_pinned);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              deleted
                  ? '已永久删除'
                  : archived
                      ? '引擎已归档，但本机会话文件未删除（运行环境可能未更新）'
                      : '删除失败，请查看日志',
            ),
            duration: const Duration(seconds: 3),
          ),
        );
      case 'export':
        final text = await _tree.exportText(s.id, s.title);
        if (!mounted) return;
        if (text.isEmpty) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('导出失败，没有取到内容')),
          );
          return;
        }
        await Share.text(text);
    }
  }

  /// 恢复已归档的会话
  Future<void> _showArchived() async {
    if (_archived.isEmpty) return;
    final restore = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final id in _archived)
              ListTile(
                leading: const Icon(Icons.archive_outlined),
                title: Text(SessionTitles.instance.titleOf(id) ?? id),
                trailing: const Text('恢复'),
                onTap: () => Navigator.of(ctx).pop(id),
              ),
          ],
        ),
      ),
    );
    if (restore == null || !mounted) return;
    setState(() => _archived.remove(restore));
    await Store.setArchivedSessions(_archived);
  }

  String _timeLabel(DateTime at) {
    final now = DateTime.now();
    final sameDay =
        now.year == at.year && now.month == at.month && now.day == at.day;
    final hh = at.hour.toString().padLeft(2, '0');
    final mm = at.minute.toString().padLeft(2, '0');
    if (sameDay) return '$hh:$mm';
    final d = DateTime(
      now.year,
      now.month,
      now.day,
    ).difference(DateTime(at.year, at.month, at.day)).inDays;
    if (d == 1) return '昨天';
    if (d < 7) return '$d 天前';
    return '${at.month}/${at.day}';
  }

  String _groupOf(DateTime? at, DateTime now) {
    if (at == null) return '更早';
    final d = DateTime(
      now.year,
      now.month,
      now.day,
    ).difference(DateTime(at.year, at.month, at.day)).inDays;
    if (d <= 0) return '今天';
    if (d == 1) return '昨天';
    if (d < 7) return '最近 7 天';
    return '更早';
  }

  /// 抽屉底部入口：三张小卡片并排，比整行列表省一半高度
  void _openSettings() => _push(
        SettingsPage(runner: RealRunner(), refreshTick: 0, visible: true),
      );

  Widget _drawerCards() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          WD.pagePadding, WD.gap6, WD.pagePadding, WD.gap6),
      child: Pressable(
        onTap: _openSettings,
        child: Material(
          color: WhaleColors.surface,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: _openSettings,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  Icon(Icons.settings_outlined, size: 18, color: WhaleColors.blue),
                  const SizedBox(width: WD.gap6),
                  Text('选项',
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: WhaleColors.textPrimary)),
                  const Spacer(),
                  Icon(Icons.chevron_right,
                      size: 16, color: WhaleColors.textGrey),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 直接从侧栏修改 API Key，不再跳到模型路由页
  Future<void> _editApiKey() async {
    final current = await Store.apiKey();
    final ctrl = TextEditingController(text: current);
    if (!mounted) return;
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('API Key'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'DeepSeek 密钥，用于启动引擎与查询余额',
              style: TextStyle(fontSize: 12, color: WhaleColors.textGrey),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: ctrl,
              autofocus: true,
              minLines: 1,
              maxLines: 3,
              decoration: const InputDecoration(hintText: 'sk-...'),
            ),
          ],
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
    if (value.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..removeCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('已清除 API Key')));
      return;
    }
    // 保存后立刻推给运行环境：以前抽屉入口只写 SharedPreferences，引擎还在用
    // 旧 Key，表现为余额能查、对话报 no API key，直到重启/重装才恢复
    final pushed = await RealRunner.pushApiKey();
    if (!mounted) return;
    setState(() => _apiKey = value);
    await _loadBalance();
    if (!mounted) return;
    final running = EngineStateMachine.instance.isReady;
    if (pushed.ok && running) {
      ScaffoldMessenger.of(context)
        ..removeCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('API Key 已保存，正在重启引擎…')));
      final restarted = await EngineStateMachine.instance.restart();
      if (!mounted) return;
      if (!restarted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('引擎重启失败，请到引擎参数重试')),
        );
      }
      return;
    }
    final text = pushed.ok
        ? 'API Key 已写入运行环境'
        : 'API Key 已保存，但写入运行环境失败：${_shortReason(pushed.output)}';
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(text),
          duration: Duration(seconds: pushed.ok ? 3 : 5),
        ),
      );
  }

  /// 把命令输出压成一句能塞进提示的原因
  String _shortReason(String raw) {
    for (final line in raw.split('\n')) {
      final t = line.trim();
      if (t.isEmpty) continue;
      return t.length > 60 ? '${t.substring(0, 60)}…' : t;
    }
    return '原因未知，可到日志页查看';
  }


}
