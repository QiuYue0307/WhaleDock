import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../chat/session_tree.dart';
import '../container/dsh_service.dart';
import '../service/manager.dart';
import '../store.dart';
import '../theme.dart';
import '../theme/tokens.dart';
import '../pet/pet_view.dart';
import 'chat_page.dart';
import 'harbor_page.dart';
import 'pet_settings_page.dart';
import 'settings_page.dart';
import 'workbench_page.dart';

/// 主页外壳：顶部 DSH / 鲸坞 两页，左侧抽屉放余额、会话树与「选项」
///
/// 跟 dsh-Go 学的两条：底部导航换成侧栏（手机竖屏时侧栏不占常驻空间），
/// 打开应用直接进对话——不再有「先点启动」这一步。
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
    _tree.addListener(_onTree);
    _loadBalance();
    _loadPet();
    ServiceManager.instance.tick.addListener(_onServiceTick);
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

  Future<void> _loadBalance() async {
    final cached = await Store.cachedBalance();
    if (!mounted) return;
    setState(() {
      _balance = cached?.total ?? '';
      _currency = cached?.currency ?? 'CNY';
    });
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

  @override
  void dispose() {
    _petTimer?.cancel();
    _tree.removeListener(_onTree);
    ServiceManager.instance.tick.removeListener(_onServiceTick);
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
        body: SafeArea(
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
              if (_petOn && _petHiddenUntil == null && _tab == 0)
                Positioned(
                  right: 12,
                  bottom: 8,
                  child: PetOverlay(
                    size: _petSize,
                    quiet: _petQuiet,
                    onLongPress: _petMenu,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _topBar() {
    return Container(
      height: 52,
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
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: WhaleColors.surface,
        borderRadius: BorderRadius.circular(WD.buttonRadius),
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
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 7),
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
    final width = math.min(MediaQuery.of(context).size.width * 0.86, 340.0);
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
            _drawerRow(Icons.settings_outlined, '选项', () {
              _push(
                SettingsPage(
                  runner: RealRunner(),
                  refreshTick: 0,
                  visible: true,
                ),
              );
            }),
            _drawerRow(Icons.desktop_windows_outlined, '网页工作台', () {
              _push(const WorkbenchPage());
            }),
            _engineRow(),
            const SizedBox(height: WD.gap8),
          ],
        ),
      ),
    );
  }

  Widget _balanceCard() {
    final has = _balance.isNotEmpty;
    final show = has
        ? (_currency == 'CNY' ? '¥$_balance' : '$_balance $_currency')
        : '点击查看账户与余额';
    return InkWell(
      onTap: () => _push(
        SettingsPage(runner: RealRunner(), refreshTick: 0, visible: true),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          WD.pagePadding,
          WD.gap16,
          WD.pagePadding,
          WD.gap12,
        ),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: WhaleColors.blue.withOpacity(0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                Icons.account_balance_wallet_outlined,
                size: 20,
                color: WhaleColors.blue,
              ),
            ),
            const SizedBox(width: WD.gap12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '余额',
                    style: TextStyle(
                      fontSize: WD.fontAux,
                      color: WhaleColors.textGrey,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    show,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: has ? WD.fontStrong : WD.fontAux,
                      fontWeight: has ? FontWeight.w700 : FontWeight.w400,
                      color: has
                          ? WhaleColors.textPrimary
                          : WhaleColors.textGrey,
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
    final children = <Widget>[];
    String? lastGroup;
    for (final s in _tree.sessions) {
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
                    s.title,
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
                  Icon(Icons.circle, size: 6, color: WhaleColors.ok),
              ],
            ),
          ),
        ),
      );
    }
    return ListView(children: children);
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
