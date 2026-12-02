import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'chat_parse.dart';
import 'chat_reducer.dart';
import 'session_titles.dart';
import 'command_copy.dart';
import '../pet/pet_mood.dart';
import 'dsh_connection.dart';
import '../util/app_log.dart';
import '../util/file_attach.dart';
import '../util/image_attach.dart';

/// 一条消息气泡
enum BubbleRole { user, assistant, tool }

class ChatBubble {
  final String id;
  final BubbleRole role;
  String text;
  String tool;
  String callId;
  bool streaming;
  bool failed;

  /// 轮末汇总（「已完成 · N 次工具调用」这类），渲染成一行居中小字
  bool summary;

  /// 工具调用的完整参数/输出，点开工具行时展示
  String detail;

  /// 本地发送的图片（引擎回传的历史不带宽高信息，只展示本地这份）
  Uint8List? imageBytes;

  /// 本地消息的 requestId：引擎回显时按它核销，避免按文本猜
  String requestId;

  /// 思考过程：默认折叠，点开才看
  String reasoning;

  ChatBubble({
    required this.id,
    required this.role,
    this.text = '',
    this.tool = '',
    this.callId = '',
    this.streaming = false,
    this.failed = false,
    this.summary = false,
    this.detail = '',
    this.imageBytes,
    this.reasoning = '',
    this.requestId = '',
  });
}

/// 模型目录里的一组供应商
class ModelOption {
  final String provider;
  final String providerName;
  final String model;
  final String name;
  final String description;
  final List<ModelEffort> efforts;
  final String defaultEffort;

  const ModelOption({
    required this.provider,
    required this.providerName,
    required this.model,
    required this.name,
    required this.description,
    required this.efforts,
    required this.defaultEffort,
  });
}

class ModelEffort {
  final String id;
  final String name;

  const ModelEffort({required this.id, required this.name});
}

/// 待办一条（来自 todo/write 事件）
class TodoItemLite {
  final String content;
  final String status;

  const TodoItemLite({required this.content, required this.status});

  bool get done => status == 'completed';
  bool get active => status == 'in_progress';
}

/// 当前对话派出的一个子代理（轻量谱系：只看直接下级，点进去再看它的下级）
class SubagentInfo {
  final String id;
  final String title;
  final bool running;
  final String parentId;

  const SubagentInfo({
    required this.id,
    required this.title,
    required this.running,
    required this.parentId,
  });
}

/// 会话列表里的一条（引擎只给 id/时间/运行状态，标题在投影里，暂不使用）
class SessionBrief {
  final String id;
  final DateTime? updatedAt;
  final bool running;
  final String parentId;
  final String origin;
  final String title;

  const SessionBrief({
    required this.id,
    this.updatedAt,
    this.running = false,
    this.parentId = '',
    this.origin = '',
    this.title = '',
  });
}

/// 引擎问的一个问题（对应 ask_user_question 工具）
class ChatQuestion {
  final String id;
  final String header;
  final String question;
  final List<String> options;
  final bool multiSelect;

  const ChatQuestion({
    required this.id,
    required this.header,
    required this.question,
    required this.options,
    required this.multiSelect,
  });
}

class PendingQuestion {
  final String eventId;
  final List<ChatQuestion> questions;

  const PendingQuestion({required this.eventId, required this.questions});
}

/// 引擎等着用户点「允许/拒绝」的一次工具调用
class PendingApproval {
  final String eventId;
  final String toolName;
  final String reason;

  const PendingApproval({
    required this.eventId,
    required this.toolName,
    required this.reason,
  });
}

/// 原生对话的控制器：连引擎、拉快照、发消息、收流式增量、回审批
///
/// 不做本地持久化：历史以引擎的会话快照为准，每次打开重新拉一遍，
/// 避免「界面记一套、引擎记一套」两边对不上。
class ChatController extends ChangeNotifier {
  DshConnection? _conn;
  StreamSubscription<Map<String, dynamic>>? _follow;
  StreamSubscription<Map<String, dynamic>>? _events;

  final List<ChatBubble> bubbles = [];
  String sessionId = '';
  String title = '';
  String status = '';
  String error = '';
  bool connecting = true;
  bool _sending = false;

  bool get sending => _sending;
  PendingApproval? pendingApproval;
  PendingQuestion? pendingQuestion;

  /// 当前对话派出的子代理，以及当前对话自己的上级
  final List<SubagentInfo> subagents = [];
  String parentSessionId = '';
  Timer? _subTimer;

  /// 会话流断线重连：最多三次，间隔 1/2/4 秒；成功收快照后清零
  int _retry = 0;
  Timer? _retryTimer;

  /// 流式增量通知节流：每 50 毫秒最多重建一次界面，长对话不卡
  Timer? _streamTimer;
  bool _streamDirty = false;

  String _clientId = '';

  /// 当前模型（来自 model/selection 事件；目录加载后可补显示名）
  String currentProvider = '';
  String currentModel = '';
  String currentEffort = '';
  String get currentModelLabel {
    if (currentModel.isEmpty) return '';
    final opt = _modelCache[currentProvider + '/' + currentModel];
    return opt?.name ?? currentModel;
  }

  String get currentEffortLabel {
    if (currentEffort.isEmpty) return '';
    final opt = _modelCache[currentProvider + '/' + currentModel];
    if (opt != null) {
      for (final e in opt.efforts) {
        if (e.id == currentEffort) return e.name;
      }
    }
    return currentEffort;
  }

  final Map<String, ModelOption> _modelCache = {};

  /// 输入框上方的状态：计划模式、待办、目标
  bool planMode = false;
  String approvalPolicy = '';

  /// 最近一次回复的 token 用量（引擎给了才有）
  int inputTokens = 0;
  int outputTokens = 0;
  List<TodoItemLite> todos = [];
  String goalObjective = '';
  String goalPhase = '';
  int get todoDone => todos.where((t) => t.done).length;
  final List<String> _pendingSends = [];
  String _liveId = '';
  int _liveSeq = 0;
  int _seq = 0;
  int _toolsThisTurn = 0;
  int _turnStartIndex = 0;
  bool _disposed = false;

  bool get ready => _conn != null && sessionId.isNotEmpty;

  Future<void> start(String launchUrl) async {
    AppLog.info('连接引擎 url=$launchUrl');
    _setStatus('正在连接引擎');
    // 引擎重启后是重新 start：先把旧连接/流收掉，避免旧流继续推事件、连接泄漏
    await _follow?.cancel();
    _follow = null;
    await _events?.cancel();
    _events = null;
    _conn?.close();
    _conn = null;
    // 这是「换引擎/首次连接」，不是断线重连：重试计数从零开始
    _retry = 0;
    _retryTimer?.cancel();
    try {
      final conn = await DshConnection.open(launchUrl);
      if (_disposed) {
        conn.close();
        return;
      }
      _conn = conn;
      // 复用最近的会话；没有就新建一个
      final list = await conn.call('session/list', {
        '_request': <String, dynamic>{},
      });
      final items = (list['items'] as List?) ?? const [];
      if (items.isNotEmpty && items.first is Map) {
        sessionId = (items.first as Map)['sessionId']?.toString() ?? '';
      }
      if (sessionId.isEmpty) {
        final created = await conn.call('session/create', {
          'request': <String, dynamic>{},
        });
        sessionId = created['sessionId']?.toString() ?? '';
      }
      if (sessionId.isEmpty) throw StateError('引擎没有返回会话');
      connecting = false;
      _setStatus('');
      _events = conn
          .stream('\$events', <String, dynamic>{})
          .listen(_onGlobal, onError: (Object _) {});
      await openSession(sessionId);
    } catch (e) {
      connecting = false;
      AppLog.info('连接引擎失败：$e');
      _setError('$e');
    }
  }

  /// 重试连接前清掉上一次的错误，避免界面一直显示旧失败
  void clearError() {
    if (error.isEmpty) return;
    error = '';
    _notify();
  }

  /// 切换到某个会话：重新开 follow，历史由新快照给出
  Future<void> openSession(String id) async {
    final conn = _conn;
    if (conn == null || id.isEmpty) return;
    await _follow?.cancel();
    bubbles.clear();
    _seq = 0;
    _liveId = '';
    _sending = false;
    sessionId = id;
    title = '';
    parentSessionId = '';
    subagents.clear();
    todos = [];
    goalObjective = '';
    goalPhase = '';
    planMode = false;
    _retryTimer?.cancel();
    _streamTimer?.cancel();
    // 这里不能清 _retry：断线重连走的就是 openSession，清掉会让「最多三次」
    // 永远到不了，网络持续异常时按 1 秒间隔无限重连。计数在收到快照
    // （_applySnapshot）即真正连上后清零。
    _notify();
    unawaited(refreshSubagents());
    _follow = conn
        .stream('session/follow', {
          'request': {
            'address': {'kind': 'session', 'sessionId': id},
            'activate': true,
            'assistantStream': true,
          },
        })
        .listen(
          _onFollow,
          onError: (Object e) {
            _scheduleReconnect('会话流断开：$e');
          },
          onDone: () => _scheduleReconnect('会话流已关闭'),
          cancelOnError: true,
        );
  }

  /// 断线后自动重连：重新开 follow 用快照恢复历史，最多三次
  void _scheduleReconnect(String reason) {
    if (_disposed || sessionId.isEmpty) return;
    _retryTimer?.cancel();
    if (_retry >= 3) {
      _setError('$reason（已重试 3 次，可下拉刷新或重新进入）');
      return;
    }
    final delay = Duration(seconds: 1 << _retry);
    _retry++;
    _setStatus('连接中断，正在重连');
    _retryTimer = Timer(delay, () {
      if (_disposed) return;
      unawaited(openSession(sessionId));
    });
  }

  /// 最近会话列表（引擎只给 id/时间/运行状态）
  Future<List<SessionBrief>> listSessions() async {
    final conn = _conn;
    if (conn == null) return const [];
    try {
      final r = await conn.call('session/list', {
        '_request': <String, dynamic>{},
      });
      final items = (r['items'] as List?) ?? const [];
      final out = <SessionBrief>[];
      for (final it in items) {
        if (it is! Map) continue;
        final id = it['sessionId']?.toString() ?? '';
        if (id.isEmpty) continue;
        final at = (it['updatedAt'] as num?)?.toInt() ?? 0;
        out.add(
          SessionBrief(
            id: id,
            updatedAt: at > 0 ? DateTime.fromMillisecondsSinceEpoch(at) : null,
            running: it['running'] == true,
            parentId: it['parentSessionId']?.toString() ?? '',
            origin: it['origin']?.toString() ?? '',
            title: it['title']?.toString() ?? '',
          ),
        );
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  /// 开一段新对话（旧会话留在引擎里，随时能切回去）
  Future<bool> newSession({String? cwd}) async {
    final conn = _conn;
    if (conn == null) return false;
    try {
      final r = await conn.call('session/create', {
        'request': <String, dynamic>{
          if (cwd != null && cwd.isNotEmpty) 'cwd': cwd,
        },
      });
      final id = r['sessionId']?.toString() ?? '';
      if (id.isEmpty) return false;
      await openSession(id);
      return true;
    } catch (e) {
      _setError('新建对话失败：$e');
      return false;
    }
  }

  /// 开轮询：子代理是别的会话在跑，只能靠定时查列表得知状态
  void startSubagentPolling() {
    _subTimer ??= Timer.periodic(
      const Duration(seconds: 5),
      (_) => refreshSubagents(),
    );
  }

  /// 拉当前对话派出的子代理（直接下级）
  Future<void> refreshSubagents() async {
    final list = await listSessions();
    if (_disposed || sessionId.isEmpty) return;
    final next = <SubagentInfo>[];
    for (final s in list) {
      if (s.origin != 'subagent') continue;
      if (s.parentId != sessionId) continue;
      next.add(
        SubagentInfo(
          id: s.id,
          title: s.title.isEmpty ? '子代理 ${s.id.substring(0, 8)}' : s.title,
          running: s.running,
          parentId: s.parentId,
        ),
      );
    }
    next.sort((a, b) {
      if (a.running == b.running) return a.id.compareTo(b.id);
      return a.running ? -1 : 1;
    });
    subagents
      ..clear()
      ..addAll(next);
    _notify();
  }

  /// 回到上级对话（当前会话本身是子代理时可用）
  Future<void> openParent() async {
    if (parentSessionId.isEmpty) return;
    await openSession(parentSessionId);
  }

  /// 读会话投影：统计与轮次大纲（对话详情用）
  Future<Map<String, dynamic>> loadProjections() async {
    final conn = _conn;
    if (conn == null || sessionId.isEmpty) return const {};
    try {
      final r = await conn.call('session/projections', {
        'request': {'sessionId': sessionId},
      });
      final value = r['values'];
      return value is Map<String, dynamic> ? value : const {};
    } catch (_) {
      return const {};
    }
  }

  /// 读可用斜杠命令（带缓存），供输入框做补全
  List<Map<String, dynamic>> commandCache = [];

  Future<List<Map<String, dynamic>>> loadCommands() async {
    if (commandCache.isNotEmpty) return commandCache;
    final conn = _conn;
    if (conn == null || sessionId.isEmpty) return const [];
    try {
      final raw = await conn.callRaw('commands/list', {'agentId': sessionId});
      final list = raw is List
          ? raw
          : (raw is Map ? (raw['commands'] as List? ?? const []) : const []);
      commandCache = [
        for (final c in list)
          if (c is Map) Map<String, dynamic>.from(c),
      ];
      return commandCache;
    } catch (_) {
      return const [];
    }
  }

  /// 执行一条斜杠命令（/plan、/compact、/image 等），结果作为一行提示显示
  Future<bool> runCommand(String line) async {
    final conn = _conn;
    final trimmed = line.trim();
    if (conn == null || sessionId.isEmpty || !trimmed.startsWith('/')) {
      return false;
    }
    try {
      final r = await conn.call('commands/execute', {
        'agentId': sessionId,
        'line': trimmed,
        'submittedAttachments': const [],
      });
      final ok = r['success'] == true;
      final raw = r['text']?.toString() ?? '';
      final name = trimmed.substring(1).split(' ').first;
      final text = commandResultCopy(name, raw) ?? raw;
      if (text.isNotEmpty) {
        bubbles.add(
          ChatBubble(
            id: 'cmd-${bubbles.length}',
            role: BubbleRole.assistant,
            text: text,
            summary: true,
            failed: !ok,
          ),
        );
        _notify();
      }
      return ok;
    } catch (e) {
      _setError('命令执行失败：$e');
      _notify();
      return false;
    }
  }

  /// 读当前排队消息（未开始处理的输入）
  Future<List<Map<String, dynamic>>> loadQueue() async {
    final conn = _conn;
    if (conn == null || sessionId.isEmpty) return const [];
    try {
      final st = await conn.call('session/state', {
        'request': {'sessionId': sessionId},
      });
      final out = <Map<String, dynamic>>[];
      final pending = st['pendingInput'];
      if (pending is List) {
        for (final p in pending) {
          if (p is Map) out.add(Map<String, dynamic>.from(p));
        }
      }
      final q = st['queue'];
      if (q is List) {
        for (final p in q) {
          if (p is Map) out.add(Map<String, dynamic>.from(p));
        }
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  /// 队列操作：remove 撤回、steer 立即发送
  Future<bool> queueAction(String itemId, String kind) async {
    final conn = _conn;
    if (conn == null || sessionId.isEmpty || itemId.isEmpty) return false;
    try {
      await conn.call('session/updateQueue', {
        'request': {
          'sessionId': sessionId,
          'itemId': itemId,
          'action': {'kind': kind},
        },
      });
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 取工作区图片的字节（生成图/预览都用）
  Future<Uint8List?> workspaceImage(String path) async {
    final conn = _conn;
    if (conn == null || sessionId.isEmpty || path.isEmpty) return null;
    try {
      return await conn.fetchBytes('workspaceFiles/readBytes', {
        'workspaceFileScopeId': sessionId,
        'path': path,
        'options': const <String, dynamic>{},
      });
    } catch (_) {
      return null;
    }
  }

  /// 引用另一段对话：取最近一轮的标题与摘要文本
  Future<String> quoteSnippet(String id) async {
    final conn = _conn;
    if (conn == null || id.isEmpty) return '';
    try {
      final r = await conn.call('session/projections', {
        'request': {'sessionId': id},
      });
      final v = r['values'];
      final outline = v is Map ? v['turnOutline'] : null;
      if (outline is! List || outline.isEmpty) return '';
      final last = outline.last;
      if (last is! Map) return '';
      final prompt = last['prompt']?.toString() ?? '';
      final response = last['response']?.toString() ?? '';
      final brief = response.length > 120
          ? '${response.substring(0, 120)}…'
          : response;
      return '> 引自对话 ${last['turn']} 轮\n> ${prompt.isEmpty ? '（无输入）' : prompt}\n> $brief';
    } catch (_) {
      return '';
    }
  }

  /// 创建目标（当前会话身份）
  Future<bool> createGoal(String objective, {int? maxRounds}) async {
    final conn = _conn;
    if (conn == null || sessionId.isEmpty || objective.trim().isEmpty) {
      return false;
    }
    try {
      await conn.call('goals/create', {
        'agentId': sessionId,
        'request': {
          'objective': objective.trim(),
          if (maxRounds != null) 'maxGoalRounds': maxRounds,
        },
      });
      goalObjective = objective.trim();
      _notify();
      return true;
    } catch (e) {
      _setError('创建目标失败：$e');
      _notify();
      return false;
    }
  }

  /// 目标：pause / resume / clear
  Future<bool> goalAction(String action) async {
    final conn = _conn;
    if (conn == null || sessionId.isEmpty) return false;
    final method = switch (action) {
      'pause' => 'goals/pause',
      'resume' => 'goals/resume',
      'clear' => 'goals/clear',
      _ => '',
    };
    if (method.isEmpty) return false;
    try {
      await conn.call(method, {'agentId': sessionId});
      if (action == 'clear') {
        goalObjective = '';
        goalPhase = '';
      }
      _notify();
      return true;
    } catch (e) {
      _setError('目标操作失败：$e');
      _notify();
      return false;
    }
  }

  /// 重命名当前会话
  Future<bool> renameSession(String newTitle) async {
    final conn = _conn;
    final t = newTitle.trim();
    if (conn == null || sessionId.isEmpty || t.isEmpty) return false;
    try {
      await conn.call('session/rename', {
        'request': {'sessionId': sessionId, 'title': t},
      });
      title = t;
      _notify();
      return true;
    } catch (e) {
      _setError('重命名失败：$e');
      return false;
    }
  }

  /// 拉模型目录：按供应商分组，附带每个模型可选思考档位
  Future<List<ModelOption>> loadModelCatalog() async {
    final conn = _conn;
    if (conn == null) return const [];
    try {
      final r = await conn.call('session/modelCatalog', <String, dynamic>{});
      final out = parseModelCatalog(r);
      for (final opt in out) {
        _modelCache[opt.provider + '/' + opt.model] = opt;
      }
      _notify();
      return out;
    } catch (_) {
      return const [];
    }
  }

  /// 切换当前对话的模型（工具权限与上下文不变，只换路由）
  Future<bool> selectModel(ModelOption option, {String? effort}) async {
    final conn = _conn;
    if (conn == null || sessionId.isEmpty) return false;
    try {
      await conn.call('session/selectModel', {
        'request': {
          'sessionId': sessionId,
          'provider': option.provider,
          'model': option.model,
          if ((effort ?? '').isNotEmpty) 'reasoningEffort': effort,
        },
      });
      currentProvider = option.provider;
      currentModel = option.model;
      currentEffort = effort ?? currentEffort;
      _notify();
      return true;
    } catch (e) {
      _setError('切换模型失败：$e');
      return false;
    }
  }

  // ---------- 事件入口 ----------

  void _onGlobal(Map<String, dynamic> frame) {
    final type = frame['type']?.toString() ?? '';
    if (type == 'ready') {
      _clientId = frame['clientId']?.toString() ?? '';
      return;
    }
    if (type == 'waterfall' &&
        frame['event']?.toString() == 'approval/request') {
      final req = frame['request'];
      final r = req is Map<String, dynamic> ? req : const <String, dynamic>{};
      final display = r['displayReason'];
      final zh = display is Map ? display['zh']?.toString() : null;
      PetMoodBus.send(PetSignal.waitingApproval);
      pendingApproval = PendingApproval(
        eventId: frame['eventId']?.toString() ?? '',
        toolName: r['toolName']?.toString() ?? '工具',
        reason: (zh != null && zh.isNotEmpty)
            ? zh
            : (r['reason']?.toString() ?? ''),
      );
      _notify();
      return;
    }
    if (type == 'waterfall' &&
        frame['event']?.toString() == 'user-questions/request') {
      final req = frame['request'];
      final r = req is Map<String, dynamic> ? req : const <String, dynamic>{};
      PetMoodBus.send(PetSignal.waitingQuestion);
      final raw = (r['questions'] as List?) ?? const [];
      final list = <ChatQuestion>[];
      for (final q in raw) {
        if (q is! Map) continue;
        final opts = <String>[];
        for (final o in (q['options'] as List?) ?? const []) {
          if (o is Map) opts.add(o['label']?.toString() ?? '');
        }
        list.add(
          ChatQuestion(
            id: q['id']?.toString() ?? '',
            header: q['header']?.toString() ?? '',
            question: q['question']?.toString() ?? '',
            options: opts.where((e) => e.isNotEmpty).toList(),
            multiSelect: q['multiSelect'] == true,
          ),
        );
      }
      if (list.isNotEmpty) {
        pendingQuestion = PendingQuestion(
          eventId: frame['eventId']?.toString() ?? '',
          questions: list,
        );
        _notify();
      }
    }
  }

  void _onFollow(Map<String, dynamic> frame) {
    final type = frame['type']?.toString() ?? '';
    switch (type) {
      case 'snapshot':
        _applySnapshot(frame);
        break;
      case 'event':
        final ev = frame['event'];
        if (ev is Map<String, dynamic>) {
          final seq = (ev['seq'] as num?)?.toInt() ?? 0;
          if (seq > 0 && seq <= _seq) return;
          if (seq > _seq) _seq = seq;
          _applyEvent(ev);
        }
        break;
      case 'assistant-stream':
        final sub = frame['frame'];
        if (sub is Map<String, dynamic>) _applyStreamFrame(sub);
        break;
    }
  }

  void _applySnapshot(Map<String, dynamic> frame) {
    _retry = 0;
    _retryTimer?.cancel();
    bubbles.clear();
    _seq = 0;
    final header = frame['header'];
    if (header is Map) {
      parentSessionId = header['parentSessionId']?.toString() ?? '';
      if (header['origin']?.toString() == 'subagent' && title.isEmpty) {
        title = '子代理';
      }
      if (header['title'] != null) {
        title = header['title'].toString();
      }
    }
    final records = (frame['records'] as List?) ?? const [];
    for (final rec in records) {
      if (rec is! Map) continue;
      final ev = rec['event'] ?? rec;
      if (ev is! Map<String, dynamic>) continue;
      final seq = (ev['seq'] as num?)?.toInt() ?? 0;
      if (seq > _seq) _seq = seq;
      _applyEvent(ev);
    }
    _notify();
  }

  void _applyEvent(Map<String, dynamic> ev) {
    final type = ev['type']?.toString() ?? '';
    final data = ev['data'];
    final d = data is Map<String, dynamic> ? data : const <String, dynamic>{};
    switch (type) {
      case 'user/message':
        _addUser(d);
        break;
      case 'assistant/message':
      case 'assistant/attempt':
        _addAssistant(d);
        break;
      case 'tool/call':
        _addTool(d, false);
        break;
      case 'tool/result':
        _addTool(d, true);
        break;
      case 'todo/write':
        todos = parseTodos(d['todos']);
        _notify();
        break;
      case 'goal/change':
        final op = d['operation']?.toString() ?? '';
        if (op == 'clear') {
          goalObjective = '';
          goalPhase = '';
        } else {
          final g = d['goal'];
          if (g is Map) {
            goalObjective = g['objective']?.toString() ?? '';
            goalPhase = g['phase']?.toString() ?? '';
          }
        }
        _notify();
        break;
      case 'approval/policy':
        approvalPolicy = d['policy']?.toString() ?? approvalPolicy;
        _notify();
        break;
      case 'command/done':
        final text = d['text']?.toString() ?? '';
        final kind = d['kind']?.toString() ?? '';
        if (text.isNotEmpty) {
          bubbles.add(
            ChatBubble(
              id: 'cmd-${bubbles.length}',
              role: BubbleRole.assistant,
              text: text,
              summary: true,
              failed: kind == 'error',
            ),
          );
          _notify();
        }
        break;
      case 'plan/mode':
        planMode = d['active'] == true;
        _notify();
        break;
      case 'model/selection':
        final provider = d['provider']?.toString() ?? '';
        final model = d['model']?.toString() ?? '';
        final effort = d['reasoningEffort']?.toString() ?? '';
        if (model.isNotEmpty) {
          currentProvider = provider;
          currentModel = model;
          currentEffort = effort;
          _notify();
        }
        break;
      case 'session/title':
        final t = d['title']?.toString() ?? '';
        if (t.isNotEmpty && t != title) {
          title = t;
          _notify();
        }
        break;
      case 'agent/inbox/spliced':
        final inserted = (d['inserted'] as List?) ?? const [];
        for (final m in inserted) {
          if (m is Map<String, dynamic>) {
            _addUser({
              ...m,
              'id': m['id'] ?? ('s-' + bubbles.length.toString()),
            });
          }
        }
        break;
      case 'turn/start':
        _toolsThisTurn = 0;
        _turnStartIndex = bubbles.length;
        _setStatus('正在思考');
        break;
      case 'turn/end':
        _onTurnEnd(d);
        break;
    }
  }

  // ---------- 增量流 ----------

  void _applyStreamFrame(Map<String, dynamic> frame) {
    final type = frame['type']?.toString() ?? '';
    if (type == 'start') {
      _liveId = 'live-${++_liveSeq}';
      bubbles.add(
        ChatBubble(id: _liveId, role: BubbleRole.assistant, streaming: true),
      );
      _setStatus('');
      _notify();
      return;
    }
    if (type == 'end') {
      PetMoodBus.send(PetSignal.turnEnd);
      final live = _find(_liveId);
      if (live != null) live.streaming = false;
      _liveId = '';
      _sending = false;
      _notify();
      return;
    }
    if (type != 'chunk') return;
    final chunk = frame['chunk'];
    if (chunk is! Map<String, dynamic>) return;
    final kind = chunk['type']?.toString() ?? '';
    if (kind != 'text-delta' && kind != 'reasoning-delta') return;
    final delta = chunk['text']?.toString() ?? '';
    if (delta.isEmpty) return;
    final live =
        _find(_liveId) ??
        (() {
          _liveId = 'live-${++_liveSeq}';
          final b = ChatBubble(
            id: _liveId,
            role: BubbleRole.assistant,
            streaming: true,
          );
          bubbles.add(b);
          return b;
        })();
    if (kind == 'reasoning-delta') {
      live.reasoning += delta;
    } else {
      live.text += delta;
    }
    _notifyStreaming();
  }

  // ---------- 消息解析 ----------

  /// 用户消息：只认真正的用户输入，跳过引擎注入的时间上下文
  void _addUser(Map<String, dynamic> data) {
    final echo = parseUserEcho(data);
    if (echo.skip) return;
    // 引擎会原样带回 rpcId：优先按它核销本地乐观气泡
    if (echo.rpcId.isNotEmpty) {
      final idx = bubbles.indexWhere(
        (b) => b.role == BubbleRole.user && b.requestId == echo.rpcId,
      );
      if (idx >= 0) {
        if (echo.text.isNotEmpty &&
            bubbles[idx].text.trim() != echo.text.trim()) {
          bubbles[idx].text = echo.text;
        }
        _pendingSends.remove(echo.text.trim());
        _notify();
        return;
      }
    }
    final text = echo.text;
    final hasImage = echo.hasImage;
    // 纯图片消息：本地已乐观显示过就跳过；别的客户端发的给一个文字占位
    if (text.isEmpty) {
      if (!hasImage) return;
      final pendingImage = _pendingSends.isEmpty
          ? null
          : _pendingSends.removeAt(0);
      if (pendingImage != null) return;
      bubbles.add(
        ChatBubble(
          id: data['id']?.toString() ?? 'u-${bubbles.length}',
          role: BubbleRole.user,
          text: '[图片]',
        ),
      );
      _notify();
      return;
    }
    // 本地已乐观显示过同一条：不重复。插话时上一条可能是助手气泡，
    // 所以先按待确认队列核销，再看最后一条是不是同一句话
    final pendingIdx = _pendingSends.indexOf(text.trim());
    if (pendingIdx >= 0) {
      _pendingSends.removeAt(pendingIdx);
      return;
    }
    if (bubbles.isNotEmpty &&
        bubbles.last.role == BubbleRole.user &&
        bubbles.last.text.trim() == text.trim()) {
      return;
    }
    bubbles.add(
      ChatBubble(
        id: data['id']?.toString() ?? 'u-${bubbles.length}',
        role: BubbleRole.user,
        text: text,
      ),
    );
    _notify();
  }

  void _addAssistant(Map<String, dynamic> data) {
    final echo = parseAssistantEcho(data);
    inputTokens = echo.inputTokens ?? inputTokens;
    outputTokens = echo.outputTokens ?? outputTokens;
    final text = echo.text;
    final reasoning = echo.reasoning;
    if (text.isEmpty && reasoning.isEmpty) return;
    // 流式 chunk 已经建了 live 气泡；assistant echo 再插一条就会出现
    // 两个思考块/两份正文。这里合并到 live，不新增重复气泡。
    ChatBubble? live = _find(_liveId);
    if (live == null) {
      for (var i = bubbles.length - 1; i >= 0; i--) {
        final b = bubbles[i];
        if (b.role != BubbleRole.assistant) continue;
        if (b.streaming ||
            (b.text.trim() == text.trim() &&
                b.reasoning.trim() == reasoning.trim())) {
          live = b;
        }
        break;
      }
    }
    if (live != null) {
      if (text.isNotEmpty && live.text.trim().isEmpty) live.text = text;
      if (reasoning.isNotEmpty && live.reasoning.trim().isEmpty) {
        live.reasoning = reasoning;
      }
      live.streaming = false;
      if (_liveId == live.id) _liveId = '';
      _notify();
      return;
    }
    bubbles.add(
      ChatBubble(
        id: 'a-${bubbles.length}',
        role: BubbleRole.assistant,
        text: text,
        reasoning: reasoning,
      ),
    );
    _notify();
  }

  void _addTool(Map<String, dynamic> data, bool isResult) {
    final name = (data['name'] ?? data['toolName'] ?? data['tool'] ?? '工具')
        .toString();
    if (!isResult) {
      PetMoodBus.send(PetSignal.toolStart);
      _toolsThisTurn++;
      bubbles.add(
        ChatBubble(
          id: 't-${bubbles.length}',
          role: BubbleRole.tool,
          tool: name,
          callId: (data['callId'] ?? data['toolCallId'] ?? '').toString(),
          detail: (data['arguments'] ?? '').toString(),
        ),
      );
      _notify();
      return;
    }
    // 结果回填到对应工具行：一行摘要，完整输出留在 detail 里点开看
    final callId = (data['toolCallId'] ?? data['callId'] ?? '').toString();
    final msg = data['message'];
    final full = partsText(msg is Map ? msg['content'] : null);
    for (var i = bubbles.length - 1; i >= 0; i--) {
      final b = bubbles[i];
      if (b.role != BubbleRole.tool || b.callId != callId) continue;
      final line = full.split('\n').first.trim();
      b.text = line.length > 80 ? '${line.substring(0, 80)}…' : line;
      b.detail = b.detail.isEmpty ? full : '${b.detail}\n\n$full';
      _notify();
      break;
    }
  }

  void _onTurnEnd(Map<String, dynamic> data) {
    PetMoodBus.send(PetSignal.turnEnd);
    _setStatus('');
    _sending = false;
    final toolsThisTurn = _toolsThisTurn;
    // 简单回复不展示思考：本轮没有工具、正文不长时，思考只是噪声。
    if (toolsThisTurn == 0) {
      for (var i = _turnStartIndex; i < bubbles.length; i++) {
        final b = bubbles[i];
        if (b.role == BubbleRole.assistant &&
            !b.summary &&
            b.text.trim().length < 300) {
          b.reasoning = '';
        }
      }
    }
    // 轮末把本轮的过程（工具行、只有思考没有正文的气泡）收成一个可展开组；
    // 最终回复保留在原位。生成中仍然逐条实时显示。
    if (_turnStartIndex <= bubbles.length) {
      final removed = <ChatBubble>[];
      final kept = <ChatBubble>[];
      for (var i = 0; i < bubbles.length; i++) {
        final b = bubbles[i];
        final inTurn = i >= _turnStartIndex;
        final process = inTurn &&
            (b.role == BubbleRole.tool ||
                (b.role == BubbleRole.assistant &&
                    !b.summary &&
                    b.text.trim().isEmpty &&
                    b.reasoning.trim().isNotEmpty));
        if (process) {
          removed.add(b);
        } else {
          kept.add(b);
        }
      }
      if (removed.isNotEmpty) {
        bubbles
          ..clear()
          ..addAll(kept);
        final detail = removed
            .map((b) => '${b.tool.isNotEmpty ? '[${b.tool}] ' : ''}'
                '${b.text.isNotEmpty ? b.text : b.reasoning}')
            .where((e) => e.trim().isNotEmpty)
            .join('\n\n---\n\n');
        bubbles.add(
          ChatBubble(
            id: 'sum-${bubbles.length}',
            role: BubbleRole.assistant,
            summary: true,
            text: '已完成 · $_toolsThisTurn 次工具调用',
            detail: detail,
          ),
        );
      }
      _toolsThisTurn = 0;
    }
    final reason = data['reason'];
    if (reason is Map && reason['kind']?.toString() == 'error') {
      final err = reason['error'];
      final msg = err is Map ? (err['message']?.toString() ?? '引擎报错') : '引擎报错';
      bubbles.add(
        ChatBubble(
          id: 'e-${bubbles.length}',
          role: BubbleRole.assistant,
          text: msg,
          failed: true,
        ),
      );
    }
    _notify();
  }

  // ---------- 对外操作 ----------

  Future<void> send(
    String text, {
    PickedImage? image,
    PickedFile? file,
    bool queueWhileBusy = false,
  }) async {
    final t = text.trim();
    if ((t.isEmpty && image == null && file == null) || !ready) return;
    // 文件先上传换回执，再把回执写进消息内容
    var fileReceipt = '';
    if (file != null) {
      try {
        final r = await _conn!.call('fileUploads/upload', {
          'agentId': sessionId,
          'request': {'data': base64Encode(file.bytes), 'name': file.name},
        });
        fileReceipt = r['receiptId']?.toString() ?? '';
      } catch (e) {
        _setError('文件上传失败：$e');
        _notify();
        return;
      }
      if (fileReceipt.isEmpty) {
        _setError('文件上传失败：没有拿到回执');
        _notify();
        return;
      }
    }
    final content = <Map<String, dynamic>>[
      if (t.isNotEmpty) {'type': 'text', 'text': t},
      if (image != null)
        {
          'type': 'image',
          'mediaType': image.mime,
          'data': base64Encode(image.bytes),
        },
      if (fileReceipt.isNotEmpty) {'type': 'file', 'receiptId': fileReceipt},
    ];
    // 引擎正在跑这一轮时用 steer 插话：直接进下一步，不排队等整轮结束
    PetMoodBus.send(PetSignal.turnStart);
    final requestId = 'wd-${DateTime.now().microsecondsSinceEpoch}';
    final mode = (_sending && !queueWhileBusy) ? 'steer' : 'queue';
    _sending = true;
    error = '';
    final localText = t.isNotEmpty
        ? t
        : (file != null ? '文件：${file.name}' : '');
    _pendingSends.add(localText);
    bubbles.add(
      ChatBubble(
        id: 'local-${DateTime.now().microsecondsSinceEpoch}',
        role: BubbleRole.user,
        text: localText,
        imageBytes: image?.bytes,
        requestId: requestId,
      ),
    );
    _setStatus(
      mode == 'steer' ? '已插话' : (_sending ? '已排队，等本轮结束发送' : '已发送，等待回复'),
    );
    try {
      await _conn!.call('session/prompt', {
        'request': {
          'requestId': requestId,
          'sessionId': sessionId,
          'mode': mode,
          'content': content,
          'clientTimeZone': 'Asia/Shanghai',
        },
      });
    } catch (e) {
      _sending = false;
      _setError('发送失败：$e');
      _notify();
    }
  }

  Future<void> stop() async {
    if (_conn == null) return;
    try {
      await _conn!.call('session/cancel', {
        'request': {'sessionId': sessionId},
      });
      final live = _find(_liveId);
      if (live != null) {
        live.streaming = false;
        if (live.text.trim().isEmpty) live.text = '已停止';
      } else if (bubbles.isEmpty ||
          bubbles.last.role != BubbleRole.assistant ||
          bubbles.last.text.trim().isNotEmpty) {
        bubbles.add(ChatBubble(
          id: 'stopped-${DateTime.now().microsecondsSinceEpoch}',
          role: BubbleRole.assistant,
          text: '已停止',
          summary: true,
        ));
      }
      _liveId = '';
      _setStatus('已停止');
    } catch (e) {
      _setError('停止失败：$e');
    }
    _sending = false;
    _notify();
  }

  /// 回执走 $events/result；事件流过期时重开一次再重试
  Future<void> _sendEventResult(Map<String, dynamic> args) async {
    final conn = _conn;
    if (conn == null) throw StateError('连接已断开');
    try {
      await conn.call('\$events/result', args);
    } catch (e) {
      final msg = '$e';
      if (msg.contains('active event stream') ||
          msg.contains('invocation-unavailable') ||
          msg.contains('belongs to another Peer')) {
        AppLog.info('事件回执失败，重开事件流：$msg');
        await _events?.cancel();
        _events = conn.stream('\$events', <String, dynamic>{}).listen(
          _onGlobal,
          onError: (Object _) {},
        );
        await Future<void>.delayed(const Duration(milliseconds: 600));
        await conn.call('\$events/result', args);
        return;
      }
      rethrow;
    }
  }

  /// 回审批：允许一次或拒绝
  Future<void> answerApproval(bool allow) async {
    if (_clientId.isEmpty) {
      _setError('事件通道还没就绪，请稍后再点一次');
      return;
    }
    final p = pendingApproval;
    pendingApproval = null;
    _notify();
    if (p == null || _conn == null) return;
    try {
      // 网关要求 value 恰好是 {clientId, eventId, outcome}，不能再套一层 args
      await _sendEventResult({
        'clientId': _clientId,
        'eventId': p.eventId,
        'outcome': {
          'kind': 'result',
          'value': allow ? 'allowed-once' : 'rejected',
        },
      });
    } catch (e) {
      _setError('回执失败：$e');
    }
  }

  /// 回提问：按问题 id 提交选中的选项（可带自定义文字）
  Future<void> answerQuestion(
    Map<String, List<String>> selected,
    Map<String, String> custom,
  ) async {
    if (_clientId.isEmpty) {
      _setError('事件通道还没就绪，请稍后再点一次');
      return;
    }
    final p = pendingQuestion;
    pendingQuestion = null;
    _notify();
    if (p == null || _conn == null) return;
    final answers = <Map<String, dynamic>>[];
    for (final q in p.questions) {
      final pick = selected[q.id] ?? const <String>[];
      final text = custom[q.id] ?? '';
      answers.add({
        'id': q.id,
        'selected': pick,
        if (text.isNotEmpty) 'custom': text,
      });
    }
    try {
      await _sendEventResult({
        'clientId': _clientId,
        'eventId': p.eventId,
        'outcome': {
          'kind': 'result',
          'value': {'answers': answers},
        },
      });
      _setStatus('已回答');
    } catch (e) {
      _setError('回答失败：$e');
    }
  }

  // ---------- 内部 ----------

  ChatBubble? _find(String id) {
    if (id.isEmpty) return null;
    for (final b in bubbles) {
      if (b.id == id) return b;
    }
    return null;
  }

  void _setStatus(String s) {
    status = s;
    _notify();
  }

  void _setError(String s) {
    error = s;
    _notify();
  }

  void _notifyStreaming() {
    _streamDirty = true;
    if (_streamTimer?.isActive ?? false) return;
    _streamTimer = Timer(const Duration(milliseconds: 50), () {
      _streamTimer = null;
      if (!_disposed && _streamDirty) {
        _streamDirty = false;
        _notify();
      }
    });
  }

  void _notify() {
    if (sessionId.isNotEmpty && title.isNotEmpty) {
      SessionTitles.instance.set(sessionId, title);
    }
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _follow?.cancel();
    _events?.cancel();
    _subTimer?.cancel();
    _retryTimer?.cancel();
    _conn?.close();
    super.dispose();
  }
}
