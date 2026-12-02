import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/chat_controller.dart';
import '../chat/error_kind.dart';
import '../chat/session_titles.dart';
import '../widgets/action_sheet.dart';
import '../widgets/workspace_image.dart';
import '../chat/protocol_parse.dart';
import '../container/engine_service.dart';
import '../container/engine_state.dart';
import '../service/manager.dart';
import '../store.dart';
import '../speech/tts.dart';
import '../pet/pet_broadcast.dart';
import '../theme.dart';
import '../theme/tokens.dart';
import '../widgets/composer_metrics.dart';
import '../util/file_attach.dart';
import '../util/file_service.dart';
import '../util/image_attach.dart';
import '../util/app_log.dart';
import '../util/perm.dart';
import '../util/share.dart';
import '../util/camera_capture.dart';
import '../util/zip_writer.dart';
import 'phone_control_page.dart';
import 'logs_page.dart';
import 'workspace_files_page.dart';
import '../widgets/chat_motion.dart';

/// 原生对话页：直接连本机 DSH 引擎，不再套 WebView
///
/// 布局照「聊天软件」而不是「控制台」来：问题在右、回答在左，
/// 流式时末尾有光标，工具调用收成一行灰条，审批用底部弹层。
class ChatPage extends StatefulWidget {
  /// 嵌到主页里时不要自己的 Scaffold/AppBar，头部改成一行
  final bool embedded;

  /// 从侧栏点进来时直接打开某个会话
  final String initialSessionId;

  /// 指定工作区目录：新会话在这个目录里开（多工作区用）
  final String? cwd;

  /// 点「新对话」时置为 true：启动后必须显式 session/create，不能复用旧会话
  final bool forceNew;

  const ChatPage({
    super.key,
    this.embedded = false,
    this.initialSessionId = '',
    this.cwd,
    this.forceNew = false,
  });

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> with WidgetsBindingObserver {
  final ChatController _c = ChatController();
  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();

  bool _booting = true;
  bool _autoRestartTried = false;
  bool _errorExpanded = false;

  /// 待发送的图片（发送后清空）
  PickedImage? _pendingImage;

  /// 待发送的文件（发送后清空）
  PickedFile? _pendingFile;

  /// 斜杠命令补全
  List<Map<String, dynamic>> _slash = [];

  /// 内联语音听写
  static const MethodChannel _voiceCh = MethodChannel('whaledock/voice');
  bool _dictating = false;
  Timer? _dictFallback;
  String _dictBase = '';
  double _dictLevel = 0;

  /// 语音识别进行中：按钮换成实心麦克风并禁用

  String _savedSession = '';
  DateTime? _turnStarted;
  int _turnTokensAtStart = 0;
  bool _lastSending = false;
  bool _lastBusy = false;
  bool _lastError = false;

  /// 「朗读回复」开关（选项 › 语音）：开着时新回复落地就念
  bool _autoRead = false;
  String _lastReadId = '';

  /// 贴底跟随：只有用户本来就在底部时才自动滚到底，往上翻读历史不打扰
  bool _stickToBottom = true;

  /// 每个会话各存一份草稿，切会话不丢字
  final Map<String, String> _drafts = {};
  String _draftSession = '';
  bool _startingEngine = false;
  String _queuedText = '';
  PickedImage? _queuedImage;
  PickedFile? _queuedFile;

  /// 当前对话连接对应的引擎地址；引擎重启后端口/token 会变，需要重连
  String _engineUrl = '';
  bool _reconnecting = false;

  bool _foreground = true;
  bool _wasSending = false;

  @override
  void initState() {
    super.initState();
    EngineStateMachine.instance.addListener(_onEngineState);
    _voiceCh.setMethodCallHandler(_onVoiceEvent);
    WidgetsBinding.instance.addObserver(this);
    _c.addListener(_onChange);
    _scroll.addListener(_onScroll);
    _loadVoicePrefs();
    _boot();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final left = _scroll.position.maxScrollExtent - _scroll.position.pixels;
    final stick = left < 64;
    if (stick != _stickToBottom) {
      setState(() => _stickToBottom = stick);
    }
  }

  Future<void> _loadVoicePrefs() async {
    final on = await Store.ttsEnabled();
    final rate = await Store.ttsRate();
    await TtsService.instance.init();
    await TtsService.instance.setRate(rate);
    if (!mounted) return;
    setState(() => _autoRead = on);
  }

  Future<void> _boot() async {
    setState(() => _booting = true);
    try {
      await ServiceManager.instance.init();
      if (EngineService.instance.phase.value != EnginePhase.running) {
        await EngineService.instance.reconcile();
      }
      // 引擎状态统一由状态机负责：未就绪时按设置自动准备一次
      if (EngineStateMachine.instance.status != EngineStatus.ready) {
        await EngineStateMachine.instance.ensureReady();
        if (!mounted) return;
      }
      final url = EngineStateMachine.instance.url;
      if (url.isEmpty) return;
      await _c.start(url);
      // 引擎刚起时端口/token 可能还没真正可用：给一段短重试窗口，
      // 不把「还没就绪」直接当成交互错误甩给用户
      var attempt = 0;
      final retryDeadline = DateTime.now().add(const Duration(seconds: 45));
      while (!_c.ready &&
          attempt < 20 &&
          mounted &&
          DateTime.now().isBefore(retryDeadline)) {
        attempt++;
        AppLog.info('连接未就绪，第 $attempt 次重试');
        _c.clearError();
        await Future<void>.delayed(const Duration(milliseconds: 800));
        if (!mounted) return;
        final next = EngineStateMachine.instance.url;
        if (next.isEmpty) continue;
        await _c.start(next);
      }
      if (!_c.ready) {
        final err = _c.error;
        if (!_autoRestartTried &&
            (err.contains('Connection refused') ||
                err.contains('SocketException') ||
                err.contains('会话流断开'))) {
          _autoRestartTried = true;
          AppLog.info('检测到引擎疑似退出，尝试自动重启');
          final ok = await EngineStateMachine.instance.restart();
          if (!mounted) return;
          if (ok) {
            final u = EngineStateMachine.instance.url;
            if (u.isNotEmpty) {
              _c.clearError();
              await _c.start(u);
            }
          }
        }
      }
      if (!_c.ready) {
        AppLog.info('连接重试结束仍未就绪');
      } else {
        _c.clearError();
        _engineUrl = EngineStateMachine.instance.url;
        AppLog.info('连接成功 attempt=$attempt');
      }
      _c.startSubagentPolling();
      final want = widget.initialSessionId;
      if (widget.forceNew) {
        await _c.newSession(cwd: widget.cwd);
        if (!mounted) return;
      } else if (want.isEmpty && widget.cwd != null && widget.cwd!.isNotEmpty) {
        await _c.newSession(cwd: widget.cwd);
        if (!mounted) return;
      } else if (want.isNotEmpty && want != _c.sessionId) {
        await _c.openSession(want);
      }
      if (_c.sessionId.isNotEmpty) await _applyDefaultModel();
    } catch (_) {
      // 连接失败由控制器展示，这里只保证界面不在「启动中」卡死
    } finally {
      if (mounted) {
        setState(() => _booting = false);
        // 收尾对一次状态：启动过程中引擎可能已经换地址，_onEngineState 当时被
        // _booting 挡掉了，这里补一次检查，避免停在旧连接上
        _onEngineState();
      }
    }
  }

  /// 把「模型」页选中的默认模型应用到新会话；没有对应模型就不动
  Future<void> _applyDefaultModel() async {
    final prefs = await SharedPreferences.getInstance();
    final want = prefs.getString('default_model') ?? '';
    final provider = prefs.getString('default_provider') ?? '';
    if (want.isEmpty || _c.sessionId.isEmpty) return;
    final catalog = await _c.loadModelCatalog();
    // 先按供应商匹配，避免两个渠道都有同名模型时选错；没有供应商时只接受唯一候选
    final matches = catalog
        .where((o) =>
            o.model == want &&
            (provider.isEmpty ||
                o.provider == provider ||
                o.provider.contains(provider) ||
                provider.contains(o.provider)))
        .toList();
    if (matches.length == 1) {
      await _c.selectModel(matches.first);
      return;
    }
    final byModel = catalog.where((o) => o.model == want).toList();
    if (byModel.length == 1) await _c.selectModel(byModel.first);
  }

  /// 引擎进程没了：先停到干净状态再拉起，然后走一次完整 boot
  Future<void> _restartEngine() async {
    if (_startingEngine) return;
    _startingEngine = true;
    try {
      setState(() => _booting = true);
      ScaffoldMessenger.of(context)
        ..removeCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('正在重启引擎…')));
      final ok = await EngineStateMachine.instance.restart();
      if (!mounted) return;
      if (!ok) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('引擎重启失败，请到引擎参数重试')),
        );
        return;
      }
      await _boot();
    } finally {
      _startingEngine = false;
      if (mounted) setState(() => _booting = false);
    }
  }

  Future<void> _startEngine() async {
    if (_startingEngine) return;
    setState(() => _startingEngine = true);
    await EngineStateMachine.instance.ensureReady();
    if (!mounted) return;
    setState(() => _startingEngine = false);
    await _boot();
  }

  void _onEngineState() {
    if (!mounted) return;
    final machine = EngineStateMachine.instance;
    // 引擎重启后（端口/token 变化）旧连接已不可用：重新连一次并恢复当前会话。
    // _booting 期间由 _boot 自己连，_reconnecting 防止事件抖动时重复触发。
    final url = machine.url;
    if (!_booting &&
        !_reconnecting &&
        machine.status == EngineStatus.ready &&
        url.isNotEmpty &&
        url != _engineUrl) {
      unawaited(_reconnect(url));
    }
    setState(() {});
  }

  /// 引擎地址变化后重连，并回到重启前的会话（标题/草稿/滚动位置都保留）
  Future<void> _reconnect(String url) async {
    if (_reconnecting) return;
    _reconnecting = true;
    final keep = _c.sessionId;
    try {
      await _c.start(url);
      if (!mounted) return;
      // 没连上就不记地址：保持旧值，下一次引擎状态变化时再试
      if (!_c.ready) return;
      if (keep.isNotEmpty && keep != _c.sessionId) {
        await _c.openSession(keep);
      }
      if (!mounted) return;
      _engineUrl = url;
    } catch (_) {
      // 连不上就保持旧地址，下一次引擎状态变化时再试
    } finally {
      _reconnecting = false;
      if (mounted) setState(() {});
    }
  }

  void _onChange() {
    if (!mounted) return;
    _petBroadcast();
    setState(() {});
    if (_c.sessionId.isNotEmpty && _c.sessionId != _savedSession) {
      _savedSession = _c.sessionId;
      Store.setLastSessionId(_savedSession);
    }
    _maybeAutoRead();
    _maybeNotifyReply();
    if (!_c.sending &&
        (_queuedText.isNotEmpty || _queuedImage != null || _queuedFile != null)) {
      final t = _queuedText;
      final img = _queuedImage;
      final file = _queuedFile;
      _queuedText = '';
      _queuedImage = null;
      _queuedFile = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _input.text = t;
        _pendingImage = img;
        _pendingFile = file;
        _send();
      });
    }
    // 切会话：先存旧草稿，再取新会话的草稿
    if (_c.sessionId != _draftSession) {
      if (_draftSession.isNotEmpty) _drafts[_draftSession] = _input.text;
      _draftSession = _c.sessionId;
      _input.text = _drafts[_draftSession] ?? '';
      _stickToBottom = true;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients || !_stickToBottom) return;
      _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
    // 审批/提问改成流内卡片：不再弹窗，滚到底就能看到
    if (_c.pendingApproval != null || _c.pendingQuestion != null) {
      _stickToBottom = true;
    }
  }

  /// 新回复落地且开了朗读时，自动念出来（只念一次，流式中不念）
  /// 挂件播报：开始/结束/等确认/出错各说一句
  void _petBroadcast() {
    final busy = _c.pendingApproval != null || _c.pendingQuestion != null;
    if (busy && !_lastBusy) {
      if (_c.pendingApproval != null) {
        PetBroadcast.review();
      } else {
        PetBroadcast.question();
      }
    }
    _lastBusy = busy;
    if (_lastSending && !_c.sending) {
      final started = _turnStarted;
      var secs = 0;
      if (started != null) {
        secs = DateTime.now().difference(started).inSeconds;
      }
      final total = _c.inputTokens + _c.outputTokens;
      final tokens = total > _turnTokensAtStart
          ? total - _turnTokensAtStart
          : total;
      if (secs > 0 || tokens > 0) {
        PetBroadcast.done(tokens: tokens, seconds: secs);
      }
    }
    _lastSending = _c.sending;
    final hasError = _c.error.isNotEmpty;
    if (hasError && !_lastError) PetBroadcast.failed();
    _lastError = hasError;
  }

  void _maybeAutoRead() {
    if (!_autoRead) return;
    if (_c.bubbles.isEmpty) return;
    final last = _c.bubbles.last;
    if (last.role != BubbleRole.assistant) return;
    if (last.streaming || last.failed) return;
    if (last.text.trim().isEmpty) return;
    if (last.id == _lastReadId) return;
    _lastReadId = last.id;
    TtsService.instance.speak(last.text);
  }

  /// 引擎提问卡：选项是气泡式可点条，支持多选，可补一句自定义回答
  /// 重命名会话：打开中的会话直接改，其他会话先切换再改
  Future<void> _renameSession(String id, String oldTitle) async {
    final input = TextEditingController(text: oldTitle);
    final title = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('重命名会话'),
        content: TextField(
          controller: input,
          autofocus: true,
          decoration: const InputDecoration(hintText: '会话名称'),
          onSubmitted: (v) => Navigator.of(ctx).pop(v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(input.text),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (title == null || title.trim().isEmpty) return;
    if (id != _c.sessionId) await _c.openSession(id);
    if (!mounted) return;
    final ok = await _c.renameSession(title);
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(ok ? '已重命名' : '重命名失败')));
  }

  /// 排队消息：撤回或立即发送某一条
  Future<void> _showQueue() async {
    final items = await _c.loadQueue();
    if (!mounted) return;
    if (items.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('没有排队中的消息')));
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: StatefulBuilder(
          builder: (ctx, setD) => ListView(
            shrinkWrap: true,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  WD.pagePadding,
                  0,
                  WD.pagePadding,
                  WD.gap6,
                ),
                child: Text(
                  '排队消息',
                  style: TextStyle(
                    fontSize: WD.fontStrong,
                    fontWeight: FontWeight.w600,
                    color: WhaleColors.textPrimary,
                  ),
                ),
              ),
              for (final it in items)
                ListTile(
                  dense: true,
                  title: Text(
                    _queueText(it),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: WD.fontBody),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextButton(
                        onPressed: () async {
                          final id = _queueItemId(it);
                          if (id.isEmpty) return;
                          await _c.queueAction(id, 'steer');
                          if (!mounted) return;
                          Navigator.of(ctx).pop();
                        },
                        child: const Text('立即发送'),
                      ),
                      TextButton(
                        onPressed: () async {
                          final id = _queueItemId(it);
                          if (id.isEmpty) return;
                          await _c.queueAction(id, 'remove');
                          if (!mounted) return;
                          Navigator.of(ctx).pop();
                        },
                        child: const Text('撤回'),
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

  String _queueText(Map<String, dynamic> it) {
    final t = it['text']?.toString() ?? '';
    if (t.isNotEmpty) return t;
    final c = it['content'];
    if (c is List) {
      for (final p in c) {
        if (p is Map) {
          final v = p['text']?.toString() ?? '';
          if (v.isNotEmpty) return v;
        }
      }
    }
    return '（无文字内容）';
  }

  String _queueItemId(Map<String, dynamic> it) {
    for (final k in ['itemId', 'id', 'messageId', 'requestId']) {
      final v = it[k]?.toString() ?? '';
      if (v.isNotEmpty) return v;
    }
    return '';
  }

  /// 对话详情：轨迹、统计、子代理四个页签，一页看完
  Future<void> _showChatDetails() async {
    final projections = await _c.loadProjections();
    if (!mounted) return;
    final turns = _c.bubbles
        .where((b) => b.role == BubbleRole.assistant && !b.summary)
        .length;
    final tools = _c.bubbles.where((b) => b.role == BubbleRole.tool).length;
    final stats = projections['sessionStats'];
    final outline = projections['turnOutline'];
    final sid = _c.sessionId;
    final shortId = sid.length > 8 ? sid.substring(0, 8) : sid;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: DefaultTabController(
          length: 4,
          child: SizedBox(
            height: MediaQuery.of(ctx).size.height * 0.78,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    WD.pagePadding,
                    0,
                    WD.pagePadding,
                    0,
                  ),
                  child: Row(
                    children: [
                      Text(
                        '对话详情',
                        style: TextStyle(
                          fontSize: WD.fontStrong,
                          fontWeight: FontWeight.w600,
                          color: WhaleColors.textPrimary,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        shortId,
                        style: TextStyle(
                          fontSize: WD.fontAux,
                          color: WhaleColors.textGrey,
                        ),
                      ),
                    ],
                  ),
                ),
                TabBar(
                  labelStyle: TextStyle(fontSize: WD.fontAux),
                  tabs: const [
                    Tab(text: '轨迹'),
                    Tab(text: '统计'),
                    Tab(text: '子代理'),
                    Tab(text: '文件'),
                  ],
                ),
                Expanded(
                  child: TabBarView(
                    children: [
                      // 轨迹：最近轮次
                      ListView(
                        padding: const EdgeInsets.all(WD.pagePadding),
                        children: [
                          if (outline is List && outline.isNotEmpty)
                            for (final t in outline.reversed)
                              if (t is Map)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '第 ${t['turn']} 轮',
                                        style: TextStyle(
                                          fontSize: WD.fontAux,
                                          fontWeight: FontWeight.w600,
                                          color: WhaleColors.blue,
                                        ),
                                      ),
                                      Text(
                                        (t['prompt']?.toString() ?? '').isEmpty
                                            ? '（无输入）'
                                            : t['prompt'].toString(),
                                        maxLines: 3,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: WD.fontAux,
                                          height: 1.5,
                                          color: WhaleColors.textPrimary,
                                        ),
                                      ),
                                    ],
                                  ),
                                )
                              else
                                Text(
                                  '暂无轮次记录',
                                  style: TextStyle(
                                    fontSize: WD.fontAux,
                                    color: WhaleColors.textGrey,
                                  ),
                                ),
                        ],
                      ),
                      // 统计
                      ListView(
                        padding: const EdgeInsets.all(WD.pagePadding),
                        children: [
                          _detailRow('回复轮次', '$turns'),
                          _detailRow('工具调用', '$tools'),
                          _detailRow(
                            '模型',
                            _c.currentModelLabel.isEmpty
                                ? '未读取'
                                : _c.currentModelLabel,
                          ),
                          _detailRow('子代理', '${_c.subagents.length}'),
                          if (stats is Map)
                            _detailRow(
                              '引擎统计',
                              '${stats['turns'] ?? 0} 轮 · ${stats['steps'] ?? 0} 步'
                                  ' · 工具 ${((stats['toolMs'] as num?)?.toDouble() ?? 0) ~/ 1000} 秒',
                            ),
                          if (_c.inputTokens + _c.outputTokens > 0)
                            _detailRow(
                              '最近用量',
                              '输入 ${_c.inputTokens} · 输出 ${_c.outputTokens}',
                            ),
                        ],
                      ),
                      // 子代理
                      ListView(
                        padding: const EdgeInsets.all(WD.pagePadding),
                        children: [
                          for (final sa in _c.subagents)
                            ListTile(
                              dense: true,
                              title: Text(
                                sa.title,
                                style: TextStyle(fontSize: WD.fontBody),
                              ),
                              subtitle: Text(
                                sa.running ? '运行中' : '已结束',
                                style: TextStyle(
                                  fontSize: WD.fontAux,
                                  color: WhaleColors.textGrey,
                                ),
                              ),
                              onTap: () => _c.openSession(sa.id),
                            ),
                          if (_c.subagents.isEmpty)
                            Text(
                              '没有派出子代理',
                              style: TextStyle(
                                fontSize: WD.fontAux,
                                color: WhaleColors.textGrey,
                              ),
                            ),
                        ],
                      ),
                      // 文件
                      ListView(
                        padding: const EdgeInsets.all(WD.pagePadding),
                        children: [
                          ListTile(
                            leading: const Icon(Icons.folder_open_outlined),
                            title: const Text('工作区文件'),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () {
                              Navigator.of(ctx).pop();
                              Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => const WorkspaceFilesPage(),
                                ),
                              );
                            },
                          ),
                          ListTile(
                            leading: const Icon(Icons.photo_library_outlined),
                            title: const Text('产出的文件'),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () {
                              Navigator.of(ctx).pop();
                              Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => const WorkspaceFilesPage(
                                    initialPath: 'generated',
                                  ),
                                ),
                              );
                            },
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _detailRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Text(
            label,
            style: TextStyle(fontSize: WD.fontAux, color: WhaleColors.textGrey),
          ),
          const Spacer(),
          Text(
            value,
            style: TextStyle(
              fontSize: WD.fontAux,
              color: WhaleColors.textPrimary,
            ),
          ),
        ],
      ),
    );
  }

  /// 导出：分享文本，或导出 ZIP（Markdown + JSON）
  Future<void> _exportMenu() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.text_snippet_outlined),
              title: const Text('分享为文本'),
              onTap: () => Navigator.of(ctx).pop('text'),
            ),
            ListTile(
              leading: const Icon(Icons.folder_zip_outlined),
              title: const Text('导出为 ZIP'),
              subtitle: const Text('Markdown + JSON，保存后可分享'),
              onTap: () => Navigator.of(ctx).pop('zip'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'text') {
      await _shareTranscript();
    } else {
      await _exportZip();
    }
  }

  /// 导出 ZIP：不压缩，直接打包 md 与 json 两个文件
  Future<void> _exportZip() async {
    if (_c.bubbles.isEmpty) return;
    final md = StringBuffer();
    final json = <String, dynamic>{
      'sessionId': _c.sessionId,
      'title': _c.title,
      'model': _c.currentModelLabel,
      'exportedAt': DateTime.now().toIso8601String(),
      'messages': <Map<String, dynamic>>[],
    };
    md.writeln('# 鲸坞对话导出\n');
    md.writeln('- 会话：${_c.sessionId}');
    md.writeln('- 模型：${_c.currentModelLabel}');
    md.writeln('- 导出时间：${DateTime.now().toIso8601String()}\n');
    for (final b in _c.bubbles) {
      final role = switch (b.role) {
        BubbleRole.user => '用户',
        BubbleRole.assistant => '鲸鲸',
        BubbleRole.tool => '工具',
      };
      md.writeln('## $role\n');
      if (b.reasoning.isNotEmpty) {
        md.writeln('<details>\n<summary>思考过程</summary>\n');
        md.writeln(b.reasoning);
        md.writeln('\n</details>\n');
      }
      md.writeln(b.text);
      md.writeln();
      (json['messages'] as List).add({
        'role': b.role.name,
        'text': b.text,
        'reasoning': b.reasoning,
        'tool': b.tool,
      });
    }
    final zip = ZipWriter();
    zip.add('conversation.md', utf8.encode(md.toString()));
    zip.add('conversation.json', utf8.encode(jsonEncode(json)));
    final name = 'whaledock-${DateTime.now().millisecondsSinceEpoch}.zip';
    final path = await FileService.writeExport(name, zip.build());
    if (!mounted) return;
    if (path.isEmpty) {
      final reason = FileService.lastError;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '导出失败：${reason.isEmpty ? '无法写入文件' : reason}',
          ),
        ),
      );
      return;
    }
    final shared = await FileService.shareFile(path);
    if (!mounted) return;
    final reason = FileService.lastError;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          shared
              ? '已导出：$path'
              : '已写入 $path，但没能调起分享${reason.isEmpty ? '' : '：$reason'}',
        ),
      ),
    );
  }

  /// 导出当前对话为纯文本并调起系统分享  /// 导出当前对话为纯文本并调起系统分享
  Future<void> _shareTranscript() async {
    if (_c.bubbles.isEmpty) return;
    final buf = StringBuffer();
    if (_c.title.isNotEmpty) buf.writeln('# ${_c.title}\n');
    for (final b in _c.bubbles) {
      if (b.role == BubbleRole.user) {
        buf.writeln('我：${b.text}');
      } else if (b.role == BubbleRole.assistant && !b.summary) {
        buf.writeln('DSH：${b.text}');
      }
      buf.writeln();
    }
    await Share.text(buf.toString().trim());
  }

  /// 图片点开看大图
  void _showImage(Uint8List bytes) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.black,
        insetPadding: const EdgeInsets.all(12),
        child: Stack(
          children: [
            InteractiveViewer(child: Image.memory(bytes, fit: BoxFit.contain)),
            Positioned(
              right: 4,
              top: 4,
              child: IconButton(
                onPressed: () => Navigator.of(ctx).pop(),
                icon: const Icon(Icons.close, color: Colors.white),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 模型选择：按供应商分组，模型用卡片；选完再挑思考档位
  Future<void> _showModelPicker() async {
    final models = await _c.loadModelCatalog();
    if (!mounted) return;
    if (models.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('没有可用的模型，请先在设置里接入模型')));
      return;
    }
    final picked = await showModalBottomSheet<ModelOption>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(ctx).size.height * 0.75,
          ),
          child: _modelPicker(ctx, models),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    var effort = picked.defaultEffort;
    if (picked.efforts.length > 1) {
      effort = await _pickEffort(picked) ?? '';
    }
    if (!mounted) return;
    final ok = await _c.selectModel(picked, effort: effort);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(ok ? '已切换到 ${picked.name}' : '切换模型失败'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Widget _modelPicker(BuildContext ctx, List<ModelOption> models) {
    final groups = <String, List<ModelOption>>{};
    for (final m in models) {
      groups.putIfAbsent(m.providerName, () => []).add(m);
    }
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(WD.pagePadding, 0, WD.pagePadding, 12),
      children: [
        Text('选择模型', style: TextStyle(fontSize: WD.fontStrong, fontWeight: FontWeight.w600, color: WhaleColors.textPrimary)),
        const SizedBox(height: 8),
        for (final entry in groups.entries) ...[
          Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 6),
            child: Text(entry.key, style: TextStyle(fontSize: WD.fontAux, fontWeight: FontWeight.w600, color: WhaleColors.textGrey)),
          ),
          for (final m in entry.value)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Material(
                color: WhaleColors.surface,
                borderRadius: BorderRadius.circular(14),
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => Navigator.of(ctx).pop(m),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(m.name, style: TextStyle(fontSize: WD.fontBody, fontWeight: FontWeight.w600, color: WhaleColors.textPrimary)),
                              if (m.description.isNotEmpty) ...[
                                const SizedBox(height: 2),
                                Text(m.description, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: WD.fontAux, color: WhaleColors.textGrey)),
                              ],
                            ],
                          ),
                        ),
                        if (m.provider == _c.currentProvider && m.model == _c.currentModel)
                          Icon(Icons.check_circle, size: 20, color: WhaleColors.ok)
                        else
                          Icon(Icons.chevron_right, size: 18, color: WhaleColors.textGrey),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ],
    );
  }

  Future<String?> _pickEffort(ModelOption option) async {
    return showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                WD.pagePadding,
                0,
                WD.pagePadding,
                WD.gap6,
              ),
              child: Text(
                '思考档位',
                style: TextStyle(
                  fontSize: WD.fontStrong,
                  fontWeight: FontWeight.w600,
                  color: WhaleColors.textPrimary,
                ),
              ),
            ),
            for (final e in option.efforts)
              ListTile(
                title: Text(e.name, style: TextStyle(fontSize: WD.fontBody)),
                trailing:
                    e.id ==
                        (_c.currentEffort.isEmpty
                            ? option.defaultEffort
                            : _c.currentEffort)
                    ? Icon(Icons.check, size: 18, color: WhaleColors.ok)
                    : null,
                onTap: () => Navigator.of(ctx).pop(e.id),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _showSessions() async {
    final list = await _c.listSessions();
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(
                Icons.add_comment_outlined,
                color: WhaleColors.blue,
              ),
              title: const Text('新对话'),
              onTap: () async {
                Navigator.of(ctx).pop();
                await _c.newSession();
              },
            ),
            Divider(height: 1, color: WhaleColors.divider),
            if (list.isEmpty)
              Padding(
                padding: const EdgeInsets.all(WD.gap12),
                child: Text(
                  '还没有别的会话',
                  style: TextStyle(
                    fontSize: WD.fontAux,
                    color: WhaleColors.textGrey,
                  ),
                ),
              )
            else
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: list.length,
                  itemBuilder: (_, i) {
                    final s = list[i];
                    final at = s.updatedAt;
                    final title = SessionTitles.instance.titleOf(s.id);
                    final label = at == null
                        ? (title ?? s.id)
                        : '${title ?? s.id.substring(0, 8)} · ${_relative(at)}';
                    return ListTile(
                      leading: Icon(
                        Icons.chat_bubble_outline,
                        size: 20,
                        color: s.id == _c.sessionId
                            ? WhaleColors.blue
                            : WhaleColors.textGrey,
                      ),
                      title: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: WD.fontBody,
                          color: WhaleColors.textPrimary,
                        ),
                      ),
                      trailing: s.running
                          ? Icon(Icons.circle, size: 8, color: WhaleColors.ok)
                          : null,
                      onTap: () async {
                        Navigator.of(ctx).pop();
                        await _c.openSession(s.id);
                      },
                      onLongPress: () async {
                        final act = await showModalBottomSheet<String>(
                          context: context,
                          builder: (m) => SafeArea(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                ListTile(
                                  leading: const Icon(Icons.edit_outlined),
                                  title: const Text('重命名'),
                                  onTap: () => Navigator.of(m).pop('rename'),
                                ),
                                ListTile(
                                  leading: const Icon(
                                    Icons.format_quote_outlined,
                                  ),
                                  title: const Text('引用到输入框'),
                                  onTap: () => Navigator.of(m).pop('quote'),
                                ),
                              ],
                            ),
                          ),
                        );
                        if (!mounted || act == null) return;
                        if (act == 'rename') {
                          await _renameSession(s.id, s.title);
                          return;
                        }
                        final snippet = await _c.quoteSnippet(s.id);
                        if (!mounted || snippet.isEmpty) return;
                        final merged =
                            '${_input.text}${_input.text.isEmpty ? '' : '\n'}$snippet\n';
                        _input.value = TextEditingValue(
                          text: merged,
                          selection: TextSelection.collapsed(
                            offset: merged.length,
                          ),
                        );
                        setState(() {});
                        if (ctx.mounted) Navigator.of(ctx).pop();
                      },
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }

  String _relative(DateTime at) {
    final d = DateTime.now().difference(at);
    if (d.inMinutes < 1) return '刚刚';
    if (d.inHours < 1) return '${d.inMinutes} 分钟前';
    if (d.inDays < 1) return '${d.inHours} 小时前';
    return '${d.inDays} 天前';
  }

  /// 审批卡：流内展示，不再弹窗
  Widget _approvalCard(PendingApproval p) {
    return Container(
      margin: const EdgeInsets.fromLTRB(
        WD.pagePadding,
        WD.gap10,
        WD.pagePadding,
        WD.gap3,
      ),
      padding: const EdgeInsets.all(WD.gap10),
      decoration: BoxDecoration(
        color: WhaleColors.surface,
        borderRadius: BorderRadius.circular(WD.cardRadius),
        border: Border.all(color: WhaleColors.warn.withOpacity(0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.shield_outlined, size: 18, color: WhaleColors.warn),
              const SizedBox(width: WD.gap6),
              Expanded(
                child: Text(
                  '${p.toolName} 需要确认',
                  style: TextStyle(
                    fontSize: WD.fontBody,
                    fontWeight: FontWeight.w600,
                    color: WhaleColors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          if (p.reason.isNotEmpty) ...[
            const SizedBox(height: WD.gap6),
            Text(
              p.reason,
              style: TextStyle(
                fontSize: WD.fontAux,
                height: 1.5,
                color: WhaleColors.textGrey,
              ),
            ),
          ],
          const SizedBox(height: WD.gap10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => _c.answerApproval(false),
                  child: const Text('拒绝'),
                ),
              ),
              const SizedBox(width: WD.gap10),
              Expanded(
                child: FilledButton(
                  onPressed: () => _c.answerApproval(true),
                  child: const Text('允许一次'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _questionCard(PendingQuestion p) =>
      _QuestionCard(pending: p, onSubmit: _c.answerQuestion);

  /// 消息长按菜单：复制；用户消息可以再发一次
  Future<void> _bubbleMenu(ChatBubble b) async {
    if (b.role == BubbleRole.tool) return;
    final isUser = b.role == BubbleRole.user;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.copy_all_outlined),
              title: const Text('复制'),
              onTap: () {
                Clipboard.setData(ClipboardData(text: b.text));
                Navigator.of(ctx).pop();
              },
            ),
            if (!isUser)
              ListTile(
                leading: const Icon(Icons.volume_up_outlined),
                title: const Text('朗读'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  TtsService.instance.speak(b.text);
                },
              ),
            ListTile(
              leading: const Icon(Icons.ios_share),
              title: const Text('分享'),
              onTap: () {
                Navigator.of(ctx).pop();
                Share.text(b.text);
              },
            ),
            if (isUser)
              ListTile(
                leading: const Icon(Icons.refresh),
                title: const Text('重新发送'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _input.text = b.text;
                  _input.selection = TextSelection.collapsed(
                    offset: b.text.length,
                  );
                },
              ),
          ],
        ),
      ),
    );
  }

  /// 生成中长按发送：插话 / 排队 / 停止；不在生成中直接发送
  Future<void> _showSendMode() async {
    if (!_c.sending) {
      _send();
      return;
    }
    final mode = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.bolt),
              title: const Text('插话'),
              subtitle: const Text('进入下一步，当前这一步不中断'),
              onTap: () => Navigator.of(ctx).pop('steer'),
            ),
            ListTile(
              leading: const Icon(Icons.list_alt),
              title: const Text('排队'),
              subtitle: const Text('本轮结束后再发送'),
              onTap: () => Navigator.of(ctx).pop('queue'),
            ),
            ListTile(
              leading: const Icon(Icons.stop_circle_outlined),
              title: const Text('停止本轮'),
              subtitle: const Text('立刻停止当前生成'),
              onTap: () => Navigator.of(ctx).pop('stop'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || mode == null) return;
    switch (mode) {
      case 'steer':
        _send();
      case 'queue':
        _send(queue: true);
      case 'stop':
        await _c.stop();
    }
  }

  void _send({bool queue = false}) {
    final text = _input.text;
    final image = _pendingImage;
    final file = _pendingFile;
    if (text.trim().isEmpty && image == null && file == null) return;
    if (!_c.ready) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('引擎未就绪，消息没发出${_c.error.isEmpty ? '' : '：${_c.error}'}')),
      );
      return;
    }
    // 排队由应用层持有：当前回合结束后才真正发送，可撤回
    if (queue && _c.sending) {
      _queuedText = text;
      _queuedImage = image;
      _queuedFile = file;
      _input.clear();
      setState(() {
        _pendingImage = null;
        _pendingFile = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已排队，本轮结束后发送')),
      );
      return;
    }
    // 以 / 开头的单行当命令执行，不发给模型
    if (image == null && file == null && text.trim().startsWith('/')) {
      _input.clear();
      _drafts.remove(_c.sessionId);
      _stickToBottom = true;
      setState(() => _slash = []);
      _c.runCommand(text);
      return;
    }
    _input.clear();
    _drafts.remove(_c.sessionId);
    _stickToBottom = true;
    setState(() {
      _pendingImage = null;
      _pendingFile = null;
    });
    _turnStarted = DateTime.now();
    _turnTokensAtStart = _c.inputTokens + _c.outputTokens;
    PetBroadcast.start();
    _c.send(text, image: image, file: file, queueWhileBusy: queue);
  }

  /// 输入框左侧「+」：dsh-go 风格的磁贴面板
  Future<void> _attachMenu() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            WD.pagePadding,
            0,
            WD.pagePadding,
            WD.gap12,
          ),
          child: Wrap(
            spacing: WD.gap10,
            runSpacing: WD.gap10,
            children: [
              _plusTile(
                ctx,
                'image',
                Icons.photo_library_outlined,
                '相册',
                WhaleColors.blue,
              ),
              _plusTile(
                ctx,
                'camera',
                Icons.photo_camera_outlined,
                '拍照',
                WhaleColors.ok,
              ),
              _plusTile(ctx, 'file', Icons.attach_file, '文件', WhaleColors.warn),
              _plusTile(
                ctx,
                'ref',
                Icons.alternate_email,
                '引用文件',
                const Color(0xFF12B5A5),
              ),
              _plusTile(ctx, 'this', Icons.tune, '本对话', WhaleColors.textGrey),
            ],
          ),
        ),
      ),
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'image':
        await _pickImage();
      case 'camera':
        final shot = await CameraCapture.take();
        if (!mounted || shot == null) return;
        setState(() => _pendingImage = shot);
      case 'file':
        final picked = await FileAttach.pick();
        if (!mounted || picked == null) return;
        setState(() => _pendingFile = picked);
      case 'ref':
        await _insertFileReference();
      case 'gen':
        await _showGenerate();
      case 'this':
        await _showThisChat();
    }
  }

  Widget _plusTile(
    BuildContext sheetCtx,
    String value,
    IconData icon,
    String label,
    Color tint,
  ) {
    return GestureDetector(
      onTap: () => Navigator.of(sheetCtx).pop(value),
      child: Container(
        width: plusTileWidth(MediaQuery.sizeOf(context).width),
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: WhaleColors.surface,
          borderRadius: BorderRadius.circular(WD.cardRadius),
          border: Border.all(color: WhaleColors.divider),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: tint.withOpacity(0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, size: 20, color: tint),
            ),
            const SizedBox(height: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: WD.fontAux,
                color: WhaleColors.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 引用工作区文件：把相对路径插进输入框
  Future<void> _insertFileReference() async {
    final rel = await Navigator.of(context).push<String>(
      MaterialPageRoute<String>(
        builder: (_) => const WorkspaceFilesPage(pickMode: true),
      ),
    );
    if (!mounted || rel == null || rel.isEmpty) return;
    final prefix = _input.text.isEmpty ? '' : ' ';
    final merged = '${_input.text}$prefix@$rel ';
    _input.value = TextEditingValue(
      text: merged,
      selection: TextSelection.collapsed(offset: merged.length),
    );
    setState(() {});
  }

  /// 生成：交给主机的生图命令（装了生图插件才有 /image）
  /// 输入以 / 开头时给出命令补全（dsh-go 的斜杠面板简化版）
  bool _atPickerOpen = false;

  /// 输入 @ 时打开工作区文件选择，选中后写回成 @相对路径
  Future<void> _maybeAtFile() async {
    if (_atPickerOpen) return;
    final text = _input.text;
    if (!text.endsWith('@')) return;
    _atPickerOpen = true;
    final picked = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const WorkspaceFilesPage(pickMode: true)),
    );
    _atPickerOpen = false;
    if (!mounted) return;
    if (picked == null || picked.isEmpty) {
      final t = _input.text;
      if (t.endsWith('@')) {
        _input.text = t.substring(0, t.length - 1);
      }
      return;
    }
    final t = _input.text;
    final base = t.endsWith('@') ? t.substring(0, t.length - 1) : t;
    final merged = '$base@$picked ';
    _input.value = TextEditingValue(
      text: merged,
      selection: TextSelection.collapsed(offset: merged.length),
    );
    setState(() {});
  }

  Future<void> _maybeSlash() async {
    final text = _input.text;
    if (!text.startsWith('/')) {
      if (_slash.isNotEmpty) setState(() => _slash = []);
      return;
    }
    final all = await _c.loadCommands();
    if (!mounted) return;
    final prefix = text.substring(1).split(' ').first.toLowerCase();
    final next = all
        .where(
          (c) => (c['name']?.toString() ?? '').toLowerCase().startsWith(prefix),
        )
        .take(6)
        .toList();
    setState(() => _slash = next);
  }

  Future<void> _showGenerate() async {
    final prompt = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('生成图片'),
        content: TextField(
          controller: prompt,
          autofocus: true,
          maxLines: 3,
          decoration: const InputDecoration(
            hintText: '描述想要的画面',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('生成'),
          ),
        ],
      ),
    );
    final text = prompt.text.trim();
    if (ok != true || text.isEmpty || !mounted) return;
    await _c.runCommand('/image $text');
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('已提交；主机装了生图插件才会开始生成')));
  }

  /// 本对话：计划模式、权限档位、手机操控
  Future<void> _showThisChat() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SwitchListTile(
                value: _c.planMode,
                title: Text('计划模式', style: TextStyle(fontSize: WD.fontBody)),
                subtitle: Text(
                  '先出方案、不动手；离开用同一开关',
                  style: TextStyle(
                    fontSize: WD.fontAux,
                    color: WhaleColors.textGrey,
                  ),
                ),
                onChanged: (v) async {
                  await _c.runCommand(v ? '/plan' : '/plan off');
                  setD(() {});
                },
              ),
              ListTile(
                dense: true,
                leading: Icon(
                  Icons.verified_user_outlined,
                  size: 20,
                  color: WhaleColors.blue,
                ),
                title: Text('权限档位', style: TextStyle(fontSize: WD.fontBody)),
                subtitle: Text(
                  _c.approvalPolicy.isEmpty ? '默认' : _c.approvalPolicy,
                  style: TextStyle(
                    fontSize: WD.fontAux,
                    color: WhaleColors.textGrey,
                  ),
                ),
              ),
              ListTile(
                dense: true,
                leading: Icon(
                  Icons.accessible_forward,
                  size: 20,
                  color: WhaleColors.blue,
                ),
                title: Text('手机操控', style: TextStyle(fontSize: WD.fontBody)),
                subtitle: Text(
                  '开启无障碍后由引擎读屏与操作',
                  style: TextStyle(
                    fontSize: WD.fontAux,
                    color: WhaleColors.textGrey,
                  ),
                ),
                onTap: () {
                  Navigator.of(ctx).pop();
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const PhoneControlPage(),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _startDictation() async {
    if (_dictating) return;
    if (!await Perm.recordAudioGranted() && !await Perm.requestRecordAudio()) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('需要麦克风权限才能语音输入')),
      );
      return;
    }
    _dictBase = _input.text;
    setState(() {
      _dictating = true;
      _dictLevel = 0;
    });
    try {
      await _voiceCh.invokeMethod<bool>('dictationStart');
      // 某些 ROM 的 SpeechRecognizer 只进入聆听、不回调结果：超时后改用系统识别框兜底
      _dictFallback?.cancel();
      _dictFallback = Timer(const Duration(seconds: 4), _fallbackRecognize);
    } catch (_) {
      if (!mounted) return;
      setState(() => _dictating = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('语音识别启动失败')),
      );
    }
  }

  Future<void> _fallbackRecognize() async {
    if (!_dictating || !mounted) return;
    _dictFallback = null;
    try {
      await _voiceCh.invokeMethod<bool>('dictationCancel');
    } catch (_) {}
    if (!mounted) return;
    setState(() => _dictating = false);
    try {
      final text = await _voiceCh.invokeMethod<String>('recognize');
      if (!mounted || text == null || text.trim().isEmpty) return;
      final merged = '$_dictBase${text.trim()}';
      _input.value = TextEditingValue(
        text: merged,
        selection: TextSelection.collapsed(offset: merged.length),
      );
    } catch (_) {}
  }

  Future<void> _stopDictation() async {
    _dictFallback?.cancel();
    _dictFallback = null;
    try {
      await _voiceCh.invokeMethod<bool>('dictationStop');
    } catch (_) {}
    if (mounted) setState(() => _dictating = false);
  }

  Future<void> _cancelDictation() async {
    _dictFallback?.cancel();
    _dictFallback = null;
    try {
      await _voiceCh.invokeMethod<bool>('dictationCancel');
    } catch (_) {}
    if (!mounted) return;
    _input.value = TextEditingValue(
      text: _dictBase,
      selection: TextSelection.collapsed(offset: _dictBase.length),
    );
    setState(() => _dictating = false);
  }

  Future<void> _onVoiceEvent(MethodCall call) async {
    if (call.method != 'dictationEvent') return;
    final m = (call.arguments as Map?) ?? const {};
    final type = m['type']?.toString() ?? '';
    final text = m['text']?.toString() ?? '';
    final rms = (m['rms'] as num?)?.toDouble() ?? 0;
    if (!mounted) return;
    switch (type) {
      case 'level':
        setState(() => _dictLevel = rms);
      case 'partial':
      case 'final':
        _dictFallback?.cancel();
        _dictFallback = null;
        final merged = _dictBase + text;
        _input.value = TextEditingValue(
          text: merged,
          selection: TextSelection.collapsed(offset: merged.length),
        );
        setState(() {
          if (type == 'final') _dictating = false;
        });
      case 'error':
        setState(() => _dictating = false);
        final code = m['text']?.toString() ?? '';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('语音识别失败（错误 $code）')),
        );
    }
  }

  /// 外接键盘：Enter 发送，Shift+Enter 换行；软键盘行为不变
  KeyEventResult _composerKeys(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey != LogicalKeyboardKey.enter &&
        event.logicalKey != LogicalKeyboardKey.numpadEnter) {
      return KeyEventResult.ignored;
    }
    if (HardwareKeyboard.instance.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    if (_input.text.trim().isEmpty &&
        _pendingImage == null &&
        _pendingFile == null) {
      return KeyEventResult.ignored;
    }
    _send();
    return KeyEventResult.handled;
  }

  Future<void> _pickImage() async {
    final picked = await ImageAttach.pick();
    if (!mounted || picked == null) return;
    setState(() => _pendingImage = picked);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
  }

  /// 应用在后台时，回复落地就发一条系统通知；前台不打扰
  void _maybeNotifyReply() {
    if (_c.sending == _wasSending) return;
    final finished = _wasSending && !_c.sending;
    _wasSending = _c.sending;
    if (!finished || _foreground) return;
    if (_c.bubbles.isEmpty) return;
    final last = _c.bubbles.last;
    if (last.role != BubbleRole.assistant || last.failed) return;
    final text = last.text.trim();
    if (text.isEmpty) return;
    final brief = text.length > 60 ? '${text.substring(0, 60)}…' : text;
    Store.notifyReply().then((on) {
      if (on) Perm.notifyDone('DSH 有新回复', brief);
    });
  }

  @override
  void dispose() {
    EngineStateMachine.instance.removeListener(_onEngineState);
    _voiceCh.setMethodCallHandler(null);
    WidgetsBinding.instance.removeObserver(this);
    _c.removeListener(_onChange);
    _c.dispose();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final content = _content();
    if (widget.embedded) {
      return Container(color: WhaleColors.bg, child: content);
    }
    return Scaffold(
      backgroundColor: WhaleColors.bg,
      appBar: AppBar(
        title: Text(_c.title.isEmpty ? '对话' : _c.title),
        actions: _headerActions(),
      ),
      body: content,
    );
  }

  List<Widget> _headerActions() => [
    IconButton(
      tooltip: '更多',
      onPressed: _showMoreActions,
      icon: const Icon(Icons.more_horiz),
    ),
    if (_c.sending)
      IconButton(
        tooltip: '停止生成',
        onPressed: _c.stop,
        icon: const Icon(Icons.stop_circle_outlined),
      ),
  ];

  Future<void> _showMoreActions() {
    return showWdActionSheet(
      context,
      title: '对话操作',
      groups: [
        WdActionGroup(actions: [
          WdAction(
            icon: Icons.edit_outlined,
            label: '重命名对话',
            onTap: () => _renameSession(_c.sessionId, _c.title),
          ),
          WdAction(
            icon: Icons.ios_share,
            label: '导出对话',
            onTap: _exportMenu,
          ),
          WdAction(
            icon: Icons.info_outline,
            label: '对话详情',
            onTap: _showChatDetails,
          ),
        ]),
        WdActionGroup(title: '会话', actions: [
          WdAction(
            icon: Icons.tune,
            label: '切换模型',
            description: '当前对话的模型与推理强度',
            onTap: _showModelPicker,
          ),
          WdAction(
            icon: Icons.queue,
            label: '排队消息',
            description: '查看、撤回或立即发送',
            onTap: _showQueue,
          ),
          WdAction(
            icon: Icons.swap_horiz,
            label: '切换会话',
            onTap: _showSessions,
          ),
        ]),
      ],
    );
  }

  Widget _content() {
    final engineRunning = EngineStateMachine.instance.isReady;
    return Column(
      children: [
        if (widget.embedded) _embeddedHeader(),
        if (_c.parentSessionId.isNotEmpty) _parentBar(),
        if (_c.subagents.isNotEmpty) _subagentBar(),
        if (_c.connecting || _c.error.isNotEmpty) _statusBar(),
        Expanded(
          child: Stack(
            children: [
              Positioned.fill(
                child: _booting ? _loading() : _body(engineRunning),
              ),
              // 上翻历史时给一个回到底部的入口：新消息不会把正在读的位置顶走
              if (!_stickToBottom && _c.bubbles.isNotEmpty)
                Positioned(
                  right: 16,
                  bottom: 8,
                  child: FloatingActionButton.small(
                    heroTag: 'chat-bottom',
                    backgroundColor: WhaleColors.surface,
                    foregroundColor: WhaleColors.blue,
                    onPressed: () {
                      _stickToBottom = true;
                      _scroll.jumpTo(_scroll.position.maxScrollExtent);
                    },
                    child: const Icon(Icons.arrow_downward, size: 18),
                  ),
                ),
            ],
          ),
        ),
        _inputBar(),
      ],
    );
  }

  /// 嵌在主页时的头部：标题 + 会话/停止两个动作，不占 AppBar 高度
  Widget _embeddedHeader() {
    return Container(
      height: 44,
      padding: const EdgeInsets.only(left: WD.pagePadding, right: WD.gap3),
      child: Row(
        children: [
          Expanded(
            child: Text(
              _c.title.isEmpty ? '对话' : _c.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: WD.fontBody,
                fontWeight: FontWeight.w600,
                color: WhaleColors.textPrimary,
              ),
            ),
          ),
          ..._headerActions(),
        ],
      ),
    );
  }

  /// 当前对话本身是子代理：给一条返回上级的入口
  Widget _parentBar() {
    return InkWell(
      onTap: _c.openParent,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(
          horizontal: WD.pagePadding,
          vertical: WD.gap6,
        ),
        color: WhaleColors.surface,
        child: Row(
          children: [
            Icon(Icons.arrow_back, size: 16, color: WhaleColors.blue),
            const SizedBox(width: 6),
            Text(
              '返回上级对话',
              style: TextStyle(fontSize: WD.fontAux, color: WhaleColors.blue),
            ),
          ],
        ),
      ),
    );
  }

  /// 派出的子代理：一个胶囊，点开看谱系
  Widget _subagentBar() {
    final running = _c.subagents.where((s) => s.running).length;
    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          WD.pagePadding,
          WD.gap6,
          WD.pagePadding,
          0,
        ),
        child: ActionChip(
          avatar: Stack(
            clipBehavior: Clip.none,
            children: [
              Icon(
                Icons.account_tree_outlined,
                size: 16,
                color: WhaleColors.blue,
              ),
              if (running > 0)
                Positioned(
                  right: -1,
                  top: -1,
                  child: Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: WhaleColors.ok,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
            ],
          ),
          label: Text(
            running > 0
                ? '${_c.subagents.length} 个子代理 · $running 个在跑'
                : '${_c.subagents.length} 个子代理',
            style: TextStyle(
              fontSize: WD.fontAux,
              color: WhaleColors.textPrimary,
            ),
          ),
          onPressed: _showSubagents,
        ),
      ),
    );
  }

  Future<void> _showSubagents() async {
    await _c.refreshSubagents();
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView.builder(
          shrinkWrap: true,
          itemCount: _c.subagents.length,
          itemBuilder: (_, i) {
            final s = _c.subagents[i];
            return ListTile(
              leading: Icon(
                s.running ? Icons.autorenew : Icons.alt_route,
                size: 20,
                color: s.running ? WhaleColors.ok : WhaleColors.textGrey,
              ),
              title: Text(
                s.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: WD.fontBody,
                  color: WhaleColors.textPrimary,
                ),
              ),
              subtitle: Text(
                s.running ? '进行中' : '已结束',
                style: TextStyle(
                  fontSize: WD.fontAux,
                  color: WhaleColors.textGrey,
                ),
              ),
              onTap: () async {
                Navigator.of(ctx).pop();
                await _c.openSession(s.id);
              },
            );
          },
        ),
      ),
    );
  }

  Widget _loading() => Center(
    child: SizedBox(
      width: 22,
      height: 22,
      child: CircularProgressIndicator(
        strokeWidth: 2.4,
        color: WhaleColors.blue,
      ),
    ),
  );

  Widget _statusBar() {
    final err = _c.error;
    if (err.isNotEmpty) {
      return Container(
        width: double.infinity,
        margin: const EdgeInsets.fromLTRB(
          WD.pagePadding,
          WD.gap6,
          WD.pagePadding,
          0,
        ),
        padding: const EdgeInsets.all(WD.gap10),
        decoration: BoxDecoration(
          color: WhaleColors.surface,
          borderRadius: BorderRadius.circular(WD.buttonRadius),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.error_outline, size: 18, color: WhaleColors.danger),
            const SizedBox(width: WD.gap6),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    classifyChatError(err).title,
                    style: TextStyle(
                      fontSize: WD.fontAux,
                      fontWeight: FontWeight.w600,
                      color: WhaleColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    classifyChatError(err).hint,
                    style: TextStyle(
                      fontSize: WD.fontAux,
                      color: WhaleColors.textGrey,
                    ),
                  ),
                  const SizedBox(height: 2),
                  SelectableText(
                    err,
                    maxLines: _errorExpanded ? null : 3,
                    style: TextStyle(
                      fontSize: 10,
                      color: WhaleColors.textGrey.withOpacity(0.8),
                    ),
                  ),
                  if (err.length > 120)
                    TextButton(
                      onPressed: () => setState(
                          () => _errorExpanded = !_errorExpanded),
                      child: Text(
                        _errorExpanded ? '收起详情' : '展开详情',
                        style: const TextStyle(fontSize: 11),
                      ),
                    ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 4,
                    children: [
                      TextButton(
                        onPressed: () async {
                          await Clipboard.setData(ClipboardData(text: err));
                          if (!mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('错误信息已复制')),
                          );
                        },
                        child: const Text('复制错误', style: TextStyle(fontSize: 11)),
                      ),
                      TextButton(
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                              builder: (_) => const LogsPage()),
                        ),
                        child: const Text('打开日志', style: TextStyle(fontSize: 11)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            TextButton(onPressed: _booting ? null : _boot, child: const Text('重试')),
            TextButton(
              onPressed: _restartEngine,
              child: const Text('重启引擎'),
            ),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: WD.gap6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: WhaleColors.blue,
            ),
          ),
          const SizedBox(width: WD.gap6),
          Text(
            _c.status.isEmpty ? '正在连接引擎' : _c.status,
            style: TextStyle(fontSize: WD.fontAux, color: WhaleColors.textGrey),
          ),
        ],
      ),
    );
  }

  Widget _body(bool engineRunning) {
    if (!engineRunning) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(WD.pagePadding),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.power_settings_new,
                size: 40,
                color: WhaleColors.textGrey,
              ),
              const SizedBox(height: WD.gap10),
              Text(
                'DSH 引擎还没运行',
                style: TextStyle(
                  fontSize: WD.fontStrong,
                  color: WhaleColors.textPrimary,
                ),
              ),
              const SizedBox(height: WD.gap3),
              Text(
                '启动之后就能在这里直接对话',
                style: TextStyle(
                  fontSize: WD.fontAux,
                  color: WhaleColors.textGrey,
                ),
              ),
              const SizedBox(height: WD.gap12),
              FilledButton(
                onPressed: _startingEngine ? null : _startEngine,
                child: Text(_startingEngine ? '正在启动' : '启动引擎'),
              ),
            ],
          ),
        ),
      );
    }
    final approval = _c.pendingApproval;
    final question = _c.pendingQuestion;
    final extra = (approval != null || question != null) ? 1 : 0;
    if (_c.bubbles.isEmpty && extra == 0) {
      return _suggestions();
    }
    return ListView.builder(
      controller: _scroll,
      padding: const EdgeInsets.symmetric(vertical: WD.gap6),
      itemCount: _c.bubbles.length + extra,
      itemBuilder: (_, i) {
        if (i < _c.bubbles.length) return _bubble(_c.bubbles[i]);
        if (approval != null) return _approvalCard(approval);
        if (question != null) return _questionCard(question);
        return const SizedBox.shrink();
      },
    );
  }

  Widget _bubble(ChatBubble b) =>
      ChatFadeIn(key: ValueKey(b.id), child: _bubbleBody(b));

  Widget _bubbleBody(ChatBubble b) {
    if (b.summary) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: WD.gap6),
        child: Center(
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: b.detail.isEmpty ? null : () => _showToolDetail(b),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.check_circle_outline,
                      size: 12, color: WhaleColors.textGrey),
                  const SizedBox(width: 4),
                  Text(
                    b.text,
                    style: TextStyle(
                        fontSize: WD.fontAux, color: WhaleColors.textGrey),
                  ),
                  if (b.detail.isNotEmpty)
                    Icon(Icons.expand_more,
                        size: 14, color: WhaleColors.textGrey),
                ],
              ),
            ),
          ),
        ),
      );
    }
    if (b.role == BubbleRole.tool) return _toolRow(b);
    final isUser = b.role == BubbleRole.user;
    final width = MediaQuery.of(context).size.width;
    final maxWidth = math.min(width * 0.82, 720.0);
    if (isUser) {
      return Align(
        alignment: Alignment.centerRight,
        child: GestureDetector(
          onLongPress: () => _bubbleMenu(b),
          child: Container(
            constraints: BoxConstraints(maxWidth: maxWidth),
            margin: const EdgeInsets.fromLTRB(
              48,
              WD.gap3,
              WD.pagePadding,
              WD.gap3,
            ),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
              color: WhaleColors.blue,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (b.imageBytes != null) ...[
                  GestureDetector(
                    onTap: () => _showImage(b.imageBytes!),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Image.memory(
                        b.imageBytes!,
                        height: 160,
                        cacheWidth: 640,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                      ),
                    ),
                  ),
                  if (b.text.isNotEmpty) const SizedBox(height: 6),
                ],
                if (b.text.isNotEmpty)
                  Text(
                    b.text,
                    style: const TextStyle(
                      fontSize: 14,
                      height: 1.5,
                      color: Colors.white,
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    }
    // 助手：无框裸排、全宽；读起来像文档，不像聊天记录
    final imgs = markdownImagePaths(b.text);
    final shownText = imgs.isEmpty ? b.text : stripMarkdownImages(b.text);
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        constraints: BoxConstraints(maxWidth: maxWidth),
        margin: const EdgeInsets.fromLTRB(
          WD.pagePadding,
          WD.gap6,
          WD.pagePadding,
          WD.gap3,
        ),
        child: GestureDetector(
          onLongPress: () => _bubbleMenu(b),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (b.reasoning.isNotEmpty &&
                  (b.text.length > 80 || b.reasoning.length > 160)) ...[
                ReasoningBox(text: b.reasoning),
                const SizedBox(height: WD.gap6),
              ],
              if (b.streaming)
                PacedText(
                  text: shownText,
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.6,
                    color: b.failed
                        ? WhaleColors.danger
                        : WhaleColors.textPrimary,
                  ),
                )
              else
                Text(
                  shownText,
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.6,
                    color: b.failed
                        ? WhaleColors.danger
                        : WhaleColors.textPrimary,
                  ),
                ),
              for (final p in imgs)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: WorkspaceImage(path: p, fetch: _c.workspaceImage),
                ),
              if (!b.streaming && shownText.trim().isNotEmpty)
                _messageActions(b),
            ],
          ),
        ),
      ),
    );
  }

  /// 消息底部常驻操作行：不靠长按也能发现
  Widget _messageActions(ChatBubble b) {
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _miniAction(Icons.copy_all_outlined, '复制', () {
            Clipboard.setData(ClipboardData(text: b.text));
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('已复制'), duration: Duration(seconds: 1)),
            );
          }),
          _miniAction(Icons.ios_share, '分享', () => Share.text(b.text)),
          _miniAction(Icons.volume_up_outlined, '朗读',
              () => TtsService.instance.speak(b.text)),
          _miniAction(Icons.more_horiz, '更多', () => _bubbleMenu(b)),
        ],
      ),
    );
  }

  Widget _miniAction(IconData icon, String tip, VoidCallback onTap) {
    return IconButton(
      tooltip: tip,
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
      icon: Icon(icon, size: 16, color: WhaleColors.textGrey),
      onPressed: onTap,
    );
  }

  /// 工具行：32 高、图标 + 动词 + 摘要 + 状态尾，点开看完整参数与输出
  Widget _toolRow(ChatBubble b) {
    final done = b.text.isNotEmpty;
    return InkWell(
      onTap: b.detail.isEmpty ? null : () => _showToolDetail(b),
      child: Container(
        height: 32,
        margin: const EdgeInsets.symmetric(horizontal: WD.pagePadding),
        child: Row(
          children: [
            SizedBox(
              width: 24,
              child: Center(
                child: Icon(
                  done ? Icons.check : Icons.build_outlined,
                  size: 14,
                  color: done ? WhaleColors.ok : WhaleColors.textGrey,
                ),
              ),
            ),
            const SizedBox(width: WD.gap6),
            Expanded(
              child: Text(
                b.text.isEmpty ? '运行 · ${b.tool}' : '${b.tool} · ${b.text}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, color: WhaleColors.textGrey),
              ),
            ),
            if (b.detail.isNotEmpty)
              Icon(Icons.chevron_right, size: 16, color: WhaleColors.textGrey),
          ],
        ),
      ),
    );
  }

  Future<void> _showToolDetail(ChatBubble b) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            WD.pagePadding,
            0,
            WD.pagePadding,
            WD.pagePadding,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                b.tool,
                style: TextStyle(
                  fontSize: WD.fontStrong,
                  fontWeight: FontWeight.w600,
                  color: WhaleColors.textPrimary,
                ),
              ),
              const SizedBox(height: WD.gap6),
              Flexible(
                child: SingleChildScrollView(
                  child: SelectableText(
                    b.detail,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.5,
                      fontFamily: 'monospace',
                      color: WhaleColors.textPrimary,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 输入框上方状态条：计划模式 / 待办 / 目标
  /// 新对话的空态：给几条能直接点的开头，比只写「输入消息开始对话」有用
  Widget _suggestions() {
    const items = ['看看当前工作区里有什么', '解释这个项目的目录结构', '写一个脚本整理下载目录'];
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.chat_bubble_outline,
              size: 28,
              color: WhaleColors.textGrey,
            ),
            const SizedBox(height: WD.gap10),
            Text(
              '输入消息开始对话',
              style: TextStyle(
                color: WhaleColors.textGrey,
                fontSize: WD.fontBody,
              ),
            ),
            const SizedBox(height: WD.gap12),
            Wrap(
              spacing: WD.gap6,
              runSpacing: WD.gap6,
              alignment: WrapAlignment.center,
              children: [
                for (final it in items)
                  ActionChip(
                    label: Text(
                      it,
                      style: TextStyle(
                        fontSize: WD.fontAux,
                        color: WhaleColors.textPrimary,
                      ),
                    ),
                    backgroundColor: WhaleColors.surface,
                    side: BorderSide(color: WhaleColors.divider),
                    onPressed: () {
                      _input.text = it;
                      _input.selection = TextSelection.collapsed(
                        offset: it.length,
                      );
                      setState(() {});
                    },
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _dockBar() {
    final chips = <Widget>[];
    final usedTokens = _c.inputTokens + _c.outputTokens;
    if (usedTokens > 60000) {
      chips.add(
        _dockChip(
          Icons.memory,
          '上下文较长 · 新开对话',
          () async {
            await _c.newSession();
          },
        ),
      );
    }
    if (_c.planMode) {
      chips.add(_dockChip(Icons.lightbulb_outline, '计划模式', null));
    }
    if (_c.todos.isNotEmpty) {
      chips.add(
        _dockChip(
          Icons.checklist,
          '待办 ${_c.todoDone}/${_c.todos.length}',
          () => _showTodos(),
        ),
      );
    }
    if (_c.goalObjective.isNotEmpty) {
      final obj = _c.goalObjective;
      chips.add(
        _dockChip(
          Icons.flag_outlined,
          obj.length > 18 ? '${obj.substring(0, 18)}…' : obj,
          _showGoalSheet,
        ),
      );
    }
    if (chips.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(bottom: WD.gap6),
        child: _dockChip(Icons.flag_outlined, '设置目标', _showGoalSheet),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: WD.gap6),
      child: Wrap(spacing: WD.gap6, runSpacing: WD.gap3, children: chips),
    );
  }

  Widget _dockChip(IconData icon, String text, VoidCallback? onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: WhaleColors.bg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: WhaleColors.divider),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 13, color: WhaleColors.textGrey),
            const SizedBox(width: 4),
            Text(
              text,
              style: TextStyle(fontSize: 11, color: WhaleColors.textGrey),
            ),
          ],
        ),
      ),
    );
  }

  /// 目标：创建、暂停、继续、清除
  Future<void> _showGoalSheet() async {
    final ctrl = TextEditingController(text: _c.goalObjective);
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(ctx).viewInsets.bottom,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  WD.pagePadding,
                  0,
                  WD.pagePadding,
                  WD.gap6,
                ),
                child: Row(
                  children: [
                    Text(
                      '目标',
                      style: TextStyle(
                        fontSize: WD.fontStrong,
                        fontWeight: FontWeight.w600,
                        color: WhaleColors.textPrimary,
                      ),
                    ),
                    const Spacer(),
                    if (_c.goalPhase.isNotEmpty)
                      Text(
                        _c.goalPhase == 'blocked' ? '已阻塞' : '进行中',
                        style: TextStyle(fontSize: 11, color: WhaleColors.textGrey),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: WD.pagePadding),
                child: TextField(
                  controller: ctrl,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    hintText: '写一个要持续推进的目标',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(height: WD.gap6),
              Row(
                children: [
                  TextButton(
                    onPressed: () async {
                      final ok = await _c.createGoal(ctrl.text);
                      if (!mounted) return;
                      Navigator.of(ctx).pop();
                      if (!ok) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('创建失败，请查看对话里的提示')),
                        );
                      }
                    },
                    child: const Text('创建'),
                  ),
                  TextButton(
                    onPressed: () async {
                      await _c.goalAction('pause');
                      if (mounted) Navigator.of(ctx).pop();
                    },
                    child: const Text('暂停'),
                  ),
                  TextButton(
                    onPressed: () async {
                      await _c.goalAction('resume');
                      if (mounted) Navigator.of(ctx).pop();
                    },
                    child: const Text('继续'),
                  ),
                  TextButton(
                    onPressed: () async {
                      await _c.goalAction('clear');
                      if (mounted) Navigator.of(ctx).pop();
                    },
                    child: const Text('清除'),
                  ),
                  TextButton(
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      _c.stop();
                    },
                    child: const Text('停止本轮'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showTodos() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final t in _c.todos)
              ListTile(
                dense: true,
                leading: Icon(
                  t.done
                      ? Icons.check_circle
                      : (t.active
                            ? Icons.radio_button_checked
                            : Icons.radio_button_unchecked),
                  size: 18,
                  color: t.done ? WhaleColors.ok : WhaleColors.textGrey,
                ),
                title: Text(
                  t.content,
                  style: TextStyle(
                    fontSize: WD.fontBody,
                    decoration: t.done
                        ? TextDecoration.lineThrough
                        : TextDecoration.none,
                    color: t.done
                        ? WhaleColors.textGrey
                        : WhaleColors.textPrimary,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _inputBar() {
    final canSend = _c.ready && !_booting;
    final hasText = _input.text.trim().isNotEmpty;
    final hasImage = _pendingImage != null;
    final hasFile = _pendingFile != null;
    final canSubmit = canSend && (hasText || hasImage || hasFile);
    // 一个按钮四种态：有字→发送（生成中则是插话），没字→生成中为停止
    final IconData icon;
    final VoidCallback? onTap;
    if (!canSend) {
      icon = Icons.arrow_upward;
      onTap = null;
    } else if (canSubmit) {
      icon = _c.sending ? Icons.bolt : Icons.arrow_upward;
      onTap = _send;
    } else if (_c.sending) {
      icon = Icons.stop_circle_outlined;
      onTap = _c.stop;
    } else {
      icon = Icons.arrow_upward;
      onTap = null;
    }
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(
          WD.pagePadding,
          WD.gap6,
          WD.pagePadding,
          WD.gap6,
        ),
        color: WhaleColors.surface,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_slash.isNotEmpty)
              Wrap(
                spacing: WD.gap6,
                runSpacing: WD.gap3,
                children: [
                  for (final c in _slash)
                    ActionChip(
                      label: Text(
                        '/${c['name']}',
                        style: TextStyle(fontSize: WD.fontAux),
                      ),
                      onPressed: () {
                        final merged = '/${c['name']} ';
                        _input.value = TextEditingValue(
                          text: merged,
                          selection: TextSelection.collapsed(
                            offset: merged.length,
                          ),
                        );
                        setState(() => _slash = []);
                      },
                    ),
                ],
              ),
            _dockBar(),
            if (hasFile)
              Padding(
                padding: const EdgeInsets.only(bottom: WD.gap6),
                child: Row(
                  children: [
                    Icon(
                      Icons.insert_drive_file_outlined,
                      size: 20,
                      color: WhaleColors.blue,
                    ),
                    const SizedBox(width: WD.gap6),
                    Expanded(
                      child: Text(
                        '${_pendingFile!.name} · ${_pendingFile!.sizeLabel}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: WD.fontAux,
                          color: WhaleColors.textGrey,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: '移除',
                      onPressed: () => setState(() => _pendingFile = null),
                      icon: Icon(
                        Icons.close,
                        size: 18,
                        color: WhaleColors.textGrey,
                      ),
                    ),
                  ],
                ),
              ),
            if (hasImage)
              Padding(
                padding: const EdgeInsets.only(bottom: WD.gap6),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.memory(
                        _pendingImage!.bytes,
                        width: 44,
                        height: 44,
                        cacheWidth: 132,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) =>
                            const SizedBox(width: 44, height: 44),
                      ),
                    ),
                    const SizedBox(width: WD.gap6),
                    Text(
                      '待发送图片',
                      style: TextStyle(
                        fontSize: WD.fontAux,
                        color: WhaleColors.textGrey,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: '移除',
                      onPressed: () => setState(() => _pendingImage = null),
                      icon: Icon(
                        Icons.close,
                        size: 18,
                        color: WhaleColors.textGrey,
                      ),
                    ),
                  ],
                ),
              ),
            if (_dictating)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (var i = 0; i < 5; i++)
                      Container(
                        margin: const EdgeInsets.symmetric(horizontal: 2),
                        width: 3,
                        height: 6 +
                            18 *
                                ((_dictLevel + 2).clamp(0.0, 12.0) / 12.0) *
                                (0.5 + (i == 2 ? 0.5 : (i == 1 || i == 3 ? 0.3 : 0.1))),
                        decoration: BoxDecoration(
                          color: WhaleColors.blue,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                  ],
                ),
              ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                IconButton(
                  tooltip: '添加附件',
                  onPressed: _attachMenu,
                  icon: Icon(
                    Icons.add,
                    size: 22,
                    color: WhaleColors.blue,
                  ),
                ),
                IconButton(
                  tooltip: _dictating ? '取消听写' : '语音输入',
                  onPressed: _dictating ? _cancelDictation : _startDictation,
                  icon: Icon(
                    _dictating ? Icons.close : Icons.mic_none,
                    size: 22,
                    color: WhaleColors.blue,
                  ),
                ),
                Expanded(
                  child: Focus(
                    onKeyEvent: _composerKeys,
                    child: TextField(
                      controller: _input,
                      minLines: 1,
                      maxLines: 6,
                      textInputAction: TextInputAction.newline,
                      onChanged: (_) {
                        setState(() {});
                        _maybeSlash();
                        _maybeAtFile();
                      },
                      decoration: InputDecoration(
                        hintText: _dictating
                            ? '正在聆听…'
                            : (canSend
                                ? (_c.sending ? '插话会在下一步生效' : '和鲸鲸说点什么')
                                : '引擎未就绪'),
                        isDense: true,
                        filled: true,
                        fillColor: WhaleColors.bg,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(28),
                          borderSide: BorderSide(color: WhaleColors.divider),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: WD.gap6),
                GestureDetector(
                  onLongPress: canSubmit ? _showSendMode : null,
                  child: IconButton.filled(
                    tooltip: _c.sending && canSubmit ? '长按选择插话/排队' : null,
                    onPressed: _dictating ? _stopDictation : onTap,
                    icon: Icon(_dictating ? Icons.stop : icon),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 流内提问卡：选项是可点条，支持多选，可补一句自定义回答
class _QuestionCard extends StatefulWidget {
  final PendingQuestion pending;
  final Future<void> Function(
    Map<String, List<String>> selected,
    Map<String, String> custom,
  )
  onSubmit;

  const _QuestionCard({required this.pending, required this.onSubmit});

  @override
  State<_QuestionCard> createState() => _QuestionCardState();
}

class _QuestionCardState extends State<_QuestionCard> {
  final Map<String, Set<String>> _selected = {};
  final Map<String, String> _custom = {};

  @override
  void initState() {
    super.initState();
    for (final q in widget.pending.questions) {
      _selected[q.id] = <String>{};
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(
        WD.pagePadding,
        WD.gap10,
        WD.pagePadding,
        WD.gap3,
      ),
      padding: const EdgeInsets.all(WD.gap10),
      decoration: BoxDecoration(
        color: WhaleColors.surface,
        borderRadius: BorderRadius.circular(WD.cardRadius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '需要确认的问题',
            style: TextStyle(
              fontSize: WD.fontAux,
              fontWeight: FontWeight.w600,
              color: WhaleColors.textGrey,
            ),
          ),
          const SizedBox(height: WD.gap6),
          for (final q in widget.pending.questions) ...[
            if (q.header.isNotEmpty)
              Text(
                q.header,
                style: TextStyle(
                  fontSize: WD.fontAux,
                  color: WhaleColors.textGrey,
                ),
              ),
            Text(
              q.question,
              style: TextStyle(
                fontSize: WD.fontBody,
                height: 1.5,
                color: WhaleColors.textPrimary,
              ),
            ),
            const SizedBox(height: WD.gap6),
            Wrap(
              spacing: WD.gap6,
              runSpacing: WD.gap6,
              children: [
                for (final opt in q.options)
                  FilterChip(
                    label: Text(opt),
                    selected: _selected[q.id]!.contains(opt),
                    onSelected: (v) => setState(() {
                      if (q.multiSelect) {
                        v
                            ? _selected[q.id]!.add(opt)
                            : _selected[q.id]!.remove(opt);
                      } else {
                        _selected[q.id]!
                          ..clear()
                          ..add(opt);
                      }
                    }),
                  ),
              ],
            ),
            const SizedBox(height: WD.gap6),
            TextField(
              onChanged: (v) => _custom[q.id] = v,
              decoration: InputDecoration(
                hintText: '其他（可选）',
                isDense: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(WD.buttonRadius),
                  borderSide: BorderSide(color: WhaleColors.divider),
                ),
              ),
            ),
            const SizedBox(height: WD.gap10),
          ],
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: () => widget.onSubmit({
                for (final q in widget.pending.questions)
                  q.id: _selected[q.id]!.toList(),
              }, _custom),
              child: const Text('提交'),
            ),
          ),
        ],
      ),
    );
  }
}

/// 平滑吐字：按到达速度追赶目标文本，最少 24 字/秒
///
/// 不用「▍」光标：按速率把字吐出来，长停顿只冒一个静点，
/// 读起来比「整段突然出现 + 竖线闪烁」自然
