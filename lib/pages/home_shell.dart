import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../chat/session_tree.dart';
import '../chat/session_titles.dart';
import '../container/dsh_service.dart';
import '../container/engine_state.dart';
import '../model/provider_account.dart';
import '../model/provider_balance.dart';
import '../service/manager.dart';
import '../store.dart';
import '../util/overlay_pet.dart';
import '../util/phone_bridge.dart';
import '../util/share.dart';
import '../theme.dart';
import '../theme/tokens.dart';
import '../theme/motion.dart';
import '../widgets/whale_quips.dart';
import '../widgets/app_background.dart';
import '../widgets/peak_price_line.dart';
import '../widgets/motion.dart';
import '../widgets/wave_card.dart';
import 'chat_page.dart';
import 'harbor_page.dart';
import 'pet_settings_page.dart';
import '../widgets/pet_host.dart';
import 'accounting_page.dart';
import 'models_page.dart';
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

  String _balance = '';
  String _currency = 'CNY';
  DateTime? _balanceAt;
  List<ProviderAccount> _accounts = [];
  int _acct = 0;
  bool _refreshing = false;
  String _balanceNote = '';

  // 余额卡彩蛋：摇晃/倒置把饭撒了，余额显示归零，点余额查一下才恢复
  bool _poked = false;
  String? _eggBubble;
  Timer? _eggTimer;

  /// 会话搜索词（只在本地过滤）
  String _sessionQuery = '';
  Set<String> _pinned = {};
  Set<String> _archived = {};
  Set<String> _hidden = {};

  // 宠物：显示开关、大小、安静模式；藏起来后 1 小时内不显示
  bool _petOn = true;
  double _petSize = 72;
  bool _petQuiet = false;
  DateTime? _petHiddenUntil;
  Timer? _petTimer;

  DateTime _lastBack = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void initState() {
    super.initState();
    _restoreOverlay();
    _restorePhoneBridge();
    _tree.addListener(_onTree);
    SessionTitles.instance.addListener(_onTree);
    _loadBalance();
    _loadSessionFlags();
    _loadPet();
    ServiceManager.instance.tick.addListener(_onServiceTick);
    EngineStateMachine.instance.addListener(_onServiceTick);
  }

  void _onTree() {
    if (mounted) setState(() {});
  }

  void _onServiceTick() {
    if (mounted) setState(() {});
  }

  Future<void> _loadPet() async {
    final on = await Store.petEnabled();
    final size = await Store.petSize();
    final quiet = await Store.petQuiet();
    if (!mounted) return;
    setState(() {
      _petOn = on;
      _petSize = size;
      _petQuiet = quiet;
    });
  }

  /// 长按宠物：藏 1 小时或进设置
  Future<void> _petMenu() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.visibility_off_outlined),
              title: const Text('藏起来 1 小时'),
              onTap: () {
                Navigator.of(ctx).pop();
                setState(
                  () => _petHiddenUntil = DateTime.now().add(
                    const Duration(hours: 1),
                  ),
                );
                _petTimer?.cancel();
                _petTimer = Timer(const Duration(hours: 1), () {
                  if (mounted) setState(() => _petHiddenUntil = null);
                });
              },
            ),
            ListTile(
              leading: const Icon(Icons.add_comment_outlined),
              title: const Text('新建对话'),
              onTap: () {
                Navigator.of(ctx).pop();
                setState(() {
                  _sessionId = '';
                  _tab = 0;
                  _chatTick++;
                });
              },
            ),
            ListTile(
              leading: const Icon(Icons.settings_outlined),
              title: const Text('宠物设置'),
              onTap: () {
                Navigator.of(ctx).pop();
                _push(const PetSettingsPage());
              },
            ),
          ],
        ),
      ),
    );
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
    final cached = await Store.cachedBalance();
    if (!mounted) return;
    setState(() {
      _accounts = accounts;
      if (_acct >= accounts.length) _acct = 0;
      _balance = cached?.total ?? '';
      _currency = cached?.currency ?? 'CNY';
      _balanceAt = cached?.at;
    });
  }

  /// 刷新余额：DeepSeek / Kimi 有公开接口，其它供应商只显示「已连接」
  Future<void> _refreshBalance() async {
    if (_accounts.isEmpty) {
      setState(() => _balanceNote = '尚未配置账户，点按添加');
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
        _balance = b.total;
        _currency = b.currency;
        _balanceAt = DateTime.now();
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
      _tab = 0;
      _chatTick++;
    });
    Navigator.of(context).maybePop();
  }

  Future<void> _newChat() async {
    setState(() {
      _sessionId = '';
      _tab = 0;
      _chatTick++;
    });
    Navigator.of(context).maybePop();
  }

  Future<void> _push(Widget page) async {
    _scaffoldKey.currentState?.closeDrawer();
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
    _petTimer?.cancel();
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
        onDrawerChanged: (open) => PetHost.visible.value = !open,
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
      padding: const EdgeInsets.symmetric(horizontal: WD.gap8),
      child: Row(
        children: [
          IconButton(
            onPressed: _openDrawer,
            icon: Icon(Icons.menu, color: WhaleColors.textPrimary),
          ),
          const SizedBox(width: WD.gap4),
          _segmented(),
          const Spacer(),
          IconButton(
            tooltip: '新建对话',
            onPressed: () {
              setState(() {
                _sessionId = '';
                _tab = 0;
                _chatTick++;
              });
            },
            icon: Icon(
              Icons.add_comment_outlined,
              size: 20,
              color: WhaleColors.textGrey,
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
    final portrait = size.height >= size.width;
    final width = portrait
        ? math.min(size.width * 0.82, 360.0)
        : math.min(size.width * 0.36, 340.0);
    return Drawer(
      width: width,
      backgroundColor: WhaleColors.bg,
      child: SafeArea(
        child: Column(
            children: [
              _balanceCard(),
              Divider(height: 1, color: WhaleColors.divider),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  WD.pagePadding,
                  WD.gap8,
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
                  WD.gap12,
                  WD.gap8,
                  WD.gap4,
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
                padding: const EdgeInsets.only(left: WD.pagePadding, bottom: WD.gap8),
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
                      child: Text(engineText,
                          key: ValueKey(engineText),
                          style: TextStyle(
                              fontSize: 10, color: WhaleColors.textGrey)),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: WD.gap8),
            ],
        ),
      ),
    );
  }

  Widget _balanceCard() {
    final hasAcct = _accounts.isNotEmpty;
    final acct = hasAcct ? _accounts[_acct] : null;
    final show = _poked
        ? '¥0.00'
        : (_balance.isEmpty
              ? '--'
              : (_currency == 'CNY' ? '¥$_balance' : '$_balance $_currency'));
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        WD.pagePadding,
        WD.gap8,
        WD.pagePadding,
        WD.gap4,
      ),
      child: WaveCard(
        radius: WD.cardRadius,
        showCharacter: false,
        riceFill: _poked ? 0 : _riceFill(),
        onShake: (ax, ay) => _shakeEgg(ax, ay),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_accounts.length > 1)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (var i = 0; i < _accounts.length; i++)
                      GestureDetector(
                        onTap: () => setState(() => _acct = i),
                        child: Container(
                          margin: const EdgeInsets.only(right: 6, bottom: 4),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: _acct == i
                                ? WhaleColors.blue.withOpacity(0.12)
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            _accounts[i].name,
                            style: TextStyle(
                              fontSize: 10,
                              color: _acct == i
                                  ? WhaleColors.blue
                                  : WhaleColors.textGrey,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        show,
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                          color: WhaleColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      GestureDetector(
                        onTap: hasAcct ? _refreshBalance : _openAddAccount,
                        child: Text(
                          _balanceNote.isEmpty
                              ? (acct == null ? '添加账户' : acct.name)
                              : _balanceNote,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 10,
                            color: hasAcct
                                ? WhaleColors.textGrey
                                : WhaleColors.blue,
                          ),
                        ),
                      ),
                      const PeakPriceLine(),
                    ],
                  ),
                ),
                if (_refreshing)
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else
                  IconButton(
                    tooltip: '刷新余额',
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      setState(() => _poked = false);
                      _refreshBalance();
                    },
                    icon: Icon(
                      Icons.refresh,
                      size: 18,
                      color: WhaleColors.blue,
                    ),
                  ),
              ],
            ),
            Row(
              children: [
                TextButton(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    minimumSize: const Size(0, 28),
                  ),
                  onPressed: _openAccounting,
                  child:
                      const Text('小鲸鱼账本', style: TextStyle(fontSize: 11)),
                ),
                TextButton(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    minimumSize: const Size(0, 28),
                  ),
                  onPressed: _openTopUp,
                  child:
                      const Text('给鲸鲸买饭', style: TextStyle(fontSize: 11)),
                ),
                TextButton(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    minimumSize: const Size(0, 28),
                  ),
                  onPressed: _editApiKey,
                  child: const Text('更改 API Key',
                      style: TextStyle(fontSize: 11)),
                ),
              ],
            ),
          ],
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

  void _sayQuip() {
    _eggTimer?.cancel();
    setState(() => _eggBubble = WhaleQuips.pick());
    _eggTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _eggBubble = null);
    });
  }

  /// 摇晃/倒置触发：饭撒掉、余额显示归零，等于一次「不可信状态」提醒
  void _shakeEgg(double ax, double ay) {
    if (_poked) return;
    _eggTimer?.cancel();
    setState(() {
      _poked = true;
      _eggBubble = WhaleQuips.pickEgg();
    });
    _eggTimer = Timer(const Duration(seconds: 5), () {
      if (mounted) setState(() => _eggBubble = null);
    });
  }

  Widget _newChatRow() {
    return InkWell(
      onTap: _newChat,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: WD.pagePadding,
          vertical: WD.gap8,
        ),
        child: Row(
          children: [
            Icon(Icons.add_comment_outlined, size: 18, color: WhaleColors.blue),
            const SizedBox(width: WD.gap8),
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
              WD.gap8,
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
              horizontal: WD.gap8,
              vertical: 1,
            ),
            padding: const EdgeInsets.symmetric(
              horizontal: WD.gap8,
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
                Icon(
                  Icons.chat_bubble_outline,
                  size: 14,
                  color: active ? WhaleColors.blue : WhaleColors.textGrey,
                ),
                const SizedBox(width: WD.gap8),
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
              subtitle: const Text('只从本机列表移除，引擎数据不删'),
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
        await _tree.renameSession(s.id, name);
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
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('删除对话'),
            content: const Text('只从本机列表移除，引擎里的数据不会删除。'),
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
        setState(() => _hidden.add(s.id));
        await Store.setHiddenSessions(_hidden);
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
  Widget _drawerCards() {
    Widget card(IconData icon, String title, String sub, Color color, VoidCallback tap) {
      return Pressable(
        onTap: tap,
        child: Material(
        color: WhaleColors.surface,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: tap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, size: 18, color: color),
                const SizedBox(height: 6),
                Text(title,
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: WhaleColors.textPrimary)),
                const SizedBox(height: 2),
                Text(sub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 10, color: WhaleColors.textGrey)),
              ],
            ),
          ),
        ),
      ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(WD.pagePadding, WD.gap8, WD.pagePadding, WD.gap8),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          SizedBox(
            width: 96,
            child: card(Icons.settings_outlined, '选项', '账户与功能',
                WhaleColors.blue, () {
              _push(SettingsPage(
                runner: RealRunner(),
                refreshTick: 0,
                visible: true,
              ));
            }),
          ),
          SizedBox(
            width: 96,
            child: card(
              Icons.vpn_key_outlined,
              'API Key',
              '填写或修改',
              WhaleColors.blue,
              _editApiKey,
            ),
          ),
        ],
      ),
    );
  }

  /// 添加供应商账户：余额卡未配置时的入口
  Future<void> _openAddAccount() async {
    var preset = kProviderPresets.first;
    final nameCtrl = TextEditingController(text: preset.name);
    final urlCtrl = TextEditingController(text: preset.baseUrl);
    final keyCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('添加账户'),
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
                  decoration: const InputDecoration(labelText: '名称'),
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
    if (ok != true || !mounted) return;
    final accounts = await AccountStore.load();
    accounts.add(ProviderAccount(
      id: 'a${DateTime.now().millisecondsSinceEpoch}',
      name: nameCtrl.text.trim().isEmpty ? preset.name : nameCtrl.text.trim(),
      provider: preset.name,
      baseUrl: urlCtrl.text.trim(),
      apiKey: keyCtrl.text.trim(),
      createdAt: DateTime.now().millisecondsSinceEpoch,
    ));
    await AccountStore.save(accounts);
    if (!mounted) return;
    setState(() {
      _accounts = accounts;
      _acct = accounts.length - 1;
    });
    await _loadBalance();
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
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(value.isEmpty ? '已清除 API Key' : 'API Key 已保存')),
      );
  }

  Widget _drawerRow(IconData icon, String title, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: WD.pagePadding,
          vertical: WD.gap12,
        ),
        child: Row(
          children: [
            Icon(icon, size: 20, color: WhaleColors.blue),
            const SizedBox(width: WD.gap12),
            Text(
              title,
              style: TextStyle(
                fontSize: WD.fontBody,
                color: WhaleColors.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _engineRow() {
    final phase = ServiceManager.instance.phaseOf('dsh');
    final (text, color) = switch (phase) {
      ServicePhase.running => ('引擎运行中', WhaleColors.ok),
      ServicePhase.starting ||
      ServicePhase.stopping => ('引擎启动中', WhaleColors.warn),
      _ => ('引擎未启动', WhaleColors.textGrey),
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        WD.pagePadding,
        WD.gap8,
        WD.pagePadding,
        0,
      ),
      child: Row(
        children: [
          Icon(Icons.circle, size: 7, color: color),
          const SizedBox(width: 6),
          Text(
            text,
            style: TextStyle(fontSize: WD.fontAux, color: WhaleColors.textGrey),
          ),
        ],
      ),
    );
  }
}
